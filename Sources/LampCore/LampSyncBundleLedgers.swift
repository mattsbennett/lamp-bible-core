import Foundation
import LampModuleKit

/// The ledgers a pass carries in the settings bundle, and the rules every
/// client follows with them: the deletion records, plan progress and book
/// reading.
///
/// Sync merges content as a union, so on its own a deletion is undone by the
/// next device that still has a copy. The two deletion ledgers are what let
/// each device tell a copy that predates a deletion, which is dropped, from a
/// change made after it, which is kept. Plan progress records the same two
/// times for each plan and reading, and is itself what syncs.
///
/// They live in the bundle rather than beside the content: a ledger published
/// as an ordinary file would be won rather than merged, so two devices
/// changing different things would overwrite each other's record, and
/// whatever the loser deleted would come back. In the bundle they go through
/// `update`'s read-merge-retry.
///
/// Applying a ledger to a `LampLibrary`, and reading that library's back
/// out, is the extension below; the phone does the same with its own
/// database. Applying comes before the pass gathers what the library holds,
/// or the client republishes what it was told was deleted.
public enum LampSyncBundleLedgers {
    /// The bundle's record of deleted notes, writings and highlights, or nil
    /// when it has none or none this client can read.
    ///
    /// An unreadable ledger is skipped: it is no reason to stop syncing
    /// content, but it is a reason not to claim a deletion was applied.
    public static func personalDeletions(in bundle: LampSyncSettingsBundle) -> LampPersonalDeletionLedger? {
        bundle.personalDeletions.flatMap { try? LampPersonalDeletionLedger.decode($0) }
    }

    /// The bundle's record of deleted decks, or nil when it has none. Lenient,
    /// as the deck ledger is everywhere: an unreadable one reads as empty.
    public static func deckDeletions(in bundle: LampSyncSettingsBundle) -> LampPresentationDeckDeletionLedger? {
        bundle.deckDeletions.map(LampPresentationDeckDeletionLedger.decoded(from:))
    }

    /// The bundle's plan progress, or nil when it has none or none this client
    /// can read. None says nothing: an app from before plan progress writes
    /// the bundle back without it.
    public static func planProgress(in bundle: LampSyncSettingsBundle) -> LampSyncPlanProgress? {
        bundle.planProgress.flatMap { try? LampSyncPlanProgress.decode($0) }
    }

    /// The bundle's book reading, or nil when it has none or none this client
    /// can read. None says nothing, as with plan progress.
    public static func bookReading(in bundle: LampSyncSettingsBundle) -> LampSyncBookReading? {
        bundle.bookReading.flatMap { try? LampSyncBookReading.decode($0) }
    }

    /// This client's own records, read before the pass's update and put into
    /// the bundle inside it.
    ///
    /// Read before rather than inside, because the update's change must only
    /// compute, and may run more than once against a newer bundle.
    public struct Contribution: Sendable {
        public internal(set) var personal: LampPersonalDeletionLedger
        public internal(set) var decks: LampPresentationDeckDeletionLedger
        // An empty ledger still joins and re-encodes the server's entries.
        // Preserve the original bytes for disabled decks and the settings
        // part's bytes when it owns plan progress.
        fileprivate var syncsDecks = true
        fileprivate var syncsPlanProgress = true
        /// The whole plan ledger when this contribution owns it. That is what
        /// restores the part when an app from before it wrote the bundle back
        /// without it.
        public let planProgress: LampSyncPlanProgress
        /// The whole of this client's book reading, every pass, for the same
        /// reason.
        public let bookReading: LampSyncBookReading

        public init(
            personal: LampPersonalDeletionLedger,
            decks: LampPresentationDeckDeletionLedger = LampPresentationDeckDeletionLedger(),
            planProgress: LampSyncPlanProgress = LampSyncPlanProgress(),
            bookReading: LampSyncBookReading = LampSyncBookReading()
        ) {
            self.personal = personal
            self.decks = decks
            self.planProgress = planProgress
            self.bookReading = bookReading
        }

