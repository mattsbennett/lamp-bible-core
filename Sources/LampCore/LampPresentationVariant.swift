import Foundation

/// A form of a layout, carried beside it rather than as a layout of its own.
///
/// A deck names its layout from a closed list, and a layout this app did not
/// know would stop the whole deck opening in an older Lamp. A variant an
/// older Lamp does not know is only left out, so a slide in one degrades to
/// the plain layout beneath it: a statement to a title slide, a comparison
/// to columns without their differences marked.
public enum LampPresentationSlideVariant: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    /// On a `title` or `closing` slide: its heading set as large as the slide
    /// allows, one phrase to land a point or open a section.
    case statement
    /// On a `title` or `closing` slide: a Hebrew or Greek word set large,
    /// its transliteration (the `subtitle`) and its gloss (a `body` block)
    /// beneath, and any passages under those.
    case word
    /// On a `two-column` slide: the words in which the columns differ are
    /// marked, for translations of one passage, or two accounts of one event.
    case comparison

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: "Plain"
        case .statement: "Statement"
        case .word: "Word"
        case .comparison: "Comparison"
        }
    }

    /// The layouts this variant belongs to.
    public var layouts: Set<LampPresentationSlideLayout> {
        switch self {
        case .none: Set(LampPresentationSlideLayout.allCases)
        case .statement, .word: [.title, .closing]
        case .comparison: [.twoColumn]
        }
    }

    /// A variant this app does not know draws the plain layout, so a deck
    /// written by a newer app still opens.
    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .none
    }
}

/// How a comparison sets its columns against each other (record 0105). With
/// two columns every mode is the same: each column is marked where the other
/// lacks a word. They differ only with three or four.
///
/// A word is kept against another column where one longest run of words the
/// two share in order keeps it, and departs from that column where it
/// doesn't.
public enum LampPresentationComparisonMode: String, Codable, CaseIterable, Sendable {
    /// The first column is the reference, left plain, and each other column
    /// is marked where it departs from the first. What a slide that names no
    /// mode draws.
    case first
    /// As `first`, and the first column is marked too, at each word that
    /// more than half of the other columns depart from: both others of
    /// three, or two or three of four. Where the first is the odd one out.
    case majority
    /// Every column against every other: a word is marked where any other
    /// column departs from it. Marks most, since one column's reordering
    /// marks the words it moved in every other column.
    case each

    /// The columns `column` is set against, of `count`.
    func compared(_ column: Int, of count: Int) -> [Int] {
        switch self {
        case .first: column > 0 ? [0] : (count == 2 ? [1] : [])
        case .majority: column > 0 ? [0] : Array(1..<count)
        case .each: (0..<count).filter { $0 != column }
        }
    }

    /// Whether a word that `departing` of the `compared` columns it is set
    /// against depart from is marked.
    func marks(departing: Int, of compared: Int) -> Bool {
        switch self {
        case .first, .each: departing > 0
        case .majority: departing * 2 > compared
        }
    }
}

extension LampPresentationSlide {
    /// The variant drawn: the slide's own where its layout takes it, else
    /// the plain layout.
    public var drawnVariant: LampPresentationSlideVariant {
        guard let variant, variant.layouts.contains(layout) else { return .none }
        return variant
    }

    /// How this slide's comparison marks its columns: its own mode, else
    /// `first`.
    public var drawnComparisonMode: LampPresentationComparisonMode { compare ?? .first }

    /// Each column's passage words, block by block so marks can be placed
    /// back on the blocks they came from; nil where the slide draws no
    /// comparison of two columns or more.
    private var comparisonColumnWords: [[(block: String, word: LampPresentationComparison.Word)]]? {
        guard drawnVariant == .comparison else { return nil }
        let columns = plan.columnGroups
        guard columns.count > 1 else { return nil }
        return columns.map { column in
            column.groups.flatMap(\.quotations).filter { $0.kind != .subtitle }.flatMap { block in
                LampPresentationComparison.words(in: block.text).map { (block: block.id, word: $0) }
            }
        }
    }

    /// A comparison's columns as it marks them: each column's passage words,
    /// and the columns its mode sets each against. Nil where the slide draws
    /// no comparison of two columns or more, and where a column reads more
    /// than `LampPresentationComparison.mostWords`, which marks nothing in
    /// any mode (record 0105).
    ///
    /// By default two columns are set against each other, and with three or
    /// four the first is the reference, left plain, and each other is marked
    /// where it departs from it: set against every other at once, the first
    /// was marked wherever any of them reordered a phrase. A slide may ask
    /// for more (record 0105).
    private var comparedColumns: (
        words: [[(block: String, word: LampPresentationComparison.Word)]], compared: [[Int]]
    )? {
        guard let words = comparisonColumnWords,
              !words.contains(where: { $0.count > LampPresentationComparison.mostWords })
        else { return nil }
        let mode = drawnComparisonMode
        return (words, words.indices.map { mode.compared($0, of: words.count) })
    }

