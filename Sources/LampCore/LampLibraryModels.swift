import Foundation
import LampModuleKit

public struct LampInstalledModule: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: LampModuleKind
    public let name: String
    public let abbreviation: String?
    public let language: String?
    public internal(set) var compressedByteCount: Int
    public let isBundled: Bool
    /// Whether a translation declares its words tagged with Strong's numbers
    /// (`features.strongs`), which the apps mark it by. A name no longer
    /// says so ("Berean Standard Bible", not "… (Strongs)"), and a feature a
    /// translation does not declare is not claimed for it.
    public let tagsStrongs: Bool
    /// The books a translation holds, by number, each with its chapter
    /// count (`LampTranslationCoverage`). Read from the module itself, not
    /// declared beside it, so it cannot disagree with what the reader can
    /// open. Empty for any other kind of module.
    public let coveredBooks: [Int: Int]

    /// A commentary lists volumes by book, without translation chapter counts.
    public let commentary: LampCommentaryMetadata

    /// Whether a translation holds all 66 books, so a picker can put whole
    /// Bibles before a Septuagint or a New Testament.
    public var holdsWholeBible: Bool {
        LampBibleShelf.Coverage(coveredBooks) == .wholeBible
    }

    public init(
        id: String,
        kind: LampModuleKind,
        name: String,
        abbreviation: String? = nil,
        language: String? = nil,
        compressedByteCount: Int = 0,
        isBundled: Bool = false,
        tagsStrongs: Bool = false,
        coveredBooks: [Int: Int] = [:],
        commentary: LampCommentaryMetadata = .init()
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.abbreviation = abbreviation
        self.language = language
        self.compressedByteCount = compressedByteCount
        self.isBundled = isBundled
        self.tagsStrongs = tagsStrongs
        self.coveredBooks = coveredBooks
        self.commentary = commentary
    }

    /// Whether a module's `features_json` declares Strong's tagging.
    public static func declaresStrongs(_ featuresJSON: String?) -> Bool {
        guard let data = featuresJSON?.data(using: .utf8),
              let features = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return features["strongs"] as? Bool == true
    }
}

/// An installed module and the `.lamp` file that holds it.
///
/// The file is named by the library's own storage convention, never by the
/// module's ID, so place it by `syncPath`, not by its filename.
public struct LampInstalledModuleFile: Equatable, Sendable {
    public let module: LampInstalledModule
    public let fileURL: URL

    public init(module: LampInstalledModule, fileURL: URL) {
        self.module = module
        self.fileURL = fileURL
    }

    /// Where the module belongs in a per-file library: its kind's folder,
    /// with the module's ID as the stem, as every client names it.
    public func syncPath() throws -> String {
        try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(module.kind), moduleID: module.id)
    }
}

/// Portable formats available when exporting an installed user module.
public enum LampModuleExportFormat: String, CaseIterable, Identifiable, Sendable {
    case lamp
    case markdown

    public var id: String { rawValue }
}

/// The editable collections Lamp Bible creates for every library, independent
/// of any imported module files.
public enum LampPersonalModule: String, CaseIterable, Identifiable, Sendable {
    case writing = "personal-devotionals"
    case notes = "personal-notes"
    case highlights = "personal-highlights"

    public var id: String { rawValue }

    public var kind: LampModuleKind {
        switch self {
        case .writing: .devotional
        case .notes: .notes
        case .highlights: .highlights
        }
    }

    public var name: String {
        switch self {
        case .writing: "My Writing"
        case .notes: "My Notes"
        case .highlights: "My Highlights"
        }
    }
}

/// A personal collection together with every editable module of the same kind.
public enum LampPersonalDataKind: CaseIterable, Sendable {
    case highlights, notes, writing
}

public struct LampPersonalErasure: Equatable, Sendable {
    public struct Counts: Equatable, Sendable {
        /// Item rows only. Highlights include sets, highlights and themes.
        public internal(set) var rows = 0
        public internal(set) var modules = 0
        public internal(set) var conflicts = 0
        public internal(set) var ledgerRows = 0
        public internal(set) var foldersRemoved = 0
        public internal(set) var folderRemovalFailures = 0
    }

    private var removed: [LampPersonalDataKind: Counts] = [:]

    /// Module paths and, for highlights, the whole folder with a trailing slash.
    public internal(set) var pathsToForget: [String] = []

    /// Equality reports what was removed. An already empty kind still
    /// queues its paths, even though it has zero counts.
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.removed == rhs.removed }

    /// A kind left alone or already empty has zero counts.
    public internal(set) subscript(kind: LampPersonalDataKind) -> Counts {
        get { removed[kind] ?? Counts() }
        set { removed[kind] = newValue == Counts() ? nil : newValue }
    }
}

public struct LampEditableModule: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: LampModuleKind
    public internal(set) var name: String
    public let description: String?
    public let author: String?
    public let version: String?
    /// Seconds since 1970.
    public let created: Int64
    /// Milliseconds since 1970, absent when the original device kept no time.
    public internal(set) var renamedAt: Int64?
}

public struct LampTranslationBook: Identifiable, Equatable, Sendable {
    public let id: Int
    public let osisID: String
    public let name: String
    public let testament: String
    public let chapterCount: Int

    public init(
        id: Int,
        osisID: String,
        name: String,
        testament: String,
        chapterCount: Int
    ) {
        self.id = id
        self.osisID = osisID
        self.name = name
        self.testament = testament
        self.chapterCount = chapterCount
    }
}

public struct LampVerse: Identifiable, Equatable, Sendable {
    public let id: Int
    public let number: Int
    public let text: String
    public let beginsParagraph: Bool
    public let annotations: [LampVerseAnnotation]
    public let hasFootnotes: Bool
    public let poetry: LampVersePoetry?
    /// Whether the verse has a cross-reference a reader can draw: one with
    /// refs or text, at an offset in its text. `LampLibrary.chapterApparatus`
    /// reads them.
    public let hasCrossReferences: Bool

    public init(
        id: Int,
        number: Int,
        text: String,
        beginsParagraph: Bool,
        annotations: [LampVerseAnnotation] = [],
        hasFootnotes: Bool = false,
        poetry: LampVersePoetry? = nil,
        hasCrossReferences: Bool = false
    ) {
        self.id = id
        self.number = number
        self.text = text
        self.beginsParagraph = beginsParagraph
        self.annotations = annotations
        self.hasFootnotes = hasFootnotes
        self.poetry = poetry
        self.hasCrossReferences = hasCrossReferences
    }
}

public struct LampVersePoetry: Equatable, Sendable {
    public let indent: Int
    public let stanzaBreak: Bool
    /// Where each of the verse's lines begins, in code points into its text,
    /// where its `poetry.lines` gives a list `LampVerseLines.usable(_:in:)`
    /// keeps; nil where it gives none, or one that cannot be drawn, when
    /// the verse is one line set by `indent`. `LampVerseLayout` lays it out.
    public let lines: [LampVerseLine]?

    public init(indent: Int = 0, stanzaBreak: Bool = false, lines: [LampVerseLine]? = nil) {
        self.indent = indent
        self.stanzaBreak = stanzaBreak
        self.lines = lines
    }
}

public struct LampHeading: Identifiable, Equatable, Sendable {
    public let id: Int
    public let beforeVerse: Int
    /// Still what orders headings before one verse, whatever their kinds.
    public let level: Int
    public let text: String
    /// The kind as stored, kept as written: a kind a later Lamp adds is
    /// here though `kind` reads it as a section. Nil for a section, and in
    /// a translation written before kinds.
    public let rawKind: String?

    /// What the heading is. None, and a kind this build does not know, read
    /// as a section.
    public var kind: LampHeadingKind { LampHeadingKind(stored: rawKind) }

    public init(id: Int, beforeVerse: Int, level: Int, text: String, rawKind: String? = nil) {
        self.id = id
        self.beforeVerse = beforeVerse
        self.level = level
        self.text = text
        self.rawKind = rawKind
    }
}

public struct LampChapter: Equatable, Sendable {
    public let translationID: String
    public let book: LampTranslationBook
    public let number: Int
    public let verses: [LampVerse]
    public let headings: [LampHeading]

    public init(
        translationID: String,
        book: LampTranslationBook,
        number: Int,
        verses: [LampVerse],
        headings: [LampHeading]
    ) {
        self.translationID = translationID
        self.book = book
        self.number = number
        self.verses = verses
        self.headings = headings
    }
}

public struct LampTranslationSearchResult: Identifiable, Equatable, Sendable {
    public var id: String { "\(translationID):\(reference)" }

    public let translationID: String
    public let translationName: String
    public let translationAbbreviation: String?
    public let reference: Int
    public let bookNumber: Int
    public let bookName: String
    public let chapterNumber: Int
    public let verseNumber: Int
    public let text: String

