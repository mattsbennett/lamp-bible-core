import Foundation

/// A slide arranged by its author: named frames on the slide, each holding
/// the blocks that name it, in place of the layout's own arrangement.
///
/// The slide still names an ordinary layout, which is what an app that does
/// not know composition draws, so an author chooses one that reads well
/// plain. Words stay blocks with their roles; only where they stand, and how
/// large, is the author's. Lamp still chooses their colour over a picture
/// and covers it as far as reading needs (record 0058).
///
/// Decoded leniently, so a later addition to the shape cannot stop a deck
/// opening: an unknown key is ignored and a malformed value reads as absent.
public struct LampPresentationComposition: Codable, Equatable, Sendable {
    public var frames: [LampPresentationFrame]

    public init(frames: [LampPresentationFrame] = []) {
        self.frames = frames
    }

    private enum CodingKeys: String, CodingKey {
        case frames
    }

    public init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        let list = try? container?.nestedUnkeyedContainer(forKey: .frames)
        var frames: [LampPresentationFrame] = []
        if var list {
            while !list.isAtEnd {
                // One frame that is not an object still takes its place, so
                // the validator's paths count as the file does.
                if let frame = try? list.decode(LampPresentationFrame.self) {
                    frames.append(frame)
                } else {
                    _ = try? list.decode(LampPresentationIgnoredValue.self)
                    frames.append(LampPresentationFrame())
                }
            }
        }
        self.frames = frames
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(frames, forKey: .frames)
    }

    /// The frames Lamp draws: named, the first of each name, and lying on the
    /// slide. The rest are reported by the validator and left out.
    public var drawnFrames: [LampPresentationFrame] {
        var seen = Set<String>()
        return frames.filter { frame in
            guard let name = frame.trimmedName, seen.insert(name).inserted else { return false }
            return frame.isDrawable
        }
    }

    /// How much larger than its frame's prose a title is set.
    public static let headingScale = 1.6
}

/// One place on a composed slide, as fractions of the slide from its top
/// left, so one composition serves widescreen and standard slides alike.
public struct LampPresentationFrame: Codable, Equatable, Sendable {
    /// What blocks give as their `frame` to be drawn here.
    public var name: String?
    public var x: Double?
    public var y: Double?
    public var width: Double?
    public var height: Double?
    /// `leading`, `center` or `trailing`, kept as written so an unknown one
    /// can be reported; see `drawnAlign`.
    public var align: String?
    /// `top`, `middle` or `bottom`, kept as written; see `drawnAnchor`.
    public var anchor: String?
    /// The frame's prose size in design units on the 900-high grid; see
    /// `drawnSize`.
    public var size: Double?
    // Readability (record 0068): the frame's ink, backing and rule.
    /// The words' colour: a theme colour's name or `#RRGGBB`, used only
    /// where it reads (`readabilityPreference(theme:)`). Absent, Lamp
    /// chooses.
    public var ink: String?
    /// What lies behind the words; see `LampPresentationFrameBacking`.
    /// Absent, the picture is covered as reading needs.
    public var backing: LampPresentationFrameBacking?
    /// A bar beside the words; absent, none.
    public var rule: LampPresentationFrameRule?
    // Type tokens (record 0066).
    /// How this frame sets its words, laid over the slide's and the deck's
    /// type; see `LampPresentationTypeTokens`. Absent means theirs.
    public var type: LampPresentationTypeTokens?
    /// Of `align`, `anchor`, `size`, `ink`, `backing`, `rule` and `type`,
    /// those given as something Lamp can't read, such as a number for an
    /// alignment: drawn as if absent, and kept only so the validator can say
    /// so. Never written back.
    public var unreadable: Set<String> = []

    public enum Align: String, CaseIterable, Sendable {
        case leading
        case center
        case trailing
    }

    public enum Anchor: String, CaseIterable, Sendable {
        case top
        case middle
        case bottom
    }

