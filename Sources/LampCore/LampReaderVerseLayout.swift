import Foundation
import LampModuleKit

public struct LampReaderTextRange: Codable, Equatable, Sendable {
    public let startOffset: Int
    public let endOffset: Int

    public init(startOffset: Int, endOffset: Int) {
        self.startOffset = startOffset
        self.endOffset = endOffset
    }
}

public enum LampReaderPoetryLayout {
    /// Some source modules can only mark poetry at verse granularity even when a
    /// prose introduction and a quoted poetic line share the same verse. Recover
    /// the quoted range when the punctuation clearly introduces speech so the
    /// reader does not indent the prose along with it.
    public static func partialRange(in text: String, isPoetry: Bool) -> LampReaderTextRange? {
        guard isPoetry else { return nil }
        let characters = Array(text)
        guard characters.count > 2 else { return nil }

        let quotePairs: [(opening: Character, closing: Character)] = [
            ("\u{201C}", "\u{201D}"),
            ("\"", "\""),
        ]
        for pair in quotePairs {
            guard let start = characters.firstIndex(of: pair.opening), start > 0 else { continue }
            let prefix = String(characters[..<start]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard introducesQuotedPoetry(prefix) else { continue }

            let searchStart = characters.index(after: start)
            let closing = characters[searchStart...].lastIndex(of: pair.closing)
            let end = closing.map { characters.index(after: $0) } ?? characters.endIndex
            guard end > start else { continue }
            return LampReaderTextRange(startOffset: start, endOffset: end)
        }
        return nil
    }

    private static func introducesQuotedPoetry(_ prefix: String) -> Bool {
        guard let finalCharacter = prefix.last else { return false }
        if finalCharacter == ":" { return true }

        let normalized = prefix.lowercased()
        let speechVerbs = [
            "answered", "called", "cried", "declared", "proclaimed",
            "replied", "said", "sang", "shouted", "spoke",
        ]
        return speechVerbs.contains { verb in
            normalized.hasSuffix("\(verb),") || normalized.hasSuffix("\(verb):")
        }
    }
}

/// A translation verse's stored offsets, read so that no Character is split.
///
/// A tag's offsets and a note's marker count code points (see
/// `LampVerseOffsets`). Core's collector writes them only between
/// Characters, but a module from elsewhere — a Python converter, a file made
/// by hand — can put one between a letter and its vowel point, or inside a
/// joined emoji. Drawn as it stands, that cuts the Character in two: a mark
/// sits between ב and its dagesh, or a red letter colours half of one. So,
/// as core (record 0090) and the phone read them:
///
/// - a **marker** (a note's numeral) inside a Character goes after it, at
///   the end of the Character, never inside it: core's
///   `characterEnd(atOrAfterScalar:)`;
/// - a **range** (a tag, the words of Jesus, a Strong's word) covers every
///   Character it touches: its start goes back to the start of the
///   Character it begins in, its end on to the end of the one it ends in.
public extension LampVerseOffsets {
    /// A tag's code points widened to whole Characters. Nil where either end
    /// is outside the text or they are out of order.
    func wholeCharacters(fromScalar start: Int, to end: Int) -> Range<Int>? {
        guard start <= end,
              let first = characterOffset(ofScalar: start),
              let lower = scalarOffset(ofCharacter: first),
              let upper = characterEnd(atOrAfterScalar: end)
        else { return nil }
        return lower..<upper
    }

    /// The UTF-16 range a text view draws a tag over, widened to whole
    /// Characters, or nil where the tag does not fit the text.
    func utf16Range(fromScalar start: Int, to end: Int) -> NSRange? {
        guard let scalars = wholeCharacters(fromScalar: start, to: end),
              let lower = utf16Offset(ofScalar: scalars.lowerBound),
              let upper = utf16Offset(ofScalar: scalars.upperBound)
        else { return nil }
        return NSRange(location: lower, length: upper - lower)
    }

    /// The UTF-16 range of the Characters between two Character offsets:
    /// how a text view reaches the reader's own ranges — a highlight, a run
    /// of a poetry verse — which are counted in Characters.
    func utf16Range(fromCharacter start: Int, to end: Int) -> NSRange? {
        guard start <= end,
              let lower = scalarOffset(ofCharacter: start).flatMap(utf16Offset(ofScalar:)),
              let upper = scalarOffset(ofCharacter: end).flatMap(utf16Offset(ofScalar:))
        else { return nil }
        return NSRange(location: lower, length: upper - lower)
    }

