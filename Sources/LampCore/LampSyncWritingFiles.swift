import Foundation
import GRDB
import LampModuleKit

/// A sweep dates each deletion by the writing, advanced past the last
/// upload. Older document and marks sweepers still use their own clocks,
/// and removals they left queued can arrive once after an upgrade. Those
/// later deletions can take unchanged copies. Only files a survivor holds
/// can return. A separate deletion before the writing went can come back
/// once, however late a survivor appears. One exactly a millisecond past
/// the last upload can too, repeatedly while a deleting clock lags.
/// Reaping retries and pruning age from the stamped deletion. A late sweep
/// can miss the retry window and leave an unreaped file on the server.
///
/// The two stores can live outside the library on a client with its own pass.
public struct LampSyncWritingFiles: Sendable {
    /// Which writings a client is using, asked at the moment it matters: an
    /// editor open on one or on its way out, a chat or other work under way in
    /// its folder, a document's save still to be recorded. Nil when the client
    /// can't say, which keeps the files of every writing without a row.
    public typealias InUse = @MainActor @Sendable () -> Set<String>?

    let reviews: LampWritingReviewStore
    let documents: LampWritingDocumentStore
    private let documentRoot: URL

    public init(reviews: LampWritingReviewStore, documents: LampWritingDocumentStore) {
        self.reviews = reviews
        self.documents = documents
        documentRoot = documents.rootURL
    }

    init(libraryRoot: URL, fileManager: FileManager = .default) {
        reviews = .init(rootURL: libraryRoot)
        documents = .init(rootURL: LampWritingWorkspace.root(libraryRootURL: libraryRoot, fileManager: fileManager))
        documentRoot = libraryRoot
    }

    struct Pictures {
        var folders = 0
        var deletions: [String: Int64] = [:]
        // A shared folder can survive even when its server member goes.
        var cleared: Set<String> = []
    }

    /// What the library knows of each writing's files, from one snapshot:
    /// the rows, the IDs with files still to follow them to a new one, and the
    /// IDs a document was saved beside after their row had gone.
    typealias Rows = (held: [String], moving: [String], awaiting: [String])

    /// Whether a writing's files may go, or must be left alone. They are left
    /// while a row holds them, while someone is using them (`InUse`), and while
    /// they have still to follow it. The ledger, the module commit and the
    /// gather can each see different rows, so this is built at the point that
    /// could remove them, by `LampLibrary.writingSweep`. The end of a removal
    /// (`removeDeletedWritingFiles`) builds its own from the rows: its caller
    /// has asked who is using them, or the person deleted the writing here.
    ///
    /// Marks, pictures and decks are shared by IDs the file system reads
    /// alike. A document's folder is named from the exact ID, so only that
    /// writing's own row lets its documents sync.
    public struct Sweep: Sendable {
        let rows: Rows
        /// Who was using what, or nil where the client couldn't say.
        let inUse: Set<String>?
        private let held: Set<String>
        private let heldIDs: Set<LampExactID>
        private var open: Set<String>
        private let moving: Set<String>
        private let movingFolders: Set<String>
        private let apartFolders: Set<String>
        private var drafts: Set<String>
        private var folders: Set<String>
        /// The folders of the rows, where the client couldn't say. Any other
        /// could be one it is using.
        private let onlyFolders: Set<String>?
        fileprivate(set) var sweptPictureFolders = 0
        private(set) var clearedPictures: Set<String> = []
        /// Those `keep` was told of.
        private(set) var keptIDs: Set<String> = []
        public fileprivate(set) var deletions: [String: Int64] = [:]

        /// `apart` are rows whose files are withheld as a draft's are: another
        /// device deleted the writing, and its words here never reached it
        /// (`LampWaitingWritings`).
        init(rows: Rows, inUse: Set<String>?, apart: [String] = []) {
            (self.rows, self.inUse) = (rows, inUse)
            held = Set(rows.held.map(LampBookMediaFiles.fileSystemKey))
            heldIDs = Set(rows.held.map(LampExactID.init))
            let open = (inUse ?? []) + rows.awaiting
            self.open = Set(open.map(LampBookMediaFiles.fileSystemKey))
            moving = Set(rows.moving.map(LampBookMediaFiles.fileSystemKey))
            drafts = self.open.union(moving).subtracting(held).union(apart.map(LampBookMediaFiles.fileSystemKey))
            movingFolders = Self.folders(of: rows.moving, without: heldIDs)
            apartFolders = Self.folders(of: apart, without: [])
            folders = movingFolders.union(Self.folders(of: open, without: heldIDs))
                .union(apartFolders)
            onlyFolders = inUse == nil ? Self.folders(of: rows.held, without: []) : nil
        }

        // SQLite can hold two canonically equivalent source IDs. Hash each
        // original spelling before putting the folder names in a set.
        private static func folders(of ids: some Sequence<String>, without held: Set<LampExactID>) -> Set<String> {
            Set(ids.filter { !held.contains(LampExactID($0)) }.map(LampWritingWorkspaceLayout.directoryName))
        }

        mutating func includePictures(_ pictures: Pictures, writing: Bool = false) {
            if writing { sweptPictureFolders = pictures.folders }
            clearedPictures.formUnion(pictures.cleared)
            deletions.merge(pictures.deletions, uniquingKeysWith: max)
        }

        /// Leaves these alone for the rest of the pass, as an open editor's:
        /// the removals found for them so far are not published either.
        mutating func keep(_ ids: some Collection<String>) {
            keptIDs.formUnion(ids)
            let kept = Self.folders(of: ids, without: heldIDs)
            guard !kept.isEmpty else { return }
            let keys = Set(ids.map(LampBookMediaFiles.fileSystemKey)).subtracting(held)
            open.formUnion(keys)
            drafts.formUnion(keys)
            folders.formUnion(kept)
            deletions = deletions.filter { !withholds($0.key) }
            clearedPictures = clearedPictures.filter { !withholds($0) }
        }

        /// An editor can still put the writing back or recover under a new ID
        /// after its row has gone. A waiting move still needs the originals (`writingFilesSwept`).
        static func swept(deleted: Bool, held: Bool, open: Bool, moving: Bool) -> Bool {
            deleted && !held && !open && !moving
        }

