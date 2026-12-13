import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// A translation verse's stored offsets count code points. Placed by
/// `Character`, as the reader used to, a note in a verse with a combining
/// mark before it lands short of its word, or past the verse's end and is
/// dropped. These verses are the ones where the units part company. How the
/// Mac draws them into AppKit text is tested there (`VerseCodePointOffsetTests`).
struct LampReaderVerseLayoutTests {
    /// A verse cut where a note belongs: the words up to the marker, and the
    /// words after it.
    struct Fixture: CustomTestStringConvertible, Sendable {
        let name: String
        let before: String
        let after: String
        var text: String { before + after }
        /// Where the note is stored: code points before the marker.
        var offset: Int { before.unicodeScalars.count }
        var testDescription: String { name }
    }

    static let fixtures: [Fixture] = [
        // Pointed Hebrew: בְּרֵאשִׁית is eleven code points and six Characters.
        Fixture(name: "pointed Hebrew", before: "בְּרֵאשִׁית בָּרָא", after: " אֱלֹהִים אֵת הַשָּׁמַיִם"),
        // Greek with its accents and breathings written as separate marks.
        Fixture(
            name: "decomposed Greek",
            before: "Ἐν ἀρχῇ".decomposedStringWithCanonicalMapping,
            after: " ἦν ὁ λόγος, καὶ ὁ λόγος ἦν πρὸς τὸν θεόν.".decomposedStringWithCanonicalMapping
        ),
        // A family: five code points, eight UTF-16 units, one Character.
        Fixture(
            name: "emoji ZWJ sequence",
            before: "A \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} family",
            after: " came to the \u{1F44D}\u{1F3FD} feast."
        ),
        Fixture(name: "decomposed e-acute", before: "The cafe\u{301}", after: " was open, and the cafe\u{301} full."),
    ]

    /// The verse with a "·" put in at each insertion, as the reader puts in
    /// a note's letter.
    private func marked(_ text: String, _ insertions: [LampReaderFootnoteMarks.Insertion]) -> String {
        let result = NSMutableAttributedString(string: text)
        for insertion in insertions {
            result.insert(NSAttributedString(string: "·"), at: insertion.location)
        }
        return result.string
    }

    /// Where the reader puts a verse's note markers, by core's layout
    /// (`LampReaderVerseLayout`), furthest first, each numbered by the order
    /// drawn.
    private func placed(_ text: String, markedAt offsets: [Int]) -> [LampReaderFootnoteMarks.Insertion] {
        placed(LampVerseOffsets(text), markedAt: offsets)
    }

    private func placed(_ verse: LampVerseOffsets, markedAt offsets: [Int]) -> [LampReaderFootnoteMarks.Insertion] {
        LampReaderVerseLayout(offsets: verse, poetry: nil, footnoteOffsets: offsets).insertions()
    }

    /// A verse laid out by `lines`.
    private func laidOut(_ text: String, lines: [LampVerseLine], markedAt offsets: [Int]) -> LampReaderVerseLayout {
        LampReaderVerseLayout(
            offsets: LampVerseOffsets(text), poetry: LampVersePoetry(indent: 1, lines: lines), footnoteOffsets: offsets
        )
    }

    /// Compared code point by code point: `String`'s own `==` is canonical
    /// equivalence, which would let a precomposed and a decomposed spelling
    /// pass for each other.
    private func scalars(_ text: String) -> [Unicode.Scalar] { Array(text.unicodeScalars) }

    @Test(arguments: fixtures)
    func aNoteAfterCombiningMarksLandsAfterItsWord(_ fixture: Fixture) {
        #expect(fixture.offset > fixture.before.count, "a fixture whose two counts differ")
        let found = placed(fixture.text, markedAt: [fixture.offset])
        #expect(found.count == 1, "not dropped")
        #expect(scalars(marked(fixture.text, found)) == scalars(fixture.before + "·" + fixture.after))
    }

    /// Two notes, the second after the first word of the rest, so both the
    /// insertion order and the second's position are counted past marks.
    @Test(arguments: fixtures)
    func twoNotesEachLandAfterTheirWords(_ fixture: Fixture) throws {
        let space = try #require(fixture.after.dropFirst().firstIndex(of: " "))
        let secondWord = String(fixture.after[..<space])
        let rest = String(fixture.after[space...])
        let second = fixture.offset + secondWord.unicodeScalars.count
        let found = placed(fixture.text, markedAt: [fixture.offset, second])
        #expect(found.map(\.index) == [1, 0])
        #expect(scalars(marked(fixture.text, found)) == scalars(fixture.before + "·" + secondWord + "·" + rest))
    }

    /// A note after the verse's last word, one past its last code point, as
    /// the BSB marks many: placed by Character it is past the end and dropped.
    @Test(arguments: fixtures)
    func aNoteAfterTheLastWordIsKept(_ fixture: Fixture) {
        let found = placed(fixture.before, markedAt: [fixture.offset])
        #expect(scalars(marked(fixture.before, found)) == scalars(fixture.before + "·"))
    }