    /// Tagged spans as a line marks them: each widened to whole Characters,
    /// in order, any that falls outside the text or is empty left out, and
    /// any that overlap joined. Code points in and out, so the line is cut
    /// from `text.unicodeScalars` at Character boundaries only.
    func wholeCharacterSpans(_ spans: [Range<Int>]) -> [Range<Int>] {
        let widened = spans
            .filter { !$0.isEmpty }
            .compactMap { wholeCharacters(fromScalar: $0.lowerBound, to: $0.upperBound) }
            .sorted { $0.lowerBound < $1.lowerBound }
        // Two that overlap once widened — as two meeting inside a letter
        // do — are marked as one, so every Character a tag covers is marked.
        var kept: [Range<Int>] = []
        for span in widened {
            if let last = kept.last, span.lowerBound < last.upperBound {
                kept[kept.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else {
                kept.append(span)
            }
        }
        return kept
    }

    /// A verse's Strong's lookups: the verse cut at every edge of every
    /// Strong's tag, each widened to whole Characters, and each piece any
    /// tag covers looked up by the keys of every tag covering it. One rule
    /// for every way widened tags meet: two that widen onto one word are one
    /// lookup with both keys; two that share only a Character have both
    /// keys there, and each its own key on what it covers alone. A tag
    /// outside the text, empty, or with no key the reader looks up (H853 and
    /// the other markers `readerLookupKeys` suppresses) is left out, so it
    /// cannot widen another key's word.
    ///
    /// `word` is the whole of the words of the tags covering the piece,
    /// which is what a lookup names. Swept once over the tags' edges in
    /// order, each piece touching only the tags that cover it.
    func strongsSegments(
        _ annotations: [LampVerseAnnotation]
    ) -> [(scalars: Range<Int>, annotations: [LampVerseAnnotation], word: Range<Int>)] {
        let tagged: [(range: Range<Int>, annotation: LampVerseAnnotation)] = annotations.compactMap { annotation in
            guard let strongs = annotation.strongs,
                  !LampStrongsKey.readerLookupKeys([strongs]).isEmpty,
                  annotation.startOffset >= 0, annotation.endOffset > annotation.startOffset,
                  let range = wholeCharacters(fromScalar: annotation.startOffset, to: annotation.endOffset)
            else { return nil }
            return (range, annotation)
        }
        guard !tagged.isEmpty else { return [] }
        var starting: [Int: [Int]] = [:]
        var ending: [Int: [Int]] = [:]
        for (position, tag) in tagged.enumerated() {
            starting[tag.range.lowerBound, default: []].append(position)
            ending[tag.range.upperBound, default: []].append(position)
        }
        let edges = Set(starting.keys).union(ending.keys).sorted()
        var active = Set<Int>()
        var segments: [(scalars: Range<Int>, annotations: [LampVerseAnnotation], word: Range<Int>)] = []
        for (lower, upper) in zip(edges, edges.dropFirst()) {
            for position in ending[lower] ?? [] { active.remove(position) }
            for position in starting[lower] ?? [] { active.insert(position) }
            guard !active.isEmpty else { continue }
            // In the verse's order, as stored.
            let covering = active.sorted()
            var wordStart = Int.max
            var wordEnd = Int.min
            for position in covering {
                wordStart = min(wordStart, tagged[position].range.lowerBound)
                wordEnd = max(wordEnd, tagged[position].range.upperBound)
            }
            segments.append((lower..<upper, covering.map { tagged[$0].annotation }, wordStart..<wordEnd))
        }
        return segments
    }
}

/// A verse marker's link: the note it opens, by verse, kind and stored
/// index, and the companion translation whose note it is (nil for the
/// translation being read). A footnote's is `lamp-bible-footnote://`, a
/// cross-reference's `lamp-bible-cross-reference://`, each
/// `<verse>/<index>?in=<companion>`; the Mac's reader
/// reads both.
public struct LampReaderNoteLink: Equatable, Hashable, Sendable {
    public let verse: Int
    public let kind: LampVerseLayout.Mark.Kind
    /// Which of the verse's notes of its kind, as stored.
    public let index: Int
    public var companionID: String?

    public init(verse: Int, kind: LampVerseLayout.Mark.Kind, index: Int, companionID: String? = nil) {
        self.verse = verse
        self.kind = kind
        self.index = index
        self.companionID = companionID
    }

    public static let footnoteScheme = "lamp-bible-footnote"
    public static let crossReferenceScheme = "lamp-bible-cross-reference"

    public var url: URL? {
        var components = URLComponents()
        components.scheme = kind == .footnote ? Self.footnoteScheme : Self.crossReferenceScheme
        components.host = String(verse)
        components.path = "/\(index)"
        if let companionID {
            components.queryItems = [URLQueryItem(name: "in", value: companionID)]
        }
        return components.url
    }

    public init?(url: URL) {
        let kind: LampVerseLayout.Mark.Kind
        switch url.scheme {
        case Self.footnoteScheme?: kind = .footnote
        case Self.crossReferenceScheme?: kind = .crossReference
        default: return nil
        }
        guard let host = url.host, let verse = Int(host), let index = Int(url.lastPathComponent) else { return nil }
        self.init(
            verse: verse, kind: kind, index: index,
            companionID: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "in" }?.value
        )
    }
}

/// The note a marker opens, as the panel under its verse shows it.
public enum LampReaderOpenedNote: Equatable, Sendable {
    /// A translator's note, with the numeral its marker shows.
    case footnote(number: Int, LampVerseFootnote)
    /// A cross-reference, with the label its marker shows (its own, or a
    /// dagger).
    case crossReference(label: String, LampVerseCrossReference)

