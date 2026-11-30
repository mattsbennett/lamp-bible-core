import Foundation
import Testing
@testable import LampCore

/// A Strong's word marked or shown whole: an offset inside a Character
/// widens to it (record 0090's grapheme rule), the start back and the end
/// forward, in search's marked text and in the analysis's verse snippet.
struct LampStrongsGraphemeTests {
    /// "בְּרֵאשִׁית בָּרָא", pointed: בְּ 0..<3, רֵ 3..<5, א 5..<6, שִׁ 6..<9,
    /// י 9..<10, ת 10..<11, space 11..<12, בָּ 12..<15, רָ 15..<17, א 17..<18.
    private static let verse = "\u{5D1}\u{5B0}\u{5BC}\u{5E8}\u{5B5}\u{5D0}\u{5E9}\u{5C1}\u{5B4}\u{5D9}\u{5EA} \u{5D1}\u{5B8}\u{5BC}\u{5E8}\u{5B8}\u{5D0}"

    private static func scalars(_ range: Range<Int>) -> [Unicode.Scalar] {
        Array(Array(verse.unicodeScalars)[range])
    }

    private static func tag(_ start: Int, _ end: Int) -> String {
        #"[{"type":"strongs","start":\#(start),"end":\#(end),"data":{"strongs":"H7225"}}]"#
    }

    @Test func aTagEndingInsideAPointedLetterMarksTheWholeLetter() {
        let marked = LampStrongsSearch.markedText(Self.verse, annotationsJSON: Self.tag(0, 7), key: "H7225")
        let expected = Array("<mark>".unicodeScalars) + Self.scalars(0..<9) + Array("</mark>".unicodeScalars) + Self.scalars(9..<18)
        #expect(Array(marked.unicodeScalars) == expected)
    }

    @Test func aTagStartingInsideAPointedLetterMarksTheWholeLetter() {
        let marked = LampStrongsSearch.markedText(Self.verse, annotationsJSON: Self.tag(13, 18), key: "H7225")
        let expected = Self.scalars(0..<12) + Array("<mark>".unicodeScalars) + Self.scalars(12..<18) + Array("</mark>".unicodeScalars)
        #expect(Array(marked.unicodeScalars) == expected)
    }

    @Test func aSnippetsWordInsidePointedLettersIsWidenedToThem() {
        let snippet = LampStrongsContext.snippet(of: Self.verse, from: 1, to: 7)
        #expect(Array(snippet.before.unicodeScalars) == [])
        #expect(Array(snippet.word.unicodeScalars) == Self.scalars(0..<9))
        #expect(Array(snippet.after.unicodeScalars) == Self.scalars(9..<18))
        // An empty span inside a letter stays empty: it names no word.
        #expect(LampStrongsContext.snippet(of: Self.verse, from: 7, to: 7).word.isEmpty)
    }
}
