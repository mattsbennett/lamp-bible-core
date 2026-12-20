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

    @Test func theExampleFigureHasItsMedia() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try compile(in: root).read { db in
            let article = try #require(try Reader.article(in: db, module: example, key: "temple"))
            #expect(article.blocks.last?.children.first?.mediaID == "courts")
            #expect(article.media.map(\.filename) == ["courts.png"])
            #expect(try Reader.media(in: db, module: example) == article.media)
        }
    }

    @Test func missingDamagedAndOversizedMediaLeaveTheArticleOpen() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: "INSERT INTO dictionary_articles(module_id,key) VALUES ('words','one')")
            func read() throws -> [String] {
                let article = try #require(try Reader.article(in: db, module: words, key: "one"))
                return article.media.map(\.filename)
            }
            #expect(try read().isEmpty)
            #expect(try Reader.media(in: db, module: words).isEmpty)
            try db.execute(sql: "ALTER TABLE dictionary_articles ADD COLUMN media_json TEXT")
            let json = #"[false,{"id":"a","type":"image","filename":"é.png","mimeType":"image/png"},{}]"#
            let atLimit = json + String(repeating: " ", count: 1_048_576 - json.utf8.count)
            try db.execute(sql: "UPDATE dictionary_articles SET media_json = ?", arguments: [atLimit])
            #expect(try read() == ["é.png"])
            #expect(try Reader.media(in: db, module: words).map(\.filename) == ["é.png"])
            try db.execute(sql: "UPDATE dictionary_articles SET media_json = media_json || ' '")
            #expect(try read().isEmpty)
            #expect(try Reader.media(in: db, module: words).isEmpty)
        }
    }

    @Test func installReadsOneModuleAndEachFilenameOnceByBytes() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: "ALTER TABLE dictionary_articles ADD COLUMN media_json TEXT")
            for (id, filename) in [("words", "é.png"), ("WORDS", "other.png"), ("words", "é.png"), ("words", "e\u{301}.png")] {
                let media = [LampBookMedia(id: "a", type: "image", filename: filename, mimeType: "image/png")]
                let json = String(decoding: try JSONEncoder().encode(media), as: UTF8.self)
                try db.execute(sql: "INSERT INTO dictionary_articles(module_id,media_json) VALUES (?,?)", arguments: [id, json])
            }
            let names = try Reader.media(in: db, module: words).map { LampExactID($0.filename) }
            #expect(names.sorted() == [LampExactID("e\u{301}.png"), LampExactID("é.png")])
        }
    }

    @Test func aNumericOwnerCannotSupplyMediaForATextID() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: """
                CREATE TABLE dictionary_articles(module_id INTEGER, media_json TEXT);
                INSERT INTO dictionary_articles VALUES (1, '[{"id":"m","type":"image","filename":"a.png","mimeType":"image/png"}]')
                """)
            let module = Reader.Module(id: "01", name: "Words", isHeadword: true)
            #expect(try Reader.media(in: db, module: module).isEmpty)
        }
    }

    @Test func installLimitsMediaNamesAndTotalBytes() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: articleTable)
            try db.execute(sql: "ALTER TABLE dictionary_articles ADD COLUMN media_json TEXT")
            func add(_ json: String) throws {
                try db.execute(sql: "INSERT INTO dictionary_articles(module_id,media_json) VALUES ('words',?)", arguments: [json])
            }
            for i in 0...32 {
                let list = #"[{"id":"m","type":"image","filename":"\#(i).png","mimeType":"image/png"}]"#
                try add(list.padding(toLength: 1_048_576, withPad: " ", startingAt: 0))
            }
            #expect(try Reader.media(in: db, module: words).count == 32)
            try db.execute(sql: "DELETE FROM dictionary_articles")
            for i in 0..<3 {
                let entries = (0..<6700).map { LampBookMedia(id: "m", type: "image", filename: "\(i)-\($0)", mimeType: "image/png") }
                try add(String(decoding: JSONEncoder().encode(entries), as: UTF8.self))
            }
            #expect(try Reader.media(in: db, module: words).count == 20_000)
        }
    }

    @Test func aCancelledFetchStopsEvenWithoutArticleTables() async throws {
        let task = Task {
            try DatabaseQueue().read { db in
                withUnsafeCurrentTask { $0?.cancel() }
                return try Reader.media(in: db, module: words)
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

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

        func install(in db: Database, name: String = "counted", cancelAt: Int? = nil) {
            db.add(function: DatabaseFunction(name, argumentCount: 1) { values in
                self.lock.withLock { self.value += 1 }
                if let cancelAt, self.count == cancelAt { withUnsafeCurrentTask { $0?.cancel() } }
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

    @Test func entriesBoundReadsAndSkipSensesInKeyOrder() throws {
        try DatabaseQueue().write { db in
            let senses = Counter(), lemmas = Counter()
            senses.install(in: db)
            lemmas.install(in: db, name: "seen")
            try db.execute(sql: """
                CREATE TABLE stored(module_id, key, lemma, senses_json);
                WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 450)
                INSERT INTO stored SELECT 'words', 'H'||i, 'Word', '[]' FROM n;
                CREATE VIEW dictionary_entries AS
                SELECT module_id, key, seen(lemma) AS lemma, counted(senses_json) AS senses_json FROM stored
                """)
            var cursor: Reader.EntryCursor?
            var keys: [String] = []
            var sizes: [Int] = []
            for limit in [9, 90, Int.max, 200] {
                let before = lemmas.count
                let first = cursor == nil
                let page = try Reader.entries(in: db, module: numbers, after: cursor, limit: limit)
                let part = page.sections.flatMap(\.entries).map(\.key)
                sizes.append(part.count)
                keys += part
                cursor = page.next
                // The projection and three text checks run once per row on the first page.
                #expect(lemmas.count - before == (first ? 4 * 450 : 0))
                #expect(senses.count == 0)
            }
            #expect(sizes == [9, 90, 200, 151])
            let expected = (1...450).map { "H\($0)" }
            #expect(keys == expected)
            #expect(cursor == nil)
            _ = try Row.fetchOne(db, sql: "SELECT * FROM dictionary_entries LIMIT 1")
            #expect(senses.count == 1)
        }
    }

    @Test func entriesComparePrefixesNumbersSuffixesAndRawBytes() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            func sorted(_ keys: [String]) throws -> [String] {
                try db.execute(sql: "DELETE FROM dictionary_entries")
                for key in keys.reversed() {
                    try db.execute(sql: "INSERT INTO dictionary_entries(module_id,key) VALUES ('words',?)",
                                   arguments: [key])
                }
                return try Reader.entries(in: db, module: numbers).sections.flatMap(\.entries).map(\.key)
            }
            let numeric = ["H2", "H10", "H100"]
            #expect(try sorted(numeric) == numeric)
            let variants = ["H1254", "H1254.1", "H1254A", "H1254a", "H1255"]
            #expect(try sorted(variants) == variants)
            let prefixes = ["BDB-2", "BDB-10", "G2", "G2424I", "H1"]
            #expect(try sorted(prefixes) == prefixes)
            let bare = ["G", "H", "H0", "H1", "word"]
            #expect(try sorted(bare) == bare)
            let padded = ["H00", "H0002", "H2", "H002A", "H10"]
            #expect(try sorted(padded) == padded)
            let huge = ["H" + String(repeating: "9", count: 80), "H1" + String(repeating: "0", count: 80)]
            #expect(try sorted(huge) == huge)
        }
    }

    @Test func entryCursorReplaysTheSameNumericBoundary() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key) VALUES ('words','H10'),('words','H9'),('words','H11')
                """)
            let first = try Reader.entries(in: db, module: numbers, limit: 1)
            let cursor = try #require(first.next)
            for _ in 0..<2 {
                let second = try Reader.entries(in: db, module: numbers, after: cursor, limit: 1)
                #expect(second.sections.first?.entries.first?.key == "H10")
                let next = try #require(second.next)
                let last = try Reader.entries(in: db, module: numbers, after: next)
                #expect(last.sections.flatMap(\.entries).map(\.key) == ["H11"])
                #expect(last.next == nil)
            }
        }
    }

    @Test func entrySnapshotRejectsExcessBytesBeforeReturningAPartialPage() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 1024)
                INSERT INTO dictionary_entries(module_id,key,lemma) SELECT 'words', 'H'||i, ? FROM n
                """, arguments: [metadata])
            #expect(throws: DatabaseError.self) { try Reader.entries(in: db, module: numbers, limit: 1) }
        }
    }

    @Test func entrySnapshotEnforcesRowAndByteLimitsExactly() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key) VALUES ('words','H1'),('words','H2')
                """)
            let exact = try Reader.entries(in: db, module: numbers, limits: .init(headwords: 2, titleBytes: 12))
            #expect(exact.sections.first?.entries.count == 2)
            for limit in [LampDictionaryIndex.Limits(headwords: 1), .init(titleBytes: 11)] {
                let error = #expect(throws: DatabaseError.self) {
                    try Reader.entries(in: db, module: numbers, limit: 1, limits: limit)
                }
                #expect(error?.resultCode == .SQLITE_TOOBIG)
            }
        }
    }

    @Test func entryReadStopsAtTheCancellingRow() async throws {
        let reads = Counter()
        let task = Task {
            try DatabaseQueue().write { db in
                reads.install(in: db, cancelAt: 5)
                try db.execute(sql: """
                    CREATE VIEW dictionary_entries AS
                    WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 20)
                    SELECT 'words' AS module_id, 'H'||i AS key, 'Word' AS lemma FROM n WHERE counted(i)
                    """)
                return try Reader.entries(in: db, module: numbers)
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(reads.count == 5)
    }

    @Test func entrySortStopsAtTheCancellingComparison() async throws {
        let task = Task {
            try DatabaseQueue().write { db in
                try db.execute(sql: entryTable)
                try db.execute(sql: """
                    INSERT INTO dictionary_entries(module_id,key) VALUES
                    ('words','H10'),('words','H3'),('words','H9'),('words','H1')
                    """)
                var comparisons = 0
                defer { #expect(comparisons == 2) }
                return try Reader.entries(in: db, module: numbers, limits: .init()) {
                    comparisons += 1
                    if comparisons == 2 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func entriesUseTheKeyForNullLemmas() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','Beth',NULL),('words','Zion','Ark')
                """)
            let page = try Reader.entries(in: db, module: words)
            #expect(page.sections.map(\.letter) == ["A", "B"])
            #expect(page.sections.flatMap(\.entries).map(\.title) == ["Ark", "Beth"])
        }
    }

    @Test func headwordEntriesFileQuotedAndTransliteratedTitlesWithTheirLetters() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','ark','Ark'), ('words','adon','ʾĀDÔN'), ('words','iam','“I AM”'), ('words','zion','Zion')
                """)
            let page = try Reader.entries(in: db, module: words)
            #expect(page.sections.map(\.letter) == ["A", "I", "Z"])
            #expect(page.sections.flatMap(\.entries).map(\.title) == ["ʾĀDÔN", "Ark", "“I AM”", "Zion"])
        }
    }

    @Test func headwordNonlettersFollowLettersAcrossPages() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','days','7 days'), ('words','zion','Zion'), ('words','ark','Ark')
                """)
            var list = LampDictionaryEntryList()
            while list.hasMore {
                list.append(try Reader.entries(in: db, module: words, after: list.next, limit: 1))
            }
            #expect(list.sections.map(\.letter) == ["A", "Z", "#"])
        }
    }

    @Test func lexiconBlocksIgnoreUnnumberedKeysAtBoundaries() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','!','α'), ('words','A1','α'), ('words','Intro','α'),
                ('words','Z1','α'), ('words','end','α')
                """)
            let page = try Reader.entries(in: db, module: numbers)
            #expect(page.sections.map { $0.block?.title } == ["A1–A1", "Z1–Z1"])
            #expect(page.sections.map { $0.entries.map(\.key) } == [["!", "A1", "Intro"], ["Z1", "end"]])
        }
    }

    @Test func headwordEntriesSortByFoldedTitleThenKeyBytes() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','Zion','Zion'),('words','abba','abba'),('words','Éden','Éden'),
                ('words','z','EDEN'),('words','a','ÉDEN'),('words','Beth',' ')
                """)
            let page = try Reader.entries(in: db, module: words)
            #expect(page.sections.map(\.letter) == ["A", "B", "E", "Z"])
            #expect(page.sections.flatMap(\.entries).map(\.key) == ["abba", "Beth", "a", "z", "Éden", "Zion"])
        }
    }

    @Test func entriesRejectDamagedMetadataAndInvalidRequests() throws {
        try DatabaseQueue().write { db in
            #expect(try Reader.entries(in: db, module: words).sections.isEmpty)
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','','empty'), ('words','bad'||char(0)||'key','nul'), ('words',x'61','blob'),
                ('words','nul','a'||char(0)), ('words','blob',x'61'), ('words',?,'long'),
                ('words','long',?), ('WORDS','foreign','word'), ('words','good',?),
                ('words','G26','A'), ('words','th123','skip')
                """, arguments: [metadata + "x", metadata + "x", metadata])
            let first = try Reader.entries(in: db, module: words, limit: 1)
            #expect(first.sections.isEmpty)
            let cursor = try #require(first.next)
            let last = try Reader.entries(in: db, module: words, after: cursor)
            let keys = last.sections.flatMap(\.entries).map(\.key)
            #expect(keys.allSatisfy { $0.utf8.count <= Reader.metadataBytes })
            #expect(keys.map { String($0.prefix(8)) } == ["good"])
            #expect(last.next == nil)
            let reads = Counter()
            reads.install(in: db)
            try db.execute(sql: """
                DROP TABLE dictionary_entries;
                CREATE VIEW dictionary_entries AS SELECT counted('words') AS module_id, 'key' AS key, 'Word' AS lemma
                """)
            for id in ["", "words\0tail", metadata + "x"] {
                let module = Reader.Module(id: id, name: "", isHeadword: false)
                #expect(try Reader.entries(in: db, module: module).sections.isEmpty)
            }
            for limit in [0, Int.min] {
                #expect(try Reader.entries(in: db, module: words, limit: limit).sections.isEmpty)
            }
            #expect(reads.count == 0)
            #expect(try Reader.entries(in: db, module: words).sections.count == 1)
            #expect(reads.count > 0)
        }
    }

    @Test func lexiconBlocksRestartAfterAGapAndWrap() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','G1','α'), ('words','G5207','υἱός'), ('words','G5547','Χριστός'), ('words','G5624','ω'),
                ('words','G6000','α'), ('words','G6001','β'), ('words','G6002','γ'), ('words','G6003','δ'),
                ('words','G6004','δ'), ('words','H1','δ')
                """)
            var list = LampDictionaryEntryList()
            while list.hasMore {
                list.append(try Reader.entries(in: db, module: numbers, after: list.next, limit: 1))
            }
            #expect(list.sections.map(\.letter) == ["Α", "Υ", "Χ", "Ω", "Α", "Β", "Γ", "Δ", "Δ"])
            #expect(list.sections.map { $0.block?.title } == [
                "G1–G5624", "G1–G5624", "G1–G5624", "G1–G5624",
                "G6000–G6004", "G6000–G6004", "G6000–G6004", "G6000–G6004", "H1–H1"
            ])
            #expect(list.sections.first { $0.letter == "Υ" }?.entries.first?.key == "G5207")
            let page = try Reader.entries(in: db, module: numbers)
            #expect(page.sections.count == list.sections.count)
        }
    }

    @Test func lexiconGapOrWrapAloneKeepsOnePass() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            for (prefix, lemmas, letters) in [
                ("G", ["α", "μεμψίμοιρος", "μέν", "ω", "ω"], ["Α", "Μ", "Ω"]),
                ("BDB-", ["א", "תורה", "א", "ב", "ת"], ["א", "ב", "ת"])
            ] {
                try db.execute(sql: "DELETE FROM dictionary_entries")
                let keys = prefix == "G" ? [1, 3202, 3303, 5623, 5624] : [1, 2, 3, 4, 5]
                for (number, lemma) in zip(keys, lemmas) {
                    try db.execute(sql: "INSERT INTO dictionary_entries(module_id,key,lemma) VALUES ('words',?,?)",
                                   arguments: [prefix + String(number), lemma])
                }
                let page = try Reader.entries(in: db, module: numbers)
                #expect(page.sections.allSatisfy { $0.block == nil })
                #expect(page.sections.map(\.letter) == letters)
            }
        }
    }

    @Test func lexiconSectionsAdvanceWithinEachAlphabet() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','G1','1'), ('words','G2','ω'), ('words','G3','ἄλφα'), ('words','G4','β'),
                ('words','G5','-'), ('words','H1','אָב'), ('words','H2','ד'), ('words','H3','ג'),
                ('words','H4','ה'), ('words','H5','ש'), ('words','H6','ו'), ('words','H7','ו')
                """)
            let page = try Reader.entries(in: db, module: numbers)
            // Leading ω borrows Α. Of א ד ה and א ג ה, the former starts its second letter earlier.
            #expect(page.sections.map(\.letter) == ["#", "Α", "Β", "א", "ד", "ה", "ו"])
            #expect(page.sections.map { $0.entries.map(\.key) } == [
                ["G1"], ["G2", "G3"], ["G4", "G5"], ["H1"], ["H2", "H3"], ["H4", "H5"], ["H6", "H7"]
            ])
        }
    }

    @Test func lexiconSectionsKeepOrderedGreekAndIgnoreAnEarlyHebrewPrefix() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            let greek = "ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ".map(String.init)
            let hebrew = "אבגדהוזחטיכלמנסעפצקרשת".map(String.init)
            for (prefix, lemmas) in [("G", greek), ("H", ["אָב", "תּוֹרָה"] + hebrew)] {
                for (index, lemma) in lemmas.enumerated().reversed() {
                    try db.execute(sql: "INSERT INTO dictionary_entries(module_id,key,lemma) VALUES ('words',?,?)",
                                   arguments: ["\(prefix)\(index + 1)", lemma])
                }
            }
            let page = try Reader.entries(in: db, module: numbers)
            #expect(page.sections.map(\.letter) == greek + hebrew)
            #expect(page.sections.prefix(greek.count).flatMap(\.entries).map(\.title) == greek)
            #expect(page.sections.dropFirst(greek.count).first?.entries.map(\.key) == ["H1", "H2", "H3"])
        }
    }

    @Test(arguments: [false, true])
    func lexiconSectionsJoinAcrossPages(replaced: Bool) throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','H1','א'), ('words','H2','ב'), ('words','H3','ת'),
                ('words','H4','ג'), ('words','H5','ג'), ('words','H6','ד')
                """)
            var list = LampDictionaryEntryList()
            list.append(try Reader.entries(in: db, module: numbers, limit: 2))
            let cursor = try #require(list.next)
            if replaced { try db.execute(sql: "DELETE FROM dictionary_entries WHERE key = 'H2'") }
            // H3 needs the prefix of this edition. The suffix alone would put it under ג.
            let resumed = try Reader.entries(in: db, module: numbers, after: cursor, limit: 2)
            #expect(resumed.sections.map(\.letter) == [replaced ? "א" : "ב", "ג"])
            list.append(resumed)
            let next = try #require(list.next)
            list.append(try Reader.entries(in: db, module: numbers, after: next))
            #expect(!list.hasMore)
            let letters = replaced ? ["א", "ב", "א", "ג", "ד"] : ["א", "ב", "ג", "ד"]
            #expect(list.sections.map(\.letter) == letters)
            let groups = replaced ? [["H1"], ["H2"], ["H3"]] : [["H1"], ["H2", "H3"]]
            #expect(list.sections.map { $0.entries.map(\.key) } == groups + [["H4", "H5"], ["H6"]])
        }
    }

    @Test func entrySectionsKeepPointedLemmasTogetherAndKeysInOrder() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','H2','אָב'), ('words','H1','אֲבֵדָה'), ('words','H10','אָב'),
                ('words','H11','12'), ('words','H3','éden'), ('words','word','')
                """)
            let page = try Reader.entries(in: db, module: numbers)
            #expect(page.sections.allSatisfy { $0.block == nil })
            #expect(page.sections.map(\.letter) == ["א"])
            #expect(page.sections.map { $0.entries.map(\.key) } == [["H1","H2","H3","H10","H11","word"]])
            #expect(page.sections.first?.entries.prefix(2).map(\.title) == ["אֲבֵדָה", "אָב"])
            #expect(page.sections.last?.entries.last?.title == "word")
        }
    }

    @Test(arguments: ["UTF-16le", "UTF-16be"])
    func entryCursorAdvancesInUTF16(_ encoding: String) throws {
        try DatabaseQueue().writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA encoding = '\(encoding)'")
            try db.execute(sql: entryTable)
            #expect(try String.fetchOne(db, sql: "PRAGMA encoding") == encoding)
            try db.execute(sql: "INSERT INTO dictionary_entries(module_id,key) VALUES ('words','H9'),('words','H10')")
            let first = try Reader.entries(in: db, module: numbers, limit: 1)
            #expect(first.sections.first?.entries.first?.key == "H9")
            let cursor = try #require(first.next)
            let last = try Reader.entries(in: db, module: numbers, after: cursor, limit: 1)
            #expect(last.sections.first?.entries.first?.key == "H10")
            #expect(last.next == nil)
        }
    }

    @Test func entryCursorPreservesMalformedUTF8Bytes() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words',CAST(X'FF' AS TEXT),'last'),('words',CAST(X'FE' AS TEXT),'first')
                """)
            let first = try Reader.entries(in: db, module: numbers, limit: 1)
            #expect(first.sections.first?.entries.first?.title == "first")
            let cursor = try #require(first.next)
            let last = try Reader.entries(in: db, module: numbers, after: cursor, limit: 1)
            #expect(last.sections.first?.entries.first?.title == "last")
            #expect(last.next == nil)
        }
    }

    @Test func entryCursorRejectsForeignModulesAndResumesAcrossEditions() throws {
        func dictionary() throws -> DatabaseQueue {
            let queue = try DatabaseQueue()
            try queue.write { db in
                try db.execute(sql: entryTable)
                try db.execute(sql: """
                    INSERT INTO dictionary_entries(module_id,key) VALUES ('words','a'),('words','b'),('WORDS','c')
                    """)
            }
            return queue
        }
        let queue = try dictionary()
        let cursor = try #require(try queue.read { try Reader.entries(in: $0, module: words, limit: 1).next })
        try queue.read { db throws in
            let other = Reader.Module(id: "WORDS", name: words.name, isHeadword: true)
            #expect(try Reader.entries(in: db, module: other, after: cursor).sections.isEmpty)
            let restarted = try Reader.entries(in: db, module: numbers, after: cursor, limit: 1)
            #expect(restarted.sections.flatMap(\.entries).map(\.key) == ["a"])
            let numeric = try #require(restarted.next)
            let headwords = try Reader.entries(in: db, module: words, after: numeric)
            #expect(headwords.sections.flatMap(\.entries).map(\.key) == ["a", "b"])
        }
        try dictionary().read { db throws in
            let resumed = try Reader.entries(in: db, module: words, after: cursor)
            #expect(resumed.sections.flatMap(\.entries).map(\.key) == ["b"])
            let same = try #require(try Reader.entries(in: db, module: words, limit: 1).next)
            #expect(Set([cursor, same]).count == 1)
        }
        try queue.write { db in
            try db.execute(sql: "UPDATE dictionary_entries SET lemma = 'Zion' WHERE key = 'b'")
            let renamed = Reader.Module(id: words.id, name: "Revised", isHeadword: true)
            let resumed = try Reader.entries(in: db, module: renamed, after: cursor)
            #expect(resumed.sections.flatMap(\.entries).map(\.title) == ["Zion"])
        }
    }

    @Test func entryCursorResumesFromTheLastVisibleRowOrAdvancesPastAnEmptyPage() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key,lemma) VALUES
                ('words','ark','Ark'), ('words','G26','Love'), ('words','zion','Zion')
                """)
            let first = try Reader.entries(in: db, module: words, limit: 2)
            let cursor = try #require(first.next)
            try db.execute(sql: "INSERT INTO dictionary_entries(module_id,key,lemma) VALUES ('words','beth','Beth')")
            let middle = try Reader.entries(in: db, module: words, after: cursor, limit: 1)
            #expect(middle.sections.first?.entries.map(\.key) == ["beth"])
            let next = try #require(middle.next)
            let empty = try Reader.entries(in: db, module: words, after: next, limit: 1)
            #expect(empty.sections.isEmpty)
            let skipped = try #require(empty.next)
            try db.execute(sql: "INSERT INTO dictionary_entries(module_id,key,lemma) VALUES ('words','ash','Ash')")
            let last = try Reader.entries(in: db, module: words, after: skipped, limit: 1)
            #expect(last.sections.first?.entries.map(\.key) == ["zion"])
            #expect(last.next == nil)
        }
    }

    @Test func numericCursorResumesAfterADeletedBoundary() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: entryTable)
            try db.execute(sql: """
                INSERT INTO dictionary_entries(module_id,key) VALUES ('words','H9'),('words','H11')
                """)
            let cursor = try #require(try Reader.entries(in: db, module: numbers, limit: 1).next)
            try db.execute(sql: """
                DELETE FROM dictionary_entries WHERE key = 'H9';
                INSERT INTO dictionary_entries(module_id,key) VALUES ('words','H8'),('words','H10')
                """)
            let rest = try Reader.entries(in: db, module: numbers, after: cursor)
            #expect(rest.sections.flatMap(\.entries).map(\.key) == ["H10", "H11"])
            #expect(rest.next == nil)
        }
    }

    @Test func cancelledEntryBrowseStopsBeforeReading() async throws {
        let task = Task {
            try DatabaseQueue().read { db in
                withUnsafeCurrentTask { $0?.cancel() }
                return try Reader.entries(in: db, module: words)
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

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

    @Test func aBookLinkOpensADictionaryCompiledBeforeArticles() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = Data(#"""
            {"meta":{"schemaVersion":"3.0","id":"words","name":"Words","type":"dictionary","keyType":"headword","language":"english"},
             "entries":[{"key":"temple","lemma":"Temple","senses":[{"id":"1","gloss":"Sanctuary"}]}]}
            """#.utf8)
        let queue = try compile(in: root, data: source)
        // Older compilers omitted both tables. Today's compiler leaves them empty.
        try await queue.write { db in
            try db.execute(sql: "DROP TABLE dictionary_articles_fts; DROP TABLE dictionary_articles")
        }
        try queue.close()
        let archive = root.appendingPathComponent("words.lamp")
        try LampZlib.compress(Data(contentsOf: URL(fileURLWithPath: queue.path))).write(to: archive)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)

        let sources = try await library.dictionarySources()
        #expect(sources.first?.listsEntries == true)
        #expect(LampDictionaryShelf(sources).searchPlan(for: "Temple", in: .allDictionaries).articles.isEmpty)
        let page = try await library.dictionaryEntries(moduleID: "words")
        #expect(page.sections.first?.entries.map(\.title) == ["Temple"])
        let target = LampLinkTarget(kind: "dictionary", module: "words", entry: "temple")
        let link = try #require(LampApplicationLink(target: target, containingKind: "book", containingModuleID: "guide"))
        let result = try await library.resolveDictionaryLink(link)
        #expect(result?.entry.summary == "Sanctuary")
        #expect(result?.article == nil)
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

    // Linux's Foundation won't let a test subclass FileManager to count listings.
    #if canImport(Darwin)
    @Test func entryPagesListTheInstalledFolderOnceAndResumeAfterReinstall() async throws {
        final class Listings: FileManager, @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            var count: Int { lock.withLock { value } }

            override func contentsOfDirectory(
                at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?,
                options mask: FileManager.DirectoryEnumerationOptions
            ) throws -> [URL] {
                if url.lastPathComponent == "Databases" { lock.withLock { value += 1 } }
                return try super.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: mask)
            }
        }
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let listings = Listings()
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"), fileManager: listings)
        let installer = LampLibrary(rootURL: library.rootURL)
        try compile(in: root).close()
        let archive = root.appendingPathComponent("example-articles.lamp")
        _ = try await installer.install(from: archive)
        let first = try await library.dictionaryEntries(moduleID: example.id, limit: 1)
        let cursor = try #require(first.next)
        let rest = try await library.dictionaryEntries(moduleID: example.id, after: cursor)
        #expect(rest.sections.flatMap(\.entries).map(\.key) == ["synagogue", "temple"])
        #expect(listings.count == 1)

        let revised = Data(#"""
            {"meta":{"schemaVersion":"3.1","id":"example-articles","name":"Example Bible Dictionary","type":"dictionary","keyType":"headword","language":"english"},
             "entries":[{"key":"ark","lemma":"Ark","senses":[{"id":"1","gloss":"Boat"}]},
                        {"key":"sanctuary","lemma":"Sanctuary","senses":[{"id":"1","gloss":"Holy place"}]},
                        {"key":"temple","lemma":"Temple","senses":[{"id":"1","gloss":"Temple"}]},
                        {"key":"hill","lemma":"Zion","senses":[{"id":"1","gloss":"Hill"}]}]}
            """#.utf8)
        _ = try LampModuleCompiler().compile(data: revised, sourceFilename: "revised.json", destinationURL: archive)
        _ = try await installer.install(from: archive)
        let middle = try await library.dictionaryEntries(moduleID: example.id, after: cursor, limit: 1)
        let next = try #require(middle.next)
        let last = try await library.dictionaryEntries(moduleID: example.id, after: next, limit: 1)
        let keys = [first, middle, last].flatMap(\.sections).flatMap(\.entries).map(\.key)
        #expect(keys == ["sanctuary", "temple", "hill"])
        #expect(last.next == nil)
        let fresh = try await library.dictionaryEntries(moduleID: example.id)
        #expect(fresh.sections.first?.entries.first?.title == "Ark")
        #expect(try await library.dictionarySources().first?.listsEntries == true)
    }
    #endif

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

    @Test(arguments: [false, true])
    func dictionaryVisitPropagatesCancellation(otherError: Bool) async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        try compile(in: root).close()
        _ = try await library.install(from: root.appendingPathComponent("example-articles.lamp"))
        let task = Task {
            _ = try await library.installedDatabases { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                if otherError { throw CocoaError(.fileReadCorruptFile) }
                try Task.checkCancellation()
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func dictionarySourcesSkipAnUnreadableLocalDictionary() async throws {
        let sources = try await sourcesWithDamagedDictionary(bundled: false)
        #expect(sources.map(\.moduleID) == [example.id])
    }

    @Test func damagedLocalDictionaryHidesItsBundledCopy() async throws {
        let sources = try await sourcesWithDamagedDictionary(bundled: true)
        #expect(!sources.contains { $0.moduleID == "words" })
        #expect(sources.contains { $0.moduleID == "WORDS" && $0.isBundled })
    }

    private func sourcesWithDamagedDictionary(bundled: Bool) async throws -> [LampDictionarySource] {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = bundled ? try await bundle(in: root, typed: true) : nil
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"), bundledModulesArchiveURL: archive)
        try compile(in: root, data: mixed).close()
        _ = try await library.install(from: root.appendingPathComponent("words.lamp"))
        let files = try FileManager.default.contentsOfDirectory(
            at: library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        )
        let url = try #require(files.first { $0.pathExtension == "sqlite" })
        try compile(in: root).close()
        _ = try await library.install(from: root.appendingPathComponent("example-articles.lamp"))

        // Inventory reads the first row. Only the visitor looks up the id by index.
        let queue = try DatabaseQueue(path: url.path)
        let offset = try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE damaged(id TEXT PRIMARY KEY, name TEXT, language TEXT);
                INSERT INTO damaged SELECT id, name, language FROM module_metadata;
                DROP TABLE module_metadata;
                ALTER TABLE damaged RENAME TO module_metadata;
                """)
            let page = try #require(try Int.fetchOne(db, sql:
                "SELECT rootpage FROM sqlite_master WHERE type='index' AND tbl_name='module_metadata'"))
            let size = try #require(try Int.fetchOne(db, sql: "PRAGMA page_size"))
            return UInt64((page - 1) * size)
        }
        try queue.close()
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seek(toOffset: offset)
        try file.write(contentsOf: Data([0]))
        return try await library.dictionarySources()
    }

    @Test func localDictionaryWinsOverBundledSourceWithSameID() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: root, typed: true))
        try compile(in: root, data: mixed).close()
        _ = try await library.install(from: root.appendingPathComponent("words.lamp"))
        let installed = try #require(library.installedDatabaseURL(moduleID: "words"))
        let files = try await library.dictionarySourceFiles()
        let urls = files.filter { $0.source.moduleID == "words" }.map { $0.url.resolvingSymlinksInPath() }
        #expect(urls == [installed.resolvingSymlinksInPath()])
        let sources = try await library.dictionarySources()
        let shelf = LampDictionaryShelf(sources)
        #expect(!sources.contains { $0.moduleID == "words" && $0.isBundled })
        #expect(shelf.dictionaries.first { $0.moduleID == "words" }?.name == "Words")
        #expect(!shelf.lexicons.contains { $0.moduleID == "words" })
    }

    @Test func dictionarySourcesFallBackToEntriesWhenNoArticleIsUsable() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = try compile(in: root, data: mixed)
        try await queue.write { db in
            try db.execute(sql: """
                UPDATE dictionary_articles SET blocks_json = x'00';
                INSERT INTO dictionary_articles(id,module_id,key,title,order_index,blocks_json) VALUES
                ('number','words','G26','Number',1,'[]'), ('empty','words','','Empty',2,'[]')
                """)
        }
        try queue.close()
        let archive = root.appendingPathComponent("words.lamp")
        try LampZlib.compress(Data(contentsOf: URL(fileURLWithPath: queue.path))).write(to: archive)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)
        let source = try #require(try await library.dictionarySources().first)
        #expect(source.listsEntries)
        let page = try await library.dictionaryEntries(moduleID: source.moduleID)
        #expect(page.sections.first?.entries.map(\.key) == ["word"])
    }

    @Test func dictionarySourcesListLocalArticlesBeforeBundledLexicons() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: root, typed: true))
        try compile(in: root).close()
        _ = try await library.install(from: root.appendingPathComponent("example-articles.lamp"))
        let sources = try await library.dictionarySources()
        #expect(sources.count == 5)
        #expect(sources.first?.id == LampExactID(example.id))
        #expect(sources.first?.kind == .dictionary)
        #expect(sources.first?.name == example.name)
        #expect(sources.first?.listsEntries == false)
        #expect(sources.first { $0.moduleID == "words" }?.listsEntries == true)
        let entries = try await library.dictionaryEntries(moduleID: "words")
        #expect(entries.sections.first?.entries.map(\.key) == ["G26"])
        #expect(sources.first?.language == "english")
        #expect(sources.first?.isBundled == false)
        #expect(sources.dropFirst().allSatisfy { $0.isBundled })
        #expect(sources.first { $0.moduleID == "words" }?.kind == .lexicon)
        #expect(sources.first { $0.moduleID == "WORDS" }?.kind == .dictionary)
        #expect(try await library.dictionarySources() == sources)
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
