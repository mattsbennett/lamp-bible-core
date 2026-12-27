import Foundation
import LampModuleKit
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What sync last saw of a workspace's own files, and which have been deleted
/// or added since, so that a deletion reaches other devices instead of being undone
/// by their copies. Times are milliseconds since 1970.
///
/// An inventory can discover a document deletion or a source attachment.
/// Only explicit removal deletes a source.
///
/// Keys are Swift strings. Canonically equivalent names share a key even
/// on filesystems that can store both spellings.
public struct LampWorkspaceFileLedger: Codable, Equatable {
    public static let portableFilename = LampWritingWorkspaceLayout.removedFilesFilename
    private static let localFilename = "sync-files.json"

    // Synchronous module cleanup can unlink untracked documents. Exclude
    // it from the first sight of a document through saving its baseline.
    // To avoid deadlock, never call out to an actor, callback or another lock-taking path while holding this lock.
    static let documentInventories = FileLocks()

    var formatVersion = 1
    /// Files known to be present after the last sync, with their modification times.
    public var synced: [String: Int64]?
    /// A pass can land documents even when it cannot list the workspace.
    /// Those documents have a baseline, but the first inventory is still due.
    private var partialBaseline = false
    /// A deletion received from elsewhere says nothing about whether this
    /// Mac's first sight of the file is a return. Only a removal here does.
    private var removedBeforeInventory: Set<String> = []
    public var deletedAt: [String: Int64] = [:]
    /// When context files appeared here. Context files are links to shared
    /// objects whose modification times are those of whichever copy came
    /// first, so a file added again could look older than its own deletion.
    public var presentSince: [String: Int64] = [:]
    /// What this reader has done to each source, by key: let it go to the
    /// server, or asked for it back. One act per path, or none.
    ///
    /// **Local only** — it is not in `Portable`, because it is this device's
    /// housekeeping and no other device's business. Whether the file is
    /// *here* is never stored: it is observed, every time, from the disk.
    /// The act for each path and the file's presence together determine
    /// what the feature shows or withholds.
    ///
    /// This replaced a set of offloaded keys and a dictionary of fetch times
    /// whose value meant "asked at" until the file arrived and "landed at"
    /// after. Four review rounds found defects in that pair, nearly all of
    /// one shape: two representations that had to agree and did not. A key
    /// cannot be both offloaded and wanted now, because it holds one value.
    ///
    /// Each act is recorded because absence alone cannot establish intent.
    /// Withholding every absent source looked equivalent and is not: it
    /// cannot tell a file this device offloaded from one it has never seen, so a
    /// new device withheld every source in the library and could never fetch
    /// one. Absence is not a fact about intent.
    public var acts: [String: SourceAct] = [:]

    /// When each context file was first seen **here**, by this device — attached
    /// here, or installed by a pass. Local only, like `acts`.
    ///
    /// Kept apart from `presentSince`, which is portable and settles
    /// deletions across devices: an arrival here is this device's fact, and
    /// stamping the shared one on every download would move when other devices
    /// judge a deletion to have happened. It is what the sweep's grace runs
    /// from. A pass installs a source *between* the gather's note and the
    /// record of what is now present, so the gather never sees it arrive —
    /// both places stamp this.
    public var arrivedAt: [String: Int64] = [:]

    /// The quarantine marker each offloaded source carried, kept while it is
    /// away and put back when it is downloaded. Local only.
    ///
    /// No store carries extended attributes, so a source downloaded from the
    /// server comes back without the mark macOS uses to treat a file as having
    /// come from outside. For a document that changes nothing; for a script
    /// attached as a source, which an agent in the workspace might run, it
    /// would turn a file macOS checks into one it does not. Keeping the mark
    /// is cheaper than keeping every downloaded PDF on disk.
    public var quarantine: [String: String] = [:]

    /// The digest of each source as it left, so the copy that comes back can
    /// be told from another: the quarantine mark goes only onto the same
    /// bytes, and a copy that differs is reported.
    public var offloadedDigest: [String: String] = [:]