    public init(
        name: String? = nil,
        x: Double? = nil,
        y: Double? = nil,
        width: Double? = nil,
        height: Double? = nil,
        align: String? = nil,
        anchor: String? = nil,
        size: Double? = nil,
        ink: String? = nil,
        backing: LampPresentationFrameBacking? = nil,
        rule: LampPresentationFrameRule? = nil,
        type: LampPresentationTypeTokens? = nil
    ) {
        self.type = type // Type tokens (record 0066).
        self.name = name
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.align = align
        self.anchor = anchor
        self.size = size
        self.ink = ink
        self.backing = backing
        self.rule = rule
    }

    private enum CodingKeys: String, CodingKey {
        case name, x, y, width, height, align, anchor, size
        case ink, backing, rule
        case type
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unreadable = Set<String>()
        /// Whether `key` holds something other than null.
        func given(_ key: CodingKeys) -> Bool {
            container.contains(key) && (try? container.decodeNil(forKey: key)) != true
        }
        func number(_ key: CodingKeys) -> Double? {
            // A true or false is not a number, though JSON would hand it to
            // a Double as one.
            let value = (try? container.decode(Bool.self, forKey: key)) != nil
                ? nil
                : (try? container.decodeIfPresent(Double.self, forKey: key)) ?? nil
            if value == nil, given(key) { unreadable.insert(key.stringValue) }
            return value
        }
        func text(_ key: CodingKeys) -> String? {
            let value = (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil
            if value == nil, given(key) { unreadable.insert(key.stringValue) }
            return value
        }
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? nil
        x = number(.x)
        y = number(.y)
        width = number(.width)
        height = number(.height)
        align = text(.align)
        anchor = text(.anchor)
        size = number(.size)
        ink = text(.ink)
        backing = container.lampLenientObject(LampPresentationFrameBacking.self, .backing, unreadable: &unreadable)
        rule = container.lampLenientObject(LampPresentationFrameRule.self, .rule, unreadable: &unreadable)
        // Type tokens (record 0066): a type that isn't an object reads as none.
        if given(.type) {
            type = try? container.decode(LampPresentationTypeTokens.self, forKey: .type)
            if type == nil { unreadable.insert("type") }
        }
        // Only these are drawn as if absent; a name or a place that can't be
        // read is an error of its own.
        self.unreadable = unreadable.intersection(["align", "anchor", "size", "ink", "backing", "rule", "type"])
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(x, forKey: .x)
        try container.encodeIfPresent(y, forKey: .y)
        try container.encodeIfPresent(width, forKey: .width)
        try container.encodeIfPresent(height, forKey: .height)
        try container.encodeIfPresent(align, forKey: .align)
        try container.encodeIfPresent(anchor, forKey: .anchor)
        try container.encodeIfPresent(size, forKey: .size)
        try container.encodeIfPresent(ink, forKey: .ink)
        try container.encodeIfPresent(backing, forKey: .backing)
        try container.encodeIfPresent(rule, forKey: .rule)
        try container.encodeIfPresent(type, forKey: .type) // Type tokens (record 0066).
    }

