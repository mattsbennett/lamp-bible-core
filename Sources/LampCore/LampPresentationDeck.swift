import Foundation
import LampModuleKit

/// A portable, editable presentation authored by Lamp Bible.
///
/// The format is intentionally semantic. Authors choose layouts and content
/// roles while platform renderers own typography and geometry.
public struct LampPresentationDeck: Codable, Equatable, Identifiable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: String
    public var title: String
    public var source: LampPresentationSource?
    public var aspectRatio: LampPresentationAspectRatio
    public var theme: LampPresentationTheme
    public var slides: [LampPresentationSlide]
    /// Where each slide's speaker notes come from. Absent means `authored`.
    public var speakerNotesSource: LampPresentationSpeakerNotesSource?
    /// How one slide gives way to the next while presenting. Absent means a
    /// dissolve.
    public var transition: LampPresentationTransition?

    public init(
        schemaVersion: Int = LampPresentationDeck.currentSchemaVersion,
        id: String = UUID().uuidString.lowercased(),
        title: String,
        source: LampPresentationSource? = nil,
        aspectRatio: LampPresentationAspectRatio = .widescreen,
        theme: LampPresentationTheme = .lampDark,
        slides: [LampPresentationSlide],
        speakerNotesSource: LampPresentationSpeakerNotesSource? = nil,
        transition: LampPresentationTransition? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.title = title
        self.source = source
        self.aspectRatio = aspectRatio
        self.theme = theme
        self.slides = slides
        self.speakerNotesSource = speakerNotesSource
        self.transition = transition
    }

    /// Whether this deck's notes are derived from the writing it is linked to.
    public var followsManuscript: Bool { speakerNotesSource == .manuscript }

    public static func starter(
        title: String = "Untitled Deck",
        subtitle: String? = nil,
        source: LampPresentationSource? = nil
    ) -> LampPresentationDeck {
        var titleBlocks = [
            LampPresentationBlock(kind: .title, text: title),
        ]
        if let subtitle, !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            titleBlocks.append(LampPresentationBlock(kind: .subtitle, text: subtitle))
        }
        return LampPresentationDeck(
            title: title,
            source: source,
            slides: [
                LampPresentationSlide(layout: .title, blocks: titleBlocks),
                LampPresentationSlide(
                    layout: .titleAndBody,
                    blocks: [
                        LampPresentationBlock(kind: .title, text: "Main Idea"),
                        LampPresentationBlock(kind: .body, text: "Add the central thought here."),
                    ],
                    speakerNotes: "Use these notes as prompts; they are never shown on the slide."
                ),
                LampPresentationSlide(
                    layout: .closing,
                    blocks: [LampPresentationBlock(kind: .title, text: "Reflection")]
                ),
            ]
        )
    }
}

/// Where a deck's speaker notes come from.
public enum LampPresentationSpeakerNotesSource: String, Codable, CaseIterable, Sendable {
    /// Written on each slide and left alone. The default when absent.
    case authored
    /// Derived from the writing the deck is linked to, split slide by slide at
    /// each slide's `notesAnchor`, and re-derived whenever the prose changes.
    case manuscript
}

/// Whether Lamp sets a block's text, or draws it exactly as stored.
public enum LampPresentationTypography: String, Codable, CaseIterable, Sendable {
    case verbatim
}

/// Whether a block's words are checked against the manuscript.
public enum LampPresentationManuscriptCheck: String, Codable, CaseIterable, Sendable {
    case skip
}

/// Where an image is drawn. Absent means beside the prose, as images always
/// have been.
public enum LampPresentationImagePlacement: String, Codable, CaseIterable, Sendable {
    /// Fills the whole slide behind everything else on it.
    case background
}

extension LampPresentationDeck {
    /// The writing this deck was built from, if any. The format names the
    /// same thing two ways, `devotional` and `writing`: a check for one alone
    /// counts the other's decks as standalone.
    public var writingID: String? {
        guard let source, source.kind == .devotional || source.kind == .writing else { return nil }
        return source.id
    }
}

public struct LampPresentationSource: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case devotional
        case writing
        case scripture
        case standalone
    }

    public var kind: Kind
    public var id: String

    public init(kind: Kind, id: String) {
        self.kind = kind
        self.id = id
    }
}

public enum LampPresentationAspectRatio: String, Codable, CaseIterable, Identifiable, Sendable {
    case widescreen
    case standard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .widescreen: "Widescreen (16:9)"
        case .standard: "Standard (4:3)"
        }
    }

    public var ratio: Double {
        switch self {
        case .widescreen: 16.0 / 9.0
        case .standard: 4.0 / 3.0
        }
    }
}

public struct LampPresentationTheme: Codable, Equatable, Sendable {
    public var id: String
    public var backgroundColor: String
    public var foregroundColor: String
    public var accentColor: String
    /// The deck's typeface: its body text, and its headings too unless
    /// `headingTypeface` names another.
    public var typeface: String?
    /// The typeface of titles, subtitles and column headings, when it differs
    /// from the body's. Absent means headings share `typeface`.
    public var headingTypeface: String?
    /// Colours emphasised words can be drawn in besides the accent, by name:
    /// one for each idea, person or side a deck sets apart. A block's
    /// `emphasis` names one; emphasis that names none takes the accent.
    public var highlights: [String: String]?
    /// How the deck sets its words by role: weight, case, letter and line
    /// spacing, and a frame's heading scale; see `LampPresentationTypeTokens`.
    /// Absent means Lamp's own type. Read as absent where it isn't of the
    /// shape Lamp knows (record 0066).
    @LampPresentationLenient public var type: LampPresentationTypeTokens?

    public init(
        id: String,
        backgroundColor: String,
        foregroundColor: String,
        accentColor: String,
        typeface: String? = nil,
        headingTypeface: String? = nil,
        highlights: [String: String]? = nil,
        type: LampPresentationTypeTokens? = nil
    ) {
        self.id = id
        self.backgroundColor = backgroundColor
        self.foregroundColor = foregroundColor
        self.accentColor = accentColor
        self.typeface = typeface
        self.headingTypeface = headingTypeface
        self.highlights = highlights
        self.type = type
    }