    public init(
        translationID: String,
        translationName: String,
        translationAbbreviation: String? = nil,
        reference: Int,
        bookNumber: Int,
        bookName: String,
        chapterNumber: Int,
        verseNumber: Int,
        text: String
    ) {
        self.translationID = translationID
        self.translationName = translationName
        self.translationAbbreviation = translationAbbreviation
        self.reference = reference
        self.bookNumber = bookNumber
        self.bookName = bookName
        self.chapterNumber = chapterNumber
        self.verseNumber = verseNumber
        self.text = text
    }

    public var displayReference: String {
        "\(bookName) \(chapterNumber):\(verseNumber)"
    }
}

/// One kind's best results from `LampLibrary.searchModulesByKind`, and
/// whether it found more than it kept.
public struct LampModuleSearchKindResults: Equatable, Sendable {
    public var kind: LampModuleKind
    public var results: [LampModuleSearchResult]
    /// It found more than `results` holds. Not how many: the count stops at
    /// the search's limit.
    public var hasMore: Bool
    /// For Scripture searched preferring a translation: the one its verses
    /// came from, and the other translations that matched too, in installed
    /// order. Nil and empty otherwise.
    ///
    /// Apart from `hasMore`, which stays about the translation shown: a
    /// "+" on its count would otherwise claim more of it than there is. A
    /// list offering the rest of Scripture offers it for either.
    public var translationID: String?
    public var alsoInTranslationIDs: [String]

    public init(
        kind: LampModuleKind,
        results: [LampModuleSearchResult],
        hasMore: Bool,
        translationID: String? = nil,
        alsoInTranslationIDs: [String] = []
    ) {
        self.kind = kind
        self.results = results
        self.hasMore = hasMore
        self.translationID = translationID
        self.alsoInTranslationIDs = alsoInTranslationIDs
    }
}

/// The one translation Scripture is shown from where a search prefers one,
/// and the others that matched too.
///
/// Both apps decide it here. The Mac's page of every kind searched all
/// translations together and put the same verse on the page once per
/// translation; the phone searches only the chosen translation, and showed
/// no verses at all for a word it lacks ("charity" is KJV's).
public struct LampScriptureChoice: Equatable, Sendable {
    /// The translation whose verses are shown.
    public let translationID: String
    /// The other translations that matched, in `order`.
    public let alsoIn: [String]

    public init(translationID: String, alsoIn: [String]) {
        self.translationID = translationID
        self.alsoIn = alsoIn
    }

    /// The preferred translation where it has any match. Where it has none,
    /// the translation with the most, ties going to the earlier in `order`,
    /// so the search never looks empty when another translation has the
    /// words. Nil when no translation matched.
    ///
    /// `order` is the translations searched, in the order they are listed;
    /// the preferred one need not be among them. `verses` searches one
    /// translation for at most `limit` matches: asked for `limit` where its
    /// matches may be shown or counted, and for 1 where only whether it
    /// matched at all is wanted.
    public static func choose<Match>(
        preferred: String,
        order: [String],
        limit: Int,
        verses: (_ translationID: String, _ limit: Int) throws -> [Match]
    ) rethrows -> (choice: LampScriptureChoice, matches: [Match])? {
        var found: [String: [Match]] = [:]
        if order.contains(preferred) {
            found[preferred] = try verses(preferred, limit)
        }
        var shown: String?
        if found[preferred]?.isEmpty == false {
            shown = preferred
        } else {
            for id in order where id != preferred {
                let hits = try verses(id, limit)
                found[id] = hits
                // Ties go to the earlier translation: `>` keeps it.
                if hits.count > (shown.flatMap { found[$0]?.count } ?? 0) { shown = id }
            }
        }
        guard let shown else { return nil }
        var others: [String] = []
        for id in order where id != shown {
            if let hits = found[id] {
                if !hits.isEmpty { others.append(id) }
            } else if try !verses(id, 1).isEmpty {
                others.append(id)
            }
        }
        return (LampScriptureChoice(translationID: shown, alsoIn: others), found[shown] ?? [])
    }
}

public struct LampModuleSearchResult: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: LampModuleKind
    public let moduleID: String
    public let moduleName: String
    public let title: String
    public let subtitle: String?
    public let snippet: String
    public let startReference: Int?
    public let endReference: Int?
    public let highlightColor: String?
    /// How a highlight found is drawn, to show it as the reader does.
    public let highlightStyle: LampHighlightStyle?
    /// Only a personal result can be removed. A fold can replace its row
    /// while the search is open, so the reader needs the whole mark.
    public let personalHighlight: LampVerseHighlight?
    /// Whether the result's text holds the query's words together, in order:
    /// what the merge ranks it by after its title (`LampModuleSearch.ranked`).
    public let holdsPhrase: Bool
    /// A dictionary hit's entry key, such as G2434: what looks the entry up
    /// again, or analyses it. An entry hit's id uses the row's own id,
    /// an article hit's the escaped key.
    public let entryKey: String?
    /// What a dictionary entry means, in the words it is glossed with: names
    /// it goes by in the search's language, which the merge ranks as names
    /// (`LampModuleSearch.glossNames`). Empty for everything else.
    public let glosses: [String]
    /// The place the result opens, as a link names it: a commentary unit by
    /// its passage, with its suffix and declared id where it has them, or a
    /// commentary's front-matter section by its book and section id, or a
    /// dictionary article by its entry key. Nil for
    /// every other kind, and for a unit no link can name, such as one whose
    /// passage has no chapter, or whose link opens another row
    /// (`LampCommentaryReader.resolve`), as a chapter's introduction that
    /// shares its passage with a note on the first verse.
    public let place: LampApplicationLink?

    public init(
        id: String,
        kind: LampModuleKind,
        moduleID: String,
        moduleName: String,
        title: String,
        subtitle: String? = nil,
        snippet: String,
        startReference: Int? = nil,
        endReference: Int? = nil,
        highlightColor: String? = nil,
        highlightStyle: LampHighlightStyle? = nil,
        personalHighlight: LampVerseHighlight? = nil,
        holdsPhrase: Bool = false,
        entryKey: String? = nil,
        glosses: [String] = [],
        place: LampApplicationLink? = nil
    ) {
        self.id = id
        self.kind = kind
        self.moduleID = moduleID
        self.moduleName = moduleName
        self.title = title
        self.subtitle = subtitle
        self.snippet = snippet
        self.startReference = startReference
        self.endReference = endReference
        self.highlightColor = highlightColor
        self.highlightStyle = highlightStyle
        self.personalHighlight = personalHighlight
        self.holdsPhrase = holdsPhrase
        self.entryKey = entryKey
        self.glosses = glosses
        self.place = place
    }

    public var referenceDescription: String? {
        guard let startReference else { return nil }
        return LampBibleReferenceFormatter.describeRange(
            from: startReference,
            to: endReference ?? startReference
        )
    }
}

/// A tag on a verse's words. `startOffset` and `endOffset` count code points
/// (Unicode scalars) into the verse's text, as every translation module
/// stores them: slice `text.unicodeScalars`, or convert with
/// `LampVerseOffsets`, never `Array(text)`.
public struct LampVerseAnnotation: Identifiable, Equatable, Sendable {
    public var id: String {
        [kind, String(startOffset), String(endOffset), strongs, lemma]
            .compactMap { $0 }
            .joined(separator: ":")
    }

    public let kind: String
    public private(set) var startOffset: Int
    public private(set) var endOffset: Int
    public let text: String?
    public let strongs: String?
    public let morphology: String?
    public let lemma: String?
    /// The word's English in its verse, where the text gives one (TAHOT, TAGNT).
    public let gloss: String?
    /// STEPBible's lettered number beside `strongs` (`H1254A`, `G2424I`), comma-aligned
    /// with it, where the text letters it: which sub-meaning, or which person of a name.
    /// `strongs` stays the plain number every lexicon is looked up by; this only says
    /// which of the entries or senses it finds is meant.
    public let subKey: String?
    public let startReference: Int?
    public let endReference: Int?
    /// Whether `text` is the tag's own, as stored, rather than cut from the
    /// verse by its offsets where the tag stores none. A check that judges
    /// which unit a verse's offsets count by whether each tag's text
    /// matches them reads only stored text: text core cut by code points
    /// matches code points whatever the offsets meant (record 0090).
    public let textIsStored: Bool

    /// `textIsStored` is, unless said, whether `text` is given.
    public init(
        kind: String,
        startOffset: Int,
        endOffset: Int,
        text: String? = nil,
        strongs: String? = nil,
        morphology: String? = nil,
        lemma: String? = nil,
        gloss: String? = nil,
        subKey: String? = nil,
        startReference: Int? = nil,
        endReference: Int? = nil,
        textIsStored: Bool? = nil
    ) {
        self.kind = kind
        self.startOffset = startOffset
        self.endOffset = endOffset
        self.text = text
        self.strongs = strongs
        self.morphology = morphology
        self.lemma = lemma
        self.gloss = gloss
        self.subKey = subKey
        self.startReference = startReference
        self.endReference = endReference
        self.textIsStored = textIsStored ?? (text != nil)
    }

