import Foundation

/// One line of a translation verse's poetry, from its `poetry.lines`.
///
/// `offset` is a code point into `content.text`, as every offset into a
/// verse is (`LampVerseOffsets`): the line's first character. The line runs
/// to the next line's offset, or to the end of the verse. `indent` 1 and up
/// is a poetry line at that indent; 0 is a line set flush, as prose, after a
/// poetry line (USFM's `\m` after `\q`). `stanzaBreak` is a stanza starting
/// with the line.
public struct LampVerseLine: Hashable, Sendable {
    public let offset: Int
    public let indent: Int
    public let stanzaBreak: Bool

    public init(offset: Int, indent: Int, stanzaBreak: Bool = false) {
        self.offset = offset
        self.indent = indent
        self.stanzaBreak = stanzaBreak
    }
}

/// Whether a verse's lines can be drawn, the one test both apps and the
/// module inspector put them to.
///
/// A verse's `poetry.indent` and `poetry.stanzaBreak` say how its first
/// line is set; `poetry.lines` says where each of its lines begins, and is
/// written only where it says more than that: more than one line, or a
/// first line starting after the verse's first words. Words before a first
/// line above offset 0 carry on the line before, from the verse before.
///
/// A list that cannot be drawn is no list: the verse is drawn by its
/// `poetry.indent` alone, as a reader before lines drew it. The inputs are
/// plain, so a reader with its own records of a verse puts them to the
/// same test.
public enum LampVerseLines {
    /// Whether `lines` can be drawn over `text`: at least one line, and not
    /// one line at offset 0 alone, which says no more than `poetry.indent`;
    /// offsets strictly ascending, each inside the text and on a Character
    /// boundary, so no line starts inside a letter and its marks or is empty;
    /// no indent below 0; and a first line that is a poetry line, since a
    /// flush line is one set after a poetry line.
    public static func usable(_ lines: [LampVerseLine], in text: String) -> Bool {
        usable(lines, in: LampVerseOffsets(text))
    }

    /// `usable(_:in:)` over a verse's offsets already counted.
    public static func usable(_ lines: [LampVerseLine], in offsets: LampVerseOffsets) -> Bool {
        guard let first = lines.first, lines.count > 1 || first.offset > 0, first.indent >= 1 else { return false }
        var previous = -1
        for line in lines {
            guard line.offset > previous, line.offset < offsets.scalarCount, line.indent >= 0,
                  offsets.isCharacterBoundary(scalar: line.offset) else { return false }
            previous = line.offset
        }
        return true
    }

    /// A verse's `poetry.lines` as a module stores it, read the one way every
    /// reader and the inspector read it: an array of objects, each with a
    /// whole-number `offset` and `indent` and an optional Boolean
    /// `stanzaBreak`. Anything else, in any entry, is no list.
    public static func lines(fromJSON value: Any?) -> [LampVerseLine]? {
        guard let values = value as? [Any] else { return nil }
        var lines: [LampVerseLine] = []
        lines.reserveCapacity(values.count)
        for value in values {
            guard let object = value as? [String: Any],
                  let offset = wholeNumber(object["offset"]),
                  let indent = wholeNumber(object["indent"]) else { return nil }
            let stanzaBreak: Bool
            switch object["stanzaBreak"] {
            case nil, is NSNull:
                stanzaBreak = false
            case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID():
                stanzaBreak = number.boolValue
            default:
                return nil
            }
            lines.append(LampVerseLine(offset: offset, indent: indent, stanzaBreak: stanzaBreak))
        }
        return lines
    }

    /// `lines` as a module writes them: `stanzaBreak` only where it is true.
    static func json(_ lines: [LampVerseLine]) -> [[String: Any]] {
        lines.map { line in
            var object: [String: Any] = ["offset": line.offset, "indent": line.indent]
            if line.stanzaBreak { object["stanzaBreak"] = true }
            return object
        }
    }

    private static func wholeNumber(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let whole = value as? Int, number.doubleValue == Double(whole) else { return nil }
        return whole
    }
}

