import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// `Schemas/` holds the JSON Schemas for module JSON. The inspector and the
/// compilers are a separate reading of the same contract, so these tests keep
/// the two from drifting apart: every kind core compiles has a schema, the
/// examples published beside the schemas compile, and what a schema requires
/// of a commentary, the inspector requires too.
struct SchemaFilesTests {
    static let schemasURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Schemas")

    static let examples = ["commentary_example.json", "commentary_simple_example.json", "commentary_rich_example.json"]

    /// A made-up translation (0090): poetry lines, a heading of each kind,
    /// cross-references, and a styled footnote with a passage and a link.
    static let translationExample = "translation_example.json"

    /// The schema file for each module kind, by the name the schemas use.
    static let schemaFiles: [LampModuleKind: String] = [
        .translation: "translation_schema.json",
        .dictionary: "lexicon_schema.json",
        .commentary: "commentary_schema.json",
        .book: "book_schema.json",
        .devotional: "devotional_schema.json",
        .notes: "notes_schema.json",
        .plan: "plan_schema.json",
        .highlights: "highlight_schema.json",
        .quiz: "quiz_schema.json",
    ]

    private static func object(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: schemasURL.appendingPathComponent(name))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any], "\(name)")
    }

    @Test func everyModuleKindHasASchema() throws {
        for kind in LampModuleKind.allCases {
            let name = try #require(Self.schemaFiles[kind], "no schema named for \(kind)")
            let schema = try Self.object(name)
            #expect(schema["$schema"] as? String == "http://json-schema.org/draft-07/schema#", "\(name)")
            #expect(!((schema["required"] as? [String]) ?? []).isEmpty, "\(name) requires nothing")
        }
    }

    @Test func everySchemaFileParses() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: Self.schemasURL.path)
            .filter { $0.hasSuffix("_schema.json") }
        #expect(names.count >= Self.schemaFiles.count)
        for name in names {
            let schema = try Self.object(name)
            #expect(schema["$schema"] as? String == "http://json-schema.org/draft-07/schema#", "\(name)")
        }
    }

    @Test(arguments: examples)
    func examplesInspectAndCompile(_ name: String) throws {
        let data = try Data(contentsOf: Self.schemasURL.appendingPathComponent(name))
        let inspection = try ModuleJSONInspector().inspect(data, sourceFilename: name)
        #expect(inspection.kind == .commentary)
        #expect(inspection.issues.filter { $0.severity == .error }.isEmpty, "\(inspection.issues)")

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SchemaFilesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try LampModuleCompiler().compile(
            data: data,
            sourceFilename: name,
            destinationURL: directory.appendingPathComponent("\(inspection.metadata.id ?? "example").lamp")
        )
        #expect(result.kind == .commentary)
        #expect((result.tableCounts["commentary_units"] ?? 0) > 0)
    }

    /// The translation example passes the inspector with no issue at all,
    /// and compiles to rows that keep what it shows, read as readers read
    /// them: every heading kind, lines a reader keeps, cross-references, and
    /// a footnote whose italic, passage and link a reader draws.
    @Test func theTranslationExampleInspectsCleanAndCompiles() throws {
        let name = Self.translationExample
        let data = try Data(contentsOf: Self.schemasURL.appendingPathComponent(name))
        let inspection = try ModuleJSONInspector().inspect(data, sourceFilename: name)
        #expect(inspection.kind == .translation)
        #expect(inspection.issues.isEmpty, "\(inspection.issues)")

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SchemaFilesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lampURL = directory.appendingPathComponent("\(inspection.metadata.id ?? "example").lamp")
        let result = try LampModuleCompiler().compile(data: data, sourceFilename: name, destinationURL: lampURL)
        #expect(result.kind == .translation)

        let databaseURL = directory.appendingPathComponent("example.sqlite")
        try LampZlib.decompress(Data(contentsOf: lampURL), to: databaseURL)
        var configuration = Configuration()
        configuration.readonly = true
        try DatabaseQueue(path: databaseURL.path, configuration: configuration).read { db in
            // A section is stored as none.
            let kinds = try String?.fetchAll(db, sql: "SELECT kind FROM headings")
            #expect(Set(kinds.compactMap { $0 }) == Set(LampHeadingKind.allCases.map(\.rawValue)).subtracting(["section"]))
            #expect(kinds.contains(nil))

            let verses = try Row.fetchAll(db, sql: "SELECT ref, text, poetry_json FROM verses ORDER BY ref")
            var withLines = 0
            for verse in verses {
                guard let poetry: String = verse["poetry_json"] else { continue }
                let reference: Int = verse["ref"]
                let text: String = verse["text"]
                let object = try JSONSerialization.jsonObject(with: Data(poetry.utf8)) as? [String: Any]
                let lines = try #require(LampVerseLines.lines(fromJSON: object?["lines"]), "\(reference)")
                #expect(LampVerseLines.usable(lines, in: text), "\(reference)")
                withLines += 1
            }
            #expect(withLines == 5)

            let crossReferences = try String.fetchOne(
                db, sql: "SELECT cross_references_json FROM verses WHERE ref = 19001001"
            )
            let entries = try JSONSerialization.jsonObject(with: Data(try #require(crossReferences).utf8)) as? [Any]
            #expect(entries?.count == 3)

            let footnotes = try #require(try String.fetchOne(
                db, sql: "SELECT footnotes_json FROM verses WHERE ref = 19001001"
            ))
            let note = try #require((try JSONSerialization.jsonObject(with: Data(footnotes.utf8)) as? [[String: Any]])?.first)
            let text = try #require(LampTranslationNoteText.annotatedText(from: note["content"]))
            let drawn = LampTranslationNoteText.narrowed(text).annotations
            #expect(drawn.map(\.type) == ["italic", "scripture", "link"])
            let link = try #require(drawn.last)
            #expect(LampBookTextResolver.usableTarget(
                for: link, containingKind: LampTranslationNoteText.containingKind
            ) != nil)
        }
    }

    /// The example keeps to the translation schema's fixed choices in
    /// `meta`, and gives each heading a kind the schema names.
    @Test func theTranslationExampleKeepsToTheTranslationSchemasChoices() throws {
        let schema = try Self.object("translation_schema.json")
        let meta = try #require((schema["properties"] as? [String: Any])?["meta"] as? [String: Any])
        let metaProperties = try #require(meta["properties"] as? [String: Any])
        let example = try Self.object(Self.translationExample)
        let exampleMeta = try #require(example["meta"] as? [String: Any])

        var checked = 0
        for (key, value) in exampleMeta {
            let property = try #require(metaProperties[key] as? [String: Any], "meta.\(key) is not in the schema")
            if let choices = property["enum"] as? [Any] {
                #expect(choices.contains { "\($0)" == "\(value)" }, "meta.\(key) \(value) is not one of \(choices)")
                checked += 1
            }
            if let fixed = property["const"] {
                #expect("\(fixed)" == "\(value)", "meta.\(key) \(value) is not \(fixed)")
                checked += 1
            }
        }
        #expect(checked > 0)
        for key in (meta["required"] as? [String]) ?? [] { #expect(exampleMeta[key] != nil, "no meta.\(key)") }

        let definitions = try #require(schema["definitions"] as? [String: Any])
        let heading = try #require(definitions["sectionHeading"] as? [String: Any])
        let kind = try #require((heading["properties"] as? [String: Any])?["kind"] as? [String: Any])
        let named = try #require(kind["examples"] as? [String])
        let given = ((example["books"] as? [[String: Any]]) ?? [])
            .flatMap { ($0["chapters"] as? [[String: Any]]) ?? [] }
            .flatMap { ($0["headings"] as? [[String: Any]]) ?? [] }
            .compactMap { $0["kind"] as? String }
        #expect(Set(given) == Set(named).subtracting(["section"]))
    }

    /// The schema's fixed choices hold of each example, at the top and in
    /// `meta`, so a value the schema stops allowing shows here even though
    /// nothing in this package runs a JSON Schema validator.
    @Test(arguments: examples)
    func examplesKeepToTheCommentarySchemasChoices(_ name: String) throws {
        let schema = try Self.object("commentary_schema.json")
        let properties = try #require(schema["properties"] as? [String: Any])
        let meta = try #require(properties["meta"] as? [String: Any])
        let metaProperties = try #require(meta["properties"] as? [String: Any])
        let example = try Self.object(name)
        let exampleMeta = try #require(example["meta"] as? [String: Any])

        var checked = 0
        for (values, declared) in [(example, properties), (exampleMeta, metaProperties)] {
            for (key, value) in values {
                let property = try #require(declared[key] as? [String: Any], "\(name): \(key) is not in the schema")
                guard let choices = property["enum"] as? [Any] else { continue }
                #expect(choices.contains { "\($0)" == "\(value)" }, "\(name): \(key) \(value) is not one of \(choices)")
                checked += 1
            }
        }
        #expect(checked > 0, "\(name) has no value the schema limits, so nothing was checked")
    }

    /// A commentary missing a field its schema requires, at the top or in
    /// `meta`, is one the inspector refuses.
    @Test(arguments: examples)
    func theInspectorRequiresWhatTheCommentarySchemaRequires(_ name: String) throws {
        let schema = try Self.object("commentary_schema.json")
        let topRequired = try #require(schema["required"] as? [String])
        let meta = try #require((schema["properties"] as? [String: Any])?["meta"] as? [String: Any])
        let metaRequired = try #require(meta["required"] as? [String])
        // `anyOf` alternatives: a volume needs a title or a name.
        let metaAlternatives = try #require(meta["anyOf"] as? [[String: Any]])
            .compactMap { $0["required"] as? [String] }
        let example = try Self.object(name)
        let exampleMeta = try #require(example["meta"] as? [String: Any])

        // An empty list would check nothing, and a field the example
        // doesn't have can't be taken away from it.
        #expect(!topRequired.isEmpty && !metaRequired.isEmpty && !metaAlternatives.isEmpty)
        for key in topRequired { #expect(example[key] != nil, "\(name) has no \(key)") }
        for key in metaRequired { #expect(exampleMeta[key] != nil, "\(name) has no meta.\(key)") }

        var withoutAlternatives = example
        var strippedMeta = exampleMeta
        for key in metaAlternatives.joined() { strippedMeta.removeValue(forKey: key) }
        withoutAlternatives["meta"] = strippedMeta
        #expect(
            !ModuleJSONInspector().inspect(root: withoutAlternatives, sourceFilename: name).canCompile,
            "\(name) with none of meta's alternatives (\(metaAlternatives)) still compiles"
        )

        for key in topRequired {
            var root = example
            root.removeValue(forKey: key)
            let inspection = ModuleJSONInspector().inspect(root: root, sourceFilename: name)
            #expect(!inspection.canCompile, "\(name) without \(key) still compiles")
        }
        for key in metaRequired {
            var root = example
            var exampleMeta = try #require(root["meta"] as? [String: Any])
            exampleMeta.removeValue(forKey: key)
            root["meta"] = exampleMeta
            let inspection = ModuleJSONInspector().inspect(root: root, sourceFilename: name)
            #expect(!inspection.canCompile, "\(name) without meta.\(key) still compiles")
        }
    }
}