        func sweeps(_ id: String) -> Bool { inUse != nil && mightSweep(id) }

        /// The same, but for what the client couldn't say.
        func mightSweep(_ id: String) -> Bool {
            let key = LampBookMediaFiles.fileSystemKey(id)
            return Self.swept(deleted: true, held: held.contains(key), open: open.contains(key), moving: moving.contains(key))
        }

        func unheldPictureKeys(in claimed: Set<String>) -> Set<String> {
            inUse == nil ? [] : claimed.subtracting(held).subtracting(open).subtracting(moving)
        }

        func isMovingPicture(_ path: String) -> Bool {
            guard !moving.isEmpty, LampSyncFolderLayout.kind(of: path) == .devotionalMedia else { return false }
            return moving.contains(LampBookMediaFiles.fileSystemKey(LampPath.components(path)[2]))
        }

        /// Every draft has a folder of its own, even one whose shared files
        /// belong to a row.
        var hasDrafts: Bool { inUse == nil || !folders.isEmpty }

        /// Asks of the shared files. A document's folder is asked by `withholds`.
        func isDraft(_ id: String) -> Bool {
            let key = LampBookMediaFiles.fileSystemKey(id)
            return inUse == nil && !held.contains(key) || drafts.contains(key)
        }

        private func isDraftFolder(_ folder: String) -> Bool {
            onlyFolders?.contains(folder) == false || folders.contains(folder)
        }

        /// With a row, sync normally. Otherwise an editor or a pending move
        /// needs the originals untouched, even under a remote tombstone.
        public func withholds(_ path: String) -> Bool {
            guard hasDrafts else { return false }
            switch LampSyncFolderLayout.kind(of: path) {
            case .writingReview:
                return LampSyncFolderLayout.writingID(ofReviewPath: path).map(isDraft) == true
            case .writingDocument:
                return LampWritingWorkspaceLayout.document(ofPath: path).map { isDraftFolder($0.folder) } == true
            case .workspaceFile:
                if !apartFolders.isEmpty, let folder = LampWritingWorkspaceLayout.workspaceFolder(ofPath: path),
                   apartFolders.contains(folder) { return true }
                guard !movingFolders.isEmpty, let file = LampWritingWorkspaceLayout.contextFile(ofPath: path),
                      movingFolders.contains(file.folder) else { return false }
                return LampWritingWorkspaceLayout.isToolOutput(relativePath: file.relativePath)
            case .devotionalMedia:
                return isDraft(LampPath.components(path)[2])
            default:
                return false
            }
        }
    }

    /// The workspaces of writings recorded deleted that nobody is using, and
    /// the files a pass leaves alone there and wherever it has no row.
    ///
    /// Judged by the ledger, never by the days counted for a folder: those
    /// belong to one server and start again, and a deletion made here stands
    /// for this device's files at a server that is not to hear of it too.
    struct Workspaces: Sendable {
        let frozen: Set<String>
        /// Those that would be, where the client couldn't say all that is in
        /// use. What is here goes on syncing. What isn't may have gone to the
        /// Trash, and nothing is fetched to its place, nor to that of a file
        /// the server has deleted.
        let undecided: Set<String>
        /// Sources a person asked to have back from the server. They come down
        /// whatever became of the writing: until they do, Lamp won't let the
        /// person sync with any other server.
        var askedBack: Set<String> = []
        /// Every folder of a writing recorded deleted, in use or not.
        private let deleted: Set<String>
        private let held: Set<String>
        private let used: Set<String>
        private let manifest: LampSyncLibraryManifest
        private let here: Set<String>

        /// `here` is every path the gather found, readable or not. `known` are
        /// writings in use for certain, whatever else is.
        init(
            deleted: some Sequence<String>, sweep: Sweep, known: Set<String> = [], manifest: LampSyncLibraryManifest,
            here: Set<String>
        ) {
            held = Set(sweep.rows.held.map(LampWritingWorkspaceLayout.directoryName))
            self.deleted = Set(deleted.map(LampWritingWorkspaceLayout.directoryName)).subtracting(held)
            let open = Set(known.map(LampBookMediaFiles.fileSystemKey))
            let idle = Set(deleted.filter {
                sweep.mightSweep($0) && !open.contains(LampBookMediaFiles.fileSystemKey($0))
            }.map(LampWritingWorkspaceLayout.directoryName)).subtracting(held)
            (frozen, undecided) = sweep.inUse == nil ? ([], idle) : (idle, [])
            used = Set(((sweep.inUse ?? known).union(sweep.keptIDs) + sweep.rows.awaiting + sweep.rows.moving)
                .map(LampWritingWorkspaceLayout.directoryName))
            (self.manifest, self.here) = (manifest, here)
        }

        /// Sorts the frozen folders' paths into those left alone and those
        /// planned only to be reaped.
        func frozenPaths() -> (left: Set<String>, reaped: Set<String>) {
            let unnamed = underAnUnnamedDeletion()
            guard !frozen.isEmpty else {
                guard !undecided.isEmpty else { return (unnamed, []) }
                return (manifest.paths.filter {
                    isIn(undecided, $0) && (!here.contains($0) || manifest.entry(at: $0)?.isMember != true)
                }.union(unnamed), [])
            }
            let paths = manifest.paths.union(here).filter { isIn(frozen, $0) }
            let left = paths.filter { leaves($0, frozen: true, savedSince: false) }.union(unnamed)
            return (left, paths.subtracting(left))
        }

        /// Files of any deleted writing that aren't here, under a tombstone
        /// that doesn't say which copy it was of. The one on the server can
        /// have been put there since, so it stays, whoever is using the
        /// folder and whatever was asked back.
        private func underAnUnnamedDeletion() -> Set<String> {
            guard !deleted.isEmpty else { return [] }
            return Set(manifest.tombstones.lazy.filter { entry in
                !entry.namesACopy && !here.contains(entry.path) && entry.kind == .workspaceFile
                    && LampWritingWorkspaceLayout.workspaceFolder(ofPath: entry.path).map(deleted.contains) == true
            }.map(\.path))
        }

