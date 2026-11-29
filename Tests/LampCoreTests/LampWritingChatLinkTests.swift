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
        #expect(LampWritingChatLink.target(of: "./draft.md#L36") == .init(path: "draft.md", lines: 36...36))
        #expect(LampWritingChatLink.target(of: "draft.md:134%E2%80%93136") == .init(path: "draft.md", lines: 134...136))
        #expect(LampWritingChatLink.target(of: "draft.md#L134%E2%80%93L136") == .init(path: "draft.md", lines: 134...136))
        #expect(LampWritingChatLink.target(of: "draft.md#L36-L40C2") == .init(path: "draft.md", lines: 36...40))
        #expect(LampWritingChatLink.target(of: "draft.md#L36C1-L40C2") == .init(path: "draft.md", lines: 36...40))
    }

    @Test func whatNamesNoFileIsNoTarget() {
        #expect(LampWritingChatLink.target(of: "https://example.com/draft.md#L3") == nil)
        #expect(LampWritingChatLink.target(of: "mailto:someone@example.com") == nil)
        #expect(LampWritingChatLink.target(of: "file://otherhost/Users/x/draft.md") == nil)
        #expect(LampWritingChatLink.target(of: "") == nil)
        #expect(LampWritingChatLink.target(of: "#L3") == nil)
        #expect(LampWritingChatLink.target(of: "tel:5551234") == nil)
        #expect(LampWritingChatLink.target(of: "Makefile:12") == nil)
        #expect(LampWritingChatLink.target(of: "//Users/someone/w/draft.md#L36") == nil)
        #expect(LampWritingChatLink.target(of: "//example.com/help") == nil)
        #expect(LampWritingChatLink.target(of: "com.example.notes://entry/1") == nil)
        #expect(LampWritingChatLink.target(of: "com.example.notes:/entry/42") == nil)
        #expect(LampWritingChatLink.target(of: "%2FUsers/someone/w/draft.md#L36") == nil)
        #expect(LampWritingChatLink.target(of: ".//Volumes/Lamp/w-1/draft.md#L36") == nil)
    }

    /// An encoded `:` or `#` is part of the file's name, not a line.
    @Test func anEncodedColonIsPartOfTheName() {
        #expect(LampWritingChatLink.target(of: "file:///w/draft.md%3A36") == .init(path: "/w/draft.md:36", lines: nil))
        #expect(LampWritingChatLink.target(of: "draft.md%3A36") == .init(path: "draft.md:36", lines: nil))
        #expect(LampWritingChatLink.target(of: "my%20notes.md:4") == .init(path: "my notes.md", lines: 4...4))
        #expect(LampWritingChatLink.target(of: "file:///w/my%20notes.md#L4") == .init(path: "/w/my notes.md", lines: 4...4))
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

    /// A place is found by its words, at the copy nearest the cited line,
    /// so a reply about lines that have since moved still lands; and by the
    /// line when there are no words.
    @Test func aPlaceIsFoundByItsWordsNearTheCitedLine() {
        let text = "Intro.\nThe 72-elders legend says one thing.\nMiddle.\nThe 72-elders legend again.\nEnd."
        let at = { (words: String?, lines: ClosedRange<Int>?) -> String? in
            LampWritingChatLink.place(words: words, lines: lines, in: text)
                .map { (text as NSString).substring(with: $0) }
        }
        let second = LampWritingChatLink.place(words: "the 72-elders legend", lines: 4...4, in: text)
        #expect(second?.location == (text as NSString).range(of: "The 72-elders legend again").location)
        let first = LampWritingChatLink.place(words: "*The 72‑elders legend*", lines: 1...1, in: text)
        #expect(first == nil || first?.location != second?.location)
        #expect(at("“The 72-elders legend…”", 2...2) == "The 72-elders legend")
        // On the cited line beats closer to its start: line 2's own copy, not line 1's.
        let promise = "The promise.\nA long introduction that eventually repeats the promise."
        let onLine = LampWritingChatLink.place(words: "the promise", lines: 2...2, in: promise)
        #expect(onLine?.location == (promise as NSString).range(of: "the promise", options: .backwards).location)
        // The lines moved since: three lines were added above.
        let moved = "A\nB\nC\n" + text
        let found = LampWritingChatLink.place(words: "legend again", lines: 4...4, in: moved)
        #expect(found.map { (moved as NSString).substring(with: $0) } == "legend again")
        // A copy that starts inside the last one is still found.
        let amen = "Amen\nAmen Amen"
        let overlap = LampWritingChatLink.place(words: "Amen Amen", lines: 2...2, in: amen)
        #expect(overlap?.location == 5)
        // A soft wrap in the Markdown is a space on the page.
        let wrapped = "A\nB\nC\nD\nThe new covenant\nbegins here."
        let soft = LampWritingChatLink.place(words: "The new covenant begins here", lines: 2...2, in: wrapped)
        #expect(soft.map { (wrapped as NSString).substring(with: $0) } == "The new covenant\nbegins here")
        // No words: the line as the text now stands.
        #expect(at("L3", 3...3) == "Middle.")
        #expect(at(nil, 3...3) == "Middle.")
        #expect(at("nowhere to be found", 3...3) == "Middle.")
        #expect(at("nowhere to be found", nil) == nil)
    }

    /// The phone holds no workspace, so it knows the writing's documents
    /// by the layout of the Mac's path alone.
    @Test func aWritingsDocumentIsKnownByTheMacsLayout() throws {
        let draft = try #require(LampWritingChatLink.target(of: "file://\(workspace.replacingOccurrences(of: " ", with: "%20"))/draft.md#L3"))
        #expect(LampWritingChatLink.writingDocument(of: draft) == "draft.md")
        let outline = try #require(LampWritingChatLink.target(of: workspace + "/outline.md:4"))
        #expect(LampWritingChatLink.writingDocument(of: outline) == "outline.md")
        // Relative, as the agent is told to write it: the workspace's.
        let relative = try #require(LampWritingChatLink.target(of: "draft.md#L36"))
        #expect(LampWritingChatLink.writingDocument(of: relative) == "draft.md")
        let text = try #require(LampWritingChatLink.target(of: "notes.text"))
        #expect(LampWritingChatLink.writingDocument(of: text) == "notes.text")
        for elsewhere in [workspace + "/context/a.md", workspace + "/.lamp/editor.md", workspace + "/picture.png",
                          workspace + "/.notes.md", workspace + "/context/deep/b.md",
                          workspace.replacingOccurrences(of: "/Writing/", with: "/Reader/") + "/draft.md",
                          "/Users/someone/elsewhere/draft.md", "context/a.md", "../w-2/draft.md", ".notes.md", "picture.png"] {
            let target = try #require(LampWritingChatLink.target(of: elsewhere))
            #expect(LampWritingChatLink.writingDocument(of: target) == nil, "\(elsewhere)")
        }
        #expect(LampWritingChatLink.tabName(of: "draft.md") == "Main Prose")
        #expect(LampWritingChatLink.tabName(of: "deck-format.md") == "Deck Format")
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
