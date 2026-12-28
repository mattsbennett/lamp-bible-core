import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// A book's front matter as an outline (0108): the entry's title and the
/// section it opens, the sections above, below and beside one, each id
/// compared by its bytes.
struct LampCommentaryFrontMatterContentsTests {
    private static func made(
        _ id: String, parent: String? = nil, title: String? = nil, depth: Int = 0
    ) -> LampCommentaryFrontMatterSection {
        LampCommentaryFrontMatterSection(
            moduleID: "M", bookNumber: 43, sectionID: id, parentSectionID: parent,
            title: title ?? id, depth: depth, orderIndex: 0
        )
    }

    /// intro > (author > date), then appendix: in the reader's order, a
    /// parent before its children.
    private static let outline = LampCommentaryFrontMatterContents(sections: [
        made("intro", title: "Introduction"),
        made("author", parent: "intro", depth: 1),
        made("date", parent: "author", depth: 2),
        made("appendix", title: "Appendix"),
    ])

    @Test func theEntryNamesTheOnlyTopSectionOrAList() {
        let none = LampCommentaryFrontMatterContents(sections: [])
        #expect(none.entryTitle == nil)
        #expect(none.entrySectionID == nil)
        #expect(none.topSections.isEmpty)

        let one = LampCommentaryFrontMatterContents(sections: [
            Self.made("intro", title: "Introduction"), Self.made("author", parent: "intro", depth: 1),
        ])
        #expect(one.entryTitle == "Introduction")
        #expect(one.entrySectionID == "intro")

        #expect(Self.outline.topSections.map(\.sectionID) == ["intro", "appendix"])
        #expect(Self.outline.entryTitle == "Front Matter")
        #expect(Self.outline.entrySectionID == nil)
    }

    /// A section whose parent is not among these sections is at the top,
    /// whether the module lacks it or it is filed in another book.
    @Test func aSectionUnderOneNotHereIsAtTheTop() {
        let contents = LampCommentaryFrontMatterContents(sections: [
            Self.made("intro", title: "Introduction"),
            Self.made("orphan", parent: "elsewhere", title: "Orphan"),
        ])
        #expect(contents.topSections.map(\.sectionID) == ["intro", "orphan"])
        #expect(contents.entryTitle == "Front Matter")
        #expect(contents.entrySectionID == nil)
        let alone = LampCommentaryFrontMatterContents(sections: [Self.made("orphan", parent: "elsewhere", title: "Orphan")])
        #expect(alone.entrySectionID == "orphan")
    }

    /// Two rows of one id are two rows: the second, under the first, sits
    /// below the first's parent too.
    @Test func aRowUnderAnotherOfItsIDIsNotALoop() {
        let contents = LampCommentaryFrontMatterContents(sections: [
            Self.made("root"),
            Self.made("dup", parent: "root", title: "First dup", depth: 1),
            Self.made("dup", parent: "dup", title: "Second dup", depth: 2),
        ])
        #expect(contents.below("root").map(\.title) == ["First dup", "Second dup"])
        #expect(contents.ancestors(of: "dup").map(\.sectionID) == ["root"])
    }

    @Test func ancestorsComeOutermostFirst() {
        #expect(Self.outline.ancestors(of: "date").map(\.sectionID) == ["intro", "author"])
        #expect(Self.outline.ancestors(of: "intro").isEmpty)
        #expect(Self.outline.ancestors(of: "missing").isEmpty)
    }

    /// A chain that comes back on itself ends before the section it would
    /// repeat, and one naming a section not here ends there.
    ///
    /// The limit is for a walk that never ends. It counts the wait for a
    /// turn too, which is over a minute in a full run on Linux.
    @Test(.timeLimit(.minutes(10)))
    func aParentChainThatLoopsOrBreaksEnds() {
        let looped = LampCommentaryFrontMatterContents(sections: [
            Self.made("a", parent: "c"), Self.made("b", parent: "a"), Self.made("c", parent: "b"),
        ])
        #expect(looped.ancestors(of: "a").map(\.sectionID) == ["b", "c"])
        #expect(looped.ancestors(of: "b").map(\.sectionID) == ["c", "a"])
        #expect(looped.topSections.isEmpty)
        #expect(looped.below("a").map(\.sectionID) == ["b", "c"])

        let selfParent = LampCommentaryFrontMatterContents(sections: [Self.made("a", parent: "a")])
        #expect(selfParent.ancestors(of: "a").isEmpty)
        #expect(selfParent.below("a").isEmpty)

        let broken = LampCommentaryFrontMatterContents(sections: [
            Self.made("a", parent: "gone"), Self.made("b", parent: "a"),
        ])
        #expect(broken.ancestors(of: "b").map(\.sectionID) == ["a"])
    }

    @Test func belowGivesEveryNestedSectionInOrder() {
        #expect(Self.outline.below(nil).map(\.sectionID) == ["intro", "author", "date", "appendix"])
        #expect(Self.outline.below("intro").map(\.sectionID) == ["author", "date"])
        #expect(Self.outline.below("author").map(\.sectionID) == ["date"])
        #expect(Self.outline.below("date").isEmpty)
        #expect(Self.outline.below("missing").isEmpty)
    }

    @Test func neighboursAreTheReadersOrder() {
        let first = Self.outline.neighbours(of: "intro")
        #expect(first.previous == nil)
        #expect(first.next?.sectionID == "author")
        let middle = Self.outline.neighbours(of: "date")
        #expect(middle.previous?.sectionID == "author")
        #expect(middle.next?.sectionID == "appendix")
        let last = Self.outline.neighbours(of: "appendix")
        #expect(last.previous?.sectionID == "date")
        #expect(last.next == nil)
        let missing = Self.outline.neighbours(of: "missing")
        #expect(missing.previous == nil && missing.next == nil)
    }

    /// Composed `é` and `e` with a combining accent are two sections, as the
    /// compiler and SQLite hold them; of an id given twice, the first is
    /// found.
    @Test func idsAreComparedByTheirBytes() {
        let composed = "\u{E9}"
        let decomposed = "e\u{301}"
        #expect(composed == decomposed, "Swift's String equality no longer merges them, so this test holds less")
        let contents = LampCommentaryFrontMatterContents(sections: [
            Self.made(composed, title: "Composed"),
            Self.made(decomposed, title: "Decomposed"),
            Self.made("child", parent: decomposed, depth: 1),
            Self.made("child", title: "Second child"),
        ])
        #expect(contents.section(composed)?.title == "Composed")
        #expect(contents.section(decomposed)?.title == "Decomposed")
        #expect(contents.below(composed).isEmpty)
        #expect(contents.below(decomposed).map(\.title) == ["child"])
        #expect(contents.ancestors(of: "child").map(\.title) == ["Decomposed"])
        #expect(contents.neighbours(of: decomposed).previous?.title == "Composed")
        #expect(contents.section("child")?.title == "child")
        #expect(contents.neighbours(of: "child").next?.title == "Second child")
    }
}
