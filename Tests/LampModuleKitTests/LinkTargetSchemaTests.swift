import Foundation
import Testing
@testable import LampModuleKit

/// A schema's `linkTarget` held to the target's own rule,
/// `LampLinkTarget.destination(in:)` (step 4, commit 9): every target a
/// matrix of fields can make is one the schema admits exactly when the
/// reader would open it. The book schema admitted `sv` 2000001, chapter 0 of
/// Exodus, which `destination(in:)` refuses.
struct LinkTargetSchemaTests {
    /// A schema and the kind of module its links are in: a book's omitted
    /// kind is a book, a commentary's a commentary (step 4, commit 10). A
    /// translation's footnotes link into other modules only
    /// (`LampTranslationNoteText.containingKind`), so its schema requires
    /// `kind` and `module` (translation track, commit 7).
    struct Container: Sendable, CustomStringConvertible {
        let schema: String
        let kind: String
        var description: String { "\(schema) in a \(kind)" }
    }

    static let containers = [
        Container(schema: "book_schema.json", kind: "book"),
        Container(schema: "commentary_schema.json", kind: "commentary"),
        Container(schema: "translation_schema.json", kind: LampTranslationNoteText.containingKind),
        // A 3.1 lexicon's articles: an entry of this lexicon or another, and
        // another module's commentary or book place (lexicon 3.1, C3).
        Container(schema: "lexicon_schema.json", kind: "dictionary"),
    ]

    /// The one difference draft-07 cannot state: a schema compares no field
    /// with another, so a range ending before it starts is admitted, and
    /// refused by the reader (and warned of by the inspector, as a link that
    /// opens nothing). Only that: the same target opens with its ends
    /// swapped. Exempted on its order alone, an end refused for its own
    /// sake hid behind it. Found by Codex.
    private static func onlyTheReaderCanRefuse(_ target: [String: Any], in kind: String) throws -> Bool {
        guard let start = target["sv"] as? Int, let end = target["ev"] as? Int, end < start else { return false }
        var swapped = target
        swapped["sv"] = end
        swapped["ev"] = start
        let data = try JSONSerialization.data(withJSONObject: swapped)
        return (try? JSONDecoder().decode(LampLinkTarget.self, from: data))?.destination(in: kind) != nil
    }

