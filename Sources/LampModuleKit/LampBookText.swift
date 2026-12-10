import Foundation

/// A passage a book cites: a verse reference (book × 1,000,000 + chapter ×
/// 1,000 + verse), and the verse it runs to, when it runs past that one.
public struct LampBookPassage: Codable, Hashable, Sendable {
    public let start: Int
    public let end: Int?

    public init(start: Int, end: Int? = nil) {
        self.start = start
        self.end = end
    }

    /// The passages an annotation cites: its own range first, then each of its
    /// `refs` not already listed.
    public static func passages(of annotation: LampBookAnnotation) -> [LampBookPassage] {
        guard let data = annotation.data else { return [] }
        var passages: [LampBookPassage] = []
        if let start = data.startReference {
            passages.append(LampBookPassage(start: start, end: data.endReference))
        }
        for range in data.references {
            let passage = LampBookPassage(start: range.startReference, end: range.endReference)
            if !passages.contains(passage) { passages.append(passage) }
        }
        return passages
    }

    /// `lampbible://verse/<start>[/<end>]`, the form `LampApplicationLink`
    /// parses as a verse.
    public var verseURL: URL? {
        URL(string: "lampbible://verse/\(start)" + (end.map { "/\($0)" } ?? ""))
    }
}

/// A footnote as it appears in a book's text: a marker the resolver inserted,
/// or a stretch of the book's own words that the book links to the note.
public struct LampBookFootnoteMark: Codable, Hashable, Sendable {
    public let id: String
    /// Its number in the book, or nil for a note the book doesn't list.
    public let number: Int?
    /// Whether the resolver inserted this text, rather than finding it in the
    /// book.
    public let isMarker: Bool

    public init(id: String, number: Int?, isMarker: Bool) {
        self.id = id
        self.number = number
        self.isMarker = isMarker
    }
}

/// A word in the original language: what kind the book marks it as, and its
/// Strong's key where the converter found one. Many have none, the Greek and
/// Hebrew of a commentary most of all, and are still original-language words.
public struct LampBookOriginalLanguage: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case strongs, greek, hebrew
    }

    public let kind: Kind
    public let strongs: String?

    public init(kind: Kind, strongs: String? = nil) {
        self.kind = kind
        self.strongs = strongs
    }
}

public enum LampBookFootnoteNumbering {
    /// Each footnote's number: its position among the book's footnotes,
    /// counting from 1, the first entry winning for an ID listed twice.
    ///
    /// Not the order a section cites them in. Numbered that way, every
    /// section's first footnote would be 1, and a marker's number would stop
    /// matching the book's.
    public static func numbers(for footnotes: [LampBookFootnote]) -> [String: Int] {
        var numbers: [String: Int] = [:]
        for (index, footnote) in footnotes.enumerated() where numbers[footnote.id] == nil {
            numbers[footnote.id] = index + 1
        }
        return numbers
    }
}

/// What a stretch of a book's text is, beyond what Foundation's attributes can
/// say: Foundation has no underline intent, and no notion of a citation.
public enum LampBookTextAttributes {
    /// A cited passage: the first the annotation names.
    public enum Scripture: CodableAttributedStringKey {
        public typealias Value = LampBookPassage
        public static let name = "LampBookScripture"
    }

    public enum Footnote: CodableAttributedStringKey {
        public typealias Value = LampBookFootnoteMark
        public static let name = "LampBookFootnote"
    }

    public enum OriginalLanguage: CodableAttributedStringKey {
        public typealias Value = LampBookOriginalLanguage
        public static let name = "LampBookOriginalLanguage"
    }

    /// Emphasis the book sets as underlining.
    public enum Underline: CodableAttributedStringKey {
        public typealias Value = Bool
        public static let name = "LampBookUnderline"
    }

    /// A page marker the resolver inserted, with the spaces it put either
    /// side, by the printed page that starts there: everything the resolver
    /// inserts can be told from the book's own text.
    public enum Page: CodableAttributedStringKey {
        public typealias Value = String
        public static let name = "LampBookPage"
    }

