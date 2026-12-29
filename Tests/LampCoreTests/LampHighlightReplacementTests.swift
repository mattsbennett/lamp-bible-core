import Foundation
import GRDB
@testable import LampCore
import Testing

struct LampHighlightReplacementTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let far: Int64 = 4_000_000_000_000

    private func key(_ start: Int, _ end: Int, color: String? = "ABCDEF", set: String = "study",
                     reference: Int = 1_001_001) -> LampVerseHighlightKey {
        .init(setID: set, reference: reference, startOffset: start, endOffset: end, color: color)
    }

    private func library(_ keys: [LampVerseHighlightKey]) async throws -> LampLibrary {
        let library = LampLibrary(rootURL: root)
        for id in ["study", "other"] {
            try await library.saveHighlightSet(.init(id: id, name: id, translationID: "KJV"))
        }
        for key in keys { try await library.saveVerseHighlight(inExistingSet: key) }
        return library
    }

    private func execute(_ sql: String) async throws {
        let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await db.write { try $0.execute(sql: sql) }
    }

    private func stored(_ library: LampLibrary) async throws -> [LampVerseHighlightKey] {
        try await library.verseHighlights().map(\.key)
    }

    @Test func aReplacementRemovesTheOldAndSavesTheNew() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let old = [key(0, 9), key(0, 4, reference: 1_001_002)]
        let bystander = key(0, 9, color: "111111")
        let library = try await library(old + [bystander])
        try await execute("UPDATE highlight_sets SET last_modified = 1")
        // "#" and lower-case hex are spelled as a save spells them, once.
        let new = [key(0, 3, color: "#abcdef"), key(6, 9), key(0, 3)]
        #expect(try await library.replaceVerseHighlights(old, with: new, requiringOld: true))
        #expect(try await Set(stored(library)) == [bystander, key(0, 3), key(6, 9)])
        #expect(try await library.verseHighlights().count == 3)
        let ledger = try await library.personalDeletionLedger()
        #expect(old.allSatisfy { ledger.isDeleted(.highlight, $0.ledgerKey, itemModified: nil) })
        for key in [key(0, 3), key(6, 9)] {
            #expect(ledger.entry(.highlight, key.ledgerKey)?.presentSince != nil)
            #expect(ledger.entry(.highlight, key.ledgerKey)?.deletedAt == nil)
        }
        let sets = try await library.highlightSets()
        #expect(try #require(sets.first { $0.id == "study" }).lastModified.timeIntervalSince1970 > 1)
        #expect(try #require(sets.first { $0.id == "other" }).lastModified.timeIntervalSince1970 == 1)
    }

    @Test func aRefusalAnywhereLeavesRowsAndLedgerAsTheyWere() async throws {
        let refusals = [
            "DELETE ON highlights WHEN OLD.sc = 0", "DELETE ON highlights WHEN OLD.sc = 10",
            "INSERT ON highlights WHEN NEW.sc = 1", "INSERT ON highlights WHEN NEW.sc = 11",
        ]
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([key(0, 9), key(10, 19)])
        let rows = try await library.verseHighlights()
        let sets = try await library.highlightSets()
        let ledger = try await library.personalDeletionLedger()
        for refusal in refusals {
            try await execute("CREATE TRIGGER refuse BEFORE \(refusal) BEGIN SELECT RAISE(ABORT, 'refused'); END")
            await #expect(throws: DatabaseError.self, "\(refusal)") {
                try await library.replaceVerseHighlights(
                    [key(0, 9), key(10, 19)], with: [key(1, 8), key(11, 18)], requiringOld: true
                )
            }
            try await execute("DROP TRIGGER refuse")
            #expect(try await library.verseHighlights() == rows, "\(refusal)")
            #expect(try await library.highlightSets() == sets, "\(refusal)")
            #expect(try await library.personalDeletionLedger() == ledger, "\(refusal)")
        }
    }

    @Test func aKeyInBothListsKeepsItsRowAndHasItsPresenceRecorded() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([key(0, 9), key(10, 19)])
        let kept = try #require(try await library.verseHighlights().first)
        // Another device's deletion, dated later than this clock.
        var elsewhere = LampPersonalDeletionLedger()
        elsewhere.recordDeletion(.highlight, kept.key.ledgerKey, at: far)
        elsewhere.recordDeletion(.highlightSet, "study", at: far)
        try await library.mergePersonalDeletionLedger(elsewhere)
        #expect(try await library.replaceVerseHighlights(
            [key(0, 9), key(10, 19)], with: [key(0, 9)], requiringOld: true
        ))
        try await library.applyPersonalDeletionLedger()
        #expect(try await library.verseHighlights() == [kept])
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.entry(.highlight, kept.key.ledgerKey) == .init(presentSince: far + 1, deletedAt: far))
        #expect(ledger.isDeleted(.highlight, key(10, 19).ledgerKey, itemModified: nil))
    }

    @Test func aMarkStoredTwiceIsLeftOnceWithNoDeletion() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        // No colour is stored as NULL by one writer and as '' by another.
        let library = try await library([key(0, 9, color: nil), key(0, 9, color: nil), key(0, 9, color: "")])
        let first = try #require(try await library.verseHighlights().first)
        #expect(try await library.verseHighlights().count == 3)
        #expect(try await library.replaceVerseHighlights([], with: [key(0, 9, color: nil)], requiringOld: false))
        #expect(try await library.verseHighlights() == [first])
        #expect(try await !library.personalDeletionLedger().hasDeletions)
    }

    @Test func anOldMarkStoredTwiceGoesWhole() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([key(0, 9), key(0, 9)])
        #expect(try await library.replaceVerseHighlights([key(0, 9)], with: [key(0, 3)], requiringOld: true))
        #expect(try await stored(library) == [key(0, 3)])
    }

    @Test func aMissingOldMarkRefusesOnlyWhenRequired() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([key(0, 9)])
        let rows = try await library.verseHighlights()
        let ledger = try await library.personalDeletionLedger()
        // The one that is there comes first, so a check made on the way
        // would already have removed it.
        let old = [key(0, 9), key(10, 19)]
        #expect(try await !library.replaceVerseHighlights(old, with: [key(1, 2)], requiringOld: true))
        #expect(try await library.verseHighlights() == rows)
        #expect(try await library.personalDeletionLedger() == ledger)

        #expect(try await library.replaceVerseHighlights(old, with: [key(1, 2)], requiringOld: false))
        #expect(try await stored(library) == [key(1, 2)])
        let after = try await library.personalDeletionLedger()
        #expect(after.entry(.highlight, key(10, 19).ledgerKey) == nil)
    }

    @Test func aMissingSetThrowsAndChangesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([key(0, 9)])
        let rows = try await library.verseHighlights()
        let ledger = try await library.personalDeletionLedger()
        for (old, new) in [([key(0, 9)], [key(0, 3, set: "gone")]), ([key(0, 9), key(0, 3, set: "gone")], [key(1, 2)])] {
            for required in [true, false] {
                await #expect(throws: LampLibraryError.highlightSetNotFound("gone")) {
                    try await library.replaceVerseHighlights(old, with: new, requiringOld: required)
                }
            }
        }
        #expect(try await library.verseHighlights() == rows)
        #expect(try await library.personalDeletionLedger() == ledger)
        #expect(try await library.highlightSets().count == 2)
    }

    @Test func importedLowerCaseColoursAreFoundAsStored() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([key(0, 9), key(10, 19)])
        try await execute("UPDATE highlights SET color = CASE sc WHEN 0 THEN 'yellow' ELSE 'abcdef' END")
        let name = key(0, 9, color: "yellow"), hex = key(10, 19, color: "abcdef")
        let named = try #require(try await library.verseHighlights().first)
        #expect(named.key == name)
        // A name keeps its case, so the mark is the same one. A hex colour
        // is spelled again, so the mark stored the old way goes.
        #expect(try await library.replaceVerseHighlights([name, hex], with: [name, hex], requiringOld: true))
        #expect(try await library.verseHighlights().first == named)
        #expect(try await stored(library) == [name, key(10, 19)])
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.entry(.highlight, name.ledgerKey)?.deletedAt == nil)
        #expect(ledger.isDeleted(.highlight, hex.ledgerKey, itemModified: nil))
    }

    @Test func aReplacementFollowsAFoldJustBefore() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([key(0, 9), key(20, 29, set: "other")])
        _ = try #require(try await library.foldHighlightSet("study", into: "other"))
        #expect(try await library.replaceVerseHighlights(
            [key(0, 9), key(20, 29, set: "other")], with: [key(0, 3), key(20, 29)], requiringOld: true
        ))
        #expect(try await stored(library) == [key(0, 3, set: "other"), key(20, 29, set: "other")])
        #expect(try await library.highlightSets().map(\.id) == ["other"])
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.isDeleted(.highlight, key(0, 9, set: "other").ledgerKey, itemModified: nil))
        #expect(ledger.entry(.highlight, key(20, 29, set: "other").ledgerKey)?.deletedAt == nil)
        #expect(ledger.entry(.highlight, key(0, 9).ledgerKey) == nil)
    }

    @Test func deletingAFoldedSetSaysNothingWasDeleted() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await library([key(0, 9), key(20, 29, set: "other")])
        _ = try #require(try await library.foldHighlightSet("study", into: "other"))
        let rows = try await library.verseHighlights()
        let ledger = try await library.personalDeletionLedger()
        #expect(try await library.deleteHighlightSetUnlessFolded(id: "study") == nil)
        #expect(try await library.verseHighlights() == rows)
        #expect(try await library.personalDeletionLedger() == ledger)

        // One that came back under its own ID is the reader's to delete.
        try await execute("""
            INSERT INTO highlight_sets (id, name, translation_id, created, last_modified)
            VALUES ('study', 'study', 'KJVs', 1, 1)
            """)
        #expect(try await library.deleteHighlightSetUnlessFolded(id: "study") == [])
        #expect(try await library.highlightSets().map(\.id) == ["other"])
        #expect(try await library.verseHighlights() == rows)
        #expect(try await library.deleteHighlightSetUnlessFolded(id: "other") == [])
        #expect(try await library.highlightSets().isEmpty)
    }
}