        /// Those of the paths left alone that are sources the person removed
        /// here, from the `queued` removals this server is to hear of. Not one
        /// that is here again.
        func removedHere(_ queued: some Sequence<String>, amongLeft left: Set<String>) -> Set<String> {
            Set(queued.filter {
                left.contains($0) && !here.contains($0) && LampWritingWorkspaceLayout.contextFile(ofPath: $0) != nil
            })
        }

        /// Sources with no row here that only a tombstone would take. Those a
        /// person removed, `removedByHand`, aren't among them.
        func sourcesWithoutARow(savedAt: [String: Int64], removedByHand: Set<String>) -> Set<String> {
            here.filter { path in
                guard let entry = manifest.entry(at: path), !entry.isMember, let deletedAt = entry.deletedAt,
                      LampSyncFolderLayout.kind(of: path) == .workspaceFile,
                      let folder = LampWritingWorkspaceLayout.contextFile(ofPath: path)?.folder,
                      !held.contains(folder) else { return false }
                return leaves(
                    path, frozen: false, savedSince: savedAt[path].map { $0 > deletedAt } == true,
                    namedRemoved: removedByHand.contains(path))
            }
        }

        /// When to date the chats, versions, skill choices and lists here that
        /// go to the server again: those under a tombstone whose writing is
        /// held here or in use. The deletion was of the server's copies, and
        /// never says that this device's should go.
        func recordsSentAgain() -> [String: Int64] {
            var dates: [String: Int64] = [:]
            for entry in manifest.tombstones where here.contains(entry.path) {
                guard let deletedAt = entry.deletedAt, deletedAt < .max,
                      case .workspaceRecord(let folder) = LampSyncLocalDeletion.target(of: entry.path),
                      held.contains(folder) || used.contains(folder) else { continue }
                dates[entry.path] = deletedAt + 1
            }
            return dates
        }

        private func isIn(_ folders: Set<String>, _ path: String) -> Bool {
            guard LampSyncFolderLayout.kind(of: path) == .workspaceFile,
                  let folder = LampWritingWorkspaceLayout.workspaceFolder(ofPath: path) else { return false }
            return folders.contains(folder) && !askedBack.contains(path)
        }

        /// When this server deleted each source, but for those in a frozen
        /// folder.
        func deletedSources(withheld: (String) -> Bool) -> [String: Int64] {
            var times: [String: Int64] = [:]
            for entry in manifest.tombstones {
                guard let deletedAt = entry.deletedAt, let file = LampWritingWorkspaceLayout.contextFile(ofPath: entry.path),
                      !frozen.contains(file.folder), !withheld(entry.path) else { continue }
                times[entry.path] = deletedAt
            }
            return times
        }

        /// When each source this server counts was last written there.
        func writtenSources() -> [String: Int64] {
            manifest.members.reduce(into: [:]) { times, entry in
                guard entry.kind == .workspaceFile, let written = entry.presentSince,
                      LampWritingWorkspaceLayout.contextFile(ofPath: entry.path) != nil else { return }
                times[entry.path] = written
            }
        }

        private func leaves(_ path: String, frozen: Bool, savedSince: Bool, namedRemoved: Bool = false) -> Bool {
            let entry = manifest.entry(at: path)
            return LampSyncFilePlan.leavesWorkspaceFile(
                frozen: frozen, hasRow: false, tombstoned: entry.map { !$0.isMember && $0.deletedAt != nil } == true,
                here: here.contains(path), savedSince: savedSince, putBack: false, removedHere: false,
                namedRemoved: namedRemoved
            )
        }
    }

    // Editors can save synchronously on the main actor. They cannot take
    // the module lock while its holder is asking that actor for open IDs.
    // Remember only writes overlapping a sweep. Record and check under
    // the same per-file lock, so a save either survives or goes in last.
    struct Writes: Sendable {
        private static let lock = NSLock()
        private static var active: [UUID: Set<String>] = [:]
        private let token = UUID()

        init() { Self.lock.withLock { Self.active[token] = [] } }
        func finish() { Self.lock.withLock { Self.active[token] = nil } }

        static func record(_ url: URL) {
            guard lock.withLock({ !active.isEmpty }) else { return }
            let key = LampCommentaryMediaPlacement.volumeKey(LampDocumentPublication.path(url))
            lock.withLock {
                for token in active.keys { active[token]?.insert(key) }
            }
        }

        func contains(_ url: URL) -> Bool {
            guard Self.lock.withLock({ Self.active[token]?.isEmpty == false }) else { return false }
            let key = LampCommentaryMediaPlacement.volumeKey(LampDocumentPublication.path(url))
            return Self.lock.withLock { Self.active[token]?.contains(key) == true }
        }
    }

    struct WorkspaceSweep: Sendable {
        let times: [String: Int64]
        let members: [String: Int64]
        let byFolder: [String: [String]]
        let reviews: [String: Int64]
    }

    // Narrow the work before taking the module lock. A missing folder
    // cannot have a baseline to settle. As with pictures, a file first
    // appearing after this inventory can wait until the next pass.
    func workspaceSweep(deletedAt: [String: Int64], members: [String: Int64]) -> WorkspaceSweep {
        let folders = LampWritingDocumentStore.membersByFolder(members)
        let marks = members.filter { $0.key.hasPrefix(LampSyncFolderLayout.writingReviewDirectory + "/") }
        let local = try? reviews.writingIDs()
        let owners = Set(((local ?? []) + marks.keys.compactMap(LampSyncFolderLayout.writingID(ofReviewPath:)))
            .map(LampBookMediaFiles.fileSystemKey))
        let times = deletedAt.filter { id, _ in
            local == nil || owners.contains(LampBookMediaFiles.fileSystemKey(id))
                || folders[LampWritingWorkspaceLayout.directoryName(for: id)] != nil
                || FileManager.default.fileExists(atPath: documents.folderURL(writingID: id).path)
        }
        return WorkspaceSweep(times: times, members: members, byFolder: folders, reviews: marks)
    }

