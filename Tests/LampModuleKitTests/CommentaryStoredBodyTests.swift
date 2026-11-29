import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// A stored commentary unit's parts, read from its row as the compiler
/// wrote it (step 6, commit 2): a row with blocks draws them where their
/// projection is stored, and leaves that projection out; every other row
/// draws each column it has.
struct CommentaryStoredBodyTests {
    private struct StoredRow {
        let id: String
        let unitType: String
        let blocksJSON: String?
        let columns: [LampCommentaryStoredBody.Column: String]
        let footnotesJSON: String?
    }

    /// Every unit row a volume compiles to, read from the built file.
    private static func compiledRows(_ volume: [String: Any], name: String) throws -> [StoredRow] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-commentary-parts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Named by the module, as the compiler requires.
        let id = try #require((volume["meta"] as? [String: Any])?["id"] as? String)
        let archive = directory.appendingPathComponent("\(id).lamp")
        let data = try JSONSerialization.data(withJSONObject: volume)
        _ = try LampModuleCompiler().compile(data: data, sourceFilename: "\(name).json", destinationURL: archive)
        let database = directory.appendingPathComponent("\(name).sqlite")
        try ((Data(contentsOf: archive) as NSData).decompressed(using: .zlib) as Data).write(to: database)
        let queue = try DatabaseQueue(path: database.path)
        defer { try? queue.close() }
        return try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM commentary_units ORDER BY rowid").map { row in
                var columns: [LampCommentaryStoredBody.Column: String] = [:]
                for column in LampCommentaryStoredBody.Column.allCases {
                    if let json: String = row[column.rawValue] { columns[column] = json }
                }
                return StoredRow(
                    id: row["id"], unitType: row["unit_type"], blocksJSON: row["blocks_json"],
                    columns: columns, footnotesJSON: row["footnotes_json"]
                )
            }
        }
    }

    private static func volumes() throws -> [(String, [String: Any])] {
        let example = try CommentarySchemaDifferentialTests.load("commentary_rich_example.json")
        return [("rich", example), ("tracked", CommentarySchemaDifferentialTests.sourceTracked(example))]
    }

    /// Over every row of the rich example and its source-tracked twin: where
    /// a row has blocks, the one column its parts leave out holds those
    /// blocks' projection as an older reader takes it, byte for byte, and
    /// the blocks stand in that column's place; elsewhere every column the
    /// row has is a part, in order. A reader that drew the projection beside
    /// the blocks would read the note twice; one that left out another
    /// column would lose its words.
    @Test func arowsPartsAreItsBlocksInTheirProjectionsPlaceOrEveryColumn() throws {
        var kindsWithBlocks: Set<String> = []
        for (name, volume) in try Self.volumes() {
            let rows = try Self.compiledRows(volume, name: name)
            #expect(!rows.isEmpty)
            for row in rows {
                let parts = LampCommentaryStoredBody.parts(
                    unitType: row.unitType, blocksJSON: row.blocksJSON,
                    introductionJSON: row.columns[.introduction], translationJSON: row.columns[.translation],
                    commentaryJSON: row.columns[.commentary]
                )
                let texts = parts.compactMap { part -> LampCommentaryStoredBody.Column? in
                    if case .text(let column, let json) = part {
                        #expect(row.columns[column] == json, "\(name) \(row.id): \(column) drawn as other than stored")
                        return column
                    }
                    return nil
                }
                let drawnOrder = LampCommentaryStoredBody.Column.allCases
                guard let blocksJSON = row.blocksJSON else {
                    #expect(parts.count == texts.count, "\(name) \(row.id): blocks drawn for a row without")
                    #expect(texts == drawnOrder.filter { row.columns[$0] != nil }, "\(name) \(row.id): \(texts)")
                    continue
                }
                kindsWithBlocks.insert(row.unitType)
                let blocks = LampPortableBookJSON.decodeArray(blocksJSON, as: LampBookContentBlock.self).items
                #expect(!blocks.isEmpty, "\(name) \(row.id)")
                // The column holding the blocks' projection, found by its
                // bytes, not by the rule under test.
                let projection = LampCommentaryBlocks.legacyForm(of: LampBookDrawnText.projection(
                    of: blocks, figures: .asParts, keeping: LampCommentaryBlocks.keptByOlderReaders
                ))
                let expected = try #require(try JSONSupport.jsonString(projection), "\(name) \(row.id)")
                let holders = drawnOrder.filter { row.columns[$0] == expected }
                #expect(holders.count == 1, "\(name) \(row.id): the projection is in \(holders)")
                // Where an older reader shows that kind of unit: a section by
                // its introduction, any other by its commentary.
                #expect(holders == [row.unitType == "section" ? .introduction : .commentary], "\(name) \(row.id): \(holders)")
                // That column, and only it, is left out of what is drawn.
                let leftOut = drawnOrder.filter { row.columns[$0] != nil && !texts.contains($0) }
                #expect(leftOut == holders, "\(name) \(row.id): left out \(leftOut), the projection in \(holders)")
                // The blocks drawn once, where that column would be.
                let expectedParts: [LampCommentaryStoredBody.Part] = drawnOrder.compactMap { column in
                    if holders.first == column { return .blocks(blocks) }
                    return row.columns[column].map { .text(column, $0) }
                }
                #expect(parts == expectedParts, "\(name) \(row.id)")
            }
        }
        // A section's blocks, a verse's and a source-tracked entry's: each
        // way a unit's body is blocks is in the volumes held to.
        #expect(kindsWithBlocks == ["section", "verse", "pericope"], "\(kindsWithBlocks)")
    }

    /// A row's notes are the notes its column carries, each read: every
    /// note a 2.3 row carries decodes, so none is lost.
    @Test func arowsNotesAreTheNotesItCarries() throws {
        var carried = 0
        for (name, volume) in try Self.volumes() {
            for row in try Self.compiledRows(volume, name: name) {
                let stored = row.footnotesJSON
                    .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]] } ?? []
                let notes = LampCommentaryStoredBody.notes(footnotesJSON: row.footnotesJSON)
                #expect(notes.map(\.id) == stored.compactMap { $0["id"] as? String }, "\(name) \(row.id)")
                #expect(notes.map(\.content.text) == stored.compactMap { ($0["content"] as? [String: Any])?["text"] as? String })
                carried += notes.count
            }
        }
        #expect(carried > 0)
        // One note a reader cannot read is left out, not the rest.
        let notes = LampCommentaryStoredBody.notes(
            footnotesJSON: #"[{"id": 1, "content": "x"}, {"id": "2", "content": {"text": "Kept."}}]"#
        )
        #expect(notes.map(\.id) == ["2"])
    }

    /// A note's words set in a legacy font encoding read as their Unicode,
    /// as search reads them, and what follows them keeps to its words: the
    /// book model keeps neither `unicode` nor `sourceEncoding`, so read as
    /// the model alone an NIC note showed its Accordance spelling. Found by
    /// Codex.
    @Test func anotesEncodedWordsReadAsTheirUnicode() throws {
        // "to\" is three scalars, "τὸ" two: everything after moves back one.
        let notes = LampCommentaryStoredBody.notes(footnotesJSON: #"""
        [{"id": "24", "content": {"text": "Greek to\\ is the article; see here.", "annotations": [
          {"type": "greek", "start": 6, "end": 9, "text": "to\\", "data": {"unicode": "τὸ", "sourceEncoding": "accordance-greek"}},
          {"type": "bold", "start": 26, "end": 29},
          {"type": "italic", "start": 7, "end": 7}
        ], "footnote_refs": [{"id": "x", "offset": 29}]}}]
        """#)
        let text = try #require(notes.first?.content.annotatedText)
        #expect(text.text == "Greek τὸ is the article; see here.")
        #expect(text.text == LampEncodedSpans.decodedText(
            "Greek to\\ is the article; see here.",
            annotations: [["type": "greek", "start": 6, "end": 9, "text": "to\\", "data": ["unicode": "τὸ", "sourceEncoding": "accordance-greek"]]]
        ), "the note and search read the span two ways")
        let scalars = Array(text.text.unicodeScalars)
        func words(_ start: Int, _ end: Int) -> String {
            var view = String.UnicodeScalarView()
            view.append(contentsOf: scalars[start..<end])
            return String(view)
        }
        let greek = try #require(text.annotations.first { $0.type == "greek" })
        #expect(words(greek.start, greek.end) == "τὸ" && greek.text == "τὸ", "\(greek)")
        let bold = try #require(text.annotations.first { $0.type == "bold" })
        #expect(words(bold.start, bold.end) == "see", "\(bold)")
        #expect(text.footnoteReferences.map(\.offset) == [28])
        // A zero-width annotation inside the span stays zero width, at its
        // end: widened, one the resolver ignores covered the word. Found by
        // Codex.
        let point = try #require(text.annotations.first { $0.type == "italic" })
        #expect(point.start == 8 && point.end == 8, "\(point)")
        // A span whose offsets miss its own text is left as written.
        let missed = LampCommentaryStoredBody.notes(footnotesJSON: #"""
        [{"id": "1", "content": {"text": "qeo/v here", "annotations": [
          {"type": "greek", "start": 1, "end": 6, "text": "qeo/v", "data": {"unicode": "θεός", "sourceEncoding": "accordance-greek"}}
        ]}}]
        """#)
        #expect(missed.first?.content.text == "qeo/v here")
    }

    /// Every kind of block, decided: for each kind `draws` knows, blocks
    /// that draw and blocks that draw nothing, and for one no reader knows.
    /// The kinds are the schemas' block types, so one added there fails
    /// here until it is decided and held. Judged by their text, a divider
    /// drew nothing, and a picture in a figure before it (found by Codex).
    @Test func everyKindOfBlockIsDecided() throws {
        typealias Kind = LampCommentaryStoredBody.BlockKind
        let pageMarker = #"{"text": "", "annotations": [{"type": "page", "start": 0, "end": 0, "data": {"pageNum": "12"}}]}"#
        let mediaPoint = #"{"text": "", "annotations": [{"type": "media", "start": 0, "end": 0, "data": {"mediaId": "m"}}]}"#
        let cases: [Kind: (draws: [String], drawsNothing: [String])] = [
            .paragraph: (
                [#"{"type": "paragraph", "content": {"text": "Words."}}"#,
                 #"{"type": "paragraph", "content": \#(pageMarker)}"#,
                 #"{"type": "paragraph", "content": \#(mediaPoint)}"#,
                 #"{"type": "paragraph", "content": {"text": "", "footnote_refs": [{"id": "n", "offset": 0}]}}"#],
                [#"{"type": "paragraph"}"#, #"{"type": "paragraph", "content": {"text": " \n "}}"#,
                 #"{"type": "paragraph", "content": {"text": "", "annotations": [{"type": "bold", "start": 0, "end": 0}]}}"#]
            ),
            .heading: ([#"{"type": "heading", "level": 2, "content": {"text": "A heading"}}"#], [#"{"type": "heading", "level": 2, "content": {"text": ""}}"#]),
            .blockquote: ([#"{"type": "blockquote", "content": {"text": "Quoted."}}"#], [#"{"type": "blockquote"}"#]),
            .list: (
                [#"{"type": "list", "listType": "bullet", "items": [{"content": {"text": ""}}]}"#],
                [#"{"type": "list", "listType": "bullet", "items": []}"#]
            ),
            .table: (
                [#"{"type": "table", "rows": [{"cells": [{"column": 0, "content": {"text": ""}}]}]}"#,
                 #"{"type": "table", "rows": [], "legend": [{"label": "k", "title": "A key"}]}"#,
                 // A row with no cell still lays out a gap, drawn as a ruled cell.
                 #"{"type": "table", "rows": [{"cells": []}], "legend": [{"label": "k", "title": ""}]}"#],
                [#"{"type": "table", "rows": []}"#, #"{"type": "table", "rows": [], "legend": [{"label": "k", "title": ""}]}"#]
            ),
            .image: ([#"{"type": "image", "mediaId": "m"}"#], []),
            .audio: ([#"{"type": "audio", "mediaId": "m"}"#], []),
            .thematicBreak: ([#"{"type": "thematic-break"}"#], []),
            .figure: (
                [#"{"type": "figure", "children": [{"type": "image", "mediaId": "m"}]}"#,
                 #"{"type": "figure", "caption": {"text": "A caption."}}"#,
                 #"{"type": "figure", "notes": [\#(pageMarker)]}"#,
                 #"{"type": "figure", "legend": [{"label": "k", "title": "A key"}]}"#,
                 #"{"type": "figure", "content": {"text": "Its stored words."}}"#,
                 // Parts that draw nothing leave the figure its stored words,
                 // as `LampBookDrawnText.drawsContentInstead` says and both
                 // readers draw it: counted as drawing nothing, it folded
                 // away here while the index listed its words' notes.
                 #"{"type": "figure", "title": "", "children": [{"type": "paragraph", "content": {"text": ""}}], "content": {"text": "Its stored words."}}"#],
                [#"{"type": "figure"}"#,
                 #"{"type": "figure", "title": "", "children": [{"type": "paragraph", "content": {"text": ""}}]}"#]
            ),
        ]
        #expect(Set(cases.keys) == Set(Kind.allCases))
        #expect(Set(Kind.allCases.map(\.rawValue)) == LampCommentaryBlocks.blockTypes)
        func decoded(_ json: String) throws -> LampBookContentBlock {
            try JSONDecoder().decode(LampBookContentBlock.self, from: Data(json.utf8))
        }
        for (kind, held) in cases {
            for json in held.draws {
                let block = try decoded(json)
                #expect(block.type == kind.rawValue)
                #expect(LampCommentaryStoredBody.draws(block), "\(json) draws")
            }
            for json in held.drawsNothing {
                let block = try decoded(json)
                #expect(block.type == kind.rawValue)
                #expect(!LampCommentaryStoredBody.draws(block), "\(json) draws nothing")
            }
        }
        // A kind no reader knows is drawn as a paragraph is, by its content.
        #expect(LampCommentaryStoredBody.draws(try decoded(#"{"type": "widget", "content": {"text": "Drawn."}}"#)))
        #expect(!LampCommentaryStoredBody.draws(try decoded(#"{"type": "widget"}"#)))
    }

    /// A note's Strong's span may give its key as the span's `id`, as the
    /// 2.3 schema names it and the phone's renderer reads it: read, it is
    /// the span's key where its data gives none or an empty one, and where
    /// the data gives one, that one. Read by `data.strongs` only, the note's
    /// span named no word (found by Codex). Not kept as an `id`, so stored
    /// again it gains none.
    @Test func aNotesStrongsSpanGivenAnIdNamesThatKey() throws {
        let notes = LampCommentaryStoredBody.notes(footnotesJSON: #"""
        [{"id": "1", "content": {"text": "See logos and word.", "annotations": [
          {"type": "strongs", "start": 4, "end": 9, "id": "G3056"},
          {"type": "strongs", "start": 14, "end": 18, "id": "G1", "data": {"strongs": "G2"}},
          {"type": "strongs", "start": 14, "end": 18, "id": "G5", "data": {"strongs": ""}},
          {"type": "strongs", "start": 0, "end": 3, "id": ""},
          {"type": "bold", "start": 0, "end": 3, "id": "G4"}
        ]}}]
        """#)
        let text = try #require(notes.first?.content.annotatedText)
        #expect(text.annotations.map { $0.data?.strongs } == ["G3056", "G2", "G5", nil, nil])
        let encoded = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(text)) as? [String: Any])
        let written = try #require(encoded["annotations"] as? [[String: Any]])
        #expect(written.allSatisfy { $0["id"] == nil })
        #expect((written[0]["data"] as? [String: Any])?["strongs"] as? String == "G3056")
    }

    /// An offset past the text is left for the resolver to clip, however
    /// large: moved past a span that grew, one near `Int.max` overflowed and
    /// stopped the read, one bad note taking the row with it. Found by Codex.
    @Test func anoffsetPastTheTextIsLeftAsWritten() throws {
        // "q" is one scalar, "θεός" four: everything after moves on three.
        let notes = LampCommentaryStoredBody.notes(footnotesJSON: #"""
        [{"id": "1", "content": {"text": "q is God.", "annotations": [
          {"type": "greek", "start": 0, "end": 1, "text": "q", "data": {"unicode": "θεός", "sourceEncoding": "accordance-greek"}},
          {"type": "bold", "start": 2, "end": 9223372036854775807},
          {"type": "italic", "start": 9223372036854775806, "end": 9223372036854775807}
        ], "footnote_refs": [{"id": "x", "offset": 9223372036854775807}, {"id": "y", "offset": 9}]}}]
        """#)
        let text = try #require(notes.first?.content.annotatedText)
        #expect(text.text == "θεός is God.")
        #expect(text.annotations.map { [$0.start, $0.end] } == [[0, 4], [5, Int.max], [Int.max - 1, Int.max]])
        #expect(text.footnoteReferences.map(\.offset) == [Int.max, 12])
    }

    /// A row whose blocks cannot be read draws the copy stored for an older
    /// reader, not nothing: the import check reads a file's columns, not its
    /// blocks. One block that can be read among others is still the body.
    /// Found by Codex.
    @Test func arowWhoseBlocksCannotBeReadDrawsItsStoredText() {
        let copy = #"{"text": "Kept."}"#
        let good = #"{"type": "paragraph", "content": {"text": "Good."}}"#
        // Nothing read, or only what draws nothing: a block of a type no
        // reader knows and no content. Found by Codex.
        for blocksJSON in ["not json", #"{"type": "paragraph"}"#, #"[{"type": 5}, "x", 1]"#, "[]",
                           #"[{"type": "widget"}]"#, #"[{"type": "widget"}, {"type": "paragraph", "content": {"text": ""}}]"#] {
            #expect(LampCommentaryStoredBody.parts(
                unitType: "verse", blocksJSON: blocksJSON, introductionJSON: nil, translationJSON: #"{"text": "T"}"#, commentaryJSON: copy
            ) == [.text(.translation, #"{"text": "T"}"#), .text(.commentary, copy)], "\(blocksJSON)")
            #expect(LampCommentaryStoredBody.parts(
                unitType: "section", blocksJSON: blocksJSON, introductionJSON: copy, translationJSON: nil, commentaryJSON: nil
            ) == [.text(.introduction, copy)], "\(blocksJSON)")
        }
        let parts = LampCommentaryStoredBody.parts(
            unitType: "verse", blocksJSON: #"[{"type": 5}, \#(good), "x"]"#, introductionJSON: nil, translationJSON: nil, commentaryJSON: copy
        )
        guard case .blocks(let blocks) = parts.first, parts.count == 1 else {
            Issue.record("one block that reads is the body: \(parts)")
            return
        }
        #expect(blocks.map { $0.content?.text } == ["Good."])
        // A block of a type no reader knows is drawn by its content, and a
        // picture and a divider are drawn though they have no words.
        for drawn in [#"[{"type": "widget", "content": {"text": "Drawn."}}]"#, #"[{"type": "widget"}, {"type": "image", "mediaId": "m"}]"#,
                      #"[{"type": "widget"}, {"type": "thematic-break"}]"#] {
            let parts = LampCommentaryStoredBody.parts(
                unitType: "verse", blocksJSON: drawn, introductionJSON: nil, translationJSON: nil, commentaryJSON: copy
            )
            #expect(parts.count == 1 && { if case .blocks = parts.first { true } else { false } }(), "\(drawn): \(parts)")
        }
    }
}
