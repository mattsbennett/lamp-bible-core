import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

struct LampDictionaryArticlePartsTests {
    @Test(arguments: [1_000, 1_700, 3_000, 30_000])
    func everyDrawnLineArrivesOnceInOrder(budget: Int) throws {
        let lines = (0..<70).map { "Reading \($0) " + String(repeating: "a\"b", count: 27) }
        let article = try example(items: lines)
        let expected = article.blocks.flatMap {
            LampBookDrawnText.lines(of: $0, figures: .asParts).map { $0.map(\.text.text).joined() }
        }
        #expect(expected.count == lines.count + 5)
        var received: [String] = []
        var cursor: String?
        repeat {
            let page = try LampDictionaryArticleParts.page(of: article, from: cursor, budget: budget)
            #expect(try size(page) <= budget)
            #expect((page.headings != nil) == (cursor == nil))
            try #require(!page.parts.isEmpty)
            for part in page.parts {
                if let heading = part.heading { received.append(heading) }
                received += part.text.split(separator: "\n").map(String.init)
            }
            cursor = page.next
            try #require(received.count <= expected.count)
        } while cursor != nil
        #expect(received == expected)
    }

    @Test func sparseRowsAndListItemsKeepTheirDrawnLines() throws {
        let base = try example(items: [])
        let table = LampBookContentBlock(type: "table", rows: [
            .init(cells: [
                .init(content: .init(text: "First\ncell"), column: 1),
                .init(content: .init(text: "Last"), column: 3),
                .init(content: .init(text: ""), column: 4),
            ]),
            .init(cells: [.init(content: .init(text: ""), column: 1)]),
        ])
        let list = LampBookContentBlock(type: "list", items: [.init(content: .init(text: "One\nitem"))])
        let article = LampDictionaryArticle(summary: base.summary, blocks: [table, list], blocksJSON: nil, media: [])
        let page = try LampDictionaryArticleParts.page(of: article, from: nil, budget: 1_000)
        let bar = LampBookDrawnText.cellSeparator
        #expect(page.parts.map(\.text) == ["\(bar)First cell\(bar)\(bar)Last\nOne item"])
    }

    @Test func pointedHebrewFitsThePrintedUTF16Budget() throws {
        let base = try example(items: [])
        let hebrew = String(repeating: "אַ", count: 550)
        let article = LampDictionaryArticle(
            summary: base.summary, blocks: [.init(type: "paragraph", content: .init(text: hebrew))],
            blocksJSON: nil, media: []
        )
        let page = try LampDictionaryArticleParts.page(of: article, from: nil, budget: 1_000)
        let part = try #require(page.parts.first)
        #expect(try size(page) <= 1_000)
        #expect(part.wasTruncated == true && !part.text.isEmpty && hebrew.hasPrefix(part.text))
    }

    @Test func cursorBelongsToOneArticleAndOneEdition() throws {
        let items = (0..<100).map { "List item \($0)" }
        let article = try example(items: items)
        let page = try LampDictionaryArticleParts.page(of: article, from: nil, budget: 1_000)
        let cursor = try #require(page.next)
        for other in [try example(items: items, key: "temple"), try example(items: items.reversed())] {
            #expect(throws: LampAgentError.invalidArticleCursor) {
                try LampDictionaryArticleParts.page(of: other, from: cursor, budget: 1_000)
            }
        }
        let stamp = try #require(cursor.split(separator: ".").first)
        for bad in ["", "bad", "\(stamp).-1.0", "\(stamp).2.\(Int.max)", "\(stamp).\(Int.max).0"] {
            #expect(throws: LampAgentError.invalidArticleCursor) {
                try LampDictionaryArticleParts.page(of: article, from: bad, budget: 1_000)
            }
        }
    }

    @Test func theLastLineCanCostLessThanACursor() throws {
        let base = try example(items: [])
        let first = String(repeating: "a", count: 900)
        let article = LampDictionaryArticle(
            summary: base.summary, blocks: [
                .init(type: "paragraph", content: .init(text: first)),
                .init(type: "paragraph", content: .init(text: "End")),
            ], blocksJSON: nil, media: []
        )
        let whole = try LampDictionaryArticleParts.page(of: article, from: nil, budget: 2_000)
        let exact = try LampDictionaryArticleParts.page(of: article, from: nil, budget: size(whole))
        #expect(exact.parts.first?.text == first + "\nEnd")
        #expect(exact.next == nil)
    }

    @Test func onlyTheLineThatCannotFitAloneIsCut() throws {
        let long = String(repeating: "é\"👋🏽", count: 600)
        let article = try example(items: ["Before", long, "After"])
        let first = try LampDictionaryArticleParts.page(of: article, from: nil, budget: 1_000)
        #expect(first.parts.last?.text == "Before")
        let middle = try LampDictionaryArticleParts.page(of: article, from: try #require(first.next), budget: 1_000)
        let part = try #require(middle.parts.first)
        #expect(middle.parts.count == 1 && part.wasTruncated == true)
        #expect(!part.text.isEmpty && long.hasPrefix(part.text))
        #expect(try size(middle) <= 1_000)
        let end = try LampDictionaryArticleParts.page(of: article, from: try #require(middle.next), budget: 1_000)
        #expect(end.parts.first?.text.hasPrefix("After\n") == true)
        #expect(end.parts.first?.wasTruncated == nil && end.next == nil)
    }

    @Test func headingsLeaveRoomForTextAndFiguresGiveTheirOwnWords() throws {
        let base = try example(items: [])
        let figure = LampBookContentBlock(
            type: "figure", content: .init(text: "Stored copy"), caption: .plain("Caption"),
            children: [.init(type: "paragraph", content: .init(text: "Words"))]
        )
        let headings = (1...205).map { LampBookContentBlock(type: "heading", content: .init(text: "Title \($0)"), level: 2) }
        let article = LampDictionaryArticle(summary: base.summary, blocks: [figure] + headings, blocksJSON: nil, media: [])
        let page = try LampDictionaryArticleParts.page(of: article, from: nil, budget: 30_000)
        #expect(page.headings?.count == 200)
        #expect(page.headings?.last?.level == 2 && page.headings?.last?.block == 200)
        let small = try LampDictionaryArticleParts.page(of: article, from: nil, budget: 1_000)
        #expect(try size(small) <= 1_000)
        #expect(small.parts.first?.text == "Caption\nWords")
        #expect(small.next != nil)
    }

    private func size(_ page: LampAgentDictionaryArticle) throws -> Int {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(page), as: UTF8.self).utf16.count
    }

    private func example(items: [String], key: String = "synagogue") throws -> LampDictionaryArticle {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas/lexicon_article_example.json")
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [String: Any])
        let entries = try #require(json["entries"] as? [[String: Any]])
        var blocks = try #require(entries[1]["blocks"] as? [[String: Any]])
        blocks[2]["items"] = items.map { ["content": ["text": $0]] }
        let body = String(decoding: try JSONSerialization.data(withJSONObject: blocks), as: UTF8.self)
        return try DatabaseQueue().write { db in
            try db.execute(sql: """
                CREATE TABLE dictionary_articles(module_id TEXT, key TEXT, title TEXT, division TEXT,
                    order_index INTEGER, blocks_json TEXT);
                INSERT INTO dictionary_articles VALUES ('example-articles', ?, 'Synagogue', 'S', 1, ?);
                """, arguments: [key, body])
            let module = LampDictionaryReader.Module(id: "example-articles", name: "Example", isHeadword: true)
            return try #require(try LampDictionaryReader.article(in: db, module: module, key: key))
        }
    }
}
