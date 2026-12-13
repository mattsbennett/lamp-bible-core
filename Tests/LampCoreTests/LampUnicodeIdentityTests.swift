import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

/// Both spellings can coexist in SQLite even on a volume where two
/// filenames differing only in normalization cannot.
struct LampUnicodeIdentityTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func database(in root: URL, sql: String) async throws -> URL {
        let dbURL = root.appendingPathComponent("source.sqlite")
        try await DatabaseQueue(path: dbURL.path).write { db in try db.execute(sql: sql) }
        return dbURL
    }

    @Test func unicodeBundleIDsKeepTheirOwnBooks() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = try await database(in: root, sql: """
            CREATE TABLE translations (id TEXT PRIMARY KEY, name TEXT, abbreviation TEXT, language TEXT);
            INSERT INTO translations VALUES ('Café', 'First', 'A', 'en'), ('Cafe\u{301}', 'Second', 'B', 'en');
            CREATE TABLE translation_books (translation_id TEXT, book_number INTEGER, chapter_count INTEGER);
            INSERT INTO translation_books VALUES ('Café', 1, 50), ('Cafe\u{301}', 2, 40);
            """)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"), bundledModulesArchiveURL: bundle)
        let modules = try await library.installedModules()
        #expect(modules.map { LampExactID($0.id) } == [LampExactID("Café"), LampExactID("Cafe\u{301}")])
        #expect(modules.map(\.coveredBooks) == [[1: 50], [2: 40]])
    }

    @Test func unicodeBookNamesWithRepeatedNumberUseFirstRow() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = try await database(in: root, sql: """
            CREATE TABLE translations (id TEXT PRIMARY KEY, name TEXT, abbreviation TEXT, language TEXT);
            INSERT INTO translations VALUES ('T', 'Translation', 'T', 'en');
            CREATE TABLE translation_books (
                translation_id TEXT, book_number INTEGER, book_id TEXT, name TEXT, testament TEXT, chapter_count INTEGER
            );
            INSERT INTO translation_books VALUES ('T', 1, 'Gen', 'Café', 'OT', 1), ('T', 1, 'Gen', 'Cafe\u{301}', 'OT', 2);
            """)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"), bundledModulesArchiveURL: bundle)
        let agent = LampAgentLibrary(library: library)
        await #expect(throws: LampAgentError.invalidReference("Genesis 2")) {
            try await agent.readPassage(reference: "Genesis 2")
        }
    }

    @Test func unicodeDevotionalImportMatchesOnlyTheExactWriting() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        for (id, body) in [("Café", "First"), ("Cafe\u{301}", "Second")] {
            try await library.savePersonalDevotional(LampDevotional(
                id: id, moduleID: "personal-devotionals", moduleName: "My Writing",
                title: body, content: body, created: time, lastModified: time
            ), preserveLastModified: true)
        }
        let file = root.appendingPathComponent("writing.json")
        for id in ["Café", "Cafe\u{301}"] {
            let document = try await library.personalDevotionalDocument(id: id)
            #expect(LampExactID.same(document.moduleID, id))
            try document.jsonData.write(to: file)
            #expect(try await library.importPersonalDevotional(from: file, forSync: true).isEmpty)
        }
        #expect(try await library.pendingSyncConflicts().isEmpty)
        #expect(try await library.personalDevotionals().map(\.content) == ["First", "Second"])
    }

    @Test func unicodeHighlightSetsKeepTheirMetadataMarksAndThemes() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try await database(in: root, sql: """
            CREATE TABLE highlight_sets (
                id TEXT PRIMARY KEY, module_id TEXT, name TEXT, description TEXT, translation_id TEXT,
                created INTEGER, last_modified INTEGER
            );
            INSERT INTO highlight_sets VALUES ('Café', 'source', 'First', NULL, 'T', 1, 2),
                                              ('Cafe\u{301}', 'source', 'Second', NULL, 'T', 3, 4);
            CREATE TABLE highlights (
                id INTEGER PRIMARY KEY, set_id TEXT, ref INTEGER, sc INTEGER, ec INTEGER, style INTEGER, color TEXT
            );
            INSERT INTO highlights VALUES (1, 'Café', 1001001, 0, 1, 0, NULL), (2, 'Cafe\u{301}', 1001001, 0, 1, 0, NULL);
            CREATE TABLE highlight_themes (set_id TEXT, color TEXT, style INTEGER, name TEXT, description TEXT);
            INSERT INTO highlight_themes VALUES ('Café', 'FFFF00', 0, 'One', NULL), ('Cafe\u{301}', '00FF00', 0, 'Two', NULL);
            """)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let source = root.appendingPathComponent("source.lamp")
        try LampZlib.compress(Data(contentsOf: db)).write(to: source)
        _ = try await library.importPersonalStudyData(from: source)
        let sets = try await library.highlightSets()
        #expect(sets.map { LampExactID($0.id) } == [LampExactID("Café"), LampExactID("Cafe\u{301}")])
        #expect(sets.map(\.name) == ["First", "Second"])
        let marks = try await library.verseHighlights(translationID: "T", reference: 1001001)
        #expect(Set(marks.map { LampExactID($0.setID) }).count == 2)
        #expect(try await library.highlightThemes(setID: "Café").map(\.name) == ["One"])
        #expect(try await library.highlightThemes(setID: "Cafe\u{301}").map(\.name) == ["Two"])
    }
}