    public static let lampDark = LampPresentationTheme(
        id: "lamp-dark",
        backgroundColor: "#111827",
        foregroundColor: "#F9FAFB",
        accentColor: "#F59E0B"
    )

    public static let parchment = LampPresentationTheme(
        id: "parchment",
        backgroundColor: "#F4EBD8",
        foregroundColor: "#29221B",
        accentColor: "#8B4513"
    )
}

public enum LampPresentationSlideLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case title
    case titleAndBody = "title-and-body"
    case scripture
    case quotation
    case twoColumn = "two-column"
    case image
    case closing
    case blank

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .title: "Title"
        case .titleAndBody: "Title & Body"
        case .scripture: "Scripture"
        case .quotation: "Quotation"
        case .twoColumn: "Columns"
        case .image: "Image"
        case .closing: "Closing"
        case .blank: "Blank"
        }
    }
}

public struct LampPresentationSlide: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var layout: LampPresentationSlideLayout
    public var blocks: [LampPresentationBlock]
    public var speakerNotes: String
    public var isHidden: Bool
    /// The opening words of the passage spoken over this slide, used when the
    /// deck's notes follow a manuscript. A slide without one stays silent, and
    /// the passage in progress stays with the previous anchored slide — which
    /// is how a title slide carries no notes.
    public var notesAnchor: String?
    /// Whether the slide's content arrives a part at a time while it is
    /// presented. Absent means all at once. See `revealPlan`.
    public var reveal: LampPresentationReveal?
    /// Whether the slide's emphasised words light up on a step of their own,
    /// after the rest of the slide has arrived. Absent means they are lit
    /// from the start.
    public var revealsEmphasis: Bool?
    /// This slide's own ground, as `#RRGGBB`, in place of the theme's: for a
    /// section break, or a slide set apart. The words take whichever of the
    /// theme's two ground colours reads on it; see
    /// `LampPresentationTheme.ink(on:)`. Absent means the theme's.
    public var backgroundColor: String?
    /// A form of the layout: a statement or a word on a title slide, a
    /// comparison on columns; see `LampPresentationSlideVariant`. Absent
    /// means the plain layout.
    public var variant: LampPresentationSlideVariant?
    /// The slide arranged by its author, in frames its blocks name, in place
    /// of the layout's own arrangement; see `LampPresentationComposition`.
    /// Absent, or with no frame Lamp draws, means the layout's.
    public var composition: LampPresentationComposition?
    /// This slide's own colours, typefaces, highlights and type, laid over
    /// the deck's theme; see `LampPresentationSlideTheme`. Its ground stays
    /// `backgroundColor`. Absent, or not of the shape Lamp knows, means the
    /// deck's (record 0065).
    @LampPresentationLenient public var theme: LampPresentationSlideTheme?
    /// How a comparison of three or four columns marks its first; see
    /// `LampPresentationComparisonMode`. Absent, or not a mode Lamp knows,
    /// means `first`, the first a plain reference (record 0105).
    @LampPresentationLenient public var compare: LampPresentationComparisonMode?
    /// A design a page drew for this slide: its still, and the page and
    /// settings that drew it; see `LampPresentationSlideDesign`. Absent, or
    /// not an object, means none.
    @LampPresentationLenient public var design: LampPresentationSlideDesign?

    public init(
        id: String = UUID().uuidString.lowercased(),
        layout: LampPresentationSlideLayout,
        blocks: [LampPresentationBlock] = [],
        speakerNotes: String = "",
        isHidden: Bool = false,
        notesAnchor: String? = nil,
        reveal: LampPresentationReveal? = nil,
        revealsEmphasis: Bool? = nil,
        backgroundColor: String? = nil,
        variant: LampPresentationSlideVariant? = nil,
        composition: LampPresentationComposition? = nil,
        theme: LampPresentationSlideTheme? = nil,
        compare: LampPresentationComparisonMode? = nil,
        design: LampPresentationSlideDesign? = nil
    ) {
        self.id = id
        self.layout = layout
        self.blocks = blocks
        self.notesAnchor = notesAnchor
        self.reveal = reveal
        self.revealsEmphasis = revealsEmphasis
        self.backgroundColor = backgroundColor
        self.variant = variant
        self.composition = composition
        self.theme = theme
        self.compare = compare
        self.design = design
        self.speakerNotes = speakerNotes
        self.isHidden = isHidden
    }

    /// A one-line label for this slide in an editor's list, a viewer's grid, or
    /// a remote's slide chooser.
    ///
    /// Plenty of slides carry no title block — scripture and quotation slides
    /// usually do not — so rather than spilling a whole passage into a label,
    /// prefer the short blocks that already name the slide, and only shorten
    /// body text when nothing better exists.
    public var displayTitle: String {
        if let title = text(of: .title) { return title }
        if let citation = text(of: .citation) { return citation }
        if let subtitle = text(of: .subtitle) { return subtitle }
        if let described = blocks.lazy.compactMap(Self.label(for:)).first {
            return Self.shortened(described)
        }
        return layout.displayName
    }

    private func text(of kind: LampPresentationBlockKind) -> String? {
        blocks.lazy
            .filter { $0.kind == kind }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    /// What a block contributes to a label. An image has no text, but its
    /// description names it better than the layout would, and an untitled
    /// chart is named by what it charts.
    private static func label(for block: LampPresentationBlock) -> String? {
        let candidate = block.kind == .image
            ? (block.altText ?? "")
            : block.kind == .chart && block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (block.chart.map { "Chart of \($0.source.strongs)" } ?? "")
                : block.text
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// One line, cut at a word boundary. Lists and multi-line bodies collapse
    /// to a single line first so a label never carries a newline into a layout
    /// that cannot show one.
    private static func shortened(_ value: String, limit: Int = 48) -> String {
        let collapsed = value
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        let clipped = collapsed.prefix(limit)
        let cut = clipped.lastIndex(of: " ").map { clipped[..<$0] } ?? clipped
        let trimmed = cut.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty ? String(clipped) : trimmed) + "…"
    }
}