    /// Settle the baseline before unlinking anything. Even a partial sweep
    /// must not look like a fresh local deletion at the next export.
    @LampWritingWorkspaceFiles
    func sweepWorkspaces(
        _ work: WorkspaceSweep, owners: Sweep, writes: Writes? = nil, database: DatabaseQueue? = nil, log: LampSyncLog
    ) throws -> Sweep {
        let deletedAt = work.times
        guard !deletedAt.isEmpty else { return owners }
        var sweep = owners
        for id in deletedAt.keys where owners.sweeps(id) {
            let workspace = documents.folderURL(writingID: id)
            guard LampWorkspaceSources.isSafeDirectory(workspace) else { continue }
            guard var ledger = LampWorkspaceFileLedger.loadIfReadable(in: workspace) else {
                // This ledger can also be the only record of an offloaded
                // source. Moving it aside would release the server lock.
                log(.warning, "Deferred writing cleanup because its sync record could not be read.", id)
                sweep.keep([id])
                continue
            }
            guard let before = ledger.synced else { continue }
            for key in before.keys where LampWorkspaceFileLedger.isDocumentKey(key) {
                ledger.noteSynced(key, modified: nil)
            }
            if ledger.synced != before { try ledger.save(in: workspace) }
        }
        let gone = deletedAt.filter { sweep.sweeps($0.key) }
        guard !gone.isEmpty else { return sweep }
        var kept = Set<String>()
        func removing(_ url: URL, _ id: String, sharingFiles: Bool, _ remove: () throws -> Void) throws {
            if writes?.contains(url) == true {
                kept.insert(id)
            } else if let wanted = try LampAbsentWritings.removing(
                id, at: url, sharingFiles: sharingFiles, in: database, remove
            ) {
                kept.formUnion([id, wanted])
            }
        }
        var deletions = try reviews.removeFiles(of: gone, members: work.reviews) {
            try removing($0, $1, sharingFiles: true, $2)
        }
        let removed = try documents.removeFiles(of: gone, members: work.members, byFolder: work.byFolder) {
            try removing($0, $1, sharingFiles: false, $2)
        }
        deletions.merge(removed, uniquingKeysWith: max)
        sweep.keep(kept)
        sweep.deletions = deletions.filter { !sweep.withholds($0.key) }
        return sweep
    }

    /// Staging can change a document's date, so read it from the original.
    /// Pass nil for unreadable records because only a queued removal can
    /// then distinguish a save from a download.
    public func savedAt(
        for gathered: LampSyncBundlePass.Gathered, heldDocuments: [String: URL],
        agreed: LampSyncFileRecords?, source: String
    ) -> [String: Int64] {
        var dates: [String: Int64] = [:]
        for file in gathered.local where file.kind == .writingDocument {
            let madeAgain = gathered.madeAgain.contains(file.path)
            guard agreed != nil || madeAgain,
                  gathered.deletedLocally[file.path] == nil, let url = heldDocuments[file.path],
                  let modified = LampFileModification.date(of: url) else { continue }
            dates[file.path] = LampSyncSavedAt.documentSavedAt(
                digest: file.digest, agreedDigest: agreed?.record(file.path, in: source)?.uploadedDigest,
                modified: modified, madeAgain: madeAgain
            )
        }
        for file in gathered.local where file.kind == .writingReview {
            guard gathered.deletedLocally[file.path] == nil,
                  let target = LampSyncFolderLayout.reviewTarget(ofPath: file.path),
                  let name = LampWritingDocumentReview.place(
                      of: file.path, record: try? reviews.review(
                          writingID: target.writingID, documentKey: target.documentKey
                      )
                  )?.document,
                  let path = try? LampWritingWorkspaceLayout.documentPath(writingID: target.writingID, name: name),
                  heldDocuments[path] != nil, gathered.deletedLocally[path] == nil else { continue }
            guard let agreed else {
                dates[file.path] = dates[path]
                continue
            }
            dates[file.path] = LampSyncSavedAt.documentMarksSavedAt(
                document: dates[path], digest: file.digest,
                agreedDigest: agreed.record(file.path, in: source)?.uploadedDigest,
                modified: LampFileModification.date(of: file.url)
            )
        }
        return dates
    }

    /// Those of the deleted writings none of whose files this server has.
    ///
    /// One it does have is a writing of another library there, or this one's
    /// before a pass stopped. The two share a folder here, and a file that
    /// came down for the writing before its row did can't be told from what
    /// was left of the one deleted.
    static func unknown(_ deletedAt: [String: Int64], toAServerWith members: some Sequence<String>) -> [String: Int64] {
        guard !deletedAt.isEmpty else { return [:] }
        var folders: Set<String> = [], owners: Set<String> = []
        for path in members {
            if let document = LampWritingWorkspaceLayout.document(ofPath: path) {
                folders.insert(document.folder)
                continue
            }
            switch LampSyncLocalDeletion.target(of: path) {
            case .writingReview(let id, _), .writingMedia(let id): owners.insert(LampBookMediaFiles.fileSystemKey(id))
            default: break
            }
        }
        return deletedAt.filter { id, _ in
            !folders.contains(LampWritingWorkspaceLayout.directoryName(for: id))
                && !owners.contains(LampBookMediaFiles.fileSystemKey(id))
        }
    }

    // A sweep plans from the opening ledger. A competing save can reach
    // the bundle before these paths do, even after the local files went.
    // Nor does a save waiting for its row reach the ledger, or a row its
    // writing's own second keeps, so `wanted` names both.
    static func cancelledSweep(
        _ paths: Set<String>, in ledger: LampPersonalDeletionLedger, wanted: [String] = []
    ) -> Set<String> {
        guard !paths.isEmpty else { return [] }
        let deleted = LampWritingReviewStore.deletedWritings(in: ledger)
        let verses = LampSyncNotePictures.deletedVerses(in: ledger)
        let folders = Set(deleted.map(LampWritingWorkspaceLayout.directoryName))
            .subtracting(wanted.map(LampWritingWorkspaceLayout.directoryName))
        let owners = Set(deleted.map(LampBookMediaFiles.fileSystemKey))
            .subtracting(wanted.map(LampBookMediaFiles.fileSystemKey))
        return paths.filter { path in
            if let document = LampWritingWorkspaceLayout.document(ofPath: path) {
                return !folders.contains(document.folder)
            }
            switch LampSyncLocalDeletion.target(of: path) {
            case .noteMedia(let verse):
                return verses[verse] == nil
            case .writingReview(let id, _), .writingMedia(let id):
                return !owners.contains(LampBookMediaFiles.fileSystemKey(id))
            default: return false
            }
        }
    }

