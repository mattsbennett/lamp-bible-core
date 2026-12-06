import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A tag on a verse's words. Inside `TranslationCollector` its offsets count
/// the text builder's Characters; in an `ImportedVerse`, and so in the module
/// it becomes, they count code points into the verse's text.
struct ImportedAnnotation: Equatable, Sendable {
    let kind: String
    let start: Int
    let end: Int
    let strongs: String?
    let morphology: String?
    let lemma: String?
}

struct ImportedFootnote: Equatable, Sendable {
    let id: String
    let kind: String
    /// Its words, and the styles and passages in them where the source
    /// marks any (`ImportedNoteContent`).
    var content: ImportedNoteContent
    /// Where the note's marker sits in the verse text: Characters inside the
    /// collector, code points in an `ImportedVerse`, as `ImportedAnnotation`.
    let offset: Int
}

/// A cross-reference printed in a verse: its marker's place, the passages
/// it names where they read exactly (`TranslationCrossReferenceReading`),
/// and the entry as printed, without its origin and caller.
struct ImportedCrossReference: Equatable, Sendable {
    /// A USFM `\xt`'s words and the attribute after its `|`, kept until the
    /// whole source is read and every name it gives a book is known.
    struct Target: Equatable, Sendable {
        var words: String
        var attribute: String?
        /// The location of each USFM 3.1 `\ref` in it, empty for one with
        /// none, and its words outside them.
        var locations: [String] = []
        var wordsOutsideLocations = ""
    }

    /// The printed letter, where the source gives one.
    let label: String?
    /// Where the marker sits: Characters inside the collector, code points
    /// in an `ImportedVerse`, as `ImportedFootnote`.
    let offset: Int
    var refs: [ImportedPassage]
    /// The entry as printed; empty where the source prints nothing.
    let text: String
    /// What `refs` are yet to be read from: a USFM source's `\xt`s. Empty
    /// once they are, and for a source that gives them as it goes (OSIS).
    var targets: [Target] = []

    /// The same entry with its marker at `offset`.
    func moved(to offset: Int) -> ImportedCrossReference {
        ImportedCrossReference(label: label, offset: offset, refs: refs, text: text, targets: targets)
    }
}

struct ImportedVerse: Equatable, Sendable {
    let number: Int
    let text: String
    let annotations: [ImportedAnnotation]
    var footnotes: [ImportedFootnote]
    let paragraph: Bool
    let poetryIndent: Int
    let stanzaBreak: Bool
    /// Where each of the verse's lines begins, the first at 0 where
    /// `poetryIndent` sets one there: Characters inside the collector, code
    /// points in an `ImportedVerse`, as `ImportedAnnotation`. Empty unless
    /// it says more than `poetryIndent` does, which is all a module writes.
    var lines: [LampVerseLine] = []
    /// In the order the source prints them.
    var crossReferences: [ImportedCrossReference] = []
}

struct ImportedHeading: Equatable, Sendable {
    let beforeVerse: Int
    let level: Int
    let text: String
    /// What the heading is, as the source's markup says: a section unless
    /// it says otherwise.
    let kind: LampHeadingKind

    init(beforeVerse: Int, level: Int, text: String, kind: LampHeadingKind = .section) {
        self.beforeVerse = beforeVerse
        self.level = level
        self.text = text
        self.kind = kind
    }
}

struct ImportedChapter: Equatable, Sendable {
    let number: Int
    let headings: [ImportedHeading]
    let verses: [ImportedVerse]
}

struct ImportedBook: Equatable, Sendable {
    let number: Int
    let chapters: [ImportedChapter]
}

/// A run of verse text with a meaning the reader shows: words of Christ,
/// added words, the divine name, Selah, or a word with its Strong's number.
struct SpanStyle: Equatable {
    var kind: String
    var strongs: String?
    var morphology: String?
    var lemma: String?

    static let redLetter = SpanStyle(kind: "red-letter")
    static let added = SpanStyle(kind: "added")
    static let divineName = SpanStyle(kind: "divine-name")
    static let selah = SpanStyle(kind: "selah")

    static func word(strongs: [String], morphology: String? = nil, lemma: String? = nil) -> SpanStyle {
        let keys = representedStrongs(strongs)
        return SpanStyle(
            kind: "strongs",
            strongs: keys.isEmpty ? nil : keys.joined(separator: ","),
            morphology: morphology,
            lemma: lemma
        )
    }

    /// H853 marks the untranslated Hebrew direct object. English texts tie it
    /// to the neighbouring translated word, where it would make that word look
    /// as though it stood for H853, so it is left off.
    static func representedStrongs(_ keys: [String]) -> [String] {
        var seen = Set<String>()
        return keys.compactMap { key in
            guard let normalized = normalizedStrongs(key), normalized != "H853",
                  seen.insert(normalized).inserted else { return nil }
            return normalized
        }
    }