public enum LampPresentationBlockKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case title
    case subtitle
    case body
    case scripture
    case quotation
    case citation
    case image
    case caption
    case chart

    public var id: String { rawValue }

    public var displayName: String { rawValue.capitalized }
}

public enum LampPresentationListStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case unordered
    case ordered

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .unordered: "Bullets"
        case .ordered: "Numbers"
        }
    }
}

public struct LampPresentationScriptureReference: Codable, Equatable, Sendable {
    public var translationID: String
    public var bookNumber: Int
    public var chapterNumber: Int
    public var startVerse: Int
    public var endVerse: Int

    public init(
        translationID: String,
        bookNumber: Int,
        chapterNumber: Int,
        startVerse: Int,
        endVerse: Int? = nil
    ) {
        self.translationID = translationID
        self.bookNumber = bookNumber
        self.chapterNumber = chapterNumber
        self.startVerse = startVerse
        self.endVerse = endVerse ?? startVerse
    }
}

public struct LampPresentationBlock: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: LampPresentationBlockKind
    public var text: String
    public var assetPath: String?
    public var altText: String?
    public var listStyle: LampPresentationListStyle?
    public var scriptureReference: LampPresentationScriptureReference?
    /// Opts this block out of the check that its words still appear in the
    /// manuscript, for a slide that deliberately shows fuller text than the
    /// prose quotes.
    public var manuscriptCheck: LampPresentationManuscriptCheck?
    /// Draws this block's text exactly as stored, without the quotation marks
    /// and ellipses Lamp would otherwise add. For poetry, an excerpt opening
    /// with a lowercase name, or a deck that wants bare scripture.
    public var typography: LampPresentationTypography?
    /// Puts an image behind the slide instead of beside its prose.
    ///
    /// Lamp chooses the colour of the words over it, and darkens or lightens
    /// the picture behind them only as far as they need to be read.
    public var placement: LampPresentationImagePlacement?
    /// Words in this block drawn bold and in colour. The text itself is left
    /// as it is, so a check against a translation or a manuscript still
    /// reads the words alone.
    public var emphasis: [LampPresentationEmphasis]?
    /// What a chart block charts, and the values Lamp worked out for it.
    public var chart: LampPresentationChart?
    /// Where a picture's subject is, so a crop keeps it in view; see
    /// `LampPresentationFocus`. Absent means the centre.
    public var focus: LampPresentationFocus?
    /// A picture drawn in the theme's colours; see
    /// `LampPresentationImageTint`. Absent means as it is.
    public var tint: LampPresentationImageTint?
    /// How a picture moves while its slide is presented; see
    /// `LampPresentationImageMotion`. Absent means still.
    public var motion: LampPresentationImageMotion?
    /// A silent, looping video played in a picture's place while its slide
    /// is presented, as a relative path like `assetPath`; see
    /// `LampPresentationVideo`. The picture at `assetPath` is its still,
    /// shown everywhere else and by anything that cannot play it.
    public var video: String?
    /// A video the talk stops to watch, with its sound, played once; see
    /// `LampPresentationClip`. The picture at `assetPath` is its still.
    public var clip: LampPresentationClip?
    /// A body block's lines drawn as a figure: a timeline, or a passage's
    /// structure; see `LampPresentationFigure`. Absent means drawn as text.
    public var figure: LampPresentationFigure?
    /// A timeline shown whole, then a few events at a time; see
    /// `LampPresentationTimelineZoom`. Absent means drawn whole.
    public var zoom: LampPresentationTimelineZoom?
    /// How a map figure is drawn: whether it joins its places as a route;
    /// see `LampPresentationMapOptions`. Absent means places alone.
    public var map: LampPresentationMapOptions?
    /// The frame of the slide's composition this block is drawn in, by name;
    /// see `LampPresentationComposition`. Absent means the frame of the
    /// block before it.
    @LampPresentationFrameName public var frame: String?
    /// The greys this picture's loop or file clip shows, measured from its
    /// frames, and the size of the file measured; see
    /// `LampPresentationVideoRange`. Absent, or not of the shape Lamp knows,
    /// means a moving picture may show anything (record 0072).
    @LampPresentationLenient public var videoRange: LampPresentationVideoRange?
    /// The theme's ground laid over the picture behind the slide, from 0,
    /// none, to 1, the ground alone, under any cover (record 0111): a stored
    /// darkening or lightening an author can see and review, in place of
    /// one baked into the file. Read only on the picture behind
    /// (`drawnWash`); a value that isn't a number, or is outside 0 to 1, is
    /// none.
    @LampPresentationLenient public var wash: Double?

    public init(
        id: String = UUID().uuidString.lowercased(),
        kind: LampPresentationBlockKind,
        text: String = "",
        assetPath: String? = nil,
        altText: String? = nil,
        listStyle: LampPresentationListStyle? = nil,
        scriptureReference: LampPresentationScriptureReference? = nil,
        manuscriptCheck: LampPresentationManuscriptCheck? = nil,
        typography: LampPresentationTypography? = nil,
        placement: LampPresentationImagePlacement? = nil,
        emphasis: [LampPresentationEmphasis]? = nil,
        chart: LampPresentationChart? = nil,
        focus: LampPresentationFocus? = nil,
        tint: LampPresentationImageTint? = nil,
        motion: LampPresentationImageMotion? = nil,
        video: String? = nil,
        clip: LampPresentationClip? = nil,
        figure: LampPresentationFigure? = nil,
        zoom: LampPresentationTimelineZoom? = nil,
        map: LampPresentationMapOptions? = nil,
        frame: String? = nil,
        videoRange: LampPresentationVideoRange? = nil,
        wash: Double? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.assetPath = assetPath
        self.altText = altText
        self.listStyle = listStyle
        self.scriptureReference = scriptureReference
        self.manuscriptCheck = manuscriptCheck
        self.typography = typography
        self.placement = placement
        self.emphasis = emphasis
        self.chart = chart
        self.focus = focus
        self.tint = tint
        self.motion = motion
        self.video = video
        self.clip = clip
        self.figure = figure
        self.zoom = zoom
        self.map = map
        self.frame = frame
        self.videoRange = videoRange
        self.wash = wash
    }

    /// An image that fills the slide behind everything else.
    public var isBackground: Bool { kind == .image && placement == .background }

    /// The wash drawn over this picture (record 0111): its `wash` where it
    /// is the picture behind the slide and the wash is more than 0 and no
    /// more than 1; nil otherwise.
    public var drawnWash: Double? {
        guard isBackground, let wash, wash.isFinite, wash > 0, wash <= 1 else { return nil }
        return wash
    }

    /// No frame named, and none remembered as unreadable.
    public mutating func removeFrame() {
        _frame = LampPresentationFrameName(wrappedValue: nil)
    }

    /// Every file this block names: its picture, its video, and its clip
    /// where that is a file.
    public var assetPaths: [String] { [assetPath, video, clip?.assetPath].compactMap { $0 } }
}

