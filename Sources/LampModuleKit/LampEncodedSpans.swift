import Foundation

/// A module keeps text set in a legacy font encoding as its source has it
/// ("oJ lo/gos" for ὁ λόγος), and gives each such span its Unicode reading
/// as `data.unicode` beside a `data.sourceEncoding`. The span reads as that
/// Unicode. Offsets count Unicode scalars, and a span whose offsets do not
/// land on its own `text` is left as written.
///
/// The one reading of such spans: search reads a text's words through it
/// (`LampModuleText` in LampCore), and a stored commentary row's notes are
/// read through it before they become the book model, which keeps neither
/// field. Read as the model alone, an NIC note showed its Accordance
/// spelling where its Greek belongs. Found by Codex.
public enum LampEncodedSpans {
    /// An annotated text's words with each encoded span read as its Unicode;
    /// the words as given, untouched, where no annotation is such a span.
    public static func decodedText(_ text: String, annotations: [Any]) -> String {
        guard case let (scalars, _)? = replacing(text, annotations: annotations) else { return text }
        return string(scalars)
    }

    /// An annotated text's JSON object with each encoded span read as its
    /// Unicode: its words replaced, the span's own `text` with them, and
    /// every annotation's and note marker's offset moved by what the
    /// replacements before it changed. An offset within a replaced span
    /// keeps to that span: a start at its beginning, an end or a marker at
    /// its end, and a zero-width annotation at its end too, still zero
    /// width: widened, a link the resolver ignores became one across the
    /// word. Found by Codex. An offset outside the text is left as it is,
    /// for the resolver to clip: moved, one near `Int.max` overflowed and
    /// stopped the read. Found by Codex. An object with no such span is
    /// returned as given.
    public static func decoded(_ object: [String: Any]) -> [String: Any] {
        guard let text = object["text"] as? String, let annotations = object["annotations"] as? [Any],
              case let (scalars, applied)? = replacing(text, annotations: annotations), !applied.isEmpty else { return object }
        func moved(_ offset: Int, toEnd: Bool) -> Int {
            // Through each replacement in the order it was made, each given
            // in the text as it stood then.
            applied.reduce(offset) { offset, replacement in
                guard offset >= 0, offset <= replacement.lengthBefore else { return offset }
                if offset >= replacement.end { return offset - (replacement.end - replacement.start) + replacement.length }
                if offset > replacement.start { return toEnd ? replacement.start + replacement.length : replacement.start }
                return offset
            }
        }
        var result = object
        result["text"] = string(scalars)
        let decodedIndices = Dictionary(applied.map { ($0.index, $0.unicode) }, uniquingKeysWith: { first, _ in first })
        result["annotations"] = annotations.enumerated().map { index, value -> Any in
            guard var annotation = value as? [String: Any],
                  let start = integerValue(annotation["start"]), let end = integerValue(annotation["end"]) else { return value }
            annotation["start"] = moved(start, toEnd: start == end)
            annotation["end"] = moved(end, toEnd: true)
            if let unicode = decodedIndices[index] { annotation["text"] = unicode }
            return annotation
        }
        if let references = object["footnote_refs"] as? [Any] {
            result["footnote_refs"] = references.map { value -> Any in
                guard var reference = value as? [String: Any], let offset = integerValue(reference["offset"]) else { return value }
                reference["offset"] = moved(offset, toEnd: true)
                return reference
            }
        }
        return result
    }

    private struct Replacement {
        let index: Int
        let start: Int
        let end: Int
        let length: Int
        let unicode: String
        /// The text's length when it was made, past which no offset moves.
        let lengthBefore: Int
    }

    /// The words with each span that lands on its own text replaced, from
    /// the end, so the spans before each one keep their offsets; and each
    /// replacement made, in the order it was made. Nil, with nothing read
    /// into scalars, where no annotation is such a span: search reads every
    /// text of a module through this.
    private static func replacing(_ text: String, annotations: [Any]) -> ([Unicode.Scalar], [Replacement])? {
        let spans = annotations.enumerated().compactMap { index, value -> (index: Int, start: Int, end: Int, source: String, unicode: String)? in
            guard let annotation = value as? [String: Any],
                  let data = annotation["data"] as? [String: Any],
                  data["sourceEncoding"] != nil,
                  let unicode = stringValue(data["unicode"]), !unicode.isEmpty,
                  let source = stringValue(annotation["text"]),
                  let start = integerValue(annotation["start"]),
                  let end = integerValue(annotation["end"]),
                  start >= 0, end > start else { return nil }
            return (index, start, end, source, unicode)
        }
        guard !spans.isEmpty else { return nil }
        var scalars = Array(text.unicodeScalars)
        var applied: [Replacement] = []
        for span in spans.sorted(by: { $0.start > $1.start }) where span.end <= scalars.count {
            guard string(Array(scalars[span.start..<span.end])) == span.source else { continue }
            let replacement = Array(span.unicode.unicodeScalars)
            let lengthBefore = scalars.count
            scalars.replaceSubrange(span.start..<span.end, with: replacement)
            applied.append(Replacement(index: span.index, start: span.start, end: span.end, length: replacement.count, unicode: span.unicode, lengthBefore: lengthBefore))
        }
        return (scalars, applied)
    }

    private static func string(_ scalars: [Unicode.Scalar]) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// A value read as words, as search has always read one: a number by
    /// its digits.
    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    /// An offset as search has always read one: a number, or words that
    /// are one.
    private static func integerValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) }
        return nil
    }
}
