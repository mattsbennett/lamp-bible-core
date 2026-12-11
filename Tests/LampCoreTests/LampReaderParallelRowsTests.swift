import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// The side-by-side reader's rows: each verse of the chapter beside the verse
/// each companion's numbering converts it to.
struct LampReaderParallelRowsTests {
    private func verse(_ number: Int, _ text: String = "text") -> LampVerse {
        LampVerse(id: 40_018_000 + number, number: number, text: text, beginsParagraph: false)
    }

    /// Matthew 18 as the BSB and the WEB have it: the BSB leaves verse 11 out,
    /// so its side of that row is empty and every row after it stays level.
    @Test func pairsVersesByNumberAndKeepsAGapForALeftOutVerse() {
        let rows = LampReaderParallelRows.rows(
            main: [verse(10), verse(12), verse(13)],
            companion: [verse(10), verse(11), verse(12), verse(13)]
        )

        #expect(rows.map(\.number) == [10, 11, 12, 13])
        #expect(rows[1].main == nil)
        #expect(rows[1].companion?.number == 11)
        #expect(rows[1].reference == 40_018_011)
        #expect(rows.allSatisfy { $0.number == 11 || $0.main != nil })
    }

    /// The companion can be the one without a verse, or not loaded yet: the
    /// main translation's rows stand on their own.
    @Test func keepsTheMainTranslationsRowsWithoutACompanion() {
        let rows = LampReaderParallelRows.rows(main: [verse(1), verse(2)], companion: [])
        #expect(rows.map(\.number) == [1, 2])
        #expect(rows.allSatisfy { $0.companion == nil })

        let extra = LampReaderParallelRows.rows(main: [verse(1)], companion: [verse(1), verse(2)])
        #expect(extra.last?.main == nil)
        #expect(extra.last?.companion?.number == 2)
    }

    /// A highlight made in one translation, drawn on another's text, would
    /// colour whatever words its offsets land on there.
    @Test func keepsEachColumnToItsOwnTranslationsHighlights() {
        func highlight(_ id: Int64, _ translation: String, _ reference: Int) -> LampVerseHighlight {
            LampVerseHighlight(
                id: id, setID: "personal-highlights:\(translation)", translationID: translation,
                reference: reference, startOffset: 0, endOffset: 12
            )
        }
        let byVerse = LampReaderParallelRows.highlights(
            [highlight(1, "BSBs", 40_018_012), highlight(2, "WEBs", 40_018_012), highlight(3, "WEBs", 40_018_013)],
            of: "WEBs"
        )

        #expect(byVerse[40_018_012]?.map(\.id) == [2])
        #expect(byVerse[40_018_013]?.map(\.id) == [3])
        #expect(byVerse.values.joined().allSatisfy { $0.translationID == "WEBs" })
    }

    /// The WEB ends Romans 14 with the doxology the KJV numbers 16:25-27.
    /// Reading the WEB's Romans 14 beside the KJV, its last three verses sit
    /// beside the KJV's 16:25-27; reading the KJV's Romans 16 beside the WEB,
    /// those verses sit beside the WEB's 14:24-26.
    @Test func pairsAVerseOneTranslationPlacesInAnotherChapter() {
        func romans(_ chapter: Int, _ verse: Int) -> LampVerse {
            LampVerse(id: 45_000_000 + chapter * 1_000 + verse, number: verse, text: "", beginsParagraph: false)
        }
        let webToKJV: (Int) -> Int? = { ref in
            (45_014_024...45_014_026).contains(ref) ? ref - 45_014_024 + 45_016_025 : ref
        }
        let kjvToWEB: (Int) -> Int? = { ref in
            (45_016_025...45_016_027).contains(ref) ? ref - 45_016_025 + 45_014_024 : ref
        }

        let webRomans14 = LampReaderParallelRows.rows(
            main: (1...26).map { romans(14, $0) },
            companion: (1...23).map { romans(14, $0) } + (25...27).map { romans(16, $0) },
            mainToCompanion: webToKJV,
            companionToMain: kjvToWEB
        )
        #expect(webRomans14.count == 26)
        #expect(webRomans14.last?.companion?.id == 45_016_027)

        let kjvRomans16 = LampReaderParallelRows.rows(
            main: (1...27).map { romans(16, $0) },
            companion: (1...24).map { romans(16, $0) } + (24...26).map { romans(14, $0) },
            mainToCompanion: kjvToWEB,
            companionToMain: webToKJV
        )
        #expect(kjvRomans16.count == 27)
        #expect(kjvRomans16[24].companion?.id == 45_014_024)
        #expect(kjvRomans16.allSatisfy { $0.main != nil })
    }

    /// A psalm whose title the Hebrew numbers as verse 1: read in the Hebrew
    /// numbering beside an English one, the title has no English verse beside
    /// it, and every verse after it pairs with the English verse one lower.
    @Test func pairsAPsalmAcrossTheTitleOneTranslationNumbers() {
        func psalm3(_ verse: Int) -> LampVerse {
            LampVerse(id: 19_003_000 + verse, number: verse, text: "", beginsParagraph: false)
        }
        let rows = LampReaderParallelRows.rows(
            main: (1...9).map(psalm3),
            companion: (1...8).map(psalm3),
            mainToCompanion: { $0 == 19_003_001 ? nil : $0 - 1 },
            companionToMain: { $0 + 1 }
        )
        #expect(rows.count == 9)
        #expect(rows[0].companion == nil)
        #expect(rows[1].companion?.number == 1)
        #expect(rows[8].companion?.number == 8)
    }