    /// What a pass found about sources that came back, for the next look at
    /// the ledgers to say and clear: `changed` where the copy that came back
    /// is not the one that left, `unmarked` where its quarantine would not
    /// take. Nothing is deleted for either.
    var returnNotices: [String: ReturnNotice] = [:]

    enum ReturnNotice: String, Codable, Sendable { case changed, unmarked }

    /// Sources away from this device that the server's manifest neither counts
    /// nor records the deletion of — a tombstone expired, or an older
    /// manifest restored. Drawn as no longer on the server for the reader to
    /// remove from the list. Absence alone never clears the entry.
    public var unaccounted: Set<String> = []

    /// Which file a request to offload was made about, as its place on disk
    /// (`device:inode`). A file attached later at the same path — the first
    /// one deleted in Finder and another dropped in under its name, between
    /// two passes or before the first — is not the one the reader chose, and
    /// carrying the request over to it would send away a file nobody asked
    /// about. Absent for a request from before this was kept.
    public var leavingFile: [String: String] = [:]

    public static func place(of identity: LampFileIdentity) -> String {
        "\(identity.device):\(identity.inode)"
    }

    public enum SourceAct: String, Codable, Equatable, Sendable {
        /// The reader asked for this source to go back to the server. Its
        /// file is still here: the offload happens after the next sync
        /// finishes, alongside the inactivity sweep, so that every deletion
        /// happens at one moment, with a fresh look at the server and nothing
        /// else running. The only act a present file keeps.
        case leaving
        /// This device let the file go; the server keeps it. Withheld while no
        /// file is here.
        case offloaded
        /// The reader asked for it back. Not withheld, so a pass fetches it;
        /// drawn as on its way until it arrives.
        case wanted
    }