    func withOffsets(start: Int, end: Int) -> Self {
        var copy = self
        copy.startOffset = start
        copy.endOffset = end
        return copy
    }

    public var scriptureDescription: String? {
        guard let startReference else { return nil }
        return LampBibleReferenceFormatter.describeRange(
            from: startReference,
            to: endReference ?? startReference
        )
    }
}

public struct LampVerseFootnote: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: String?
    /// The note's plain words, whichever way it is given: what a reader
    /// that draws no styles shows, as it always has.
    public let content: String
    /// A translation's note given as annotated text
    /// (`LampTranslationNoteText`), its annotations those the note's text
    /// draws; nil for a note given as a string. Its offsets count code
    /// points into its own `text`, which `content` may have trimmed.
    public let annotatedContent: LampBookAnnotatedText?

    /// `annotatedContent` is kept as a note draws it
    /// (`LampTranslationNoteText.narrowed`), however it was decoded: no
    /// marker, and no type a note does not draw. Found by Codex.
    public init(id: String, kind: String? = nil, content: String, annotatedContent: LampBookAnnotatedText? = nil) {
        self.id = id
        self.kind = kind
        self.content = content
        self.annotatedContent = annotatedContent.map(LampTranslationNoteText.narrowed)
    }

    /// The note as both apps draw it: its annotated text resolved by the
    /// resolver a book's text is (`LampTranslationNoteText.resolve`), or its
    /// plain words. A `scripture` span's `bookScripture` passage is in the
    /// translation's own numbering, to open in that translation unmapped,
    /// as a cross-reference's is; a `link`'s `bookLinkTarget` names a
    /// module, and where it is not installed the words are drawn plain.
    public var resolvedContent: AttributedString {
        annotatedContent.map(LampTranslationNoteText.resolve) ?? AttributedString(content)
    }
}

public struct LampVerseFootnoteReference: Identifiable, Equatable, Sendable {
    public var id: String { "\(footnoteID):\(offset)" }

    public let footnoteID: String
    /// Where the note's marker sits, in code points (Unicode scalars) into
    /// the verse's text, as `LampVerseAnnotation`'s offsets.
    public let offset: Int

    public init(footnoteID: String, offset: Int) {
        self.footnoteID = footnoteID
        self.offset = offset
    }
}

/// One passage a translation's cross-reference names, in that translation's
/// own numbering. A reader opens it in that translation, unmapped (0074's
/// link rule): mapping it from English would move it a second time.
public struct LampTranslationPassage: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(translationID):\(startReference):\(endReference ?? startReference)" }

    /// The translation whose numbering the passage is in.
    public let translationID: String
    public let startReference: Int
    /// Nil for a single verse.
    public let endReference: Int?

    public init(translationID: String, startReference: Int, endReference: Int? = nil) {
        self.translationID = translationID
        self.startReference = startReference
        self.endReference = endReference == startReference ? nil : endReference
    }

    /// The link that opens it: a verse link naming its translation.
    public var link: LampApplicationLink {
        .verse(reference: startReference, endReference: endReference, translationID: translationID)
    }

    public var displayDescription: String {
        LampBibleReferenceFormatter.describeRange(from: startReference, to: endReference ?? startReference)
    }
}

/// A cross-reference printed in a translation's verse
/// (`LampVerseCrossReferences`): its letter, where it stands, the passages
/// it names and the entry as printed.
public struct LampVerseCrossReference: Equatable, Sendable {
    /// The printed letter, where the translation gives one.
    public let label: String?
    /// Where the marker stands, in code points into the verse's text. At
    /// one offset a footnote marker comes before it.
    public let offset: Int
    /// The passages it names, each with the translation's id. Empty where
    /// only the printed text is kept.
    public let references: [LampTranslationPassage]
    /// The entry as printed, where the translation gives it.
    public let text: String?

    public init(label: String? = nil, offset: Int, references: [LampTranslationPassage], text: String? = nil) {
        self.label = label
        self.offset = offset
        self.references = references
        self.text = text
    }
}

/// What a translation prints beside one verse's text: its footnotes, where
/// their markers stand, and its cross-references. What
/// `LampLibrary.chapterApparatus` reads for each verse of a chapter that
/// has any, and what `LampVerseStudyData` holds of one verse.
public struct LampVerseApparatus: Equatable, Sendable {
    public let translationID: String
    public let reference: Int
    public let footnotes: [LampVerseFootnote]
    public let footnoteReferences: [LampVerseFootnoteReference]
    /// In the order stored.
    public let crossReferences: [LampVerseCrossReference]

    public init(
        translationID: String,
        reference: Int,
        footnotes: [LampVerseFootnote],
        footnoteReferences: [LampVerseFootnoteReference],
        crossReferences: [LampVerseCrossReference]
    ) {
        self.translationID = translationID
        self.reference = reference
        self.footnotes = footnotes
        self.footnoteReferences = footnoteReferences
        self.crossReferences = crossReferences
    }

    /// Whether there is anything to draw.
    public var isEmpty: Bool {
        footnotes.isEmpty && footnoteReferences.isEmpty && crossReferences.isEmpty
    }
}

public struct LampVerseStudyData: Equatable, Sendable {
    public let translationID: String
    public let reference: Int
    public let annotations: [LampVerseAnnotation]
    public let footnotes: [LampVerseFootnote]
    public let footnoteReferences: [LampVerseFootnoteReference]
    /// In the order stored.
    public let crossReferences: [LampVerseCrossReference]

    public init(
        translationID: String,
        reference: Int,
        annotations: [LampVerseAnnotation],
        footnotes: [LampVerseFootnote],
        footnoteReferences: [LampVerseFootnoteReference],
        crossReferences: [LampVerseCrossReference] = []
    ) {
        self.translationID = translationID
        self.reference = reference
        self.annotations = annotations
        self.footnotes = footnotes
        self.footnoteReferences = footnoteReferences
        self.crossReferences = crossReferences
    }

    /// Its footnotes and cross-references, as `LampLibrary.chapterApparatus`
    /// reads them for a whole chapter.
    public var apparatus: LampVerseApparatus {
        LampVerseApparatus(
            translationID: translationID,
            reference: reference,
            footnotes: footnotes,
            footnoteReferences: footnoteReferences,
            crossReferences: crossReferences
        )
    }

    public var lexicalAnnotations: [LampVerseAnnotation] {
        annotations.filter { $0.strongs != nil || $0.lemma != nil || $0.morphology != nil }
    }

    public var scriptureAnnotations: [LampVerseAnnotation] {
        annotations.filter { $0.startReference != nil }
    }

    public var isEmpty: Bool {
        annotations.isEmpty && footnotes.isEmpty
    }
}

/// A Hebrew word a Greek word renders in the Septuagint, as the lexicon prints
/// it — TBESG's reading of Abbott-Smith's "[in LXX chiefly for …]" note.
///
/// `strongs` is there only where exactly one Hebrew word fits the form and the
/// part of speech, which is most of them but not all: a word without one is
/// still worth showing, and cannot be followed to an entry.
///
/// `stem` is the verbal stem the note names, such as "pi." for piel. It
/// belongs to the printed word, not to the number, and some words carry a stem
/// without a number.
public struct LampSeptuagintHebrew: Equatable, Sendable {
    public let text: String
    public let stem: String?
    public let strongs: String?

    public init(text: String, stem: String? = nil, strongs: String? = nil) {
        self.text = text
        self.stem = stem
        self.strongs = strongs
    }