    /// Only a row still here after applying the ledger can protect a file.
    /// Keep the original spelling for hashed folders and fold shared owners.
    struct Keeps {
        private var owners: [String: Int64] = [:]
        private var folders: [String: (id: String, deletion: Int64?)] = [:]
        private var uncertain: Set<String> = []
        let unreadable: Bool

        init(held: [String], ledger: LampPersonalDeletionLedger, unreadable: Bool = false) {
            self.unreadable = unreadable
            let keys = Set(held.map(LampBookMediaFiles.fileSystemKey))
            if unreadable { uncertain = keys }
            // A sweep can use a different spelling even when this row has
            // a presence newer than its own deletion.
            for (id, entry) in ledger.entries(of: .devotional) {
                guard let deletion = entry.deletedAt else { continue }
                let key = LampBookMediaFiles.fileSystemKey(id)
                guard keys.contains(key) else { continue }
                owners[key] = max(owners[key] ?? .min, deletion)
            }
            for id in held {
                let deletion = owners[LampBookMediaFiles.fileSystemKey(id)]
                if unreadable || deletion != nil {
                    folders[LampWritingWorkspaceLayout.directoryName(for: id)] = (id, deletion)
                }
            }
        }

        var isEmpty: Bool { folders.isEmpty }

        func deletion(of id: String) -> Int64? {
            owners[LampBookMediaFiles.fileSystemKey(id)]
        }

        func withholds(_ id: String) -> Bool {
            uncertain.contains(LampBookMediaFiles.fileSystemKey(id))
        }

        /// A refused transfer leaves the same evidence for the next gather.
        /// A document's marks also inherit its date even if their own
        /// tombstone was made later than the document's.
        func raise(in files: inout LampSyncBundlePass.Gathered, manifest: LampSyncLibraryManifest) {
            var marks: [String: Int64] = [:]
            for file in files.local {
                let path = file.path
                guard let entry = manifest.entry(at: path), !entry.isMember else { continue }
                let deletion: Int64?
                var review: String?
                switch file.kind {
                case .noteMedia, .devotionalMedia:
                    guard LampSyncLocalDeletion.target(of: path).isAllowed else { continue }
                    if unreadable {
                        files.withheld.insert(path)
                        continue
                    }
                    // Disk claims only cover live members. Under a tombstone
                    // only a named picture reaches us, and pictures are never
                    // removed individually, so there is no upper bound.
                    guard files.deletedLocally[path] == nil, let date = entry.deletedAt else { continue }
                    files.savedAt[path] = LampWritingDocumentStore.deletionStamp(
                        written: date, deletion: files.savedAt[path] ?? .min
                    )
                    continue
                case .writingDocument:
                    guard let document = LampWritingWorkspaceLayout.document(ofPath: path),
                          let owner = folders[document.folder] else { continue }
                    deletion = owner.deletion
                    review = try? LampSyncFolderLayout.writingReviewPath(writingID: owner.id, document: document.name)
                case .writingReview:
                    guard let id = LampSyncFolderLayout.writingID(ofReviewPath: path),
                          withholds(id) || self.deletion(of: id) != nil else { continue }
                    deletion = self.deletion(of: id)
                case .deck:
                    guard !isEmpty, let data = try? Data(contentsOf: file.url),
                          let id = try? LampPresentationDeckStore.decode(data).writingID,
                          withholds(id) || self.deletion(of: id) != nil else { continue }
                    deletion = self.deletion(of: id)
                default: continue
                }
                if unreadable {
                    files.withheld.insert(path)
                    continue
                }
                guard files.deletedLocally[path] == nil,
                      let raised = LampSyncSavedAt.keptSavedAt(
                          deletion: deletion, written: entry.presentSince, deletedAt: entry.deletedAt,
                          saved: files.savedAt[path]
                      ), raised != files.savedAt[path] else { continue }
                files.savedAt[path] = raised
                if let review { marks[review] = raised }
            }
            for (path, date) in marks where files.deletedLocally[path] == nil {
                files.savedAt[path] = max(files.savedAt[path] ?? .min, date)
            }
        }

        /// Whether this folder's writing is held here and was once deleted, or
        /// could have been: the incoming ledger didn't read.
        func mayHaveBeenDeleted(folder: String) -> Bool { folders[folder] != nil }
    }

    /// What becomes of a source here that the server has a tombstone for.
    enum SourceFate: Equatable, Sendable {
        /// The deletion is carried out here, unless the source was attached
        /// again since.
        case carriedOut
        /// The source stays, and goes to the server again.
        case sentAgain
        /// The source stays, and this pass says nothing of it.
        case left
    }

    /// A tombstone can say a person removed the source, or only that the
    /// writing was deleted by a device that never had what is kept here.
    /// The folder's list of removed files tells them apart, once this
    /// device has the server's latest.
    static func sourceUnderTombstone(
        held: Bool, recordedDeleted: Bool, namedRemoved: Bool, listIsLatest: Bool
    ) -> SourceFate {
        guard held, recordedDeleted, !namedRemoved else { return .carriedOut }
        return listIsLatest ? .sentAgain : .left
    }

