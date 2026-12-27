import Foundation
import Testing
@testable import LampCore

/// A writing's import checks the Lamp links its reader draws, as that
/// reader holds them (decision 0073): taken from the blocks core's reader
/// gives (`LampProse.blocks`), never from a reading of the Markdown of its
/// own.
struct LampWritingImportLinkTests {
    private static let bad = "lampbible://verse/40099001"
    private static let good = "lampbible://verse/43003016"

    /// The capture the import read links by until decision 0073, frozen as
    /// it was (8b26af4): `](lampbible://…)` up to the first `)` or space,
    /// outside fenced code. Every pin below gives its answer beside
    /// today's, so a reviewer sees each one that moved.
    private static func frozenCapture(_ content: String) -> [String] {
        var fence = LampMarkdownCodeFence()
        let prose = content.components(separatedBy: "\n").filter { !fence.contains($0) }.joined(separator: "\n")
        let expression = try! NSRegularExpression(pattern: #"\]\((lampbible://[^)\s]+)\)"#)
        return expression.matches(in: prose, range: NSRange(prose.startIndex..., in: prose)).compactMap {
            Range($0.range(at: 1), in: prose).map { String(prose[$0]) }
        }
    }

    /// Whether the frozen capture refused `content`: a link it captured that
    /// would not build, that the route opens nothing from, or that names no
    /// verse.
    private static func frozenRefuses(_ content: String) -> Bool {
        frozenCapture(content).contains { link in
            guard let url = URL(string: link) else { return true }
            return LampWritingImport.linkProblem(url) != nil
        }
    }

    /// The errors a writing of `content` is given, through the front door,
    /// which checks it as it makes the candidate.
    private static func errors(_ content: String) -> [String] {
        let file = LampWritingImportFile(path: "w.md", markdown: "# W\n\n" + content)
        return LampWritingImport.candidates(from: file).first?.errors ?? ["no candidate"]
    }

    /// The writing's text as the import stores it, which its reader reads.
    private static func stored(_ content: String) -> String {
        LampWritingImport.candidates(from: LampWritingImportFile(path: "w.md", markdown: "# W\n\n" + content)).first?.writing?.content ?? ""
    }

    /// Every link a reader of a writing's stored text can tap, walked here
    /// on its own, so the import's walk, filter and order are each held to
    /// it.
    private static func drawn(_ content: String) -> [URL] {
        var found: [URL] = []
        func runs(_ text: LampProseText) { found += text.text.runs.compactMap(\.link) }
        func visit(_ block: LampProseBlock) {
            switch block {
            case .heading(_, let text), .paragraph(let text): runs(text)
            case .quote(let blocks), .footnote(_, let blocks): blocks.forEach(visit)
            case .list(_, _, let items): items.flatMap(\.blocks).forEach(visit)
            case .table(let headers, let rows): (headers + rows.flatMap { $0 }).forEach(runs)
            case .code, .html, .audio, .picture, .rule: break
            }
        }
        LampProse.blocks(stored(content), options: .writing).forEach(visit)
        var seen = Set<String>()
        return found.filter { $0.scheme?.lowercased() == "lampbible" && seen.insert($0.absoluteString).inserted }
    }

    // MARK: Pins

    /// `&amp;` before `sv`: a reader reads the entity as `&` and opens the
    /// note, which the capture refused for a query item named `amp;sv`.
    @Test func anEntityBeforeAFieldIsReadAsTheReaderReadsIt() {
        let link = "[note](lampbible://commentary?module=NIC&amp;sv=43003016)"
        #expect(Self.frozenRefuses(link))
        #expect(Self.errors(link).isEmpty, "\(Self.errors(link))")
    }

    /// A `)` in a value, which the reader keeps balanced and the capture cut
    /// the link at.
    @Test func aParenthesisInAValueIsKept() {
        let link = "[note](lampbible://commentary?module=NIC(2)&sv=43003016)"
        #expect(Self.frozenRefuses(link))
        #expect(Self.errors(link).isEmpty, "\(Self.errors(link))")
    }

    /// `%2`, which `URL(string:)` repairs to `%252` for the reader as for
    /// the capture: what the reader opens is what is checked, and it passes.
    @Test func aRepairedEscapeIsCheckedAsTheReaderHoldsIt() {
        let link = "[note](lampbible://commentary?module=N%2&sv=43003016)"
        #expect(!Self.frozenRefuses(link))
        #expect(Self.errors(link).isEmpty, "\(Self.errors(link))")
        #expect(LampWritingImport.lampLinks(drawnIn: link).map(\.absoluteString) == ["lampbible://commentary?module=N%252&sv=43003016"])
    }

    /// A link the capture never saw and a reader follows, each now checked:
    /// titled, angle-bracketed, an autolink, and each reference style.
    @Test func everyFormAReaderFollowsIsChecked() {
        let forms = [
            "[x](\(Self.bad) \"A title\")",
            "[x](<\(Self.bad)>)",
            "<\(Self.bad)>",
            "[x][r]\n\n[r]: \(Self.bad)",
            "[x][]\n\n[x]: \(Self.bad)",
            "[x]\n\n[x]: \(Self.bad)",
        ]
        for form in forms {
            #expect(!Self.frozenRefuses(form) || form.hasPrefix("[x](<"), "\(form)")
            #expect(Self.errors(form).contains { $0.contains("not a verse") }, "\(form): \(Self.errors(form))")
        }
    }

    /// `lampbible:/` with one slash, which the capture passed over and the
    /// route opens nothing from: a reader taps it and goes nowhere.
    @Test func aLinkWithOneSlashIsChecked() {
        let link = "[x](lampbible:/verse/40099001)"
        #expect(!Self.frozenRefuses(link))
        #expect(!Self.errors(link).isEmpty, "\(Self.errors(link))")
    }

    /// A reference whose chapter or verse no BBCCCVVV holds is refused as
    /// a link that opens nothing, not a trap that ends the import: the
    /// capture never reached an autolink, and the route multiplied it.
    /// Found by Codex.
    @Test func aReferencePastAnyChapterIsRefusedNotATrap() {
        #expect(LampApplicationLink(url: URL(string: "lampbible://reference/John9223372036854775:1")!) == nil)
        // Nor an end past any verse, which opened its first verse alone.
        #expect(LampApplicationLink(url: URL(string: "lampbible://reference/John3:16-9223372036854775807")!) == nil)
        #expect(LampApplicationLink(url: URL(string: "lampbible://reference/John3:16-1100")!) == nil)
        #expect(LampApplicationLink(url: URL(string: "lampbible://reference/John3:16-18")!) != nil)
        let errors = Self.errors("<lampbible://reference/John9223372036854775:1>")
        #expect(errors.count == 1 && errors[0].contains("not a link Lamp can open"), "\(errors)")
    }

    /// Code is no link, inline or fenced; nor a picture's address. Indented
    /// text is no code to a writing's reader, which reads as the writer's
    /// editor does, so a link there is drawn, and checked.
    @Test func codeAndPicturesAreNoLinks() {
        for content in [
            "`[x](\(Self.bad))`",
            "```\n[x](\(Self.bad))\n```",
            "![x](\(Self.bad))",
        ] {
            #expect(Self.errors(content).isEmpty, "\(content): \(Self.errors(content))")
        }
        #expect(Self.errors("    [x](\(Self.bad))").count == 1)
    }

    /// A footnote read as the editor page draws it, line by line: a note
    /// opening with a fence still draws the link on its next line, which is
    /// checked; a link split over two lines draws as words, which passes.
    /// Found by Codex.
    @Test func afootnotesLinksAreItsLinesOwn() {
        let fenced = Self.errors("A claim.[^1]\n\n[^1]: ```\n    [bad](\(Self.bad))")
        #expect(fenced.count == 1 && fenced[0].contains("not a verse"), "\(fenced)")
        let split = Self.errors("A claim.[^1]\n\n[^1]: [bad]\n    (\(Self.bad))")
        #expect(split.isEmpty, "\(split)")
    }

    /// A footnote defined after up to three spaces is the editor's, and
    /// its link is checked. Found by Codex.
    @Test func anIndentedDefinitionsLinkIsChecked() {
        let errors = Self.errors("A claim.[^1]\n\n  [^1]: [bad](\(Self.bad))")
        #expect(errors.count == 1 && errors[0].contains("not a verse"), "\(errors)")
    }

    /// Errors in reading order, each link once: two links written
    /// against their order by name, the first written again later.
    /// Found by Codex.
    @Test func errorsAreInReadingOrderEachOnce() {
        let errors = Self.errors("[a](lampbible://verse/66099001) then [b](lampbible://verse/40099001), and [a](lampbible://verse/66099001) again.")
        #expect(errors.count == 2, "\(errors)")
        #expect(errors.first?.contains("66099001") == true && errors.last?.contains("40099001") == true, "\(errors)")
    }

    /// A link to a dictionary's article, such as a Bible Teaching article
    /// a writing cites, is taken by its shape: a module and an entry. One
    /// that names no module opens nothing, and is refused.
    @Test func aDictionaryLinkNeedsItsModule() throws {
        let article = try #require(URL(string: "lampbible://dictionary?module=bible_teaching&entry=trinity"))
        #expect(LampWritingImport.linkProblem(article) == nil)
        #expect(Self.errors("[the Trinity](\(article.absoluteString))").isEmpty)

        let noModule = try #require(URL(string: "lampbible://dictionary?entry=trinity"))
        #expect(LampWritingImport.linkProblem(noModule) == "lampbible://dictionary?entry=trinity is not a link Lamp can open.")
        #expect(Self.errors("[the Trinity](lampbible://dictionary?entry=trinity)") == [
            "lampbible://dictionary?entry=trinity is not a link Lamp can open.",
        ])
    }

    // MARK: The differential

    /// Over each form a link is written in, at each place a reader draws
    /// one (or doesn't), the links checked are the links the reader draws,
    /// and the errors are theirs, in reading order.
    @Test func theLinksCheckedAreTheLinksDrawn() {
        let forms: [(String) -> String] = [
            { "[x](\($0))" }, { "[x](\($0) \"t\")" }, { "<\($0)>" }, { "[*x* y](\($0))" },
            { "[x][r]\n\n[r]: \($0)" }, { "![x](\($0))" }, { "`[x](\($0))`" }, { "[](\($0))" },
            { "[x](\($0.uppercased()))" },
        ]
        let places: [(String) -> String] = [
            { $0 },
            { "## \($0)" },
            { "> \($0)" },
            { "- item\n  - \($0)" },
            { "- [ ] \($0)" },
            { "| a | b |\n|---|---|\n| \($0) | c |" },
            { "A claim.[^1]\n\n[^1]: \($0)" },
            { "A claim.[^1]\n\n[^1]: A note.\n\n    \($0)" },
            { "```\n\($0)\n```" },
            { "~~~\n\($0)\n~~~" },
            { "<!-- \($0) -->" },
            { "    \($0)" },
            { "<div>\n\($0)\n</div>" },
        ]
        var compared = 0
        var mismatches: [String] = []
        for form in forms {
            for place in places {
                for link in [Self.bad, Self.good, "lampbible://commentary?module=NIC&amp;sv=43099001"] {
                    // A web link beside it, which is no Lamp link to check.
                    let content = place(form(link)) + "\n\nAfter [the web](https://example.org/a)."
                    let drawn = Self.drawn(content)
                    let checked = LampWritingImport.lampLinks(drawnIn: Self.stored(content))
                    let expected = drawn.compactMap(LampWritingImport.linkProblem)
                    let found = Self.errors(content)
                    compared += 1
                    if checked.map(\.absoluteString) != drawn.map(\.absoluteString) || found != expected {
                        mismatches.append("\(content.debugDescription): checked \(checked), drawn \(drawn), errors \(found)")
                    }
                }
            }
        }
        #expect(compared > 300)
        #expect(mismatches.isEmpty, "\(mismatches.count) of \(compared):\n\(mismatches.prefix(10).joined(separator: "\n"))")
    }
}
