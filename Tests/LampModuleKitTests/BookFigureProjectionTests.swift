import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// A book's figure stored with its own words projected into its `content`
/// (decision 0068), which a reader from before figures draws for a block it
/// does not know and search reads, and which both apps now draw from its
/// parts: one figure, whichever reader opens it.
struct BookFigureProjectionTests {
    /// A section holding a figure with every part that has words, a figure
    /// with none, and blocks around them.
    static let book = #"""
    {
      "meta": {"schemaVersion": "1.0", "id": "figure_book", "type": "book", "title": "Figures", "language": "en"},
      "media": [{"id": "m1", "type": "image", "filename": "m1.png", "mimeType": "image/png", "alt": "Altword"},
                {"id": "m2", "type": "image", "filename": "m2.png", "mimeType": "image/png", "alt": "Onlyalt"}],
      "sections": [{
        "id": "maps", "type": "chapter", "title": "Maps",
        "content": [
          {"type": "paragraph", "content": {"text": "Before the figure."}},
          {"type": "figure", "id": "nations", "role": "chart",
           "title": "Titleword of Nations", "subtitle": "Subtitleword era",
           "caption": {"text": "Captionword over all", "annotations": [{"type": "smallcaps", "start": 0, "end": 11}]},
           "children": [
             {"type": "image", "mediaId": "m1"},
             {"type": "heading", "level": 3, "content": {"text": "Headingword"}},
             {"type": "paragraph", "content": {"text": "Paragraphword", "annotations": [{"type": "media", "start": 0, "end": 0, "data": {"mediaId": "m1", "mediaType": "image"}}]}},
             {"type": "list", "items": [{"content": {"text": "Listword"}}]},
             {"type": "table", "columnCount": 2, "rows": [
               {"cells": [
                 {"column": 1, "content": {"text": "41 years"}},
                 {"column": 0, "content": {"text": "Asa"}},
                 {"column": 0, "content": {"text": "Hiddencell"}}
               ]},
               {"cells": [{"column": 1, "content": {"text": "Sparseword"}}]}
             ], "legend": [{"label": "t", "title": "Tablelegendword"}]}
           ],
           "notes": [{"text": "Noteword"}],
           "legend": [{"label": "g", "title": "Legendword"}]},
          {"type": "figure", "id": "pictures", "role": "map", "children": [{"type": "image", "mediaId": "m2"}]},
          {"type": "paragraph", "content": {"text": "After the figure."}}
        ]
      }]
    }
    """#

    private static func compile(_ json: String) throws -> (stored: [[String: Any]], searchText: String, queue: DatabaseQueue, cleanup: () -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("figure-book-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appendingPathComponent("figure_book.lamp")
        _ = try LampModuleCompiler().compile(data: Data(json.utf8), sourceFilename: "figure_book.json", destinationURL: output)
        let database = try (Data(contentsOf: output) as NSData).decompressed(using: .zlib) as Data
        let databaseURL = folder.appendingPathComponent("figure_book.sqlite")
        try database.write(to: databaseURL)
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        let (contentJSON, searchText) = try queue.read { db in
            (try String.fetchOne(db, sql: "SELECT content_json FROM book_sections WHERE section_id = 'maps'") ?? "",
             try String.fetchOne(db, sql: "SELECT search_text FROM book_sections WHERE section_id = 'maps'") ?? "")
        }
        let stored = try #require(try JSONSerialization.jsonObject(with: Data(contentJSON.utf8)) as? [[String: Any]])
        return (stored, searchText, queue, { try? FileManager.default.removeItem(at: folder) })
    }

    private static func source() throws -> [[String: Any]] {
        let root = try #require(try JSONSerialization.jsonObject(with: Data(book.utf8)) as? [String: Any])
        return try #require(((root["sections"] as? [[String: Any]])?.first?["content"]) as? [[String: Any]])
    }

    private static func json(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
    }

    /// Each block kept as written, in its place; a figure gains only its
    /// `content`, the projection of its parts, and one with no words gains
    /// none.
    @Test func afigureIsStoredAsWrittenWithItsWordsAsItsContent() throws {
        let compiled = try Self.compile(Self.book)
        defer { compiled.cleanup() }
        let source = try Self.source()
        #expect(compiled.stored.count == source.count)
        for (stored, given) in zip(compiled.stored, source) {
            var withoutContent = stored
            if stored["type"] as? String == "figure" { withoutContent.removeValue(forKey: "content") }
            #expect(try Self.json(withoutContent) == Self.json(given))
        }
        let figure = try JSONDecoder().decode(LampBookContentBlock.self, from: JSONSerialization.data(withJSONObject: source[1]))
        let projected = LampBookDrawnText.projection(of: [figure], figures: .asParts, mediaPoints: true)
        let content = try #require(compiled.stored[1]["content"])
        #expect(try JSONDecoder().decode(LampBookAnnotatedText.self, from: JSONSerialization.data(withJSONObject: content)) == projected)
        // Its small capitals kept, where its caption's words now start; a
        // picture at a point kept, as a reader draws it. Found by Codex.
        #expect(projected.annotations.contains { $0.type == "smallcaps" })
        #expect(projected.annotations.contains { $0.type == "media" && $0.start == $0.end }, "\(projected.annotations)")
        // A figure of pictures alone has no words to show.
        #expect(compiled.stored[2]["content"] == nil)
    }

    /// A reader that knows no figures draws the stored figure as its
    /// content, and those are the words a reader that knows figures draws.
    @Test func thewordsDrawnTodayAreTheFiguresOwn() throws {
        let compiled = try Self.compile(Self.book)
        defer { compiled.cleanup() }
        let stored = try JSONDecoder().decode([LampBookContentBlock].self, from: JSONSerialization.data(withJSONObject: compiled.stored))
        let source = try JSONDecoder().decode([LampBookContentBlock].self, from: JSONSerialization.data(withJSONObject: try Self.source()))
        func words(_ lines: [[LampBookDrawnText.Field]]) -> [String] {
            lines.joined().flatMap { $0.text.text.split(whereSeparator: { $0.isWhitespace || $0 == "\u{2502}" || $0 == "\u{200E}" }).map(String.init) }
        }
        #expect(words(LampBookDrawnText.lines(of: stored[1], figures: .asContent)) == words(LampBookDrawnText.lines(of: source[1], figures: .asParts)))
    }

    /// Today's oldest installed readers, which decode with the block model
    /// from before figures, read every stored block and draw the figure as
    /// its words.
    @Test func thereadersFromBeforeFiguresDrawItsWords() throws {
        let compiled = try Self.compile(Self.book)
        defer { compiled.cleanup() }
        for (index, block) in compiled.stored.enumerated() {
            let decoded = try JSONDecoder().decode(FrozenLampBookContentBlock.self, from: JSONSerialization.data(withJSONObject: block))
            if index == 1 {
                #expect(decoded.type == "figure")
                #expect(decoded.content?.text.contains("Titleword") == true)
                #expect(decoded.content?.text.contains("Legendword") == true)
            }
        }
        #expect(try JSONDecoder().decode([FrozenLampBookContentBlock].self, from: JSONSerialization.data(withJSONObject: compiled.stored)).count == compiled.stored.count)
    }

    /// Search finds each part's words, a phrase across a row's cells in the
    /// order a reader draws them; not a hidden cell, nor a picture's alt.
    @Test func searchFindsAFiguresWords() throws {
        let compiled = try Self.compile(Self.book)
        defer { compiled.cleanup() }
        func found(_ query: String) throws -> Int {
            try compiled.queue.read { db in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM book_sections_fts WHERE book_sections_fts MATCH ?", arguments: [query]) ?? 0
            }
        }
        for word in ["titleword", "subtitleword", "captionword", "headingword", "paragraphword", "listword", "tablelegendword", "noteword", "legendword"] {
            #expect(try found(word) == 1, "\(word): \(compiled.searchText)")
        }
        #expect(try found(#""asa 41 years""#) == 1, "\(compiled.searchText)")
        // And the snippet a search result shows marks that phrase, cut from
        // the search text, where cells are joined by a space. Found by
        // Codex.
        #expect(compiled.searchText.contains("Asa 41 years"), "\(compiled.searchText)")
        // Every separator one space, so a search matching words by the
        // spaces between them finds a phrase across parts or a sparse row.
        // Found by Codex.
        #expect(!compiled.searchText.contains("\n") && !compiled.searchText.contains("  "), "\(compiled.searchText.debugDescription)")
        #expect(try found("hiddencell OR altword OR onlyalt") == 0, "\(compiled.searchText)")
    }

    /// A table's legend outside any figure is found by search: both apps'
    /// book readers draw it as the table's key, so a word only it holds is
    /// a word a reader shows.
    @Test func searchFindsAWordOnlyATablesLegendHolds() throws {
        let book = #"""
        {
          "meta": {"schemaVersion": "1.0", "id": "figure_book", "type": "book", "title": "Kings", "language": "en"},
          "sections": [{
            "id": "maps", "type": "chapter", "title": "Kings",
            "content": [
              {"type": "table", "columnCount": 1, "rows": [{"label": "g", "cells": [{"column": 0, "content": {"text": "Asa"}}]}],
               "legend": [{"label": "g", "title": "Keyword king"}]}
            ]
          }]
        }
        """#
        let compiled = try Self.compile(book)
        defer { compiled.cleanup() }
        let found = try compiled.queue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM book_sections_fts WHERE book_sections_fts MATCH ?", arguments: ["keyword"]) ?? 0
        }
        #expect(found == 1, "\(compiled.searchText)")
        #expect(compiled.searchText == "Kings Asa Keyword king", "\(compiled.searchText)")
    }

    /// A figure's own `content` is replaced by its parts' words, and the
    /// inspector says so; a malformed part is absent, as a reader reads it,
    /// never the loss of the figure. Storing what was stored changes
    /// nothing.
    @Test func whatStoringAFigureFindsIsTold() throws {
        let given: [Any] = [
            ["type": "figure", "children": [["type": "paragraph", "content": ["text": "Kept"]]], "content": ["text": "Its own words"]],
            ["type": "figure", "children": "not a list"],
            ["type": "figure", "children": [["type": "paragraph", "content": ["text": "Same"]]]],
        ]
        let first = LampBookStoredContent.blocks(given)
        #expect(first.findings == [.init(index: 0, message: LampBookStoredContent.replacedContent)])
        #expect(((first.stored[0] as? [String: Any])?["content"] as? [String: Any])?["text"] as? String == "Kept")
        // Children that are no list are none, as the readers read them: no
        // words, so no content, and the figure kept as written.
        #expect(try Self.json(first.stored[1]) == Self.json(given[1]))
        let again = LampBookStoredContent.blocks(first.stored)
        #expect(again.findings.isEmpty)
        #expect(try Self.json(again.stored) == Self.json(first.stored))
        // A figure whose only words are a marker keeps it: a reader draws
        // it, and opens its note. Found by Codex.
        let marker = LampBookStoredContent.blocks([["type": "figure", "children": [["type": "paragraph", "content": ["text": "", "footnote_refs": [["id": "1", "offset": 0]]]]]]])
        #expect(((marker.stored[0] as? [String: Any])?["content"] as? [String: Any])?["footnote_refs"] != nil, "\(marker.stored)")
        // A string of its own, which no reader reads as a text, is told of
        // though the figure has no words to replace it. Found by Codex.
        let string = LampBookStoredContent.blocks([["type": "figure", "children": [], "content": "Its own words"]])
        #expect(string.findings == [.init(index: 0, message: LampBookStoredContent.replacedContent)])
        // One that reads the same but in another normal form, whose
        // offsets cover other letters, is told of too. Found by Codex.
        let composed = LampBookStoredContent.blocks([["type": "figure", "children": [["type": "paragraph", "content": ["text": "\u{e9}ab"]]], "content": ["text": "e\u{301}ab"]]])
        #expect(composed.findings == [.init(index: 0, message: LampBookStoredContent.replacedContent)])
        // A content of its own whose words match but which holds a key no
        // text reads is told of: the key is lost. Found by Codex.
        let extra = LampBookStoredContent.blocks([["type": "figure", "title": "Map", "children": [], "content": ["text": "Map", "sourceText": "Original"]]])
        #expect(extra.findings == [.init(index: 0, message: LampBookStoredContent.replacedContent)])
        // A figure with a malformed target stored, then stored again, is
        // told of nothing: what is kept is what was. Found by Codex.
        let target = LampBookStoredContent.blocks([["type": "figure", "children": [["type": "paragraph", "content": ["text": "See", "annotations": [["type": "link", "start": 0, "end": 3, "data": ["target": 7]]]]]]]])
        #expect(LampBookStoredContent.blocks(target.stored).findings.isEmpty)
        // A cell ending in a NUL is still one space from the next in search
        // text. Found by Codex.
        let nul = try JSONDecoder().decode([LampBookContentBlock].self, from: JSONSerialization.data(withJSONObject: LampBookStoredContent.blocks([["type": "figure", "children": [["type": "table", "columnCount": 2, "rows": [["cells": [["column": 0, "content": ["text": "Asa\u{0}"]], ["column": 1, "content": ["text": "41 years"]]]]]]]]]).stored))
        #expect(LampBookDrawnText.text(of: nul) == "Asa 41 years", "\(LampBookDrawnText.text(of: nul).debugDescription)")
        // A malformed `content` of its own costs the figure nothing.
        let malformed = LampBookStoredContent.blocks([["type": "figure", "children": [["type": "paragraph", "content": ["text": "Words"]]], "content": 7]])
        #expect(((malformed.stored[0] as? [String: Any])?["content"] as? [String: Any])?["text"] as? String == "Words")
        #expect(malformed.findings == [.init(index: 0, message: LampBookStoredContent.replacedContent)])
        // The inspector tells the same, at the figure.
        let volume = #"{"meta": {"schemaVersion": "1.0", "id": "b", "type": "book", "title": "B", "language": "en"}, "sections": [{"id": "s", "type": "chapter", "title": "S", "content": [{"type": "figure", "children": [{"type": "paragraph", "content": {"text": "Kept"}}], "content": {"text": "Its own words"}}]}]}"#
        let issues = try ModuleJSONInspector().inspect(Data(volume.utf8)).issues
        #expect(issues.contains { $0.severity == .warning && $0.path == "/sections/0/content/0" && $0.message == LampBookStoredContent.replacedContent }, "\(issues)")
        #expect(!issues.contains { $0.severity == .error }, "\(issues)")
    }

    /// What a figure holds that no reader draws, and its stored words leave
    /// out, is warned of where it is written: a figure inside it, a table's
    /// caption, a picture's title, a key the model does not read. A figure
    /// whose every part is drawn is warned of nothing. Nothing is refused.
    @Test func whatAFigureLeavesOutIsWarnedOf() throws {
        func inspected(_ figure: String) throws -> [ModuleValidationIssue] {
            let volume = #"{"meta": {"schemaVersion": "1.0", "id": "b", "type": "book", "title": "B", "language": "en"}, "media": [{"id": "m1", "type": "image", "filename": "m1.png", "mimeType": "image/png"}], "sections": [{"id": "s", "type": "chapter", "title": "S", "content": [FIGURE]}]}"#
            return try ModuleJSONInspector().inspect(Data(volume.replacingOccurrences(of: "FIGURE", with: figure).utf8)).issues
        }
        let leaky = try inspected(#"""
        {"type": "figure", "title": "Kept", "shading": "grey", "children": [
          {"type": "figure", "children": [{"type": "paragraph", "content": {"text": "Inner"}}]},
          {"type": "table", "columnCount": 1, "caption": "Table caption", "rows": [{"cells": [{"column": 0, "content": {"text": "Cell"}}]}]},
          {"type": "image", "mediaId": "m1", "title": "Picture title"}
        ]}
        """#)
        let told = Set(leaky.filter { $0.message == ModuleJSONInspector.unreadInFigure || $0.message.hasPrefix("No reader draws") }.map(\.path))
        #expect(told == [
            // A figure inside one is no child the model keeps: told of at
            // the list that loses it, as an unread entry always is.
            "/sections/0/content/0/shading", "/sections/0/content/0/children",
            "/sections/0/content/0/children/1/caption", "/sections/0/content/0/children/2/title",
        ], "\(leaky)")
        #expect(!leaky.contains { $0.severity == .error }, "\(leaky)")
        // A kept child's unread key is told though a figure inside the same
        // figure is dropped; a title of no text is told once, as unread.
        // Found by Codex.
        let both = try inspected(#"""
        {"type": "figure", "title": 123, "children": [
          {"type": "figure", "children": []},
          {"type": "image", "mediaId": "m1", "alt": "Not here"}
        ]}
        """#)
        let bothTold = both.filter { $0.message == ModuleJSONInspector.unreadInFigure || $0.message.hasPrefix("No reader draws") }
        #expect(Set(bothTold.map(\.path)) == ["/sections/0/content/0/title", "/sections/0/content/0/children", "/sections/0/content/0/children/1/alt"], "\(both)")
        #expect(bothTold.filter { $0.path == "/sections/0/content/0/title" }.count == 1, "\(both)")
        let source = try Self.source()
        let clean = try inspected(String(decoding: JSONSerialization.data(withJSONObject: source[1]), as: UTF8.self))
        #expect(!clean.contains { $0.message == ModuleJSONInspector.unreadInFigure || $0.message.hasPrefix("No reader draws") }, "\(clean)")
    }

    /// A book with no figure is stored as it was: every block as written,
    /// and its search text the same.
    @Test func abookWithNoFigureIsStoredAsItWas() throws {
        let content: [Any] = [
            ["type": "paragraph", "content": ["text": "Plain"]],
            ["type": "table", "columnCount": 1, "caption": "A caption", "rows": [["cells": [["column": 0, "content": ["text": "Cell"]]]]]],
            ["type": "image", "mediaId": "m1", "caption": "Pictured"],
        ]
        let stored = LampBookStoredContent.blocks(content)
        #expect(stored.findings.isEmpty)
        #expect(try Self.json(stored.stored) == Self.json(content))
    }
}
