import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// A translation footnote's `content` given as annotated text
/// (`LampTranslationNoteText`): stored whole, a string note as it always
/// was; read as the inspection judges it; judged by the inspection; held to
/// the schema; and decoded by today's phone without trapping.
struct TranslationNoteTextTests {
    /// "Gk. lógos; the LORD, as Gen. 1:1; see the introduction", its ó an o
    /// and a combining acute, so every span after it is one code point
    /// further on than in Characters. 55 code points.
    static let annotatedNote = #"""
        {"id": "f2", "type": "explanation", "content": {
          "text": "Gk. lógos; the LORD, as Gen. 1:1; see the introduction",
          "annotations": [
            {"type": "bold", "start": 0, "end": 3},
            {"type": "italic", "start": 4, "end": 10},
            {"type": "smallcaps", "start": 17, "end": 20},
            {"type": "scripture", "start": 25, "end": 33, "data": {"sv": 1001001}},
            {"type": "link", "start": 43, "end": 55, "data": {"target": {"kind": "book", "module": "STUDY", "section": "intro"}}}
          ]}}
        """#

    static let plainNote = #"{"id": "f1", "content": "Or the Logos"}"#

    static func module(notes: String) -> String {
        TranslationCrossReferenceTests.module(verses: #"""
            {"v": 1, "ref": 43001001,
             "content": {"text": "In the beginning was the Word", "footnote_refs": [{"id": "f1", "offset": 29}, {"id": "f2", "offset": 29}]},
             "footnotes": [\#(notes)]}
            """#)
    }

    /// A note given as a string is stored byte for byte as before, and one
    /// given as annotated text is stored whole, as its source gives it.
    @Test func aPlainNoteIsStoredAsItAlwaysWasAndAnAnnotatedOneWhole() throws {
        let fixture = try NoteFixture()
        defer { fixture.remove() }
        let plain = try fixture.footnotesJSON(Self.module(notes: Self.plainNote))
        #expect(plain == #"[{"content":"Or the Logos","id":"f1"}]"#)

        let both = try #require(try fixture.footnotesJSON(Self.module(notes: Self.plainNote + ", " + Self.annotatedNote)))
        let stored = try #require(try JSONSerialization.jsonObject(with: Data(both.utf8)) as? [Any])
        let given = try #require(try JSONSerialization.jsonObject(with: Data("[\(Self.plainNote), \(Self.annotatedNote)]".utf8)) as? [Any])
        #expect(NSArray(array: stored).isEqual(to: given))
        #expect(both.hasPrefix(#"[{"content":"Or the Logos","id":"f1"},{"content":{"#))
    }

    /// Each annotation of a type a note draws, read on its own: one written
    /// wrong is passed over, the words and the rest kept.
    @Test func aNotesTextIsReadAsTheInspectionJudgesIt() throws {
        let content = try #require(try JSONSerialization.jsonObject(with: Data(#"""
            {"text": "abcdefghij", "annotations": [
              {"type": "italic", "start": 0, "end": 2},
              {"type": "page", "start": 0, "end": 2},
              {"type": "italic", "start": 1.5, "end": 2},
              {"type": "bold", "start": true, "end": 2},
              {"type": "bold", "start": 2, "end": "3"},
              {"type": 7, "start": 0, "end": 1},
              "italic",
              {"type": "scripture", "start": 0, "end": 1, "data": {"sv": 1001001, "ev": 1001001}},
              {"type": "scripture", "start": 0, "end": 1, "data": {"sv": 1001002, "ev": 1001001}},
              {"type": "scripture", "start": 0, "end": 1, "data": {"sv": 67001001}},
              {"type": "scripture", "start": 0, "end": 1},
              {"type": "scripture", "start": 1, "end": 2, "data": {"sv": 1001001, "ev": 1001003, "target": {"kind": "commentary", "module": "C", "sv": 1001001}}},
              {"type": "link", "start": 0, "end": 1, "data": {"target": {"kind": "book", "module": "B", "section": "s"}}},
              {"type": "link", "start": 0, "end": 1, "data": {"target": {"kind": "book", "module": "B", "section": ""}}},
              {"type": "link", "start": 0, "end": 1, "data": {"url": "https://example.org"}},
              {"type": "smallcaps", "start": 3, "end": 99, "data": {"style": "bold"}}
            ]}
            """#.utf8)))
        let text = try #require(LampTranslationNoteText.annotatedText(from: content))
        #expect(text.text == "abcdefghij")
        #expect(text.footnoteReferences.isEmpty)
        #expect(text.annotations == [
            LampBookAnnotation(type: "italic", start: 0, end: 2),
            LampBookAnnotation(type: "scripture", start: 0, end: 1, data: LampBookAnnotationData(startReference: 1_001_001)),
            // Its passage alone: a note's scripture opens no commentary.
            LampBookAnnotation(type: "scripture", start: 1, end: 2, data: LampBookAnnotationData(startReference: 1_001_001, endReference: 1_001_003)),
            LampBookAnnotation(type: "link", start: 0, end: 1, data: LampBookAnnotationData(target: LampLinkTarget(kind: "book", module: "B", section: "s"))),
            // Kept, and cut at the text's end by the resolver.
            LampBookAnnotation(type: "smallcaps", start: 3, end: 99),
        ])
        #expect(LampTranslationNoteText.annotatedText(from: "Or the Logos") == nil)
        #expect(LampTranslationNoteText.annotatedText(from: ["annotations": [Any]()] as [String: Any]) == nil)
        #expect(LampTranslationNoteText.annotatedText(from: ["text": "Words", "annotations": 7] as [String: Any])
            == LampBookAnnotatedText(text: "Words"))
        // A target is read in no module's kind but its own: a book section
        // opens, and nothing names this translation.
        #expect(LampLinkTarget(kind: "book", module: "B", section: "s").destination(in: LampTranslationNoteText.containingKind) == .bookSection(section: "s", anchor: nil))
        #expect(LampLinkTarget(kind: "book", section: "s").destination(in: LampTranslationNoteText.containingKind) == nil)
        #expect(LampLinkTarget(section: "s").destination(in: LampTranslationNoteText.containingKind) == nil)
    }

    /// Refused: a NUL, and words the phone cannot read. Told, and built, as
    /// they always were: a span out of bounds or covering nothing, a passage
    /// that is not one, a link without a target naming its module, a type a
    /// note does not draw, and a link that opens nothing.
    @Test func theInspectionRefusesMalformedNotesAndTellsOfDoubtfulOnes() throws {
        let inspected = try ModuleJSONInspector().inspect(Data(TranslationCrossReferenceTests.module(verses: #"""
            {"v": 1, "ref": 43001001, "content": {"text": "In the beginning"},
             "footnotes": [
               \#(Self.annotatedNote),
               {"id": "a", "content": "Or the\u0000Logos"},
               {"id": "b", "content": {"text": "Or the\u0000Logos", "annotations": []}},
               {"id": "c", "content": {"text": 7, "annotations": []}},
               {"id": "d", "content": {"text": "Words", "annotations": {"type": "italic"}}},
               {"id": "e", "content": {"text": "Plain words"}},
               {"id": "f", "content": {"legacy": "shape"}}
             ]},
            {"v": 2, "ref": 43001002, "content": {"text": "He was"},
             "footnotes": [{"id": "g", "content": {"text": "Léon and more", "annotations": [
               {"type": "italic", "start": 0, "end": 5},
               {"type": "italic", "start": 0, "end": 6},
               {"type": "italic", "start": 5, "end": 14},
               {"type": "italic", "start": 5, "end": 15},
               {"type": "bold", "start": 3, "end": 3},
               {"type": "bold", "start": 4, "end": 2},
               {"type": "bold", "start": -1, "end": 2},
               {"type": "bold", "start": 1.5, "end": 2},
               {"type": "bold", "start": 0},
               {"type": "page", "start": 0, "end": 1},
               {"type": 7, "start": 0, "end": 1},
               "italic",
               {"type": "scripture", "start": 0, "end": 1, "data": {"sv": 1001001, "ev": 1001002}},
               {"type": "scripture", "start": 0, "end": 1, "data": {"sv": 1001002, "ev": 1001001}},
               {"type": "scripture", "start": 0, "end": 1, "data": {"sv": 67001001}},
               {"type": "scripture", "start": 0, "end": 1},
               {"type": "link", "start": 0, "end": 1, "data": {"target": {"kind": "commentary", "module": "C", "sv": 1001001}}},
               {"type": "link", "start": 0, "end": 1, "data": {"target": {"kind": "commentary", "module": "C", "book": 1, "section": "intro"}}},
               {"type": "link", "start": 0, "end": 1, "data": {"target": {"kind": "book", "section": "s"}}},
               {"type": "link", "start": 0, "end": 1, "data": {"target": {"module": "B", "section": "s"}}},
               {"type": "link", "start": 0, "end": 1, "data": {"target": {"kind": null, "module": "B", "section": "s"}}},
               {"type": "link", "start": 0, "end": 1, "data": {"url": "https://example.org"}},
               {"type": "link", "start": 0, "end": 1},
               {"type": "link", "start": 0, "end": 1, "data": {"target": {"kind": "book", "module": "B", "sv": 1001001, "section": "s"}}},
               {"type": "link", "start": 0, "end": 1, "data": {"target": {"kind": "translation", "module": "ESV", "sv": 1001001}}},
               {"type": "link", "start": 0, "end": 1, "data": {"target": {"kind": "book", "module": "", "section": "s"}}}
             ]}}]}
            """#).utf8))
        let first = "/books/0/chapters/0/verses/0/footnotes"
        let note = "/books/0/chapters/0/verses/1/footnotes/0/content/annotations"
        #expect(inspected.issues.filter { $0.severity == .error }.map(\.path).sorted() == [
            "\(first)/1/content",
            "\(first)/2/content/text",
            "\(first)/3/content/text",
            // Words the phone cannot read, so it loses every note on the
            // verse.
            "\(first)/6/content",
        ].sorted())
        #expect(inspected.issues.filter { $0.severity == .warning }.map(\.path).sorted() == [
            "\(first)/4/content/annotations",
            // "Léon and more" is 14 code points.
            "\(note)/3/end",
            "\(note)/4",
            "\(note)/5",
            "\(note)/6/start",
            "\(note)/7/start",
            "\(note)/8/end",
            "\(note)/9/type",
            "\(note)/10/type",
            "\(note)/11",
            "\(note)/13/data/ev",
            "\(note)/14/data/sv",
            "\(note)/15/data",
            "\(note)/18/data/target",
            "\(note)/19/data/target",
            "\(note)/20/data/target",
            "\(note)/21/data/target",
            "\(note)/22/data/target",
            "\(note)/23/data/target",
            "\(note)/24/data/target",
            "\(note)/25/data/target",
        ].sorted())
        #expect(inspected.issues.first { $0.path == "\(note)/3/end" }?.message.contains("14 code points") == true)
        #expect(inspected.issues.first { $0.path == "\(note)/18/data/target" }?.message.contains("no module") == true)
        #expect(inspected.issues.first { $0.path == "\(note)/19/data/target" }?.message.contains("no kind") == true)
        #expect(inspected.issues.first { $0.path == "\(note)/20/data/target" }?.message.contains("no kind") == true)
        #expect(inspected.issues.first { $0.path == "\(note)/9/type" }?.message.contains("passes over") == true)

        // Refused by the inspection the compile runs; told, and built.
        let fixture = try NoteFixture()
        defer { fixture.remove() }
        let refusal = #expect(throws: ModuleCompilationError.self) {
            try fixture.footnotesJSON(Self.module(notes: #"""
                {"id": "f1", "content": {"text": "Or", "footnote_refs": "n1"}}
                """#))
        }
        guard case .validationFailed(let issues)? = refusal else {
            Issue.record("expected a validation failure, got \(String(describing: refusal))")
            return
        }
        #expect(issues.filter { $0.severity == .error }.map(\.path)
            == ["/books/0/chapters/0/verses/0/footnotes/0/content/footnote_refs"])
        let built = try fixture.compile(Self.module(notes: #"""
            {"id": "f1", "content": {"text": "Or", "annotations": [
              {"type": "underline", "start": 0, "end": 2},
              {"type": "link", "start": 0, "end": 2, "data": {"target": {"kind": "book", "section": "s"}}}
            ]}}
            """#))
        #expect(built.warnings.map(\.path).sorted() == [
            "/books/0/chapters/0/verses/0/footnotes/0/content/annotations/0/type",
            "/books/0/chapters/0/verses/0/footnotes/0/content/annotations/1/data/target",
        ])
    }

    /// The schema's footnote admits a plain note and an annotated one, and
    /// refuses a link that does not name its module.
    @Test func theSchemaAdmitsBothShapesOfNote() throws {
        let schemaURL = SchemaFilesTests.schemasURL.appendingPathComponent("translation_schema.json")
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemaURL)) as? [String: Any])
        let evaluator = DraftSevenEvaluator(root: schema)
        let footnote: [String: Any] = ["$ref": "#/definitions/footnote"]
        try evaluator.audit(footnote)
        func note(_ json: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(json.utf8)) }
        #expect(try evaluator.validates(note(Self.plainNote), against: footnote))
        #expect(try evaluator.validates(note(Self.annotatedNote), against: footnote))
        for wrong in [
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "link", "start": 0, "end": 2, "data": {"target": {"kind": "book", "section": "s"}}}]}}"#,
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "link", "start": 0, "end": 2, "data": {"target": {"module": "B", "section": "s"}}}]}}"#,
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "link", "start": 0, "end": 2}]}}"#,
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "scripture", "start": 0, "end": 2, "data": {}}]}}"#,
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "italic", "start": -1, "end": 2}]}}"#,
            #"{"id": "x", "content": {"annotations": []}}"#,
        ] {
            #expect(try !evaluator.validates(note(wrong), against: footnote), "\(wrong)")
        }
    }

    // MARK: Codex, round 1

    /// The words a run of `resolved` covers, by code point, so a run that
    /// stops inside a Character shows as the part it covers.
    private static func scalars(_ resolved: AttributedString, _ range: Range<AttributedString.Index>) -> String {
        var words = String.UnicodeScalarView()
        words.append(contentsOf: resolved[range].unicodeScalars)
        return String(words)
    }

    /// A span starting or ending inside a Character is drawn over the whole
    /// of it (the translation track's grapheme rule): a link over the e of
    /// a decomposed é covered half a Character, which no reader draws. The
    /// stored offsets are read as they are; the inspection tells of them.
    /// Found by Codex.
    @Test func aSpanInsideACharacterIsDrawnOverTheWholeCharacter() throws {
        let text = LampBookAnnotatedText(text: "e\u{301}x yz", annotations: [
            LampBookAnnotation(
                type: "link", start: 0, end: 1,
                data: LampBookAnnotationData(target: LampLinkTarget(kind: "book", module: "B", section: "s"))
            ),
            LampBookAnnotation(type: "italic", start: 1, end: 3),
            LampBookAnnotation(type: "bold", start: 4, end: 5),
            LampBookAnnotation(type: "smallcaps", start: 5, end: 99),
        ])
        let resolved = LampTranslationNoteText.resolve(text)
        #expect(String(resolved.characters) == "e\u{301}x yz")
        var drawn: [String: String] = [:]
        for run in resolved.runs {
            let words = Self.scalars(resolved, run.range)
            if run.bookLinkTarget != nil { drawn["link", default: ""] += words }
            if run.inlinePresentationIntent?.contains(.emphasized) == true { drawn["italic", default: ""] += words }
            if run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true { drawn["bold", default: ""] += words }
            if run.bookSmallCaps == true { drawn["smallcaps", default: ""] += words }
        }
        #expect(drawn == ["link": "e\u{301}", "italic": "e\u{301}x", "bold": "y", "smallcaps": "z"])

        let inspected = try ModuleJSONInspector().inspect(Data(TranslationCrossReferenceTests.module(verses: #"""
            {"v": 1, "ref": 43001001, "content": {"text": "In the beginning"},
             "footnotes": [{"id": "f1", "content": {"text": "éx yz", "annotations": [
               {"type": "italic", "start": 0, "end": 1},
               {"type": "italic", "start": 1, "end": 3},
               {"type": "italic", "start": 0, "end": 2},
               {"type": "italic", "start": 3, "end": 6}
             ]}}]}
            """#).utf8))
        let note = "/books/0/chapters/0/verses/0/footnotes/0/content/annotations"
        #expect(inspected.issues.filter { $0.severity == .error }.isEmpty, "\(inspected.issues)")
        #expect(inspected.issues.filter { $0.severity == .warning }.map(\.path) == ["\(note)/0", "\(note)/1"])
        #expect(inspected.issues.first?.message.contains("whole character") == true)
    }

    /// A note the schema admitted before still validates, as the
    /// inspection still builds it: a span of a type a note does not draw,
    /// which it only tells of, and markers. Found by Codex.
    @Test func theSchemaStillAdmitsANoteItAdmittedBefore() throws {
        let schemaURL = SchemaFilesTests.schemasURL.appendingPathComponent("translation_schema.json")
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemaURL)) as? [String: Any])
        let evaluator = DraftSevenEvaluator(root: schema)
        let footnote: [String: Any] = ["$ref": "#/definitions/footnote"]
        func note(_ json: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(json.utf8)) }
        let before = #"""
            {"id": "x", "type": "translation", "content": {"text": "Word of God",
             "annotations": [{"type": "strongs", "start": 0, "end": 4, "data": {"strongs": "G3056"}}, {"type": "red-letter", "start": 5, "end": 7}],
             "footnote_refs": [{"id": "n1", "offset": 4}, {"id": "n2", "offset": -1}]}}
            """#
        #expect(try evaluator.validates(note(before), against: footnote))
        for built in [
            // Shapes the phone reads, which build.
            #"{"id": "x", "content": [{"text": "Or"}, {"text": "and"}]}"#,
            #"{"id": "x", "content": {"text": "Or", "footnote_refs": null}}"#,
            #"{"id": "x", "type": "study", "content": "Or"}"#,
            #"{"id": "x", "type": null, "content": "Or"}"#,
            // A type no reader draws keeps its old looseness.
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "strongs", "start": -1, "end": 2}]}}"#,
            // A target's key this build does not know, as a book's may.
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "link", "start": 0, "end": 2, "data": {"target": {"kind": "book", "module": "B", "section": "s", "later": 1}}}]}}"#,
        ] {
            #expect(try evaluator.validates(note(built), against: footnote), "\(built)")
        }
        // A psalm's title, verse 0, is a passage.
        #expect(try evaluator.validates(note(#"""
            {"id": "x", "content": {"text": "Or", "annotations": [{"type": "scripture", "start": 0, "end": 2, "data": {"sv": 19003000, "ev": 19003001}}]}}
            """#), against: footnote))
        for wrong in [
            // Markers the phone cannot decode.
            #"{"id": "x", "content": {"text": "Or", "footnote_refs": "n1"}}"#,
            #"{"id": "x", "content": {"text": "Or", "footnote_refs": [{"id": "n1"}]}}"#,
            #"{"id": "x", "content": {"text": "Or", "footnote_refs": [{"id": 1, "offset": 0}]}}"#,
            #"{"id": "x", "content": {"text": "Or", "footnote_refs": [{"id": "n1", "offset": 1.5}]}}"#,
            #"{"id": "x", "content": {"text": "Or", "footnote_refs": ["n1"]}}"#,
            // Passages the compile refuses.
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "scripture", "start": 0, "end": 2, "data": {"sv": 1000001}}]}}"#,
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "scripture", "start": 0, "end": 2, "data": {"sv": 67001001}}]}}"#,
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "scripture", "start": 0, "end": 2, "data": {"sv": 1001001, "ev": 2000001}}]}}"#,
            // A type that is no string.
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": 7, "start": 0, "end": 2}]}}"#,
            // A drawn span from before the text.
            #"{"id": "x", "content": {"text": "Or", "annotations": [{"type": "bold", "start": -1, "end": 2}]}}"#,
            // Words the phone cannot read.
            #"{"id": "x", "content": []}"#,
            #"{"id": "x", "content": [{"text": "Or"}, "and"]}"#,
            #"{"id": "x", "content": "Or\u0000"}"#,
        ] {
            #expect(try !evaluator.validates(note(wrong), against: footnote), "\(wrong)")
        }
    }

    /// Note shapes, each with whether today's phone reads a verse's notes
    /// with it among them; nil where the model alone decides (how its
    /// `JSONDecoder` reads a number written as a fraction).
    private static let shapes: [(note: String, phoneReads: Bool?)] = [
        (#"{"id": "n", "content": "Or"}"#, true),
        (annotatedNote, true),
        (#"{"id": "n", "content": [{"text": "Or"}]}"#, true),
        (#"{"id": "n", "content": [{"text": "Or"}, {"text": "and", "annotations": [{"type": "italic", "start": 0, "end": 3}], "footnote_refs": null}]}"#, true),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": null}}"#, true),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": []}}"#, true),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": [{"id": "r", "offset": -1, "more": true}]}}"#, true),
        (#"{"id": "n", "content": {"text": "Or", "annotations": null}}"#, true),
        (#"{"id": "n", "content": {"text": "", "annotations": []}}"#, true),
        (#"{"id": "n", "type": null, "content": "Or"}"#, true),
        (#"{"id": "n", "type": "study", "content": "Or", "later": 1}"#, true),
        (#"{"id": "n", "content": []}"#, false),
        (#"{"id": "n", "content": [{"text": "Or"}, "and"]}"#, false),
        (#"{"id": "n", "content": ["Or"]}"#, false),
        (#"{"id": "n", "content": [{"text": "Or", "footnote_refs": "r"}]}"#, false),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": "r"}}"#, false),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": [{"id": "r"}]}}"#, false),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": [{"id": 7, "offset": 0}]}}"#, false),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": [{"id": "r", "offset": 1.5}]}}"#, false),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": ["r"]}}"#, false),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": [null]}}"#, false),
        (#"{"id": "n", "content": {"legacy": "shape"}}"#, false),
        (#"{"id": "n", "content": {"text": 7}}"#, false),
        (#"{"id": "n", "content": {"text": null}}"#, false),
        (#"{"id": "n", "content": 7}"#, false),
        (#"{"id": "n", "content": true}"#, false),
        (#"{"id": "n", "content": null}"#, false),
        (#"{"id": "n"}"#, false),
        (#"{"id": "n", "text": 7}"#, false),
        (#"{"id": "n", "content": null, "text": "Or"}"#, false),
        // Both given: content is the words, text left as written.
        (#"{"id": "n", "content": "Or", "text": "x"}"#, true),
        (#"{"id": 7, "content": "Or"}"#, false),
        (#"{"content": "Or"}"#, false),
        (#"{"id": "n", "type": 7, "content": "Or"}"#, false),
        (#""Or""#, false),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": [{"id": "r", "offset": 1.0}]}}"#, nil),
        (#"{"id": "n", "content": {"text": "Or", "footnote_refs": [{"id": "r", "offset": 1e2}]}}"#, nil),
        (nearlyWhole, true),
        // Read by the phone, and refused for the NUL.
        (#"{"id": "n", "content": "Or\u0000"}"#, true),
        (#"{"id": "n", "content": {"text": "Or\u0000"}}"#, true),
        (#"{"id": "n", "content": [{"text": "Or"}, {"text": "\u0000"}]}"#, true),
    ]

    /// A marker offset the phone reads as 1, which a schema judged exactly
    /// cannot: built, as the phone reads it, and outside the schema.
    private static let nearlyWhole = #"{"id": "n", "content": {"text": "Or", "footnote_refs": [{"id": "r", "offset": 1.000000000000000001}]}}"#

    /// Annotations a reader passes over or draws as it can: built, with a
    /// warning, and outside the schema's well-formed shape.
    private static let departures = [
        #"{"id": "n", "content": {"text": "Or", "annotations": "x"}}"#,
        #"{"id": "n", "content": {"text": "Or", "annotations": ["italic"]}}"#,
        #"{"id": "n", "content": {"text": "Or", "annotations": [{"type": 7, "start": 0, "end": 1}]}}"#,
        #"{"id": "n", "content": {"text": "Or", "annotations": [{"type": "italic", "start": -1, "end": 1}]}}"#,
        #"{"id": "n", "content": {"text": "Or", "annotations": [{"type": "link", "start": 0, "end": 2, "data": {"target": {"kind": "book", "section": "s"}}}]}}"#,
        #"{"id": "n", "content": {"text": "Or", "annotations": [{"type": "scripture", "start": 0, "end": 2, "data": {"sv": 1000001}}]}}"#,
    ]

    /// The one rule (0090): a note is refused exactly where today's phone,
    /// by the model of its `VerseFootnote` below, cannot decode the verse's
    /// notes with it among them — it loses every one — or where its words
    /// hold a NUL; and the schema admits exactly what builds. Round 1
    /// refused a list of texts and null markers, which the phone reads and
    /// which built before. Found by Codex, over two reviews.
    @Test func thePhoneDecidesWhatANoteIsRefusedFor() throws {
        let schemaURL = SchemaFilesTests.schemasURL.appendingPathComponent("translation_schema.json")
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemaURL)) as? [String: Any])
        let evaluator = DraftSevenEvaluator(root: schema)
        let footnote: [String: Any] = ["$ref": "#/definitions/footnote"]
        let notePath = "/books/0/chapters/0/verses/0/footnotes/1"
        func judged(_ note: String) throws -> (phoneReads: Bool, issues: [ModuleValidationIssue], validates: Bool) {
            let verse = Data("[\(Self.plainNote), \(note)]".utf8)
            let phoneReads = (try? JSONDecoder().decode([PhoneVerseFootnote].self, from: verse)) != nil
            let inspected = try ModuleJSONInspector().inspect(Data(Self.module(notes: Self.plainNote + ", " + note).utf8))
            let value = try JSONSerialization.jsonObject(with: Data(note.utf8), options: [.fragmentsAllowed])
            return (phoneReads, inspected.issues, try evaluator.validates(value, against: footnote))
        }
        func under(_ issue: ModuleValidationIssue) -> Bool {
            issue.path == notePath || issue.path.hasPrefix(notePath + "/")
        }
        var refusedCount = 0
        for (note, reads) in Self.shapes {
            let (phoneReads, issues, validates) = try judged(note)
            if let reads { #expect(phoneReads == reads, "\(note)") }
            #expect(issues.allSatisfy(under), "\(note): \(issues)")
            let refused = issues.contains { $0.severity == .error }
            let nul = note.contains(#"\u0000"#)
            #expect(refused == (!phoneReads || nul), "\(note): refused \(refused), the phone reads it \(phoneReads)")
            #expect(validates == (!refused && note != Self.nearlyWhole), "\(note): validates \(validates), refused \(refused)")
            if refused { refusedCount += 1 }
        }
        #expect(refusedCount >= 25)
        // Words given as `text` alone: the phone cannot read the note as
        // written, so it is built with a warning and stored with them as
        // its content, which the phone reads.
        let textAlone = #"{"id": "n", "type": "translation", "text": "Or"}"#
        let (readAsWritten, toldOf, admitted) = try judged(textAlone)
        #expect(!readAsWritten)
        #expect(!toldOf.contains { $0.severity == .error }, "\(toldOf)")
        #expect(toldOf.map(\.path) == ["\(notePath)/text"])
        #expect(admitted)
        let fixture = try NoteFixture()
        defer { fixture.remove() }
        let stored = try #require(try fixture.footnotesJSON(Self.module(notes: Self.plainNote + ", " + textAlone)))
        #expect(stored == #"[{"content":"Or the Logos","id":"f1"},{"content":"Or","id":"n","type":"translation"}]"#)
        #expect(try JSONDecoder().decode([PhoneVerseFootnote].self, from: Data(stored.utf8)).map(\.content.plainText) == ["Or the Logos", "Or"])
        // With content as well, stored as written.
        let both = #"{"id": "n", "content": "Or", "text": "x"}"#
        #expect(try fixture.footnotesJSON(Self.module(notes: both)) == #"[{"content":"Or","id":"n","text":"x"}]"#)

        for note in Self.departures {
            let (phoneReads, issues, validates) = try judged(note)
            #expect(phoneReads, "\(note)")
            #expect(!issues.contains { $0.severity == .error }, "\(note): \(issues)")
            #expect(issues.contains { $0.severity == .warning && under($0) }, "\(note)")
            #expect(!validates, "\(note)")
        }
    }

    /// A note's text decoded some other way than core's reader decodes it
    /// draws only what a note draws: no marker, page, footnote span,
    /// original-language word, underline or web link, and a passage with no
    /// note of its own. Found by Codex.
    @Test func aNoteDecodedAnyWayDrawsOnlyWhatANoteDraws() throws {
        let decoded = try JSONDecoder().decode(LampBookAnnotatedText.self, from: Data(#"""
            {"text": "Or the Word, see Gen. 1:1", "footnote_refs": [{"id": "n1", "offset": 2}],
             "annotations": [
               {"type": "italic", "start": 0, "end": 2},
               {"type": "footnote", "start": 3, "end": 6, "data": {"footnoteId": "n1"}},
               {"type": "page", "start": 7, "end": 7, "data": {"pageNum": "4"}},
               {"type": "strongs", "start": 7, "end": 11, "data": {"strongs": "G3056"}},
               {"type": "emphasis", "start": 7, "end": 11, "data": {"style": "underline"}},
               {"type": "link", "start": 3, "end": 6, "data": {"url": "https://example.org"}},
               {"type": "link", "start": 7, "end": 11, "data": {"url": "https://example.org", "target": {"kind": "book", "module": "B", "section": "s"}}},
               {"type": "scripture", "start": 17, "end": 25, "data": {"sv": 1001001, "refs": [{"sv": 2001001}], "target": {"kind": "commentary", "module": "C", "sv": 1001001}}}
             ]}
            """#.utf8))
        // The book's resolver, given it, draws a marker and a page.
        let asABook = LampBookTextResolver.resolve(decoded, footnoteNumbers: [:], containingKind: LampTranslationNoteText.containingKind)
        #expect(String(asABook.characters) != decoded.text)

        let resolved = LampTranslationNoteText.resolve(decoded)
        #expect(String(resolved.characters) == decoded.text)
        var drawn: [String] = []
        for run in resolved.runs {
            let words = String(resolved[run.range].characters)
            #expect(run.bookFootnote == nil && run.bookPage == nil && run.bookOriginalLanguage == nil, "\(words)")
            #expect(run.bookUnderline == nil && run.link == nil && run.bookScriptureTarget == nil, "\(words)")
            if run.inlinePresentationIntent?.contains(.emphasized) == true { drawn.append("italic: \(words)") }
            if let target = run.bookLinkTarget { drawn.append("link to \(target.section ?? ""): \(words)") }
            if let passage = run.bookScripture { drawn.append("passage \(passage.start), \(passage.end.map(String.init) ?? "-"): \(words)") }
        }
        #expect(drawn == ["italic: Or", "link to s: Word", "passage 1001001, -: Gen. 1:1"])
        #expect(LampTranslationNoteText.narrowed(decoded) == LampBookAnnotatedText(text: decoded.text, annotations: [
            LampBookAnnotation(type: "italic", start: 0, end: 2),
            LampBookAnnotation(type: "link", start: 7, end: 11, data: LampBookAnnotationData(target: LampLinkTarget(kind: "book", module: "B", section: "s"))),
            LampBookAnnotation(type: "scripture", start: 17, end: 25, data: LampBookAnnotationData(startReference: 1_001_001)),
        ]))
    }

    /// A whole number is one exactly: 1.000000000000000001, which Foundation
    /// keeps as a decimal, was read as 1 by the rounded Double it compared.
    /// Held for each reader of the one rule: the note's reader and
    /// inspection, and a cross-reference's inspection (core's reader of
    /// cross-references is held in `LampCrossReferenceReaderTests`). Found by
    /// Codex.
    @Test func aWholeNumberIsExactlyWhole() throws {
        let whole = LampVerseCrossReferences.wholeNumber
        #expect(whole(NSDecimalNumber(string: "1.000000000000000001")) == nil)
        #expect(whole(NSDecimalNumber(string: "0.999999999999999999")) == nil)
        #expect(whole(NSDecimalNumber(string: "2")) == 2)
        #expect(whole(NSDecimalNumber(string: "2.000")) == 2)
        #expect(whole(NSDecimalNumber(string: "-3")) == -3)
        #expect(whole(NSDecimalNumber(string: "1e2")) == 100)
        #expect(whole(NSDecimalNumber(string: "1e30")) == nil)
        #expect(whole(NSDecimalNumber.notANumber) == nil)
        #expect(whole(NSNumber(value: 2.0)) == 2)
        #expect(whole(NSNumber(value: 2.5)) == nil)
        #expect(whole(NSNumber(value: Double.infinity)) == nil)
        #expect(whole(NSNumber(value: 1e30)) == nil)
        #expect(whole(NSNumber(value: Int.max)) == Int.max)
        #expect(whole(NSNumber(value: UInt64.max)) == nil)
        #expect(whole(NSNumber(value: true)) == nil)
        #expect(whole("2") == nil)
        let parsed = try #require(try JSONSerialization.jsonObject(
            with: Data("[1.000000000000000001, 4, 4.0, 4.5, 43001001.000000000000000001]".utf8)
        ) as? [Any])
        #expect(parsed.map(whole) == [nil, 4, 4, nil, nil])

        let content = try JSONSerialization.jsonObject(with: Data(#"""
            {"text": "abcdef", "annotations": [
              {"type": "italic", "start": 1.000000000000000001, "end": 2},
              {"type": "scripture", "start": 0, "end": 2, "data": {"sv": 43001001.000000000000000001}},
              {"type": "bold", "start": 0, "end": 2}
            ]}
            """#.utf8))
        #expect(LampTranslationNoteText.annotatedText(from: content)?.annotations == [LampBookAnnotation(type: "bold", start: 0, end: 2)])

        let inspected = try ModuleJSONInspector().inspect(Data(TranslationCrossReferenceTests.module(verses: #"""
            {"v": 1, "ref": 43001001, "content": {"text": "In the beginning"},
             "crossReferences": [
               {"offset": 1.000000000000000001, "refs": [{"sv": 1001001}]},
               {"offset": 0, "refs": [{"sv": 1001001.000000000000000001}]}
             ],
             "footnotes": [{"id": "f1", "content": {"text": "abcdef", "annotations": [
               {"type": "italic", "start": 1.000000000000000001, "end": 2},
               {"type": "scripture", "start": 0, "end": 2, "data": {"sv": 43001001.000000000000000001}}
             ]}}]}
            """#).utf8))
        let verse = "/books/0/chapters/0/verses/0"
        #expect(inspected.issues.filter { $0.severity == .error }.map(\.path).sorted() == [
            "\(verse)/crossReferences/0/offset",
            "\(verse)/crossReferences/1/refs/0/sv",
        ])
        #expect(inspected.issues.filter { $0.severity == .warning }.map(\.path).sorted() == [
            "\(verse)/footnotes/0/content/annotations/0/start",
            "\(verse)/footnotes/0/content/annotations/1/data/sv",
        ])
    }

    // MARK: Today's phone

    /// iOS `VerseFootnote`, which `TranslationVerse.footnotes` decodes from
    /// `footnotes_json` with a `JSONDecoder`, as `ModuleModels.swift` has
    /// it: its `content` a `FlexibleTextField`, tried as an `AnnotatedText`,
    /// then a list of them, then a string.
    private struct PhoneVerseFootnote: Decodable {
        var id: String
        var type: String?
        var content: PhoneFlexibleTextField
    }

    private enum PhoneFlexibleTextField: Decodable {
        case plain(String)
        case annotated(PhoneAnnotatedText)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let annotated = try? container.decode(PhoneAnnotatedText.self) {
                self = .annotated(annotated)
                return
            }
            if let parts = try? container.decode([PhoneAnnotatedText].self), let first = parts.first {
                self = .annotated(first)
                return
            }
            self = .plain(try container.decode(String.self))
        }

        var plainText: String {
            switch self {
            case .plain(let text): text
            case .annotated(let annotated): annotated.text
            }
        }
    }

    /// iOS `AnnotatedText`: an annotation it cannot decode, of a type it
    /// does not know most of all, is passed over alone.
    private struct PhoneAnnotatedText: Decodable {
        var text: String
        var annotations: [PhoneAnnotation]?
        var footnoteRefs: [PhoneFootnoteRef]?

        enum CodingKeys: String, CodingKey {
            case text, annotations
            case footnoteRefs = "footnote_refs"
        }

        private struct Skipped: Decodable { init(from decoder: Decoder) throws {} }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            text = try container.decode(String.self, forKey: .text)
            if var list = try? container.nestedUnkeyedContainer(forKey: .annotations) {
                var decoded: [PhoneAnnotation] = []
                while !list.isAtEnd {
                    if let annotation = try? list.decode(PhoneAnnotation.self) {
                        decoded.append(annotation)
                    } else if (try? list.decode(Skipped.self)) == nil {
                        break
                    }
                }
                annotations = decoded
            } else {
                annotations = nil
            }
            footnoteRefs = try container.decodeIfPresent([PhoneFootnoteRef].self, forKey: .footnoteRefs)
        }
    }

    private struct PhoneFootnoteRef: Decodable {
        var id: String
        var offset: Int
    }

    /// iOS `CommentaryAnnotationType`, a closed set.
    private enum PhoneAnnotationType: String, Decodable {
        case footnote, scripture, strongs, greek, hebrew, crossref, abbrev, page
        case lexiconRef = "lexicon-ref"
        case bold, italic, emphasis, media
    }

    private struct PhoneVerseRefData: Decodable {
        var sv: Int
        var ev: Int?
    }

    private struct PhoneAnnotationData: Decodable {
        var sv: Int?
        var ev: Int?
        var refs: [PhoneVerseRefData]?
        var strongs: String?
        var transliteration: String?
        var expansion: String?
        var pageNum: String?
        var lexiconId: String?
        var mediaId: String?
        var mediaType: String?
        var caption: String?
        var alignment: String?
        var unicode: String?
        var sourceEncoding: String?
        var style: String?
    }

    private struct PhoneAnnotation: Decodable {
        var type: PhoneAnnotationType
        var start: Int
        var end: Int
        var id: String?
        var text: String?
        var implicit: Bool?
        var data: PhoneAnnotationData?
    }

    /// The phone decodes a verse's stored notes, a plain one and an
    /// annotated one, without trapping and without losing either: the
    /// plain note's words as they were, the annotated note's words, and of
    /// its annotations the types it knows, `smallcaps` and `link` passed
    /// over. (It draws no translation footnotes yet.)
    @Test func todaysPhoneDecodesAnAnnotatedNote() throws {
        let fixture = try NoteFixture()
        defer { fixture.remove() }
        let json = try #require(try fixture.footnotesJSON(Self.module(notes: Self.plainNote + ", " + Self.annotatedNote)))
        let notes = try JSONDecoder().decode([PhoneVerseFootnote].self, from: Data(json.utf8))
        #expect(notes.map(\.id) == ["f1", "f2"])
        #expect(notes.map(\.content.plainText) == ["Or the Logos", "Gk. lo\u{301}gos; the LORD, as Gen. 1:1; see the introduction"])
        #expect(notes.map(\.type) == [nil, "explanation"])
        guard case .annotated(let annotated) = notes[1].content else {
            Issue.record("the annotated note decoded as plain")
            return
        }
        #expect(annotated.annotations?.map(\.type) == [.bold, .italic, .scripture])
        #expect(annotated.annotations?.last?.data?.sv == 1_001_001)
        guard case .plain = notes[0].content else {
            Issue.record("the plain note decoded as annotated")
            return
        }
    }
}

private struct NoteFixture {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-note-text-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }

    /// Each compile in a folder of its own, under the module's name.
    func compile(_ source: String) throws -> ModuleCompilationResult {
        let folder = url.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return try LampModuleCompiler().compile(
            data: Data(source.utf8),
            sourceFilename: "XREF.json",
            destinationURL: folder.appendingPathComponent("XREF.lamp")
        )
    }

    /// The first verse's `footnotes_json`, as the compiler stores it.
    func footnotesJSON(_ source: String) throws -> String? {
        let result = try compile(source)
        let databaseURL = url.appendingPathComponent("\(UUID().uuidString).sqlite")
        try LampZlib.decompress(try Data(contentsOf: result.outputURL), to: databaseURL)
        return try DatabaseQueue(path: databaseURL.path).read { db in
            try String.fetchOne(db, sql: "SELECT footnotes_json FROM verses ORDER BY id LIMIT 1")
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