public struct LampPresentationDeckIssue: Codable, Equatable, Identifiable, Sendable {
    public enum Severity: String, Codable, Sendable {
        case error
        case warning
    }

    public var severity: Severity
    public var path: String
    public var message: String

    public var id: String { "\(severity.rawValue):\(path):\(message)" }

    public init(severity: Severity, path: String, message: String) {
        self.severity = severity
        self.path = path
        self.message = message
    }
}

public struct LampPresentationDeckStore: Sendable {
    /// The directory decks live in, under a library root and, with the
    /// portable workspaces prefix, inside a backup or sync archive.
    public static let directoryName = "Presentations"

    /// Images referenced by `assetPath` live here, beside the decks.
    public static let assetsDirectoryName = "Assets"

    public let rootURL: URL

    /// The device whose file identities a listing may answer from the cache,
    /// asked of the decks folder: `LampSyncIdentityTrust`'s answer, which
    /// names only filesystems whose identities were measured, and none off
    /// Apple. A test vouches for its own volume, so the cache is tested on a
    /// platform that trusts none.
    let trustedDevice: @Sendable (URL) -> Int64?

    public init(rootURL: URL) {
        self.init(rootURL: rootURL) { LampSyncIdentityTrust.trustedDevice(ofVolumeAt: $0) }
    }

    init(rootURL: URL, trustedDevice: @escaping @Sendable (URL) -> Int64?) {
        self.rootURL = rootURL
        self.trustedDevice = trustedDevice
    }

    public var decksDirectoryURL: URL {
        rootURL.appendingPathComponent(Self.directoryName, isDirectory: true)
    }

    public var assetsDirectoryURL: URL {
        decksDirectoryURL.appendingPathComponent(Self.assetsDirectoryName, isDirectory: true)
    }

    /// Resolves a block's `assetPath` against this library.
    ///
    /// Decks arrive over sync from other machines, so a path is only ever
    /// resolved inside the presentations directory: anything absolute, or that
    /// climbs out with `..`, resolves to nil rather than reading a file the
    /// deck has no business naming. `LampPresentationDeckValidator` rejects
    /// such paths too, but a reader should not depend on having validated.
    ///
    /// Resolved afresh at each call, a look at each folder along the path:
    /// what to open a file for writing by, or to decide it is there. A
    /// slide drawing a picture asks `drawnAssetURL(for:)`.
    public func assetURL(forAssetPath assetPath: String) -> URL? {
        guard LampPresentationDeckValidator.isSafeAssetPath(assetPath) else { return nil }
        LampPresentationAssetOpening.register(decksDirectoryURL)
        return Self.resolve(assetPath, in: decksDirectoryURL)
    }

    /// A block's picture as a slide draws it: `assetURL(for:)`, kept on the
    /// main thread from its first look and resolved again off it no later
    /// than a second after each look (`LampPresentationAssetPathResolutions`).
    ///
    /// A slide asks as it draws, and resolving follows every link along the
    /// path: a slide list on a phone spent 4% of its main thread there as
    /// it scrolled. A link put in a resolved path's way since is refused as
    /// the file is opened (`LampPresentationAssetOpening`), and here within
    /// about a second; nothing writes by this answer.
    public func drawnAssetURL(for block: LampPresentationBlock) -> URL? {
        block.assetPath.flatMap(drawnAssetURL(forAssetPath:))
    }

    /// The file at `assetPath` as a slide draws it (`drawnAssetURL(for:)`).
    public func drawnAssetURL(forAssetPath assetPath: String) -> URL? {
        guard LampPresentationDeckValidator.isSafeAssetPath(assetPath) else { return nil }
        let decks = decksDirectoryURL
        LampPresentationAssetOpening.register(decks)
        return LampPresentationAssetPathResolutions.shared.url(
            of: assetPath, in: decks.path, resolve: { Self.resolve(assetPath, in: decks) }
        )
    }

    static func resolve(_ assetPath: String, in decksDirectoryURL: URL) -> URL? {
        let resolved = decksDirectoryURL
            .appendingPathComponent(assetPath)
            .standardizedFileURL
        let base = decksDirectoryURL.standardizedFileURL.resolvingSymlinksInPath()
        guard LampPath.relativePath(of: resolved.resolvingSymlinksInPath(), under: base) != nil else { return nil }
        return resolved
    }

    public func assetURL(for block: LampPresentationBlock) -> URL? {
        guard let assetPath = block.assetPath else { return nil }
        return assetURL(forAssetPath: assetPath)
    }