    /// "H07225" → "H7225"; a letter after the number ("H1234a") is dropped.
    ///
    /// Numbers with decimals are the Apostolic Bible Polyglot's: "1510.7.3"
    /// is one of its sub-numbers for the forms of εἰμί, G1510, but "180.2" is
    /// its own number for a Septuagint word Strong's list lacks, which is not
    /// G180, so it is left off. The sub-numbers have two decimals, except
    /// εἰμί's, which may have one.
    static func normalizedStrongs(_ key: String) -> String? {
        guard let prefix = key.first.map({ Character($0.uppercased()) }), prefix == "H" || prefix == "G" else {
            return nil
        }
        let digits = key.dropFirst().prefix(while: \.isNumber)
        guard let number = Int(digits) else { return nil }
        let rest = key.dropFirst(1 + digits.count)
        if rest.first == ".", !(prefix == "G" && number == 1510) {
            let decimals = rest.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
            if decimals.count == 1, let only = decimals.first, !only.isEmpty, only.allSatisfy(\.isNumber) {
                return nil
            }
        }
        return "\(prefix)\(number)"
    }
}

/// Verse text as it arrives in pieces from a source file: runs of whitespace
/// become one space, and none is left at either end. Offsets count
/// `Character`s: a mark arriving in a piece of its own joins the letter
/// before it, and a word is never split inside one. They are not what a
/// module stores; a verse leaving the collector is counted again in code
/// points (`TranslationCollector.countingCodePoints`).
struct VerseTextBuilder {
    private(set) var characters: [Character] = []
    private var spaceIsPending = false
    /// A space written before a note's marker ("Mahanaim \f…\f*?") belongs
    /// to the note, not to punctuation that follows it.
    private var spaceIsBeforeNote = false
    /// A note between a clause's punctuation and the next word, with no
    /// space either side (`Hebrew,\f…\f*\wj ‘Saul`): the word still needs one.
    private var noteFollowsPunctuation = false

    var isEmpty: Bool { characters.isEmpty }
    var length: Int { characters.count }
    /// Where the next visible character will land.
    var nextOffset: Int { characters.count + (spaceIsPending ? 1 : 0) }
    var text: String { String(characters) }

    mutating func append<S: StringProtocol>(_ piece: S) {
        var isFirst = true
        for character in piece {
            defer { isFirst = false }
            if Self.isSpace(character) {
                spaceIsPending = !characters.isEmpty
                noteFollowsPunctuation = false
                continue
            }
            if noteFollowsPunctuation {
                noteFollowsPunctuation = false
                // A space already pending (a line or block marked since the
                // note) is the word's: written here as well, it was two, and
                // a cut that rebuilt the text with one moved every offset
                // after it. Found by Codex.
                if !spaceIsPending, character.isLetter || Self.openingQuotes.contains(character) {
                    characters.append(" ")
                }
            }
            if spaceIsPending {
                spaceIsPending = false
                if !(spaceIsBeforeNote && Self.closingPunctuation.contains(character)) {
                    characters.append(" ")
                }
                spaceIsBeforeNote = false
                appendJoining(character)
            } else if isFirst {
                appendJoining(character)
            } else {
                characters.append(character)
            }
        }
    }

    /// Asked of every character of a Bible: ASCII is answered without a
    /// Unicode property lookup.
    static func isSpace(_ character: Character) -> Bool {
        if let ascii = character.asciiValue {
            return ascii == 32 || (9...13).contains(ascii)
        }
        return character.isWhitespace
    }

    /// A line or block boundary: words on either side stay apart.
    mutating func appendSpace() {
        if !characters.isEmpty { spaceIsPending = true }
    }

    /// Where a footnote's marker goes: after the last character, before any
    /// space still to come.
    mutating func anchorNote() -> Int {
        spaceIsBeforeNote = spaceIsPending
        noteFollowsPunctuation = !spaceIsPending && characters.last.map(Self.clausePunctuation.contains) == true
        return characters.count
    }

    private static let clausePunctuation: Set<Character> = [",", ";", ":", ".", "!", "?"]
    private static let openingQuotes: Set<Character> = ["‘", "“", "\"", "'", "(", "["]

    private static let closingPunctuation: Set<Character> = [
        ".", ",", ";", ":", "!", "?", ")", "]", "}", "\u{2019}", "\u{201D}", "\u{00BB}", "\u{203A}", "\u{2026}",
    ]

    /// The last word written, without punctuation after it: where GBF and
    /// ThML put a Strong's number, after the word it belongs to.
    var precedingWordRange: Range<Int>? {
        var end = characters.count
        while end > 0, !Self.isWordCharacter(characters[end - 1]) { end -= 1 }
        var start = end
        while start > 0, Self.isWordCharacter(characters[start - 1]) { start -= 1 }
        return start < end ? start..<end : nil
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "’" || character == "'" || character == "-"
    }

    func trimmedRange(from start: Int, to end: Int) -> Range<Int>? {
        var start = max(0, start)
        let end = min(end, characters.count)
        while start < end, characters[start] == " " { start += 1 }
        return start < end ? start..<end : nil
    }

    /// A piece can start with a mark that belongs to the previous piece's
    /// last character (a Hebrew vowel point, an accent), and the finished
    /// string would count the two as one character.
    private mutating func appendJoining(_ character: Character) {
        if let last = characters.last {
            let joined = String(last) + String(character)
            if joined.count == 1 {
                characters[characters.count - 1] = Character(joined)
                return
            }
        }
        characters.append(character)
    }
}

