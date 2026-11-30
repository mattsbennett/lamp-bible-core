import Foundation

/// A footnote's content as the import writes it: its words, exactly as a
/// plain note's always were, and the spans of the inline set a note prints
/// (`LampTranslationNoteText`) over them, in code points into the words.
struct ImportedNoteContent: Equatable, Sendable, ExpressibleByStringLiteral {
    let text: String
    var annotations: [ImportedNoteAnnotation]
    /// The USFM `\ref`s in it that read as no passage, and so are no span:
    /// counted for the import's checks, and written nowhere.
    var unreadReferences = 0

    init(text: String, annotations: [ImportedNoteAnnotation] = []) {
        self.text = text
        self.annotations = annotations
    }

    init(stringLiteral value: String) {
        self.init(text: value)
    }

    /// The spans a module is given: a passage only where it was read.
    var drawnAnnotations: [ImportedNoteAnnotation] {
        annotations.filter { $0.type != "scripture" || $0.passage != nil }
    }

    /// As a module stores it: a note with no span its words alone, a string
    /// byte for byte as before; any other `{ text, annotations }`.
    var json: Any {
        let drawn = drawnAnnotations
        guard !drawn.isEmpty else { return text }
        return ["text": text, "annotations": drawn.map(\.json)] as [String: Any]
    }
}

/// One span of a note's words: `start` and `end` count code points into
/// the note's own text, the end exclusive, each on a Character boundary.
struct ImportedNoteAnnotation: Equatable, Sendable {
    /// One of `LampTranslationNoteText.types`.
    let type: String
    let start: Int
    let end: Int
    /// A `scripture` span's passage, in the translation's own numbering.
    var passage: ImportedPassage?
    /// A USFM `\ref` still to be read, once every name the source gives a
    /// book is known: its words, and its location where it gives one.
    var reference: ImportedCrossReference.Target?

    var json: [String: Any] {
        var object: [String: Any] = ["type": type, "start": start, "end": end]
        if let passage { object["data"] = passage.json }
        return object
    }
}

/// A footnote's words as a reader gathers them, piece by piece, with the
/// spans it opens and closes over them. Spans count code points into the
/// words as gathered; `content` folds the words' whitespace, as every note's
/// always was (`TranslationCollector.collapsingWhitespace`), and moves each
/// span onto the folded words once, exactly.
struct ImportedNoteBuilder: Sendable {
    struct Span: Sendable {
        let type: String
        let start: Int
        var end: Int?
        var passage: ImportedPassage?
        /// A USFM `\ref`: whether it is one, and its location, the
        /// attribute after its `|`, where it gives one.
        var isReference = false
        var attribute: String?
    }

    private(set) var text = ""
    private var scalarCount = 0
    private(set) var spans: [Span] = []

    mutating func append<S: StringProtocol>(_ words: S) {
        text += words
        scalarCount += words.unicodeScalars.count
    }

    /// A span of `type` starting after the words gathered so far, as an id
    /// to close it by.
    mutating func open(_ type: String, passage: ImportedPassage? = nil, isReference: Bool = false) -> Int {
        spans.append(Span(type: type, start: scalarCount, passage: passage, isReference: isReference))
        return spans.count - 1
    }

    mutating func close(_ id: Int) {
        guard spans.indices.contains(id), spans[id].end == nil else { return }
        spans[id].end = scalarCount
    }

    /// The location a `\ref` gives after its `|`.
    mutating func setAttribute(_ attribute: String, of id: Int) {
        guard spans.indices.contains(id) else { return }
        spans[id].attribute = attribute
    }

