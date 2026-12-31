import Foundation
@testable import LampCore
import Testing

struct LampMarkdownLinksTests {
    /// The links found, each as `!label→target`, and the text with every
    /// address made `X`.
    private func read(_ text: String) -> (links: [String], text: String) {
        var links: [String] = []
        let result = LampMarkdownLinks.replacing(in: text) { isImage, label, target in
            links.append((isImage ? "!" : "") + label + "→" + target)
            return .address("X")
        }
        return (links, result)
    }

    @Test(arguments: [
        ("![a](media/p)", ["!a→media/p"], "![a](X)"),
        ("[a](media/p) and ![](media/q)", ["a→media/p", "!→media/q"], "[a](X) and ![](X)"),
        (#"![a](media/p "T (1)") ![b](media/q 'T')  ![c](media/r (T))"#, ["!a→media/p", "!b→media/q", "!c→media/r"],
         #"![a](X "T (1)") ![b](X 'T')  ![c](X (T))"#),
        ("![a](<media/my p> \"T\")", ["!a→media/my p"], "![a](<X> \"T\")"),
        ("![a](lamp-media://w/photo(1).png) (words)", ["!a→lamp-media://w/photo(1).png"], "![a](X) (words)"),
        (#"![a \] [b] c](media/p\_1\).png)"#, [#"!a \] [b] c→media/p_1).png"#], #"![a \] [b] c](X)"#),
        ("![a](media/a&amp;b)", ["!a→media/a&b"], "![a](X)"),
        ("שלום 😀 ![הר](media/p) ![é](\u{301}x.png)", ["!הר→media/p", "!é→\u{301}x.png"], "שלום 😀 ![הר](X) ![é](X)"),
        // On lines that run on, where the parser misplaces what it finds.
        ("1. x\n    ![a](media/p)", ["!a→media/p"], "1. x\n    ![a](X)"),
        ("-\tx\n\t![a](media/p)", ["!a→media/p"], "-\tx\n\t![a](X)"),
        ("> x\n![a\nb](media/p)", ["!a\nb→media/p"], "> x\n![a\nb](X)"),
        ("x\r\n  ![a](media/p)\r\n", ["!a→media/p"], "x\r\n  ![a](X)\r\n"),
        ("![a](\nmedia/p\n\"T\")", ["!a→media/p"], "![a](\nX\n\"T\")"),
        ("p\n| a | b |\n|---|---|\n| ![a](media/p) | [c](media/q) |", ["!a→media/p", "c→media/q"],
         "p\n| a | b |\n|---|---|\n| ![a](X) | [c](X) |"),
        ("[![a](media/p)](https://e.org)", ["![a](media/p)→https://e.org", "!a→media/p"], "[![a](X)](X)"),
        ("- [ ] **![`x`](media/p)** x <b>[_c_](media/q)</b>", ["!`x`→media/p", "_c_→media/q"],
         "- [ ] **![`x`](X)** x <b>[_c_](X)</b>"),
        // A footnote is Lamp's own, to its last indented line.
        ("x[^1]\n\n[^1]: ![a](media/p)\n\n    ![b](media/q)\n\n[^a:b]: See [c](media/r)",
         ["!a→media/p", "!b→media/q", "c→media/r"], "x[^1]\n\n[^1]: ![a](X)\n\n    ![b](X)\n\n[^a:b]: See [c](X)"),
        ("[^1]: One.\n\t![a](media/p)\nx ![b](media/q)", ["!a→media/p", "!b→media/q"], "[^1]: One.\n\t![a](X)\nx ![b](X)"),
        ("> [^1]: ![a](media/p)", ["!a→media/p"], "> [^1]: ![a](X)"),
    ])
    func readsALinkWhereItIs(text: String, links: [String], replaced: String) {
        let read = read(text)
        #expect(read.links == links)
        #expect(Array(read.text.utf8) == Array(replaced.utf8))
    }

    /// Words, whatever they look like, and so left alone.
    @Test(arguments: [
        "`![a](media/p)`", "``x\n![a](media/p)``", "```\n![a](media/p)\n[^1]: ![a](media/p)\n```", "~~~md\n[a](media/p)\n~~~",
        "x\n\n    ![a](media/p)", "[^1]: x\n\n        ![a](media/p)", "<div>\n![a](media/p)\n</div>",
        #"\[a](media/p) \![b\](media/q)"#, "[a](media/my p.png) [b](media/q(1 [c](media/r and (more) words",
        "](media/p) [ ](", "![a][r]\n\n[r]: media/p", "[a]\n\n[a]: media/p", "<lamp-media://w/p.png>", "<a title=\"[x](y)\">",
        "", "[", "](", "[a](", "[^1]:", "words",
    ])
    func leavesWordsAlone(text: String) {
        #expect(read(text).links == [])
        #expect(Array(read(text).text.utf8) == Array(text.utf8))
    }

    @Test func aLinkCanLoseAllButItsWords() {
        let text = #"a ![b *c*](media/p "T (1)") [![d](<media/q>)](media/p) ![ ](media/r) [](media/r)."#
        let left = LampMarkdownLinks.replacing(in: text) { _, _, _ in .words(ifBlank: "None") }
        #expect(left == "a b *c* d None  None.")
        let some = LampMarkdownLinks.replacing(in: text) { $2 == "media/q" ? .words(ifBlank: "None") : nil }
        #expect(some == #"a ![b *c*](media/p "T (1)") [d](media/p) ![ ](media/r) [](media/r)."#)
    }

    /// The marks it reads by are of a character the text hasn't.
    @Test func noMarkIsLeftOrTakenFromTheText() {
        let own = "\u{E000}0\u{E000} ![\u{E000}1\u{E000}a[b]](media/\u{E001}[p]\u{E000}0\u{E000})"
        #expect(read(own).links == ["!\u{E000}1\u{E000}a[b]→media/\u{E001}[p]\u{E000}0\u{E000}"])
        #expect(read(own).text == "\u{E000}0\u{E000} ![\u{E000}1\u{E000}a[b]](X)")
        // Every one is taken.
        let all = String(String.UnicodeScalarView((0xE000...0xF8FF).compactMap(Unicode.Scalar.init)))
        let text = all + " \u{E000}9\u{E000}[a](media/p)" + all
        #expect(read(text).links == ["a→media/p"])
        #expect(Array(read(text).text.utf8) == Array((all + " \u{E000}9\u{E000}[a](X)" + all).utf8))
    }

    @Test func anAddressIsWrittenSoThatItReadsBack() {
        for address in ["a(1).md", "a)b (c.md", #"a\b<c>.md"#] {
            for text in ["[x](y)", "[x](<y>)"] {
                let new = LampMarkdownLinks.replacing(in: text) { _, _, _ in .address(address) }
                #expect(read(new).links == ["x→" + (text == "[x](y)" ? address.replacingOccurrences(of: " ", with: "%20") : address)])
            }
        }
    }
}