/// A translation as a reader walks its source: books, chapters and verses
/// in whatever order and markup the source uses, kept in the 66-book grid.
///
/// Readers call the `mark…` methods where the source starts a paragraph,
/// poetry line or stanza. Where that happens before a verse begins, the verse
/// takes it. Inside a verse it keeps the words on either side apart, and a
/// poetry line, a stanza starting with one, or a paragraph after one is one
/// of the verse's `lines`, starting where its first word lands. One with no
/// words after it in the verse is the next verse's start.
struct TranslationCollector {
    private struct Chapter {
        var headings: [ImportedHeading] = []
        var verses: [Int: ImportedVerse] = [:]
    }

    private struct OpenVerse {
        let number: Int
        let isDuplicate: Bool
        var text = VerseTextBuilder()
        var annotations: [ImportedAnnotation] = []
        var footnotes: [ImportedFootnote] = []
        var crossReferences: [ImportedCrossReference] = []
        var paragraph: Bool
        var poetryIndent: Int
        var stanzaBreak: Bool
        /// The lines marked inside the verse, each at its first Character:
        /// after the line `poetryIndent` sets at its start, if it does.
        var lines: [LampVerseLine] = []
        /// A line marked inside the verse whose first word has not come: its
        /// indent, once a poetry line or a paragraph after one is marked, and
        /// whether a stanza starts with it.
        var waitingIndent: Int?
        var waitingStanzaBreak = false
        /// A psalm's title the source writes inside its first verse
        /// (`\d \v 1 A Psalm of David.`): open while it is being read, and
        /// then where in the verse's text it ends.
        var titleIsOpen = false
        var titleEnd: Int?
        /// The verse opens the acrostic psalm, where what is split off it
        /// may be a stanza's letter rather than a title.
        var titleMayBeStanzaLetter = false
        /// Where each `\d` written after the verse's words begins, and how
        /// many headings were waiting then: the verse's closing lines unless
        /// a new verse follows in the chapter, when they are cut off as
        /// headings over that verse, each where it came among the others.
        /// And how many footnotes and cross-references the verse had then:
        /// those written after are in the lines, and go with them.
        var trailingStarts: [(offset: Int, headingsBefore: Int, footnotesBefore: Int, crossReferencesBefore: Int)] = []
        /// The last `\d` line has ended; words after it are the verse's
        /// own, and make the lines part of the verse.
        var trailingClosed = false

        /// Whether nothing but the title has been written: a paragraph or
        /// line marked now opens the verse.
        var isAtStart: Bool { text.isEmpty || titleEnd == text.length }

        /// Whether the verse has a poetry line yet, at its start or in it: a
        /// paragraph marked after one is a line set flush.
        var hasPoetryLine: Bool { poetryIndent > 0 || !lines.isEmpty }

        /// Words have been written from `start` on: the waiting line, if
        /// one is, begins at the first of them to land. Taken from where it
        /// landed, not from where the text said the next one would, because
        /// the text drops a space it was holding before closing punctuation.
        /// A line that lands with no space before it (punctuation after a
        /// note) carries on the line it follows, as the verse's text reads.
        mutating func landWaitingLine(wordsFrom start: Int) {
            guard waitingIndent != nil || waitingStanzaBreak else { return }
            let characters = text.characters
            var first = start
            while first < characters.count, characters[first] == " " { first += 1 }
            // Only a mark that joined the last letter: nothing has landed.
            guard first < characters.count else { return }
            if let indent = waitingIndent, first > 0, characters[first - 1] == " " {
                lines.append(LampVerseLine(offset: first, indent: indent, stanzaBreak: waitingStanzaBreak))
            }
            // A stanza break with no line marked after it is lost, as it was
            // before lines.
            waitingIndent = nil
            waitingStanzaBreak = false
        }

        /// The verse's lines as a module writes them: the one `poetryIndent`
        /// sets at its start and those in it, only where they say more than
        /// `poetryIndent` does.
        var writtenLines: [LampVerseLine] {
            var all = lines
            if poetryIndent > 0 {
                all.insert(LampVerseLine(offset: 0, indent: poetryIndent, stanzaBreak: stanzaBreak), at: 0)
            }
            guard all.count > 1 || all.first.map({ $0.offset > 0 }) == true else { return [] }
            return all
        }
    }

    private struct ActiveSpan {
        let id: Int
        var style: SpanStyle
        var start: Int
    }

    private(set) var report = LampTranslationImportReport()
    private(set) var bookNumber: Int?
    private(set) var chapterNumber: Int?
    private var chapters: [Int: [Int: Chapter]] = [:]
    private var verse: OpenVerse?
    /// A heading marked inside a verse is `midVerse`. The format has no place
    /// inside a verse for it, so it goes before the next verse — where the
    /// last one still applies (a speaker who carries on, a section that has
    /// begun) but any earlier one in the same verse no longer does.
    private var pendingHeadings: [(level: Int, text: String, kind: LampHeadingKind, midVerse: Bool)] = []
    private var pendingParagraph = false
    private var pendingPoetryIndent = 0
    private var pendingStanzaBreak = false
    private var spans: [ActiveSpan] = []
    private var nextSpanID = 0
    private var footnoteCount = 0
    /// Whether a verse 0 is the source's heading entry for its chapter, as
    /// in a SWORD module, where every chapter has one, rather than a verse
    /// the source numbers 0, which is verse text.
    var versesZeroAreHeadingSlots = false

    mutating func startBook(_ number: Int) {
        finishVerse()
        bookNumber = number
        chapterNumber = nil
        resetBookState()
    }