    /// What `link` opens in a verse drawn as `layout`, with `apparatus` its
    /// notes: nil for a marker not drawn — a cross-reference hidden, a mark
    /// naming no note — or an index past the verse's notes.
    public init?(_ link: LampReaderNoteLink, apparatus: LampVerseApparatus, layout: LampReaderVerseLayout) {
        guard layout.markers.contains(where: { $0.kind == link.kind && $0.index == link.index }) else { return nil }
        switch link.kind {
        case .footnote:
            guard let number = layout.number(ofFootnote: link.index),
                  apparatus.footnoteReferences.indices.contains(link.index),
                  case let id = apparatus.footnoteReferences[link.index].footnoteID,
                  let note = apparatus.footnotes.first(where: { $0.id == id }) else { return nil }
            self = .footnote(number: number, note)
        case .crossReference:
            guard apparatus.crossReferences.indices.contains(link.index) else { return nil }
            self = .crossReference(label: layout.label(ofCrossReference: link.index), apparatus.crossReferences[link.index])
        }
    }
}

/// How a verse's markers are put into its text: a translator's note's
/// numeral and a cross-reference's letter.
///
/// Where each goes is `LampReaderVerseLayout`'s, by core's layout: a note counts
/// code points, a text view UTF-16 units, and the two part company at the
/// first pointed Hebrew word, the first decomposed accent, the first emoji.
/// All of it goes through `LampVerseOffsets`.
public enum LampReaderFootnoteMarks {
    /// One marker to put in: where it goes in the text, which of the verse's
    /// notes it opens, and what it shows.
    public struct Insertion: Equatable, Sendable {
        /// A UTF-16 offset into the text, which is what a text view counts in.
        public let location: Int
        /// A footnote's or a cross-reference's.
        public let kind: LampVerseLayout.Mark.Kind
        /// Which of the verse's notes of its kind, as stored: an index into
        /// its apparatus's `footnoteReferences` or `crossReferences`.
        public let index: Int
        /// Its place among the verse's markers in the order drawn.
        public let order: Int
        /// What it shows: a footnote's numeral, 1, 2, … in the order drawn;
        /// a cross-reference's printed label, or a dagger.
        public let label: String

        public init(location: Int, kind: LampVerseLayout.Mark.Kind = .footnote, index: Int, order: Int? = nil, label: String? = nil) {
            self.location = location
            self.kind = kind
            self.index = index
            self.order = order ?? index
            self.label = label ?? String(index + 1)
        }
    }