        /// Joins this client's records into the bundle being written.
        ///
        /// Joined, never replaced: the bundle may be newer than the one the
        /// pass read, since `update` re-applies its change when another device
        /// writes first, and replacing would drop that device's changes.
        /// Every ledger joins by the later of each entry's times, so the order
        /// does not matter, and a client with nothing of its own leaves the
        /// bundle's exactly as it was, unreadable or not.
        ///
        /// A ledger this client cannot read is replaced by its own records,
        /// when it has any. Leaving it alone would lose this client's
        /// changes on every pass, so a ledger format change has to travel
        /// with a bundle format older clients refuse.
        public func apply(to bundle: inout LampSyncSettingsBundle) throws {
            var personal = personal
            if let existing = LampSyncBundleLedgers.personalDeletions(in: bundle) {
                personal.merge(existing)
            }
            if !personal.isEmpty {
                bundle.personalDeletions = try personal.encoded()
            }

            if syncsDecks {
                var decks = decks
                if let existing = LampSyncBundleLedgers.deckDeletions(in: bundle) {
                    decks.merge(existing)
                }
                if !decks.isEmpty {
                    bundle.deckDeletions = try decks.encoded()
                }
            }

            if syncsPlanProgress {
                // (`Verification/SyncMerge.lean`: `contributePlan`.)
                var progress = planProgress
                if let existing = LampSyncBundleLedgers.planProgress(in: bundle) {
                    progress.merge(existing)
                }
                if !progress.isEmpty {
                    bundle.planProgress = try progress.encoded()
                }
            }

            // (`Verification/SyncMerge.lean`: `contributeReading`.)
            var reading = bookReading
            if let existing = LampSyncBundleLedgers.bookReading(in: bundle) {
                reading.merge(existing)
            }
            if !reading.isEmpty {
                bundle.bookReading = try reading.encoded()
            }
        }
    }
}

/// The half that knows a `LampLibrary`: applying a deletion to it, and
/// reading its ledgers back out. `userSettings` is the phone's and is left
/// alone: `update` applies a change to the bundle read from the server, so a
/// field left untouched is kept.
extension LampSyncBundleLedgers {
    public struct Applied: Equatable, Sendable {
        /// Writings, notes and highlights the ledger said had gone.
        public var personalDeletionsApplied = false
        // A module removal later in this pass must sweep these folders too.
        var removedModuleWritings: [LampExactID: [String]] = [:]
        /// The decks that went, by ID.
        public var decksRemoved: [String] = []
        var sweptDecks: [String: Int64] = [:]
        /// Whether a plan's selection or a reading's tick moved.
        public var planProgressApplied = false
    }

    /// Takes the bundle's records, folds them into this library's, and carries
    /// out what they say.
    ///
    /// Personal items first: `applyPersonalDeletionLedger` is what makes a
    /// note deleted on another device actually leave this library, and it has to run
    /// before the pass publishes, or this device would republish the very
    /// items it was told were deleted.
    ///
    /// `place` is the server the bundle is from, or nil for one that is no
    /// server's, whose deletions then count as this device's own.
    ///
    /// `afterRemovingDecks` is `LampPresentationDeckSync.removeDecksOfDeletedWritings`'s:
    /// what the client keeps beside its decks, once some have gone.
    @discardableResult
    public static func apply(
        _ bundle: LampSyncSettingsBundle,
        from place: LampSyncServersMet.Place?,
        to library: LampLibrary,
        fileManager: FileManager = .default,
        syncsDecks: Bool = true,
        syncsPlanProgress: Bool = true,
        inUse: @escaping LampSyncWritingFiles.InUse,
        log: LampSyncLog = { _, _, _ in },
        afterRemovingDecks: () throws -> Void
    ) async throws -> Applied {
        var decks: LampSyncDecksAtServer?
        if syncsDecks, let place {
            let records = LampSyncFileRecords.load(fromLibraryAt: library.rootURL, fileManager: fileManager)
            decks = try await library.decks(at: place.source, account: place.account, records: records)
        }
        return try await LampLibrary.$syncingAt.withValue(place) { [decks] in
            try await apply(
                bundle, to: library, fileManager: fileManager, syncsDecks: syncsDecks, decks: decks,
                syncsPlanProgress: syncsPlanProgress, inUse: inUse, removals: nil,
                log: log, afterRemovingDecks: afterRemovingDecks
            )
        }
    }

