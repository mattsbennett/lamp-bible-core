import GRDB
import LampModuleKit

extension LampModuleSearchResult {
    /// An article opens by its place. An entry found by its senses has only its key.
    public var opensDictionaryArticle: Bool {
        if case .dictionaryEntry = place { true } else { false }
    }
}

extension LampModuleSearch {
    /// Keep a match in an entry's senses unless its article was found too.
    public static func entriesBesideArticles<Entry>(
        _ entries: [Entry], articles: [LampModuleSearchResult],
        module: (Entry) -> String, key: (Entry) -> String?
    ) -> [Entry] {
        typealias ID = LampDictionaryArticleSummary.ID
        let found = Set(articles.compactMap { hit -> ID? in
            guard hit.opensDictionaryArticle, let key = hit.entryKey else { return nil }
            return ID(moduleID: LampExactID(hit.moduleID), key: LampExactID(key))
        })
        return entries.filter { entry in
            guard let key = key(entry) else { return true }
            return !found.contains(ID(moduleID: LampExactID(module(entry)), key: LampExactID(key)))
        }
    }

    private typealias Reader = LampDictionaryReader
    static let dictionaryArticleColumnWeights: [String: Double] = ["title": 5, "search_text": 1]
    private static let articleIndex = "dictionary_articles_fts"
    private static let articleAddress = "\(Reader.address) AND key COLLATE BINARY = ?"

    private static func hasSearchableArticles(in db: Database) throws -> Bool {
        let columns = try LampModuleText.columnNames(in: db, table: "dictionary_articles")
        return columns.isSuperset(of: [
            "module_id", "key", "title", "division", "order_index", "blocks_json", "search_text"
        ])
    }

