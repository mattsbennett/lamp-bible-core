import Foundation

/// What this Mac knows about each file it has synced: what it last uploaded,
/// the revision it last installed, and any write the server took that no
/// manifest names yet.
///
/// Design B decides "should I upload this?" by comparing a file against **this
/// client's own last upload**, never against another client's bytes — the two
/// clients encode the same content differently, so a cross-client digest
/// reports constant change. Nothing on the server holds that answer, so it is
/// kept here.
///
/// Everything is scoped by sync source — `webdav:<url>` or `folder:<path>`, as
/// the preference ledger already scopes its bases. A revision is the
/// provider's: an ETag on WebDAV, a content digest on a folder. Carried across
/// a provider change they would be compared against revisions from another
/// namespace, so every file would read as changed and the first pass would
/// re-upload the library. Scoping means a switch starts from nothing, and a
/// switch back finds its records for copies this device still holds.
///
/// Held in a dot-prefixed file in the library root, which is both where
/// `LampSyncSettingsCommit` keeps its journal and the reason this never
/// travels: `LampSyncArchive.create(from:)` skips any path with a
/// dot-prefixed component, so local state cannot leak into a published
/// archive.
public struct LampSyncFileRecords: Codable, Equatable, Sendable {
    public static let filename = ".lamp-sync-file-records.json"
    public static let currentFormatVersion = 1

    /// One file, as this Mac last left it.
    public struct Record: Codable, Equatable, Sendable {
        /// The digest of what this client last uploaded, which is what
        /// `changedSinceUpload` is judged against.
        public var uploadedDigest: String?
        /// The provider's revision for the copy this client last installed or
        /// wrote. `LampSyncFilePlan.Local.lastRevision`.
        public var installedRevision: String?
        /// A revision the server took that no bundle this client wrote names
        /// yet. A pass writes its files and then makes one bundle update, so
        /// a pass that dies in between leaves this behind; the next pass
        /// records it rather than treating the file as never uploaded.
        public var pendingRevision: String?
        /// Last mark offered per row key, retained across later installs and uploads.
        public var offered: [String: String]?
        /// Digests this client sent and never heard the server take, the
        /// latest last. Any of them may be what is there now. Absent for
        /// none, and dropped by an older Lamp, which then has to take that
        /// copy for another device's.
        public var unanswered: [String]?
        /// Which deck the copy agreed with the server says it is, for a deck's
        /// path. Several IDs are given one path, so the path doesn't say.
        /// Absent where it isn't known, and dropped by an older Lamp.
        package fileprivate(set) var statedDeck: String?
        public init(
            uploadedDigest: String? = nil,
            installedRevision: String? = nil,
            pendingRevision: String? = nil
        ) {
            self.uploadedDigest = uploadedDigest
            self.installedRevision = installedRevision
            self.pendingRevision = pendingRevision
        }

        /// The revision to plan against: a pending write is the newest thing
        /// this client knows, even though no manifest names it.
        public var effectiveRevision: String? { pendingRevision ?? installedRevision }

        /// Whether this is a record of having taken or sent the copy a folder
        /// has at `revision`. A digest is enough, as a folder's revisions are.
        func has(_ revision: String) -> Bool {
            LampSyncConditionalWrite.namesSameRevision(installedRevision, revision)
                || LampSyncConditionalWrite.namesSameRevision(pendingRevision, revision)
                || ([uploadedDigest].compactMap(\.self) + (unanswered ?? [])).contains {
                    LampSyncConditionalWrite.namesSameRevision(LampSyncDirectoryStore.revision(forDigest: $0), revision)
                }
        }

        /// What another copy stated says nothing of this one.
        fileprivate mutating func forgetStatedDeck(unlessStill digest: String?, at revision: String?) {
            if uploadedDigest != digest || !LampExactID.same(effectiveRevision, revision) { statedDeck = nil }
        }

