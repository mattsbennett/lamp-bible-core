import Foundation
import Testing
@testable import LampModuleKit

/// A commentary panel following the reader moves the reader to the row it
/// lands on, but only among the verses the reader has loaded:
/// `readerOpens`, the rule for a tap on a link, can send it to a verse the
/// reader hasn't loaded or outside its chapter. The three cases are the
/// phone's Codex's.
struct LampVersificationReaderVerseTests {
    private let english = LampVersification.standard(.english)
    private let original = LampVersification.standard(.original)
    private let septuagint = LampVersification.standard(.septuagint)
    private let russianCanonical = LampVersification.standard(.russianCanonical)
    private let russianOrthodox = LampVersification.standard(.russianOrthodox)

    private func ref(_ book: Int, _ chapter: Int, _ verse: Int) -> Int {
        book * 1_000_000 + chapter * 1_000 + verse
    }

    /// The verses from `first` through `last` of `source`, as a reader that
    /// has loaded that passage would answer.
    private func passage(_ first: Int, _ last: Int, in source: LampVersification) -> (Int) -> Bool {
        let verses = Set(source.verses(from: first, through: last))
        return { verses.contains($0) }
    }

    private func chapter(_ book: Int, _ chapter: Int, in source: LampVersification) -> (Int) -> Bool {
        passage(ref(book, chapter, 0), ref(book, chapter, 999), in: source)
    }