    /// What sets two numerals at one place apart: FIGURE SPACE (U+2007).
    ///
    /// Digits side by side are one number to the bidi algorithm, laid out
    /// left to right, so in a Hebrew verse notes 1 and 2 drew as "12", 2
    /// right of 1 and read first (record 0098's second edge, the bundled
    /// TAHOT's 1 Samuel 9:1). With whitespace between them each numeral is
    /// a number of its own, ordered by the words around it as the layout
    /// engine orders any words: right to left after Hebrew, left to right
    /// after English or a Latin word in a Hebrew verse, wherever the verse
    /// stands in its paragraph. The reader adds no direction mark and
    /// decides no direction. This space is whitespace to the bidi algorithm
    /// and no line-break opportunity, so the numerals never part at a line's
    /// end; a no-break space (U+00A0, U+202F) is a common separator, which
    /// joins the numbers again, and a thin space (U+2009) lets the line
    /// break between them.
    public static let separator = "\u{2007}"

    /// For each marker one of several at its place, by its `order`, the
    /// first of them drawn: the group's markers, footnotes' and
    /// cross-references' alike, share that one's link
    /// (the reader's note link). A marker alone at its place is not
    /// listed and keeps its own link.
    public static func groupLeads(_ insertions: [Insertion]) -> [Int: Insertion] {
        var atPlace: [Int: [Insertion]] = [:]
        for insertion in insertions { atPlace[insertion.location, default: []].append(insertion) }
        var leads: [Int: Insertion] = [:]
        for group in atPlace.values where group.count > 1 {
            let lead = group.min { $0.order < $1.order }!
            for insertion in group { leads[insertion.order] = lead }
        }
        return leads
    }
}

/// The unit a translation verse's stored offsets were written in.
///
/// A Bible imported before core's collector counted code points keeps its
/// offsets in Characters until it is imported again (core record 0090), and
/// its tags' own stored `text` says so: cut by Characters it reads as each
/// tag's words, cut by code points it doesn't. Such a verse is read by
/// Characters; every other verse as written, in code points — as the phone
/// reads it.
///
/// Only words the tag stores are evidence (`textIsStored`). Where a tag
/// stores none, core cuts its `text` from the verse by its offsets as code
/// points, so it always matches code points whatever the offsets meant, and
/// counted, it outvoted the stored words of the verse's other tags.
public enum LampVerseOffsetUnits {
    /// Whether `annotations` were written in Characters: the verse has a
    /// Character of several code points, at least one tag stores its words,
    /// every such tag's words are what its offsets cut by Characters, and
    /// not every one's are what they cut by code points.
    public static func countsCharacters(
        _ annotations: [LampVerseAnnotation], in offsets: LampVerseOffsets
    ) -> Bool {
        guard offsets.characterCount != offsets.scalarCount else { return false }
        let texted = annotations.filter { $0.textIsStored && !($0.text ?? "").isEmpty }
        guard !texted.isEmpty else { return false }
        // Cut through the UTF-16 offsets `offsets` holds, from one copy of
        // the verse: `substring(fromScalar:to:)` walks from the start for
        // each end of each tag.
        let words = NSString(string: offsets.text)
        func cut(fromScalar start: Int, to end: Int) -> String? {
            guard start <= end,
                  let lower = offsets.utf16Offset(ofScalar: start),
                  let upper = offsets.utf16Offset(ofScalar: end)
            else { return nil }
            return words.substring(with: NSRange(location: lower, length: upper - lower))
        }
        guard !texted.allSatisfy({ cut(fromScalar: $0.startOffset, to: $0.endOffset) == $0.text })
        else { return false }
        return texted.allSatisfy { annotation in
            guard let start = offsets.scalarOffset(ofCharacter: annotation.startOffset),
                  let end = offsets.scalarOffset(ofCharacter: annotation.endOffset)
            else { return false }
            return cut(fromScalar: start, to: end) == annotation.text
        }
    }