    /// Whether this slide's comparison has a column too long to mark, so
    /// marks nothing (`LampPresentationComparison.mostWords`, record 0105).
    var comparisonIsTooLongToMark: Bool {
        comparisonColumnWords?.contains { $0.count > LampPresentationComparison.mostWords } ?? false
    }

    /// This slide as a presentation remote is sent it (record 0105): a
    /// comparison's marks written into its blocks as emphasis entries, and no
    /// `variant` or `compare` left for a remote to mark again. A phone built
    /// before `compare`, or before the bound on a column, would otherwise
    /// mark the slide its own way, and count a step to light marks the room
    /// never sees, or miss one it does. `variant` only ever drove the marks
    /// on a two-column slide. Every other slide is returned as it is.
    public var comparisonProjection: LampPresentationSlide {
        guard drawnVariant == .comparison else { return self }
        var projected = markingComparison()
        projected.variant = nil
        projected.compare = nil
        return projected
    }

    /// This slide with what a comparison marks added to its emphasis: in each
    /// column, the words that are not shared with the columns its mode sets
    /// it against (`LampPresentationComparisonMode`). Every other slide is
    /// returned as it is.
    ///
    /// Added as emphasis entries after the author's own, so they are drawn as
    /// emphasis is (bold, in the accent), an author's entry still wins where
    /// the two overlap, and a slide that lights its emphasis last lights the
    /// differences last.
    ///
    /// Remembered for the last slides asked of (`LampPresentationComparisonMemo`):
    /// a reveal plan asks twice, the canvas and the presenter ask at every
    /// step, and a presenter sends a remote the current and next slides every
    /// second, while working out a four-column `each` of a few hundred words
    /// a column took 100 to 180 ms (Codex, round 3 on item 3).
    public func markingComparison() -> LampPresentationSlide {
        guard drawnVariant == .comparison else { return self }
        return LampPresentationComparisonMemo.shared.marked(self) { $0.workingOutComparison() }
    }

    /// `markingComparison`, worked out.
    func workingOutComparison() -> LampPresentationSlide {
        guard let columns = comparedColumns else { return self }
        let (columnWords, compared) = columns
        let keys = columnWords.map { $0.map(\.word.key) }
        let mode = drawnComparisonMode
        // Each pair compared aligned once: both sides of a pair read their
        // shared words from the one alignment, or where two orderings tie
        // ("Christ Jesus", "Jesus Christ") each side could keep a different
        // word and the shared text would not match.
        var alignments: [[Int]: [(Int, Int)]] = [:]
        for (column, others) in compared.enumerated() {
            for other in others {
                let pair = [min(column, other), max(column, other)]
                if alignments[pair] == nil {
                    alignments[pair] = LampPresentationComparison.common(keys[pair[0]], keys[pair[1]])
                }
            }
        }
        var marked = Set<String>()
        for (index, words) in columnWords.enumerated() where !compared[index].isEmpty {
            // The positions in this column each column it is set against
            // keeps.
            let kept: [Set<Int>] = compared[index].map { other in
                let pair = [min(index, other), max(index, other)]
                return Set((alignments[pair] ?? []).map { index == pair[0] ? $0.0 : $0.1 })
            }
            for (position, entry) in words.enumerated() {
                let departing = kept.filter { !$0.contains(position) }.count
                if mode.marks(departing: departing, of: kept.count) {
                    marked.insert("\(entry.block)#\(entry.word.start)")
                }
            }
        }
        guard !marked.isEmpty else { return self }
        var slide = self
        for blockIndex in slide.blocks.indices {
            let block = slide.blocks[blockIndex]
            let words = LampPresentationComparison.words(in: block.text)
            let entries = LampPresentationComparison.entries(
                marking: words.filter { marked.contains("\(block.id)#\($0.start)") },
                of: words,
                in: block
            )
            if !entries.isEmpty {
                slide.blocks[blockIndex].emphasis = (block.emphasis ?? []) + entries
            }
        }
        return slide
    }
}

/// The comparisons last worked out, by the slide asked of: a slide equal to
/// one remembered is given its marks without working them out again. Only a
/// slide that draws a comparison is remembered, and only the most recent
/// `capacity`, so a deck's worth of other slides passing through can't hold
/// memory. Safe to ask from any thread.
final class LampPresentationComparisonMemo: @unchecked Sendable {
    static let shared = LampPresentationComparisonMemo(capacity: 32)

