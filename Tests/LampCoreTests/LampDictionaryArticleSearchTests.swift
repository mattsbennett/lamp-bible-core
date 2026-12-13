import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

struct LampDictionaryArticleSearchTests {
    private typealias Search = LampModuleSearch
    private typealias Hit = LampModuleSearchResult
    private let example = LampSearchedModule(
        id: "example-articles", name: "Example Bible Dictionary", isHeadwordDictionary: true
    )

    private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        init() throws {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func archive(legacy: Bool = false) throws -> URL {
            let source = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(legacy ? "Schemas/lexicon_example.json" : "Schemas/lexicon_article_example.json")
            return try LampModuleCompiler().compile(
                data: Data(contentsOf: source), sourceFilename: source.lastPathComponent,
                destinationURL: root.appendingPathComponent(legacy ? "lexicon_example.lamp" : "example-articles.lamp")
            ).outputURL
        }

        func database(legacy: Bool = false) throws -> DatabaseQueue {
            let url = root.appendingPathComponent("example.sqlite")
            try LampZlib.decompress(Data(contentsOf: archive(legacy: legacy))).write(to: url)
            return try DatabaseQueue(path: url.path)
        }
    }

    @Test func aWordOnlyAnArticleHoldsIsFound() throws {
        let fixture = try Fixture()
        try fixture.database().read { db in
            let query = LampSearchQuery("nazareth")
            let hits = try Search.dictionaryArticles(in: db, modules: [example], query: query, limit: 5)
            let hit = try #require(hits.first)
            #expect(hit.snippet.contains("as at <mark>Nazareth</mark>"))
            #expect(hits == [Hit(
                id: "dictionary-article:example-articles:synagogue", kind: .dictionary,
                moduleID: example.id, moduleName: example.name, title: "Synagogue", snippet: hit.snippet,
                entryKey: "synagogue", place: .dictionaryEntry(moduleID: example.id, key: "synagogue", anchor: nil)
            )])
            #expect(hit.opensDictionaryArticle)
            let deferred = try Search.dictionaryArticles(
                in: db, modules: [example], query: query, limit: 5, snippets: false
            )
            #expect(deferred == [hit.withSnippet(Search.rankingSnippet(for: query))])
            #expect(try Search.dictionaryArticleSnippets(for: deferred, in: db, query: query) == hits)
        }
    }

    @Test func everyHitOpensItsArticleByItsPlace() throws {
        let fixture = try Fixture()
        try fixture.database().read { db in
            let module = LampDictionaryReader.Module(id: example.id, name: example.name, isHeadword: true)
            let hits = try Search.dictionaryArticles(in: db, modules: [example], query: .init("temple"), limit: 5)
            #expect(hits.count == 3)
            for hit in hits {
                let place = try #require(hit.place)
                let url = try #require(place.placeURL)
                #expect(LampApplicationLink(url: url) == place)
                let opened = try #require(try LampDictionaryReader.resolve(place, in: db, module: module)?.article)
                #expect(opened.summary.key == hit.entryKey)
                #expect(opened.summary.title == hit.title)
            }
        }
    }

    @Test func aTitleOutranksABody() throws {
        let fixture = try Fixture()
        try fixture.database().read { db in
            let hits = try Search.dictionaryArticles(in: db, modules: [example], query: .init("temple"), limit: 1)
            #expect(hits.map(\.title) == ["Temple"])
        }
        // Equal lengths. The body repeats the word twice, the title once.
        try DatabaseQueue().write { db in
            try db.execute(sql: table + """
                INSERT INTO dictionary_articles VALUES
                ('words','body','Place',NULL,1,'[]','Hope hope'),
                ('words','title','Hope',NULL,2,'[]','Other words');
                """ + index)
            #expect(try search(db, limit: 1).map(\.entryKey) == ["title"])
        }
    }

    private let table = """
        CREATE TABLE dictionary_articles(
            module_id COLLATE NOCASE, key COLLATE NOCASE, title, division, order_index, blocks_json, search_text
        );
        CREATE INDEX address ON dictionary_articles(module_id COLLATE BINARY, key COLLATE BINARY);
        """
    private let index = """
        CREATE VIRTUAL TABLE dictionary_articles_fts USING fts5(
            title, search_text, content='dictionary_articles', content_rowid='rowid');
        INSERT INTO dictionary_articles_fts(dictionary_articles_fts) VALUES('rebuild');
        """
    private let words = LampSearchedModule(id: "words", name: "Words")

    private func search(_ db: Database, _ query: String = "hope", limit: Int = 20) throws -> [Hit] {
        try Search.dictionaryArticles(in: db, modules: [words], query: .init(query), limit: limit)
    }

    @Test func theIndexAndTheFallbackFindTheSameArticles() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: table + """
                INSERT INTO dictionary_articles VALUES
                ('words','second','Hope','B',1,'[]','résurrection at dawn'),
                ('words','first','Hope','A',2,'[]','Hope résurrection');
                """ + index)
            try LampSearchWords.rebuild(index: "dictionary_articles_fts", in: db)
            let queries = ["*esurr", "hope resurrection", "\"hope resurrection\"", "at dawn"]
            let indexed = try queries.map { try search(db, $0).sorted { $0.id < $1.id } }
            #expect(indexed.map(\.count) == [2, 2, 1, 1])
            #expect(indexed[1].map(\.holdsPhrase) == [true, false])
            #expect(indexed[2].first?.entryKey == "first")
            try db.execute(sql: "DROP TABLE dictionary_articles_fts")
            for (query, expected) in zip(queries, indexed) {
                #expect(try search(db, query) == expected)
            }
            #expect(try search(db, limit: 1).map(\.entryKey) == ["first"])
            try db.execute(sql: "CREATE TABLE dictionary_articles_fts(title, search_text)")
            #expect(try search(db).count == 2)
            // Even a real index cannot join a table without rowids.
            try db.execute(sql: """
                DROP TABLE dictionary_articles_fts;
                ALTER TABLE dictionary_articles RENAME TO original;
                CREATE TABLE dictionary_articles(
                    module_id, key, title, division, order_index, blocks_json, search_text,
                    PRIMARY KEY(module_id, key)
                ) WITHOUT ROWID;
                INSERT INTO dictionary_articles SELECT * FROM original;
                CREATE VIRTUAL TABLE dictionary_articles_fts USING fts5(title, search_text);
                """)
            #expect(try search(db).count == 2)
        }
    }

    @Test func aDatabaseWithoutArticleTablesFindsNone() throws {
        let fixture = try Fixture()
        try fixture.database(legacy: true).write { db in
            let legacy = LampSearchedModule(id: "lexicon_example", name: "Example Lexicon")
            func found() throws -> [Hit] {
                try Search.dictionaryArticles(in: db, modules: [legacy], query: .init("word"), limit: 10)
            }
            #expect(try found().isEmpty)
            try db.execute(sql: """
                DROP TABLE dictionary_articles_fts;
                DROP TABLE dictionary_articles;
                """)
            #expect(try found().isEmpty)
            try db.execute(sql: table + """
                INSERT INTO dictionary_articles VALUES ('lexicon_example','one','Word',NULL,1,'[]','Word');
                ALTER TABLE dictionary_articles DROP COLUMN blocks_json;
                """)
            #expect(try found().isEmpty)
        }
    }

    @Test func aPhoneShapedDatabaseGivesEachModuleItsOwnHits() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: table + """
                INSERT INTO dictionary_articles VALUES
                ('m','a:b','Hope',NULL,1,'[]','Hope elsewhere'),
                ('M','A:b','Hope',NULL,1,'[]','Hope upper'),
                ('M','a:b','Hope',NULL,2,'[]','Hope lower'),
                ('é','a:b','Hope',NULL,1,'[]','Hope composed'),
                ('e\u{301}','a:b','Hope',NULL,1,'[]','Hope decomposed');
                """ + index)
            let modules = [
                LampSearchedModule(id: "M", name: "Em"), .init(id: "é", name: "One"), .init(id: "e\u{301}", name: "Two")
            ]
            let hits = try Search.dictionaryArticles(in: db, modules: modules, query: .init("hope"), limit: 4)
            #expect(hits.map(\.moduleName) == ["Em", "Em", "One", "Two"])
            #expect(hits.map(\.id) == ["M:A%3Ab", "M:a%3Ab", "%C3%A9:a%3Ab", "e%CC%81:a%3Ab"]
                .map { "dictionary-article:" + $0 })
            for (hit, word) in zip(hits, ["upper", "lower", "composed", "decomposed"]) {
                #expect(hit.snippet.contains(word))
            }
        }
    }

    @Test func aStrongsShapedKeyIsNotFoundInAHeadwordDictionary() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: table + """
                INSERT INTO dictionary_articles VALUES ('words','G26','Hope',NULL,1,'[]','Hope');
                """ + index)
            let headword = LampSearchedModule(id: words.id, name: words.name, isHeadwordDictionary: true)
            #expect(try search(db).map(\.entryKey) == ["G26"])
            #expect(try Search.dictionaryArticles(in: db, modules: [headword], query: .init("hope"), limit: 5).isEmpty)
        }
    }

    @Test func aKeyHeldTwiceIsPassedOver() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: table + """
                INSERT INTO dictionary_articles VALUES
                ('words','key','Hope',NULL,1,'[]','Hope'),
                ('words','key','Another',NULL,2,'[]','Other words'),
                ('words','Key','Hope',NULL,3,'[]','Hope');
                """ + index)
            #expect(try search(db).map(\.entryKey) == ["Key"])
            try db.execute(sql: "DROP TABLE dictionary_articles_fts")
            #expect(try search(db).map(\.entryKey) == ["Key"])
        }
    }

    @Test func rowsTheReadRefusesAreNotFound() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: table + """
                INSERT INTO dictionary_articles VALUES
                ('words','','Hope',NULL,1,'[]','Hope'),
                ('words','key'||char(0),'Hope',NULL,2,'[]','Hope'),
                ('words',42,'Hope',NULL,3,'[]','Hope'),
                ('words','title',X'FF',NULL,4,'[]','Hope'),
                ('words','large',printf('%16385s','Hope'),NULL,5,'[]','Hope'),
                ('words','division','Hope',1,6,'[]','Hope'),
                ('words','order','Hope',NULL,'7','[]','Hope'),
                ('words','body','Hope',NULL,8,NULL,'Hope');
                """ + index)
            #expect(try search(db).map(\.entryKey) == ["body"])
            try db.execute(sql: "DROP TABLE dictionary_articles_fts")
            #expect(try search(db).map(\.entryKey) == ["body"])
        }
    }

    @Test func absentOrUnreadableTextLeavesTheStandIn() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: table + """
                INSERT INTO dictionary_articles VALUES ('words','key','Title',NULL,1,'[]','Hope at noon');
                """)
            let query = LampSearchQuery("hope")
            let hits = try Search.dictionaryArticles(in: db, modules: [words], query: query, limit: 1, snippets: false)
            #expect(hits.count == 1)
            for change in [
                "UPDATE dictionary_articles SET search_text = CAST('Hope here' AS BLOB)",
                "UPDATE dictionary_articles SET search_text = printf('%-4194305s','Hope here')",
                "DELETE FROM dictionary_articles",
            ] {
                try db.execute(sql: change)
                #expect(try Search.dictionaryArticleSnippets(for: hits, in: db, query: query) == hits)
                #expect(try search(db).isEmpty)
            }
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }

        func install(in db: Database, name: String) {
            db.add(function: DatabaseFunction(name, argumentCount: 1) { values in
                self.lock.withLock { self.value += 1 }
                return values[0]
            })
        }
    }

    @Test func theSearchReadsNoBodyAndNoTextUntilASnippetIsCut() throws {
        try DatabaseQueue().write { db in
            let bodies = Counter(), texts = Counter()
            bodies.install(in: db, name: "body")
            texts.install(in: db, name: "shown")
            try db.execute(sql: """
                CREATE TABLE stored(module_id, key, title, division, order_index, blocks_json, search_text);
                CREATE INDEX address ON stored(module_id, key);
                WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 1000)
                INSERT INTO stored SELECT 'words', CAST(i AS TEXT), 'Title', 'A', i, '[]', 'Hope here' FROM n;
                CREATE VIEW dictionary_articles AS
                SELECT rowid AS rowid, module_id, key, title, division, order_index,
                       body(blocks_json) AS blocks_json, shown(search_text) AS search_text FROM stored;
                CREATE VIRTUAL TABLE dictionary_articles_fts USING fts5(title, search_text);
                INSERT INTO dictionary_articles_fts(rowid,title,search_text) SELECT rowid,title,search_text FROM stored;
                """)
            let query = LampSearchQuery("hope here")
            func hits() throws -> [Hit] {
                try Search.dictionaryArticles(in: db, modules: [words], query: query, limit: 20, snippets: false)
            }
            let found = try hits()
            #expect(found.count == 20)
            #expect(texts.count == 0)
            #expect(bodies.count == 0)
            let cut = try Search.dictionaryArticleSnippets(for: Array(found.prefix(3)), in: db, query: query)
            #expect(cut.count == 3)
            #expect((3...12).contains(texts.count))
            try db.execute(sql: "DROP TABLE dictionary_articles_fts")
            let before = texts.count
            #expect(try hits() == found)
            #expect((20...80).contains(texts.count - before))
            #expect(bodies.count == 0)
            _ = try Row.fetchOne(db, sql: "SELECT * FROM dictionary_articles LIMIT 1")
            #expect(bodies.count == 1)
        }
    }

    // MARK: Gathering and ranking

    private func entry(_ key: String, in module: String = "example-articles") -> Hit {
        Hit(id: "dictionary:\(module):\(key)", kind: .dictionary, moduleID: module,
            moduleName: example.name, title: key, snippet: "<mark>temple</mark>", entryKey: key)
    }

    private func gathered(
        _ request: LampModuleSearchRequest, in queue: DatabaseQueue, entries: [Hit],
        asked: @escaping () -> Void = {}
    ) throws -> LampModuleSearchGathering<Hit> {
        let database = LampModuleSearchDatabase(id: "db", modules: [example]) { body in try queue.read(body) }
        let sources = LampModuleSearchSources<Hit>(
            shape: .core, databases: { kind in
                guard kind == .dictionary else { return [] }
                asked()
                return [database]
            },
            results: { hits, _, _, _ in hits },
            translations: { [] }, verses: nil, dictionaries: { _ in entries }, plans: nil, highlights: nil
        )
        return try #require(try Search.gather(request, perKind: 10, from: sources))
    }

    @Test func withTheFlagOffResultsAreTodays() throws {
        let fixture = try Fixture()
        let queue = try fixture.database()
        let entries = [entry("temple"), entry("other")]
        for request in [LampModuleSearchRequest(query: "temple"), .init(query: "temple", includesDictionaryArticles: false)] {
            let found = try gathered(request, in: queue, entries: entries) {
                Issue.record("Asked for an article database with the flag off")
            }
            #expect(found.results == entries)
            #expect(try found.ranked(limit: 10) == entries)
            #expect(try found.rankedByKind(limit: 10).results == entries)
        }
    }

    @Test func withTheFlagArticlesAreFoundBesideEntries() throws {
        let fixture = try Fixture()
        let request = LampModuleSearchRequest(query: "temple", kinds: [.dictionary], includesDictionaryArticles: true)
        let other = entry("other")
        let found = try gathered(request, in: fixture.database(), entries: [entry("temple"), other])
        let hits = try found.ranked(limit: 10)
        #expect(hits.count == 4)
        #expect(hits.contains(other))
        let temple = hits.filter { $0.entryKey == "temple" }
        #expect(temple.count == 1)
        #expect(temple.first?.opensDictionaryArticle == true)
        #expect(temple.first?.snippet.contains("Jerusalem") == true)
        #expect(found.results.filter(\.opensDictionaryArticle).allSatisfy {
            $0.snippet == Search.rankingSnippet(for: request.parsedQuery)
        })
    }

    @Test func anEntryGivesWayOnlyToAnArticleHitThatWasFound() throws {
        let fixture = try Fixture()
        let request = LampModuleSearchRequest(query: "nazareth", includesDictionaryArticles: true)
        let entries = [entry("temple"), entry("synagogue"), entry("synagogue", in: "other")]
        let found = try gathered(request, in: fixture.database(), entries: entries)
        #expect(found.results.filter { !$0.opensDictionaryArticle } == [entries[0], entries[2]])

        let exact = entry("é", in: "é")
        let others = [entry("e\u{301}", in: "é"), entry("é", in: "e\u{301}"), entry("É", in: "é")]
        let article = exact.withPlace(.dictionaryEntry(moduleID: "é", key: "é", anchor: nil))
        let kept = Search.entriesBesideArticles([exact] + others, articles: [article, others[2]],
                                                module: \.moduleID, key: \.entryKey)
        #expect(kept.map { LampExactID($0.id) } == others.map { LampExactID($0.id) })
    }

    @Test func aStrongsKeyNeverSearchesArticles() throws {
        let fixture = try Fixture()
        let queue = try fixture.database()
        for query in ["", "temple"] {
            let request = LampModuleSearchRequest(query: query, strongsKey: " G26 ", includesDictionaryArticles: true)
            let found = try gathered(request, in: queue, entries: [entry("G26")]) {
                Issue.record("Asked for articles during a Strong's lookup")
            }
            #expect(found.results == [entry("G26")])
        }
    }

    @Test func anArticleTyingWithItsModulesEntriesTakesTurnsWithThem() throws {
        let fixture = try Fixture()
        let request = LampModuleSearchRequest(query: "nazareth", includesDictionaryArticles: true)
        let entries = ["one", "two", "three"].map { entry($0).withSnippet(Search.rankingSnippet(for: request.parsedQuery)) }
        let found = try gathered(request, in: fixture.database(), entries: entries)
        let order = ["one", "synagogue", "two", "three"]
        #expect(try found.ranked(limit: 4).compactMap(\.entryKey) == order)
        #expect(Search.ranked(found.results, by: request.parsedQuery, limit: 4).compactMap(\.entryKey) == order)
    }

    @Test func moreInIncludesDictionaryPastAPageOfArticles() throws {
        let fixture = try Fixture()
        let request = LampModuleSearchRequest(query: "temple", includesDictionaryArticles: true)
        let found = try gathered(request, in: fixture.database(), entries: [])
        let page = try found.rankedByKind(limit: 1)
        #expect(page.results.map(\.title) == ["Temple"])
        #expect(page.results.first?.snippet.contains("Jerusalem") == true)
        #expect(page.moreIn == [.dictionary])
        #expect(try found.rankedByKind(limit: 3).moreIn.isEmpty)
    }

    @Test func canonicallyEquivalentModuleIDsShareTurnsForEntries() {
        let entries = [
            entry("one", in: "é"), entry("two", in: "e\u{301}"),
            entry("three", in: "other"), entry("four", in: "other")
        ]
        let hits = Search.ranked(entries, by: .init("temple"), limit: 4)
        #expect(hits.map(\.entryKey) == ["one", "three", "two", "four"])
    }

    @Test func byteDistinctArticleStreamsTakeSeparateTurns() throws {
        try DatabaseQueue().write { db in
            try db.execute(sql: table + """
                INSERT INTO dictionary_articles VALUES
                ('é','one','Title',NULL,1,'[]','Hope'),
                ('é','two','Title',NULL,2,'[]','Hope'),
                ('e\u{301}','three','Title',NULL,3,'[]','Hope');
                """ + index)
            let modules = ["é", "e\u{301}"].map { LampSearchedModule(id: $0, name: "Words") }
            let query = LampSearchQuery("hope")
            let hits = try Search.dictionaryArticles(in: db, modules: modules, query: query, limit: 3)
            #expect(Search.ranked(hits, by: query, limit: 3).compactMap(\.entryKey) == ["one", "three", "two"])
        }
    }

    // MARK: Library

    private func installed(in fixture: Fixture) async throws -> LampLibrary {
        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"))
        _ = try await library.install(from: fixture.archive())
        _ = try await library.install(from: fixture.archive(legacy: true))
        return library
    }

    @Test func theLibraryForwardsTheFlag() async throws {
        let fixture = try Fixture()
        let library = try await installed(in: fixture)
        let before = try await library.searchModules(query: "temple", kinds: [.dictionary])
        #expect(before.map(\.entryKey) == ["temple"])
        #expect(before.first?.place == nil)
        let hits = try await library.searchModules(query: "temple", kinds: [.dictionary], includesDictionaryArticles: true)
        #expect(hits.count == 3)
        #expect(hits.allSatisfy { $0.opensDictionaryArticle })
        #expect(try await library.searchModulesByKind(query: "nazareth", kinds: [.dictionary]).isEmpty)
        let groups = try await library.searchModulesByKind(
            query: "temple", kinds: [.dictionary], includesDictionaryArticles: true, limit: 1
        )
        #expect(groups.first?.results == Array(hits.prefix(1)))
        #expect(groups.first?.hasMore == true)
        let legacy = try await library.searchModules(query: "word", kinds: [.dictionary], moduleIDs: ["lexicon_example"])
        #expect(!legacy.isEmpty)
        let optedIn = try await library.searchModules(
            query: "word", kinds: [.dictionary], moduleIDs: ["lexicon_example"], includesDictionaryArticles: true
        )
        #expect(legacy == optedIn)
    }

    @Test func searchDictionariesNeverFindsAnArticlesWords() async throws {
        let fixture = try Fixture()
        let library = try await installed(in: fixture)
        let before = try await library.searchDictionaries(query: "temple")
        #expect(before.map(\.key) == ["temple"])
        #expect(try await library.searchDictionaries(query: "nazareth").isEmpty)
        let hits = try await library.searchDictionaryArticles(query: "nazareth")
        #expect(hits.map(\.title) == ["Synagogue"])
        #expect(try await library.searchDictionaries(query: "temple") == before)
        #expect(try await library.searchDictionaries(query: "nazareth").isEmpty)
        #expect(try await library.searchDictionaryArticles(query: "word").isEmpty)
        #expect(try await library.searchDictionaryArticles(query: "temple", moduleIDs: ["lexicon_example"]).isEmpty)
    }

    @Test func everyLibraryHitResolves() async throws {
        let fixture = try Fixture()
        let library = try await installed(in: fixture)
        let hits = try await library.searchDictionaryArticles(query: "temple", moduleIDs: [example.id])
        #expect(hits.count == 3)
        for hit in hits {
            let link = try #require(hit.place)
            let opened = try await library.resolveDictionaryLink(link)
            #expect(opened?.article?.summary.title == hit.title)
            #expect(opened?.entry.key == hit.entryKey)
            #expect(hit.snippet.contains("<mark>"))
        }
    }

    private func bundle(in fixture: Fixture, articles: Bool) async throws -> URL {
        let url = fixture.root.appendingPathComponent("bundle.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE lexicons(id TEXT, name TEXT, language TEXT, key_type TEXT);
                INSERT INTO lexicons VALUES ('words','Bundled','en','headword');
                CREATE TABLE dictionary_entries(id, module_id, key, lemma, transliteration, pronunciation, senses_json);
                INSERT INTO dictionary_entries VALUES (1,'words','place','Place',NULL,NULL,NULL);
                """)
            if articles {
                try db.execute(sql: table + """
                    INSERT INTO dictionary_articles VALUES
                    ('words','G26','Number',NULL,1,'[]','Hope elsewhere'),
                    ('words','place','Place',NULL,2,'[]','Hope here');
                    """ + index)
            }
        }
        try queue.close()
        let archive = fixture.root.appendingPathComponent("bundle.db.zlib")
        try LampZlib.compress(Data(contentsOf: url)).write(to: archive)
        return archive
    }

    @Test func aRefusedIndexMatchDoesNotCountTowardTheLimit() async throws {
        let fixture = try Fixture()
        let archive = try await bundle(in: fixture, articles: true)
        let queue = try DatabaseQueue(path: fixture.root.appendingPathComponent("bundle.sqlite").path)
        let headword = LampSearchedModule(id: words.id, name: words.name, isHeadwordDictionary: true)
        let hits = try await queue.read { db in
            try Search.dictionaryArticles(in: db, modules: [headword], query: .init("hope"), limit: 1)
        }
        #expect(hits.map(\.entryKey) == ["place"])

        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: archive)
        let found = try await library.searchDictionaryArticles(query: "hope", limit: 1)
        #expect(found.map(\.entryKey) == ["place"])
    }

    @Test func aHitComesFromTheFileTheReadOpens() async throws {
        let fixture = try Fixture()
        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: fixture, articles: true))
        let book = Data(#"""
            {"meta":{"schemaVersion":"1.0","id":"words","type":"book","title":"Book","language":"en"},
             "sections":[{"id":"one","type":"chapter","title":"One",
                "content":[{"type":"paragraph","content":{"text":"Text"}}]}]}
            """#.utf8)
        let archive = fixture.root.appendingPathComponent("words.lamp")
        _ = try LampModuleCompiler().compile(data: book, sourceFilename: "book.json", destinationURL: archive)
        _ = try await library.install(from: archive)
        let hits = try await library.searchDictionaryArticles(query: "hope")
        #expect(hits.map(\.title) == ["Place"])
        let link = try #require(hits.first?.place)
        let opened = try await library.resolveDictionaryLink(link)
        #expect(opened?.article?.summary.title == "Place")
        #expect(opened?.entry.moduleName == "Bundled")
        let unified = try await library.searchModules(query: "hope", kinds: [.dictionary], includesDictionaryArticles: true)
        #expect(unified == hits)
    }

    @Test func aBundleWithoutArticlesGivesNone() async throws {
        let fixture = try Fixture()
        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"),
                                  bundledModulesArchiveURL: try await bundle(in: fixture, articles: false))
        #expect(try await library.searchDictionaryArticles(query: "place").isEmpty)
        let before = try await library.searchModules(query: "place", kinds: [.dictionary])
        #expect(before.map(\.title) == ["Place"])
        let after = try await library.searchModules(query: "place", kinds: [.dictionary], includesDictionaryArticles: true)
        #expect(before == after)
    }

    @Test func thePaneCapsHitsAndSkipsRefusedMetadata() async throws {
        let fixture = try Fixture()
        let queue = try fixture.database()
        try await queue.write { db in
            try db.execute(sql: """
                WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 520)
                INSERT INTO dictionary_articles(id, module_id, key, title, division, order_index, blocks_json, search_text)
                SELECT 'row'||i, 'example-articles','key'||i,'Title',NULL,i,'[]','Hope here' FROM n;
                INSERT INTO dictionary_articles_fts(dictionary_articles_fts) VALUES('rebuild');
                """)
        }
        try queue.close()
        let archive = fixture.root.appendingPathComponent("example-articles.lamp")
        let database = fixture.root.appendingPathComponent("example.sqlite")
        try LampZlib.compress(Data(contentsOf: database)).write(to: archive)
        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)
        #expect(try await library.searchDictionaryArticles(query: "hope", limit: Int.max).count == 500)
        #expect(try await library.searchDictionaryArticles(query: "hope", limit: 2).count == 2)
        let files = try FileManager.default.contentsOfDirectory(
            at: library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        )
        let writer = try DatabaseQueue(path: #require(files.first { $0.pathExtension == "sqlite" }).path)
        try await writer.write { db in
            try db.execute(sql: "UPDATE module_metadata SET key_type = printf('%17000s', 'headword')")
        }
        #expect(try await library.searchDictionaryArticles(query: "hope").isEmpty)
    }
}
