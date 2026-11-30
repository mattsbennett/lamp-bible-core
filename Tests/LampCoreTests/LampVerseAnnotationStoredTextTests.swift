import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

/// Whether a verse tag's text is its own or cut by core from the verse by
/// its offsets (`LampVerseAnnotation.textIsStored`), as an app's check of an
/// old import needs: text core cut by code points matches code points
/// whatever the offsets meant, so it is no evidence of their unit. Held for
/// a module as imported and in the phone's combined layout, for a chapter's
/// verses and one verse's study data.
struct LampVerseAnnotationStoredTextTests {
    private static let source = #"""
        {
          "meta": {"schemaVersion": "1.0", "id": "TAGS", "type": "translation", "name": "Tags", "abbreviation": "TAG", "language": "en"},
          "books": [{"id": "John", "name": "John", "number": 43, "testament": "NT", "chapters": [{"chapter": 1, "verses": [
            {"v": 1, "ref": 43001001, "content": {"text": "Café au lait"}}
          ]}]}]
        }
        """#

    /// One tag storing its words, decomposed é and all, and one storing none.
    private static let annotations = #"""
        [{"type": "strongs", "start": 0, "end": 5, "text": "Café", "data": {"strongs": "G1"}},
         {"type": "strongs", "start": 6, "end": 8, "data": {"strongs": "G2"}}]
        """#

    @Test(arguments: ["imported", "combined"])
    func storedTextIsToldFromTextCoreCut(_ layout: String) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-stored-text-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: url) }

        let compiledModule = url.appendingPathComponent("TAGS.lamp")
        _ = try LampModuleCompiler().compile(data: Data(Self.source.utf8), sourceFilename: "TAGS.json", destinationURL: compiledModule)
        let compiled = url.appendingPathComponent("compiled.sqlite")
        try LampZlib.decompress(try Data(contentsOf: compiledModule), to: compiled)
        try await DatabaseQueue(path: compiled.path).write { db in
            try db.execute(sql: "UPDATE verses SET annotations_json = ?", arguments: [Self.annotations])
        }

        let moduleID: String
        let moduleURL: URL
        if layout == "imported" {
            moduleID = "TAGS"
            moduleURL = url.appendingPathComponent("rewritten").appendingPathComponent("TAGS.lamp")
            try FileManager.default.createDirectory(at: moduleURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LampZlib.compress(fileAt: compiled, to: moduleURL)
        } else {
            moduleID = "FULL"
            let database = url.appendingPathComponent("FULL.sqlite")
            try await DatabaseQueue(path: database.path).writeWithoutTransaction { db in
                try db.execute(sql: """
                    CREATE TABLE translations (id TEXT PRIMARY KEY, name TEXT NOT NULL, abbreviation TEXT, language TEXT);
                    CREATE TABLE translation_books (
                        id TEXT PRIMARY KEY, translation_id TEXT NOT NULL, book_number INTEGER NOT NULL, book_id TEXT NOT NULL,
                        name TEXT NOT NULL, testament TEXT NOT NULL, chapter_count INTEGER NOT NULL
                    );
                    CREATE TABLE translation_verses (
                        id INTEGER PRIMARY KEY, translation_id TEXT NOT NULL, ref INTEGER NOT NULL, book INTEGER NOT NULL,
                        chapter INTEGER NOT NULL, verse INTEGER NOT NULL, text TEXT NOT NULL, annotations_json TEXT,
                        footnotes_json TEXT, footnote_refs_json TEXT, paragraph INTEGER DEFAULT 0, poetry_json TEXT
                    );
                    CREATE VIRTUAL TABLE translation_verses_fts USING fts5(text, content='translation_verses', content_rowid='id');
                    INSERT INTO translations VALUES ('FULL', 'Full', 'FUL', 'en');
                    INSERT INTO translation_books VALUES ('FULL:43', 'FULL', 43, 'John', 'John', 'NT', 21);
                    """)
                try db.execute(sql: "ATTACH DATABASE ? AS source", arguments: [compiled.path])
                let columns = "ref, book, chapter, verse, text, annotations_json, footnotes_json, footnote_refs_json, paragraph, poetry_json"
                try db.execute(sql: "INSERT INTO translation_verses (translation_id, \(columns)) SELECT 'FULL', \(columns) FROM source.verses ORDER BY id")
                try db.execute(sql: "DETACH DATABASE source")
                try db.execute(sql: "INSERT INTO translation_verses_fts(translation_verses_fts) VALUES('rebuild')")
            }
            moduleURL = url.appendingPathComponent("FULL.lamp")
            try LampZlib.compress(fileAt: database, to: moduleURL)
        }

        let library = LampLibrary(rootURL: url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let verse = try #require(try await library.chapter(moduleID: moduleID, bookNumber: 43, chapterNumber: 1).verses.first)
        let study = try #require(try await library.verseStudyData(moduleID: moduleID, reference: 43_001_001))
        for annotations in [verse.annotations, study.annotations] {
            #expect(annotations.map(\.text) == ["Cafe\u{301}", "au"], "\(layout)")
            #expect(annotations.map(\.textIsStored) == [true, false], "\(layout)")
        }
    }

    /// An annotation an app makes itself is stored where it gives words.
    @Test func anAnnotationMadeWithWordsIsStored() {
        #expect(LampVerseAnnotation(kind: "strongs", startOffset: 0, endOffset: 1, text: "a").textIsStored)
        #expect(!LampVerseAnnotation(kind: "strongs", startOffset: 0, endOffset: 1).textIsStored)
        #expect(!LampVerseAnnotation(kind: "strongs", startOffset: 0, endOffset: 1, text: "a", textIsStored: false).textIsStored)
    }
}
