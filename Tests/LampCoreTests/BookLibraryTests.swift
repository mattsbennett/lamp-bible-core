import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

struct BookLibraryTests {
    @Test func installsReadsAndSearchesBookModule() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-book-library-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let moduleURL = fixtureURL.appendingPathComponent("TEST_BOOK.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.0", "id": "TEST_BOOK", "type": "book",
                "title": "A Test Book", "subtitle": "Reading support",
                "author": "Example Author", "language": "en",
                "tags": ["study"], "genre": "bible-exposition"
              },
              "sections": [{
                "id": "part-one", "type": "part", "title": "Part One",
                "sections": [{
                  "id": "chapter-one", "type": "chapter", "number": 1,
                  "title": "Creation and Grace",
                  "keyScriptures": [{"sv": 1001001, "ev": 1001003, "label": "Genesis 1:1–3"}],
                  "content": [{
                    "type": "paragraph",
                    "content": {"text": "Light shines at the beginning of creation."}
                  }, {
                    "type": "paragraph",
                    "content": {"text": "A quotation:\n    its second line"}
                  }, {
                    "type": "list", "listType": "bullet",
                    "items": [{"content": {"text": "Evening and morning"}}, {"content": {"text": "    The first day"}}]
                  }]
                }]
              }]
            }
            """#.utf8),
            sourceFilename: "TEST_BOOK.json",
            destinationURL: moduleURL
        )

        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        let installed = try await library.install(from: moduleURL)
        #expect(installed.kind == .book)
        #expect(installed.name == "A Test Book")

        let books = try await library.bookModules()
        #expect(books.count == 1)
        #expect(books.first?.author == "Example Author")
        #expect(books.first?.tags == ["study"])
        #expect(books.first?.genre == "bible-exposition")

        let sections = try await library.bookSections(moduleID: "TEST_BOOK")
        #expect(sections.count == 2)
        #expect(sections.last?.parentID == "TEST_BOOK:part-one")
        #expect(sections.last?.content.contains("beginning of creation") == true)
        // Its words as drawn: a list's item, not its kind.
        #expect(sections.last?.content.contains("Evening and morning") == true)
        #expect(sections.last?.content.contains("bullet") == false, "\(sections.last?.content ?? "")")
        // Exported as Markdown as it always was: each value its own
        // paragraph, trimmed at its ends. Found by Codex.
        let markdownURL = fixtureURL.appendingPathComponent("TEST_BOOK.md")
        try await library.exportModule(moduleID: "TEST_BOOK", format: .markdown, to: markdownURL)
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        #expect(markdown.contains("Evening and morning\n\nThe first day"), "\(markdown)")
        // An author's line breaks inside a paragraph are kept.
        #expect(markdown.contains("A quotation:\n    its second line"), "\(markdown)")
        #expect(sections.last?.keyScriptures.first?.displayDescription == "Genesis 1:1–3")

        let chapter = try await library.bookSection(moduleID: "TEST_BOOK", sectionID: "chapter-one")
        #expect(chapter == sections.last)
        #expect(try await library.bookSection(moduleID: "TEST_BOOK", sectionID: "TEST_BOOK:chapter-one") == nil)
        #expect(try await library.bookSection(moduleID: "TEST_BOOK", sectionID: "missing") == nil)

        // A "continue reading" row names the section without reading the book.
        let title = try await library.bookSectionTitle(
            moduleID: "TEST_BOOK", sectionID: "TEST_BOOK:chapter-one"
        )
        #expect(title == "Creation and Grace")
        #expect(
            try await library.bookSectionTitle(
                moduleID: "TEST_BOOK", sectionID: "TEST_BOOK:no-such-section"
            ) == nil,
            "a position saved against a section the book no longer has"
        )

        let results = try await library.searchModules(query: "shines", kinds: [.book])
        #expect(results.count == 1)
        #expect(results.first?.kind == .book)
        #expect(results.first?.title == "Creation and Grace")
        #expect(results.first?.startReference == 1_001_001)

        // A database without the compiler's unique constraint can have two
        // matches. Its title index puts the second row first.
        let database = try #require(library.installedDatabaseURL(moduleID: "TEST_BOOK"))
        let queue = try DatabaseQueue(path: database.path)
        try await queue.write { db in
            try db.execute(sql: """
                ALTER TABLE book_sections RENAME TO original;
                CREATE TABLE book_sections AS SELECT * FROM original ORDER BY rowid;
                UPDATE book_sections SET section_id = 'shared';
                CREATE INDEX by_title ON book_sections(module_id, section_id, title);
                """)
        }
        try queue.close()
        let first = try await library.bookSection(moduleID: "TEST_BOOK", sectionID: "shared")
        #expect(first?.id == "TEST_BOOK:part-one")
    }
}