    /// Judges each source here that a tombstone would take from a writing
    /// that was once deleted (`sourceUnderTombstone`), and answers those this
    /// pass is to leave alone.
    ///
    /// One that goes again is dated past the tombstone in the folder's list,
    /// as one attached again is, and before the list is exported. Said to the
    /// pass alone, it would leave the list with an older date than the
    /// server's: a person's later removal could then be dated before the
    /// copy it was of, and the source would come back.
    @LampWritingWorkspaceFiles
    func judgeSources(
        keeps: Keeps, manifest: LampSyncLibraryManifest, records: LampSyncFileRecords?, source: String,
        withholds: (String) -> Bool
    ) -> Set<String> {
        guard !keeps.isEmpty else { return [] }
        var tombstones: [String: [(path: String, name: String, deletedAt: Int64)]] = [:]
        for entry in manifest.tombstones where entry.kind == .workspaceFile {
            guard let deletedAt = entry.deletedAt, let file = LampWritingWorkspaceLayout.contextFile(ofPath: entry.path),
                  keeps.mayHaveBeenDeleted(folder: file.folder), !withholds(entry.path) else { continue }
            tombstones[file.folder, default: []].append((entry.path, file.relativePath, deletedAt))
        }
        var left: Set<String> = []
        for (folder, files) in tombstones {
            let workspace = documents.rootURL.appendingPathComponent(folder, isDirectory: true)
            guard LampWorkspaceSources.isSafeDirectory(workspace) else { continue }
            let ledger = keeps.unreadable ? nil : LampWorkspaceFileLedger.loadIfReadable(in: workspace)
            let isLatest = Self.listIsLatest(folder: folder, manifest: manifest, records: records, source: source)
            let here = try? Set(LampWorkspaceSources.workspaceFiles(in: workspace, fileManager: .default).keys)
            var dated = ledger, again: Set<String> = []
            for file in files {
                let key = LampWorkspaceFileLedger.contextKey(file.name)
                guard here?.contains(key) != false else { continue }
                guard let ledger else { left.insert(file.path); continue }
                // Attached since: the plan sends it as it is.
                if let since = ledger.presentSince[key], since > file.deletedAt { continue }
                // By the list's own dates, not the file's: a source is a link
                // to a shared object, and its date is that object's.
                switch Self.sourceUnderTombstone(
                    held: true, recordedDeleted: true,
                    namedRemoved: ledger.namesRemoval(
                        of: key, tombstone: file.deletedAt, since: ledger.presentSince[key] ?? .min),
                    listIsLatest: isLatest
                ) {
                case .carriedOut: break
                case .sentAgain where dated?.keepSource(key, past: file.deletedAt) == true: again.insert(file.path)
                case .sentAgain, .left: left.insert(file.path)
                }
            }
            guard !again.isEmpty else { continue }
            do { try dated?.save(in: workspace) } catch { left.formUnion(again) }
        }
        return left
    }

    /// Those of the sources here that a person removed, by the folder's list
    /// and the server's own deletion together, and which of them the folder
    /// has no date for. The list can come a pass before the deletion, and then
    /// no import is left to take them.
    @LampWritingWorkspaceFiles
    func sourcesRemovedByHand(
        _ deletedAt: [String: Int64], here: Set<String>
    ) -> (all: Set<String>, undated: Set<String>) {
        var all: Set<String> = [], undated: Set<String> = []
        var ledgers: [String: LampWorkspaceFileLedger?] = [:]
        for (path, tombstone) in deletedAt where here.contains(path) {
            guard let file = LampWritingWorkspaceLayout.contextFile(ofPath: path) else { continue }
            let workspace = documents.rootURL.appendingPathComponent(file.folder, isDirectory: true)
            if ledgers[file.folder] == nil {
                ledgers[file.folder] = .some(
                    LampWorkspaceSources.isSafeDirectory(workspace) ? LampWorkspaceFileLedger.loadIfReadable(in: workspace) : nil)
            }
            guard case .some(.some(let ledger)) = ledgers[file.folder] else { continue }
            let key = LampWorkspaceFileLedger.contextKey(file.relativePath)
            // Without a date of its own a source has only its file's.
            let since = ledger.presentSince[key] ?? LampWorkspaceSources.modificationTime(
                of: workspace.appendingPathComponent("context", isDirectory: true).appendingPathComponent(file.relativePath))
            guard ledger.namesRemoval(of: key, tombstone: tombstone, since: since) else { continue }
            all.insert(path)
            if ledger.presentSince[key] == nil { undated.insert(path) }
        }
        return (all, undated)
    }

    /// Whether a source the server counts and this device doesn't hold is not
    /// fetched again: the folder's list says a person removed it, and this
    /// device `had` the very copy that is there. The removal was heard from
    /// another server. Fetched here it would be taken there, at every turn. A
    /// device that never had it can't know that, and fetches it.
    /// (`sourceStaysAway`.)
    static func staysAway(here: Bool, listedRemoved: Bool, had: Bool, removedHere: Bool, askedFor: Bool) -> Bool {
        !here && listedRemoved && had && !removedHere && !askedFor
    }

    /// The sources that stay away (`staysAway`). One `queued` for removal is
    /// the plan's, which tells the server.
    @LampWritingWorkspaceFiles
    func sourcesStayingAway(
        manifest: LampSyncLibraryManifest, records: LampSyncFileRecords?, source: String, here: Set<String>,
        queued: [String: Int64]
    ) -> Set<String> {
        guard let records else { return [] }
        var ledgers: [String: LampWorkspaceFileLedger?] = [:]
        return Set(manifest.members.lazy.filter { $0.kind == .workspaceFile && !here.contains($0.path) }.compactMap { entry in
            guard let revision = entry.revision, let file = LampWritingWorkspaceLayout.contextFile(ofPath: entry.path),
                  let agreed = records.record(entry.path, in: source)?.effectiveRevision else { return nil }
            if ledgers[file.folder] == nil {
                let workspace = documents.rootURL.appendingPathComponent(file.folder, isDirectory: true)
                ledgers[file.folder] = .some(
                    LampWorkspaceSources.isSafeDirectory(workspace) ? LampWorkspaceFileLedger.loadIfReadable(in: workspace) : nil)
            }
            guard case .some(.some(let ledger)) = ledgers[file.folder] else { return nil }
            let key = LampWorkspaceFileLedger.contextKey(file.relativePath)
            return Self.staysAway(
                here: false, listedRemoved: ledger.isDeleted(key, modified: .min),
                had: LampSyncConditionalWrite.namesSameRevision(agreed, revision),
                removedHere: queued[entry.path] != nil, askedFor: ledger.acts[key] != nil
            ) ? entry.path : nil
        })
    }