    /// Every deck this library holds, decoded and checked.
    ///
    /// Only the files that moved are read: see
    /// `Documentation/decisions/0003`. Four surfaces ask for this on a one or
    /// two second timer — Slide Studio, the writings list, the writing editor,
    /// the manuscript-notes refresh — and deck sync asks two or three times a
    /// pass, while decoding and validating 400 decks costs 364 ms against the
    /// 0.4 ms of stats this now pays when nothing has changed.
    ///
    /// A deck the running build cannot decode or cannot validate is left out,
    /// as it always was, and is not remembered either — so it is reported
    /// again next time rather than disappearing quietly from one listing and
    /// not the next.
    ///
    /// A deck in its own file and in a copy made by hand is listed once, from
    /// its own file, which is the one a save goes to.
    public func decks() throws -> [LampPresentationDeck] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: decksDirectoryURL.path) else { return [] }
        let urls = try fileManager.contentsOfDirectory(
            at: decksDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension.lowercased() == "lampdeck" }
        let cache = LampPresentationDeckCache.shared
        cache.keepingOnly(
            Set(urls.map { $0.standardizedFileURL.path }), under: decksDirectoryURL
        )
        // Asked once for the whole listing: one open and two stats of the
        // directory, against four hundred stats of the files in it.
        let trusted = trustedDevice(decksDirectoryURL)
        let found = urls
            .compactMap { url -> (url: URL, deck: LampPresentationDeck)? in
                guard let revision = try? LampDatabaseFileRevision(url: url) else { return nil }
                if let held = cache.deck(at: url, revision: revision, on: trusted) { return (url, held) }
                guard let decoded = try? decode(Data(contentsOf: url)) else { return nil }
                cache.remember(decoded, at: url, revision: revision, on: trusted, counting: true)
                return (url, decoded)
            }
        // Whose file each is matters only where two state one ID.
        let own = Dictionary(grouping: found) { LampExactID($0.deck.id) }.compactMapValues { files in
            files.count > 1 ? files.first { isOwn($0.url, stating: $0.deck.id) }?.url : nil
        }
        return found
            .filter { file in own[LampExactID(file.deck.id)].map { $0 == file.url } ?? true }
            .map(\.deck)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The deck with this ID, or nil where its file holds another deck.
    public func deck(id: String) throws -> LampPresentationDeck? {
        let url = deckFileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let cache = LampPresentationDeckCache.shared
        let revision = try? LampDatabaseFileRevision(url: url)
        let trusted = trustedDevice(decksDirectoryURL)
        let found: LampPresentationDeck
        if let revision, let held = cache.deck(at: url, revision: revision, on: trusted) {
            found = held
        } else {
            let data = try Data(contentsOf: url)
            do {
                found = try decode(data)
            } catch {
                // What is wrong with another deck is nothing to say of this one.
                if let stated = Self.stated(in: data), !LampExactID.same(stated.id, id) { return nil }
                throw error
            }
            if let revision {
                cache.remember(found, at: url, revision: revision, on: trusted, counting: true)
            }
        }
        return LampExactID.same(found.id, id) ? found : nil
    }

    /// Writes a deck to its own file, and never over another deck's: that
    /// throws `fileHoldsAnotherDeck` and leaves the file as it was. A file
    /// that states no ID is replaced, or a deck whose file was damaged could
    /// never be saved again.
    @discardableResult
    public func save(_ deck: LampPresentationDeck) throws -> URL {
        try save(deck, beforePlacing: nil)
    }

    /// `beforePlacing` runs once the name has been seen empty and before the
    /// deck goes in, for a test to put a file there in between.
    @discardableResult
    func save(
        _ deck: LampPresentationDeck, beforePlacing: (@Sendable (URL) -> Void)?,
        staging: (Data, URL) throws -> Void = { try $0.write(to: $1) }
    ) throws -> URL {
        let errors = LampPresentationDeckValidator.errors(in: deck)
        guard errors.isEmpty else {
            throw LampPresentationDeckStoreError.invalidDeck(errors)
        }
        try FileManager.default.createDirectory(
            at: decksDirectoryURL,
            withIntermediateDirectories: true
        )
        let data = try Self.encoder.encode(deck)
        let destination = deckFileURL(for: deck.id)
        try write(data, of: deck, to: destination, beforePlacing: beforePlacing, staging: staging)
        // What was held for this file is dropped, and the next listing reads
        // the file.
        //
        // Not remembered as written, which is what this did at first: the
        // revision would have to be taken after the write, and another writer
        // — an agent through `lamp-mcp`, a sync pass — can replace the file in
        // between, so the identity would describe their bytes while the cache
        // held this deck. The listing would then hand out the wrong deck for
        // as long as the file sat still. Found by a Codex review. One read
        // after a save is what the cache was never about: the saving is of the
        // decks nobody touched.
        LampPresentationDeckCache.shared.forget(at: destination)
        return destination
    }

    /// Puts a deck's bytes in its own file. An empty name is filled only
    /// while it is still empty, and a file already the deck's is replaced
    /// whole.
    func write(
        _ data: Data, of deck: LampPresentationDeck, to destination: URL, beforePlacing: (@Sendable (URL) -> Void)? = nil,
        staging: (Data, URL) throws -> Void = { try $0.write(to: $1) }
    ) throws {
        // Looked at again where a file came or went in between: the app and
        // its MCP server write here, each without the other.
        for _ in 0..<3 {
            guard try refusingAnothersFile(for: deck) == .place else {
                return try data.write(to: destination, options: [.atomic])
            }
            // Hidden, and not named as a deck: no listing shows it if a stop
            // leaves it behind.
            let staged = decksDirectoryURL.appendingPathComponent(".saving-\(UUID().uuidString)")
            // A full disk leaves part of it behind.
            defer { try? FileManager.default.removeItem(at: staged) }
            try staging(data, staged)
            let placement = LampExclusivePlacement(stagingFolder: decksDirectoryURL, beforeMoving: beforePlacing)
            switch try placement.place(staged: staged, at: destination) {
            case .placed, .alreadyHere: return
            case .leftAlone: continue
            }
        }
        throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path])
    }

    /// How this deck would go into its file, or throws where another deck
    /// is in it.
    @discardableResult
    func refusingAnothersFile(for deck: LampPresentationDeck) throws -> LampPresentationDeckFileChange.Action {
        let held = try held(for: deck.id)
        let action = LampPresentationDeckFileChange.save.action(over: held)
        guard action == .refuse else { return action }
        let saving = StatedDeck(id: deck.id, title: deck.title)
        guard case .another(let other?) = held else {
            throw LampPresentationDeckStoreError.fileHoldsAnotherDeck(
                saving: saving.name, holding: deckFileURL(for: deck.id).lastPathComponent
            )
        }
        let names = Self.names(of: saving, and: other)
        throw LampPresentationDeckStoreError.fileHoldsAnotherDeck(saving: names.0, holding: names.1)
    }

    /// Copies the images a deck names from a folder delivered beside it into
    /// this library's asset directory, and reports what arrived.
    ///
    /// An agent writing a deck cannot put files in the library — it is told not
    /// to, and the path is not its to know — so it leaves them in an `Assets`
    /// folder next to the deck and Lamp brings them in. Only paths the deck
    /// actually references are copied, and only safe ones, so the folder cannot
    /// be used to write anywhere else.
    @discardableResult
    public func importAssets(
        from directory: URL,
        referencedBy deck: LampPresentationDeck,
        fileManager: FileManager = .default
    ) throws -> (imported: [String], missing: [String]) {
        let referenced = Set(
            deck.slides
                .flatMap(\.assetPaths)
                .filter(LampPresentationDeckValidator.isSafeAssetPath)
        ).sorted()
        guard !referenced.isEmpty else { return ([], []) }

        var imported: [String] = []
        var missing: [String] = []
        let base = directory.standardizedFileURL
        for assetPath in referenced {
            let source = base.appendingPathComponent(assetPath).standardizedFileURL
            // `isSafeAssetPath` already refuses `..`, but a symbolic link in the
            // delivered folder could still point outside it.
            let isSymbolicLink = (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]))?
                .isSymbolicLink == true
            guard LampPath.relativePath(of: source, under: base) != nil,
                  LampPath.relativePath(
                    of: source.resolvingSymlinksInPath(), under: base.resolvingSymlinksInPath()
                  ) != nil,
                  !isSymbolicLink,
                  fileManager.fileExists(atPath: source.path),
                  let destination = assetURL(forAssetPath: assetPath)
            else {
                if assetURL(forAssetPath: assetPath).map({
                    !fileManager.fileExists(atPath: $0.path)
                }) ?? true {
                    missing.append(assetPath)
                }
                continue
            }
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if fileManager.fileExists(atPath: destination.path) {
                // Same name, new bytes: the deck's own reference is the record
                // of which image belongs to it, so the newer file wins.
                guard (try? Data(contentsOf: destination)) != (try? Data(contentsOf: source)) else {
                    imported.append(assetPath)
                    continue
                }
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: source, to: destination)
            imported.append(assetPath)
        }
        return (imported, missing)
    }

    /// Removes the deck's own file. One that holds another deck, or does not
    /// say which it holds, is left, and that throws. So does a deck held only
    /// in a file copied or renamed by hand, which is left too.
    public func delete(id: String) throws {
        let held = try held(for: id)
        switch LampPresentationDeckFileChange.delete.action(over: held) {
        case .remove:
            try FileManager.default.removeItem(at: deckFileURL(for: id))
        case .refuse:
            guard case .another(let other) = held else { return }
            let deleting = strayFile(of: id)?.stated ?? StatedDeck(id: id, title: nil)
            guard let other else { throw LampPresentationDeckStoreError.notDeleted(deleting.name, holding: nil) }
            let names = Self.names(of: deleting, and: other)
            throw LampPresentationDeckStoreError.notDeleted(names.0, holding: names.1)
        case .nothing:
            guard let stray = strayFile(of: id) else { return }
            throw LampPresentationDeckStoreError.inAnotherFile(stray.stated.name, filename: stray.url.lastPathComponent)
        case .place, .replace, .setAside: return
        }
    }

    public func decode(_ data: Data) throws -> LampPresentationDeck {
        try Self.decode(data)
    }

    /// Encodes a deck without refusing one that has validation errors, for a
    /// tool whose job is to write a deck back while it is still being fixed.
    /// Everything that stores a deck uses `encoded`, which validates first.
    public static func encodedUnvalidated(_ deck: LampPresentationDeck) throws -> Data {
        try encoder.encode(deck)
    }

    /// Decodes a deck without refusing one that has validation errors.
    ///
    /// Everything that stores or presents a deck goes through `decode`, which
    /// refuses a malformed one. A tool that exists to show an author what they
    /// have written needs the opposite: a deck mid-repair is exactly the one
    /// worth looking at, and its problems are reported rather than hidden.
    public static func decodeUnvalidated(_ data: Data) throws -> LampPresentationDeck {
        try decoder.decode(LampPresentationDeck.self, from: data)
    }

    /// Decoding and validation need no library root, so readers that only
    /// inspect deck bytes — a sync pull, a file import — use this directly.
    public static func decode(_ data: Data) throws -> LampPresentationDeck {
        let deck = try decoder.decode(LampPresentationDeck.self, from: data)
        let errors = LampPresentationDeckValidator.errors(in: deck)
        guard errors.isEmpty else {
            throw LampPresentationDeckStoreError.invalidDeck(errors)
        }
        return deck
    }

    public func encoded(_ deck: LampPresentationDeck) throws -> Data {
        let errors = LampPresentationDeckValidator.errors(in: deck)
        guard errors.isEmpty else {
            throw LampPresentationDeckStoreError.invalidDeck(errors)
        }
        return try Self.encoder.encode(deck)
    }

    /// The one file this store uses for a deck, so a caller that needs the
    /// file itself — to stamp a synced modification date, say — does not have
    /// to reproduce the naming rule.
    public func deckFileURL(for id: String) -> URL {
        decksDirectoryURL
            .appendingPathComponent(Self.storageKey(for: id))
            .appendingPathExtension(LampPresentationDeckPortableLayout.deckExtension)
    }

    /// Several IDs can be given one name: see `held(for:)`.
    static func storageKey(for id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let readable = id.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "_" }
        let result = String(readable.prefix(96))
        return result.isEmpty ? "deck" : result
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private static let decoder = JSONDecoder()
}