    /// A book outside the 66, named as the source names it. Its text is
    /// dropped until the next book starts. Front and back matter (a preface,
    /// a glossary) isn't Scripture and isn't reported.
    mutating func skipBook(_ identifier: String, reported: Bool = true) {
        finishVerse()
        bookNumber = nil
        chapterNumber = nil
        resetBookState()
        if reported, !report.skippedBooks.contains(identifier) {
            report.skippedBooks.append(identifier)
        }
    }

    mutating func startChapter(_ number: Int) {
        finishVerse()
        guard bookNumber != nil else { return }
        chapterNumber = number
    }

    /// `last` is the end of a bridge such as 16–17; Lamp keeps the bridge's
    /// text under its first verse. The next part of a verse given in parts
    /// (1a, 1b) is `continuing` it.
    mutating func startVerse(_ number: Int, through last: Int? = nil, continuing: Bool = false) {
        guard bookNumber != nil, chapterNumber != nil else {
            finishVerse()
            return
        }
        if continuing, verse?.number == number {
            verse?.text.appendSpace()
            return
        }
        finishVerse()
        if let last, last > number {
            report.verseBridges.append(reference(number))
        }
        verse = OpenVerse(
            number: number,
            isDuplicate: currentChapter?.verses[number] != nil,
            paragraph: pendingParagraph,
            poetryIndent: pendingPoetryIndent,
            // A break marked at the end of the last chapter has no stanza to
            // break from here.
            stanzaBreak: pendingStanzaBreak && currentChapter?.verses.isEmpty == false
        )
        for index in spans.indices {
            spans[index].start = 0
        }
        // A verse 0 is a psalm's title, as verse text or a heading entry;
        // what comes before it belongs to verse 1.
        guard number != 0 else { return }
        for heading in pendingHeadings {
            appendHeading(heading.text, level: heading.level, kind: heading.kind, beforeVerse: number)
        }
        pendingHeadings = []
        pendingParagraph = false
        pendingPoetryIndent = 0
        pendingStanzaBreak = false
    }

    mutating func finishVerse() {
        guard var finished = verse else { return }
        verse = nil
        for span in spans {
            Self.annotate(&finished, with: span)
        }
        guard let chapterNumber, let bookNumber else { return }
        let text = finished.text.text
        guard !text.isEmpty else {
            // A verse a translation leaves out (it may be only a footnote)
            // passes its paragraph and line to the verse that takes its place.
            pendingParagraph = pendingParagraph || finished.paragraph
            pendingPoetryIndent = pendingPoetryIndent == 0 ? finished.poetryIndent : pendingPoetryIndent
            pendingStanzaBreak = pendingStanzaBreak || finished.stanzaBreak
            return
        }
        if finished.isDuplicate {
            report.duplicateVerses.append(reference(finished.number))
            return
        }
        if finished.number == 0, versesZeroAreHeadingSlots {
            // A SWORD chapter's heading entry, set as a heading over verse 1:
            // in the Psalms, words it holds as text are the psalm's title;
            // elsewhere `appendHeading` makes it a section. A verse a source
            // numbers 0 is verse text, and is kept as verse 0 below.
            pendingHeadings.append((level: 2, text: text, kind: .superscription, midVerse: false))
            return
        }
        if let titleEnd = finished.titleEnd, let split = Self.splittingTitle(off: finished, at: titleEnd) {
            // The title is a heading; the verse is what follows it.
            let letter = finished.titleMayBeStanzaLetter && Self.isStanzaLetter(split.title)
            appendHeading(split.title, level: 2, kind: letter ? .acrostic : .superscription, beforeVerse: finished.number)
            finished = split.verse
        }
        let written = finished.text.text
        let counted = Self.countingCodePoints(
            Self.joiningAdjacentSpans(finished.annotations),
            finished.footnotes,
            finished.writtenLines,
            finished.crossReferences,
            of: finished.text.characters,
            written: written
        )
        chapters[bookNumber, default: [:]][chapterNumber, default: Chapter()].verses[finished.number] = ImportedVerse(
            number: finished.number,
            text: written,
            annotations: counted.annotations,
            footnotes: counted.footnotes,
            paragraph: finished.paragraph,
            poetryIndent: finished.poetryIndent,
            stanzaBreak: finished.stanzaBreak,
            lines: counted.lines,
            crossReferences: counted.crossReferences
        )
    }

    mutating func appendText<S: StringProtocol>(_ text: S) {
        guard verse != nil else { return }
        // Text from XMLParser is Foundation's; walking it a Character at a
        // time is several times faster once it is Swift's own.
        var text = String(text)
        text.makeContiguousUTF8()
        // A NUL is never a verse's words, and the database keeps a text
        // only up to one: dropped as it arrives, before any offset counts
        // it or it counts as words, as if the source had not written it.
        if text.utf8.contains(0) {
            text.removeAll { $0 == "\u{0}" }
        }
        if text.contains(where: { !VerseTextBuilder.isSpace($0) }) {
            if verse?.trailingClosed == true {
                verse?.trailingStarts = []
                verse?.trailingClosed = false
            }
        }
        // A `\d` line's words may yet be a heading over the next verse, so
        // they leave what waits for that verse as it is.
        let isVersesOwn = verse?.trailingStarts.isEmpty == true && text.contains(where: { !VerseTextBuilder.isSpace($0) })
        if isVersesOwn {
            // Anything still pending was marked inside this verse.
            pendingParagraph = false
            pendingPoetryIndent = 0
            pendingStanzaBreak = false
            if let last = pendingHeadings.lastIndex(where: \.midVerse) {
                pendingHeadings = pendingHeadings.enumerated()
                    .filter { !$0.element.midVerse || $0.offset == last }
                    .map(\.element)
            }
        }
        let start = verse?.text.length ?? 0
        verse?.text.append(text)
        // The words that clear what was pending for the next verse begin
        // the line it marked in this one.
        if isVersesOwn {
            verse?.landWaitingLine(wordsFrom: start)
        }
    }