    /// Small capitals over the letters as written, "ORD" in "LORD": a type of
    /// its own, since both older readers drew an `emphasis` of a style they
    /// did not know as italic.
    public enum SmallCaps: CodableAttributedStringKey {
        public typealias Value = Bool
        public static let name = "LampBookSmallCaps"
    }

    /// Characters the source prints raised, as its `sup`: a type of its own,
    /// as small capitals are, so a reader that does not know it draws the
    /// words plainly rather than in some other style.
    public enum Superscript: CodableAttributedStringKey {
        public typealias Value = Bool
        public static let name = "LampBookSuperscript"
    }

    /// A place in an installed module a `link` goes to. Set and cleared with
    /// the link's address (`link`), as one: the words' link is the pair.
    public enum LinkTarget: CodableAttributedStringKey {
        public typealias Value = LampLinkTarget
        public static let name = "LampBookLinkTarget"
    }

    /// The note a `scripture` annotation opens, for a reader that knows
    /// targets. Set and cleared with its passage (`bookScripture`), as one.
    ///
    /// Apart from a link's target, so that neither pair can be split by an
    /// overlap: one attribute serving both, an overlapping link or scripture
    /// annotation left one's target beside the other's passage or address.
    /// Which pair a reader follows where both lie is the reader's choice.
    /// Found by Codex, over three reviews.
    public enum ScriptureTarget: CodableAttributedStringKey {
        public typealias Value = LampLinkTarget
        public static let name = "LampBookScriptureTarget"
    }
}

extension AttributeScopes {
    public struct LampBookAttributes: AttributeScope {
        public let bookScripture: LampBookTextAttributes.Scripture
        public let bookFootnote: LampBookTextAttributes.Footnote
        public let bookOriginalLanguage: LampBookTextAttributes.OriginalLanguage
        public let bookUnderline: LampBookTextAttributes.Underline
        public let bookPage: LampBookTextAttributes.Page
        public let bookSmallCaps: LampBookTextAttributes.SmallCaps
        public let bookSuperscript: LampBookTextAttributes.Superscript
        public let bookLinkTarget: LampBookTextAttributes.LinkTarget
        public let bookScriptureTarget: LampBookTextAttributes.ScriptureTarget
        public let foundation: AttributeScopes.FoundationAttributes
        #if !canImport(Darwin)
        /// Emphasis, which off Apple is core's (`LampInlineIntent`), not
        /// Foundation's: so the scope names every attribute a book's text
        /// carries there too.
        public let inline: AttributeScopes.LampInlineAttributes
        #endif
    }

    /// For converting to and from `NSAttributedString`, which drops these
    /// attributes unless it is given the scope.
    public var lampBook: LampBookAttributes.Type { LampBookAttributes.self }
}

extension AttributeDynamicLookup {
    public subscript<T: AttributedStringKey>(
        dynamicMember keyPath: KeyPath<AttributeScopes.LampBookAttributes, T>
    ) -> T {
        self[T.self]
    }
}

/// Resolves a book's annotated text into an attributed string that says what
/// each stretch of it is, and leaves how it looks, and what tapping it does,
/// to each app. Emphasis is `inlinePresentationIntent`, a link to the web is
/// `link`, and citations, footnotes, original-language words, underlining and
/// page markers are in `LampBookAttributes`.
///
/// Offsets are Unicode scalar offsets into `text`, which is how the book
/// converters count them. Devotional content counts Characters instead
/// (`LampPortableDevotionalContent`). The two agree until a character made of
/// several scalars, a pointed Hebrew letter or a decomposed accent, comes
/// before the offset.
///
/// A span that starts before the text or past its end, or ends before it
/// starts, is left out, since styling from a bad offset to the end of a
/// paragraph is worse than not styling it; one that only ends past the text is
/// cut at its end. A footnote marker past the end goes at the end, where a
/// trailing note belongs anyway.
///
/// No offset splits a Character (record 0090's grapheme rule): a span's start
/// inside one moves back to its start and its end forward to its end, so the
/// span styles every Character it touches, and a footnote or page marker
/// inside one is drawn at its end. Drawn as given, a span ending between an
/// e and its acute styled half a letter, and a marker there parted the two.
///
/// A page annotation becomes a marker, "[p. 12]", where the page starts,
/// spaced from the words on either side, after any footnote markers at the
/// same place: those belong to the word the last page ended on. Its number is
/// the printed page; a page printed without one carries no annotation.
public enum LampBookTextResolver {
    /// The annotation types read as a passage: `scripture`, and a
    /// commentary's `crossref` and `cross-reference`, read exactly as it is
    /// (its data, its passages, `bookScripture`, its target), as core's
    /// commentary reader already reads them (`annotatedScriptureLinks`).
    /// Read as scripture alone, a 2.3 note's cross-reference drew as plain
    /// words, and each app mapped it itself.
    public static let scriptureTypes: Set<String> = ["scripture", "crossref", "cross-reference"]

