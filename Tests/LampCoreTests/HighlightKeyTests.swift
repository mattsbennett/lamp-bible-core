import Foundation
import GRDB
import LampCore
import Testing

struct HighlightKeyTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let title = LampVerseHighlightKey(setID: "study", reference: 19_003_000, startOffset: 0, endOffset: 3)
    private let verse = LampVerseHighlightKey(
        setID: "other", reference: 19_003_001, startOffset: 1, endOffset: 6,
        style: .underlineSolid, color: "ABCDEF"
    )

    private func library() async throws -> LampLibrary {
        let library = LampLibrary(rootURL: root)
        for id in ["study", "other"] {
            try await library.saveHighlightSet(.init(id: id, name: id, translationID: "KJV"))
        }
        return library
    }

    private func sync(_ library: LampLibrary, to peer: LampLibrary) async throws {
        try await peer.mergePersonalDeletionLedger(library.personalDeletionLedger())
        try await peer.applyPersonalDeletionLedger()
        for id in ["study", "other"] {
            let document = try await library.personalHighlightsDocument(translationID: "KJV", setID: id)
            let url = root.appendingPathComponent(document.suggestedJSONFilename)
            try document.jsonData.write(to: url)
            _ = try await peer.importHighlightSetForSync(from: url, setID: id, moduleID: document.moduleID)
        }
    }

    @Test func deleteMatchesEveryFieldAndRemovesAllTitleCopies() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try await library()
        let neighbors: [LampVerseHighlightKey] = [
            .init(setID: "other", reference: 19_003_000, startOffset: 0, endOffset: 3),
            .init(setID: "study", reference: 19_003_001, startOffset: 0, endOffset: 3),
            .init(setID: "study", reference: 19_003_000, startOffset: 1, endOffset: 3),
            .init(setID: "study", reference: 19_003_000, startOffset: 0, endOffset: 4),
            .init(setID: "study", reference: 19_003_000, startOffset: 0, endOffset: 3, style: .underlineSolid),
            .init(setID: "study", reference: 19_003_000, startOffset: 0, endOffset: 3, color: "ABCDEF"),
        ]
        for key in neighbors { try await local.saveVerseHighlight(inExistingSet: key) }
        let before = try await local.verseHighlights()
        try await local.saveVerseHighlight(inExistingSet: title)
        try await local.saveVerseHighlight(
            translationID: "KJV", reference: title.reference, startOffset: 0, endOffset: 3, color: "", setID: "study"
        )
        #expect(try await local.deleteVerseHighlight(key: title))
        #expect(try await local.verseHighlights() == before)
        let ledger = try await local.personalDeletionLedger()
        #expect(ledger.isDeleted(.highlight, title.ledgerKey, itemModified: nil))
        #expect(try await !local.deleteVerseHighlight(key: verse))
        #expect(try await local.personalDeletionLedger() == ledger)
        #expect(try await local.verseHighlights() == before)
    }

    @Test func strictSaveMoveAndDeleteConvergeThroughSync() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try await library()
        let peer = LampLibrary(rootURL: root.appendingPathComponent("peer"))
        let saved = try await local.saveVerseHighlight(inExistingSet: title)
        #expect(saved.translationID == "KJVs")
        #expect(try await local.personalDeletionLedger().entry(.highlight, title.ledgerKey)?.presentSince != nil)
        try await sync(local, to: peer)
        #expect(try await peer.verseHighlights().map(\.key.ledgerKey) == [title.ledgerKey])

        // An earlier deletion ahead of the local clock must lose to the move.
        var stale = LampPersonalDeletionLedger()
        stale.recordDeletion(.highlight, verse.ledgerKey, at: 4_000_000_000_000)
        try await local.mergePersonalDeletionLedger(stale)
        #expect(try await local.moveVerseHighlight(from: saved.key, to: verse))
        let ledger = try await local.personalDeletionLedger()
        #expect(ledger.isDeleted(.highlight, title.ledgerKey, itemModified: nil))
        #expect(ledger.entry(.highlight, verse.ledgerKey)?.presentSince == 4_000_000_000_001)
        #expect(try await local.verseHighlights().map(\.key.ledgerKey) == [verse.ledgerKey])
        try await sync(local, to: peer)
        #expect(try await peer.verseHighlights().map(\.key.ledgerKey) == [verse.ledgerKey])
        #expect(try await local.deleteVerseHighlight(key: verse))
        try await sync(local, to: peer)
        #expect(try await peer.verseHighlights().isEmpty)
    }

    @Test func moveMergesAndRefreshesDestinationPresence() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try await library()
        let existing = try await local.saveVerseHighlight(inExistingSet: title)
        try await local.saveVerseHighlight(inExistingSet: verse)
        var stale = LampPersonalDeletionLedger()
        stale.recordDeletion(.highlight, title.ledgerKey, at: 4_000_000_000_000)
        stale.recordDeletion(.highlightSet, title.setID, at: 4_000_000_000_000)
        try await local.mergePersonalDeletionLedger(stale)
        #expect(try await local.moveVerseHighlight(from: verse, to: title))
        #expect(try await local.verseHighlights() == [existing])
        let ledger = try await local.personalDeletionLedger()
        #expect(ledger.entry(.highlight, title.ledgerKey)?.presentSince == 4_000_000_000_001)
        #expect(ledger.entry(.highlightSet, title.setID)?.presentSince == 4_000_000_000_001)
        #expect(try await !local.moveVerseHighlight(from: title, to: title))
        #expect(try await !local.moveVerseHighlight(from: verse, to: title))
        #expect(try await local.personalDeletionLedger() == ledger)
        #expect(try await local.verseHighlights() == [existing])
    }

    @Test func strictSaveAndMoveShareNamedColorKey() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try await library()
        let named = LampVerseHighlightKey(
            setID: "study", reference: title.reference, startOffset: 0, endOffset: 3, color: "yellow"
        )
        let saved = try await local.saveVerseHighlight(inExistingSet: named)
        #expect(saved.key == named)
        try await local.saveVerseHighlight(inExistingSet: verse)
        #expect(try await local.moveVerseHighlight(from: verse, to: named))
        #expect(try await local.verseHighlights() == [saved])
    }

    @Test func strictSaveAndMoveAdvanceDestinationTimestamps() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try await library()
        // Set timestamps have whole-second precision. Give each write its own backdated set.
        let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await db.write { db in
            try db.execute(sql: "UPDATE highlight_sets SET last_modified = 1")
        }
        let before = Date(timeIntervalSince1970: 1)
        try await local.saveVerseHighlight(inExistingSet: title)
        let saved = try #require(try await local.highlightSets().first { $0.id == title.setID })
        #expect(saved.lastModified > before)
        #expect(try await local.moveVerseHighlight(from: title, to: verse))
        let moved = try #require(try await local.highlightSets().first { $0.id == verse.setID })
        #expect(moved.lastModified > before)
    }

    private func titleKey(_ id: String) -> LampVerseHighlightKey {
        .init(setID: id, reference: title.reference, startOffset: 0, endOffset: 3)
    }

    @Test func moveDistinguishesCanonicallyEquivalentSetIDs() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try await library()
        let source = titleKey("\u{00C5}")
        let target = titleKey("\u{212B}")
        #expect(source.ledgerKey == target.ledgerKey)
        for id in [source.setID, target.setID] {
            try await local.saveHighlightSet(.init(id: id, name: id, translationID: "KJV"))
        }
        try await local.saveVerseHighlight(inExistingSet: source)
        #expect(try await local.moveVerseHighlight(from: source, to: target))
        let rows = try await local.verseHighlights()
        #expect(rows.count == 1)
        #expect(try #require(rows.first).setID.utf8.elementsEqual(target.setID.utf8))
    }

    @Test func keyEqualityAndHashingUseLedgerBytes() {
        let first = titleKey("\u{00C5}")
        let copy = titleKey("\u{00C5}")
        let equivalent = titleKey("\u{212B}")
        #expect(first == copy)
        #expect(first != equivalent)
        #expect(Set([first, copy, equivalent]).count == 2)
    }

    @Test func moveKeepsImportedColorNames() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try await library()
        try await local.saveVerseHighlight(inExistingSet: title)
        try await local.saveVerseHighlight(inExistingSet: verse)
        // Import preserves the case of names, unlike the original save API.
        let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await db.write { db in
            try db.execute(sql: "UPDATE highlights SET color = 'yellow' WHERE set_id = 'study'")
        }
        let named = try #require(try await local.verseHighlights(setIDs: ["study"]).first)
        #expect(try await !local.moveVerseHighlight(from: named.key, to: named.key))
        #expect(try await local.moveVerseHighlight(from: verse, to: named.key))
        #expect(try await local.verseHighlights() == [named])
    }

    @Test func missingSetRefusesSaveAndMoveWithoutResurrection() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try await library()
        let original = try await local.saveVerseHighlight(inExistingSet: verse)
        try await local.deleteHighlightSet(id: title.setID)
        let before = try await local.personalDeletionLedger()
        await #expect(throws: LampLibraryError.highlightSetNotFound("study")) {
            try await local.saveVerseHighlight(inExistingSet: title)
        }
        await #expect(throws: LampLibraryError.highlightSetNotFound("study")) {
            try await local.moveVerseHighlight(from: verse, to: title)
        }
        #expect(try await local.highlightSets().map(\.id) == ["other"])
        #expect(try await local.verseHighlights() == [original])
        #expect(try await local.personalDeletionLedger() == before)
    }

    @Test func failedDestinationInsertRollsBackSourceAndLedger() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try await library()
        let original = try await local.saveVerseHighlight(inExistingSet: verse)
        let before = try await local.personalDeletionLedger()
        let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse_insert BEFORE INSERT ON highlights
                BEGIN SELECT RAISE(ABORT, 'refused destination'); END
                """)
        }
        await #expect(throws: DatabaseError.self) {
            try await local.moveVerseHighlight(from: verse, to: title)
        }
        #expect(try await local.verseHighlights() == [original])
        #expect(try await local.personalDeletionLedger() == before)
    }
}