    @Test(arguments: containers)
    func aSchemasLinkTargetIsTheReadersRule(_ container: Container) throws {
        let schema = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: Self.schemaURL(container.schema))) as? [String: Any]
        )
        let evaluator = DraftSevenEvaluator(root: schema)
        let linkTarget: [String: Any] = ["$ref": "#/definitions/linkTarget"]
        // Every keyword the schema reaches read, before any target is: met
        // only on the way, one in a branch never taken went unread. Found
        // by Codex.
        try evaluator.audit(linkTarget)

        let pools: [(String, [Any?])] = [
            ("kind", [nil, "commentary", "book", "dictionary", ""]),
            ("module", [nil, "M", ""]),
            ("sv", [nil, 43_003_016, 2_000_001, 67_001_001, 19_003_000, "43003016"]),
            // A chapter-0 end after a valid start, and an empty suffix, which
            // the reader reads as none. Found by Codex.
            ("ev", [nil, 43_003_017, 43_003_010, 2_000_001, 44_000_001]),
            ("suffix", [nil, "a", ""]),
            ("unit", [nil, "u", ""]),
            ("book", [nil, 43, 67, 0]),
            ("section", [nil, "s", ""]),
            ("anchor", [nil, "b", ""]),
            // A dictionary's entry, which only a lexicon's articles name
            // until a book or commentary may (`Documentation/LexiconArticlesPlan.md`,
            // C7): refused beside any other route, as the reader refuses it.
            ("entry", [nil, "e", ""]),
        ]
        var targets: [[String: Any]] = [[:]]
        for (key, values) in pools {
            targets = targets.flatMap { target in
                values.map { value in
                    var next = target
                    if let value { next[key] = value }
                    return next
                }
            }
        }
        var mismatches: [String] = []
        var routes: Set<String> = []
        for target in targets {
            let admitted = try evaluator.validates(target, against: linkTarget)
            let data = try JSONSerialization.data(withJSONObject: target, options: [.sortedKeys])
            let destination = (try? JSONDecoder().decode(LampLinkTarget.self, from: data))?.destination(in: container.kind)
            switch destination {
            case .commentaryPassage: routes.insert("passage")
            case .commentaryFrontMatter: routes.insert("front matter")
            case .bookSection: routes.insert("book section")
            case .dictionaryEntry: routes.insert("dictionary entry")
            case nil: break
            }
            if admitted != (destination != nil), try !(admitted && Self.onlyTheReaderCanRefuse(target, in: container.kind)) {
                mismatches.append("\(String(decoding: data, as: UTF8.self)): schema \(admitted), reader \(destination != nil)")
            }
        }
        // Each route opened somewhere, or the matrix says nothing of it.
        let expected: Set<String> = container.kind == "dictionary"
            ? ["passage", "front matter", "book section", "dictionary entry"]
            : ["passage", "front matter", "book section"]
        #expect(routes == expected, "\(routes)")
        #expect(mismatches.isEmpty, "\(mismatches.count) of \(targets.count):\n\(mismatches.prefix(20).joined(separator: "\n"))")
    }

    /// Every book's verse bounds, which the matrix samples only a few of: at
    /// each edge of chapter 0 and of the book, for a start and an end. Found
    /// by Codex.
    @Test(arguments: containers)
    func everyBooksVerseBoundsAreTheReaders(_ container: Container) throws {
        let schema = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: Self.schemaURL(container.schema))) as? [String: Any]
        )
        let evaluator = DraftSevenEvaluator(root: schema)
        let linkTarget: [String: Any] = ["$ref": "#/definitions/linkTarget"]
        var mismatches: [String] = []
        for book in 0...67 {
            let base = book * 1_000_000
            for verse in [base + 999, base + 1_000, base + 1_001, base + 999_999, base + 1_000_000] {
                for target: [String: Any] in [
                    ["kind": "commentary", "module": "M", "sv": verse],
                    // From the first verse a range can start at, so an end
                    // the reader opens is in a range it opens. Found by Codex.
                    ["kind": "commentary", "module": "M", "sv": 1_001_000, "ev": verse],
                ] {
                    let admitted = try evaluator.validates(target, against: linkTarget)
                    let data = try JSONSerialization.data(withJSONObject: target, options: [.sortedKeys])
                    let opened = (try? JSONDecoder().decode(LampLinkTarget.self, from: data))?.destination(in: container.kind) != nil
                    if admitted != opened, try !(admitted && Self.onlyTheReaderCanRefuse(target, in: container.kind)) {
                        mismatches.append("\(String(decoding: data, as: UTF8.self)): schema \(admitted), reader \(opened)")
                    }
                }
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches.prefix(20).joined(separator: "\n"))")
    }

    /// Every field of a target each route opens, given as each kind of JSON
    /// value in turn: the schema admits it exactly when the reader opens
    /// it. Found by Codex: a `suffix` of `true` was never offered.
    @Test(arguments: containers)
    func everyFieldOfTheWrongKindIsTheReadersToo(_ container: Container) throws {
        let schema = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: Self.schemaURL(container.schema))) as? [String: Any]
        )
        let evaluator = DraftSevenEvaluator(root: schema)
        let linkTarget: [String: Any] = ["$ref": "#/definitions/linkTarget"]
        let routes: [[String: Any]] = [
            ["kind": "commentary", "module": "M", "sv": 43_003_016, "ev": 43_003_017, "suffix": "a", "unit": "u", "anchor": "b"],
            ["kind": "commentary", "module": "M", "book": 43, "section": "s", "anchor": "b"],
            ["kind": "book", "module": "B", "section": "s", "anchor": "b"],
        ] + (container.kind == "dictionary" ? [["kind": "dictionary", "module": "D", "entry": "e", "anchor": "b"]] : [])
        let kinds: [Any] = ["x", 7, 7.5, true, NSNull(), [1], ["a": 1]]
        var mismatches: [String] = []
        for route in routes {
            for key in route.keys.sorted() {
                // And a fraction within the field's own bounds: 7.5 is in
                // none of them. Found by Codex.
                let near: [Any] = (route[key] as? Int).map { [Double($0) + 0.5] } ?? []
                for value in kinds + near {
                    var target = route
                    target[key] = value
                    let admitted = try evaluator.validates(target, against: linkTarget)
                    let data = try JSONSerialization.data(withJSONObject: target, options: [.sortedKeys])
                    let opened = (try? JSONDecoder().decode(LampLinkTarget.self, from: data))?.destination(in: container.kind) != nil
                    if admitted != opened { mismatches.append("\(String(decoding: data, as: UTF8.self)): schema \(admitted), reader \(opened)") }
                }
            }
            // An entry beside each other route, of every kind of value:
            // refused by both, as no place but an entry is named by one.
            for value in kinds + ["e"] where route["entry"] == nil {
                var target = route
                target["entry"] = value
                let admitted = try evaluator.validates(target, against: linkTarget)
                let data = try JSONSerialization.data(withJSONObject: target, options: [.sortedKeys])
                let opened = (try? JSONDecoder().decode(LampLinkTarget.self, from: data))?.destination(in: container.kind) != nil
                if admitted || opened { mismatches.append("\(String(decoding: data, as: UTF8.self)): schema \(admitted), reader \(opened)") }
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches.prefix(20).joined(separator: "\n"))")
    }

    /// The evaluator reads the keywords the schema uses, and refuses one it
    /// does not know, so it cannot pass a schema by not reading it.
    @Test func theEvaluatorReadsWhatItIsGiven() throws {
        let evaluator = DraftSevenEvaluator(root: [:])
        #expect(try evaluator.validates(5, against: ["type": "integer", "minimum": 1, "maximum": 9]))
        #expect(try !evaluator.validates(5.5, against: ["type": "integer"]))
        #expect(try !evaluator.validates(true, against: ["type": "integer"]))
        #expect(try !evaluator.validates(["a": 1], against: ["required": ["b"]]))
        #expect(try !evaluator.validates(["a": 1], against: ["dependencies": ["a": ["b"]]]))
        #expect(try !evaluator.validates(3, against: ["oneOf": [["minimum": 1], ["minimum": 2]]]))
        #expect(try evaluator.validates(3, against: ["anyOf": [["minimum": 9], ["maximum": 4]]]))
        #expect(try !evaluator.validates(["a": 1], against: ["not": ["required": ["a"]]]))
        #expect(try !evaluator.validates("", against: ["type": "string", "minLength": 1]))
        #expect(try !evaluator.validates("x", against: ["enum": ["y"]]))
        #expect(try !evaluator.validates("x", against: ["const": "y"]))
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.validates(1, against: ["multipleOf": 2]) }
        // The keywords a commentary's schema adds, read as draft-07 reads
        // them.
        #expect(try evaluator.validates("a b", against: ["pattern": "[^a-z]"]))
        #expect(try !evaluator.validates("ab", against: ["pattern": "[^a-z]"]))
        #expect(try evaluator.validates("ab", against: ["not": ["pattern": "[^a-z]"]]))
        #expect(try !evaluator.validates("abc", against: ["maxLength": 2]))
        #expect(try !evaluator.validates(["a": 1, "b": 2], against: ["properties": ["a": [:]], "additionalProperties": false]))
        #expect(try evaluator.validates(["a": 1], against: ["properties": ["a": [:]], "additionalProperties": false]))
        #expect(try !evaluator.validates(["footnotes": 1], against: ["propertyNames": ["not": ["enum": ["footnotes"]]]]))
        #expect(try !evaluator.validates([1, "x"], against: ["items": ["type": "integer"]]))
        #expect(try !evaluator.validates([1, 2], against: ["maxItems": 1]))
        #expect(try !evaluator.validates([], against: ["minItems": 1]))
        #expect(try evaluator.validates(NSNull(), against: ["type": ["string", "null"]]))
        #expect(try !evaluator.validates(3, against: ["type": ["string", "null"]]))
        #expect(try !evaluator.validates(["a": 1], against: ["if": ["required": ["a"]], "then": ["required": ["b"]]]))
        #expect(try evaluator.validates([:], against: ["if": ["required": ["a"]], "then": ["required": ["b"]], "else": ["maxItems": 0]]))
        #expect(try !evaluator.validates([:], against: ["if": ["required": ["a"]], "else": ["required": ["c"]]]))
        #expect(try evaluator.validates(true, against: ["const": true]))
        // A decimal Foundation keeps exactly is judged exactly, not as the
        // Double nearest it; a key's `/` joined to a combining mark is
        // escaped in its pointer. Found by Codex.
        let nearlyOne = NSDecimalNumber(string: "1.000000000000000001")
        #expect(try !evaluator.validates(nearlyOne, against: ["maximum": 1]))
        #expect(try !evaluator.validates(nearlyOne, against: ["type": "integer"]))
        #expect(try evaluator.validates(NSDecimalNumber(string: "2"), against: ["type": "integer", "maximum": 2]))
        #expect(try evaluator.failures(["bad/\u{301}key": 1], against: ["additionalProperties": false]).map(\.path) == ["/bad~1\u{301}key"])
        #expect(try !evaluator.validates(1, against: ["const": true]))
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.audit(["items": [["type": "integer"]]]) }
        // Every branch read, taken or not; a `$ref` alone, as draft-07 reads
        // it, an assertion beside it refused. Found by Codex.
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.audit(["anyOf": [["minimum": 1], ["multipleOf": 2]]]) }
        // A keyword it knows, in a form it does not read. Found by Codex.
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.audit(["not": ["const": ["section": "s"]]]) }
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.audit(["dependencies": ["a": ["required": ["b"]]]]) }
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.audit(["enum": [["a": 1]]]) }
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.audit(["oneOf": ["minimum": 1]]) }
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.audit(["properties": [["a": 1]]]) }
        // A number where a schema goes; a `$ref` with an empty part. Found by
        // Codex.
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.audit(["not": 1]) }
        #expect(throws: DraftSevenEvaluator.Unread.self) { try evaluator.audit(["$ref": 3]) }
        #expect(throws: DraftSevenEvaluator.Unread.self) { try DraftSevenEvaluator(root: ["definitions": ["x": [:]]]).audit(["$ref": "#/definitions//x"]) }
        // A reference that fails to compile fails every time, not only the
        // first. Found by Codex.
        let broken = DraftSevenEvaluator(root: ["definitions": ["bad": ["minLength": -1]]])
        #expect(throws: DraftSevenEvaluator.Unread.self) { try broken.validates("x", against: ["$ref": "#/definitions/bad"]) }
        #expect(throws: DraftSevenEvaluator.Unread.self) { try broken.validates("x", against: ["$ref": "#/definitions/bad"]) }
        let withDefinitions = DraftSevenEvaluator(root: ["definitions": ["small": ["maximum": 3]]])
        #expect(throws: DraftSevenEvaluator.Unread.self) { try withDefinitions.validates(1, against: ["$ref": "#/definitions/small", "minimum": 2]) }
        #expect(try withDefinitions.validates(2, against: ["$ref": "#/definitions/small", "description": "d"]))
    }

    private static func schemaURL(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas").appendingPathComponent(name)
    }
}
