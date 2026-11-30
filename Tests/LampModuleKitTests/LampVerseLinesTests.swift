import Foundation
import Testing
import LampModuleKit

/// `LampVerseLines.usable`, the one test of a verse's lines, how a stored
/// list is read, and `LampVerseLayout`'s runs.
struct LampVerseLinesTests {
    private static let text = "Why do the nations rage and the peoples plot in vain?"

    private func line(_ offset: Int, _ indent: Int, stanza: Bool = false) -> LampVerseLine {
        LampVerseLine(offset: offset, indent: indent, stanzaBreak: stanza)
    }

    // MARK: usable

    @Test func alistThatSaysMoreThanTheIndentIsUsable() {
        #expect(LampVerseLines.usable([line(0, 1), line(24, 2)], in: Self.text))
        #expect(LampVerseLines.usable([line(24, 1)], in: Self.text))
        #expect(LampVerseLines.usable([line(0, 1), line(24, 0)], in: Self.text))
        #expect(LampVerseLines.usable([line(0, 2), line(24, 1, stanza: true), line(40, 0)], in: Self.text))
    }

    /// Each list as `offset:indent` pairs: none; one line at 0; unordered;
    /// tied; negative; at the end; past the end; a negative indent; a flush
    /// first line, at 0 and above it.
    @Test(arguments: [
        "", "0:1", "0:1 40:2 24:2", "0:1 24:2 24:1", "-1:1 24:2", "0:1 53:2", "0:1 99:2",
        "0:1 24:-1", "0:0 24:1", "24:0",
    ] as [String])
    func amalformedListIsNoList(_ pairs: String) {
        let lines = pairs.split(separator: " ").map { pair -> LampVerseLine in
            let numbers = pair.split(separator: ":").compactMap { Int($0) }
            return line(numbers[0], numbers[1])
        }
        #expect(!LampVerseLines.usable(lines, in: Self.text), "\(pairs)")
    }

    /// בְּרֵאשִׁית is eleven code points and six Characters: a line may start
    /// at the word after it, at code point 12, but not inside it.
    @Test func alineStartsOnACharacterBoundary() {
        let text = "בְּרֵאשִׁית בָּרָא"
        #expect(LampVerseLines.usable([line(12, 1)], in: text))
        #expect(LampVerseLines.usable([line(0, 1), line(12, 2)], in: text))
        #expect(!LampVerseLines.usable([line(0, 1), line(2, 2)], in: text))
        #expect(!LampVerseLines.usable([line(13, 1)], in: text))
        // The shin of the first word begins at 6; its hiriq, at 7, is inside it.
        #expect(LampVerseLines.usable([line(0, 1), line(6, 2)], in: text))
        #expect(!LampVerseLines.usable([line(0, 1), line(7, 2)], in: text))
    }

    // MARK: Reading a stored list

