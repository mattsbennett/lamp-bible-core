import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// Lexicon 3.1's articles (`Documentation/LexiconArticlesPlan.md`, C3): a
/// headword's body as the book's blocks, read whole or
/// refused, stored in a row of its own beside its entry's, and a link to an
/// entry checked as a dead link is.
struct LexiconArticleTests {
    private static let schemasURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Schemas")

    private static func json(_ name: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemasURL.appendingPathComponent(name))) as? [String: Any])
    }

    private static func inspect(_ root: [String: Any]) throws -> ModuleInspection {
        try ModuleJSONInspector().inspect(JSONSerialization.data(withJSONObject: root))
    }

    private static func errors(_ root: [String: Any]) throws -> [String] {
        try inspect(root).issues.filter { $0.severity == .error }.map(\.path)
    }

    private static func warnings(_ root: [String: Any]) throws -> [String] {
        try inspect(root).issues.filter { $0.severity == .warning }.map(\.path)
    }

    /// A lexicon of `entries`, of article keys by default.
    private static func lexicon(_ entries: [[String: Any]], version: String = "3.1") -> [String: Any] {
        ["meta": ["schemaVersion": version, "id": "arts", "type": "dictionary", "name": "Articles",
                  "keyType": "headword", "language": "english"],
         "entries": entries]
    }

    private static func paragraph(_ text: String, _ annotations: [[String: Any]] = [], id: String? = nil) -> [String: Any] {
        var block: [String: Any] = ["type": "paragraph", "content": ["text": text, "annotations": annotations]]
        block["id"] = id
        return block
    }

    private static func article(_ key: String, _ blocks: [Any], lemma: String? = nil, division: String? = "A") -> [String: Any] {
        var entry: [String: Any] = ["key": key, "blocks": blocks]
        entry["lemma"] = lemma ?? key.capitalized
        entry["division"] = division
        return entry
    }

    /// The compiled module of `root`, opened.
    private static func compiled(_ root: [String: Any]) throws -> (DatabaseQueue, URL) {
        let id = try #require((root["meta"] as? [String: Any])?["id"] as? String)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lexicon-articles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = try LampModuleCompiler().compile(
            data: JSONSerialization.data(withJSONObject: root), sourceFilename: "\(id).json",
            destinationURL: folder.appendingPathComponent("\(id).lamp")
        )
        let database = folder.appendingPathComponent("arts.sqlite")
        try (LampZlib.decompress(Data(contentsOf: result.outputURL))).write(to: database)
        return (try DatabaseQueue(path: database.path), folder)
    }

    /// The book's block definitions, copied as a 2.3 commentary's are, under
    /// article names. One named difference: the lexicon's link target is its
    /// own, which also names an entry, held by the link matrix.
    @Test func theArticlesBlocksAreTheBooks() throws {
        let book = try #require(try Self.json("book_schema.json")["definitions"] as? [String: Any])
        let lexicon = try #require(try Self.json("lexicon_schema.json")["definitions"] as? [String: Any])
        let renamed: [String: String] = [
            "verseRef": "articleVerseRef", "verseRange": "articleVerseRange", "annotation": "articleAnnotation",
            "footnoteReference": "articleFootnoteReference", "annotatedText": "articleText", "textValue": "articleTextValue",
            "listItem": "articleListItem", "tableCell": "articleTableCell", "tableRow": "articleTableRow",
            "legendEntry": "articleLegendEntry", "figureChild": "articleFigureChild", "contentBlock": "articleBlock",
            "linkVerse": "linkVerse", "mediaReference": "articleMediaReference",
        ]
        for (name, copy) in renamed {
            let expected = SchemaBlockCopy.copied(book[name] as Any, renamed: renamed)
            let actual = try #require(lexicon[copy], "\(copy) is not in the lexicon schema")
            #expect(try SchemaBlockCopy.json(expected) == SchemaBlockCopy.json(SchemaBlockCopy.stripped(actual)), "\(copy) is not the book's \(name)")
        }
    }

    /// The published example is valid, inspects with nothing to say, and
    /// compiles each article into its own row.
    @Test func theExampleIsValidInspectsCleanAndCompiles() throws {
        let schema = try Self.json("lexicon_schema.json")
        let example = try Self.json("lexicon_article_example.json")
        #expect(try DraftSevenEvaluator(root: schema).validates(example, against: schema))
        let inspection = try Self.inspect(example)
        #expect(inspection.issues.isEmpty, "\(inspection.issues)")
        let (queue, folder) = try Self.compiled(example)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rows = try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT key, title, division, order_index FROM dictionary_articles ORDER BY order_index")
        }
        #expect(rows.map { $0["key"] as String } == ["sanctuary", "synagogue", "temple"])
        #expect(rows.map { $0["division"] as String? } == ["S", "S", "T"])
        #expect(rows.map { $0["order_index"] as Int } == [0, 1, 2])
    }

    @Test func eachArticleStoresOnlyItsOwnMediaOnceInSourceOrder() throws {
        let map = ["id": "map", "type": "image", "filename": "a.png", "mimeType": "image/png"]
        let song = ["id": "song", "type": "audio", "filename": "b.wav", "mimeType": "audio/wav"]
        let figure: [String: Any] = ["type": "figure", "children": [["type": "image", "mediaId": "map"]]]
        let audio = Self.paragraph("sing", [["type": "media", "start": 0, "end": 4,
                                             "data": ["mediaId": "song", "mediaType": "audio"]]])
        var root = Self.lexicon([Self.article("a", [figure, audio, figure]), Self.article("b", [figure]),
                                 Self.article("c", [Self.paragraph("plain")])])
        root["media"] = [song, map]
        let (queue, folder) = try Self.compiled(root)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rows = try queue.read { db in
            try String?.fetchAll(db, sql: "SELECT media_json FROM dictionary_articles ORDER BY order_index")
        }
        let expected = try [SchemaBlockCopy.json([song, map]), SchemaBlockCopy.json([map]), nil]
        #expect(rows == expected)
    }

    @Test func eachArticlesMediaListMustFitInOneMiB() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let map = ["id": "map", "type": "image", "filename": "map.png", "mimeType": "image/png"]
        var chart = ["id": "chart", "type": "image", "filename": "chart.png", "mimeType": "image/png", "alt": "é"]
        let overhead = try SchemaBlockCopy.json([map, chart]).utf8.count
        let picture = ["type": "image", "mediaId": "map"]
        var root = Self.lexicon([Self.article("a", [picture]),
                                 Self.article("b", [picture, ["type": "image", "mediaId": "chart"], picture])])
        for bytes in [1_048_575, 1_048_576, 1_048_577] {
            chart["alt"] = "é" + String(repeating: "x", count: bytes - overhead)
            root["media"] = [map, chart]
            do {
                _ = try LampModuleCompiler().compile(
                    root: root, sourceFilename: "arts.json", destinationURL: folder.appendingPathComponent("arts.lamp")
                )
                #expect(bytes <= 1_048_576)
            } catch ModuleCompilationError.invalidValue(let path, let expected) {
                #expect(bytes == 1_048_577)
                #expect(path == "/entries/1/blocks")
                #expect(expected.contains("1048576"))
            }
        }
    }

    @Test func aLexiconsMediaNamesArePlainDistinctAndMatchTheirUses() throws {
        let image = ["id": "map", "type": "image", "filename": "a.png", "mimeType": "image/png"]
        var root = Self.lexicon([Self.article("a", [["type": "image", "mediaId": "map"]])])
        func errors(_ change: [String: String], second: Bool = false) throws -> [String] {
            let changed = image.merging(change) { _, new in new }
            root["media"] = second ? [image, changed] : [changed]
            return try Self.errors(root)
        }
        #expect(try errors(["id": "MAP"]) == ["/entries/0/blocks/0"])
        #expect(try errors(["type": "audio"]) == ["/entries/0/blocks/0"])
        #expect(try errors(["filename": "maps/a.png"]) == ["/media/0/filename"])
        #expect(try errors(["id": "other", "filename": "A.png"], second: true) == ["/media/1/filename"])
        #expect(try errors(["filename": "b.png"], second: true) == ["/media/1/id"])
        #expect(try errors(["id": "m ap", "filename": "b.png"], second: true) == ["/media/1/id"])
        root["media"] = [image]
        var meta = try #require(root["meta"] as? [String: String])
        meta["id"] = "two words"
        root["meta"] = meta
        let report = try Self.inspect(root)
        #expect(report.issues.contains { $0.path == "/meta/id" && $0.severity == .warning && $0.message.contains("pictures") })
    }

    /// An article's words are its own row's and its search index's, never
    /// the entry's: a Strong's lookup or a search of senses scans none of
    /// them, and an older reader finds no entry by words it cannot show. Its
    /// entry keeps its headword, no senses, and nothing of the article.
    @Test func anArticleIsStoredInItsOwnRow() throws {
        let root = Self.lexicon([
            Self.article("aaron", [Self.paragraph("The brother of Moses.", id: "p1")], lemma: "Aaron", division: "A"),
            ["key": "abba", "lemma": "Abba", "senses": [["id": "1", "gloss": "father"]],
             "blocks": [Self.paragraph("An Aramaic word for father.")]],
            Self.article("abbot", [Self.paragraph("A head of monks.")], division: "A\u{0}B"),
        ])
        let (queue, folder) = try Self.compiled(root)
        defer { try? FileManager.default.removeItem(at: folder) }
        try queue.read { db in
            let entry = try #require(try Row.fetchOne(db, sql: "SELECT * FROM dictionary_entries WHERE key = 'aaron'"))
            #expect(entry["lemma"] as String == "Aaron")
            #expect(entry["senses_json"] as String? == nil)
            #expect((entry["search_text"] as String?) ?? "" == "")
            #expect(!((entry["metadata_json"] as String?) ?? "").contains("Moses"))
            let article = try #require(try Row.fetchOne(db, sql: "SELECT * FROM dictionary_articles WHERE key = 'aaron'"))
            #expect(article["id"] as String == "arts:aaron")
            #expect(article["module_id"] as String == "arts")
            #expect(article["title"] as String == "Aaron")
            #expect(article["division"] as String? == "A")
            #expect((article["search_text"] as String).contains("Aaron"))
            #expect((article["search_text"] as String).contains("brother of Moses"))
            let blocks = try #require(try JSONSerialization.jsonObject(with: Data((article["blocks_json"] as String).utf8)) as? [[String: Any]])
            #expect(blocks.first?["id"] as? String == "p1")
            let found = try String.fetchAll(db, sql: """
                SELECT a.key FROM dictionary_articles_fts f JOIN dictionary_articles a ON a.rowid = f.rowid
                WHERE dictionary_articles_fts MATCH 'Moses'
                """)
            #expect(found == ["aaron"])
            // A word entry keeps its senses beside its article; the article's
            // words are still only the article's. Its division is none.
            let word = try #require(try Row.fetchOne(db, sql: "SELECT * FROM dictionary_entries WHERE key = 'abba'"))
            #expect((word["senses_json"] as String?)?.contains("father") == true)
            #expect(!((word["search_text"] as String?) ?? "").contains("Aramaic"))
            #expect(try String?.fetchOne(db, sql: "SELECT division FROM dictionary_articles WHERE key = 'abba'") == .some(nil))
            // A NUL in a division is a space, so two that differ after one
            // stay two. Found by Codex.
            #expect(try String.fetchOne(db, sql: "SELECT division FROM dictionary_articles WHERE key = 'abbot'") == "A B")
            // What the rows leave empty is what the shape declares a client
            // must allow.
            let shape = try #require(LampModuleCompiledSchema.tables(for: .dictionary).first { $0.table == "dictionary_articles" })
            for row in try Row.fetchAll(db, sql: "SELECT * FROM dictionary_articles") {
                let empty = Set(shape.columns.filter { row[$0] == nil })
                #expect(empty.isSubset(of: Set(shape.mayBeNull)), "\(empty)")
            }
        }
    }

    /// The shape a schema can say: an article is 3.1's, holds blocks, has a
    /// headword, and only an article names a division; an entry holds senses,
    /// an article, or both.
    @Test func anArticlesShapeIsHeldByTheSchema() throws {
        let body = [Self.paragraph("Words.")]
        #expect(try Self.errors(Self.lexicon([Self.article("aaron", body)])).isEmpty)
        // In 3.0, closed, it is a field 3.0 does not name.
        #expect(try Self.errors(Self.lexicon([Self.article("aaron", body)], version: "3.0")).contains { $0.hasPrefix("/entries/0") })
        var headless = Self.article("aaron", body)
        headless.removeValue(forKey: "lemma")
        #expect(try !Self.errors(Self.lexicon([headless])).isEmpty)
        #expect(try !Self.errors(Self.lexicon([Self.article("aaron", body, lemma: "")])).isEmpty)
        #expect(try !Self.errors(Self.lexicon([Self.article("aaron", [])])).isEmpty)
        #expect(try !Self.errors(Self.lexicon([["key": "aaron", "lemma": "Aaron"]])).isEmpty)
        #expect(try !Self.errors(Self.lexicon([["key": "aaron", "lemma": "Aaron", "division": "A", "senses": [["id": "1", "gloss": "g"]]]])).isEmpty)
        #expect(try !Self.errors(Self.lexicon([Self.article("aaron", body, division: "")])).isEmpty)
        // A block of the book's, closed: a field it does not name is refused.
        #expect(try !Self.errors(Self.lexicon([Self.article("aaron", [["type": "paragraph", "content": ["text": "x"], "colour": "red"]])])).isEmpty)
    }

    /// What the schema cannot say, read as a commentary's front matter is:
    /// ids unique in the entry, no note cited, and no unnamed media.
    @Test func anArticleIsReadWholeAndCitesNoNoteOrUnnamedMedia() throws {
        // The same id in two blocks of an entry, but not in two entries.
        let twice = Self.lexicon([Self.article("aaron", [Self.paragraph("a", id: "x"), Self.paragraph("b", id: "x")])])
        #expect(try Self.errors(twice) == ["/entries/0/blocks/1/id"])
        let apart = Self.lexicon([Self.article("aaron", [Self.paragraph("a", id: "x")]), Self.article("abba", [Self.paragraph("b", id: "x")])])
        #expect(try Self.errors(apart).isEmpty)
        // A note cited by a span or a marker.
        let span = Self.lexicon([Self.article("aaron", [Self.paragraph("see", [["type": "footnote", "start": 0, "end": 3, "data": ["footnoteId": "n1"]]])])])
        #expect(try Self.errors(span) == ["/entries/0/blocks"])
        let marker = Self.lexicon([Self.article("aaron", [["type": "paragraph", "content": ["text": "see", "footnote_refs": [["id": "n1", "offset": 3]]]]])])
        #expect(try Self.errors(marker) == ["/entries/0/blocks"])
        // A picture, by a block or an annotation.
        let picture = Self.lexicon([Self.article("aaron", [["type": "image", "mediaId": "m1", "caption": "A map"]])])
        #expect(try Self.errors(picture).contains { $0.hasPrefix("/entries/0/blocks/0") })
        let inline = Self.lexicon([Self.article("aaron", [Self.paragraph("map", [["type": "media", "start": 0, "end": 3, "data": ["mediaId": "m1", "mediaType": "image"]]])])])
        #expect(try Self.errors(inline).contains { $0.hasPrefix("/entries/0/blocks/0") })
        // In a cell the table's layout does not place: a second cell at
        // column 0. Found by Codex.
        let hidden = Self.lexicon([Self.article("aaron", [["type": "table", "columnCount": 1, "rows": [["cells": [
            ["column": 0, "content": ["text": "a"]],
            ["column": 0, "content": ["text": "map", "annotations": [["type": "media", "start": 0, "end": 3, "data": ["mediaId": "m1", "mediaType": "image"]]]]],
        ]]]]])])
        let hiddenErrors = try Self.errors(hidden)
        #expect(hiddenErrors.contains("/entries/0/blocks/0/rows/0/cells/1/content/annotations/0"), "\(hiddenErrors)")
    }

    /// A link to an entry of this lexicon names one it holds, matched as a
    /// lookup matches a key, without case; its anchor a block id of that
    /// entry's article, by its bytes. Else warned of: it opens nothing, or
    /// the entry at its top. Another lexicon's entry is not this file's to
    /// check.
    @Test func aLinkToAnEntryIsChecked() throws {
        func linking(_ target: [String: Any]) throws -> [String] {
            try Self.warnings(Self.lexicon([
                Self.article("aaron", [Self.paragraph("see Abba", [["type": "link", "start": 4, "end": 8, "data": ["target": target]]])]),
                // Keyed with a capital, so a link in lower case lands only
                // where keys are matched without case.
                Self.article("Abba", [Self.paragraph("father", id: "caf\u{E9}")]),
            ]))
        }
        let at = "/entries/0/blocks/0/content/annotations/0/data/target"
        #expect(try linking(["entry": "abba"]).isEmpty)
        #expect(try linking(["kind": "dictionary", "entry": "ABBA"]).isEmpty)
        #expect(try linking(["entry": "abba", "anchor": "caf\u{E9}"]).isEmpty)
        #expect(try linking(["entry": "abbas"]) == [at])
        #expect(try linking(["entry": "abba", "anchor": "cafe\u{301}"]) == [at])
        #expect(try linking(["kind": "dictionary", "module": "other", "entry": "abbas"]).isEmpty)
        // Named as this lexicon, it is this lexicon's to check. Found by Codex.
        #expect(try linking(["kind": "dictionary", "module": "arts", "entry": "abbas"]) == [at])
        #expect(try linking(["kind": "dictionary", "module": "arts", "entry": "abba", "anchor": "x"]) == [at])
        // One naming another place beside it opens nothing, and is refused.
        #expect(try Self.errors(Self.lexicon([Self.article("aaron", [Self.paragraph("see Abba", [
            ["type": "link", "start": 4, "end": 8, "data": ["target": ["entry": "abba", "section": "s"]]],
        ])])])).contains { $0.hasPrefix("/entries/0/blocks/0") })
    }

    /// Before 3.1 an entry's `blocks` and `division` are kept as any field
    /// 2.x does not name is, in the entry's own row, and its author told
    /// once that articles are 3.1's.
    @Test func aLexiconBefore3_1KeepsAnArticleAsBefore() throws {
        let root = Self.lexicon([
            ["key": "aaron", "senses": [["id": 1, "definition": "A priest."]], "division": "A", "blocks": [Self.paragraph("Words.")]],
            ["key": "abba", "senses": [["id": 1, "definition": "Father."]], "blocks": [Self.paragraph("More.")]],
        ], version: "2.1")
        #expect(try Self.warnings(root) == ["/entries/0/blocks"])
        let (queue, folder) = try Self.compiled(root)
        defer { try? FileManager.default.removeItem(at: folder) }
        try queue.read { db in
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM dictionary_articles") == 0)
            let metadata = try #require(try String.fetchOne(db, sql: "SELECT metadata_json FROM dictionary_entries WHERE key = 'aaron'"))
            #expect(metadata.contains("Words.") && metadata.contains("division"))
        }
    }

    /// An article row claiming another module is refused when a compiled
    /// file is inspected, as an entry's is: copied, it would sit under that
    /// module. So is an owner the file's own column compares loosely: a
    /// number for a numeric id, a word in another case. Found by Codex.
    @Test func anArticleClaimingAnotherModuleIsRefused() throws {
        let (queue, folder) = try Self.compiled(Self.lexicon([Self.article("abba", [Self.paragraph("father")])]))
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("arts.sqlite")
        try LampPortableModuleInspector.validateOwnership(databaseURL: url, expectedID: "arts", kind: .dictionary, verifyIntegrity: false)
        try queue.write { db in try db.execute(sql: "UPDATE dictionary_articles SET module_id = 'other'") }
        #expect(throws: LampPortableModuleInspector.InspectionError.foreignRows("dictionary_articles")) {
            try LampPortableModuleInspector.validateOwnership(databaseURL: url, expectedID: "arts", kind: .dictionary, verifyIntegrity: false)
        }
        for (declared, stored, expected) in [("INTEGER", "1", "01"), ("TEXT COLLATE NOCASE", "ARTS", "arts")] {
            let loose = folder.appendingPathComponent("loose-\(expected).sqlite")
            let file = try DatabaseQueue(path: loose.path)
            try file.write { db in
                try db.execute(sql: "CREATE TABLE dictionary_articles (module_id \(declared)); INSERT INTO dictionary_articles VALUES (?)", arguments: [stored])
            }
            try file.close()
            #expect(throws: LampPortableModuleInspector.InspectionError.foreignRows("dictionary_articles"), "\(declared)") {
                try LampPortableModuleInspector.validateOwnership(databaseURL: loose, expectedID: expected, kind: .dictionary, verifyIntegrity: false)
            }
        }
    }

}
