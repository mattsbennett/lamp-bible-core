import Foundation
import LampModuleKit

/// How loud a line of a pass's log is.
public enum LampSyncLogLevel: Sendable {
    case info, notice, warning
}

/// Where a pass's log goes, which is the client's: core keeps none. The
/// message may be shown to anyone; `privateDetail`, a path or an ID that
/// can carry words from a title, is for a log that keeps it private.
public typealias LampSyncLog = @Sendable (
    _ level: LampSyncLogLevel, _ message: String, _ privateDetail: String?
) -> Void

/// A library's side of a pass over `LampLibrary`: installing one file,
/// merging the ones both sides changed, and removing one deleted elsewhere.
///
/// Each install is the same library call the archive pass made for that
/// kind of file; a file arrives on its own rather than inside a
/// library-sized archive. Documents are always carried. Other workspace
/// files travel as a tree when the client enables them.
///
/// If you drive your own pass, create one side per pass. Use it in
/// `receiving`, during the gather and for that pass's `deleteLocally` calls.
/// You can gather the personal kinds together or in separate calls to
/// `editableCollections` on that same side, once per kind in any order.
/// Before reading your records, forget `pendingErasure()`'s paths at every
/// source, including every path under a listed folder. Pass that snapshot
/// as `pendingErasure` and forward `heldBack(from:)` to this side so an erase
/// since that snapshot can stop publication. Once the records are saved,
/// call `clearPendingErasure(_:)` with the same snapshot.
/// Apply the incoming personal ledger only through `applyPersonalDeletionLedger(_:from:)`
/// and record each installed archive with `noteInstalledArchive`, passing
/// your records and removal status for its save time.
/// Call `noteAgreed(path:digest:)` when saving records for editable modules.
/// Let `LampSyncBundlePass.ChangedDuringPass` propagate unwrapped from
/// `deleteLocally` so the pass defers the deletion and keeps the file record.
public struct LampSyncLibrarySide: LampSyncSourceLibrary {
    /// Only paths merged by install can be held without a file.
    /// The published path identifies
    /// a personal collection even when the phone marks other modules editable.
    public static func mergedIntoTheLibrary(_ path: String) -> Bool {
        mergedKind(of: path) != nil
    }

    private static func mergedKind(of path: String) -> LampPersonalDataKind? {
        switch LampSyncFolderLayout.kind(of: path) {
        case .module(.highlights): .highlights
        case .module(.notes) where LampSyncLocalDeletion.target(of: path) == .collection: .notes
        case .module(.devotionals) where LampSyncLocalDeletion.target(of: path) == .collection: .writing
        default: nil
        }
    }

    /// The IDs the editable collections are published under, which are
    /// core's: `Notes/notes.lamp` and, since bundle format 4,
    /// `Writing/writing.lamp`. The library's own are `personal-notes` and
    /// `personal-devotionals`; its export writes the published ID into the
    /// module (`personalArchive(_:moduleID:)`), and its import merges by item,
    /// whatever ID the module carries.
    public static let remoteNotesModuleID = LampSyncLocalDeletion.notesCollectionID
    public static let remoteWritingModuleID = LampSyncLocalDeletion.writingCollectionID

    public enum PassError: LocalizedError, Equatable {
        case unsupported(String)
        case refusedToDeleteACollection(String)
        case missingRemoteFile(String)
        case deletedHereDuringThePass(String, here: String = LampSyncLibraryPass.defaultHere)
        case erasedHereDuringThePass(String, here: String = LampSyncLibraryPass.defaultHere)
        /// Something other than a file is where it goes: a folder, whose
        /// contents installing would delete, or a link.
        case occupied(String, here: String = LampSyncLibraryPass.defaultHere)
        /// Another picture is already where it goes, which a picture's path,
        /// fixed at its bytes, never replaces.
        case anotherPictureIsHere(String, here: String = LampSyncLibraryPass.defaultHere)
        /// The deck deleted elsewhere is not the one in the file here, named
        /// by its title, or nil where the file does not say.
        case anotherDeckIsHere(String?, here: String = LampSyncLibraryPass.defaultHere)
        /// A deck both sides changed, with every name a kept version could
        /// take used. The first of those names.
        case noRoomToKeepADeck(String, here: String = LampSyncLibraryPass.defaultHere)

        public var errorDescription: String? {
            switch self {
            case .unsupported(let path):
                "Sync does not yet handle \(path)."
            case .refusedToDeleteACollection(let path):
                "\(path) holds your own writing, so sync will not delete it here."
            case .missingRemoteFile(let path):
                "\(path) is named by the library but is not on the server."
            case .deletedHereDuringThePass(let path, let here):
                "\(path) was deleted on \(here) while sync was running, so it was left deleted."
            case .erasedHereDuringThePass(let path, let here):
                "\(path) was erased on \(here) while sync was running, so it was left for the next sync."
            case .occupied(let path, let here):
                "\(path) was not installed: a folder or a link is where it goes on \(here), so it was left alone."
            case .anotherPictureIsHere(let path, let here):
                "\(path) was not installed: a different picture is already where it goes on \(here), so it was left alone."
            case .anotherDeckIsHere(let title?, let here):
                "the presentation deleted on another device isn\u{2019}t the one on \(here), \u{201C}\(title)\u{201D}, "
                    + "which was left as it is and syncs once it\u{2019}s changed."
            case .anotherDeckIsHere(nil, let here):
                "a presentation was deleted on another device, and Lamp can\u{2019}t tell whether it\u{2019}s the one "
                    + "on \(here), which was left as it is."
            case .noRoomToKeepADeck(let name, let here):
                "it was changed on \(here) and on another device, and Lamp has kept so many versions beside it that "
                    + "there is no room for one more. Neither was changed. Move the files whose names start with "
                    + "\u{201C}\(name)\u{201D} to another folder."
            }
        }
    }

    /// Says in the log what a module arriving with its own media files
    /// (pictures and recordings) left alone: a file kept because another of
    /// its name was here (owner, D6), one with no place here, and those a
    /// kind of module carries that
    /// this version places none for. The pass goes on either way: the text
    /// is in, and what is here is what the next pass publishes. Counts and
    /// the layout folder are public; the module's path is private, since an
    /// ID can carry words from a title.
    func logMedia(_ report: LampModuleMediaReport, of path: String) {
        let leftAlone = report.files.filter {
            if case .leftAlone = $0.outcome { return true }
            return false
        }.count
        guard leftAlone > 0 || report.skippedForKind > 0 else { return }
        let folder = LampPath.components(path).first ?? ""
        log(
            .warning,
            "A module in \(folder) arrived with media files inside it: \(leftAlone) left alone here, "
                + "\(report.skippedForKind) skipped for its kind",
            path
        )
    }

    /// The gather counts owners separately for each kind of media.
    public final class Placement: @unchecked Sendable {
        private let lock = NSLock()
        private var placements: [LampBookMediaFiles.Kind: LampPlainMediaPlacement] = [:]

        public init() {}

        public func set(_ placement: LampPlainMediaPlacement) {
            lock.withLock { placements[placement.kind] = placement }
        }

        func existing(_ kind: LampBookMediaFiles.Kind) -> LampPlainMediaPlacement? {
            lock.withLock { placements[kind] }
        }

        func current(_ kind: LampBookMediaFiles.Kind, orMake make: () -> LampPlainMediaPlacement) -> LampPlainMediaPlacement {
            lock.withLock {
                if let placement = placements[kind] { return placement }
                let made = make()
                placements[kind] = made
                return made
            }
        }
    }

    /// What the gather read of installed archives and editable collections,
    /// so `install` can tell whether the reader changed one since.
    ///
    /// The pass plans from the gathered export, and an edit made to the
    /// library afterwards leaves that file as it was, so the pass can't see
    /// it. Recording this device's export after the install as agreed would
    /// then record the edit as sent, and nothing would publish it until the
    /// collection changed again. Notes and writings are told by the
    /// library's revision for their kind, highlights by the set's document.
    /// A reference, like `Placement`, since the gather and the installs are
    /// calls on one value.
    final class Gathered: @unchecked Sendable {
        private let lock = NSLock()
        // A delete can land during the download, before install asks the
        // library what it holds. Such a file must never become an install.
        private var modules: [LampModuleKind: [LampExactID: LampLibrary.PersonalRevision]] = [:]
        private var removedWritings: [LampExactID: [String]] = [:]
        private var kept: [LampExactID: LampSyncKeptExport] = [:]

        /// The latest export of each writings file.
        private var exports: [LampExactID: LampLibrary.SyncWritings] = [:]
        private var unverified = Set<LampExactID>()
        private var heldBack = Set<LampExactID>()

        func exported(_ path: String, _ writings: LampLibrary.SyncWritings?) {
            lock.withLock { exports[LampExactID(path)] = writings }
        }

        func holdsUnsentWritings(at path: String) -> Bool {
            lock.withLock { exports[LampExactID(path)]?.unsent.isEmpty == false }
        }

        /// Whether the latest export repeats rows, or leaves them out, over
        /// other words here, from a copy this device hasn't merged. Agreeing
        /// that copy would then count another device's version as seen.
        func repeatsUnmergedRows(at path: String) -> Bool {
            lock.withLock { unverified.contains(LampExactID(path)) && exports[LampExactID(path)]?.waits == true }
        }

        /// Whether what an export repeats of the server's file was read at the
        /// revision this device last agreed.
        func serverRows(at path: String, areVerified: Bool) {
            lock.withLock {
                if areVerified { unverified.remove(LampExactID(path)) } else { unverified.insert(LampExactID(path)) }
            }
        }

        /// Of these files, those not to be sent, since what they repeat isn't
        /// known to be the server's own.
        func holdBackUnverified(_ paths: Set<String>) -> Set<String> {
            lock.withLock {
                let found = paths.filter { unverified.contains(LampExactID($0)) }
                heldBack.formUnion(found.map(LampExactID.init))
                return found
            }
        }

        var heldBackUnverified: Bool { lock.withLock { !heldBack.isEmpty } }

        var writings: [(path: String, export: LampLibrary.SyncWritings)] {
            lock.withLock { exports.sorted { $0.key < $1.key }.map { ($0.key.string, $0.value) } }
        }

        func keep(_ file: LampSyncKeptExport?, over path: String) {
            lock.withLock { kept[LampExactID(path)] = file }
        }

        func takeKept(_ path: String) -> LampSyncKeptExport? {
            lock.withLock { kept.removeValue(forKey: LampExactID(path)) }
        }

        /// The files last taken in with nothing left out, and the writings
        /// that came at each path.
        private var whole = Set<LampExactID>(), arrived: [LampExactID: Set<LampExactID>] = [:]

        /// `unsent` are the writings in no file this device would send. One
        /// that came in an earlier copy of this file counts against a later
        /// one that lacks it.
        func tookIn(
            _ path: String, everything: Bool, writings: Set<LampExactID> = [], unsent: Set<LampExactID> = []
        ) {
            let path = LampExactID(path)
            lock.withLock {
                arrived[path, default: []].formUnion(writings)
                if everything, unsent.isDisjoint(with: arrived[path] ?? []) { whole.insert(path) } else { whole.remove(path) }
            }
        }

        func tookInEverything(at path: String) -> Bool { lock.withLock { whole.contains(LampExactID(path)) } }

        private var observedArchives: [LampExactID: LampFileIdentity] = [:]

        func observedArchive(_ path: String, identity: LampFileIdentity) {
            lock.withLock { observedArchives[LampExactID(path)] = identity }
        }

        func observedArchive(_ path: String) -> LampFileIdentity? {
            lock.withLock { observedArchives[LampExactID(path)] }
        }

        func appliedLedger(removing writings: [LampExactID: [String]]) {
            lock.withLock {
                for (module, ids) in writings { removedWritings[module, default: []] += ids }
            }
        }

        func writingsRemovedByLedger(in id: String) -> [String] {
            lock.withLock { removedWritings[LampExactID(id)] ?? [] }
        }

        func recordModules(
            of kind: LampModuleKind, from modules: [LampLibrary.EditableModuleState]
        ) -> [LampLibrary.EditableModuleState] {
            let states = modules.filter { $0.module.kind == kind }
            let revisions = Dictionary(uniqueKeysWithValues: states.map { (LampExactID($0.module.id), $0.revision) })
            lock.withLock { self.modules[kind] = revisions }
            return states
        }

        func moduleIDs(of kind: LampModuleKind) -> Set<LampExactID> {
            lock.withLock { Set((modules[kind] ?? [:]).keys) }
        }

        func revision(of id: String, kind: LampModuleKind) -> LampLibrary.PersonalRevision? {
            lock.withLock { modules[kind]?[LampExactID(id)] }
        }

        private var revisions: [LampPersonalItemKind: LampLibrary.PersonalRevision] = [:]

        func revision(of kind: LampPersonalItemKind) -> LampLibrary.PersonalRevision? {
            lock.withLock { revisions[kind] }
        }

        // Reconcile exports again after install. Keep the import's revision
        // even when the install couldn't agree with the gather.
        private var imported: [LampPersonalItemKind: LampLibrary.PersonalRevision] = [:]

        func revisionAfterImport(_ kind: LampPersonalItemKind) -> LampLibrary.PersonalRevision? {
            lock.withLock { imported[kind] }
        }

        /// Each highlight set's state (`highlightState`), by set ID, whatever
        /// module it is published as. Nil until a highlights gather starts.
        private var highlights: [LampExactID: String]?
        private var names = HighlightNames()

        var highlightNames: HighlightNames { lock.withLock { names } }

        func gathered(_ kind: LampPersonalItemKind, at revision: LampLibrary.PersonalRevision) {
            lock.withLock { revisions[kind] = revision }
        }

        func gatheringHighlights() {
            // A failed gather can't vouch for any set. Keep the last complete
            // map so a deletion can't fall back to an older name on a retry.
            lock.withLock { highlights = [:] }
        }

        func gathered(highlights states: [LampExactID: String], names: HighlightNames) {
            lock.withLock {
                highlights = states
                self.names = names
            }
        }

