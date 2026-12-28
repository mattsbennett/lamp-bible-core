import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// A client can work out a file's kind before it hands the file over, and
/// core decides again as it writes. Files without a `module_format` can be
/// read as two kinds.
struct LampExpectedKindTests {
    private typealias Refusal = LampPortableModuleInspector.InspectionError

    private struct Fixture {
        let root: URL
        let library: LampLibrary

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-expected-kind-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            library = LampLibrary(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        }

        /// The archive at `source`, with `sql` run on its database.
        func changed(_ source: URL, by sql: String) throws -> URL {
            let database = root.appendingPathComponent("\(UUID().uuidString).sqlite")
            try LampZlib.decompress(Data(contentsOf: source)).write(to: database)
            let queue = try DatabaseQueue(path: database.path)
            try queue.write { try $0.execute(sql: sql) }
            try queue.close()
            let folder = root.appendingPathComponent("Changed", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(source.lastPathComponent)
            try LampPublishedSQLite.pack(fileAt: database, to: url)
            return url
        }

        /// The inspector reads it as a book, and the library as a commentary.
        func bookOrCommentary() throws -> URL {
            try changed(SyncModuleFixture.studyBook(in: root), by: """
                DROP TABLE module_format;
                CREATE TABLE series_meta (id TEXT, name TEXT, abbreviation TEXT);
                INSERT INTO series_meta VALUES ('study', 'Study', 'S');
                """)
        }

        /// The inspector reads it as highlights, and the import as notes.
        func highlightsOrNotes() throws -> URL {
            let source = root.appendingPathComponent("marks.lamp")
            let database = root.appendingPathComponent("marks.sqlite")
            let queue = try DatabaseQueue(path: database.path)
            try queue.write { db in
                try db.execute(sql: """
                    CREATE TABLE module_meta (id TEXT, name TEXT);
                    INSERT INTO module_meta VALUES ('marks', 'Marks');
                    CREATE TABLE highlight_sets (id TEXT PRIMARY KEY, module_id TEXT, name TEXT, description TEXT,
                        translation_id TEXT, created INTEGER, last_modified INTEGER);
                    INSERT INTO highlight_sets VALUES ('set', 'marks', 'Marks', NULL, 'BSBs', 1700000000, 1700000000);
                    CREATE TABLE highlights (id INTEGER PRIMARY KEY, set_id TEXT, ref INTEGER, sc INTEGER, ec INTEGER,
                        style INTEGER, color TEXT);
                    INSERT INTO highlights VALUES (1, 'set', 1001001, 0, 5, 0, '#FFCC00');
                    CREATE VIEW note_entries AS SELECT 'marks:1001001' AS id, 'marks' AS module_id, 1001001 AS verse_id,
                        1 AS book, 1 AS chapter, 1 AS verse, 'Note' AS title, 'Daybreak' AS content,
                        NULL AS verse_refs_json, 1700000000 AS last_modified, NULL AS footnotes_json;
                    """)
            }
            try queue.close()
            try LampPublishedSQLite.pack(fileAt: database, to: source)
            return source
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func anInstallReadAsAnotherKindIsRefusedBeforeAnythingIsStored() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try fixture.bookOrCommentary()
        let inspected = try LampPortableModuleInspector.inspect(compressedData: Data(contentsOf: file)).kind
        #expect(inspected == .book)

        let refusal = Refusal.wrongKind(expected: .book, actual: .commentary)
        await #expect(throws: refusal) {
            try await fixture.library.installReporting(from: file, expectedKind: inspected)
        }
        await #expect(throws: refusal) {
            try await fixture.library.installReporting(from: file, dating: .keepSourceDate, expectedKind: inspected)
        }
        #expect(try await fixture.library.installedModules().isEmpty)
        let staging = fixture.library.rootURL.appendingPathComponent(LampLibrary.importStagingFolderName)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? []).isEmpty)

        #expect(try await fixture.library.installReporting(from: file, expectedKind: .commentary).module.kind == .commentary)
        #expect(try await fixture.library.installReporting(from: file).module.kind == .commentary)
    }

    @Test func studyDataReadAsAnotherKindIsRefusedBeforeAnythingIsMerged() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try fixture.highlightsOrNotes()
        let inspected = try LampPortableModuleInspector.inspect(compressedData: Data(contentsOf: file)).kind
        #expect(inspected == .highlights)

        await #expect(throws: Refusal.wrongKind(expected: .highlights, actual: .notes)) {
            try await fixture.library.importPersonalStudyData(from: file, expectedKind: inspected)
        }
        #expect(try await fixture.library.verseNotes().isEmpty)
        #expect(try await fixture.library.highlightSets().isEmpty)

        #expect(try await fixture.library.importPersonalStudyData(from: file, expectedKind: .notes).importedCount == 1)
    }

    @Test func highlightsAreRefusedWhereNotesWereExpected() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try fixture.changed(fixture.highlightsOrNotes(), by: "DROP VIEW note_entries")
        await #expect(throws: Refusal.wrongKind(expected: .notes, actual: .highlights)) {
            try await fixture.library.importPersonalStudyData(from: file, expectedKind: .notes)
        }
        #expect(try await fixture.library.highlightSets().isEmpty)
        #expect(try await fixture.library.importPersonalStudyData(from: file, expectedKind: .highlights).importedCount == 1)
    }

    @Test func notesInJSONAreRefusedWhereHighlightsWereExpected() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = fixture.root.appendingPathComponent("study.json")
        try Data(#"""
            {"meta":{"schemaVersion":"1.1","id":"study","type":"notes","name":"Study Notes"},
             "book":"Genesis","bookNumber":1,"chapters":[{"chapter":1,"verses":[
               {"sv":1001001,"commentary":{"text":"Daybreak"}}]}]}
            """#.utf8).write(to: file)
        await #expect(throws: Refusal.wrongKind(expected: .highlights, actual: .notes)) {
            try await fixture.library.importPersonalStudyData(from: file, expectedKind: .highlights)
        }
        #expect(try await fixture.library.verseNotes().isEmpty)
        #expect(try await fixture.library.importPersonalStudyData(from: file, expectedKind: .notes).importedCount == 1)
        #expect(try await fixture.library.verseNotes().count == 1)
    }

    @Test func anEditableModuleOfAnotherKindIsRefusedBeforeItIsMade() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try SyncModuleFixture.study.file(in: fixture.root, content: "Daybreak")
        await #expect(throws: Refusal.wrongKind(expected: .devotional, actual: .notes)) {
            try await fixture.library.importEditableModule(from: file, expectedKind: .devotional)
        }
        #expect(try await fixture.library.editableModules().isEmpty)
        #expect(try await fixture.library.importEditableModule(from: file, expectedKind: .notes).module.kind == .notes)
    }
}
