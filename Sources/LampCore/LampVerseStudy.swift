/// The Verse tool follows a single verse, even when the reader has a whole
/// chapter open. Its words and references come from the text on screen.
/// Only the bodies of translation notes need a separate read.
public struct LampVerseStudy: Sendable {
    public struct Group: Identifiable, Equatable, Sendable {
        public let id: Int
        public let title: String
        public fileprivate(set) var footnotes: [LampVerseFootnote]
        public let lexical: [LampVerseAnnotation]
        public let scripture: [LampVerseAnnotation]
    }

    private let selected: [Group]
    private let footnoteReference: Int?

    /// The reader can display a single verse's annotations in the same update as selection.
    public init(
        bookName: String, chapterNumber: Int, verse: LampVerse,
        canonicalCrossReferenceOrder: Bool
    ) {
        self.init(
            bookName: bookName, chapterNumber: chapterNumber, matches: [verse],
            canonicalCrossReferenceOrder: canonicalCrossReferenceOrder
        )
    }

    /// The phone can pass a whole chapter and keep selection and sorting off the UI actor.
    public init(
        bookName: String, chapterNumber: Int, verses: [LampVerse],
        reference: Int?, canonicalCrossReferenceOrder: Bool
    ) async {
        self.init(
            bookName: bookName, chapterNumber: chapterNumber, matches: verses.filter { $0.id == reference },
            canonicalCrossReferenceOrder: canonicalCrossReferenceOrder
        )
    }

    private init(
        bookName: String, chapterNumber: Int, matches: [LampVerse],
        canonicalCrossReferenceOrder: Bool
    ) {
        footnoteReference = matches.first(where: \.hasFootnotes)?.id
        selected = matches.map { verse in
            // A word can also point to a passage. Neither section takes it
            // away from the other, and a gloss can stand on its own.
            let lexical = verse.annotations.filter {
                $0.strongs != nil || $0.lemma != nil || $0.morphology != nil || $0.gloss != nil
            }
            var scripture = verse.annotations.filter { $0.startReference != nil }
            if canonicalCrossReferenceOrder {
                scripture.sort { ($0.startReference ?? Int.max) < ($1.startReference ?? Int.max) }
            }
            return Group(
                id: verse.id, title: "\(bookName) \(chapterNumber):\(verse.number)",
                footnotes: [], lexical: lexical, scripture: scripture
            )
        }
    }

    /// What the pane can already show while a translation's footnotes load.
    public var annotationGroups: [Group] {
        selected.filter { !$0.lexical.isEmpty || !$0.scripture.isEmpty }
    }

    /// Read only a selected verse that advertises footnotes. With no
    /// translation selected, the annotations still belong to the open text.
    public func groups(
        translationID: String?,
        footnotes: @Sendable (_ translationID: String, _ reference: Int) async throws -> [LampVerseFootnote]
    ) async throws -> [Group] {
        try Task.checkCancellation()
        guard let translationID, let footnoteReference else { return annotationGroups }
        let notes = try await footnotes(translationID, footnoteReference)
        try Task.checkCancellation()
        return groups(footnotes: notes)
    }

    /// Combine the current annotations with notes already read for this verse.
    public func groups(footnotes notes: [LampVerseFootnote]) -> [Group] {
        guard footnoteReference != nil, !notes.isEmpty else { return annotationGroups }
        return selected.map { group in
            var result = group
            result.footnotes = notes
            return result
        }
    }
}

extension LampVerseAnnotation {
    /// Read a translation's annotations_json as the library does, including
    /// scripture ranges and words cut from the verse at code-point offsets.
    public static func decode(annotationsJSON: String?, verseText: String) -> [LampVerseAnnotation] {
        LampLibrary.verseAnnotations(from: annotationsJSON, verseText: verseText)
    }
}
