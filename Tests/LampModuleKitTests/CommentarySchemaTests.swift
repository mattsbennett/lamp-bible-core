import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// The commentary schema's 2.3 branch, held to what holds it (step 4,
/// commit 10): read whole by a strict draft-07 evaluator; the blocks it
/// copies from the book schema the book's, closed; the versions it names
/// the ones the inspector reads; and a 2.2 volume valid as it was.
struct CommentarySchemaTests {
    private static func schema(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas").appendingPathComponent(name)
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// Every keyword the schema reaches is one the evaluator reads, so the
    /// tests that use it read the whole schema.
    @Test func theWholeSchemaIsRead() throws {
        let schema = try Self.schema("commentary_schema.json")
        try DraftSevenEvaluator(root: schema).audit(schema)
    }

    /// The schema the inspector holds a 2.3 volume to is the published one,
    /// byte for byte, and one it can read.
    @Test func theInspectorsSchemaIsThePublishedOne() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas/commentary_schema.json")
        #expect(try String(contentsOf: url, encoding: .utf8) == CommentarySchemaText.json)
        #expect(ModuleJSONInspector.commentarySchema != nil)
    }

    /// A 2.2 volume is valid under the schema as it was: the 2.3 branch
    /// changes nothing below it.
    @Test(arguments: ["commentary_example.json", "commentary_simple_example.json"])
    func aVolumeBefore2_3IsValidAsItWas(_ name: String) throws {
        let schema = try Self.schema("commentary_schema.json")
        #expect(try DraftSevenEvaluator(root: schema).validates(Self.schema(name), against: schema))
    }

    /// The published 2.3 example is valid under the schema, inspects with
    /// nothing to say, and compiles to every column 2.3 adds.
    @Test func theRichExampleIsValidInspectsCleanAndCompiles() throws {
        let schema = try Self.schema("commentary_schema.json")
        let example = try Self.schema("commentary_rich_example.json")
        #expect(try DraftSevenEvaluator(root: schema).validates(example, against: schema))
        let data = try JSONSerialization.data(withJSONObject: example)
        let inspection = try ModuleJSONInspector().inspect(data)
        #expect(inspection.issues.isEmpty, "\(inspection.issues)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rich-example-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try LampModuleCompiler().compile(data: data, sourceFilename: "EXR_John.json", destinationURL: folder.appendingPathComponent("EXR_John.lamp"))
        #expect(result.tableCounts["commentary_front_matter"] == 2)
        let database = folder.appendingPathComponent("EXR_John.sqlite")
        try ((Data(contentsOf: result.outputURL) as NSData).decompressed(using: .zlib) as Data).write(to: database)
        let counts = try DatabaseQueue(path: database.path).read { db in
            [
                try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_units WHERE blocks_json IS NOT NULL") ?? 0,
                try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_units WHERE declared_id IS NOT NULL") ?? 0,
                try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_books WHERE media_json IS NOT NULL") ?? 0,
            ]
        }
        #expect(counts.allSatisfy { $0 > 0 }, "\(counts)")
    }

    /// A 2.2 volume with fields 2.3 names for its own is valid as it was:
    /// 2.3's rules for them are 2.3's. Found by Codex.
    @Test func aVolumeBefore2_3KeepsItsOwnFields() throws {
        let schema = try Self.schema("commentary_schema.json")
        var volume = try Self.schema("commentary_simple_example.json")
        volume["media"] = ["kind": "an extension"]
        volume["extraction"] = "by hand"
        volume["unreadByAnyone"] = 1
        #expect(try DraftSevenEvaluator(root: schema).validates(volume, against: schema))
    }

    /// A 2.3 id of any script's letters, which the installer takes, is
    /// one the schema admits; a blank of a width-less space is no blank to
    /// either. Found by Codex.
    @Test func whatTheBuilderTakesTheSchemaTakes() throws {
        let schema = try Self.schema("commentary_schema.json")
        var volume = try Self.schema("commentary_rich_example.json")
        var meta = try #require(volume["meta"] as? [String: Any])
        meta["id"] = "Caf\u{e9}_John"
        volume["meta"] = meta
        volume["frontMatter"] = ["sections": [["id": "intro", "title": "\u{200B}", "blocks": [[String: Any]]()]]]
        #expect(try DraftSevenEvaluator(root: schema).validates(volume, against: schema))
        #expect(!ModuleJSONInspector().inspect(root: volume, sourceFilename: "v").issues.contains { $0.severity == .error })
    }