    /// The target an annotation is followed to, in a module of
    /// `containingKind`, or nil: the one rule `resolve` and the inspector
    /// share. A link's target must name a place there; a scripture
    /// annotation's must name a commentary passage — its note — and the
    /// annotation must keep a passage of its own for a reader that knows no
    /// targets. On any other type, a target is not followed.
    public static func usableTarget(
        for annotation: LampBookAnnotation, containingKind: String
    ) -> LampLinkTarget? {
        guard let target = annotation.data?.target,
              let destination = target.destination(in: containingKind)
        else { return nil }
        switch annotation.type {
        case "link":
            return target
        case let type where scriptureTypes.contains(type):
            // The passage a reader that knows no targets opens must be one:
            // a verse in a Bible book's chapter. Found by Codex.
            guard let passage = LampBookPassage.passages(of: annotation).first,
                  (1...66).contains(passage.start / 1_000_000), passage.start / 1_000 % 1_000 > 0,
                  case .commentaryPassage = destination
            else { return nil }
            return target
        default:
            return nil
        }
    }

    /// The text with its annotations as attributes. `containingKind` is the
    /// kind of module the text is in, what a target that names no module
    /// means: a target that names no place there is no target, and replaces
    /// nothing. Found by Codex.
    public static func resolve(
        _ content: LampBookAnnotatedText,
        footnoteNumbers: [String: Int],
        containingKind: String = "book"
    ) -> AttributedString {
        var value = AttributedString(content.text)
        let offsets = LampVerseOffsets(content.text)
        let length = offsets.scalarCount

        for annotation in content.annotations {
            guard let range = span(annotation.start, annotation.end, in: value, offsets: offsets) else {
                continue
            }
            // A target is followed on a link's words or a scripture
            // annotation's, each in its own attribute; on no other type.
            switch annotation.type {
            case let type where scriptureTypes.contains(type):
                // The passage and its note as one, the note cleared where
                // this annotation has none.
                // Its note is a commentary's, on a passage: any other place
                // would open somewhere the verses do not. Found by Codex.
                if let passage = LampBookPassage.passages(of: annotation).first {
                    value[range].bookScripture = passage
                    value[range].bookScriptureTarget = usableTarget(for: annotation, containingKind: containingKind)
                }
            case "strongs", "greek", "hebrew":
                if let kind = LampBookOriginalLanguage.Kind(rawValue: annotation.type) {
                    let key = annotation.data?.strongs.flatMap { $0.isEmpty ? nil : $0 }
                    value[range].bookOriginalLanguage = LampBookOriginalLanguage(kind: kind, strongs: key)
                }
            case "link":
                // A link's address and its target together, each cleared if it
                // has none: overlapping another link, it kept the other's
                // target beside its own address. Found by Codex.
                let url = annotation.data?.url.flatMap(URL.init(string:))
                let target = usableTarget(for: annotation, containingKind: containingKind)
                if url != nil || target != nil {
                    value[range].link = url
                    value[range].bookLinkTarget = target
                }
            case "footnote":
                if let id = annotation.data?.footnoteID {
                    value[range].bookFootnote = LampBookFootnoteMark(
                        id: id, number: footnoteNumbers[id], isMarker: false
                    )
                }
            case "emphasis":
                switch annotation.data?.style {
                case "bold": addIntent(.stronglyEmphasized, to: range, in: &value)
                case "underline": value[range].bookUnderline = true
                default: addIntent(.emphasized, to: range, in: &value)
                }
            case "quote":
                addIntent(.emphasized, to: range, in: &value)
            // A commentary's spellings, its styles as types of their own.
            case "bold":
                addIntent(.stronglyEmphasized, to: range, in: &value)
            case "italic":
                addIntent(.emphasized, to: range, in: &value)
            case "smallcaps":
                value[range].bookSmallCaps = true
            case "superscript":
                value[range].bookSuperscript = true
            default:
                break
            }
        }

        var markers: [(offset: Int, order: Int, text: AttributedString)] = []
        for (order, reference) in content.footnoteReferences.enumerated() {
            let number = footnoteNumbers[reference.id]
            var marker = AttributedString("[\(number.map(String.init) ?? "•")]")
            marker.bookFootnote = LampBookFootnoteMark(id: reference.id, number: number, isMarker: true)
            markers.append((markerOffset(reference.offset, in: offsets), order, marker))
        }
        let scalars = Array(content.text.unicodeScalars)
        for (order, annotation) in content.annotations.enumerated() {
            guard let (offset, page) = pageMarker(annotation, in: offsets) else { continue }
            let before = offset > 0 && !scalars[offset - 1].properties.isWhitespace ? " " : ""
            let after = offset < length && !scalars[offset].properties.isWhitespace ? " " : ""
            var marker = AttributedString("\(before)[p. \(page)]\(after)")
            marker.bookPage = page
            markers.append((offset, content.footnoteReferences.count + order, marker))
        }
        // From the end, so each offset still counts the book's own text; markers
        // at one offset keep the order the book lists them in.
        for marker in markers.sorted(by: { ($0.offset, $0.order) > ($1.offset, $1.order) }) {
            let scalars = value.unicodeScalars
            value.insert(marker.text, at: scalars.index(scalars.startIndex, offsetBy: marker.offset))
        }
        return value
    }