    /// A verse's note marks in code points, one for each mark, in order. A
    /// mark carries no words of its own to say which unit it was counted
    /// in; the verse's tags, written by the same import, do. A verse with no
    /// tag that stores its words is read as written.
    ///
    /// In a verse counted in Characters, a stored mark outside the text is
    /// not clamped onto it, where it would stand beside the wrong words, but
    /// left out as the old reader left it: it becomes -1, which no text
    /// holds, so `LampReaderFootnoteMarks` passes it over and numbers it
    /// last. A mark at the code-point length is core's, given
    /// a note no mark names (0090), already in code points, and stays.
    public static func footnoteOffsets(
        _ marks: [Int], taggedBy annotations: [LampVerseAnnotation], in offsets: LampVerseOffsets
    ) -> [Int] {
        guard countsCharacters(annotations, in: offsets) else { return marks }
        return marks.map { mark in
            if mark == offsets.scalarCount { return mark }
            return offsets.scalarOffset(ofCharacter: mark) ?? -1
        }
    }

    /// The verse's tags with offsets in code points: moved where the verse
    /// counts Characters, any outside its text then left out, and as they
    /// are otherwise.
    public static func inCodePoints(
        _ annotations: [LampVerseAnnotation], in offsets: LampVerseOffsets
    ) -> [LampVerseAnnotation] {
        guard countsCharacters(annotations, in: offsets) else { return annotations }
        // Both bounds checked in Characters first: a tag outside the text is
        // left out, as the old reader left it, never clamped onto it.
        return annotations.compactMap { annotation in
            guard annotation.startOffset <= annotation.endOffset,
                  let start = offsets.scalarOffset(ofCharacter: annotation.startOffset),
                  let end = offsets.scalarOffset(ofCharacter: annotation.endOffset)
            else { return nil }
            return LampVerseAnnotation(
                kind: annotation.kind,
                startOffset: start,
                endOffset: end,
                text: annotation.text,
                strongs: annotation.strongs,
                morphology: annotation.morphology,
                lemma: annotation.lemma,
                startReference: annotation.startReference,
                endReference: annotation.endReference,
                textIsStored: annotation.textIsStored
            )
        }
    }
}

/// A translation verse as the reader draws it in one text view: where its
/// lines break, how each is set, and where its notes' markers go, in UTF-16
/// into the verse's text, which a text view counts in.
///
/// Laid out by core (`LampVerseLayout.runs`), as the phone lays a verse out
/// (`TranslationVerseLineLayout`):
///
/// - **Breaks.** Each later line that starts a line of its own is a
///   paragraph: the last whitespace unit before it, the space that joins it
///   to the line before, is drawn as `"\n"`, one unit for one, so the drawn
///   verse is as long as its text and every Character count stays the same.
///   A line with no space before it carries on the line before. A unit that
///   is `"\n"` already, or follows `"\r"`, is left as it is.
/// - **Indent.** Each line is set by a paragraph style of its own
///   (`paragraphStyle(indent:stanzaBreak:base:)`): in by its indent, a
///   wrapped line a step further, never past `deepestIndent`.
/// - **Markers.** A footnote's marker goes where core places it: in the run
///   that ends at or after it, held inside the run's drawn words, so one at
///   a line's start is drawn at the end of the line before, ahead of the
///   break (record 0098's run-boundary clause, amended). Footnotes are
///   numbered 1, 2, … in the order drawn. A mark naming no note the verse
///   has, and one outside its text, is neither drawn nor numbered, as on the
///   phone; the others keep their stored indices.
///
/// A verse with no usable lines is one run, set by its `poetry.indent`. A
/// verse whose quoted poetry the reader guessed from its punctuation
/// (`LampReaderPoetryLayout.partialRange`) is laid out by lines made from the
/// guess, so there is one way a verse is drawn: the words before the
/// quotation flush, the quotation at the verse's indent, any words after it
/// flush. Where the quotation's opening quote touches the words before it,
/// with no space to draw its break on, the reader puts a break of its own
/// in (`Line.insertsBreak`), marked as its apparatus.
public struct LampReaderVerseLayout: Equatable, Sendable {
    /// A line inside the verse: a paragraph of its own.
    public struct Line: Equatable, Sendable {
        /// The UTF-16 offset of its first character in the verse's text.
        public let start: Int
        /// Whether the unit before `start`, the space joining it to the line
        /// before, is drawn as `"\n"`.
        public let replacesJoiningSpace: Bool
        /// Drawn: 0 to `LampReaderVerseLayout.deepestIndent`.
        public let indent: Int
        public let stanzaBreak: Bool
        /// Whether a `"\n"` of the reader's own is put in before `start`: a
        /// guessed quotation whose opening quote touches the words before it
        /// (`said:“…`), with no space to draw the break on, as the reader
        /// drew it on a line of its own before lines (found by Codex). It is
        /// marked as the reader's apparatus, as a marker is, so no count
        /// into the verse's words includes it.
        public let insertsBreak: Bool