    /// The bundled Septuagint, read beside an English translation. `LXX` and
    /// `Brenton` declare the `lxx` scheme, which numbers the Psalms one lower
    /// from Psalm 10 to 147 and counts a psalm's title as verse 1: the English
    /// Psalm 22:1 is their 21:2. The verses below are those modules' own text at
    /// those numbers, so this holds the scheme, the conversion and the pairing
    /// to the data that ships.
    @Test func pairsAnEnglishPsalmWithTheSeptuagintsOwnNumbering() {
        let rows = LampReaderParallelRows.rows(
            main: [
                psalmVerse(22, 1, "My God, my God, why hast thou forsaken me?"),
                psalmVerse(22, 2, "O my God, I cry in the daytime, but thou hearest not;"),
            ],
            companion: [
                psalmVerse(21, 1, "For the end, concerning the morning aid, a Psalm of David."),
                psalmVerse(21, 2, "O God, my God, attend to me: why hast thou forsaken me?"),
                psalmVerse(21, 3, "O my God, I will cry to thee by day, but thou wilt not hear:"),
            ],
            mainToCompanion: { englishToSeptuagint($0) },
            companionToMain: { septuagintToEnglish($0) }
        )

        #expect(rows.map(\.number) == [0, 1, 2])
        // The title the Septuagint numbers has no English verse beside it.
        #expect(rows[0].main == nil)
        #expect(rows[0].companion?.text.hasPrefix("For the end") == true)
        #expect(rows[1].main?.text.hasPrefix("My God, my God") == true)
        #expect(rows[1].companion?.text.hasPrefix("O God, my God") == true)
        #expect(rows[2].companion?.number == 3)
    }

    /// Neither Septuagint module has a Nehemiah: the Septuagint numbers it
    /// inside Ezra, as chapters 11-23, and the `lxx` scheme maps those chapters
    /// back to Nehemiah. So the English Nehemiah 1 pairs with their Ezra 11,
    /// which is also the chapter the study column must fetch for it.
    @Test func pairsNehemiahWithTheSeptuagintsEzra() {
        func verse(_ book: Int, _ chapter: Int, _ number: Int, _ text: String) -> LampVerse {
            LampVerse(
                id: book * 1_000_000 + chapter * 1_000 + number,
                number: number,
                text: text,
                beginsParagraph: false
            )
        }
        let rows = LampReaderParallelRows.rows(
            main: [
                verse(16, 1, 1, "The words of Nehemiah the son of Hachaliah."),
                verse(16, 1, 2, "That Hanani, one of my brethren, came, he and certain men of Judah;"),
            ],
            companion: [
                verse(15, 11, 1, "The words of Neemias the son of Chelcia."),
                verse(15, 11, 2, "And Anani, one of my brethren, came, he and some men of Juda;"),
            ],
            mainToCompanion: { englishToSeptuagint($0) },
            companionToMain: { septuagintToEnglish($0) }
        )

        #expect(rows.map(\.number) == [1, 2])
        #expect(rows[0].companion?.text.hasPrefix("The words of Neemias") == true)
        #expect(rows.allSatisfy { $0.main != nil && $0.companion != nil })
    }

    private func psalmVerse(_ chapter: Int, _ number: Int, _ text: String) -> LampVerse {
        LampVerse(
            id: 19_000_000 + chapter * 1_000 + number,
            number: number,
            text: text,
            beginsParagraph: false
        )
    }

    // Parallel columns pair one row with one row, which is the question
    // `opens` answers.
    private func englishToSeptuagint(_ reference: Int) -> Int? {
        LampVersification.standard(.english).opens(
            reference, in: LampVersification.standard(.septuagint)
        )
    }

    private func septuagintToEnglish(_ reference: Int) -> Int? {
        LampVersification.standard(.septuagint).opens(
            reference, in: LampVersification.standard(.english)
        )
    }

    /// Three translations beside the one being read: each column pairs on its
    /// own, and a verse the reading leaves out that two of them have shares
    /// one row.
    @Test func pairsEachOfSeveralCompanionsOnItsOwn() {
        let identity = LampReaderParallelCompanion(
            verses: [verse(10), verse(11), verse(12)], fromMain: { $0 }, toMain: { $0 }
        )
        let alsoHasEleven = LampReaderParallelCompanion(
            verses: [verse(10), verse(11), verse(12)], fromMain: { $0 }, toMain: { $0 }
        )
        let leavesItOut = LampReaderParallelCompanion(
            verses: [verse(10), verse(12)], fromMain: { $0 }, toMain: { $0 }
        )
        let rows = LampReaderParallelRows.rows(
            main: [verse(10), verse(12)],
            companions: [identity, alsoHasEleven, leavesItOut]
        )

        #expect(rows.map(\.number) == [10, 11, 12])
        #expect(rows[1].main == nil)
        #expect(rows[1].companions.map { $0?.number } == [11, 11, nil])
        #expect(rows[2].companions.map { $0?.number } == [12, 12, 12])
        #expect(rows.allSatisfy { $0.companions.count == 3 })
    }
}