    /// A citation `resolve` draws: a footnote, by a marker or on words, or
    /// the passages of a scripture annotation, every one it cites, though
    /// `resolve` links only its first.
    enum DrawnCitation: Hashable, Sendable {
        case footnote(String)
        case passages([LampBookPassage])
    }

    /// The footnotes and passages `resolve` draws in `content`, each once,
    /// in the order first drawn: a span another of its kind covers, a span
    /// past its text, and a marker clamped to an end listed as they are
    /// drawn. Placed again by the section index, citations were listed
    /// that no one could open, and out of order, twice. Found by Codex.
    ///
    /// Read from what `resolve` draws (`resolvedCitations`) only where that
    /// can differ from placing each citation by the resolver's own bounds
    /// (`placedCitations`): where two spans of one kind overlap, and the
    /// later is drawn over the earlier. Resolved for every text that cited
    /// anything, a chapter thick with passages took about 70 ms to index
    /// rather than 1, and the reader resolved it again to draw. A
    /// differential test holds the two to each other. Found by Codex.
    ///
    /// A text with no footnote or scripture to draw is not read at all: a
    /// references section that cites nothing took 52 ms to index rather
    /// than 3. Found by Codex. `resolving` is `resolve`, given to count calls.
    static func drawnCitations(
        in content: LampBookAnnotatedText,
        resolving: (LampBookAnnotatedText) -> AttributedString = { LampBookTextResolver.resolve($0, footnoteNumbers: [:]) }
    ) -> [DrawnCitation] {
        guard !content.footnoteReferences.isEmpty
                || content.annotations.contains(where: { $0.type == "footnote" || scriptureTypes.contains($0.type) })
        else { return [] }
        return placedCitations(in: content) ?? resolvedCitations(in: content, resolving: resolving)
    }