        /// The server gave this device the file, or took it from here. A
        /// digest without a revision counts: a download can be answered with
        /// none, and one kept over a change of path or of store lost its own.
        ///
        /// An upload that no bundle has named does not. Where a revision is a
        /// digest of the bytes, a copy sent over a deletion of the same bytes
        /// would be taken for the one deleted.
        /// (`Verification/SyncMerge.lean`: `recordIsShared`.)
        fileprivate var isShared: Bool {
            installedRevision != nil || (uploadedDigest != nil && pendingRevision == nil)
        }
    }

    /// One sync source's records.
    public struct Source: Codable, Equatable, Sendable {
        public var files: [String: Record] = [:]
        /// Highlight set ID to the module ID it is published under. Per source
        /// because a different server holds different modules, and kept at all
        /// because under B the Mac stops downloading highlight modules whose
        /// revision has not moved — so it stops re-deriving this from each
        /// module's `highlight_meta.id`. Without it a Mac mints a module ID by
        /// sanitising the set ID and publishes a second module for a set that
        /// already has one.
        public var highlightModuleIDsBySet: [String: String] = [:]
        /// Whose files these are: the account the last pass to finish here
        /// used, since two can share an address. Nil where nobody has said,
        /// as in records from before this was kept.
        package var account: String?
        /// Nobody had said whose they were when `account` began a pass here,
        /// and none of its passes has finished yet.
        package var isBegun: Bool?
        /// A pass for another account has begun and none has finished since,
        /// so the records can be a mixture and speak for nobody.
        package var isBetweenAccounts: Bool?
        /// Files the account's server and this device haven't agreed on since
        /// it took over. Their records are still another account's.
        package var filesOfAnother: [String]?
        /// The copies the manifest names that aren't in a folder yet, by path
        /// (`NamedCopy`). Absent for none, and dropped by an older Lamp, after
        /// which a wait starts again.
        package var namedCopies: [String: NamedCopy]?
        /// The copies of a file of notes or writings that this device sent, or
        /// took in whole as it settled the file, or that it wrote over and the
        /// bundle still named as it settled its own write. A record can't tell them from
        /// a download that left something out, nor `namedCopies` from a wait
        /// that ran out. Once the record has the copy the manifest names, only
        /// that one is kept. Until then all are, whatever it names meanwhile:
        /// with two lists joined, it can be an older one again. Absent for
        /// none, and dropped by an older Lamp.
        package var copiesHad: [String: [String]]?

        /// Whether the copy of the file at `revision` was one of them.
        package func had(_ revision: String, at path: String) -> Bool {
            copiesHad?[path]?.contains { LampSyncConditionalWrite.namesSameRevision($0, revision) } == true
        }

        package mutating func noteHad(_ revision: String, at path: String) {
            guard !had(revision, at: path) else { return }
            copiesHad = (copiesHad ?? [:]).merging([path: [revision]]) { $0 + $1 }
        }

        public init() {}

        private func exact(_ path: String) -> Record? {
            files.index(forKey: path).flatMap { LampExactID.same(files[$0].key, path) ? files[$0].value : nil }
        }

        /// Whether every file here is known to be of `account`, so that one
        /// that isn't here was never exchanged with it.
        package func areOnly(of account: String) -> Bool {
            !files.isEmpty && LampExactID.same(self.account, account) && isBegun != true
                && isBetweenAccounts != true && filesOfAnother?.isEmpty != false
        }

        /// Whether the account's server had this file from here, or gave it.
        fileprivate func speaks(for path: String) -> Bool {
            isBetweenAccounts != true && exact(path) != nil
                && filesOfAnother?.contains { LampExactID.same($0, path) } != true
        }

        /// Whether what is recorded of the file is certainly of `account`.
        package func speaks(for path: String, of account: String) -> Bool {
            LampExactID.same(self.account, account) && isBegun != true && speaks(for: path)
        }

        /// One only sent, with no answer, is no more agreed on than it was.
        /// Nor is one whose deck was noted or forgotten.
        fileprivate mutating func keepUntouched(since start: Source?) {
            func settled(_ record: Record?) -> Record? {
                var record = record
                record?.unanswered = nil
                record?.statedDeck = nil
                return record
            }
            let left = (filesOfAnother ?? []).filter { path in
                exact(path) != nil && settled(exact(path)) == settled(start?.exact(path))
            }
            filesOfAnother = left.isEmpty ? nil : left
        }
    }