    public var trimmedName: String? {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Each of x, y, width and height given, from 0 to 1, width and height
    /// above 0.
    public var hasValidGeometry: Bool {
        guard let x, let y, let width, let height else { return false }
        return (0...1).contains(x) && (0...1).contains(y)
            && width > 0 && width <= 1 && height > 0 && height <= 1
    }

    /// Lying wholly on the slide, give or take rounding at its far edges:
    /// starting inside it, so one at its very edge doesn't stand in for a
    /// composition while drawing nothing.
    public var liesOnSlide: Bool {
        guard hasValidGeometry, let x, let y, let width, let height else { return false }
        return x < 1 && y < 1 && x + width <= 1 + Self.tolerance && y + height <= 1 + Self.tolerance
    }

    public var isDrawable: Bool { trimmedName != nil && liesOnSlide }

    /// How far past the slide's edge a frame may run, for fractions an author
    /// rounded.
    public static let tolerance = 0.000_1

    public var drawnAlign: Align { align.flatMap(Align.init(rawValue:)) ?? .leading }
    public var drawnAnchor: Anchor { anchor.flatMap(Anchor.init(rawValue:)) ?? .top }

    public static let defaultSize = 48.0
    public static let sizes: ClosedRange<Double> = 14...160

    /// The size the frame's prose starts from, before stepping down to fit.
    public var drawnSize: Double {
        guard let size, size.isFinite else { return Self.defaultSize }
        return min(max(size, Self.sizes.lowerBound), Self.sizes.upperBound)
    }

    /// Every size the frame's prose may be set at, largest first: its own
    /// size, then smaller by an eighth at a time to the smallest Lamp sets.
    public var steppedSizes: [Double] {
        var sizes: [Double] = []
        var size = drawnSize
        while size > Self.sizes.lowerBound {
            sizes.append(size)
            size *= 0.88
        }
        sizes.append(Self.sizes.lowerBound)
        return sizes
    }
}

/// A block's `frame`, decoded so that something other than a name reads as
/// none rather than stopping the deck opening, and remembered as unreadable
/// so the validator can say so (record 0058).
@propertyWrapper
public struct LampPresentationFrameName: Codable, Equatable, Sendable {
    /// Set anew, it is a name or none, never unreadable.
    public var wrappedValue: String? {
        didSet { isUnreadable = false }
    }
    /// Whether the deck gave something other than a name here.
    public var isUnreadable: Bool

    public init(wrappedValue: String?) {
        self.wrappedValue = wrappedValue
        isUnreadable = false
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            wrappedValue = nil
            isUnreadable = false
        } else if let name = try? container.decode(String.self) {
            wrappedValue = name
            isUnreadable = false
        } else {
            wrappedValue = nil
            isUnreadable = true
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }

    public var projectedValue: Self { self }
}

extension KeyedDecodingContainer {
    /// An absent `frame` is no frame, not a missing key.
    public func decode(
        _ type: LampPresentationFrameName.Type, forKey key: Key
    ) throws -> LampPresentationFrameName {
        try decodeIfPresent(type, forKey: key) ?? .init(wrappedValue: nil)
    }
}

extension KeyedEncodingContainer {
    /// No frame is written as no key, as every other optional is.
    public mutating func encode(_ value: LampPresentationFrameName, forKey key: Key) throws {
        try encodeIfPresent(value.wrappedValue, forKey: key)
    }
}

/// Anything at all, decoded only to step past it.
struct LampPresentationIgnoredValue: Decodable {
    init(from decoder: Decoder) throws {}
}

/// What a composed slide draws, and what it leaves out.
public struct LampPresentationComposedPlan: Equatable, Sendable {
    public struct Placed: Equatable, Sendable, Identifiable {
        public var frame: LampPresentationFrame
        /// The frame's blocks, in the order the slide lists them.
        public var blocks: [LampPresentationBlock]
        /// The slide's layout, by which a block's quotation marks are drawn.
        public var layout: LampPresentationSlideLayout
        /// The form of the layout the slide draws: on a `word` slide its
        /// title is a Hebrew or Greek word, set as it is spelled, whatever
        /// the type (record 0066).
        public var variant: LampPresentationSlideVariant

        public var id: String { frame.trimmedName ?? "" }

        /// Whether `block` is a word slide's word, which no heading's case
        /// or spacing reaches.
        public func isWord(_ block: LampPresentationBlock) -> Bool {
            variant == .word && block.kind == .title
        }

        public init(
            frame: LampPresentationFrame, blocks: [LampPresentationBlock], layout: LampPresentationSlideLayout = .blank,
            variant: LampPresentationSlideVariant = .none
        ) {
            self.frame = frame
            self.blocks = blocks
            self.layout = layout
            self.variant = variant
        }
    }

