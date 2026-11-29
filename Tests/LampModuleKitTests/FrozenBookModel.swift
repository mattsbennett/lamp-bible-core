// The shared book model as it was before figures (372f856^), frozen: what
// today's oldest installed readers decode a stored section with. Each type
// renamed `Frozen…`; nothing else changed. Held by
// `BookFigureProjectionTests`: a stored figure decodes here, and is drawn
// as its `content`. Do not update it to match the current model.

import Foundation

struct FrozenLampBookAnnotationData: Codable, Equatable, Hashable, Sendable {
    let startReference: Int?
    let endReference: Int?
    let references: [FrozenLampBookVerseRange]
    let strongs: String?
    let url: String?
    let style: String?
    let source: String?
    let footnoteID: String?
    let pageNumber: String?
    let mediaID: String?
    let mediaType: String?

    enum CodingKeys: String, CodingKey {
        case startReference = "sv"
        case endReference = "ev"
        case references = "refs"
        case strongs, url, style, source
        case footnoteID = "footnoteId"
        case pageNumber = "pageNum"
        case mediaID = "mediaId"
        case mediaType
    }

    init(
        startReference: Int? = nil,
        endReference: Int? = nil,
        references: [FrozenLampBookVerseRange] = [],
        strongs: String? = nil,
        url: String? = nil,
        style: String? = nil,
        source: String? = nil,
        footnoteID: String? = nil,
        pageNumber: String? = nil,
        mediaID: String? = nil,
        mediaType: String? = nil
    ) {
        self.startReference = startReference
        self.endReference = endReference
        self.references = references
        self.strongs = strongs
        self.url = url
        self.style = style
        self.source = source
        self.footnoteID = footnoteID
        self.pageNumber = pageNumber
        self.mediaID = mediaID
        self.mediaType = mediaType
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        startReference = try container.decodeIfPresent(Int.self, forKey: .startReference)
        endReference = try container.decodeIfPresent(Int.self, forKey: .endReference)
        references = try container.decodeIfPresent([FrozenLampBookVerseRange].self, forKey: .references) ?? []
        strongs = try container.decodeIfPresent(String.self, forKey: .strongs)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        style = try container.decodeIfPresent(String.self, forKey: .style)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        footnoteID = try container.decodeIfPresent(String.self, forKey: .footnoteID)
        if let string = try? container.decodeIfPresent(String.self, forKey: .pageNumber) {
            pageNumber = string
        } else if let number = try? container.decode(Int.self, forKey: .pageNumber) {
            pageNumber = String(number)
        } else {
            pageNumber = nil
        }
        mediaID = try container.decodeIfPresent(String.self, forKey: .mediaID)
        mediaType = try container.decodeIfPresent(String.self, forKey: .mediaType)
    }
}

struct FrozenLampBookVerseRange: Codable, Equatable, Hashable, Sendable {
    let startReference: Int
    let endReference: Int?
    let label: String?

    enum CodingKeys: String, CodingKey {
        case startReference = "sv"
        case endReference = "ev"
        case label
    }

    init(startReference: Int, endReference: Int? = nil, label: String? = nil) {
        self.startReference = startReference
        self.endReference = endReference
        self.label = label
    }
}

struct FrozenLampBookAnnotation: Codable, Equatable, Hashable, Sendable {
    let type: String
    let start: Int
    let end: Int
    let text: String?
    let data: FrozenLampBookAnnotationData?

    init(
        type: String,
        start: Int,
        end: Int,
        text: String? = nil,
        data: FrozenLampBookAnnotationData? = nil
    ) {
        self.type = type
        self.start = start
        self.end = end
        self.text = text
        self.data = data
    }
}

struct FrozenLampBookFootnoteReference: Codable, Equatable, Hashable, Sendable {
    let id: String
    let offset: Int

    init(id: String, offset: Int) {
        self.id = id
        self.offset = offset
    }
}

struct FrozenLampBookAnnotatedText: Codable, Equatable, Hashable, Sendable {
    let text: String
    let annotations: [FrozenLampBookAnnotation]
    let footnoteReferences: [FrozenLampBookFootnoteReference]

