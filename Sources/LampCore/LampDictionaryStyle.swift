import Foundation

/// A stretch of a dictionary sense's text set apart: bold, italic, or a run
/// of Greek or Hebrew.
///
/// Offsets count Unicode scalars in the field's text as `LampDictionarySense`
/// gives it — trimmed, and with a field's paragraphs joined — not in the
/// module's raw text, so an app applies them as they are.
public struct LampDictionaryStyle: Hashable, Sendable {
    public enum Field: String, Hashable, Sendable, CaseIterable {
        case gloss, shortDefinition, definition, derivation, usage
    }

    public enum Kind: String, Hashable, Sendable {
        case bold, italic, greek, hebrew
    }

    public let field: Field
    public let kind: Kind
    public let start: Int
    public let end: Int

    public init(field: Field, kind: Kind, start: Int, end: Int) {
        self.field = field
        self.kind = kind
        self.start = start
        self.end = end
    }
}

enum LampDictionaryStyles {
    /// The field names a sense's JSON may use for each field, in the order
    /// `LampLibrary` reads them, so a style lands on the text that was shown.
    static let fieldKeys: [(LampDictionaryStyle.Field, [String])] = [
        (.gloss, ["gloss"]),
        (.shortDefinition, ["shortDefinition", "short_definition"]),
        (.definition, ["definition", "def"]),
        (.derivation, ["derivation"]),
        (.usage, ["usage"]),
    ]

    /// A sense's field under the first of its spellings it is written with,
    /// a null passing to the next, as the compiler reads a top-level sense:
    /// how both the text and its styles are read, at every depth.
    static func field(_ keys: [String], in sense: [String: Any]) -> Any? {
        keys.lazy.compactMap { sense[$0] }.first { !($0 is NSNull) }
    }

    /// Every style a sense's fields carry, placed on the text the sense shows.
    static func styles(in sense: [String: Any]) -> [LampDictionaryStyle] {
        fieldKeys.flatMap { field, keys -> [LampDictionaryStyle] in
            guard let value = Self.field(keys, in: sense),
                  let shown = LampModuleText.plainText(from: value) else { return [] }
            return styles(of: field, in: value, shown: shown)
        }
    }

    /// A field is a string, one annotated text, or a list of either, shown
    /// joined by a blank line. Each annotated text is placed at its own
    /// distance into what is shown.
    private static func styles(
        of field: LampDictionaryStyle.Field,
        in value: Any,
        shown: String
    ) -> [LampDictionaryStyle] {
        let shownScalars = Array(shown.unicodeScalars)
        return segments(of: value).flatMap { segment -> [LampDictionaryStyle] in
            guard let paragraph = Paragraph(segment.object, at: segment.offset) else { return [] }
            return (segment.object["annotations"] as? [Any] ?? []).compactMap { value in
                guard let annotation = value as? [String: Any], let kind = kind(of: annotation),
                      // A style looks as far as it ever did: a sense has few
                      // of them, and one counted in graphemes can be far off.
                      // Found by Codex.
                      let range = shownRange(of: annotation, in: paragraph, shown: shownScalars, reach: .max)
                else { return nil }
                return LampDictionaryStyle(field: field, kind: kind, start: range.lowerBound, end: range.upperBound)
            }
        }
    }

    /// Each annotated text of a field's value, with its distance into what
    /// is shown: one annotated text at none, or each of a list's, at any
    /// depth, a list shown joined by a blank line, as `LampModuleText`
    /// shows it. A list within a list was not read. Found by Codex.
    static func segments(of value: Any, from base: Int = 0) -> [(object: [String: Any], offset: Int)] {
        if let object = value as? [String: Any] { return [(object, base)] }
        guard let values = value as? [Any] else { return [] }
        var segments: [(object: [String: Any], offset: Int)] = []
        var offset = base
        for element in values {
            guard let text = LampModuleText.plainText(from: element) else { continue }
            segments += self.segments(of: element, from: offset)
            offset += text.unicodeScalars.count + 2
        }
        return segments
    }

    /// One annotated text of a field, read once however many annotations
    /// it holds: its scalars, the stretch of them the field shows (its
    /// space trimmed at both ends), and its distance into the field. Read
    /// per annotation, a long definition's scalars were read once for each
    /// of its hundreds of links. Found by Codex.
    struct Paragraph {
        let raw: [Unicode.Scalar]
        let visible: Range<Int>
        let offset: Int

        init?(_ object: [String: Any], at offset: Int) {
            guard let text = object["text"] as? String else { return nil }
            raw = Array(text.unicodeScalars)
            let leading = raw.prefix(while: Self.isSpace).count
            let trailing = raw[leading...].reversed().prefix(while: Self.isSpace).count
            visible = leading..<(raw.count - trailing)
            self.offset = offset
        }

        static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
            CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
    }

