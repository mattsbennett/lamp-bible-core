import Foundation
import Testing
@testable import LampModuleKit

/// Translations number some verses differently: a psalm's title is verse 1 in
/// the Hebrew and unnumbered in English, Joel and Malachi divide their
/// chapters differently, the Vulgate joins Psalms 9 and 10. Reading two
/// translations side by side has to pair the same verse, whatever each
/// numbers it.
struct LampVersificationTests {
    private func ref(_ book: Int, _ chapter: Int, _ verse: Int) -> Int {
        book * 1_000_000 + chapter * 1_000 + verse
    }

    private let english = LampVersification.standard(.english)
    private let original = LampVersification.standard(.original)
    private let vulgate = LampVersification.standard(.vulgate)

    @Test func numbersAPsalmsVersesAfterItsTitle() {
        // English Psalm 3:1 is the Hebrew's 3:2: the title is the Hebrew's 3:1.
        #expect(english.opens(ref(19, 3, 1), in: original) == ref(19, 3, 2))
        #expect(original.opens(ref(19, 3, 9), in: english) == ref(19, 3, 8))
    }

    /// A psalm's title is one verse in an English-numbered text and two in
    /// the Septuagint, so it is the case a single answer cannot carry.
    ///
    /// The English scheme's own file says it numbers titles verse 0 — "many
    /// of the subscripts that are part of verses 1,2 in the original text end
    /// up as verse #0 in English translations" — and maps Psalm 51:0 to both
    /// the original's 51:1 and 51:2. Before `counterparts`, only the first
    /// survived: a Hebrew word standing in "when Nathan the prophet came to
    /// him" was crossed against "To the choirmaster, a psalm of David", which
    /// is the wrong half of the title rather than a missing verse.
    @Test func givesBothHalvesOfAPsalmsTitle() {
        let septuagint = LampVersification.standard(.septuagint)
        #expect(english.counterparts(of: ref(19, 51, 0), in: septuagint)
            == [ref(19, 50, 1), ref(19, 50, 2)])
        // The verses after it are unmoved, and still one apiece.
        #expect(english.counterparts(of: ref(19, 51, 1), in: septuagint) == [ref(19, 50, 3)])
        #expect(english.opens(ref(19, 51, 1), in: septuagint) == ref(19, 50, 3))
        // A title the Septuagint numbers as one verse stays one.
        #expect(english.counterparts(of: ref(19, 3, 0), in: septuagint) == [ref(19, 3, 1)])
        // `opens` is the lossy question, and says so by answering with one.
        #expect(english.opens(ref(19, 51, 0), in: septuagint) == ref(19, 50, 1))
        // An ordinary verse is one counterpart, never an empty list.
        #expect(english.counterparts(of: ref(43, 3, 16), in: septuagint) == [ref(43, 3, 16)])
    }

    @Test func dividesJoelAndMalachiAsEachSchemeDoes() {
        #expect(english.opens(ref(29, 2, 28), in: original) == ref(29, 3, 1))
        #expect(english.opens(ref(29, 3, 1), in: original) == ref(29, 4, 1))
        #expect(english.opens(ref(39, 4, 1), in: original) == ref(39, 3, 19))
        #expect(original.opens(ref(39, 3, 24), in: english) == ref(39, 4, 6))
    }

    /// The Vulgate joins Psalms 9 and 10, so its 9:22 is the Hebrew's 10:1,
    /// and a verse whose number the Vulgate gives to something else has to
    /// come back as that, not as itself.
    @Test func followsTheVulgateThroughAPsalmItJoins() {
        #expect(english.opens(ref(19, 10, 1), in: vulgate) == ref(19, 9, 22))
        #expect(english.opens(ref(19, 10, 18), in: vulgate) == ref(19, 9, 39))
        #expect(vulgate.opens(ref(19, 9, 23), in: english) == ref(19, 10, 2))
    }

    @Test func leavesAVerseEveryoneNumbersAlikeAsItIs() {
        let john316 = ref(43, 3, 16)
        for scheme in LampVersification.Scheme.allCases {
            #expect(english.opens(john316, in: .standard(scheme)) == john316)
        }
    }

    /// The WEB ends Romans 14 with the doxology the English scheme numbers
    /// 16:25-27, and says so as a departure from the English scheme.
    /// A translation's own line replaces its scheme's for the verse it
    /// names, rather than standing beside it.
    ///
    /// Found by `5b` while mapping new translations. While `convert` read a
    /// map that kept the first pair for a verse, prepending the departures
    /// was enough to make them win. `counterparts` keeps every pair, so the
    /// scheme's own line for the same verse answered as well, and the verse
    /// came back with two counterparts where it has one.
    @Test func aDepartureReplacesTheSchemesOwnLine() {
        // The English scheme maps Jonah 2:1-10 to the original's 2:2-11. A
        // text that numbers its Jonah 2:1 as the original's 2:1 says so.
        let plain = english.counterparts(of: ref(32, 2, 1), in: original)
        #expect(plain == [ref(32, 2, 2)], "the scheme's own line")
        let departing = english.departing(by: ["JON 2:1 = JON 2:1"])
        #expect(departing.counterparts(of: ref(32, 2, 1), in: original) == [ref(32, 2, 1)],
            "its own line, and only its own")
        // Verses it says nothing about keep the scheme's mapping.
        #expect(departing.counterparts(of: ref(32, 2, 5), in: original)
            == english.counterparts(of: ref(32, 2, 5), in: original))
    }

    @Test func takesATranslationsOwnDepartures() {
        let web = english.departing(by: ["ROM 14:24-26 = ROM 16:25-27"])
        #expect(web.opens(ref(45, 14, 24), in: english) == ref(45, 16, 25))
        #expect(english.opens(ref(45, 16, 27), in: web) == ref(45, 14, 26))
        #expect(web.opens(ref(45, 14, 23), in: english) == ref(45, 14, 23))
    }

    /// A lexicon keyed to the Hebrew's numbering cites verses English numbers
    /// differently, and some it miscites outright; a builder mapping them in
    /// has to tell the two apart and find a whole chapter's end.
    @Test func tellsAVerseASchemeNumbersFromOneItDoesNot() {
        #expect(original.numbers(ref(4, 17, 27)))
        #expect(!english.numbers(ref(4, 17, 27)))
        #expect(original.opens(ref(4, 17, 27), in: english) == ref(4, 17, 12))
        #expect(!original.numbers(ref(5, 42, 1)), "Deuteronomy has 34 chapters")
        #expect(!original.numbers(ref(5, 20, 22)), "Deuteronomy 20 has 20 verses")
        #expect(!original.numbers(ref(19, 3, 0)))
        #expect(original.lastVerse(ofChapterOf: ref(19, 119, 1)) == 176)
        #expect(original.lastVerse(ofChapterOf: ref(29, 4, 1)) == 21)
        #expect(english.lastVerse(ofChapterOf: ref(29, 4, 1)) == nil)
    }

    @Test func readsEverySchemeSILPublishes() {
        for scheme in LampVersification.Scheme.allCases {
            let counts = LampVersification.standard(scheme).verseCounts
            #expect(counts[1]?[1] == 31, "Genesis 1 in \(scheme)")
            // The Septuagint numbers Nehemiah as the end of Ezra.
            let missing = (1...66).filter { counts[$0] == nil }
            #expect(missing == (scheme == .septuagint ? [16] : []), "books Lamp numbers, in \(scheme)")
        }
        #expect(english.verseCounts[29]?.count == 3)
        #expect(original.verseCounts[29]?.count == 4)
    }

    @Test func recognisesASchemeFromItsChapterLengths() {
        let hebrewJoel: [Int: [Int: Int]] = [29: [1: 20, 2: 27, 3: 5, 4: 21], 19: [3: 9]]
        #expect(LampVersification.likeliestScheme(forVerseCounts: hebrewJoel) == .original)
        let englishJoel: [Int: [Int: Int]] = [29: [1: 20, 2: 32, 3: 21], 19: [3: 8]]
        #expect(LampVersification.likeliestScheme(forVerseCounts: englishJoel) == .english)
        #expect(LampVersification.likeliestScheme(forVerseCounts: [:]) == .english)
    }

    /// The Septuagint numbers Greek Esther and Daniel, which a Lamp
    /// translation keys as Esther and Daniel; its Daniel 3 runs on through
    /// the Prayer of Azariah, so its verse 91 is the Hebrew's 24.
    @Test func readsTheSeptuagintsDanielAsDaniel() {
        let septuagint = LampVersification.standard(.septuagint)
        #expect(septuagint.verseCounts[27]?[3] != nil)
        #expect(septuagint.opens(ref(27, 3, 91), in: english) == ref(27, 3, 24))
        // Elsewhere Greek Esther is a book of its own, not Esther.
        #expect(english.verseCounts[17]?[10] == 3)
    }

    /// A note on a psalm's title names verse 0. A translation that keeps the
    /// title as a heading over verse 1 opens there; one that keeps it as a
    /// verse-0 row, as the ESV does, opens the title; and the Septuagint,
    /// which numbers the title verse 1 itself, opens that, never having been
    /// asked about a verse 0 at all.
    @Test func opensAPsalmsTitleWhereTheTranslationKeepsIt() {
        let septuagint = LampVersification.standard(.septuagint)
        let title = ref(19, 3, 0)
        #expect(LampVersification.readerOpens(title, in: english, holds: { _ in false })
            == .init(start: ref(19, 3, 1), end: nil), "a heading over verse 1")
        #expect(LampVersification.readerOpens(title, in: english, holds: { $0 == title })
            == .init(start: title, end: nil), "a verse-0 row")
        var asked: [Int] = []
        #expect(LampVersification.readerOpens(title, in: septuagint, holds: { asked.append($0); return true })
            == .init(start: ref(19, 3, 1), end: nil), "the Septuagint's own verse 1")
        #expect(asked.isEmpty)
        // A title the Septuagint numbers as two verses opens at the first.
        #expect(LampVersification.readerOpens(ref(19, 51, 0), in: septuagint, holds: { _ in false })
            == .init(start: ref(19, 50, 1), end: nil))
    }

    /// A Septuagint-numbered translation, such as Brenton's, opens a note on
    /// the English Psalm 51:1 at its own 50:3, after the two verses of its
    /// title. Its 51:1 is the English 52:0, another psalm.
    @Test func opensAPassageInTheTranslationsNumbering() {
        let septuagint = LampVersification.standard(.septuagint)
        #expect(LampVersification.readerOpens(ref(19, 51, 1), in: septuagint, holds: { _ in false })
            == .init(start: ref(19, 50, 3), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 51, 1), through: ref(19, 51, 3), in: septuagint,
            holds: { _ in false }) == .init(start: ref(19, 50, 3), end: ref(19, 50, 5)))
        // A passage that is only a title keeps both of its halves.
        #expect(LampVersification.readerOpens(ref(19, 51, 0), through: ref(19, 51, 0), in: septuagint,
            holds: { _ in false }) == .init(start: ref(19, 50, 1), end: ref(19, 50, 2)))
        // An end on a title stays only where the translation keeps it as a
        // row. Moved to verse 1 like a start, it would take in the psalm's
        // first verse, which the passage doesn't name.
        #expect(LampVersification.readerOpens(ref(19, 3, 0), through: ref(19, 3, 0), in: english,
            holds: { _ in false }) == .init(start: ref(19, 3, 1), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 3, 0), through: ref(19, 3, 0), in: english,
            holds: { $0 == ref(19, 3, 0) }) == .init(start: ref(19, 3, 0), end: ref(19, 3, 0)))
        #expect(LampVersification.readerOpens(ref(19, 50, 23), through: ref(19, 51, 0), in: english,
            holds: { _ in false }) == .init(start: ref(19, 50, 23), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 50, 23), through: ref(19, 51, 0), in: english,
            holds: { _ in true }) == .init(start: ref(19, 50, 23), end: ref(19, 51, 0)))
    }

    /// No verse of the Septuagint answers to Exodus 36:9: its scheme spends
    /// that number on the original's 39:2. A link to it opens nothing,
    /// rather than that other verse; a passage that only ends there opens
    /// where it begins.
    @Test func opensNothingWhereTheTranslationHasNoCounterpart() {
        let septuagint = LampVersification.standard(.septuagint)
        #expect(english.counterparts(of: ref(2, 36, 9), in: septuagint).isEmpty)
        #expect(LampVersification.readerOpens(ref(2, 36, 9), in: septuagint, holds: { _ in true }) == nil)
        let start = english.opens(ref(2, 36, 8), in: septuagint)
        #expect(start != nil)
        #expect(LampVersification.readerOpens(ref(2, 36, 8), through: ref(2, 36, 9), in: septuagint,
            holds: { _ in true }) == start.map { .init(start: $0, end: nil) })
    }

    /// The English scheme has no line for Isaiah 64:1, the original's
    /// 63:19b. A round trip through the original used to land on 64:2,
    /// whose line names the original's 64:1. The verse is numbered in
    /// English alone, so an English-numbered translation keeps it as it is,
    /// but for its own departures.
    @Test func keepsAVerseWhereTheTranslationNumbersAsEnglishDoes() {
        #expect(english.opens(ref(23, 64, 1), in: english) == ref(23, 64, 1))
        #expect(LampVersification.readerOpens(ref(23, 64, 1), through: ref(23, 64, 2), in: english,
            holds: { _ in false }) == .init(start: ref(23, 64, 1), end: ref(23, 64, 2)))
        let web = english.departing(by: ["ROM 14:24-26 = ROM 16:25-27"])
        #expect(LampVersification.readerOpens(ref(23, 64, 1), in: web, holds: { _ in false })
            == .init(start: ref(23, 64, 1), end: nil))
        // Its own departures still move a verse, past its scheme's chapter end.
        #expect(LampVersification.readerOpens(ref(45, 16, 25), through: ref(45, 16, 27), in: web,
            holds: { _ in false }) == .init(start: ref(45, 14, 24), end: ref(45, 14, 26)))
        #expect(LampVersification.readerOpens(ref(45, 14, 23), in: web, holds: { _ in false })
            == .init(start: ref(45, 14, 23), end: nil))
    }

    /// The Septuagint's Exodus 37 ends at verse 21. The English 37:22 maps
    /// to a 37:22 there all the same, which isn't a verse to open.
    @Test func opensNothingPastTheTranslationsChapterEnd() {
        let septuagint = LampVersification.standard(.septuagint)
        #expect(septuagint.lastVerse(ofChapterOf: ref(2, 37, 1)) == 21)
        #expect(LampVersification.readerOpens(ref(2, 37, 22), in: septuagint, holds: { _ in true }) == nil)
        let start = LampVersification.readerOpens(ref(2, 37, 21), in: septuagint, holds: { _ in true })
        #expect(start != nil)
        #expect(LampVersification.readerOpens(ref(2, 37, 21), through: ref(2, 37, 22), in: septuagint,
            holds: { _ in true }) == start)
    }

    /// The Septuagint orders the commandments differently: the English
    /// Exodus 20:13–14 is its 20:15 and 20:13, and its 20:14 between them is
    /// the English 20:15. A passage that isn't one ordered run there opens
    /// at its start alone; one that is keeps its end, across a chapter and a
    /// psalm's title.
    @Test func keepsAnEndOnlyWhereThePassageIsOneRunInTheTranslation() {
        let septuagint = LampVersification.standard(.septuagint)
        #expect(LampVersification.readerOpens(ref(2, 20, 13), through: ref(2, 20, 14), in: septuagint,
            holds: { _ in true }) == .init(start: ref(2, 20, 15), end: nil))
        // In order, but taking in a verse from outside the passage.
        #expect(LampVersification.readerOpens(ref(2, 20, 14), through: ref(2, 20, 16), in: septuagint,
            holds: { _ in true }) == .init(start: ref(2, 20, 13), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 51, 19), through: ref(19, 52, 1), in: septuagint,
            holds: { _ in false }) == .init(start: ref(19, 50, 21), end: ref(19, 51, 3)))
    }

    /// English Psalm 3 has eight verses. A link to 3:9 is mistyped, and the
    /// original's 3:9, the English 3:8, is not what it meant.
    @Test func opensNothingForAVerseEnglishDoesNotNumber() {
        #expect(LampVersification.readerOpens(ref(19, 3, 9), in: original, holds: { _ in true }) == nil)
        #expect(LampVersification.readerOpens(ref(19, 3, 1), through: ref(19, 3, 9), in: original,
            holds: { _ in true }) == .init(start: ref(19, 3, 2), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 3, 1), through: ref(19, 3, 8), in: original,
            holds: { _ in true }) == .init(start: ref(19, 3, 2), end: ref(19, 3, 9)))
        // English Numbers 25 ends at 18. The original's has a 25:19, which
        // no English line names, but a link to the English 25:19 is still
        // mistyped rather than a link to it.
        #expect(original.has(ref(4, 25, 19)))
        #expect(LampVersification.readerOpens(ref(4, 25, 19), in: original, holds: { _ in true }) == nil)
    }

    /// The Septuagint omits Genesis 35:21, so a link to it opens nothing and
    /// a passage across it opens where it begins. Its 1 Samuel 18 has no
    /// 18:30, so a passage through it can't be drawn whole either.
    @Test func opensAPassageOnlyWhereEveryVerseOfItIsThere() {
        let septuagint = LampVersification.standard(.septuagint)
        #expect(LampVersification.readerOpens(ref(1, 35, 21), in: septuagint, holds: { _ in true }) == nil)
        #expect(LampVersification.readerOpens(ref(1, 35, 20), through: ref(1, 35, 22), in: septuagint,
            holds: { _ in true }) == .init(start: ref(1, 35, 20), end: nil))
        #expect(LampVersification.readerOpens(ref(9, 18, 29), through: ref(9, 19, 1), in: septuagint,
            holds: { _ in true }) == .init(start: ref(9, 18, 29), end: nil))
    }

    /// A Septuagint-numbered text whose own line makes its 1 Samuel 18:0 the
    /// original's 18:1, a verse the Septuagint omits. Where it keeps that
    /// verse 0 only as a heading, there is no verse 1 to open under it, so
    /// the English 18:1 opens nothing; where it keeps it as a row, it opens
    /// there.
    @Test func opensAVerse1UnderAHeadingOnlyWhereTheTranslationHasIt() {
        let septuagint = LampVersification.standard(.septuagint)
        let headed = septuagint.departing(by: ["1SA 18:0 = 1SA 18:1"])
        #expect(headed.has(ref(9, 18, 0)))
        #expect(!headed.has(ref(9, 18, 1)))
        #expect(LampVersification.readerOpens(ref(9, 18, 1), in: headed, holds: { _ in false }) == nil)
        #expect(LampVersification.readerOpens(ref(9, 18, 1), in: headed, holds: { $0 == ref(9, 18, 0) })
            == .init(start: ref(9, 18, 0), end: nil))
    }

    /// The Vulgate's Daniel 3 carries the Prayer of Azariah and the Song of
    /// the Three as its 3:24–90, so the English 3:24 is its 3:91. A passage
    /// that crosses them opens where it begins: the run between would take
    /// in verses the note doesn't name. One after them opens whole.
    @Test func dropsAnEndWhereTheTranslationAddsVersesInside() {
        let vulgate = LampVersification.standard(.vulgate)
        #expect(LampVersification.readerOpens(ref(27, 3, 23), through: ref(27, 4, 4), in: vulgate,
            holds: { _ in true }) == .init(start: ref(27, 3, 23), end: nil))
        #expect(LampVersification.readerOpens(ref(27, 3, 24), through: ref(27, 4, 4), in: vulgate,
            holds: { _ in true }) == .init(start: ref(27, 3, 91), end: ref(27, 4, 1)))
    }

    /// The Vulgate's lines give the English Isaiah 9:21 its 9:21 and 9:20,
    /// in that order, after giving 9:20 to the English 9:20. Read in the
    /// Vulgate's order the passage is one run, 9:20 to 9:21.
    @Test func readsAVersesCounterpartsInTheTranslationsOrder() {
        #expect(english.counterparts(of: ref(23, 9, 21), in: vulgate) == [ref(23, 9, 21), ref(23, 9, 20)])
        #expect(LampVersification.readerOpens(ref(23, 9, 20), through: ref(23, 9, 21), in: vulgate,
            holds: { _ in true }) == .init(start: ref(23, 9, 20), end: ref(23, 9, 21)))
        // Its start is the first of them there too, where its run begins.
        #expect(LampVersification.readerOpens(ref(23, 9, 21), in: vulgate, holds: { _ in true })
            == .init(start: ref(23, 9, 20), end: nil))
        #expect(LampVersification.readerOpens(ref(23, 9, 21), through: ref(23, 10, 1), in: vulgate,
            holds: { _ in true }) == .init(start: ref(23, 9, 20), end: ref(23, 10, 1)))
    }

    /// A translation whose own lines number a psalm's title as 51:0 and
    /// 51:1, and one that moves the original's Isaiah 64:1 to its 64:13.
    @Test func followsATranslationsOwnLinesThroughATitleAndAVerse() {
        let split = english.departing(by: ["PSA 51:1-20 = PSA 51:2-21"])
        #expect(LampVersification.readerOpens(ref(19, 51, 0), in: split, holds: { _ in true })
            == .init(start: ref(19, 51, 0), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 51, 0), in: split, holds: { _ in false })
            == .init(start: ref(19, 51, 1), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 51, 0), through: ref(19, 51, 0), in: split,
            holds: { _ in true }) == .init(start: ref(19, 51, 0), end: ref(19, 51, 1)))
        let moved = english.departing(by: ["ISA 64:13 = ISA 64:1"])
        #expect(LampVersification.readerOpens(ref(23, 64, 1), in: moved, holds: { _ in true })
            == .init(start: ref(23, 64, 1), end: nil))
        #expect(LampVersification.readerOpens(ref(23, 64, 2), in: moved, holds: { _ in true })
            == .init(start: ref(23, 64, 13), end: nil))
    }

    /// A verse 0 the English scheme doesn't title is its chapter's head. It
    /// opens where the chapter's verse 1 does: Genesis 1:0 at 1:1, or at a
    /// 1:0 row where the translation keeps one, and Joel 3:0 at the
    /// original's 4:1, since the English Joel 3 is the original's 4.
    @Test func opensAChaptersHeadWhereItsFirstVerseOpens() {
        #expect(LampVersification.readerOpens(ref(1, 1, 0), in: english, holds: { _ in false })
            == .init(start: ref(1, 1, 1), end: nil))
        #expect(LampVersification.readerOpens(ref(1, 1, 0), in: english, holds: { $0 == ref(1, 1, 0) })
            == .init(start: ref(1, 1, 0), end: nil))
        #expect(LampVersification.readerOpens(ref(29, 3, 0), in: original, holds: { _ in false })
            == .init(start: ref(29, 4, 1), end: nil))
        #expect(LampVersification.readerOpens(ref(1, 1, 0), through: ref(1, 1, 3), in: english,
            holds: { _ in false }) == .init(start: ref(1, 1, 1), end: ref(1, 1, 3)))
    }

    /// The schemes a passage is named in. Each case is one of these and
    /// one scheme it is opened in, so the pairs spread over the cores: the
    /// cases are every pair the loop over both lists made, and each keeps
    /// an end at least once.
    static let sourceSchemes: [LampVersification.Scheme] = [.english, .original]

    /// Every pair of neighbouring verses, and every five, of an English and
    /// an original-numbered source, against every scheme: wherever an end
    /// is kept, each verse of the run it opens is one of the passage's, and
    /// each of the passage's is in it.
    @Test(arguments: sourceSchemes, LampVersification.Scheme.allCases)
    func keepsAnEndOnlyOverARunThatIsThePassage(
        from sourceScheme: LampVersification.Scheme, in scheme: LampVersification.Scheme
    ) {
        let source = LampVersification.standard(sourceScheme)
        let verses = source.verses(from: ref(1, 1, 0), through: ref(66, 999, 999))
        var wrong: [String] = []
        var kept = 0
        let target = LampVersification.standard(scheme)
        for size in [2, 5] {
            for index in 0...(verses.count - size) {
                let passage = verses[index..<(index + size)]
                guard let place = LampVersification.readerOpens(
                    passage.first!, through: passage.last!, from: source, in: target, holds: { _ in true }
                ), let end = place.end else { continue }
                kept += 1
                let named = Set(passage)
                let run = target.verses(from: place.start, through: end)
                let drawn = Set(run)
                let strays = run.filter { named.isDisjoint(with: target.counterparts(of: $0, in: source)) }
                let missing = passage.filter { verse in
                    let mapped = source.counterparts(of: verse, in: target)
                    return mapped.isEmpty || !drawn.isSuperset(of: mapped)
                }
                if !strays.isEmpty || !missing.isEmpty {
                    wrong.append("\(scheme) \(passage.first!)–\(passage.last!): \(strays) \(missing)")
                }
            }
        }
        #expect(kept > 0)
        #expect(wrong.isEmpty, "\(wrong.count): \(wrong.prefix(10))")
    }

    /// A Hebrew word's place is in the original's numbering. Its Psalm 51:3
    /// is the Septuagint's 50:3 and the English 51:1; its chapters have no
    /// verse 0, so a verse 0 there is the chapter's head, which opens where
    /// its verse 1 does: Joel 4:0 at the English 3:1, and Genesis 1:0 at
    /// 1:1 or a 1:0 row. A verse it doesn't number opens nothing.
    /// The Septuagint omits 1 Samuel 18:1–5, so its chapter's head is where
    /// its 18:6 opens, in its own numbering and in English. Its 13:1 is
    /// omitted too, and where its first verse there, 13:2, is another
    /// text's 13:1, the head opens that verse, not that text's 13:0: only
    /// a verse 1 stands for a chapter's head.
    @Test func opensAChaptersHeadAtItsFirstVerseWhereVerse1IsOmitted() {
        let septuagint = LampVersification.standard(.septuagint)
        #expect(!septuagint.has(ref(9, 18, 1)) && septuagint.has(ref(9, 18, 6)))
        for target in [septuagint, english] {
            #expect(LampVersification.readerOpens(ref(9, 18, 0), from: septuagint, in: target, holds: { _ in false })
                == .init(start: ref(9, 18, 6), end: nil), "\(target.scheme)")
            #expect(LampVersification.readerOpens(ref(9, 18, 0), through: ref(9, 18, 8), from: septuagint,
                in: target, holds: { _ in false }) == .init(start: ref(9, 18, 6), end: ref(9, 18, 8)),
                "\(target.scheme)")
        }
        let shifted = english.departing(by: ["1SA 13:1 = 1SA 13:2"])
        #expect(LampVersification.readerOpens(ref(9, 13, 0), from: septuagint, in: shifted, holds: { _ in true })
            == .init(start: ref(9, 13, 1), end: nil))
    }

    @Test func opensAPassageNamedInAnotherNumbering() {
        let hebrew = LampVersification.standard(.original)
        let septuagint = LampVersification.standard(.septuagint)
        #expect(LampVersification.readerOpens(ref(19, 51, 3), from: hebrew, in: septuagint, holds: { _ in false })
            == .init(start: ref(19, 50, 3), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 51, 3), from: hebrew, in: english, holds: { _ in false })
            == .init(start: ref(19, 51, 1), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 51, 3), through: ref(19, 51, 5), from: hebrew,
            in: english, holds: { _ in false }) == .init(start: ref(19, 51, 1), end: ref(19, 51, 3)))
        #expect(LampVersification.readerOpens(ref(29, 4, 0), from: hebrew, in: english, holds: { _ in false })
            == .init(start: ref(29, 3, 1), end: nil))
        #expect(LampVersification.readerOpens(ref(1, 1, 0), from: hebrew, in: english, holds: { _ in false })
            == .init(start: ref(1, 1, 1), end: nil))
        #expect(LampVersification.readerOpens(ref(1, 1, 0), from: hebrew, in: english, holds: { $0 == ref(1, 1, 0) })
            == .init(start: ref(1, 1, 0), end: nil))
        #expect(LampVersification.readerOpens(ref(19, 3, 10), from: hebrew, in: english, holds: { _ in true }) == nil)
        // The English 3:9 is no verse, but the original's is the English 3:8.
        #expect(LampVersification.readerOpens(ref(19, 3, 9), from: hebrew, in: english, holds: { _ in true })
            == .init(start: ref(19, 3, 8), end: nil))
        // So a passage ending there keeps its end: the original's 3:1–9 is
        // the English title and 3:1–8.
        #expect(LampVersification.readerOpens(ref(19, 3, 1), through: ref(19, 3, 9), from: hebrew,
            in: english, holds: { _ in true }) == .init(start: ref(19, 3, 0), end: ref(19, 3, 8)))
    }

    /// A scheme has the verses its chapters run to, less those it omits,
    /// and a verse 0 only where it titles a psalm the original numbers.
    @Test func hasTheVersesASchemeNumbers() {
        let septuagint = LampVersification.standard(.septuagint)
        #expect(!septuagint.has(ref(1, 35, 21)), "-GEN 35:21")
        #expect(septuagint.has(ref(1, 35, 20)))
        #expect(septuagint.has(ref(1, 35, 22)))
        #expect(english.has(ref(19, 51, 0)))
        #expect(!septuagint.has(ref(19, 50, 0)), "the original's 51:0, which is no verse")
        #expect(!english.has(ref(1, 1, 0)))
        #expect(!original.has(ref(19, 3, 0)))
        #expect(!septuagint.has(ref(2, 37, 22)), "past the chapter's end")
        #expect(septuagint.verses(from: ref(1, 35, 19), through: ref(1, 35, 23))
            == [ref(1, 35, 19), ref(1, 35, 20), ref(1, 35, 22), ref(1, 35, 23)])
        #expect(english.verses(from: ref(19, 50, 23), through: ref(19, 51, 1))
            == [ref(19, 50, 23), ref(19, 51, 0), ref(19, 51, 1)])
        // A departure's verses are the text's, past its scheme's chapter end,
        // and a departure takes back a verse its scheme omits.
        let web = english.departing(by: ["ROM 14:24-26 = ROM 16:25-27"])
        #expect(!english.has(ref(45, 14, 24)))
        #expect(web.has(ref(45, 14, 26)))
        #expect(!web.has(ref(45, 14, 27)))
        #expect(septuagint.departing(by: ["GEN 35:21 = GEN 35:21"]).has(ref(1, 35, 21)))
        // A line giving a verse only the original's 10:0, which is no verse,
        // leaves it answering to nothing: not to the Vulgate's 9:22, which
        // is that 10:0 and the original's 10:1 as well.
        let unnumbered = english.departing(by: ["PSA 10:1 = PSA 10:0"])
        #expect(unnumbered.has(ref(19, 10, 1)))
        #expect(unnumbered.counterparts(of: ref(19, 10, 1), in: vulgate).isEmpty)
    }

    /// The Septuagint and the Russian Orthodox scheme both make their
    /// Psalm 151 the book `PS2`, which Lamp doesn't number. They still meet
    /// there, and nothing else opens it.
    @Test func meetsAtABookLampDoesNotNumber() {
        let septuagint = LampVersification.standard(.septuagint)
        let orthodox = LampVersification.standard(.russianOrthodox)
        #expect(septuagint.counterparts(of: ref(19, 151, 3), in: orthodox) == [ref(19, 151, 3)])
        #expect(orthodox.counterparts(of: ref(19, 151, 3), in: septuagint) == [ref(19, 151, 3)])
        #expect(septuagint.counterparts(of: ref(19, 151, 3), in: english).isEmpty)
        #expect(septuagint.counterparts(of: ref(19, 151, 3), in: original).isEmpty)
        // A mistyped code is no such book: the line is passed over, and
        // Genesis 1:1 keeps its own mapping.
        let typo = english.departing(by: ["GEN 1:1 = GNE 1:1"])
        #expect(typo.counterparts(of: ref(1, 1, 1), in: original) == [ref(1, 1, 1)])
    }

    /// Lines given in one call and in two can leave different numberings:
    /// a second call's line takes back the original the first one gave. Two
    /// such texts aren't the same numbering, so neither is a verse itself in
    /// the other just because their lines read the same.
    @Test func comparesNumberingsByWhatTheirLinesLeave() {
        let lines = ["ROM 14:24 = ROM 16:25", "ROM 14:25 = ROM 16:25"]
        let batched = english.departing(by: lines)
        let chained = english.departing(by: [lines[0]]).departing(by: [lines[1]])
        #expect(batched.counterparts(of: ref(45, 14, 24), in: english) == [ref(45, 16, 25)])
        #expect(chained.counterparts(of: ref(45, 14, 24), in: english).isEmpty)
        #expect(batched.counterparts(of: ref(45, 14, 24), in: chained) == [ref(45, 14, 25)])
        // Built apart, the same lines in the same calls are one numbering.
        #expect(batched.counterparts(of: ref(45, 14, 24), in: english.departing(by: lines))
            == [ref(45, 14, 24)])
    }

    /// The Russian canonical Psalm 89:1 is a verse, though its only line
    /// gives it the original's 90:0, which is none. It is itself, there,
    /// and in a translation of that scheme with lines of its own.
    /// And a verse a scheme omits answers to nothing, though a line names
    /// it: the Septuagint's Ezra 13:7.
    @Test func keepsAVerseWhoseOnlyLineNamesNoVerse() {
        let canonical = LampVersification.standard(.russianCanonical)
        #expect(canonical.has(ref(19, 89, 1)))
        #expect(canonical.counterparts(of: ref(19, 89, 1), in: canonical) == [ref(19, 89, 1)])
        let departing = canonical.departing(by: ["GEN 1:1 = GEN 1:1"])
        #expect(canonical.counterparts(of: ref(19, 89, 1), in: departing) == [ref(19, 89, 1)])
        let septuagint = LampVersification.standard(.septuagint)
        #expect(!septuagint.has(ref(15, 13, 7)))
        #expect(septuagint.counterparts(of: ref(15, 13, 7), in: english).isEmpty)
    }

    /// Every verse of every scheme against every other: each counterpart is
    /// a verse its scheme has, and the relation reads the same both ways.
    /// In English, every verse is itself.
    @Test func mapsEveryVerseOntoRealVersesBothWays() {
        let schemes = LampVersification.Scheme.allCases.map(LampVersification.standard)
        var unreal: [String] = []
        var oneWay: [String] = []
        var fromNothing: [String] = []
        for from in schemes {
            for verse in from.verses(from: ref(1, 1, 0), through: ref(66, 999, 999)) {
                for to in schemes {
                    for mapped in from.counterparts(of: verse, in: to) {
                        if !to.has(mapped) { unreal.append("\(from.scheme) \(verse) → \(to.scheme) \(mapped)") }
                        if !to.counterparts(of: mapped, in: from).contains(verse) {
                            oneWay.append("\(from.scheme) \(verse) → \(to.scheme) \(mapped)")
                        }
                    }
                }
            }
            // What a scheme omits, its untitled verse 0s and the verse past
            // each chapter's end answer to nothing, whatever a line says.
            for (book, chapters) in from.verseCounts {
                for (chapter, last) in chapters {
                    let base = ref(book, chapter, 0)
                    for verse in base...(base + last + 1) where !from.has(verse) {
                        for to in schemes where !from.counterparts(of: verse, in: to).isEmpty {
                            fromNothing.append("\(from.scheme) \(verse) → \(to.scheme)")
                        }
                    }
                }
            }
        }
        #expect(unreal.isEmpty, "\(unreal.count): \(unreal.prefix(10))")
        #expect(oneWay.isEmpty, "\(oneWay.count): \(oneWay.prefix(10))")
        #expect(fromNothing.isEmpty, "\(fromNothing.count): \(fromNothing.prefix(10))")
        // In its own numbering every verse is itself alone, and the single
        // answers are never an anchor, which is a key and no verse number.
        var moved: [String] = []
        var anchored: [String] = []
        for scheme in schemes {
            for verse in scheme.verses(from: ref(1, 1, 0), through: ref(66, 999, 999)) {
                if scheme.counterparts(of: verse, in: scheme) != [verse] { moved.append("\(scheme.scheme) \(verse)") }
                if scheme.original(of: verse) / 1_000_000 > 66 { anchored.append("\(scheme.scheme) \(verse) original") }
                if let back = scheme.reference(forOriginal: verse), back / 1_000_000 > 66 {
                    anchored.append("\(scheme.scheme) \(verse) reference")
                }
            }
        }
        #expect(moved.isEmpty, "\(moved.count): \(moved.prefix(10))")
        #expect(anchored.isEmpty, "\(anchored.count): \(anchored.prefix(10))")
    }

    /// The Vulgate gives its Daniel 13:65 and 14:1 both to Bel 1:1, but in
    /// the Vulgate its 14:1 is 14:1. A translation's own lines still apply
    /// against a numbering without them, and not against its own.
    @Test func keepsAVerseInItsOwnNumbering() {
        #expect(vulgate.counterparts(of: ref(27, 14, 1), in: vulgate) == [ref(27, 14, 1)])
        #expect(vulgate.opens(ref(27, 13, 65), in: vulgate) == ref(27, 13, 65))
        let web = english.departing(by: ["ROM 14:24-26 = ROM 16:25-27"])
        let again = english.departing(by: ["ROM 14:24-26 = ROM 16:25-27"])
        #expect(web.counterparts(of: ref(45, 14, 24), in: again) == [ref(45, 14, 24)])
        #expect(web.counterparts(of: ref(45, 14, 24), in: english) == [ref(45, 16, 25)])
        #expect(LampVersification.standard(.septuagint).original(of: ref(19, 151, 3)) == ref(19, 151, 3))
    }

    @Test func readsTheNamesModuleSourcesGiveASchemes() {
        #expect(LampVersification.Scheme(moduleValue: nil) == .english)
        #expect(LampVersification.Scheme(moduleValue: "standard") == .english)
        #expect(LampVersification.Scheme(moduleValue: "kjv") == .english)
        #expect(LampVersification.Scheme(moduleValue: "Vulgate") == .vulgate)
        #expect(LampVersification.Scheme(moduleValue: "org") == .original)
        #expect(LampVersification.Scheme(moduleValue: "klingon") == nil)
    }
}