    /// The words, folded as a note's always were, and each span with words
    /// in it moved onto them. A span's start moves forward past any space
    /// folded away, and its end back, so a span never begins or ends with a
    /// space; one left empty, or holding only NULs, is none, before any
    /// widening. Inside a Character, a start moves back
    /// to its start and an end on to its end, so a span never splits one
    /// (the translation track's grapheme rule). A span never closed ends
    /// with the note.
    var content: ImportedNoteContent {
        let words = TranslationCollector.collapsingWhitespace(text)
        guard !spans.isEmpty, let folding = Folding(text) else { return ImportedNoteContent(text: words) }
        // Built the same way, the folded words are the words; were they
        // ever not, the note keeps its words and no span.
        guard folding.words.unicodeScalars.elementsEqual(words.unicodeScalars) else {
            return ImportedNoteContent(text: words)
        }
        let offsets = LampVerseOffsets(words)
        var annotations: [ImportedNoteAnnotation] = []
        for span in spans {
            let end = span.end ?? scalarCount
            // Nothing of it left once NULs are taken out: widened to the
            // Character its place falls inside, it would style one the
            // source never did, an e and the acute a NUL kept apart. Found
            // by Codex.
            guard end > span.start, !folding.keepsNothing(from: span.start, to: end) else { continue }
            var start = folding.start(span.start)
            var last = folding.end(end)
            // Nothing left once its whitespace is folded away.
            guard start < last else { continue }
            // Words joined by a space can make one Character of two; held
            // to the folded words' own Characters.
            start = offsets.characterOffset(ofScalar: start).flatMap(offsets.scalarOffset(ofCharacter:)) ?? start
            last = offsets.characterEnd(atOrAfterScalar: last) ?? last
            guard start < last else { continue }
            var reference: ImportedCrossReference.Target?
            if span.isReference {
                // Its words as the note shows them, whitespace folded, so a
                // no-break space or a line break in "1 Corinthians" leaves
                // the name a name. Found by Codex.
                let shown = offsets.substring(fromScalar: start, to: last) ?? ""
                reference = ImportedCrossReference.Target(words: shown, attribute: span.attribute)
            }
            annotations.append(ImportedNoteAnnotation(
                type: span.type, start: start, end: last, passage: span.passage, reference: reference
            ))
        }
        return ImportedNoteContent(text: words, annotations: annotations)
    }

    /// The words as gathered, folded as `collapsingWhitespace` folds them,
    /// and where each code point of the gathered words lands in the folded
    /// ones.
    private struct Folding {
        let words: String
        /// The gathered words without their NULs, by Character, and where
        /// each Character starts in code points.
        private let offsets: LampVerseOffsets
        /// For each Character: where it starts and ends in the folded
        /// words, nil for whitespace, which is folded away.
        private let placed: [Range<Int>?]
        /// For a gathered code point's place, its place once NULs are taken
        /// out; nil where the words hold none.
        private let withoutNul: [Int]?

        init?(_ gathered: String) {
            var withoutNul: [Int]?
            var kept = gathered
            if gathered.utf8.contains(0) {
                var map: [Int] = []
                var count = 0
                for character in gathered {
                    let isNul = character == "\u{0}"
                    for _ in character.unicodeScalars {
                        map.append(count)
                        if !isNul { count += 1 }
                    }
                }
                map.append(count)
                withoutNul = map
                kept = gathered.filter { $0 != "\u{0}" }
            }
            self.withoutNul = withoutNul
            offsets = LampVerseOffsets(kept)
            var words = ""
            var length = 0
            var spacePending = false
            var placed: [Range<Int>?] = []
            placed.reserveCapacity(offsets.characterCount)
            for character in kept {
                if character.isWhitespace {
                    if length > 0 { spacePending = true }
                    placed.append(nil)
                    continue
                }
                if spacePending {
                    words.append(" ")
                    length += 1
                    spacePending = false
                }
                let width = character.unicodeScalars.count
                placed.append(length..<(length + width))
                words.append(character)
                length += width
            }
            guard placed.count == offsets.characterCount else { return nil }
            self.words = words
            self.placed = placed
        }

        private func kept(_ offset: Int) -> Int {
            guard let withoutNul else { return offset }
            return withoutNul[min(max(offset, 0), withoutNul.count - 1)]
        }

        /// Whether the gathered words from `start` to `end` are only NULs,
        /// which the folding takes out.
        func keepsNothing(from start: Int, to end: Int) -> Bool {
            kept(start) >= kept(end)
        }

        /// Where a span starting at `offset` starts: at the first Character
        /// kept from the one holding it on.
        func start(_ offset: Int) -> Int {
            guard let first = offsets.characterOffset(ofScalar: min(kept(offset), offsets.scalarCount)) else { return 0 }
            for index in first..<placed.count {
                if let range = placed[index] { return range.lowerBound }
            }
            return words.unicodeScalars.count
        }

        /// Where a span ending at `offset` ends: after the last Character
        /// kept before it, the one it falls inside among them.
        func end(_ offset: Int) -> Int {
            let offset = min(kept(offset), offsets.scalarCount)
            guard let holding = offsets.characterOffset(ofScalar: offset) else { return 0 }
            let after = offsets.isCharacterBoundary(scalar: offset) ? holding : holding + 1
            var index = min(after, placed.count) - 1
            while index >= 0 {
                if let range = placed[index] { return range.upperBound }
                index -= 1
            }
            return 0
        }
    }
}
