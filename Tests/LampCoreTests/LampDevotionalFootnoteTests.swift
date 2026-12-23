import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// A devotional's markers and definitions were shown exactly as typed, so the
/// labels *were* the numbering: adding a footnote early in a talk with
/// thirty-five of them meant renumbering every later one by hand, twice over.
struct LampDevotionalFootnoteTests {
    @Test func numbersByTheOrderOfTheFirstReference() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: "Capacity[^lewis] has not changed[^2a], whatever is said[^lewis].",
            footnotes: """
            [^2a]: Mentioned second, defined first.
            [^lewis]: Lewis, *The Weight of Glory*, p. 26.
            """
        )

        #expect(numbered.footnotes.map(\.number) == [1, 2])
        #expect(numbered.footnotes.map(\.label) == ["lewis", "2a"])
        #expect(numbered.footnotes.first?.content == "Lewis, *The Weight of Glory*, p. 26.")
        // A repeated marker takes the number of its first appearance.
        #expect(numbered.content == "Capacity[^1] has not changed[^2], whatever is said[^1].")
    }

    /// The case from the talk: a footnote added at the front used to push every
    /// later label along by hand, in the prose and in the definitions.
    @Test func aFootnoteAddedAtTheFrontRenumbersTheRest() {
        let footnotes = """
        [^a]: The first note.
        [^b]: The second note.
        [^c]: A note added later, at the front.
        """
        let before = LampDevotionalFootnotes.numbered(
            content: "One[^a] and two[^b].",
            footnotes: footnotes
        )
        #expect(before.content == "One[^1] and two[^2].")

        let after = LampDevotionalFootnotes.numbered(
            content: "Nought[^c], one[^a] and two[^b].",
            footnotes: footnotes
        )
        #expect(after.content == "Nought[^1], one[^2] and two[^3].")
        #expect(after.footnotes.map(\.content) == [
            "A note added later, at the front.",
            "The first note.",
            "The second note.",
        ])
    }

    /// A note nothing refers to is still the writer's work, so it keeps its
    /// place after the ones that are referred to.
    @Test func keepsADefinitionNothingRefersTo() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: "Only this one[^b].",
            footnotes: """
            [^a]: Written but never cited.
            [^b]: Cited.
            """
        )
        #expect(numbered.footnotes.map(\.number) == [1, 2])
        #expect(numbered.footnotes.map(\.content) == ["Cited.", "Written but never cited."])
        #expect(numbered.content == "Only this one[^1].")
    }

    /// Silently dropping a marker with no definition would hide the mistake.
    @Test func leavesAMarkerWithNoDefinitionAsWritten() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: "Defined[^a], and not[^missing].",
            footnotes: "[^a]: Here."
        )
        #expect(numbered.content == "Defined[^1], and not[^missing].")
        #expect(numbered.footnotes.count == 1)
    }

    @Test func readsAnyLabelWithoutASpaceOrAClosingBracket() {
        // What a label may be is the one thing every platform has to agree on.
        // The editor on iOS looked for `\w+`, so a label like `pinker-48` was
        // shown there as typed and its note stayed in the prose.
        let numbered = LampDevotionalFootnotes.numbered(
            content: "Vocabulary[^pinker-48], capacity[^lewis.26], and both[^a,b].",
            footnotes: """
            [^pinker-48]: Pinker, p. 48.
            [^lewis.26]: Lewis, p. 26.
            [^a,b]: Both of them.
            """
        )
        #expect(numbered.content == "Vocabulary[^1], capacity[^2], and both[^3].")
        #expect(numbered.footnotes.map(\.label) == ["pinker-48", "lewis.26", "a,b"])
    }

    @Test func doesNothingToWritingWithNoFootnotes() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: "Plain prose, with nothing to note.",
            footnotes: nil
        )
        #expect(numbered.content == "Plain prose, with nothing to note.")
        #expect(numbered.isEmpty)
        #expect(LampDevotionalFootnotes.displayContent(numbered) == numbered.content)
        #expect(LampDevotionalFootnotes.displayFootnotes(numbered).isEmpty)
    }

    @Test func keepsTheLinesOfADefinitionThatRunsOn() {
        let parsed = LampDevotionalFootnotes.definitions(in: """
        Written above the notes.

        [^a]: The first line.
            A second, indented line.
        [^b]: On its own.
        """)
        #expect(parsed.preamble == "Written above the notes.")
        #expect(parsed.definitions.map(\.label) == ["a", "b"])
        #expect(parsed.definitions.first?.content == "The first line.\n    A second, indented line.")
    }

    // MARK: - Written beneath the prose

    /// Where Markdown puts them, and where the editor and an agent write them.
    /// Read only from the field, a writing with its notes beneath the prose
    /// showed every marker as typed and every note as a paragraph.
    @Test func readsDefinitionsWrittenBeneathTheProse() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: """
            Capacity[^lewis] has not changed[^2a].

            [^2a]: Defined first.
            [^lewis]: Lewis, p. 26.
            """,
            footnotes: nil
        )

        #expect(numbered.footnotes.map(\.label) == ["lewis", "2a"])
        #expect(numbered.footnotes.map(\.content) == ["Lewis, p. 26.", "Defined first."])
        #expect(!numbered.source.contains("]:"))
        #expect(LampDevotionalFootnotes.displayContent(numbered)
            .trimmingCharacters(in: .whitespacesAndNewlines) == "Capacity¹ has not changed².")
        #expect(LampDevotionalFootnotes.displayFootnotes(numbered) == "1. Lewis, p. 26.\n2. Defined first.")
    }

    /// The editor's rules, so the two agree about which lines are notes: a
    /// note runs on through indented lines, and through blank lines only when
    /// an indented line follows them. Anything else is the writing again.
    @Test func endsADefinitionWhereTheProseCarriesOn() {
        let parsed = LampDevotionalFootnotes.definitionsBeneathProse(in: """
        Before[^a] and after[^b].

        [^a]: The first line,
            and an indented second.

            A second paragraph of the note.

        [^b]: A note of one line.

        A paragraph written after the notes.
        """)

        #expect(parsed.definitions.map(\.label) == ["a", "b"])
        #expect(parsed.definitions[0].content == """
        The first line,
            and an indented second.

            A second paragraph of the note.
        """)
        #expect(parsed.definitions[1].content == "A note of one line.")
        #expect(parsed.prose.contains("Before[^a] and after[^b]."))
        #expect(parsed.prose.contains("A paragraph written after the notes."))
        #expect(!parsed.prose.contains("indented second"))
        #expect(!parsed.prose.contains("A second paragraph of the note."))
        #expect(!parsed.prose.contains("A note of one line."))
    }

    /// A field written before notes could go beneath the prose is still read,
    /// and a label defined in both keeps the definition in the writing.
    @Test func readsTheWritingAndTheFieldTogether() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: """
            One[^a], two[^b].

            [^a]: In the writing.
            """,
            footnotes: """
            [^b]: In the field.
            [^a]: Also in the field.
            """
        )

        #expect(numbered.footnotes.map(\.content) == ["In the writing.", "In the field."])
        #expect(numbered.content.hasPrefix("One[^1], two[^2]."))
    }

    /// Writing with no notes beneath it comes back exactly as it was written.
    @Test func leavesWritingWithNoDefinitionsAsWritten() {
        let content = "A marker[^a] with no note,\n\n    and an indented line.\n"
        let parsed = LampDevotionalFootnotes.definitionsBeneathProse(in: content)
        #expect(parsed.prose == content)
        #expect(parsed.definitions.isEmpty)
    }

    /// An exported document carries the notes once, beneath the prose and
    /// numbered, rather than as written in it and again beneath it.
    @Test func exportsDefinitionsWrittenInTheProseOnce() {
        let markdown = LampPersonalMarkdownWriter.devotionalEntry(
            LampMarkdownDevotionalEntry(
                title: "Two Dials",
                content: """
                Capacity[^lewis] has not changed.

                [^lewis]: Lewis, p. 26.
                """
            )
        )
        #expect(markdown.contains("Capacity[^1] has not changed."))
        #expect(markdown.components(separatedBy: "Lewis, p. 26.").count == 2)
        #expect(!markdown.contains("[^lewis]"))
    }

    // MARK: - Shown to a reader

    @Test func setsAMarkerAsASuperscriptNumber() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: Array(repeating: "x", count: 0).joined()
                + (1...12).map { "Sentence \($0)[^n\($0)]." }.joined(separator: " "),
            footnotes: (1...12).map { "[^n\($0)]: Note \($0)." }.joined(separator: "\n")
        )
        let shown = LampDevotionalFootnotes.displayContent(numbered)
        #expect(shown.contains("Sentence 1¹."))
        #expect(shown.contains("Sentence 12¹²."))
        #expect(!shown.contains("[^"))

        let list = LampDevotionalFootnotes.displayFootnotes(numbered)
        #expect(list.hasPrefix("1. Note 1."))
        #expect(list.contains("12. Note 12."))
    }

    @Test func numbersEveryDigitAsASuperscript() {
        #expect(LampDevotionalFootnotes.superscript(1) == "¹")
        #expect(LampDevotionalFootnotes.superscript(35) == "³⁵")
        #expect(LampDevotionalFootnotes.superscript(1_024) == "¹⁰²⁴")
    }

    // MARK: - Clicking a marker

    /// A marker can be a link to its note, for a surface that can take a
    /// reader there. The writer's preview does; the exported document and
    /// anything else asking for plain markers is untouched by this.
    @Test func linksAMarkerToItsNoteWhenAsked() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: "Capacity[^lewis] has not changed[^2a].",
            footnotes: """
            [^2a]: Defined first.
            [^lewis]: Lewis, p. 26.
            """
        )

        #expect(
            LampDevotionalFootnotes.displayContent(numbered, linkingMarkers: true)
                == "Capacity[¹](lamp-footnote:1) has not changed[²](lamp-footnote:2)."
        )
        #expect(
            LampDevotionalFootnotes.displayContent(numbered)
                == "Capacity¹ has not changed².",
            "the plain form is what every other surface still gets"
        )
    }

    /// The link is read back by the view that drew it, so the two have to agree
    /// about more than one digit.
    @Test func readsTheFootnoteBackOutOfAMarkersLink() throws {
        for number in [1, 9, 10, 35, 1_024] {
            let url = try #require(URL(string: LampDevotionalFootnotes.markerURL(number: number)))
            #expect(LampDevotionalFootnotes.markerNumber(in: url) == number)
        }
    }

    /// Any other link in the writing is the writer's own and must be left to
    /// open as it would anywhere else.
    @Test func doesNotTakeAnOrdinaryLinkForAMarker() throws {
        for text in [
            "https://example.com/1",
            "lampbible://read?reference=John.3.16",
            "lamp-footnote:none",
        ] {
            let url = try #require(URL(string: text))
            #expect(LampDevotionalFootnotes.markerNumber(in: url) == nil)
        }
    }

    /// A marker nothing defines is left exactly as written, linked markers or
    /// not: there is no note to go to, and silently dropping it would hide the
    /// mistake.
    @Test func leavesAMarkerWithNoNoteUnlinked() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: "Defined[^a], not defined[^b].",
            footnotes: "[^a]: The one note."
        )

        #expect(
            LampDevotionalFootnotes.displayContent(numbered, linkingMarkers: true)
                == "Defined[¹](lamp-footnote:1), not defined[^b]."
        )
    }

    /// A footnote running to several lines is one note, so it reads as one item
    /// of the list it is drawn as.
    @Test func joinsADefinitionThatRunsOnIntoOneItem() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: "A claim[^a].",
            footnotes: """
            [^a]: The source,
                and the page.
            """
        )
        #expect(LampDevotionalFootnotes.displayFootnotes(numbered) == "1. The source, and the page.")
    }

    // MARK: - Exported

    /// An exported document has to carry real Markdown footnotes, numbered the
    /// way the reader was shown them.
    @Test func exportsMarkdownFootnotesInReadingOrder() {
        let numbered = LampDevotionalFootnotes.numbered(
            content: "Capacity[^lewis] has not changed[^2a].",
            footnotes: """
            [^2a]: Defined first.
            [^lewis]: Lewis, p. 26.
            """
        )
        #expect(numbered.content == "Capacity[^1] has not changed[^2].")
        #expect(LampDevotionalFootnotes.exportedFootnotes(numbered) == """
        [^1]: Lewis, p. 26.

        [^2]: Defined first.
        """)
    }

    @Test func numbersTheFootnotesOfAnExportedDevotional() {
        let markdown = LampPersonalMarkdownWriter.devotionalEntry(
            LampMarkdownDevotionalEntry(
                title: "Two Dials",
                content: "Capacity[^lewis] has not changed[^2a].",
                footnotes: """
                [^2a]: Defined first.
                [^lewis]: Lewis, p. 26.
                """
            )
        )
        #expect(markdown.contains("Capacity[^1] has not changed[^2]."))
        #expect(markdown.contains("### Footnotes\n\n[^1]: Lewis, p. 26."))
        #expect(!markdown.contains("[^lewis]"))
    }

    // MARK: - Stored with blocks

    private typealias BlockEdit = LampDevotionalFootnotes.BlockEdit

    private let blocks = #"""
        [{"type":"paragraph","content":{"text":"Grace alone."},"future":"first"},\#
        {"type":"paragraph","content":{"text":"Faith alone."},"future":"second"}]
        """#

    private func store(_ markdown: String, field: String? = nil, over json: String? = nil) throws -> BlockEdit {
        try LampDevotionalFootnotes.storing(markdown: markdown, footnotes: field, inBlocks: json ?? blocks)
    }

    private func prose(_ edit: BlockEdit) -> String? {
        LampPortableDevotionalContent.markdown(from: edit.contentJSON)
    }

    private func objects(_ edit: BlockEdit) throws -> [[String: Any]] {
        try #require(JSONSerialization.jsonObject(with: Data(edit.contentJSON.utf8)) as? [[String: Any]])
    }

    /// Blocks have no place for a definition, so a note written beneath the
    /// prose was in no part of what was stored.
    @Test func aNoteWrittenBeneathBlocksIsStoredInTheField() throws {
        let edit = try store("Grace alone.[^1]\n\nFaith alone.\n\n[^1]: See Ephesians 2")
        #expect(edit.footnotes == "[^1]: See Ephesians 2")
        #expect(prose(edit) == "Grace alone.[^1]\n\nFaith alone.")
        let stored = try objects(edit)
        #expect(stored.map { $0["future"] as? String } == ["first", "second"])
        let refs = (stored[0]["content"] as? [String: Any])?["footnote_refs"] as? [[String: Any]]
        #expect(refs?.map { $0["id"] as? String } == ["1"])

        let beside = try store("Grace alone.\n\nFaith alone.[^2]\n\n[^2]: New", field: "[^1]: Old\n")
        #expect(beside.footnotes == "[^1]: Old\n\n[^2]: New")
    }

    @Test func aTextWithNoNotesLeavesTheFieldAndTheBlocksAlone() throws {
        for field in [nil, "", "[^1]: Old \n\n"] {
            let same = try store("Grace alone.\n\nFaith alone.", field: field)
            #expect(same == BlockEdit(contentJSON: blocks, footnotes: field))
        }
        // A note added beneath untouched prose leaves the blocks' own bytes.
        #expect(try store("Grace alone.\n\nFaith alone.\n\n[^1]: Loose").contentJSON == blocks)
    }

    /// The open editor keeps the note on its page and the field as it was,
    /// and saves both again, over the blocks its last save stored.
    @Test func storingTheSameAgainGivesTheSameBytes() throws {
        let structured = #"""
            {"future":{"b":1,"a":0.1},"introduction":[{"type":"paragraph","content":{"text":"Opening"}}],\#
            "sections":[{"title":"First","level":2,"id":"s1","blocks":[\#
            {"type":"paragraph","content":{"text":"Grace alone."},"weight":1.5},{"type":"future"}]}],\#
            "conclusion":[{"type":"paragraph","content":{"text":"Closing"}}]}
            """#
        let texts = [
            "Grace alone.[^1]\n\nFaith alone.\n\n[^1]: New",
            "Grace alone.[^1]\nmore\n[^1]: New\n\n    Its second paragraph.\n\nAfter.[^x]\n[^1]: Twice\n[^x]:",
            "Opening\n\n## First\n\nGrace alone.[^1]\n\n[^1]: New\n\nClosing",
            "Opening\n\n## Another\n\n- One[^1]\n  - Two\n\n> Said\n> so\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\n[^1]: New",
            // Spelled as no block spells itself, so that every save aligns it.
            "Opening\n\n## First\n\nGrace alone.[^1]\n\n* One\n+ Two\n\n[^1]: New\n\nClosing",
            "![Map](lamp-media://w/map.png)\n\n![Sun](media/sun)\n\n```\n[^1]: Example\n\n```\n\n[^1]: New",
        ]
        // A conclusion can open with a block nothing draws.
        let hidden = structured.replacingOccurrences(
            of: #""conclusion":["#, with: #""conclusion":[{"type":"future","id":"kept"},{"type":"paragraph","content":{"text":""}},"#
        )
        #expect(hidden != structured)
        for json in [blocks, structured, hidden] {
            for text in texts {
                for field in [nil, "[^1]: Old", "Above.\n\n[^2]: Old\n    and more \n"] {
                    let first = try store(text, field: field, over: json)
                    #expect(try store(text, field: field, over: first.contentJSON) == first, "\(text)")
                    // Closed and opened again, what is shown is what is stored.
                    let shown = try #require(prose(first))
                    let reopened = try store(shown, field: first.footnotes, over: first.contentJSON)
                    #expect(reopened == first, "\(text)")
                }
            }
        }
    }

    /// One label can show only one note, so the note whose label the field
    /// has given to other words takes a number of its own, with its marker.
    @Test func aNoteWhoseLabelTheFieldHoldsIsKeptBesideIt() throws {
        let edit = try store(
            "Grace[^1] alone.[^3]\n\n```\nAs [^1] here\n```\n\n[^1]: New", field: "[^1]: Old"
        )
        #expect(edit.footnotes == "[^1]: Old\n\n[^2]: New")
        #expect(prose(edit) == "Grace[^2] alone.[^3]\n\n```\nAs [^1] here\n```")
        // Three is asked for already, though nothing defines it.
        let next = try store("Grace.[^1][^2][^3]\n\n[^1]: New", field: "[^1]: Old")
        #expect(next.footnotes == "[^1]: Old\n\n[^4]: New")
        #expect(prose(next) == "Grace.[^4][^2][^3]")
        // Another note that names it follows too, but not in its code.
        let named = try store("One[^1] two[^2]\n\n[^1]: New\n[^2]: As [^1] says\n\n    `x`\n    ```\n    [^1]\n    ```", field: "[^1]: Old")
        #expect(named.footnotes == "[^1]: Old\n\n[^3]: New\n\n[^2]: As [^3] says\n\n    `x`\n    ```\n    [^1]\n    ```")
        // Two spellings of one letter are one label, and two sets of words.
        let spelled = try store("Grace.[^1]\n\n[^1]: caf\u{E9}", field: "[^1]: cafe\u{301}")
        #expect(spelled.footnotes?.utf8.elementsEqual("[^1]: cafe\u{301}\n\n[^2]: caf\u{E9}".utf8) == true)
    }

    /// A version put back from History, or a recovery, brings back a text
    /// whose note the field holds by now.
    @Test func aNoteTheFieldHoldsAlreadyIsNotAddedAgain() throws {
        let text = "Grace alone.[^1]\n\n[^1]: See\n    Ephesians 2\n\n    and 3"
        let first = try store(text)
        #expect(first.footnotes == "[^1]: See\n    Ephesians 2\n\n    and 3")
        #expect(try store(text, field: first.footnotes) == first)
        #expect(try store(text, field: "[^1]: See\nEphesians 2\nand 3\n").footnotes == "[^1]: See\nEphesians 2\nand 3\n")
    }

    @Test func aSecondNoteOfOneLabelIsKeptUnderANumberOfItsOwn() throws {
        let edit = try store("Grace.[^a] Faith.[^a]\n\n[^a]: First\n[^a]: Second\n[^a]: First")
        #expect(edit.footnotes == "[^a]: First\n\n[^1]: Second")
        #expect(prose(edit) == "Grace.[^a] Faith.[^a]")
    }

    @Test func aNotesLaterLinesGoWithIt() throws {
        let edit = try store("Grace.[^1]\n\n  [^1]: One\n\n    Two\n\tThree\n\nFaith.")
        #expect(edit.footnotes == "[^1]: One\n\n    Two\n\tThree")
        #expect(prose(edit) == "Grace.[^1]\n\nFaith.")
        // An empty note is a note begun: the marker keeps its place.
        #expect(try store("Grace.[^1]\n\n[^1]: ").footnotes == "[^1]:")
    }

    /// Only a definition is a note. A line that opens like one, and a
    /// definition shown inside a code fence, are the writer's prose.
    @Test func linesThatOnlyLookLikeNotesStayInTheBlocks() throws {
        let text = "[^a] see [Smith]: p. 4\n\n~~~\n[^1]: Example\n\n[^2]: Another\n~~~\n\nFaith."
        let edit = try store(text)
        #expect(prose(edit) == text)
        #expect(edit.footnotes == nil)
        #expect(!LampDevotionalFootnotes.definesNote(in: text))
        // A fence left open takes in what follows, and nothing is dropped.
        let open = "Grace.\n\n```\ncode\n\n[^1]: Below"
        #expect(try prose(store(open)) == open)
        // One indented under a note is the note's own.
        let own = "Grace.[^1]\n\n[^1]: Run\n    ```\n    code\n    ```\n\n[^2]: Next"
        #expect(LampDevotionalFootnotes.definesNote(in: own))
        #expect(try store(own).footnotes == "[^1]: Run\n    ```\n    code\n    ```\n\n[^2]: Next")
    }

    /// The iPhone matches a block's markers with the definitions it reads
    /// from the field, which must open in the first column and run on only
    /// through indented lines.
    @Test func theIPhoneFindsEveryMarkersNote() throws {
        struct Block: Decodable {
            struct Content: Decodable { let text: String; let footnote_refs: [Ref]? }
            struct Ref: Decodable { let id: String; let offset: Int }
            let type: String
            let content: Content
        }
        let edit = try store(
            "Grace[^1] alone.[^x]\n\n   [^1]: New\n\n    in two\n [^x]:Tight\n\nFaith.[^old]",
            field: "[^1]: First\n[^old]: Kept"
        )
        let decoded = try JSONDecoder().decode([Block].self, from: Data(edit.contentJSON.utf8))
        let refs = decoded.flatMap { $0.content.footnote_refs ?? [] }
        let field = try #require(edit.footnotes)
        let notes = LampPersonalMarkdownDocument.extractFootnoteDefinitions(in: "---\n" + field).definitions
        #expect(refs.map(\.id) == ["2", "x", "old"])
        #expect(refs.map { notes[$0.id] } == ["New\nin two", "Tight", "Kept"])
        #expect(notes["1"] == "First")
        #expect(decoded.map(\.content.text) == ["Grace alone.", "Faith."])
    }

    /// A line of three hyphens within a note is that note's, not the rule
    /// the notes stand beneath.
    @Test func theIPhoneReadsPastARuleInsideANote() throws {
        let field = try #require(try store("One[^1] two[^2]\n\n[^1]: Said\n    ---\n    so\n\n[^2]: Next").footnotes)
        let read = LampPersonalMarkdownDocument.extractFootnoteDefinitions(in: "---\n" + field)
        #expect(read.definitions == ["1": "Said\n---\nso", "2": "Next"])
        #expect(read.body.isEmpty)
    }
}
