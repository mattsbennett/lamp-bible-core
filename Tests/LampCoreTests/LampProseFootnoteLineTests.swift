import Foundation
import Testing
@testable import LampCore

/// A footnote's words read as the editor draws them (definitionHTML in
/// the editor page's footnote extension): each line alone as inline text,
/// the lines joined by breaks. Found by Codex, step 6a: parsed as one
/// document, a note opening with a fence was code here and words on the
/// page, and a link split over two lines was a link here and words there.
struct LampProseFootnoteLineTests {
    /// The note a definition gives, its later lines indented, as a
    /// definition's continuation is written.
    private func note(_ definition: String, _ options: LampProseOptions = .writing) -> LampProseText? {
        let blocks = LampProse.blocks("Body.[^1]\n\n[^1]: " + definition, options: options)
        for block in blocks {
            if case .footnote(_, let inner) = block {
                guard case .paragraph(let text)? = inner.first else { return nil }
                #expect(inner.count == 1)
                return text
            }
        }
        return nil
    }

    private func links(_ text: LampProseText?) -> [String] {
        text?.text.runs.compactMap { $0.link?.absoluteString } ?? []
    }

    /// Backticks that would open a fence are characters; a link on the next
    /// line is drawn.
    @Test func afenceInANoteIsCharacters() throws {
        let text = try #require(note("```\n    [bad](lampbible://verse/40099001)"))
        #expect(text.plain.hasPrefix("```"), "\(text.plain.debugDescription)")
        #expect(links(text) == ["lampbible://verse/40099001"])
    }

    /// A link's destination on the next line is no link: nothing spans a
    /// line.
    @Test func alinkSplitOverTwoLinesIsWords() {
        #expect(links(note("[bad]\n    (lampbible://verse/40099001)")).isEmpty)
    }

    /// What would open a list, a heading, a quotation or a numbered list on
    /// a line is its characters.
    @Test func blockStartsInANoteAreCharacters() throws {
        let text = try #require(note("first\n    - a\n    # b\n    > c\n    1. d"))
        #expect(text.lines.map(\.plain) == ["first", "- a", "# b", "> c", "1. d"])
    }

    /// Emphasis does not span lines, and does open a line.
    @Test func emphasisIsALinesOwn() throws {
        let across = try #require(note("*a\n    b*"))
        #expect(across.lines.map(\.plain) == ["*a", "b*"])
        let opening = try #require(note("_a_ and **\"q\"** here"))
        #expect(opening.plain == "a and \"q\" here", "\(opening.plain.debugDescription)")
        #expect(opening.text.runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
        #expect(opening.text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
    }

    /// A blank line between two is an empty line; blank lines at the end
    /// belong to the body.
    @Test func ablankLineIsAnEmptyLine() throws {
        let text = try #require(note("a\n\n    b"))
        #expect(text.lines.map(\.plain) == ["a", "", "b"])
    }

    /// A link's definition inside the note is its words, as the page reads
    /// no definitions in a note.
    @Test func adefinitionInANoteIsWords() throws {
        let text = try #require(note("[r]\n    [r]: https://example.org"))
        #expect(links(text).isEmpty)
        #expect(text.lines.map(\.plain) == ["[r]", "[r]: https://example.org"])
    }

    /// A note's quoted lines are its own lines, with no mark of a break
    /// left in them; a definition indented up to three spaces is one, as
    /// the editor reads it. Found by Codex.
    @Test func quotedLinesAndAnIndentedDefinition() throws {
        for definition in ["> one\n    > two", "intro\n    > one\n    > two", "intro\n   > one\n   > two"] {
            let quoted = try #require(note(definition))
            #expect(!quoted.plain.contains("\\"), "\(definition.debugDescription): \(quoted.lines.map(\.plain))")
        }
        let blocks = LampProse.blocks("Body.[^1]\n\n   [^1]: An indented note.")
        #expect(blocks.contains { if case .footnote(let label, _) = $0 { return label == "1" } else { return false } }, "\(blocks)")
    }

    /// A writing's and a note's options read a note alike, and a writer's
    /// own no-break space before a line is kept.
    @Test func optionsAndAWritersOwnSpace() throws {
        #expect(note("one\n    two", .writing)?.plain == note("one\n    two", .note)?.plain)
        let kept = try #require(note("one\n    \u{A0}two"))
        #expect(kept.lines.last?.plain == "\u{A0}two", "\(kept.lines.map(\.plain))")
    }
}
