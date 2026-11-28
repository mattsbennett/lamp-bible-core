import Foundation
import Testing
@testable import LampCore

/// Links an agent writes in a writing's chat (`WritingChatLinksPlan.md`).
struct LampWritingChatLinkTests {
    private let workspace = "/Users/someone/Library/Application Support/Lamp Bible/Library/AgentWorkspaces/Writing/w-1"

    /// Every shape measured in stored chats, and the ones agents copy from
    /// elsewhere.
    @Test(arguments: [
        ("file:///Users/someone/Library/Application%20Support/Lamp%20Bible/Library/AgentWorkspaces/Writing/w-1/draft.md#L36", 36...36),
        ("file:///Users/someone/Library/Application%20Support/Lamp%20Bible/Library/AgentWorkspaces/Writing/w-1/draft.md#L134-L136", 134...136),
        ("file:///Users/someone/Library/Application%20Support/Lamp%20Bible/Library/AgentWorkspaces/Writing/w-1/draft.md#L36C2", 36...36),
        ("/Users/someone/Library/Application Support/Lamp Bible/Library/AgentWorkspaces/Writing/w-1/draft.md:36", 36...36),
        ("/Users/someone/Library/Application Support/Lamp Bible/Library/AgentWorkspaces/Writing/w-1/draft.md:36:3", 36...36),
        ("/Users/someone/Library/Application Support/Lamp Bible/Library/AgentWorkspaces/Writing/w-1/draft.md:134-136", 134...136),
    ])
    func anAbsoluteLinkIsItsFileAndLines(destination: String, lines: ClosedRange<Int>) throws {
        let target = try #require(LampWritingChatLink.target(of: destination))
        #expect(target.path == workspace + "/draft.md")
        #expect(target.lines == lines)
    }

    @Test func aRelativeLinkKeepsItsPathAndLine() throws {
        // `URL` reads `draft.md:36` as the scheme `draft.md`.
        let colon = try #require(LampWritingChatLink.target(of: "draft.md:36"))
        #expect(colon == .init(path: "draft.md", lines: 36...36))
        #expect(LampWritingChatLink.target(of: "outline.md#L4-L9") == .init(path: "outline.md", lines: 4...9))
        #expect(LampWritingChatLink.target(of: "outline.md") == .init(path: "outline.md", lines: nil))
        #expect(LampWritingChatLink.target(of: "<draft.md>") == .init(path: "draft.md", lines: nil))
    }

    @Test func whatNamesNoFileIsNoTarget() {
        #expect(LampWritingChatLink.target(of: "https://example.com/draft.md#L3") == nil)
        #expect(LampWritingChatLink.target(of: "mailto:someone@example.com") == nil)
        #expect(LampWritingChatLink.target(of: "file://otherhost/Users/x/draft.md") == nil)
        #expect(LampWritingChatLink.target(of: "") == nil)
        #expect(LampWritingChatLink.target(of: "#L3") == nil)
    }

    @Test func aLabelThatIsTheFileOrOnlyALineIsRedrawn() {
        let label = { (text: String) in
            LampWritingChatLink.label(text, document: "draft.md", tabName: "Main Prose")
        }
        #expect(label("draft.md") == .documentName("Main Prose"))
        #expect(label("draft.md:36") == .documentName("Main Prose"))
        #expect(label("draft.md#L36") == .documentName("Main Prose"))
        for line in ["L36", "L134–136", "L134-136", "L134-L136", "line 36", "Lines 36–40", "ll. 3-4"] {
            #expect(label(line) == .place(in: "Main Prose"), "\(line)")
        }
        // Anything that says more is left as the agent wrote it.
        #expect(label("L36 of the outline") == .asWritten)
        #expect(label("the 72-elders legend") == .asWritten)
        #expect(label("draft") == .asWritten)
        #expect(LampWritingChatLink.label("outline.md", document: "notes/outline.md", tabName: "Outline")
            == .documentName("Outline"))
    }

    @Test func linesBecomeARangeOfTheText() {
        let text = "one\ntwo\r\nthree\rfour"
        let range = { (lines: ClosedRange<Int>) in LampWritingChatLink.range(ofLines: lines, in: text) }
        let word = { (r: NSRange?) in r.map { (text as NSString).substring(with: $0) } }
        #expect(word(range(1...1)) == "one")
        #expect(word(range(2...2)) == "two")
        #expect(word(range(3...3)) == "three")
        #expect(word(range(4...4)) == "four")
        #expect(word(range(2...3)) == "two\r\nthree")
        #expect(word(range(3...9)) == "three\rfour")
        #expect(range(0...1) == nil)
        #expect(range(5...5) == nil)
        // Counted in UTF-16, as the editors count.
        let wide = "😀 a\nb"
        #expect(LampWritingChatLink.range(ofLines: 2...2, in: wide) == NSRange(location: 5, length: 1))
        #expect(LampWritingChatLink.range(ofLines: 1...1, in: "last\n") == NSRange(location: 0, length: 4))
        #expect(LampWritingChatLink.range(ofLines: 2...2, in: "last\n") == NSRange(location: 5, length: 0))
    }
}