    /// A copy another device named in the manifest and this device's record of
    /// the file doesn't have. Kept only while the manifest names that copy.
    package struct NamedCopy: Codable, Equatable, Sendable {
        package var revision: String
        /// When this device first had something to send in its place, by its
        /// own clock. Nil for a copy not to be waited for: it was here once,
        /// or the wait ran out.
        package var since: Int64?
        /// When, with the wait's day gone, something was first to be sent over
        /// an older copy all the same. It is held a little longer from then.
        package var overdueSince: Int64?
        package init(revision: String, since: Int64?, overdueSince: Int64? = nil) {
            (self.revision, self.since, self.overdueSince) = (revision, since, overdueSince)
        }

        /// What is kept of the copy `named` at `now`, from what was. `had` is
        /// whether this device took or sent it before, and `over` the revision
        /// in the folder now, where that is known. A wait that has run out
        /// stays so, whatever the clock says later.
        ///
        /// The day can go by with Lamp closed, and iCloud bring the file only
        /// once it opens. So with the day gone the first send is held too, and
        /// one `namedCopyGrace` later isn't. That time is noted once, or a
        /// person who opens Lamp briefly would never send. A clock set back
        /// counts as time gone by, so no wait is stuck in the future.
        /// (`Verification/SyncMerge.lean`: `namedCopyWait`.)
        static func next(_ kept: Self?, named: String, over: String?, had: Bool, now: Int64) -> Self {
            guard !had, !LampSyncConditionalWrite.namesSameRevision(over, named) else {
                return .init(revision: named, since: nil)
            }
            guard let kept, LampSyncConditionalWrite.namesSameRevision(kept.revision, named) else {
                return .init(revision: named, since: now)
            }
            guard let since = kept.since else { return .init(revision: named, since: nil) }
            func isWithin(_ wait: Int64, of time: Int64) -> Bool { time.distance(to: now).magnitude < UInt(wait) }
            if let overdue = kept.overdueSince {
                return isWithin(LampSyncBundlePass.namedCopyGrace, of: overdue) ? kept : .init(revision: named, since: nil)
            }
            return isWithin(LampSyncBundlePass.namedCopyWait, of: since)
                ? kept : .init(revision: named, since: since, overdueSince: now)
        }
    }

    public var formatVersion = LampSyncFileRecords.currentFormatVersion
    public var sources: [String: Source] = [:]
    /// Absent in records written before downloads were stamped at the epoch.
    package var migratedInstalledModuleDates: Bool?

    public init() {}

    // MARK: - Reading

    public func record(_ path: String, in source: String) -> Record? {
        sources[source]?.files[path]
    }

    /// Which deck the server's copy of `revision` at `path` states, where the
    /// record certainly speaks for it. Nil where it is kept under another
    /// spelling, can be another account's, is of another copy, or where
    /// something sent since got no answer and can be there instead.
    package func deckStated(at path: String, revision: String?, in source: String) -> String? {
        guard let revision, let kept = sources[source], kept.speaks(for: path), let record = kept.files[path],
              record.unanswered?.isEmpty != false,
              LampSyncConditionalWrite.namesSameRevision(record.effectiveRevision, revision) else { return nil }
        return record.statedDeck
    }

    /// String lookup can find a canonical twin. Check the stored path too.
    package func agreedAtAnySource(_ path: String, digest: String) -> Bool {
        sources.values.contains { source in
            guard let index = source.files.index(forKey: path) else { return false }
            let (stored, record) = source.files[index]
            return LampExactID.same(stored, path) && record.uploadedDigest == digest
        }
    }

