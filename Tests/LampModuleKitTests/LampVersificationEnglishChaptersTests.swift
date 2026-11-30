import Foundation
import Testing
@testable import LampModuleKit

/// A commentary is keyed to the English scheme, so a panel beside a reader
/// in another numbering asks for the English chapters the reader's chapter
/// is, not for its number: the Septuagint's Psalm 50 is the English
/// Psalm 51, and the English Psalm 50 is another psalm.
struct LampVersificationEnglishChaptersTests {
    private typealias Chapter = LampVersification.Chapter

    private let english = LampVersification.standard(.english)
    private let original = LampVersification.standard(.original)
    private let septuagint = LampVersification.standard(.septuagint)

    private func chapters(_ chapter: Int, of book: Int, in source: LampVersification) -> [Chapter] {
        LampVersification.englishChapters(covering: chapter, of: book, in: source)
    }

    @Test func opensTheSeptuagintsPsalm50AsTheEnglish51() {
        #expect(chapters(50, of: 19, in: septuagint) == [Chapter(book: 19, chapter: 51)])
    }

    /// The Septuagint joins the English Psalms 9 and 10 as its 9, and 114
    /// and 115 as its 113.
    @Test func givesBothEnglishPsalmsOfAJoinedOne() {
        #expect(chapters(9, of: 19, in: septuagint)
            == [Chapter(book: 19, chapter: 9), Chapter(book: 19, chapter: 10)])
        #expect(chapters(113, of: 19, in: septuagint)
            == [Chapter(book: 19, chapter: 114), Chapter(book: 19, chapter: 115)])
    }

    /// The original's Malachi 3 runs to verse 24, of which 19–24 are the
    /// English 4:1–6; its Joel 3 is only the English 2:28–32.
    @Test func followsAChapterAcrossTheEnglishDivision() {
        #expect(chapters(3, of: 39, in: original)
            == [Chapter(book: 39, chapter: 3), Chapter(book: 39, chapter: 4)])
        #expect(chapters(3, of: 29, in: original) == [Chapter(book: 29, chapter: 2)])
        #expect(chapters(4, of: 29, in: original) == [Chapter(book: 29, chapter: 3)])
    }

    /// The Septuagint numbers Nehemiah as Ezra 11–23: its Ezra 13 is the
    /// original's Nehemiah 3, which the English divides as 3 and 4:1–6.
    @Test func followsAChapterIntoAnotherBook() {
        #expect(chapters(13, of: 15, in: septuagint)
            == [Chapter(book: 16, chapter: 3), Chapter(book: 16, chapter: 4)])
    }

    /// English, and a numbering the same as English however it was given,
    /// is the chapter itself.
    @Test func keepsTheChapterInTheEnglishNumbering() {
        #expect(chapters(50, of: 19, in: english) == [Chapter(book: 19, chapter: 50)])
        #expect(chapters(4, of: 39, in: english) == [Chapter(book: 39, chapter: 4)])
        #expect(chapters(50, of: 19, in: english.departing(by: []))
            == [Chapter(book: 19, chapter: 50)])
    }

    /// A chapter the numbering lacks is none, and so is one no English
    /// chapter holds: the Septuagint's Psalm 151.
    @Test func givesNoChapterWhereThereIsNone() {
        #expect(chapters(151, of: 19, in: english).isEmpty)
        #expect(chapters(51, of: 1, in: septuagint).isEmpty)
        #expect(chapters(5, of: 39, in: original).isEmpty)
        #expect(septuagint.verseCounts[19]?[151] != nil)
        #expect(chapters(151, of: 19, in: septuagint).isEmpty)
    }

    /// A verse 0 the numbering titles is a verse of its chapter: the
    /// Septuagint's Psalm 147 begins at 147:0, the English 147:12. A
    /// translation whose own line gives its Psalm 4 title the end of the
    /// original's Psalm 3 reaches the English Psalm 3 by that title alone.
    @Test func countsATitleAsAVerseOfItsChapter() {
        #expect(septuagint.verses(from: 19_147_000, through: 19_147_999).first == 19_147_000)
        #expect(chapters(147, of: 19, in: septuagint) == [Chapter(book: 19, chapter: 147)])
        let titled = english.departing(by: ["PSA 4:0 = PSA 3:9"])
        #expect(titled.has(19_004_000))
        #expect(chapters(4, of: 19, in: titled)
            == [Chapter(book: 19, chapter: 3), Chapter(book: 19, chapter: 4)])
    }

    /// The first chapter is where a reader opening the chapter's first verse
    /// in English would land (`readerOpens`).
    @Test func agreesWithWhereTheReaderOpensTheFirstVerse() throws {
        let cases: [(LampVersification, Int, Int)] = [
            (septuagint, 19, 50), (septuagint, 19, 9), (septuagint, 19, 113),
            (septuagint, 19, 147), (septuagint, 15, 13),
            (original, 39, 3), (original, 29, 3), (english, 19, 50),
        ]
        for (source, book, chapter) in cases {
            let head = book * 1_000_000 + chapter * 1_000
            let first = try #require(source.verses(from: head, through: head + 999).first)
            let opened = try #require(LampVersification.readerOpens(
                first, from: source, in: english, holds: { _ in true }
            ))
            let mapped = chapters(chapter, of: book, in: source)
            #expect(mapped.first == Chapter(book: opened.start / 1_000_000, chapter: opened.start / 1_000 % 1_000),
                "\(book) \(chapter)")
        }
    }
}