    /// A verse drawn in two lines, the second after its first word: the
    /// note's offset a code point, it lands after its word in the second
    /// line, and the drawn verse breaks at the space between the lines.
    @Test(arguments: fixtures)
    func aNoteInALaterLineLandsAfterItsWord(_ fixture: Fixture) throws {
        let firstSpace = try #require(fixture.before.firstIndex(of: " "))
        let secondLine = fixture.before[...firstSpace].unicodeScalars.count
        let lines = [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: secondLine, indent: 2)]
        let layout = laidOut(fixture.text, lines: lines, markedAt: [fixture.offset])
        let space = fixture.before[..<firstSpace].utf16.count
        #expect(layout.lines == [LampReaderVerseLayout.Line(start: space + 1, replacesJoiningSpace: true, indent: 2, stanzaBreak: false)])
        #expect(scalars(marked(fixture.text, layout.insertions()))
            == scalars(fixture.before + "·" + fixture.after))
    }

    /// Core's rule (record 0090), which amends 0098's: a note at a line's
    /// start belongs to the line before, drawn at the end of its words,
    /// ahead of the space the break is drawn on; so does one stored after
    /// that space. The reader's old runs gave it to the line after.
    @Test(arguments: fixtures)
    func aNoteAtALinesStartIsDrawnAtTheEndOfTheLineBefore(_ fixture: Fixture) throws {
        // The second line is the words after the note; the space before them
        // parts the lines.
        #expect(fixture.after.hasPrefix(" "))
        let lineStart = fixture.offset + 1
        let lines = [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: lineStart, indent: 1)]
        for stored in [lineStart, fixture.offset] {
            let layout = laidOut(fixture.text, lines: lines, markedAt: [stored])
            let insertions = layout.insertions()
            #expect(insertions.map(\.location) == [fixture.before.utf16.count], "stored at \(stored)")
            #expect(scalars(marked(fixture.text, insertions)) == scalars(fixture.before + "·" + fixture.after))
        }
    }

    // MARK: An offset inside a Character

    /// A note stored between a letter and its marks — which core's collector
    /// never writes, but a converter or a hand-made module can — goes after
    /// the whole Character, never between ב and its dagesh.
    @Test func aNoteInsideACharacterGoesAfterIt() {
        let cases: [(before: String, inside: String, after: String)] = [
            ("בְּרֵאשִׁית ", "בָּ", "רָא"),
            ("Ἐν ".decomposedStringWithCanonicalMapping, "ἀ".decomposedStringWithCanonicalMapping,
             "ρχῇ".decomposedStringWithCanonicalMapping),
            ("A ", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", " family"),
            ("The caf", "e\u{301}", " was open"),
        ]
        for (before, inside, after) in cases {
            let text = before + inside + after
            let start = before.unicodeScalars.count
            for into in 1..<inside.unicodeScalars.count {
                let offsets = LampVerseOffsets(text)
                #expect(!offsets.isCharacterBoundary(scalar: start + into))
                #expect(offsets.characterEnd(atOrAfterScalar: start + into) == start + inside.unicodeScalars.count)

                let found = placed(text, markedAt: [start + into])
                #expect(scalars(marked(text, found)) == scalars(before + inside + "·" + after), "\(inside)")
            }
        }
    }

    /// Inside the last Character of a line, the note is put at that
    /// Character's end, which stays on the line, ahead of the break; inside
    /// the verse's last Character, at the verse's end.
    @Test func aNoteInsideALinesLastCharacterStaysOnThatLine() {
        // תֹהוּ וָבֹהוּ: each word ends in a vav and its dagesh, one Character.
        let firstWord = "\u{05EA}\u{05B9}\u{05D4}\u{05D5}\u{05BC}"
        let rest = " \u{05D5}\u{05B8}\u{05D1}\u{05B9}\u{05D4}\u{05D5}\u{05BC}"
        let text = firstWord + rest
        let inside = firstWord.unicodeScalars.count - 1  // between ו and its dagesh
        #expect(!LampVerseOffsets(text).isCharacterBoundary(scalar: inside))
        let lines = [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: firstWord.unicodeScalars.count + 1, indent: 2)]
        let layout = laidOut(text, lines: lines, markedAt: [inside])
        #expect(layout.insertions().map(\.location) == [firstWord.utf16.count])
        #expect(scalars(marked(text, layout.insertions())) == scalars(firstWord + "·" + rest))

        // Inside the verse's last Character: after it, at the verse's end.
        let lastInside = text.unicodeScalars.count - 1
        let whole = laidOut(text, lines: lines, markedAt: [lastInside]).insertions()
        #expect(scalars(marked(text, whole)) == scalars(text + "·"))
    }

    // MARK: Ranges: tags, the words of Jesus, Strong's words

    @Test(arguments: fixtures)
    func aTagAfterCombiningMarksCoversItsWord(_ fixture: Fixture) throws {
        // The word after the note: the tag a Strong's number or a red letter
        // would put on it.
        let space = try #require(fixture.after.dropFirst().firstIndex(of: " "))
        let word = String(fixture.after[fixture.after.index(after: fixture.after.startIndex)..<space])
        let start = fixture.offset + 1
        let end = start + word.unicodeScalars.count
        let offsets = LampVerseOffsets(fixture.text)

        let range = try #require(offsets.utf16Range(fromScalar: start, to: end))
        #expect(scalars((fixture.text as NSString).substring(with: range)) == scalars(word))
        #expect(offsets.wholeCharacters(fromScalar: start, to: end) == start..<end)
        #expect(offsets.substring(fromScalar: start, to: end).map(scalars) == scalars(word))
    }

    /// A tag whose ends fall inside Characters covers every Character it
    /// touches: its start back, its end on.
    @Test func aTagInsideCharactersCoversThemWhole() throws {
        let text = "בְּרֵאשִׁית בָּרָא אֱלֹהִים"
        let offsets = LampVerseOffsets(text)
        // בָּרָא is code points 12..<18: בָּ 12..<15, רָ 15..<17, א 17. A tag
        // from 13 (inside בָּ) to 16 (between ר and its qamats) covers
        // בָּרָ whole.
        #expect(!offsets.isCharacterBoundary(scalar: 13) && !offsets.isCharacterBoundary(scalar: 16))
        #expect(offsets.wholeCharacters(fromScalar: 13, to: 16) == 12..<17)
        let range = try #require(offsets.utf16Range(fromScalar: 13, to: 16))
        #expect(
            scalars((text as NSString).substring(with: range))
                == Array(text.unicodeScalars)[12..<17].map { $0 }
        )
        #expect(offsets.wholeCharacters(fromScalar: 12, to: 18) == 12..<18)

        let cafe = "The cafe\u{301} was"
        let cafeOffsets = LampVerseOffsets(cafe)
        // "cafe" without its accent: 4..<8 ends between e and U+0301.
        let cafeRange = try #require(cafeOffsets.utf16Range(fromScalar: 4, to: 8))
        #expect(scalars((cafe as NSString).substring(with: cafeRange)) == scalars("cafe\u{301}"))

        let family = "A \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} family"
        let familyOffsets = LampVerseOffsets(family)
        // Just the woman, in the middle of the family.
        let familyRange = try #require(familyOffsets.utf16Range(fromScalar: 4, to: 5))
        #expect((family as NSString).substring(with: familyRange) == "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}")

        #expect(offsets.utf16Range(fromScalar: -1, to: 3) == nil)
        #expect(offsets.utf16Range(fromScalar: 0, to: offsets.scalarCount + 1) == nil)
        #expect(offsets.utf16Range(fromScalar: 5, to: 4) == nil)
    }

    /// The reader's own ranges — a highlight, a poetry run — are Characters,
    /// and reach the text view through the same counts.
    @Test func aCharacterRangeIsTheCharactersItNames() throws {
        let text = "בְּרֵאשִׁית בָּרָא אֱלֹהִים"
        let offsets = LampVerseOffsets(text)
        // בָּרָא is Characters 7..<10.
        let range = try #require(offsets.utf16Range(fromCharacter: 7, to: 10))
        #expect((text as NSString).substring(with: range) == "בָּרָא")
        #expect(offsets.utf16Range(fromCharacter: 0, to: text.count + 1) == nil)
    }

    /// A line marking Strong's words (the Septuagint section's Greek): spans
    /// in code points, widened, in order, without overlaps.
    @Test func aMarkedLinesSpansAreWholeCharacters() {
        let greek = "Ἐν ἀρχῇ ἦν ὁ λόγος".decomposedStringWithCanonicalMapping
        let offsets = LampVerseOffsets(greek)
        func span(_ word: String) -> Range<Int> {
            let decomposed = word.decomposedStringWithCanonicalMapping
            let scalarsOfGreek = Array(greek.unicodeScalars)
            let scalarsOfWord = Array(decomposed.unicodeScalars)
            let start = (0...(scalarsOfGreek.count - scalarsOfWord.count)).first {
                Array(scalarsOfGreek[$0..<($0 + scalarsOfWord.count)]) == scalarsOfWord
            }!
            return start..<(start + scalarsOfWord.count)
        }
        let logos = span("λόγος")
        let arche = span("ἀρχῇ")
        // λόγος tagged exactly; ἀρχῇ tagged from inside its first Character
        // to inside its last; one past the end; one overlapping λόγος.
        let found = offsets.wholeCharacterSpans([
            logos,
            (arche.lowerBound + 1)..<(arche.upperBound - 1),
            0..<(offsets.scalarCount + 1),
            (logos.lowerBound + 1)..<logos.upperBound,
        ])
        #expect(found == [arche, logos])
        let words = found.map { offsets.substring(fromScalar: $0.lowerBound, to: $0.upperBound)! }
        #expect(words.map(scalars) == ["ἀρχῇ", "λόγος"].map { scalars($0.decomposedStringWithCanonicalMapping) })
    }

    // MARK: A Bible imported while core counted Characters (record 0090)

    /// בְּרֵאשִׁית בָּרָא אֱלֹהִים, tagged on its second and third words, with a
    /// note after the second, offsets counted in Characters or code points.
    private func hebrewVerse(countingCharacters: Bool) -> (
        text: String, annotations: [LampVerseAnnotation], note: Int, before: String, after: String
    ) {
        let before = "בְּרֵאשִׁית בָּרָא"
        let after = " אֱלֹהִים"
        let text = before + after
        let first = "בְּרֵאשִׁית "
        let second = "בָּרָא"
        let third = "אֱלֹהִים"
        func count(_ piece: String) -> Int { countingCharacters ? piece.count : piece.unicodeScalars.count }
        let secondStart = count(first)
        let thirdStart = count(before) + 1
        let annotations = [
            LampVerseAnnotation(
                kind: "strongs", startOffset: secondStart, endOffset: secondStart + count(second),
                text: second, strongs: "H1254"
            ),
            LampVerseAnnotation(
                kind: "strongs", startOffset: thirdStart, endOffset: thirdStart + count(third),
                text: third, strongs: "H430"
            ),
        ]
        return (text, annotations, count(before), before, after)
    }

    @Test func anOldImportsVerseIsReadByCharacters() throws {
        let verse = hebrewVerse(countingCharacters: true)
        let offsets = LampVerseOffsets(verse.text)
        #expect(LampVerseOffsetUnits.countsCharacters(verse.annotations, in: offsets))

        let moved = LampVerseOffsetUnits.inCodePoints(verse.annotations, in: offsets)
        let words = try moved.map { try #require(offsets.substring(fromScalar: $0.startOffset, to: $0.endOffset)) }
        #expect(words == ["בָּרָא", "אֱלֹהִים"])
        #expect(moved.map(\.strongs) == ["H1254", "H430"])

        let marks = LampVerseOffsetUnits.footnoteOffsets([verse.note], taggedBy: verse.annotations, in: offsets)
        #expect(marks == [verse.before.unicodeScalars.count])
        let found = placed(offsets, markedAt: marks)
        #expect(scalars(marked(verse.text, found)) == scalars(verse.before + "·" + verse.after))
    }

    @Test func anOldImportKeepsGlossesAndSubKeysWhenMovingTags() {
        func tags(_ first: Range<Int>, _ second: Range<Int>) -> [LampVerseAnnotation] {
            [
                LampVerseAnnotation(
                    kind: "strongs", startOffset: first.lowerBound, endOffset: first.upperBound,
                    text: "בְּרֵאשִׁית", strongs: "H9003,H7225", gloss: "in beginning", subKey: ",H7225G"
                ),
                LampVerseAnnotation(
                    kind: "strongs", startOffset: second.lowerBound, endOffset: second.upperBound,
                    text: "בָּרָא", strongs: "H1254", gloss: "he created", subKey: "H1254A"
                ),
            ]
        }
        let offsets = LampVerseOffsets("בְּרֵאשִׁית בָּרָא")
        let moved = LampVerseOffsetUnits.inCodePoints(tags(0..<6, 7..<10), in: offsets)
        #expect(moved == tags(0..<11, 12..<18))
    }

    @Test func aNewImportsVerseIsReadByCodePoints() throws {
        let verse = hebrewVerse(countingCharacters: false)
        let offsets = LampVerseOffsets(verse.text)
        #expect(!LampVerseOffsetUnits.countsCharacters(verse.annotations, in: offsets))
        #expect(LampVerseOffsetUnits.inCodePoints(verse.annotations, in: offsets) == verse.annotations)

        let marks = LampVerseOffsetUnits.footnoteOffsets([verse.note], taggedBy: verse.annotations, in: offsets)
        #expect(marks == [verse.note])
        let found = placed(offsets, markedAt: marks)
        #expect(scalars(marked(verse.text, found)) == scalars(verse.before + "·" + verse.after))
    }

    /// Where the tags cannot tell, the verse is read as written.
    @Test func aVerseItsTagsCannotPlaceIsReadAsWritten() {
        let old = hebrewVerse(countingCharacters: true)
        let offsets = LampVerseOffsets(old.text)
        // No tag carries its words: a verse with notes and no tags.
        let wordless = old.annotations.map {
            LampVerseAnnotation(kind: $0.kind, startOffset: $0.startOffset, endOffset: $0.endOffset, strongs: $0.strongs)
        }
        #expect(!LampVerseOffsetUnits.countsCharacters(wordless, in: offsets))
        #expect(!LampVerseOffsetUnits.countsCharacters([], in: offsets))
        #expect(LampVerseOffsetUnits.footnoteOffsets([old.note], taggedBy: [], in: offsets) == [old.note])

        // Every Character one code point: the two counts are one.
        let plain = "In the beginning God created"
        let tag = LampVerseAnnotation(kind: "strongs", startOffset: 3, endOffset: 6, text: "the", strongs: "H1")
        #expect(!LampVerseOffsetUnits.countsCharacters([tag], in: LampVerseOffsets(plain)))

        // A tag before the first combining mark reads both ways.
        let cafe = "The cafe\u{301} was"
        let early = LampVerseAnnotation(kind: "added", startOffset: 0, endOffset: 3, text: "The")
        #expect(!LampVerseOffsetUnits.countsCharacters([early], in: LampVerseOffsets(cafe)))

        // One tag reads by Characters, another by neither.
        let mixed = [
            old.annotations[0],
            LampVerseAnnotation(kind: "strongs", startOffset: 0, endOffset: 2, text: "אֱלֹהִים", strongs: "H430"),
        ]
        #expect(!LampVerseOffsetUnits.countsCharacters(mixed, in: offsets))
    }

    /// Decomposed Greek imported in Characters, as the phone's case.
    @Test func anOldImportsDecomposedGreekIsReadByCharacters() throws {
        let text = "Ἐν ἀρχῇ ἦν ὁ λόγος".decomposedStringWithCanonicalMapping
        let word = "λόγος".decomposedStringWithCanonicalMapping
        let characterStart = text.count - word.count
        let tag = LampVerseAnnotation(
            kind: "strongs", startOffset: characterStart, endOffset: text.count, text: word, strongs: "G3056"
        )
        let offsets = LampVerseOffsets(text)
        #expect(LampVerseOffsetUnits.countsCharacters([tag], in: offsets))
        let moved = try #require(LampVerseOffsetUnits.inCodePoints([tag], in: offsets).first)
        #expect(offsets.substring(fromScalar: moved.startOffset, to: moved.endOffset).map(scalars) == scalars(word))
        #expect(moved.endOffset == offsets.scalarCount)
    }

    // MARK: Codex round 1

    /// The verse with each note's numeral put in where the reader puts it.
    private func numbered(_ text: String, _ insertions: [LampReaderFootnoteMarks.Insertion]) -> String {
        let result = NSMutableAttributedString(string: text)
        for insertion in insertions {
            result.insert(NSAttributedString(string: insertion.label), at: insertion.location)
        }
        return result.string
    }

    /// Notes at one place read in their order, 1 2 3 4, as the KJV's four
    /// unmarked notes at the end of Genesis 1:20 are given one place.
    @Test func notesAtOnePlaceKeepTheirOrder() {
        let verse = "In the beginning God created."
        let atAWord = placed(verse, markedAt: [3, 3, 3, 3])
        #expect(numbered(verse, atAWord) == "In 1234the beginning God created.")

        let end = verse.unicodeScalars.count
        let atTheEnd = placed(verse, markedAt: [end, end, end, end])
        #expect(numbered(verse, atTheEnd) == verse + "1234")

        // One inside é and one after it: drawn at one place, in order.
        let cafe = "The cafe\u{301} was"
        let snapped = placed(cafe, markedAt: [8, 9])
        #expect(scalars(numbered(cafe, snapped)) == scalars("The cafe\u{301}12 was"))
    }

    @Test func crossReferencesMeetingAcrossLinesKeepStoredOrder() {
        let layout = LampReaderVerseLayout(
            offsets: LampVerseOffsets("  e\u{301}\u{3000}  \u{301}  בְ  "),
            poetry: LampVersePoetry(indent: 1, lines: [
                LampVerseLine(offset: 5, indent: 1), LampVerseLine(offset: 12, indent: 0),
            ]),
            footnoteOffsets: [7, 9], crossReferenceOffsets: [10, 2, 13, 11]
        )
        #expect(layout.insertions() == [
            .init(location: 12, kind: .crossReference, index: 3, order: 5, label: "†"),
            .init(location: 12, kind: .crossReference, index: 2, order: 4, label: "†"),
            .init(location: 10, kind: .crossReference, index: 0, order: 3, label: "†"),
            .init(location: 9, index: 1, order: 2, label: "2"),
            .init(location: 8, index: 0, order: 1, label: "1"),
            .init(location: 2, kind: .crossReference, index: 1, order: 0, label: "†"),
        ])
    }

    @Test func footnotesMeetingAcrossLinesAreNumberedInStoredOrder() {
        let layout = laidOut(
            "\u{600}b  \u{3000} a👨‍👩\u{3000}    \u{3000}",
            lines: [
                LampVerseLine(offset: 4, indent: 1), LampVerseLine(offset: 5, indent: 2),
                LampVerseLine(offset: 7, indent: 0), LampVerseLine(offset: 10, indent: 2),
                LampVerseLine(offset: 13, indent: 1), LampVerseLine(offset: 15, indent: 2),
            ],
            markedAt: [18, 11, 8, 14]
        )
        #expect(layout.insertions() == [
            .init(location: 15, index: 3, order: 2, label: "3"),
            .init(location: 12, index: 2, order: 1, label: "2"),
            .init(location: 12, index: 1, order: 0, label: "1"),
        ])
        #expect(layout.number(ofFootnote: 1) == 1)
        #expect(layout.number(ofFootnote: 2) == 2)
    }

    @Test func aFootnoteOnABlankLinePrecedesACrossReferenceAtTheSamePlace() {
        let layout = LampReaderVerseLayout(
            offsets: LampVerseOffsets("ab  "),
            poetry: LampVersePoetry(indent: 1, lines: [LampVerseLine(offset: 2, indent: 1)]),
            footnoteOffsets: [3], crossReferenceOffsets: [2]
        )
        #expect(layout.markers == [
            .init(kind: .footnote, location: 2, index: 0),
            .init(kind: .crossReference, location: 2, index: 0),
        ])
    }

    /// Two Strong's tags that widen onto one word are one lookup with both
    /// keys.
    @Test func strongsTagsWideningOntoOneWordAreOneGroup() {
        let text = "e\u{301}x y"
        let offsets = LampVerseOffsets(text)
        let groups = offsets.strongsSegments([
            LampVerseAnnotation(kind: "strongs", startOffset: 0, endOffset: 1, strongs: "G1"),
            LampVerseAnnotation(kind: "strongs", startOffset: 0, endOffset: 2, strongs: "G2"),
            LampVerseAnnotation(kind: "strongs", startOffset: 3, endOffset: 4, strongs: "G3"),
            LampVerseAnnotation(kind: "added", startOffset: 3, endOffset: 4),
            LampVerseAnnotation(kind: "strongs", startOffset: 4, endOffset: 9, strongs: "G4"),
        ])
        #expect(groups.map(\.scalars) == [0..<2, 3..<4])
        #expect(groups.map { $0.annotations.compactMap(\.strongs) } == [["G1", "G2"], ["G3"]])
        #expect(groups.map(\.word) == [0..<2, 3..<4])
    }

    /// Two spans meeting inside a letter overlap once widened; the line
    /// marks them as one, every Character either covers.
    @Test func spansMeetingInsideALetterAreMarkedAsOne() {
        let offsets = LampVerseOffsets("e\u{301}x z")
        #expect(offsets.wholeCharacterSpans([0..<1, 1..<3]) == [0..<3])
        // Touching only at a boundary, two marks side by side.
        #expect(offsets.wholeCharacterSpans([0..<2, 2..<3]) == [0..<2, 2..<3])
        #expect(offsets.wholeCharacterSpans([4..<5, 0..<1, 1..<3]) == [0..<3, 4..<5])
    }

    /// In a verse counted in Characters, a mark outside the text is left out
    /// rather than clamped beside the wrong words; core's mark at the
    /// code-point length, given a note no mark names, stays.
    @Test func anOldImportsMarkOutsideTheTextIsLeftOut() {
        let verse = hebrewVerse(countingCharacters: true)
        let offsets = LampVerseOffsets(verse.text)
        #expect(LampVerseOffsetUnits.countsCharacters(verse.annotations, in: offsets))
        let stored = [-1, verse.note, offsets.characterCount + 1, offsets.scalarCount]
        #expect(offsets.characterCount + 1 < offsets.scalarCount)
        let marks = LampVerseOffsetUnits.footnoteOffsets(stored, taggedBy: verse.annotations, in: offsets)
        #expect(marks == [-1, verse.before.unicodeScalars.count, -1, offsets.scalarCount])

        let found = placed(offsets, markedAt: marks)
        // Neither drawn nor numbered, as core places them (0090) and the
        // phone numbers them: the two drawn, stored 2nd and 4th, are 1 and 2.
        #expect(found.map(\.index) == [3, 1])
        #expect(found.map(\.label) == ["2", "1"])
        #expect(scalars(numbered(verse.text, found)) == scalars(verse.before + "1" + verse.after + "2"))
    }

    // MARK: Codex round 2

    /// Two Strong's tags meeting inside a letter: the Character they share is
    /// looked up by both keys, what the second covers alone by its own.
    @Test func strongsTagsSharingACharacterLookUpBothThere() {
        let offsets = LampVerseOffsets("e\u{301}x")
        let segments = offsets.strongsSegments([
            LampVerseAnnotation(kind: "strongs", startOffset: 0, endOffset: 1, strongs: "G1"),
            LampVerseAnnotation(kind: "strongs", startOffset: 1, endOffset: 3, strongs: "G2"),
        ])
        #expect(segments.map(\.scalars) == [0..<2, 2..<3])
        #expect(segments.map { $0.annotations.compactMap(\.strongs) } == [["G1", "G2"], ["G2"]])
        #expect(segments.map(\.word) == [0..<3, 0..<3])
    }

    /// Numbered by where each mark is drawn, then, at one place, as stored:
    /// two notes snapped onto one place keep their stored order. A mark no
    /// text holds is not drawn, and not numbered.
    @Test func notesAreNumberedByWhereTheyAreDrawnThenAsStored() {
        func drawnOrder(_ text: String, _ marks: [Int]) -> [Int] {
            LampReaderVerseLayout(offsets: LampVerseOffsets(text), poetry: nil, footnoteOffsets: marks).footnotes.map(\.index)
        }
        #expect(drawnOrder("e\u{301}", [2, 1]) == [0, 1])
        #expect(drawnOrder("abcdef", [5, 3, 3]) == [1, 2, 0])
        #expect(drawnOrder("abcdef", [-1, 2]) == [1], "one no text holds is left out")
    }

    /// In a verse read by Characters, a tag with a bound outside the text is
    /// left out, not clamped onto the first letter.
    @Test func anOldImportsTagOutsideTheTextIsLeftOut() {
        let verse = hebrewVerse(countingCharacters: true)
        let offsets = LampVerseOffsets(verse.text)
        let stray = LampVerseAnnotation(kind: "added", startOffset: -1, endOffset: 1)
        let past = LampVerseAnnotation(kind: "added", startOffset: 2, endOffset: offsets.characterCount + 1)
        let moved = LampVerseOffsetUnits.inCodePoints(verse.annotations + [stray, past], in: offsets)
        #expect(moved.count == verse.annotations.count)
        #expect(!moved.contains { $0.kind == "added" })
    }

    /// The edge 0090 accepts: an old import's verse with no tag carrying its
    /// words is read as written, in code points, so a note after a
    /// decomposed accent stands one Character early per extra code point
    /// before it — here before the r, not after it — until it is imported
    /// again.
    @Test func anUntaggedOldImportIsReadAsWritten() {
        let text = "Cafe\u{301} noir"
        let offsets = LampVerseOffsets(text)
        let stored = text.count  // the old import's end of the verse, in Characters
        let marks = LampVerseOffsetUnits.footnoteOffsets([stored], taggedBy: [], in: offsets)
        #expect(marks == [stored])
        let found = placed(offsets, markedAt: marks)
        #expect(scalars(numbered(text, found)) == scalars("Cafe\u{301} noi1r"))
    }

    /// Record 0098's first edge: core fills a tag's missing `text` from the
    /// verse by its offsets as code points, so that text always fits code
    /// points. In an old import's verse with combining marks, one tag
    /// storing words that fit Characters and one storing none, only the
    /// stored words count, and the verse is read by Characters.
    @Test func onlyStoredWordsDecideAnOldImport() throws {
        let verse = hebrewVerse(countingCharacters: true)
        let offsets = LampVerseOffsets(verse.text)
        let stored = verse.annotations[0]
        let bare = verse.annotations[1]
        // As core's verseAnnotations gives a tag with no stored words: cut
        // by code points at offsets that count Characters.
        let filled = try #require(offsets.substring(fromScalar: bare.startOffset, to: bare.endOffset))
        #expect(filled != bare.text, "the cut misses the word, as in an old import")
        let cut = LampVerseAnnotation(
            kind: bare.kind, startOffset: bare.startOffset, endOffset: bare.endOffset,
            text: filled, strongs: bare.strongs, textIsStored: false
        )
        #expect(stored.textIsStored && !cut.textIsStored)
        let annotations = [stored, cut]
        #expect(LampVerseOffsetUnits.countsCharacters(annotations, in: offsets))

        let marks = LampVerseOffsetUnits.footnoteOffsets([verse.note], taggedBy: annotations, in: offsets)
        #expect(marks == [verse.before.unicodeScalars.count])
        let moved = LampVerseOffsetUnits.inCodePoints(annotations, in: offsets)
        let words = try moved.map { try #require(offsets.substring(fromScalar: $0.startOffset, to: $0.endOffset)) }
        #expect(words == ["בָּרָא", "אֱלֹהִים"])
        #expect(moved.map(\.textIsStored) == [true, false], "moved, each keeps whether its words are stored")

        // Only cut words: nothing stored to judge by, so read as written.
        #expect(!LampVerseOffsetUnits.countsCharacters([cut], in: offsets))
    }

    // MARK: Codex round 3

    /// A tag whose only key the reader suppresses (H853) takes no part in a
    /// lookup, and cannot widen another key's word.
    @Test func aSuppressedKeyDoesNotWidenAnotherKeysWord() {
        let offsets = LampVerseOffsets("e\u{301}x")
        let segments = offsets.strongsSegments([
            LampVerseAnnotation(kind: "strongs", startOffset: 0, endOffset: 1, strongs: "G1"),
            LampVerseAnnotation(kind: "strongs", startOffset: 1, endOffset: 3, strongs: "H853"),
        ])
        #expect(segments.map(\.scalars) == [0..<2])
        #expect(segments.map(\.word) == [0..<2])
        #expect(segments.map { $0.annotations.compactMap(\.strongs) } == [["G1"]])
    }
}