    var lastCharacter: Character? { verse?.text.characters.last }

    mutating func breakLine() {
        verse?.text.appendSpace()
    }

    /// Inside a verse with a poetry line, the words after are a line set
    /// flush (`\m` after `\q`); inside one without, they run on, and a
    /// poetry line marked before them is not one.
    mutating func markParagraph() {
        if verse?.isAtStart == true {
            verse?.paragraph = true
        } else {
            breakLine()
            pendingParagraph = true
            if let hasPoetryLine = verse?.hasPoetryLine {
                verse?.waitingIndent = hasPoetryLine ? 0 : nil
            }
        }
    }

    mutating func markPoetryLine(indent: Int) {
        let indent = max(1, indent)
        if verse?.isAtStart == true {
            verse?.poetryIndent = indent
        } else {
            breakLine()
            pendingPoetryIndent = indent
            verse?.waitingIndent = indent
        }
    }

    /// A poetry line a source writes as a container (OSIS `<l>…</l>`) has
    /// closed. A line it marked with no words in it is no line, and the
    /// words after it are not set as one; a stanza waiting stays for the
    /// next line. What waits for the next verse is left as it always was.
    /// Found by Codex.
    mutating func endPoetryLine() {
        verse?.waitingIndent = nil
    }

    /// Ignored before a chapter's first words, where there is no stanza to
    /// break from.
    mutating func markStanzaBreak() {
        let chapterHasText = currentChapter?.verses.isEmpty == false || verse?.text.isEmpty == false
        guard chapterHasText else { return }
        if verse?.text.isEmpty == true {
            verse?.stanzaBreak = true
        } else {
            breakLine()
            pendingStanzaBreak = true
            // Inside a verse, the stanza starts with the next line.
            verse?.waitingStanzaBreak = true
        }
    }

    /// A `\d` begins after the open verse's words, on a line of its own.
    mutating func beginTrailingLine() {
        guard var open = verse else { return }
        open.trailingStarts.append((open.text.length, pendingHeadings.count, open.footnotes.count, open.crossReferences.count))
        open.trailingClosed = false
        verse = open
        breakLine()
    }

    mutating func closeTrailingLine() {
        if verse?.trailingStarts.isEmpty == false { verse?.trailingClosed = true }
    }

    /// The open verse's `\d` lines, cut off and set as headings before the
    /// verse `number` about to start, with the open verse's tags and notes
    /// kept to what is left. Not for another part (`1b`) or copy of the open
    /// verse's own number, which continues it: the lines stay its own.
    mutating func takeTrailingLinesAsHeadings(level: Int, kind: LampHeadingKind, before number: Int) {
        guard var open = verse, let first = open.trailingStarts.first else { return }
        let start = first.offset
        guard number != open.number else {
            closeTrailingLine()
            return
        }
        let starts = open.trailingStarts
        open.trailingStarts = []
        open.trailingClosed = false
        let characters = open.text.characters
        guard start < characters.count else {
            verse = open
            return
        }
        let ends = starts.dropFirst().map(\.offset) + [characters.count]
        let lines = zip(starts, ends).compactMap { start, to -> (text: String, at: Int)? in
            guard start.offset < to, to <= characters.count else { return nil }
            let line = Self.collapsingWhitespace(String(characters[start.offset..<to]))
            return line.isEmpty ? nil : (line, start.headingsBefore)
        }
        var kept = VerseTextBuilder()
        kept.append(String(characters[..<start]))
        open.text = kept
        open.annotations = open.annotations.compactMap { annotation in
            guard annotation.start < start else { return nil }
            return ImportedAnnotation(
                kind: annotation.kind, start: annotation.start, end: min(annotation.end, start),
                strongs: annotation.strongs, morphology: annotation.morphology, lemma: annotation.lemma
            )
        }
        // A note written in the lines goes with them: a heading has no place
        // for one, and the verse before never had it. Those written before
        // the lines began are the verse's, and end at or before the cut.
        // Found by Codex: clamped to the cut, they were moved to the end of
        // the verse before.
        open.footnotes = Array(open.footnotes.prefix(first.footnotesBefore))
        open.crossReferences = Array(open.crossReferences.prefix(first.crossReferencesBefore))
        // No line lands among a `\d` line's words, which leave a line marked
        // before them waiting; the cut is the text's own.
        open.lines = open.lines.filter { $0.offset < start }
        verse = open
        // The last first, so each lands where it came among the headings
        // already waiting, before any that came after it.
        for line in lines.reversed() {
            pendingHeadings.insert(
                (level: level, text: line.text, kind: kind, midVerse: true),
                at: min(line.at, pendingHeadings.count)
            )
        }
    }

