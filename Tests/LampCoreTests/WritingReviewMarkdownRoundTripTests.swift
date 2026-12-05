import Foundation
import Testing

@testable import LampCore

/// A document of mixed Markdown still reads as the same document once
/// the markers come off.
///
/// That identity is precisely what the Mac's page tests before it will
/// draw anything: it parses the marked copy, strips the markers and
/// compares. A break anywhere is not one wrong highlight — it is every
/// mark in the file refused, and the writer told the marks could not be
/// shown. Written after the code-span rules changed shape twice in an
/// hour, which is reason enough to check the whole surface rather than
/// the cases that prompted each change.
struct WritingReviewMarkdownRoundTripTests {
    private typealias Markdown = LampWritingReviewMarkdown
    private static let s = String(LampWritingReview.markStart)
    private static let e = String(LampWritingReview.markEnd)

    private static let documents: [(name: String, text: String)] = [
        ("a heading", "# A \(s)heading\(e) here"),
        ("a code span", "Run `curl https://x.com/\(s)new\(e)` first."),
        ("a fenced block", "```sh\ncurl https://x.com/\(s)new\(e)\n```"),
        ("a fence holding a fence", "````\n~~~\n```\n````\n\(s)# After\(e)"),
        ("code inside a link's label", "See [the `curl` note](https://x.com/\(s)a\(e))."),
        ("an escaped backtick", "\\` [l](https://x.com/\(s)new\(e)) `code`"),
        ("a list", "- \(s)A list item\(e)\n- Another"),
        ("a quotation", "> \(s)Quoted\(e) text"),
        ("emphasis beside a nested span", "Some *\(s)emphasis\(e)* and `a `` span` on."),
        ("a rule above", "---\n\(s)After a rule\(e)"),
        ("a marked rule", "\(s)---\(e)"),
        ("an unclosed tick", "A line with ` an unclosed tick and \(s)words\(e)."),
        ("an ordered list", "1. \(s)First\(e)\n2. Second"),
        ("a doubled span", "Nested `` `a` `` span with \(s)words\(e) after."),
        ("indented code", "    indented code \(s)here\(e)"),
        ("a heading and a link", "\(s)# Title\(e)\n\nBody, [link](https://x.com/\(s)b\(e))."),
        ("markers either side of a span", "\(s)before\(e) `code` \(s)after\(e)"),
        ("a link inside a fence", "```\n[a](https://x.com/\(s)y\(e))\n```"),
        ("a table row with a bare URL", "|https://example.com|\(s)new\(e)|"),
        ("a table of three cells", "| a | \(s)b\(e) | c |\n|---|---|---|\n| 1 | 2 | 3 |"),
        ("a table cell holding code", "| `x | y` | \(s)marked\(e) |"),
        ("struck and underlined words", "One ~~\(s)two\(e)~~ <u>\(s)three\(e)</u> four."),
        ("struck and underlined, the styling marked", "One \(s)~~\(e)two\(s)~~\(e) \(s)<u>\(e)three\(s)</u>\(e) four."),
        ("a marker inside a tag", "One <\(s)ins\(e)>two</\(s)ins\(e)> three."),
    ]

    @Test("the document is unchanged", arguments: documents)
    func thedocumentIsUnchanged(_ document: (name: String, text: String)) {
        for numbering in [false, true] {
            let drawn = Markdown.drawable(document.text, numbering: numbering)
            #expect(
                Markdown.unmarked(drawn) == Markdown.unmarked(document.text),
                """
                \(document.name), numbering \(numbering): the Markdown changed, so the \
                page refuses every mark in the file.
                  was:  \(Markdown.unmarked(document.text).debugDescription)
                  now:  \(Markdown.unmarked(drawn).debugDescription)
                """
            )
        }
    }

    /// And no passage is silently dropped on the way. A rule is the one
    /// line that can carry no marker at all, so it is allowed to lose
    /// its own.
    @Test("the marks are still there", arguments: documents)
    func themarksAreStillThere(_ document: (name: String, text: String)) {
        guard document.name != "a marked rule" else { return }
        let drawn = Markdown.drawable(document.text, numbering: false)
        let before = document.text.filter { Markdown.isMarker($0) }.count
        let after = drawn.filter { Markdown.isMarker($0) }.count
        #expect(
            after >= before - 1,
            "\(document.name): \(before) markers became \(after) — passages went unread"
        )
    }

    /// Struck and underlined words keep their marks where they are, and a
    /// marker that fell inside a tag goes after it rather than every mark
    /// on the line becoming a point at its start. Underline is stored as
    /// `<u>`, which the page does not draw; a marker inside the tag left
    /// it showing as its characters.
    @Test func markersBesideAndInsideTagsKeepTheirPlace() {
        let s = LampWritingReview.markStart, e = LampWritingReview.markEnd
        for line in [
            "One ~~\(s)two\(e)~~ <u>\(s)three\(e)</u> four.",
            "One \(s)~~\(e)two\(s)~~\(e) \(s)<u>\(e)three\(s)</u>\(e) four.",
        ] {
            #expect(Markdown.drawable(line, numbering: false) == line)
        }
        let inside = "One <\(s)ins\(e)>two</\(s)ins\(e)> three."
        #expect(Markdown.drawable(inside, numbering: false) == "One <ins>\(s)\(e)two</ins>\(s)\(e) three.")
        // Not a tag, so left alone: the line already reads the same.
        let notATag = "x <\(s)1\(e)> y"
        #expect(Markdown.drawable(notATag, numbering: false) == notATag)
        // An escaped tag is drawn as its characters, so a mark on them stays.
        let escaped = "Write \\<\(s)u\(e)> here."
        #expect(Markdown.drawable(escaped, numbering: false) == escaped)
    }

    /// A marker beside a straight quote keeps its place. The judge read
    /// with smart punctuation on, so `hell."` followed by a marker curled
    /// its quote the other way, the line "read differently", and every
    /// mark in the paragraph became a point at its start (owner,
    /// 2026-11-26, a whole paragraph shown as one sliver). The page shows
    /// quotes and dashes as written, so neither side is read with them
    /// curled.
    @Test func aMarkerBesideAStraightQuoteKeepsItsPlace() {
        let s = LampWritingReview.markStart, e = LampWritingReview.markEnd
        for line in [
            "not leave my soul in \(s)hell.\"\(e) \(s)The ESV keeps\(e) \(s)\"Sheol\" in both places;\(e) the NIV",
            "it is \(s)'one'\(e) and \(s)'two'\(e) -\(s)-\(e) three",
        ] {
            let drawn = Markdown.drawable(line, numbering: false)
            #expect(drawn == line, "moved: \(drawn.debugDescription)")
            #expect(!drawn.contains(LampWritingReview.markPoint))
        }
    }
}
