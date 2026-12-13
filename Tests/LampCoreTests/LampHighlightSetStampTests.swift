import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

/// A highlight set's own edits (made, renamed, described) are stored in a
/// later second than the stored copy and any deletion, as a writing's are.
/// Its ledger times stay on the clock: the pass reads them as its file's. A set dated ten minutes ahead of
/// the clock, as one synced from a device whose clock is fast would be,
/// stands in for skew: written straight into the table, so the ledger holds
/// no exact record of it, as for a copy sync carried in.
struct LampHighlightSetStampTests {
    private let ahead = Int(Date().timeIntervalSince1970) + 600
    private let setID = "set-1"

    private func library() -> (LampLibrary, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (LampLibrary(rootURL: root), root)
    }

    /// The set, made with a highlight in it, then dated `second`.
    private func set(in library: LampLibrary, at root: URL, dated second: Int, name: String = "Psalms") async throws {
        try await library.saveHighlightSet(LampHighlightSet(id: setID, name: name, translationID: "KJV"))
        try await highlight(in: library, at: 0)
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await database.write { db in
            try db.execute(
                sql: "UPDATE highlight_sets SET last_modified = ?, name = ? WHERE id = ?",
                arguments: [second, name, setID]
            )
        }
    }

    private func highlight(in library: LampLibrary, at offset: Int) async throws {
        try await library.saveVerseHighlight(
            translationID: "KJV", reference: 43_011_035, startOffset: offset, endOffset: offset + 1, setID: setID
        )
    }

    private func storedSecond(_ library: LampLibrary) async throws -> Int? {
        try await library.highlightSets().first { $0.id == setID }
            .map { Int($0.lastModified.timeIntervalSince1970) }
    }

    private func storedName(_ library: LampLibrary) async throws -> String? {
        try await library.highlightSets().first { $0.id == setID }?.name
    }

    private func document(of library: LampLibrary, in root: URL) async throws -> URL {
        let document = try await library.personalHighlightsDocument(translationID: "KJV", setID: setID)
        let url = root.appendingPathComponent(document.suggestedJSONFilename)
        try document.jsonData.write(to: url)
        return url
    }

    @Test func openingAnOldLibraryAddsANullableModuleIDAndKeepsItsSets() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                CREATE TABLE highlight_sets (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT,
                    translation_id TEXT NOT NULL, created INTEGER NOT NULL, last_modified INTEGER NOT NULL
                );
                INSERT INTO highlight_sets VALUES
                    ('a', 'Acts', NULL, 'KJV', 1, 2), ('b', 'Psalms', 'Songs', 'KJV', 3, 4);
                """)
        }
        let sets = try await library.highlightSets()
        #expect(sets.map(\.id) == ["a", "b"])
        #expect(sets.last?.description == "Songs")
        #expect(sets.allSatisfy { $0.moduleID == nil })
        let columns = try await database.read { db in
            try String.fetchAll(db, sql: """
                SELECT name FROM pragma_table_info('highlight_sets') WHERE type = 'TEXT' AND "notnull" = 0
                """)
        }
        #expect(columns.contains("module_id"))
    }

    @Test func aRenameWithoutAModuleKeepsTheStoredModuleID() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try await library.saveHighlightSet(LampHighlightSet(
            id: setID, name: "Study", translationID: "KJV", moduleID: "phone-study"
        ))
        #expect(first.moduleID == "phone-study")
        let renamed = try await library.saveHighlightSet(LampHighlightSet(
            id: setID, name: "Psalms", translationID: "KJV"
        ))
        #expect(renamed.moduleID == "phone-study")
        let stored = try await library.highlightSets(translationID: "KJV")
        #expect(stored.first?.name == "Psalms")
        #expect(stored.first?.moduleID == "phone-study")
    }

    /// A translation's default set, named as `saveVerseHighlight` names it,
    /// keeps the module it was published under, as the phone's conversion
    /// saves it.
    @Test func aDefaultSetStoresItsModuleID() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = try await library.saveHighlightSet(LampHighlightSet(
            id: "personal-highlights:HEB1", name: "My Highlights", translationID: "HEB1",
            moduleID: "personal-highlights-HEB1"
        ))
        #expect(saved.moduleID == "personal-highlights-HEB1")
        let stored = try await library.highlightSets(translationID: "HEB1")
        #expect(stored.first { $0.id == "personal-highlights:HEB1" }?.moduleID == "personal-highlights-HEB1")
    }

    /// Dated by the clock alone, a rename of a set dated ahead went in older
    /// than it, and that set's name won at the merge.
    @Test func aRenameOfASetDatedAheadIsStoredAfterIt() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let (other, otherRoot) = self.library()
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        try await set(in: library, at: root, dated: ahead)
        try await set(in: other, at: otherRoot, dated: ahead, name: "Theirs")

        let renamed = try await library.saveHighlightSet(LampHighlightSet(id: setID, name: "Mine", translationID: "KJV"))
        #expect(Int(renamed.lastModified.timeIntervalSince1970) == ahead + 1)
        #expect(try await storedSecond(library) == ahead + 1)

        let url = try await document(of: other, in: otherRoot)
        _ = try await library.importPersonalStudyData(from: url, forSync: true)
        #expect(try await storedName(library) == "Mine", "the later rename keeps its name")
    }

    /// Deleting a set dated ahead records the deletion at the clock, not
    /// after the set's second: the pass queues the set's file for deletion at
    /// that time, and one dated ahead would tombstone another set published
    /// at that path meanwhile. So the ledger alone doesn't delete a copy
    /// dated ahead elsewhere; its file's tombstone does.
    @Test func deletingASetDatedAheadRecordsTheDeletionAtTheClock() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await set(in: library, at: root, dated: ahead)
        try await highlight(in: library, at: 10)

        try await library.deleteHighlightSet(id: setID)
        let after = LampPersonalSaveStamp.milliseconds(Date())
        let ledger = try await library.personalDeletionLedger()
        let deleted = try #require(ledger.entry(.highlightSet, setID)?.deletedAt)
        // After the presence the highlight recorded, which may share its
        // millisecond: at most one past the clock.
        #expect(deleted <= after + 1)
        #expect(ledger.isDeleted(.highlightSet, setID, itemModified: ahead) == false)
    }

}
