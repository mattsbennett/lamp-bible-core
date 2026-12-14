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

    @Test func syncFillsOnlyAMissingModuleIDWithoutEditingTheSetOrLedger() async throws {
        let (local, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let (remote, remoteRoot) = library()
        defer { try? FileManager.default.removeItem(at: remoteRoot) }
        try await set(in: local, at: root, dated: 42)
        try await set(in: remote, at: remoteRoot, dated: 41)
        let file = try await document(of: remote, in: remoteRoot)
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: "UPDATE personal_sync_ledger SET present_since = 42001")
        }
        let ledger = try await local.personalDeletionLedger()
        _ = try await local.importHighlightSetForSync(from: file, setID: setID, moduleID: "published-study")
        #expect(try await local.highlightSets().first?.moduleID == "published-study")
        #expect(try await storedSecond(local) == 42)
        #expect(try await local.personalDeletionLedger() == ledger)

        try await local.recordHighlightSetModuleID("first-study", forSet: setID)
        _ = try await local.importPersonalStudyData(from: file, forSync: true)
        #expect(try await local.highlightSets().first?.moduleID == "first-study")
    }

    @Test func handImportLeavesTheHighlightModuleIDNull() async throws {
        let (local, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let (remote, remoteRoot) = library()
        defer { try? FileManager.default.removeItem(at: remoteRoot) }
        try await set(in: remote, at: remoteRoot, dated: 41)
        let file = try await document(of: remote, in: remoteRoot)
        _ = try await local.importPersonalStudyData(from: file)
        #expect(try await local.highlightSets().map(\.moduleID) == [nil])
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
        try await library.saveHighlightSet(LampHighlightSet(id: setID, name: "Study", translationID: "KJV"))
        try await library.recordHighlightSetModuleID("phone-study", forSet: setID)
        let renamed = try await library.saveHighlightSet(LampHighlightSet(
            id: setID, name: "Psalms", translationID: "KJV"
        ))
        #expect(renamed.moduleID == "phone-study")
        let stored = try await library.highlightSets(translationID: "KJV")
        #expect(stored.first?.name == "Psalms")
        #expect(stored.first?.moduleID == "phone-study")
    }

    @Test func recordingADefaultSetsModuleDoesNotMakeItANewerEdit() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = "personal-highlights:HEB1"
        try await library.saveVerseHighlight(translationID: "HEB1", reference: 43_011_035, startOffset: 0, endOffset: 1)
        // Put both dates in the past so even a write in the same millisecond shows up.
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: "UPDATE highlight_sets SET last_modified = 42 WHERE id = ?", arguments: [id])
            try db.execute(sql: """
                UPDATE personal_sync_ledger SET present_since = 42001 WHERE kind = ? AND item_key = ?
                """, arguments: [LampPersonalItemKind.highlightSet.rawValue, id])
        }

        try await library.recordHighlightSetModuleID("personal-highlights-HEB1", forSet: id)
        let stored = try await library.highlightSets(translationID: "HEB1")
        #expect(stored.first?.moduleID == "personal-highlights-HEB1")
        #expect(stored.first?.lastModified == Date(timeIntervalSince1970: 42))
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.entry(.highlightSet, id)?.presentSince == 42001)
    }

    @Test func aHistoricalPhoneModuleIDCanBeRecordedAndCleared() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveHighlightSet(LampHighlightSet(id: setID, name: "Study", translationID: "KJV"))
        try await library.recordHighlightSetModuleID("kjv+-highlights", forSet: setID)
        #expect(try await library.highlightSets().first?.moduleID == "kjv+-highlights")
        try await library.recordHighlightSetModuleID(nil, forSet: setID)
        #expect(try await library.highlightSets().map(\.moduleID) == [nil])
    }

    @Test func recordingAModuleRequiresAnExistingSetWithTheExactID() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveVerseHighlight(
            translationID: "KJV", reference: 43_011_035, startOffset: 0, endOffset: 1, setID: "caf\u{e9}"
        )
        // Swift considers these spellings equal, but only the composed ID exists in SQLite.
        let missing = "cafe\u{301}"
        await #expect(throws: LampLibraryError.invalidPersonalContent("Highlight set \(missing) does not exist.")) {
            try await library.recordHighlightSetModuleID("phone-study", forSet: missing)
        }
        await #expect(throws: LampLibraryError.self) {
            try await library.recordHighlightSetModuleID("phone-study", forSet: "caf\u{e9}\0other")
        }
        #expect(try await library.highlightSets().map(\.moduleID) == [nil])
    }

    @Test func aRecordedModuleIDCannotBeEmptyOrContainNUL() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveHighlightSet(LampHighlightSet(id: setID, name: "Study", translationID: "KJV"))
        for invalid in ["", "phone\0study"] {
            await #expect(throws: LampLibraryError.self) {
                try await library.recordHighlightSetModuleID(invalid, forSet: setID)
            }
        }
    }

    @Test func savingASetIgnoresAnySuppliedModuleID() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = try await library.saveHighlightSet(LampHighlightSet(
            id: setID, name: "Study", translationID: "KJV", moduleID: "ignored"
        ))
        #expect(saved.moduleID == nil)
        #expect(try await library.highlightSets().first?.moduleID == nil)
        try await library.recordHighlightSetModuleID("phone-study", forSet: setID)
        let renamed = try await library.saveHighlightSet(LampHighlightSet(
            id: setID, name: "Psalms", translationID: "KJV", moduleID: "kjv+-highlights"
        ))
        #expect(renamed.moduleID == "phone-study")
        #expect(try await library.highlightSets().first?.moduleID == "phone-study")
    }

    @Test func savingASetRejectsADefaultSetID() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = "personal-highlights:NASB"
        await #expect(throws: LampLibraryError.unsafeModuleIdentifier(id)) {
            try await library.saveHighlightSet(LampHighlightSet(id: id, name: "My Highlights", translationID: "HEB1"))
        }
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