/// A verse laid out by its lines, for a reader to draw: each run of its text
/// that starts a line or carries on the one before, in code points.
///
/// Where the verse has no usable lines (`LampVerseLines.usable(_:in:)`) it is
/// one run, set as its `poetry.indent` and `poetry.stanzaBreak` say, as a
/// reader before lines set it. The runs cover the text end to end.
///
/// Given a verse's footnote and cross-reference markers, each run carries
/// those it draws (`Run.marks`), and every marker inside the text is in
/// exactly one run:
///
/// - A marker belongs to the run whose code points begin before it and end
///   at or after it: a run's `scalarRange` with its end, not its start. So a
///   marker at a line's start belongs to the end of the line before, and a
///   note written after a line's last word stays on that line, whether it
///   was stored before the space that parts the lines or after it. A marker
///   at 0 is the first run's, and one at the verse's end the last's.
/// - A marker inside a Character is drawn at that Character's end (the
///   translation track's grapheme rule), and one past the text is dropped.
/// - A run's marks are in the order drawn: by offset, and at one offset its
///   footnotes before its cross-references, each in the order stored.
///
/// The text and the ranges drawn are the same with markers as without.
public enum LampVerseLayout {
    /// A footnote's or a cross-reference's marker, placed in a run.
    public struct Mark: Equatable, Sendable {
        public enum Kind: Int, Comparable, Sendable {
            case footnote
            case crossReference

            public static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
        }

        public let kind: Kind
        /// Which of the verse's markers of its kind it is, in the order they
        /// were given: a `LampVerseApparatus`'s `footnoteReferences` or
        /// `crossReferences`, or a verse's `footnote_refs` or
        /// `crossReferences` as stored.
        public let index: Int
        /// Where it is drawn, in code points into the verse's text: the
        /// offset given, moved to a Character's end where it falls inside
        /// one, and held inside the run's `drawnRange`, so one stored after
        /// the space that parts two lines is drawn at the end of the first.
        public let offset: Int

        public init(kind: Kind, index: Int, offset: Int) {
            self.kind = kind
            self.index = index
            self.offset = offset
        }
    }

    public struct Run: Equatable, Sendable {
        /// The run's code points, up to the next run's. A marker at its end
        /// is its own, and one at its start the run before's.
        public let scalarRange: Range<Int>
        /// The code points drawn: `scalarRange` without the space that
        /// parts it from the next line, trimmed by whole whitespace
        /// Characters, so it starts and ends on a Character boundary.
        public let drawnRange: Range<Int>
        /// Whether the run starts a line of its own. One that does not
        /// carries on the line or paragraph before it.
        public let beginsLine: Bool
        /// The line's indent: 1 and up a poetry line, 0 a line set flush.
        public let indent: Int
        /// Whether a stanza starts with the run.
        public let stanzaBreak: Bool
        /// The footnote and cross-reference markers drawn in the run, in
        /// the order drawn. Empty where none were given.
        public let marks: [Mark]

        public init(
            scalarRange: Range<Int>, drawnRange: Range<Int>, beginsLine: Bool, indent: Int, stanzaBreak: Bool,
            marks: [Mark] = []
        ) {
            self.scalarRange = scalarRange
            self.drawnRange = drawnRange
            self.beginsLine = beginsLine
            self.indent = indent
            self.stanzaBreak = stanzaBreak
            self.marks = marks
        }
    }

    /// The runs of `text`, a verse whose `poetry` gives `indent`,
    /// `stanzaBreak` and `lines` (nil where it gives none). A verse with no
    /// `poetry` is `indent` 0 and no stanza break: one run, carrying on the
    /// paragraph. `footnoteOffsets` and `crossReferenceOffsets` are the
    /// verse's markers of each kind, in code points, in the order stored;
    /// each run is given those it draws.
    public static func runs(
        text: String, lines: [LampVerseLine]?, indent: Int, stanzaBreak: Bool,
        footnoteOffsets: [Int] = [], crossReferenceOffsets: [Int] = []
    ) -> [Run] {
        runs(
            LampVerseOffsets(text), lines: lines, indent: indent, stanzaBreak: stanzaBreak,
            footnoteOffsets: footnoteOffsets, crossReferenceOffsets: crossReferenceOffsets
        )
    }