    /// The citations `resolve` draws, placed by its own bounds: a span where
    /// `coveredScalars` puts it, a marker at `markerOffset`; ordered by that
    /// offset, then a marker before a footnote span before a passage at one
    /// offset (a marker is inserted before the words there, and a run gives
    /// its footnote first), then as listed; each once. Nil where two footnote
    /// spans, or two scripture spans, that `resolve` draws overlap: it draws
    /// the later over the earlier, so only its output says what is where.
    static func placedCitations(in content: LampBookAnnotatedText) -> [DrawnCitation]? {
        let offsets = LampVerseOffsets(content.text)
        var placed: [(offset: Int, rank: Int, order: Int, citation: DrawnCitation)] = []
        var footnoteSpans: [Range<Int>] = []
        var scriptureSpans: [Range<Int>] = []
        for (order, annotation) in content.annotations.enumerated() {
            guard annotation.type == "footnote" || scriptureTypes.contains(annotation.type),
                  let covered = coveredScalars(annotation.start, annotation.end, in: offsets)
            else { continue }
            // Only a span `resolve` gives its attribute: a note named, a
            // passage cited.
            if annotation.type == "footnote" {
                guard let id = annotation.data?.footnoteID else { continue }
                footnoteSpans.append(covered)
                placed.append((covered.lowerBound, 1, order, .footnote(id)))
            } else {
                let passages = LampBookPassage.passages(of: annotation)
                guard !passages.isEmpty else { continue }
                scriptureSpans.append(covered)
                placed.append((covered.lowerBound, 2, order, .passages(passages)))
            }
        }
        func overlap(_ spans: [Range<Int>]) -> Bool {
            let sorted = spans.sorted { $0.lowerBound < $1.lowerBound }
            return zip(sorted, sorted.dropFirst()).contains { $1.lowerBound < $0.upperBound }
        }
        guard !overlap(footnoteSpans), !overlap(scriptureSpans) else { return nil }
        for (order, reference) in content.footnoteReferences.enumerated() {
            placed.append((markerOffset(reference.offset, in: offsets), 0, order, .footnote(reference.id)))
        }
        placed.sort { ($0.offset, $0.rank, $0.order) < ($1.offset, $1.rank, $1.order) }
        return once(placed.map(\.citation))
    }

    /// The citations `resolve` draws, read from its runs. Each scripture
    /// annotation that draws a passage is resolved with its place among
    /// them as its passage, so a run names the annotation it is drawn from,
    /// and with it every passage that one cites. A run's footnote is listed
    /// before its passage. Only those two kinds are resolved: each sets its
    /// own attributes, so the others change nothing read here.
    static func resolvedCitations(
        in content: LampBookAnnotatedText,
        resolving: (LampBookAnnotatedText) -> AttributedString = { LampBookTextResolver.resolve($0, footnoteNumbers: [:]) }
    ) -> [DrawnCitation] {
        let citing = content.annotations.filter { $0.type == "footnote" || scriptureTypes.contains($0.type) }
        var cited: [[LampBookPassage]] = []
        let tagged = citing.map { annotation -> LampBookAnnotation in
            guard scriptureTypes.contains(annotation.type) else { return annotation }
            let passages = LampBookPassage.passages(of: annotation)
            let data = passages.isEmpty ? nil : LampBookAnnotationData(startReference: cited.count)
            if !passages.isEmpty { cited.append(passages) }
            return LampBookAnnotation(
                type: annotation.type, start: annotation.start, end: annotation.end,
                text: annotation.text, data: data
            )
        }
        let resolved = resolving(
            LampBookAnnotatedText(text: content.text, annotations: tagged, footnoteReferences: content.footnoteReferences)
        )
        var citations: [DrawnCitation] = []
        for run in resolved.runs {
            if let mark = run.bookFootnote { citations.append(.footnote(mark.id)) }
            if let passage = run.bookScripture, cited.indices.contains(passage.start) {
                citations.append(.passages(cited[passage.start]))
            }
        }
        return once(citations)
    }

    private static func once(_ citations: [DrawnCitation]) -> [DrawnCitation] {
        var seen: Set<DrawnCitation> = []
        return citations.filter { seen.insert($0).inserted }
    }

    /// Whether an annotation covers any of its text, as `resolve` reads it:
    /// one that covers none is applied to nothing, and a link on it is never
    /// tappable.
    public static func coversText(_ annotation: LampBookAnnotation, in content: LampBookAnnotatedText) -> Bool {
        covers(annotation.start, annotation.end, length: content.text.unicodeScalars.count)
    }

    /// Whether `resolve` styles any of a text `length` scalars long with a
    /// span from `start` to `end`: whether `coveredScalars` gives one, which
    /// widening never changes, so it is told without reading Characters.
    static func covers(_ start: Int, _ end: Int, length: Int) -> Bool {
        start >= 0 && start < length && end > start
    }