    /// Whether the server at `source` gave this device the file at `path`, or
    /// took it from here. Only then is a deletion there of the file here; any
    /// other is a different file under the same name, which stays. By the
    /// exact path, and not where the records there are another account's.
    ///
    /// Ask it of the records as they were before a pass began. The pass
    /// writes down what it exchanges as it goes.
    public func hasShared(_ path: String, in source: String) -> Bool {
        guard let index = sources.index(forKey: source), LampExactID.same(sources[index].key, source) else { return false }
        return sources[index].value.speaks(for: path) && sources[index].value.files[path]?.isShared == true
    }

    /// Every server known to have had the file at `path` from here, or to have
    /// given it: its source, and the account the records there are of.
    package func servers(holding path: String) -> [(source: String, account: String?)] {
        sources.filter { $0.value.speaks(for: path) }.map { ($0.key, $0.value.account) }
    }

    // MARK: - Whose they are

    /// A pass for `account` is to begin. Says whether the records must be
    /// saved before it touches anything, because they were another account's:
    /// from then on they are nobody's until a pass finishes (`endPass`). Saved
    /// in one file with the records themselves, neither can be lost alone.
    ///
    /// Where nobody has said whose they are, as after an update, this one is
    /// the only account known, and speaks for them from its first exchange.
    package mutating func beginPass(in source: String, as account: String?) -> Bool {
        guard let account else { return false }
        var kept = sources[source] ?? Source()
        guard !kept.files.isEmpty else {
            (kept.account, kept.isBegun, kept.isBetweenAccounts, kept.filesOfAnother) = (account, nil, nil, nil)
            sources[source] = kept
            return false
        }
        guard kept.isBetweenAccounts != true, !LampExactID.same(kept.account, account) else { return false }
        let isKnown = kept.account != nil
        (kept.account, kept.isBegun, kept.isBetweenAccounts) = isKnown ? (nil, nil, true) : (account, true, nil)
        sources[source] = kept
        return isKnown
    }

    /// A pass for `account` has finished, from the records as they were at its
    /// `start`. They are its own from now on, all but those of files it
    /// neither exchanged nor found on the server as the records have them, by
    /// its `manifest` or its `listing`. A pass cut off after sending a file
    /// leaves the manifest behind, and nothing need bring it up to date.
    ///
    /// One with no account to give leaves them whose they were.
    package mutating func endPass(
        in source: String, as account: String?, since start: Self, manifest: LampSyncLibraryManifest,
        listing: [String: String] = [:]
    ) {
        func isThere(_ record: Record?, at path: String) -> Bool {
            Self.names(manifest, record, at: path)
                || listing[path].map { LampSyncConditionalWrite.namesSameRevision(record?.effectiveRevision, $0) } == true
        }
        guard var kept = sources[source] else { return }
        let areItsOwn = kept.isBegun != true && LampExactID.same(kept.account, account)
        if kept.isBetweenAccounts != true, account == nil || areItsOwn {
            kept.filesOfAnother?.removeAll { path in isThere(kept.files[path], at: path) }
        } else {
            kept.filesOfAnother = kept.files.filter { !isThere($0.value, at: $0.key) }.map(\.key).sorted {
                LampExactID($0) < LampExactID($1)
            }
            (kept.account, kept.isBegun, kept.isBetweenAccounts) = (account, nil, nil)
        }
        kept.keepUntouched(since: start.sources[source])
        sources[source] = kept
    }

    /// As `endPass`, for one that stopped: only the files it exchanged are
    /// the account's now, if the records were its own. Where it sent and
    /// took nothing, as with no network, they are whose they were.
    /// (`Verification/SyncMerge.lean`: `recordsAtStop`.)
    package mutating func stopPass(in source: String, since start: Self) {
        guard var kept = sources[source] else { return }
        if let before = start.sources[source], !before.files.isEmpty, kept.files == before.files {
            (kept.account, kept.isBegun, kept.isBetweenAccounts, kept.filesOfAnother)
                = (before.account, before.isBegun, before.isBetweenAccounts, before.filesOfAnother)
        }
        kept.keepUntouched(since: start.sources[source])
        sources[source] = kept
    }

