import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

/// Both spellings can coexist in SQLite even on a volume where two
/// filenames differing only in normalization cannot.
struct LampUnicodeTrapTests {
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

    @Test func bundledIDsKeepFirstModule() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = try await database(in: root, sql: """
            CREATE TABLE translations (id TEXT PRIMARY KEY, name TEXT, abbreviation TEXT, language TEXT);
            INSERT INTO translations VALUES ('Café', 'First', 'A', 'en'), ('Cafe\u{301}', 'Second', 'B', 'en');
            """)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"), bundledModulesArchiveURL: bundle)
        let modules = try await library.installedModules()
        #expect(modules.map(\.name) == ["First"])
    }

    @Test func repeatedBookNumberUsesLastChapterCount() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = try await database(in: root, sql: """
            CREATE TABLE translations (id TEXT PRIMARY KEY, name TEXT, abbreviation TEXT, language TEXT);
            INSERT INTO translations VALUES ('T', 'Translation', 'T', 'en');
            CREATE TABLE translation_books (
                translation_id TEXT, book_number INTEGER, book_id TEXT, name TEXT, testament TEXT, chapter_count INTEGER
            );
            INSERT INTO translation_books VALUES ('T', 1, 'Gen', 'Café', 'OT', 1), ('T', 1, 'Gen', 'Cafe\u{301}', 'OT', 2);
            CREATE TABLE translation_verses (
                translation_id TEXT, ref INTEGER, book INTEGER, chapter INTEGER, verse INTEGER, text TEXT, paragraph INTEGER
            );
            INSERT INTO translation_verses VALUES ('T', 1002001, 1, 2, 1, 'Thus the heavens', 0);
            """)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"), bundledModulesArchiveURL: bundle)
        let modules = try await library.installedModules()
        #expect(modules.map(\.coveredBooks) == [[1: 2]])
        let agent = LampAgentLibrary(library: library)
        let passages = try await agent.readPassage(reference: "Genesis 2")
        #expect(passages.first?.verses.map(\.referenceID) == [1002001])
    }

    @Test func devotionalImportUsesFirstWriting() async throws {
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
        // At the same timestamp the second writing would cause an import conflict.
        let document = try await library.personalDevotionalDocument(id: "Café")
        try document.jsonData.write(to: file)
        #expect(try await library.importPersonalDevotional(from: file).isEmpty)
    }

    @Test func highlightIDsKeepFirstMetadata() async throws {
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
            INSERT INTO highlights VALUES (1, 'Café', 1001001, 0, 1, 0, NULL), (2, 'Cafe\u{301}', 1001001, 2, 3, 0, NULL);
            """)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let source = root.appendingPathComponent("source.lamp")
        try LampZlib.compress(Data(contentsOf: db)).write(to: source)
        _ = try await library.importPersonalStudyData(from: source)
        let sets = try await library.highlightSets()
        #expect(sets.map(\.name) == ["First"])
    }

    @Test func footnoteLabelsKeepFirstNumber() {
        let notes = LampDevotionalFootnotes.Numbered(
            source: "One[^Café] two[^Cafe\u{301}]", content: "",
            footnotes: [
                .init(number: 1, label: "Café", content: "First"),
                .init(number: 2, label: "Cafe\u{301}", content: "Second"),
            ]
        )
        #expect(LampDevotionalFootnotes.displayContent(notes) == "One¹ two¹")
    }

    @Test func repeatedMarkHasOneStanding() {
        let id = UUID()
        let plan = LampWritingReview.RestorePlan(edits: [
            .init(markID: id, range: NSRange(location: 2, length: 1),
                  replacement: "Cafe\u{301}", discarded: "B", unread: true),
            .init(markID: id, range: NSRange(location: 0, length: 1),
                  replacement: "Café", discarded: "A", unread: true),
        ])
        let held = plan.applied(to: "A B")
        #expect(plan.standingByMark(from: held, in: held) == [id: .stands])
    }
}