    /// The list a sense's `septuagintHebrew` field holds, ignoring anything
    /// without a word to print. A padded number ("H07941") is normalized, as
    /// the lexicon's own links are.
    static func list(from value: Any?) -> [LampSeptuagintHebrew] {
        guard let values = value as? [Any] else { return [] }
        return values.compactMap { entry in
            guard let object = entry as? [String: Any] else { return nil }
            let text = (object["text"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return nil }
            func field(_ name: String) -> String? {
                let value = (object[name] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return value?.isEmpty == false ? value : nil
            }
            return LampSeptuagintHebrew(
                text: text,
                stem: field("stem"),
                strongs: field("strongs").flatMap(LampStrongsKey.typedKey)
            )
        }
    }
}

public struct LampDictionarySense: Equatable, Sendable {
    /// As the lexicon gives it, an integer read as its digits. Nil where it
    /// gives none, as most 2.x senses do.
    public let id: String?
    /// The mark the source prints for this sense ("1.", "a.", "Qal"), not
    /// repeated in its text. Nil for unmarked text such as an entry's head.
    public let label: String?
    public let partOfSpeech: String?
    public let gloss: String?
    public let shortDefinition: String?
    public let definition: String?
    public let derivation: String?
    public let usage: String?
    public let scriptureLinks: [LampScriptureLink]
    public let dictionaryLinks: [LampDictionaryLink]
    /// Bold, italic, Greek and Hebrew stretches in the fields above.
    public let styles: [LampDictionaryStyle]
    /// The Hebrew this sense renders in the Septuagint, where the lexicon says
    /// so. Empty for every dictionary that does not carry the note.
    public let septuagintHebrew: [LampSeptuagintHebrew]
    /// The lettered Strong's numbers this sense stands for (`G2424I`), where
    /// the lexicon says so, as a word's `subKey` names them: what
    /// `LampSubMeaning.pick` matches. Empty for most senses.
    public let subMeanings: [String]
    /// The verses the lexicon files under this sense (its `references`), as
    /// written, whether or not its text cites them. Louw–Nida files most of
    /// a meaning's verses here and cites few of them in its text.
    public let references: [LampScriptureLink]
    /// The Louw–Nida number of this meaning ("8.63"), where the lexicon
    /// gives one.
    public let louwNida: String?
    /// The semantic domain and subdomain the lexicon files this meaning
    /// under ("Body, Body Parts, and Body Products", "Parts of the Body"),
    /// where it gives them.
    public let domain: String?
    public let subdomain: String?
    /// The senses printed under this one, in print order (a 3.0 lexicon's
    /// outline, record 0144). Each sense's text, links and styles are its own
    /// level's: a parent holds nothing of its children's.
    public let children: [LampDictionarySense]

    public init(
        id: String? = nil,
        label: String? = nil,
        partOfSpeech: String? = nil,
        gloss: String? = nil,
        shortDefinition: String? = nil,
        definition: String? = nil,
        derivation: String? = nil,
        usage: String? = nil,
        scriptureLinks: [LampScriptureLink] = [],
        dictionaryLinks: [LampDictionaryLink] = [],
        styles: [LampDictionaryStyle] = [],
        septuagintHebrew: [LampSeptuagintHebrew] = [],
        subMeanings: [String] = [],
        references: [LampScriptureLink] = [],
        louwNida: String? = nil,
        domain: String? = nil,
        subdomain: String? = nil,
        children: [LampDictionarySense] = []
    ) {
        self.id = id
        self.label = label
        self.partOfSpeech = partOfSpeech
        self.gloss = gloss
        self.shortDefinition = shortDefinition
        self.definition = definition
        self.derivation = derivation
        self.usage = usage
        self.scriptureLinks = scriptureLinks
        self.dictionaryLinks = dictionaryLinks
        self.styles = styles
        self.septuagintHebrew = septuagintHebrew
        self.subMeanings = subMeanings
        self.references = references
        self.louwNida = louwNida
        self.domain = domain
        self.subdomain = subdomain
        self.children = children
    }
}

/// One sense of an entry's outline at its depth: what an app draws as an
/// indented row, the same in both apps, without a view per level.
public struct LampDictionarySenseRow: Equatable, Sendable {
    public let sense: LampDictionarySense
    /// 0 for a top-level sense, 1 for one printed under it, and so on.
    public let depth: Int

    public init(sense: LampDictionarySense, depth: Int) {
        self.sense = sense
        self.depth = depth
    }
}

/// An inline link from one dictionary entry to another, most commonly a Strong's
/// derivation such as "from G25". The label is preserved separately because many
/// lexicons include the related lemma alongside the key.
public struct LampDictionaryLink: Identifiable, Equatable, Sendable {
    /// Two annotations opening one entry with the same words are two links
    /// where each has its own place, so a reader puts each on its own words.
    /// The key and the words are each written after their length, so no
    /// key or label can pass for another link's, or for a place. Found by
    /// Codex.
    public var id: String {
        let words = text.map { "\($0.utf8.count):\($0)" } ?? "-"
        // Its field even unplaced, so each field keeps its own. Found by Codex.
        let place = "@\(field?.rawValue ?? "")" + (range.map { ":\($0.lowerBound)-\($0.upperBound)" } ?? "")
        return "\(key.utf8.count):\(key)\(words)\(place)"
    }

    public let text: String?
    public let key: String
    /// The lexicon field the link's annotation is in, as a scripture link's.
    public let field: LampDictionaryStyle.Field?
    /// Where the link's words are in that field's shown text, in Unicode
    /// scalars, as a scripture link's; nil where they cannot be placed.
    public let range: Range<Int>?

    public init(
        text: String? = nil, key: String, field: LampDictionaryStyle.Field? = nil, range: Range<Int>? = nil
    ) {
        self.text = text
        self.key = key
        self.field = field
        self.range = range
    }

    public var displayDescription: String { text ?? key }
}

public struct LampDictionaryResult: Identifiable, Equatable, Sendable {
    public var id: String { "\(moduleID):\(entryID)" }

    public let entryID: String
    public let moduleID: String
    public let moduleName: String
    public let key: String
    public let lemma: String
    public let transliteration: String?
    public let pronunciation: String?
    public let senses: [LampDictionarySense]

    public init(
        entryID: String,
        moduleID: String,
        moduleName: String,
        key: String,
        lemma: String,
        transliteration: String? = nil,
        pronunciation: String? = nil,
        senses: [LampDictionarySense]
    ) {
        self.entryID = entryID
        self.moduleID = moduleID
        self.moduleName = moduleName
        self.key = key
        self.lemma = lemma
        self.transliteration = transliteration
        self.pronunciation = pronunciation
        self.senses = senses
    }

    /// Every sense at every level, each at its depth, in print order: a
    /// sense, then the senses under it.
    public var outline: [LampDictionarySenseRow] {
        var rows: [LampDictionarySenseRow] = []
        func add(_ senses: [LampDictionarySense], depth: Int) {
            for sense in senses {
                rows.append(LampDictionarySenseRow(sense: sense, depth: depth))
                add(sense.children, depth: depth + 1)
            }
        }
        add(senses, depth: 0)
        return rows
    }

    /// Every sense at every level, in print order, for a reader that looks
    /// through all of them, as search does.
    public var everySense: [LampDictionarySense] { outline.map(\.sense) }

    /// From top-level senses only: what a popover shows (record 0144).
    public var summary: String? {
        senses.lazy.compactMap { $0.shortDefinition ?? $0.gloss ?? $0.definition }.first
    }
}

public struct LampCommentaryUnit: Identifiable, Equatable, Sendable {
    public var id: String { "\(moduleID):\(unitID)" }

    public let unitID: String
    public let moduleID: String
    public let moduleName: String
    public let seriesAbbreviation: String?
    public let bookNumber: Int
    public let chapterNumber: Int?
    public let startReference: Int
    public let endReference: Int?
    public let unitType: String
    public let level: Int
    /// The unit this one sits under, in the module's own outline.
    public let parentID: String?
    public let title: String?
    public let introduction: String?
    public let translation: String?
    public let commentary: String?
    public let footnotes: String?
    /// The links given to the initializer, which `scriptureLinks` gives in
    /// place of its own reading.
    private let givenScriptureLinks: [LampScriptureLink]?
    /// The passages the unit's text links to: those given, or else those
    /// its introduction, translation, commentary and notes mark, in that
    /// order, read from their stored columns on first asking and kept. Read
    /// by the page for every unit, they were most of a page's cost: NIC
    /// Romans 1–2 took about 150 ms on the phone, and nothing in core reads
    /// them. Kept, a caller that asks for them again, as the Mac's pane does
    /// three times a unit, does not read them again (found by Codex).
    public var scriptureLinks: [LampScriptureLink] {
        if let givenScriptureLinks { return givenScriptureLinks }
        return keptScriptureLinks.value {
            [introductionJSON, translationJSON, commentaryJSON, footnotesJSON]
                .flatMap(LampLibrary.annotatedScriptureLinks(fromJSONString:))
        }
    }
    let keptScriptureLinks = KeptValue<[LampScriptureLink]>()
    public let orderIndex: Int
    /// Whether any unit of the module sits under this one, in any chapter.
    /// A 2.3 unit is filed by its own verse, so its children may be on
    /// another chapter's page; judged by the page, a passage whose only child
    /// is filed later read as a heading (found by Codex).
    public let hasChildren: Bool
    /// A part of a verse the unit covers ("a", "b"), where the module gives
    /// one; nil from a database without the column.
    public let suffix: String?
    /// The id a 2.3 unit declares, which a link names it by; nil in a 2.2
    /// volume and from a database without the column.
    public let declaredID: String?
    /// The row's text columns as stored, annotated JSON; nil where the row
    /// holds none.
    public let introductionJSON: String?
    public let translationJSON: String?
    public let commentaryJSON: String?
    public let footnotesJSON: String?
    /// A 2.3 unit's blocks as stored; nil in a 2.2 volume and from a
    /// database without the column.
    public let blocksJSON: String?
    /// Whether the unit's blocks draw anything, by the rule its parts are
    /// drawn by (`LampCommentaryStoredBody.drawnBlocks`). A body of an
    /// uncaptioned picture is blocks with no plain text, so without this the
    /// unit read as title only (found by Codex). An empty list, or one empty
    /// paragraph, draws nothing, and the unit is drawn by its text.
    ///
    /// Worked out on first asking and kept: decoded for every unit as the
    /// page was read, a 2.3 copy of NIC Romans 1–2 spent about 30 ms of 75
    /// on it, and the outline asks it only of a unit with no words or
    /// notes of its own. The first read decodes the unit's blocks, so a
    /// caller asking it of every unit on the main thread pays for them all
    /// there; one that only tells two units' contents apart compares
    /// `blocksJSON`.
    public var hasBlocks: Bool {
        drawsBlocks.value { LampCommentaryStoredBody.drawnBlocks(blocksJSON: blocksJSON) != nil }
    }
    private let drawsBlocks = KeptValue<Bool>()

    /// What a reader draws of the unit, in order: its blocks where they draw
    /// anything, standing where their copy for an older reader is stored,
    /// and each other text column as stored (`LampCommentaryStoredBody.parts`).
    public var storedParts: [LampCommentaryStoredBody.Part] {
        LampCommentaryStoredBody.parts(
            unitType: unitType, blocksJSON: blocksJSON, introductionJSON: introductionJSON,
            translationJSON: translationJSON, commentaryJSON: commentaryJSON
        )
    }

    /// The notes the unit's row carries, each read on its own
    /// (`LampCommentaryStoredBody.notes`).
    public var notes: [LampBookFootnote] {
        LampCommentaryStoredBody.notes(footnotesJSON: footnotesJSON)
    }

    /// The line a commentary panel draws at the head of the unit's row:
    /// its title where it has one (a blank one is none), otherwise its
    /// verses, whatever kind of unit it is, `v. 5` or `vv. 5–7`, or
    /// `vv. 21:1–22:1` across a chapter, a suffix after the first verse.
    /// Both readers label a row this way.
    public var verseLabel: String? {
        Self.verseLabel(
            title: title, unitType: unitType, startReference: startReference,
            endReference: endReference, suffix: suffix
        )
    }

    /// The same label from a unit's stored fields, for a reader that holds
    /// a row rather than a `LampCommentaryUnit`. `unitType` is kept for
    /// callers; every kind of unit is labelled alike.
    public static func verseLabel(
        title: String?, unitType: String, startReference: Int, endReference: Int?, suffix: String?
    ) -> String? {
        // A title of only spaces or line breaks shows nothing: it is none.
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return title }
        let start = startReference % 1000
        let suffix = suffix ?? ""
        guard let endReference, endReference != startReference else { return "v. \(start)\(suffix)" }
        // A range into another chapter names both chapters: by verse
        // numbers alone, 1 Chronicles 21:1–22:1 read as "v. 1". Found by
        // Codex.
        if endReference / 1000 != startReference / 1000 {
            return "vv. \(startReference / 1000 % 1000):\(start)\(suffix)\u{2013}\(endReference / 1000 % 1000):\(endReference % 1000)"
        }
        return "vv. \(start)\(suffix)\u{2013}\(endReference % 1000)"
    }

    /// What each note's marker shows, for `LampBookTextResolver.resolve`'s
    /// `footnoteNumbers` when drawing the unit's blocks: its notes numbered
    /// from 1 in the order the row stores them, an id given twice keeping
    /// its first number. Both readers number a unit's notes this way.
    public var footnoteNumbers: [String: Int] {
        var numbers: [String: Int] = [:]
        for note in notes where numbers[note.id] == nil {
            numbers[note.id] = numbers.count + 1
        }
        return numbers
    }

    public init(
        unitID: String,
        moduleID: String,
        moduleName: String,
        seriesAbbreviation: String? = nil,
        bookNumber: Int,
        chapterNumber: Int?,
        startReference: Int,
        endReference: Int?,
        unitType: String,
        level: Int,
        parentID: String? = nil,
        title: String? = nil,
        introduction: String? = nil,
        translation: String? = nil,
        commentary: String? = nil,
        footnotes: String? = nil,
        scriptureLinks: [LampScriptureLink]? = nil,
        orderIndex: Int,
        hasChildren: Bool = false,
        suffix: String? = nil,
        declaredID: String? = nil,
        introductionJSON: String? = nil,
        translationJSON: String? = nil,
        commentaryJSON: String? = nil,
        footnotesJSON: String? = nil,
        blocksJSON: String? = nil
    ) {
        self.unitID = unitID
        self.moduleID = moduleID
        self.moduleName = moduleName
        self.seriesAbbreviation = seriesAbbreviation
        self.bookNumber = bookNumber
        self.chapterNumber = chapterNumber
        self.startReference = startReference
        self.endReference = endReference
        self.unitType = unitType
        self.level = level
        self.parentID = parentID
        self.title = title
        self.introduction = introduction
        self.translation = translation
        self.commentary = commentary
        self.footnotes = footnotes
        givenScriptureLinks = scriptureLinks
        self.orderIndex = orderIndex
        self.hasChildren = hasChildren
        self.suffix = suffix
        self.declaredID = declaredID
        self.introductionJSON = introductionJSON
        self.translationJSON = translationJSON
        self.commentaryJSON = commentaryJSON
        self.footnotesJSON = footnotesJSON
        self.blocksJSON = blocksJSON
    }
}

/// A value worked out once, on first asking, and kept for every copy of the
/// value holding it. Every two are equal: what it holds follows from fields
/// its holder's equality compares.
final class KeptValue<Value: Sendable>: @unchecked Sendable, Equatable {
    private let lock = NSLock()
    private var kept: Value?
    /// How many times the value was worked out: once at most.
    private(set) var workCount = 0