/// A verse marked as poetry whose prose introduces a quoted line: the
/// quotation alone is the poetry.
struct LampReaderPoetryLayoutTests {
    @Test func isolatesPoetryAfterAProseSpeechIntroduction() throws {
        let text = "Now a worthless man happened to be there, and he shouted: \u{201C}We have no share in David, no inheritance in Jesse's son. Every man to his tent, O Israel!\u{201D}"
        let range = try #require(LampReaderPoetryLayout.partialRange(in: text, isPoetry: true))
        let start = text.index(text.startIndex, offsetBy: range.startOffset)
        let end = text.index(text.startIndex, offsetBy: range.endOffset)

        #expect(String(text[start..<end]) == "\u{201C}We have no share in David, no inheritance in Jesse's son. Every man to his tent, O Israel!\u{201D}")
        #expect(LampReaderPoetryLayout.partialRange(in: text, isPoetry: false) == nil)
        #expect(LampReaderPoetryLayout.partialRange(in: "\u{201C}The whole line is poetry.\u{201D}", isPoetry: true) == nil)
        #expect(LampReaderPoetryLayout.partialRange(in: "A poetic line with a \u{201C}quoted word\u{201D} inside it", isPoetry: true) == nil)
    }
}

/// What a verse's marker opens, and its link, which names the note by verse,
/// kind, stored index and companion and reads back. How the Mac draws the
/// markers and hit-tests them is tested there
/// (`TranslationCrossReferenceMarkerTests`).
struct LampReaderNoteLinkTests {
    private static let reference = 43_001_001
    private static let english = "In the beginning was the Word"

