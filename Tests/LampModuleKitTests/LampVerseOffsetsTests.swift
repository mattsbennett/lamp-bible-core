import Foundation
import Testing
@testable import LampModuleKit

/// A stored code-point offset turned into each unit a reader draws by, and
/// back, held to what Swift's own views count.
struct LampVerseOffsetsTests {
    static let texts = [
        "In the beginning God created.",
        "Sch\u{F6}pfung, cafe\u{301} and na\u{EF}ve.",
        "בְּרֵאשִׁית בָּרָא אֱלֹהִים.",
        "A \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} family, \u{1F44D}\u{1F3FD} and \u{1F3F3}\u{FE0F}\u{200D}\u{1F308}.",
        "",
    ]

    /// The index a code point is found at through the table is the one a
    /// walk from the start finds, at every offset, and reads back; every
    /// slice is the walk's. Held for a native string, one bridged from
    /// `NSString` and one `JSONSerialization` hands back; and an index made
    /// from the bridged copy slices the caller's own string alike.
    @Test(arguments: texts)
    func everyIndexIsTheOneAWalkFinds(_ text: String) throws {
        let parsed = try #require(try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: [text])) as? [String]).first
        for given in [text, NSString(string: text) as String, try #require(parsed)] {
            let offsets = LampVerseOffsets(given)
            let count = given.unicodeScalars.count
            func walk(_ offset: Int) -> String.Index { given.unicodeScalars.index(given.startIndex, offsetBy: offset) }
            for offset in 0...count {
                let index = try #require(offsets.index(ofScalar: offset))
                #expect(index == walk(offset), "\(offset) in \(given.debugDescription)")
                #expect(offsets.scalarOffset(of: walk(offset)) == offset)
                #expect(String(given.unicodeScalars[index...]) == String(given.unicodeScalars[walk(offset)...]))
                for end in offset...count {
                    #expect(offsets.substring(fromScalar: offset, to: end) == String(given.unicodeScalars[walk(offset)..<walk(end)]))
                }
            }
            #expect(offsets.index(ofScalar: count + 1) == nil)
        }
    }

    @Test(arguments: texts)
    func everyCodePointConvertsAsSwiftCountsIt(_ text: String) throws {
        let offsets = LampVerseOffsets(text)
        let scalars = Array(text.unicodeScalars)
        #expect(offsets.scalarCount == scalars.count)
        #expect(offsets.characterCount == text.count)
        #expect(offsets.utf16Count == text.utf16.count)

        // Where each Character begins, in code points, counted here.
        var characterStarts: [Int] = []
        var position = 0
        for character in text {
            characterStarts.append(position)
            position += character.unicodeScalars.count
        }
        characterStarts.append(position)

        for scalar in 0...scalars.count {
            let index = try #require(offsets.index(ofScalar: scalar))
            #expect(String(text.unicodeScalars[..<index]) == String(String.UnicodeScalarView(scalars[..<scalar])))
            #expect(offsets.scalarOffset(of: index) == scalar)

            let utf16 = try #require(offsets.utf16Offset(ofScalar: scalar))
            #expect(utf16 == String(String.UnicodeScalarView(scalars[..<scalar])).utf16.count)
            #expect(offsets.scalarOffset(ofUTF16: utf16) == scalar)

            // Inside a Character, the Character holding it.
            let character = try #require(offsets.characterOffset(ofScalar: scalar))
            #expect(character == characterStarts.lastIndex { $0 <= scalar })
            #expect(offsets.isCharacterBoundary(scalar: scalar) == characterStarts.contains(scalar))
        }
        for character in 0...text.count {
            #expect(offsets.scalarOffset(ofCharacter: character) == characterStarts[character])
        }

        for bad in [-1, scalars.count + 1] {
            #expect(offsets.index(ofScalar: bad) == nil)
            #expect(offsets.utf16Offset(ofScalar: bad) == nil)
            #expect(offsets.characterOffset(ofScalar: bad) == nil)
        }
        #expect(offsets.scalarOffset(ofCharacter: text.count + 1) == nil)
        #expect(offsets.scalarOffset(ofUTF16: text.utf16.count + 1) == nil)
    }

    @Test func aWordIsCutByCodePointsAndAnOffsetInsideAUnitRoundsDown() {
        let text = "בְּרֵאשִׁית בָּרָא 👍🏽"
        let offsets = LampVerseOffsets(text)
        #expect(offsets.substring(fromScalar: 12, to: 18) == "בָּרָא")
        #expect(offsets.substring(fromScalar: 0, to: 11) == "בְּרֵאשִׁית")
        #expect(offsets.substring(fromScalar: 3, to: 2) == nil)
        // The code point after ב is its dagesh, inside the first Character.
        #expect(offsets.characterOffset(ofScalar: 1) == 0)
        #expect(!offsets.isCharacterBoundary(scalar: 1))
        // 👍 is two UTF-16 units; a location between them is the code point holding it.
        let thumb = 19
        #expect(offsets.utf16Offset(ofScalar: thumb) == 19)
        #expect(offsets.scalarOffset(ofUTF16: 20) == thumb)
        #expect(offsets.scalarOffset(ofUTF16: 21) == thumb + 1)
    }

    /// The collector's text builder counts its own Characters, and a verse's
    /// offsets are converted by them.
    @Test func charactersAlreadyCountedAreTheOnesConverted() {
        let characters: [Character] = ["a", "e\u{301}", " ", "ש\u{5C1}\u{5B4}"]
        let offsets = LampVerseOffsets(characters: characters)
        #expect(offsets.text == "ae\u{301} ש\u{5C1}\u{5B4}")
        #expect(offsets.characterCount == 4)
        #expect((0...4).map { offsets.scalarOffset(ofCharacter: $0) } == [0, 1, 3, 4, 7])
    }
}