        /// Whether nothing changed the collection since the gather, and
        /// nothing between its import and the export after it; if so, what
        /// the export holds is what is agreed from here on in this pass.
        func agrees(
            _ kind: LampPersonalItemKind,
            before: LampLibrary.PersonalRevision, after: LampLibrary.PersonalRevision, trailing: LampLibrary.PersonalRevision
        ) -> Bool {
            lock.withLock {
                imported[kind] = after
                guard LampSyncLibrarySide.agreed(
                    gathered: revisions[kind], before: before, after: after, trailing: trailing
                ) else { return false }
                revisions[kind] = trailing
                return true
            }
        }

        /// The same for a highlight set, by its state before the import
        /// (nil where the set wasn't here) and after it. A set the gather
        /// didn't read is changed, unless no gather ran.
        func agrees(highlightSet setID: String, before: String?, after: String) -> Bool {
            lock.withLock {
                guard let gathered = highlights else { return true }
                let key = LampExactID(setID)
                guard gathered[key] == before else { return false }
                highlights?[key] = after
                return true
            }
        }
    }

    /// Whether the export taken after an install may be recorded as agreed:
    /// the collection's revision when the import began is the one the gather
    /// read (nil where nothing was gathered, as when the library is used
    /// without a pass), and nothing moved it between the import and the
    /// export.
    static func agreed<Revision: Equatable>(
        gathered: Revision?, before: Revision, after: Revision, trailing: Revision
    ) -> Bool {
        (gathered == nil || gathered == before) && after == trailing
    }

    /// What a highlight set is compared by: everything its module would
    /// carry, apart from the module ID it is published as. The set's own
    /// fields and themes still count if the document can't be read.
    static func highlightState(_ set: LampHighlightSet, themes: [LampHighlightTheme], document: Data?) -> String {
        var fields = [set.name, set.description ?? "", set.translationID, "\(set.lastModified.timeIntervalSince1970)"]
        fields += themes.map { [$0.color, "\($0.style.rawValue)", $0.name, $0.description ?? ""].joined(separator: "\u{1}") }
        fields.append(document.map { LampSyncContentRevision.digest(for: $0) } ?? "no highlights")
        return LampSyncContentRevision.digest(for: Data(fields.joined(separator: "\u{0}").utf8))
    }

    /// `highlightState` of a set as core read it around an import.
    static func highlightState(_ synced: LampLibrary.SyncedHighlightSet) -> String {
        highlightState(synced.set, themes: synced.themes, document: synced.document?.jsonData)
    }

    /// The calls that put a picture in place without replacing anything:
    /// core's (`LampExclusivePlacement`), so a test can hand in ones that
    /// fail as a volume without them does.
    public typealias ExclusiveMoves = LampExclusivePlacement.Moves

    /// What a pass learns from the files it installs, for the caller to keep.
    ///
    /// A reference because installing happens inside the pass, which holds
    /// the records exclusively while it runs.
    public final class Learned: @unchecked Sendable {
        /// The publication names learned for this source during the pass.
        public var highlightModuleIDsBySet: [LampExactID: String] { lock.withLock { highlights } }

        public struct SkippedItem: Equatable, Sendable {
            public let path: String
            public let kind: LampPersonalItemKind
            public let title: String
        }

        private let lock = NSLock()
        // Writing sorts before WritingMedia. Keep the response metadata
        // for the planned download without retaining the picture's bytes.
        typealias FetchedMedia = (url: URL, revision: String?, digest: String)
        private var fetched: [LampExactID: FetchedMedia] = [:]

        func note(fetched file: LampSyncRemoteFile, at path: String, placedAt url: URL) {
            let digest = LampSyncContentRevision.digest(for: file.data)
            lock.withLock { fetched[LampExactID(path)] = (url, file.revision, digest) }
        }

        func fetchedMedia(_ path: String) -> FetchedMedia? {
            lock.withLock { fetched[LampExactID(path)] }
        }

        private var sourcesThere = LampWorkspaceSync.ServerSources()

        /// What the gather learned of sources, for the import after it.
        var serverSources: LampWorkspaceSync.ServerSources {
            get { lock.withLock { sourcesThere } }
            set { lock.withLock { sourcesThere = newValue } }
        }

        private var highlights: [LampExactID: String] = [:]
        private var folds: [LampLibrary.HighlightSetFold] = []
        private var afterInstallFold: LampPersonalDeletionLedger?

        // Bundle contribution cannot await a read. Keep the re-keyed
        // entries with the pass that sends the survivor's file.
        var foldedLedger: LampPersonalDeletionLedger? {
            get { lock.withLock { afterInstallFold } }
            set { lock.withLock { afterInstallFold = newValue } }
        }

        public var foldedHighlightSets: [LampLibrary.HighlightSetFold] { lock.withLock { folds } }

        func forgetUnpublishedName(_ id: LampExactID) {
            lock.withLock { highlights[id] = nil }
        }

        func noteDefaultFold(_ fold: LampLibrary.HighlightSetFold) {
            lock.withLock { folds.append(fold) }
        }

        func note(_ fold: LampLibrary.HighlightSetFold, moduleID: String) {
            lock.withLock {
                folds.append(fold)
                highlights[LampExactID(fold.from)] = nil
                highlights[LampExactID(fold.into)] = moduleID
            }
        }

        private var skipped: [SkippedItem] = []
        public var skippedItems: [SkippedItem] { lock.withLock { skipped } }

        private var rescues: [LampRescueNotice] = []
        /// Local rescues committed during this pass, also pending in the library until acknowledged.
        public var rescued: [LampRescueNotice] { lock.withLock { rescues } }

        func note(rescue: LampRescueNotice) {
            lock.withLock { rescues.append(rescue) }
        }

        private var deferred: Set<String> = []
        public var deferredMerges: Set<String> { lock.withLock { deferred } }

        func deferMerges(_ paths: Set<String>) {
            lock.withLock { deferred.formUnion(paths) }
        }

        public func note(skipped item: SkippedItem) {
            lock.withLock { skipped.append(item) }
        }

        private var gatheredDecks: [LampExactID: LampDatabaseFileRevision]?

        /// The decks the gather held, by the path each is synced at.
        func note(gatheredDecks: [LampExactID: LampDatabaseFileRevision]) {
            lock.withLock { self.gatheredDecks = gatheredDecks }
        }

        /// Whether the deck in this file is the one the gather held at the
        /// path, unchanged. Without a gather nothing was planned from it.
        func gathered(_ file: URL, at path: String) -> Bool {
            guard let held = lock.withLock({ gatheredDecks }) else { return true }
            guard let revision = held[LampExactID(path)] else { return false }
            return revision == (try? LampDatabaseFileRevision(url: file))
        }

        private var notTheirs = LampPresentationDeckDeletionLedger()
        /// The decks deleted here whose deletions the gather found are not
        /// the server's.
        var deckDeletionsNotTheirs: LampPresentationDeckDeletionLedger { lock.withLock { notTheirs } }

        func note(deckDeletionsNotTheirs ledger: LampPresentationDeckDeletionLedger) { lock.withLock { notTheirs = ledger } }

        private var undated: Set<LampExactID> = []
        /// The decks taken from the server at a revision its manifest gives
        /// no date for.
        var undatedDecks: Set<LampExactID> { lock.withLock { undated } }

        func note(undatedDeck path: String) { lock.withLock { _ = undated.insert(LampExactID(path)) } }

        private var damagedDecks: [(path: String, keptAs: String)] = []
        /// The deck files that stated no ID and gave way to the server's
        /// copy, and the name each is kept under beside it.
        var replacedDecks: [(path: String, keptAs: String)] { lock.withLock { damagedDecks } }

        func note(damagedDeck keptAs: String, at path: String) {
            lock.withLock { damagedDecks.append((path, keptAs)) }
        }

        private var kept: [(path: String, keptAs: String, outcome: LampPresentationDeckConflict)] = []
        /// The decks both sides changed, whose version lost, and the name
        /// that one is kept under beside the deck.
        var keptDecks: [(path: String, keptAs: String, outcome: LampPresentationDeckConflict)] { lock.withLock { kept } }

        func note(keptDeck keptAs: String, as outcome: LampPresentationDeckConflict, at path: String) {
            lock.withLock { kept.append((path, keptAs, outcome)) }
        }

        public init() {}

        public func note(setID: String, moduleID: String) {
            lock.withLock { highlights[LampExactID(setID)] = moduleID }
        }
    }

    private let library: LampLibrary
    private let workspace: URL
    private let fileManager: FileManager
    private let defaults: UserDefaults
    private let learned: Learned
    private let pendingErasure: LampLibrary.PendingErasure?
    /// A tombstone names a module path. Fall back to the set the client
    /// knew at the start of the pass if the gather has no name for it.
    private let highlightSetIDsByModule: [LampExactID: String]
    private let readRemote: (String) async throws -> Data?
    /// Reads the server's own copy of a writings file, for a gather that
    /// has to leave a writing there as it is. Without one such a file is refused.
    struct ServerWritings {
        let source: String
        let read: (String) async throws -> LampSyncRemoteFile?
        /// The revision this device last agreed at a path. An upload is
        /// planned only while the server is still at it.
        let agreedRevision: (String) -> String?
        let agreedDigest: (String) -> String?

        func key(_ path: String) -> String { source + "\n" + path }
    }
    var serverWritings: ServerWritings?
    /// Whether a writing with a picture link that leads nowhere goes out
    /// with its words as written. Devices before this version stop syncing
    /// at one, so it stays off until every device accepts them.
    @TaskLocal static var publishesWritingsAsWritten = false
    /// Set by the gather; see `Placement`.
    public let placement: Placement
    // Standalone clients can place pictures before the archive arrives.
    // A library pass has already required the owner and must recheck it.
    var checksPictureOwners = false
    /// Set by the gather; see `Gathered`.
    let gathered = Gathered()
    private let beforePlacingAPicture: (@Sendable (URL) -> Void)?
    private let exclusiveMoves: ExclusiveMoves
    private let deviceName: String
    private let here: String
    private let syncsWorkspaceFiles: Bool
    private let openWritings: LampSyncWritingFiles.InUse?
    private let receiver: (any LampDocumentPublicationReceiver)?
    private let log: LampSyncLog

    /// `workspace` is a scratch directory for this pass; `readRemote` fetches
    /// a path's bytes, which only writing attachments need, or gives nil
    /// where the server has no such file. It throws when it can't tell. The device name
    /// labels a kept copy. Editors subscribe to completed publications.
    public init(
        library: LampLibrary,
        workspace: URL,
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard,
        learned: Learned = Learned(),
        pendingErasure: LampLibrary.PendingErasure? = nil,
        highlightSetIDsByModule: [LampExactID: String] = [:],
        placement: Placement = Placement(),
        deviceName: String = "This device",
        syncsWorkspaceFiles: Bool = false,
        openWritings: LampSyncWritingFiles.InUse? = nil,
        here: String = LampSyncLibraryPass.defaultHere,
        receiver: (any LampDocumentPublicationReceiver)? = nil,
        log: @escaping LampSyncLog = { _, _, _ in },
        beforePlacingAPicture: (@Sendable (URL) -> Void)? = nil,
        exclusiveMoves: ExclusiveMoves = .system,
        readRemote: @escaping (String) async throws -> Data?
    ) {
        self.deviceName = deviceName
        self.here = here
        self.syncsWorkspaceFiles = syncsWorkspaceFiles
        self.openWritings = openWritings
        self.receiver = receiver
        self.log = log
        self.exclusiveMoves = exclusiveMoves
        self.placement = placement
        self.beforePlacingAPicture = beforePlacingAPicture
        self.highlightSetIDsByModule = highlightSetIDsByModule
        self.library = library
        self.workspace = workspace
        self.fileManager = fileManager
        self.defaults = defaults
        self.learned = learned
        self.pendingErasure = pendingErasure
        self.readRemote = readRemote
    }

    // MARK: - Gathering

    /// Merges the incoming personal ledger and applies the merged deletions
    /// to writings, notes, highlight sets, highlights and highlight themes.
    ///
    /// In your pass's `receiving` callback, use this as the only application
    /// of each incoming personal ledger, including on a retry. If
    /// `LampSyncBundleLedgers.apply` or `library.applyPersonalDeletionLedger()`
    /// runs first, this side loses the IDs of the writings already removed
    /// and a later module deletion leaves their media folders behind.
    ///
    /// `place` is the server it came from.
    public func applyPersonalDeletionLedger(
        _ incoming: LampPersonalDeletionLedger, from place: LampSyncServersMet.Place
    ) async throws {
        try await LampLibrary.$syncingAt.withValue(place) {
            try await library.takeDeletionLedger(incoming)
            gathered.appliedLedger(removing: try await library.applyLedgerReportingRemovals().moduleWritings)
        }
    }

    /// Describe every installed archive you put in `gathered.local` with
    /// `LampSyncLocalFiles.describe(_:digests:observing:)`. In its observer,
    /// call this method only for a `.module` whose URL is among the installed
    /// archive candidates. An editable export can share the same sync path.
    /// Deletion needs the identity seen with the digest because a fresh pick
    /// can have identical bytes. If you keep your own records, use
    /// `noteInstalledArchive(_:identity:records:source:removedHere:)` instead.
    public func noteInstalledArchive(_ file: LampSyncLocalFile, identity: LampFileIdentity) {
        gathered.observedArchive(file.path, identity: identity)
    }

    /// In the same observer, record the archive for deletion and return its
    /// choice time for `Gathered.savedAt`. Within a pass, adoption and every
    /// call to `noteInstalledArchive` must use the same records snapshot across
    /// all sources (nil if unavailable), source and removal queue. Otherwise
    /// adoption and the gather can date the same file differently.
    ///
    /// Set `removedHere` if the queue contains the exact, case-sensitive path
    /// from `LampInstalledModuleFile.syncPath()`. Ignore the value and map old
    /// `Devotionals/<id>.lamp` keys to `Writing/<id>.lamp` before looking up
    /// the path. If you keep your own queue, pass `recordingRemoval: false`
    /// to `deleteEditableModule` and queue the removal at the returned stamp.
    /// Cancel it on creation through `createEditableModule`, import, restore
    /// or adoption. Core cancels only entries in its own file.
    public func noteInstalledArchive(
        _ file: LampSyncLocalFile, identity: LampFileIdentity, records: LampSyncFileRecords?,
        source: String, removedHere: Bool
    ) -> Int64? {
        noteInstalledArchive(file, identity: identity)
        return LampSyncSavedAt.installedChoice(
            path: file.path, digest: file.digest, modified: LampFileModification.date(of: identity),
            records: records, source: source, removedHere: removedHere
        )
    }

