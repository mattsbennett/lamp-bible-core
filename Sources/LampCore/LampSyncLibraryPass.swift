import Foundation
import LampModuleKit

/// One Design B pass over a `LampLibrary`, from reading its records to
/// recording what the pass did: the gather of everything it holds, the
/// engine's run, and the settings, ledgers and records around it.
///
/// A client supplies what it holds as inputs — its defaults, its digests,
/// the device name for kept copies, whether it syncs decks and the other
/// workspace files, where its log goes and what holds its quitting while
/// the records are written. Every pass gathers and plans a writing's documents.
@MainActor
public struct LampSyncLibraryPass {
    /// How reasons for leaving a file alone refer to the local device.
    /// The device name for kept copies is separate.
    public nonisolated static let defaultHere = "this Mac"

    /// What the pass did, for the controller to show and keep.
    public struct Result {
        public let outcome: LampSyncBundlePass.Outcome
        /// Reconciled paths where the local archive won, even if its upload failed.
        public var keptLocal: [String] { outcome.keptLocal }

        /// Files installed or merged here, excluding picks that stayed local.
        public var broughtDown: [String] {
            let kept = Set(keptLocal.map(LampExactID.init))
            return outcome.installed + outcome.reconciled.filter { !kept.contains(LampExactID($0)) }
        }

        /// New module refusals, reported on the pass that encountered them.
        public let refusals: [Refusal]
        public let gaps: [LampSyncLocalFiles.Unreadable]
        /// Writings whose words here didn't go out, each because of a picture
        /// link or list. Everything else synced, and each goes out by itself
        /// once that is mended. Not failures, and `gaps` doesn't repeat them.
        public let heldWritings: [LampWritingPictureFault]
        /// Writings with such a link or list that came from the server and go
        /// back as they came, whichever device they were written on. The
        /// server has these words, so nothing is waiting and a person needn't
        /// be told. `gaps` leaves these out too.
        public let passedOnWritings: [LampWritingPictureFault]
        /// What to tell the person of changes here that wait for another
        /// device's copy of the same file to reach this one. Nil until a wait
        /// has lasted an hour. Not a failure, and there is nothing to press.
        public let lateCopies: String?
        /// Whether another pass has something to do already: the outcome's own
        /// (`owesAnotherPass`), or the library's. Make one, waiting longer
        /// each time.
        public var needsAnotherPass: Bool { outcome.owesAnotherPass || libraryOwesAnotherPass }
        /// A picture came for a writing in `heldWritings`' place, a file waits
        /// because the server's answer was out of date, or more rescued
        /// writings have files to follow them than one pass moves.
        let libraryOwesAnotherPass: Bool
        public let skippedHighlightSets: [String]
        public let foldedHighlightSets: [LampLibrary.HighlightSetFold]
        public let adoption: [(
            id: String, kind: LampModuleKind, verdict: LampLibrary.EditableModuleAdoption,
            skipped: [LampItemHeldElsewhere]
        )]
        public let skippedItems: [LampSyncLibrarySide.Learned.SkippedItem]
        /// Notices created by this pass. Use the library's pending notices for presentation across launches.
        public let rescued: [LampRescueNotice]
        /// The decks this pass kept a file beside, and those of passes over
        /// this library that threw since the last one that returned a result.
        /// Nothing failed and nothing is waiting, so `outcome.failures`
        /// doesn't name them, and the person is still to be told.
        public let keptDecks: [KeptDeck]
        /// The items this pass removed because another device deleted them,
        /// beyond `outcome.deletedLocally`. A deletion applied again counts
        /// nothing.
        public let removed: Removals
        /// The same, from passes over this library that threw since the last
        /// one that returned a result. Those passes have no result of their
        /// own, so theirs is told here once. It is held in memory, and a quit
        /// leaves only the log's line. Nothing in `removed` is repeated.
        public let removedByFailedPasses: Removals
        public let manifest: LampSyncLibraryManifest
        /// Uses closing membership. Nil on a documents-only pass, and on one
        /// cancelled after it committed, before the report was finished.
        public let workspaceInventory: LampSyncWorkspaceInventory.Report?
        /// The gather's independent check, when the client requests one.
        public let workspaceGate: LampSyncWorkspaceGate.Result?
        /// The Mac defaults' merge, so the disputed preferences can be shown.
        /// A client part handles its own preferences and leaves this nil.
        public let preferences: LampSharedPreferenceLedger.Merge?
    }

    /// A deck whose file or version gave way in a pass, to be kept in a file
    /// beside the one in its place.
    public struct KeptDeck: Codable, Equatable, Sendable {
        public enum Reason: String, Codable, Sendable {
            /// Both sides changed it, and the version here was saved later:
            /// the server's is kept.
            case savedLaterHere
            /// Both sides changed it, and the server's version was sent after
            /// the one here was saved: the one here is kept.
            case sentLaterThere
            /// The server's version has no date, and came down: the one here
            /// is kept.
            case undated
            /// The file here was damaged, and the server's copy came down:
            /// the damaged file is kept.
            case damaged
        }

        public let path: String
        /// What the person calls the deck: its title, or its ID without one.
        public let name: String
        /// The kept file's name, in the decks folder.
        public let keptAs: String
        /// Of the kept file, to tell it from another kept under that name
        /// once this one has been moved.
        public let digest: String
        public let reason: Reason

        public init(path: String, name: String, keptAs: String, digest: String, reason: Reason) {
            (self.path, self.name, self.keptAs, self.digest, self.reason) = (path, name, keptAs, digest, reason)
        }
    }

    /// What a pass saw of the server, for what runs after it: which server,
    /// what its manifest counts, and what its listing showed. Not proof of
    /// any file.
    public struct Observation: Equatable, Sendable {
        /// The store it came from, as the records name it.
        public let source: String
        /// Every path the manifest counted as a member.
        public let members: Set<String>
        /// The members the pass's listing showed with a revision.
        public let listed: Set<String>
        /// Paths the manifest records a deletion of.
        public let deleted: Set<String>
        public let at: Date

        public init(source: String, members: Set<String>, listed: Set<String>, deleted: Set<String>, at: Date = Date()) {
            self.source = source
            self.members = members
            self.listed = listed
            self.deleted = deleted
            self.at = at
        }

        /// The same look, with membership and deletions as the manifest the
        /// pass wrote has them.
        public func with(members: Set<String>, deleted: Set<String>) -> Observation {
            Observation(source: source, members: members, listed: listed, deleted: deleted, at: at)
        }
    }

    /// Why a pass stopped, where the reason is the pass's own.
    public enum PassError: LocalizedError, Equatable {
        /// Files the manifest names that the server did not give back.
        case incompleteRemoteImport([String])
        /// The bundle's revision was not one it could be written over by,
        /// with what the server answered to each way of asking.
        case weakBundleETag(String)
        /// Off Apple, no domain was named for the settings to be kept in,
        /// and there is no bundle identifier to take for one.
        case noSettingsDomain
        /// Another pass over the same library has not finished.
        case alreadyRunning
        /// iCloud kept more than one copy of the bundle, so nothing was
        /// synced beside them. `combined` is whether this run wrote them
        /// together; the next run syncs, or combines them first.
        case mergingCopies(combined: Bool)
        /// The Mac can't combine the copies: one has settings from a phone
        /// that the current one doesn't, which only a phone can merge.
        case copiesNeedThePhone
        /// The copies hold one name in two spellings Lamp keeps apart and a
        /// dictionary doesn't. Joined, a deletion of one item would be
        /// another's too.
        case copiesSpellANameTwoWays

        public var errorDescription: String? {
            switch self {
            case .incompleteRemoteImport(let failures):
                "Sync stopped before publishing because \(failures.count) remote item\(failures.count == 1 ? "" : "s") could not be imported: \(failures.prefix(3).joined(separator: "; "))"
            case .weakBundleETag(let seen):
                "The server did not give the sync file a strong ETag, so it could not be written over safely. Nothing was changed. It answered: \(seen)."
            case .noSettingsDomain:
                "Sync stopped before reading the server: this app named nowhere for its settings to be kept. Nothing was changed."
            case .alreadyRunning:
                "Sync is already running for this library. Nothing was changed."
            case .mergingCopies(combined: true):
                "iCloud kept more than one copy of Lamp's sync file. Lamp has combined them and will sync again."
            case .mergingCopies(combined: false):
                "iCloud kept more than one copy of Lamp's sync file. Lamp will combine them at the next sync."
            case .copiesNeedThePhone:
                "iCloud kept more than one copy of Lamp's sync file, and one has settings from your iPhone or iPad. Open Lamp there to combine them."
            case .copiesSpellANameTwoWays:
                "iCloud kept more than one copy of Lamp's sync file, and they write one name in two ways that look the same. Lamp can't tell which item was deleted, so it left the copies as they are."
            }
        }
    }

    /// What holds a client's quitting while the records are written: begun
    /// before the write, ended after it, on the main actor.
    public struct Hold {
        public let begin: @MainActor () -> Void
        public let end: @MainActor () -> Void

        public init(begin: @escaping @MainActor () -> Void, end: @escaping @MainActor () -> Void) {
            self.begin = begin
            self.end = end
        }

        public static let none = Hold(begin: {}, end: {})
    }

    /// Who handles settings, shared preferences and plan progress.
    /// A client part owns plan progress in its own store. Only the Mac
    /// defaults path applies or contributes the library's plan ledger.
    public enum Settings {
        case macDefaults
        case client(any SettingsPart)
    }

    /// A client's part of the bundle for one run of the pass.
    ///
    /// Where iCloud kept versions of the bundle, that run only merges them:
    /// it calls `receive`, `contribute` and `committed` for that one write and
    /// ends with `PassError.mergingCopies`. The next run, with a part of its
    /// own, syncs the library. The part of a merging run joins the copies, and
    /// leaves its own store and what it agreed on as they were. The copies can
    /// change before the write, and something taken in from one that was then
    /// discarded would go out as this device's own.
    ///
    /// In a run that syncs, the part must join incoming plan progress with its
    /// own ledger and apply the join locally. Contribute the whole joined
    /// ledger on every pass, even when nothing changed here. This restores
    /// progress after an older client writes a bundle without it. Core leaves
    /// that work to the part and does not add the library’s plan ledger.
    ///
    /// Three things the pass does that a part must allow for:
    /// - It blanks each conflict version's shared preferences before merging
    ///   the versions into the bundle, and hands the part the current copy and
    ///   its versions apart, as they were read. So the part must join
    ///   preferences, and its own settings, from `snapshot.versions` itself;
    ///   merging only against the current copy would resolve away another
    ///   device's change that iCloud kept as a version.
    /// - It calls `contribute` off the main actor, inside the store's update,
    ///   while `receive` and `committed` run on it. A part that's a
    ///   `@MainActor` type must not read main-actor state in `contribute`
    ///   (in Swift 5 mode the conformance is only a warning): compute in
    ///   `receive` what `contribute` needs.
    /// - A write can land without `committed` being called (an unconfirmed
    ///   conditional write, or a resolve that failed after the bundle was
    ///   written), so the next `receive` can see this device's own
    ///   contribution come back. Treat it as already known, not as another
    ///   device's change.
    public protocol SettingsPart {
        /// Prepare from the current copy and all its versions before the
        /// gather. Replace that preparation if the bundle or its versions change during sync.
        @MainActor func receive(_ snapshot: LampSyncSettingsStore.Snapshot) async throws

        /// Only compute, using the last preparation. The store can repeat
        /// this call on a write retry, off the main actor. Leave the other
        /// app's settings alone.
        func contribute(_ bundle: inout LampSyncSettingsBundle) throws

        /// Record local changes once the update succeeds, using its revision.
        /// After a merging run there are none.
        @MainActor func committed(_ written: LampSyncSettingsStore.Snapshot) throws
    }

    let library: LampLibrary
    let store: any LampSyncRemoteStore
    let source: String
    let preferenceSource: String
    let workspace: URL
    let defaults: UserDefaults
    /// The domain `defaults` keeps its values in, for the settings' own
    /// reads and writes: a suite's name, or for `.standard` the app's
    /// bundle identifier. Named by the caller, never assumed, so a suite is
    /// never read as the app's own.
    let defaultsDomain: String?
    private let settings: Settings
    private let confirmByReading: (LampSyncFileKind) -> Bool
    private let patience: LampSyncConditionalWrite.Patience
    /// Where the book positions and bookmarks a pass publishes are kept.
    let readingState: LampBookReadingStateStore
    let fileManager: FileManager
    let deviceName: String
    private let here: String
    let syncsWorkspaceFiles: Bool
    private let syncsDecks: Bool
    private let mirroredDecksRoot: URL?
    private let adoptsEditableModules: Bool
    private let openNotes: (@MainActor @Sendable () -> LampSyncOpenNotes)?
    private let openWritings: LampSyncWritingFiles.InUse
    private let knownOpenWritings: @MainActor @Sendable () -> Set<String>
    private let workspaceAccount: String?
    private let trash: LampSyncWorkspaceGate.Trash?
    let receiver: (any LampDocumentPublicationReceiver)?
    /// Nil where the library's filesystem keeps no identity worth trusting.
    let digests: LampSyncDigestCache?
    /// A highlight set mapping the client kept before the records did,
    /// seeded rather than read.
    let seedHighlightModuleIDs: [String: String]
    private let setAside: Set<SetAside>
    let log: LampSyncLog
    let holdWhileSavingRecords: Hold
    /// What the client keeps beside its decks, pruned once a writing's decks
    /// are removed (`LampSyncBundleLedgers.apply`).
    let afterRemovingDecks: () throws -> Void
    /// Told what the day's check of the writings' folders found, and which it
    /// moved, as soon as it is done: the pass can still fail, and nothing is
    /// tried again that day.
    let checkedWorkspaces: (LampSyncWorkspaceGate.Result) -> Void
    /// Told what the gather saw of the server as soon as it is known, and
    /// again as the pass leaves it: what runs after a pass, an offload
    /// among them, judges against it, even when the pass fails later.
    let observe: (Observation) -> Void

    /// `openWritings` says which writings the client is using, and gives nil
    /// when it can't say (`LampSyncWritingFiles.InUse`). `knownOpenWritings`
    /// are those it can name even then, so that they go on syncing whole.
    /// Omit `openNotes` when
    /// the client cannot tell which notes a pane may still save: their pictures
    /// are then not swept. Pass LampSyncAccount.identity (empty for a folder)
    /// to count workspace days. Missing inputs cannot establish that a
    /// workspace is free. `trash` puts a folder in the Trash, or throws with it
    /// where it was; without it a deleted writing's folder is only counted.
    public init(
        library: LampLibrary,
        store: any LampSyncRemoteStore,
        source: String,
        preferenceSource: String,
        workspace: URL,
        defaults: UserDefaults,
        defaultsDomain: String?,
        readingState: LampBookReadingStateStore? = nil,
        fileManager: FileManager = .default,
        deviceName: String,
        syncsWorkspaceFiles: Bool,
        syncsDecks: Bool = true,
        /// With `syncsDecks` false, the folder that holds the client's own
        /// mirror of this server's decks. The pass publishes the deletions
        /// recorded there for `source` and touches none of the mirror's files.
        mirroredDecksRoot: URL? = nil,
        adoptsEditableModules: Bool = false,
        openWritings: @escaping LampSyncWritingFiles.InUse,
        knownOpenWritings: @escaping @MainActor @Sendable () -> Set<String> = { [] },
        openNotes: (@MainActor @Sendable () -> LampSyncOpenNotes)? = nil,
        workspaceAccount: String? = nil,
        trash: LampSyncWorkspaceGate.Trash? = nil,
        here: String = LampSyncLibraryPass.defaultHere,
        settings: Settings = .macDefaults,
        confirmByReading: @escaping (LampSyncFileKind) -> Bool = { _ in false },
        patience: LampSyncConditionalWrite.Patience = .standard,
        receiver: (any LampDocumentPublicationReceiver)? = nil,
        digests: LampSyncDigestCache? = nil,
        seedHighlightModuleIDs: [String: String] = [:],
        setAside: Set<SetAside> = [],
        log: @escaping LampSyncLog = { _, _, _ in },
        holdWhileSavingRecords: Hold = .none,
        afterRemovingDecks: @escaping () throws -> Void = {},
        checkedWorkspaces: @escaping (LampSyncWorkspaceGate.Result) -> Void = { _ in },
        observe: @escaping (Observation) -> Void = { _ in }
    ) {
        self.library = library
        self.store = store
        self.source = source
        self.preferenceSource = preferenceSource
        self.workspace = workspace
        self.defaults = defaults
        self.defaultsDomain = defaultsDomain
        self.settings = settings
        self.confirmByReading = confirmByReading
        self.patience = patience
        self.readingState = readingState ?? LampBookReadingStateStore(defaults: defaults)
        self.fileManager = fileManager
        self.deviceName = deviceName
        self.here = here
        self.syncsWorkspaceFiles = syncsWorkspaceFiles
        self.syncsDecks = syncsDecks
        self.mirroredDecksRoot = syncsDecks ? nil : mirroredDecksRoot
        self.adoptsEditableModules = adoptsEditableModules
        self.openWritings = openWritings
        self.knownOpenWritings = knownOpenWritings
        self.openNotes = openNotes
        self.workspaceAccount = workspaceAccount
        self.trash = trash
        self.receiver = receiver
        self.digests = digests
        self.seedHighlightModuleIDs = seedHighlightModuleIDs
        self.setAside = setAside
        self.log = log
        self.holdWhileSavingRecords = holdWhileSavingRecords
        self.afterRemovingDecks = afterRemovingDecks
        self.checkedWorkspaces = checkedWorkspaces
        self.observe = observe
    }