    /// The open verse starts with a psalm's title, read as its text until
    /// `endTitle`. In the acrostic psalm what opens a verse so may be a
    /// stanza's letter: `inAcrosticPsalm` lets one word with no small
    /// letter be split off as one (`isStanzaLetter`). A verse the source
    /// numbers 0 is verse text whole, so no title is split off it.
    mutating func beginTitle(inAcrosticPsalm: Bool = false) {
        guard let number = verse?.number, number != 0 else { return }
        verse?.titleIsOpen = true
        verse?.titleMayBeStanzaLetter = inAcrosticPsalm
    }

    /// One word with no small letter, as `ALEPH` or `א`: a stanza's letter,
    /// where a title such as "Alleluia." has small letters.
    static func isStanzaLetter(_ text: String) -> Bool {
        !text.contains(where: VerseTextBuilder.isSpace) && text.contains(where: \.isLetter)
            && !text.contains(where: \.isLowercase)
    }

    mutating func endTitle() {
        guard var open = verse, open.titleIsOpen else { return }
        open.titleIsOpen = false
        open.titleEnd = open.text.length
        verse = open
    }

    /// A heading goes before `beforeVerse` when the source says which verse;
    /// otherwise before the verse being read if none of its words have come
    /// yet, or else the next verse.
    mutating func addHeading(_ text: String, level: Int, kind: LampHeadingKind = .section, beforeVerse: Int? = nil) {
        let text = Self.collapsingWhitespace(text)
        guard !text.isEmpty else { return }
        if let beforeVerse {
            appendHeading(text, level: level, kind: kind, beforeVerse: beforeVerse)
        } else if let verse, verse.text.isEmpty, verse.number != 0, !verse.isDuplicate {
            appendHeading(text, level: level, kind: kind, beforeVerse: verse.number)
        } else {
            pendingHeadings.append((level: level, text: text, kind: kind, midVerse: verse?.text.isEmpty == false))
        }
    }

    /// Spans stay open across verses until closed — words of Christ often run
    /// on for several — and each verse gets its own annotation for its part.
    mutating func openSpan(_ style: SpanStyle) -> Int {
        nextSpanID += 1
        spans.append(ActiveSpan(id: nextSpanID, style: style, start: verse?.text.nextOffset ?? 0))
        return nextSpanID
    }

    /// `style` replaces the span's style, for formats that give a word's
    /// Strong's number after the word.
    mutating func closeSpan(_ id: Int, style: SpanStyle? = nil) {
        guard let index = spans.firstIndex(where: { $0.id == id }) else { return }
        var span = spans.remove(at: index)
        if let style {
            span.style = style
        }
        if verse != nil {
            Self.annotate(&verse!, with: span)
        }
    }

    mutating func addFootnote(_ content: String, kind: String = "translation") {
        var note = ImportedNoteBuilder()
        note.append(content)
        addFootnote(note, kind: kind)
    }

    /// A footnote whose words a reader gathered with the styles and
    /// passages in them. Its words are folded as every note's always were
    /// (`collapsingWhitespace`), and its spans moved onto them
    /// (`ImportedNoteBuilder.content`).
    mutating func addFootnote(_ note: ImportedNoteBuilder, kind: String = "translation") {
        let content = note.content
        guard let offset = verse?.text.anchorNote(), !content.text.isEmpty else { return }
        footnoteCount += 1
        verse?.footnotes.append(ImportedFootnote(
            id: String(footnoteCount),
            kind: kind,
            content: content,
            offset: offset
        ))
    }

    /// A cross-reference's marker goes after the last character written,
    /// where a footnote's would, but it leaves the text as it would be
    /// without the note: a footnote's marker decides the spacing of the
    /// words around it (`VerseTextBuilder.anchorNote`), and cross-references,
    /// which were dropped before, must not move a verse's words. One with
    /// neither passages nor text, nor a USFM `\xt` still to read, is none.
    mutating func addCrossReference(
        label: String?, refs: [ImportedPassage], text: String, targets: [ImportedCrossReference.Target] = []
    ) {
        let text = Self.collapsingWhitespace(text)
        guard let offset = verse?.text.length, !(refs.isEmpty && text.isEmpty && targets.isEmpty) else { return }
        let label = label.map(Self.collapsingWhitespace).flatMap { $0.isEmpty ? nil : $0 }
        verse?.crossReferences.append(ImportedCrossReference(
            label: label, offset: offset, refs: refs, text: text, targets: targets
        ))
    }

    /// Reads the passages of every cross-reference whose `\xt`s waited for
    /// the whole source (`ImportedCrossReference.targets`), by `read`, once
    /// the last verse is finished. `read` answers none for targets that do
    /// not all read. One left with neither passages nor text is dropped.
    mutating func readCrossReferences(_ read: ([ImportedCrossReference.Target]) -> [ImportedPassage]) {
        finishVerse()
        for (book, bookChapters) in chapters {
            for (number, chapter) in bookChapters {
                for (verseNumber, verse) in chapter.verses where verse.crossReferences.contains(where: { !$0.targets.isEmpty }) {
                    var verse = verse
                    verse.crossReferences = verse.crossReferences.compactMap { entry in
                        guard !entry.targets.isEmpty else { return entry }
                        var entry = entry
                        entry.refs += read(entry.targets)
                        entry.targets = []
                        return entry.refs.isEmpty && entry.text.isEmpty ? nil : entry
                    }
                    chapters[book]?[number]?.verses[verseNumber] = verse
                }
            }
        }
    }