    /// A link that says its kind is told what that kind needs, though every
    /// form it could be fails as deep. Found by Codex.
    @Test func aLinkIsToldWhatItsOwnKindNeeds() throws {
        let schema = try Self.schema("commentary_schema.json")
        let failures = try DraftSevenEvaluator(root: schema).failures(["kind": "book", "module": "M"], against: ["$ref": "#/definitions/linkTarget"])
        #expect(failures.contains { $0.path == "/section" }, "\(failures)")
        #expect(!failures.contains { $0.path == "/sv" }, "\(failures)")
        // And one of its kind that gives a field another kind reads is told
        // of that field, not asked to change its kind. Found by Codex.
        let extra = try DraftSevenEvaluator(root: schema).failures(["kind": "book", "module": "M", "section": "s", "sv": 43_003_016], against: ["$ref": "#/definitions/linkTarget"])
        #expect(!extra.isEmpty && !extra.contains { $0.path == "/kind" }, "\(extra)")
    }

    /// The schema's versions are the inspector's.
    @Test func theSchemasVersionsAreTheInspectors() throws {
        let schema = try Self.schema("commentary_schema.json")
        let meta = try #require((schema["properties"] as? [String: Any])?["meta"] as? [String: Any])
        let version = try #require((meta["properties"] as? [String: Any])?["schemaVersion"] as? [String: Any])
        let names = try #require(version["enum"] as? [String])
        #expect(Set(names) == ModuleJSONInspector.commentaryVersions)
    }

    /// The book's block definitions a 2.3 commentary copies, each the
    /// book's under its commentary name, its references renamed and each
    /// object closed to its properties, as a 2.3 block is read whole. Three
    /// named differences: a commentary's block texts also spell `bold` and
    /// `italic` as types, which the resolver draws; its media names are one
    /// plain name; its link target is its own, held by the link matrix.
    @Test func theCopiedBlocksAreTheBooks() throws {
        let book = try #require(try Self.schema("book_schema.json")["definitions"] as? [String: Any])
        let commentary = try #require(try Self.schema("commentary_schema.json")["definitions"] as? [String: Any])
        let renamed: [String: String] = [
            "verseRef": "blockVerseRef", "verseRange": "blockVerseRange", "annotation": "blockAnnotation",
            "footnoteReference": "blockFootnoteReference", "annotatedText": "blockText", "textValue": "blockTextValue",
            "listItem": "blockListItem", "tableCell": "blockTableCell", "tableRow": "blockTableRow",
            "legendEntry": "blockLegendEntry", "figureChild": "blockFigureChild", "contentBlock": "block",
            "linkVerse": "linkVerse", "linkTarget": "linkTarget", "mediaReference": "mediaReference",
        ]
        func copied(_ value: Any) -> Any {
            if var object = value as? [String: Any] {
                object.removeValue(forKey: "description")
                for (key, item) in object { object[key] = copied(item) }
                if let reference = object["$ref"] as? String, reference.hasPrefix("#/definitions/") {
                    let name = String(reference.dropFirst("#/definitions/".count))
                    object["$ref"] = "#/definitions/" + (renamed[name] ?? name)
                }
                if object["type"] as? String == "object", object["properties"] != nil, object["additionalProperties"] == nil {
                    object["additionalProperties"] = false
                }
                return object
            }
            if let list = value as? [Any] { return list.map(copied) }
            return value
        }
        func stripped(_ value: Any) -> Any {
            if var object = value as? [String: Any] {
                object.removeValue(forKey: "description")
                for (key, item) in object { object[key] = stripped(item) }
                return object
            }
            if let list = value as? [Any] { return list.map(stripped) }
            return value
        }
        func json(_ value: Any) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
        }
        for (name, copy) in renamed where !["linkTarget", "mediaReference"].contains(name) {
            var expected = try #require(copied(book[name] as Any) as? [String: Any], "\(name)")
            if name == "annotation" {
                var properties = try #require(expected["properties"] as? [String: Any])
                var type = try #require(properties["type"] as? [String: Any])
                type["enum"] = (type["enum"] as? [String] ?? []) + ["bold", "italic"]
                properties["type"] = type
                expected["properties"] = properties
            }
            // Less what a commentary adds, each tagged as its own.
            var actual = try #require(commentary[copy] as? [String: Any], "\(copy) is not in the commentary schema")
            if let rules = actual["allOf"] as? [[String: Any]] {
                actual["allOf"] = rules.filter { $0["$comment"] as? String != "commentary" }
            }
            #expect(try json(expected) == json(stripped(actual)), "\(copy) is not the book's \(name)")
        }
        // Media: the book's, closed, but for its id and filename.
        var media = try #require(copied(book["mediaReference"] as Any) as? [String: Any])
        var actualMedia = try #require(stripped(commentary["mediaReference"] as Any) as? [String: Any])
        var mediaProperties = try #require(media["properties"] as? [String: Any])
        var actualProperties = try #require(actualMedia["properties"] as? [String: Any])
        for key in ["id", "filename"] {
            mediaProperties.removeValue(forKey: key)
            actualProperties.removeValue(forKey: key)
        }
        media["properties"] = mediaProperties
        actualMedia["properties"] = actualProperties
        #expect(try json(media) == json(actualMedia), "mediaReference is not the book's, but for its names")
    }
}