    enum CodingKeys: String, CodingKey {
        case text, annotations
        case footnoteReferences = "footnote_refs"
    }

    init(
        text: String,
        annotations: [FrozenLampBookAnnotation] = [],
        footnoteReferences: [FrozenLampBookFootnoteReference] = []
    ) {
        self.text = text
        self.annotations = annotations
        self.footnoteReferences = footnoteReferences
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        annotations = try container.decodeIfPresent([FrozenLampBookAnnotation].self, forKey: .annotations) ?? []
        footnoteReferences = try container.decodeIfPresent(
            [FrozenLampBookFootnoteReference].self,
            forKey: .footnoteReferences
        ) ?? []
    }
}

enum FrozenLampBookTextValue: Codable, Equatable, Sendable {
    case plain(String)
    case annotated(FrozenLampBookAnnotatedText)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) {
            self = .plain(value)
        } else {
            self = .annotated(try container.decode(FrozenLampBookAnnotatedText.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .plain(let value): try container.encode(value)
        case .annotated(let value): try container.encode(value)
        }
    }

    var annotatedText: FrozenLampBookAnnotatedText {
        switch self {
        case .plain(let value): FrozenLampBookAnnotatedText(text: value)
        case .annotated(let value): value
        }
    }

    var text: String { annotatedText.text }
}

struct FrozenLampBookListItem: Codable, Equatable, Sendable {
    let content: FrozenLampBookAnnotatedText
    let children: [FrozenLampBookListItem]

    init(content: FrozenLampBookAnnotatedText, children: [FrozenLampBookListItem] = []) {
        self.content = content
        self.children = children
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        content = try container.decode(FrozenLampBookAnnotatedText.self, forKey: .content)
        children = try container.decodeIfPresent([FrozenLampBookListItem].self, forKey: .children) ?? []
    }

    private enum CodingKeys: String, CodingKey { case content, children }
}

struct FrozenLampBookTableCell: Codable, Equatable, Sendable {
    let content: FrozenLampBookAnnotatedText
    let column: Int
    let columnSpan: Int
    let rowSpan: Int
    let isHeader: Bool

    init(
        content: FrozenLampBookAnnotatedText,
        column: Int,
        columnSpan: Int = 1,
        rowSpan: Int = 1,
        isHeader: Bool = false
    ) {
        self.content = content
        self.column = column
        self.columnSpan = max(columnSpan, 1)
        self.rowSpan = max(rowSpan, 1)
        self.isHeader = isHeader
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        content = try container.decodeIfPresent(
            FrozenLampBookAnnotatedText.self,
            forKey: .content
        ) ?? FrozenLampBookAnnotatedText(text: "")
        column = try container.decodeIfPresent(Int.self, forKey: .column) ?? 0
        columnSpan = max(
            try container.decodeIfPresent(Int.self, forKey: .columnSpan) ?? 1,
            1
        )
        rowSpan = max(
            try container.decodeIfPresent(Int.self, forKey: .rowSpan) ?? 1,
            1
        )
        isHeader = try container.decodeIfPresent(Bool.self, forKey: .isHeader) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case content, column
        case columnSpan = "colSpan"
        case rowSpan
        case isHeader = "header"
    }
}

struct FrozenLampBookTableRow: Codable, Equatable, Sendable {
    let cells: [FrozenLampBookTableCell]

    init(cells: [FrozenLampBookTableCell]) {
        self.cells = cells
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cells = try container.decodeIfPresent(
            [FrozenLampBookTableCell].self,
            forKey: .cells
        ) ?? []
    }

    private enum CodingKeys: String, CodingKey { case cells }
}

struct FrozenLampBookContentBlock: Codable, Equatable, Sendable {
    let type: String
    let content: FrozenLampBookAnnotatedText?
    let level: Int?
    let listType: String?
    let items: [FrozenLampBookListItem]
    let mediaID: String?
    let caption: FrozenLampBookTextValue?
    let alignment: String?
    let showWaveform: Bool
    let autoplay: Bool
    let columnCount: Int?
    let rows: [FrozenLampBookTableRow]