        public init(start: Int, replacesJoiningSpace: Bool, indent: Int, stanzaBreak: Bool, insertsBreak: Bool = false) {
            self.start = start
            self.replacesJoiningSpace = replacesJoiningSpace
            self.indent = indent
            self.stanzaBreak = stanzaBreak
            self.insertsBreak = insertsBreak
        }
    }

    /// A footnote's or a cross-reference's marker as drawn.
    public struct Marker: Equatable, Sendable {
        public let kind: LampVerseLayout.Mark.Kind
        /// The UTF-16 offset in the verse's text it is put in at.
        public let location: Int
        /// Which of the verse's notes of its kind it is, as stored: an index
        /// into `footnoteReferences` or `crossReferences`.
        public let index: Int

        public init(kind: LampVerseLayout.Mark.Kind = .footnote, location: Int, index: Int) {
            self.kind = kind
            self.location = location
            self.index = index
        }
    }

    /// Whether the verse's first words start a line of their own; if not,
    /// they carry on the line or paragraph before.
    public let beginsLine: Bool
    /// The first line's indent, drawn; 0 where it does not begin a line.
    public let indent: Int
    public let stanzaBreak: Bool
    /// The lines after the first that start paragraphs of their own.
    public let lines: [Line]
    /// Whether the verse's last line is a poetry line (indent 1 and up); a
    /// flush line, or prose, carries on into prose after it.
    public let endsInPoetryLine: Bool
    /// Its markers in the order drawn: by place, and at one place its
    /// footnotes before its cross-references, each as stored. Footnotes are
    /// numbered in this order, the first 1.
    public let markers: [Marker]
    /// Each cross-reference's printed label, as stored; nil or empty draws a
    /// dagger.
    public let crossReferenceLabels: [String?]

    /// The dagger a cross-reference with no label of its own shows.
    public static let dagger = "\u{2020}"

    /// Its footnotes' markers in the order drawn.
    public var footnotes: [Marker] { markers.filter { $0.kind == .footnote } }

    /// A footnote's number, 1 and up, by its stored index; nil for one not
    /// drawn.
    public func number(ofFootnote index: Int) -> Int? {
        footnotes.firstIndex { $0.index == index }.map { $0 + 1 }
    }

    /// What a cross-reference's marker shows: its printed label, or a dagger.
    public func label(ofCrossReference index: Int) -> String {
        Self.label(crossReferenceLabels.indices.contains(index) ? crossReferenceLabels[index] : nil)
    }

    public static func label(_ printed: String?) -> String {
        printed.flatMap { $0.isEmpty ? nil : $0 } ?? dagger
    }

    /// The deepest indent drawn: a deeper one is drawn at this one, so a
    /// broken module never asks for a line off the page.
    public static let deepestIndent = 4

    /// `indent` as drawn: from 0 to `deepestIndent`.
    public static func drawnIndent(_ indent: Int) -> Int { min(max(indent, 0), deepestIndent) }

    /// Whether a stanza starts with `verse`'s first words: its `poetry`'s
    /// stanza break, or one on a first line at offset 0, which core gives
    /// the verse's first run (`LampVerseLayout`). What a row's or a
    /// paragraph's room above it reads, without laying the verse out.
    public static func beginsStanza(_ verse: LampVerse) -> Bool {
        guard let poetry = verse.poetry else { return false }
        if poetry.stanzaBreak { return true }
        guard let first = poetry.lines?.first, first.offset == 0 else { return false }
        return first.stanzaBreak
    }

    /// Whether the verse is drawn with any paragraph style of its own.
    public var setsLines: Bool { beginsLine || !lines.isEmpty }