    private struct Entry {
        let slide: LampPresentationSlide
        let marked: LampPresentationSlide
        /// Which working out this was, counted from 1.
        let serial: Int
    }

    let capacity: Int
    private let lock = NSLock()
    /// Most recently asked last.
    private var entries: [Entry] = []
    private var worked = 0

    init(capacity: Int) {
        self.capacity = max(capacity, 1)
    }

    /// How many comparisons this memo has worked out.
    var computations: Int {
        lock.lock()
        defer { lock.unlock() }
        return worked
    }

    /// Which working out `slide`'s remembered marks came from; nil where none
    /// are remembered.
    func serial(of slide: LampPresentationSlide) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return entries.last { $0.slide == slide }?.serial
    }

    /// `slide`'s marks: remembered, else worked out by `work` (outside the
    /// lock, so two threads may each work out one slide once) and remembered.
    func marked(
        _ slide: LampPresentationSlide, _ work: (LampPresentationSlide) -> LampPresentationSlide
    ) -> LampPresentationSlide {
        lock.lock()
        if let index = entries.lastIndex(where: { $0.slide == slide }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            lock.unlock()
            return entry.marked
        }
        lock.unlock()
        let marked = work(slide)
        lock.lock()
        worked += 1
        entries.append(Entry(slide: slide, marked: marked, serial: worked))
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        lock.unlock()
        return marked
    }
}

/// How a comparison finds the words two passages do not share.
enum LampPresentationComparison {
    struct Word: Equatable {
        /// Offsets into the block's characters.
        var start: Int
        var end: Int
        /// What two words are compared by: letters and numbers alone, in
        /// lower case, so "God," and "god" are one word.
        var key: String
    }

    /// The words of `text`: runs of letters and numbers, with an apostrophe
    /// inside a word kept in it ("God's"). Everything else separates words,
    /// so "God—who" and "God — who" are the same two words.
    static func words(in text: String) -> [Word] {
        let characters = Array(text)
        func isWordCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        func joinsWord(at index: Int) -> Bool {
            let c = characters[index]
            guard c == "'" || c == "\u{2019}", index > 0, index + 1 < characters.count else { return false }
            return isWordCharacter(characters[index - 1]) && isWordCharacter(characters[index + 1])
        }
        var words: [Word] = []
        var index = 0
        while index < characters.count {
            guard isWordCharacter(characters[index]) else {
                index += 1
                continue
            }
            let start = index
            while index < characters.count, isWordCharacter(characters[index]) || joinsWord(at: index) {
                index += 1
            }
            let key = String(characters[start..<index].filter(isWordCharacter)).lowercased()
            words.append(Word(start: start, end: index, key: key))
        }
        return words
    }

    /// The most words a comparison reads in a column. A slide's column holds
    /// a few dozen; past this the slide marks nothing, in every mode, since
    /// both the table aligning two columns and the marks, an emphasis entry
    /// a word, grow with a column's length, and are made while a deck is
    /// validated (record 0105).
    static let mostWords = 500

    /// The pairs of positions, in `a` and in `b`, that one longest common
    /// subsequence of the two keeps: the words they share, in order.
    static func common(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        var lengths = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                lengths[i][j] = a[i] == b[j]
                    ? lengths[i + 1][j + 1] + 1
                    : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var kept: [(Int, Int)] = []
        var i = 0
        var j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                kept.append((i, j))
                i += 1
                j += 1
            } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return kept
    }

    /// Emphasis entries drawing `marked`, one for each word, each naming the
    /// occurrence it is so a word that appears twice is marked only where it
    /// differs.
    ///
    /// A word apiece rather than a phrase for each run of them: the matcher
    /// cannot place a phrase that repeats inside itself ("very very"), and
    /// an author's own emphasis overlapping a phrase would drop the whole of
    /// it rather than the one word they share.
    static func entries(
        marking marked: [Word],
        of words: [Word],
        in block: LampPresentationBlock
    ) -> [LampPresentationEmphasis] {
        let characters = Array(block.text)
        return marked.compactMap { word in
            let text = String(characters[word.start..<word.end])
            let probe = LampPresentationEmphasis(text: text)
            guard let occurrence = probe.matches(in: characters).firstIndex(where: { $0.lowerBound == word.start })
            else { return nil }
            return LampPresentationEmphasis(text: text, occurrence: occurrence + 1)
        }
    }
}