    enum CodingKeys: String, CodingKey {
        case type, content, level, listType, items
        case mediaID = "mediaId"
        case caption, alignment, showWaveform, autoplay, columnCount, rows
    }

    init(
        type: String,
        content: FrozenLampBookAnnotatedText? = nil,
        level: Int? = nil,
        listType: String? = nil,
        items: [FrozenLampBookListItem] = [],
        mediaID: String? = nil,
        caption: FrozenLampBookTextValue? = nil,
        alignment: String? = nil,
        showWaveform: Bool = false,
        autoplay: Bool = false,
        columnCount: Int? = nil,
        rows: [FrozenLampBookTableRow] = []
    ) {
        self.type = type
        self.content = content
        self.level = level
        self.listType = listType
        self.items = items
        self.mediaID = mediaID
        self.caption = caption
        self.alignment = alignment
        self.showWaveform = showWaveform
        self.autoplay = autoplay
        self.columnCount = columnCount
        self.rows = rows
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        content = try container.decodeIfPresent(FrozenLampBookAnnotatedText.self, forKey: .content)
        level = try container.decodeIfPresent(Int.self, forKey: .level)
        listType = try container.decodeIfPresent(String.self, forKey: .listType)
        items = try container.decodeIfPresent([FrozenLampBookListItem].self, forKey: .items) ?? []
        mediaID = try container.decodeIfPresent(String.self, forKey: .mediaID)
        caption = try container.decodeIfPresent(FrozenLampBookTextValue.self, forKey: .caption)
        alignment = try container.decodeIfPresent(String.self, forKey: .alignment)
        showWaveform = try container.decodeIfPresent(Bool.self, forKey: .showWaveform) ?? false
        autoplay = try container.decodeIfPresent(Bool.self, forKey: .autoplay) ?? false
        columnCount = try container.decodeIfPresent(Int.self, forKey: .columnCount)
        rows = try container.decodeIfPresent([FrozenLampBookTableRow].self, forKey: .rows) ?? []
    }
}

struct FrozenLampBookFootnote: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let content: FrozenLampBookTextValue

    init(id: String, content: FrozenLampBookTextValue) {
        self.id = id
        self.content = content
    }
}

struct FrozenLampBookMedia: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let type: String
    let filename: String
    let mimeType: String
    let size: Int?
    let width: Int?
    let height: Int?
    let duration: Double?
    let waveform: [Double]
    let transcription: String?
    let alt: String?
    let created: Int?

    init(
        id: String,
        type: String,
        filename: String,
        mimeType: String,
        size: Int? = nil,
        width: Int? = nil,
        height: Int? = nil,
        duration: Double? = nil,
        waveform: [Double] = [],
        transcription: String? = nil,
        alt: String? = nil,
        created: Int? = nil
    ) {
        self.id = id
        self.type = type
        self.filename = filename
        self.mimeType = mimeType
        self.size = size
        self.width = width
        self.height = height
        self.duration = duration
        self.waveform = waveform
        self.transcription = transcription
        self.alt = alt
        self.created = created
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        type = try container.decode(String.self, forKey: .type)
        filename = try container.decode(String.self, forKey: .filename)
        mimeType = try container.decode(String.self, forKey: .mimeType)
        size = try container.decodeIfPresent(Int.self, forKey: .size)
        width = try container.decodeIfPresent(Int.self, forKey: .width)
        height = try container.decodeIfPresent(Int.self, forKey: .height)
        duration = try container.decodeIfPresent(Double.self, forKey: .duration)
        waveform = try container.decodeIfPresent([Double].self, forKey: .waveform) ?? []
        transcription = try container.decodeIfPresent(String.self, forKey: .transcription)
        alt = try container.decodeIfPresent(String.self, forKey: .alt)
        created = try container.decodeIfPresent(Int.self, forKey: .created)
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, filename, mimeType, size, width, height, duration
        case waveform, transcription, alt, created
    }
}