    /// Reads the passage of every USFM `\ref` in a footnote, once the last
    /// verse is finished and every name the source gives a book is known,
    /// by `read`, which answers nil for one that does not read as exactly
    /// one passage. A `\ref` that does not read is no span, and its words
    /// stay plain.
    mutating func readNoteReferences(_ read: (ImportedCrossReference.Target) -> ImportedPassage?) {
        finishVerse()
        for (book, bookChapters) in chapters {
            for (number, chapter) in bookChapters {
                for (verseNumber, verse) in chapter.verses
                where verse.footnotes.contains(where: { $0.content.annotations.contains { $0.reference != nil } }) {
                    var verse = verse
                    verse.footnotes = verse.footnotes.map { note in
                        var note = note
                        var unread = 0
                        note.content.annotations = note.content.annotations.compactMap { annotation in
                            guard let reference = annotation.reference else { return annotation }
                            guard let passage = read(reference) else {
                                unread += 1
                                return nil
                            }
                            var annotation = annotation
                            annotation.passage = passage
                            annotation.reference = nil
                            return annotation
                        }
                        note.content.unreadReferences += unread
                        return note
                    }
                    chapters[book]?[number]?.verses[verseNumber] = verse
                }
            }
        }
    }

    mutating func annotatePrecedingWord(with style: SpanStyle) {
        guard let range = verse?.text.precedingWordRange,
              style.kind != "strongs" || style.strongs != nil else { return }
        verse?.annotations.append(ImportedAnnotation(
            kind: style.kind, start: range.lowerBound, end: range.upperBound,
            strongs: style.strongs, morphology: style.morphology, lemma: style.lemma
        ))
    }

    /// Clears what has been written of the verse being read, for a reader
    /// that found its markup broken and will write it again plainly.
    mutating func discardVerseText() {
        verse?.text = VerseTextBuilder()
        verse?.annotations = []
        verse?.footnotes = []
        verse?.crossReferences = []
        verse?.lines = []
        verse?.waitingIndent = nil
        verse?.waitingStanzaBreak = false
        for index in spans.indices {
            spans[index].start = 0
        }
    }

    /// Books a source holds that the reader didn't open, such as a SWORD
    /// module's Apocrypha.
    mutating func noteSkippedBook(_ identifier: String) {
        if !report.skippedBooks.contains(identifier) {
            report.skippedBooks.append(identifier)
        }
    }

    mutating func noteUnrecognized(_ markup: String) {
        report.unrecognizedMarkup[markup, default: 0] += 1
    }

    mutating func finish() -> [ImportedBook] {
        finishVerse()
        let books = chapters.keys.sorted().compactMap { bookNumber -> ImportedBook? in
            let bookChapters = chapters[bookNumber, default: [:]]
                .sorted { $0.key < $1.key }
                .compactMap { number, chapter -> ImportedChapter? in
                    guard !chapter.verses.isEmpty else { return nil }
                    return ImportedChapter(
                        number: number,
                        headings: chapter.headings,
                        verses: chapter.verses.values.sorted { $0.number < $1.number }
                    )
                }
            return bookChapters.isEmpty ? nil : ImportedBook(number: bookNumber, chapters: bookChapters)
        }
        report.bookCount = books.count
        report.chapterCount = books.reduce(0) { $0 + $1.chapters.count }
        report.verseCount = books.reduce(0) { total, book in
            book.chapters.reduce(total) { $0 + $1.verses.count }
        }
        return books
    }

