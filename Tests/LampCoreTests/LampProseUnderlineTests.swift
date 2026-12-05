import Foundation
import Testing
@testable import LampCore

/// Underline as a writing stores it, `<u>words</u>`, read as the editor
/// reads it: the words underlined and the tags not drawn. Strikethrough,
/// `~~words~~`, is Markdown's own and beside it for the round trip.
struct LampProseUnderlineTests {
    private func paragraph(_ source: String, _ options: LampProseOptions = .writing) throws
        -> LampProseText
    {
        guard case .paragraph(let text)? = LampProse.blocks(source, options: options).first else {
            throw TestFailure.noParagraph(source)
        }
        return text
    }

    private enum TestFailure: Error { case noParagraph(String) }

    /// The words the text underlines, a run at a time.
    private func underlined(_ text: LampProseText) -> [String] {
        text.text.runs.compactMap { run in
            run.lampUnderline == true ? String(text.text[run.range].characters) : nil
        }
    }

    private func struck(_ text: LampProseText) -> [String] {
        text.text.runs.compactMap { run in
            run.inlinePresentationIntent?.contains(.strikethrough) == true
                ? String(text.text[run.range].characters) : nil
        }
    }

    @Test func underlinedWordsAreMarkedAndTheTagsAreNotDrawn() throws {
        let text = try paragraph("One <u>two</u> three.")
        #expect(text.plain == "One two three.")
        #expect(underlined(text) == ["two"])
    }

    @Test func strikethroughAndUnderlineStandTogether() throws {
        let text = try paragraph("One ~~two~~ <u>three</u> and ~~<u>both</u>~~.")
        #expect(text.plain == "One two three and both.")
        #expect(underlined(text) == ["three", "both"])
        #expect(struck(text) == ["two", "both"])
    }

    /// The tags are siblings of the words, so emphasis between them is
    /// still underlined, and an underline opened inside emphasis runs on
    /// past it until it is closed, as a browser draws it.
    @Test func anUnderlineSpansWhatItHolds() throws {
        let inside = try paragraph("<u>a **bold** word</u> after")
        #expect(inside.plain == "a bold word after")
        #expect(underlined(inside).joined() == "a bold word")
        let across = try paragraph("*one <u>two* three</u> four")
        #expect(across.plain == "one two three four")
        #expect(underlined(across).joined() == "two three")
    }

    /// A tag left open runs to the end of its block and no further; a
    /// closing tag with nothing open is dropped.
    @Test func anUnclosedTagEndsWithItsBlock() throws {
        let blocks = LampProse.blocks("One <u>two\n\nThree </u>four")
        guard case .paragraph(let first)? = blocks.first, case .paragraph(let second)? = blocks.last,
              blocks.count == 2
        else { return #expect(Bool(false), "two paragraphs: \(blocks)") }
        #expect(underlined(first) == ["two"])
        #expect(second.plain == "Three four")
        #expect(underlined(second).isEmpty)
    }

    /// Any spelling a browser takes for the element, and nothing else.
    @Test func theTagIsReadAsABrowserReadsIt() {
        #expect(LampProse.underlineTag("<u>") == true)
        #expect(LampProse.underlineTag("<U>") == true)
        #expect(LampProse.underlineTag("<u class=\"x\">") == true)
        #expect(LampProse.underlineTag("<u/>") == true)
        #expect(LampProse.underlineTag("</u>") == false)
        #expect(LampProse.underlineTag("</U >") == false)
        #expect(LampProse.underlineTag("<ul>") == nil)
        #expect(LampProse.underlineTag("<us>") == nil)
        #expect(LampProse.underlineTag("</ul>") == nil)
        #expect(LampProse.underlineTag("<b>") == nil)
    }

    /// Where the editor shows the characters, so does this: in code, and
    /// escaped.
    @Test func aTagInCodeOrEscapedIsTheCharacters() throws {
        let code = try paragraph("Write `<u>this</u>` for underline.")
        #expect(code.plain == "Write <u>this</u> for underline.")
        #expect(underlined(code).isEmpty)
        let escaped = try paragraph("\\<u>not\\</u>")
        #expect(escaped.plain == "<u>not</u>")
        #expect(underlined(escaped).isEmpty)
    }

    /// Other inline HTML is drawn as the characters it was, as before.
    @Test func otherTagsAreLeftAsTheyWere() throws {
        let text = try paragraph("A <span>word</span> here")
        #expect(text.plain == "A <span>word</span> here")
        #expect(underlined(text).isEmpty)
    }

    /// In a heading, a list, a table and a footnote, each read on its own.
    @Test func everyBlockReadsIt() {
        let blocks = LampProse.blocks(
            "## <u>Title</u>\n\n- <u>item</u>\n\n| <u>head</u> |\n|---|\n| cell |\n\nNote.[^1]\n\n[^1]: A <u>note</u>."
        )
        var found: [String] = []
        func visit(_ blocks: [LampProseBlock]) {
            for block in blocks {
                switch block {
                case .heading(_, let text), .paragraph(let text): found += underlined(text)
                case .list(_, _, let items): items.forEach { visit($0.blocks) }
                case .table(let headers, let rows): (headers + rows.flatMap { $0 }).forEach { found += underlined($0) }
                case .footnote(_, let inner), .quote(let inner): visit(inner)
                default: break
                }
            }
        }
        visit(blocks)
        #expect(found == ["Title", "item", "head", "note"])
    }
}