    @Test func astoredListIsReadByName() throws {
        let value = try JSONSerialization.jsonObject(with: Data(#"""
            [{"offset": 0, "indent": 1}, {"indent": 2, "offset": 24, "stanzaBreak": true}, {"offset": 40, "indent": 0, "stanzaBreak": false}]
            """#.utf8))
        #expect(LampVerseLines.lines(fromJSON: value) == [line(0, 1), line(24, 2, stanza: true), line(40, 0)])
    }

    @Test(arguments: [
        #"{"offset": 0, "indent": 1}"#,
        #"[{"offset": 0}]"#,
        #"[{"indent": 1}]"#,
        #"[{"offset": "3", "indent": 1}]"#,
        #"[{"offset": 2.5, "indent": 1}]"#,
        #"[{"offset": true, "indent": 1}]"#,
        #"[{"offset": 3, "indent": 1, "stanzaBreak": 1}]"#,
        #"[{"offset": 0, "indent": 1}, 7]"#,
    ])
    func amisshapenListIsNone(_ json: String) throws {
        let value = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
        #expect(LampVerseLines.lines(fromJSON: value) == nil, "\(json)")
    }

    // MARK: Layout

    /// Without lines a verse is one run, set as its poetry says.
    @Test func averseWithoutLinesIsOneRun() {
        let prose = LampVerseLayout.runs(text: Self.text, lines: nil, indent: 0, stanzaBreak: false)
        #expect(prose == [run(0..<53, 0..<53, begins: false, indent: 0)])
        let poetry = LampVerseLayout.runs(text: Self.text, lines: nil, indent: 2, stanzaBreak: true)
        #expect(poetry == [run(0..<53, 0..<53, begins: true, indent: 2, stanza: true)])
    }

    /// A list that cannot be drawn is no list: the verse is one run.
    @Test func averseWithUnusableLinesIsOneRun() {
        let runs = LampVerseLayout.runs(text: Self.text, lines: [line(24, 2), line(0, 1)], indent: 1, stanzaBreak: false)
        #expect(runs == [run(0..<53, 0..<53, begins: true, indent: 1)])
    }

    /// Each line is a run to the next, drawn without the space before it;
    /// a stanza before the verse is its first line's.
    @Test func eachLineIsARun() {
        let runs = LampVerseLayout.runs(
            text: Self.text, lines: [line(0, 1), line(24, 2), line(40, 0, stanza: true)], indent: 1, stanzaBreak: true
        )
        #expect(runs == [
            run(0..<24, 0..<23, begins: true, indent: 1, stanza: true),
            run(24..<40, 24..<39, begins: true, indent: 2),
            run(40..<53, 40..<53, begins: true, indent: 0, stanza: true),
        ])
        #expect(drawn(Self.text, runs) == ["Why do the nations rage", "and the peoples", "plot in vain?"])
    }

    /// Words before a first line above 0 carry on the line before.
    @Test func wordsBeforeTheFirstLineCarryOn() {
        let runs = LampVerseLayout.runs(text: Self.text, lines: [line(24, 1)], indent: 0, stanzaBreak: false)
        #expect(runs == [
            run(0..<24, 0..<23, begins: false, indent: 0),
            run(24..<53, 24..<53, begins: true, indent: 1),
        ])
    }

    /// Runs count code points: a pointed Hebrew line's range is its code
    /// points, and `LampVerseOffsets` turns it into UTF-16 for drawing.
    @Test func runsCountCodePoints() {
        let text = "בְּרֵאשִׁית בָּרָא"
        let offsets = LampVerseOffsets(text)
        let runs = LampVerseLayout.runs(offsets, lines: [line(0, 1), line(12, 2)], indent: 1, stanzaBreak: false)
        #expect(runs.map(\.scalarRange) == [0..<12, 12..<18])
        #expect(runs.map(\.drawnRange) == [0..<11, 12..<18])
        #expect(drawn(text, runs) == ["בְּרֵאשִׁית", "בָּרָא"])
        #expect(runs.map { offsets.utf16Offset(ofScalar: $0.scalarRange.lowerBound) } == [0, 12])
    }

    /// A drawn range is trimmed by whole Characters, so it ends on a
    /// boundary. U+0600 is a prepended mark: it and the space after it are one
    /// Character, which is not whitespace, so nothing is trimmed. Trimmed by
    /// code points, the range ended at 2, inside it. Found by Codex.
    @Test func adrawnRangeIsTrimmedByWholeCharacters() {
        let text = "x\u{0600} y"
        #expect(Array(text).count == 3)
        let runs = LampVerseLayout.runs(text: text, lines: [line(0, 1), line(3, 2)], indent: 1, stanzaBreak: false)
        #expect(runs.map(\.drawnRange) == [0..<3, 3..<4])
    }

    /// Texts made at random of letters, spaces, combining marks, prepended
    /// marks and joined emoji, laid out by lines at random Character
    /// boundaries: every run's drawn range starts and ends on a Character
    /// boundary and ends on no whitespace Character, and the runs cover the
    /// text.
    @Test func everyDrawnRangeIsOnCharacterBoundaries() {
        let pieces = [
            "a", "b", " ", " ", "  ", "e\u{301}", "\u{0600}", "\u{0600} ", "\u{05D1}\u{05B0}",
            "\u{1F468}\u{200D}\u{1F469}", " \u{301}", "\u{3000}", "\n",
        ]
        var state: UInt64 = 0x6472_6177_6E00
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        var usable = 0
        for _ in 0..<2_000 {
            let text = (0..<(1 + next(12))).map { _ in pieces[next(pieces.count)] }.joined()
            let offsets = LampVerseOffsets(text)
            var lines: [LampVerseLine] = []
            for character in 0..<offsets.characterCount where next(3) == 0 {
                let start = offsets.scalarOffset(ofCharacter: character) ?? 0
                lines.append(line(start, lines.isEmpty ? 1 + next(2) : next(3)))
            }
            if LampVerseLines.usable(lines, in: offsets) { usable += 1 }
            let runs = LampVerseLayout.runs(offsets, lines: lines, indent: 1, stanzaBreak: false)
            #expect(runs.first?.scalarRange.lowerBound == 0, "\(text.debugDescription)")
            #expect(runs.last?.scalarRange.upperBound == offsets.scalarCount, "\(text.debugDescription)")
            for run in runs {
                let range = run.drawnRange
                #expect(offsets.isCharacterBoundary(scalar: range.lowerBound)
                    && offsets.isCharacterBoundary(scalar: range.upperBound), "\(text.debugDescription) \(lines) \(run)")
                guard range.upperBound > range.lowerBound,
                      let last = offsets.characterOffset(ofScalar: range.upperBound - 1),
                      let start = offsets.scalarOffset(ofCharacter: last),
                      let character = offsets.substring(fromScalar: start, to: range.upperBound) else { continue }
                let endsOnWhitespace = character.unicodeScalars.allSatisfy { $0.properties.isWhitespace }
                #expect(!endsOnWhitespace, "\(text.debugDescription) \(run)")
            }
        }
        #expect(usable > 500, "\(usable) usable lists")
    }

    private func run(
        _ scalars: Range<Int>, _ drawn: Range<Int>, begins: Bool, indent: Int, stanza: Bool = false
    ) -> LampVerseLayout.Run {
        LampVerseLayout.Run(scalarRange: scalars, drawnRange: drawn, beginsLine: begins, indent: indent, stanzaBreak: stanza)
    }

    private func drawn(_ text: String, _ runs: [LampVerseLayout.Run]) -> [String] {
        let offsets = LampVerseOffsets(text)
        return runs.map { offsets.substring(fromScalar: $0.drawnRange.lowerBound, to: $0.drawnRange.upperBound) ?? "?" }
    }
}
