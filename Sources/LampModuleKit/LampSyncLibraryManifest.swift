/// Which files belong to the library.
///
/// A file is a member only because this says so. Never because a listing
/// shows it: absence from a listing means "not uploaded yet" as often as
/// "deleted", and guessing re-uploads what another device deleted.
///
/// Per path it keeps the latest write and the latest deletion, each with the
/// revision it concerned. Two manifests merge by keeping the later of each,
/// so devices agree whatever order they merge in. Times are milliseconds
/// since 1970. (`Verification/SyncMerge.lean`: `mergeManifestEntry`.)
public struct LampSyncLibraryManifest: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let path: String
        /// The latest time a device added or wrote it.
        public internal(set) var presentSince: Int64?
        /// The provider's revision for that write: an ETag on WebDAV, a
        /// content digest on the folder provider. Comparable only within
        /// one provider.
        public internal(set) var revision: String?
        /// The latest deletion. Equal times are a deletion, as the other
        /// ledgers rule.
        public internal(set) var deletedAt: Int64?
        /// The revision the deletion was of, so a copy put back by hand later
        /// can be told from the one that was deleted.
        public internal(set) var deletedRevision: String?

        init(path: String) {
            self.path = path
        }

        public var kind: LampSyncFileKind? { LampSyncFolderLayout.kind(of: path) }

        /// Written after its latest deletion. (`entryIsMember`.)
        public var isMember: Bool {
            guard let presentSince else { return false }
            guard let deletedAt else { return true }
            return presentSince > deletedAt
        }

        /// Whether it says which copy it is of, and so which its deletion was.
        package var namesACopy: Bool { revision != nil || deletedRevision != nil }

        /// Whether a file on the server at `revision` is the one this
        /// entry's deletion was of, or the write it recorded before that.
        /// A tombstone with neither recorded matches any copy.
        package func deletes(revision: String) -> Bool {
            let recorded = [self.revision, deletedRevision].compactMap { $0 }
            return recorded.isEmpty
                || recorded.contains { LampSyncConditionalWrite.namesSameRevision($0, revision) }
        }

        /// Whether both are deletions, stamped alike in every part. The path
        /// is not compared.
        func isTheSameDeletion(as other: Entry) -> Bool {
            !isMember && deletedAt != nil
                && presentSince == other.presentSince && deletedAt == other.deletedAt
                && LampExactID.same(revision, other.revision) && LampExactID.same(deletedRevision, other.deletedRevision)
        }

        func merged(with other: Entry) -> Entry {
            var merged = self
            (merged.presentSince, merged.revision) = Self.later(
                (presentSince, revision), (other.presentSince, other.revision)
            )
            (merged.deletedAt, merged.deletedRevision) = Self.later(
                (deletedAt, deletedRevision), (other.deletedAt, other.deletedRevision)
            )
            return merged
        }

        /// The later of two stamped values: by time, then by revision, so
        /// equal times still pick one the same way everywhere.
        static func later(
            _ a: (Int64?, String?), _ b: (Int64?, String?)
        ) -> (Int64?, String?) {
            switch (a.0, b.0) {
            case (nil, nil): return (nil, max(a.1, b.1))
            case (nil, _): return b
            case (_, nil): return a
            case let (x?, y?):
                if x != y { return x > y ? a : b }
                return (x, max(a.1, b.1))
            }
        }

        private static func max(_ a: String?, _ b: String?) -> String? {
            switch (a, b) {
            case let (a?, b?): Swift.max(a, b)
            case let (a?, nil): a
            case let (nil, b): b
            }
        }
    }

    public enum ManifestError: Error, Equatable {
        case outsideLayout(String)
        case duplicatePath(String)
    }

    /// How long a deletion is remembered, in milliseconds: 180 days. A
    /// device offline for longer brings the file back once; that cost was
    /// accepted (`tombstoneLifetimeCost`).
    public static let tombstoneLifetime: Int64 = 180 * 24 * 60 * 60 * 1_000

    var entries: [String: Entry]

    /// Older clients could record paths that are unsafe to walk. Carry their
    /// stamps across merges and format changes, outside every working set
    /// (including the tombstones a pass can reap or prune).
    private var inert: [String: Entry] = [:]

    /// Empty. Deliberately there is no way to make one from a listing.
    public init() {
        entries = [:]
    }

    public var members: [Entry] { sorted.filter(\.isMember) }
    public var tombstones: [Entry] { sorted.filter { !$0.isMember } }
    public var paths: Set<String> { Set(entries.keys) }

    public func entry(at path: String) -> Entry? {
        entries[path]
    }

    /// Whether this manifest records a deletion of `path` that `earlier` did
    /// not: the tombstone having been *taken*, rather than asked for.
    ///
    /// A pass asks for a tombstone on every path its client says it has
    /// deleted, and whether that is news depends entirely on the client. The
    /// phone's deletions are a queue it clears once they are carried. The
    /// Mac's come from ledgers that keep their records for ever — the decks it
    /// has deleted, the highlight sets — so a pass there asks for the same
    /// tombstones on every pass, and the manifest already holds every one of
    /// them.
    ///
    /// So anything a caller does *because* a deletion was recorded has to ask
    /// this, and never read the list of asks. The Mac's record of removed
    /// modules read the asks: it rewrote itself on every pass, and since its
    /// date is read as a sign of work to publish, the Mac saw work every time
    /// it published and synced every six seconds for as long as it was open.
    ///
    /// A tombstone this same update pruned is not recorded either, which is
    /// the other half of the same answer: one re-asserted past its lifetime
    /// is added and dropped inside one change, and leaves nothing to act on.
    public func recordsAdeletion(of path: String, notIn earlier: Self) -> Bool {
        guard let entry = entries[path], !entry.isMember else { return false }
        let before = earlier.entries[path]
        return (entry.deletedAt, entry.deletedRevision)
            != (before?.deletedAt, before?.deletedRevision)
    }

    /// Records a write of `revision` at `path` over `previous`, the revision
    /// the write was conditioned on (nil for a file created where none was).
    ///
    /// When the manifest still holds `previous`, this write is its
    /// successor and is stamped after it, so a slow clock cannot make the
    /// later write lose. Otherwise the later stamp wins, which also repairs
    /// a manifest left behind by a pass that ended before recording.
    /// Pass the later of now and the copy's own save time as `time`: a copy
    /// saved after a deletion must come out a member.
    /// (`recordWrite`.)
    public func recordingWrite(
        _ path: String, revision: String?, replacing previous: String?, at time: Int64
    ) throws -> Self {
        var copy = self
        var entry = try copy.existing(path)
        if LampSyncConditionalWrite.namesSameRevision(entry.revision, previous) {
            let after = entry.presentSince.map { $0 == .max ? $0 : $0 + 1 } ?? time
            (entry.presentSince, entry.revision) = (Swift.max(time, after), revision)
        } else {
            (entry.presentSince, entry.revision) = Entry.later(
                (entry.presentSince, entry.revision), (time, revision)
            )
        }
        copy.entries[path] = entry
        return copy
    }

    /// Makes a file found on the server a member: one dropped in by hand, or
    /// one written by a pass that ended before recording it.
    ///
    /// A member is left as it is. A tombstone whose deleted revision this
    /// is stays a tombstone: that file is waiting to be reaped, and adopting
    /// it would undo the deletion. Any other copy was put back after the
    /// deletion, and is adopted. (`adoptFile`.)
    public func adopting(_ path: String, revision: String, at time: Int64) throws -> Self {
        var copy = self
        var entry = try copy.existing(path)
        if entry.isMember {
            if entry.revision == nil { entry.revision = revision }
        } else if entry.deletedAt != nil, entry.deletes(revision: revision) {
            return self
        } else {
            let after = [entry.presentSince, entry.deletedAt].compactMap { $0 }.max()
                .map { $0 == .max ? $0 : $0 + 1 }
            (entry.presentSince, entry.revision) = (Swift.max(time, after ?? time), revision)
        }
        copy.entries[path] = entry
        return copy
    }

    /// Names a write `sent` over the revision `replaced`, by a pass that ended
    /// before its bundle said so. Not where the manifest has moved on since,
    /// to another write or a deletion.
    /// (`Verification/SyncMerge.lean`: `nameOwnWrite`.)
    func naming(_ path: String, sent: String, over replaced: String, at time: Int64) throws -> Self {
        guard let entry = entry(at: path), entry.isMember,
              LampSyncConditionalWrite.namesSameRevision(entry.revision, replaced) else { return self }
        return try recordingWrite(path, revision: sent, replacing: replaced, at: time)
    }

    /// Whether the file at `path` is a member at `revision`, or at any where
    /// the server named none.
    func counts(_ path: String, at revision: String?) -> Bool {
        guard let entry = entries[path], entry.isMember else { return false }
        return revision == nil || LampSyncConditionalWrite.namesSameRevision(entry.revision, revision)
    }

    /// Records a deletion at `time` of the copy at `revision`, the one this
    /// device saw.
    public func removing(_ path: String, at time: Int64, revision: String?) throws -> Self {
        var copy = self
        var entry = try copy.existing(path)
        (entry.deletedAt, entry.deletedRevision) = Entry.later(
            (entry.deletedAt, entry.deletedRevision), (time, revision)
        )
        copy.entries[path] = entry
        return copy
    }

    /// Whether `other` has one of these paths in other bytes. Joined, the two
    /// files would share an entry, and a deletion of one would take the other.
    /// Not where both record the very same deletion: joined, the entry here
    /// stays as it is.
    /// A path unsafe to walk has no such spelling that is safe, so the two
    /// sets are compared apart.
    /// (`Verification/SyncMerge.lean`: `respellingStops`.)
    package func respells(_ other: Self) -> Bool {
        LampExactID.respells(entries, other.entries) { $0.isTheSameDeletion(as: $1) }
            || LampExactID.respells(inert, other.inert) { $0.isTheSameDeletion(as: $1) }
    }

    /// Per path, the later of each stamp: commutative, associative and
    /// idempotent. (`mergeManifestEntry_comm`, `_assoc`, `_idem`.)
    public func merged(with other: Self) -> Self {
        var copy = self
        copy.entries.merge(other.entries) { $0.merged(with: $1) }
        copy.inert.merge(other.inert) { $0.merged(with: $1) }
        return copy
    }

    /// Drops tombstones older than `tombstoneLifetime`. A listed kind's
    /// tombstone goes only once its file is gone from `present`, so a file
    /// still waiting to be reaped keeps its deletion. Media and workspace
    /// files are never listed and go by age alone; a file left behind then
    /// is never listed either, so it cannot come back. (`pruneTombstone`.)
    public func pruned(now: Int64, present: Set<String>) -> Self {
        var copy = self
        copy.entries = entries.filter { path, entry in
            !Self.prunes(entry, now: now, present: present.contains(path))
        }
        return copy
    }

    static func prunes(_ entry: Entry, now: Int64, present: Bool) -> Bool {
        let (cutoff, overflow) = now.subtractingReportingOverflow(tombstoneLifetime)
        guard !entry.isMember, let deletedAt = entry.deletedAt, !overflow, deletedAt <= cutoff
        else { return false }
        return !(entry.kind?.isListed ?? false) || !present
    }

    /// This format-3 manifest at format 4's paths
    /// (`LampSyncFolderLayout.formatFourPath(ofFormatThree:)`).
    ///
    /// A renamed entry keeps its times, so what was a member is one and what
    /// was deleted stays deleted. Its revisions were the old path's, and mean
    /// nothing at the new one. A member is recorded at the revision of the
    /// copy the move made, `copied` for its old path, or at none, which reads
    /// as "compare by value" (`anUnknownFileIsAdopted`). A tombstone keeps
    /// none, so it deletes whatever copy turns up at the new path, a copy an
    /// earlier attempt of the move made among them. One whose old path held a
    /// copy put back after the deletion, `putBack`, is adopted instead, at
    /// `now`, as a pass would have adopted it there (`adoptFile`). Paths the
    /// move leaves alone keep everything. An entry the move does not carry is
    /// kept as it is, as any manifest keeps a later version's paths, unless
    /// format 4's layout holds it, which no format-3 client could have meant.
    /// (`formatFourEntry`.)
    public func formatFour(
        copied: [String: String] = [:], putBack: Set<String> = [], at now: Int64 = 0
    ) -> Self {
        var moved = Self()
        moved.inert = inert
        for entry in entries.values {
            guard let target = LampSyncFolderLayout.formatFourPath(ofFormatThree: entry.path) else {
                if LampSyncFolderLayout.kind(of: entry.path) == nil { moved.entries[entry.path] = entry }
                continue
            }
            var renamed = entry
            if target != entry.path {
                renamed = Entry(path: target)
                renamed.presentSince = entry.presentSince
                renamed.deletedAt = entry.deletedAt
                if entry.isMember {
                    renamed.revision = copied[entry.path]
                } else if putBack.contains(entry.path), let revision = copied[entry.path] {
                    let after = [entry.presentSince, entry.deletedAt].compactMap { $0 }.max()
                        .map { $0 == .max ? $0 : $0 + 1 }
                    renamed.presentSince = Swift.max(now, after ?? now)
                    renamed.revision = revision
                }
            }
            moved.entries[target] = moved.entries[target].map { $0.merged(with: renamed) } ?? renamed
        }
        return moved
    }

    /// Records each copy the move made of a member that arrived late, at
    /// the revision it was written at, so no read looks for it again. Only a
    /// member still recorded at no revision takes it.
    func recordingCopies(_ revisions: [String: String]) -> Self {
        var copy = self
        for (path, revision) in revisions {
            guard var entry = copy.entries[path], entry.isMember, entry.revision == nil else { continue }
            entry.revision = revision
            copy.entries[path] = entry
        }
        return copy
    }

    private var sorted: [Entry] {
        entries.values.sorted { $0.path < $1.path }
    }

    private func existing(_ path: String) throws -> Entry {
        guard LampSyncFolderLayout.kind(of: path) != nil else {
            throw ManifestError.outsideLayout(path)
        }
        return entries[path] ?? Entry(path: path)
    }

    // MARK: - Coding

    private enum CodingKeys: String, CodingKey {
        case entries
    }

    /// Entries in path order, so an unchanged manifest encodes to the same
    /// bytes. Paths a later version adds to the layout are kept as they are,
    /// so this version passes them on rather than dropping them.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let all = inert.isEmpty ? sorted : (Array(entries.values) + inert.values).sorted { $0.path < $1.path }
        try container.encode(all, forKey: .entries)
    }

    /// Reproduce the old Character boundaries only to recognize past records.
    /// A path admitted here never becomes a path to read or write.
    private static func legacyDecoderAccepted(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.hasPrefix("/") && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = [:]
        for entry in try container.decode([Entry].self, forKey: .entries) {
            let path = entry.path
            guard entries[path] == nil, inert[path] == nil else { throw ManifestError.duplicatePath(path) }
            if LampPath.components(path).allSatisfy(LampPath.isComponent) {
                entries[path] = entry
            } else if Self.legacyDecoderAccepted(path) {
                inert[path] = entry
            } else {
                throw ManifestError.outsideLayout(path)
            }
        }
    }
}