    /// If you drive your own pass, call this after saving a record for an
    /// editable module you uploaded or whose install answered with your own
    /// export. Pass the digest you recorded, at any source. A missing or
    /// superseded export leaves the previous agreement in place. Skip a path
    /// the bundle pass reported through `installedWithoutAgreement`: its
    /// recorded digest is your own export's, but the server may lack rows.
    public func noteAgreed(path: String, digest: String) async throws {
        guard case .module(let id) = LampSyncLocalDeletion.target(of: path) else { return }
        let kind: LampModuleKind
        switch LampSyncFolderLayout.kind(of: path) {
        case .module(.notes): kind = .notes
        case .module(.devotionals): kind = .devotional
        default: return
        }
        try await library.noteAgreed(moduleID: id, kind: kind, digest: digest)
    }

    /// The server has this device's last file at `path`, by the record. With
    /// `allSent` false it may still lack rows the file has.
    func noteWritingsOnServer(path: String, record: LampSyncFileRecords.Record, allSent: Bool) async throws {
        guard let serverWritings, LampSyncFolderLayout.kind(of: path) == .module(.devotionals),
              let id = LampSyncFolderLayout.remoteModuleID(of: path), let digest = record.uploadedDigest else { return }
        try await library.noteWritingsOnServer(
            editableID: LampExactID.same(id, Self.remoteWritingModuleID) ? nil : id, publishedID: id,
            digest: digest, allSent: allSent, revision: record.effectiveRevision, under: serverWritings.key(path)
        )
    }

    // MARK: - Installing

    /// Takes the merged export waiting to be sent over this download.
    public func keptOverInstall(_ path: String) async throws -> LampSyncKeptExport? {
        gathered.takeKept(path)
    }

    /// My Notes, My Writing and the editable modules held here. They merge by
    /// item, and the answer says by value what the file lacks.
    public func settlesCopies(of path: String) async throws -> Bool {
        guard LampSyncFileCopies.mayBeSettled(path), let kind = LampSyncFolderLayout.kind(of: path) else { return false }
        if Self.mergedIntoTheLibrary(path) { return true }
        guard let id = LampSyncFolderLayout.remoteModuleID(of: path), let module = try await library.editableModule(id: id)
        else { return false }
        return kind == .module(LampSyncContentKind(module.kind))
    }

    public func takeInCopy(_ path: String, from url: URL, agreedDigest: String?) async throws -> String? {
        do {
            return try await install(path, from: url, settling: true)
        } catch let copy as LampLibrary.CopyLeftOut {
            reportSkipped(copy.skipped, kind: LampSyncFolderLayout.kind(of: path) == .module(.notes) ? .note : .devotional, path: path)
            return nil
        }
    }

    public func keep(copies: [LampSyncDownloadedFile], of path: String) async throws {
        let kept = LampSyncResolvedCopies(libraryRoot: library.rootURL), now = LampLibrary.nowMilliseconds()
        kept.removeOld(now: now)
        try kept.keep(copies, now: now)
    }

    public func canTakeInWhole(copyOf path: String, at url: URL) async throws -> Bool {
        try LampPersonalFile.isKeptWhole(named(url, as: path), isOfNotes: LampSyncFolderLayout.kind(of: path) == .module(.notes))
    }

    public func tookInEverything(at path: String) async throws -> Bool {
        gathered.tookInEverything(at: path)
    }

    /// Offer a row once per save so a peer that refuses it cannot keep
    /// us sending it. Even a willing peer can skip a restored row if it
    /// reads the file before the bundle update. If it then uploads without
    /// the row, everyone who missed the offer waits for our next change.
    /// Above 32 rows one digest covers the set, so alternating omissions
    /// across three devices can trigger repeat offers.
    private func answer(
        _ path: String, export: (file: URL, digest: String?), unchanged: Bool,
        offers: [String: String], alwaysNew: Bool = false
    ) -> String? {
        let heldBeyondFile = alwaysNew || !offers.isEmpty
        if LampSyncMerge.exportAnswersTheFile(unchanged: unchanged, heldBeyondFile: heldBeyondFile) {
            return export.digest
        }
        // A concurrent edit still waits for a fresh gather. Only a stable
        // merge may be sent over the revision the pass just downloaded.
        if unchanged && heldBeyondFile {
            gathered.keep(LampSyncKeptExport(file: export.file, offers: offers, alwaysNew: alwaysNew), over: path)
        }
        return nil
    }

    /// Call after applying the incoming ledger, before gathering exports.
    /// The keys in both maps are set IDs, including in discovery's result.
    /// Without discovery only the two local default identities can fold.
    public func foldHighlightSets(
        _ names: [LampExactID: String], onServer: [LampExactID: String]?
    ) async throws -> [LampLibrary.HighlightSetFold] {
        var folds: [LampLibrary.HighlightSetFold] = []
        if let onServer {
            folds = try await foldSharedNames(names, onServer: onServer)
        }
        let sets = try await library.highlightSets()
        let ids = Set(sets.map { LampExactID($0.id) }).union(names.keys).union((onServer ?? [:]).keys)
        let twins = Dictionary(grouping: ids, by: \.string).filter { $0.value.count > 1 }
        let byID = Dictionary(uniqueKeysWithValues: sets.map { (LampExactID($0.id), $0) })
        for set in sets where set.moduleID != nil && twins[set.id] == nil {
            let id = "personal-highlights:" + LampTranslationID.original(set.translationID)
            guard let survivor = byID[LampExactID(id)], twins[id] == nil,
                  LampSyncHighlightModules.foldsIntoDefault(set, default: survivor)
            else { continue }
            try Task.checkCancellation()
            if let fold = try await library.foldHighlightSet(set.id, into: id, keepingSurvivorName: true) {
                learned.noteDefaultFold(fold)
                folds.append(fold)
            }
        }
        return folds
    }

    public func foldHighlightSetsSharingAName(
        _ names: [LampExactID: String], onServer: [LampExactID: String]
    ) async throws -> [LampLibrary.HighlightSetFold] {
        try await foldHighlightSets(names, onServer: onServer)
    }

    private func foldSharedNames(
        _ names: [LampExactID: String], onServer: [LampExactID: String]
    ) async throws -> [LampLibrary.HighlightSetFold] {
        let sets = try await library.highlightSets()
        let ids = Set(sets.map { LampExactID($0.id) }).union(names.keys).union(onServer.keys)
        let twins = Dictionary(grouping: ids, by: \.string).filter { $0.value.count > 1 }
        let files = Dictionary(grouping: onServer.keys, by: { LampExactID(onServer[$0]!) })
        let claims = Dictionary(grouping: sets.filter { names[LampExactID($0.id)] != nil }) {
            LampExactID(names[LampExactID($0.id)]!)
        }
        var folds: [LampLibrary.HighlightSetFold] = []
        for (module, holders) in claims where holders.count > 1 {
            guard !holders.contains(where: { twins[$0.id] != nil }) else { continue }
            let file = files[module]?.first?.string
            let translations = Dictionary(grouping: holders) { LampTranslationID.current($0.translationID) }
            for group in translations.values where group.count > 1 {
                // Choose once across the whole group so every report points
                // straight at the final survivor.
                let survivor = group.dropFirst().reduce(group[0].id) {
                    LampSyncHighlightModules.foldSurvivor($0, $1.id, fileSet: file)!
                }
                for set in group where !LampExactID.same(set.id, survivor) {
                    try Task.checkCancellation()
                    if let fold = try await library.foldHighlightSet(set.id, into: survivor) {
                        learned.note(fold, moduleID: module.string)
                        folds.append(fold)
                    }
                }
            }
        }
        return folds
    }

    private func installHighlights(_ path: String, file: URL, setID: String, moduleID: String) async throws -> String? {
        // The file identifies its own set even when the path cannot
        // identify a second set to fold into it.
        let span = try await library.importHighlightSetForSyncReporting(from: file, setID: setID, moduleID: moduleID)
        learned.note(setID: setID, moduleID: moduleID)
        let holder: String?
        do {
            if LampExactID.same(gathered.highlightNames.owners[LampExactID(moduleID)], setID) {
                holder = setID
            } else {
                holder = try await highlightHolder(moduleID: moduleID)
            }
            if let holder, holder == setID, !LampExactID.same(holder, setID) {
                throw LampSyncBundlePass.ChangedDuringPass()
            }
        } catch is LampSyncBundlePass.ChangedDuringPass {
            log(.warning, "Deferred an ambiguous highlight fold", path)
            learned.deferMerges([path])
            return nil
        }
        guard var after = span.after else { return nil }
        var folded = false
        var changedFile = false
        if let holder, !LampExactID.same(holder, setID),
           let into = LampSyncHighlightModules.foldSurvivor(holder, setID, fileSet: setID) {
            let from = LampExactID.same(into, holder) ? setID : holder
            if let report = try await library.foldHighlightSetForSyncReporting(from: from, into: into, moduleID: moduleID) {
                learned.note(report.fold, moduleID: moduleID)
                learned.foldedLedger = try await library.personalDeletionLedger()
                let keepsFileID = LampExactID.same(into, setID)
                let held = keepsFileID ? report.source : report.survivor
                let imported = keepsFileID ? report.survivor : report.source
                guard let result = report.after, let held, let imported,
                      Self.highlightState(imported) == Self.highlightState(after),
                      gathered.agrees(highlightSet: holder, before: Self.highlightState(held), after: Self.highlightState(result))
                else {
                    learned.deferMerges([path])
                    return nil
                }
                changedFile = !keepsFileID || Self.highlightState(after) != Self.highlightState(result)
                after = result
                folded = true
            }
        }
        guard let document = after.document, let exported = try? compileHighlights(document),
              gathered.agrees(highlightSet: setID, before: span.before.map(Self.highlightState), after: Self.highlightState(after))
        else {
            if folded { learned.deferMerges([path]) }
            return nil
        }
        return answer(
            path, export: (exported, try? LampSyncContentRevision.digest(forFileAt: exported)),
            unchanged: true, offers: span.offers, alwaysNew: changedFile
        )
    }

    /// Installs a file, and says what this device then holds at that path.
    ///
    /// An editable collection is merged into the library, so what this device
    /// would publish afterwards is its *own* export of the merged content —
    /// different bytes from the ones that arrived, because the two clients
    /// encode the same values differently. Returning that export's digest is
    /// what stops the two devices trading encodings for ever. Unless the
    /// reader changed the collection while the pass ran (`Gathered`): then
    /// nil, so the change isn't recorded as sent and the next pass publishes
    /// it. A stable merge that kept a row or winning module record beyond
    /// the file offers its export in this pass. Installed files keep the
    /// bytes received.
    @discardableResult
    public func install(_ path: String, from url: URL) async throws -> String? {
        try await install(path, from: url, settling: false)
    }

    private func install(_ path: String, from url: URL, settling: Bool) async throws -> String? {
        gathered.keep(nil, over: path)
        gathered.tookIn(path, everything: false)
        guard let kind = LampSyncFolderLayout.kind(of: path) else {
            throw PassError.unsupported(path)
        }
        switch kind {
        case .module(.highlights):
            let file = try named(url, as: path)
            // The file names the set. Its path names the publication on this source.
            let setID = (try? LampWebDAVPersonalArchiveAdapter.highlightSetID(
                in: try Data(contentsOf: file, options: .mappedIfSafe)
            )) ?? nil
            let moduleID = LampSyncFolderLayout.remoteModuleID(of: path)
            guard let setID, let moduleID else {
                _ = try await library.importPersonalStudyData(from: file, forSync: true, publishedModuleID: moduleID)
                return nil
            }
            return try await installHighlights(path, file: file, setID: setID, moduleID: moduleID)
        case .module(let folder):
            guard let id = LampSyncFolderLayout.remoteModuleID(of: path),
                  let expected = LampModuleKind.allCases.first(where: { LampSyncContentKind($0) == folder })
            else { throw PassError.unsupported(path) }
            if expected == .notes || expected == .devotional {
                let collection = Self.mergedIntoTheLibrary(path)
                let held = collection ? false : try await library.editableModule(id: id) != nil
                switch LampSyncEditableModules.arrivalRoute(
                    collection: collection, heldEditable: held || gathered.revision(of: id, kind: expected) != nil
                ) {
                case .mergeCollection where expected == .notes:
                    let span = try await library.importNotesForSyncReporting(
                        from: try named(url, as: path), settling: settling
                    )
                    gathered.tookIn(path, everything: !span.leftOut)
                    try await downloadNoteMedia()
                    let exported = try await digestOfOwnExport(
                        .notes,
                        remoteModuleID: Self.remoteNotesModuleID, filename: "notes.lamp"
                    )
                    return answer(
                        path, export: exported, unchanged: try await agrees(.note, (span.before, span.after)),
                        offers: span.offers
                    )
                case .mergeCollection:
                    let span = try await installWritings(path: path, from: try named(url, as: path), settling: settling)
                    let (file, unsent) = try await exportWritings(editableID: nil, path: path, over: .arriving(url))
                    gathered.tookIn(path, everything: !span.leftOut, writings: span.incomingIDs, unsent: unsent)
                    return answer(
                        path, export: (file, try? LampSyncContentRevision.digest(forFileAt: file)),
                        unchanged: try await agrees(.devotional, (span.before, span.after)),
                        offers: Self.offers(span.offers, without: unsent)
                    )
                case .mergeModule:
                    return try await mergeEditableModule(id: id, kind: expected, path: path, from: url, settling: settling)
                case .install: break
                }
            }
            // Commentary and lexicon pictures arrive as manifest members.
            // A module carrying its own pictures in a `module_media`
            // table, put on the server by hand, has them placed by core,
            // never over anything, and is stored without them. Nil still: the digest
            // recorded is the one downloaded, so the next pass sees the
            // stored module differ and publishes it stripped, and the
            // pictures beside it as members of their own (plan D7).
            let installation = try await library.installReporting(
                from: try named(url, as: path), dating: .fetched, expectedID: id, expectedKind: expected
            )
            let installed = installation.module
            logMedia(installation.media, of: path)
            // And counts for the folders its pictures, and others', go in,
            // before any picture is placed: the pass installs modules first,
            // and may install one the gather never saw, from the listing.
            let kind = LampModuleMedia.folderKind(installed.kind)
            if kind.usesPlainNames { placement.existing(kind)?.add(installed.id) }
            return nil
        case .deck:
            try installDeck(from: url, remotePath: path)
            return nil
        case .deckAsset:
            try installFile(from: url, to: deckStore.assetsDirectoryURL, named: path)
            return nil
        case .bookMedia:
            try await installBookMedia(from: url, remotePath: path)
            return nil
        case .commentaryMedia:
            try await installPlainMedia(.commentary, from: url, remotePath: path)
            return nil
        case .dictionaryMedia:
            try await installPlainMedia(.dictionary, from: url, remotePath: path)
            return nil
        case .writingReview:
            // Merged into the copy here, never put over it: this device may
            // hold clears the server's copy has not seen. What differs from
            // the download goes back up, by the plan's comparison on the next
            // pass, or by `reconcile` when both sides changed.
            try takeInReview(path, from: url, sendsTheRest: false)
            return nil
        case .writingDocument:
            // Asked without knowing what was last agreed: an edit held here
            // is kept as a copy, which loses nothing.
            try await takeInDocument(path, from: url, agreedDigest: nil)
            return nil
        case .workspaceFile:
            // Staged, not installed: a workspace is a tree with one importer,
            // so what arrives is gathered and taken in by `finishInstalling`.
            guard syncsWorkspaceFiles else { throw PassError.unsupported(path) }
            try stageWorkspaceFile(from: url, remotePath: path)
            return nil
        case .noteMedia where LampSyncLocalFiles.isNoteModuleMedia(path):
            // A notes module's pictures are not inside its .lamp, so they
            // arrive on their own as a book's do.
            try await installNoteModuleMedia(from: url, remotePath: path)
            return nil
        case .noteMedia, .devotionalMedia:
            // One of the reader's own attachments, arriving on its own.
            //
            // Both used to be refused here, on the grounds that the notes
            // and writings collections fetch their own — but those steps run
            // only when the collection file itself arrives. A picture that
            // failed to come down once, with nothing written since, was then
            // planned every pass and refused every pass, for ever: the only
            // way out was somebody editing the writing on the *other*
            // device, which republishes the collection and sets the fetch
            // going again. The path says which owner it belongs to, which is
            // all that is needed to put it away.
            try installPersonalMedia(from: url, remotePath: path, kind: kind)
            return nil
        }
    }

