import Foundation
import Testing
import LampModuleKit

/// A verse's footnote and cross-reference markers, placed in its runs by
/// `LampVerseLayout`: each in the one run it belongs to, in the order drawn,
/// never inside a Character, and the runs' text the same as without them.
struct LampVerseLayoutMarksTests {
    private static let text = "Why do the nations rage and the peoples plot in vain?"
    private static let lines = [
        LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: 24, indent: 2), LampVerseLine(offset: 40, indent: 0),
    ]

    private func footnote(_ index: Int, _ offset: Int) -> LampVerseLayout.Mark {
        LampVerseLayout.Mark(kind: .footnote, index: index, offset: offset)
    }

    private func crossReference(_ index: Int, _ offset: Int) -> LampVerseLayout.Mark {
        LampVerseLayout.Mark(kind: .crossReference, index: index, offset: offset)
    }

    /// A marker at a line's start is the line before's, drawn at its end:
    /// a note after "rage", whether stored before the space (23) or after
    /// it (24), stays on the first line. One at 0 is the first run's, one at
    /// the end the last's, and one past the end is dropped.
    @Test func amarkerAtALinesStartIsTheLineBefores() {
        let runs = LampVerseLayout.runs(
            text: Self.text, lines: Self.lines, indent: 1, stanzaBreak: false,
            footnoteOffsets: [23, 24, 53, 25], crossReferenceOffsets: [24, 0, 54, 40]
        )
        #expect(runs.map(\.marks) == [
            [crossReference(1, 0), footnote(0, 23), footnote(1, 23), crossReference(0, 23)],
            [footnote(3, 25), crossReference(3, 39)],
            [footnote(2, 53)],
        ])
    }

    /// At one offset footnotes come before cross-references, each in the
    /// order stored, whatever order they were given in.
    @Test func atOneOffsetFootnotesComeFirst() {
        let runs = LampVerseLayout.runs(
            text: Self.text, lines: nil, indent: 0, stanzaBreak: false,
            footnoteOffsets: [18, 6, 18], crossReferenceOffsets: [18, 6, 3]
        )
        #expect(runs.map(\.marks) == [[
            crossReference(2, 3), footnote(1, 6), crossReference(1, 6),
            footnote(0, 18), footnote(2, 18), crossReference(0, 18),
        ]])
    }

    /// A marker inside a Character is drawn at its end. בְּרֵאשִׁית is six
    /// Characters, eleven code points: its first ends at 3, its shin runs 6
    /// to 9, and בָּ, starting the second line at 12, ends at 15.
    @Test func amarkerInsideACharacterIsDrawnAtItsEnd() {
        let text = "בְּרֵאשִׁית בָּרָא"
        let offsets = LampVerseOffsets(text)
        #expect([0, 2, 3, 7, 11, 13, 18, 19].map(offsets.characterEnd(atOrAfterScalar:)) == [0, 3, 3, 9, 11, 15, 18, nil])
        let runs = LampVerseLayout.runs(
            offsets, lines: [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: 12, indent: 2)],
            indent: 1, stanzaBreak: false, footnoteOffsets: [7, 13], crossReferenceOffsets: [2]
        )
        #expect(runs.map(\.marks) == [[crossReference(0, 3), footnote(0, 9)], [footnote(1, 15)]])
    }

    /// Markers change no run's text or ranges.
    @Test func markersChangeNoRange() {
        let plain = LampVerseLayout.runs(text: Self.text, lines: Self.lines, indent: 1, stanzaBreak: true)
        let marked = LampVerseLayout.runs(
            text: Self.text, lines: Self.lines, indent: 1, stanzaBreak: true,
            footnoteOffsets: [0, 23, 40, 53], crossReferenceOffsets: [24, 39]
        )
        #expect(marked.map(\.scalarRange) == plain.map(\.scalarRange))
        #expect(marked.map(\.drawnRange) == plain.map(\.drawnRange))
        #expect(marked.map(\.beginsLine) == plain.map(\.beginsLine))
        #expect(marked.map(\.indent) == plain.map(\.indent))
        #expect(marked.map(\.stanzaBreak) == plain.map(\.stanzaBreak))
        #expect(plain.allSatisfy { $0.marks.isEmpty })
    }

    /// Verses made at random of letters, spaces, combining marks, prepended
    /// marks and joined emoji, with lines at random Character boundaries and
    /// footnote and cross-reference markers at random code points, some past
    /// the end: every marker inside the text is in exactly one run, the one
    /// whose code points begin before it and end at or after it; none past
    /// the end is; each is drawn inside its run's drawn range, on a
    /// Character boundary, at or after where it was stored but not past its
    /// Character; a run's marks are in order, footnotes first at one
    /// offset, each kind in the order given; and the runs, joined, cover the
    /// text as they do without markers.
    @Test func everyMarkerIsInOneRunOnABoundary() {
        let pieces = [
            "a", "b", " ", " ", "  ", "e\u{301}", "\u{0600}", "\u{0600} ", "\u{05D1}\u{05B0}",
            "\u{1F468}\u{200D}\u{1F469}", " \u{301}", "\u{3000}", "\n",
        ]
        var state: UInt64 = 0x6D61_726B_7300
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        var placed = 0, lined = 0, inside = 0
        for _ in 0..<3_000 {
            let text = (0..<(1 + next(12))).map { _ in pieces[next(pieces.count)] }.joined()
            let offsets = LampVerseOffsets(text)
            var lines: [LampVerseLine] = []
            for character in 0..<offsets.characterCount where next(3) == 0 {
                let start = offsets.scalarOffset(ofCharacter: character) ?? 0
                lines.append(LampVerseLine(offset: start, indent: lines.isEmpty ? 1 + next(2) : next(3)))
            }
            if LampVerseLines.usable(lines, in: offsets) { lined += 1 }
            let footnotes = (0..<next(5)).map { _ in next(offsets.scalarCount + 3) }
            let crossReferences = (0..<next(5)).map { _ in next(offsets.scalarCount + 3) }
            let plain = LampVerseLayout.runs(offsets, lines: lines, indent: 1, stanzaBreak: false)
            let runs = LampVerseLayout.runs(
                offsets, lines: lines, indent: 1, stanzaBreak: false,
                footnoteOffsets: footnotes, crossReferenceOffsets: crossReferences
            )
            let context = "\(text.debugDescription) \(lines) f\(footnotes) x\(crossReferences)"
            #expect(runs.map(\.scalarRange) == plain.map(\.scalarRange) && runs.map(\.drawnRange) == plain.map(\.drawnRange), "\(context)")

            for (kind, given) in [(LampVerseLayout.Mark.Kind.footnote, footnotes), (.crossReference, crossReferences)] {
                for (index, stored) in given.enumerated() {
                    let holding = runs.indices.filter { runs[$0].marks.contains { $0.kind == kind && $0.index == index } }
                    guard stored <= offsets.scalarCount else {
                        #expect(holding.isEmpty, "past the end, placed: \(context)")
                        continue
                    }
                    placed += 1
                    if !offsets.isCharacterBoundary(scalar: stored) { inside += 1 }
                    guard holding.count == 1, let at = holding.first,
                          let mark = runs[at].marks.first(where: { $0.kind == kind && $0.index == index }) else {
                        Issue.record("in \(holding.count) runs: \(kind) \(index) \(context)")
                        continue
                    }
                    let range = runs[at].scalarRange
                    let end = offsets.characterEnd(atOrAfterScalar: stored) ?? -1
                    #expect((range.lowerBound < end || at == 0) && end <= range.upperBound, "wrong run: \(context)")
                    #expect(runs[at].drawnRange.contains(mark.offset) || runs[at].drawnRange.upperBound == mark.offset, "\(context)")
                    #expect(offsets.isCharacterBoundary(scalar: mark.offset), "inside a Character: \(context)")
                    #expect(mark.offset == min(end, runs[at].drawnRange.upperBound), "\(context)")
                }
            }
            for run in runs {
                let order = run.marks.map { ($0.offset, $0.kind.rawValue, $0.index) }
                #expect(zip(order, order.dropFirst()).allSatisfy { $0 < $1 }, "out of order: \(context)")
            }
        }
        #expect(placed > 5_000 && lined > 500 && inside > 200, "\(placed) placed, \(lined) lined, \(inside) inside a Character")
    }
}