public enum LampPresentationDeckStoreError: LocalizedError, Equatable {
    case invalidDeck([LampPresentationDeckIssue])
    /// The name this deck is saved under is taken by another deck, named
    /// here as the person knows them both.
    case fileHoldsAnotherDeck(saving: String, holding: String)
    /// The file kept for this deck holds another one, or, where that is nil,
    /// does not say which it holds.
    case notDeleted(String, holding: String?)
    /// The deck to delete is only in a file made or renamed by hand.
    case inAnotherFile(String, filename: String)
    /// The file holds a version its writer had not seen, which could not be
    /// kept beside it, so nothing was saved over it.
    case otherVersionNotKept(String, reason: String)
    /// A version saved as this one was could be neither put back nor kept,
    /// and is in a hidden file in the decks folder.
    case otherVersionHidden(String, filename: String, folder: String)

    public var errorDescription: String? {
        switch self {
        case .invalidDeck(let issues):
            let details = issues.map { "\($0.path): \($0.message)" }.joined(separator: "\n")
            return "The presentation deck is invalid.\n\(details)"
        case .fileHoldsAnotherDeck(let saving, let holding):
            return "\u{201C}\(saving)\u{201D} wasn\u{2019}t saved. Lamp would keep it in the same file as "
                + "\u{201C}\(holding)\u{201D}, which was left as it is."
        case .notDeleted(let deck, let holding?):
            return "\u{201C}\(deck)\u{201D} wasn\u{2019}t deleted: its file holds another presentation, \u{201C}\(holding)\u{201D}."
        case .notDeleted(let deck, nil):
            return "\u{201C}\(deck)\u{201D} wasn\u{2019}t deleted: Lamp can\u{2019}t tell which presentation its file holds."
        case .inAnotherFile(let deck, let filename):
            return "\u{201C}\(deck)\u{201D} wasn\u{2019}t deleted: it\u{2019}s in \u{201C}\(filename)\u{201D}, "
                + "a file that was copied or renamed by hand. Delete that file to remove it."
        case .otherVersionNotKept(let deck, let reason):
            return "\u{201C}\(deck)\u{201D} wasn\u{2019}t saved. Your library has another version of it, which Lamp "
                + "couldn\u{2019}t keep beside it and so left as it was. \(reason)"
        case .otherVersionHidden(let deck, let filename, let folder):
            return "Another version of \u{201C}\(deck)\u{201D} was saved at the same moment, and Lamp couldn\u{2019}t keep it "
                + "beside the deck. It\u{2019}s in the hidden file \u{201C}\(filename)\u{201D} in \u{201C}\(folder)\u{201D}."
        }
    }
}