    /// Where an annotation of `paragraph` falls in what its field shows,
    /// counted in Unicode scalars: how a style and a link are both placed.
    static func shownRange(
        of annotation: [String: Any], in paragraph: Paragraph, shown: [Unicode.Scalar], reach: Int = linkReach
    ) -> Range<Int>? {
        var looks = 0
        return shownRange(of: annotation, in: paragraph, shown: shown, reach: reach, looks: &looks)
    }

    /// The same, adding to `looks` each place the words were looked for, so
    /// a test counts the search rather than timing it.
    static func shownRange(
        of annotation: [String: Any], in paragraph: Paragraph, shown: [Unicode.Scalar], reach: Int = linkReach,
        looks: inout Int
    ) -> Range<Int>? {
        // Read as a link's words are cut, a number written as a string
        // included. Found by Codex.
        guard let start = LampModuleText.integerValue(annotation["start"]),
              let end = LampModuleText.integerValue(annotation["end"]),
              // Offsets past the text are no place in it, and one near
              // Int.max overflowed the placing below. Found by Codex.
              start >= 0, end > start, end <= paragraph.raw.count else { return nil }
        // Only the stretch the field shows: a span over space it trims was
        // matched with that space, and found at a later occurrence. Found
        // by Codex.
        let visible = paragraph.visible
        let low = max(start, visible.lowerBound), high = min(end, visible.upperBound)
        // The module's own words for the stretch, which a count in another
        // unit — graphemes, UTF-16 — would miss on pointed Hebrew, cut as
        // the span is where they are the space it lost; words that are not
        // that space outrank the offsets, even offsets wholly in that space.
        // Found by Codex. Without them, the offsets are all there is to go on.
        let expected: [Unicode.Scalar]
        // Read as the link shows it, a number included. Found by Codex.
        if var given = LampModuleText.stringValue(annotation["text"]).map({ Array($0.unicodeScalars) }) {
            let front = max(0, low - start), back = max(0, end - high)
            // Only where the text itself confirms the offsets count scalars:
            // counted in graphemes, they name other words, and the space
            // they cut is not the trimmed space. Found by Codex.
            if low < high, given.count > front + back, paragraph.raw[start..<end].elementsEqual(given),
               given.prefix(front).allSatisfy(Paragraph.isSpace), given.suffix(back).allSatisfy(Paragraph.isSpace) {
                given = Array(given[front..<(given.count - back)])
            }
            // Space the field trimmed is no place in it, wherever else a
            // space is. Found by Codex.
            guard !given.isEmpty, low < high || !given.allSatisfy(Paragraph.isSpace) else { return nil }
            expected = given
        } else {
            guard low < high else { return nil }
            expected = Array(paragraph.raw[low..<high])
        }
        // Found only in its own paragraph: words found in another were never
        // the ones annotated. Found by Codex.
        let own = min(paragraph.offset, shown.count)..<min(paragraph.offset + visible.count, shown.count)
        let near = paragraph.offset + min(max(low, visible.lowerBound), visible.upperBound) - visible.lowerBound
        return match(expected, in: shown, within: own, near: near, reach: reach, looks: &looks)
    }

    private static func kind(of annotation: [String: Any]) -> LampDictionaryStyle.Kind? {
        switch annotation["type"] as? String {
        case "emphasis":
            let style = (annotation["data"] as? [String: Any])?["style"] as? String
            switch style {
            case "bold": return .bold
            case "italic", nil: return .italic
            default: return nil
            }
        case "hebrew": return .hebrew
        case "greek": return .greek
        default: return nil
        }
    }

    /// How far from its offsets a link's label is looked for: a definition
    /// can hold hundreds of links, each looked for in turn.
    static let linkReach = 256

    /// Where `expected` is in `shown`, within `bounds`: at `position` if it
    /// is there, else the occurrence nearest it. Nearest, not first, because
    /// a gloss word such as "cover" can recur, and the offset still says
    /// roughly where it was meant.
    private static func match(
        _ expected: [Unicode.Scalar],
        in shown: [Unicode.Scalar],
        within bounds: Range<Int>,
        near position: Int,
        reach limit: Int,
        looks: inout Int
    ) -> Range<Int>? {
        let length = expected.count
        guard length <= bounds.count else { return nil }
        func holds(_ start: Int) -> Bool {
            looks += 1
            return start >= bounds.lowerBound && start + length <= bounds.upperBound
                && shown[start] == expected[0] && shown[start..<start + length].elementsEqual(expected)
        }
        // Outward from `position`, the earlier of two as near, stopping at
        // the first, and no further than `reach`: a scan of the whole
        // paragraph for each shifted offset, or each label not in it, read a
        // long definition's hundreds of links slowly. Found by Codex. Words
        // further off than that are left unplaced.
        let reach = min(max(position - bounds.lowerBound, bounds.upperBound - position), limit)
        for distance in 0...max(reach, 0) {
            if holds(position - distance) { return (position - distance)..<(position - distance + length) }
            if holds(position + distance) { return (position + distance)..<(position + distance + length) }
        }
        return nil
    }
}