    private static func names(_ manifest: LampSyncLibraryManifest, _ record: Record?, at path: String) -> Bool {
        guard let entry = manifest.entry(at: path), entry.isMember, let revision = entry.revision else { return false }
        return LampSyncConditionalWrite.namesSameRevision(record?.effectiveRevision, revision)
    }

    /// Only the bytes can be recognised across sources. Never plan against
    /// a revision from a different provider.
    /// Outside a pass there is no active source. A record without a
    /// digest then leaves the change unproven unless we find a match.
    package func recordForDatingInstalledModule(_ path: String, in source: String?, digest: String) -> Record? {
        let active = source.flatMap { record(path, in: $0) }
        if active?.uploadedDigest == digest { return active }
        var unknown: Record?
        for other in sources.values {
            guard let candidate = other.files[path] else { continue }
            if candidate.uploadedDigest == digest { return candidate }
            if candidate.uploadedDigest == nil { unknown = candidate }
        }
        return source == nil ? unknown : active
    }

    /// Whether a file whose current digest is `digest` differs from what this
    /// client last uploaded. No record means "never uploaded from here", which
    /// is a change: the plan's job is then to download or merge, never to
    /// upload over a server copy this client has never seen.
    public func changedSinceUpload(_ path: String, in source: String, digest: String) -> Bool {
        guard let record = sources[source]?.files[path], let uploaded = record.uploadedDigest else { return true }
        return Self.changed(digest, sinceUploading: uploaded, unanswered: record.unanswered ?? [])
    }

    /// Bytes put back to the last upload are still a change where others were
    /// sent since with no answer: the server may hold those.
    /// (`Verification/SyncMerge.lean`: `changedSinceUpload`.)
    static func changed(_ digest: String, sinceUploading uploaded: String, unanswered: [String]) -> Bool {
        digest != uploaded || unanswered.contains { $0 != digest }
    }

    /// The revision recorded for each listed file of `source`: what a probe
    /// compares a listing with (`LampSyncFilePlan.remoteChanges`).
    public func listedRevisions(in source: String) -> [String: String] {
        var revisions: [String: String] = [:]
        for (path, record) in sources[source]?.files ?? [:] {
            guard LampSyncFolderLayout.kind(of: path)?.isListed == true,
                  let revision = record.effectiveRevision else { continue }
            revisions[path] = revision
        }
        return revisions
    }

    public func highlightModuleID(forSet setID: String, in source: String) -> String? {
        sources[source]?.highlightModuleIDsBySet[setID]
    }

    /// Every set's module ID for this source, so a caller can take a copy
    /// rather than hold these records while a pass is mutating them.
    public func highlightModuleIDs(in source: String) -> [String: String] {
        sources[source]?.highlightModuleIDsBySet ?? [:]
    }

    // MARK: - Writing

    /// A different peer may omit a different subset on its next write.
    /// Keep the marks for rows this file answered too.
    package mutating func rememberOffers(_ offers: [String: String], at path: String, in source: String) {
        guard !offers.isEmpty else { return }
        var record = sources[source, default: Source()].files[path] ?? Record()
        record.offered = (record.offered ?? [:]).merging(offers) { _, new in new }
        sources[source, default: Source()].files[path] = record
    }

    /// How many unanswered uploads of one file are remembered. The server
    /// holds the latest it took, and a pass that reaches it settles which.
    static let mostUnanswered = 50

    /// Records an upload about to be sent, before anything is known of it.
    public mutating func recordSending(_ path: String, in source: String, digest: String) {
        var record = sources[source, default: Source()].files[path] ?? Record()
        let earlier = (record.unanswered ?? []).filter { $0 != digest }
        record.unanswered = earlier.suffix(Self.mostUnanswered - 1) + [digest]
        sources[source, default: Source()].files[path] = record
    }

    /// Records a write the server took. `pending` until a bundle this client
    /// writes names the revision, at which point `confirmRecorded` moves it.
    public mutating func recordUpload(
        _ path: String,
        in source: String,
        digest: String,
        revision: String?
    ) {
        var record = sources[source, default: Source()].files[path] ?? Record()
        record.forgetStatedDeck(unlessStill: digest, at: revision)
        record.uploadedDigest = digest
        record.pendingRevision = revision
        record.unanswered = nil
        sources[source, default: Source()].files[path] = record
    }