    /// Every drawn frame, in the order the composition lists them, empty
    /// ones included.
    public var frames: [Placed]
    /// The picture behind the slide.
    public var background: LampPresentationBlock?
    /// A caption that names no frame, kept as the credit of the picture
    /// behind the slide.
    public var credit: LampPresentationBlock?
    /// Blocks a composed slide does not draw: a chart, a picture beside the
    /// words, a second picture behind them.
    public var ignored: [LampPresentationBlock]
    /// Blocks naming a frame the slide does not draw, which joined another.
    public var strays: [LampPresentationBlock]

    /// Everything that reaches the slide.
    public var drawn: [LampPresentationBlock] {
        (background.map { [$0] } ?? []) + frames.flatMap(\.blocks) + (credit.map { [$0] } ?? [])
    }

    /// The blocks of the frame named `name`.
    public func blocks(in name: String) -> [LampPresentationBlock] {
        frames.first { $0.id == name }?.blocks ?? []
    }
}

extension LampPresentationBlockKind {
    /// Words, which a composed slide places in its frames.
    public var isFramed: Bool {
        switch self {
        case .title, .subtitle, .body, .scripture, .quotation, .citation, .caption: true
        case .image, .chart: false
        }
    }
}

extension LampPresentationSlide {
    /// How this slide's composition places its blocks, or nil where it has
    /// no frame Lamp draws, which leaves the slide to its layout.
    public var composedPlan: LampPresentationComposedPlan? {
        guard let composition else { return nil }
        let frames = composition.drawnFrames
        guard !frames.isEmpty else { return nil }
        let plan = self.plan
        let names = frames.compactMap(\.trimmedName)
        // A caption credits the picture its layout gives it to. Where that is
        // a picture or chart beside the words, the caption is that one's, and
        // goes with it; it never becomes the credit of another picture.
        let besideCaption = plan.image != nil ? plan.caption?.id : nil
        var placed = Dictionary(uniqueKeysWithValues: names.map { ($0, [LampPresentationBlock]()) })
        var credit: LampPresentationBlock?
        var ignored: [LampPresentationBlock] = []
        var strays: [LampPresentationBlock] = []
        var previous: String?
        for block in blocks {
            if block.isBackground {
                if block.id != plan.background?.id { ignored.append(block) }
                continue
            }
            guard block.kind.isFramed else {
                ignored.append(block)
                continue
            }
            guard !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let named = block.frame?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let named, placed[named] != nil {
                placed[named, default: []].append(block)
                previous = named
                continue
            }
            if named == nil, block.id == besideCaption {
                ignored.append(block)
                continue
            }
            // A credit under the picture behind the slide stays at its foot.
            if named == nil, block.kind == .caption, plan.background != nil, plan.image == nil, credit == nil {
                credit = block
                continue
            }
            if named != nil { strays.append(block) }
            let home = previous ?? names[0]
            placed[home, default: []].append(block)
            previous = home
        }
        return LampPresentationComposedPlan(
            frames: frames.map {
                .init(frame: $0, blocks: placed[$0.trimmedName ?? ""] ?? [], layout: layout, variant: drawnVariant)
            },
            background: plan.background,
            credit: credit,
            ignored: ignored,
            strays: strays
        )
    }
}

/// What a slide draws, asked in one place: whether it is arranged in frames
/// or laid out, for every tool that adds to it, replaces what is on it or
/// sends it on, so none chooses between the two plans for itself (record
/// 0058).
extension LampPresentationSlide {
    /// The picture drawn behind the slide.
    public var pictureBehind: LampPresentationBlock? { plan.background }

    /// The picture or chart drawn beside the words: none on an arranged
    /// slide, which draws words in its frames and one picture behind them.
    public var pictureBeside: LampPresentationBlock? { composedPlan == nil ? plan.image : nil }

    /// Whether this slide draws a picture beside its words at all: never
    /// arranged, and laid out only where its layout frames one.
    public var drawsPictureBeside: Bool {
        guard composedPlan == nil else { return false }
        let picture = LampPresentationBlock(kind: .image)
        return !LampPresentationSlide(layout: layout, blocks: [picture]).plan.ignored.contains { $0.id == picture.id }
    }