    /// Asking for a revision can download the file on iCloud, so the
    /// gather and the file plan must agree about which kinds to sync.
    private nonisolated func syncs(_ kind: LampSyncFileKind) -> Bool {
        switch kind {
        case .deck, .deckAsset: syncsDecks
        case .workspaceFile: syncsWorkspaceFiles
        default: true
        }
    }

    /// A test can queue another removal after the pass has read the queue.
    @TaskLocal static var beforeWorkspaceGather: (@MainActor @Sendable () async -> Void)?

    /// The libraries a pass is running over. One at a time a library: two
    /// passes would load the same records, and the one that saved last would
    /// erase what the other recorded. By the root's resolved path, byte for
    /// byte: a link to the library is the library, and two folders whose
    /// names differ only in how a letter is written are two.
    private static var running: Set<Data> = []

    /// What passes that threw had removed, by library as `running` names it.
    private static var unreported: [Data: LampSyncPassRemovals] = [:]

    /// What passes that threw had settled and not said, in the same way. Gone
    /// if the app stops first: the kept file is then all that says it.
    private static var unsaid: [Data: [KeptDeck]] = [:]

    private static var lastAdoption: [LampExactID: LampLibrary.EditableModuleAdoption] = [:]

    private func keepUnreported(_ removals: LampSyncPassRemovals, for key: Data) {
        let removed = removals.report(), files = removals.files
        guard !removed.isEmpty || !files.isEmpty else { return }
        let kept = Self.unreported[key] ?? .init()
        kept.absorb(removals)
        Self.unreported[key] = kept
        if !removed.isEmpty {
            log(.notice, "Sync stopped after removing \(removed.items.count) item(s) deleted on another device",
                removed.items.prefix(20).map(\.id.string).joined(separator: ", "))
        }
        if !files.isEmpty {
            log(.notice, "Sync stopped after deleting \(files.count) file(s) deleted on another device",
                files.prefix(20).joined(separator: ", "))
        }
    }

