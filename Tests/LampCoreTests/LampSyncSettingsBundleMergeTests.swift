import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// Folding in a copy of the bundle another device wrote at the same time.
struct LampSyncSettingsBundleMergeTests {
    @Test func bothDevicesDeletionsSurviveAndTheAppsOwnSettingsStay() throws {
        var mine = LampPersonalDeletionLedger()
        mine.recordDeletion(.note, "a", at: 5)
        var theirs = LampPersonalDeletionLedger()
        theirs.recordDeletion(.note, "b", at: 6)
        var myDecks = LampPresentationDeckDeletionLedger()
        myDecks.record("deck-1", at: Date(timeIntervalSince1970: 10))
        var theirDecks = LampPresentationDeckDeletionLedger()
        theirDecks.record("deck-2", at: Date(timeIntervalSince1970: 20))
        var current = LampSyncSettingsBundle(
            userSettings: Data("current".utf8), macSettings: Data("mac".utf8),
            personalDeletions: try mine.encoded(), deckDeletions: try myDecks.encoded()
        )
        try current.merge(version: LampSyncSettingsBundle(
            userSettings: Data("lost".utf8),
            personalDeletions: try theirs.encoded(), deckDeletions: try theirDecks.encoded()
        ))
        let deletions = try LampPersonalDeletionLedger.decode(try #require(current.personalDeletions))
        #expect(deletions.entry(.note, "a")?.deletedAt == 5)
        #expect(deletions.entry(.note, "b")?.deletedAt == 6)
        let decks = LampPresentationDeckDeletionLedger.decoded(from: try #require(current.deckDeletions))
        #expect(decks.deletedAt.keys.sorted() == ["deck-1", "deck-2"])
        #expect(current.userSettings == Data("current".utf8))
        #expect(current.macSettings == Data("mac".utf8))
    }

    @Test func aLedgerOnlyOneCopyHoldsIsKept() throws {
        var theirs = LampPersonalDeletionLedger()
        theirs.recordDeletion(.devotional, "d", at: 3)
        var current = LampSyncSettingsBundle()
        try current.merge(version: LampSyncSettingsBundle(personalDeletions: try theirs.encoded()))
        #expect(current.personalDeletions == (try theirs.encoded()))
    }

    /// An unreadable personal ledger never stops a pass, so it never stops
    /// the merge: of the two, the readable one stands.
    @Test func anUnreadablePersonalLedgerGivesWayToAReadableOne() throws {
        var mine = LampPersonalDeletionLedger()
        mine.recordDeletion(.note, "a", at: 5)
        var current = LampSyncSettingsBundle(personalDeletions: try mine.encoded())
        try current.merge(version: LampSyncSettingsBundle(personalDeletions: Data("damaged".utf8)))
        #expect(current.personalDeletions == (try mine.encoded()))

        var damaged = LampSyncSettingsBundle(personalDeletions: Data("damaged".utf8))
        try damaged.merge(version: LampSyncSettingsBundle(personalDeletions: try mine.encoded()))
        #expect(damaged.personalDeletions == (try mine.encoded()))
    }

    /// The deck ledger is lenient everywhere: an unreadable one, or a newer
    /// client's, leaves this copy's as it is.
    @Test func anUnreadableDeckLedgerLeavesThisCopysAlone() throws {
        var mine = LampPresentationDeckDeletionLedger()
        mine.record("deck-1", at: Date(timeIntervalSince1970: 10))
        let newer = LampPresentationDeckDeletionLedger(formatVersion: 2, deletedAt: ["deck-2": Date()])
        var current = LampSyncSettingsBundle(deckDeletions: try newer.encoded())
        try current.merge(version: LampSyncSettingsBundle(deckDeletions: try mine.encoded()))
        #expect(current.deckDeletions == (try newer.encoded()))
    }

    /// A pass merges the versions once to prepare and once to write, from
    /// copies decoded apart, and writes only where the two are equal.
    @Test func mergingTheSameVersionsAgainGivesAnEqualBundle() throws {
        func copy(_ device: String, at time: Int64) throws -> Data {
            var personal = LampPersonalDeletionLedger(), decks = LampPresentationDeckDeletionLedger()
            var plans = LampSyncPlanProgress(), reading = LampSyncBookReading()
            var manifest = LampSyncLibraryManifest()
            // Enough of each that an order left to chance would show.
            for name in (0..<30).flatMap({ ["both-\($0)", "\(device)-\($0)"] }) {
                personal.recordDeletion(.note, name, at: time)
                decks.record(name, at: Date(timeIntervalSince1970: Double(time)))
                plans.recordCompletion(name, at: time)
                reading.record(.init(sectionID: device, blockIndex: 1, at: time), for: name)
                reading.recordBookmark(name, in: "book", at: time)
                manifest = try manifest.recordingWrite("Notes/\(name).lamp", revision: device, replacing: nil, at: time)
            }
            return try LampSyncSettingsBundle(
                preferences: .init(fields: ["reader.fontSize": .init(value: .number(Double(time)), modifiedAt: time)]),
                personalDeletions: personal.encoded(), deckDeletions: decks.encoded(),
                planProgress: plans.encoded(), bookReading: reading.encoded(), manifest: manifest
            ).encoded()
        }
        let copies = try [copy("current", at: 10), copy("a", at: 20), copy("b", at: 30)]
        func merged() throws -> LampSyncSettingsBundle {
            let decoded = try copies.map { try LampSyncSettingsBundle.decode($0) }
            var bundle = decoded[0]
            for version in decoded.dropFirst() { try bundle.merge(version: version) }
            return bundle
        }
        let first = try merged(), second = try merged()
        #expect(first.personalDeletions == second.personalDeletions)
        #expect(first.deckDeletions == second.deckDeletions)
        #expect(first.planProgress == second.planProgress)
        #expect(first.bookReading == second.bookReading)
        #expect(first.preferences == second.preferences)
        #expect(first.manifest == second.manifest)
        #expect(first == second)

        #expect(LampSyncBundleLedgers.personalDeletions(in: first)?.entries(of: .note).count == 120)
        #expect(LampSyncBundleLedgers.personalDeletions(in: first)?.entry(.note, "both-0")?.deletedAt == 30)
        #expect(LampSyncBundleLedgers.deckDeletions(in: first)?.deletedAt.count == 120)
        #expect(LampSyncBundleLedgers.planProgress(in: first)?.completedReadings.count == 120)
        #expect(LampSyncBundleLedgers.bookReading(in: first)?.positions["both-0"]?.sectionID == "b")
        #expect(first.preferences.fields["reader.fontSize"]?.value == .number(30))
        #expect(first.manifest.members.count == 120)
    }
}