    /// Notes arrive with their attachments, as writings do.
    ///
    /// Every note the library now holds is asked for, not only the ones in
    /// the file that arrived: the download skips what is already on disk, so
    /// asking widely costs a directory check per file and catches a note
    /// whose picture failed to arrive on an earlier pass.
    private func downloadNoteMedia() async throws {
        let owners = try await library.personalNotesWithMedia().map {
            LampSyncDevotionalMedia.Owner(
                id: LampLibrary.noteMediaOwnerID($0.reference), mediaJSON: $0.mediaJSON
            )
        }
        guard !owners.isEmpty else { return }
        try await LampSyncDevotionalMedia.downloadToLibrary(
            scope: .note, owners: owners, from: Self.remoteNotesModuleID, into: library.rootURL
        ) { path in
            try await readRemote(path)
        }
    }

    /// Writings arrive with their attachments, which the module names.
    /// Returns the writings' revision either side of the import.
    @discardableResult
    private func installWritings(
        path: String, from url: URL, settling: Bool = false
    ) async throws -> (
        before: LampLibrary.PersonalRevision, after: LampLibrary.PersonalRevision, offers: [String: String],
        incomingIDs: Set<LampExactID>, leftOut: Bool
    ) {
        let span = try await library.importWritingsForSyncReporting(from: url, settling: settling)
        let retained = try await library.personalDevotionals()
            .filter { span.incomingIDs.contains(LampExactID($0.id)) }
        try await LampSyncDevotionalMedia.downloadToLibrary(
            for: retained, from: Self.remoteWritingModuleID, into: library.rootURL,
            skippingUnusableNames: true, readRemote: readRemote
        )
        reportSkipped(span.skipped, kind: .devotional, path: path)
        return (span.before, span.after, span.offers, span.incomingIDs, span.leftOut)
    }

    private func reportSkipped(_ items: [(id: String, title: String)], kind: LampPersonalItemKind, path: String) {
        for item in items {
            let noun = kind == .note ? "note" : "writing"
            log(.warning, "Skipped a \(noun) held by another module", item.id)
            learned.note(skipped: .init(path: path, kind: kind, title: item.title))
        }
    }

    private func mergeEditableModule(
        id: String, kind: LampModuleKind, path: String, from url: URL, settling: Bool
    ) async throws -> String? {
        let span: LampLibrary.EditableModuleSyncSpan
        do {
            span = try await library.mergeEditableModuleForSync(
                from: url, expectedID: id, expectedKind: kind, settling: settling
            )
        } catch LampLibraryError.moduleNotFound {
            if try await heldBack(from: [path]).contains(path) {
                throw PassError.erasedHereDuringThePass(path, here: here)
            }
            throw PassError.deletedHereDuringThePass(path, here: here)
        }
        let result = span.result
        if kind == .devotional {
            // Fetch what the writings name. One the server doesn't have
            // leaves the words whole, and is asked for again as a member.
            let retained = try await library.storedWritings(moduleID: id)
                .filter { result.incomingWritingIDs.contains(LampExactID($0.id)) }
            try await LampSyncDevotionalMedia.downloadToLibrary(
                for: retained, from: id, into: library.rootURL, skippingUnusableNames: true, readRemote: readRemote
            )
        }
        let itemKind: LampPersonalItemKind = kind == .notes ? .note : .devotional
        reportSkipped(result.skipped, kind: itemKind, path: path)
        let file: URL?
        var unsent = Set<LampExactID>()
        do {
            (file, unsent) = try await exportEditableModule(id: id, path: path, over: .arriving(url))
            gathered.tookIn(path, everything: !result.leftOut, writings: result.incomingWritingIDs, unsent: unsent)
        } catch {
            try Task.checkCancellation()
            file = nil
        }
        // The merge changed the shared revision even if the export failed.
        // Check it for later installs of this kind in the same pass.
        let unchanged = try await agrees(itemKind, (span.before, span.after))
        guard let file else { return nil }
        let agrees = LampSyncEditableModules.answersOwnExport(
            unchanged: unchanged, held: result.heldRecord ?? result.arrivedRecord, arrived: result.arrivedRecord
        )
        return answer(
            path, export: (file, try? LampSyncContentRevision.digest(forFileAt: file)),
            unchanged: unchanged, offers: Self.offers(result.offers, without: unsent), alwaysNew: !agrees
        )
    }

    /// `Gathered.agrees`, with the revision read after the export.
    private func agrees(
        _ kind: LampPersonalItemKind, _ span: (before: LampLibrary.PersonalRevision, after: LampLibrary.PersonalRevision)
    ) async throws -> Bool {
        let trailing = try await library.personalRevision(of: kind)
        return gathered.agrees(kind, before: span.before, after: span.after, trailing: trailing)
    }

    /// A book's pictures are not inside its module — `media_json` holds only
    /// their metadata — so these files are the library's only copy, and a
    /// library without them shows the book with its pictures missing.
    ///
    /// Installed where core's `LampBookMediaFiles` says this library's
    /// reader finds it: `Media/Books/<module>/`, the only folder a sync
    /// writes.
    /// A notes module's picture, under `Media/Notes/<module>/`, which is
    /// where `LampLibrary.noteMediaURL` looks for it. Keyed by the module
    /// rather than a verse: the module declares its pictures once and its
    /// notes point at them by id.
    /// One of the reader's own attachments, under `Media/<scope>/<owner>/`,
    /// which is where the resolvers look for it: a verse for a note, a
    /// writing for a writing.
    ///
    /// Both kinds carry the owner in the same place —
    /// `<Dir>/<module>/<owner>/<file>` — so one routine serves them, and
    /// anything else of that kind (a module's pictures, keyed differently)
    /// does not reach here.
    private func installPersonalMedia(
        from url: URL, remotePath: String, kind: LampSyncFileKind
    ) throws {
        let scope: LampMediaScope = kind == .noteMedia ? .note : .devotional
        let components = LampPath.components(remotePath)
        // A legacy module picture also has a verse segment. Only My
        // Notes can write to the shared verse folder.
        guard components.count == 4 else { throw PassError.unsupported(remotePath) }
        if kind == .noteMedia, !LampExactID.same(components[1], Self.remoteNotesModuleID) { return }
        guard let destination = LampPortableDevotionalMedia.folderURL(
            rootURL: library.rootURL, scope: scope, ownerID: components[2]
        )?.appendingPathComponent(components[3])
        else { throw PassError.unsupported(remotePath) }
        try LampLibrary.placePersonalMedia(at: destination, in: library.rootURL, fileManager: fileManager, replacing: true) {
            try fileManager.copyItem(at: url, to: $0)
        }
    }

    private func installNoteModuleMedia(from url: URL, remotePath: String) async throws {
        let components = LampPath.components(remotePath)
        guard components.count == 3,
              let destination = LampPortableDevotionalMedia.folderURL(
                  rootURL: library.rootURL, scope: .note,
                  ownerID: LampLibrary.noteModuleMediaOwnerID(components[1])
              )?.appendingPathComponent(components[2])
        else { throw PassError.unsupported(remotePath) }
        try await library.withNoteModuleMediaFolder(moduleID: components[1]) { heldEditable in
            if heldEditable {
                try placeIfAbsent(url, at: destination, remotePath: remotePath)
            } else {
                try place(url, at: destination)
            }
        }
    }

