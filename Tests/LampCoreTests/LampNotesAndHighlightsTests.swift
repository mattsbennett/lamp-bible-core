import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

struct LampNotesAndHighlightsTests {
    typealias Query = LampNotesAndHighlights

    // The phone's shared database has the note archive columns, but the
    // highlight sets have both a local set ID and a module ID.
    private func phone() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.execute(sql: LampPersonalNotesFile.schema)
            try db.execute(sql: """
                CREATE TABLE modules (id TEXT PRIMARY KEY, name TEXT NOT NULL);
                INSERT INTO modules VALUES ('mine', 'My Notes'), ('study', 'Study');
                CREATE TABLE highlight_sets (
                    id TEXT PRIMARY KEY, module_id TEXT NOT NULL, name TEXT NOT NULL, description TEXT,
                    translation_id TEXT NOT NULL, created INTEGER NOT NULL, last_modified INTEGER NOT NULL
                );
                CREATE TABLE highlights (
                    id INTEGER PRIMARY KEY AUTOINCREMENT, set_id TEXT NOT NULL, ref INTEGER NOT NULL,
                    sc INTEGER NOT NULL, ec INTEGER NOT NULL, style INTEGER NOT NULL DEFAULT 0, color TEXT
                );
                CREATE INDEX idx_highlights_ref ON highlights(ref);
                CREATE TABLE personal_sync_ledger (
                    kind TEXT, item_key TEXT, present_since INTEGER, deleted_at INTEGER, PRIMARY KEY(kind, item_key)
                );
                INSERT INTO highlight_sets VALUES ('set', 'marks', 'My marks', NULL, 'T', 1, 12);
                """)
        }
        return queue
    }

    private func populate(_ db: Database) throws {
        try db.execute(sql: """
            INSERT INTO note_entries (id, module_id, verse_id, book, chapter, verse, content, last_modified) VALUES
                ('first', 'mine', 1001001, 1, 1, 1, '100% grace', 10),
                ('é', 'study', 1001002, 1, 1, 2, 'Peace', 15),
                ('e\u{301}', 'study', 1001002, 1, 1, 2, 'Hope', 15);
            INSERT INTO highlights VALUES
                (1, 'set', 1001002, 2, 5, 0, '#34c759'), (2, 'set', 1001002, 0, 1, 1, NULL);
            """)
        let key = LampPersonalDeletionLedger.highlightKey(
            setID: "set", reference: 1_001_002, start: 2, end: 5, style: 0, color: "#34c759")
        try LampPersonalLedgerStore.recordSave(db, .highlight, key, at: 15_001)
    }

    @Test func phoneVerseLabelsLeaveRoomForNoteText() throws {
        try phone().write { db in
            try db.execute(sql: """
                INSERT INTO note_entries (id, module_id, verse_id, book, chapter, verse, title, content, last_modified) VALUES
                    ('a', 'mine', 1001000, 1, 1, 0, 'General Notes', 'Overview', 10),
                    ('b', 'mine', 1001001, 1, 1, 1, 'v.1', 'First light', 11),
                    ('c', 'mine', 1001002, 1, 1, 2, 'v.2 and beyond', 'More light', 12),
                    ('d', 'mine', 1001003, 1, 1, 3, 'vv.3-5', 'Evening', 13);
                """)
            let page = try Query().page(in: db)
            #expect(page.items.map(\.excerpt) == ["Overview", "First light", "v.2 and beyond\nMore light", "Evening"])
            let search = Query(text: "light")
            let first = try search.page(in: db, limit: 1)
            #expect(first.items.first?.excerpt == "First light")
            let cursor = try #require(first.next)
            let last = try search.page(in: db, after: cursor, limit: 1)
            #expect(last.items.first?.excerpt == "v.2 and beyond\nMore light")
            #expect(last.next == nil)
        }
    }

    @Test func emptyAndZeroLimitsHaveNoContinuation() throws {
        try phone().write { db in
            let empty = try Query().page(in: db)
            #expect(empty.items.isEmpty && empty.next == nil)
            try populate(db)
            let zero = try Query().page(in: db, limit: 0)
            #expect(zero.items.isEmpty && zero.next == nil)
        }
    }

    @Test func byteDistinctTiesResumeAcrossKindsAfterAnEarlierInsertion() throws {
        try phone().write { db in
            try populate(db)
            let query = Query()
            let first = try query.page(in: db, limit: 2)
            #expect(first.items.map(\.excerpt) == ["100% grace", "Hope"])
            try db.execute(sql: "INSERT INTO highlights VALUES (3, 'set', 1001001, 1, 3, 0, NULL)")
            let firstCursor = try #require(first.next)
            let second = try query.page(in: db, after: firstCursor, limit: 2)
            #expect(second.items.map(\.excerpt) == ["Peace", ""])
            try db.execute(sql: "UPDATE highlight_sets SET module_id = 'reassigned'")
            let secondCursor = try #require(second.next)
            let last = try query.page(in: db, after: secondCursor, limit: 2)
            #expect(last.items.map(\.color) == [LampHighlightPalette.fallback.hex])
            #expect(last.next == nil)
            #expect(Set((first.items + second.items + last.items).map(\.id)).count == 5)
        }
    }

    @Test func dateOrderMergesStoresAndUsesTheMarksOwnMilliseconds() throws {
        try phone().write { db in
            try populate(db)
            var cursor: Query.Cursor?
            var rows: [Query.Item] = []
            for _ in 0..<3 {
                let notes = try Query(kind: .note, order: .dateChanged).page(in: db, after: cursor, limit: 2)
                let marks = try Query(kind: .highlight, order: .dateChanged).page(in: db, after: cursor, limit: 2)
                let page = notes.merging(marks)
                rows += page.items
                cursor = page.next
            }
            #expect(cursor == nil)
            #expect(rows.map(\.excerpt) == ["", "Hope", "Peace", "", "100% grace"])
            #expect(rows.map(\.lastModified) == [15.001, 15, 15, 12, 10].map { Date(timeIntervalSince1970: $0) })
            #expect(rows.first?.moduleID == "marks")
            #expect(rows.first?.setID == "set")
        }
    }

    @Test func searchIncludesFootnotesAndKeepsOriginalExcerptOffsets() throws {
        try phone().write { db in
            try populate(db)
            let prefix = String(repeating: "İ", count: 100)
            try db.execute(sql: """
                UPDATE note_entries SET content = ?, footnotes_json = ?
                WHERE id = 'first'
                """, arguments: [prefix + "anchor pêche", #"[{"id":"marker","content":"orchard"}]"#])
            #expect(try Query(text: "orchard").page(in: db).items.first?.excerpt.contains("orchard") == true)
            #expect(try Query(text: "marker").page(in: db).items.isEmpty)
            #expect(try Query(text: "peche").page(in: db).items.count == 1)
            #expect(try Query(text: "anchor").page(in: db).items.first?.excerpt ==
                String(prefix.suffix(60)) + "anchor pêche")
        }
    }

    @Test func filtersMatchNoteTextAndNormalizedColors() throws {
        try phone().write { db in
            try populate(db)
            let notes = try Query(kind: .note).page(in: db)
            #expect(notes.items.map(\.moduleName) == ["My Notes", "Study", "Study"])
            #expect(try Query(text: "% GRACE").page(in: db).items.map(\.excerpt) == ["100% grace"])
            #expect(try Query(kind: .note, color: "34C759").page(in: db).items.isEmpty)
            #expect(try Query(kind: .highlight, text: "Hope").page(in: db).items.isEmpty)
            let marks = try Query(color: " #34C759 ").page(in: db).resolvingHighlights { translation, references in
                #expect(translation == "T" && references == [1_001_002])
                return [1_001_002: "🌱 One world"]
            }
            #expect(marks.items.map(\.excerpt) == ["One"])
            #expect(marks.items.map(\.color) == [LampHighlightPalette.green.hex])
        }
    }

    @Test func aLargeSetResolvesOnlyOnePageOfVerses() throws {
        try phone().write { db in
            try db.execute(sql: """
                WITH RECURSIVE refs(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM refs WHERE i < 12000)
                INSERT INTO highlights(set_id, ref, sc, ec) SELECT 'set', 1001000+i, 1, 3 FROM refs
                """)
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM highlights") == 12_000)
            let query = Query()
            let first = try query.page(in: db, limit: 37)
            let firstCursor = try #require(first.next)
            let second = try query.page(in: db, after: firstCursor, limit: 37)
            var fetched = 0
            let resolved = second.resolvingHighlights { _, references in
                fetched += references.count
                return Dictionary(uniqueKeysWithValues: references.map { ($0, "ABCD") })
            }
            #expect(fetched == 37)
            #expect(resolved.items.map(\.reference) == Array(1_001_038...1_001_074))
            #expect(resolved.items.allSatisfy { $0.excerpt == "BC" })
            #expect(resolved.next != nil)
        }
    }

    @Test func libraryPagesRangesAndInstalledModulesAlongsideEditableWork() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let personal = LampPersonalModule.notes.id
        let ref = 1_001_001
        _ = try await library.createEditableModule(kind: .notes, name: "Study", id: "study")
        try await library.setPersonalVerseNote(reference: ref, content: "Opening", verseReferences: [ref + 4, ref + 1])
        try await library.setPersonalVerseNote(reference: ref, moduleID: "study", content: "Other")
        let archive = root.appendingPathComponent("book.lamp")
        try LampPersonalNotesFile.archive(
            [LampVerseNote(id: "book:1001001", moduleID: "book", reference: ref, content: "Printed")],
            moduleID: "book", name: "Book"
        ).write(to: archive)
        _ = try await library.install(from: archive)
        let marks = root.appendingPathComponent("marks.lamp")
        let json = #"""
        {"meta":{"schemaVersion":"1.0","id":"marks","type":"highlights","name":"Marks","translationId":"T","setId":"set"},
         "verses":[{"ref":1001001,"highlights":[{"sc":0,"ec":2,"style":0}]}]}
        """#
        _ = try LampModuleCompiler().compile(data: Data(json.utf8), sourceFilename: "marks.json", destinationURL: marks)
        _ = try await library.install(from: marks)
        let mark = try await library.saveVerseHighlight(
            translationID: "T", reference: ref, startOffset: 0, endOffset: 2)
        let first = try await library.notesAndHighlights(limit: 2)
        #expect(first.items.map(\.moduleID) == [personal, "study"])
        #expect(first.items.first?.endReference == ref + 4)
        let firstCursor = try #require(first.next)
        let next = try await library.notesAndHighlights(after: firstCursor, limit: 2)
        #expect(next.items.map(\.moduleID) == ["book", mark.setID])
        #expect(next.items.first?.excerpt == "Printed")
        let nextCursor = try #require(next.next)
        let final = try await library.notesAndHighlights(after: nextCursor, limit: 2)
        #expect(final.items.map(\.moduleID) == ["marks"])
        #expect(final.items.first?.isInstalled == true)
        #expect(final.items.first?.lastModified == nil)
        #expect(final.next == nil)
        #expect(try await library.notesAndHighlights(.init(text: "OTHER")).items.map(\.moduleID) == ["study"])
    }
}