/// Decks as this process last decoded them, against the files they came from.
///
/// Shared by every `LampPresentationDeckStore`, because the store is a value
/// made wherever one is wanted — a dozen call sites construct one from a
/// library root — and a cache held inside it would be a new cache each time.
///
/// What a deck is kept against is the file's identity as `stat` gives it:
/// device, inode, size, modification time *and* change time. That is a
/// stronger claim than a modification date, which `decisions/0001` refused to
/// trust for publishing: `st_ctime` is the kernel's own, set on any change to
/// the inode and settable by nothing in userspace, so a deck rewritten in
/// place with its date preserved — `cp -p`, a restore, a sync that keeps
/// dates — still reads as changed here.
///
/// Bounded, because a library's decks decoded are tens of megabytes and a
/// listing is asked for on a timer: the least recently used entry goes when
/// the limit is reached. The decks handed out are the same values, not
/// copies, so holding them costs what the caller already holds.
final class LampPresentationDeckCache: @unchecked Sendable {
    static let shared = LampPresentationDeckCache()

    private let lock = NSLock()
    private var entries: [String: (revision: LampDatabaseFileRevision, deck: LampPresentationDeck)] = [:]
    /// Whose file each is, for one read only for that. A sync asks it of
    /// every file on every pass, and some hold no deck a listing decodes.
    private var statements: [String: (revision: LampDatabaseFileRevision, deck: LampPresentationDeckStore.StatedDeck)] = [:]
    /// Paths, least recently used first.
    private var used: [String] = []
    private let limit = 512

    private func key(_ url: URL) -> String { url.standardizedFileURL.path }

    /// Whether this cache will answer for a file on this device.
    ///
    /// The same gate `LampSyncDigestCache` has, and for the same reason:
    /// a file's identity only means what this needs it to mean on a
    /// filesystem that maintains one (`decisions/0007`). The deck cache
    /// went in without it — an oversight rather than a decision, and the
    /// awkward one, since `0007` had kept decks out of the *digest* cache
    /// for being mutable while this one caches them against identity.
    ///
    /// `nil` trusts nothing, which is what a caller passes for a library on
    /// a filesystem nobody vouched for.
    func answers(for revision: LampDatabaseFileRevision, on trustedDevice: Int64?) -> Bool {
        guard let trustedDevice else { return false }
        return revision.device == trustedDevice
    }

    /// The deck held for this file, if what is held was read from the file as
    /// it now stands, and if this volume's identities can be trusted.
    func deck(
        at url: URL,
        revision: LampDatabaseFileRevision,
        on trustedDevice: Int64?
    ) -> LampPresentationDeck? {
        guard answers(for: revision, on: trustedDevice) else { return nil }
        let path = key(url)
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[path], entry.revision == revision else { return nil }
        touch(path)
        return entry.deck
    }

    /// `counting` marks a deck that was read from its file rather than handed
    /// over by a save, which is what `decodeCount()` reports.
    func remember(
        _ deck: LampPresentationDeck,
        at url: URL,
        revision: LampDatabaseFileRevision,
        on trustedDevice: Int64?,
        counting: Bool = false
    ) {
        let path = key(url)
        lock.lock()
        defer { lock.unlock() }
        if counting { reads[path, default: 0] += 1 }
        // Read on an untrusted volume: counted, because the file was read,
        // and not kept, because its identity says nothing about its bytes.
        guard answers(for: revision, on: trustedDevice) else { return }
        entries[path] = (revision, deck)
        touch(path)
        while used.count > limit, let oldest = used.first {
            used.removeFirst()
            entries[oldest] = nil
        }
    }

    func stated(
        at url: URL, revision: LampDatabaseFileRevision, on trustedDevice: Int64?
    ) -> LampPresentationDeckStore.StatedDeck? {
        guard answers(for: revision, on: trustedDevice) else { return nil }
        let path = key(url)
        return lock.withLock { statements[path].flatMap { $0.revision == revision ? $0.deck : nil } }
    }