    private func place(_ url: URL, at destination: URL) throws {
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: url, to: destination)
    }

    private func installBookMedia(from url: URL, remotePath: String) async throws {
        let root = library.rootURL
        guard let destination = LampBookMediaFiles.installURL(forRemotePath: remotePath, folders: {
            LampBookMediaFiles.libraryFolders(libraryRootURL: root, moduleID: $0)
        }) else { throw PassError.unsupported(remotePath) }
        try await placeModulePicture(.book, from: url, at: destination, remotePath: remotePath)
    }

    private func installPlainMedia(_ kind: LampBookMediaFiles.Kind, from url: URL, remotePath: String) async throws {
        try Task.checkCancellation()
        let owner = try await mediaPlacement(kind)
        try Task.checkCancellation()
        guard let destination = owner.destination(forRemotePath: remotePath),
              let moduleID = LampPath.components(remotePath).dropFirst().first,
              owner.isStillNamedAsItself(moduleID)
        else { throw PassError.unsupported(remotePath) }
        try await placeModulePicture(kind, from: url, at: destination, remotePath: remotePath)
    }

    private func placeModulePicture(
        _ kind: LampBookMediaFiles.Kind, from url: URL, at destination: URL, remotePath: String
    ) async throws {
        // The archive may itself have carried a picture to this path.
        guard checksPictureOwners else {
            return try placeIfAbsent(url, at: destination, remotePath: remotePath)
        }
        let id = LampPath.components(remotePath)[1]
        try await library.withInstalledPictureOwner(id: id, kind: kind.moduleKind) {
            try placeIfAbsent(url, at: destination, remotePath: remotePath)
        }
    }

    /// Puts a picture where nothing is, and never over anything.
    ///
    /// What is already there may be the person's: a picture of another
    /// spelling the volume takes for this one (`Map.png` for `map.png`), one
    /// put there while the download ran, or a folder. So the picture is
    /// staged whole, and moved in only where the place is still empty
    /// (`RENAME_EXCL`); nothing at the destination is ever removed, and the
    /// final path never holds part of a picture. The same bytes already
    /// there are the install done; other bytes, or anything but a file, are
    /// left alone and reported (`decisions/0013`), and the pass records
    /// nothing.
    ///
    /// Staged in sync's own folder at the library's root,
    /// `stagingFolderName`, not beside its place: making and removing a
    /// file in a commentary's folder moves the folder's date, which
    /// `LampSyncLocalWork` reads as work here, so a picture that kept
    /// failing to go in would start a pass for ever. Where that folder is on
    /// another volume than the picture's (`EXDEV`), it is staged beside its
    /// place after all, and the folder's date put back if it does not go in.
    /// How it goes in, on a volume without an exclusive rename too, is core's
    /// `LampExclusivePlacement`.
    ///
    /// `beforePlacingAPicture` runs between staging and the move, for a test
    /// to put something in the place mid-install.
    private func placeIfAbsent(_ url: URL, at destination: URL, remotePath: String) throws {
        let placement = LampExclusivePlacement(
            stagingFolder: library.rootURL.appendingPathComponent(Self.stagingFolderName, isDirectory: true),
            moves: exclusiveMoves,
            beforeMoving: beforePlacingAPicture
        )
        switch try placement.place(copyOf: url, at: destination) {
        case .placed, .alreadyHere: return
        case .leftAlone(.otherBytes): throw PassError.anotherPictureIsHere(remotePath, here: here)
        case .leftAlone(.notAFile): throw PassError.occupied(remotePath, here: here)
        }
    }

    /// Sync's own folder at the library's root, where a picture is staged
    /// before it goes in (`placeIfAbsent`), and the prefix of one staged
    /// beside its place. Hidden, and nothing `LampSyncLocalWork` reads.
    public static let stagingFolderName = ".lamp-sync-staging"

    /// Without a gather, count installed modules before placing the first picture.
    private func mediaPlacement(_ kind: LampBookMediaFiles.Kind) async throws -> LampPlainMediaPlacement {
        if let set = placement.existing(kind) { return set }
        let installedIDs = try await library.installedModules().filter { $0.kind == kind.moduleKind }.map(\.id)
        return placement.current(kind) {
            LampPlainMediaPlacement(
                libraryRoot: library.rootURL, kind: kind, modulesHere: installedIDs,
                remotePaths: [], fileManager: fileManager, here: here
            )
        }
    }

    /// Settles a deck both sides changed: keeps the version that loses
    /// beside it and notes that name, before anything replaces it.
    @discardableResult
    func settle(
        _ path: String, theirs: URL, savedLaterHere: Bool
    ) throws -> (outcome: LampPresentationDeckConflict, keptAs: String?) {
        let home = deckStore.decksDirectoryURL.appendingPathComponent(LampPath.splitLast(path).name)
        let ours = try Data(contentsOf: home), incoming = try Data(contentsOf: theirs)
        let outcome = LampPresentationDeckConflict(
            sayTheSame: LampPresentationDeckStore.saysTheSame(ours, incoming), savedLaterHere: savedLaterHere
        )
        switch outcome {
        case .none: return (outcome, nil)
        case .sendsOurs: return (outcome, try keep(theirs, saying: incoming, besideDeckAt: home))
        case .takesTheirs: return (outcome, try keep(home, saying: ours, besideDeckAt: home))
        }
    }

    private func keep(_ version: URL, saying words: Data, besideDeckAt home: URL) throws -> String {
        if let kept = try deckStore.keep(version, saying: words, besideDeckAt: home, moves: exclusiveMoves) { return kept }
        throw PassError.noRoomToKeepADeck(
            LampPresentationDeckStore.keptVersion(1, besideDeckAt: home).lastPathComponent, here: here
        )
    }

    /// Puts a deck in its own file: where nothing is, over an older copy of
    /// itself, or in place of a damaged file, which is kept beside it. The
    /// name it came under says nothing about which deck it is, or which is
    /// here. Where `bothChanged`, the copy it replaces holds words saved here
    /// that the server never had, and is kept beside it.
    private func installDeck(from url: URL, remotePath path: String, bothChanged: Bool = false) throws {
        let name = LampPath.splitLast(path).name
        let home = deckStore.decksDirectoryURL.appendingPathComponent(name)
        let arriving = LampPresentationDeckStore.stated(in: try Data(contentsOf: url))
        // Deleted here before it was ever this server's, so it stays, or the
        // next pass would delete it from both. A deletion made since the
        // gather still counts.
        if let id = arriving?.id, let deleted = learned.deckDeletionsNotTheirs.deletedAt[id], let modified = LampFileModification.date(of: url) {
            _ = LampPresentationDeckSync.dating(
                .init(url: url, modified: modified), past: LampSyncSavedAt.milliseconds(deleted), fileManager: fileManager, log: log
            )
        }
        let placement = LampExclusivePlacement(
            stagingFolder: library.rootURL.appendingPathComponent(Self.stagingFolderName, isDirectory: true),
            moves: exclusiveMoves, beforeMoving: beforePlacingAPicture
        )
        var damaged: URL?
        do {
            // Looked at again where another writer put a file there meanwhile.
            for _ in 0..<4 {
                switch try LampSyncDeckRefusal.action(installing: arriving, named: name, in: deckStore, here: here) {
                case .replace:
                    // Saved here since the gather, or kept at another path:
                    // the plan had nothing to weigh this copy against.
                    guard learned.gathered(home, at: path) else { throw LampSyncBundlePass.ChangedDuringPass() }
                    let settled = bothChanged ? try settle(path, theirs: url, savedLaterHere: false) : nil
                    try replaceDeck(at: home, with: url, named: arriving?.name ?? name, remotePath: path)
                    if let settled, let kept = settled.keptAs { learned.note(keptDeck: kept, as: settled.outcome, at: path) }
                case .setAside:
                    damaged = try setAside(home) ?? damaged
                    continue
                case .place, .nothing, .remove, .refuse:
                    if case .leftAlone = try placement.place(copyOf: url, at: home) { continue }
                }
                if let damaged { learned.note(damagedDeck: damaged.lastPathComponent, at: path) }
                return
            }
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: home.path])
        } catch {
            // With no deck to put in its place, it goes back where it was,
            // unless another writer has put one there.
            if let damaged, moveExclusively(damaged, to: home) != 0 {
                log(.warning, "Kept a damaged deck file as \(damaged.lastPathComponent)", nil)
            }
            throw error
        }
    }

    /// Moves a deck's damaged file to a name beside it that no listing takes
    /// for a deck, and answers it. Nil where another writer had put a deck in
    /// its place by then, which goes back.
    private func setAside(_ home: URL) throws -> URL? {
        for number in 1...1_000 {
            let aside = home.appendingPathExtension(number == 1 ? "damaged" : "damaged-\(number)")
            let failure = moveExclusively(home, to: aside)
            if failure == EEXIST { continue }
            guard failure == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
            guard let moved = try? Data(contentsOf: aside), LampPresentationDeckStore.stated(in: moved) == nil else {
                let failure = moveExclusively(aside, to: home)
                guard failure == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
                return nil
            }
            return aside
        }
        throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: home.path])
    }

    /// A volume without an exclusive rename gives the file a second name,
    /// and the first is then taken away.
    private func moveExclusively(_ from: URL, to destination: URL) -> Int32 {
        let failure = exclusiveMoves.moveExclusively(from, to: destination)
        if failure == 0, let left = LampExclusivePlacement.FileIdentity(of: from),
           left == LampExclusivePlacement.FileIdentity(of: destination) {
            try? fileManager.removeItem(at: from)
        }
        return failure
    }

    /// Replaces a deck's file in one step, so that a failure leaves the older
    /// copy and never no deck.
    private func replaceDeck(at home: URL, with url: URL, named name: String, remotePath path: String) throws {
        // Hidden, and beside its place, which a rename can always reach.
        let staged = home.deletingLastPathComponent().appendingPathComponent(".installing-\(UUID().uuidString)")
        let held: LampFileIdentity
        do {
            try fileManager.copyItem(at: url, to: staged)
            // Described first and then looked at, so a save after the look is
            // still found once the two files are swapped.
            held = try LampFileIdentity(regularFileAt: home)
            guard learned.gathered(home, at: path) else { throw LampSyncBundlePass.ChangedDuringPass() }
        } catch {
            try? fileManager.removeItem(at: staged)
            throw error
        }
        var kept: String?
        let outcome = try LampPresentationDeckStore.replace(
            held, at: home, with: staged, named: name, moves: exclusiveMoves
        ) {
            kept = try keep($0, saying: Data(contentsOf: $0), besideDeckAt: home)
        }
        guard outcome == .replaced else {
            if let kept { log(.warning, "Kept a deck saved twice while it was synced as \(kept)", nil) }
            throw LampSyncBundlePass.ChangedDuringPass()
        }
        // Saved here in that instant, and it could not go back.
        if let kept { learned.note(keptDeck: kept, as: .takesTheirs, at: path) }
    }

    private func installFile(from url: URL, to directory: URL, named path: String) throws {
        guard let filename = LampPath.components(path).last else {
            throw PassError.unsupported(path)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(filename)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: url, to: destination)
    }

    /// This library's own export of a collection it has just merged into.
    private func digestOfOwnExport(
        _ module: LampPersonalModule,
        remoteModuleID: String,
        filename: String
    ) async throws -> (file: URL, digest: String?) {
        let exported = try await exportPersonal(
            module, remoteModuleID: remoteModuleID, filename: filename
        )
        return (exported, try? LampSyncContentRevision.digest(forFileAt: exported))
    }

    /// The downloaded body under a name the library will accept.
    ///
    /// A pass downloads to a scratch file with no extension, and the library
    /// decides what a file is by its extension: `importPersonalStudyData`
    /// wants `.json` or `.lamp`, `install` wants `.lamp`. Handed the scratch
    /// file as it is, every module import fails with "Choose a file with the
    /// .lamp extension" — which is what happened on the first real pass. The
    /// remote path already carries the right one.
    private func named(_ url: URL, as remotePath: String) throws -> URL {
        let filename = LampPath.components(remotePath).last ?? "module.lamp"
        let destination = workspace
            .appendingPathComponent("Incoming", isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString)-\(filename)")
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: url, to: destination)
        return destination
    }

    /// Where a pass gathers the workspace files it has downloaded, at their
    /// published paths, for the workspace importer.
    private var workspaceStaging: URL {
        workspace.appendingPathComponent("IncomingWorkspaces", isDirectory: true)
    }

    private func stageWorkspaceFile(from url: URL, remotePath: String) throws {
        let destination = workspaceStaging.appendingPathComponent(remotePath)
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: url, to: destination)
    }

    /// Takes in whatever workspace files this pass gathered, together.
    ///
    /// One call rather than one per file, because the importer reads a tree:
    /// it resolves each workspace's documents against its context, its
    /// enabled skills and its file ledger, and a document imported without
    /// them would be judged against nothing.
    public func finishInstalling() async throws {
        guard syncsWorkspaceFiles, fileManager.fileExists(atPath: workspaceStaging.path) else { return }
        try await LampWorkspaceSync.importPortableWorkspaces(
            from: workspaceStaging, into: library.rootURL, writingFolder: .perFile, sources: learned.serverSources,
            fileManager: fileManager
        )
    }

    // MARK: - Merging

    private func takeInReview(_ path: String, from url: URL, sendsTheRest: Bool) throws {
        // Which writing and document these marks are for, core's
        // answer and not this pass's: both apps worked it out for
        // themselves and both got it wrong once.
        let downloaded = try Data(contentsOf: url)
        guard let place = LampWritingDocumentReview.place(
            of: path, record: try? LampWritingReview.decoded(from: downloaded)
        ) else { throw PassError.unsupported(path) }
        try reviewStore.takeIn(
            downloaded: downloaded, writingID: place.writingID, document: place.document, sendsTheRest: sendsTheRest
        )
    }

    @TaskLocal static var beforeMergeExport: (@Sendable (String) async throws -> Void)?

    /// Decks too: one refused for its name must not stop the notes and
    /// writings merged beside it.
    public func reconcilesIndependently(_ path: String) -> Bool {
        switch LampSyncFolderLayout.kind(of: path) {
        case .deck: true
        case .module: !Self.mergedIntoTheLibrary(path)
        default: false
        }
    }

    /// Takes in files both sides changed. Merged collections, editable modules
    /// and review marks can go back up. The engine has already set
    /// aside any installed archives whose local pick won.
    ///
    /// One call for the group, and the import is by value — `forSync: true` —
    /// so a copy that only differs in how this client spells it is not a
    /// change. A merge by value must publish its re-export. Publishing
    /// the pre-merge copy would discard the other side's changes.
    public func reconcile(_ downloaded: [String: URL]) async throws -> [String: URL] {
        var republish: [String: URL] = [:]
        // Set IDs are read before importing, while the downloaded file is
        // still the only place they are written down.
        var highlightSets: [String: String] = [:]
        for (path, url) in downloaded where LampSyncFolderLayout.kind(of: path) == .module(.highlights) {
            highlightSets[path] = try LampWebDAVPersonalArchiveAdapter.highlightSetID(
                in: try Data(contentsOf: url, options: .mappedIfSafe)
            )
        }

        for path in downloaded.keys.sorted() {
            guard let url = downloaded[path] else { continue }
            if LampSyncFolderLayout.kind(of: path) == .writingDocument {
                // Both sides changed it: the server's copy under its name,
                // this device's edits kept beside it, which the next pass sends.
                // Nothing goes back up at this path, which now holds what
                // was downloaded.
                try await takeInDocument(path, from: url, agreedDigest: nil)
            } else if LampSyncFolderLayout.kind(of: path) == .writingReview {
                try takeInReview(path, from: url, sendsTheRest: true)
            } else if LampSyncFolderLayout.kind(of: path) == .deck {
                try installDeck(from: url, remotePath: path, bothChanged: true)
            } else {
                try await install(path, from: url)
            }
            try await Self.beforeMergeExport?(path)
        }

        for path in downloaded.keys.sorted() {
            guard let kind = LampSyncFolderLayout.kind(of: path) else { continue }
            switch kind {
            case .module(.notes) where Self.mergedIntoTheLibrary(path):
                republish[path] = try await exportPersonal(
                    .notes, remoteModuleID: Self.remoteNotesModuleID,
                    filename: "notes.lamp"
                )
            case .module(.devotionals) where Self.mergedIntoTheLibrary(path):
                guard let arrived = downloaded[path] else { continue }
                republish[path] = try await exportWritings(editableID: nil, path: path, over: .arriving(arrived)).file
            case .module(.highlights):
                guard !learned.deferredMerges.contains(path), let fileSet = highlightSets[path] else { continue }
                let setID = learned.foldedHighlightSets.last { LampExactID.same($0.from, fileSet) }?.into ?? fileSet
                guard let moduleID = LampSyncFolderLayout.remoteModuleID(of: path),
                      let url = try await exportHighlights(setID: setID, moduleID: moduleID)
                else { continue }
                republish[path] = url
            case .writingReview:
                // `install` merged the two copies here. If this device had marks
                // or clears the server's copy lacked, the merge is what goes
                // back up; if not, the server already has it all.
                //
                // Sent from a copy in this pass's workspace, never from the
                // file itself: the pass takes a URL it gathered as leave to
                // reuse the digest it took then, before the merge, and would
                // record the bytes it sent under the old one.
                // By the whole of what the path names. Taking the writing
                // alone sent the prose's record up under a document's
                // path: other devices rightly refuse a record that says
                // it is another's, so that document's marks and clears
                // would stop syncing altogether.
                guard let target = LampSyncFolderLayout.reviewTarget(ofPath: path) else { continue }
                let local = reviewStore.rootURL.appendingPathComponent(
                    try LampSyncFolderLayout.writingReviewPath(
                        writingID: target.writingID, documentKey: target.documentKey
                    )
                )
                if let held = try? Data(contentsOf: local), let arrived = downloaded[path], held != (try Data(contentsOf: arrived)) {
                    let copy = workspace.appendingPathComponent("review-\(UUID().uuidString).json")
                    try held.write(to: copy, options: .atomic)
                    republish[path] = copy
                }
            case .module(.notes), .module(.devotionals):
                guard let id = LampSyncFolderLayout.remoteModuleID(of: path),
                      let module = try await library.editableModule(id: id),
                      kind == .module(LampSyncContentKind(module.kind)) else { continue }
                guard let arrived = downloaded[path] else { continue }
                republish[path] = try await exportEditableModule(id: id, path: path, over: .arriving(arrived)).file
            default:
                // Nothing else is merged: a read-only module is replaced
                // wholesale, and media, a commentary's pictures among them,
                // never changes at a path, so what arrived is what is held.
                continue
            }
        }
        // The install's agreement check covered its own export. This second
        // export can include a later edit. Leave it for the next pass.
        var deferred = Set<String>()
        for path in republish.keys {
            let kind: LampPersonalItemKind
            switch LampSyncFolderLayout.kind(of: path) {
            case .module(.notes): kind = .note
            case .module(.devotionals): kind = .devotional
            default: continue
            }
            if let imported = gathered.revisionAfterImport(kind),
               try await library.personalRevision(of: kind) != imported {
                deferred.insert(path)
            }
        }
        learned.deferMerges(deferred)
        for path in deferred { republish[path] = nil }
        return republish
    }

    public func heldBack(from publishing: Set<String>) async throws -> Set<String> {
        // An export that repeats rows read at another revision must not
        // replace the file. The next pass reads it again.
        let unverified = gathered.holdBackUnverified(publishing)
        guard let pendingErasure else { return unverified }
        return unverified.union(try await library.pathsErased(after: pendingErasure, among: Array(publishing)))
    }

    /// The editable part of one gather. Describe the kept archives and
    /// the exports together, recording archive identities only for the former.
    public struct EditableCollections: Sendable {
        /// Exports of the requested collections and their editable modules.
        public let candidates: [LampSyncLocalFiles.Candidate]
        /// Highlight sets with no module name, by display name or set ID.
        public let skipped: [String]
        /// Reasons to refuse paths, including installed IDs that collide
        /// with an editable module but differ from its published path by bytes.
        public let refused: [String: String]
        /// Installed archives left after editable modules claim their paths.
        public let keptInstalled: [LampSyncLocalFiles.Candidate]
        /// Editable module save times in milliseconds since 1970, by path,
        /// read with the revisions used to check removals. Date the personal
        /// collections and highlight sets separately with `LampSyncSavedAt`.
        public let savedAt: [String: Int64]
        /// Merged members with no local file. The engine still requires an
        /// install record before it treats one as held.
        public let heldWithoutAFile: Set<String>
        /// Keep these claims even when filtering by the live sets' paths.
        public let foldedAwayPaths: Set<String>
        /// Exports affected by an erase since the side's `pendingErasure`
        /// snapshot, for clients that do not yet forward `heldBack(from:)`.
        public let withheld: Set<String>

        // Installed pictures share the same folders as the editable modules.
        let editableByKey: [String: LampEditableModule]
    }

    private func canClaimWritingPictures(_ module: LampInstalledModule, in collections: EditableCollections) -> Bool {
        module.kind == .devotional && !LampExactID.same(module.id, Self.remoteWritingModuleID)
            && collections.editableByKey[LampBookMediaFiles.fileSystemKey(module.id)] == nil
    }

    /// The ordinary export names the live rows' pictures. A pending
    /// choice can still restore the other copy, and an installed writing
    /// can name a picture even though only editable rows are exported.
    func otherNamedPictures(
        under tombstones: Set<String>, installed: [LampInstalledModule], collections: EditableCollections,
        deletedWritingKeys: Set<String>
    ) async throws -> [LampSyncLocalFiles.Candidate] {
        var result: [LampSyncLocalFiles.Candidate] = []
        if tombstones.contains(where: { LampSyncNotePictures.verse(of: $0) != nil }) {
            for pair in try await library.pendingSyncConflictPairs(kind: .note) {
                guard case .note(let local, let incoming) = pair.copies,
                      LampExactID.same(local.moduleID, LampPersonalModule.notes.id),
                      local.reference == incoming.reference else { continue }
                let files = LampSyncLocalFiles.noteMedia(
                    for: [incoming], remoteModuleID: Self.remoteNotesModuleID,
                    inLibraryAt: library.rootURL, fileManager: fileManager
                )
                result += files.candidates.filter { tombstones.contains($0.path) }
            }
        }
        let writings = tombstones.filter { LampSyncFolderLayout.kind(of: $0) == .devotionalMedia }
        guard !writings.isEmpty else { return result }
        func include(_ writing: LampDevotional, module: String) {
            let files = LampSyncLocalFiles.devotionalMedia(
                for: [writing], remoteModuleID: module, inLibraryAt: library.rootURL, fileManager: fileManager
            )
            result += files.candidates.filter { tombstones.contains($0.path) }
        }
        for pair in try await library.pendingSyncConflictPairs(kind: .devotional) {
            guard case .devotional(let local, let incoming) = pair.copies else { continue }
            include(incoming, module: local.moduleID == LampPersonalModule.writing.id
                ? Self.remoteWritingModuleID : local.moduleID)
        }
        let modules = Dictionary(
            grouping: installed.filter { canClaimWritingPictures($0, in: collections) }, by: { LampExactID($0.id) }
        )
        var checked = Set<LampExactID>()
        for path in writings {
            try Task.checkCancellation()
            let parts = LampPath.components(path)
            // The ledger arrives before gather, but the installed archive
            // can still name the deleted writing until downloads finish.
            guard let module = modules[LampExactID(parts[1])]?.first,
                  !deletedWritingKeys.contains(LampBookMediaFiles.fileSystemKey(parts[2])),
                  checked.insert(LampExactID(LampPath.splitLast(path).folder)).inserted,
                  let writing = try await library.installedWriting(module: module, id: parts[2]) else { continue }
            include(writing, module: module.id)
        }
        return result
    }

    /// An installed archive can answer only existing paths. An editable
    /// module sharing its folder has first claim on all of its pictures.
    public func installedWritingPictures(
        claimedBy members: Set<String>, installed: [LampInstalledModule], collections: EditableCollections,
        fileManager: FileManager = .default
    ) async throws -> [LampSyncLocalFiles.Candidate] {
        let installedWritings = Set(installed.filter { canClaimWritingPictures($0, in: collections) }
            .map { LampExactID($0.id) })
        let claimWritings = Set(members.compactMap { path -> LampExactID? in
            guard LampSyncFolderLayout.kind(of: path) == .devotionalMedia,
                  let id = LampSyncFolderLayout.remoteModuleID(of: path),
                  installedWritings.contains(LampExactID(id)) else { return nil }
            return LampExactID(id)
        })

        var candidates: [LampSyncLocalFiles.Candidate] = []
        let mediaRoot = library.rootURL
        for id in claimWritings.sorted() {
            try Task.checkCancellation()
            let files = await Task.detached {
                LampSyncDevotionalMedia.filesOnDisk(
                    scope: .devotional, moduleID: id.string, satisfying: members,
                    in: mediaRoot, fileManager: fileManager
                )
            }.value
            try Task.checkCancellation()
            candidates += files.map { .init(path: $0.remotePath, kind: .devotionalMedia, url: $0.localURL) }
        }
        return candidates
    }

    /// The selected collections and their editable modules, exported ready
    /// to publish. Each call updates only the kinds it gathers.
    ///
    /// The same export a merge re-runs afterwards, so there is one place that
    /// knows notes and writings go out through the adapter under the phone's
    /// IDs and a highlight set is compiled under the module ID this source
    /// has recorded for it.
    ///
    /// When gathering highlights, `highlightModuleID` is asked for each set.
    /// A set it has no answer for is skipped. The side remembers the names
    /// for deletion. To avoid publishing a second module for an existing set,
    /// ask the server first with `LampSyncHighlightModules.discover`. Only
    /// give a fresh name to a set with no module anywhere.
    ///
    /// Pass the installed candidates for this gather after adoption, and
    /// the opening manifest to account for merged members without files.
    /// With separate gathers, supply each archive only once, with its kind.
    public func editableCollections(
        kinds: Set<LampPersonalDataKind> = Set(LampPersonalDataKind.allCases),
        installed: [LampSyncLocalFiles.Candidate] = [],
        manifest: LampSyncLibraryManifest = .init(),
        highlightModuleID: (String) -> String?
    ) async throws -> EditableCollections {
        let needsModules = kinds.contains(.notes) || kinds.contains(.writing)
        let modules = needsModules ? try await library.editableModuleSaveTimes() : []
        return try await editableCollections(
            modules: modules, kinds: kinds, installed: installed, manifest: manifest, highlightModuleID: highlightModuleID
        )
    }

    func editableCollections(
        modules: [LampLibrary.EditableModuleState],
        kinds: Set<LampPersonalDataKind> = Set(LampPersonalDataKind.allCases),
        installed: [LampSyncLocalFiles.Candidate],
        manifest: LampSyncLibraryManifest,
        knownHighlightModuleIDs: [LampExactID: String] = [:],
        highlightModuleID: (String) -> String?
    ) async throws -> EditableCollections {
        // A client can still apply tombstones after any export throws.
        // Protect every requested kind before starting the first one.
        let notes = kinds.contains(.notes) ? gathered.recordModules(of: .notes, from: modules) : nil
        let writings = kinds.contains(.writing) ? gathered.recordModules(of: .devotional, from: modules) : nil
        if kinds.contains(.highlights) { gathered.gatheringHighlights() }

        // An install can follow a failed export. Read each requested revision
        // before any export so a later edit still needs a fresh gather.
        if notes != nil {
            gathered.gathered(.note, at: try await library.personalRevision(of: .note))
        }
        if writings != nil {
            gathered.gathered(.devotional, at: try await library.personalRevision(of: .devotional))
        }

        var candidates: [LampSyncLocalFiles.Candidate] = []
        var refused: [String: String] = [:]
        var keptInstalled: [LampSyncLocalFiles.Candidate] = []
        let byKey = Dictionary(
            modules.map { (LampBookMediaFiles.fileSystemKey($0.module.id), $0.module) },
            uniquingKeysWith: { first, _ in first }
        )
        for candidate in installed {
            guard candidate.kind == .module(.notes) || candidate.kind == .module(.devotionals),
                  let id = LampSyncFolderLayout.remoteModuleID(of: candidate.path),
                  let owner = byKey[LampBookMediaFiles.fileSystemKey(id)] else {
                keptInstalled.append(candidate)
                continue
            }
            // An interrupted conversion can leave both copies. Only the
            // editable module may publish at its path or use its folder.
            let path = try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(owner.kind), moduleID: owner.id)
            if !LampExactID.same(path, candidate.path) {
                refused[candidate.path] = "Its ID is in use by the editable module “\(owner.id)”."
            }
        }

        var moduleTimes: [(id: String, kind: LampModuleKind, savedAt: Int64?)] = []
        func exportModules(_ states: [LampLibrary.EditableModuleState]) async throws {
            for state in states {
                let module = state.module
                try Task.checkCancellation()
                let content = LampSyncContentKind(module.kind)
                let path = try LampSyncFolderLayout.modulePath(kind: content, moduleID: module.id)
                moduleTimes.append((module.id, module.kind, state.savedAt))
                do {
                    let file = try await exportEditableModule(id: module.id, path: path, over: .gathered(manifest)).file
                    candidates.append(.init(path: path, kind: .module(content), url: file))
                } catch {
                    try Task.checkCancellation()
                    refused[path] = error.localizedDescription
                }
            }
        }

        if let notes {
            candidates.append(try LampSyncLocalFiles.personalModuleCandidate(
                remoteModuleID: Self.remoteNotesModuleID,
                kind: .notes,
                at: try await exportPersonal(
                    .notes,
                    remoteModuleID: Self.remoteNotesModuleID, filename: "notes.lamp"
                )
            ))
            try await exportModules(notes)
        }
        if let writings {
            let writingPath = try LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: Self.remoteWritingModuleID)
            do {
                candidates.append(try LampSyncLocalFiles.personalModuleCandidate(
                    remoteModuleID: Self.remoteWritingModuleID,
                    kind: .devotionals,
                    at: try await exportWritings(editableID: nil, path: writingPath, over: .gathered(manifest)).file
                ))
            } catch LampWebDAVCompatibilityError.missingDevotionalMedia(let file) {
                try Task.checkCancellation()
                refused[writingPath] = LampWebDAVCompatibilityError.missingDevotionalMedia(file).localizedDescription
            } catch let error as ServerWritingsUnread {
                refused[writingPath] = error.localizedDescription
            }
            try await exportModules(writings)
        }
        var skipped: [String] = []
        if kinds.contains(.highlights) {
            let sets = try await library.highlightSets()
            var moduleIDsBySet: [LampExactID: String] = [:]
            var states: [LampExactID: String] = [:]
            for set in sets {
                guard let moduleID = highlightModuleID(set.id) else {
                    skipped.append(set.name.isEmpty ? set.id : set.name)
                    continue
                }
                let key = LampExactID(set.id)
                moduleIDsBySet[key] = moduleID
                let document = try await highlightsDocument(setID: set.id, moduleID: moduleID)
                states[key] = Self.highlightState(
                    set, themes: (try? await library.highlightThemes(setID: set.id)) ?? [], document: document?.jsonData
                )
                guard let document else { continue }
                let url = try compileHighlights(document)
                candidates.append(try LampSyncLocalFiles.personalModuleCandidate(
                    remoteModuleID: moduleID, kind: .highlights, at: url
                ))
            }
            let names = HighlightNames(
                live: moduleIDsBySet, existing: sets.map(\.id), known: knownHighlightModuleIDs,
                initial: highlightSetIDsByModule, manifest: manifest
            )
            gathered.gathered(highlights: states, names: names)
        }
        // An erase after the records were read can make an empty export
        // look like an edit. Leave it to the pass that forgets its agreement.
        let withheld: Set<String>
        if let pendingErasure {
            withheld = try await library.pathsErased(after: pendingErasure, among: candidates.map(\.path))
        } else {
            withheld = []
        }

        // The ledger can drop a set before the gather. Other notes and
        // writing modules still need a file even if an older client recorded
        // an install while folding their rows into a personal collection.
        let produced = Set(keptInstalled.map(\.path)).union(candidates.map(\.path))
        var folded = Set<LampExactID>()
        var released = Set<LampExactID>()
        if kinds.contains(.highlights) {
            for claim in try await library.highlightFoldClaims() {
                let module = knownHighlightModuleIDs[claim.id] ?? claim.moduleID
                guard let path = try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: module) else { continue }
                if claim.held { folded.insert(LampExactID(path)) }
                else { released.insert(LampExactID(path)) }
            }
        }
        // The file of a set this device deleted is no longer dealt with at a
        // server the deletion isn't for, and comes down like any other. Not
        // where that server's own deletion takes the set too: it would come
        // down at every pass and bring nothing. A file whose set isn't known
        // here is left as it is.
        var returning = Set<LampExactID>()
        if kinds.contains(.highlights) {
            let aside = try await library.deletionsSetAside().entries[.highlightSet, default: [:]].keys
            let ledger = aside.isEmpty ? .init() : try await library.personalDeletionLedger()
            for set in aside where !ledger.isDeleted(.highlightSet, set, itemModified: nil) {
                guard let module = knownHighlightModuleIDs[LampExactID(set)],
                      let path = try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: module) else { continue }
                returning.insert(LampExactID(path))
            }
        }
        var foldedAwayPaths = Set<String>()
        var heldWithoutAFile: Set<String> = []
        for member in manifest.members where !produced.contains(member.path) {
            if let kind = Self.mergedKind(of: member.path), kinds.contains(kind) {
                let key = LampExactID(member.path)
                if folded.contains(key) { foldedAwayPaths.insert(member.path) }
                else if released.contains(key) || returning.contains(key) { continue }
                heldWithoutAFile.insert(member.path)
            }
        }
        let savedAt = LampSyncSavedAt.paths(
            notesLastSaved: nil, writingsLastSaved: nil, highlightSets: [], highlightModuleIDs: [:],
            decks: [], editableModules: moduleTimes
        )
        return EditableCollections(
            candidates: candidates, skipped: skipped, refused: refused, keptInstalled: keptInstalled,
            savedAt: savedAt, heldWithoutAFile: heldWithoutAFile,
            foldedAwayPaths: foldedAwayPaths, withheld: withheld, editableByKey: byKey
        )
    }

    /// Pictures left on the server for absent notes and writing modules.
    /// Four-segment note pictures outside My Notes always stay on the server.
    /// Editable modules count as held only for kinds gathered on this side.
    /// After gathering the personal kinds, pass the manifest's live member
    /// paths and the removals still queued here. An arriving module needs
    /// its pictures unless this pass will remove it. Add the result to
    /// `LampSyncBundlePass.Gathered.withheld`.
    public func withheldPictures(
        memberPaths: Set<String>, queuedRemovals: [String: Int64]
    ) async throws -> Set<String> {
        try await withheldPictures(
            memberPaths: memberPaths, queuedRemovals: queuedRemovals,
            mediaMembers: memberPaths, installed: library.installedModules()
        )
    }

    func withheldPictures(
        memberPaths: Set<String>, queuedRemovals: [String: Int64],
        mediaMembers: Set<String>, installed: [LampInstalledModule]
    ) throws -> Set<String> {
        let heldNotes = Set(installed.filter { $0.kind == .notes }.map { LampExactID($0.id) })
            .union(gathered.moduleIDs(of: .notes))
        let heldWritings = Set(installed.filter { $0.kind == .devotional }.map { LampExactID($0.id) })
            .union(gathered.moduleIDs(of: .devotional))
        var withheld: Set<String> = []
        for path in mediaMembers {
            try Task.checkCancellation()
            let kind: LampSyncContentKind
            guard let id = LampSyncFolderLayout.remoteModuleID(of: path) else { continue }
            switch LampSyncFolderLayout.kind(of: path) {
            case .noteMedia where !LampExactID.same(id, Self.remoteNotesModuleID):
                // With no matching local path the pass would fetch this
                // legacy picture again every time, even for a held module.
                guard LampSyncLocalFiles.isNoteModuleMedia(path) else {
                    withheld.insert(path)
                    continue
                }
                guard !heldNotes.contains(LampExactID(id)) else { continue }
                kind = .notes
            case .devotionalMedia where id != Self.remoteWritingModuleID && !heldWritings.contains(LampExactID(id)):
                kind = .devotionals
            default: continue
            }
            if let module = try? LampSyncFolderLayout.modulePath(kind: kind, moduleID: id),
               memberPaths.contains(module), queuedRemovals[module] == nil { continue }
            withheld.insert(path)
        }
        return withheld
    }

    private func exportEditableModule(
        id: String, path: String, over server: ServerCopy
    ) async throws -> (file: URL, unsent: Set<LampExactID>) {
        try await exportWritings(editableID: id, path: path, over: server)
    }

    /// The copy of a file on the server that an export is to replace.
    private enum ServerCopy {
        case arriving(URL)
        case gathered(LampSyncLibraryManifest)
    }

    private struct ServerWritingsUnread: LocalizedError {
        let reason: String
        var errorDescription: String? {
            "A writing here can’t go out yet, and the server’s copy couldn’t be read to leave it as it is: \(reason)"
        }
    }

    private static func offers(_ offers: [String: String], without unsent: Set<LampExactID>) -> [String: String] {
        let keys = Set(unsent.map { LampLibrary.offerKey(.devotional, $0.string) })
        return offers.filter { !keys.contains($0.key) }
    }

    /// A notes module's file, or a file of writings with any that can't go
    /// out left as the server has them (`LampLibrary.writingsForSync`).
    private func exportWritings(
        editableID: String?, path: String, over server: ServerCopy
    ) async throws -> (file: URL, unsent: Set<LampExactID>) {
        let file = editableID == nil ? workspace.appendingPathComponent("\(Self.remoteWritingModuleID).lamp")
            : workspace.appendingPathComponent("Editable").appendingPathComponent(path)
        try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        gathered.serverRows(at: path, areVerified: true)
        if case .gathered = server, serverWritings == nil {
            gathered.exported(path, nil)
            let bytes = if let editableID { try await library.editableModuleArchive(id: editableID) }
                else { try await library.personalArchive(.writing, moduleID: Self.remoteWritingModuleID) }
            try bytes.write(to: file, options: .atomic)
            return (file, [])
        }
        let export = try await library.writingsForSync(
            editableID: editableID, publishedID: editableID ?? Self.remoteWritingModuleID,
            asWritten: Self.publishesWritingsAsWritten
        ) { ids in
            switch server {
            case .arriving(let url): try LampPersonalWritingFile.rows(inFileAt: url, for: ids)
            case .gathered(let manifest): try await serverRows(at: path, for: ids, manifest: manifest)
            }
        }
        gathered.exported(path, export)
        try export.bytes.write(to: file, options: .atomic)
        return (file, export.unsent)
    }

    private func serverRows(
        at path: String, for ids: Set<LampExactID>, manifest: LampSyncLibraryManifest
    ) async throws -> [LampExactID: LampPersonalWritingFile.Row] {
        guard let serverWritings else { return [:] }
        let key = serverWritings.key(path)
        let agreed = serverWritings.agreedRevision(path)
        if let agreed, let known = await library.serverWritingRows(key, revision: agreed, for: ids) { return known }
        do {
            guard let found = try await serverWritings.read(path) else {
                // Named by the library but not there: not arrived yet, or an
                // answer from before it was. Never read as having no rows.
                guard manifest.entry(at: path)?.isMember != true else { throw PassError.missingRemoteFile(path) }
                return [:]
            }
            let rows = try await LampSyncScratchFile.with { scratch in
                try found.data.write(to: scratch, options: .atomic)
                return try LampPersonalWritingFile.rows(inFileAt: scratch, for: ids)
            }
            // Some servers give no revision with the file. The very bytes
            // last agreed are as good.
            gathered.serverRows(
                at: path, areVerified: found.revision != nil && LampSyncConditionalWrite.namesSameRevision(found.revision, agreed)
                    || serverWritings.agreedDigest(path) == LampSyncContentRevision.digest(for: found.data)
            )
            if let revision = found.revision {
                await library.noteServerWritingRows(rows, asked: ids, key, revision: revision)
            }
            return rows
        } catch {
            try Task.checkCancellation()
            throw ServerWritingsUnread(reason: error.localizedDescription)
        }
    }

    /// One editable collection, as the file it is published as.
    ///
    /// Core writes it whole — the travelling name written in from the
    /// start, and for writings the content and media made ready to travel
    /// on the way out. Both used to be done afterwards, by decompressing
    /// the exported file, rewriting it and compressing it again; that step
    /// was this app's own, so no second writer could ever have matched its
    /// bytes. Now the phone produces the same file from the same records.
    private func exportPersonal(
        _ module: LampPersonalModule,
        remoteModuleID: String,
        filename: String
    ) async throws -> URL {
        try fileManager.createDirectory(at: workspace, withIntermediateDirectories: true)
        let destination = workspace.appendingPathComponent(filename)
        try await library.personalArchive(module, moduleID: remoteModuleID)
            .write(to: destination, options: .atomic)
        return destination
    }

    /// One highlight set, compiled under the module ID it is published as.
    /// Highlights do not go through the adapter: the library compiles them
    /// directly, with the set ID travelling in the module's own metadata.
    private func exportHighlights(setID: String, moduleID: String) async throws -> URL? {
        try await highlightsDocument(setID: setID, moduleID: moduleID).map(compileHighlights)
    }

    /// One highlight set as the document its module is compiled from, or
    /// nil where the set isn't here.
    private func highlightsDocument(setID: String, moduleID: String) async throws -> LampPortableStudyDocument? {
        guard let set = try await library.highlightSets().first(where: { $0.id.utf8.elementsEqual(setID.utf8) }) else {
            return nil
        }
        return try await LampSyncPersonalExport.highlightsIfPresent({
            try await library.personalHighlightsDocument(
                translationID: set.translationID,
                moduleID: moduleID,
                name: set.name,
                setID: set.id
            )
        })
    }

    /// The module a highlight set's document compiles to, in this pass's
    /// workspace.
    private func compileHighlights(_ document: LampPortableStudyDocument) throws -> URL {
        // Even two different module IDs can name the same file on this
        // volume. Keep both exports intact until the pass is done.
        let path = try LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: document.moduleID)
        let destination = workspace.appendingPathComponent(UUID().uuidString).appendingPathComponent(path)
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try LampModuleCompiler().compile(
            data: document.jsonData,
            sourceFilename: document.suggestedJSONFilename,
            destinationURL: destination
        )
        return destination
    }

    // MARK: - Deleting

    /// Only live sets can own a module. Old names can still tell us that
    /// the spelling in a record or manifest is ambiguous.
    struct HighlightNames {
        let owners: [LampExactID: String]
        let ambiguous: Set<LampExactID>

        init() {
            owners = [:]
            ambiguous = []
        }

        init(
            live: [LampExactID: String], existing: [String], known: [LampExactID: String],
            initial: [LampExactID: String], manifest: LampSyncLibraryManifest
        ) {
            let owners = LampSyncHighlightModules.setIDsByModule(live, existingSetIDs: existing)
            self.owners = owners
            var ambiguous = Set<LampExactID>()
            // Records and the item ledger have only one slot per String.
            // A new name for one twin cannot repair the earlier mapping.
            let sets = Set(existing.map(LampExactID.init)).union(known.keys).union(initial.values.map(LampExactID.init))
            let twins = Dictionary(grouping: sets, by: \.string).filter { $0.value.count > 1 }
            for (set, name) in live where twins[set.string] != nil {
                ambiguous.insert(LampExactID(name))
            }
            for (module, set) in initial where owners[module] == nil && twins[set] != nil {
                ambiguous.insert(module)
            }
            // A tombstone can retain an earlier write's spelling, so
            // neither name is proof when a write occupied the same slot.
            let modules = Set(live.values.map(LampExactID.init)).union(known.values.map(LampExactID.init)).union(initial.keys)
            for module in modules {
                guard let path = try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: module.string),
                      let entry = manifest.entry(at: path), !entry.isMember,
                      !LampExactID.same(entry.path, path) else { continue }
                ambiguous.insert(module)
                if entry.presentSince != nil, let other = LampSyncFolderLayout.remoteModuleID(of: entry.path) {
                    ambiguous.insert(LampExactID(other))
                }
            }
            self.ambiguous = ambiguous
        }
    }

    private func highlightHolder(moduleID: String) async throws -> String? {
        let names = gathered.highlightNames
        let module = LampExactID(moduleID)
        let owner = names.owners[module] ?? highlightSetIDsByModule[module]
        // A different spelling in the gather rules out a stale fallback.
        var ambiguous = names.ambiguous.contains(module)
            || (names.owners[module] == nil && names.owners.keys.contains { $0.string == moduleID })
            || (owner == nil && highlightSetIDsByModule.keys.contains { $0.string == moduleID })
        var live: String?
        if let owner {
            // A sweep or a fold may have removed the initial owner.
            for set in try await library.highlightSets() where set.id == owner {
                if LampExactID.same(set.id, owner) { live = owner }
                else { ambiguous = true }
            }
        }
        switch LampSyncHighlightModules.pathDeletion(owner: live, ambiguous: ambiguous) {
        case .ambiguous: throw LampSyncBundlePass.ChangedDuringPass()
        case .done: return nil
        case .remove(let id): return id
        }
    }

    /// Removes a file deleted on another device.
    ///
    /// The editable collections are refused outright. A tombstone on
    /// `Notes/notes.lamp` would otherwise mean "delete every note this person
    /// has written", from a pass nobody is watching — and those collections
    /// exist in every library, so a tombstone naming one is a mistake
    /// somewhere else rather than an instruction. Items are deleted through
    /// their own ledger, which is a different thing from the file.
    public func deleteLocally(_ path: String) async throws {
        try await deleteLocally(path, moduleExportAgreed: false)
    }

    private func deleteLocally(
        _ path: String, moduleExportAgreed: Bool, pictureRecords: LampSyncFileRecords.Source = .init()
    ) async throws {
        // What a path means for deletion is core's rule, so the send side and
        // the receive side cannot drift: a removal this device records is one
        // every client will carry out, and vice versa.
        switch LampSyncLocalDeletion.target(of: path) {
        case .collection:
            throw PassError.refusedToDeleteACollection(path)
        case .unsupported, .workspaceRecord:
            throw PassError.unsupported(path)
        case .deck(let filename):
            try removeDeck(named: filename)
        case .deckAsset(let filename):
            try removeFile(named: filename, from: deckStore.assetsDirectoryURL)
        case .writingMedia, .noteMedia:
            // The gather sweeps the folder under the ledger and editor
            // checks. A path alone cannot authorise unlinking a shared file.
            return
        case .writingReview(let writingID, let documentKey):
            // By the key, which is what the file here is named: a
            // document's record whose name was too long to keep has a
            // digest for a name, and no name to look it up by.
            try reviewStore.remove(writingID: writingID, documentKey: documentKey)
        case .writingDocument:
            // Asked without knowing what was last agreed: kept as a copy if
            // it is there at all, which loses nothing.
            try await deleteLocally(path, agreedDigest: nil)
        case .contextFile, .skillFile:
            // Asked without knowing what was last agreed: kept if it is there
            // at all, which loses nothing.
            try await deleteLocally(path, agreedDigest: nil)
        case .module(let moduleID):
            // A highlight tombstone with no live holder is already satisfied.
            // Ambiguous names must wait because either set could own the path.
            if LampSyncFolderLayout.kind(of: path) == .module(.highlights) {
                do {
                    guard let setID = try await highlightHolder(moduleID: moduleID) else { return }
                    try await library.deleteHighlightSet(id: setID)
                } catch let change as LampSyncBundlePass.ChangedDuringPass {
                    log(.warning, "Deferred an ambiguous highlight deletion", path)
                    throw change
                }
            } else if let folder = LampSyncFolderLayout.kind(of: path),
                      folder == .module(.notes) || folder == .module(.devotionals),
                      let module = try await library.editableModule(id: moduleID),
                      folder == .module(LampSyncContentKind(module.kind)) {
                // An installed archive gathered before conversion cannot
                // answer for the editable rows held now.
                let revision = gathered.revision(of: moduleID, kind: module.kind)
                // Such an export can match the server's while words here wait.
                let agreed = moduleExportAgreed && !gathered.holdsUnsentWritings(at: path)
                guard try await library.removeEditableModuleDeletedElsewhere(
                    id: moduleID, kind: module.kind, ifUnchangedSince: revision,
                    moduleExportAgreed: revision != nil && agreed,
                    writingsRemovedByLedger: gathered.writingsRemovedByLedger(in: moduleID),
                    inUse: await openWritings?(), asking: openWritings,
                    onRescue: { [learned] in learned.note(rescue: $0) }
                ) else { throw LampSyncBundlePass.ChangedDuringPass() }
            } else {
                // Even core can arrive here if the reader deleted an
                // editable module after the gather exported it.
                guard let observed = gathered.observedArchive(path) else {
                    throw LampSyncBundlePass.ChangedDuringPass(unobservedModuleID: moduleID)
                }
                guard try await library.removeInstalledModuleDeletedElsewhere(
                    id: moduleID, ifUnchangedSince: observed, pictureRecords: pictureRecords
                ) else { throw LampSyncBundlePass.ChangedDuringPass() }
            }
        }
    }


    /// The writing a workspace folder belongs to.
    ///
    /// A folder's name is its writing's id made safe and shortened with
    /// a digest of the id after it, so it cannot be read back: the
    /// writings are asked, and the one whose id makes this name is it.
    private func writingID(ofWorkspaceFolder folder: String) async -> String? {
        LampWritingWorkspaceLayout.writingID(
            ofFolder: folder,
            among: (try? await library.heldWritingIDs()) ?? []
        )
    }

    /// A deletion made on another device, told what this device last agreed
    /// with the server on: a document edited here since is kept as a copy
    /// rather than removed (`LampWritingDocumentStore.remove`).
    public func deleteLocally(_ path: String, agreedDigest: String?) async throws {
        try await deleteLocally(path, agreedDigest: agreedDigest, moduleExportAgreed: false)
    }

    /// Forward the bundle pass's `moduleExportAgreed` when deleting a module.
    /// The flag is ignored unless this side gathered the module through `editableCollections`.
    /// When an install answers the file, keep the library's own export digest
    /// in the records as the engine records it. After saving records, still call
    /// `noteAgreed(path:digest:)` except for paths reported through `installedWithoutAgreement`.
    public func deleteLocally(_ path: String, agreedDigest: String?, moduleExportAgreed: Bool) async throws {
        try await deleteLocally(path, agreedDigest: agreedDigest, gatheredDigest: nil,
                                attachment: nil, moduleExportAgreed: moduleExportAgreed)
    }

    package func deleteLocally(
        _ path: String, agreedDigest: String?, gatheredDigest: String?, attachment: LampSyncSourceAttachment?,
        moduleExportAgreed: Bool, pictureRecords: LampSyncFileRecords.Source = .init()
    ) async throws {
        if case .contextFile(let folder, let relativePath) = LampSyncLocalDeletion.target(of: path) {
            guard syncsWorkspaceFiles else { throw PassError.unsupported(path) }
            return try await removeContextFile(
                folder: folder, relativePath: relativePath, expecting: gatheredDigest,
                attachment: attachment
            )
        }
        if case .skillFile(let name, let relativePath) = LampSyncLocalDeletion.target(of: path) {
            // Against the live file: one edited here
            // since it was last agreed is kept.
            guard syncsWorkspaceFiles else { throw PassError.unsupported(path) }
            try await LampWorkspaceSkillStore.removeDeletedSkillFile(
                name: name, relativePath: relativePath, in: library.rootURL,
                agreedDigest: agreedDigest, defaults: defaults, fileManager: fileManager
            )
            return
        }
        if case .deck(let filename) = LampSyncLocalDeletion.target(of: path) {
            return try removeDeck(named: filename, expecting: gatheredDigest)
        }
        guard case .writingDocument = LampSyncLocalDeletion.target(of: path) else {
            return try await deleteLocally(path, moduleExportAgreed: moduleExportAgreed, pictureRecords: pictureRecords)
        }
        try await removeDocument(path, agreedDigest: agreedDigest)
    }

    /// Resolve the workspace root on the owner before checking the file.
    /// The store checks the live attachment before unlinking, settles the
    /// ledger even for an absent source and prunes the last shared link.
    @LampWritingWorkspaceFiles
    private func removeContextFile(
        folder: String, relativePath: String, expecting digest: String?,
        attachment: LampSyncSourceAttachment?
    ) throws {
        let root = documentsRoot
        try LampWorkspaceContextFileStore.removeDeletedSource(
            relativePath: relativePath, expecting: digest, attachment: attachment,
            in: root.appendingPathComponent(folder, isDirectory: true), documentsRoot: root,
            libraryRootURL: library.rootURL, fileManager: fileManager
        )
    }

    @LampWritingWorkspaceFiles
    private func removeDocument(
        _ path: String, agreedDigest: String?
    ) throws {
        // The pass can have been told to stop while this waited its turn.
        try Task.checkCancellation()
        let store = LampWritingDocumentStore(rootURL: documentsRoot)
        _ = try store.removeDocument(
            path: path, agreedDigest: agreedDigest, localDevice: deviceName, notify: receiver?.didPublish
        )
        guard let document = LampWritingWorkspaceLayout.document(ofPath: path) else { return }
        let workspace = store.rootURL.appendingPathComponent(document.folder, isDirectory: true)
        LampWorkspaceFileLedger.documentInventories.holding(workspace) {
            LampWorkspaceFileLedger.didSync(document: document.name, in: workspace, modified: nil, fileManager: fileManager)
        }
    }

    /// A file taken from the server, told what this device last agreed with
    /// the server on there: a document edited here since is kept as a copy
    /// beside the server's (`LampWritingDocumentMerge`).
    public func install(_ path: String, from url: URL, agreedDigest: String?) async throws -> String? {
        guard LampSyncFolderLayout.kind(of: path) == .writingDocument else {
            return try await install(path, from: url)
        }
        try await takeInDocument(path, from: url, agreedDigest: agreedDigest)
        return nil
    }

    /// Test interleaving between releasing the document lock and recording the ledger.
    @TaskLocal static var afterDocumentIntake: (@LampWritingWorkspaceFiles @Sendable (LampWritingDocumentStore.Intake) throws -> Void)?

    /// One of a writing's documents, taken in by core's rule, and noted by
    /// the ledger as synced, so that removing it here later is seen as
    /// this device's own deletion.
    @LampWritingWorkspaceFiles
    private func takeInDocument(_ path: String, from url: URL, agreedDigest: String?) async throws {
        let documentStore = LampWritingDocumentStore(rootURL: documentsRoot)
        // Here at the last sync and gone now: deleted on this device since the
        // pass gathered, which the next pass records. Taken in, it would come
        // back, and the ledger would forget it was ever deleted. Thrown, not
        // passed over: the pass would record the server's revision as taken,
        // and the deletion would then be dated after a write it never saw.
        // Stay on the same owner as moveToTrash, without suspending from
        // this check through the write and the read of its landed date.
        guard let document = LampWritingWorkspaceLayout.document(ofPath: path) else {
            throw LampSyncFolderLayout.PathError.unsafe(path)
        }
        let workspace = documentStore.rootURL.appendingPathComponent(document.folder, isDirectory: true)
        let file = workspace.appendingPathComponent(document.name).path
        // Check again after reading the ledger in case the file was put back.
        if !fileManager.fileExists(atPath: file),
           LampWorkspaceFileLedger.lastSyncHeld(document: document.name, in: workspace),
           !fileManager.fileExists(atPath: file) {
            throw PassError.deletedHereDuringThePass(path, here: here)
        }
        let body = try Data(contentsOf: url)
        let intake = try LampWorkspaceFileLedger.documentInventories.holding(workspace) {
            let intake = try documentStore.takeInDocument(
                downloaded: body, path: path, agreedDigest: agreedDigest, localDevice: deviceName,
                notify: receiver?.didPublish
            )
            try Self.afterDocumentIntake?(intake)
            LampWorkspaceFileLedger.didSync(
                document: document.name, in: workspace, modified: intake.modified, fileManager: fileManager
            )
            return intake
        }
        // This device's body went to a copy and the other device's now
        // stands at the name. The record stays here, but it was made of
        // the words that left: carried onto the body that arrived, a
        // mark whose words are not in it is retired rather than left to
        // match some later wording, and one kept only by the same words
        // standing elsewhere loses its wording, so nothing offers to put
        // back a sentence out of a body nobody here is reading.
        //
        // What is left is still not provably the arriving body's — the
        // same sentence can be written by the assistant here and by the
        // writer there — and no record of two merged copies can say
        // which came from which. This takes away what is certainly
        // wrong, not everything that might be.
        if case .takeKeepingHeldAs = intake.decision,
           let held = intake.observed.data, let was = LampWritingDocumentText.read(held)?.text,
           let arrived = LampWritingDocumentText(opening: body)?.text,
           let writingID = await writingID(ofWorkspaceFolder: document.folder) {
            _ = try? LampWritingDocumentReview.carry(
                arrived, ofDocument: document.name,
                writingID: writingID, from: [was], in: reviewStore
            )
        }
        // The marks are not moved to a body kept as a copy, though they
        // were made of its words.
        //
        // By the time this runs they are no longer this device's alone. A
        // pass takes every download in first and reconciles what both
        // sides changed after, and a review record only the other device
        // changed is a download — so it has already been merged into the
        // record here. Nothing in a merged record says which marks came
        // from which body, and the two bodies are alike by definition, so
        // dividing them would be a guess. Moving the lot would put the
        // other device's marks on this one's copy and leave the body that
        // arrived unmarked everywhere.
        //
        // So the record stays at the document's name, with the body that
        // now stands there. The copy carries none, which loses the marks
        // on a body the writer is about to merge by hand — a smaller
        // wrong than marks that say the wrong person wrote the words.
    }

    /// Resolve on each access so a legacy workspace is migrated before use.
    private var documentsRoot: URL {
        LampWritingWorkspace.root(libraryRootURL: library.rootURL, fileManager: fileManager)
    }

    /// Removes a deck's file for a path deleted elsewhere, which names no
    /// deck: only where the ledger, joined before the plan is made, names
    /// the one the file states. The dates are the file plan's to weigh, for
    /// the version with this `digest`. Another waits for the next pass.
    private func removeDeck(named filename: String, expecting digest: String? = nil) throws {
        let url = deckStore.decksDirectoryURL.appendingPathComponent(filename)
        guard fileManager.fileExists(atPath: url.path) else { return }
        let found = try LampFileIdentity(regularFileAt: url), data = try Data(contentsOf: url)
        guard digest.map({ LampSyncContentRevision.digest(for: data) == $0 }) ?? true else {
            throw LampSyncBundlePass.ChangedDuringPass()
        }
        let stated = LampPresentationDeckStore.stated(in: data)
        let ledger = try LampPresentationDeckSync.deletions(in: library.rootURL, fileManager: fileManager)
        let own = stated.map { deckStore.isOwn(url, stating: $0.id) } ?? false
        let change = LampPresentationDeckFileChange.pathDeletion(ledgerNames: stated.map { ledger.names($0.id) } ?? false)
        guard change.action(over: own ? .own : .another(stated)) == .remove else {
            throw PassError.anotherDeckIsHere(stated?.name, here: here)
        }
        guard try deckStore.remove(found, saying: data, at: url, fileManager: fileManager) else {
            throw LampSyncBundlePass.ChangedDuringPass()
        }
    }

    private func removeFile(named filename: String, from directory: URL) throws {
        let url = directory.appendingPathComponent(filename)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    private var deckStore: LampPresentationDeckStore {
        LampPresentationDeckStore(rootURL: library.rootURL)
    }

    private var reviewStore: LampWritingReviewStore {
        LampWritingReviewStore(rootURL: library.rootURL)
    }
}