    /// Records a copy taken from the server.
    ///
    /// `digest` is what was installed, and it is kept as this client's own:
    /// the local file now *is* those bytes, so there is nothing to send back.
    /// Cleared instead, as this used to do, the next pass finds no record of
    /// having sent the file, calls it changed, and publishes a module it has
    /// just finished downloading — a commentary going back up for nothing,
    /// and every other device reinstalling it.
    ///
    /// For an editable collection the re-export after a merge genuinely
    /// differs from what came down, so it is still published. The record only
    /// stops a file being sent back unaltered.
    public mutating func recordInstall(
        _ path: String,
        in source: String,
        revision: String?,
        digest: String? = nil
    ) {
        var record = sources[source, default: Source()].files[path] ?? Record()
        record.forgetStatedDeck(unlessStill: digest, at: revision)
        record.installedRevision = revision
        record.pendingRevision = nil
        record.uploadedDigest = digest
        record.unanswered = nil
        sources[source, default: Source()].files[path] = record
    }

    /// Notes which deck a file of these bytes states, where they are those of
    /// the copy agreed with the server. Any other file says nothing of it.
    package mutating func noteDeck(_ id: String, statedAt path: String, in source: String, digest: String) {
        guard sources[source]?.files[path]?.uploadedDigest == digest else { return }
        sources[source]?.files[path]?.statedDeck = id
    }

    /// Moves each pending revision into place, once a bundle this client wrote
    /// names it. A path whose pending revision has since moved on is left
    /// alone, so a write made after the bundle was built is not confirmed by it.
    public mutating func confirmRecorded(_ revisionsByPath: [String: String], in source: String) {
        for (path, revision) in revisionsByPath {
            guard var record = sources[source]?.files[path],
                  record.pendingRevision == revision else { continue }
            record.installedRevision = revision
            record.pendingRevision = nil
            sources[source]?.files[path] = record
        }
    }

    /// The same of every write a `manifest` names: one a pass sent before it
    /// was cut off is named by the next to find it there, on any device.
    /// Left pending, it would never count as shared, and a deletion made
    /// elsewhere would not reach it here. Not one that is another account's:
    /// this manifest is of other files, whatever revisions they have.
    mutating func confirmNamed(by manifest: LampSyncLibraryManifest, in source: String) {
        for (path, record) in sources[source]?.files ?? [:] {
            guard sources[source]?.speaks(for: path) == true,
                  let pending = record.pendingRevision, let entry = manifest.entry(at: path), entry.isMember,
                  LampExactID.same(entry.path, path), LampSyncConditionalWrite.namesSameRevision(entry.revision, pending) else { continue }
            confirmRecorded([path: pending], in: source)
        }
    }

    /// With which copies of it were here, or a library that has lost them could
    /// still say it has what they held.
    public mutating func forget(_ path: String, in source: String) {
        guard var kept = sources[source] else { return }
        kept.files[path] = nil
        kept.copiesHad?[path] = nil
        kept.namedCopies?[path] = nil
        if kept.copiesHad?.isEmpty == true { kept.copiesHad = nil }
        if kept.namedCopies?.isEmpty == true { kept.namedCopies = nil }
        sources[source] = kept
    }

    /// A removed module has no agreed local copy left. Any source's
    /// digest would otherwise hide a later choice of the same bytes.
    mutating func forgetRemovedModule(_ path: String) {
        for source in Array(sources.keys) { forget(path, in: source) }
    }

    public mutating func setHighlightModuleID(
        _ moduleID: String,
        forSet setID: String,
        in source: String
    ) {
        sources[source, default: Source()].highlightModuleIDsBySet[setID] = moduleID
    }