    /// Whether the server's list of a folder's removed files names nothing
    /// that the one here doesn't.
    private static func listIsLatest(
        folder: String, manifest: LampSyncLibraryManifest, records: LampSyncFileRecords?, source: String
    ) -> Bool {
        let path = LampWritingWorkspaceLayout.removedFilesPath(folder: folder)
        guard let entry = manifest.entry(at: path), entry.isMember else { return true }
        guard let revision = entry.revision, let agreed = records?.record(path, in: source)?.effectiveRevision
        else { return false }
        return LampSyncConditionalWrite.namesSameRevision(agreed, revision)
    }

    /// Whether anything is beside a writing that a move would still take.
    func holdsFiles(of writingID: String) -> Bool {
        holdsDocuments(of: writingID)
            || (try? reviews.reviewed().contains { LampExactID.same($0.writingID, writingID) }) != false
    }

    /// Whether a writing's folder holds a document. One that can't be read
    /// counts as holding some: only a look that saw everything may say none.
    func holdsDocuments(of writingID: String) -> Bool {
        do {
            return try FileManager.default.contentsOfDirectory(
                at: documents.folderURL(writingID: writingID), includingPropertiesForKeys: [], options: [.skipsHiddenFiles]
            ).contains { url in
                guard LampWorkspaceSources.isPortableDocument(url) else { return false }
                var info = stat()
                guard lstat(url.path, &info) == 0 else { return errno != ENOENT }
                return info.st_mode & S_IFMT == S_IFREG
            }
        } catch CocoaError.fileReadNoSuchFile {
            return false
        } catch {
            return true
        }
    }

    /// Queue the whole list first. After a quit a missing source can no longer
    /// tell the next pass which member to remove. A collision needs the pass's
    /// device name, so leave the journal entry until every file is placed.
    func move(
        from old: String, to new: String, media: LampMovedWritingMedia, device: String?, at date: Date,
        queue: ([String: Int64]) throws -> Void
    ) throws -> Bool {
        let fm = FileManager.default
        let folder = documents.folderURL(writingID: old)
        for (url, root) in [(folder, documentRoot), (documents.folderURL(writingID: new), documentRoot),
                            (reviews.directoryURL, reviews.rootURL)] {
            guard LampSyncLocalWork.isReachedWithoutALink(url, from: root.standardizedFileURL, fileManager: fm)
            else { throw CocoaError(.fileReadNoPermission) }
        }
        let files = try LampWorkspaceSources.childFilesIfPresent(of: folder, fileManager: fm)
            .filter(LampWorkspaceSources.isPortableDocument)
        var marks: [String?: String] = [:]
        for record in try reviews.reviewed() where LampExactID.same(record.writingID, old) {
            marks[record.documentKey] = try LampSyncFolderLayout.writingReviewPath(
                writingID: old, documentKey: record.documentKey)
        }
        let stamp = LampSyncSavedAt.milliseconds(date)
        var paths: [String: Int64] = [:]
        var pairs: [(URL, String?)] = []
        for file in files {
            let name = file.lastPathComponent.precomposedStringWithCanonicalMapping
            paths[try LampWritingWorkspaceLayout.documentPath(writingID: old, name: name)] = stamp
            let key = LampSyncFolderLayout.reviewDocumentKey(writingID: old, document: name)
            let review = marks.removeValue(forKey: key)
            if let review { paths[review] = stamp }
            pairs.append((file, review))
        }
        for path in marks.values { paths[path] = stamp }
        if !paths.isEmpty { try queue(paths) }
        var waitingForDocument = false, waitingForMarks = false
        for (file, review) in pairs {
            if try !moveDocument(file, review: review, from: old, to: new, media: media, device: device, at: date) {
                waitingForDocument = true
                if review != nil { waitingForMarks = true }
            }
        }
        // Their documents went earlier, or were removed.
        for path in marks.values {
            let there = try documentMarked(by: path, from: old, to: new, media: media)
            try moveMarks(path, from: old, to: new, document: there?.name, change: there?.change)
        }
        if waitingForMarks {
            LampLibrary.logWritingCleanupFailure("Could not place rescued writing marks. Sync will retry.")
        }
        return !waitingForDocument && !waitingForMarks
    }