    /// `removals` hears of the items as soon as they are removed, so they are
    /// known even if a later step fails. Without `decks`, the bundle is no
    /// server's and every deck deletion in it counts.
    static func apply(
        _ bundle: LampSyncSettingsBundle, to library: LampLibrary, fileManager: FileManager,
        syncsDecks: Bool, decks: LampSyncDecksAtServer? = nil, syncsPlanProgress: Bool, inUse: LampSyncWritingFiles.InUse?, removals: LampSyncPassRemovals?,
        log: LampSyncLog, afterRemovingDecks: () throws -> Void
    ) async throws -> Applied {
        var applied = Applied()

        if let data = bundle.personalDeletions {
            // An unreadable ledger is not a reason to stop syncing content,
            // but it is a reason not to pretend a deletion was applied.
            let incoming = try? LampPersonalDeletionLedger.decode(data)
            if let incoming {
                try await library.takeDeletionLedger(incoming)
                let removed = try await library.applyLedgerReportingRemovals()
                applied.removedModuleWritings = removed.moduleWritings
                removals?.note(removed.items)
                applied.personalDeletionsApplied = true
            }
        }

        if syncsPlanProgress, let data = bundle.planProgress,
           let incoming = try? LampSyncPlanProgress.decode(data) {
            // Joined first, then applied, so what this library does matches
            // what it is about to publish.
            try await library.mergePlanProgressLedger(incoming)
            applied.planProgressApplied = try await library.applyPlanProgress()
        }

        guard syncsDecks else { return applied }
        let ledger = try await library.personalDeletionLedger()
        let setAside = try await library.deletionsSetAside()
        let unreadable = bundle.personalDeletions != nil && !applied.personalDeletionsApplied
        // Asked only now that the rows have gone: an editor can have opened on
        // one since the pass began.
        let (removed, swept) = try await library.sweepingWritings(asking: inUse, fileManager: fileManager) { sweep in
            let keeps = LampSyncWritingFiles.Keeps(held: sweep.rows.held, ledger: ledger, unreadable: unreadable)
            // An earlier pass may already have joined the deletion while an
            // editor held the draft. The local ledger still counts.
            let removed = bundle.deckDeletions == nil && keeps.isEmpty ? [] : try LampPresentationDeckSync.applyDeletions(
                deckDeletions(in: bundle) ?? .init(), in: library.rootURL, fileManager: fileManager,
                at: decks, keeping: sweep, keeps: keeps, manifest: bundle.manifest, log: log
            )
            // A writing deleted on the phone leaves its decks for a Mac to sweep.
            return (removed, try LampPresentationDeckSync.removeDecksOfDeletedWritings(
                sweep: sweep, deletedWritings: ledger, setAside: setAside, in: library.rootURL, fileManager: fileManager,
                keeps: keeps, manifest: bundle.manifest, log: log, afterRemovingDecks: afterRemovingDecks
            ))
        }
        applied.decksRemoved = removed + swept.removed
        applied.sweptDecks = swept.times
        return applied
    }

    /// This library's own records, read ready to be put into a bundle.
    ///
    /// Read before the pass's update rather than inside it, because the
    /// update's change must be synchronous and may run more than once.
    ///
    /// `place` is the server the bundle is for, which gets only the deletions
    /// that are its own, or nil for a bundle that is no server's. A server
    /// hears of decks from a pass alone, which can ask it for its copy.
    public static func prepareContribution(
        for place: LampSyncServersMet.Place?,
        from library: LampLibrary,
        fileManager: FileManager = .default,
        readingState: LampBookReadingStateStore = LampBookReadingStateStore(),
        syncsDecks: Bool = true,
        syncsPlanProgress: Bool = true
    ) async throws -> Contribution {
        try await LampLibrary.$syncingAt.withValue(place) {
            var contribution = try await prepareContribution(
                from: library, fileManager: fileManager, readingState: readingState,
                syncsDecks: syncsDecks, syncsPlanProgress: syncsPlanProgress
            )
            if place != nil { contribution.decks = .init() }
            return contribution
        }
    }

    static func prepareContribution(
        from library: LampLibrary,
        fileManager: FileManager = .default,
        readingState: LampBookReadingStateStore = LampBookReadingStateStore(),
        syncsDecks: Bool = true,
        syncsPlanProgress: Bool = true
    ) async throws -> Contribution {
        var contribution = Contribution(
            personal: try await library.personalDeletionLedger(),
            decks: syncsDecks ? try LampPresentationDeckSync.deletions(
                in: library.rootURL, fileManager: fileManager
            ) : .init(),
            planProgress: syncsPlanProgress ? try await library.planProgressLedger() : .init(),
            // Not the library's, unlike the rest: where a book was left is
            // this device's own record, in the defaults. The whole ledger every
            // pass, so that an app from before this part restores it by
            // writing the bundle back without it.
            bookReading: readingState.ledger()
        )
        contribution.syncsDecks = syncsDecks
        contribution.syncsPlanProgress = syncsPlanProgress
        return contribution
    }

    /// Reads this library's records and merges them in, for a caller that can
    /// await.
    public static func contribute(
        for place: LampSyncServersMet.Place?,
        from library: LampLibrary,
        to bundle: inout LampSyncSettingsBundle,
        fileManager: FileManager = .default
    ) async throws {
        try await prepareContribution(for: place, from: library, fileManager: fileManager)
            .apply(to: &bundle)
    }
}