    func value(_ work: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        if let kept { return kept }
        let worked = work()
        kept = worked
        workCount += 1
        return worked
    }

    static func == (lhs: KeptValue, rhs: KeptValue) -> Bool { true }
}

public struct LampScriptureLink: Identifiable, Equatable, Sendable {
    /// The passage, the annotation it came from and its words: two
    /// annotations printing the same citation are two links. The number
    /// comes before the words, which are free text, so an annotated link's
    /// id is never an unannotated one's. Found by Codex.
    public var id: String {
        guard let annotation else { return passageID }
        return "\(startReference):\(endReference ?? startReference)#\(annotation):\(text ?? "")"
    }

    /// The passage and its words alone, the same for every annotation that
    /// prints them: what a list of passages shows each of once.
    public var passageID: String { "\(startReference):\(endReference ?? startReference):\(text ?? "")" }

    public let text: String?
    public let startReference: Int
    public let endReference: Int?
    /// Which annotation of its text the link came from, where it came from
    /// one: the same for every passage of one annotation's list (a
    /// lexicon's "7:21, 28"), and different for each annotation, so a
    /// reader places each annotation once even where two print the same
    /// words. Nil for a passage no annotation gives, such as a sense's
    /// `references`, and for a commentary's links.
    public let annotation: Int?
    /// The field of a lexicon's sense whose text holds the annotation, so a
    /// reader drawing one field places only that field's links: the same
    /// words in two fields can cite two passages. Found by Codex. Nil where
    /// no field's text holds it.
    public let field: LampDictionaryStyle.Field?
    /// Where the annotation is in `field`'s text as the sense gives it,
    /// counted in Unicode scalars, as a style's offsets are: so a reader
    /// links the very words the annotation marks, where the same words are
    /// printed more than once and not every time as a link. Found by Codex.
    /// Nil where it cannot be placed there.
    public let range: Range<Int>?

    public init(
        text: String? = nil, startReference: Int, endReference: Int? = nil,
        annotation: Int? = nil, field: LampDictionaryStyle.Field? = nil, range: Range<Int>? = nil
    ) {
        self.text = text
        self.startReference = startReference
        self.endReference = endReference
        self.annotation = annotation
        self.field = field
        self.range = range
    }

    public var displayDescription: String {
        text ?? LampBibleReferenceFormatter.describeRange(
            from: startReference,
            to: endReference ?? startReference
        )
    }
}

public struct LampDevotional: Identifiable, Equatable, Sendable {
    public let id: String
    public let moduleID: String
    public let moduleName: String
    public let title: String
    public let subtitle: String?
    public let author: String?
    public let date: String?
    public let tags: [String]
    public let category: String?
    public let seriesName: String?
    public let seriesOrder: Int?
    public let keyScriptures: [LampScriptureLink]
    public let summary: String?
    public let content: String
    /// Original structured blocks from a devotional module, retained while the body is unchanged.
    public var contentJSON: String?
    public let footnotes: String?
    /// Original wire JSON is kept so metadata added by a newer client survives.
    public var mediaJSON: String?
    public let created: Date?
    public let lastModified: Date?
    public let isEditable: Bool