    /// `verse` laid out with what its translation prints beside it. Its
    /// footnote marks are read in code points, moved there from a Bible
    /// imported while core still counted Characters as the verse's tags
    /// show (`LampVerseOffsetUnits`, record 0098); its cross-references'
    /// were written in code points from the first. Cross-references are
    /// left out before anything is placed unless `showsCrossReferences`, so
    /// with them hidden the verse is drawn exactly as one with none; and a
    /// cross-reference with neither a passage nor printed words opens
    /// nothing, and is neither drawn nor counted.
    public init(
        verse: LampVerse, apparatus: LampVerseApparatus?, showsCrossReferences: Bool = true,
        offsets known: LampVerseOffsets? = nil
    ) {
        let offsets = known ?? LampVerseOffsets(verse.text)
        var crossReferenceOffsets: [Int] = []
        if let apparatus, showsCrossReferences {
            crossReferenceOffsets = apparatus.crossReferences.map { entry in
                entry.references.isEmpty && (entry.text ?? "").isEmpty ? -1 : entry.offset
            }
        }
        var footnoteOffsets: [Int] = []
        if let apparatus, !apparatus.footnoteReferences.isEmpty {
            let stored = apparatus.footnoteReferences
            let drawn = LampVerseOffsetUnits.footnoteOffsets(stored.map(\.offset), taggedBy: verse.annotations, in: offsets)
            let named = Set(apparatus.footnotes.map(\.id))
            // A mark naming no note: -1, which no text holds, so core
            // places it nowhere and the others keep their indices.
            footnoteOffsets = zip(stored, drawn).map { named.contains($0.footnoteID) ? $1 : -1 }
        }
        self.init(
            offsets: offsets, poetry: verse.poetry, footnoteOffsets: footnoteOffsets,
            crossReferenceOffsets: crossReferenceOffsets,
            crossReferenceLabels: apparatus?.crossReferences.map(\.label) ?? []
        )
    }

    /// A verse's text laid out by its `poetry`, its footnote marks at
    /// `footnoteOffsets` (code points, as stored; one outside the text is
    /// left out). With no usable lines, a quotation the reader guesses is
    /// poetry is laid out by lines made from the guess.
    public init(
        offsets: LampVerseOffsets, poetry: LampVersePoetry?, footnoteOffsets: [Int] = [],
        crossReferenceOffsets: [Int] = [], crossReferenceLabels: [String?] = []
    ) {
        let text = offsets.text
        var lines = poetry?.lines.flatMap { LampVerseLines.usable($0, in: offsets) ? $0 : nil }
        var indent = poetry?.indent ?? 0
        var stanzaBreak = poetry?.stanzaBreak ?? false
        var guessed = false
        if lines == nil, let range = LampReaderPoetryLayout.partialRange(in: text, isPoetry: poetry != nil),
           let made = Self.lines(guessedFrom: range, in: offsets, indent: indent) {
            lines = made
            guessed = true
        }
        if guessed {
            // The words before the quotation are the verse's own first line,
            // flush; its stanza break stays with the verse.
            indent = 0
        }
        let runs = LampVerseLayout.runs(
            offsets, lines: lines, indent: indent, stanzaBreak: stanzaBreak,
            footnoteOffsets: footnoteOffsets, crossReferenceOffsets: crossReferenceOffsets
        )
        let scalars = Array(text.unicodeScalars)
        var drawnLines: [Line] = []
        for (previous, run) in zip(runs, runs.dropFirst()) {
            // What parts the line from the one before: whole whitespace
            // Characters. A line that meets the one before with no space
            // carries on it: there is no character to draw as the break.
            let gap = previous.drawnRange.upperBound..<previous.scalarRange.upperBound
            guard let start = offsets.utf16Offset(ofScalar: run.scalarRange.lowerBound) else { continue }
            guard !gap.isEmpty else {
                // A guessed quotation keeps its line, on a break of the
                // reader's own; a verse's own line carries on.
                if guessed {
                    drawnLines.append(Line(
                        start: start, replacesJoiningSpace: false, indent: Self.drawnIndent(run.indent),
                        stanzaBreak: run.stanzaBreak, insertsBreak: true
                    ))
                }
                continue
            }
            // Its last code point is a Character of its own and one UTF-16
            // unit, as whitespace is: drawn as "\n" it keeps every count.
            // Not where it is "\n" already, nor after a "\r", which would
            // join it into one Character "\r\n" and ends the paragraph
            // already; nor where it is more than one unit.
            let last = scalars[gap.upperBound - 1]
            let afterReturn = gap.count > 1 && scalars[gap.upperBound - 2] == "\r"
            drawnLines.append(Line(
                start: start,
                replacesJoiningSpace: last != "\n" && !afterReturn && last.utf16.count == 1,
                indent: Self.drawnIndent(run.indent),
                stanzaBreak: run.stanzaBreak
            ))
        }
        let first = runs.first
        // A guessed verse begins its own line, as it always has.
        beginsLine = guessed || (first?.beginsLine ?? false)
        self.indent = beginsLine ? Self.drawnIndent(first?.indent ?? 0) : 0
        // The first run's own: core gives it the stanza break of a first
        // line at offset 0 as well as the verse's (found by Codex).
        self.stanzaBreak = first?.stanzaBreak ?? stanzaBreak
        self.lines = drawnLines
        // A guessed verse ends as a poetry verse did: its own paragraph.
        endsInPoetryLine = guessed || ((drawnLines.last?.indent ?? (beginsLine ? self.indent : 0)) > 0)
        markers = runs.flatMap(\.marks).compactMap { mark in
            guard let location = offsets.utf16Offset(ofScalar: mark.offset) else { return nil }
            return Marker(kind: mark.kind, location: location, index: mark.index)
        }
        self.crossReferenceLabels = crossReferenceLabels
    }

