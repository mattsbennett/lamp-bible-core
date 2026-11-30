import Foundation

/// A translation footnote's `content` given as annotated text: the inline
/// set a book's and a commentary's text share, as much of it as a note
/// prints (record 0090):
///
/// ```
/// { "text": String, "annotations": [{ "type": String, "start": Int, "end": Int, "data"?: {…} }] }
/// ```
///
/// - `type` is one of `types`: `italic`, `bold`, `smallcaps`, `scripture`
///   or `link`. A reader passes over any other.
/// - `start` and `end` count code points into the note's own `text`, the
///   end exclusive, as every translation offset does.
/// - `scripture`: `data` is `{ sv, ev? }`, in the translation's own
///   numbering, so a reader opens the passage in that translation, unmapped
///   (0074's link rule), as it opens a cross-reference.
/// - `link`: `data.target` is a `LampLinkTarget`, read in a module of kind
///   `containingKind`. A translation holds no place a link could name, so a
///   target always names its module, by `kind` and `module`: a commentary's
///   passage or front matter, or a book's section. Where that module is not
///   installed, a reader draws the words plain.
///
/// A note given as a string is plain words, stored and read as it always
/// was. The rules the inspection and core's reader share.
public enum LampTranslationNoteText {
    /// The kind a note's link targets are read in: a kind no target names,
    /// so `LampLinkTarget.destination(in:)` opens only one that names its
    /// module's kind and the module.
    public static let containingKind = "translation"

    /// The annotation types a note's text draws.
    public static let types: [String] = ["italic", "bold", "smallcaps", "scripture", "link"]

    /// A note's `content`, as JSON reads it, as annotated text: nil for a
    /// string, or for anything that is not an object with its words in
    /// `text`.
    ///
    /// Read as the inspection judges it, passing over what it would refuse
    /// rather than trapping: an annotation whose type is not one of `types`,
    /// whose `start` or `end` is not a whole number, a passage that is not
    /// a verse reference or ends before it starts, a link with no target it
    /// can read. Each is left out alone; the words and the rest are kept. A
    /// span past the text is the resolver's to cut or leave out.
    public static func annotatedText(from content: Any?) -> LampBookAnnotatedText? {
        guard let object = content as? [String: Any], let text = object["text"] as? String else { return nil }
        let annotations = ((object["annotations"] as? [Any]) ?? []).compactMap(annotation(from:))
        return LampBookAnnotatedText(text: text, annotations: annotations)
    }

    /// The note's text with its annotations as attributes, by the resolver
    /// a book's text is drawn by (`LampBookTextResolver.resolve`), so both
    /// apps draw a note's styles, passages and links as they draw a book's:
    /// only what a note draws (`narrowed`), each span widened to whole
    /// Characters (`widened`). Narrowed here, not only where a note is read,
    /// so annotated text decoded some other way draws no marker, page or
    /// book-only type either. Found by Codex.
    public static func resolve(_ text: LampBookAnnotatedText) -> AttributedString {
        LampBookTextResolver.resolve(widened(narrowed(text)), footnoteNumbers: [:], containingKind: containingKind)
    }

    /// `text` as a translation's note draws it: annotations of `types`
    /// alone, each with only its own data — a passage's `sv` and `ev`
    /// (verse references, the end not before the start), a link's target —
    /// and no markers, since a note cites no note. An annotation left with
    /// nothing to draw is left out.
    public static func narrowed(_ text: LampBookAnnotatedText) -> LampBookAnnotatedText {
        LampBookAnnotatedText(text: text.text, annotations: text.annotations.compactMap(narrowed(_:)))
    }

    private static func narrowed(_ annotation: LampBookAnnotation) -> LampBookAnnotation? {
        let (type, start, end) = (annotation.type, annotation.start, annotation.end)
        switch type {
        case "scripture":
            guard let first = annotation.data?.startReference, LampVerseCrossReferences.isVerseReference(first)
            else { return nil }
            let last = annotation.data?.endReference
            if let last, !LampVerseCrossReferences.isVerseReference(last) || last < first { return nil }
            return LampBookAnnotation(
                type: type, start: start, end: end,
                data: LampBookAnnotationData(startReference: first, endReference: last == first ? nil : last)
            )
        case "link":
            guard let target = annotation.data?.target else { return nil }
            return LampBookAnnotation(type: type, start: start, end: end, data: LampBookAnnotationData(target: target))
        case "italic", "bold", "smallcaps":
            return LampBookAnnotation(type: type, start: start, end: end)
        default:
            return nil
        }
    }