    /// At most the requested number of articles, best first by the index
    /// or in print order where it cannot answer. As in browse, a damaged
    /// body can be found here and missing when opened. Search skips blocks.
    public static func dictionaryArticles(
        in db: Database, modules: [LampSearchedModule], query: LampSearchQuery,
        limit: Int, snippets: Bool = true
    ) throws -> [LampModuleSearchResult] {
        guard limit > 0, !query.isEmpty, !query.plainText.isEmpty else { return [] }
        let dictionaries = Dictionary(modules.filter { Reader.validID($0.id) }.map {
            (LampExactID($0.id), Reader.Module(id: $0.id, name: $0.name, isHeadword: $0.isHeadwordDictionary))
        }, uniquingKeysWith: { first, _ in first })
        guard !dictionaries.isEmpty, try hasSearchableArticles(in: db) else { return [] }

        // Only a rowid table (or a view exposing rowid) can join the
        // index. FTS5 adds a hidden rank column to its declared columns.
        let columns = try LampModuleText.orderedColumnNames(in: db, table: articleIndex)
        let indexed = try columns.contains("title") && columns.contains("search_text")
            && Int.fetchOne(db, sql: """
                SELECT 1 FROM pragma_table_list('dictionary_articles')
                WHERE wr = 0 AND (type = 'table' OR EXISTS (
                    SELECT 1 FROM pragma_table_info('dictionary_articles') WHERE name = 'rowid'
                )) AND EXISTS (
                    SELECT 1 FROM pragma_table_xinfo(?) WHERE name = 'rank' AND hidden = 1
                )
                LIMIT 1
                """, arguments: [articleIndex]) != nil
        let asked = indexed ? try indexQuery(query, index: articleIndex, in: db) : nil
        if case .nothing = asked { return [] }
        var arguments = StatementArguments(dictionaries.keys.map(\.string))
        let scope = """
            a.module_id COLLATE BINARY IN (\(dictionaries.keys.map { _ in "?" }.joined(separator: ", ")))
            AND \(Reader.text("a.module_id")) AND \(Reader.text("a.key")) AND octet_length(a.key) > 0
            AND \(Reader.text("a.title")) AND (a.division IS NULL OR \(Reader.text("a.division")))
            AND typeof(a.order_index) = 'integer'
            """
        let sql: String
        if let match = asked?.match {
            let weights = columns.map { LampModuleText.number(dictionaryArticleColumnWeights[$0] ?? 1) }
                .joined(separator: ", ")
            sql = """
                SELECT a.rowid AS article_rowid, a.module_id, a.key, a.title
                FROM \(articleIndex) JOIN dictionary_articles a ON a.rowid = \(articleIndex).rowid
                WHERE \(scope) AND \(articleIndex) MATCH ? AND typeof(a.rowid) = 'integer'
                ORDER BY bm25(\(articleIndex), \(weights)), a.rowid
                """
            arguments += [match]
        } else {
            // LIKE would miss accented words. Sort only the summaries so
            // even a sort without an index reads no text past the last hit.
            sql = """
                SELECT NULL AS article_rowid, a.module_id, a.key, a.title
                FROM dictionary_articles a WHERE \(scope)
                ORDER BY a.division COLLATE BINARY, a.order_index, a.key COLLATE BINARY, a.module_id COLLATE BINARY
                """
        }

        let standIn = rankingSnippet(for: query)
        let rows = try Row.fetchCursor(db, sql: sql, arguments: arguments)
        let duplicate = try db.cachedStatement(sql: """
            SELECT 1 FROM dictionary_articles WHERE \(articleAddress) LIMIT 1 OFFSET 1
            """)
        var found: [(rowid: Int64?, hit: LampModuleSearchResult)] = []
        while found.count < limit, let row = try rows.next() {
            try Task.checkCancellation()
            let moduleID: String = row["module_id"]
            let key: String = row["key"]
            guard let module = dictionaries[LampExactID(moduleID)], module.accepts(key) else { continue }
            let title: String = row["title"]
            var holdsPhrase = false
            if asked == nil {
                let text = try articleText(in: db, moduleID: moduleID, key: key) ?? ""
                guard query.matchesWordPrefixes(inAnyOf: [title, text]) else { continue }
                holdsPhrase = query.holdsPhrase(title) || query.holdsPhrase(text)
            }
            // A link cannot tell two rows with the same stored key apart.
            guard try Int.fetchOne(duplicate, arguments: [moduleID, key]) == nil else { continue }
            let target = LampLinkTarget(kind: "dictionary", module: moduleID, entry: key)
            guard let place = LampApplicationLink(
                target: target, containingKind: "dictionary", containingModuleID: moduleID
            ) else { continue }
            let escaped = LampCommentaryFrontMatterSection.escaped
            found.append((row["article_rowid"], LampModuleSearchResult(
                id: "dictionary-article:\(escaped(moduleID)):\(escaped(key))",
                kind: .dictionary, moduleID: moduleID, moduleName: module.name,
                title: title, snippet: standIn, holdsPhrase: holdsPhrase, entryKey: key, place: place
            )))
        }
        let together = try rowidsHoldingPhrase(found.compactMap(\.rowid), index: articleIndex, query: query, in: db)
        let hits = found.map { $0.rowid.map(together.contains) == true ? $0.hit.withPhrase() : $0.hit }
        return snippets ? try dictionaryArticleSnippets(for: hits, in: db, query: query) : hits
    }

    private static func articleText(in db: Database, moduleID: String, key: String) throws -> String? {
        let statement = try db.cachedStatement(sql: """
            SELECT search_text FROM dictionary_articles
            WHERE \(articleAddress) AND \(Reader.text("search_text", bytes: Reader.jsonBytes)) LIMIT 1
            """)
        return try String.fetchOne(statement, arguments: [moduleID, key])
    }

    /// Cut snippets only for the articles kept, leaving the stand-in where
    /// the article has gone since the search.
    public static func dictionaryArticleSnippets(
        for results: [LampModuleSearchResult], in db: Database, query: LampSearchQuery
    ) throws -> [LampModuleSearchResult] {
        guard !results.isEmpty, try hasSearchableArticles(in: db) else { return results }
        return try results.map { hit in
            try Task.checkCancellation()
            guard hit.opensDictionaryArticle, let key = hit.entryKey,
                  Reader.validID(hit.moduleID), Reader.validID(key),
                  let text = try articleText(in: db, moduleID: hit.moduleID, key: key) else { return hit }
            return hit.withSnippet(query.markedSnippet(text, findingPhrase: hit.holdsPhrase))
        }
    }
}
