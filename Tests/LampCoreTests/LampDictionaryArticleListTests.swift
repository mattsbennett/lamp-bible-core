import GRDB
import LampCore
import LampModuleKit
import Testing

/// Produce real cursors, including one after a page of rejected Strong's keys.
func dictionaryPages(
    _ keys: [String], division: String? = nil, limit: Int = 1
) throws -> [LampDictionaryReader.BrowsePage] {
    try DatabaseQueue().write { db in
        try db.execute(sql: """
            CREATE TABLE dictionary_articles(
                module_id TEXT, key TEXT, title TEXT, division TEXT, order_index INTEGER, blocks_json TEXT
            )
            """)
        for (index, key) in keys.enumerated() {
            try db.execute(
                sql: "INSERT INTO dictionary_articles VALUES ('words', ?, ?, ?, ?, '[]')",
                arguments: [key, key, division, index]
            )
        }
        let module = LampDictionaryReader.Module(id: "words", name: "Words", isHeadword: true)
        var pages: [LampDictionaryReader.BrowsePage] = []
        repeat {
            pages.append(try LampDictionaryReader.articles(in: db, module: module, after: pages.last?.next, limit: limit))
        } while pages.last?.next != nil
        return pages
    }
}

struct LampDictionaryArticleListTests {
    @Test(arguments: [nil, "A"] as [String?])
    func splitDivisionsJoin(division: String?) throws {
        let pages = try dictionaryPages(["Ark", "Ash"], division: division)
        var list = LampDictionaryArticleList()
        #expect(list.hasMore)
        list.append(pages[0])
        #expect(list.hasMore)
        #expect(list.next == pages[0].next)
        list.append(pages[1])
        #expect(!list.hasMore)
        #expect(list.next == nil)
        #expect(list.divisions.count == 1)
        #expect(list.divisions.first?.id == division.map(LampExactID.init))
        #expect(list.divisions.first?.articles.map(\.key) == ["Ark", "Ash"])
    }

    @Test(arguments: ["B", "e\u{301}"])
    func byteDistinctDivisionsStaySeparate(second: String) throws {
        var list = LampDictionaryArticleList()
        list.append(try dictionaryPages(["Ark"], division: "é")[0])
        list.append(try dictionaryPages(["Ash"], division: second)[0])
        #expect(list.divisions.map(\.id) == [LampExactID("é"), LampExactID(second)])
        #expect(list.divisions.map { $0.articles.map(\.key) } == [["Ark"], ["Ash"]])
    }

    @Test func nextPageFollowsRejectedRowsAndEndsOnNil() async throws {
        let pages = try dictionaryPages(["G26", "H1", "Ark"])
        let result = try await LampDictionaryArticleList.nextPage(after: nil) { cursor in
            if cursor == nil { return pages[0] }
            return cursor == pages[0].next ? pages[1] : pages[2]
        }
        #expect(result?.divisions.first?.articles.first?.title == "Ark")
        var list = LampDictionaryArticleList()
        list.append(try await LampDictionaryArticleList.nextPage(after: nil) { _ in nil })
        #expect(!list.hasMore)
    }
}