    // A locked phone can't be made in a test.
    @TaskLocal static var readDocument: @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) }

    /// The document at the new ID that marks are of, for marks whose own is
    /// no longer beside the old one, and what became of its links on the way.
    /// It has its name still, or was given a kept copy's as it was placed. The
    /// one with the text they were made in, else the one that has the most of
    /// the marked words. Where none has any, one the person renamed since, if
    /// it still has that text. Else nil, for the name in their record, as when
    /// the person deleted the document.
    ///
    /// Throws where one can't be read, and the marks wait.
    private func documentMarked(
        by path: String, from old: String, to new: String, media: LampMovedWritingMedia
    ) throws -> (name: String, change: LampMovedWritingMedia.TextChange?)? {
        let record = try LampWritingReview.decoded(from: Data(contentsOf: reviews.rootURL.appendingPathComponent(path)))
        guard let name = record.document else { return nil }
        let names = try LampWorkspaceSources.childFilesIfPresent(
            of: documents.folderURL(writingID: new), fileManager: .default
        ).filter(LampWorkspaceSources.isPortableDocument).map(\.lastPathComponent.precomposedStringWithCanonicalMapping)
        let copies = names.filter { LampWritingWorkspaceLayout.isKeptCopy($0, of: name) }.sorted()
        let itsOwn = names.filter { LampExactID.same($0, name) } + copies
        func read(_ names: [String]) throws -> [(name: String, text: String)] {
            try names.compactMap {
                let text = LampWritingDocumentText(opening: try Self.readDocument(documents.url(writingID: new, name: $0)))?.text
                return text.map { [name = $0] in (name, $0) }
            }
        }
        let made = Set(record.marks.flatMap(\.pieces).map(\.anchoredIn))
        func madeIn(_ texts: [(name: String, text: String)]) -> (name: String, change: LampMovedWritingMedia.TextChange?)? {
            for (name, text) in texts {
                if made.contains(LampWritingReview.digest(of: text)) { return (name, nil) }
                // Placed, its links took the new ID.
                let before = Data(text.replacing("lamp-media://\(new)/", with: "lamp-media://\(old)/").utf8)
                let moved = media.document(before)
                if moved.change != nil, moved.data == Data(text.utf8),
                   made.contains(LampWritingReview.digest(of: String(decoding: before, as: UTF8.self))) {
                    return (name, moved.change)
                }
            }
            return nil
        }
        let texts = try read(itsOwn)
        if let found = madeIn(texts) { return found }
        var best: (name: String, count: Int)?
        for (name, text) in texts {
            let count = record.located(in: text).count
            if count > best?.count ?? 0 { best = (name, count) }
        }
        if let best { return (best.name, nil) }
        return try madeIn(read(names.filter { !itsOwn.contains($0) }.sorted()))
    }

    private func moveMarks(
        _ path: String, from old: String, to new: String, document: String?,
        change: LampMovedWritingMedia.TextChange? = nil
    ) throws {
        let source = reviews.rootURL.appendingPathComponent(path)
        try LampWritingReviewStore.locks.holding(source) {
            guard try LampWritingDocumentStore.regularFileIsPresent(at: source) else { return }
            var incoming = try LampWritingReview.decoded(from: Data(contentsOf: source))
            guard LampExactID.same(incoming.writingID, old),
                  try reviews.url(writingID: old, document: incoming.document) == source
            else { throw LampWritingReviewStore.StoreError.notThisDocument }
            if let change { incoming = incoming.relinked(change) }
            incoming.writingID = new
            let document = document ?? incoming.document
            incoming.document = document
            let target = try reviews.url(writingID: new, document: document)
            try LampWritingReviewStore.locks.holding(target) {
                _ = try LampWritingDocumentStore.regularFileIsPresent(at: target)
                let held = try reviews.review(writingID: new, document: document)
                guard LampExactID.same(held.writingID, new), LampExactID.same(held.document, document)
                else { throw LampWritingReviewStore.StoreError.notThisDocument }
                try reviews.save(held.merged(with: incoming))
                try FileManager.default.removeItem(at: source)
            }
        }
    }

    // A test can force the cross-volume path and interrupt it after placement.
    @TaskLocal static var rename = LampExclusivePlacement.Moves.system.rename
    @TaskLocal static var afterCopy: (@Sendable (URL) throws -> Void)?

    private func moveDocument(
        _ source: URL, review: String?, from old: String, to new: String, media: LampMovedWritingMedia,
        device: String?, at date: Date
    ) throws -> Bool {
        let fm = FileManager.default
        let locks = LampWritingDocumentStore.locks
        let folder = documents.folderURL(writingID: new)
        let name = source.lastPathComponent.precomposedStringWithCanonicalMapping
        return try locks.holding(source) {
            guard try LampWritingDocumentStore.regularFileIsPresent(at: source) else { return review == nil }
            let data = try Data(contentsOf: source)
            let moved = media.document(data)
            let before = LampDocumentPublication.Observation(at: source, data: data)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)

            func place(_ candidate: String) throws -> Bool {
                let target = try documents.url(writingID: new, name: candidate)
                return try locks.holding(target) {
                    let empty = LampDocumentPublication.Observation(at: target, data: nil)
                    // Keep the original until its marks are safe, and until a
                    // copy with changed links stands. A retry can then find
                    // that copy by its bytes and timestamp.
                    let renamed = review == nil && moved.change == nil && Self.rename(source.path, target.path) == 0
                    var placed = renamed
                    if !renamed && !fm.fileExists(atPath: target.path) {
                        // Staging beside the target also works across volumes.
                        let staged = folder.appendingPathComponent(".move-\(UUID().uuidString)")
                        defer { try? fm.removeItem(at: staged) }
                        if moved.change == nil {
                            try fm.copyItem(at: source, to: staged)
                            LampExclusivePlacement.unlock(staged)
                        } else {
                            // Nobody edited it, so it keeps its date.
                            let date = try fm.attributesOfItem(atPath: source.path)[.modificationDate]
                            try moved.data.write(to: staged)
                            if let date { try fm.setAttributes([.modificationDate: date], ofItemAtPath: staged.path) }
                        }
                        let status = LampExclusivePlacement.Moves.system.moveExclusively(staged, to: target)
                        guard status == 0 || status == EEXIST else {
                            throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO)
                        }
                        placed = status == 0
                        if placed { try Self.afterCopy?(target) }
                    }
                    if !renamed {
                        let there = try LampWritingDocumentStore.placed(source, holding: data, as: moved.data, at: target)
                        guard there.placed else { return false }
                        guard there.oldUnchanged else { throw CocoaError(.fileReadUnknown) }
                        if let review { try moveMarks(review, from: old, to: new, document: candidate, change: moved.change) }
                        try LampWritingDocumentStore.removeOld(source)
                    }
                    if placed {
                        LampDocumentPublication.record(at: target, from: empty,
                            to: moved.data, source: candidate == name ? .creation : .keptCopy)
                    }
                    LampDocumentPublication.record(at: source, from: before, to: nil, source: .localRemoval)
                    return true
                }
            }
            if try place(name) { return true }
            guard let device else { return false }
            // A retry after placement must find the same name even if
            // the next pass runs days later.
            let modified = LampFileModification.date(of: source) ?? date
            let copy = LampWritingWorkspaceLayout.keptCopyName(of: name, device: device, at: modified) {
                let url = folder.appendingPathComponent($0)
                guard fm.fileExists(atPath: url.path) else { return false }
                return (try? LampWritingDocumentStore.regularFileIsPresent(at: url)) != true
                    || (try? Data(contentsOf: url)) != moved.data
            }
            guard try place(copy) else { throw CocoaError(.fileWriteFileExists) }
            return true
        }
    }
}