    private func hasHighlightFile(_ moduleID: String, in records: LampSyncFileRecords) -> Bool {
        guard let path = try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: moduleID),
              let files = records.sources[source]?.files, let index = files.index(forKey: path)
        else { return false }
        return LampExactID.same(files[index].key, path)
    }

    private func logAdoption(_ candidate: LampLibrary.AdoptionCandidate) {
        let module = candidate.module
        let verdict = candidate.verdict
        let key = LampExactID("\(library.rootURL.resolvingSymlinksInPath().path)/\(module.kind.rawValue)/\(module.id)")
        guard Self.lastAdoption.updateValue(verdict, forKey: key) != verdict else { return }
        switch verdict {
        case .adopted:
            log(.info, "Made an installed module editable", module.id)
        case .adoptedInstallPending:
            log(.notice, "Made a module editable, but removal of its installed copy is still pending", module.id)
        case .leftInstalled(let reason):
            let why = switch reason {
            case .readOnly: "the file is read-only"
            case .repeatedVerse: "two notes share a verse"
            case .idRefused: "the module ID is unavailable"
            case .unreadable: "the conversion could not finish"
            }
            log(.notice, "Left a module installed because \(why)", module.id)
        }
    }

    /// Forget core's refusals and pending damage checks at every source.
    /// A running pass owns the same file and could restore the old entries.
    /// Client set-asides remain under the client's control.
    public static func clearModuleRefusals(inLibraryAt root: URL) throws {
        let key = Data(root.resolvingSymlinksInPath().standardizedFileURL.path.utf8)
        guard !running.contains(key) else { throw PassError.alreadyRunning }
        try LampSyncModuleRefusals.clear(root: root)
    }

    /// `store`, which must find its folder where this device has finished a
    /// sync at `source` or left a file agreed. A first sync makes its own,
    /// here, and then must find it too. A client that reads, claims or moves
    /// the library before its pass does so through this, or takes a folder
    /// that is missing for a new library, and gives the pass the store it got,
    /// or the pass can make the folder a second time.
    public static func requiringItsFolder<Store: LampSyncRemoteStore>(
        _ store: Store, at source: String, of library: LampLibrary
    ) async throws -> Store {
        guard store is any LampSyncRootedStore else { return store }
        let root = library.rootURL
        let records = try await Task.detached { try LampSyncFileRecords.readIfPresent(fromLibraryAt: root) }.value
        return try await requiringItsFolder(store, at: source, of: library, records: records)
    }

    private static func requiringItsFolder<Store: LampSyncRemoteStore>(
        _ store: Store, at source: String, of library: LampLibrary, records: LampSyncFileRecords?
    ) async throws -> Store {
        guard let rooted = store as? any LampSyncRootedStore else { return store }
        let agreed = records?.sources.contains { LampExactID.same($0.key, source) && !$0.value.files.isEmpty } == true
        // One a client named counts: its earlier store finished a sync there.
        let met = try await library.syncServersMet().servers.contains { LampExactID.same($0.source, source) }
        // Told to stop meanwhile, it makes no folder where sync no longer goes.
        try Task.checkCancellation()
        // A rooted store gives back one of its own type.
        return (agreed || met ? rooted.requiringRoot() : try rooted.makingRoot()) as! Store
    }

    /// What a run does next, from whether iCloud holds versions of the bundle.
    enum CopiesStep: Equatable {
        /// Sync the library from the one bundle.
        case pass
        /// Write the versions into the bundle, and nothing else.
        case merge
        /// End the run, for the next to start from what is there.
        case stop
    }

    /// The pass reads two views of the library beside a version: the files one
    /// copy names, and the deletions of them all. Between them it could delete
    /// another deck's file or bring a deleted module back, so it runs only
    /// where there is one bundle.
    ///
    /// `began` is whether this run has handed versions to a client part. The
    /// part prepares for one write, so the run ends there.
    /// (`Verification/SyncMerge.lean`: `copiesStep`.)
    nonisolated static func copiesStep(versions: Bool, inPass: Bool, client: Bool, began: Bool) -> CopiesStep {
        if inPass { return versions ? .stop : .pass }
        if versions { return .merge }
        return client && began ? .stop : .pass
    }

    enum CopyMerge: Equatable { case merges, unreadable, twoSpellings, needsThePhone }

    /// Whether a version may be merged into the bundle and resolved. Of two
    /// ledgers the merge keeps the readable one, which would end the doubt the
    /// other left about what was deleted, and a client writes its own over one
    /// it can't read. Two spellings of a name are two items whose entries the
    /// merge would join, unless both are one deletion of a file. And only a
    /// phone can merge a phone's settings: resolved by the Mac, the version's
    /// would be lost.
    /// (`Verification/SyncMerge.lean`: `copyMerge`.)
    nonisolated static func copyMerge(
        client: Bool, settingsDiffer: Bool, unreadableLedger: Bool, twoSpellings: Bool
    ) -> CopyMerge {
        if unreadableLedger { return .unreadable }
        if twoSpellings { return .twoSpellings }
        return settingsDiffer && !client ? .needsThePhone : .merges
    }

    /// Merges a version of the bundle into it, or throws where it has to stay
    /// (`copyMerge`). `current` is the revision of the copy the bundle was
    /// read from. A client prepares from the result and the update makes it
    /// again, and the two have to be equal.
    ///
    /// With decks off the version's deck deletions go to `deckDeletions`
    /// instead, and the bundle keeps its own deck ledger as it is, byte for
    /// byte. The update joins them once its result has been compared.
    ///
    /// For a `client` the version's shared preferences are left out, for its
    /// part to join.
    /// (`Verification/SyncMerge.lean`: `foldVersions`.)
    nonisolated static func merge(
        _ version: LampSyncSettingsStore.Version, into bundle: inout LampSyncSettingsBundle, current: String,
        syncsDecks: Bool, client: Bool, deferring deckDeletions: inout LampPresentationDeckDeletionLedger
    ) throws {
        var other = version.bundle
        /// The copy whose ledger can't be read, where the version has one
        /// that the bundle doesn't hold byte for byte. One the bundle holds
        /// and can't read is the current copy's: no version's is merged in.
        func unread(_ ours: Data?, _ theirs: Data?, reads: (Data) -> Bool) -> String? {
            guard let theirs, ours != theirs else { return nil }
            if let ours, !reads(ours) { return current }
            return reads(theirs) ? nil : version.revision
        }
        let unreadable = unread(bundle.personalDeletions, other.personalDeletions) {
            (try? LampPersonalDeletionLedger.decode($0)) != nil
        } ?? unread(bundle.deckDeletions, other.deckDeletions) {
            LampPresentationDeckDeletionLedger.readable($0) != nil
        } ?? unread(bundle.planProgress, other.planProgress) {
            (try? LampSyncPlanProgress.decode($0)) != nil
        } ?? unread(bundle.bookReading, other.bookReading) {
            (try? LampSyncBookReading.decode($0)) != nil
        }
        let deletedDecks = LampSyncBundleLedgers.deckDeletions(in: other)
        switch copyMerge(
            client: client,
            settingsDiffer: other.userSettings != nil && other.userSettings != bundle.userSettings,
            unreadableLedger: unreadable != nil,
            // The decks left out of the bundle are joined with each other too.
            twoSpellings: bundle.respells(other)
                || LampExactID.respells(deckDeletions.deletedAt, deletedDecks?.deletedAt ?? [:])
        ) {
        case .merges: break
        case .unreadable: throw LampSyncSettingsStore.StoreError.unreadableVersion(unreadable ?? version.revision)
        case .twoSpellings: throw PassError.copiesSpellANameTwoWays
        case .needsThePhone: throw PassError.copiesNeedThePhone
        }
        if !syncsDecks, let deletedDecks {
            deckDeletions.merge(deletedDecks)
            other.deckDeletions = nil
        }
        if client { other.preferences = .init() }
        try bundle.merge(version: other)
    }

    /// Writes the versions iCloud kept of the bundle into it and resolves
    /// them, before anything of the library is read or changed. Returns
    /// whether it did, for the pass to go on from the one bundle.
    /// Throws `PassError.mergingCopies` once a client's are written.
    ///
    /// The Mac's settings and defaults play no part: the ordinary pass merges
    /// those, against the preferences joined here.
    private func mergeCopies(in store: any LampSyncRemoteStore) async throws -> Bool {
        guard let versioned = store as? any LampSyncVersionedStore,
              try await versioned.hasVersions(path: LampSyncSettingsStore.path) else { return false }
        var part: (any SettingsPart)?
        if case .client(let clients) = settings { part = clients }
        let client = part != nil
        for attempt in 0..<3 {
            try Task.checkCancellation()
            let snapshot = try await LampSyncSettingsStore.read(from: store, patience: patience)
            let versions = snapshot?.versions ?? []
            switch Self.copiesStep(versions: !versions.isEmpty, inPass: false, client: client, began: attempt > 0) {
            case .pass: return false
            case .stop: throw PassError.mergingCopies(combined: false)
            case .merge: break
            }
            guard let snapshot else { return false }
            // Before the part hears of them: a version that has to stay stops
            // the run with nothing changed here either.
            var merged = snapshot.bundle
            var deferred = LampPresentationDeckDeletionLedger()
            for version in versions {
                try Self.merge(
                    version, into: &merged, current: snapshot.revision, syncsDecks: syncsDecks, client: client,
                    deferring: &deferred
                )
            }
            if let part {
                try await part.receive(snapshot)
                try Task.checkCancellation()
            }
            let received = Set(versions.map(\.revision))
            var resolving: Set<String> = [], combined = false
            deferred = .init()
            do {
                let written = try await LampSyncSettingsStore.update(
                    in: store, patience: patience,
                    mergingVersion: { bundle, version in
                        resolving.insert(version.revision)
                        do {
                            try Self.merge(
                                version, into: &bundle, current: snapshot.revision, syncsDecks: syncsDecks,
                                client: client, deferring: &deferred
                            )
                        } catch LampSyncSettingsStore.StoreError.unreadableVersion {
                            // The copies changed since they were read above.
                            // Read there again, the refusal names the right one.
                            throw LampSyncBundlePass.PrepareAgain()
                        }
                    }
                ) { bundle in
                    // The store merges afresh on each write attempt.
                    combined = !resolving.isEmpty
                    defer {
                        resolving.removeAll()
                        deferred = .init()
                    }
                    if let part {
                        // What the part prepared is right for these copies
                        // alone. One can change only settings the part merges
                        // itself, leaving the bundle compared here as it was.
                        // (`Verification/SyncMerge.lean`: `preparationStands`.)
                        guard bundle == merged, resolving == received else { throw LampSyncBundlePass.PrepareAgain() }
                        try part.contribute(&bundle)
                    }
                    if !deferred.isEmpty { try bundle.mergeDeckDeletions(deferred) }
                }
                // Something else took them away first, and nothing was written.
                guard combined else { return false }
                log(.info, "Combined the copies iCloud kept of the sync file", nil)
                guard let part else { return true }
                try part.committed(written)
                throw PassError.mergingCopies(combined: true)
            } catch is LampSyncBundlePass.PrepareAgain {
                continue
            }
        }
        throw LampSyncSettingsStore.StoreError.tooManyAttempts
    }

    public func run() async throws -> Result {
        // Nothing done for a caller who has already let go, not even the
        // settings journal's replay.
        try Task.checkCancellation()
        let key = Data(library.rootURL.resolvingSymlinksInPath().standardizedFileURL.path.utf8)
        guard Self.running.insert(key).inserted else { throw PassError.alreadyRunning }
        defer { Self.running.remove(key) }
        let removals = LampSyncPassRemovals()
        var returnsResult = false
        defer { if !returnsResult { keepUnreported(removals, for: key) } }
        // First, so that a pass that fails or is stopped anywhere counts.
        try await library.beganPass(at: source, account: workspaceAccount)
        let macSettings: LampSyncBundleSettings?
        let libraryOwnsPlans: Bool
        switch settings {
        case .macDefaults:
            libraryOwnsPlans = true
            #if !canImport(Darwin)
            // Apple reads the whole of the defaults without one; elsewhere there
            // is nothing to read without a name, and a settings read stops.
            guard defaultsDomain != nil else { throw PassError.noSettingsDomain }
            #endif
            // Finish an interrupted settings commit against the same defaults
            // it began on, before anything is read.
            try LampSyncSettingsCommit.recover(
                from: library.rootURL, to: defaults, storedIn: defaultsDomain, fileManager: fileManager
            )
            macSettings = LampSyncBundleSettings(
                defaults: defaults, libraryRoot: library.rootURL,
                source: preferenceSource, domainName: defaultsDomain, fileManager: fileManager
            )
        case .client:
            libraryOwnsPlans = false
            macSettings = nil
        }
        // Before the server is touched, and before another device's deletions
        // are carried out here: a pass that can't tell what was removed here
        // would fetch it all back. Every later read of the queue throws too,
        // for one that stops being readable while the pass runs.
        _ = try LampSyncRemovedModules.read(fromLibraryAt: library.rootURL, fileManager: fileManager)
        // The records are read and written away from the main thread. A
        // library's records name every file it has synced, and decoding them
        // (each path brought to the current layout as it is read) held the
        // main thread 20 ms and more, at the start of every pass, and writing
        // them again at its end: a pass follows each autosave, while the
        // writer is typing. Only the pass writes them, one pass at a time
        // (`saveRecords`).
        let recordsRoot = library.rootURL
        let recordsFiles = fileManager
        let (loaded, recordsAbsent) = await Task.detached {
            do {
                let records = try LampSyncFileRecords.readIfPresent(fromLibraryAt: recordsRoot, fileManager: recordsFiles)
                return (records, records == nil)
            } catch {
                return (nil, false)
            }
        }.value
        var records = loaded ?? LampSyncFileRecords()
        var refusals = LampSyncModuleRefusals(root: recordsRoot, fileManager: recordsFiles, log: log)
        var deckRefusals = LampSyncDeckRefusals(root: recordsRoot, log: log)
        let erased = try await library.pendingErasure()
        erased.apply(to: &records)
        var migratedInstalledDates = false
        // And once more before the server is touched.
        try Task.checkCancellation()
        // Whom this device has met, from what earlier passes left, before this
        // one leaves anything. The settings go by a name of their own.
        try await library.startServersMet(
            records: loaded, recordsAbsent: recordsAbsent,
            settled: Set((macSettings?.agreedSources ?? []).map { $0 == preferenceSource ? source : $0 })
        )
        // From here a folder that is gone stops the pass, where this device
        // has synced with it: taken for a new library, it would be sent
        // everything, and forgotten with all that was recorded of it.
        let store = try await Self.requiringItsFolder(self.store, at: source, of: library, records: loaded)

        // What the server sent, when it sent something unusable.
        //
        // Both requests, labelled, because they can disagree: the read that
        // failed used the **GET's** ETag, while a PROPFIND is a different
        // request and some WebDAV servers answer only one of them. Reporting
        // the PROPFIND alone could show a perfectly good value for a GET that
        // carried none, and send the next day's work in the wrong direction.
        func reportingWeakRevision<T>(_ work: () async throws -> T) async throws -> T {
            do {
                return try await work()
            } catch LampSyncSettingsStore.StoreError.unversioned {
                let path = LampSyncFolderLayout.bundlePath
                let onGet = try? await store.read(path: path)?.revision
                let onPropfind = try? await store.revision(path: path)
                func shown(_ revision: String??) -> String {
                    guard let revision, let revision else { return "none" }
                    return "“\(revision)”"
                }
                throw PassError.weakBundleETag(
                    "GET \(shown(onGet)), PROPFIND \(shown(onPropfind))"
                )
            }
        }

        // The pass itself never runs beside a version (`copiesStep`).
        let combinedCopies = try await reportingWeakRevision { try await mergeCopies(in: store) }
        // Whose the records are, too, where another account was said. As they
        // were, they still say who had what was removed before now
        // (`agreedAtStart`).
        var begun = loaded
        if begun?.beginPass(in: source, as: workspaceAccount) == true, let begun {
            try await Self.saveRecords(begun, inLibraryAt: recordsRoot, fileManager: recordsFiles, holding: holdWhileSavingRecords)
        }
        // The mapping used to live in a client's defaults alone. Seeded
        // rather than read, so a client that has synced before does not mint
        // fresh module IDs and publish a second module for every highlight
        // set it has.
        if !seedHighlightModuleIDs.isEmpty {
            // Defaults are offered on every pass. A legacy name alone
            // cannot restore a claim that an unpublished fold gave up.
            let live = Set(try await library.highlightSets().map { LampExactID($0.id) })
            let seeds = seedHighlightModuleIDs.filter { id, moduleID in
                live.contains(LampExactID(id)) || hasHighlightFile(moduleID, in: records)
            }
            records.seedHighlightModuleIDs(seeds, in: source)
        }

        // A folder of this run's own, so a pass run again never takes in
        // what an earlier run staged, and gone when the run is.
        let thisRun = workspace.appendingPathComponent("run-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: thisRun) }
        let exports = thisRun.appendingPathComponent("Exports", isDirectory: true)
        let staging = thisRun.appendingPathComponent("Staging", isDirectory: true)
        // What the pass learns while installing, which it cannot write to the
        // records itself: the pass holds those exclusively while it runs.
        let learned = LampSyncLibrarySide.Learned()
        defer {
            if !returnsResult {
                Self.unsaid[key, default: []] += keptDecks(learned).filter { Self.unsaid[key]?.contains($0) != true }
            }
        }
        // Copied out before the pass, which holds `records` exclusively while
        // it runs. Inverted for the pass: a tombstone names a module path and
        // deleting the set behind it needs the set's own ID.
        let recorded = records.highlightModuleIDs(in: source)
        let highlightModuleIDs = LampSyncHighlightModules.exactModuleIDs(recorded)
        // Skills and documents use the active source. A module may have arrived from
        // any source, so its digest is checked against them all.
        let agreedAtStart = records
        _ = records.beginPass(in: source, as: workspaceAccount)
        let decksThere = syncsDecks ? try await library.decks(at: source, account: workspaceAccount, records: agreedAtStart) : nil
        // Built from the sets that *exist*, not from the whole mapping.
        //
        // `forget(path:)` clears a file's record and leaves the set mapping
        // alone, so a set deleted here leaves its entry behind — and the
        // phone names a new set on the same translation `<translation>-
        // highlights` again, so the same module ID comes back pointing at a
        // different set. Inverting the whole mapping then resolves that module
        // ID to whichever entry Dictionary happened to yield first, which is
        // unordered and seeded per process: the same library would delete the
        // right set on one run and silently delete nothing on the next.
        let setIDsByModule = LampSyncHighlightModules.setIDsByModule(
            highlightModuleIDs,
            existingSetIDs: try await library.highlightSetIDsForSync(backfillingFrom: recorded)
        )
        var passLibrary = LampSyncLibrarySide(
            library: library, workspace: staging, fileManager: fileManager, defaults: defaults, learned: learned,
            pendingErasure: erased, highlightSetIDsByModule: setIDsByModule,
            deviceName: deviceName, syncsWorkspaceFiles: syncsWorkspaceFiles,
            openWritings: openWritings, here: here, receiver: receiver,
            log: log
        ) { path in
            guard let file = try await store.read(path: path) else {
                // The folder's listing has to agree that it isn't there. A
                // file on its way down from iCloud is listed but not read.
                let folder = LampPath.splitLast(path).folder
                let name = LampBookMediaFiles.fileSystemKey(LampPath.splitLast(path).name)
                let listed = try await store.list(directory: folder + "/") ?? []
                guard !listed.contains(where: { LampBookMediaFiles.fileSystemKey($0.name) == name }) else {
                    throw PassError.incompleteRemoteImport([path])
                }
                return nil
            }
            if LampSyncFolderLayout.kind(of: path) == .devotionalMedia {
                let parts = LampPath.components(path)
                if parts.count == 4, parts[1] != LampSyncLibrarySide.remoteWritingModuleID,
                   let folder = LampPortableDevotionalMedia.folderURL(
                       rootURL: library.rootURL, scope: .devotional, ownerID: parts[2]
                   ) {
                    learned.note(fetched: file, at: path, placedAt: folder.appendingPathComponent(parts[3]))
                }
            }
            return file.data
        }

        passLibrary.checksPictureOwners = true
        passLibrary.serverWritings = .init(
            source: source, read: { try await store.read(path: $0) },
            agreedRevision: { agreedAtStart.record($0, in: source)?.effectiveRevision },
            agreedDigest: { agreedAtStart.record($0, in: source)?.uploadedDigest }
        )

        // What `receiving` prepared against. A contribution is computed from
        // the bundle as read — the preference merge in particular — so
        // applying it to a newer one would publish a decision made about
        // something else, and quietly drop whatever the other device wrote.
        var preparedFrom: LampSyncSettingsBundle?
        var mirrorDeckDeletions = LampPresentationDeckDeletionLedger()
        // The server's record of deleted decks, and which of this library's
        // are its to hear of, once the gather has weighed them.
        var deckDeletionsThere = LampPresentationDeckDeletionLedger()
        var deckDeletionsSent = LampPresentationDeckDeletionLedger()
        var plannedSettings: LampSyncBundleSettings.Planned?
        var ledgers: LampSyncBundleLedgers.Contribution?
        var manifest = LampSyncLibraryManifest()
        var unreadableLedger = false
        var ledgerMerged = false
        var workspaceGate: LampSyncWorkspaceGate.Result?
        var moreWritingsToMove = false
        var sweptDecks: [String: Int64] = [:]
        var gaps: [LampSyncLocalFiles.Unreadable] = []
        var damagedDecks: [LampSyncLocalFiles.Unreadable] = []
        var unansweredDecks: [String] = []
        var neverArrived: [String] = []
        var skippedHighlightSets: [String] = []
        // What the gather saw of the server, handed to `observe` as soon as
        // it is known, and again as the pass leaves the server.
        var observation: Observation?
        var adoption: [LampLibrary.AdoptionCandidate] = []
        // When each deletion the pass was handed was made, for forgetting
        // only those, not one made again while it ran.
        var carriedDeletions: [String: Int64] = [:]
        var repicked: [String: Int64] = [:]
        // The digest of each deck the gather found here, by its path.
        var heldDecks: [String: String] = [:]
        var personal = LampSyncServersMet.Gathered()

        var installedWithoutAgreement = Set<LampExactID>()
        // An agreement belongs to the recorded export, even if a save
        // changed the library during the pass. Losing the list is safe.
        func saveAgreements(_ paths: [String]) async {
            for path in paths {
                let agrees = !installedWithoutAgreement.contains(LampExactID(path))
                if let record = records.record(path, in: source) {
                    try? await passLibrary.noteWritingsOnServer(path: path, record: record, allSent: agrees)
                }
                let kind = LampSyncFolderLayout.kind(of: path)
                guard agrees, kind == .module(.notes) || kind == .module(.devotionals),
                      let digest = records.record(path, in: source)?.uploadedDigest else { continue }
                try? await passLibrary.noteAgreed(path: path, digest: digest)
            }
        }

        // Even a failed pass saves records after the local fold committed.
        func forgetUnpublishedNames() {
            for fold in learned.foldedHighlightSets {
                let id = LampExactID(fold.from)
                guard let moduleID = highlightModuleIDs[id],
                      !hasHighlightFile(moduleID, in: agreedAtStart) else { continue }
                records.sources[source]?.highlightModuleIDsBySet[id.string] = nil
            }
        }

        // Keep this source's mappings even if the client fails to record the commit.
        func rememberNames(where keeps: (String) -> Bool = { _ in true }) {
            let learnedNames = learned.highlightModuleIDsBySet
            let representable = LampSyncHighlightModules.unambiguousModuleIDs(
                highlightModuleIDs.merging(learnedNames) { _, learned in learned }
            )
            for (setID, moduleID) in learnedNames where representable[setID.string] != nil && keeps(moduleID) {
                records.setHighlightModuleID(moduleID, forSet: setID.string, in: source)
            }
        }

        let place = LampSyncServersMet.Place(source: source, account: workspaceAccount, highlightModuleIDs: highlightModuleIDs)
        var outcome: LampSyncBundlePass.Outcome
        do {
        outcome = try await LampLibrary.$syncingAt.withValue(place) { try await reportingWeakRevision {
            try await LampSyncBundlePass(
            store: store, library: passLibrary, source: source, now: LampLibrary.nowMilliseconds
        ).run(
            gathering: {
                if adoptsEditableModules {
                    adoption = try await library.makeInstalledModulesEditable(
                        records: loaded == nil ? nil : agreedAtStart, source: source
                    )
                    adoption.forEach(logAdoption)
                }
                let gathered = try await self.gather(
                    library: library, store: store, source: source,
                    exports: exports, staging: staging,
                    highlightModuleIDs: highlightModuleIDs, manifest: manifest, combinedCopies: combinedCopies,
                    unreadableLedger: unreadableLedger, ledgerMerged: ledgerMerged, sweptDecks: sweptDecks,
                    decksThere: decksThere, deckDeletionsThere: deckDeletionsThere,
                    agreed: agreedAtStart, recordsReadable: loaded != nil, recordsAbsent: recordsAbsent,
                    passLibrary: passLibrary, learned: learned, deckRefusals: deckRefusals
                )
                // From the same look as its path's deletion. Published
                // apart, the path would name no deck on the other devices.
                deckDeletionsSent = gathered.deckDeletions
                ledgers?.decks = deckDeletionsSent
                damagedDecks = gathered.damagedDecks
                unansweredDecks = gathered.unansweredDecks
                neverArrived = gathered.neverArrived
                migratedInstalledDates = gathered.migratedInstalledDates
                gaps = gathered.gaps
                skippedHighlightSets = gathered.skippedHighlightSets
                observation = gathered.observation
                workspaceGate = gathered.workspaceGate
                moreWritingsToMove = gathered.moreWritingsToMove
                carriedDeletions = gathered.gathered.deletedLocally
                for file in gathered.gathered.local where file.kind == .deck { heldDecks[file.path] = file.digest }
                repicked = gathered.repicked
                personal = .init(exported: gathered.gathered.local.map(\.path), kept: gathered.editablePaths, manifest: manifest)
                // A module can be deleted after preparation and before
                // the queue read. Never publish its path deletion ahead
                // of the item deletions committed before it was queued.
                var files = gathered.gathered
                refusals.gather(setAside, source: source, editablePaths: gathered.editablePaths, into: &files)
                if syncsDecks {
                    deckRefusals.gather(
                        source: source, store: .init(rootURL: library.rootURL), here: here,
                        read: gathered.readDecks, into: &files
                    )
                }
                files.takingTheirs = { [members = manifest] path, revision in
                    guard LampSyncFolderLayout.kind(of: path) == .deck else { return }
                    let entry = members.entry(at: path)
                    if entry?.presentSince == nil || !LampSyncConditionalWrite.namesSameRevision(entry?.revision, revision) {
                        learned.note(undatedDeck: path)
                    }
                }
                // As they were at the start but for this and whose they are,
                // so that a stop leaves the rest to be found again as it
                // always was.
                var kept = begun
                files.beforeSending = { path, current in
                    if loaded == nil {
                        // Nothing on disk to leave alone: as a pass that throws saves them.
                        kept = agreedAtStart
                        kept?.sources[source, default: .init()].files = current.sources[source]?.files ?? [:]
                        kept?.sources[source]?.account = current.sources[source]?.account
                        kept?.sources[source]?.copiesHad = current.sources[source]?.copiesHad
                    } else {
                        kept?.sources[source, default: .init()].files[path, default: .init()].unanswered
                            = current.record(path, in: source)?.unanswered
                        if let had = current.sources[source]?.copiesHad?[path] {
                            var copiesHad = kept?.sources[source]?.copiesHad ?? [:]
                            copiesHad[path] = had
                            kept?.sources[source, default: .init()].copiesHad = copiesHad
                        }
                    }
                    guard let kept else { return }
                    try await Self.saveRecords(kept, inLibraryAt: recordsRoot, fileManager: recordsFiles, holding: holdWhileSavingRecords)
                }
                files.revisionMismatch = { [log] path, listed, received in
                    log(.warning, "The server used different revision tags or the module changed since the listing.",
                        "\(path) listed \(listed), GET \(received)")
                }
                let queued = carriedDeletions.filter { path, _ in
                    let kind = LampSyncFolderLayout.kind(of: path)
                    return kind == .module(.notes) || kind == .module(.devotionals)
                }
                // Conversion can restore an item after the pass prepared
                // its ledger. Publish that presence with the module, even
                // when the installed copy still awaits removal.
                let converted = adoption.contains { $0.verdict.madeEditable }
                // Inventory can queue a document after the sweep saw its
                // writing held. Carry any intervening writing deletion too.
                let removesDocument = carriedDeletions.keys.contains { LampSyncFolderLayout.kind(of: $0) == .writingDocument }
                if converted || !queued.isEmpty || removesDocument || !gathered.swept.isEmpty
                    || !learned.foldedHighlightSets.isEmpty {
                    ledgers?.personal = try await library.personalDeletionLedger()
                }
                // A sweep must neither cancel nor acknowledge a different
                // removal. Only the queue's own date identifies that request.
                for path in gathered.swept { carriedDeletions[path] = gathered.alsoQueued[path] }
                let swept = gathered.swept.subtracting(gathered.alsoQueued.keys)
                if !queued.isEmpty || !swept.isEmpty {
                    let serverHere = LampSyncRemovedModules.Here(
                        source, account: workspaceAccount, accounts: try await library.syncServersMet().accounts(at: source)
                    )
                    files.cancelledRemovals = {
                        // Read as the removals are published: a document can
                        // be saved any time until then. With no answer they
                        // wait for the next pass, which finds them again.
                        let cancelled: Set<String> = swept.isEmpty ? [] : {
                            guard let wanted = try? LampAbsentWritings.wanted(inLibraryAt: library.rootURL) else { return swept }
                            return ledgers.map {
                                LampSyncWritingFiles.cancelledSweep(swept, in: $0.personal, wanted: wanted)
                            } ?? []
                        }()
                        guard !queued.isEmpty else { return cancelled }
                        // Thrown inside the bundle update, which then
                        // publishes no deletion and so deletes no file.
                        let current = try LampSyncRemovedModules.read(fromLibraryAt: library.rootURL, fileManager: fileManager)
                            .stillAsked(at: serverHere)
                        return cancelled.union(queued.compactMap { current[$0.key] == $0.value ? nil : $0.key })
                    }
                }
                files.fetchedMedia = learned.fetchedMedia
                files.didDeleteLocally = { removals.note(file: $0) }
                files.repeatsUnmergedRows = passLibrary.gathered.repeatsUnmergedRows
                files.installedWithoutAgreement = { installedWithoutAgreement.insert(LampExactID($0)) }
                return files
            },
            records: &records,
            // One that came since: what this pass did was right by the bundle
            // it read, and preparing again would take in the version's
            // deletions after files were planned without them.
            mergingVersion: { _, _ in throw PassError.mergingCopies(combined: false) },
            plannedKinds: syncs,
            confirmByReading: confirmByReading,
            patience: patience,
            receiving: { snapshot in
                guard Self.copiesStep(
                    versions: !snapshot.versions.isEmpty, inPass: true, client: macSettings == nil, began: false
                ) == .pass else { throw PassError.mergingCopies(combined: false) }
                let bundle = snapshot.bundle
                if case .client(let part) = settings {
                    try await part.receive(snapshot)
                    // Told to stop as it prepared, it takes in no deletion.
                    try Task.checkCancellation()
                }
                manifest = bundle.manifest
                preparedFrom = bundle
                plannedSettings = try macSettings?.receive(bundle)
                let applied = try await LampSyncBundleLedgers.apply(
                    bundle, to: library, fileManager: self.fileManager, syncsDecks: syncsDecks, decks: decksThere,
                    syncsPlanProgress: libraryOwnsPlans, inUse: openWritings,
                    removals: removals, log: log, afterRemovingDecks: afterRemovingDecks
                )
                sweptDecks = applied.sweptDecks
                ledgerMerged = applied.personalDeletionsApplied
                unreadableLedger = bundle.personalDeletions != nil && !applied.personalDeletionsApplied
                passLibrary.gathered.appliedLedger(removing: applied.removedModuleWritings)
                // Read after applying, so what goes back up includes what was
                // just taken in, and read here because the update's change
                // cannot await.
                learned.foldedLedger = nil
                ledgers = try await LampSyncBundleLedgers.prepareContribution(
                    from: library, fileManager: self.fileManager, readingState: readingState,
                    syncsDecks: syncsDecks, syncsPlanProgress: libraryOwnsPlans
                )
                // This library's own record is of every server's decks.
                deckDeletionsThere = LampSyncBundleLedgers.deckDeletions(in: bundle) ?? .init()
                ledgers?.decks = deckDeletionsSent
                if let mirroredDecksRoot {
                    mirrorDeckDeletions = try LampPresentationDeckSync.deletions(
                        in: mirroredDecksRoot, mirroring: source, fileManager: self.fileManager
                    )
                }
            },
            contributing: { bundle in
                guard bundle == preparedFrom else { throw LampSyncBundlePass.PrepareAgain() }
                if case .client(let part) = settings {
                    try part.contribute(&bundle)
                } else if let macSettings, let plannedSettings {
                    try macSettings.contribute(plannedSettings, to: &bundle)
                }
                if let folded = learned.foldedLedger { ledgers?.personal = folded }
                try ledgers?.apply(to: &bundle)
                var mirrored = LampPresentationDeckDeletionLedger()
                for (id, date) in mirrorDeckDeletions.deletedAt where LampPresentationDeckSync.mirrorCanDelete(id) {
                    mirrored.record(id, at: date)
                }
                if !mirrored.isEmpty { try bundle.mergeDeckDeletions(mirrored) }
            }
        )
        } }
        } catch {
            forgetUnpublishedNames()
            // Kept even so: a pass that stopped after writing files leaves
            // their revisions in `records`, unrecorded in the manifest, and
            // the next pass records them. Lost, a copy this device sent and then
            // deleted reads as one someone else put back, and comes back.
            //
            // With whose each highlight file is, or a set deleted here couldn't
            // be told from it. A name that has no file yet is chosen again:
            // another device can publish under it first.
            rememberNames { hasHighlightFile($0, in: records) }
            records.stopPass(in: source, since: agreedAtStart)
            // No outcome on a throw. Only records this pass moved count, and
            // noting a deck moves none.
            let changed = records.sources[source]?.files.compactMap { path, record in
                agreedAtStart.record(path, in: source) == record ? nil : path
            }
            records = await Self.notingStatedDecks(
                records, since: agreedAtStart, in: source, held: heldDecks, inLibraryAt: recordsRoot
            )
            do {
                try await Self.saveRecords(records, inLibraryAt: recordsRoot, fileManager: recordsFiles, holding: holdWhileSavingRecords)
                await saveAgreements(changed ?? [])
                try await library.clearPendingErasure(erased)
            } catch { /* Keep the original pass error. */ }
            throw error
        }

        forgetUnpublishedNames()
        let deferred = learned.deferredMerges
        outcome.reconciled.removeAll { deferred.contains($0) }
        outcome.changedDuringPass.append(contentsOf: deferred.sorted())
        for message in outcome.unobservedArchiveMessages {
            log(.warning, "Deferred a deletion because sync did not see the installed archive", message)
        }
        for notice in learned.rescued {
            let count = notice.noteCount + notice.writingTitles.count
            log(.notice, "Rescued \(count) unsynced \(count == 1 ? "item" : "items") from a deleted module", nil)
        }
        if migratedInstalledDates { records.migratedInstalledModuleDates = true }
        rememberNames()
        // The bundle succeeded. Save its records and retire its deletions
        // before reporting any error recording the client's settings.
        let clientCommit = Swift.Result {
            if case .client(let part) = settings, let written = outcome.written {
                try part.committed(written)
            }
        }
        // Or each pass would ask after them again.
        for path in neverArrived where records.record(path, in: source) == agreedAtStart.record(path, in: source) {
            records.forget(path, in: source)
        }
        records.endPass(
            in: source, as: workspaceAccount, since: agreedAtStart,
            manifest: outcome.written?.bundle.manifest ?? manifest, listing: outcome.listing
        )
        records = await Self.notingStatedDecks(
            records, since: agreedAtStart, in: source, held: heldDecks, inLibraryAt: recordsRoot
        )
        try await Self.saveRecords(records, inLibraryAt: recordsRoot, fileManager: recordsFiles, holding: holdWhileSavingRecords)
        await saveAgreements(outcome.uploaded + outcome.installed + outcome.alreadyInStep)
        // Before anything here can throw. A client whose commit keeps failing
        // would otherwise never have met a server it syncs with every day.
        await meetServer(
            after: outcome, records: records, manifest: outcome.written?.bundle.manifest ?? manifest,
            personal: personal, complete: !unreadableLedger && skippedHighlightSets.isEmpty
        )
        // The manifest carries these now, so this device need not. `tombstoned`
        // is what the manifest took, not what the plan asked for, which
        // matters here more than anywhere: this device's deletions come from the
        // deck ledger and the personal ledger, which keep their records for
        // ever, so it asks for the same tombstones on every pass. Keyed on
        // the ask, and writing regardless, this dated a file
        // `LampSyncLocalWork` reads — so the Mac saw work to publish every
        // time it published, and synced every six seconds for as long as it
        // was open. `settle` writes only where the record moved as well.
        // `settled` too: deletions the manifest already carried, from a pass
        // that stopped before forgetting them, with a copy written since put
        // back. Kept, each would plan its path as deleted here for good.
        // A queue that can't be read fails the pass, but only once what this
        // committed pass owes besides is done.
        let accounts: Swift.Result<Set<LampExactID>, Error>
        do { accounts = .success(try await library.syncServersMet().accounts(at: source)) }
        catch { accounts = .failure(error) }
        let forgotten = Swift.Result {
            try LampSyncRemovedModules.settle(
                outcome.tombstoned + outcome.settled, carried: carriedDeletions,
                at: .init(source, account: workspaceAccount, accounts: accounts.get()), inLibraryAt: library.rootURL, fileManager: fileManager
            )
        }
        if let macSettings, let plannedSettings {
            try macSettings.remember(plannedSettings)
        }
        // Membership as the pass leaves the server, not as it found it. An
        // update that retried against another device's deletion finishes
        // with that deletion in, and reconciling against the opening manifest
        // would leave its source drawn as "On the server". The listing stays
        // the gather's: revisions are what was seen, not what was written.
        if let written = outcome.written?.bundle, let opened = observation {
            observe(opened.with(
                members: Set(written.manifest.members.map(\.path)),
                deleted: Set(written.manifest.tombstones.map(\.path))
            ))
        }
        // Retire only what this pass saw, after saving the records and
        // reporting the committed manifest. A failed clear can be retried.
        try await library.clearPendingErasure(erased)
        _ = try forgotten.get()
        if !repicked.isEmpty {
            // A failed document merge is reported for the whole group.
            // Only a completed action on this path can retire its removal.
            let completed = Set(outcome.uploaded + outcome.installed + outcome.reconciled
                + outcome.alreadyInStep + outcome.deletedLocally)
            let finished = repicked.keys.filter { path in
                guard !outcome.withheld.contains(path), !outcome.changedDuringPass.contains(path) else { return false }
                if LampSyncFolderLayout.kind(of: path) == .writingDocument {
                    return completed.contains(path)
                }
                // Independent archive failures are labelled with the path.
                return !outcome.failures.contains { $0.hasPrefix("\(path): ") }
            }
            try LampSyncRemovedModules.forget(
                finished, carried: repicked, inLibraryAt: library.rootURL, fileManager: fileManager
            )
        }
        try clientCommit.get()
        let refused = await refusals.record(outcome, source: source, library: library)
        var kept: [KeptDeck] = []
        if syncsDecks {
            deckRefusals.record(&outcome, source: source)
            outcome.deferred.append(contentsOf: unansweredDecks)
            reportDamagedDecks(damagedDecks, replaced: learned.replacedDecks.map(\.path), in: &outcome)
            let settled = keptDecks(learned)
            kept = settled + (Self.unsaid.removeValue(forKey: key) ?? []).filter { !settled.contains($0) }
            for deck in kept { log(.notice, "Kept a deck's other file (\(deck.reason.rawValue))", deck.keptAs) }
        }
        // Wait for imports and retries to finish. Nothing in this report
        // feeds the file plan, the removal queue or the committed manifest.
        // Cancelled here, the pass has already committed: it goes without a
        // report instead of failing.
        var inventory: LampSyncWorkspaceInventory.Report?
        if syncsWorkspaceFiles {
            let open = Set((openWritings() ?? knownOpenWritings()).map(LampExactID.init))
            inventory = try? await library.workspaceInventory.report(
                library: library, manifest: outcome.written?.bundle.manifest ?? manifest,
                unreadableLedger: unreadableLedger, open: open, fileManager: fileManager)
            inventory?.logTotals(log)
        }
        returnsResult = true
        var heldWritings: [LampWritingPictureFault] = [], passedOn: [LampWritingPictureFault] = []
        var libraryOwesAnotherPass = passLibrary.gathered.heldBackUnverified || moreWritingsToMove
        var theirPictures = Set<String>()
        for (path, export) in passLibrary.gathered.writings {
            guard let module = LampSyncFolderLayout.remoteModuleID(of: path) else { continue }
            func pictures(_ fault: LampWritingPictureFault) -> [String] {
                fault.missingFiles.compactMap {
                    try? LampPortableDevotionalMedia.iOSRemotePath(moduleID: module, devotionalID: fault.id, filename: $0)
                }
            }
            for fault in export.held + export.passedOn {
                theirPictures.formUnion(pictures(fault))
                // A list the gather can't read either is reported by title.
                if fault.reason == .unreadableList { theirPictures.insert(fault.title.isEmpty ? fault.id : fault.title) }
            }
            passedOn += export.passedOn
            for fault in export.held {
                if fault.isMended(mediaRootURL: library.rootURL) {
                    libraryOwesAnotherPass = true
                } else if fault.reason != .missingFile || !pictures(fault).contains(where: { picture in
                    // One that couldn't be fetched is a failure already, and
                    // may well be there.
                    outcome.failures.contains { $0.hasPrefix(picture + ": ") }
                }) {
                    heldWritings.append(fault)
                }
            }
        }
        let late = LampSyncLateCopies.late(outcome.awaitingNamedCopy, now: LampLibrary.nowMilliseconds())
        let lateCopies = late.isEmpty ? nil
            : await LampSyncLateCopies.notice(late, names: LampSyncLateCopies.names(of: late, in: library))
        // With those of passes that stopped, unless a file has come back.
        let unsaidRemovals = Self.unreported.removeValue(forKey: key)
        outcome.deletedLocally += (unsaidRemovals?.files ?? []).filter { path in
            records.record(path, in: source) == nil && !outcome.deletedLocally.contains { LampExactID.same($0, path) }
        }
        let removed = removals.report(besides: outcome.deletedLocally)
        let earlier = unsaidRemovals?.report(
            besides: outcome.deletedLocally, counted: removed
        ) ?? .init()
        return Result(
            outcome: outcome, refusals: refused,
            gaps: gaps.filter { !outcome.withheld.contains($0.path) && !theirPictures.contains($0.path) },
            heldWritings: heldWritings, passedOnWritings: passedOn, lateCopies: lateCopies,
            libraryOwesAnotherPass: libraryOwesAnotherPass,
            skippedHighlightSets: skippedHighlightSets,
            foldedHighlightSets: learned.foldedHighlightSets,
            adoption: adoption.map { ($0.module.id, $0.module.kind, $0.verdict, $0.skipped) },
            skippedItems: learned.skippedItems, rescued: learned.rescued, keptDecks: kept,
            removed: removed, removedByFailedPasses: earlier,
            manifest: manifest, workspaceInventory: inventory, workspaceGate: workspaceGate, preferences: plannedSettings?.merge
        )
    }

    /// Lists this server among those met, with the personal collections this
    /// pass couldn't agree on. It waits a pass where the server's deletions
    /// couldn't be read, or a highlight set was made too late to be named.
    /// Failing to write it down costs the pass nothing: the next one does.
    ///
    /// A collection whose file went or came and that is apart all the same is
    /// logged: a deletion from it isn't the server's until it agrees.
    private func meetServer(
        after outcome: LampSyncBundlePass.Outcome, records: LampSyncFileRecords, manifest: LampSyncLibraryManifest,
        personal: LampSyncServersMet.Gathered, complete: Bool
    ) async {
        guard complete else { return }
        let collections = LampSyncServersMet.collections(
            personal, outcome: outcome, manifest: manifest, records: records, source: source
        )
        do {
            try await library.meetServer(source: source, account: workspaceAccount, apart: collections.apart)
            let exchanged = Set(outcome.uploaded + outcome.installed + outcome.reconciled)
            let met = try await library.syncServersMet().server(source: source, account: workspaceAccount)
            let apart = (met?.collections ?? []).filter { $0.number == nil && exchanged.contains($0.path) }
            if !apart.isEmpty {
                log(.notice, "Exchanged \(apart.count) collection(s) with this server that it and this device don't agree on yet",
                    apart.map(\.path).joined(separator: ", "))
            }
        } catch {
            log(.warning, "Could not record that this server has been met. Sync will retry.", String(describing: error))
        }
    }

    /// Says of each deck file that states no ID and stays as it is that it
    /// does. One the server's copy replaced is said in `keptDecks`.
    private func reportDamagedDecks(
        _ damaged: [LampSyncLocalFiles.Unreadable], replaced: [String], in outcome: inout LampSyncBundlePass.Outcome
    ) {
        // Fetched again because the bytes here were lost, not by mistake.
        outcome.fetchedAgain.removeAll { path in replaced.contains { LampExactID.same($0, path) } }
        // One saved over during the pass is damaged no more.
        for file in damaged where !(replaced + outcome.changedDuringPass)
            .contains(where: { LampPresentationDeckStore.sameNameButForCase($0, file.path) })
            && !outcome.failures.contains(where: { $0.hasPrefix("\(file.path): ") }) {
            outcome.failures.append("\(file.path): \(file.reason)")
        }
    }

    /// Each deck whose damaged file the server's copy replaced, and each
    /// changed on both sides, with the name its other file is kept under. A
    /// pass that throws has kept them too, and the next that finishes says so.
    private func keptDecks(_ learned: LampSyncLibrarySide.Learned) -> [KeptDeck] {
        let folder = LampPresentationDeckStore(rootURL: library.rootURL).decksDirectoryURL
        func kept(_ path: String, _ keptAs: String, _ reason: KeptDeck.Reason) -> KeptDeck {
            let file = folder.appendingPathComponent(keptAs), name = LampPath.splitLast(path).name
            // By the deck in its place, or by the kept one if that has gone.
            let stated = [folder.appendingPathComponent(name), file].lazy.compactMap {
                (try? Data(contentsOf: $0)).flatMap(LampPresentationDeckStore.stated)
            }.first
            return KeptDeck(
                path: path, name: stated?.name ?? name, keptAs: keptAs,
                digest: (try? LampSyncContentRevision.digest(forFileAt: file)) ?? "", reason: reason
            )
        }
        return learned.replacedDecks.map { kept($0.path, $0.keptAs, .damaged) }
            + learned.keptDecks.filter { $0.outcome != .none }.map { path, keptAs, settled in
                kept(path, keptAs, settled == .sendsOurs ? .savedLaterHere
                    : learned.undatedDecks.contains(LampExactID(path)) ? .undated : .sentLaterThere)
            }
    }

    private struct GatheredLibrary {
        var moreWritingsToMove = false
        var workspaceGate: LampSyncWorkspaceGate.Result?
        var gathered = LampSyncBundlePass.Gathered()
        var editablePaths: [String] = []
        /// This library's deletions of decks that the server is to hear of.
        var deckDeletions = LampPresentationDeckDeletionLedger()
        /// Decks sent with no answer and deleted since, which the server
        /// turned out not to have.
        var neverArrived: [String] = []
        var damagedDecks: [LampSyncLocalFiles.Unreadable] = []
        /// The server's decks read to see whose they are, and found to be
        /// another than the one kept under that name here.
        var readDecks: [(path: String, revision: String, deck: LampPresentationDeckStore.StatedDeck?)] = []
        /// Decks left for the next pass, the server's copy not having been read.
        var unansweredDecks: [String] = []
        var swept: Set<String> = []
        var alsoQueued: [String: Int64] = [:]
        var repicked: [String: Int64] = [:]
        var migratedInstalledDates = false
        var gaps: [LampSyncLocalFiles.Unreadable] = []
        var skippedHighlightSets: [String] = []
        var observation: Observation?
    }

    /// Which path on the server stands for each deck here, where the disk
    /// opens one file by its name in any case. A deck's path is made from its
    /// file's name, and the server can hold that deck under another spelling:
    /// planned apart, its copy would come down over the words here. So where
    /// one live member differs only in case and states this deck's ID, the
    /// deck is synced at that path and its file takes that name.
    ///
    /// Two live spellings are left as they are and said so. Either can hold
    /// words the other does not.
    private func placeDecksAsTheServerDoes(
        _ decks: inout LampSyncLocalFiles.Decks, in library: LampLibrary, live: [String: [String]], manifest: LampSyncLibraryManifest,
        store: any LampSyncRemoteStore, source: String, deckRefusals: LampSyncDeckRefusals, into result: inout GatheredLibrary
    ) async throws {
        guard !live.isEmpty, LampPresentationDeckStore(rootURL: library.rootURL).ignoresCase else { return }
        for (index, file) in decks.candidates.enumerated() where file.kind == .deck {
            guard let id = decks.ids[file.path], let spellings = live[LampBookMediaFiles.fileSystemKey(file.path)],
                  let member = spellings.first(where: { !LampExactID.same($0, file.path) }) else { continue }
            guard spellings.count == 1 else {
                let names = spellings.sorted().map { "\u{201C}\(LampPath.splitLast($0).name)\u{201D}" }
                result.gathered.refused[file.path] = "the server has it in files whose names differ only in case, "
                    + names.joined(separator: " and ") + ", so it isn\u{2019}t synced. \(LampSyncBundlePass.twoSpellingsWayOut)"
                continue
            }
            // Read once: the file then has the member's name, or its ID is
            // remembered as another deck's.
            let revision = manifest.entry(at: member)?.revision
            do {
                let known = deckRefusals.remembered(member, at: revision, in: source)
                if LampPresentationDeckStore.sameName(LampPath.splitLast(member).name, file.url.lastPathComponent) {
                    // One name, its accents written another way.
                } else if known.seen { if known.id.map({ LampExactID.same($0, id) }) != true { continue } }
                else if let copy = try await store.read(path: member) {
                    let stated = LampPresentationDeckStore.stated(in: copy.data)
                    guard let stated, LampExactID.same(stated.id, id) else {
                        let revision = copy.revision ?? revision
                        if let revision { result.readDecks.append((member, revision, stated)) }
                        // It can have come short, so it is asked for again.
                        if stated == nil, revision.map({ deckRefusals.cameUnreadable(member, at: $0, in: source) }) != true {
                            result.unansweredDecks.append(member)
                            result.gathered.withheld.insert(member)
                        } else if revision == nil { result.gathered.withheld.insert(member) }
                        continue
                    }
                }
            } catch {
                try Task.checkCancellation()
                result.gathered.withheld.insert(member)
                result.unansweredDecks.append(member)
                continue
            }
            // Left under its old name, it is only asked about again.
            let renamed = file.url.deletingLastPathComponent().appendingPathComponent(LampPath.splitLast(member).name)
            let moved = LampExclusivePlacement.Moves.system.plainRename(file.url.path, renamed.path) == 0
            decks.candidates[index] = .init(path: member, kind: .deck, url: moved ? renamed : file.url)
            decks.ids[file.path] = nil
            decks.ids[member] = id
        }
    }

    /// Everything this device holds, as remote paths with digests.
    ///
    /// Every kind the archive used to carry has a home here: the installed
    /// modules, the three editable collections, the files a writing embeds,
    /// the pictures a book, commentary or lexicon shows, the decks and their images, and the
    /// workspaces. A kind left out would simply stop syncing, quietly, so
    /// this is the list to check against the layout when one is added.
    private func gather(
        library: LampLibrary,
        store: any LampSyncRemoteStore,
        source: String,
        exports: URL,
        staging: URL,
        highlightModuleIDs: [LampExactID: String],
        manifest: LampSyncLibraryManifest, combinedCopies: Bool,
        unreadableLedger: Bool, ledgerMerged: Bool, sweptDecks: [String: Int64],
        decksThere: LampSyncDecksAtServer?, deckDeletionsThere: LampPresentationDeckDeletionLedger,
        agreed: LampSyncFileRecords, recordsReadable: Bool, recordsAbsent: Bool,
        passLibrary: LampSyncLibrarySide,
        learned: LampSyncLibrarySide.Learned, deckRefusals: LampSyncDeckRefusals
    ) async throws -> GatheredLibrary {
        // A quit can leave the old files beside a committed rescue. Give
        // them their new owner before any sweep sees a deleted writing.
        var inUse = openWritings()
        var moreWritingsToMove = false
        do {
            try await library.replayWritingMoves(
                device: deviceName, inUse: &inUse, isMoreLeft: &moreWritingsToMove, asking: openWritings)
        } catch {
            try Task.checkCancellation()
            log(.warning, "Could not finish moving rescued writing files. Sync will retry.", String(describing: error))
        }
        do {
            try await library.copyWorkspaces(
                manifest: manifest, syncsFiles: syncsWorkspaceFiles, syncsDecks: syncsDecks, log: log)
        } catch {
            try Task.checkCancellation()
            log(.warning, "Could not copy a rescued writing’s workspace. Sync will retry.", String(describing: error))
        }
        var result = GatheredLibrary()
        result.moreWritingsToMove = moreWritingsToMove
        let modules = try await library.installedModuleFiles()
        let placed = LampSyncLocalFiles.installedModules(modules, here: here)
        let states = try await library.editableModuleSaveTimes()
        result.gaps += placed.unplaceable

        // A set can have different names on different servers. Discover this
        // server's name even when the library already has a name from elsewhere.
        var moduleIDs = highlightModuleIDs
        var sets = try await library.highlightSets()
        var ambiguousPaths = Set<String>()
        let recorded = sets.compactMap { moduleIDs[LampExactID($0.id)].map(LampExactID.init) }
        var serverNames: [LampExactID: String]?
        if Set(recorded).count != sets.count {
            var foldedRevisions: [LampExactID: String] = [:]
            for claim in try await library.highlightFoldClaims() where claim.held {
                guard let moduleID = moduleIDs[claim.id],
                      let path = try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: moduleID)
                else { continue }
                foldedRevisions[LampExactID(path)] = agreed.record(path, in: source)?.effectiveRevision
            }
            let discovered = try await LampSyncHighlightModules.discoverSets(
                in: store, foldedRevisions: foldedRevisions
            )
            let onServer = discovered.mapValues(\.moduleID)
            // What is recorded wins: it is this device's own history with this
            // source, and discovery is only filling gaps.
            for (setID, moduleID) in onServer where moduleIDs[setID] == nil {
                moduleIDs[setID] = moduleID
                learned.note(setID: setID.string, moduleID: moduleID)
            }

            // Reserve every usable stored name before minting. A different
            // set can otherwise mint the name a later set brought with it.
            var taken = LampSyncHighlightModules.TakenNames()
            for id in moduleIDs.values { taken.reserve(id) }
            for id in onServer.values { taken.reserve(id) }
            // Discovery can miss a live file. Reserve its path too so
            // a later deletion cannot reach the wrong set.
            for path in manifest.paths where LampSyncFolderLayout.kind(of: path) == .module(.highlights) {
                if let id = LampSyncFolderLayout.remoteModuleID(of: path) { taken.reserve(id) }
            }
            // A known file of the same translation is a meeting at this
            // exact path. Keep the name provisionally until the fold tells
            // us which set to record. An alias or an unread path stays taken.
            let files = Dictionary(grouping: discovered.keys) {
                LampBookMediaFiles.fileSystemKey(discovered[$0]!.moduleID)
            }
            // Discovery can name a set we have yet to install. A historical
            // mapping alone no longer gives a missing set a claim.
            let live = Set(sets.map { LampExactID($0.id) }).union(discovered.keys)
            let claims = Dictionary(grouping: moduleIDs.keys.filter(live.contains)) {
                LampBookMediaFiles.fileSystemKey(moduleIDs[$0]!)
            }
            for set in sets where moduleIDs[LampExactID(set.id)] == nil {
                guard let id = set.moduleID,
                      let path = try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: id)
                else { continue }
                let key = LampBookMediaFiles.fileSystemKey(id)
                if taken.reserve(id) {
                    learned.note(setID: set.id, moduleID: id)
                } else {
                    guard let matches = files[key], matches.count == 1, claims[key] == matches,
                          LampExactID.same(moduleIDs[matches[0]], id),
                          let file = discovered[matches[0]], LampExactID.same(file.moduleID, id),
                          let translation = file.translationID,
                          LampTranslationID.sameTranslation(translation, set.translationID),
                          manifest.entry(at: path)?.isMember != false
                    else { continue }
                }
                moduleIDs[LampExactID(set.id)] = id
            }
            for set in sets where moduleIDs[LampExactID(set.id)] == nil {
                let minted = taken.mint(forSet: set.id)
                moduleIDs[LampExactID(set.id)] = minted
                learned.note(setID: set.id, moduleID: minted)
            }
            // A String-keyed record cannot represent both spellings. Do
            // not even record a download as agreed for this path. A
            // tombstone goes through the deletion check and its warning.
            let spellings = Dictionary(grouping: moduleIDs.keys, by: \.string)
            for set in sets {
                let key = LampExactID(set.id)
                guard let id = moduleIDs[key], let twins = spellings[set.id], twins.count > 1,
                      twins.contains(where: { $0 != key && LampExactID.same(moduleIDs[$0], id) }),
                      let path = try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: id),
                      manifest.entry(at: path)?.isMember != false, ambiguousPaths.insert(path).inserted
                else { continue }
                log(.warning, "Deferred an ambiguous highlight fold", path)
            }
            learned.deferMerges(ambiguousPaths)
            serverNames = onServer
        }
        let folds = try await passLibrary.foldHighlightSets(moduleIDs, onServer: serverNames)
        if !folds.isEmpty { sets = try await library.highlightSets() }
        // A proposed name can be another phone's next publication. Without
        // a file record here a later set deletion has no claim on that path.
        for fold in folds {
            let id = LampExactID(fold.from)
            guard let moduleID = moduleIDs[id], !hasHighlightFile(moduleID, in: agreed) else { continue }
            moduleIDs[id] = nil
            learned.forgetUnpublishedName(id)
        }

        let collections = try await passLibrary.editableCollections(
            modules: states, installed: placed.candidates, manifest: manifest,
            knownHighlightModuleIDs: moduleIDs
        ) { moduleIDs[LampExactID($0)] }
        // Only installed archives have file dates that can date a pick.
        let installedArchives = Set(collections.keptInstalled.map(\.url))
        var candidates = collections.keptInstalled + collections.candidates
        result.skippedHighlightSets = collections.skipped
        result.gathered.refused = collections.refused
        result.gathered.withheld = ambiguousPaths
        result.gathered.heldWithoutAFile = collections.heldWithoutAFile

        // Sweep before gathering any writing files so nothing removed here is
        // also offered for upload. Only a draft without a row sits out sync.
        let personalLedger = try await library.personalDeletionLedger()
        let ids = try await library.heldWritingIDs()
        let held = Set(ids)
        let keeps = LampSyncWritingFiles.Keeps(held: ids, ledger: personalLedger, unreadable: unreadableLedger)
        let writingFiles = LampSyncWritingFiles(libraryRoot: library.rootURL, fileManager: fileManager)
        let reviewStore = writingFiles.reviews
        let documentStore = writingFiles.documents
        // Keep pictures available for a reinstall while the module's
        // tombstone stands, even after the archive has gone.
        let removedModules = Set(manifest.tombstones.compactMap { entry -> LampExactID? in
            guard entry.kind == .module(.devotionals),
                  let id = LampSyncFolderLayout.remoteModuleID(of: entry.path),
                  !LampExactID.same(id, LampSyncLibrarySide.remoteWritingModuleID) else { return nil }
            return LampExactID(id)
        })
        var manifestTimes: [String: Int64] = [:]
        for member in manifest.members {
            if !removedModules.isEmpty, member.kind == .devotionalMedia,
               let id = LampSyncFolderLayout.remoteModuleID(of: member.path), removedModules.contains(LampExactID(id)) {
                result.gathered.withheld.insert(member.path)
            } else {
                manifestTimes[member.path] = member.presentSince ?? 0
            }
        }
        let deletedAt = LampWritingReviewStore.deletedWritingTimes(in: personalLedger)
        // Only a record from this source needs settling under an existing tombstone.
        let tombstones = Set(manifest.tombstones.lazy.filter {
            $0.kind == .devotionalMedia || LampSyncNotePictures.verse(of: $0.path) != nil
        }.map(\.path))
        let recordedPictures = tombstones.filter { agreed.record($0, in: source) != nil }
        if syncsWorkspaceFiles {
            func check(_ isAsListed: Bool?) async throws -> LampSyncWorkspaceGate.Result {
                // No folder goes on a run that merged copies of the bundle: the
                // next one asks again, once what they said has settled.
                try await library.countWorkspaceDays(
                    source: source, account: workspaceAccount, inUse: inUse, asking: openWritings,
                    ledgerMerged: ledgerMerged, manifest: manifest, records: recordsReadable ? agreed : nil,
                    log: log, isAsListed: isAsListed, trash: combinedCopies ? nil : trash)
            }
            var gate = try await check(nil)
            // The check has let its lock go, and is made afresh.
            if gate.asksTheServer { gate = try await check(await LampSyncWorkspaceGate.isAsListed(store, in: manifest)) }
            // Both absence and a failed read close the proof. Only the pass
            // knows which happened, from the same reads that fed the gate.
            gate.gaps = gate.gaps.map { gap in
                switch gap {
                case .deletions where !unreadableLedger: .noDeletionsYet
                case .records where recordsAbsent: .noRecordsYet
                default: gap
                }
            }
            result.workspaceGate = gate
            gate.logTotals(log)
            checkedWorkspaces(gate)
        }
        // A writing or a note deleted here before this server had it leaves
        // its files on this device alone. Nothing is said of them there.
        // What that leaves for a later pass is withheld from this one.
        let setAside = try await library.deletionsSetAside()
        var left: Set<String> = []
        // Deleted for this device's files, whether or not here at this server.
        var deletedWritings = deletedAt
        if !setAside.isEmpty {
            // Joined to the ledger, where a later save can stand over one.
            var made = personalLedger
            made.merge(setAside)
            deletedWritings = LampWritingReviewStore.deletedWritingTimes(in: made)
            let unsent = LampSyncWritingFiles.unknown(
                deletedWritings, toAServerWith: manifestTimes.keys
            ).filter { deletedAt[$0.key] == nil }
            if !unsent.isEmpty {
                left = try await library.sweepWritingFiles(
                    writingFiles, deletedAt: unsent, held: held, inUse: inUse, asking: openWritings,
                    members: [:], sweepPictures: true, recordedPictures: [], log: log
                ).keptIDs
            }
            let named = Set(manifestTimes.keys.compactMap(LampSyncNotePictures.verse))
                .union(LampSyncNotePictures.deletedVerses(in: personalLedger).keys)
            let verses = LampSyncNotePictures.deletedVerses(in: made).filter { !named.contains($0.key) }
            if let openNotes, !verses.isEmpty {
                _ = try await library.sweepNotePictures(
                    deletedAt: verses, open: openNotes, members: [:], recordedPictures: []
                )
            }
        }
        // A move deferred for an editor that closed during gather must
        // still get its turn before the next sweep.
        // An unreadable ledger can hide a new owner of either picture folder.
        var combined = try await library.sweepWritingFiles(
            writingFiles, deletedAt: deletedAt, held: held, inUse: inUse, asking: openWritings,
            members: manifestTimes, sweepPictures: !unreadableLedger,
            recordedPictures: recordedPictures, log: log
        )
        combined.keep(left)

        let deletedNotes = openNotes == nil ? [:] : LampSyncNotePictures.deletedVerses(in: personalLedger)
        var sweptNotes = 0
        if let openNotes, !unreadableLedger {
            let pictures = try await library.sweepNotePictures(
                deletedAt: deletedNotes, open: openNotes, members: manifestTimes, recordedPictures: recordedPictures
            )
            combined.includePictures(pictures)
            sweptNotes = pictures.folders
        }
        let sweep = combined
        let writings = try await library.personalDevotionals()
        // The media the manifest already names. Disk discovery may only
        // answer for one of these: a file at a path nobody names would be
        // uploaded, and a writing deleted before its first sync leaves its
        // pictures on disk — publishing those would send the reader
        // something they deleted.
        let mediaMembers = Set(
            manifest.members.lazy
                .filter { $0.kind?.isMedia == true }
                .map(\.path)
        )
        let media = LampSyncLocalFiles.devotionalMedia(
            for: writings,
            remoteModuleID: LampSyncLibrarySide.remoteWritingModuleID,
            inLibraryAt: library.rootURL,
            members: mediaMembers,
            fileManager: fileManager
        )
        candidates += media.candidates

        // A note's pictures, for the notes that have any.
        let notesWithMedia = try await library.personalNotesWithMedia()
        let notePictures = LampSyncLocalFiles.noteMedia(
            for: notesWithMedia,
            remoteModuleID: LampSyncLibrarySide.remoteNotesModuleID,
            inLibraryAt: library.rootURL,
            members: mediaMembers,
            fileManager: fileManager
        )
        candidates += notePictures.candidates
        result.gaps += LampSyncLocalFiles.unresolved(
            notePictures.missing, candidates: notePictures.candidates, manifest: manifest
        )

        // A notes module's pictures, which are not inside its .lamp either.
        let notesModulePictures = LampSyncLocalFiles.noteModuleMedia(
            for: try await library.noteModuleMediaFilenames().filter {
                collections.editableByKey[LampBookMediaFiles.fileSystemKey($0.moduleID)] == nil
            },
            inLibraryAt: library.rootURL,
            fileManager: fileManager
        )
        candidates += notesModulePictures.candidates
        // Said rather than swallowed, as a writing's are: a picture a note
        // refers to and the library does not hold is published as a
        // reference to bytes that were never sent, and the other device has
        // no way to find out.
        result.gaps += LampSyncLocalFiles.unresolved(
            notesModulePictures.missing,
            candidates: notesModulePictures.candidates, manifest: manifest
        )

        for state in states {
            let module = state.module
            try Task.checkCancellation()
            let path = try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(module.kind), moduleID: module.id)
            result.editablePaths.append(path)
            do {
                let files = try await library.editableModuleMedia(id: module.id, members: mediaMembers)
                candidates += files.candidates
                result.gaps += LampSyncLocalFiles.unresolved(
                    files.missing, candidates: files.candidates, manifest: manifest
                )
            } catch {
                try Task.checkCancellation()
                result.gathered.refused[path] = error.localizedDescription
            }
        }

        // A book's pictures, for the books in the library and any the
        // manifest already names — the gate that keeps a picture belonging to
        // something else from going up as a book's.
        // Every module this device knows of another kind, not just those with a
        // file to publish: one whose file has gone is still read from its
        // database, and still keeps pictures under its ID.
        let modulesHere = try await library.installedModules()
        let installedByKind = Dictionary(grouping: modulesHere, by: \.kind).mapValues {
            Set($0.map { LampExactID($0.id) })
        }
        try result.gathered.selectModulePictures(in: manifest, installed: installedByKind)
        candidates += try await passLibrary.installedWritingPictures(
            claimedBy: mediaMembers, installed: modulesHere, collections: collections, fileManager: fileManager
        )

        let deletedWritingKeys = Set(deletedAt.keys.map(LampBookMediaFiles.fileSystemKey))
        if !tombstones.isEmpty {
            let named = try await passLibrary.otherNamedPictures(
                under: tombstones, installed: modulesHere, collections: collections, deletedWritingKeys: deletedWritingKeys
            )
            var seen = Set(candidates.map(\.path))
            candidates += named.filter { seen.insert($0.path).inserted }
        }
        let claimed = Set(candidates.lazy.filter {
            $0.kind == .devotionalMedia && mediaMembers.contains($0.path)
        }.map { LampBookMediaFiles.fileSystemKey(LampPath.components($0.path)[2]) })
        var unrecorded = sweep.unheldPictureKeys(in: claimed).subtracting(deletedWritingKeys)
        if !unrecorded.isEmpty, installedByKind[.devotional] != nil {
            unrecorded.subtract(await library.installedWritingFolders(matching: unrecorded))
        }
        log(.info, "Writing picture folders swept \(sweep.sweptPictureFolders), "
            + "unrecorded but still claimed \(unrecorded.count)", nil)

        if let openNotes {
            let claimed = Set(notePictures.candidates.compactMap {
                mediaMembers.contains($0.path) ? LampSyncNotePictures.verse(of: $0.path) : nil
            })
            var unrecorded = claimed.subtracting(deletedNotes.keys)
            if !unrecorded.isEmpty {
                unrecorded.subtract(try await library.heldNoteVerses())
                let panes = openNotes()
                unrecorded = unrecorded.filter { !panes.holds($0) }
            }
            log(.info, "Note picture folders swept \(sweptNotes), "
                + "unrecorded but still claimed \(unrecorded.count)", nil)
        }

        // Keep the manifest's names in the gather even for an arriving book.
        // A picture already here must count as held before the download plan.
        let books = Set(modules.filter { $0.module.kind == .book }.map(\.module.id))
        let otherModules = Set(modulesHere.filter { $0.kind != .book }.map(\.id))
        let remotePaths = manifest.members.map(\.path)
        let memberPaths = Set(remotePaths)
        let mediaRoot = library.rootURL
        let mediaFiles = self.fileManager
        let pictures = await Task.detached {
            LampSyncLocalFiles.bookMedia(
                books: books, otherModules: otherModules, remotePaths: remotePaths,
                inLibraryAt: mediaRoot, fileManager: mediaFiles
            )
        }.value
        candidates += pictures.candidates
        result.gaps += pictures.unplaceable

        for kind in LampBookMediaFiles.Kind.allCases where kind.usesPlainNames {
            try Task.checkCancellation()
            let installedIDs = modulesHere.filter { $0.kind == kind.moduleKind }.map(\.id)
            let withFiles = modules.filter { $0.module.kind == kind.moduleKind }.map(\.module.id)
            let (placement, found) = await Task.detached { [here] in
                let placement = LampPlainMediaPlacement(
                    libraryRoot: mediaRoot, kind: kind, modulesHere: installedIDs,
                    remotePaths: remotePaths, fileManager: mediaFiles, here: here
                )
                let found = LampSyncLocalFiles.plainMedia(
                    modules: withFiles, remotePaths: remotePaths, placement: placement, fileManager: mediaFiles
                )
                return (placement, found)
            }.value
            try Task.checkCancellation()
            passLibrary.placement.set(placement)

            // A new module may share a folder we planned to publish from.
            // Hold first copies of this kind until the next gather counts
            // its owner. Only the listing can bring a new module here.
            let firstCopies = found.candidates.filter {
                !memberPaths.contains($0.path) || agreed.record($0.path, in: source)?.effectiveRevision == nil
            }
            if !firstCopies.isEmpty {
                let installed = Set(installedIDs.map(LampExactID.init))
                let content = LampSyncContentKind(kind.moduleKind)
                var holdBack: String?
                do {
                    for entry in try await store.list(directory: content.folder + "/") ?? [] where !entry.isDirectory {
                        try Task.checkCancellation()
                        let path = "\(content.folder)/\(entry.name)"
                        guard LampSyncFolderLayout.kind(of: path) == .module(content),
                              let id = LampSyncFolderLayout.remoteModuleID(of: path),
                              !installed.contains(LampExactID(id)) else { continue }
                        holdBack = "\(id) arrives by the listing"
                        break
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    holdBack = "the server's list of \(kind.folder.lowercased()) could not be read"
                }
                try Task.checkCancellation()
                if let holdBack {
                    log(.notice, "Holding back \(firstCopies.count) \(kind.moduleKind.rawValue) pictures until the next pass", holdBack)
                    result.gathered.withheld.formUnion(firstCopies.map(\.path))
                }
            }
            candidates += found.candidates
            result.gaps += found.unplaceable
            for refusal in found.refused where !result.gathered.isWithheld(refusal.path) {
                result.gathered.refused[refusal.path] = refusal.reason
            }
        }

        var decks = !syncsDecks ? .init() : await Task.detached { [here] in
            LampSyncLocalFiles.decks(inLibraryAt: mediaRoot, fileManager: mediaFiles, here: here)
        }.value
        try Task.checkCancellation()
        let liveDecks = Dictionary(
            grouping: syncsDecks ? manifest.members.filter { $0.kind == .deck }.map(\.path) : [],
            by: LampBookMediaFiles.fileSystemKey
        )
        try await placeDecksAsTheServerDoes(
            &decks, in: library, live: liveDecks, manifest: manifest, store: store, source: source, deckRefusals: deckRefusals, into: &result
        )
        candidates += decks.candidates
        result.gaps += decks.unplaceable
        // Nothing is planned at a refused path, a removal included: the
        // path is some other deck's.
        for refusal in decks.refused {
            result.gathered.refused[refusal.path] = refusal.reason
        }
        // A damaged deck is left out of what is held here, so a copy on the
        // server comes down. The person hears whether one did.
        result.damagedDecks = decks.damaged

        candidates += LampSyncLocalFiles.writingReviews(inLibraryAt: library.rootURL, fileManager: fileManager)
        if sweep.hasDrafts {
            // Report an editor's unclaimed picture tombstone. For a waiting
            // move, deferring that deletion is intentional on every retry.
            result.gathered.withheld.formUnion(manifest.paths.filter {
                sweep.withholds($0) && (!recordedPictures.contains($0) || sweep.isMovingPicture($0))
            })
            var draftDecks = Set<String>()
            let writings = await Task.detached { [decks] in
                decks.candidates.filter { $0.kind == .deck }.map { file in
                    (path: file.path, read: Swift.Result { try Data(contentsOf: file.url) }.map {
                        LampPresentationDeckSync.stated(in: $0)?.writingID
                    })
                }
            }.value
            // A deck tombstone can accompany the writing deletion that
            // produced it, even if this device never swept the deck.
            for (path, read) in writings {
                switch read {
                case .success(let writing):
                    guard let writing, sweep.isDraft(writing) else { continue }
                case .failure:
                    // It may be a draft's, and the person has to be told.
                    result.gathered.refused[path] = "its file could not be read"
                }
                draftDecks.insert(path)
            }
            result.gathered.withheld.formUnion(draftDecks)
            result.gathered.isDraftPath = { [draftDecks] path in
                draftDecks.contains(path) || sweep.withholds(path)
            }
        }

        if syncsWorkspaceFiles {
            result.gathered.withheld.formUnion(await writingFiles.judgeSources(
                keeps: keeps, manifest: manifest, records: recordsReadable ? agreed : nil, source: source,
                withholds: sweep.withholds
            ))
        }

        // Off the main thread, which this controller otherwise holds. Hashing
        // every file is most of a pass's own work, a second and a half on a
        // full library, and a launch sync doing it here froze the splash half
        // faded over the reader until it was done.
        //
        // The first pass of a session reads every file. After that the bytes
        // — modules and media — are answered from what this session already
        // read, where the library's filesystem keeps an identity worth
        // trusting (`lamp-bible-core/Documentation/decisions/0007`).
        let gatheredSoFar = candidates
        let fileManager = self.fileManager
        let syncsWorkspaceFiles = self.syncsWorkspaceFiles
        // A removal queued during the workspace export may postdate
        // the copy it returns. Only the earlier queue can be cancelled.
        let inspected = try await library.settledRemovals(
            by: agreed, at: source, account: workspaceAccount, kept: sweep.withholds, fileManager: fileManager
        ).all
        await Self.beforeWorkspaceGather?()
        let (described, installedTimes, migrated) = try await Task.detached {
            let workspaces = try await LampSyncLocalFiles.workspaceFiles(
                inLibraryAt: library.rootURL, stagingIn: exports,
                includingWorkspaceFiles: syncsWorkspaceFiles, fileManager: fileManager
            )
            var times: [String: Int64] = [:]
            var arrivals: [(LampSyncLocalFile, LampFileIdentity)] = []
            var observed = 0
            let described = LampSyncLocalFiles.describe(gatheredSoFar + workspaces, digests: digests) { file, identity in
                guard case .module = file.kind, installedArchives.contains(file.url) else { return }
                times[file.path] = passLibrary.noteInstalledArchive(
                    file, identity: identity,
                    records: recordsReadable ? agreed : nil, source: source, removedHere: inspected[file.path] != nil
                )
                guard recordsReadable else { return }
                observed += 1
                if agreed.migratedInstalledModuleDates != true, times[file.path] == nil,
                   LampFileModification.date(of: identity).timeIntervalSince1970 != 0,
                   agreed.recordForDatingInstalledModule(file.path, in: source, digest: file.digest)?.uploadedDigest == file.digest {
                    arrivals.append((file, identity))
                }
            }
            // Use the gather's digest, then recheck under the install lock.
            // Retry incomplete migrations without blocking the pass.
            var complete = observed == installedArchives.count
            for (file, identity) in arrivals {
                guard let stamped = try? await library.clearInstalledArrivalDate(
                    at: file.url, ifUnchangedSince: identity
                ) else {
                    complete = false
                    continue
                }
                passLibrary.noteInstalledArchive(file, identity: stamped)
            }
            return (described, times, complete)
        }.value
        // The detached gather does not hear a cancellation; the pass does.
        try Task.checkCancellation()
        result.migratedInstalledDates = migrated
        result.gathered.local = described.files
        // Before anything asks what this server's deletions take.
        let here = LampSyncRemovedModules.Here(
            source, account: workspaceAccount, accounts: try await library.syncServersMet().accounts(at: source))
        let (apart, contested) = agreed.apart(described.files, deletedBy: manifest, at: here)
        result.gathered.apart = apart
        result.gathered.replacedWhole = Set(described.files.lazy.filter { file in
            switch LampSyncLocalDeletion.target(of: file.path) {
            case .skillFile, .contextFile: true
            default: installedArchives.contains(file.url)
            }
        }.map(\.path))
        for path in contested {
            result.gathered.refused[path] = "two things here go by this name, so its deletion elsewhere takes neither"
        }
        if sweep.hasDrafts {
            result.gathered.withheld.formUnion(described.files.lazy.map(\.path).filter(sweep.withholds))
        }
        var workspaces = LampSyncWritingFiles.Workspaces(
            deleted: syncsWorkspaceFiles ? Array(deletedWritings.keys) : [], sweep: sweep,
            known: sweep.inUse == nil ? knownOpenWritings() : [], manifest: manifest,
            here: Set(described.files.lazy.map(\.path)).union(described.unreadable.lazy.map(\.path))
        )
        let leftAlone = workspaces.frozen.union(workspaces.undecided)
        if !leftAlone.isEmpty {
            workspaces.askedBack = await LampWorkspaceSources.sourcesAskedBack(
                in: leftAlone, under: documentStore.rootURL
            )
        }
        // Withheld once the queue is read: a source the person removed from
        // one of them still goes.
        var frozen = workspaces.frozenPaths()
        // A revision this device compacted away leaves no file at its path, and
        // a member with no local copy is downloaded — then written back by
        // the merge and deleted again by the compaction that follows it, on
        // every pass, for ever. The history is held; it is in the revision
        // that replaced it. (`lamp-bible-core/Documentation/decisions/0016`.)
        //
        // After the locals, not beside the other claim above, because this
        // one asks what the gather actually produced for every workspace,
        // which is not known until the workspaces have been described.
        //
        // Except the ids an untagged merge here still needs a file for: a
        // demotion wants every id the merge replaced, so claiming one would
        // leave a turn's changes under no turn's name for good.
        // The sources this device has **offloaded**: still on the server,
        // dropped here to free space. The pass takes no part in them —
        // nothing fetched, nothing deleted, nothing recorded — so they come
        // down again when something asks.
        //
        // Read from each workspace's ledger, not from what is missing. The
        // first version of this withheld every absent source, which cannot
        // tell a file this device offloaded from one it has never seen: a new
        // Mac withheld the whole library's sources and had no way to fetch
        // one. Absence is not a fact about intent, and this is the fourth
        // place tonight that has had to be said
        // (`lamp-bible-core/Documentation/decisions/0016`, `0017`, `0018`).
        var sourceTimes: [String: Int64]
        var removedByHand: Set<String> = []
        if syncsWorkspaceFiles {
            let root = documentStore.rootURL
            // Whether a folder is frozen isn't known without the deletions.
            var deletedSources = keeps.unreadable ? [:] : workspaces.deletedSources(withheld: sweep.withholds)
            // The folder's list takes only what this server shared. A source
            // attached from here on is none of that. Nor is one here that is
            // apart, or one of two: the list finds a file however its accents
            // are encoded, as these sets do, and the records are exact.
            deletedSources = deletedSources.filter {
                agreed.hasShared($0.key, at: here) && !apart.contains($0.key) && !contested.contains($0.key)
            }
            learned.serverSources = .init(
                deletedAt: deletedSources, writtenAt: workspaces.writtenSources(), queued: inspected)
            let offloaded = await LampWorkspaceSources.offloadedSources(under: root, fileManager: fileManager)
            if !offloaded.isEmpty {
                let members = Set(manifest.members.lazy.map(\.path))
                result.gathered.withheld.formUnion(offloaded.intersection(members))
            }
            result.gathered.heldWithoutAFile.formUnion(
                await LampWorkspaceSources.revisionMembersHeldWithoutAFile(
                    members: manifest.members.map(\.path),
                    heldAsFiles: Set(described.files.map(\.path)),
                    under: root
                )
            )
            let inventory = await LampWorkspaceSources.sourceInventory(under: root, fileManager: fileManager)
            sourceTimes = inventory.times
            // One with no date is taken for a new one, and would go up again
            // over the removal.
            let removed = await writingFiles.sourcesRemovedByHand(
                deletedSources, here: Set(described.files.lazy.map(\.path)))
            removedByHand = removed.all
            for path in removed.undated { sourceTimes[path] = nil }
            result.gathered.sourceAttachments = inventory.attachments
        } else {
            sourceTimes = [:]
            result.gathered.sourceAttachments = [:]
        }
        // Said to the pass rather than only to the person: a path left out of
        // the locals reads as one this device does not hold, so the plan used to
        // fetch the server's copy and install it over the file it could not
        // read (`lamp-bible-core/Documentation/decisions/0013`).
        //
        // And *only* to the pass, which reports a line per refused path —
        // adding them to `gaps` as well put each unreadable file in the
        // status line twice, and two of them crowded out whatever else had
        // gone wrong in the pass.
        for gap in described.unreadable
            where !sweep.withholds(gap.path) && !frozen.left.contains(gap.path) && !result.gathered.isWithheld(gap.path) {
            result.gathered.refused[gap.path] = gap.reason
        }
        result.gaps += LampSyncLocalFiles.unresolved(
            media.missing, candidates: media.candidates, manifest: manifest
        )

        if sweep.hasDrafts { result.gaps.removeAll { sweep.withholds($0.path) } }

        // What this device has deleted, so the manifest can carry it. Without
        // this nothing deleted here is ever tombstoned: the file stays a
        // member, this device stops producing it, and the next pass downloads it
        // back — a deck deleted here would be removed by its own ledger and
        // fetched again on every pass, for ever.
        var deckDates: [(path: String, modifiedAt: Date)] = []
        if let decksThere {
            let own = try LampPresentationDeckSync.deletions(in: library.rootURL, fileManager: fileManager)
            var deckLedger = own
            deckLedger.merge(deckDeletionsThere)
            var removals = deckLedger.deletedAt
            var gatheredDecks: [LampExactID: LampDatabaseFileRevision] = [:]
            // Whatever was read above, a deck saved from here on is newer.
            defer { learned.note(gatheredDecks: gatheredDecks) }
            for file in decks.candidates {
                guard var date = LampFileModification.date(of: file.url) else { continue }
                if let id = decks.ids[file.path] {
                    // An editor can put its writing back between applying
                    // the ledger and gathering the files.
                    if !keeps.isEmpty, deckLedger.deletes(id, modifiedAt: date),
                       let data = try? Data(contentsOf: file.url),
                       let deck = try? LampPresentationDeckStore.decode(data) {
                        if let owner = deck.writingID, keeps.withholds(owner) {
                            result.gathered.withheld.insert(file.path)
                            continue
                        }
                        date = LampPresentationDeckSync.keptModificationDate(
                            of: .init(url: file.url, modified: date), writingID: deck.writingID,
                            keeps: keeps, written: manifest.entry(at: file.path)?.presentSince,
                            deletedAt: removals[id], fileManager: fileManager, log: log
                        )
                    }
                    // A local deletion takes precedence over any save in the
                    // file plan. Only ask for one the ledger still upholds.
                    if !deckLedger.deletes(id, modifiedAt: date) { removals[id] = nil }
                }
                deckDates.append((file.path, date))
                // Where both copies changed, or no agreement says which did,
                // the later save wins.
                if let entry = manifest.entry(at: file.path), let revision = entry.revision,
                   LampSyncSavedAt.prefersLocalInstall(savedAt: LampSyncSavedAt.milliseconds(date), over: entry) {
                    result.gathered.preferredOver[LampExactID(file.path)] = revision
                }
                gatheredDecks[LampExactID(file.path)] = try? LampDatabaseFileRevision(url: file.url)
            }
            result.gathered.givesWay = { [ids = decks.ids] path, fetched in
                guard LampSyncFolderLayout.kind(of: path) == .deck else { return true }
                let stated = LampPresentationDeckSync.statedID(in: try Data(contentsOf: fetched))
                guard ids[path].map({ LampExactID.same($0, stated) }) == true else { return false }
                let settled = try passLibrary.settle(path, theirs: fetched, savedLaterHere: true)
                if let kept = settled.keptAs { learned.note(keptDeck: kept, as: settled.outcome, at: path) }
                return settled.outcome == .sendsOurs
            }
            // This library's deletions go to the server only where the deck
            // passed between the two. Those on the server's own record are
            // carried out there whoever finds them, and so are those of decks
            // that just went with a writing it deleted.
            var notTheirs = LampPresentationDeckDeletionLedger()
            for (deckID, deletedAt) in own.deletedAt where removals[deckID] != nil {
                let standing = sweptDecks[deckID] == nil ? decksThere.standing(ofDeck: deckID) : .agreed
                let sending = try await LampSyncDecksAtServer.sending(standing) { () -> LampSyncDecksAtServer.Copy in
                    guard case .sent(let path, let digests) = standing else { return .anothers }
                    do {
                        guard let copy = try await store.read(path: path) else {
                            result.neverArrived.append(path)
                            return .anothers
                        }
                        return digests.contains(LampSyncContentRevision.digest(for: copy.data)) ? .sentFromHere : .anothers
                    } catch {
                        try Task.checkCancellation()
                        result.gathered.withheld.insert(path)
                        result.unansweredDecks.append(path)
                        return .unknown
                    }
                }
                if sending == .goes {
                    result.deckDeletions.record(deckID, at: deletedAt)
                } else {
                    removals[deckID] = deckDeletionsThere.names(deckID) ? deckDeletionsThere.deletedAt[deckID] : nil
                    notTheirs.record(deckID, at: deletedAt)
                }
            }
            learned.note(deckDeletionsNotTheirs: notTheirs)
            for (deckID, deletedAt) in removals {
                // Any other ID's deck was published under a name that several
                // IDs are given, so the path could be any of theirs. So could
                // this one, where the file under it now states another ID.
                guard LampPresentationDeckStore.isItsOwnFilename(deckID),
                      let ownPath = try? LampSyncFolderLayout.deckPath(deckID: deckID) else { continue }
                // A damaged file here can be the deck's own, saved since the
                // deletion. The server's copy may be all that is left of it.
                let key = LampBookMediaFiles.fileSystemKey(ownPath)
                let decksFolder = LampPresentationDeckStore(rootURL: library.rootURL).decksDirectoryURL
                if result.damagedDecks.contains(where: { file in
                    LampBookMediaFiles.fileSystemKey(file.path) == key && LampFileModification.date(
                        of: decksFolder.appendingPathComponent(LampPath.splitLast(file.path).name)
                    ).map { $0 > deletedAt } ?? true
                }) { continue }
                // A deck saved over a file whose name differed only in case
                // was published under that name.
                let otherCase = (liveDecks[key] ?? []).filter { !LampExactID.same($0, ownPath) }
                for path in (otherCase.isEmpty || manifest.entry(at: ownPath) != nil ? [ownPath] : []) + otherCase
                where !result.gathered.isWithheld(path) && result.gathered.refused[path] == nil {
                    // The copy agreed on with the server, lost here since, and
                    // known to be another deck's. It is planned as any file is.
                    // Asked of the member's own path, whose accents can be
                    // written another way than the deleted deck's. Until this
                    // account's first pass ends, the records can be another's.
                    if decks.ids[path] == nil, let member = manifest.entry(at: path), member.isMember,
                       let stated = agreed.deckStated(at: member.path, revision: member.revision, in: source),
                       agreed.speak(for: member.path, at: here), !LampExactID.same(stated, deckID) { continue }
                    if let here = decks.ids[path] {
                        guard LampExactID.same(here, deckID) else { continue }
                    } else if let member = manifest.entry(at: path), member.isMember,
                              !LampExactID.same(path, ownPath) || !LampSyncConditionalWrite.namesSameRevision(
                                  agreed.record(path, in: source)?.effectiveRevision, member.revision
                              ) {
                        // Not the copy this device last had, so it can be
                        // another deck's. Nothing here holds this path, so
                        // one that is would come down on this pass anyway.
                        do {
                            var stated = deckRefusals.remembered(path, at: member.revision, in: source)
                            if !stated.seen, let file = try await store.read(path: path) {
                                stated.id = LampPresentationDeckSync.statedID(in: file.data)
                            }
                            guard stated.id.map({ LampExactID.same($0, deckID) }) ?? LampExactID.same(path, ownPath)
                            else { continue }
                        } catch {
                            try Task.checkCancellation()
                            // The deletion waits, rather than let the deck
                            // come back for want of an answer.
                            result.gathered.withheld.insert(path)
                            result.unansweredDecks.append(path)
                            continue
                        }
                    }
                    // The deck ledger is capped at the clock for local edits.
                    // A swept path must also beat a late manifest write.
                    let date = LampSyncSavedAt.milliseconds(deletedAt)
                    result.gathered.deletedLocally[path] = sweptDecks[deckID].map {
                        LampWritingDocumentStore.deletionTime(of: path, members: manifestTimes, now: max($0, date))
                    } ?? date
                }
            }
        }
        // The documents left after the sweep tell us which names were
        // made again and where to read their save dates.
        let heldDocuments = (try? documentStore.held()) ?? [:]
        // A tool's output under a writing's sources — `node_modules` and the
        // like — is no longer gathered, and a copy already on the server is
        // removed from it, queued as a reader's removal would be: left there
        // with nothing here, it would be planned as a download on every pass
        // (`decisions/0023`). Once; the file is written only when something
        // is added.
        let toolOutput = syncsWorkspaceFiles
            ? try await LampSyncRemovedModules.queueToolOutput(
                amongMembers: manifest.members.compactMap {
                    sweep.withholds($0.path) || frozen.left.contains($0.path)
                        ? nil : (path: $0.path, presentSince: $0.presentSince)
                },
                from: source, account: workspaceAccount, inLibraryAt: library.rootURL, fileManager: fileManager
            )
            : []
        if !toolOutput.isEmpty {
            log(.info, "Queued \(toolOutput.count) tool-output file(s) for removal from the server", nil)
        }
        // Removed modules and individual documents share a queue because
        // neither deletion leaves a trace in the personal ledger. Only those
        // this server is to hear of are its business.
        var (waiting, removals) = try await library.settledRemovals(
            by: agreed, at: source, account: workspaceAccount, kept: sweep.withholds, fileManager: fileManager
        )
        // A move queues its sources before copying. Until it finishes, keep
        // that evidence on disk and never count the original as made again.
        if sweep.hasDrafts {
            waiting = waiting.filter { !sweep.withholds($0.key) }
            removals = removals.filter { !sweep.withholds($0.key) }
        }
        // A queued removal distinguishes a new document or a fresh pick
        // from the agreed copy even with identical bytes. Keep that evidence
        // on disk until the pass succeeds. An archive restored at the epoch
        // has no date, and a later removal still has to go out. A fresh pick
        // has a date wherever it is found, so it cancels for every server. A
        // document held here could be this server's own.
        for (path, time) in inspected {
            guard let removed = waiting[path], removed <= time else { continue }
            if heldDocuments[path] != nil {
                guard removals[path] != nil else { continue }
                result.gathered.madeAgain.insert(path)
            } else if installedTimes[path] == nil {
                continue
            }
            removals[path] = nil
            result.repicked[path] = time
        }
        // A client can also queue the file of a highlight set it deletes. A set
        // made since holds that path: the removal was of the one before it,
        // and carried out now would keep the new one back a pass.
        for set in sets {
            guard let made = personalLedger.entry(.highlightSet, set.id)?.presentSince,
                  let id = moduleIDs[LampExactID(set.id)],
                  let path = try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: id),
                  let removed = removals[path], removed <= made else { continue }
            removals[path] = nil
            result.repicked[path] = made
        }
        // A module removed during the gather can leave its export behind, and
        // published now it would come back. Where this server hears of the
        // removal, the plan sees to it. Elsewhere it is dropped here, unless
        // a module holds the path again: fetched from this server, say.
        let unheard = Set(inspected.keys).union(waiting.keys).filter { path in
            let kind = LampSyncFolderLayout.kind(of: path)
            return (kind == .module(.notes) || kind == .module(.devotionals))
                && removals[path] == nil && result.repicked[path] == nil
        }
        if !unheard.isEmpty {
            func module(of file: LampSyncLocalFile) -> String? {
                let kind: LampSyncContentKind
                switch LampSyncFolderLayout.kind(of: file.path) {
                case .module(.notes), .module(.devotionals): return file.path
                case .noteMedia: kind = .notes
                case .devotionalMedia: kind = .devotionals
                default: return nil
                }
                return LampSyncFolderLayout.remoteModuleID(of: file.path).flatMap {
                    try? LampSyncFolderLayout.modulePath(kind: kind, moduleID: $0)
                }
            }
            if result.gathered.local.contains(where: { module(of: $0).map(unheard.contains) == true }) {
                let held = try await library.editableModules().map { ($0.kind, $0.id) }
                    + library.installedModules().map { ($0.kind, $0.id) }
                let paths = Set(held.compactMap { kind, id in
                    try? LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(kind), moduleID: id)
                })
                result.gathered.local.removeAll {
                    module(of: $0).map { unheard.contains($0) && !paths.contains($0) } == true
                }
            }
        }
        result.gathered.withheld.formUnion(try passLibrary.withheldPictures(
            memberPaths: memberPaths, queuedRemovals: removals, mediaMembers: mediaMembers, installed: modulesHere
        ))
        // Sources too, now that one can be deleted. A reader who removes a
        // source and attaches another at the same name before the next pass
        // would otherwise have the queued deletion win: the path tombstoned,
        // the server's copy reaped, and a later pass deleting the
        // replacement here. A file that is present again is not deleted.
        let heldSources = Set(
            described.files.lazy.map(\.path).filter(LampWorkspaceSources.namesAsource)
        )
        // And a skill's files: one removed and made again under its name
        // before the next pass is the new skill, not the old one's deletion.
        let heldSkillFiles = Set(described.files.lazy.map(\.path).filter {
            LampWritingWorkspaceLayout.skillFile(ofPath: $0) != nil
        })
        // And a chat or a version made since in a folder that was cleared.
        let heldRecords = Set(described.files.lazy.map(\.path).filter {
            if case .workspaceRecord = LampSyncLocalDeletion.target(of: $0) { return true }
            return false
        })
        // A quit can leave a removal queued before a move that a new
        // holder cancels. Prose marks have no document to cancel it below.
        let restored = removals.keys.filter { path in
            if let review = LampSyncFolderLayout.reviewTarget(ofPath: path), review.documentKey == nil {
                return fileManager.fileExists(atPath: library.rootURL.appendingPathComponent(path).path)
            }
            return heldSources.contains(path) || heldSkillFiles.contains(path) || heldRecords.contains(path)
        }
        if !restored.isEmpty {
            try LampSyncRemovedModules.forget(
                restored, carried: inspected, inLibraryAt: library.rootURL, fileManager: fileManager
            )
        }
        // A document deleted on its own, rather than with its writing.
        // Its marks go with it: a record left behind is fetched from the
        // server for ever, and a later document of the same name would
        // wear another file's marks.
        var reviewRemovals: [String: Int64?] = [:]
        // This pass read the queue before forgetting the restored files.
        let restoredNow = Set(restored)
        // The engine advances a document's deletion past the server write
        // of the copy last held here so a slow clock or an upload in flight
        // cannot bring it back (`queuedDeletionTime`).
        for (path, removedAt) in removals where heldDocuments[path] == nil && !restoredNow.contains(path) {
            result.gathered.deletedLocally[path] = removedAt
        }
        // Until this server has heard of a source's removal, Lamp won't let
        // the person sync with any other, and a deleted writing's folder can
        // be here for a month or more.
        let removedHere = workspaces.removedHere(result.gathered.deletedLocally.keys, amongLeft: frozen.left)
        frozen.left.subtract(removedHere)
        result.gathered.withheld.formUnion(frozen.left)
        result.gathered.reapedOnly = frozen.reaped.union(removedHere)
        // What becomes of each document's review record, decided by
        // core (`LampWritingDocumentReview.fate`) and by nothing here.
        // The Mac answered this three times and was wrong three times,
        // each costing a live document every mark on it: a tombstone
        // dated now beat another device's later save; dated from the
        // document's own deletion it still beat a record older than
        // both; and sweeping a record whose document was merely absent
        // swept the records of documents whose own upload had failed.
        // The rule is modelled (`Verification/SyncMerge.lean`:
        // `reviewFate`) and the phone calls the same one.
        // Every record here, and every record a deletion is already
        // queued for. A record removed by an earlier gather is not in
        // the folder any more, so looking only at the files there could
        // never take its deletion back — and a document that came back
        // after a failed pass would lose its marks on the server.
        var toWeigh = ((try? reviewStore.reviewed()) ?? []).map {
            (writingID: $0.writingID, documentKey: $0.documentKey, marksHeld: true)
        }
        let queued = Set(removals.keys).union(result.gathered.deletedLocally.keys)
        for path in queued {
            guard let target = LampSyncFolderLayout.reviewTarget(ofPath: path),
                  target.documentKey != nil,
                  !toWeigh.contains(where: {
                      $0.writingID == target.writingID && $0.documentKey == target.documentKey
                  })
            else { continue }
            toWeigh.append((target.writingID, target.documentKey, false))
        }
        for kept in toWeigh where !sweep.isDraft(kept.writingID) {
            // The document tombstone could belong to a writing deletion
            // we could not read. Leave its marks for a readable pass.
            if keeps.withholds(kept.writingID) { continue }
            guard let key = kept.documentKey,
                  let reviewPath = try? LampSyncFolderLayout.writingReviewPath(
                      writingID: kept.writingID, documentKey: key
                  ),
                  let name = LampWritingDocumentReview.place(
                      of: reviewPath,
                      record: (try? reviewStore.review(
                          writingID: kept.writingID, documentKey: key
                      )) ?? nil
                  )?.document,
                  let documentPath = try? LampWritingWorkspaceLayout.documentPath(
                      folder: LampWritingWorkspaceLayout.directoryName(for: kept.writingID),
                      name: name
                  )
            else { continue }
            let entry = manifest.entry(at: documentPath)
            let record = agreed.record(documentPath, in: source)
            // A survivor may still restore the document. Dating its marks by
            // this clock could put their deletion beyond the survivor's bound.
            let orphanDate: Int64
            if let entry, !entry.isMember, let deleted = entry.deletedAt,
               let deletion = keeps.deletion(of: kept.writingID),
               deleted <= LampWritingDocumentStore.deletionStamp(written: entry.presentSince, deletion: deletion) {
                orphanDate = deleted
            } else {
                orphanDate = Int64(Date().timeIntervalSince1970 * 1_000)
            }
            switch LampWritingDocumentReview.fate(
                held: heldDocuments[documentPath] != nil,
                madeAgain: result.gathered.madeAgain.contains(documentPath), marksHeld: kept.marksHeld,
                agreedDocumentRevisions: [record?.installedRevision, record?.pendingRevision].compactMap { $0 },
                // The revision the deletion was of, which the manifest
                // keeps: without it a deletion is weighed by time alone
                // and the one distinction that settles it is lost.
                deletedHere: removals[documentPath].map {
                    (at: $0, revision: entry?.deletedRevision)
                },
                document: entry.map { (revision: $0.revision, isMember: $0.isMember) },
                // The document's time, not the record's. A record may
                // not have been touched for months while the document
                // was saved yesterday, and it is the document's save
                // that overtakes a deletion of the document.
                documentWritten: entry?.presentSince,
                asked: result.gathered.deletedLocally[reviewPath],
                now: orphanDate
            ) {
            case .deleted(let at):
                if kept.marksHeld {
                    try? reviewStore.remove(writingID: kept.writingID, documentKey: key)
                }
                let dated = LampWritingDocumentStore.deletionStamp(
                    written: manifest.entry(at: reviewPath)?.presentSince, deletion: at
                )
                result.gathered.deletedLocally[reviewPath] = dated
                // Written down beside the documents' own removals, so a
                // pass that fails does not lose the only thing that
                // would sweep again.
                reviewRemovals[reviewPath] = dated
            case .cancelled:
                result.gathered.deletedLocally.removeValue(forKey: reviewPath)
                // `updateValue`, not the subscript: assigning nil
                // through the subscript of a dictionary of optionals
                // takes the entry out instead of storing a nil, so the
                // cancellations below found nothing to forget.
                reviewRemovals.updateValue(nil, forKey: reviewPath)
            case .none:
                break
            }
        }
        if !reviewRemovals.isEmpty {
            try? LampSyncRemovedModules.updateNamingNone(inLibraryAt: library.rootURL, fileManager: fileManager) { records in
                for (path, removedAt) in reviewRemovals {
                    guard let removedAt else { continue }
                    records.record(path, at: removedAt, for: source, account: workspaceAccount)
                }
            }
            let cancelled = reviewRemovals.filter { $0.value == nil }.map(\.key)
            if !cancelled.isEmpty {
                _ = try? LampSyncRemovedModules.forget(
                    cancelled, inLibraryAt: library.rootURL, fileManager: fileManager
                )
            }
        }
        // A highlight set's deletion is recorded per item; the file that
        // carried it is the module this source published it under.
        let personal = personalLedger
        let uniqueNames = LampSyncHighlightModules.unambiguousModuleIDs(moduleIDs)
        result.gathered.sweptPictures = { [paths = sweep.clearedPictures, fileManager] in
            try LampSyncDevotionalMedia.stillAbsent(paths, in: library.rootURL, fileManager: fileManager)
        }
        result.swept = Set(sweep.deletions.keys).union(sweep.clearedPictures)
        result.alsoQueued = result.gathered.deletedLocally.filter { result.swept.contains($0.key) }
        result.gathered.deletedLocally.merge(sweep.deletions, uniquingKeysWith: max)
        let setDeletions = LampSyncHighlightModules.queuedDeletions(
            in: personal, moduleIDs: uniqueNames,
            // A phone can save again after retirement cleared its fold row.
            // An old deletion must not block that member's changed revision.
            held: Set(result.gathered.local.map(\.path)).union(collections.heldWithoutAFile),
            lastModified: Dictionary(
                sets.map { ($0.id, Int($0.lastModified.timeIntervalSince1970)) }
            ) { a, _ in a }
        ).filter { path, deletedAt in
            // Written since, most likely by a new set given the old one's
            // name, whose ID nothing here knows yet. The deletion has nothing
            // left to do there, and planned, it would keep that file from
            // ever coming down: a member with no export counts as held.
            guard let entry = manifest.entry(at: path), entry.isMember else { return true }
            return (entry.presentSince ?? .min) <= deletedAt
        }
        // The client queues the set's file a moment after the ledger dates the
        // deletion. At the ledger's time the queued removal is never settled.
        result.gathered.deletedLocally.merge(setDeletions, uniquingKeysWith: max)

        // When this device last saved each thing it publishes, so that content
        // edited here after another device deleted it survives rather than
        // being deleted. The ledger records a presence for every item as it
        // is written, so the latest of those is the collection's last change.
        // Sources carry when they were attached here, so a replacement put
        // at a path another Mac deleted supersedes that deletion rather than
        // being taken for the copy it deleted.
        result.gathered.savedAt = LampSyncSavedAt.paths(
            notesLastSaved: LampSyncSavedAt.lastSaved(.note, in: personal),
            writingsLastSaved: writings.compactMap(\.lastModified).max(),
            highlightSets: sets.compactMap { set in
                guard let id = moduleIDs[LampExactID(set.id)],
                      let path = try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: id)
                else { return nil }
                // A twin's edit must not date the tombstoned spelling.
                if let entry = manifest.entry(at: path), !entry.isMember, !LampExactID.same(entry.path, path) { return nil }
                return (set.id, set.lastModified)
            },
            highlightModuleIDs: uniqueNames,
            highlightSetsPresentSince: { personal.entry(.highlightSet, $0)?.presentSince },
            decks: deckDates
        )
        result.gathered.savedAt.merge(collections.savedAt) { _, module in module }
        for (path, saved) in installedTimes {
            guard let entry = manifest.entry(at: path), let revision = entry.revision,
                  LampSyncSavedAt.prefersLocalInstall(savedAt: saved, over: entry) else { continue }
            result.gathered.preferredOver[LampExactID(path)] = revision
        }
        result.gathered.savedAt.merge(installedTimes) { existing, _ in existing }
        result.gathered.savedAt.merge(sourceTimes) { _, source in source }
        // A skill file changed here since it was last agreed with the server
        // is saved "now", raised past any deletion of it, so an edit another
        // device's removal never saw outlives the removal. The agreed copy
        // has no save time and goes with a removal: its modification time
        // cannot say, since a download dates a file when it arrives and
        // would outrank a removal made before it. The same
        // test the deletion applies to the live file
        // (`LampWritingDocumentMerge.keepsOnDeletion`), so the plan and the
        // act agree.
        // Judged by the digest of the copy this pass sends, not the live
        // file: an edit made after staging is the next pass's to publish.
        if syncsWorkspaceFiles {
            let now = Int64(Date().timeIntervalSince1970 * 1_000)
            for file in described.files {
                guard LampWritingWorkspaceLayout.skillFile(ofPath: file.path) != nil,
                      let saved = LampWorkspaceSkillStore.skillFileSavedAt(
                          file.path, digest: file.digest, agreed: agreed, source: source,
                          deletedAt: manifest.entry(at: file.path)?.deletedAt, now: now
                      )
                else { continue }
                result.gathered.savedAt[file.path] = saved
            }
        }

        let dates = writingFiles.savedAt(
            for: result.gathered, heldDocuments: heldDocuments, agreed: recordsReadable ? agreed : nil, source: source
        )
        result.gathered.savedAt.merge(dates, uniquingKeysWith: max)
        keeps.raise(in: &result.gathered, manifest: manifest)
        if syncsWorkspaceFiles {
            result.gathered.savedAt.merge(workspaces.recordsSentAgain(), uniquingKeysWith: max)
            let left = frozen.left.union(workspaces.sourcesWithoutARow(
                savedAt: result.gathered.savedAt, removedByHand: removedByHand))
            if !left.isEmpty {
                result.gathered.withheld.formUnion(left)
                result.gathered.isDraftPath = { [isDraftPath = result.gathered.isDraftPath] path in
                    left.contains(path) || isDraftPath?(path) == true
                }
            }
            result.gathered.withheld.formUnion(await writingFiles.sourcesStayingAway(
                manifest: manifest, records: recordsReadable ? agreed : nil, source: source,
                here: Set(described.files.lazy.map(\.path)).union(described.unreadable.lazy.map(\.path)),
                queued: result.gathered.deletedLocally))
        }

        // The paths no folder listing reaches: the manifest names them, and
        // their folders are listed for them — one request a folder rather
        // than one a file. See `unlistedMembers`.
        // Withheld paths are not asked about either. A folder provider's
        // listing carries no revision, so the fallback asks the file itself —
        // which on iCloud materialises an evicted copy and hashes it. A pass
        // that will not install a source has no business pulling its bytes
        // into the sync folder to find out its revision.
        let withheld = result.gathered.withheld
        let unlisted = await LampSyncLocalFiles.unlistedMembers(
            manifest.members
                .filter { member in
                    guard let kind = member.kind, !kind.isListed, !withheld.contains(member.path) else { return false }
                    return syncs(kind)
                }
                // Skip module pictures. The plan decides one by
                // whether this device holds it, never by its revision
                // (`LampSyncFilePlan.change` for media), and on a folder
                // provider asking would read, and on iCloud download, every
                // picture the manifest names on every pass.
                .filter { $0.kind != .bookMedia && $0.kind != .commentaryMedia && $0.kind != .dictionaryMedia }
                .map(\.path),
            from: store
        )
        // Which server this pass looked at, and what its manifest counts —
        // for what runs after it. Labelled with the source this gather's
        // store was built with, not whatever the settings say by the time
        // anyone reads it; the client adds who it was reached as. Not proof
        // of any file:
        // an offload reads the server's copy back (`decisions/0022`).
        result.observation = Observation(
            source: source,
            members: Set(manifest.members.map(\.path)),
            listed: Set(unlisted.keys),
            deleted: Set(manifest.tombstones.map(\.path))
        )
        if let observation = result.observation { observe(observation) }
        result.gathered.extraListing.merge(unlisted) { _, listed in listed }
        // What a pass costs, in the terms that drive it: what this device
        // offers, what the server counts, and what had to be listed for it.
        // One line a pass, to compare before and after a change like
        // `decisions/0023`'s.
        log(.notice, "Gathered \(result.gathered.local.count) local, \(manifest.members.count) members, \(unlisted.count) listed by folder", nil)
        return result
    }

    /// Writes the pass's records away from the main thread, as they are
    /// read, with the client's quitting held until they are written, however
    /// long that takes (`holding`; the Mac's is `LampPendingWrites`'s lasting
    /// write): written on the main thread, a quit could not land in the
    /// middle, and a record of an upload lost to one reads, next pass, as
    /// someone else's copy.
    private static func saveRecords(
        _ records: LampSyncFileRecords, inLibraryAt root: URL, fileManager: FileManager, holding hold: Hold
    ) async throws {
        hold.begin()
        defer { hold.end() }
        try await Task.detached {
            try records.save(toLibraryAt: root, fileManager: fileManager)
        }.value
    }

    /// The records with which deck each deck's agreed copy states, where that
    /// wasn't noted: one exchanged since the `start`, or agreed on before this
    /// was kept and still `held`, by its digest. The file here says so only
    /// while it is that copy, so its ID and digest are of the same read.
    private static func notingStatedDecks(
        _ records: LampSyncFileRecords, since start: LampSyncFileRecords, in source: String,
        held: [String: String], inLibraryAt root: URL
    ) async -> LampSyncFileRecords {
        await Task.detached {
            var noted = records
            let folder = LampPresentationDeckStore(rootURL: root).decksDirectoryURL
            for (path, record) in records.sources[source]?.files ?? [:] {
                guard record.statedDeck == nil, let agreed = record.uploadedDigest,
                      held[path] == agreed || record != start.record(path, in: source),
                      LampSyncFolderLayout.kind(of: path) == .deck,
                      let data = try? Data(contentsOf: folder.appendingPathComponent(LampPath.splitLast(path).name)),
                      let stated = LampPresentationDeckStore.stated(in: data) else { continue }
                noted.noteDeck(stated.id, statedAt: path, in: source, digest: LampSyncContentRevision.digest(for: data))
            }
            return noted
        }.value
    }
}