    /// `runs(text:lines:indent:stanzaBreak:footnoteOffsets:crossReferenceOffsets:)`
    /// over a verse's offsets already counted.
    public static func runs(
        _ offsets: LampVerseOffsets, lines: [LampVerseLine]?, indent: Int, stanzaBreak: Bool,
        footnoteOffsets: [Int] = [], crossReferenceOffsets: [Int] = []
    ) -> [Run] {
        let runs = textRuns(offsets, lines: lines, indent: indent, stanzaBreak: stanzaBreak)
        guard !(footnoteOffsets.isEmpty && crossReferenceOffsets.isEmpty) else { return runs }
        return placing(
            footnoteOffsets.enumerated().map { (Mark.Kind.footnote, $0.offset, $0.element) }
                + crossReferenceOffsets.enumerated().map { (Mark.Kind.crossReference, $0.offset, $0.element) },
            in: runs, offsets
        )
    }

    /// `runs` with each marker placed in the one run it belongs to, by the
    /// rules above.
    private static func placing(
        _ markers: [(kind: Mark.Kind, index: Int, offset: Int)], in runs: [Run], _ offsets: LampVerseOffsets
    ) -> [Run] {
        var marks = Array(repeating: [Mark](), count: runs.count)
        for marker in markers {
            guard let offset = offsets.characterEnd(atOrAfterScalar: marker.offset),
                  // The run that ends at or after it, so one at a run's start
                  // is the run before's; at 0, the first.
                  let index = runs.firstIndex(where: { offset <= $0.scalarRange.upperBound }) else { continue }
            let drawn = runs[index].drawnRange
            marks[index].append(Mark(
                kind: marker.kind, index: marker.index,
                offset: min(max(offset, drawn.lowerBound), drawn.upperBound)
            ))
        }
        return zip(runs, marks).map { run, marks in
            Run(
                scalarRange: run.scalarRange, drawnRange: run.drawnRange, beginsLine: run.beginsLine,
                indent: run.indent, stanzaBreak: run.stanzaBreak,
                marks: marks.sorted { ($0.offset, $0.kind, $0.index) < ($1.offset, $1.kind, $1.index) }
            )
        }
    }

    private static func textRuns(_ offsets: LampVerseOffsets, lines: [LampVerseLine]?, indent: Int, stanzaBreak: Bool) -> [Run] {
        let scalars = Array(offsets.text.unicodeScalars)
        func run(_ range: Range<Int>, beginsLine: Bool, indent: Int, stanzaBreak: Bool) -> Run {
            // Trimmed by whole Characters, so the range drawn ends on a
            // boundary: a space can be part of a Character that is not
            // whitespace (after a prepended mark such as U+0600), and one
            // followed by a combining mark is not whitespace either. Found by
            // Codex.
            var end = range.upperBound
            while end > range.lowerBound,
                  let character = offsets.characterOffset(ofScalar: end - 1),
                  let start = offsets.scalarOffset(ofCharacter: character),
                  start >= range.lowerBound,
                  scalars[start..<end].allSatisfy(\.properties.isWhitespace) {
                end = start
            }
            return Run(
                scalarRange: range, drawnRange: range.lowerBound..<end,
                beginsLine: beginsLine, indent: indent, stanzaBreak: stanzaBreak
            )
        }
        // The verse's own start: a line where it has poetry, the paragraph
        // carried on where it has none.
        let versePoetry = indent > 0 || stanzaBreak
        guard let lines, LampVerseLines.usable(lines, in: offsets) else {
            return [run(0..<scalars.count, beginsLine: versePoetry, indent: max(indent, 0), stanzaBreak: stanzaBreak)]
        }
        var runs: [Run] = []
        runs.reserveCapacity(lines.count + 1)
        if let first = lines.first, first.offset > 0 {
            runs.append(run(0..<first.offset, beginsLine: versePoetry, indent: max(indent, 0), stanzaBreak: stanzaBreak))
        }
        for (index, line) in lines.enumerated() {
            let end = index + 1 < lines.count ? lines[index + 1].offset : scalars.count
            runs.append(run(
                line.offset..<end,
                beginsLine: true,
                indent: line.indent,
                // A stanza before the verse starts with its first line.
                stanzaBreak: line.stanzaBreak || (line.offset == 0 && stanzaBreak)
            ))
        }
        return runs
    }
}