    public init(
        id: String,
        moduleID: String,
        moduleName: String,
        title: String,
        subtitle: String? = nil,
        author: String? = nil,
        date: String? = nil,
        tags: [String] = [],
        category: String? = nil,
        seriesName: String? = nil,
        seriesOrder: Int? = nil,
        keyScriptures: [LampScriptureLink] = [],
        summary: String? = nil,
        content: String,
        contentJSON: String? = nil,
        footnotes: String? = nil,
        mediaJSON: String? = nil,
        created: Date? = nil,
        lastModified: Date? = nil,
        isEditable: Bool = false
    ) {
        self.id = id
        self.moduleID = moduleID
        self.moduleName = moduleName
        self.title = title
        self.subtitle = subtitle
        self.author = author
        self.date = date
        self.tags = tags
        self.category = category
        self.seriesName = seriesName
        self.seriesOrder = seriesOrder
        self.keyScriptures = keyScriptures
        self.summary = summary
        self.content = content
        self.contentJSON = contentJSON
        self.footnotes = footnotes
        self.mediaJSON = mediaJSON
        self.created = created
        self.lastModified = lastModified
        self.isEditable = isEditable
    }

    /// The order the library gives writings out in: by series, then by the
    /// place in the series, then by date, then by title.
    ///
    /// Named and public so that an app holding the list can put one writing
    /// back in its place without reading the list again — which is the point
    /// of `Documentation/decisions/0004`. A client sorting by a rule of its
    /// own would have a list that changed order the first time it reloaded.
    public static func libraryOrder(_ lhs: LampDevotional, _ rhs: LampDevotional) -> Bool {
        let leftSeries = lhs.seriesName ?? ""
        let rightSeries = rhs.seriesName ?? ""
        if leftSeries != rightSeries {
            return leftSeries.localizedStandardCompare(rightSeries) == .orderedAscending
        }
        if lhs.seriesOrder != rhs.seriesOrder {
            return (lhs.seriesOrder ?? 0) < (rhs.seriesOrder ?? 0)
        }
        if lhs.date != rhs.date { return (lhs.date ?? "") < (rhs.date ?? "") }
        if lhs.title != rhs.title {
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        // The id last, so the order is total. Without it, writings tied on
        // everything else — two called "Untitled", which auto-titled drafts
        // are — come out in whatever order they were given in, and a client
        // splicing one row into a list it holds would put it somewhere the
        // library would not. `personal_devotionals` is read with `id` last
        // for the same reason; this is that rule, where a client can use it.
        // Found by a Codex review.
        return lhs.id < rhs.id
    }

    public var mediaReferences: [LampDevotionalMediaReference] {
        guard let mediaJSON else { return [] }
        return (try? JSONDecoder().decode(
            [LampDevotionalMediaReference].self, from: Data(mediaJSON.utf8)
        )) ?? []
    }

    /// Rich iOS blocks are rendered from their original JSON without changing
    /// the flattened text used by the portable library's merge decisions.
    public var displayMarkdown: String {
        guard let contentJSON,
              let markdown = LampPortableDevotionalContent.markdown(from: contentJSON),
              !markdown.isEmpty || content.isEmpty else { return content }
        return markdown
    }
}

public struct LampBook: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let description: String?
    public let author: String?
    public let editor: String?
    public let publisher: String?
    public let year: Int?
    public let edition: String?
    public let isbn: String?
    public let language: String
    public let textDirection: String
    public let copyright: String?
    public let license: String?
    public let version: String?
    public let tags: [String]
    /// The id of the book's genre, such as `first-principles`; the bundle's
    /// `book_genres` table names it and places it in a group. Nil for a book
    /// built before books had genres.
    public let genre: String?
    public let coverMediaID: String?
    public let isEditable: Bool
    public let created: Date?
    public let lastModified: Date?
    public let footnotesJSON: String?
    public let mediaJSON: String?

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        description: String? = nil,
        author: String? = nil,
        editor: String? = nil,
        publisher: String? = nil,
        year: Int? = nil,
        edition: String? = nil,
        isbn: String? = nil,
        language: String,
        textDirection: String = "ltr",
        copyright: String? = nil,
        license: String? = nil,
        version: String? = nil,
        tags: [String] = [],
        genre: String? = nil,
        coverMediaID: String? = nil,
        isEditable: Bool = false,
        created: Date? = nil,
        lastModified: Date? = nil,
        footnotesJSON: String? = nil,
        mediaJSON: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.description = description
        self.author = author
        self.editor = editor
        self.publisher = publisher
        self.year = year
        self.edition = edition
        self.isbn = isbn
        self.language = language
        self.textDirection = textDirection
        self.copyright = copyright
        self.license = license
        self.version = version
        self.tags = tags
        self.genre = genre
        self.coverMediaID = coverMediaID
        self.isEditable = isEditable
        self.created = created
        self.lastModified = lastModified
        self.footnotesJSON = footnotesJSON
        self.mediaJSON = mediaJSON
    }
}

public struct LampBookSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let moduleID: String
    public let sectionID: String
    public let parentID: String?
    public let type: String
    public let number: String?
    public let title: String
    public let subtitle: String?
    public let depth: Int
    public let orderIndex: Int
    public let keyScriptures: [LampScriptureLink]
    public let contentJSON: String
    public let content: String

    public init(
        id: String,
        moduleID: String,
        sectionID: String,
        parentID: String? = nil,
        type: String,
        number: String? = nil,
        title: String,
        subtitle: String? = nil,
        depth: Int,
        orderIndex: Int,
        keyScriptures: [LampScriptureLink] = [],
        contentJSON: String,
        content: String
    ) {
        self.id = id
        self.moduleID = moduleID
        self.sectionID = sectionID
        self.parentID = parentID
        self.type = type
        self.number = number
        self.title = title
        self.subtitle = subtitle
        self.depth = depth
        self.orderIndex = orderIndex
        self.keyScriptures = keyScriptures
        self.contentJSON = contentJSON
        self.content = content
    }
}

public struct LampQuizAgeGroup: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let label: String
    public let ageRange: String

    public init(id: String, label: String, ageRange: String) {
        self.id = id
        self.label = label
        self.ageRange = ageRange
    }
}

public struct LampQuizModule: Identifiable, Equatable, Sendable {
    public let id: String
    public let planID: String
    public let name: String
    public let description: String?
    public let questionsPerReading: Int
    public let ageGroups: [LampQuizAgeGroup]

    public init(
        id: String,
        planID: String,
        name: String,
        description: String? = nil,
        questionsPerReading: Int,
        ageGroups: [LampQuizAgeGroup]
    ) {
        self.id = id
        self.planID = planID
        self.name = name
        self.description = description
        self.questionsPerReading = questionsPerReading
        self.ageGroups = ageGroups
    }
}

public struct LampQuizQuestion: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let moduleID: String
    public let day: Int
    public let startReference: Int
    public let endReference: Int
    public let ageGroup: String
    public let questionIndex: Int
    public let question: String
    public let questionAnnotations: [LampVerseAnnotation]
    public let answer: String
    public let answerAnnotations: [LampVerseAnnotation]
    public let theme: String
    public let isChristFocused: Bool
    public let references: [Int]
    public let crossReferences: [Int]

    public init(
        id: Int64,
        moduleID: String,
        day: Int,
        startReference: Int,
        endReference: Int,
        ageGroup: String,
        questionIndex: Int,
        question: String,
        questionAnnotations: [LampVerseAnnotation] = [],
        answer: String,
        answerAnnotations: [LampVerseAnnotation] = [],
        theme: String,
        isChristFocused: Bool,
        references: [Int] = [],
        crossReferences: [Int] = []
    ) {
        self.id = id
        self.moduleID = moduleID
        self.day = day
        self.startReference = startReference
        self.endReference = endReference
        self.ageGroup = ageGroup
        self.questionIndex = questionIndex
        self.question = question
        self.questionAnnotations = questionAnnotations
        self.answer = answer
        self.answerAnnotations = answerAnnotations
        self.theme = theme
        self.isChristFocused = isChristFocused
        self.references = references
        self.crossReferences = crossReferences
    }

    public var readingDescription: String {
        LampBibleReferenceFormatter.describeRange(from: startReference, to: endReference)
    }
}

public struct LampVerseNote: Identifiable, Equatable, Sendable {
    public let id: String
    public let moduleID: String
    public let reference: Int
    public let title: String?
    public let content: String
    public let verseReferences: [Int]
    public let footnotes: [LampVerseFootnote]
    /// The note's own media, as the JSON it was stored as.
    ///
    /// Raw rather than `[LampMediaReference]`, as a devotional keeps it: a
    /// reference written by a newer Lamp carries fields this one has no name
    /// for, and decoding to re-encode would drop them on every save. Clients
    /// decode a view of it and append through
    /// `LampPortableDevotionalMedia.appending(_:to:)`, which leaves entries
    /// it did not write alone.
    public let mediaJSON: String?
    public let lastModified: Date

