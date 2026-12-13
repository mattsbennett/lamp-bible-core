import Foundation
import GRDB
@testable import LampCore
import LampModuleKit
import Testing

struct LampDictionaryReaderTests {
    private typealias Reader = LampDictionaryReader
    private let example = Reader.Module(id: "example-articles", name: "Example Bible Dictionary", isHeadword: true)

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictionary-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func compile(in root: URL, data: Data? = nil) throws -> DatabaseQueue {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas/lexicon_article_example.json")
        let result = try LampModuleCompiler().compile(
            data: data ?? Data(contentsOf: source), sourceFilename: source.lastPathComponent,
            destinationURL: root.appendingPathComponent(data == nil ? "example-articles.lamp" : "words.lamp")
        )
        let database = root.appendingPathComponent("example.sqlite")
        try LampZlib.decompress(Data(contentsOf: result.outputURL)).write(to: database)
        return try DatabaseQueue(path: database.path)
    }

    @Test func compiledArticleKeepsItsSpellingPositionAndPrintedLabels() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try compile(in: root).read { db in
            let article = try #require(try Reader.article(in: db, module: example, key: "SYNAGOGUE"))
            #expect(article.summary.moduleID == example.id)
            #expect(article.summary.key == "synagogue")
            #expect(article.summary.title == "Synagogue")
            #expect(article.summary.division == "S")
            #expect(article.summary.orderIndex == 1)
            #expect(article.blocks.map(\.type) == ["paragraph", "heading", "list", "paragraph", "paragraph", "paragraph"])
            #expect(article.blocks.first { $0.type == "list" }?.items.map(\.label) == ["1.1.", "1.2."])
            let stored = try String.fetchOne(db, sql: "SELECT blocks_json FROM dictionary_articles WHERE key = 'synagogue'")
            #expect(article.blocksJSON == stored)
            #expect(article.media.isEmpty)
        }
    }

    private let words = Reader.Module(id: "words", name: "Words", isHeadword: true)
    private let numbers = Reader.Module(id: "words", name: "Numbers", isHeadword: false)
    private let articleTable = """
        CREATE TABLE dictionary_articles(
            module_id TEXT COLLATE NOCASE, key TEXT COLLATE RTRIM, title TEXT DEFAULT 'Title',
            division TEXT COLLATE NOCASE, order_index INTEGER DEFAULT 0, blocks_json TEXT DEFAULT '[]'
        )
        """

    @Test func keysFoldOnlyASCIIPreferringTheStoredSpelling() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                INSERT INTO dictionary_articles(module_id, key) VALUES
                ('WORDS', 'only'), ('words', 'café'), ('words', 'cafe\u{301}'),
                ('words', 'key '), ('words', 'word'), ('words', 'Word'),
                ('words', 'G26'), ('words', ''), ('', 'word'), ('words', 'bad' || char(0) || 'x')
                """)
            func lookup(_ key: String) throws -> LampDictionaryArticleSummary? {
                try Reader.article(in: db, module: words, key: key)?.summary
            }
            let composed = try #require(try lookup("CAFé"))
            let decomposed = try #require(try lookup("CAFe\u{301}"))
            #expect(composed.id != decomposed.id)
            #expect(composed != decomposed)
            #expect(try lookup("CAFÉ") == nil)
            #expect(try lookup("key") == nil)
            #expect(try lookup("KEY ")?.key == "key ")
            #expect(try lookup("word")?.key == "word")
            #expect(try lookup("WORD")?.key == "Word")
            #expect(try lookup("only") == nil)
            try db.execute(sql: "INSERT INTO dictionary_articles(module_id, key) VALUES ('words','only')")
            #expect(try lookup("only")?.moduleID == "words")
            #expect(try lookup("") == nil)
            #expect(try lookup("word\0extra") == nil)
            #expect(try lookup("bad\0x") == nil)
            for id in ["", "words\0extra"] {
                let invalid = Reader.Module(id: id, name: "", isHeadword: false)
                #expect(try Reader.article(in: db, module: invalid, key: "word") == nil)
            }
            #expect(try lookup("g26") == nil)
            #expect(try Reader.article(in: db, module: numbers, key: "g26")?.summary.key == "G26")
            #expect(try Reader.article(in: db, module: numbers, key: "G0026") == nil)
        }
    }

    @Test func damagedArticleDoesNotFallBackToAnotherSpelling() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                INSERT INTO dictionary_articles(module_id, key, blocks_json) VALUES
                ('words','Word',x'00'), ('words','word','[{"type":"paragraph"}]')
                """)
            #expect(try Reader.article(in: db, module: words, key: "Word") == nil)
            #expect(try Reader.article(in: db, module: words, key: "WORD") == nil)
            let good = try #require(try Reader.article(in: db, module: words, key: "word"))
            #expect(good.summary.key == "word")
            #expect(good.blocks.first?.type == "paragraph")

            try db.execute(sql: entryTable)
            try db.execute(sql: "INSERT INTO dictionary_entries(module_id, key) VALUES ('words','Word')")
            let link = LampApplicationLink.dictionaryEntry(moduleID: "words", key: "Word", anchor: nil)
            let result = try #require(try Reader.resolve(link, in: db, module: words))
            #expect(result.entry.key == "Word")
            #expect(result.article == nil)
        }
    }

    @Test func sensesOnlyEntryDoesNotBorrowAnArticleByCaseFolding() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id, key, senses_json) VALUES
                ('words','Word','[{"gloss":"Upper"}]'), ('words','word',NULL);
                INSERT INTO dictionary_articles(module_id, key, blocks_json) VALUES
                ('words','word','[{"type":"paragraph","id":"lower"}]');
                """)
            let link = LampApplicationLink.dictionaryEntry(moduleID: words.id, key: "Word", anchor: "lower")
            let result = try #require(try Reader.resolve(link, in: db, module: words))
            #expect(result.entry.key == "Word")
            #expect(result.entry.summary == "Upper")
            #expect(result.article == nil)
            #expect(result.anchor == nil)
            #expect(try Reader.article(in: db, module: words, key: "Word")?.summary.key == "word")
        }
    }

    @Test func damagedEntryDoesNotFallBackToAnotherSpelling() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id, key, lemma) VALUES
                ('words','Word',x'00'), ('words','word','Word')
                """)
            func follow(_ key: String) throws -> Reader.LinkDestination? {
                try Reader.resolve(.dictionaryEntry(moduleID: "words", key: key, anchor: nil), in: db, module: words)
            }
            #expect(try follow("Word") == nil)
            #expect(try follow("WORD") == nil)
            #expect(try follow("word")?.entry.key == "word")
        }
    }

    @Test func missingIncompleteAndEmptyStorageHaveNoArticle() throws {
        try DatabaseQueue().write { db in
            func read() throws -> LampDictionaryArticle? {
                try Reader.article(in: db, module: words, key: "word")
            }
            #expect(try read() == nil)
            try db.execute(sql: "CREATE TABLE dictionary_articles(key, title, division, order_index, blocks_json)")
            #expect(try read() == nil)
            try db.execute(sql: "DROP TABLE dictionary_articles")
            try db.execute(sql: articleTable)
            #expect(try read() == nil)
        }
    }

    @Test func malformedBlocksLoseOnlyThemselves() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                INSERT INTO dictionary_articles(module_id, key, blocks_json) VALUES
                ('words','body','[{"type":"paragraph"},42,{"type":"figure","caption":"Map","children":[{"type":"image"}]}]'),
                ('words','broken','{')
                """)
            let article = try #require(try Reader.article(in: db, module: words, key: "body"))
            #expect(article.blocks.map(\.type) == ["paragraph", "figure"])
            #expect(article.blocks.last?.caption?.text == "Map")
            #expect(article.blocks.last?.children.first?.type == "image")
            let broken = try #require(try Reader.article(in: db, module: words, key: "broken"))
            #expect(broken.blocks.isEmpty)
            #expect(broken.blocksJSON == "{")
        }
    }

    private let metadata = String(repeating: "é", count: 8192)
    private static let json = "[]" + String(repeating: " ", count: 4 * 1024 * 1024 - 2)

    @Test func articleLimitsCountBytesAndRejectWrongTypes() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: articleTable)
            let module = Reader.Module(id: metadata, name: "Long", isHeadword: false)
            try db.execute(sql: "INSERT INTO dictionary_articles VALUES (?,?,?,?,0,?)",
                           arguments: [metadata, metadata, metadata, metadata, Self.json])
            func read() throws -> LampDictionaryArticle? {
                try Reader.article(in: db, module: module, key: metadata)
            }
            #expect(try read()?.blocksJSON?.utf8.count == 4 * 1024 * 1024)
            for column in ["title", "division", "blocks_json"] {
                try db.execute(sql: "UPDATE dictionary_articles SET \(column) = \(column) || 'x'")
                #expect(try read() == nil, "\(column)")
                try db.execute(sql: "UPDATE dictionary_articles SET \(column) = x'41'")
                #expect(try read() == nil, "\(column)")
                try db.execute(sql: "UPDATE dictionary_articles SET \(column) = 'ok'")
            }
            try db.execute(sql: "UPDATE dictionary_articles SET order_index = 1.5")
            #expect(try read() == nil)
            try db.execute(sql: "UPDATE dictionary_articles SET order_index = 0, key = key || 'x'")
            #expect(try Reader.article(in: db, module: module, key: metadata + "x") == nil)
            try db.execute(sql: "UPDATE dictionary_articles SET module_id = module_id || 'x', key = 'ok'")
            let long = Reader.Module(id: metadata + "x", name: "Long", isHeadword: false)
            #expect(try Reader.article(in: db, module: long, key: "ok") == nil)
        }
    }

    private let mixed = Data(#"""
        {"meta":{"schemaVersion":"3.1","id":"words","name":"Words","type":"dictionary","keyType":"headword","language":"english"},
         "entries":[{"key":"word","lemma":"Word","senses":[{"id":"1","gloss":"Gloss"}],
                     "blocks":[{"type":"paragraph","content":{"text":"Article"}}]}]}
        """#.utf8)

    @Test func compiledEntryCanHoldBothSensesAndBlocks() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try compile(in: root, data: mixed).read { db in
            let article = try #require(try Reader.article(in: db, module: words, key: "word"))
            #expect(article.blocks.first?.content?.text == "Article")
            #expect(article.summary.division == nil)
            let link = LampApplicationLink.dictionaryEntry(moduleID: words.id, key: "WORD", anchor: nil)
            let result = try #require(try Reader.resolve(link, in: db, module: words))
            #expect(result.entry.summary == "Gloss")
            #expect(result.article?.summary == article.summary)
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }

        func install(in db: Database, name: String = "counted") {
            db.add(function: DatabaseFunction(name, argumentCount: 1) { values in
                self.lock.withLock { self.value += 1 }
                return values[0]
            })
        }
    }

    @Test func oversizedIdentifiersNeverReachTheRows() throws {
        try DatabaseQueue().write { db in
            let counter = Counter()
            counter.install(in: db)
            try db.execute(sql: """
                CREATE VIEW dictionary_articles AS
                SELECT counted('words') AS module_id, counted('word') AS key, 'Title' AS title,
                       NULL AS division, 0 AS order_index, '[]' AS blocks_json
                """)
            let long = metadata + "x"
            let module = Reader.Module(id: long, name: "", isHeadword: false)
            #expect(try Reader.article(in: db, module: words, key: long) == nil)
            #expect(try Reader.article(in: db, module: module, key: "word") == nil)
            #expect(counter.count == 0)
            #expect(try Reader.article(in: db, module: words, key: "word") != nil)
            #expect(counter.count > 0)
        }
    }

    @Test func browseContinuesThroughUnnamedAndByteDistinctDivisions() throws {
        try DatabaseQueue().write { db in
            #expect(try Reader.articles(in: db, module: words).divisions.isEmpty)
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                INSERT INTO dictionary_articles(module_id, key, title, division, order_index) VALUES
                ('words','last','A','é',0), ('words','z','Z','A',3), ('words','second','B',NULL,1),
                ('words','third','C',NULL,2), ('WORDS','foreign','D',NULL,0), ('words','b','E','A',2),
                ('words','first','F',NULL,0), ('words','a','G','A',2), ('words','lower','H','a',0),
                ('words','accent','I','e\u{301}',0), ('words','capital','J','B',1)
                """)
            let page = try Reader.articles(in: db, module: words)
            #expect(page.divisions.map { $0.name.map(LampExactID.init) } ==
                    [nil, "A", "B", "a", "e\u{301}", "é"].map { $0.map(LampExactID.init) })
            let keys = page.divisions.map { $0.articles.map(\.key) }
            #expect(keys == [["first", "second", "third"], ["a", "b", "z"], ["capital"], ["lower"], ["accent"], ["last"]])
            #expect(page.next == nil)
            var cursor: Reader.BrowseCursor?
            var pages: [[[String]]] = []
            for _ in 0..<6 {
                let part = try Reader.articles(in: db, module: words, after: cursor, limit: 2)
                pages.append(part.divisions.map { $0.articles.map(\.key) })
                cursor = part.next
                if cursor == nil { break }
            }
            #expect(pages == [[["first","second"]], [["third"],["a"]], [["b","z"]],
                              [["capital"],["lower"]], [["accent"],["last"]]])
            #expect(cursor == nil)
            #expect(try Reader.articles(in: db, module: words, limit: 0).divisions.isEmpty)
            #expect(try Reader.articles(in: db, module: words, limit: Int.min).next == nil)
        }
    }

    @Test(arguments: ["UTF-16le", "UTF-16be"])
    func browseAdvancesThroughUTF16(_ encoding: String) throws {
        func dictionary(_ encoding: String) throws -> DatabaseQueue {
            let queue = try DatabaseQueue()
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA encoding = '\(encoding)'")
                try db.execute(sql: articleTable)
                #expect(try String.fetchOne(db, sql: "PRAGMA encoding") == encoding)
                try db.execute(sql: """
                    INSERT INTO dictionary_articles(module_id, key, division) VALUES
                    ('words','a','A'), ('words','b','A')
                    """)
            }
            return queue
        }
        let queue = try dictionary(encoding)
        let first = try queue.read { try Reader.articles(in: $0, module: words, limit: 1) }
        #expect(first.divisions.first?.articles.map(\.key) == ["a"])
        let cursor = try #require(first.next)
        // A replacement of the same dictionary can use the other byte order.
        let replacement = try dictionary(encoding == "UTF-16le" ? "UTF-16be" : "UTF-16le")
        for source in [queue, replacement] {
            let last = try source.read { try Reader.articles(in: $0, module: words, after: cursor, limit: 1) }
            #expect(last.divisions.first?.articles.map(\.key) == ["b"])
            #expect(last.next == nil)
        }
    }

    @Test func browseAdvancesThroughMalformedUTF8() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                INSERT INTO dictionary_articles(module_id, key, division) VALUES
                ('words','a',CAST(X'FF' AS TEXT)), ('words','b',CAST(X'FF' AS TEXT))
                """)
            let first = try Reader.articles(in: db, module: words, limit: 1)
            let cursor = try #require(first.next)
            let last = try Reader.articles(in: db, module: words, after: cursor, limit: 1)
            #expect(first.divisions.first?.articles.map(\.key) == ["a"])
            #expect(last.divisions.first?.articles.map(\.key) == ["b"])
            #expect(last.next == nil)

            try db.execute(sql: """
                UPDATE dictionary_articles SET title = key, division = NULL,
                    key = CASE key WHEN 'a' THEN CAST(X'FE' AS TEXT) ELSE CAST(X'FF' AS TEXT) END
                """)
            let unnamed = try Reader.articles(in: db, module: words, limit: 1)
            let after = try #require(unnamed.next)
            let end = try Reader.articles(in: db, module: words, after: after, limit: 1)
            #expect(unnamed.divisions.first?.articles.map(\.title) == ["a"])
            #expect(end.divisions.first?.articles.map(\.title) == ["b"])
            #expect(end.next == nil)
        }
    }

    @Test func browseAdvancesPastRejectedKeysAndRefusesForeignCursors() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                INSERT INTO dictionary_articles(module_id, key, order_index) VALUES
                ('words','',0), ('words','key' || char(0) || 'tail',0), ('words',x'61',0),
                ('words','ignored',0), ('words','G26',1), ('words','th123',2), ('words','word',3), ('WORDS','other',4)
                """)
            try db.execute(sql: "UPDATE dictionary_articles SET division = 'A' || char(0) || 'B' WHERE key = 'ignored'")
            try db.execute(sql: "INSERT INTO dictionary_articles(module_id,key) VALUES ('words',?)", arguments: [metadata + "x"])
            let first = try Reader.articles(in: db, module: words, limit: 2)
            #expect(first.divisions.isEmpty)
            let cursor = try #require(first.next)
            let other = Reader.Module(id: "WORDS", name: "Other", isHeadword: true)
            #expect(try Reader.articles(in: db, module: other, after: cursor).divisions.isEmpty)
            let last = try Reader.articles(in: db, module: words, after: cursor, limit: 2)
            #expect(last.divisions.first?.articles.map(\.key) == ["word"])
            #expect(last.next == nil)
            let all = try Reader.articles(in: db, module: numbers)
            #expect(all.divisions.first?.articles.map(\.key) == ["G26", "th123", "word"])
        }
    }

    @Test func browseCapsTheScanAndNeverReadsBodiesOrSearchText() throws {
        try DatabaseQueue().write { db in
            let counter = Counter()
            counter.install(in: db)
            let titles = Counter()
            titles.install(in: db, name: "seen")
            try db.execute(sql: """
                CREATE TABLE stored(module_id, key, title, division, order_index, blocks_json, search_text);
                CREATE INDEX printed ON stored(module_id, division, order_index, key);
                WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 1000)
                INSERT INTO stored SELECT 'words', CAST(i AS TEXT), 'Title', 'A', i, '[]', 'Words' FROM n;
                CREATE VIEW dictionary_articles AS
                SELECT module_id, key, seen(title) AS title, division, order_index, counted(blocks_json) AS blocks_json,
                       counted(search_text) AS search_text FROM stored
                """)
            let page = try Reader.articles(in: db, module: words, limit: Int.max)
            #expect(page.divisions.first?.articles.count == 200)
            // One title per row, plus its type, byte length and NUL checks.
            #expect((200...(201 * 4)).contains(titles.count))
            let next = try #require(page.next)
            let second = try Reader.articles(in: db, module: words, after: next)
            #expect(second.divisions.first?.articles.count == 100)
            #expect(second.divisions.first?.articles.first?.key == "201")
            #expect(counter.count == 0)
            _ = try Row.fetchOne(db, sql: "SELECT * FROM dictionary_articles LIMIT 1")
            #expect(counter.count == 2)
        }
    }

    private let entryTable = """
        CREATE TABLE dictionary_entries(
            id, module_id TEXT COLLATE NOCASE, key TEXT COLLATE RTRIM, lemma TEXT DEFAULT 'Word',
            transliteration TEXT, pronunciation TEXT, senses_json TEXT
        )
        """

    @Test func exampleLinkOpensTempleAtTheCourts() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try compile(in: root).read { db in
            let source = try #require(try Reader.article(in: db, module: example, key: "synagogue"))
            let target = try #require(source.blocks.flatMap { $0.content?.annotations ?? [] }
                .compactMap { $0.data?.target }.first { $0.anchor != nil })
            let link = try #require(LampApplicationLink(
                target: target, containingKind: "dictionary", containingModuleID: example.id
            ))
            let result = try #require(try Reader.resolve(link, in: db, module: example))
            #expect(result.entry.key == "temple")
            #expect(result.entry.senses.isEmpty)
            #expect(result.entry.lemma == "Temple")
            #expect(result.article?.summary.key == result.entry.key)
            #expect(result.anchor == LampBlockAnchor(block: 1))
            #expect(result.article?.blocks.dropFirst().first?.id == "temple-courts")
        }
    }

    @Test func anchorsBelongToOneDecodedEntryAndCompareByBytes() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(id,module_id,key) VALUES (1,'words','one'),(2,'words','two');
                INSERT INTO dictionary_articles(module_id,key,blocks_json) VALUES
                ('words','one','[{"type":"paragraph","id":"é"}]'),
                ('words','two','[false,{"type":"heading"},{"type":"figure","children":[{"type":"image"},{"type":"paragraph","id":"é"}]}]'),
                ('words','orphan','[]')
                """)
            func follow(_ key: String, _ anchor: String) throws -> Reader.LinkDestination? {
                try Reader.resolve(.dictionaryEntry(moduleID: "words", key: key, anchor: anchor), in: db, module: words)
            }
            #expect(try follow("one", "é")?.anchor == LampBlockAnchor(block: 0))
            let two = try #require(try follow("TWO", "é"))
            #expect(two.entry.entryID == "2")
            #expect(two.entry.key == "two")
            #expect(two.article?.blocks.count == 2)
            #expect(two.anchor == LampBlockAnchor(block: 1, child: 1))
            for missing in ["e\u{301}", "unknown"] {
                let top = try #require(try follow("two", missing))
                #expect(top.anchor == nil)
                #expect(top.article?.summary.key == "two")
            }
            #expect(try follow("orphan", "é") == nil)
            let ids = #"[{"type":"heading","id":"\#(metadata)"},{"type":"heading","id":"\#(metadata)x"}]"#
            try db.execute(sql: "UPDATE dictionary_articles SET blocks_json = ? WHERE key = 'one'", arguments: [ids])
            #expect(try follow("one", metadata)?.anchor == LampBlockAnchor(block: 0))
            let oversized = try #require(try follow("one", metadata + "x"))
            #expect(oversized.anchor == nil)
        }
    }

    @Test func legacyEntriesResolveOnlyWithinTheNamedModule() throws {
        try DatabaseQueue().write { db in
            let exact = Reader.Module(id: "é", name: "Exact", isHeadword: true)
            let link = LampApplicationLink.dictionaryEntry(moduleID: "é", key: "WORD", anchor: "missing")
            #expect(try Reader.resolve(link, in: db, module: exact) == nil)
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries VALUES
                ('old','é','word','Word','abc','def','[{"gloss":"Legacy"}]'),
                ('other','WORDS','word','Other',NULL,NULL,NULL),
                ('number','words','G26','Number',NULL,NULL,NULL)
                """)
            let legacy = try #require(try Reader.resolve(link, in: db, module: exact))
            #expect(legacy.entry.entryID == "old")
            #expect(legacy.entry.moduleName == "Exact")
            #expect(legacy.entry.transliteration == "abc")
            #expect(legacy.entry.pronunciation == "def")
            #expect(legacy.entry.summary == "Legacy")
            #expect(legacy.article == nil)
            #expect(legacy.anchor == nil)
            let wrong = LampApplicationLink.dictionaryEntry(moduleID: "e\u{301}", key: "word", anchor: nil)
            #expect(try Reader.resolve(wrong, in: db, module: exact) == nil)
            #expect(try Reader.resolve(.strongs("G26"), in: db, module: words) == nil)
            for key in ["word", "g26", "G26\0tail"] {
                let request = LampApplicationLink.dictionaryEntry(moduleID: words.id, key: key, anchor: nil)
                #expect(try Reader.resolve(request, in: db, module: words) == nil)
            }
            let number = LampApplicationLink.dictionaryEntry(moduleID: words.id, key: "g26", anchor: nil)
            #expect(try Reader.resolve(number, in: db, module: numbers)?.entry.entryID == "number")
        }
    }

    @Test func entryMetadataAndSensesAreBoundedBeforeDecoding() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: "INSERT INTO dictionary_entries(id,module_id,key,senses_json) VALUES (7,'words','word',?)",
                           arguments: [Self.json])
            let link = LampApplicationLink.dictionaryEntry(moduleID: words.id, key: "word", anchor: nil)
            func read() throws -> Reader.LinkDestination? { try Reader.resolve(link, in: db, module: words) }
            #expect(try read()?.entry.entryID == "7")
            try db.execute(sql: "UPDATE dictionary_entries SET senses_json = senses_json || ' '")
            #expect(try read() == nil)
            try db.execute(sql: "UPDATE dictionary_entries SET senses_json = x'61'")
            #expect(try read() == nil)
            try db.execute(sql: "UPDATE dictionary_entries SET senses_json = NULL")
            for field in ["id", "lemma", "transliteration", "pronunciation"] {
                try db.execute(sql: "UPDATE dictionary_entries SET \(field) = ?", arguments: [metadata + "x"])
                #expect(try read() == nil, "\(field)")
                try db.execute(sql: "UPDATE dictionary_entries SET \(field) = x'61'")
                #expect(try read() == nil, "\(field)")
                try db.execute(sql: "UPDATE dictionary_entries SET \(field) = 'ok'")
            }
        }
    }

    @Test func localDictionaryReadsValidateOnlyTheSelectedFile() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let installer = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        try compile(in: root, data: mixed).close()
        _ = try await installer.install(from: root.appendingPathComponent("words.lamp"))
        let files = CountingFileManager()
        let library = LampLibrary(rootURL: installer.rootURL, fileManager: files)
        let link = LampApplicationLink.dictionaryEntry(moduleID: "words", key: "word", anchor: nil)
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "word")?.summary.title == "Word")
        #expect(try await library.dictionaryArticles(moduleID: "words").divisions.count == 1)
        #expect(try await library.resolveDictionaryLink(link)?.entry.summary == "Gloss")
        #expect(files.listings == 0)
        #expect(await library.installedModuleInspections == 0)
        _ = try await library.installedModules()
        #if canImport(Darwin)
        #expect(files.listings > 0)
        #endif
        #expect(await library.installedModuleInspections == 1)

        // Leave the article and its owner intact while changing the file's
        // declared identity, then exceed the name limit by one byte.
        let databases = try FileManager.default.contentsOfDirectory(
            at: library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        )
        let url = try #require(databases.first { $0.pathExtension == "sqlite" })
        let writer = try DatabaseQueue(path: url.path)
        let before = files.listings
        for sql in [
            "UPDATE module_format SET module_id = 'WORDS'",
            "UPDATE module_format SET module_id = 'words', module_type = 'book'",
            "UPDATE module_format SET module_type = 'dictionary'; UPDATE module_metadata SET name = printf('%16385s','')"
        ] {
            try await writer.write { db in try db.execute(sql: sql) }
            #expect(try await library.dictionaryArticle(moduleID: "words", key: "word") == nil, "\(sql)")
        }
        #expect(files.listings == before)
        #expect(await library.installedModuleInspections == 1)
    }

    @Test func libraryMatchesDirectReadsAndSeesReplacement() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let installer = LampLibrary(rootURL: library.rootURL)
        let queue = try compile(in: root)
        let link = LampApplicationLink.dictionaryEntry(moduleID: example.id, key: "TEMPLE", anchor: "temple-courts")
        let archive = root.appendingPathComponent("example-articles.lamp")
        _ = try await library.install(from: archive)
        let direct = try await queue.read { db in
            let article = try Reader.article(in: db, module: example, key: "TEMPLE")
            let page = try Reader.articles(in: db, module: example, limit: 2)
            let destination = try Reader.resolve(link, in: db, module: example)
            return (article, page, destination)
        }
        let first = try await library.dictionaryArticle(moduleID: example.id, key: "TEMPLE")
        #expect(first?.blocksJSON == direct.0?.blocksJSON)
        #expect(first?.summary.title == "Temple")
        let page = try await library.dictionaryArticles(moduleID: example.id, limit: 2)
        #expect(page.divisions.first?.articles == direct.1.divisions.first?.articles)
        #expect(page.next == direct.1.next)
        let last = try await library.dictionaryArticles(moduleID: example.id, after: page.next)
        #expect(last.divisions.first?.articles.map(\.title) == ["Temple"])
        let before = try await library.resolveDictionaryLink(link)
        #expect(before?.entry == direct.2?.entry)
        #expect(before?.anchor == direct.2?.anchor)
        #expect(before?.article?.summary == first?.summary)

        let replacement = Data(#"""
            {"meta":{"schemaVersion":"3.1","id":"example-articles","name":"Revised","type":"dictionary","keyType":"headword","language":"english"},
             "entries":[{"key":"temple","lemma":"New title","blocks":[{"type":"paragraph","id":"temple-courts","content":{"text":"New body"}}]}]}
            """#.utf8)
        _ = try LampModuleCompiler().compile(data: replacement, sourceFilename: "revised.json", destinationURL: archive)
        _ = try await installer.install(from: archive)
        let changed = try await library.dictionaryArticle(moduleID: example.id, key: "temple")
        #expect(changed?.blocks.first?.content?.text == "New body")
        let revised = try await library.dictionaryArticles(moduleID: example.id)
        #expect(revised.divisions.first?.articles.map(\.title) == ["New title"])
        let after = try await library.resolveDictionaryLink(link)
        #expect(after?.entry.moduleName == "Revised")
        #expect(after?.anchor == LampBlockAnchor(block: 0))
    }

    private func bundle(in root: URL, typed: Bool) async throws -> URL {
        let url = root.appendingPathComponent("bundle.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                CREATE TABLE lexicons(id TEXT COLLATE NOCASE, name TEXT, language TEXT, key_type TEXT);
                INSERT INTO lexicons VALUES ('words','Numbers','en','strongs'), ('WORDS','Articles','en','headword'),
                    ('é','Composed','en',NULL), ('e\u{301}','Decomposed','en',NULL);
                CREATE TABLE book_modules(id TEXT, title TEXT, language TEXT);
                INSERT INTO book_modules VALUES ('book','Book','en');
                INSERT INTO dictionary_entries(module_id,key) SELECT id,'G26' FROM lexicons;
                INSERT INTO dictionary_entries(module_id,key) VALUES ('book','G26');
                INSERT INTO dictionary_articles(module_id,key) SELECT module_id,key FROM dictionary_entries;
                """)
            if !typed { try db.execute(sql: "ALTER TABLE lexicons DROP COLUMN key_type") }
        }
        try queue.close()
        let archive = root.appendingPathComponent("bundle.db.zlib")
        try LampZlib.compress(Data(contentsOf: url)).write(to: archive)
        return archive
    }

    @Test func librarySelectsBundledDictionariesByKindAndBytes() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: root, typed: true))
        func link(_ id: String) -> LampApplicationLink { .dictionaryEntry(moduleID: id, key: "G26", anchor: nil) }
        for id in ["WORDS", "missing", "book"] {
            #expect(try await library.dictionaryArticle(moduleID: id, key: "G26") == nil)
            #expect(try await library.dictionaryArticles(moduleID: id).divisions.isEmpty)
            #expect(try await library.resolveDictionaryLink(link(id)) == nil)
        }
        #expect(try await library.resolveDictionaryLink(.strongs("G26")) == nil)
        #expect(try await library.resolveDictionaryLink(link("words"))?.entry.moduleName == "Numbers")
        let composed = try await library.resolveDictionaryLink(link("é"))
        let decomposed = try await library.resolveDictionaryLink(link("e\u{301}"))
        #expect(composed?.entry.moduleName == "Composed")
        #expect(decomposed?.entry.moduleName == "Decomposed")
        #expect(composed?.article?.summary.id != decomposed?.article?.summary.id)
    }

    @Test func dictionaryMetadataWithoutRowIDInstallsAndReads() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("words.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                CREATE TABLE module_metadata(id TEXT PRIMARY KEY, name TEXT, language TEXT, key_type TEXT) WITHOUT ROWID;
                INSERT INTO module_metadata VALUES ('words','Words','en','headword');
                INSERT INTO dictionary_articles(module_id, key) VALUES ('words','word');
                """)
        }
        try queue.close()
        let archive = root.appendingPathComponent("words.lamp")
        try LampZlib.compress(Data(contentsOf: url)).write(to: archive)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let installed = try await library.install(from: archive)
        #expect(installed.kind == .dictionary)
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "word")?.summary.key == "word")
    }

    @Test(arguments: [false, true])
    func invalidFirstMetadataRowCannotBeSkipped(withoutRowID: Bool) async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("words.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                CREATE TABLE module_metadata(
                    position INTEGER PRIMARY KEY, id TEXT, name TEXT, key_type TEXT, language TEXT
                ) \(withoutRowID ? "WITHOUT ROWID" : "");
                CREATE INDEX by_name ON module_metadata(id, name, key_type);
                INSERT INTO module_metadata(position, id, name, key_type) VALUES
                (1,'words','W' || char(0),'headword'), (2,'words','W','strongs');
                INSERT INTO dictionary_entries(module_id, key) VALUES ('words','G26');
                INSERT INTO dictionary_articles(module_id, key) VALUES ('words','G26');
                """)
        }
        try queue.close()
        let archive = root.appendingPathComponent("words.lamp")
        try LampZlib.compress(Data(contentsOf: url)).write(to: archive)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "G26") == nil)
    }

    enum MetadataSchema: CaseIterable {
        case table, descendingPrimaryKey, view
    }

    @Test(arguments: MetadataSchema.allCases, [false, true])
    func dictionaryRequiresExactlyOneMatchingMetadataRow(schema: MetadataSchema, duplicate: Bool) async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("words.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { db in
            try db.execute(sql: articleTable)
            let table = schema == .view ? "metadata" : "module_metadata"
            let descending = schema == .descendingPrimaryKey
            try db.execute(sql: """
                CREATE TABLE \(table)(
                    position INTEGER PRIMARY KEY \(descending ? "DESC" : ""),
                    id TEXT, name TEXT, key_type TEXT, language TEXT
                ) \(descending ? "WITHOUT ROWID" : "");
                CREATE INDEX by_name ON \(table)(id, name, key_type);
                INSERT INTO \(table) VALUES (1,'words','Words','strongs','en');
                INSERT INTO dictionary_articles(module_id, key) VALUES ('words','G26');
                """)
            if schema == .view {
                try db.execute(sql: """
                    CREATE VIEW module_metadata AS
                    SELECT position AS rowid, id, name, key_type, language FROM metadata
                    """)
            }
            if duplicate {
                // Either row alone would allow the article, whichever SQLite returns first.
                try db.execute(sql: "INSERT INTO \(table) VALUES (2,'words','Another','strongs','en')")
            }
        }
        try queue.close()
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        try await library.install(compiledDatabaseAt: url)
        let article = try await library.dictionaryArticle(moduleID: "words", key: "G26")
        #expect(article?.summary.key == (duplicate ? nil : "G26"))
    }

    @Test func legacyDictionaryIdentityBoundsTheMetadataProjection() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("words.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                CREATE TABLE module_metadata(id TEXT, name TEXT, language TEXT);
                INSERT INTO module_metadata VALUES ('words','Words',printf('%1048576s','en'));
                INSERT INTO dictionary_articles(module_id, key) VALUES ('words','word');
                """)

            // Replay the lookup to measure the columns SQLite actually returns.
            let projection = LockedValue<String?>(nil)
            db.trace { event in
                if case let .statement(statement) = event, statement.sql.contains("FROM module_metadata") {
                    projection.withLock { $0 = statement.expandedSQL }
                }
            }
            #expect(try LampLibrary.isLocalDictionary(in: db, moduleID: "words"))
            db.trace(nil)
            let sql = try #require(projection.withLock { $0 })
            let bytes = try #require(try Int.fetchOne(db, sql: """
                WITH projected(id, name, language) AS (\(sql))
                SELECT octet_length(language) FROM projected
                """))
            #expect(bytes <= Reader.metadataBytes + 1)
        }
        try queue.close()
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        try await library.install(compiledDatabaseAt: url)
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "word")?.summary.key == "word")
    }

    enum DictionaryIdentity: CaseIterable {
        case missingType, missingID, indexedView
    }

    @Test(arguments: DictionaryIdentity.allCases)
    func localDictionaryAgreesWithInspection(_ fixture: DictionaryIdentity) async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("words.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: """
                CREATE TABLE metadata(id TEXT, name TEXT, language TEXT);
                INSERT INTO metadata VALUES ('words','Words','en');
                CREATE VIEW module_metadata AS SELECT id, name, language FROM metadata;
                INSERT INTO dictionary_articles(module_id, key) VALUES ('words','word');
                """)
            switch fixture {
            case .missingType:
                try db.execute(sql: "CREATE VIEW module_format AS SELECT 'words' AS module_id, NULL AS module_type")
            case .missingID:
                try db.execute(sql: "CREATE VIEW module_format AS SELECT NULL AS module_id, 'dictionary' AS module_type")
            case .indexedView:
                // An id-only projection can read 'abc' first through the covering index.
                try db.execute(sql: """
                    INSERT INTO metadata VALUES ('abc','Other','en');
                    CREATE INDEX by_id ON metadata(id);
                    """)
            }
        }
        let inspected = try LampLibrary.inspectDatabase(at: url, fallbackID: nil, compressedByteCount: 0)
        #expect(inspected.id == "words" && inspected.kind == .dictionary)
        try await queue.read { db in
            let matches = try LampLibrary.isLocalDictionary(in: db, moduleID: inspected.id)
            let matchesOther = try LampLibrary.isLocalDictionary(in: db, moduleID: "abc")
            #expect(matches)
            #expect(!matchesOther)
        }
        try queue.close()
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        try await library.install(compiledDatabaseAt: url)
        let article = try await library.dictionaryArticle(moduleID: inspected.id, key: "word")
        #expect(article?.summary.moduleID == inspected.id)
    }

    @Test func declaredLocalDictionaryWithoutMetadataHidesBundledArticle() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: root, typed: true))
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "G26")?.summary.key == "G26")
        let url = root.appendingPathComponent("words.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE module_format(module_id TEXT, module_type TEXT);
                INSERT INTO module_format VALUES ('words','dictionary');
                CREATE TABLE book_modules(id TEXT, title TEXT, language TEXT);
                INSERT INTO book_modules VALUES ('words','Local','en');
                """)
        }
        try queue.close()
        let installed = try await library.install(compiledDatabaseAt: url)
        #expect(installed.id == "words" && installed.kind == .dictionary)
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "G26") == nil)
    }

    #if canImport(Darwin)
    @Test func hiddenLocalDictionaryLeavesTheBundledDictionaryVisible() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: root, typed: true))
        try compile(in: root, data: mixed).close()
        _ = try await library.install(from: root.appendingPathComponent("words.lamp"))
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "word") != nil)

        let files = try FileManager.default.contentsOfDirectory(
            at: library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        )
        var url = try #require(files.first { $0.pathExtension == "sqlite" })
        var values = URLResourceValues()
        values.isHidden = true
        try url.setResourceValues(values)
        let modules = try await library.installedModules()
        #expect(modules.contains { $0.id == "words" && $0.isBundled })
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "word") == nil)
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "G26")?.summary.key == "G26")
    }
    #endif

    @Test func busyLocalDictionaryDoesNotFallBackToBundledArticle() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: root, typed: true))
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "G26")?.summary.key == "G26")
        try compile(in: root, data: mixed).close()
        _ = try await library.install(from: root.appendingPathComponent("words.lamp"))
        let modules = try await library.installedModules()
        #expect(modules.contains { $0.id == "words" && !$0.isBundled })
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "G26") == nil)

        let files = try FileManager.default.contentsOfDirectory(
            at: library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        )
        let url = try #require(files.first { $0.pathExtension == "sqlite" })
        let writer = try DatabaseQueue(path: url.path)
        // Keep the exclusive lock after commit until this connection closes.
        try await writer.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA locking_mode = EXCLUSIVE; BEGIN EXCLUSIVE; COMMIT")
        }
        let error = try await #require(throws: DatabaseError.self) {
            try await library.dictionaryArticle(moduleID: "words", key: "G26")
        }
        #expect(error.resultCode == .SQLITE_BUSY)
        try writer.close()
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "G26") == nil)
    }

    @Test func localBookDoesNotHideBundledDictionaryWithSameID() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: root, typed: true))
        let book = Data(#"""
            {"meta":{"schemaVersion":"1.0","id":"words","type":"book","title":"Book","language":"en"},
             "sections":[{"id":"one","type":"chapter","title":"One",
                "content":[{"type":"paragraph","content":{"text":"Text"}}]}]}
            """#.utf8)
        let archive = root.appendingPathComponent("words.lamp")
        _ = try LampModuleCompiler().compile(data: book, sourceFilename: "book.json", destinationURL: archive)
        let installed = try await library.install(from: archive)
        #expect(installed.kind == .book)
        let article = try await library.dictionaryArticle(moduleID: "words", key: "G26")
        #expect(article?.summary.key == "G26")
    }

    @Test func localMetadataWinsOverAnUnrelatedLexiconsTableAndAnUntypedBundle() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: root, typed: false))
        let link = LampApplicationLink.dictionaryEntry(moduleID: "words", key: "G26", anchor: nil)
        #expect(try await library.resolveDictionaryLink(link)?.entry.moduleName == "Numbers")
        let queue = try compile(in: root, data: mixed)
        try queue.close()
        _ = try await library.install(from: root.appendingPathComponent("words.lamp"))
        let files = try FileManager.default.contentsOfDirectory(
            at: library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        )
        let url = try #require(files.first { $0.pathExtension == "sqlite" })
        let writer = try DatabaseQueue(path: url.path)
        try await writer.write { db in
            try db.execute(sql: """
                CREATE TABLE lexicons(id TEXT, key_type TEXT);
                UPDATE dictionary_entries SET key = 'G26';
                UPDATE dictionary_articles SET key = 'G26';
                """)
        }
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "G26") == nil)
        #expect(try await library.dictionaryArticles(moduleID: "words").divisions.isEmpty)
        #expect(try await library.resolveDictionaryLink(link) == nil)
        try await writer.write { db in
            try db.execute(sql: "UPDATE module_metadata SET key_type = printf('%17000s', 'headword')")
        }
        #expect(try await library.resolveDictionaryLink(link) == nil)
        try await writer.write { db in try db.execute(sql: "UPDATE module_metadata SET key_type = NULL") }
        let result = try await library.resolveDictionaryLink(link)
        #expect(result?.entry.moduleName == "Words")
        #expect(result?.article?.summary.title == "Word")
    }
}