    /// The blocks this slide carries and doesn't draw.
    public var undrawn: [LampPresentationBlock] { composedPlan?.ignored ?? plan.ignored }

    /// Whether this slide draws `block`, one of its own.
    public func draws(_ block: LampPresentationBlock) -> Bool {
        !undrawn.contains { $0.id == block.id }
    }

    /// Whether this slide would draw `block` if it were added to it.
    public func wouldDraw(_ block: LampPresentationBlock) -> Bool {
        var probe = self
        probe.blocks.append(block)
        return probe.draws(block)
    }

    /// The caption crediting the picture `blockID`: the caption the layout
    /// gives that picture, which on an arranged slide is the credit of the
    /// picture behind it alone.
    public func credit(of blockID: String) -> LampPresentationBlock? {
        if let composed = composedPlan {
            return composed.background?.id == blockID ? composed.credit : nil
        }
        let plan = self.plan
        let credited = plan.image?.id ?? plan.background?.id
        return credited == blockID ? plan.caption : nil
    }

    /// This slide with its arrangement taken away: no composition, and no
    /// block naming a frame. Its layout draws it again.
    public func removingArrangement() -> Self {
        var slide = self
        slide.composition = nil
        for index in slide.blocks.indices { slide.blocks[index].removeFrame() }
        return slide
    }

    /// This slide as a Lamp that draws only layouts is sent it: with nothing
    /// the arrangement leaves out and no arrangement, so its layout draws
    /// what the arranged slide does, picture and clip included. A slide not
    /// arranged is sent as it is.
    public var layoutProjection: Self {
        guard let composed = composedPlan else { return self }
        var slide = removingArrangement()
        // What the arranged slide draws, in the order it draws it: frame by
        // frame, so each passage keeps the citation its frame pairs it with
        // once the frames are gone. A caption in a frame is words there, and
        // goes as words; the credit of the picture behind is the only caption.
        // A layout closes a passage only at a citation, so what a frame holds
        // after its last citation would be lent to the next frame's. Those
        // blocks go last, every frame's in turn, where no citation follows.
        // Only a title stands apart from the passages: a layout may group a
        // subtitle with them, and a framed caption goes as body.
        // Two columns are set apart by their headings, not their citations,
        // so there a block moved would move under another heading.
        var cited: [LampPresentationBlock] = []
        var trailing: [LampPresentationBlock] = []
        for placed in composed.frames {
            let blocks = placed.blocks
            let end = slide.layout == .twoColumn
                ? blocks.endIndex
                : (blocks.lastIndex { $0.kind == .citation }.map { $0 + 1 } ?? blocks.startIndex)
            cited += blocks[..<end]
            for block in blocks[end...] {
                if block.kind == .title { cited.append(block) } else { trailing.append(block) }
            }
        }
        var words = (cited + trailing).map { block -> LampPresentationBlock in
            var block = block
            block.removeFrame()
            if block.kind == .caption { block.kind = .body }
            return block
        }
        if let background = composed.background { words.insert(background, at: 0) }
        if let credit = composed.credit {
            var credit = credit
            credit.removeFrame()
            words.append(credit)
        }
        slide.blocks = words
        // Where the layout would leave words out that the frames draw (a
        // title slide draws one line under its heading), the projection is
        // drawn freely ordered, as a blank slide draws every passage, so a
        // remote shows all the room sees.
        if slide.plan.ignored.contains(where: \.kind.isFramed) {
            slide.layout = .blank
            slide.variant = nil
        }
        // A figure in a frame is drawn as its lines, so the layout is given
        // them as lines too, not a timeline to zoom or a map to draw.
        for index in slide.blocks.indices where slide.blocks[index].figure != nil {
            slide.blocks[index].figure = nil
            slide.blocks[index].zoom = nil
            slide.blocks[index].map = nil
        }
        return slide
    }
}
