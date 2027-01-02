import Foundation

/// A stable merge that kept more than the downloaded file carried.
public struct LampSyncKeptExport: Sendable {
    public let file: URL
    public let offers: [String: String]
    /// A winning module record always goes back up, independently of row offers.
    public let alwaysNew: Bool

    public init(file: URL, offers: [String: String], alwaysNew: Bool) {
        self.file = file
        self.offers = offers
        self.alwaysNew = alwaysNew
    }
}

/// What a pass needs the library to do. Everything about content lives behind
/// this, so the pass itself only orders the work and keeps the records.
public protocol LampSyncPassLibrary {
    /// Installs a file taken from the server, whose body is already on disk.
    ///
    /// Returns this client's own digest of what it now holds at that path, or
    /// nil to record the downloaded bytes, including when the library
    /// still needs to publish a change.
    ///
    /// The distinction decides whether two devices settle or argue. A
    /// read-only module is stored as it arrived, so the downloaded digest is
    /// the truth about it. An editable collection is merged into the library
    /// and re-exported, and the two clients encode identically-valued content
    /// differently — so recording the *downloaded* digest means the next pass
    /// finds its own export unlike it, calls the file changed, and publishes.
    /// The other device does the same with what it receives, and the two
    /// trade encodings of the same content for ever.
    func install(_ path: String, from url: URL) async throws -> String?

    /// `install`, told the digest of the bytes this client last agreed with
    /// the server on at the path, sent or taken (nil where it has none). A
    /// library whose files the writer edits keeps what was edited since, as
    /// a writing's documents do (`LampWritingDocumentMerge`), whatever the
    /// plan saw: a save can land between the plan and the install. The rest
    /// ignore it.
    func install(_ path: String, from url: URL, agreedDigest: String?) async throws -> String?

    /// After a nil install answer, the merged export to send over the
    /// revision just read, if it kept rows the download did not carry.
    func keptOverInstall(_ path: String) async throws -> LampSyncKeptExport?

    /// Whether the copies a folder keeps of this file can be settled: each
    /// taken in with `install` as the download it would have been, the answers
    /// then saying what the last of them lacks.
    func settlesCopies(of path: String) async throws -> Bool

    /// Whether everything in the copy at `url` would be kept, taken in. Every
    /// copy of a file is asked about before the first changes anything here.
    func canTakeInWhole(copyOf path: String, at url: URL) async throws -> Bool

    /// Keeps the bytes of copies on this device before any is thrown away. A
    /// throw means one isn't kept, and then none is thrown away.
    func keep(copies: [LampSyncDownloadedFile], of path: String) async throws

    /// `install`, for a copy that may be thrown away once it is taken in. One
    /// with something in it that can't be kept changes nothing here, and takes
    /// the place of nothing that is only here.
    func takeInCopy(_ path: String, from url: URL, agreedDigest: String?) async throws -> String?

    /// Whether the last `takeInCopy` at the path left nothing of it out. What a
    /// later save or a deletion answered isn't left out. The copy may be thrown
    /// away on the strength of this, so it is false wherever it can't be told.
    func tookInEverything(at path: String) async throws -> Bool

    /// Whether a path changed on both sides is settled on its own, apart from
    /// the group, replaced whole or merged and published as `reconcile` answers.
    func reconcilesIndependently(_ path: String) -> Bool

    /// Reconciles the files both sides changed, having downloaded each.
    ///
    /// One call for the whole group, because the Mac merges personal content
    /// in a single staged transaction rather than file by file. Returns the
    /// file to publish for each path — the merge rewrites local content, so
    /// what to upload is what the transaction produced, not what the pass
    /// digested before it.
    func reconcile(_ downloaded: [String: URL]) async throws -> [String: URL]

    /// Removes the local copy of a file deleted elsewhere.
    func deleteLocally(_ path: String) async throws

    /// Removes the local copy of a file deleted elsewhere, told the digest
    /// of the bytes this client last agreed with the server on, sent or
    /// taken (nil where it has none). A library whose files the writer edits
    /// keeps what was edited since, as a writing's documents do
    /// (`LampWritingDocumentMerge.keepsOnDeletion`); the rest ignore it.
    func deleteLocally(_ path: String, agreedDigest: String?) async throws

    /// `moduleExportAgreed` means the gathered module export matches the
    /// digest recorded at this byte-exact path at any source. When supplied,
    /// `Gathered.moduleDigestsByPath` replaces the records for this check.
    /// Forward the flag to the same `LampSyncLibrarySide` that gathered through `editableCollections`,
    /// or the side ignores the flag. When an install answers the file,
    /// keep the library's own export digest in the records as the engine
    /// records it. After saving records, still call `noteAgreed(path:digest:)`
    /// except for paths reported through `installedWithoutAgreement`.
    func deleteLocally(_ path: String, agreedDigest: String?, moduleExportAgreed: Bool) async throws

    /// Called once after every download and merge, before anything is
    /// published.
    ///
    /// Most files are complete on their own. A workspace is not: its
    /// documents, context, skills and conversations are a tree with one
    /// importer, so they are staged as they arrive and taken in here
    /// together. Nothing to do for a library that met none.
    func finishInstalling() async throws

    /// Asked once after installation if there is anything to publish.
    /// Return the paths to leave for the next pass. Throwing stops all uploads.
    func heldBack(from publishing: Set<String>) async throws -> Set<String>
}

public extension LampSyncPassLibrary {
    func reconcilesIndependently(_ path: String) -> Bool { false }

    func keptOverInstall(_ path: String) async throws -> LampSyncKeptExport? { nil }

    func settlesCopies(of path: String) async throws -> Bool { false }

    func takeInCopy(_ path: String, from url: URL, agreedDigest: String?) async throws -> String? {
        try await install(path, from: url, agreedDigest: agreedDigest)
    }

    func tookInEverything(at path: String) async throws -> Bool { false }

    func canTakeInWhole(copyOf path: String, at url: URL) async throws -> Bool { false }

    func keep(copies: [LampSyncDownloadedFile], of path: String) async throws { throw CocoaError(.featureUnsupported) }

    func finishInstalling() async throws {}

    func heldBack(from publishing: Set<String>) async throws -> Set<String> { [] }

    func deleteLocally(_ path: String, agreedDigest: String?) async throws {
        try await deleteLocally(path)
    }

    func deleteLocally(_ path: String, agreedDigest: String?, moduleExportAgreed: Bool) async throws {
        try await deleteLocally(path, agreedDigest: agreedDigest)
    }

    func install(_ path: String, from url: URL, agreedDigest: String?) async throws -> String? {
        try await install(path, from: url)
    }
}

/// The actual ledger stamps, without the planning fallback for an undated source.
public struct LampSyncSourceAttachment: Equatable, Sendable {
    public let presentSince: Int64?
    public let arrivedAt: Int64?

    public init(presentSince: Int64?, arrivedAt: Int64?) {
        self.presentSince = presentSince
        self.arrivedAt = arrivedAt
    }
}

/// Workspace owners need the gathered copy as well as the last agreement.
/// Module rescue also counts agreements at other sources.
package protocol LampSyncSourceLibrary: LampSyncPassLibrary {
    func deleteLocally(
        _ path: String, agreedDigest: String?, gatheredDigest: String?, attachment: LampSyncSourceAttachment?,
        moduleExportAgreed: Bool, pictureRecords: LampSyncFileRecords.Source
    ) async throws
}

/// One Design B pass: read the bundle, work out what moved, move it, and
/// record what happened in a single bundle update.
///
/// The order is the whole substance of this, and each step of it is a rule
/// somewhere else:
///
/// 1. `readOrClaim` rather than `read`. A pass that found nothing and wrote
///    its files first would be told `notMigrated` by its own closing update,
///    on every pass, because its own files are what make the library look
///    like an earlier one.
/// 2. Downloads and merges before uploads, so what this client publishes
///    already contains what the other side changed.
/// 3. One bundle update, carrying every write, tombstone and adoption the
///    pass made. Not one per file: the bundle is a single small object every
///    device contends for, and its read-merge-retry is bounded.
/// 4. Reaps only after that update. A file deleted from the server before the
///    bundle tombstones it reads to every other device as a member that was
///    never uploaded.
///
/// A pass that dies between its files and its update leaves written-but-
/// unrecorded revisions in `LampSyncFileRecords`, and the next pass records
/// them. That is safe only because a file and the manifest disagreeing means
/// "changed, compare by value" and never a conflict — the invariant the
/// model holds as `anUnknownFileIsAdopted`.
///
/// Not `Sendable`: it holds a store, and a pass runs where its caller is —
/// on the Mac, the main actor.
public struct LampSyncBundlePass {
    public struct Outcome {
        public var installed: [String] = []
        public var reconciled: [String] = []
        /// The subset of reconciled paths that took in no remote changes.
        package var keptLocal: [String] = []
        public var uploaded: [String] = []
        /// Deleted here because another device deleted it. A whole pass's
        /// result also names those of passes before it that stopped.
        public var deletedLocally: [String] = []
        public var tombstoned: [String] = []
        /// Deletions queued here the manifest needs nothing more of: one it
        /// carries already, at that time or later, from a pass that stopped
        /// before the queue was cleared or another device's later deletion;
        /// or one a write recorded after it wins. Drop them as the
        /// tombstoned are dropped, or each is asked for on every pass.
        /// (`LampSyncFilePlan.Plan.settled`.)
        public var settled: [String] = []
        /// Deletions queued here this pass left out, its ask about their
        /// file unanswered (`defersDeletion`): keep them queued for the next
        /// pass, whatever else is cleared.
        public var deferred: [String] = []
        public var reaped: [String] = []
        /// Files the server's copy turned out to be byte-for-byte the one
        /// this client already held: fetched, compared, and left alone.
        public var alreadyInStep: [String] = []
        /// Files changed here while the pass ran, after it planned to take
        /// the other side's copy, delete this one, or publish it, and files
        /// gone from the server when read. Left alone: the next pass sees the
        /// edit and merges it, keeps the copy, or publishes what replaced it.
        /// Not a failure.
        public var changedDuringPass: [String] = []
        /// Files with something to send here, left because the folder hasn't
        /// the copy the manifest names, and when that wait began
        /// (`waitForNamedCopies`). Also in `changedDuringPass`. Not a failure.
        public var awaitingNamedCopy: [String: Int64] = [:]
        /// Files merged here whose send was then left for a later pass, with
        /// the revision merged. An open screen may not show what it brought.
        /// The next pass merges the same again, which brings nothing more.
        public var heldMerges: [String: String] = [:]
        /// Files read from a folder that weren't the copy the manifest names,
        /// as iCloud can give the old bytes of one it is replacing. Taken in
        /// all the same, and read again until the named one is there: nothing
        /// but a read tells a file replaced in place.
        public var otherThanNamed: [String] = []
        /// Whether the pass took up work it didn't carry, which nothing else
        /// may bring one back to: a folder's file can go and come again, and
        /// list the same. One withheld or missing owes nothing, since a pass
        /// alone doesn't mend it.
        /// (`Verification/SyncMerge.lean`: `owesAnotherPass`.)
        package var owesAnotherPass: Bool {
            !failures.isEmpty || !deferred.isEmpty || !awaitingNamedCopy.isEmpty
                || !changedDuringPass.isEmpty || !otherThanNamed.isEmpty
        }
        /// Diagnostics for the subset of changedDuringPass whose deletion
        /// needed an installed archive identity the gather did not record.
        public var unobservedArchiveMessages: [String] = []
        /// A file the server would not take, or one whose work failed. The
        /// pass carries on and reports, rather than abandoning the rest.
        public var failures: [String] = []
        // Only a failed arrival at an absent path can become a refusal, and
        // a deck's anywhere: what is in its file here is another deck.
        // Prefer the body's revision because the listing can be stale.
        package var failedInstalls: [(path: String, revision: String, error: Error)] = []
        package var withheld: Set<String> = []
        /// The revisions the server gave for its files before anything went
        /// either way.
        package var listing: [String: String] = [:]
        /// Files fetched although this client's own records say it installed
        /// those very bytes and has not deleted them since
        /// (`LampSyncUnclaimedInstalls`). Not a failure of this pass — it
        /// does exactly what the plan says — but the fingerprint of a client
        /// holding content without saying so, which costs it this download on
        /// every pass and a deletion from another device never carried out.
        /// Show it: nothing else about either consequence is visible.
        public var fetchedAgain: [String] = []
        /// Files another device deleted that this pass will not delete here,
        /// although this client's own records say it installed them and has
        /// recorded no deletion of its own (`LampSyncUnclaimedInstalls`). The
        /// same fault as `fetchedAgain`, caught where somebody notices it:
        /// nothing else says why a thing deleted on one device is still on
        /// this one after pass upon pass.
        public var deletionsNotCarriedOut: [String] = []
        /// Modules and decks this client holds, as the server last had them,
        /// that the server's listing did not find, and why
        /// (`LampSyncFilePlan.missing`). Nothing is done about them: show
        /// them, and let the person delete one if it is gone for good. A
        /// path leaves the set when a pass finds its file again.
        public var missing: [String: LampSyncFilePlan.Missing] = [:]
        /// The bundle revision this pass left behind.
        public var bundleRevision: String?
        /// The bundle this pass wrote, as written: what a caller applies
        /// afterwards, so it never reads the bundle back to learn it.
        public var written: LampSyncSettingsStore.Snapshot?
    }

    /// Thrown by `contributing` when what it prepared was against a bundle
    /// that has since moved: another device wrote between this pass's read
    /// and its update. The pass reads the bundle again, hands it to
    /// `receiving` again, and retries, so a contribution is never built from
    /// a bundle older than the one it lands on.
    public struct PrepareAgain: Error, Equatable {
        public init() {}
    }

    private let store: any LampSyncRemoteStore
    private let library: any LampSyncPassLibrary
    private let source: String
    private let now: () -> Int64