    /// Decoded field by field, because a ledger written before a field
    /// existed must still be read.
    ///
    /// Swift's synthesized `Decodable` demands every key, default value or
    /// not, and `load` answers a *fresh* ledger when decoding throws — so
    /// adding `offloaded` silently discarded every `sync-files.json` on
    /// disk, losing what each workspace had last synced. A file removed
    /// before the next pass would then have come back. Each field is
    /// optional here so the next one added cannot do it again.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try container.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        synced = try container.decodeIfPresent([String: Int64].self, forKey: .synced)
        partialBaseline = try container.decodeIfPresent(Bool.self, forKey: .partialBaseline) ?? false
        deletedAt = try container.decodeIfPresent(
            [String: Int64].self, forKey: .deletedAt
        ) ?? [:]
        // Older importers always took inventory before merging deletions.
        if synced == nil || partialBaseline {
            removedBeforeInventory = try container.decodeIfPresent(
                Set<String>.self, forKey: .removedBeforeInventory
            ) ?? Set(deletedAt.keys.filter(Self.isContextKey))
        }
        presentSince = try container.decodeIfPresent(
            [String: Int64].self, forKey: .presentSince
        ) ?? [:]
        acts = try container.decodeIfPresent(
            [String: SourceAct].self, forKey: .acts
        ) ?? [:]
        arrivedAt = try container.decodeIfPresent(
            [String: Int64].self, forKey: .arrivedAt
        ) ?? [:]
        quarantine = try container.decodeIfPresent(
            [String: String].self, forKey: .quarantine
        ) ?? [:]
        leavingFile = try container.decodeIfPresent(
            [String: String].self, forKey: .leavingFile
        ) ?? [:]
        offloadedDigest = try container.decodeIfPresent(
            [String: String].self, forKey: .offloadedDigest
        ) ?? [:]
        returnNotices = try container.decodeIfPresent(
            [String: ReturnNotice].self, forKey: .returnNotices
        ) ?? [:]
        unaccounted = try container.decodeIfPresent(
            Set<String>.self, forKey: .unaccounted
        ) ?? []
    }

    public init() {}

    public struct Portable: Codable, Equatable {
        var formatVersion = 1
        var deletedAt: [String: Int64]
        var presentSince: [String: Int64]

        @LampWritingWorkspaceFiles
        public func write(to url: URL) throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(self).write(to: url, options: .atomic)
        }
    }

    /// In NFC, as core names a document: macOS can hand a name back
    /// decomposed, and one name spelled two ways is one file.
    public static func documentKey(_ filename: String) -> String {
        "Documents/" + filename.precomposedStringWithCanonicalMapping
    }

    /// A key as `documentKey` now spells it. A ledger written before that
    /// can hold a document's key decomposed. Keep the original Character
    /// boundary here only. Normalizing a legacy name whose first mark
    /// joined the slash would change the bytes of a stored key.
    public static func normalized(_ key: String) -> String {
        key.hasPrefix("Documents/") ? documentKey(String(key.dropFirst("Documents/".count))) : key
    }
    public static func contextKey(_ relativePath: String) -> String { "Context/" + relativePath }

    /// Date a return past the deletion even on a slow clock. Local offload
    /// grace still starts when we saw the file. At the maximum timestamp
    /// no attachment can win, so leave the portable stamp alone.
    private mutating func recordAttachment(_ key: String, at time: Int64) {
        arrivedAt[key] = time
        var stamp = max(time, presentSince[key] ?? .min)
        if let deletion = deletedAt[key] {
            guard deletion < .max else { return }
            stamp = max(stamp, deletion + 1)
        }
        presentSince[key] = stamp
    }

    /// Dates sources as they are attached. Left to the next listing, one in a
    /// folder never listed gets no date, and its file's own can be years old:
    /// an earlier removal of another source of its name would then take it.
    mutating func noteAttached(_ keys: some Sequence<String>) {
        let now = LampLibrary.nowMilliseconds()
        for key in keys where Self.isContextKey(key) { recordAttachment(key, at: now) }
    }

    /// The same of a source placed at `relativePath` by other means than
    /// `LampWorkspaceContextFileStore.addContextItem`.
    public mutating func noteAttached(at relativePath: String) { noteAttached([Self.contextKey(relativePath)]) }

    /// Dates a fetched source by when the server's copy was `written`, where
    /// that was after the removal the list names. It is another one put at the
    /// same path since, and an earlier removal at another server isn't of it.
    mutating func noteWritten(_ key: String, at written: Int64) {
        guard isDeleted(key, modified: .min), let deletion = deletedAt[key], written > deletion else { return }
        presentSince[key] = written
    }

    /// Dates a source kept here past a tombstone the server has for it, as
    /// one attached again. False where no date could be later.
    mutating func keepSource(_ key: String, past deletion: Int64) -> Bool {
        guard deletion < .max else { return false }
        presentSince[key] = max(presentSince[key] ?? .min, deletion + 1)
        return true
    }

    /// Record an explicit removal and return its time for the manifest queue.
    @discardableResult
    public mutating func recordDeletion(of key: String, now: Date = Date()) -> Int64 {
        let key = Self.normalized(key)
        var deletion = max(deletedAt[key] ?? .min, Self.milliseconds(now))
        if Self.isContextKey(key) {
            // A reattachment can be ahead of this clock. Cover it on
            // removal too, or an older backup can put it right back.
            deletion = max(deletion, presentSince[key] ?? .min)
            if synced == nil || partialBaseline { removedBeforeInventory.insert(key) }
        }
        deletedAt[key] = deletion
        synced?[key] = nil
        presentSince[key] = nil
        // Neither on the server for this device nor on its way here.
        acts[key] = nil
        quarantine[key] = nil
        offloadedDigest[key] = nil
        return deletion
    }

    /// This device lets a source go. Noted before the file is unlinked, so a
    /// crash between the two reads as "offloaded, and still here" — which the
    /// next gather clears, because the file is present — rather than as a
    /// file gone and unrecorded.
    ///
    /// Returns what the last sync recorded for the key, so a caller whose
    /// unlink then fails can put it back.
    @discardableResult
    public mutating func noteOffloaded(_ key: String) -> Int64? {
        let key = Self.normalized(key)
        let baseline = synced?[key]
        acts[key] = .offloaded
        synced?[key] = nil
        return baseline
    }

    /// The reader asked for a source back.
    public mutating func noteWanted(_ key: String) {
        acts[key] = .wanted
    }

    /// The reader asked for a source to go back to the server, after the
    /// next sync.
    public mutating func noteLeaving(_ key: String, file: String? = nil) {
        acts[key] = .leaving
        leavingFile[key] = file
    }

    /// Whatever this device had done to the source no longer applies: it
    /// stayed, or another device deleted it, or the server no longer counts
    /// it. Neither "on the server" nor "on its way".
    ///
    /// `baseline`, where given, is what the last sync had recorded before an
    /// offload that did not go through; it is put back so the attempt leaves
    /// nothing behind.
    public mutating func forgetAct(_ key: String, restoring baseline: Int64? = nil) {
        let key = Self.normalized(key)
        acts[key] = nil
        quarantine[key] = nil
        offloadedDigest[key] = nil
        if let baseline { synced?[key] = baseline }
    }

    /// The context paths holding `act`, relative to the context directory.
    func contextPaths(withAct act: SourceAct) -> [String] {
        contextActs().filter { $0.value == act }.keys.sorted()
    }

    /// Every context path this device has done anything to, with what.
    public func contextActs() -> [String: SourceAct] {
        var paths: [String: SourceAct] = [:]
        for (key, act) in acts {
            guard let path = Self.contextPath(forKey: key), !path.isEmpty else { continue }
            paths[path] = act
        }
        return paths
    }

    public static func contextPath(forKey key: String) -> String? {
        LampPath.removingPrefix("Context/", from: key)
    }

    /// A literal file on disk cannot settle an act whose key is malformed.
    static func validSourcePath(forKey key: String) -> String? {
        guard let path = contextPath(forKey: key),
              !path.unicodeScalars.contains(where: { $0 == "\\" || $0 == "\0" }),
              LampPath.components(path, omittingEmptySubsequences: false).allSatisfy({
                  !$0.isEmpty && $0.unicodeScalars.first != "."
              })
        else { return nil }
        return path
    }

    public static func documentName(forKey key: String) -> String? {
        LampPath.removingPrefix("Documents/", from: key)
    }

    public static func isContextKey(_ key: String) -> Bool { key.utf8.starts(with: "Context/".utf8) }
    public static func isDocumentKey(_ key: String) -> Bool { key.utf8.starts(with: "Documents/".utf8) }

    /// Whether a source arrived here recently enough to be left alone.
    ///
    /// The sweep's grace, by **arrival**, however the file came: a download
    /// the reader asked for, an attachment, another device's copy. Not by when
    /// anything was asked for — a download that took longer than the grace
    /// itself arrived already expired — and not by any of the writing's
    /// activity clocks, none of which an attachment moves: a PDF attached to
    /// a six-month-old writing, in preparation for working on it, was
    /// otherwise offloaded two passes later.
    ///
    /// Read from `arrivedAt`, which both the gather and a pass's import
    /// stamp; `synced[key] == nil` covers anything neither has recorded yet.
    public func isNewHere(_ key: String, now: Date, grace: TimeInterval) -> Bool {
        let key = Self.normalized(key)
        guard let synced, synced[key] != nil else { return true }
        guard let arrived = arrivedAt[key] else { return false }
        return arrived >= Self.milliseconds(now.addingTimeInterval(-grace))
    }

    public static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000).rounded(.down))
    }

    public var isEmpty: Bool { deletedAt.isEmpty && presentSince.isEmpty }
    public var portable: Portable { Portable(deletedAt: deletedAt, presentSince: presentSince) }

    public static func load(in workspace: URL) -> LampWorkspaceFileLedger {
        guard let data = try? Data(contentsOf: url(in: workspace)),
              let ledger = try? JSONDecoder().decode(LampWorkspaceFileLedger.self, from: data)
        else { return LampWorkspaceFileLedger() }
        return ledger
    }

    /// The ledger, or nil where one is there and could not be read.
    ///
    /// `load` answers a fresh ledger for both "no ledger yet" and "a ledger
    /// that would not read", which is right for a pass — there is nothing to
    /// carry forward either way. It is wrong for the lock on where sync
    /// points: a ledger that would not read may be holding the last offload,
    /// and reading it as empty would lift the lock while the only copy sat on
    /// the server.
    ///
    /// "No ledger" only where reading it says the file does not exist.
    /// Asking `fileExists` first answered false for a ledger in a folder Lamp
    /// had lost permission to search — and an empty ledger then.
    public static func loadIfReadable(in workspace: URL) -> LampWorkspaceFileLedger? {
        let data: Data
        do {
            data = try Data(contentsOf: url(in: workspace))
        } catch {
            #if canImport(Darwin)
            if (error as? CocoaError)?.code == .fileReadNoSuchFile {
                return LampWorkspaceFileLedger()
            }
            #else
            // Foundation can report a generic read error for a missing path.
            // Confirm ENOENT without mistaking an inaccessible path for absence.
            var info = stat()
            if fstatat(AT_FDCWD, url(in: workspace).path, &info, 0) != 0, errno == ENOENT {
                return LampWorkspaceFileLedger()
            }
            #endif
            return nil
        }
        return try? JSONDecoder().decode(LampWorkspaceFileLedger.self, from: data)
    }

    /// Nil too for one of a later Lamp's, which can say more than is read.
    static func loadIfUnderstood(in workspace: URL) -> LampWorkspaceFileLedger? {
        loadIfReadable(in: workspace).flatMap { $0.formatVersion == 1 ? $0 : nil }
    }

    public struct UnreadableLedger: LocalizedError {
        public init() {}

        public var errorDescription: String? {
            "This writing's sync record could not be read, so Lamp left it alone rather than write over it."
        }
    }

    @LampWritingWorkspaceFiles
    public func save(in workspace: URL) throws {
        try save(in: workspace, onlyIfChanged: false)
    }

    @LampWritingWorkspaceFiles
    func save(in workspace: URL, onlyIfChanged: Bool) throws {
        let destination = Self.url(in: workspace)
        // Never over one that is there and will not read: it may hold the
        // last offload, and the lock on where sync points depends on it
        // reading as unknown. Every mutation goes through here, so the button
        // that would have written a fresh ledger over it now fails instead.
        guard let previous = Self.loadIfReadable(in: workspace) else { throw UnreadableLedger() }
        // A binding outlives nothing but its request. What is kept about a
        // source that left goes when a copy is checked (`checkReturns`), or
        // with the source (`forgetAct`, `recordDeletion`) — not with the act,
        // which a gather answers before an interrupted import's copy has
        // been checked.
        var saved = self
        saved.leavingFile = leavingFile.filter { acts[$0.key] == .leaving }
        saved.unaccounted = unaccounted.filter { acts[$0] == .offloaded || acts[$0] == .wanted }
        // Replacing an unchanged ledger invalidates the workspace inventory.
        // Sets can encode in a different order even when nothing changed.
        if onlyIfChanged && saved == previous { return }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(saved).write(to: destination, options: .atomic)
    }

    public static func portable(in url: URL) -> Portable? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Portable.self, from: data)
    }

    static func url(in workspace: URL) -> URL {
        LampAgentChatTranscriptStore.directory(in: workspace).appendingPathComponent(localFilename)
    }

    /// Keep the full metadata baseline, but verify a source before clearing its act.
    @discardableResult
    public mutating func noteChanges(in workspace: URL, fileManager: FileManager = .default) throws -> [String] {
        let files = try LampWorkspaceSources.workspaceFiles(in: workspace, fileManager: fileManager)
        return noteChanges(present: files.mapValues(\.modified), in: workspace, fileManager: fileManager)
    }

    /// A filtered file list can omit a link, an unreadable entry or a
    /// name the layout no longer supports. Keep its last known date until
    /// an unfiltered directory listing confirms the document is gone.
    /// Compare names as ledger keys, including decomposed names on Linux.
    private func retainingUnresolvedDocuments(
        in present: [String: Int64], workspace: URL?, fileManager: FileManager
    ) -> [String: Int64] {
        var baseline = present
        lazy var names: Set<String>? = {
            guard let workspace, LampWorkspaceSources.isSafeDirectory(workspace),
                  let entries = try? fileManager.contentsOfDirectory(atPath: workspace.path)
            else { return nil }
            return Set(entries)
        }()
        for (key, modified) in synced ?? [:] where present[key] == nil && !Self.isContextKey(key) {
            // Also ask the volume about the stored spelling. A differently
            // cased directory entry can still resolve to this file.
            var info = stat()
            if let workspace, let name = Self.documentName(forKey: key),
               LampWritingWorkspaceLayout.isDocumentName(name),
               names?.contains(name) == false,
               lstat(workspace.appendingPathComponent(name).path, &info) != 0, errno == ENOENT {
                continue
            }
            baseline[key] = modified
        }
        return baseline
    }

    /// Metadata alone can establish a baseline, but it cannot answer an
    /// offload or confirm a document's absence.
    @discardableResult
    public mutating func noteChanges(
        present: [String: Int64], in workspace: URL? = nil, fileManager: FileManager = .default,
        now: Date = Date()
    ) -> [String] {
        let present = retainingUnresolvedDocuments(
            in: Dictionary(present.map { (Self.normalized($0.key), $0.value) }, uniquingKeysWith: max),
            workspace: workspace, fileManager: fileManager
        )
        let time = Self.milliseconds(now)
        reconcileActs(present: present, in: workspace, fileManager: fileManager)
        let firstInventory = self.synced == nil || partialBaseline
        let recorded = self.synced ?? [:]
        let synced = Dictionary(recorded.map { (Self.normalized($0.key), $0.value) }, uniquingKeysWith: max)
        var deleted: [String] = []
        for (key, modified) in synced where present[key] == nil {
            // **A missing context file is not a deletion.** Absence is not a
            // fact about intent: a source may be gone because the reader
            // removed it, because this device offloaded it to free space, or
            // because something in the workspace tidied up — and inferring
            // "delete it everywhere" from any of those is how a reader loses
            // an 86 MB source they never meant to touch. Only the code
            // that did the removing can say why.
            //
            // So a context deletion is recorded by the act that makes it
            // (`WorkspaceContextFileStore.deleteContextFile`), and a context
            // file that is merely absent is left to the gather, which
            // withholds it: present on the server, absent here, fetched when
            // asked for. A document keeps the old behaviour — its deletion
            // covers the last version this device had, so a later edit made
            // elsewhere survives it.
            guard Self.isDocumentKey(key) else { continue }
            deletedAt[key] = max(deletedAt[key] ?? .min, modified)
            deleted.append(key)
        }
        for key in present.keys where synced[key] == nil && Self.isContextKey(key) {
            // Only a removal here proves a return on the first listing.
            // Other files may predate a deletion received from elsewhere.
            if firstInventory && !removedBeforeInventory.contains(key) {
                if arrivedAt[key] == nil { arrivedAt[key] = time }
            } else {
                recordAttachment(key, at: time)
            }
        }
        removedBeforeInventory.removeAll()
        partialBaseline = false
        self.synced = present
        return deleted
    }

    private mutating func reconcileActs(
        present: [String: Int64], in workspace: URL?, fileManager: FileManager
    ) {
        // A readable file answers whatever was done to its path — an offload whose
        // unlink never happened, a download that has landed — except a
        // request to offload it, which is about a file that is here.
        for (key, act) in acts where act != .leaving && present[key] != nil {
            guard let workspace, let path = Self.contextPath(forKey: key),
                  LampWorkspaceSources.isReadableSource(path, in: workspace, fileManager: fileManager)
            else { continue }
            acts[key] = nil
        }
        // And a request to offload a file that has since gone goes with it:
        // a file attached later at that path is another file, which nobody
        // asked to send away. Any such request, synced or not — one made
        // about a file attached since the last pass has no synced entry. An
        // offload notes `.offloaded` before it unlinks, so its own removal
        // never reads as this. A file replaced between two passes is caught
        // by `leavingFile` instead.
        for (key, act) in acts
        where act == .leaving && Self.isContextKey(key) && present[Self.normalized(key)] == nil {
            acts[key] = nil
        }
    }

    /// A document a pass put here or removed, as the last sync's: a removal
    /// a pass carried out is not this device's own deletion, and a document a
    /// pass brought is one whose removal later is.
    public mutating func noteSynced(_ key: String, modified: Int64?) {
        // Even if the first listing failed, the pass knows the document it installed.
        if synced == nil, modified != nil {
            partialBaseline = true
            synced = [:]
        }
        synced?[key] = modified
    }

    /// Puts back the quarantine of every source here that left with one, and
    /// forgets those that went back. One that will not take stays, to be
    /// tried after the next pass.
    /// Checks each source that has come back against what left: the same
    /// bytes get their quarantine mark back; a different copy is said, and
    /// marked with nothing — the mark was about the file that left, not
    /// about whatever now has its name. Neither case deletes anything: a
    /// missing mark is a thing to say, not a reason to throw away a file the
    /// reader may have put there.
    ///
    /// What left is kept until a copy at the path has been checked, whenever
    /// that is: on the import that brought it, or — where that import failed
    /// after writing it — at the next gather, before the act is answered. A
    /// copy that differs is said only by the import, which knows it came from
    /// the server; at a gather it may be a file the reader put there, and its
    /// entries are simply dropped.
    @LampWritingWorkspaceFiles
    public mutating func checkReturns(inContextOf workspace: URL, sayChanged: Bool) {
        let context = workspace.appendingPathComponent("context", isDirectory: true)
        for (key, left) in offloadedDigest {
            guard let path = Self.contextPath(forKey: key) else { continue }
            guard LampWorkspaceSources.isReadableSource(path, in: workspace) else { continue }
            let file = context.appendingPathComponent(path)
            guard let digest = try? LampSyncContentRevision.digest(forFileAt: file) else { continue }
            defer {
                offloadedDigest[key] = nil
                quarantine[key] = nil
            }
            guard digest == left else {
                if sayChanged { returnNotices[key] = .changed }
                continue
            }
            #if canImport(Darwin)
            guard let mark = quarantine[key] else { continue }
            // After consolidation, which may have swapped the download for a
            // link to an object already in the store: a mark set before it
            // would be on a copy that no longer exists. The object is
            // read-only, and macOS will not write an attribute to a file this
            // process cannot write, so the owner's write bit is lifted for the
            // one call and put back.
            var info = stat()
            guard lstat(file.path, &info) == 0 else { continue }
            // One inode can be more than this source: consolidation links
            // identical files to one stored object, which is the object's
            // link and this path's — two — and any more are other sources.
            // Marking a shared inode marks them all, so where they already
            // carry something else, or nothing, this one goes unmarked and
            // is said.
            if info.st_nlink > 2, Self.quarantineMark(of: file) != mark {
                returnNotices[key] = .unmarked
                continue
            }
            let mode = info.st_mode & 0o7777
            let lifted = mode & S_IWUSR == 0
            if lifted { chmod(file.path, mode | S_IWUSR) }
            let set = Data(mark.utf8).withUnsafeBytes {
                setxattr(file.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
            }
            if lifted { chmod(file.path, mode) }
            if set != 0 { returnNotices[key] = .unmarked }
            #else
            // This device cannot restore an Apple quarantine mark.
            if quarantine[key] != nil { returnNotices[key] = .unmarked }
            #endif
        }
    }

    static func quarantineMark(of file: URL) -> String? {
        #if canImport(Darwin)
        let size = getxattr(file.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var value = [UInt8](repeating: 0, count: size)
        guard getxattr(file.path, "com.apple.quarantine", &value, size, 0, XATTR_NOFOLLOW) == size
        else { return nil }
        return String(decoding: value, as: UTF8.self)
        #else
        return nil
        #endif
    }

    public mutating func recordSynced(
        _ present: [String: Int64], in workspace: URL? = nil, fileManager: FileManager = .default,
        now: Date = Date()
    ) {
        reconcileActs(present: present, in: workspace, fileManager: fileManager)
        // What the pass has just installed arrives here now. It went in
        // after the gather's note and goes into `synced` here, so nothing
        // else would ever see it arrive — and without this a source
        // downloaded into a closed, idle writing reads as settled and the
        // sweep can take it straight back.
        let time = Self.milliseconds(now)
        let before = synced ?? [:]
        for key in present.keys where before[key] == nil && Self.isContextKey(key) {
            arrivedAt[key] = time
        }
        partialBaseline = false
        removedBeforeInventory.removeAll()
        synced = retainingUnresolvedDocuments(in: present, workspace: workspace, fileManager: fileManager)
    }

    public mutating func merge(_ portable: Portable?) {
        guard let portable else { return }
        deletedAt.merge(portable.deletedAt) { max($0, $1) }
        presentSince.merge(portable.presentSince) { max($0, $1) }
    }

    public func isDeleted(_ key: String, modified: Int64) -> Bool {
        guard let deleted = deletedAt[key] else { return false }
        return deleted >= max(modified, presentSince[key] ?? .min)
    }

    /// Whether a person removed the source that a server has a tombstone for.
    ///
    /// The list alone doesn't say it was deleted there: one list goes to every
    /// server this device uses, and it can be there before the tombstone is.
    /// Nor is every tombstone a person's. A removal is dated alike in both, so a
    /// tombstone later than the list's was made in clearing up. A source here
    /// `since` after the tombstone is another one. (`removalIsNamed`.)
    static func namesRemoval(listed: Int64?, tombstone: Int64?, since: Int64) -> Bool {
        guard let listed, let tombstone else { return false }
        return since <= tombstone && tombstone <= listed
    }

    func namesRemoval(of key: String, tombstone: Int64?, since: Int64) -> Bool {
        Self.namesRemoval(listed: deletedAt[key], tombstone: tombstone, since: since)
    }

    /// Whether this workspace held the document at the last sync. Read on
    /// the workspace's owner.
    @LampWritingWorkspaceFiles
    static func lastSyncHeld(document name: String, in workspace: URL) -> Bool {
        let key = LampWorkspaceFileLedger.documentKey(name)
        return LampWorkspaceFileLedger.load(in: workspace).synced.map { synced in
            synced.keys.contains { LampWorkspaceFileLedger.normalized($0) == key }
        } == true
    }

    /// Noted in the workspace's ledger, on its owner, so a source asked for
    /// back at the same moment is not written over. Use the modification
    /// date the pass read as it left the file, or nil if it removed the
    /// file. A ledger that cannot be written leaves the next comparison
    /// to find the change.
    @LampWritingWorkspaceFiles
    static func didSync(
        document name: String, in workspace: URL, modified: Date?, fileManager: FileManager
    ) {
        var ledger = LampWorkspaceFileLedger.load(in: workspace)
        // A workspace a pass has just made has no baseline yet, and with
        // none a document removed before the next export would never be
        // seen to go: the first comparison only records what is there.
        if ledger.synced == nil {
            _ = try? ledger.noteChanges(in: workspace, fileManager: fileManager)
        }
        ledger.noteSynced(
            LampWorkspaceFileLedger.documentKey(name),
            modified: modified.map(LampWorkspaceFileLedger.milliseconds)
        )
        try? ledger.save(in: workspace)
    }
}