    func remember(
        _ stated: LampPresentationDeckStore.StatedDeck, at url: URL, revision: LampDatabaseFileRevision,
        on trustedDevice: Int64?
    ) {
        guard answers(for: revision, on: trustedDevice) else { return }
        let path = key(url)
        lock.withLock {
            // An ID and a title each. Past this many they are read again.
            if statements.count >= 4_096 { statements = [:] }
            statements[path] = (revision, stated)
        }
    }

    /// Drops what is held for files that are no longer in a directory just
    /// listed, so a deleted deck does not sit in memory for the life of the
    /// process.
    ///
    /// Scoped to that directory. A listing knows only its own library's
    /// files, and pruning everything else would have one library's listing
    /// empty another's — which is not hypothetical: the phone keeps a synced
    /// store and an imported one, over two roots, and asks both.
    func keepingOnly(_ paths: Set<String>, under directory: URL) {
        let prefix = key(directory) + "/"
        lock.lock()
        defer { lock.unlock() }
        entries = entries.filter { !$0.key.utf8.starts(with: prefix.utf8) || paths.contains($0.key) }
        statements = statements.filter { !$0.key.utf8.starts(with: prefix.utf8) || paths.contains($0.key) }
        used = used.filter { !$0.utf8.starts(with: prefix.utf8) || paths.contains($0) }
        // The read counts stay: they are for tests, and a file read, deleted
        // and written again has been read once whatever the listing says now.
    }

    /// Everything, for a test that means to measure a cold read.
    func forgetEverything() {
        lock.lock()
        defer { lock.unlock() }
        entries = [:]
        statements = [:]
        used = []
    }

    /// What is held for one file only, for a test working over its own
    /// library while others run beside it.
    func forget(at url: URL) {
        let path = key(url)
        lock.lock()
        defer { lock.unlock() }
        entries[path] = nil
        statements[path] = nil
        used.removeAll { $0 == path }
    }

    /// How many times each file has been read, so a test can prove one was
    /// not read again.
    ///
    /// Per file rather than one number for the process: tests run beside each
    /// other, over libraries of their own, and a single counter made each of
    /// them depend on what the others happened to be reading.
    private var reads: [String: Int] = [:]

    func readCount(at url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return reads[key(url)] ?? 0
    }

    private func touch(_ path: String) {
        if let index = used.firstIndex(of: path) { used.remove(at: index) }
        used.append(path)
    }
}

/// Asset paths as last resolved against a library's decks folder, so a
/// slide drawn on the main thread finds its files without following links
/// on the disk each time. Kept from a path's first look on the main
/// thread, and resolved again off it no later than a second after each
/// look; off the main thread, resolved afresh each time.
final class LampPresentationAssetPathResolutions: @unchecked Sendable {
    static let shared = LampPresentationAssetPathResolutions()

    /// The most paths kept: past it, all are let go, to be resolved again
    /// at their next look.
    static let keptAtMost = 4_096

    private struct Kept {
        var url: URL?
        var resolved: TimeInterval
    }

    /// The decks folder and the path in it by their bytes: two names a
    /// `String` holds equal, as composed and decomposed accents, can be
    /// two files.
    private struct Key: Hashable {
        var decks: [UInt8]
        var path: [UInt8]
    }

    private let lock = NSLock()
    private var kept: [Key: Kept] = [:]
    private var resolving: Set<Key> = []
    private let queue = DispatchQueue(label: "lamp.asset-paths", qos: .utility)

    init() {}

    func url(of assetPath: String, in decks: String, resolve: @escaping @Sendable () -> URL?) -> URL? {
        let key = Key(decks: Array(decks.utf8), path: Array(assetPath.utf8))
        guard Thread.isMainThread else {
            let url = resolve()
            keep(url, key)
            return url
        }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let held = kept[key]
        let asks = held != nil && resolving.insert(key).inserted
        lock.unlock()
        guard let held else {
            let url = resolve()
            keep(url, key)
            return url
        }
        if asks {
            let wait = max(0, 1 - (now - held.resolved))
            queue.asyncAfter(deadline: .now() + wait) {
                let url = resolve()
                self.keep(url, key)
                self.lock.lock()
                self.resolving.remove(key)
                self.lock.unlock()
            }
        }
        return held.url
    }

    private func keep(_ url: URL?, _ key: Key) {
        lock.lock()
        if kept[key] == nil, kept.count >= Self.keptAtMost { kept.removeAll() }
        kept[key] = Kept(url: url, resolved: ProcessInfo.processInfo.systemUptime)
        lock.unlock()
    }
}

/// Whether a deck's file may be opened, asked as it is: read, decoded or
/// played.
///
/// A slide finds its files by paths kept from an earlier look
/// (`LampPresentationDeckStore.drawnAssetURL(for:)`), and a link put in such
/// a path's way since could lead out of the library. So a file under a
/// library's decks folder this process has resolved paths in is resolved
/// again as it is opened, links and all, and refused where it now lies
/// outside the folder. Opening is rare beside looking (a picture is read
/// once and kept), so the look at each folder along the path is paid
/// there.
public enum LampPresentationAssetOpening {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var decksFolders: Set<[UInt8]> = []

    /// Notes `decks` as a folder paths are resolved in.
    static func register(_ decks: URL) {
        let path = Array(decks.standardizedFileURL.path.utf8)
        lock.lock()
        decksFolders.insert(path)
        lock.unlock()
    }

    /// Whether the file at `url` may be opened: it lies inside the decks
    /// folder its path names, followed through every link as it is now, or
    /// it names no decks folder paths were resolved in.
    public static func mayOpen(_ url: URL) -> Bool {
        let path = Array(url.standardizedFileURL.path.utf8)
        lock.lock()
        let folders = decksFolders
        lock.unlock()
        for folder in folders where path.count > folder.count + 1
            && path.starts(with: folder) && path[folder.count] == UInt8(ascii: "/") {
            let relative = String(decoding: path[(folder.count + 1)...], as: UTF8.self)
            let decks = URL(fileURLWithPath: String(decoding: folder, as: UTF8.self), isDirectory: true)
            guard LampPresentationDeckValidator.isSafeAssetPath(relative),
                  LampPresentationDeckStore.resolve(relative, in: decks) != nil else { return false }
        }
        return true
    }
}