    public init(
        store: any LampSyncRemoteStore,
        library: any LampSyncPassLibrary,
        source: String,
        now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1_000) }
    ) {
        self.store = store
        self.library = library
        self.source = source
        self.now = now
    }

    /// Runs one pass.
    ///
    /// `local` is what this Mac holds, `deletedLocally` what it has deleted
    /// since its last pass, and `extraListing` the revisions of paths that no
    /// folder listing reaches — media and workspace files, which the manifest
    /// names and the caller checks one at a time.
    ///
    /// `records` is updated in place and saved by the caller, so a pass that
    /// throws still leaves behind what it had already written.
    /// What this client holds, as the plan reads it.
    public struct Gathered {
        /// Every local file: its remote path, its kind and its digest.
        public var local: [LampSyncLocalFile] = []
        /// A queued deletion took the old document, even if its replacement
        /// has identical bytes. Keep the revision for conditional writes.
        public var madeAgain: Set<String> = []

        func clearDocumentAgreements(in records: inout LampSyncFileRecords, source: String) {
            for path in madeAgain {
                records.sources[source]?.files[path]?.uploadedDigest = nil
            }
        }

        /// For module rescue only, the recorded `uploadedDigest` values at
        /// each byte-exact path across all sources, including the active endpoint.
        /// Use format-4 paths, mapping format-3 `Devotionals/` keys to `Writing/`.
        /// Take the same snapshot as the pass records before adding provisional
        /// digests for planning. Drop a removed module's paths at every source.
        /// The engine's `forgetRemovedModule` updates only its own records.
        ///
        /// An omitted path has no agreement. With nil the engine uses its records.
        public var moduleDigestsByPath: [LampExactID: Set<String>]?
        /// Each local pick wins only against the manifest revision it postdates.
        package var preferredOver: [LampExactID: String] = [:]
        /// Asked before a fetched copy gives way to the later one held here.
        /// False where it may not, as of another item than the path's here:
        /// it is then taken in as any other. A client that keeps what loses
        /// does it now, and a throw leaves both copies where they are.
        package var givesWay: ((_ path: String, _ fetched: URL) throws -> Bool)?
        /// Told of each copy about to be taken in where both sides changed,
        /// by the revision it was fetched at.
        package var takingTheirs: ((_ path: String, _ revision: String?) -> Void)?
        /// Keeps the records on disk before a deck or a settled file is sent,
        /// so that a stop before the answer still leaves there the deck's
        /// digest, or what was taken in (`copiesHad`). A throw sends nothing.
        package var beforeSending: ((_ path: String, _ records: LampSyncFileRecords) async throws -> Void)?
        /// A module can need an attachment to re-export before its planned
        /// download. Accept the same response once the library has placed it.
        package var fetchedMedia: ((String) -> (url: URL, revision: String?, digest: String)?)?
        /// Whether the file held at this path repeats rows of the server's
        /// that this device hasn't merged and that differ from its own. Such
        /// a file can be the server's to the byte with nothing agreed.
        package var repeatsUnmergedRows: ((String) -> Bool)?
        /// Report an install whose local digest stops repeat offers even
        /// though the server may never have taken them. Records can be
        /// saved even when the bundle update throws and returns no outcome.
        /// A client driving its own pass sets this and doesn't call
        /// `LampSyncLibrarySide.noteAgreed(path:digest:)` for these paths.
        public var installedWithoutAgreement: ((String) -> Void)?
        package var sourceAttachments: [String: LampSyncSourceAttachment]?
        /// What this client has deleted since its last pass, by remote path.
        public var deletedLocally: [String: Int64] = [:]
        /// A library sweeping by owner confirms which folders are gone.
        /// Clients deleting individual files leave this nil.
        package var sweptPictures: (() throws -> Set<String>)?
        /// A new presence can cancel a module removal or writing sweep before publication.
        /// A throw stops the bundle update: which deletions stand is not known.
        package var cancelledRemovals: (() throws -> Set<String>)?
        /// Revisions for paths no folder listing reaches — writing
        /// attachments, book pictures and workspace files, which the manifest
        /// names and the caller checks one at a time.
        public var extraListing: [String: String] = [:]

        /// Paths whose content this client holds, but not as a file at that
        /// path.
        ///
        /// An editable collection is merged *into* the library, so a copy
        /// taken from the server can leave nothing behind to re-export when
        /// the ledger drops a set. The plan downloads any member with no local copy,
        /// so without saying so this client fetches and installs the same
        /// file on every pass, for ever. Saying so is the truth about it:
        /// taken at that revision, unchanged since.
        ///
        /// A writing's revision history is the second case, and it arrives at
        /// the same place from the other direction: the file was real, and
        /// compaction replaced it with one that covers it, so the history is
        /// held by that replacement rather than by a file at this path
        /// (`Documentation/decisions/0016`).
        ///
        /// A claim is kept only where this client's own records name an
        /// install at the path, below. A claim about a path it has never held
        /// says nothing true, and is dropped rather than believed.
        public var heldWithoutAFile: Set<String> = []

        /// Paths this device leaves out of the plan, including offloaded
        /// sources, open drafts and modules set aside or refused here.
        /// Withholding makes no claim about local content. The pass skips
        /// transfers, deletions, records and failure or missing reports for
        /// these paths, but pruning still needs the whole listing.
        public var withheld: Set<String> = []
        /// A module or a deck stays out until the listing shows a different revision.
        /// Folder listings use the member's manifest revision so comparison
        /// never downloads an evicted member. Check the body again because
        /// a listing can go stale before the download.
        package var withheldRevisions: [LampExactID: Set<String>] = [:]
        /// Files of a deleted writing's workspace with no copy here, under a
        /// tombstone or removed here by the person. They are planned only to
        /// go from the server: another copy put at the path isn't fetched
        /// (`LampSyncFilePlan.leavesWorkspaceFile`).
        package var reapedOnly: Set<String> = []

        package var revisionMismatch: ((String, String, String) -> Void)?

        func incomingRevision(_ path: String, received: String?, listed: String?) -> String? {
            if let received, let listed, case .module = LampSyncFolderLayout.kind(of: path),
               !LampSyncConditionalWrite.namesSameRevision(received, listed) {
                revisionMismatch?(path, listed, received)
            }
            return received ?? listed
        }

        func withholds(_ path: String, revision: String?) -> Bool {
            guard !withheldRevisions.isEmpty, let revisions = withheldRevisions[LampExactID(path)] else { return false }
            guard let revision else { return true }
            return revisions.contains { LampSyncConditionalWrite.namesSameRevision($0, revision) }
        }

        /// Told of each file as it is deleted here, for a pass that then
        /// stops and gives no outcome.
        package var didDeleteLocally: ((String) -> Void)?

        // A revision check can open the draft's file. A listed review can
        // belong to the draft even before the manifest names it.
        package var isDraftPath: ((String) -> Bool)?

        // An absent owner says nothing about a different spelling installed here.
        private(set) var withheldModulePictures: Set<LampExactID> = []

        /// A live archive can still lose to a queued removal or fail to install.
        /// Wait for the actual install before asking for any of its pictures.
        private(set) var pictureArchives: [LampExactID: LampExactID] = [:]

        /// Include modules read from a database alone. Match kind and ID
        /// exactly, but keep the archive's actual extension spelling so a
        /// successful .LAMP install also releases its pictures (`fetchModulePicture`).
        public mutating func selectModulePictures(
            in manifest: LampSyncLibraryManifest, installed: [LampModuleKind: Set<LampExactID>]
        ) throws {
            var archives: [LampSyncContentKind: [LampExactID: LampExactID]] = [:]
            for member in manifest.members {
                try Task.checkCancellation()
                guard case .module(let kind) = member.kind,
                      let id = LampSyncFolderLayout.remoteModuleID(of: member.path) else { continue }
                archives[kind, default: [:]][LampExactID(id)] = LampExactID(member.path)
            }
            // An old client could tombstone a picture. The file plan treats
            // that refused deletion as a member, so apply the same gate to it.
            for member in manifest.entries.values {
                try Task.checkCancellation()
                let media = member.kind
                guard let kind = LampBookMediaFiles.Kind.allCases.first(where: { $0.mediaKind == media })?.moduleKind,
                      let id = LampSyncFolderLayout.remoteModuleID(of: member.path) else { continue }
                let owner = LampExactID(id)
                if installed[kind]?.contains(owner) == true { continue }
                if let archive = archives[LampSyncContentKind(kind)]?[owner] {
                    pictureArchives[LampExactID(member.path)] = archive
                } else {
                    withheldModulePictures.insert(LampExactID(member.path))
                }
            }
        }

        package func isWithheld(_ path: String) -> Bool {
            withheld.contains(path) || withheldModulePictures.contains(LampExactID(path))
        }

        func canDownload(_ path: String, installedThisPass: Set<LampExactID>) -> Bool {
            guard !isWithheld(path) else { return false }
            guard let archive = pictureArchives[LampExactID(path)] else { return true }
            return installedThisPass.contains(archive)
        }

        /// Paths this client holds something at and will not sync, by the
        /// reason to tell the person, which is reported once per pass.
        ///
        /// A gather that cannot read a file leaves it out of `local` — and
        /// without saying so, "no local copy" is what the plan reads, so it
        /// **downloads the server's copy and installs it over the file**. A
        /// module whose permissions are wrong, or one symlinked to a disk
        /// that is not mounted, was replaced by whatever the server had and
        /// nothing said a word. No hostile process and no race: a person who
        /// had done an ordinary thing to their own library lost a file.
        ///
        /// So a refused path is excluded from the plan exactly as an
        /// unplanned kind is: neither fetched, published, deleted nor
        /// recorded, and pruning still sees the whole listing. Nothing is
        /// lost on the server; the person is told, and the next pass takes
        /// the file once it can be read.
        public var refused: [String: String] = [:]

        /// When each path's content was last saved here, where the library
        /// knows. A file saved after another device deleted it survives the
        /// deletion and goes back up, so without this a collection edited
        /// here after it was tombstoned elsewhere would be deleted instead.
        public var savedAt: [String: Int64] = [:]

        /// The files here that only share a name with what this server
        /// deleted (`LampSyncFileRecords.hasShared`): each stays, and goes up.
        /// A client that says nothing has every deletion carried out, but for
        /// files saved since.
        public var apart: Set<String> = []

        /// Those of them that are replaced whole and never merged, such as an
        /// installed book. One that differs from a copy on the server nobody
        /// can call the deleted one is left as it is, and so is that copy.
        public var replacedWhole: Set<String> = []

        public init() {}
    }

    /// `receiving` is handed the bundle as it was read, once, before anything
    /// is published — settings and deletion records are applied there, so what
    /// this client publishes already holds what came down. `contributing`
    /// writes this client's own half into the bundle, inside the pass's single
    /// update. It must only compute: `update` re-applies its change against a
    /// newer bundle when another device writes first, so anything that needs
    /// to read local state asynchronously is read in `receiving` and kept for
    /// `contributing` to use.
    ///
    /// `mergingVersion` folds in the copies iCloud keeps when two devices
    /// wrote at once. It is the caller's because merging a bundle needs to
    /// merge the ledgers inside it, and those belong to the library rather
    /// than to a pass. Without one, a bundle with versions stops rather than
    /// guessing which to keep.
    ///
    /// `gathering` runs **after** `receiving`, and that order is load-bearing:
    /// applying the deletion records removes content from this library, so a
    /// library read before them would publish the very notes and writings it
    /// had just been told were deleted, and the next pass on the other device
    /// would resurrect them.
    ///
    /// `receiving` gets the whole snapshot, versions included: on iCloud a
    /// client prepares its contribution against the copies it will merge.
    ///
    /// `plannedKinds` says which kinds of file this client syncs. Others are
    /// neither fetched, published, deleted nor recorded, and pruning still
    /// sees the whole listing, so a tombstone waiting for its file to be
    /// reaped is kept whoever plans what.
    ///
    /// `confirmByReading` says which uploads that come back without a
    /// revision are confirmed by reading the body back, as a deck always is;
    /// the rest are asked for their revision only, so a translation is not
    /// downloaded again to see it arrived. Either way the server is waited for within `patience`,
    /// and an upload it has not shown back is reported, never recorded with
    /// a guessed revision.
    public func run(
        gathering: () async throws -> Gathered,
        records: inout LampSyncFileRecords,
        mergingVersion: (
            (inout LampSyncSettingsBundle, LampSyncSettingsStore.Version) throws -> Void
        )? = nil,
        plannedKinds: (LampSyncFileKind) -> Bool = { _ in true },
        confirmByReading: (LampSyncFileKind) -> Bool = { _ in false },
        patience: LampSyncConditionalWrite.Patience = .standard,
        attempts: Int = 3,
        receiving: (LampSyncSettingsStore.Snapshot) async throws -> Void = { _ in },
        contributing: (inout LampSyncSettingsBundle) throws -> Void = { _ in }
    ) async throws -> Outcome {
        var outcome = Outcome()
        // Deliberately without `knownArchiveRevision`. That parameter names a
        // revision at which an *archive* is known to sit, and a read that
        // still finds it there throws `notMigrated`. Handing it a bundle's
        // revision makes a migrated library report itself unmigrated on every
        // pass — which is what it did.
        let opened = try await LampSyncSettingsStore.readOrClaim(from: store, patience: patience)
        // Receiving takes in the deletions the bundle names. Told to stop, a
        // pass deletes nothing more here, and sends nothing more.
        try Task.checkCancellation()
        try await receiving(opened)

        // Only now: the library has had the other devices' deletions applied
        // to it, so this is what it actually holds.
        var gathered = try await gathering()
        gathered.clearDocumentAgreements(in: &records, source: source)
        let manifest = opened.bundle.manifest

        func folded(_ path: String) -> String { Self.folded(path) }
        // A refusal has to be known before the listing, which asks the
        // server for a revision it was not given — on a folder store that is
        // a read of the body, and a read that fails takes the pass with it,
        // before the refusal it would have reported.
        let refusedSpellings = Set(gathered.refused.keys.map(folded))
        let recordsAtStart = records.sources[source]?.files ?? [:]
        let listed = try await LampSyncFilePlan.listingAndFolders(
            in: store, manifest: manifest,
            skippingRevisionFor: { path, kind in
                if case .module = kind, gathered.withheld.contains(path) { return true }
                return !plannedKinds(kind) || refusedSpellings.contains(folded(path)) || gathered.isDraftPath?(path) == true
            }
        )
        var listing = listed.listing
        listing.merge(gathered.extraListing) { _, extra in extra }
        // Revisions no listing reaches and the caller did not ask for
        // (`asksForRevision`): an upload the server had not shown back, which
        // the pass records nothing of and no bundle names, and which the plan,
        // unasked, sends "if absent" on every pass, refused for good; and a
        // deletion's file this client was to reap and could not. One request
        // for each, until a bundle names the one or a reap forgets the other.
        let held = Set(gathered.local.map(\.path)).union(gathered.heldWithoutAFile)
        let known = held.union(manifest.paths)
        let spellings = Dictionary(grouping: known, by: folded)
        func heldUnderAnySpelling(_ path: String) -> Bool {
            spellings[folded(path)]?.contains(where: held.contains) == true
        }
        let started = now()
        var asked = Set<String>()
        var unanswered = Set<String>()
        for path in known.sorted() {
            // A kind this client does not sync is never asked after: it
            // would be neither planned nor reaped here, and asking a folder
            // provider opens the file, and iCloud downloads it.
            guard let kind = LampSyncFolderLayout.kind(of: path) else { continue }
            let entry: ProbeEntry = manifest.entry(at: path).map { $0.isMember ? .member : .deletion } ?? .none
            // Any other spelling, live or deleted, held or named: on a server
            // that folds case its file answers for this one, and the plan
            // would adopt a deleted file or reap a live one. Two deleted
            // spellings then leave their file for the tombstones' pruning, a
            // file left over and nothing brought back.
            let otherSpelling = (spellings[folded(path)] ?? []).contains { $0 != path }
            // Only a deletion's age is asked; no deletion, no age.
            let young = manifest.entry(at: path)?.deletedAt.map { started - $0 < Self.reapRetryWindow } ?? false
            guard Self.asksForRevision(
                planned: plannedKinds(kind), listedKind: kind.isListed, media: kind.isMedia, inListing: listing[path] != nil, entry: entry,
                held: held.contains(path), otherSpelling: otherSpelling, young: young
            ), gathered.isDraftPath?(path) != true else { continue }
            asked.insert(path)
            do {
                if let revision = try await store.revision(path: path) { listing[path] = revision }
            } catch {
                unanswered.insert(path)
            }
        }

        outcome.listing = listing

        // Only a different revision releases a path. An absent listing
        // cannot turn a device's choice into a deletion or a missing file.
        for path in gathered.withheldRevisions.keys where gathered.withholds(path.string, revision: listing[path.string]) {
            gathered.withheld.insert(path.string)
        }
        for path in gathered.reapedOnly {
            guard let entry = manifest.entry(at: path), let revision = listing[path], LampSyncFilePlan.leavesWorkspaceFile(
                frozen: true, hasRow: false, tombstoned: true, here: false, savedSince: false,
                putBack: !entry.deletes(revision: revision), removedHere: gathered.deletedLocally[path] != nil,
                namedRemoved: false
            ) else { continue }
            gathered.withheld.insert(path)
        }
        outcome.withheld = gathered.withheld

        // A document or module deleted while a pass sent it can have a
        // manifest write later than the deletion. Date the deletion past
        // that write when this client recorded the copy (`queuedDeletionTime`).
        var deletedLocally = gathered.deletedLocally.filter { !gathered.withheld.contains($0.key) }
        // A deletion whose file the server was asked about and gave no
        // answer for is left queued for the next pass, and nothing is
        // planned of it in this one: planned blind, it would be settled on
        // the manifest's word while the copy this client deleted stood, and
        // the next answer would put that copy back. An answer with no
        // revision is no answer either where the copy this client deleted is
        // one the manifest's deletion does not cover: a server can answer
        // with no ETag for a file it holds (`defersDeletion`).
        for path in deletedLocally.keys.sorted() {
            let recordCovered = records.record(path, in: source)?.effectiveRevision.map { record in
                manifest.entry(at: path)?.deletes(revision: record) ?? false
            } ?? true
            guard Self.defersDeletion(
                asked: asked.contains(path), threw: unanswered.contains(path),
                hasRevision: listing[path] != nil, recordCovered: recordCovered
            ) else { continue }
            deletedLocally[path] = nil
            outcome.deferred.append(path)
        }
        for (path, deletedAt) in deletedLocally {
            deletedLocally[path] = Self.queuedDeletionTime(
                kind: LampSyncFolderLayout.kind(of: path), deletedAt: deletedAt, held: held.contains(path),
                entry: manifest.entry(at: path), recorded: records.record(path, in: source)?.effectiveRevision,
                listed: listing[path]
            )
        }

        let filesByPath = Dictionary(
            gathered.local.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }
        )
        var locals = LampSyncLocalFiles.locals(
            gathered.local, records: records, source: source, savedAt: { gathered.savedAt[$0] }
        )
        for index in locals.indices { locals[index].isApart = gathered.apart.contains(locals[index].path) }
        let described = Set(gathered.local.map(\.path))
        for path in gathered.heldWithoutAFile.sorted() where !described.contains(path) {
            guard let revision = records.record(path, in: source)?.effectiveRevision else {
                continue
            }
            locals.append(LampSyncFilePlan.Local(
                path: path,
                changedSinceUpload: false,
                lastRevision: revision,
                savedAt: gathered.savedAt[path]
            ))
        }

        // What this pass will act on at all: a kind this client syncs, and not
        // a path the gather refused.
        //
        // Matched folded as well as exactly. A library on a case-insensitive
        // volume has one file for `easter.lampdeck` and `Easter.lampdeck`, so
        // refusing the spelling the gather saw while fetching the other
        // spelling installs over the very file that was refused — the
        // install removes the destination before it copies. Folding may
        // refuse a genuinely different file on a case-sensitive volume, and
        // that is the conservative way round: nothing is lost on the server,
        // and a pair of paths differing only in case is a thing to tell the
        // person about rather than to act on.
        var withheldSpellings = Set(gathered.withheld.map(folded))
        if let withhold = gathered.isDraftPath {
            withheldSpellings.formUnion(listed.found.lazy.filter(withhold).map(folded))
        }
        func isPlanned(_ path: String) -> Bool {
            guard !refusedSpellings.contains(folded(path)),
                  !withheldSpellings.contains(folded(path)),
                  !gathered.withheldModulePictures.contains(LampExactID(path))
            else { return false }
            return LampSyncFolderLayout.kind(of: path).map(plannedKinds) ?? false
        }
        // Only a withheld module silences its refusal. A picture held back
        // for a pass can share a folded spelling with a server picture the
        // gather refused, and that refusal must still be reported.
        for (path, reason) in gathered.refused.sorted(by: { $0.key < $1.key }) {
            if case .module = LampSyncFolderLayout.kind(of: path), withheldSpellings.contains(folded(path)) { continue }
            outcome.failures.append("\(path): \(reason)")
        }

        var plan = LampSyncFilePlan.plan(
            manifest: manifest,
            local: locals,
            deletedLocally: deletedLocally,
            listing: listing,
            // The copy this client last had of each, which its deletion saw.
            deletedRecords: deletedLocally.keys.reduce(into: [:]) { revisions, path in
                revisions[path] = records.record(path, in: source)?.effectiveRevision
            }
        ).only(isPlanned)
        plan.leaveOut(copiesAt: gathered.reapedOnly)

        // Two paths that differ only in case are two files on the server and
        // one file on a receiver whose volume folds case — so taking both
        // writes one over the other, and recording both acknowledges a file
        // this device threw away. The next pass then finds the one it
        // discarded missing, takes it over the other, and acknowledges *that*
        // one: the two spellings trade places for ever, each pass claiming a
        // file it has just lost.
        //
        // So neither is taken, and both are named. Nothing is lost on the
        // server; it is the library that published the pair that has to lose
        // one of them, and only a person can say which. Refused on every
        // receiver rather than only on the ones that fold case: core cannot
        // ask the volume, and a receiver that *could* hold both would
        // publish the ambiguity onward. `Documentation/decisions/0013`.
        var collisions: [String: String] = [:]
        for (_, spellings) in Dictionary(grouping: plan.downloads, by: folded)
        where spellings.count > 1 {
            let named = spellings.sorted().joined(separator: ", ")
            for path in spellings {
                collisions[path] = "another file in the library differs from it only in case: \(named)"
                    + (LampSyncFolderLayout.kind(of: path) == .deck ? ". \(Self.twoSpellingsWayOut)" : "")
            }
        }
        // Nor is a deck taken where this device holds one under the other
        // spelling: on a volume that folds case it would go over that one.
        for path in plan.downloads where LampSyncFolderLayout.kind(of: path) == .deck {
            guard let other = spellings[folded(path)]?.first(where: { $0 != path && held.contains($0) }) else { continue }
            collisions[path] = "another file in the library differs from it only in case: \(other)"
        }
        if !collisions.isEmpty {
            plan = plan.only { collisions[$0] == nil }
            for (path, reason) in collisions.sorted(by: { $0.key < $1.key }) {
                outcome.failures.append("\(path): \(reason)")
            }
        }

        // Nobody can say which copy is the file, so none is adopted, and it
        // stops nothing else. Under a deletion it waits there unsaid. Nor can
        // any be told for the one named by a server's revision, which isn't a
        // digest.
        let unnamedCopies = listed.versioned.filter { path in
            guard isPlanned(path) else { return false }
            guard let entry = manifest.entry(at: path) else { return true }
            return entry.isMember && LampSyncFileCopies.mayBeSettled(path) && !LampSyncFileCopies.isNamedByDigest(entry)
        }
        if !unnamedCopies.isEmpty { plan = plan.only { !unnamedCopies.contains($0) } }
        for path in unnamedCopies.sorted() {
            outcome.failures.append("\(path): \(LampSyncDirectoryStore.StoreError.unresolvedVersions(path).localizedDescription)")
        }

        outcome.missing = LampSyncFilePlan.missing(
            manifest: manifest,
            local: locals,
            deletedLocally: deletedLocally,
            found: listed.found.union(gathered.extraListing.keys),
            listedFolders: listed.folders
        ).filter { isPlanned($0.key) }

        // Compare only bytes for the same path, before this pass changes
        // the records. Both installs and uploads leave their digest here.
        let agreedModules = Set(plan.deleteLocally.compactMap { path -> LampExactID? in
            guard case .module = LampSyncLocalDeletion.target(of: path),
                  let file = filesByPath[path], LampExactID.same(file.path, path) else { return nil }
            let key = LampExactID(path)
            if let digests = gathered.moduleDigestsByPath {
                return digests[key]?.contains(file.digest) == true ? key : nil
            }
            return records.agreedAtAnySource(path, digest: file.digest) ? key : nil
        })

        // Read before anything is fetched, since fetching is what records the
        // revision that would hide it — and before anything is reaped, which
        // is what forgets the record a deletion left behind.
        outcome.fetchedAgain = LampSyncUnclaimedInstalls.paths(
            downloads: plan.downloads, records: records, source: source, listing: listing
        )
        outcome.deletionsNotCarriedOut = LampSyncUnclaimedInstalls.deletionsNotCarriedOut(
            manifest: manifest,
            claimed: Set(locals.map(\.path)),
            deletedHere: Set(gathered.deletedLocally.keys),
            records: records,
            source: source,
            planned: plannedKinds,
            // Withheld as well as refused: both are paths this gather does
            // not sync, so a deletion at one is not a deletion this pass
            // failed to carry out.
            notSynced: Set(gathered.refused.keys).union(gathered.withheld)
        ).filter(isPlanned)

        // A merge or kept export can record the download and its row offers
        // before the library knows which paths to hold back.
        let beforeTransfers = records.sources[source]?.files

        // 0. Settle the files a folder has other copies of. Each leaves the
        //    plan, since its copies answer for all the plan would do.
        var settled: [String: SettledCopies] = [:]
        var copiesToSend = LampSyncScratchFolders()
        defer { copiesToSend.remove() }
        for (path, beside) in copiesToSettle(
            listed.versioned, listing: listing, manifest: manifest,
            isPlanned: { isPlanned($0) && collisions[$0] == nil && gathered.deletedLocally[$0] == nil },
            isHeldHere: { heldUnderAnySpelling($0) || gathered.deletedLocally[$0] != nil }
        ) {
            try Task.checkCancellation()
            guard let result = await settleCopies(
                of: path, beside: beside, manifest: manifest, planned: filesByPath[path],
                records: &records, sending: &copiesToSend, outcome: &outcome
            ) else { continue }
            settled[path] = result
            outcome.missing[path] = nil
        }
        if !settled.isEmpty {
            plan = plan.only { settled[$0] == nil }
            outcome.fetchedAgain.removeAll { settled[$0] != nil }
        }
        // A read-only module's other copies can't be taken in. One that only
        // repeats the file says nothing, and would stop it all the same.
        for path in listed.versioned.sorted()
        where settled[path] == nil && plan.exchanges(path) && manifest.entry(at: path)?.isMember == true {
            guard case .module(let folder) = LampSyncFolderLayout.kind(of: path), folder != .highlights else { continue }
            try Task.checkCancellation()
            guard (try? await library.settlesCopies(of: path)) == false else { continue }
            await resolveRepeats(of: path)
        }

        // 1. Take what the other side has. A file staged for a tree taken in
        //    together is recorded once the tree is in, at step 3: recorded
        //    now, a failed import would leave the record naming the new
        //    revision over the old copy, which the next pass would read as an
        //    edit here and send back over the other device's.
        //    (`Verification/SyncMerge.lean`: `aPartialTreeImportIsCompletedByTheNextPass`.)
        var staged: [(path: String, revision: String?, digest: String?)] = []
        var kept: [String: (file: URL, revision: String)] = [:]
        // BookMedia sorts before Books. Take dependent pictures last so a
        // first pass can install both, even when only some archives succeed.
        var downloads = plan.downloads.sorted()
        if !gathered.pictureArchives.isEmpty {
            downloads.sort {
                gathered.pictureArchives[LampExactID($0)] == nil && gathered.pictureArchives[LampExactID($1)] != nil
            }
        }
        var installedThisPass = Set<LampExactID>()
        // The copy here was made from these very bytes, and is unedited, or the
        // plan would merge. Taken in at each look, they would be news each time.
        func isHeldAlready(_ path: String, revision: String?) -> Bool {
            guard let revision, held.contains(path), let record = records.record(path, in: source) else { return false }
            return record.pendingRevision == nil && LampSyncConditionalWrite.namesSameRevision(record.installedRevision, revision)
        }
        for path in downloads {
            guard gathered.canDownload(path, installedThisPass: installedThisPass) else { continue }
            if let media = gathered.fetchedMedia?(path),
               (try? LampSyncOpenFile.with(media.url) { try $0.digest() }) == media.digest {
                records.recordInstall(path, in: source, revision: media.revision, digest: media.digest)
                outcome.installed.append(path)
                continue
            }
            do {
                try await LampSyncScratchFile.with { scratch in
                    guard let downloaded = try await store.read(path: path, into: scratch) else {
                        // Nothing there. For media, which nothing lists, that
                        // is "not uploaded yet", and may be for good. Anything
                        // else was there when the folder was listed.
                        if LampSyncFolderLayout.kind(of: path)?.isMedia == false { outcome.changedDuringPass.append(path) }
                        return
                    }
                    // A stale listing can offer a revision the device set aside.
                    let incoming = gathered.incomingRevision(path, received: downloaded.revision, listed: listing[path])
                    if gathered.withholds(path, revision: incoming) {
                        outcome.withheld.insert(path)
                        return
                    }
                    guard unchangedSincePlanned(filesByPath[path]) else {
                        outcome.changedDuringPass.append(path)
                        return
                    }
                    if isOtherThanNamed(path, revision: downloaded.revision, in: manifest) {
                        outcome.otherThanNamed.append(path)
                        if isHeldAlready(path, revision: downloaded.revision) { return }
                    }
                    let held: String?
                    do {
                        held = try await library.install(
                            path, from: downloaded.url, agreedDigest: records.record(path, in: source)?.uploadedDigest
                        )
                    } catch {
                        if let incoming, LampSyncFolderLayout.kind(of: path) == .deck || !heldUnderAnySpelling(path) {
                            outcome.failedInstalls.append((path, incoming, error))
                        }
                        throw error
                    }
                    let digest = held ?? (try? LampSyncContentRevision.digest(forFileAt: downloaded.url))
                    if LampSyncFolderLayout.kind(of: path)?.isTakenInTogether == true {
                        staged.append((path, downloaded.revision, digest))
                        return
                    }
                    records.recordInstall(path, in: source, revision: downloaded.revision, digest: digest)
                    if held == nil, let export = try await library.keptOverInstall(path) {
                        let remembered = records.record(path, in: source)?.offered ?? [:]
                        if export.alwaysNew || LampSyncMerge.offersSomethingNew(
                            remembered: remembered, offers: export.offers
                        ) {
                            // Until a write succeeds the downloaded digest leaves the
                            // export pending, even when this read gave no revision.
                            records.rememberOffers(export.offers, at: path, in: source)
                            if let revision = downloaded.revision {
                                kept[path] = (export.file, revision)
                                outcome.reconciled.append(path)
                                return
                            }
                        } else {
                            let own = try LampSyncContentRevision.digest(forFileAt: export.file)
                            records.recordInstall(path, in: source, revision: downloaded.revision, digest: own)
                            gathered.installedWithoutAgreement?(path)
                        }
                    }
                    outcome.installed.append(path)
                    if !gathered.pictureArchives.isEmpty, case .module = LampSyncFolderLayout.kind(of: path) {
                        installedThisPass.insert(LampExactID(path))
                    }
                }
            } catch is ChangedDuringPass
                where LampSyncFolderLayout.kind(of: path).map({ $0.isMedia || $0 == .deck }) == true {
                outcome.changedDuringPass.append(path)
            } catch {
                outcome.failures.append("\(path): \(error.localizedDescription)")
            }
        }

        outcome.fetchedAgain.removeAll { !gathered.canDownload($0, installedThisPass: installedThisPass) }

        // 2. A refused replacement must leave the editable collections
        //    free to merge, publish and record their own agreement.
        var republish: [String: URL] = [:]
        var fetchedRevisions: [String: String] = [:]
        var unnamed: [String: Found] = [:]
        // The same as the copy under a deletion that names none, or ahead of
        // it. Only the bytes that were compared are sent over it.
        var asCompared: Set<String> = []
        // The copies fetched to merge with from under such a deletion, for where the merge has nothing of its own to add.
        var toSendBack: [String: URL] = [:]
        defer { for url in toSendBack.values { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
        func reconcileGroup(_ paths: [String], label: String) async {
            do {
                let result = try await reconcile(
                    paths, local: filesByPath, gathered: gathered, listing: listing,
                    manifest: manifest, records: &records, unnamed: &unnamed,
                    asCompared: &asCompared, toSendBack: &toSendBack,
                    staged: &staged, outcome: &outcome
                )
                republish.merge(result.republish) { _, merged in merged }
                fetchedRevisions.merge(result.fetchedRevisions) { _, fetched in fetched }
            } catch {
                outcome.failures.append("\(label): \(error.localizedDescription)")
            }
        }
        var together: [String] = []
        for path in plan.merge.keys.sorted() {
            if library.reconcilesIndependently(path) {
                await reconcileGroup([path], label: path)
            } else {
                together.append(path)
            }
        }
        if !together.isEmpty { await reconcileGroup(together, label: "merging") }
        outcome.reconciled.sort()
        if outcome.withheld.count > gathered.withheld.count {
            // A download the listing got wrong cannot settle a removal
            // or tell the manifest to adopt the revision it listed.
            plan = plan.only { !outcome.withheld.contains($0) }
            let skipped = outcome.withheld
            outcome.fetchedAgain.removeAll(where: skipped.contains)
            outcome.deletionsNotCarriedOut.removeAll(where: skipped.contains)
        }

        // 3. Let whatever arrived as part of a tree be taken in together,
        //    and only then record it.
        var tookTreesIn = false
        do {
            try await library.finishInstalling()
            tookTreesIn = true
            for file in staged {
                if gathered.apart.contains(file.path) {
                    recordFound(.init(revision: file.revision, digest: file.digest), at: file.path, manifest: manifest,
                                records: &records, unnamed: &unnamed)
                } else {
                    records.recordInstall(file.path, in: source, revision: file.revision, digest: file.digest)
                }
                // A merged one is reported as merged, not twice.
                if !outcome.reconciled.contains(file.path) { outcome.installed.append(file.path) }
            }
        } catch {
            outcome.failures.append("installing: \(error.localizedDescription)")
        }

        // 4. Publish, both what only changed here and what was just merged.
        //    A merged path carries its own condition — the revision of the
        //    copy that was downloaded, not the one the listing showed, which
        //    the server may have moved from and back to since — and publishes
        //    the file the transaction produced, never the one digested before
        //    it ran. Each success is remembered as pending until the bundle
        //    below names it.
        var toPublish = plan.uploads
        for (path, merge) in kept {
            toPublish[path] = .ifRevision(merge.revision)
            republish[path] = merge.file
        }
        for (path, copies) in settled {
            guard let file = copies.sending else { continue }
            toPublish[path] = copies.current.map { .ifRevision($0) } ?? .ifAbsent
            republish[path] = file
        }
        // It is sent as this device's, and not only named: another device can
        // be about to clear that copy away, and a file sent again has, on most
        // servers, a revision of its own that keeps it.
        for (path, file) in toSendBack where republish[path] == nil && outcome.reconciled.contains(path) {
            guard tookTreesIn || LampSyncFolderLayout.kind(of: path)?.isTakenInTogether != true else { continue }
            republish[path] = file
        }
        for (path, revision) in plan.merge where republish[path] != nil {
            toPublish[path] = .ifRevision(fetchedRevisions[path] ?? revision)
        }
        func leave(_ heldBack: Set<String>) {
            guard !heldBack.isEmpty else { return }
            for path in heldBack {
                if let merged = fetchedRevisions[path] ?? kept[path]?.revision ?? settled[path]?.current, outcome.reconciled.contains(path),
                   !outcome.keptLocal.contains(path) {
                    outcome.heldMerges[path] = merged
                }
                toPublish[path] = nil
                republish[path] = nil
                unnamed[path] = nil
                records.sources[source]?.files[path] = beforeTransfers?[path]
            }
            // The held download may have created the source's first record.
            if beforeTransfers == nil, records.sources[source] == LampSyncFileRecords.Source() {
                records.removeSource(source)
            }
            // A file unknown to the manifest may also be up for adoption.
            plan = plan.only { !heldBack.contains($0) }
            outcome.reconciled.removeAll(where: heldBack.contains)
            outcome.keptLocal.removeAll(where: heldBack.contains)
            outcome.changedDuringPass.append(contentsOf: heldBack.subtracting(outcome.changedDuringPass).sorted())
        }
        outcome.awaitingNamedCopy = waitForNamedCopies(
            toPublish, manifest: manifest, atStart: recordsAtStart, read: settled.mapValues(\.read),
            records: &records, now: started
        )
        leave(Set(outcome.awaitingNamedCopy.keys))
        if !toPublish.isEmpty {
            let publishing = Set(toPublish.keys)
            leave(try await library.heldBack(from: publishing).intersection(publishing))
        }
        var written: [String: (revision: String?, previous: String?)] = [:]
        // Pictures found already on the server, the same as this client's,
        // that the bundle did not name: named at the update, each only if the
        // bundle it then merges into names no spelling of it
        // (`recoversMembership`).
        var recovered: [String: String?] = [:]
        // Media first, then everything else, each in path order. A writing
        // must never land on another device before the picture it names, and
        // a book before its plates. The alphabet doesn't promise it: since
        // writing was renamed, `Writing` sorts before `WritingMedia`.
        let inOrder = toPublish.sorted { a, b in
            let aMedia = LampSyncFolderLayout.kind(of: a.key)?.isMedia ?? false
            let bMedia = LampSyncFolderLayout.kind(of: b.key)?.isMedia ?? false
            return aMedia == bMedia ? a.key < b.key : aMedia
        }
        for (path, condition) in inOrder {
            try Task.checkCancellation()
            // A merged file is only ever the merge's own output: falling back
            // to the pre-merge copy would publish the other side's changes
            // straight back out of the library.
            let transacted = republish[path]
            guard let url = transacted
                ?? (plan.merge[path] == nil ? filesByPath[path]?.url : nil)
            else { continue }
            // Whether these bytes are the ones the gather described, or the
            // transaction's own output. `reconcile` may replace a file
            // atomically and hand back the same URL, which is within what a
            // fixed candidate promises — so the URL cannot be read as
            // standing for the gathered file.
            let cameFromTheGather = transacted == nil
            // One copy of the file, taken here, hashed here and sent from
            // here — because a candidate may name a **live** file rather
            // than a copy of it (`LampWorkspaceSync.WorkspaceExportRecord`,
            // `Documentation/decisions/0008`), and a live file can be
            // rewritten or deleted between the plan and this line: the Mac's
            // own import compacts revision history, and opening a workspace
            // compacts it on a background queue.
            //
            // The digest has to be of the bytes that went up. Taking it from
            // the plan sends one thing and records another, and a later
            // revert to the recorded bytes then reads as already synced and
            // is never published. Taking it from the live file instead is not
            // enough either: the PUT opens the path again, and so does the
            // read-back confirmation, so a file that went A, B, A across
            // those reads would send A and record B. Found by a Codex
            // review of the first version of this, which did exactly that.
            //
            // A copy is affordable here where it was not in the gather,
            // which is the whole of `0008`: this runs for the handful of
            // files a pass actually uploads, not for every candidate it
            // considered, and `copyItem` on APFS clones.
            //
            // Sending what is held now is what the model says: `act`'s
            // upload arm sends `(w.device who).copy` — the copy at act time
            // — and `send` records `encode who content` of what it sent.
            // `planned` gates `download` and `deleteLocally` there, never
            // `upload` (`Verification/SyncMerge.lean`).
            //
            // The clone keeps the file's date, so it is made in a scratch
            // folder of its own, which is dated now: at a scratch name of
            // its own, a file last changed before this launch is what the
            // phone's launch sweep removes, and it could while the PUT is
            // reading it (`LampSyncScratchFile`).
            let staging: URL
            do {
                staging = try LampSyncScratchFile.folder()
            } catch {
                outcome.failures.append("\(path): no scratch folder could be made to send it from")
                continue
            }
            defer { try? FileManager.default.removeItem(at: staging) }
            let sending = staging.appendingPathComponent("body")
            // One copy of the file, taken through one open of it, hashed
            // from that copy and sent from it.
            //
            // `0009`: the digest has to be of the bytes that went up, or a
            // pass sends one thing and records another and a later revert to
            // the recorded bytes reads as already synced. `0010`: only an
            // ordinary file is published, a symbolic link's target being any
            // file this app can read. `0012`: both answered from a single
            // descriptor, because a path asked twice can answer differently
            // — and a clone of an open regular file cannot come out as
            // anything but a regular file, where `copyItem` on a link
            // copied the link.
            //
            // A copy is affordable here where it was not in the gather,
            // which is the whole of `0008`: this runs for the handful of
            // files a pass actually uploads, and on APFS the clone moves no
            // bytes.
            // The source, and the copy of it, in two steps — because what a
            // failure means depends on which one failed. A source that has
            // gone is a file that changed under the pass; a *copy* that has
            // gone is something wrong with the scratch directory, and
            // reporting it as a changed library file would be a lie about
            // the library.
            do {
                try LampSyncOpenFile.with(url) { file in
                    guard file.isOrdinaryFile else { throw LampSyncOpenFile.Failure.notAnOrdinaryFile }
                    try file.copy(into: sending)
                }
            } catch let failure as LampSyncOpenFile.Failure {
                // Gone since the plan: the model holds no copy to send and
                // records nothing, and the next pass publishes whatever
                // replaced it. Something that is not an ordinary file is a
                // failure, reported with its path. Anything else — a file
                // there but unreadable, a scratch directory that went away
                // under the pass — is a failure too, as it always was.
                if failure.namesAMissingFile {
                    outcome.changedDuringPass.append(path)
                } else if failure.namesSomethingUnpublishable {
                    outcome.failures.append("\(path): it is not an ordinary file")
                } else {
                    outcome.failures.append("\(path): its file could not be read")
                }
                continue
            }
            let digest: String
            do {
                digest = try LampSyncOpenFile.with(sending) { try $0.digest() }
            } catch {
                outcome.failures.append("\(path): the copy of it to send could not be read")
                continue
            }
            // A file the app said was fixed at its path must hash to what the
            // gather hashed. Nothing rewrites such a file where it sits, so
            // bytes that are not the bytes that were read mean this is not
            // that file — which is what catches a *directory* on the way to
            // it having been replaced by a link after the gather.
            //
            // Compared by the bytes and not by the file's identity, which
            // was the first version and refused good uploads: consolidating
            // the context store links the shared object over the path and
            // sets its permissions, so the inode moves and `st_ctime` with
            // it while the file is byte-for-byte what it was — on an
            // ordinary pass, caused by the pass's own import.
            //
            // Only where the bytes came from the gather: `reconcile` may
            // replace a file atomically and hand back the same URL, which is
            // within what a fixed candidate promises.
            if cameFromTheGather, let local = filesByPath[path], local.isFixedAtItsPath,
               digest != local.digest {
                outcome.failures.append("\(path): its file is not the one that was read")
                continue
            }
            // Some are sent from where they live. One replaced since it was
            // compared would go over a copy it was never compared with.
            if asCompared.contains(path), digest != filesByPath[path]?.digest {
                outcome.changedDuringPass.append(path)
                continue
            }
            // A PUT that answers without an ETag leaves this client with no
            // revision for a file it has just written. The next pass then
            // finds a revision in the listing where it recorded none, reads
            // that as the other side having changed the file, and downloads
            // its own upload back — 601 of them, on the first pass after the
            // workspaces went up. Media is worse still: with no revision it
            // is offered `.ifAbsent` for ever against a file plainly there.
            //
            // So a write that names no revision is confirmed, waiting out a
            // server still showing what it held before, or a tag Apache marks
            // weak for the second after a change. By reading the body back
            // for a deck and where the caller asks, by revision alone
            // otherwise. One it has not shown back is reported and left
            // unrecorded, never recorded under a guess; the next pass
            // compares it.
            //
            // A deck is one file both devices write whole. By revision alone,
            // another's version written since the PUT would be recorded as
            // this one, never seen here, and replaced by the next edit.
            let kind = LampSyncFolderLayout.kind(of: path)
            do {
                // The server can take it and the answer be lost. Only a deck
                // needs it known: its version here would lose to that copy,
                // which no manifest dates.
                if kind == .deck {
                    records.recordSending(path, in: source, digest: digest)
                    try await gathered.beforeSending?(path, records)
                }
                let copies = settled[path]
                // The copy written over can be the one the bundle names.
                if copies != nil { try await gathered.beforeSending?(path, records) }
                let sent: LampSyncConditionalWrite.Outcome
                if let current = copies?.current, let versioned = store as? any LampSyncVersionedStore {
                    // Past the versions, which stay until the bundle names this.
                    sent = .written(try await versioned.resolveVersions(
                        of: path, writing: Data(contentsOf: sending), ifRevision: current, resolving: []
                    ))
                } else {
                    sent = try await LampSyncConditionalWrite.write(
                        fileAt: sending, to: path, in: store, condition: condition, patience: patience,
                        confirm: kind == .deck || kind.map(confirmByReading) == true ? .reading : .revision
                    )
                }
                switch sent {
                case .written(let revision):
                    records.recordUpload(path, in: source, digest: digest, revision: revision)
                    if store is any LampSyncVersionedStore, LampSyncDirectoryStore.isRevision(revision),
                       LampSyncFileCopies.mayBeSettled(path) {
                        records.sources[source]?.noteHad(revision, at: path)
                        // And what it was written over, as the bundle may never
                        // say so. A file made where none was took no place. What
                        // a settle took in is noted, and it can write over a
                        // deleted copy, which was never here.
                        if copies == nil, let replaced = condition.revision, LampSyncDirectoryStore.isRevision(replaced) {
                            records.sources[source]?.noteHad(replaced, at: path)
                        }
                    }
                    written[path] = (revision, copies.map(\.replaces) ?? condition.revision)
                    outcome.uploaded.append(path)
                case .writtenUnconfirmed:
                    outcome.failures.append(
                        "\(path): sent, but the server has not shown it back yet; the next sync settles it"
                    )
                case .refused where condition == .ifAbsent && (kind?.isMedia ?? false):
                    // A refused `.ifAbsent` means the file is already there,
                    // and for media that is the whole answer: a path's bytes
                    // never change, so an existing copy is either ours or a
                    // genuine clash. Without settling it the pass offers the
                    // same write every time and is refused every time — which
                    // is what two deck images did, on every pass, for ever.
                    try await settleExistingMedia(
                        at: path, ours: digest, manifest: manifest, records: &records, unnamed: &unnamed,
                        written: written.keys, recovered: &recovered, outcome: &outcome
                    )
                case .refused:
                    // Another device wrote first; the next pass plans again
                    // from what won.
                    outcome.failures.append(
                        "\(path): \(LampSyncConditionalWrite.WriteError.conflict.localizedDescription)"
                    )
                }
            } catch {
                outcome.failures.append("\(path): \(error.localizedDescription)")
            }
        }

        // Neither a server reap nor an old tombstone proves that a
        // shared local picture folder went with it.
        func needsSweep(_ path: String) -> Bool {
            guard gathered.sweptPictures != nil else { return false }
            switch LampSyncLocalDeletion.target(of: path) {
            case .writingMedia, .noteMedia: return true
            default: return false
            }
        }

        // 5. Drop what was deleted elsewhere.
        var unresolved = Set<String>()
        for path in plan.deleteLocally.sorted() where !needsSweep(path) {
            try Task.checkCancellation()
            do {
                guard unchangedSincePlanned(filesByPath[path]) else { throw ChangedDuringPass() }
                let agreed = records.record(path, in: source)?.uploadedDigest
                if let sourceLibrary = library as? any LampSyncSourceLibrary {
                    // A later inventory could date a new attachment of the
                    // same bytes. Defer if the caller gathered no inventory.
                    if gathered.sourceAttachments == nil, case .contextFile = LampSyncLocalDeletion.target(of: path) {
                        throw ChangedDuringPass()
                    }
                    try await sourceLibrary.deleteLocally(
                        path, agreedDigest: agreed, gatheredDigest: filesByPath[path]?.digest,
                        attachment: gathered.sourceAttachments?[path],
                        moduleExportAgreed: agreedModules.contains(LampExactID(path)),
                        pictureRecords: records.sources[source] ?? .init()
                    )
                } else {
                    try await library.deleteLocally(
                        path, agreedDigest: agreed, moduleExportAgreed: agreedModules.contains(LampExactID(path))
                    )
                }
                if case .module = LampSyncLocalDeletion.target(of: path) {
                    records.forgetRemovedModule(path)
                } else {
                    records.forget(path, in: source)
                }
                outcome.deletedLocally.append(path)
                gathered.didDeleteLocally?(path)
            } catch let change as ChangedDuringPass {
                unresolved.insert(path)
                outcome.changedDuringPass.append(path)
                if let message = change.unobservedArchiveMessage {
                    outcome.unobservedArchiveMessages.append(message)
                }
            } catch {
                unresolved.insert(path)
                outcome.failures.append("\(path): \(error.localizedDescription)")
            }
        }

        // What was sent is the copy named from here on.
        outcome.otherThanNamed.removeAll { written[$0] != nil }

        // 6. One update, carrying everything this pass did.
        let time = now()
        let adopt = plan.adopt
        var cancelled: Set<String> = []
        // The list of a folder both sides changed goes up a pass after it is
        // merged, and one refused goes up whenever the server takes it.
        let waiting = Set(plan.tombstone.filter { path, deletedAt in
            guard let folder = LampWritingWorkspaceLayout.contextFile(ofPath: path)?.folder else { return false }
            let list = LampWritingWorkspaceLayout.removedFilesPath(folder: folder)
            let isMerged = plan.merge[list] != nil
            return Self.waitsForItsList(
                listHeld: outcome.awaitingNamedCopy[list] != nil,
                listBehind: (isMerged || toPublish[list] != nil) && written[list] == nil,
                merged: isMerged && tookTreesIn && outcome.reconciled.contains(list), deletedAt: deletedAt, now: time
            )
        }.keys)
        outcome.deferred += waiting.sorted()
        // A folder lists no revisions, so what an earlier pass here sent, and
        // ended before the bundle said, is asked after at the update and named.
        // Only of what this pass is to sync: asking can download the file.
        var ownUnnamed: [String: (sent: String, replaced: String)] = [:]
        for (path, record) in recordsAtStart
        where written[path] == nil && settled[path] == nil && gathered.deletedLocally[path] == nil {
            guard let own = Self.unnamedWrite(record, named: manifest.entry(at: path)),
                  isPlanned(path), !outcome.withheld.contains(path), gathered.isDraftPath?(path) != true else { continue }
            ownUnnamed[path] = own
        }
        // A settle that wrote nothing names the copy at the path all the same.
        for (path, copies) in settled where copies.sending == nil {
            if let current = copies.current, let replaces = copies.replaces,
               !LampSyncConditionalWrite.namesSameRevision(current, replaces) {
                ownUnnamed[path] = (sent: current, replaced: replaces)
            }
        }
        // A listed file with no revision still keeps its tombstone, even
        // when this client skips the fallback read.
        let present = listed.found.union(listing.keys)
        var snapshot: LampSyncSettingsStore.Snapshot?
        for attempt in 0..<max(attempts, 1) {
            if attempt > 0 {
                // The contribution was prepared against a bundle that moved.
                // Hand the one there now to `receiving`, so it prepares again.
                guard let current = try await LampSyncSettingsStore.read(from: store, patience: patience) else {
                    throw LampSyncSettingsStore.StoreError.tooManyAttempts
                }
                try Task.checkCancellation()
                try await receiving(current)
            }
            do {
                snapshot = try await update(
                    adopt: adopt, tombstones: {
                        cancelled = try (gathered.cancelledRemovals?() ?? []).union(waiting)
                        return plan.tombstone.filter { !cancelled.contains($0.key) }
                    }, written: written, recovered: recovered, ownUnnamed: ownUnnamed, listing: listing,
                    present: present, supersede: plan.supersede,
                    time: time, mergingVersion: mergingVersion, patience: patience,
                    attempts: attempts, contributing: contributing
                )
                break
            } catch is PrepareAgain {
                continue
            }
        }
        guard let snapshot else { throw LampSyncSettingsStore.StoreError.tooManyAttempts }
        outcome.bundleRevision = snapshot.revision
        // Still members once the update took in what other devices did: one
        // deleted elsewhere meanwhile is not missing but gone, and the next
        // pass deletes it here.
        outcome.missing = outcome.missing.filter {
            snapshot.bundle.manifest.entry(at: $0.key)?.isMember == true
        }
        outcome.written = snapshot
        // What the manifest took, not what the plan asked for
        // (`recordsAdeletion`). A client whose deletions come from a ledger
        // rather than a queue asks for the same ones on every pass, and a
        // caller that forgets a local record, writes a file or tells somebody
        // on the strength of the ask does it on every pass too.
        //
        // Measured against the bundle this pass read. Another device
        // tombstoning the same path in between makes that a deletion this
        // pass only shares the credit for, which is the safe way to be wrong:
        // a caller may act once too often, never once too few.
        outcome.tombstoned = plan.tombstone.keys.filter {
            !cancelled.contains($0) && snapshot.bundle.manifest.recordsAdeletion(of: $0, notIn: opened.bundle.manifest)
        }.sorted()
        outcome.settled = plan.settled.filter { !cancelled.contains($0) }.sorted()
        // Only what the bundle counts, at the revision sent. Another device can
        // have deleted the file later than the time this write was given, and
        // one left pending goes up again.
        records.confirmRecorded(written.compactMapValues(\.revision).filter {
            snapshot.bundle.manifest.counts($0.key, at: $0.value)
        }, in: source)
        records.confirmNamed(by: snapshot.bundle.manifest, in: source)
        // Found there, and named now. Until the bundle says so, a deletion
        // it still carries could be of these, and would take them from here.
        for (path, found) in unnamed
        where written[path] == nil && snapshot.bundle.manifest.counts(path, at: found.revision) {
            records.recordInstall(path, in: source, revision: found.revision, digest: found.digest)
        }

        // Only now are the other copies thrown away. A pass that ended before
        // the bundle named the result would leave it naming one that is
        // nowhere. One whose file moved meanwhile, or whose name another
        // device took, is settled again from what is there.
        for (path, copies) in settled.sorted(by: { $0.key < $1.key }) {
            guard let result = copies.sending == nil ? copies.current : written[path]?.revision,
                  let versioned = store as? any LampSyncVersionedStore else { continue }
            guard snapshot.bundle.manifest.counts(path, at: result) else {
                if !outcome.otherThanNamed.contains(path) { outcome.changedDuringPass.append(path) }
                continue
            }
            outcome.otherThanNamed.removeAll { LampExactID.same($0, path) }
            do {
                // With none to resolve, this still says what is at the path.
                try await versioned.resolveVersions(of: path, keeping: result, resolving: copies.versions)
                // One that came meanwhile, which nothing else may tell of.
                if try await versioned.hasVersions(path: path) { outcome.changedDuringPass.append(path) }
            } catch {
                // What is at the path isn't known. A folder lists the revision
                // the bundle names, whatever is there. Only without one in the
                // record is the file read.
                records.sources[source]?.files[path]?.installedRevision = nil
                if case LampSyncConditionalWrite.WriteError.conflict = error {
                    outcome.changedDuringPass.append(path)
                } else {
                    outcome.failures.append("\(path): \(error.localizedDescription)")
                }
            }
        }

        // 7. Only now may the bytes go. Before the bundle named the deletion,
        //    a missing file reads as one nobody has uploaded yet.
        //    Nor where the bundle counts the file again: another device can
        //    have put the same bytes back, at the same revision, meanwhile.
        for (path, revision) in plan.reap.sorted(by: { $0.key < $1.key })
        where !cancelled.contains(path) && snapshot.bundle.manifest.entry(at: path)?.isMember != true {
            do {
                try await store.delete(path: path, condition: .ifRevision(revision))
                // Reaping the server copy says nothing about a local
                // removal refused by its owner. Keep that record for retry.
                if !unresolved.contains(path), !needsSweep(path) { records.forget(path, in: source) }
                outcome.reaped.append(path)
                // A deletion queued here whose file is now gone has nothing
                // left to do; the model's pass drops it the same way.
                if deletedLocally[path] != nil, !outcome.settled.contains(path) {
                    outcome.settled.append(path)
                }
            } catch {
                outcome.failures.append("\(path): \(error.localizedDescription)")
            }
        }

        // A reader's removal can be settled with nothing left to reap.
        // A newer server copy can also settle it by coming back instead.
        for path in Set(outcome.tombstoned).union(outcome.settled) {
            guard case .module = LampSyncLocalDeletion.target(of: path),
                  snapshot.bundle.manifest.entry(at: path)?.isMember != true else { continue }
            // One here now came from elsewhere, and is still that server's.
            if held.contains(path) { records.forget(path, in: source) } else { records.forgetRemovedModule(path) }
        }

        // The bundle is committed. If cancellation interrupts the check,
        // the next sweep can confirm absence and settle this source's record.
        if let absent = try? gathered.sweptPictures?() {
            let cleared = absent.filter {
                isPlanned($0) && !cancelled.contains($0) && snapshot.bundle.manifest.entry(at: $0)?.isMember != true
            }
            for path in cleared { records.forget(path, in: source) }
            outcome.deletionsNotCarriedOut.removeAll(where: cleared.contains)
        }

        // Keep reporting unclaimed deletions while the reap can still
        // need the record for a retry. At the end of that window forget
        // untouched records even for pictures still on disk, or a stale
        // record repeats the report every pass and hides the next real one.
        // Forgetting neither fetches nor deletes files, and a later folder
        // sweep needs only the owner's ledger.
        let now = self.now()
        let actedOn = unresolved.union(outcome.reaped)
            .union(outcome.deferred)
            .union(outcome.settled)
            .union(outcome.tombstoned)
            .union(outcome.installed)
            .union(outcome.deletedLocally)
        // A restored member still needs its baseline. A refusal protects
        // every spelling even though the report matches paths exactly.
        for path in outcome.deletionsNotCarriedOut where !actedOn.contains(path) && !cancelled.contains(path) {
            guard let deletedAt = manifest.entry(at: path)?.deletedAt,
                  now - deletedAt >= Self.reapRetryWindow,
                  !refusedSpellings.contains(folded(path)),
                  snapshot.bundle.manifest.entry(at: path)?.isMember != true
            else { continue }
            records.forget(path, in: source)
        }

        return outcome
    }

    /// A file whose other copies this pass took in.
    private struct SettledCopies {
        /// The copy at the path. Nil where there is none.
        var current: String?
        /// The versions to resolve once the bundle names the result.
        var versions: Set<String> = []
        /// Every copy read, and once it's settled, those taken in.
        var read: Set<String> = []
        /// What to write over the copy at the path. Nil where it lacks nothing.
        var sending: URL?
        /// The revision the result takes the place of in the manifest.
        var replaces: String?
    }

    /// The revision of the copy at a path, where iCloud may keep versions of
    /// it. An ordinary read refuses those, as no single copy is the file.
    private func revisionBesideVersions(_ path: String) async throws -> String? {
        guard let versioned = store as? any LampSyncVersionedStore else { return try await store.revision(path: path) }
        return try await LampSyncScratchFile.with { scratch in
            let (current, versions) = try await versioned.readWithVersions(path: path, into: scratch)
            for version in versions { try? FileManager.default.removeItem(at: version.url) }
            return current?.revision
        }
    }

    /// The members with other copies in a folder, and the file beside each
    /// that may hold the bytes the manifest names for it. Nothing is read.
    private func copiesToSettle(
        _ versioned: Set<String>, listing: [String: String], manifest: LampSyncLibraryManifest,
        isPlanned: (String) -> Bool, isHeldHere: (String) -> Bool
    ) -> [(path: String, beside: String?)] {
        guard store is any LampSyncVersionedStore else { return [] }
        let listed = Dictionary(grouping: listing.keys.filter(LampSyncFileCopies.mayBeSettled).sorted()) { listing[$0] }
        return manifest.members.filter { LampSyncFileCopies.mayBeSettled($0.path) }.compactMap { entry in
            let path = entry.path
            guard isPlanned(path), LampSyncFileCopies.isNamedByDigest(entry) else { return nil }
            let beside = entry.revision.flatMap { named in
                listed[named]?.first {
                    !LampExactID.same($0, path) && LampSyncFilePlan.folder(of: $0) == LampSyncFilePlan.folder(of: path)
                        && LampSyncFileCopies.mayBeTheNamed(listed: listing[$0], named: named, isHeldHere: isHeldHere($0))
                }
            }
            return versioned.contains(path) || beside != nil ? (path, beside) : nil
        }
    }

    /// Thrown where a copy has something in it that isn't here now that it
    /// has been taken in.
    private struct LeftSomethingOut: LocalizedError {
        var errorDescription: String? {
            "the sync folder has another copy of it, with something in it this device can’t take in, so both are left as they are"
        }
    }

    /// Takes in every copy of the file, and says what is left to do. Nil
    /// leaves the file to the plan: it has no copies to settle, or is of a
    /// kind that can't be. Where a copy can't be read or taken in whole,
    /// nothing is to be sent or resolved and the next pass tries again.
    private func settleCopies(
        of path: String, beside: String?, manifest: LampSyncLibraryManifest,
        planned: LampSyncLocalFile?, records: inout LampSyncFileRecords,
        sending scratchFolders: inout LampSyncScratchFolders, outcome: inout Outcome
    ) async -> SettledCopies? {
        guard let versioned = store as? any LampSyncVersionedStore, let entry = manifest.entry(at: path) else { return nil }
        let named = entry.revision
        var settled = SettledCopies()
        var tookSomethingIn = false
        do {
            guard try await library.settlesCopies(of: path) else { return nil }
            let folder = try scratchFolders.folder()
            let (current, versions) = try await versioned.readWithVersions(path: path, into: folder.appendingPathComponent("current"))
            defer { for version in versions { try? FileManager.default.removeItem(at: version.url) } }
            settled.current = current?.revision
            var others = versions
            if let beside, let named,
               !([current].compactMap(\.self) + versions).contains(where: { LampSyncConditionalWrite.namesSameRevision($0.revision, named) }),
               let file = try await store.read(path: beside, into: folder.appendingPathComponent("beside")),
               LampSyncConditionalWrite.namesSameRevision(file.revision, named) {
                others.append(file)
            }
            settled.read = Set(([current].compactMap(\.self) + others).compactMap(\.revision))
            // Nor is a person's own duplicate of a healthy file a copy to
            // settle, however many passes find it.
            guard !others.isEmpty || current == nil else { return nil }
            func isLive(_ file: LampSyncDownloadedFile) -> Bool {
                file.revision.map {
                    !LampSyncFileCopies.isTheDeleted($0, deleted: entry.deletedRevision, named: named)
                } == true
            }
            // With nothing at the path, or only what was deleted, another copy
            // is what goes there.
            let atThePath = current.flatMap { isLive($0) ? $0 : nil }
            guard var last = atThePath ?? others.last(where: isLive), let lastRevision = last.revision else {
                // Only what was deleted, in several copies. None is the file,
                // and the plan would take it for one.
                if !versions.isEmpty { throw LampSyncDirectoryStore.StoreError.unresolvedVersions(path) }
                return nil
            }
            if atThePath == nil {
                // A version's own copy goes when this is done.
                let kept = folder.appendingPathComponent("last")
                try FileManager.default.copyItem(at: last.url, to: kept)
                last = LampSyncDownloadedFile(url: kept, revision: lastRevision)
            }
            guard unchangedSincePlanned(planned) else { throw ChangedDuringPass() }

            var answer: String?, export: LampSyncKeptExport?
            // Each copy has to go in whole. Once something changes here, no
            // later answer can be told from one that took it into account.
            func takeIn(_ file: LampSyncDownloadedFile) async throws -> LampSyncFileCopies.Step {
                try Task.checkCancellation()
                tookSomethingIn = true
                answer = try await library.takeInCopy(
                    path, from: file.url, agreedDigest: records.record(path, in: source)?.uploadedDigest
                )
                export = try await library.keptOverInstall(path)
                let tookInEverything = try await library.tookInEverything(at: path)
                let step = LampSyncFileCopies.step(
                    tookInEverything: tookInEverything, holdsMore: export != nil, answered: answer != nil
                )
                if step == .leave { throw tookInEverything ? ChangedDuringPass() as any Error : LeftSomethingOut() }
                return step
            }
            func takes(_ revision: String) -> Bool {
                LampSyncFileCopies.takes(revision, current: lastRevision, deleted: entry.deletedRevision, named: named)
            }
            others = others.filter { $0.revision.map(takes) == true }.sorted { ($0.revision ?? "") < ($1.revision ?? "") }
            // All of them first, or one could change what is only here and a
            // later one then stop the settle.
            for copy in others + [last] {
                guard try await library.canTakeInWhole(copyOf: path, at: copy.url) else { throw LeftSomethingOut() }
            }
            // One like the copy at the path too, which may be written over.
            try await library.keep(copies: versions, of: path)
            var taken = Set<String>()
            for other in others {
                guard let revision = other.revision, !taken.contains(revision) else { continue }
                _ = try await takeIn(other)
                taken.insert(revision)
            }
            let step = try await takeIn(last)
            taken.insert(lastRevision)
            // Resolving throws a version away, so each is here for a reason:
            // it was taken in, or it is one that needn't be.
            settled.versions = Set(versions.compactMap(\.revision).filter { taken.contains($0) || !takes($0) })
            settled.read = taken
            settled.replaces = LampSyncFileCopies.replaces(
                named: named, current: settled.current, read: taken,
                had: named.map { records.sources[source]?.had($0, at: path) == true } ?? false
            )

            if step == .send {
                // Sent whatever was offered before. An offer this device
                // remembers can be in no copy but the one about to be resolved.
                records.recordInstall(
                    path, in: source, revision: atThePath?.revision, digest: try LampSyncContentRevision.digest(forFileAt: last.url)
                )
                records.rememberOffers(export?.offers ?? [:], at: path, in: source)
                settled.sending = export?.file
                outcome.reconciled.append(path)
            } else {
                records.recordInstall(path, in: source, revision: atThePath?.revision, digest: answer)
                if atThePath == nil { settled.sending = last.url }
                outcome.installed.append(path)
            }
            if isOtherThanNamed(path, revision: settled.current, in: manifest),
               LampSyncConditionalWrite.namesSameRevision(settled.replaces, settled.current) {
                outcome.otherThanNamed.append(path)
            }
            return settled
        } catch is ChangedDuringPass {
            outcome.changedDuringPass.append(path)
        } catch is CancellationError {
            // The pass stops at its next step.
        } catch {
            outcome.failures.append("\(path): \(error.localizedDescription)")
        }
        // An open screen may not show what came before it stopped.
        if tookSomethingIn { outcome.heldMerges[path] = settled.read.sorted().joined(separator: " ") }
        return SettledCopies()
    }

    /// Resolves a file's versions where each has the very bytes at the path.
    /// Where one hasn't, or can't be read, the plan meets it and says so.
    private func resolveRepeats(of path: String) async {
        guard let versioned = store as? any LampSyncVersionedStore else { return }
        try? await LampSyncScratchFile.with { scratch in
            let (current, versions) = try await versioned.readWithVersions(path: path, into: scratch)
            for version in versions { try? FileManager.default.removeItem(at: version.url) }
            guard let kept = current?.revision, !versions.isEmpty,
                  versions.allSatisfy({ LampSyncConditionalWrite.namesSameRevision($0.revision, kept) }) else { return }
            try await versioned.resolveVersions(of: path, keeping: kept, resolving: [kept])
        }
    }

    /// The pass's one bundle update: this client's contribution, then every
    /// write, adoption and tombstone the pass made, then pruning.
    private func update(
        adopt: [String: String],
        tombstones: () throws -> [String: Int64],
        written: [String: (revision: String?, previous: String?)],
        recovered: [String: String?],
        ownUnnamed: [String: (sent: String, replaced: String)],
        listing: [String: String],
        present: Set<String>,
        supersede: [String: Int64],
        time: Int64,
        mergingVersion: ((inout LampSyncSettingsBundle, LampSyncSettingsStore.Version) throws -> Void)?,
        patience: LampSyncConditionalWrite.Patience,
        attempts: Int,
        contributing: (inout LampSyncSettingsBundle) throws -> Void
    ) async throws -> LampSyncSettingsStore.Snapshot {
        try await LampSyncSettingsStore.update(
            in: store,
            attempts: attempts,
            patience: patience,
            mergingVersion: mergingVersion
        ) { bundle in
            try contributing(&bundle)
            // A copy that survived a tombstone is recorded after it, however
            // far ahead the deleting device's clock ran.
            // (`Verification/SyncMerge.lean`: `aWriteSupersedesATombstoneFromAFastClock`.)
            for (path, write) in written {
                bundle.manifest = try bundle.manifest.recordingWrite(
                    path, revision: write.revision, replacing: write.previous,
                    at: supersede[path].map { max(time, $0 + 1) } ?? time
                )
            }
            // Looked at again each time. Another device can have put its own
            // there since, and then the one named would be nowhere.
            for (path, own) in ownUnnamed.sorted(by: { $0.key < $1.key }) {
                let found = try? await revisionBesideVersions(path)
                try Task.checkCancellation()
                guard LampSyncConditionalWrite.namesSameRevision(found, own.sent) else { continue }
                bundle.manifest = try bundle.manifest.naming(path, sent: own.sent, over: own.replaced, at: time)
            }
            // Checked again against the bundle this attempt merges into, not
            // only the one the pass read: two passes at once on a server that
            // ignores case can each recover one file under its own spelling,
            // and the second to land would name it twice. Sorted, so one of
            // two spellings recovered by this pass is named, not both.
            // Found by Codex.
            for (path, revision) in recovered.sorted(by: { $0.key < $1.key })
            where Self.recoversMembership(of: path, manifest: bundle.manifest, written: [String]()) {
                bundle.manifest = try bundle.manifest.recordingWrite(
                    path, revision: revision, replacing: nil,
                    at: supersede[path].map { max(time, $0 + 1) } ?? time
                )
            }
            for (path, revision) in adopt where written[path] == nil && recovered[path] == nil {
                bundle.manifest = try bundle.manifest.adopting(path, revision: revision, at: time)
            }
            // Recheck on every attempt, including a retry after a competing write.
            for (path, deletedAt) in try tombstones() {
                bundle.manifest = try bundle.manifest.removing(
                    path, at: deletedAt, revision: listing[path]
                )
            }
            // Old enough to forget, and gone from the server. `present` is
            // the **whole** listing, never a filtered one: a tombstone whose
            // file is still waiting to be reaped must be kept, or the next
            // pass finds a file no manifest knows and adopts the deletion
            // back into the library. ios-92 hit exactly that on the phone by
            // pruning against a listing it had filtered for planning.
            bundle.manifest = bundle.manifest.pruned(
                now: time, present: present
            )
        }
    }

    /// Downloads everything the plan says both sides changed, and merges what
    /// is genuinely different.
    ///
    /// A file whose downloaded bytes are the ones this client already holds
    /// needs neither merging nor installing — it is only *recorded*, as
    /// having been uploaded from here at the server's revision, which is the
    /// plain truth about it: these bytes, that revision. Without that, a pass
    /// with no records to go on treats every file as changed on both sides
    /// and reinstalls the whole library, module by module, having just
    /// proved each one identical. It also leaves nothing recorded, so the
    /// next pass does it again.
    ///
    /// The comparison is of real downloaded bytes, not an assumption that
    /// two clients encode alike. That distinction is the whole reason this
    /// is safe where seeding records from a guess would not be.
    /// What to do about a file that would not go up because one is already
    /// there, at a path whose bytes never change.
    ///
    /// Reading it is the only way to tell the two cases apart. If it is the
    /// same file, it is this pass's write as surely as one it made
    /// (`settleByBytes`): this client records it, and the path is finished
    /// with. If it is a different file, that is a real clash at an immutable
    /// path: reported, never overwritten, because the other copy is as much
    /// somebody's as this one.
    ///
    /// The same file the bundle does not name is named, as a write of this
    /// pass's (`recoversMembership`): a copy an earlier pass sent before its
    /// bundle write failed was never a member otherwise, since media is
    /// never listed, so nothing adopted it, no other device fetched it, and
    /// this one read it back in full on every pass. Found by the Mac's
    /// session.
    private func settleExistingMedia(
        at path: String,
        ours digest: String,
        manifest: LampSyncLibraryManifest,
        records: inout LampSyncFileRecords,
        unnamed: inout [String: Found],
        written: some Sequence<String>,
        recovered: inout [String: String?],
        outcome: inout Outcome
    ) async throws {
        try await LampSyncScratchFile.with { scratch in
            guard let theirs = try await store.read(path: path, into: scratch) else {
                // Gone between the refusal and now. The next pass sends it.
                outcome.changedDuringPass.append(path)
                return
            }
            guard try LampSyncContentRevision.digest(forFileAt: theirs.url) == digest else {
                outcome.failures.append(
                    "\(path): \(Self.aDifferentFileIsThere)"
                )
                return
            }
            recordFound(.init(revision: theirs.revision, digest: digest), at: path, manifest: manifest,
                        records: &records, unnamed: &unnamed)
            if Self.recoversMembership(of: path, manifest: manifest, written: Array(written) + recovered.keys) {
                recovered[path] = theirs.revision
            }
            outcome.alreadyInStep.append(path)
        }
    }

    /// A copy found on the server with what is held here in it.
    private struct Found {
        let revision: String?
        let digest: String?
    }

    /// Records one. Where the bundle doesn't count the file yet it is kept as
    /// a send is, `unnamed` until the pass's own bundle is written: a deletion
    /// there can be of that very copy, and would take what is here if the
    /// pass ended first. With no revision there is nothing to keep till then.
    private func recordFound(
        _ found: Found, at path: String, manifest: LampSyncLibraryManifest,
        records: inout LampSyncFileRecords, unnamed: inout [String: Found]
    ) {
        if manifest.entry(at: path)?.isMember == true, let digest = found.digest {
            records.recordUpload(path, in: source, digest: digest, revision: found.revision)
            records.confirmRecorded(found.revision.map { [path: $0] } ?? [:], in: source)
            return
        }
        unnamed[path] = found
        if let revision = found.revision, let digest = found.digest {
            records.recordUpload(path, in: source, digest: digest, revision: revision)
        }
    }

    /// Whether a picture found already on the server, the same as this
    /// client's, is named in the bundle as this pass's write.
    ///
    /// Not where the bundle names it already: its stamp is left as it is. A
    /// server whose reads of media name no revision leaves this client none
    /// to record, so the same upload is offered, refused and settled on
    /// every pass, and naming it each time moved its stamp and wrote the
    /// bundle for nothing. Found by Codex.
    ///
    /// Nor where the bundle names another spelling of it, or this pass has
    /// written one, differing only as the pass folds paths (`folded`): on a
    /// server that ignores case the refused write and the read both met that
    /// other file, and naming this spelling too would give a fresh client
    /// two members it may take neither of (`decisions/0013`). Found by Codex.
    ///
    /// Nor where the bundle holds a deletion of another spelling: that file,
    /// a deck image whose reap failed say, was deleted, and the bytes this
    /// client offers under its own spelling are those deleted bytes, which
    /// must not come back as a new member. Found by Codex. A deletion of
    /// this very spelling does not stop it: the plan asks to send a file
    /// over its own tombstone only to supersede it, with a copy saved since.
    static func recoversMembership(
        of path: String, manifest: LampSyncLibraryManifest, written: some Sequence<String>
    ) -> Bool {
        guard manifest.entry(at: path)?.isMember != true else { return false }
        let spelling = folded(path)
        let others = Array(manifest.paths) + Array(written)
        return !others.contains { $0 != path && folded($0) == spelling }
    }

    /// What the person can do about a deck the server has under two spellings.
    package static let twoSpellingsWayOut = "Where its newest version is, export it, delete it, let Lamp sync, then "
        + "import it. That deletes the versions on your other devices, so export any you want from those first."

    /// A path as the pass compares spellings: composed, and lowercased, as a
    /// case- and normalization-insensitive server or volume sees it.
    package static func folded(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }

    // A local copy is acted on — installed over or deleted — only while
    // it is still the one the plan saw, as a write to the server is
    // conditioned on the revision it read. The person may have changed it
    // since; the next pass then sees both sides changed and merges, or
    // sees a save after the deletion and keeps it. An independent module's
    // archive is live, so a failed read can mean the user removed it.
    // A collection can still merge after its exported snapshot is gone.
    // (`Verification/SyncMerge.lean`: `anEditDuringAPassSurvives`.)
    private func unchangedSincePlanned(_ planned: LampSyncLocalFile?) -> Bool {
        guard let planned else { return true }
        guard let now = try? LampSyncContentRevision.digest(forFileAt: planned.url) else {
            return !library.reconcilesIndependently(planned.path)
        }
        return now == planned.digest
    }

    private func reconcile(
        _ paths: [String],
        local: [String: LampSyncLocalFile],
        gathered: Gathered, listing: [String: String], manifest: LampSyncLibraryManifest,
        records: inout LampSyncFileRecords,
        unnamed: inout [String: Found],
        asCompared: inout Set<String>,
        toSendBack: inout [String: URL],
        staged: inout [(path: String, revision: String?, digest: String?)],
        outcome: inout Outcome
    ) async throws -> (republish: [String: URL], fetchedRevisions: [String: String]) {
        var downloaded: [String: URL] = [:]
        var digests: [String: String] = [:]
        var fetchedRevisions: [String: String] = [:]
        // Every copy fetched for the merge, in one scratch folder that goes
        // when this returns: the library merges them all at once, so each
        // has to be there until the last is fetched and the merge is done.
        // In a folder, not each at a scratch name of its own, because a
        // store may keep the date of the copy it read, and the phone's
        // launch sweep removes a scratch file dated before the launch
        // (`LampSyncScratchFile`).
        let scratch = try LampSyncScratchFile.folder()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var unchanged: [String] = []
        var ahead: [String: URL] = [:]
        // Apart from the server's, and it can't be told whether the copy
        // there is the one that was deleted.
        func isUnderAnUnnamedDeletion(_ path: String) -> Bool {
            gathered.apart.contains(path) && manifest.entry(at: path)?.namesACopy == false
        }
        for (index, path) in paths.enumerated() {
            let url = scratch.appendingPathComponent("\(index)")
            guard let file = try await store.read(path: path, into: url) else {
                // Gone since it was listed, as where iCloud is replacing it.
                // Said here, or a group that then fails would say nothing of it.
                if !outcome.changedDuringPass.contains(path) { outcome.changedDuringPass.append(path) }
                continue
            }
            let incoming = gathered.incomingRevision(path, received: file.revision, listed: listing[path])
            if gathered.withholds(path, revision: incoming) {
                outcome.withheld.insert(path)
                continue
            }
            if let revision = file.revision { fetchedRevisions[path] = revision }
            if isOtherThanNamed(path, revision: file.revision, in: manifest) { outcome.otherThanNamed.append(path) }
            let fetched = try? LampSyncContentRevision.digest(forFileAt: file.url)
            // Check the live archive after the fetch, before recording
            // agreement, offering it for upload or replacing it.
            if library.reconcilesIndependently(path), !unchangedSincePlanned(local[path]) {
                outcome.changedDuringPass.append(path)
                continue
            }
            let record = records.record(path, in: source)
            switch Self.fetchedForMerge(
                fetched: fetched, held: local[path]?.digest,
                lastUpload: record?.uploadedDigest, unanswered: record?.unanswered ?? [],
                repeatsUnmerged: gathered.repeatsUnmergedRows?(path) == true
            ) {
            case .inStep:
                guard let held = local[path] else { continue }
                if isUnderAnUnnamedDeletion(path) {
                    // Not this device's copy until it is sent from here.
                    ahead[path] = held.url
                    asCompared.insert(path)
                    continue
                }
                recordFound(.init(revision: file.revision, digest: held.digest), at: path, manifest: manifest,
                            records: &records, unnamed: &unnamed)
                unchanged.append(path)
            case .ours:
                // The server holds what this client sent, so only this side
                // changed: its copy goes up as it is, under the revision
                // fetched, and nothing is merged.
                if let held = local[path] {
                    ahead[path] = held.url
                    if isUnderAnUnnamedDeletion(path) { asCompared.insert(path) }
                }
            case .merge:
                // A later write has its own date. Never use the opening
                // manifest's date to replace a different revision.
                if let expected = gathered.preferredOver[LampExactID(path)],
                   LampSyncConditionalWrite.namesSameRevision(file.revision, expected),
                   let held = local[path], try gathered.givesWay?(path, file.url) ?? true {
                    ahead[path] = held.url
                    outcome.keptLocal.append(path)
                    outcome.reconciled.append(path)
                    continue
                }
                if gathered.replacedWhole.contains(path), isUnderAnUnnamedDeletion(path) {
                    outcome.failures.append("\(path): \(Self.aDifferentFileIsThere)")
                    continue
                }
                gathered.takingTheirs?(path, file.revision)
                downloaded[path] = file.url
                digests[path] = fetched
            }
        }
        outcome.alreadyInStep.append(contentsOf: unchanged)
        guard !downloaded.isEmpty else { return (ahead, fetchedRevisions) }
        // One that can't be kept isn't sent, and the next pass compares it
        // again. Nor is one that came without its revision: the one listed
        // can be of another copy.
        for (path, file) in downloaded where isUnderAnUnnamedDeletion(path) && fetchedRevisions[path] != nil {
            guard let folder = try? LampSyncScratchFile.folder() else { continue }
            toSendBack[path] = folder.appendingPathComponent("body")
            try? FileManager.default.copyItem(at: file, to: folder.appendingPathComponent("body"))
        }
        // A merge always has a local copy. Withholding a failed merge
        // would also hide its pending edits from every following pass. A
        // deck's file here can be another deck's, though, whose edits must
        // not go up over the one that failed.
        let republish: [String: URL]
        do {
            republish = try await library.reconcile(downloaded)
        } catch is ChangedDuringPass where downloaded.keys.allSatisfy({ LampSyncFolderLayout.kind(of: $0) == .deck }) {
            outcome.changedDuringPass.append(contentsOf: downloaded.keys)
            return (ahead, fetchedRevisions)
        } catch {
            for path in downloaded.keys where LampSyncFolderLayout.kind(of: path) == .deck {
                guard let incoming = fetchedRevisions[path] ?? listing[path] else { continue }
                outcome.failedInstalls.append((path, incoming, error))
            }
            throw error
        }
        // Recorded only once the merge is in. Recorded before it, a merge
        // that failed left the records naming the server's copy as taken
        // over a copy here that never took it, and the next pass sent this
        // client's copy over the other device's edit as a change of its own.
        // A file of a tree taken in together is only staged by the merge, and
        // is recorded with the rest of the tree once that is in (step 3).
        for path in downloaded.keys {
            let takenTogether = LampSyncFolderLayout.kind(of: path)?.isTakenInTogether == true
            if Self.recordsMergedInstall(takenTogether: takenTogether, reconciled: true, treeIn: false) {
                if gathered.apart.contains(path) {
                    recordFound(.init(revision: fetchedRevisions[path], digest: digests[path]), at: path, manifest: manifest,
                                records: &records, unnamed: &unnamed)
                    continue
                }
                records.recordInstall(path, in: source, revision: fetchedRevisions[path], digest: digests[path])
            } else {
                staged.append((path, fetchedRevisions[path], digests[path]))
            }
        }
        outcome.reconciled.append(contentsOf: downloaded.keys)
        return (republish.merging(ahead) { merged, _ in merged }, fetchedRevisions)
    }

    private static let aDifferentFileIsThere = "a different file is already there, so this one was not sent"

    /// Whether a merged path's install is recorded: only once the library
    /// has merged it, and for a file of a tree taken in together, once the
    /// tree is in. (`Verification/SyncMerge.lean`: `mergedRecord`.)
    static func recordsMergedInstall(takenTogether: Bool, reconciled: Bool, treeIn: Bool) -> Bool {
        reconciled && (!takenTogether || treeIn)
    }

    /// A queued deletion of a writing document, a writing's marks or a notes
    /// or writing module covers the copy this client took or sent while
    /// deleting it. A rescue queues its marks before the pass that rescued
    /// them has recorded sending them.
    /// Advance past that write only while the path is absent here and the
    /// listing shows no different revision. Other kinds can keep a ledger
    /// entry even after re-creation (`queuedDeletionStamp`).
    static func queuedDeletionTime(
        kind: LampSyncFileKind?, deletedAt: Int64, held: Bool,
        entry: LampSyncLibraryManifest.Entry?, recorded: String?, listed: String?
    ) -> Int64 {
        guard kind == .writingDocument || kind == .writingReview
                || kind == .module(.notes) || kind == .module(.devotionals),
              !held, let entry, entry.isMember,
              let written = entry.presentSince, let revision = entry.revision, let recorded,
              LampSyncConditionalWrite.namesSameRevision(revision, recorded),
              listed.map({ LampSyncConditionalWrite.namesSameRevision($0, revision) }) ?? true
        else { return deletedAt }
        return max(deletedAt, written == .max ? written : written + 1)
    }

    public struct ChangedDuringPass: LocalizedError {
        fileprivate let unobservedArchiveMessage: String?

        public init() {
            unobservedArchiveMessage = nil
        }

        package init(unobservedModuleID: String) {
            unobservedArchiveMessage = "Sync did not see the installed archive for “\(unobservedModuleID)”. Lamp will check it again."
        }

        public var errorDescription: String? {
            unobservedArchiveMessage ?? "A source changed during sync. Lamp will check it again."
        }
    }

    /// Whether a queued deletion is left out of this pass: where the pass
    /// asked the server for its file's revision and the ask failed, or came
    /// back with no revision while the copy this client deleted is one the
    /// manifest's deletion does not cover (`recordCovered` false), so that
    /// whether it still stands is what was asked. Unasked, the deletion is
    /// planned on what the manifest says; answered, on the answer.
    /// (`Verification/SyncMerge.lean`: `defersDeletion`.)
    static func defersDeletion(asked: Bool, threw: Bool, hasRevision: Bool, recordCovered: Bool) -> Bool {
        asked && (threw || (!hasRevision && !recordCovered))
    }

    /// Whether a removed source's deletion waits a pass for its folder's list
    /// of removed files (`listBehind`: this client's has still to go up).
    /// The list is what says that a person removed the source. Told without
    /// it, another device takes the deletion for one made in clearing up and
    /// sends the source again.
    ///
    /// One just `merged` goes up next. One the server won't take is waited
    /// for a day from the removal, and then the deletion goes without it: the
    /// source may come back once, where it would otherwise never go. Nor does
    /// one wait that a fast clock dated further ahead than that.
    ///
    /// A list that is `listHeld`, itself waiting for a named copy, hasn't been
    /// refused, however old the removal is. That wait ends by itself.
    /// (`Verification/SyncMerge.lean`: `waitsForItsList`.)
    static func waitsForItsList(listHeld: Bool, listBehind: Bool, merged: Bool, deletedAt: Int64, now: Int64) -> Bool {
        if listHeld { return true }
        guard listBehind else { return false }
        return merged || deletedAt.distance(to: now).magnitude < UInt(Self.listWait)
    }

    /// How long a removal waits for a list the server won't take: a day, in
    /// milliseconds.
    static let listWait: Int64 = 24 * 60 * 60 * 1_000

    /// How long a file waits for the copy the manifest names: a day, in
    /// milliseconds. A copy that is lost can't be told from one that is late,
    /// so then the file goes up without it.
    static let namedCopyWait: Int64 = 24 * 60 * 60 * 1_000

    /// How much longer once it is first to go up: until the first retry, in
    /// milliseconds.
    static let namedCopyGrace = Int64(LampSyncFilePlan.firstRetryInterval * 1_000)

    /// Whether a folder gave, as `revision`, another copy than the manifest
    /// names. Told only of a copy named by a digest, and never of media.
    private func isOtherThanNamed(_ path: String, revision: String?, in manifest: LampSyncLibraryManifest) -> Bool {
        guard store is any LampSyncVersionedStore, LampSyncFolderLayout.kind(of: path)?.isMedia == false,
              let revision, let entry = manifest.entry(at: path), entry.isMember, let named = entry.revision,
              LampSyncDirectoryStore.isRevision(named) else { return false }
        return !LampSyncConditionalWrite.namesSameRevision(revision, named)
    }

    /// The files of `publishing` to leave for a later pass, because the folder
    /// hasn't the copy the manifest names, and when each one's wait began.
    ///
    /// iCloud fills a folder file by file, and the bundle can come before a
    /// file it names. What is there then is older, and sent over it this
    /// device's copy would be named in place of one it never saw. The folder
    /// is asked nothing, since no answer tells a copy that is late from one
    /// that is lost. A server has the files its bundle names, and isn't
    /// waited for.
    ///
    /// This also brings up to date what the records keep of named copies, so
    /// that none outlives its name in the manifest.
    ///
    /// The records as they were `atStart` say what was here before, since
    /// what this pass took is over it already, and so do the copies it `read`
    /// to settle a file, and those of `copiesHad`. Once the records no longer
    /// say it, it is kept apart, or a copy put back over the named one would be
    /// waited on.
    private func waitForNamedCopies(
        _ publishing: [String: LampSyncWriteCondition], manifest: LampSyncLibraryManifest,
        atStart: [String: LampSyncFileRecords.Record], read: [String: Set<String>] = [:],
        records: inout LampSyncFileRecords, now: Int64
    ) -> [String: Int64] {
        guard store is any LampSyncVersionedStore else { return [:] }
        let kept = records.sources[source]?.namedCopies ?? [:], files = records.sources[source]?.files ?? [:]
        let past = records.sources[source]?.copiesHad ?? [:]
        let movedOn = atStart.lazy.filter { files[$0.key] != $0.value }.map(\.key)
        var copies: [String: LampSyncFileRecords.NamedCopy] = [:], waits: [String: Int64] = [:]
        var copiesHad: [String: [String]] = [:]
        for path in Set(kept.keys).union(past.keys).union(publishing.keys).union(movedOn).union(read.keys) {
            guard LampSyncFolderLayout.kind(of: path)?.isMedia == false,
                  let entry = manifest.entry(at: path), entry.isMember, let named = entry.revision,
                  LampSyncDirectoryStore.isRevision(named) else { continue }
            let record = files[path], recordHasIt = record?.has(named) == true
            // After a settle all are kept, and after a send, as the bundle
            // hasn't named the result yet.
            let isSettled = recordHasIt && read[path]?.isEmpty != false
                && record?.pendingRevision.map { LampSyncConditionalWrite.namesSameRevision($0, named) } != false
            let here = Set(past[path] ?? []).union(read[path] ?? []).filter {
                !isSettled || LampSyncConditionalWrite.namesSameRevision($0, named)
            }
            if !here.isEmpty { copiesHad[path] = here.sorted() }
            if recordHasIt {
                // The send takes the place of all that says it was here.
                if publishing[path] != nil, !LampSyncConditionalWrite.namesSameRevision(record?.installedRevision, named) {
                    copies[path] = .init(revision: named, since: nil)
                }
                continue
            }
            let had = atStart[path]?.has(named) == true
                || here.contains { LampSyncConditionalWrite.namesSameRevision($0, named) }
            let isKept = LampSyncConditionalWrite.namesSameRevision(kept[path]?.revision, named)
            guard publishing[path] != nil || had || isKept else { continue }
            let copy = LampSyncFileRecords.NamedCopy.next(
                kept[path], named: named, over: publishing[path]?.revision, had: had, now: now
            )
            copies[path] = copy
            if publishing[path] != nil { waits[path] = copy.since }
        }
        if copies != kept { records.sources[source, default: .init()].namedCopies = copies.isEmpty ? nil : copies }
        if copiesHad != past { records.sources[source, default: .init()].copiesHad = copiesHad.isEmpty ? nil : copiesHad }
        return waits
    }

    /// What the manifest says of a path, as `asksForRevision` reads it.
    enum ProbeEntry: Equatable { case none, member, deletion }

    /// Whether the pass asks the server for a path's revision itself.
    /// Listings reach the listed kinds, the caller asks for the manifest's
    /// unlisted members, and media never changes at a path. Besides those, an
    /// unlisted file held here that the manifest does not name; and a
    /// deletion's file while the deletion is `young`, which a reap that
    /// failed leaves, whichever client asks: the one that deleted it may
    /// keep no record once the deletion is queued. Neither where another
    /// spelling could answer for it on a server that folds case. Never for a
    /// kind this client does not sync (`planned`): it would be neither
    /// planned nor reaped here, and asking a folder provider opens the file.
    /// (`Verification/SyncMerge.lean`: `asksRevision`.)
    static func asksForRevision(
        planned: Bool, listedKind: Bool, media: Bool, inListing: Bool, entry: ProbeEntry,
        held: Bool, otherSpelling: Bool, young: Bool
    ) -> Bool {
        if !planned || listedKind || media || inListing { return false }
        switch entry {
        case .none: return held && !otherSpelling
        case .member: return false
        case .deletion: return young && !otherSpelling
        }
    }

    /// How long a deletion's file is asked about again for, so a reap that
    /// failed is retried: a fortnight, in milliseconds.
    public static let reapRetryWindow: Int64 = 14 * 24 * 60 * 60 * 1_000

    /// This client's own write that no bundle has named, and the revision it
    /// replaced, where the bundle still names that one. Only a revision that
    /// is the digest of what was sent, as a folder's is, says the copy there
    /// is that write. (`Verification/SyncMerge.lean`: `ownWriteIsUnnamed`.)
    static func unnamedWrite(
        _ record: LampSyncFileRecords.Record, named entry: LampSyncLibraryManifest.Entry?
    ) -> (sent: String, replaced: String)? {
        guard let sent = record.pendingRevision, let replaced = record.installedRevision,
              record.uploadedDigest.map(LampSyncDirectoryStore.revision(forDigest:)) == sent,
              let entry, entry.isMember, LampSyncConditionalWrite.namesSameRevision(entry.revision, replaced),
              !LampSyncConditionalWrite.namesSameRevision(sent, replaced) else { return nil }
        return (sent, replaced)
    }

    enum FetchedForMerge: Equatable {
        /// The server's copy is the one held here.
        case inStep
        /// The server's copy is what this client last uploaded, or sent
        /// without hearing of it: nobody has changed it since, and the copy
        /// here is ahead of it.
        case ours
        case merge
    }

    /// What a file both sides were planned to have changed turns out to be,
    /// once the server's copy is fetched. A copy that is what this client
    /// last uploaded was not changed elsewhere, whatever its revision says:
    /// a revision this client recorded can be lost, as when a path is
    /// renamed, and then a change here would otherwise be merged with its
    /// own past, which for a file kept by its date can lose it.
    /// The same of an upload whose answer never came (`unanswered`), which
    /// only a deck has.
    ///
    /// Asked first is whether the copy is the one held here. It is agreed
    /// then, whoever sent it, unless it holds something new to this client
    /// (`repeatsUnmerged`), which only a file of notes or writings can: it
    /// says it repeated rows it had not merged.
    /// (`Verification/SyncMerge.lean`: `fetchedForMerge`.)
    static func fetchedForMerge(
        fetched: String?, held: String?, lastUpload: String?, unanswered: [String], repeatsUnmerged: Bool
    ) -> FetchedForMerge {
        guard let fetched else { return .merge }
        if fetched == held { return repeatsUnmerged ? .merge : .inStep }
        if fetched == lastUpload || unanswered.contains(fetched) { return .ours }
        return .merge
    }
}

private extension LampSyncFilePlan.Plan {
    /// Whether the file at `path` is to be read or written.
    func exchanges(_ path: String) -> Bool {
        merge[path] != nil || uploads[path] != nil || downloads.contains(path)
    }

    /// The plan for the paths `keep` admits, and nothing else.
    func only(_ keep: (String) -> Bool) -> Self {
        var plan = LampSyncFilePlan.Plan()
        plan.downloads = downloads.filter(keep)
        plan.merge = merge.filter { keep($0.key) }
        plan.uploads = uploads.filter { keep($0.key) }
        plan.deleteLocally = deleteLocally.filter(keep)
        plan.adopt = adopt.filter { keep($0.key) }
        plan.tombstone = tombstone.filter { keep($0.key) }
        plan.reap = reap.filter { keep($0.key) }
        plan.supersede = supersede.filter { keep($0.key) }
        plan.settled = settled.filter(keep)
        return plan
    }
}

private extension LampSyncWriteCondition {
    /// The revision a conditional write replaces, for the manifest to record
    /// the new one as its successor.
    var revision: String? {
        switch self {
        case .ifRevision(let revision): revision
        case .unconditional, .ifAbsent: nil
        }
    }
}