    /// The scalars a span from `start` to `end` styles in the text `offsets`
    /// reads, or nil for one it leaves out: the bounds `resolve` applies,
    /// and the one copy of them, so a projection that moves annotations
    /// keeps each where `resolve` would have put it. Cut at the text's end,
    /// then widened to whole Characters: the start back, the end forward.
    /// This, `markerOffset` and `pageMarker` are the resolver's whole
    /// placing, read by `resolve`, `placedCitations` (and so
    /// `drawnCitations`) and the projection alike, so each changes once.
    static func coveredScalars(_ start: Int, _ end: Int, in offsets: LampVerseOffsets) -> Range<Int>? {
        let length = offsets.scalarCount
        guard covers(start, end, length: length) else { return nil }
        return offsets.characterRange(around: start..<min(end, length))
    }

    /// Where a footnote reference's marker goes in the text `offsets` reads:
    /// at its offset, or the nearer end; inside a Character, at its end.
    static func markerOffset(_ offset: Int, in offsets: LampVerseOffsets) -> Int {
        let clamped = min(max(offset, 0), offsets.scalarCount)
        return offsets.characterEnd(atOrAfterScalar: clamped) ?? clamped
    }

    /// Where an annotation's page marker goes in the text `offsets` reads,
    /// and the page it names; nil for one that draws no marker — not a
    /// page, starting before the text, or naming no page. Placed as a
    /// footnote's marker is (`markerOffset`). The whole rule, so a
    /// projection that keeps a marker keeps one `resolve` draws: judged by
    /// its offset alone, a page naming none kept an empty paragraph's place.
    /// Found by Codex.
    static func pageMarker(_ annotation: LampBookAnnotation, in offsets: LampVerseOffsets) -> (offset: Int, page: String)? {
        guard annotation.type == "page", annotation.start >= 0,
              let page = annotation.data?.pageNumber, !page.isEmpty
        else { return nil }
        return (markerOffset(annotation.start, in: offsets), page)
    }

    /// Where a projection keeps a page annotation: as the printed label it
    /// covers, which an older commentary reader styles, from where `resolve`
    /// draws its marker (its start, moved forward out of a Character as
    /// `markerOffset` moves it) to the end of the last Character it touches;
    /// or, covering no words, at the point `pageMarker` draws, if it draws
    /// one. Its start is the marker's place, so resolving the projection
    /// marks the page where resolving the text alone does: widened back,
    /// the label's start put the marker before a letter the text alone put
    /// it after. Found by Codex. A label within one Character's marks is
    /// left a point there.
    static func pageSpan(_ annotation: LampBookAnnotation, in offsets: LampVerseOffsets) -> Range<Int>? {
        let length = offsets.scalarCount
        guard annotation.type == "page" else { return nil }
        guard covers(annotation.start, annotation.end, length: length) else {
            return pageMarker(annotation, in: offsets).map { $0.offset..<$0.offset }
        }
        let start = markerOffset(annotation.start, in: offsets)
        let end = offsets.characterEnd(atOrAfterScalar: min(annotation.end, length)) ?? min(annotation.end, length)
        return start..<max(start, end)
    }

    private static func span(
        _ start: Int,
        _ end: Int,
        in value: AttributedString,
        offsets: LampVerseOffsets
    ) -> Range<AttributedString.Index>? {
        guard let covered = coveredScalars(start, end, in: offsets) else { return nil }
        let scalars = value.unicodeScalars
        let lower = scalars.index(scalars.startIndex, offsetBy: covered.lowerBound)
        let upper = scalars.index(scalars.startIndex, offsetBy: covered.upperBound)
        return lower..<upper
    }

    /// Adds to the emphasis already there, so bold inside italics is both.
    private static func addIntent(
        _ intent: InlinePresentationIntent,
        to range: Range<AttributedString.Index>,
        in value: inout AttributedString
    ) {
        let runs = value[range].runs.map { ($0.range, $0.inlinePresentationIntent ?? []) }
        for (runRange, existing) in runs {
            value[runRange].inlinePresentationIntent = existing.union(intent)
        }
    }
}
