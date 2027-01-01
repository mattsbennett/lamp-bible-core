import Foundation
import LampModuleKit

extension LampSyncSettingsBundle {
    /// Folds in a copy of the bundle another device wrote at the same time,
    /// which the store kept beside this one (`LampSyncSettingsStore.Version`).
    ///
    /// Every part that is a join is joined: membership, the shared
    /// preferences, both deletion ledgers, plan progress and book reading, so the result is the same
    /// whichever copy the store kept as current, and nothing either device
    /// recorded is lost. The apps' own settings stay as this copy has them:
    /// they are opaque here, and each app merges them from
    /// `Snapshot.versions` itself, before the write.
    ///
    /// A ledger this client can't read never stops the merge, as it never
    /// stops a pass: of two personal ledgers the readable one stands, and of
    /// two deck ledgers an unreadable one leaves this copy's as it is, so a
    /// newer client's is never rewritten in an older format.
    /// (`Verification/SyncMerge.lean`: `versionMerge`, `mergeReadingPart`.)
    public mutating func merge(version other: LampSyncSettingsBundle) throws {
        manifest = manifest.merged(with: other.manifest)
        preferences = preferences.joined(with: other.preferences)
        personalDeletions = Self.joined(personalDeletions, other.personalDeletions) { ours, theirs in
            switch (try? LampPersonalDeletionLedger.decode(ours), try? LampPersonalDeletionLedger.decode(theirs)) {
            case (var ledger?, let incoming?):
                ledger.merge(incoming)
                return (try? ledger.encoded()) ?? ours
            case (nil, .some): return theirs
            default: return ours
            }
        }
        deckDeletions = Self.joined(deckDeletions, other.deckDeletions) { ours, theirs in
            guard var ledger = Self.deckLedger(ours), let incoming = Self.deckLedger(theirs) else { return ours }
            ledger.merge(incoming)
            return (try? ledger.encoded()) ?? ours
        }
        // As the personal ledger: of two, the readable one stands.
        planProgress = Self.joined(planProgress, other.planProgress) { ours, theirs in
            switch (try? LampSyncPlanProgress.decode(ours), try? LampSyncPlanProgress.decode(theirs)) {
            case (var progress?, let incoming?):
                progress.merge(incoming)
                return (try? progress.encoded()) ?? ours
            case (nil, .some): return theirs
            default: return ours
            }
        }
        // And as plan progress.
        bookReading = Self.joined(bookReading, other.bookReading) { ours, theirs in
            switch (try? LampSyncBookReading.decode(ours), try? LampSyncBookReading.decode(theirs)) {
            case (var reading?, let incoming?):
                reading.merge(incoming)
                return (try? reading.encoded()) ?? ours
            case (nil, .some): return theirs
            default: return ours
            }
        }
    }

    /// Whether the two hold one name in two spellings that are equal as
    /// `String`s and not by their bytes. Lamp keeps two items so named apart,
    /// and `merge(version:)` would join their entries: a deletion of one, or a
    /// reading or bookmark cleared, would be the other's too. A file path
    /// both record the same deletion of isn't counted. The shared
    /// preferences have a fixed set of names, and are left out.
    func respells(_ other: LampSyncSettingsBundle) -> Bool {
        if manifest.respells(other.manifest) { return true }
        if let ours = LampSyncBundleLedgers.personalDeletions(in: self),
           let theirs = LampSyncBundleLedgers.personalDeletions(in: other),
           LampPersonalItemKind.allCases.contains(where: {
               LampExactID.respells(ours.entries(of: $0), theirs.entries(of: $0))
           }) { return true }
        if let ours = LampSyncBundleLedgers.deckDeletions(in: self),
           let theirs = LampSyncBundleLedgers.deckDeletions(in: other),
           LampExactID.respells(ours.deletedAt, theirs.deletedAt) { return true }
        if let ours = LampSyncBundleLedgers.planProgress(in: self),
           let theirs = LampSyncBundleLedgers.planProgress(in: other),
           LampExactID.respells(ours.selections, theirs.selections)
            || LampExactID.respells(ours.readings, theirs.readings) { return true }
        if let ours = LampSyncBundleLedgers.bookReading(in: self),
           let theirs = LampSyncBundleLedgers.bookReading(in: other),
           LampExactID.respells(ours.positions, theirs.positions)
            || LampExactID.respells(ours.bookmarks, theirs.bookmarks)
            || theirs.bookmarks.contains(where: { LampExactID.respells(ours.bookmarks[$0.key] ?? [:], $0.value) })
        { return true }
        return false
    }

    /// With decks off, carry forward only deletions that advance the ledger,
    /// from the versions and from the client's own mirror of the decks.
    /// A covered deletion leaves even a noncanonical encoding untouched.
    mutating func mergeDeckDeletions(_ incoming: LampPresentationDeckDeletionLedger) throws {
        let current: LampPresentationDeckDeletionLedger
        if let deckDeletions {
            guard let ledger = Self.deckLedger(deckDeletions) else { return }
            current = ledger
        } else {
            current = .init()
        }
        var joined = current
        joined.merge(incoming)
        if joined != current { deckDeletions = try joined.encoded() }
    }

    private static func deckLedger(_ data: Data) -> LampPresentationDeckDeletionLedger? {
        LampPresentationDeckDeletionLedger.readable(data)
    }

    /// One copy's ledger where only one has it, and both joined where both do.
    private static func joined(
        _ ours: Data?, _ theirs: Data?, _ join: (Data, Data) throws -> Data
    ) rethrows -> Data? {
        guard let ours else { return theirs }
        guard let theirs, ours != theirs else { return ours }
        return try join(ours, theirs)
    }
}
