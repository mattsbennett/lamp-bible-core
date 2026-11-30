import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

/// A heading's kind as `LampLibrary.chapter` reads it: typed where the file
/// carries it, a section where it does not, and the stored name kept.
struct LampHeadingKindReaderTests {
    private static let source = #"""
        {
          "meta": {
            "schemaVersion": "1.0", "id": "KINDS", "type": "translation",
            "name": "Kinds", "abbreviation": "KND", "language": "en"
          },
          "books": [{
            "id": "Ps", "name": "Psalms", "number": 19, "testament": "OT",
            "chapters": [{
              "chapter": 119,
              "headings": [
                {"beforeVerse": 1, "level": 1, "text": "Book Five", "kind": "division"},
                {"beforeVerse": 1, "level": 2, "text": "Of David.", "kind": "superscription"},
                {"beforeVerse": 1, "level": 2, "text": "ALEPH", "kind": "acrostic"},
                {"beforeVerse": 2, "level": 1, "text": "The Law", "kind": "section"},
                {"beforeVerse": 2, "level": 2, "text": "She", "kind": "speaker"},
                {"beforeVerse": 3, "level": 1, "text": "Plain"},
                {"beforeVerse": 3, "level": 2, "text": "Some manuscripts", "kind": "note"},
                {"beforeVerse": 3, "level": 2, "text": "Later", "kind": "psalm-book"}
              ],
              "verses": [
                {"v": 1, "ref": 19119001, "content": {"text": "Blessed are those whose way is blameless"}},
                {"v": 2, "ref": 19119002, "content": {"text": "Blessed are those who keep his testimonies"}},
                {"v": 3, "ref": 19119003, "content": {"text": "who also do no wrong"}}
              ]
            }]
          }]
        }
        """#

    @Test func aTranslationWithKindsReadsEachBackTyped() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let moduleURL = try fixture.compile()
        _ = try LampPortableModuleInspector.inspect(
            compressedData: try Data(contentsOf: moduleURL), requireImportSchema: true
        )

        let library = LampLibrary(rootURL: fixture.url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let headings = try await library.chapter(moduleID: "KINDS", bookNumber: 19, chapterNumber: 119).headings
        #expect(headings.map(\.text) == [
            "Book Five", "Of David.", "ALEPH", "The Law", "She", "Plain", "Some manuscripts", "Later",
        ])
        #expect(headings.map(\.kind) == [
            .division, .superscription, .acrostic, .section, .speaker, .section, .note, .section,
        ])
        // A section is stored as none; an unknown kind is kept as written.
        #expect(headings.map(\.rawKind) == [
            "division", "superscription", "acrostic", nil, "speaker", nil, "note", "psalm-book",
        ])
        #expect(headings.map(\.level) == [1, 2, 2, 1, 2, 1, 2, 2])
        #expect(try await library.searchTranslations(query: "testimonies").map(\.displayReference) == ["Psalms 119:2"])
    }

    /// A translation compiled before kinds has no `headings.kind`. It reads,
    /// every heading a section, searches, and passes the import check.
    @Test func aTranslationWrittenBeforeKindsReadsSearchesAndImports() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let compiled = try fixture.compile()
        let database = fixture.url.appendingPathComponent("old.sqlite")
        try LampZlib.decompress(try Data(contentsOf: compiled), to: database)
        try await DatabaseQueue(path: database.path).write { db in
            try db.execute(sql: "ALTER TABLE headings DROP COLUMN kind")
            let columns = try Row.fetchAll(db, sql: "PRAGMA table_info(headings)").map { $0["name"] as String }
            #expect(columns == ["id", "book", "chapter", "before_verse", "level", "text"])
        }
        let moduleURL = fixture.url.appendingPathComponent("old").appendingPathComponent("KINDS.lamp")
        try FileManager.default.createDirectory(at: moduleURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try LampZlib.compress(fileAt: database, to: moduleURL)
        _ = try LampPortableModuleInspector.inspect(
            compressedData: try Data(contentsOf: moduleURL), requireImportSchema: true
        )

        let library = LampLibrary(rootURL: fixture.url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let headings = try await library.chapter(moduleID: "KINDS", bookNumber: 19, chapterNumber: 119).headings
        #expect(headings.count == 8)
        #expect(headings.allSatisfy { $0.kind == .section && $0.rawKind == nil })
        #expect(try await library.searchTranslations(query: "testimonies").map(\.displayReference) == ["Psalms 119:2"])
    }

    /// A kind is read only where it is stored as text: a BLOB holding a
    /// kind's UTF-8 is none, and a section. (A number written to the TEXT
    /// column is stored as text, so a BLOB is what reaches the reader.)
    @Test func aKindStoredAsABlobReadsAsASection() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let compiled = try fixture.compile()
        let database = fixture.url.appendingPathComponent("odd.sqlite")
        try LampZlib.decompress(try Data(contentsOf: compiled), to: database)
        try await DatabaseQueue(path: database.path).write { db in
            try db.execute(sql: "UPDATE headings SET kind = CAST('speaker' AS BLOB) WHERE text = 'Book Five'")
            let stored = try String.fetchOne(db, sql: "SELECT typeof(kind) FROM headings WHERE text = 'Book Five'")
            #expect(stored == "blob")
        }
        let moduleURL = fixture.url.appendingPathComponent("odd").appendingPathComponent("KINDS.lamp")
        try FileManager.default.createDirectory(at: moduleURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try LampZlib.compress(fileAt: database, to: moduleURL)

        let library = LampLibrary(rootURL: fixture.url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let headings = try await library.chapter(moduleID: "KINDS", bookNumber: 19, chapterNumber: 119).headings
        #expect(headings.first?.text == "Book Five")
        #expect(headings.first?.kind == .section)
        #expect(headings.first?.rawKind == nil)
        // The rest, stored as text, read as they always did.
        #expect(headings.dropFirst().map(\.kind) == [.superscription, .acrostic, .section, .speaker, .section, .note, .section])
    }

    /// The phone's combined layout, with `translation_headings.kind` from
    /// its v47 migration and without.
    @Test(arguments: [true, false])
    func aCombinedTranslationReadsKindsWhereItHasThem(_ withKind: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = fixture.url.appendingPathComponent("FULL.sqlite")
        try await DatabaseQueue(path: database.path).write { db in
            try db.execute(sql: """
                CREATE TABLE translations (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, abbreviation TEXT, language TEXT
                );
                CREATE TABLE translation_books (
                    id TEXT PRIMARY KEY, translation_id TEXT NOT NULL,
                    book_number INTEGER NOT NULL, book_id TEXT NOT NULL,
                    name TEXT NOT NULL, testament TEXT NOT NULL, chapter_count INTEGER NOT NULL
                );
                CREATE TABLE translation_verses (
                    id INTEGER PRIMARY KEY, translation_id TEXT NOT NULL,
                    ref INTEGER NOT NULL, book INTEGER NOT NULL,
                    chapter INTEGER NOT NULL, verse INTEGER NOT NULL,
                    text TEXT NOT NULL, paragraph INTEGER DEFAULT 0
                );
                CREATE VIRTUAL TABLE translation_verses_fts USING fts5(
                    text, content='translation_verses', content_rowid='id'
                );
                CREATE TABLE translation_headings (
                    id INTEGER PRIMARY KEY, translation_id TEXT NOT NULL,
                    book INTEGER NOT NULL, chapter INTEGER NOT NULL,
                    before_verse INTEGER NOT NULL, level INTEGER NOT NULL, text TEXT NOT NULL
                    \(withKind ? ", kind TEXT" : "")
                );
                INSERT INTO translations VALUES ('FULL', 'Full', 'FUL', 'en');
                INSERT INTO translation_books VALUES ('FULL:22', 'FULL', 22, 'Song', 'Song of Songs', 'OT', 8);
                INSERT INTO translation_verses VALUES (1, 'FULL', 22001002, 22, 1, 2, 'Let him kiss me', 0);
                INSERT INTO translation_verses_fts(translation_verses_fts) VALUES('rebuild');
                INSERT INTO translation_headings (id, translation_id, book, chapter, before_verse, level, text)
                VALUES (1, 'FULL', 22, 1, 2, 1, 'The Bride'), (2, 'FULL', 22, 1, 2, 2, 'She');
                """)
            if withKind {
                try db.execute(sql: "UPDATE translation_headings SET kind = 'speaker' WHERE id = 2")
            }
        }
        let moduleURL = fixture.url.appendingPathComponent("FULL.lamp")
        try LampZlib.compress(fileAt: database, to: moduleURL)

        let library = LampLibrary(rootURL: fixture.url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let headings = try await library.chapter(moduleID: "FULL", bookNumber: 22, chapterNumber: 1).headings
        #expect(headings.map(\.text) == ["The Bride", "She"])
        #expect(headings.map(\.kind) == (withKind ? [.section, .speaker] : [.section, .section]))
        #expect(headings.map(\.rawKind) == (withKind ? [nil, "speaker"] : [nil, nil]))
        #expect(try await library.searchTranslations(query: "kiss").count == 1)
    }

    /// A heading built in code is a section unless told otherwise.
    @Test func aHeadingMadeWithoutAKindIsASection() {
        let plain = LampHeading(id: 1, beforeVerse: 1, level: 1, text: "Plain")
        #expect(plain.kind == .section)
        #expect(plain.rawKind == nil)
        let later = LampHeading(id: 2, beforeVerse: 1, level: 1, text: "Later", rawKind: "psalm-book")
        #expect(later.kind == .section)
        #expect(later.rawKind == "psalm-book")
        #expect(LampHeading(id: 3, beforeVerse: 1, level: 2, text: "She", rawKind: "speaker").kind == .speaker)
    }

    private struct Fixture {
        let url: URL

        init() throws {
            url = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-heading-kinds-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }

        func compile() throws -> URL {
            let moduleURL = url.appendingPathComponent("KINDS.lamp")
            _ = try LampModuleCompiler().compile(
                data: Data(LampHeadingKindReaderTests.source.utf8),
                sourceFilename: "KINDS.json",
                destinationURL: moduleURL
            )
            return moduleURL
        }

        func remove() {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
