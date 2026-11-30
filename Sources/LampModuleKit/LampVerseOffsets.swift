import Foundation

/// A verse's text, addressed the way its stored offsets address it: by
/// Unicode scalar (code point). Annotation `start`/`end`, `footnote_refs`
/// offsets and every other offset into a translation verse's `content.text`
/// count code points, as a book's and a commentary's do.
///
/// A reader rarely draws by code point: AppKit and UIKit index by UTF-16
/// unit, and Swift's own `String` by `Character`. This turns a stored offset
/// into each of those and back, one way for both apps, so neither counts a
/// pointed Hebrew word — eleven code points and six Characters — its own way.
///
/// Every conversion is exact where the offset falls on a boundary of the
/// unit converted to. One that falls inside a unit (a code point between a
/// letter and its vowel point, asked for as a Character; a UTF-16 location
/// between the halves of a surrogate pair) is rounded down to the start of
/// the unit holding it. An offset outside the text is nil.
public struct LampVerseOffsets: Sendable {
    public let text: String
    public let scalarCount: Int
    public let characterCount: Int
    public let utf16Count: Int
    /// The code points before each Character, and then all of them: one
    /// more entry than there are Characters. Empty where every Character is
    /// one code point, when the two counts are the same.
    private let characterStarts: [Int]
    /// The UTF-16 units before each code point, and then all of them. Empty
    /// where every code point is one unit.
    private let utf16Starts: [Int]

    public init(_ text: String) {
        self.init(text: text, characters: nil)
    }

    /// `text` as `characters`, Characters already counted. The translation
    /// collector's text builder counts its own, which are what its offsets
    /// count, and a string made of them is read by them.
    init(characters: [Character]) {
        self.init(text: String(characters), characters: characters)
    }

    private init(text: String, characters: [Character]?) {
        self.text = text
        var scalarCount = 0
        var utf16Count = 0
        var utf16Starts: [Int] = []
        for scalar in text.unicodeScalars {
            let width = UTF16.width(scalar)
            if width != 1, utf16Starts.isEmpty {
                // The first code point of two units: every earlier one was one.
                utf16Starts = Array(0...scalarCount)
            }
            utf16Count += width
            scalarCount += 1
            if !utf16Starts.isEmpty { utf16Starts.append(utf16Count) }
        }
        self.scalarCount = scalarCount
        self.utf16Count = utf16Count
        self.utf16Starts = utf16Starts

        var characterCount = 0
        var characterStarts: [Int] = []
        var scalarsSoFar = 0
        func count(_ character: Character) {
            let width = character.unicodeScalars.count
            if width != 1, characterStarts.isEmpty {
                characterStarts = Array(0...characterCount)
            }
            scalarsSoFar += width
            characterCount += 1
            if !characterStarts.isEmpty { characterStarts.append(scalarsSoFar) }
        }
        if let characters {
            characters.forEach(count)
        } else {
            text.forEach(count)
        }
        self.characterCount = characterCount
        self.characterStarts = characterStarts
    }

    // MARK: From a code point

    /// The index in `text` of the code point at `offset`; `text.endIndex`
    /// at `scalarCount`. Slice `text.unicodeScalars` with it: `String`'s own
    /// subscript rounds an index inside a Character down to the Character.
    ///
    /// Found through the UTF-16 table, by `String.Index(utf16Offset:in:)`,
    /// which `String` answers without walking from the start: from its own
    /// UTF-16 breadcrumbs in a native string, at once in a bridged one.
    /// Walked from the start on every call, as it was, a dense verse's tags
    /// cost time growing as their square (the Mac's finding). The index is
    /// one into `text`'s own storage, so a caller's copy of the string it
    /// was made from takes it too.
    public func index(ofScalar offset: Int) -> String.Index? {
        guard let location = utf16Offset(ofScalar: offset) else { return nil }
        return String.Index(utf16Offset: location, in: text)
    }

    /// The UTF-16 location of the code point at `offset`: an `NSRange`'s.
    public func utf16Offset(ofScalar offset: Int) -> Int? {
        guard (0...scalarCount).contains(offset) else { return nil }
        return utf16Starts.isEmpty ? offset : utf16Starts[offset]
    }

    /// Which Character the code point at `offset` begins or falls inside.
    public func characterOffset(ofScalar offset: Int) -> Int? {
        guard (0...scalarCount).contains(offset) else { return nil }
        return characterStarts.isEmpty ? offset : Self.lastStart(atOrBefore: offset, in: characterStarts)
    }

    /// Whether `offset` falls between two Characters, or at either end.
    public func isCharacterBoundary(scalar offset: Int) -> Bool {
        guard let character = characterOffset(ofScalar: offset) else { return false }
        return scalarOffset(ofCharacter: character) == offset
    }

    /// Where a marker at `offset` is drawn: `offset` itself on a boundary,
    /// and inside a Character, that Character's end, so a marker never
    /// splits a letter from its marks (record 0090's grapheme rule). Nil
    /// outside the text.
    public func characterEnd(atOrAfterScalar offset: Int) -> Int? {
        guard let character = characterOffset(ofScalar: offset) else { return nil }
        let start = scalarOffset(ofCharacter: character)
        return start == offset ? offset : scalarOffset(ofCharacter: character + 1)
    }

    /// The code points of every Character `range` touches: its start moved
    /// back to the start of the Character holding it, its end forward to
    /// that Character's end (record 0090's grapheme rule for a range). Nil
    /// where either end is outside the text.
    public func characterRange(around range: Range<Int>) -> Range<Int>? {
        guard let character = characterOffset(ofScalar: range.lowerBound),
              let lower = scalarOffset(ofCharacter: character),
              let upper = characterEnd(atOrAfterScalar: range.upperBound)
        else { return nil }
        return lower..<upper
    }

    /// The text between two code-point offsets, or nil where either is
    /// outside it or they are out of order.
    public func substring(fromScalar start: Int, to end: Int) -> String? {
        guard start <= end, let lower = index(ofScalar: start), let upper = index(ofScalar: end) else { return nil }
        return String(text.unicodeScalars[lower..<upper])
    }

    // MARK: To a code point

    /// The code-point offset of `index`, rounded down to the code point
    /// holding it.
    public func scalarOffset(of index: String.Index) -> Int? {
        guard index >= text.startIndex, index <= text.endIndex else { return nil }
        return scalarOffset(ofUTF16: index.utf16Offset(in: text))
    }

    /// The code-point offset of a UTF-16 location.
    public func scalarOffset(ofUTF16 offset: Int) -> Int? {
        guard (0...utf16Count).contains(offset) else { return nil }
        return utf16Starts.isEmpty ? offset : Self.lastStart(atOrBefore: offset, in: utf16Starts)
    }

    /// The code-point offset where the Character at `offset` begins.
    public func scalarOffset(ofCharacter offset: Int) -> Int? {
        guard (0...characterCount).contains(offset) else { return nil }
        return characterStarts.isEmpty ? offset : characterStarts[offset]
    }

    /// The position in `starts`, ascending, of the last value at or before
    /// `value`.
    private static func lastStart(atOrBefore value: Int, in starts: [Int]) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= value {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }
}