    public init(
        id: String = UUID().uuidString,
        moduleID: String = "personal-notes",
        reference: Int,
        title: String? = nil,
        content: String,
        verseReferences: [Int] = [],
        footnotes: [LampVerseFootnote] = [],
        mediaJSON: String? = nil,
        lastModified: Date = Date()
    ) {
        self.id = id
        self.moduleID = moduleID
        self.reference = reference
        self.title = title
        self.content = content
        self.verseReferences = verseReferences
        self.footnotes = footnotes
        self.mediaJSON = mediaJSON
        self.lastModified = lastModified
    }

    public var bookNumber: Int { reference / 1_000_000 }
    public var chapterNumber: Int { (reference / 1_000) % 1_000 }
    public var verseNumber: Int { reference % 1_000 }
}

public enum LampHighlightStyle: Int, CaseIterable, Codable, Equatable, Sendable {
    case highlight = 0
    case underlineSolid = 1
    case underlineDashed = 2
    case underlineDotted = 3
}

public struct LampHighlightSet: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let translationID: String
    public let created: Date
    public let lastModified: Date
    /// The publication name kept from conversion or sync. A sync source can have its own mapping.
    public let moduleID: String?

    public init(
        id: String = UUID().uuidString,
        name: String,
        description: String? = nil,
        translationID: String,
        created: Date = Date(),
        lastModified: Date = Date(),
        moduleID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.translationID = translationID
        self.created = created
        self.lastModified = lastModified
        self.moduleID = moduleID
    }
}

/// A translation's personal highlight sets and the marks in the requested chapters.
public struct LampHighlightPassage: Equatable, Sendable {
    public struct ThemedSet: Equatable, Sendable {
        public let set: LampHighlightSet
        public let themes: [LampHighlightTheme]

        public init(set: LampHighlightSet, themes: [LampHighlightTheme]) {
            self.set = set
            self.themes = themes
        }
    }

    public let sets: [ThemedSet]
    public let highlights: [LampVerseHighlight]

    public init(sets: [ThemedSet], highlights: [LampVerseHighlight]) {
        self.sets = sets
        self.highlights = highlights
    }
}

public struct LampHighlightTheme: Identifiable, Equatable, Sendable {
    public var id: String { "\(setID):\(color):\(style.rawValue)" }
    public let setID: String
    public let color: String
    public let style: LampHighlightStyle
    public let name: String
    public let description: String?

    public init(
        setID: String,
        color: String,
        style: LampHighlightStyle,
        name: String,
        description: String? = nil
    ) {
        self.setID = setID
        self.color = color.trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
        self.style = style
        self.name = name
        self.description = description
    }
}

/// A highlight's identity across devices. Use the stored values for lookups.
/// Equality and hashing use the exact UTF-8 bytes of the ledger key.
public struct LampVerseHighlightKey: Hashable, Sendable {
    public let setID: String
    public let reference: Int
    public let startOffset: Int
    public let endOffset: Int
    public let style: LampHighlightStyle
    public let color: String?

    public init(
        setID: String, reference: Int, startOffset: Int, endOffset: Int,
        style: LampHighlightStyle = .highlight, color: String? = nil
    ) {
        self.setID = setID
        self.reference = reference
        self.startOffset = startOffset
        self.endOffset = endOffset
        self.style = style
        self.color = color
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.ledgerKey.utf8.elementsEqual(rhs.ledgerKey.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        for byte in ledgerKey.utf8 { hasher.combine(byte) }
    }

    public var ledgerKey: String {
        LampPersonalDeletionLedger.highlightKey(
            setID: setID, reference: reference, start: startOffset, end: endOffset,
            style: style.rawValue, color: color
        )
    }
}

public struct LampVerseHighlight: Identifiable, Equatable, Sendable {
    public var key: LampVerseHighlightKey {
        .init(setID: setID, reference: reference, startOffset: startOffset, endOffset: endOffset,
              style: style, color: color)
    }

    public let id: Int64
    public let setID: String
    public let translationID: String
    public let reference: Int
    public let startOffset: Int
    public let endOffset: Int
    public let style: LampHighlightStyle
    public let color: String?

    public init(
        id: Int64,
        setID: String,
        translationID: String,
        reference: Int,
        startOffset: Int,
        endOffset: Int,
        style: LampHighlightStyle = .highlight,
        color: String? = nil
    ) {
        self.id = id
        self.setID = setID
        self.translationID = translationID
        self.reference = reference
        self.startOffset = startOffset
        self.endOffset = endOffset
        self.style = style
        self.color = color
    }

    public var bookNumber: Int { reference / 1_000_000 }
    public var chapterNumber: Int { (reference / 1_000) % 1_000 }
    public var verseNumber: Int { reference % 1_000 }
}

public struct LampPortableStudyDocument: Equatable, Sendable {
    public let moduleID: String
    public let kind: LampModuleKind
    public let name: String
    public let jsonData: Data

    public init(
        moduleID: String,
        kind: LampModuleKind,
        name: String,
        jsonData: Data
    ) {
        self.moduleID = moduleID
        self.kind = kind
        self.name = name
        self.jsonData = jsonData
    }

    public var suggestedJSONFilename: String { "\(moduleID).json" }
    public var suggestedModuleFilename: String { "\(moduleID).lamp" }
}

public struct LampStudyImportResult: Equatable, Sendable {
    public let moduleID: String
    public let kind: LampModuleKind
    public let importedCount: Int
    public let skippedCount: Int

    public init(
        moduleID: String,
        kind: LampModuleKind,
        importedCount: Int,
        skippedCount: Int
    ) {
        self.moduleID = moduleID
        self.kind = kind
        self.importedCount = importedCount
        self.skippedCount = skippedCount
    }
}

public struct LampPortableBackupSummary: Codable, Equatable, Sendable {
    public let moduleCount: Int
    public let noteDocumentCount: Int
    public let highlightDocumentCount: Int
    public let devotionalDocumentCount: Int
    /// Writings backed up whole whose pictures aren't all in the backup.
    public let pictureFaults: [LampWritingPictureFault]

    public init(
        moduleCount: Int,
        noteDocumentCount: Int,
        highlightDocumentCount: Int,
        devotionalDocumentCount: Int,
        pictureFaults: [LampWritingPictureFault] = []
    ) {
        self.moduleCount = moduleCount
        self.noteDocumentCount = noteDocumentCount
        self.highlightDocumentCount = highlightDocumentCount
        self.devotionalDocumentCount = devotionalDocumentCount
        self.pictureFaults = pictureFaults
    }

    public var itemCount: Int {
        moduleCount + noteDocumentCount + highlightDocumentCount + devotionalDocumentCount
    }
}

public struct LampReadingPlan: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let author: String?
    public let fullDescription: String?
    public let duration: Int
    public let readingsPerDay: Int?

    public init(
        id: String,
        name: String,
        description: String? = nil,
        author: String? = nil,
        fullDescription: String? = nil,
        duration: Int,
        readingsPerDay: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.author = author
        self.fullDescription = fullDescription
        self.duration = duration
        self.readingsPerDay = readingsPerDay
    }
}

public struct LampPlanReading: Identifiable, Equatable, Sendable {
    public let id: Int
    public let startReference: Int
    public let endReference: Int

    public init(id: Int, startReference: Int, endReference: Int) {
        self.id = id
        self.startReference = startReference
        self.endReference = endReference
    }

    public var displayDescription: String {
        LampBibleReferenceFormatter.describeRange(from: startReference, to: endReference)
    }

    public func completionID(planID: String, day: Int, year: Int) -> String {
        LampLibrary.completedReadingID(
            planID: planID, day: day, readingIndex: id, year: year
        )
    }
}

public struct LampReadingPlanDay: Identifiable, Equatable, Sendable {
    public var id: String { "\(planID):\(day)" }

    public let planID: String
    public let day: Int
    public let readings: [LampPlanReading]

    public init(planID: String, day: Int, readings: [LampPlanReading]) {
        self.planID = planID
        self.day = day
        self.readings = readings
    }
}

public struct LampCompletedReading: Identifiable, Equatable, Sendable {
    public let id: String
    public let planID: String
    public let day: Int
    public let readingIndex: Int
    public let year: Int
    public let completedAt: Date

    public init(
        id: String,
        planID: String,
        day: Int,
        readingIndex: Int,
        year: Int,
        completedAt: Date
    ) {
        self.id = id
        self.planID = planID
        self.day = day
        self.readingIndex = readingIndex
        self.year = year
        self.completedAt = completedAt
    }
}

public enum LampPlanCalendar {
    /// The calendar a plan's days and years are counted in.
    ///
    /// Fixed, rather than the device's. A plan's day number and year are
    /// stored and travel between a Mac and a phone, so counting them in
    /// whatever calendar a device happens to be set to makes the two disagree
    /// for the whole year rather than at some edge: a Mac set to the Buddhist
    /// calendar calls this year 2569, and no reading it ticks is the reading
    /// the phone ticked. The phone has always counted in this one.
    ///
    /// The time zone is still the device's, so "today" remains the reader's
    /// today rather than a fixed offset's.
    public static let calendar = Calendar(identifier: .iso8601)