    private func apparatus(
        notesAt notes: [Int], crossReferencesAt crosses: [(offset: Int, label: String?)],
        crossReferenceText: String? = nil, translationID: String = "TEST"
    ) -> LampVerseApparatus {
        LampVerseApparatus(
            translationID: translationID, reference: Self.reference,
            footnotes: notes.indices.map { LampVerseFootnote(id: "n\($0)", content: "Note \($0)") },
            footnoteReferences: notes.enumerated().map { LampVerseFootnoteReference(footnoteID: "n\($0.offset)", offset: $0.element) },
            crossReferences: crosses.map {
                LampVerseCrossReference(
                    label: $0.label, offset: $0.offset,
                    references: [LampTranslationPassage(translationID: translationID, startReference: 1_001_001)],
                    text: crossReferenceText
                )
            }
        )
    }

    private func verse(_ text: String = english) -> LampVerse {
        LampVerse(id: Self.reference, number: 1, text: text, beginsParagraph: false)
    }

    private func url(_ kind: LampVerseLayout.Mark.Kind, _ index: Int) -> URL? {
        LampReaderNoteLink(verse: Self.reference, kind: kind, index: index).url
    }

    @Test func eachMarkerOpensItsOwnNote() throws {
        let end = Self.english.unicodeScalars.count
        let data = apparatus(notesAt: [end, 3], crossReferencesAt: [(end, "a")], crossReferenceText: "Gen. 1:1")
        let layout = LampReaderVerseLayout(verse: verse(), apparatus: data)
        // Stored second, drawn first: numbered 1.
        #expect(LampReaderOpenedNote(LampReaderNoteLink(verse: Self.reference, kind: .footnote, index: 1), apparatus: data, layout: layout)
            == .footnote(number: 1, data.footnotes[1]))
        #expect(LampReaderOpenedNote(LampReaderNoteLink(verse: Self.reference, kind: .footnote, index: 0), apparatus: data, layout: layout)
            == .footnote(number: 2, data.footnotes[0]))
        #expect(LampReaderOpenedNote(LampReaderNoteLink(verse: Self.reference, kind: .crossReference, index: 0), apparatus: data, layout: layout)
            == .crossReference(label: "a", data.crossReferences[0]))
        #expect(LampReaderOpenedNote(LampReaderNoteLink(verse: Self.reference, kind: .crossReference, index: 1), apparatus: data, layout: layout) == nil)
        // Hidden, a cross-reference opens nothing.
        let hidden = LampReaderVerseLayout(verse: verse(), apparatus: data, showsCrossReferences: false)
        #expect(LampReaderOpenedNote(LampReaderNoteLink(verse: Self.reference, kind: .crossReference, index: 0), apparatus: data, layout: hidden) == nil)
        // A footnote reference naming no note opens nothing.
        let unnamed = LampVerseApparatus(
            translationID: "TEST", reference: Self.reference, footnotes: [],
            footnoteReferences: [LampVerseFootnoteReference(footnoteID: "gone", offset: 3)], crossReferences: []
        )
        #expect(LampReaderOpenedNote(
            LampReaderNoteLink(verse: Self.reference, kind: .footnote, index: 0), apparatus: unnamed,
            layout: LampReaderVerseLayout(verse: verse(), apparatus: unnamed)
        ) == nil)
    }

    /// A marker's link names its kind, verse, stored index and companion, and
    /// reads back; the two kinds' links are told apart.
    @Test func aMarkersLinkReadsBack() throws {
        for kind in [LampVerseLayout.Mark.Kind.footnote, .crossReference] {
            for companion in [nil, "BSB"] as [String?] {
                let link = LampReaderNoteLink(verse: Self.reference, kind: kind, index: 3, companionID: companion)
                let url = try #require(link.url)
                #expect(LampReaderNoteLink(url: url) == link)
            }
        }
        #expect(url(.footnote, 0) != url(.crossReference, 0))
        #expect(LampReaderNoteLink(url: URL(string: "lamp-bible-verse://43001001")!) == nil)
    }
}