    /// The English Isaiah 63:19 is the Russian 63:19 and 64:1. A reader on
    /// the Russian Isaiah 64 has the panel show the English 63 and 64, and a
    /// row on 63:19 lands on the 64:1 it has loaded, where `readerOpens`
    /// sends it to 63:19.
    @Test func landsOnTheCounterpartTheReaderHasLoaded() {
        for russian in [russianCanonical, russianOrthodox] {
            #expect(english.counterparts(of: ref(23, 63, 19), in: russian)
                == [ref(23, 63, 19), ref(23, 64, 1)])
            #expect(LampVersification.englishChapters(covering: 64, of: 23, in: russian).map(\.chapter)
                == [63, 64])
            #expect(LampVersification.readerOpens(ref(23, 63, 19), in: russian, holds: { _ in true })?.start
                == ref(23, 63, 19))
            #expect(LampVersification.readerVerse(forEnglish: ref(23, 63, 19), in: russian,
                loaded: chapter(23, 64, in: russian)) == ref(23, 64, 1))
            #expect(LampVersification.readerVerse(forEnglish: ref(23, 63, 19), in: russian,
                loaded: chapter(23, 63, in: russian)) == ref(23, 63, 19))
        }
    }

    /// A reading plan loads Romans 14:1–23 in a text that puts the English
    /// 16:25–27 at 14:24–26, as the WEB and the Russian Orthodox scheme do.
    /// The panel shows the English Romans 16, and a row on 16:25 would open
    /// 14:24, which isn't loaded: the reader stays where it is.
    @Test func staysWhereTheCounterpartIsNotLoaded() {
        let web = english.departing(by: ["ROM 14:24-26 = ROM 16:25-27"])
        for source in [web, russianOrthodox] {
            let plan = passage(ref(45, 14, 1), ref(45, 14, 23), in: source)
            #expect(LampVersification.englishChapters(covering: 14, of: 45, in: source).map(\.chapter)
                .contains(16))
            #expect(LampVersification.readerOpens(ref(45, 16, 25), in: source, holds: { _ in true })?.start
                == ref(45, 14, 24))
            #expect(LampVersification.readerVerse(forEnglish: ref(45, 16, 25), in: source, loaded: plan) == nil)
            #expect(LampVersification.readerVerse(forEnglish: ref(45, 16, 25), through: ref(45, 16, 27),
                in: source, loaded: plan) == nil)
            #expect(LampVersification.readerVerse(forEnglish: ref(45, 14, 5), in: source, loaded: plan)
                == ref(45, 14, 5))
            // The whole chapter loaded, 16:25 is its 14:24.
            #expect(LampVersification.readerVerse(forEnglish: ref(45, 16, 25), in: source,
                loaded: chapter(45, 14, in: source)) == ref(45, 14, 24))
        }
    }

    /// A ranged note on the English Joel 2:18–32 beside the Septuagint's
    /// Joel 3, which is the English 2:28–32: it starts outside the reader's
    /// chapter, and lands on the first of its verses in it.
    @Test func walksARangedNoteIntoTheReadersChapter() {
        let joel3 = chapter(29, 3, in: septuagint)
        #expect(LampVersification.readerOpens(ref(29, 2, 18), through: ref(29, 2, 32), in: septuagint,
            holds: { _ in true })?.start == ref(29, 2, 18))
        #expect(LampVersification.readerVerse(forEnglish: ref(29, 2, 18), through: ref(29, 2, 32),
            in: septuagint, loaded: joel3) == ref(29, 3, 1))
        #expect(LampVersification.readerVerse(forEnglish: ref(29, 2, 18), through: ref(29, 2, 27),
            in: septuagint, loaded: joel3) == nil)
    }

    /// English, or a numbering the same as English, is the row's first
    /// verse the reader has loaded.
    @Test func readsTheEnglishNumberingAsItIs() {
        for source in [english, english.departing(by: [])] {
            let loaded = passage(ref(43, 3, 5), ref(43, 3, 21), in: source)
            #expect(LampVersification.readerVerse(forEnglish: ref(43, 3, 16), in: source, loaded: loaded)
                == ref(43, 3, 16))
            #expect(LampVersification.readerVerse(forEnglish: ref(43, 3, 1), through: ref(43, 3, 10),
                in: source, loaded: loaded) == ref(43, 3, 5))
            #expect(LampVersification.readerVerse(forEnglish: ref(43, 3, 1), through: ref(43, 3, 4),
                in: source, loaded: loaded) == nil)
            #expect(LampVersification.readerVerse(forEnglish: ref(43, 3, 4), in: source, loaded: loaded) == nil)
        }
    }

    /// Nothing loaded is nowhere to move, in any numbering.
    @Test func givesNothingWhereNothingIsLoaded() {
        for source in [english, original, septuagint, russianOrthodox] {
            #expect(LampVersification.readerVerse(forEnglish: ref(19, 51, 1), through: ref(19, 51, 19),
                in: source, loaded: { _ in false }) == nil)
            #expect(LampVersification.readerVerse(forEnglish: ref(23, 63, 19), in: source,
                loaded: { _ in false }) == nil)
        }
    }

    /// The English Isaiah 64:1 opens nothing in the original, which makes it
    /// the end of 63:19; a row on 64:1–2 lands on the original's 64:1, the
    /// English 64:2.
    @Test func passesOverAVerseWithNoCounterpart() {
        #expect(english.counterparts(of: ref(23, 64, 1), in: original).isEmpty)
        #expect(LampVersification.readerVerse(forEnglish: ref(23, 64, 1), through: ref(23, 64, 2),
            in: original, loaded: { _ in true }) == ref(23, 64, 1))
        #expect(LampVersification.readerVerse(forEnglish: ref(23, 64, 1), in: original,
            loaded: { _ in true }) == nil)
    }

    /// A verse 0 counts only where the reader keeps that row: the English
    /// Psalm 147:12 is the Septuagint's 147:0, its title, and its 147:1.
    @Test func countsATitleOnlyWhereTheReaderKeepsIt() {
        #expect(english.counterparts(of: ref(19, 147, 12), in: septuagint)
            == [ref(19, 147, 0), ref(19, 147, 1)])
        #expect(LampVersification.readerVerse(forEnglish: ref(19, 147, 12), in: septuagint,
            loaded: { _ in true }) == ref(19, 147, 0))
        let noTitles: (Int) -> Bool = { $0 % 1_000 != 0 }
        #expect(LampVersification.readerVerse(forEnglish: ref(19, 147, 12), in: septuagint,
            loaded: noTitles) == ref(19, 147, 1))
    }

    /// A malformed end, such as an old commentary row's `ev` read as any
    /// integer, walks only the books the scheme holds, not every number up
    /// to it. Found by Codex.
    @Test(.timeLimit(.minutes(1))) func amalformedEndWalksOnlyTheSchemesBooks() {
        let far = 4_000_000_000_000_000
        let tail = english.verses(from: ref(66, 22, 20), through: far)
        #expect(Array(tail.prefix(2)) == [ref(66, 22, 20), ref(66, 22, 21)])
        #expect(tail.count < 100_000 && tail.allSatisfy { english.has($0) })
    }

    /// An end in another book than the start is the row's start alone.
    /// Found by the phone's Codex.
    @Test func anEndInAnotherBookIsTheStartAlone() {
        let far = 4_000_000_000_000_000
        #expect(LampVersification.readerVerse(forEnglish: ref(1, 1, 1), through: far,
            in: russianOrthodox, loaded: { $0 == ref(1, 1, 2) }) == nil)
        #expect(LampVersification.readerVerse(forEnglish: ref(1, 1, 1), through: ref(2, 1, 1),
            in: russianOrthodox, loaded: { $0 == ref(1, 1, 1) }) == ref(1, 1, 1))
        #expect(LampVersification.readerVerse(forEnglish: ref(1, 1, 1), through: ref(1, 1, 3),
            in: russianOrthodox, loaded: { $0 == ref(1, 1, 2) }) == ref(1, 1, 2))
    }

    /// A row filed on a chapter's head, a verse 0 English does not title,
    /// is read from the chapter's first verse.
    @Test func achaptersHeadIsItsFirstVerse() {
        #expect(!english.has(ref(1, 1, 0)))
        #expect(LampVersification.readerVerse(forEnglish: ref(1, 1, 0), in: english,
            loaded: { $0 == ref(1, 1, 1) }) == ref(1, 1, 1))
        #expect(LampVersification.readerVerse(forEnglish: ref(1, 1, 0), in: russianOrthodox,
            loaded: { $0 == ref(1, 1, 1) }) == ref(1, 1, 1))
    }

    /// A title the reader keeps only as a heading lands on its chapter's
    /// verse 1, as `readerOpens` opens it.
    @Test func atitleKeptAsAHeadingLandsOnVerseOne() {
        // English Psalm 3's title is its 3:0; a Septuagint reader keeping
        // titles only as headings has no 3:0 row, and lands on 3:1.
        let headingOnly: (Int) -> Bool = { $0 % 1_000 != 0 }
        #expect(english.has(ref(19, 3, 0)))
        #expect(LampVersification.readerVerse(forEnglish: ref(19, 147, 12), in: septuagint,
            loaded: { $0 == ref(19, 147, 1) }) == ref(19, 147, 1))
        // A scheme departing from English elsewhere keeps English's Psalm 3
        // title as its only counterpart, 3:0, so only the fallback reaches 3:1.
        let departed = english.departing(by: ["ROM 14:24-26 = ROM 16:25-27"])
        #expect(english.counterparts(of: ref(19, 3, 0), in: departed) == [ref(19, 3, 0)])
        #expect(LampVersification.readerVerse(forEnglish: ref(19, 3, 0), in: departed,
            loaded: headingOnly) == ref(19, 3, 1))
    }

    /// A title the reader keeps as a verse but a reading left out stays
    /// left out: the row does not fall to verse 1. Found by the phone's
    /// Codex (a plan reading from a psalm's verse 1 in a translation that
    /// stores titles as verse 0).
    @Test func atitleAReadingLeftOutIsNotTakenForAHeading() {
        let departed = english.departing(by: ["ROM 14:24-26 = ROM 16:25-27"])
        let readingFromVerse1: (Int) -> Bool = { $0 % 1_000 != 0 }
        #expect(LampVersification.readerVerse(forEnglish: ref(19, 3, 0), in: departed,
            loaded: readingFromVerse1, holds: { _ in true }) == nil)
        #expect(LampVersification.readerVerse(forEnglish: ref(19, 3, 0), in: departed,
            loaded: readingFromVerse1, holds: { _ in false }) == ref(19, 3, 1))
        #expect(LampVersification.readerVerse(forEnglish: ref(19, 3, 0), in: departed,
            loaded: readingFromVerse1) == ref(19, 3, 1))
    }
}