    /// The year a plan's progress is filed under.
    ///
    /// The calendar year, not the week-based year: a reading on 1 January
    /// belongs to the year that is starting, not to the week that is ending.
    public static func year(for date: Date, calendar: Calendar = calendar) -> Int {
        calendar.component(.year, from: date)
    }

    public static func dayNumber(for date: Date, calendar: Calendar = calendar) -> Int {
        let day = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        let leapYear = calendar.range(of: .day, in: .year, for: date)?.count == 366
        return !leapYear && day >= 60 ? day + 1 : day
    }

    /// Resolves the plan's stable 366-slot day number back to a date. Day 60 is
    /// reserved for February 29, so it intentionally has no date in non-leap years.
    public static func date(
        forDayNumber dayNumber: Int,
        year: Int,
        calendar: Calendar = calendar
    ) -> Date? {
        guard (1...366).contains(dayNumber),
              let startOfYear = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let daysInYear = calendar.range(of: .day, in: .year, for: startOfYear)?.count else {
            return nil
        }
        let isLeapYear = daysInYear == 366
        if !isLeapYear && dayNumber == 60 { return nil }
        let ordinalDay = !isLeapYear && dayNumber > 60 ? dayNumber - 1 : dayNumber
        guard ordinalDay <= daysInYear,
              let date = calendar.date(byAdding: .day, value: ordinalDay - 1, to: startOfYear),
              calendar.component(.year, from: date) == year else {
            return nil
        }
        return date
    }
}

public enum LampBibleReferenceFormatter {
    public static func describeRange(from startReference: Int, to endReference: Int) -> String {
        describeRange(from: startReference, to: endReference, bookNames: [:])
    }

    /// The range with its books as a translation names them (`bookNames`,
    /// by number: "Génesis 1:1"), the app's own names for any it lacks.
    public static func describeRange(
        from startReference: Int,
        to endReference: Int,
        bookNames: [Int: String]
    ) -> String {
        let start = components(of: startReference)
        let end = components(of: endReference)
        let startBook = bookNames[start.book] ?? bookName(start.book)
        let endBook = bookNames[end.book] ?? bookName(end.book)

        if start.book == end.book {
            if start.chapter == end.chapter {
                if start.verse == 1 && end.verse == 999 {
                    return "\(startBook) \(start.chapter)"
                }
                if start.verse == end.verse {
                    return "\(startBook) \(start.chapter):\(start.verse)"
                }
                return "\(startBook) \(start.chapter):\(start.verse)–\(end.verse)"
            }
            if start.verse == 1 && end.verse == 999 {
                return "\(startBook) \(start.chapter)–\(end.chapter)"
            }
            return "\(startBook) \(start.chapter):\(start.verse)–\(end.chapter):\(end.verse)"
        }

        return "\(startBook) \(start.chapter):\(start.verse)–\(endBook) \(end.chapter):\(end.verse)"
    }

    public static func components(of reference: Int) -> (book: Int, chapter: Int, verse: Int) {
        (reference / 1_000_000, (reference / 1_000) % 1_000, reference % 1_000)
    }

    public static func bookName(_ number: Int) -> String {
        LampCanonicalBooks.book(number)?.name ?? "Book \(number)"
    }

    public static func bookAbbreviation(_ number: Int) -> String {
        LampCanonicalBooks.book(number)?.osisID ?? "Book\(number)"
    }
}

public enum LampLibraryError: Error, LocalizedError, Equatable, Sendable {
    case invalidFileExtension
    case decompressionFailed
    case databaseNotFinished
    case databaseInImportStaging
    /// The module unpacks to more than Lamp takes (`LampZlib.largestModule`).
    case moduleTooLarge
    /// The media a module carries (`LampModuleMedia`) fails a check, for
    /// the reason given; nothing was installed.
    case invalidModuleMedia(String)
    /// This device has too little free space to take the module in.
    case insufficientSpace
    case integrityCheckFailed(String)
    case unsupportedModuleSchema
    case missingModuleMetadata
    case unsafeModuleIdentifier(String)
    case reservedModuleIdentifier(String)
    case moduleIdentifierMismatch(expected: String, actual: String)
    case moduleKindConflict(id: String, installed: LampModuleKind, incoming: LampModuleKind)
    case moduleNotFound(String)
    case notATranslation(String)
    case emptyChapter(book: Int, chapter: Int)
    case noPersonalNotes(book: Int)
    case highlightSetNotFound(String)
    case noPersonalHighlights(translationID: String)
    case invalidStudyDataExtension
    case backupDestinationInUse
    case invalidPersonalContent(String)
    /// An import someone asked for met a copy of something changed at the
    /// same moment as theirs, and different; a sync run sets that aside.
    case importConflict(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFileExtension:
            return "Choose a file with the .lamp extension."
        case .backupDestinationInUse:
            return "This folder already contains backup files or folders. Choose a new folder to keep them intact."
        case .decompressionFailed:
            return "The file is not a valid compressed Lamp module."
        case .databaseNotFinished:
            return "Finish and close the module database in DELETE journal mode before installing it."
        case .databaseInImportStaging:
            return "Move the database out of the library’s import staging folder before installing it."
        case .moduleTooLarge:
            return "The module unpacks to more than Lamp can take."
        case .invalidModuleMedia(let reason):
            return "The pictures and recordings in this module can't be taken in: \(reason)."
        case .insufficientSpace:
            return "There isn't enough free space to add this module."
        case .integrityCheckFailed(let reason):
            return "The module database failed its integrity check: \(reason)"
        case .unsupportedModuleSchema:
            return "This .lamp database uses an unsupported module schema."
        case .missingModuleMetadata:
            return "The module database does not contain readable metadata."
        case .unsafeModuleIdentifier(let identifier):
            return "The module identifier ‘\(identifier)’ is not safe to install."
        case .reservedModuleIdentifier(let identifier):
            return "The module identifier ‘\(identifier)’ is reserved or already in use."
        case .moduleIdentifierMismatch(let expected, let actual):
            return "The filename identifies module ‘\(expected)’ but the file contains ‘\(actual)’."
        case .moduleKindConflict(let id, let installed, let incoming):
            return "Cannot install the \(incoming.rawValue) module ‘\(id)’. An installed \(installed.rawValue) module already uses that identifier."
        case .moduleNotFound(let identifier):
            return "The module ‘\(identifier)’ is not installed."
        case .notATranslation(let identifier):
            return "The module ‘\(identifier)’ is not a Bible translation."
        case .emptyChapter(let book, let chapter):
            return "No verses were found for book \(book), chapter \(chapter)."
        case .noPersonalNotes(let book):
            return "There are no saved personal notes for \(LampBibleReferenceFormatter.bookName(book))."
        case .highlightSetNotFound(let id):
            return "Highlight set \(id) was not found."
        case .noPersonalHighlights(let translationID):
            return "There are no saved personal highlights for \(translationID)."
        case .invalidStudyDataExtension:
            return "Choose canonical study data in a .json or .lamp file."
        case .invalidPersonalContent(let reason):
            return reason
        case .importConflict(let subject):
            return "\(subject) was changed at the same moment in your library and in this file, but the two copies differ. The import stopped and left your library’s copy as it was."
        }
    }
}

public extension LampDevotional {
    /// The same writing, stamped at another moment.
    ///
    /// Resolving a sync conflict keeps one of two versions and has to date it
    /// later than both, so the choice travels rather than meeting the same
    /// disagreement on the next device.
    func withLastModified(_ date: Date) -> LampDevotional {
        LampDevotional(
            id: id,
            moduleID: moduleID,
            moduleName: moduleName,
            title: title,
            subtitle: subtitle,
            author: author,
            date: self.date,
            tags: tags,
            category: category,
            seriesName: seriesName,
            seriesOrder: seriesOrder,
            keyScriptures: keyScriptures,
            summary: summary,
            content: content,
            contentJSON: contentJSON,
            footnotes: footnotes,
            mediaJSON: mediaJSON,
            created: created,
            lastModified: date,
            isEditable: isEditable
        )
    }
}

public extension LampVerseNote {
    /// The same note, stamped at another moment.
    ///
    /// Resolving a sync conflict keeps one of two versions and has to date it
    /// later than both, so the choice travels rather than meeting the same
    /// disagreement on the next device.
    func withLastModified(_ date: Date) -> LampVerseNote {
        LampVerseNote(
            id: id,
            moduleID: moduleID,
            reference: reference,
            title: title,
            content: content,
            verseReferences: verseReferences,
            footnotes: footnotes,
            // Carried, like everything else about the note. Resolving a
            // conflict re-dates a note and saves it, so a field left out
            // here is a field the conflict silently deletes — whichever
            // version the reader chose.
            mediaJSON: mediaJSON,
            lastModified: date
        )
    }
}
