import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// Reader text formatted for pasting into notes and documents: the verse
/// numbers and note markers shown beside it never reach the citation.
struct LampReaderCitationFormatterTests {
    @Test func formatsCleanReaderCitations() throws {
        let verses = [
            LampReaderCitationVerse(number: 1, text: "In the beginning was the Word,", displayPrefix: "1*"),
            LampReaderCitationVerse(number: 2, text: "and the Word was with God,", displayPrefix: "2✎"),
            LampReaderCitationVerse(number: 3, text: "and the Word was God.", displayPrefix: "3▣"),
        ]

        #expect(LampReaderCitationFormatter.citation(
            bookName: "John",
            chapterNumber: 1,
            verses: verses,
            translationName: "ESVs"
        ) == "(John 1:1-3 ESV)\n\"In the beginning was the Word, and the Word was with God, and the Word was God.\"")

        let selected = "beginning was the Word, 2✎ and the Word was with God, 3▣ and the Word"
        #expect(LampReaderCitationFormatter.citation(
            bookName: "John",
            chapterNumber: 1,
            verses: verses,
            translationName: "ESVs",
            selectedDisplayText: selected
        ) == "(John 1:1-3 ESV)\n\"beginning was the Word, and the Word was with God, and the Word\"")
    }

    @Test func citationTranslationNamesOnlyDropTheStrongsSuffix() {
        #expect(LampReaderCitationFormatter.citationTranslationName("ESVs") == "ESV")
        #expect(LampReaderCitationFormatter.citationTranslationName("KJV") == "KJV")
        #expect(LampReaderCitationFormatter.citationTranslationName("World English Scriptures") == "World English Scriptures")
    }
}