    /// Fills in highlight module IDs this source has no record of, from the
    /// mapping the Mac kept in `UserDefaults` before these records existed.
    /// Only absent entries, so it can never overwrite what a pass has learned
    /// from the server — and seeding matters rather than being tidy: an
    /// unseeded Mac mints fresh module IDs and duplicates every highlight
    /// module it already published.
    public mutating func seedHighlightModuleIDs(
        _ legacy: [String: String],
        in source: String
    ) {
        var mapping = sources[source, default: Source()].highlightModuleIDsBySet
        for (setID, moduleID) in legacy where mapping[setID] == nil {
            mapping[setID] = moduleID
        }
        sources[source, default: Source()].highlightModuleIDsBySet = mapping
    }

    /// Everything this Mac remembers about one source, discarded. A provider
    /// change rather than a repair: the revisions are in the old provider's
    /// namespace and mean nothing in the new one.
    public mutating func removeSource(_ source: String) {
        sources[source] = nil
    }

    // MARK: - Storage

    public static func url(inLibraryAt libraryRoot: URL) -> URL {
        libraryRoot.appendingPathComponent(filename)
    }

    /// Reads the records, or starts fresh. Unreadable or newer-format records
    /// start fresh rather than throwing: every record here can be rebuilt by
    /// a pass that compares with the server, so losing them costs one
    /// re-comparison, and refusing to sync would cost rather more.
    public static func load(
        fromLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> LampSyncFileRecords {
        readIfAvailable(fromLibraryAt: libraryRoot, fileManager: fileManager) ?? LampSyncFileRecords()
    }

    /// Returns nil only when the records file is absent. A saved empty
    /// history returns records. An unreadable file, a link or a newer
    /// format throws so recovery can leave the existing file alone.
    public static func readIfPresent(
        fromLibraryAt libraryRoot: URL, fileManager: FileManager = .default
    ) throws -> LampSyncFileRecords? {
        let url = url(inLibraryAt: libraryRoot)
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fileManager.attributesOfItem(atPath: url.path)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return nil
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        let records = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard records.formatVersion <= currentFormatVersion else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return records.atFormatFourPaths()
    }

    /// An empty history is evidence of a new path only if we could read it.
    package static func readIfAvailable(
        fromLibraryAt libraryRoot: URL, fileManager: FileManager
    ) -> LampSyncFileRecords? {
        try? readIfPresent(fromLibraryAt: libraryRoot, fileManager: fileManager)
    }

    /// These records with any kept at bundle format 3's writing paths carried
    /// to format 4's. What this client last uploaded is the same bytes at the
    /// new path, so its digest goes with it, and a change made here since is
    /// still told from one made elsewhere (`fetchedForMerge`). Its revisions
    /// were the old path's, and stay behind. A record already at the new
    /// path is kept as it is.
    package func atFormatFourPaths() -> Self {
        var moved = self
        for (source, records) in sources {
            for (path, record) in records.files {
                guard let target = LampSyncFolderLayout.formatFourPath(ofFormatThree: path), target != path
                else { continue }
                moved.sources[source]?.files[path] = nil
                if moved.sources[source]?.files[target] == nil {
                    moved.sources[source]?.files[target] = Record(uploadedDigest: record.uploadedDigest)
                }
            }
        }
        return moved
    }

    public func save(
        toLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(
            to: Self.url(inLibraryAt: libraryRoot), options: .atomic
        )
    }
}

public extension LampSyncFileRecords {
    /// The sync source string for a provider, matching the one the preference
    /// ledger already uses so both are scoped the same way.
    static func webDAVSource(_ endpoint: URL) -> String { "webdav:\(endpoint.absoluteString)" }

    static func folderSource(_ folder: URL) -> String {
        "folder:\(folder.standardizedFileURL.path)"
    }

    /// One file's state, in the form `LampSyncFilePlan.plan` reads.
    func local(
        _ path: String,
        in source: String,
        digest: String,
        savedAt: Int64?
    ) -> LampSyncFilePlan.Local {
        LampSyncFilePlan.Local(
            path: path,
            changedSinceUpload: changedSinceUpload(path, in: source, digest: digest),
            lastRevision: record(path, in: source)?.effectiveRevision,
            savedAt: savedAt
        )
    }
}
