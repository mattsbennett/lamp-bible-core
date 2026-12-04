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
        if var list = try? container?.nestedUnkeyedContainer(forKey: .frames) {
            frames = Self.frames(in: &list)
        } else {
            frames = []
        }
    }

    /// The frames in `list`, each read leniently. One frame that is not an
    /// object still takes its place, so the validator's paths count as the
    /// file does.
    static func frames(in list: inout UnkeyedDecodingContainer) -> [LampPresentationFrame] {
        var frames: [LampPresentationFrame] = []
        while !list.isAtEnd {
            if let frame = try? list.decode(LampPresentationFrame.self) {
                frames.append(frame)
            } else {
                _ = try? list.decode(LampPresentationIgnoredValue.self)
                frames.append(LampPresentationFrame())
            }
        }
        return frames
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
    // Readability (record 0071): the frame's ink, backing and rule.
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
    /// The name of the frames this one is sized with (record 0142): drawn
    /// frames with words, and no picture or chart, giving the same name
    /// share one step down their sizes, so a table's cells read as one
    /// size. Matched exactly, with nothing trimmed; empty is none. Written
    /// by a design's kit. See `drawnSizeWith`.
    public var sizeWith: String?
    /// Of `align`, `anchor`, `size`, `ink`, `backing`, `rule`, `type` and
    /// `sizeWith`, those given as something Lamp can't read, such as a number for an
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
        type: LampPresentationTypeTokens? = nil,
        sizeWith: String? = nil
    ) {
        self.type = type // Type tokens (record 0066).
        self.sizeWith = sizeWith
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
        case sizeWith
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
        // Frames sized together (record 0142): a name that isn't text draws
        // the frame alone.
        sizeWith = text(.sizeWith)
        // Only these are drawn as if absent; a name or a place that can't be
        // read is an error of its own.
        self.unreadable = unreadable.intersection(["align", "anchor", "size", "ink", "backing", "rule", "type", "sizeWith"])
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
        try container.encodeIfPresent(sizeWith, forKey: .sizeWith)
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

    /// The name this frame is sized with, as given; nil where none is, or
    /// it is empty (record 0142).
    public var drawnSizeWith: String? { sizeWith?.isEmpty == false ? sizeWith : nil }

    public var drawnAlign: Align { align.flatMap(Align.init(rawValue:)) ?? .leading }
    public var drawnAnchor: Anchor { anchor.flatMap(Anchor.init(rawValue:)) ?? .top }

    public static let defaultSize = 48.0
    public static let sizes: ClosedRange<Double> = 14...160

    /// The size the frame's prose starts from, before stepping down to fit.
    public var drawnSize: Double {
        guard let size, size.isFinite else { return Self.defaultSize }
        return min(max(size, Self.sizes.lowerBound), Self.sizes.upperBound)
    }

    /// Whether this frame and `other` share any area; frames that only
    /// touch don't. Edges within `tolerance` of each other touch: fractions
    /// such as 0.1 and 0.2 add to 0.30000000000000004, which would have a
    /// frame at x 0.1, 0.2 wide, overlap one at 0.3 (Codex). The tolerance
    /// is the one a frame's far edge already has past the slide, a tenth of
    /// a design unit or less on either grid, so a frame over another by a
    /// whole unit still overlaps it.
    public func overlaps(_ other: LampPresentationFrame) -> Bool {
        guard let ax = x, let ay = y, let aw = width, let ah = height,
              let bx = other.x, let by = other.y, let bw = other.width, let bh = other.height else { return false }
        let t = Self.tolerance
        return ax < bx + bw - t && bx < ax + aw - t && ay < by + bh - t && by < ay + ah - t
    }

    /// This frame grown on every side by as far as its rule can reach past
    /// its words (`LampPresentationFrameRule.reach`); itself where it has no
    /// rule. Taken across on the 1,200-unit width of a standard slide, the
    /// narrower, so it holds at either ratio, and down on the 900-unit
    /// height (record 0080).
    public var withRuleReach: LampPresentationFrame {
        guard let rule, let x, let y, let width, let height else { return self }
        let across = rule.reach / 1_200
        let down = rule.reach / 900
        var grown = self
        grown.x = x - across
        grown.y = y - down
        grown.width = width + 2 * across
        grown.height = height + 2 * down
        return grown
    }

    /// The design units across a slide of `aspectRatio`, on which the canvas
    /// lays out its frames: 1,600 widescreen, 1,200 standard, each 900 high.
    public static func gridWidth(of aspectRatio: LampPresentationAspectRatio) -> Double {
        aspectRatio == .widescreen ? 1_600 : 1_200
    }

    /// The least room a frame holding a chart should give it, as fractions
    /// of the slide (record 0094): about the side slot of a standard
    /// slide's layout across, and the title-and-body layout's chart slot
    /// down, 574 of the slide's 900 rows, the lowest a layout gives one. A
    /// chart's type is set in design units for that room, so a smaller
    /// frame crowds it.
    public static let leastChartSize = (width: 0.36, height: 574.0 / 900)

    /// `leastChartSize`'s height as said to an author, to two places.
    public static var leastChartHeightSaid: Double { (leastChartSize.height * 100).rounded() / 100 }

    /// How far, in design units, a frame's room for a chart may fall short
    /// of `leastChartSize` and still be that room: what floating point
    /// takes from a sum of fractions (0.41 of 1,200 less 60 is
    /// 431.99999999999994, not 432; Codex, round 2 on item 8's step 4). The
    /// canvas's fit report and `givesAChartItsRoom` both allow it, so the
    /// validator, Studio and `render_deck` agree at the edge.
    public static let chartRoomSlack = 0.001

    /// Whether this frame, holding a chart, gives it at least the room a
    /// layout gives one (`leastChartSize`) inside its padding as drawn: on
    /// its plate over a picture behind the slide (`standingAChart`), else as
    /// written, measured on the grid of a deck of `aspectRatio`, as the
    /// canvas lays it out (record 0094). The validator warns of a frame
    /// that doesn't, and Studio offers a chart no frame that doesn't.
    public func givesAChartItsRoom(overAPicture: Bool, aspectRatio: LampPresentationAspectRatio) -> Bool {
        let least = Self.leastChartSize
        let drawn = overAPicture ? standingAChart : self
        let grid = Self.gridWidth(of: aspectRatio)
        let inset = drawn.wordsInset(onGrid: grid)
        let slack = Self.chartRoomSlack
        return !((width ?? 0) * grid - 2 * inset + slack < least.width * grid
            || (height ?? 0) * 900 - 2 * inset + slack < least.height * 900)
    }

    /// This frame as it is drawn holding a chart over a picture behind the
    /// slide (record 0094): on a solid plate filling it, in its backing's
    /// colour, else the theme's background, so the picture never chooses
    /// it. Its padding and radius are kept, except where the frame has a
    /// rule: then the padding is at least the rule's reach, and the radius
    /// no more than the padding leaves past it, so the rule and the ring it
    /// is judged over lie on the plate whatever the caption's width,
    /// alignment, overflow or direction (`ruleHeld(by:reach:)`). A form,
    /// fit or opacity it names is not read; the validator says both. A
    /// padding, radius or colour given as something Lamp can't read stays
    /// said to be (Codex, round 6), so a colour rejected is told from one
    /// left out.
    public var standingAChart: LampPresentationFrame {
        var frame = self
        let held = rule.map { Self.ruleHeld(by: backing, reach: $0.reach) }
        var standing = LampPresentationFrameBacking(
            form: LampPresentationFrameBacking.Form.plate.rawValue,
            fit: LampPresentationFrameBacking.Fit.frame.rawValue,
            padding: held?.padding ?? backing?.padding, radius: held?.radius ?? backing?.radius,
            color: backing?.color ?? "background", opacity: 1
        )
        standing.unreadable = (backing?.unreadable ?? []).intersection(["padding", "radius", "color"])
        frame.backing = standing
        return frame
    }

    /// The padding and radius a plate filling its frame is drawn with so it
    /// holds a rule reaching `reach` past the words (record 0094, after
    /// Codex's fifth to seventh rounds): the padding at least the reach, so
    /// the ring past words clipped to the room inside the padding lies on
    /// the plate, and the radius cut to what the padding leaves past the
    /// ring, so no rounded corner leaves it over what lies behind. The
    /// padding stays within `paddings`, a rule reaching at most 48; the
    /// plate never runs past its frame (record 0071).
    public static func ruleHeld(
        by backing: LampPresentationFrameBacking?, reach: Double
    ) -> (padding: Double, radius: Double) {
        let drawn = backing?.drawnPadding ?? LampPresentationFrameBacking.defaultPadding
        let padding = max(drawn, reach)
        // As the canvas draws a radius: within the padding.
        let radius = min(backing?.drawnRadius ?? LampPresentationFrameBacking.defaultRadius, drawn)
        return (padding, max(min(radius, padding - reach), 0))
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
        /// The frame's words, in the order the slide lists them.
        public var blocks: [LampPresentationBlock]
        /// The picture or chart the frame holds: the one the slide's layout
        /// draws beside its words, drawn above the frame's words, which are
        /// then its caption alone (records 0080 and 0094). A picture is
        /// drawn whole, and plays its video or clip as the layout's would
        /// (0069, amended); a chart over a picture behind the slide stands
        /// on a solid plate filling the frame (`frame`'s backing).
        public var picture: LampPresentationBlock?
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
            variant: LampPresentationSlideVariant = .none, picture: LampPresentationBlock? = nil
        ) {
            self.frame = frame
            self.blocks = blocks
            self.layout = layout
            self.variant = variant
            self.picture = picture
        }

        /// What the frame draws: its picture, then its words.
        public var drawn: [LampPresentationBlock] { (picture.map { [$0] } ?? []) + blocks }
    }

    /// Why a picture or chart a composed slide carries is not drawn
    /// (record 0080). A frame holds only the picture or chart the layout
    /// draws beside the words, where nothing else on the slide can lie over
    /// it.
    public enum Refusal: Equatable, Sendable {
        /// It names no frame, so nothing holds it.
        case unframed
        /// It names a frame the slide doesn't draw.
        case undrawnFrame(String)
        /// Its frame would hold other words than the picture's caption: a
        /// block naming it, or one with no other frame to join.
        case wordsInFrame(String)
        /// Its frame shares area with the drawn frame named.
        case overlaps(String)
        /// The rule of the drawn frame named can reach into its frame.
        case withinRuleReach(String)
        /// Its frame's own rule, beside or above the caption, can reach
        /// into the drawn frame named.
        case ruleReaches(String)
        /// Its layout draws another picture or chart beside the words, the
        /// only one a frame can hold.
        case notBeside
        /// Its layout draws no picture beside the words, so it has no
        /// picture for a frame to hold.
        case noSideSlot

        /// Why, as a clause, and what to do, as a sentence after it: what
        /// both validators and `render_deck` say.
        public var reason: String {
            switch self {
            case .unframed:
                "it names no frame. Give it a frame of its own to hold it beside the words, or move it to "
                    + "another slide"
            case .undrawnFrame(let name):
                "the slide draws no frame named '\(name)'. Name a frame the slide draws, one of its own"
            case .wordsInFrame(let name):
                "frame '\(name)' would hold words other than its caption. A frame holding a picture or "
                    + "chart holds only it and its caption; name another frame for the words, or give it a frame "
                    + "of its own"
            case .overlaps(let name):
                "its frame overlaps frame '\(name)'. Keep a frame holding a picture or chart clear of the others"
            case .withinRuleReach(let name):
                "frame '\(name)''s rule can reach into its frame. Keep a frame holding a picture or chart "
                    + "clear of a rule by the rule's weight and \(Int(2 * LampPresentationFrameRule.gap)) design units"
            case .ruleReaches(let name):
                "its frame's rule can reach into frame '\(name)'. Keep a frame holding a picture or chart, with "
                    + "its rule, clear of the others by the rule's weight and \(Int(2 * LampPresentationFrameRule.gap)) design units, "
                    + "or take its rule away"
            case .notBeside:
                "a frame holds only the picture or chart the slide's layout draws beside its words, and this "
                    + "is not it. Move it to another slide"
            case .noSideSlot:
                "a frame holds only the picture or chart the slide's layout draws beside its words, and this "
                    + "layout draws none. Choose a layout that does, such as title-and-body, or move it to another slide"
            }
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
    /// The caption of the picture or chart a frame holds, wherever it is drawn: in
    /// that frame, or in another it names. Its layout's caption, it is no
    /// step of a reveal (record 0080).
    public var pictureCaption: LampPresentationBlock?
    /// Blocks a composed slide does not draw: a picture or chart beside the
    /// words that no frame holds, a second picture behind them.
    public var ignored: [LampPresentationBlock]
    /// Why each picture or chart in `ignored`, by its id, is not drawn; a
    /// second picture behind the slide has none.
    public var refusals: [String: Refusal] = [:]
    /// Blocks naming a frame the slide does not draw, which joined another.
    public var strays: [LampPresentationBlock]
    /// The ids of the blocks the slide's stored layout draws, so removing
    /// the composition is suggested only for a block it would bring back.
    public var layoutDrawn: Set<String> = []

    /// Everything that reaches the slide.
    public var drawn: [LampPresentationBlock] {
        (background.map { [$0] } ?? []) + frames.flatMap(\.drawn) + (credit.map { [$0] } ?? [])
    }

    /// The picture or chart a frame holds, if one does.
    public var heldPicture: LampPresentationBlock? { frames.lazy.compactMap(\.picture).first }

    /// What is said of `block`, one this slide carries and doesn't draw:
    /// what a composed slide draws, and why this isn't drawn where it is a
    /// picture or chart (record 0080). Both validators and `render_deck`
    /// say it.
    public func undrawnMessage(for block: LampPresentationBlock) -> String {
        let draws = "A composed slide draws words in its frames, one picture behind them, and the picture or "
            + "chart its layout draws beside the words where a frame holds it"
        // Removing the composition is suggested only where the stored
        // layout would draw the block (Codex): a title or two-column slide
        // draws no chart either.
        let removal = layoutDrawn.contains(block.id)
            ? ", or remove the slide's composition, whose layout draws it" : ""
        if let refusal = refusals[block.id] {
            return "\(draws). This \(block.kind.rawValue) is not drawn: \(refusal.reason)\(removal)."
        }
        return "\(draws); this \(block.kind.rawValue) is not drawn. Move it to another slide\(removal)."
    }

    /// The blocks of the frame named `name`.
    public func blocks(in name: String) -> [LampPresentationBlock] {
        frames.first { $0.id == name }?.blocks ?? []
    }

    /// The frames sized together (record 0142), each group by the ids of
    /// its frames in the order the composition lists them, the groups in
    /// the order their first frame comes: drawn frames with words, holding
    /// no picture or chart, giving the same `sizeWith`, two or more. A
    /// frame holding a picture or chart sizes alone, as one whose name no
    /// other such frame gives does; one with no words has nothing to size.
    public var sizeGroups: [[String]] {
        // Keyed by the name's bytes, so two spellings Swift holds equal,
        // `é` composed and decomposed, name two groups (Codex, round 2).
        var order: [[UInt8]] = []
        var members: [[UInt8]: [String]] = [:]
        for placed in frames where placed.picture == nil && !placed.blocks.isEmpty {
            guard let name = placed.frame.drawnSizeWith.map({ Array($0.utf8) }) else { continue }
            if members[name] == nil { order.append(name) }
            members[name, default: []].append(placed.id)
        }
        return order.compactMap { name in members[name].flatMap { $0.count > 1 ? $0 : nil } }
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
        // No frame drawn, no layout's plan built.
        guard let frames = composition?.drawnFrames, !frames.isEmpty else { return nil }
        return composedPlan(over: plan, frames: frames)
    }

    /// `composedPlan`, `plan` being this slide's `plan`, asked by a caller
    /// that needs it too. Asked in turn rather than from inside this
    /// function, the layout's plan and the placing are each as deep as
    /// itself, not their sum, and each is built once for a caller that
    /// needs both (record 0145). `frames`, where given, is the
    /// composition's `drawnFrames`, found once by the caller (Codex, round
    /// 1 on record 0145).
    @inline(never)
    func composedPlan(
        over plan: LampPresentationSlidePlan, frames given: [LampPresentationFrame]? = nil
    ) -> LampPresentationComposedPlan? {
        guard let frames = given ?? composition?.drawnFrames, !frames.isEmpty else { return nil }
        let names = frames.compactMap(\.trimmedName)
        // A caption credits the picture its layout gives it to. Where that is
        // a picture or chart beside the words, the caption is that one's, and
        // goes with it; it never becomes the credit of another picture.
        let besideCaption = plan.image != nil ? plan.caption?.id : nil

        /// Where the blocks go, with `holding` the frame that holds the
        /// layout's picture beside the words, if one may; nil where words
        /// would then stand in that frame beside its caption.
        func place(holding: String?) -> (
            placed: [String: [LampPresentationBlock]], credit: LampPresentationBlock?,
            ignored: [LampPresentationBlock], strays: [LampPresentationBlock], caption: LampPresentationBlock?
        )? {
            var placed = Dictionary(uniqueKeysWithValues: names.map { ($0, [LampPresentationBlock]()) })
            var credit: LampPresentationBlock?
            var caption: LampPresentationBlock?
            var ignored: [LampPresentationBlock] = []
            var strays: [LampPresentationBlock] = []
            var previous: String?
            // Words that join another frame never join the picture's.
            let others = names.filter { $0 != holding }
            for block in blocks {
                if block.isBackground {
                    if block.id != plan.background?.id { ignored.append(block) }
                    continue
                }
                guard block.kind.isFramed else {
                    if holding == nil || block.id != plan.image?.id { ignored.append(block) }
                    continue
                }
                guard !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let named = block.frame?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let holding, block.id == besideCaption {
                    // The held picture's caption goes under it, unless it
                    // names another frame the slide draws, where it is
                    // still the picture's caption.
                    caption = block
                    if let named, named != holding, placed[named] != nil {
                        placed[named, default: []].append(block)
                        previous = named
                    } else {
                        if let named, placed[named] == nil { strays.append(block) }
                        placed[holding, default: []].append(block)
                    }
                    continue
                }
                if let named, placed[named] != nil {
                    // Only its caption stands with a held picture.
                    if named == holding { return nil }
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
                guard let home = previous ?? others.first else { return nil }
                placed[home, default: []].append(block)
                previous = home
            }
            return (placed, credit, ignored, strays, caption)
        }

        // The frame that holds the picture beside the words, where one may,
        // and why each picture or chart that isn't held is not.
        var refusals: [String: LampPresentationComposedPlan.Refusal] = [:]
        var holding: String?
        for block in blocks where !block.isBackground && !block.kind.isFramed {
            let named = block.frame?.trimmingCharacters(in: .whitespacesAndNewlines)
            if block.id != plan.image?.id {
                refusals[block.id] = plan.image == nil ? .noSideSlot : .notBeside
            } else if named == nil || named?.isEmpty == true {
                refusals[block.id] = .unframed
            } else if let named, let frame = frames.first(where: { $0.trimmedName == named }) {
                let rest = frames.filter { $0.trimmedName != named }
                // A picture that plays a video or clip is held as a still
                // one is, and plays where it is drawn (0069, amended).
                if let other = rest.first(where: { frame.overlaps($0) }) {
                    refusals[block.id] = .overlaps(other.trimmedName ?? "")
                } else {
                    holding = named
                }
            } else if let named {
                refusals[block.id] = .undrawnFrame(named)
            }
        }
        var placing = place(holding: holding)
        if placing == nil, let holding, let image = plan.image {
            refusals[image.id] = .wordsInFrame(holding)
        }
        // A rule is drawn only beside words, so its reach counts only where
        // its frame draws some, as the blocks are placed with the picture
        // held: another frame's rule reaching into the picture's frame, or
        // the picture's own, by its caption, reaching another frame, where
        // it would be judged off what lies there (record 0080).
        if let placed = placing?.placed, let holding, let image = plan.image,
           let frame = frames.first(where: { $0.trimmedName == holding }) {
            let rest = frames.filter { $0.trimmedName != holding }
            func drawsWords(_ frame: LampPresentationFrame) -> Bool { !(placed[frame.trimmedName ?? ""] ?? []).isEmpty }
            if let other = rest.first(where: { drawsWords($0) && frame.overlaps($0.withRuleReach) }) {
                refusals[image.id] = .withinRuleReach(other.trimmedName ?? "")
                placing = nil
            } else if drawsWords(frame), let other = rest.first(where: { frame.withRuleReach.overlaps($0) }) {
                refusals[image.id] = .ruleReaches(other.trimmedName ?? "")
                placing = nil
            }
        }
        let held = placing == nil ? nil : holding
        if placing == nil { placing = place(holding: nil) }
        guard let result = placing else { return nil }
        return LampPresentationComposedPlan(
            frames: frames.map { frame in
                let name = frame.trimmedName ?? ""
                let picture = held == name ? plan.image : nil
                return .init(
                    frame: picture?.kind == .chart && plan.background != nil ? frame.standingAChart : frame,
                    blocks: result.placed[name] ?? [], layout: layout, variant: drawnVariant, picture: picture
                )
            },
            background: plan.background,
            credit: result.credit,
            pictureCaption: result.caption,
            ignored: result.ignored,
            // Kept for what isn't drawn, found by a set of their ids, so
            // the plan stays linear in the blocks (Codex).
            refusals: { let ignored = Set(result.ignored.map(\.id)); return refusals.filter { ignored.contains($0.key) } }(),
            strays: result.strays,
            layoutDrawn: Set(plan.drawn.map(\.id))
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

    /// The picture or chart drawn beside the words: on an arranged slide,
    /// the picture or chart a frame holds, the one its layout draws beside
    /// the words (records 0080 and 0094). What a slide plays is asked of
    /// this and `pictureBehind` (record 0069), so a held picture plays
    /// where it is drawn.
    public var pictureBeside: LampPresentationBlock? {
        guard let composed = composedPlan else { return plan.image }
        return composed.heldPicture
    }

    /// Whether this slide draws a picture or chart beside its words at all:
    /// arranged, where a frame holds one; laid out, where its layout frames
    /// one.
    public var drawsPictureBeside: Bool {
        if let composed = composedPlan { return composed.heldPicture != nil }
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
    /// picture behind it, or the caption of the picture or chart a frame
    /// holds.
    public func credit(of blockID: String) -> LampPresentationBlock? {
        if let composed = composedPlan {
            if composed.heldPicture?.id == blockID { return composed.pictureCaption }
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
        // The stored order, less what the arrangement leaves out, with
        // nothing moved: a Lamp that draws only layouts pairs each passage
        // with a citation by that order, and so does every other reading of
        // the slide (`attribution`, record 0070). Where the layout would
        // drop framed words, read as a title and body slide.
        var slide = layoutReading(composed: composed)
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
