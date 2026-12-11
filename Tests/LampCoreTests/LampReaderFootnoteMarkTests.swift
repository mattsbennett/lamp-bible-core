import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// A translation marks its notes at code-point offsets in a verse, and the
/// reader draws that verse in one text view, broken into its lines
/// (`LampReaderVerseLayout`). Putting each marker at the right place, in UTF-16,
/// is counting that is easy to get wrong by one.
struct LampReaderFootnoteMarkTests {
    private let verse = "In the beginning God created the heavens and the earth."

    private func placed(_ text: String, markedAt offsets: [Int], lines: [LampVerseLine]? = nil) -> [LampReaderFootnoteMarks.Insertion] {
        LampReaderVerseLayout(
            offsets: LampVerseOffsets(text), poetry: lines.map { LampVersePoetry(indent: 1, lines: $0) },
            footnoteOffsets: offsets
        ).insertions()
    }

    /// "God created …" as a second line, after the space at 16.
    private let lines = [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: 17, indent: 1)]

    @Test func marksTheWholeVerseFurthestFirst() {
        let found = placed(verse, markedAt: [3, 21])
        #expect(found.map(\.index) == [1, 0], "the later marker is inserted first")
        #expect(found.map(\.location) == [21, 3])
    }

    /// Inserting from the back is the whole point: done in the other order,
    /// the second marker would land a character late.
    @Test func everyLocationStillHoldsAfterTheOneBeforeIt() {
        let found = placed(verse, markedAt: [3, 21])
        let result = NSMutableAttributedString(string: verse)
        for insertion in found {
            result.insert(NSAttributedString(string: "·"), at: insertion.location)
        }
        // Offset 3 is the "t" of "the" and 21 the "c" of "created": a marker
        // goes before the character its note is about.
        #expect(result.string == "In ·the beginning God ·created the heavens and the earth.")
    }

    /// A verse drawn in lines is one string: each marker stays where it is
    /// in it, counted from the verse's start, whichever line holds it.
    @Test func keepsEachMarkerWhereItIsAmongTheLines() {
        #expect(placed(verse, markedAt: [3, 21], lines: lines).map(\.location) == [21, 3])
    }

    /// Offsets count characters and a text view counts UTF-16 units, which part
    /// company at the first word that isn't plain ASCII.
    @Test func countsCharactersWhereTheTextViewCountsUnits() {
        let accented = "Sí, Yahweh 𝕲 said"        // 𝕲 is two UTF-16 units
        let afterTheSymbol = placed(accented, markedAt: [13])
        #expect(afterTheSymbol.first?.location == 14, "the symbol counts twice in a text view")

        let result = NSMutableAttributedString(string: accented)
        for insertion in afterTheSymbol {
            result.insert(NSAttributedString(string: "a"), at: insertion.location)
        }
        #expect(result.string == "Sí, Yahweh 𝕲 asaid")
    }

    @Test func marksTheVeryStartAndTheVeryEnd() {
        let found = placed(verse, markedAt: [0, verse.count - 1])
        #expect(found.map(\.location) == [verse.count - 1, 0])
    }

    /// The BSB marks many notes after a verse's last character, one past it.
    /// Those were once dropped as falling outside the text, so the note
    /// never showed; in lines, it goes on the last.
    @Test func marksANoteAfterTheVersesLastCharacter() {
        #expect(placed(verse, markedAt: [verse.count]).map(\.location) == [verse.count])
        #expect(placed(verse, markedAt: [verse.count], lines: lines).map(\.location) == [verse.count])
    }

    /// A note at the boundary between two lines belongs to the line before,
    /// at the end of its words, ahead of the space the break is drawn on
    /// (core's rule, 0090, which amends the reader's own of 0098).
    @Test func keepsANoteAtALineStartOnTheLineBefore() {
        #expect(placed(verse, markedAt: [17], lines: lines).map(\.location) == [16])
        #expect(placed(verse, markedAt: [17]).map(\.location) == [17], "with no lines, before its word")
    }

    @Test func leavesOutWhatTheTextDoesNotHold() {
        #expect(placed(verse, markedAt: [-1, 9_999]).isEmpty)
        #expect(placed(verse, markedAt: [-1, 9_999], lines: lines).isEmpty)
    }
}