    /// Sources often close and reopen a span around a footnote or at a
    /// poetry line (`\wj only born\wj*\f…\f* \wj Son…`). Runs of the same
    /// kind with only a space between are one run to a reader.
    static func joiningAdjacentSpans(_ annotations: [ImportedAnnotation]) -> [ImportedAnnotation] {
        var joined: [ImportedAnnotation] = []
        for annotation in annotations.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if annotation.kind != "strongs",
               let index = joined.lastIndex(where: { $0.kind == annotation.kind }),
               joined[index].end <= annotation.start, annotation.start <= joined[index].end + 1 {
                let previous = joined[index]
                joined[index] = ImportedAnnotation(
                    kind: previous.kind, start: previous.start, end: annotation.end,
                    strongs: nil, morphology: nil, lemma: nil
                )
            } else {
                joined.append(annotation)
            }
        }
        return joined
    }

    /// A finished verse's tags, notes, lines and cross-references, counted
    /// in code points.
    ///
    /// Characters inside the collector, code points out: the text builder,
    /// the spans, the notes' anchors, the lines and every cut made to an
    /// open verse (`splittingTitle`, `takeTrailingLinesAsHeadings`) count
    /// Characters, and
    /// this is the one conversion, made last, where a verse leaves. A module
    /// and every reader of one count code points, so nothing after it may
    /// count Characters. The builder's own Characters are what its offsets
    /// count, so it is they that are converted, not the finished string
    /// segmented again.
    static func countingCodePoints(
        _ annotations: [ImportedAnnotation],
        _ footnotes: [ImportedFootnote],
        _ lines: [LampVerseLine],
        _ crossReferences: [ImportedCrossReference] = [],
        of characters: [Character],
        written text: String
    ) -> (
        annotations: [ImportedAnnotation], footnotes: [ImportedFootnote], lines: [LampVerseLine],
        crossReferences: [ImportedCrossReference]
    ) {
        // Every Character one code point, as in nearly every verse of an
        // English Bible: the offsets are the same in both.
        guard !(annotations.isEmpty && footnotes.isEmpty && lines.isEmpty && crossReferences.isEmpty),
              text.unicodeScalars.count != characters.count else {
            return (annotations, footnotes, lines, crossReferences)
        }
        let offsets = LampVerseOffsets(characters: characters)
        func codePoints(_ characters: Int) -> Int {
            offsets.scalarOffset(ofCharacter: characters) ?? offsets.scalarCount
        }
        return (
            annotations.map { annotation in
                ImportedAnnotation(
                    kind: annotation.kind, start: codePoints(annotation.start), end: codePoints(annotation.end),
                    strongs: annotation.strongs, morphology: annotation.morphology, lemma: annotation.lemma
                )
            },
            footnotes.map { note in
                ImportedFootnote(id: note.id, kind: note.kind, content: note.content, offset: codePoints(note.offset))
            },
            lines.map { line in
                LampVerseLine(offset: codePoints(line.offset), indent: line.indent, stanzaBreak: line.stanzaBreak)
            },
            crossReferences.map { $0.moved(to: codePoints($0.offset)) }
        )
    }

    /// A heading's or a note's text, its whitespace folded and any NUL
    /// dropped, as a verse's text is (`appendText`).
    static func collapsingWhitespace(_ text: String) -> String {
        let text = text.utf8.contains(0) ? text.filter { $0 != "\u{0}" } : text
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private var currentChapter: Chapter? {
        guard let bookNumber, let chapterNumber else { return nil }
        return chapters[bookNumber]?[chapterNumber]
    }

    private func reference(_ verse: Int) -> Int {
        (bookNumber ?? 0) * 1_000_000 + (chapterNumber ?? 0) * 1_000 + verse
    }

    /// A verse's title and the verse without it, where words follow the
    /// title; nil where the title is all there is, as where a source numbers
    /// the title as the verse.
    private static func splittingTitle(off verse: OpenVerse, at end: Int) -> (title: String, verse: OpenVerse)? {
        let characters = verse.text.characters
        guard end > 0, end <= characters.count else { return nil }
        var cut = end
        while cut < characters.count, characters[cut] == " " { cut += 1 }
        guard cut < characters.count else { return nil }
        let title = collapsingWhitespace(String(characters[..<end]))
        guard !title.isEmpty else { return nil }
        var rest = VerseTextBuilder()
        rest.append(String(characters[cut...]))
        var split = verse
        split.text = rest
        split.titleEnd = nil
        split.annotations = verse.annotations.compactMap { annotation in
            guard annotation.end > cut else { return nil }
            return ImportedAnnotation(
                kind: annotation.kind, start: max(annotation.start - cut, 0), end: annotation.end - cut,
                strongs: annotation.strongs, morphology: annotation.morphology, lemma: annotation.lemma
            )
        }
        // A note on the title stays with the verse, at its start.
        split.footnotes = verse.footnotes.map { note in
            ImportedFootnote(id: note.id, kind: note.kind, content: note.content, offset: max(note.offset - cut, 0))
        }
        split.crossReferences = verse.crossReferences.map { $0.moved(to: max($0.offset - cut, 0)) }
        // The verse's first line is the one `poetryIndent` sets at its
        // start; none in the title is the verse's.
        split.lines = verse.lines.compactMap { line in
            line.offset > cut
                ? LampVerseLine(offset: line.offset - cut, indent: line.indent, stanzaBreak: line.stanzaBreak) : nil
        }
        return (title, split)
    }

    /// Every heading lands here. A superscription is a psalm's title, so
    /// outside the Psalms one is a section, whatever made it: a verse 0
    /// (a SWORD module's every chapter has one), a `\d`, or a psalm title's
    /// markup on Habakkuk's prayer.
    private mutating func appendHeading(_ text: String, level: Int, kind: LampHeadingKind, beforeVerse: Int) {
        guard let bookNumber, let chapterNumber else { return }
        let kind = kind == .superscription && bookNumber != Self.psalms ? .section : kind
        chapters[bookNumber, default: [:]][chapterNumber, default: Chapter()].headings.append(
            ImportedHeading(beforeVerse: beforeVerse, level: level, text: text, kind: kind)
        )
    }

    private static let psalms = 19

    private static func annotate(_ open: inout OpenVerse, with span: ActiveSpan) {
        guard span.style.kind != "strongs" || span.style.strongs != nil,
              let range = open.text.trimmedRange(from: span.start, to: open.text.length) else { return }
        open.annotations.append(ImportedAnnotation(
            kind: span.style.kind,
            start: range.lowerBound,
            end: range.upperBound,
            strongs: span.style.strongs,
            morphology: span.style.morphology,
            lemma: span.style.lemma
        ))
    }

    private mutating func resetBookState() {
        pendingHeadings = []
        pendingParagraph = false
        pendingPoetryIndent = 0
        pendingStanzaBreak = false
        spans = []
        footnoteCount = 0
    }
}