    /// `text` with each span's start moved back, and its end forward, to a
    /// Character boundary: the translation track's grapheme rule, so a span
    /// never covers part of a Character. Drawn as given, a link over the e
    /// of a decomposed é styled half a Character, which no reader shows.
    /// Found by Codex. A span the resolver leaves out (starting before the
    /// text or past its end, or ending where it starts) is left as it is,
    /// and an end past the text stays past it, for the resolver to cut at
    /// the text's end, a boundary.
    static func widened(_ text: LampBookAnnotatedText) -> LampBookAnnotatedText {
        let offsets = LampVerseOffsets(text.text)
        guard offsets.characterCount != offsets.scalarCount else { return text }
        let length = offsets.scalarCount
        func back(_ offset: Int) -> Int {
            offsets.characterOffset(ofScalar: offset).flatMap(offsets.scalarOffset(ofCharacter:)) ?? offset
        }
        func forward(_ offset: Int) -> Int {
            guard offset <= length, !offsets.isCharacterBoundary(scalar: offset),
                  let character = offsets.characterOffset(ofScalar: offset)
            else { return offset }
            return offsets.scalarOffset(ofCharacter: character + 1) ?? offset
        }
        let annotations = text.annotations.map { annotation -> LampBookAnnotation in
            guard annotation.start >= 0, annotation.start < length, annotation.end > annotation.start else {
                return annotation
            }
            return LampBookAnnotation(
                type: annotation.type, start: back(annotation.start), end: forward(annotation.end),
                text: annotation.text, data: annotation.data
            )
        }
        return LampBookAnnotatedText(text: text.text, annotations: annotations, footnoteReferences: text.footnoteReferences)
    }

    private static func annotation(from value: Any) -> LampBookAnnotation? {
        guard let object = value as? [String: Any],
              let type = object["type"] as? String, types.contains(type),
              let start = LampVerseCrossReferences.wholeNumber(object["start"]),
              let end = LampVerseCrossReferences.wholeNumber(object["end"])
        else { return nil }
        let data = object["data"] as? [String: Any]
        switch type {
        case "scripture":
            guard let passage = passage(from: data) else { return nil }
            return LampBookAnnotation(
                type: type, start: start, end: end,
                data: LampBookAnnotationData(startReference: passage.start, endReference: passage.end)
            )
        case "link":
            guard let target = data?["target"].flatMap(target(from:)) else { return nil }
            return LampBookAnnotation(type: type, start: start, end: end, data: LampBookAnnotationData(target: target))
        default:
            return LampBookAnnotation(type: type, start: start, end: end)
        }
    }

    /// A verse's notes as the compiler stores them: as given, but a note
    /// whose words are a string in `text`, with no `content`, stored with
    /// them as its `content`. Core's reader read such a note; the phone,
    /// which reads only `content`, lost every note on the verse. Where both
    /// are given, `content` is the note's words and `text` is left as
    /// written. The inspection tells of it. Decided with the coordinator,
    /// after Codex's second review.
    static func storedNotes(_ notes: Any?) -> Any? {
        guard let list = notes as? [Any] else { return notes }
        return list.map { value -> Any in
            guard var note = value as? [String: Any], note["content"] == nil,
                  let words = note["text"] as? String else { return value }
            note["text"] = nil
            note["content"] = words
            return note
        }
    }

    /// A scripture annotation's `{ sv, ev? }`, each a verse reference
    /// (`LampVerseCrossReferences.isVerseReference`), the end not before the
    /// start; an end the same as the start is one verse.
    static func passage(from data: [String: Any]?) -> (start: Int, end: Int?)? {
        guard let start = LampVerseCrossReferences.wholeNumber(data?["sv"]),
              LampVerseCrossReferences.isVerseReference(start) else { return nil }
        guard let given = data?["ev"] else { return (start, nil) }
        guard let end = LampVerseCrossReferences.wholeNumber(given),
              LampVerseCrossReferences.isVerseReference(end), end >= start else { return nil }
        return (start, end == start ? nil : end)
    }

    /// A link's `data.target`, read as a target is anywhere: one with a
    /// field written wrong is none.
    static func target(from value: Any) -> LampLinkTarget? {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(LampLinkTarget.self, from: data)
    }
}
