import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// The psalm titles a translation keeps as verses, which a reader passes to
/// `readerOpens` and `readerVerse` as `holds`, read from either layout and
/// forgotten when the file changes.
struct LampLibraryTitleVersesTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-titles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func anImportedTranslationsTitlesAreItsVerseZeroRowsAndAChangedFileIsReadAgain() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("T.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {"meta":{"schemaVersion":"1.0","id":"T","type":"translation","name":"Titled","abbreviation":"T","language":"en","versification":"eng"},
             "books":[
              {"id":"Gen","name":"Genesis","number":1,"testament":"OT","chapters":[{"chapter":1,"verses":[
                {"v":1,"content":{"text":"In the beginning"}}]}]},
              {"id":"Ps","name":"Psalms","number":19,"testament":"OT","chapters":[
                {"chapter":3,"verses":[
                  {"v":0,"content":{"text":"A Psalm of David."}},
                  {"v":1,"content":{"text":"O LORD, how many are my foes!"}}]},
                {"chapter":4,"verses":[
                  {"v":1,"content":{"text":"Answer me when I call"}},
                  {"v":1000,"content":{"text":"A verse numbered past the chapter, stored as 5:0's ref"}}]}]}]}
            """#.utf8),
            sourceFilename: "T.json",
            destinationURL: archive
        )
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)

        #expect(try await library.titleVerses(moduleID: "T") == [19_003_000])

        // Psalm 4's title written into the file in place: the library sees
        // the file's revision move and reads the titles again.
        let database = try #require(FileManager.default.contentsOfDirectory(
            at: library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        ).first { $0.pathExtension == "sqlite" })
        let writer = try DatabaseQueue(path: database.path)
        try await writer.write { db in
            try db.execute(sql: """
                INSERT INTO verses (ref, book, chapter, verse, text)
                VALUES (19004000, 19, 4, 0, 'To the choirmaster.')
                """)
        }
        try writer.close()
        #expect(try await library.titleVerses(moduleID: "T") == [19_003_000, 19_004_000])
    }

    /// A bundle of two translations, one keeping Psalm 3's title as a
    /// verse, and a lexicon, compressed as the app ships it.
    private func bundle(in root: URL) async throws -> URL {
        let databaseURL = root.appendingPathComponent("bundled.sqlite")
        do {
            let queue = try DatabaseQueue(path: databaseURL.path)
            try await queue.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA journal_mode = DELETE")
                try db.execute(sql: #"""
                    CREATE TABLE translations (
                        id TEXT PRIMARY KEY, name TEXT NOT NULL, abbreviation TEXT,
                        language TEXT, description TEXT, versification TEXT,
                        versification_mappings TEXT
                    );
                    CREATE TABLE translation_books (
                        id INTEGER PRIMARY KEY, translation_id TEXT, book_number INTEGER,
                        book_id TEXT, name TEXT, testament TEXT, chapter_count INTEGER
                    );
                    CREATE TABLE translation_verses (
                        id INTEGER PRIMARY KEY, translation_id TEXT, ref INTEGER,
                        book INTEGER, chapter INTEGER, verse INTEGER, text TEXT,
                        paragraph INTEGER, annotations_json TEXT, footnotes_json TEXT,
                        footnote_refs_json TEXT, poetry_json TEXT
                    );
                    CREATE TABLE lexicons (id TEXT PRIMARY KEY, name TEXT, language TEXT);
                    INSERT INTO translations VALUES
                        ('TTL', 'Titled', 'TTL', 'en', NULL, 'standard', NULL),
                        ('HDG', 'Headed', 'HDG', 'en', NULL, 'standard', NULL);
                    INSERT INTO translation_books VALUES
                        (1, 'TTL', 19, 'Ps', 'Psalms', 'OT', 150),
                        (2, 'HDG', 19, 'Ps', 'Psalms', 'OT', 150);
                    INSERT INTO translation_verses VALUES
                        (1, 'TTL', 19003000, 19, 3, 0, 'A Psalm of David.', 0, NULL, NULL, NULL, NULL),
                        (2, 'TTL', 19003001, 19, 3, 1, 'O LORD', 0, NULL, NULL, NULL, NULL),
                        (3, 'HDG', 19003001, 19, 3, 1, 'O LORD', 0, NULL, NULL, NULL, NULL);
                    INSERT INTO lexicons VALUES ('LEX', 'Lexicon', 'en');
                    """#)
            }
        }
        let archiveURL = root.appendingPathComponent("bundled_modules.db.zlib")
        let compressed = try (Data(contentsOf: databaseURL) as NSData).compressed(using: .zlib) as Data
        try compressed.write(to: archiveURL)
        return archiveURL
    }

    @Test func aBundledTranslationsTitlesAreItsOwnRowsOnly() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(
            rootURL: root.appendingPathComponent("Library"),
            bundledModulesArchiveURL: try await bundle(in: root)
        )

        #expect(try await library.titleVerses(moduleID: "TTL") == [19_003_000])
        // The other translation in the same bundle keeps Psalm 3's title
        // only as a heading.
        #expect(try await library.titleVerses(moduleID: "HDG") == [])
        // A lexicon in the bundle is no translation without titles.
        await #expect(throws: LampLibraryError.notATranslation("LEX")) {
            try await library.titleVerses(moduleID: "LEX")
        }
    }

    /// Another library installing a translation over a bundled one of the
    /// same ID: this one has never opened the installed file, so it sees no
    /// revision move, and must still stop answering from the bundle's.
    @Test func aTranslationInstalledOverABundledOneIsReadAfresh() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = try await bundle(in: root)
        let reader = LampLibrary(rootURL: root.appendingPathComponent("Library"), bundledModulesArchiveURL: archiveURL)
        #expect(try await reader.titleVerses(moduleID: "TTL") == [19_003_000])
        #expect(try await reader.versification(moduleID: "TTL").scheme == .english)

        let moduleURL = root.appendingPathComponent("TTL.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {"meta":{"schemaVersion":"1.0","id":"TTL","type":"translation","name":"Titled","abbreviation":"TTL","language":"en","versification":"org"},
             "books":[{"id":"Ps","name":"Psalms","number":19,"testament":"OT","chapters":[{"chapter":3,"verses":[
               {"v":1,"content":{"text":"A Psalm of David."}}]}]}]}
            """#.utf8),
            sourceFilename: "TTL.json",
            destinationURL: moduleURL
        )
        let installer = LampLibrary(rootURL: reader.rootURL, bundledModulesArchiveURL: archiveURL)
        _ = try await installer.install(from: moduleURL)

        #expect(try await reader.titleVerses(moduleID: "TTL") == [])
        #expect(try await reader.versification(moduleID: "TTL").scheme == .original)
    }
}