    /// Where `verse`'s lines begin and end, for carrying a paragraph on
    /// through it (the Mac reader's paragraph planner): nil where it has no lines of
    /// its own that break inside it, as the phone has none for it, when it
    /// is a verse of poetry or of prose as a whole. A guessed quotation is
    /// not lines of its own.
    public static func carryOn(of verse: LampVerse) -> (beginsLine: Bool, endsInPoetryLine: Bool)? {
        guard let poetry = verse.poetry, poetry.lines != nil else { return nil }
        let layout = LampReaderVerseLayout(offsets: LampVerseOffsets(verse.text), poetry: poetry)
        guard !layout.lines.isEmpty else { return nil }
        return (layout.beginsLine, layout.endsInPoetryLine)
    }

    /// The lines a guessed quotation makes, in code points: the quotation
    /// at the verse's indent (at least 1), and the words after it, past the
    /// space after it, flush. Nil where it makes no line inside the verse.
    private static func lines(guessedFrom range: LampReaderTextRange, in offsets: LampVerseOffsets, indent: Int) -> [LampVerseLine]? {
        guard let start = offsets.scalarOffset(ofCharacter: range.startOffset), start > 0 else { return nil }
        var lines = [LampVerseLine(offset: start, indent: max(indent, 1))]
        let characters = Array(offsets.text)
        var after = range.endOffset
        while after < characters.count, characters[after].isWhitespace { after += 1 }
        if after > range.endOffset, after < characters.count, let closing = offsets.scalarOffset(ofCharacter: after) {
            lines.append(LampVerseLine(offset: closing, indent: 0))
        }
        return lines
    }

    /// Where a UTF-16 offset into the verse's text stands once the breaks the
    /// reader puts in (`Line.insertsBreak`) are in: past each one before it.
    /// A marker at a line's start stays ahead of that line's break, on the
    /// line before.
    public func drawnLocation(of location: Int) -> Int {
        location + lines.filter { $0.insertsBreak && $0.start < location }.count
    }

    /// The markers to put into the verse's text, furthest first
    /// (`LampReaderFootnoteMarks.insert`), each with its kind, its stored
    /// index, its place in the order drawn and what it shows. `base` is
    /// where the verse's text starts in the text they go into.
    public func insertions(base: Int = 0) -> [LampReaderFootnoteMarks.Insertion] {
        var footnoteNumber = 0
        return markers.enumerated()
            .map { order, marker in
                let label: String
                switch marker.kind {
                case .footnote:
                    footnoteNumber += 1
                    label = String(footnoteNumber)
                case .crossReference:
                    label = self.label(ofCrossReference: marker.index)
                }
                return LampReaderFootnoteMarks.Insertion(
                    location: base + drawnLocation(of: marker.location), kind: marker.kind, index: marker.index,
                    order: order, label: label
                )
            }
            // At one place, the later marker first, so the earlier, put in
            // after it at the same place, stands before it: 1 2 a.
            .sorted { ($0.location, $0.order) > ($1.location, $1.order) }
    }
}
