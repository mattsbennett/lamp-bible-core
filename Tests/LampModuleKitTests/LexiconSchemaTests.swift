import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// The lexicon schema's 3.0 branch: read whole by the strict
/// evaluator and held equal to the inspector's copy; a 3.0 lexicon read
/// whole or refused, and any later version refused; what the schema cannot
/// say told by the inspector; and a 2.x lexicon read as it was.
struct LexiconSchemaTests {
    private static let schemasURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Schemas")

    private static func json(_ name: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemasURL.appendingPathComponent(name))) as? [String: Any])
    }

    private static func inspect(_ root: [String: Any]) throws -> ModuleInspection {
        try ModuleJSONInspector().inspect(JSONSerialization.data(withJSONObject: root))
    }

    /// A 3.0 lexicon of one entry holding `senses`, its meta overridable.
    private static func lexicon(
        version: String = "3.0", keyType: String = "bdb", key: String = "BDB1",
        meta extra: [String: Any] = [:], senses: [Any]
    ) -> [String: Any] {
        var meta: [String: Any] = [
            "schemaVersion": version, "id": "lex", "type": "dictionary", "name": "Lex",
            "keyType": keyType, "language": "hebrew",
        ]
        meta.merge(extra) { $1 }
        return ["meta": meta, "entries": [["key": key, "lemma": "w", "senses": senses]]]
    }

    private static func errors(_ inspection: ModuleInspection) -> [String] {
        inspection.issues.filter { $0.severity == .error }.map(\.path)
    }

    @Test func theWholeSchemaIsRead() throws {
        let schema = try Self.json("lexicon_schema.json")
        try DraftSevenEvaluator(root: schema).audit(schema)
    }

    @Test func theInspectorsSchemaIsThePublishedOne() throws {
        let text = try String(contentsOf: Self.schemasURL.appendingPathComponent("lexicon_schema.json"), encoding: .utf8)
        #expect(text == LexiconSchemaText.json)
        #expect(ModuleJSONInspector.lexiconSchema != nil)
    }

    /// The published example is valid, inspects with nothing to say, and
    /// compiles with its outline whole.
    @Test func theExampleIsValidInspectsCleanAndCompilesWhole() throws {
        let schema = try Self.json("lexicon_schema.json")
        let example = try Self.json("lexicon_example.json")
        #expect(try DraftSevenEvaluator(root: schema).validates(example, against: schema))
        let data = try JSONSerialization.data(withJSONObject: example)
        let inspection = try ModuleJSONInspector().inspect(data)
        #expect(inspection.issues.isEmpty, "\(inspection.issues)")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lexicon-example-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try LampModuleCompiler().compile(
            data: data, sourceFilename: "lexicon_example.json", destinationURL: folder.appendingPathComponent("lexicon_example.lamp")
        )
        let database = folder.appendingPathComponent("lexicon_example.sqlite")
        try ((Data(contentsOf: result.outputURL) as NSData).decompressed(using: .zlib) as Data).write(to: database)
        let senses = try DatabaseQueue(path: database.path).read { db in
            try String.fetchOne(db, sql: "SELECT senses_json FROM dictionary_entries WHERE key = 'EX1'")
        }
        let sensesJSON = try #require(senses)
        let stored = try #require(try JSONSerialization.jsonObject(with: Data(sensesJSON.utf8)) as? [[String: Any]])
        let lettered = try #require((stored[1]["senses"] as? [[String: Any]])?.last)
        #expect(lettered["label"] as? String == "b.")
        #expect((lettered["senses"] as? [[String: Any]])?.first?["id"] as? String == "1.b.i")
    }

    /// A 2.1 lexicon is valid as it was, an integer sense id and all.
    @Test func aLexiconBefore3IsValidAsItWas() throws {
        let schema = try Self.json("lexicon_schema.json")
        let old: [String: Any] = [
            "meta": ["schemaVersion": "2.1", "id": "old", "type": "dictionary", "name": "Old", "extra": true],
            "entries": [["key": "G26", "senses": [["id": 1, "definition": "love", "note": "kept"]]]],
        ]
        #expect(try DraftSevenEvaluator(root: schema).validates(old, against: schema))
        #expect(try Self.inspect(old).canCompile)
    }

    @Test(arguments: ["3.2", "3", "4.0", "10.2"])
    func aLaterVersionIsRefused(_ version: String) throws {
        let inspection = try Self.inspect(Self.lexicon(version: version, senses: [["id": "1", "gloss": "g"]]))
        #expect(Self.errors(inspection) == ["/meta/schemaVersion"])
    }

    @Test(arguments: ["2.1", "2.0", "1.0", "2.9"])
    func anEarlierVersionIsReadAsBefore(_ version: String) throws {
        let inspection = try Self.inspect(Self.lexicon(version: version, senses: [["id": "1", "gloss": "g"]]))
        #expect(inspection.canCompile, "\(inspection.issues)")
    }

    /// Closed at every level: a field 3.0 does not name is refused, wherever
    /// it is written.
    @Test func a3_0LexiconIsClosedAtEveryLevel() throws {
        let annotated: [String: Any] = ["text": "see it", "annotations": [
            ["type": "emphasis", "start": 4, "end": 6, "text": "it", "implicit": true],
        ]]
        let cases: [([String: Any], String)] = [
            (Self.lexicon(meta: ["extra": 1], senses: [["id": "1", "gloss": "g"]]), "/meta"),
            (Self.lexicon(senses: [["id": "1", "gloss": "g", "note": "x"]]), "/entries/0/senses/0"),
            (Self.lexicon(senses: [["id": "1", "senses": [["id": "2", "gloss": "g", "def": "x"]]]]), "/entries/0/senses/0/senses/0"),
            (Self.lexicon(senses: [["id": "1", "definition": annotated]]), "/entries/0/senses/0/definition"),
        ]
        for (root, path) in cases {
            let errors = Self.errors(try Self.inspect(root))
            #expect(errors.contains { $0.hasPrefix(path) }, "\(path): \(errors)")
        }
    }

    @Test func a3_0LexiconsFieldsAreTheirOwnShape() throws {
        // An integer id, a missing key type, a key with a space, an
        // annotation without its text, and a sense with nothing in it.
        #expect(!Self.errors(try Self.inspect(Self.lexicon(senses: [["id": 1, "gloss": "g"]]))).isEmpty)
        var noKeyType = Self.lexicon(senses: [["id": "1", "gloss": "g"]])
        var meta = noKeyType["meta"] as! [String: Any]
        meta.removeValue(forKey: "keyType")
        noKeyType["meta"] = meta
        #expect(!Self.errors(try Self.inspect(noKeyType)).isEmpty)
        #expect(!Self.errors(try Self.inspect(Self.lexicon(key: "two words", senses: [["id": "1", "gloss": "g"]]))).isEmpty)
        let untexted: [String: Any] = ["text": "see it", "annotations": [["type": "emphasis", "start": 4, "end": 6]]]
        #expect(!Self.errors(try Self.inspect(Self.lexicon(senses: [["id": "1", "definition": untexted]]))).isEmpty)
        let labelOnly = try Self.inspect(Self.lexicon(senses: [["id": "1", "label": "1."]]))
        // Told where the sense is, with what a sense holds.
        #expect(Self.errors(labelOnly).first == "/entries/0/senses/0", "\(labelOnly.issues)")
        #expect(Self.errors(labelOnly).allSatisfy { $0.hasPrefix("/entries/0/senses/0") })
    }

    /// What the schema cannot say: an id given twice in the tree, a sense
    /// at level nine, text that is only space, and an annotation whose text
    /// is not the stretch its code-point offsets mark.
    @Test func whatTheSchemaCannotSayIsTold() throws {
        let twice = Self.lexicon(senses: [["id": "1", "senses": [["id": "1", "gloss": "g"]]]])
        #expect(Self.errors(try Self.inspect(twice)) == ["/entries/0/senses/0/senses/0/id"])

        var deep: [String: Any] = ["id": "9", "gloss": "deepest"]
        for level in (1...8).reversed() { deep = ["id": "\(level)", "gloss": "g", "senses": [deep]] }
        let ninth = "/entries/0/senses/0" + String(repeating: "/senses/0", count: 8)
        #expect(Self.errors(try Self.inspect(Self.lexicon(senses: [deep]))) == [ninth])
        let eighth = (deep["senses"] as! [[String: Any]])[0]
        #expect(Self.errors(try Self.inspect(Self.lexicon(senses: [eighth]))).isEmpty)

        #expect(Self.errors(try Self.inspect(Self.lexicon(senses: [["id": "1", "gloss": "  "]]))) == ["/entries/0/senses/0"])

        // A pointed word is eleven code points and fewer Characters: offsets
        // counted in Characters mark the wrong stretch.
        let text = "הַדְּבָרִים, see EX2"
        func annotated(_ start: Int, _ end: Int, _ given: String) -> [String: Any] {
            Self.lexicon(senses: [["id": "1", "definition": ["text": text, "annotations": [
                ["type": "lexicon-ref", "start": start, "end": end, "text": given],
            ]]]])
        }
        #expect(Self.errors(try Self.inspect(annotated(17, 20, "EX2"))).isEmpty)
        #expect(Self.errors(try Self.inspect(annotated(12, 15, "EX2"))) == ["/entries/0/senses/0/definition/annotations/0/text"])
        #expect(Self.errors(try Self.inspect(annotated(17, 40, "EX2"))) == ["/entries/0/senses/0/definition/annotations/0"])
        // Equal as Swift strings, not scalar for scalar.
        let composed = Self.lexicon(senses: [["id": "1", "definition": ["text": "caf\u{E9}", "annotations": [
            ["type": "emphasis", "start": 0, "end": 4, "text": "cafe\u{301}"],
        ]]]])
        #expect(Self.errors(try Self.inspect(composed)) == ["/entries/0/senses/0/definition/annotations/0/text"])
    }

    /// The two keys a reader would miss are errors in 3.0, warnings before.
    @Test func a3_0LexiconsKeyFaultsAreErrors() throws {
        let headword = Self.lexicon(keyType: "headword", key: "G26", senses: [["id": "1", "gloss": "g"]])
        #expect(Self.errors(try Self.inspect(headword)) == ["/entries/0/key"])
        var cased = Self.lexicon(senses: [["id": "1", "gloss": "g"]])
        cased["entries"] = [
            ["key": "Abba", "senses": [["id": "1", "gloss": "g"]]],
            ["key": "abba", "senses": [["id": "1", "gloss": "g"]]],
        ]
        #expect(Self.errors(try Self.inspect(cased)) == ["/entries/1/key"])

        let before = Self.lexicon(version: "2.1", keyType: "headword", key: "G26", senses: [["id": "1", "gloss": "g"]])
        let inspection = try Self.inspect(before)
        #expect(inspection.canCompile)
        #expect(inspection.issues.contains { $0.severity == .warning && $0.path == "/entries/0/key" })
    }

    /// A 2.x lexicon's outline is read and not checked, and its author told
    /// so once.
    @Test func aNestedSenseBefore3IsWarnedOfOnce() throws {
        let root: [String: Any] = [
            "meta": ["schemaVersion": "2.1", "id": "old", "type": "dictionary", "name": "Old"],
            "entries": [
                ["key": "A", "senses": [["id": 1, "definition": "d"], ["id": 2, "label": "2.", "senses": [["id": 3, "gloss": "g"]]]]],
                ["key": "B", "senses": [["id": 1, "label": "1.", "definition": "d"]]],
            ],
        ]
        let inspection = try Self.inspect(root)
        #expect(inspection.canCompile)
        let warnings = inspection.issues.filter { $0.message.contains("3.0") }
        #expect(warnings.map(\.path) == ["/entries/0/senses/1/senses"])
    }

    /// Found by Codex on the first round: offsets past an Int wrapped and
    /// trapped the slice; annotation data was open; a key ending in a
    /// newline passed a pattern's `$`; and a major version past an Int was
    /// read as 2.x.
    @Test(arguments: ["9223372036854775808", "18446744073709551615", "100000000000000000000"])
    func anOffsetPastAnIntIsToldNotTrapped(_ start: String) throws {
        let data = Data("""
        {"meta": {"schemaVersion": "3.0", "id": "lex", "type": "dictionary", "name": "Lex", "keyType": "bdb", "language": "hebrew"},
         "entries": [{"key": "BDB1", "senses": [{"id": "1", "definition": {"text": "see it", "annotations": [
           {"type": "emphasis", "start": \(start), "end": 2, "text": "se"}]}}]}]}
        """.utf8)
        let inspection = try ModuleJSONInspector().inspect(data)
        #expect(!inspection.canCompile)
    }

    @Test func a3_0AnnotationsDataIsClosed() throws {
        func with(_ data: [String: Any]) -> [String: Any] {
            Self.lexicon(senses: [["id": "1", "definition": ["text": "Gen 1:1", "annotations": [
                ["type": "scripture", "start": 0, "end": 7, "text": "Gen 1:1", "data": data],
            ]]]])
        }
        #expect(Self.errors(try Self.inspect(with(["sv": 1001001]))).isEmpty)
        #expect(!Self.errors(try Self.inspect(with(["svv": 1001001]))).isEmpty)
        #expect(!Self.errors(try Self.inspect(with(["refs": [["sv": 1001001, "x": 1]]]))).isEmpty)
    }

    @Test(arguments: ["BDB1\n", "BDB 1", "", "BDB\u{E9}"])
    func a3_0KeyIsPrintableASCIIAlone(_ key: String) throws {
        #expect(!Self.errors(try Self.inspect(Self.lexicon(key: key, senses: [["id": "1", "gloss": "g"]]))).isEmpty)
    }

    @Test func aMajorVersionPastAnIntIsRefused() throws {
        #expect(ModuleJSONInspector.isLexiconVersionPastThisBuild("99999999999999999999.0"))
        #expect(ModuleJSONInspector.isLexiconVersionPastThisBuild("03.1"))
        #expect(!ModuleJSONInspector.isLexiconVersionPastThisBuild("02.1"))
        #expect(!ModuleJSONInspector.isLexiconVersionPastThisBuild("3.0"))
    }

    /// Found by Codex on the second round: a version with a newline before
    /// it was read as 2.x; two ids that differ only in an accent's form
    /// were taken for one; and underline, which no lexicon reader draws,
    /// passed.
    @Test(arguments: ["\n3.1", "\n3.0", " 3.0", "3.0\n"])
    func aPaddedVersion3IsRefused(_ version: String) throws {
        let inspection = try Self.inspect(Self.lexicon(version: version, senses: [["id": "1", "gloss": "g"]]))
        #expect(Self.errors(inspection) == ["/meta/schemaVersion"])
    }

    @Test func senseIDsAreComparedByteForByte() throws {
        let root = Self.lexicon(senses: [["id": "caf\u{E9}", "gloss": "g"], ["id": "cafe\u{301}", "gloss": "g"]])
        #expect(Self.errors(try Self.inspect(root)).isEmpty)
    }

    @Test func underlineIsNotA3_0Style() throws {
        let root = Self.lexicon(senses: [["id": "1", "definition": ["text": "see", "annotations": [
            ["type": "emphasis", "start": 0, "end": 3, "text": "see", "data": ["style": "underline"]],
        ]]]])
        #expect(!Self.errors(try Self.inspect(root)).isEmpty)
    }

    /// Found by Codex on the third round. A passage a 3.0 `scripture`
    /// annotation names must be one; one naming none, and a link to an entry
    /// this lexicon lacks, are dead links, warned of as a commentary's are.
    @Test func a3_0LinksTargetsAreCheckedAndADeadLinkIsWarnedOf() throws {
        func with(_ type: String, _ data: [String: Any]?) -> ModuleInspection? {
            var annotation: [String: Any] = ["type": type, "start": 0, "end": 3, "text": "EX1"]
            annotation["data"] = data
            var root = Self.lexicon(key: "EX1", senses: [["id": "1", "definition": ["text": "EX1 again", "annotations": [annotation]]]])
            var entries = root["entries"] as! [[String: Any]]
            entries.append(["key": "EX2", "senses": [["id": "1", "gloss": "g"]]])
            root["entries"] = entries
            return try? Self.inspect(root)
        }
        func warnings(_ inspection: ModuleInspection?) -> [String] {
            inspection?.issues.filter { $0.severity == .warning }.map(\.path) ?? ["none"]
        }
        let at = "/entries/0/senses/0/definition/annotations/0"
        #expect(Self.errors(with("scripture", ["sv": 0])!) == ["\(at)/data/sv"])
        #expect(Self.errors(with("scripture", ["refs": [["sv": 1001001], ["sv": 1001003, "ev": 1001002]]])!) == ["\(at)/data/refs/1/ev"])
        #expect(warnings(with("scripture", nil)) == [at])
        #expect(warnings(with("scripture", ["refs": [Any]()])) == [at])
        #expect(warnings(with("scripture", ["sv": 1001001])).isEmpty)

        #expect(warnings(with("lexicon-ref", ["lexiconId": "EX3"])) == ["\(at)/data/lexiconId"])
        #expect(warnings(with("lexicon-ref", ["lexiconId": "ex2"])).isEmpty)
        #expect(warnings(with("strongs", ["strongs": "G26", "lexiconId": "EX3"])).isEmpty)
    }
}
