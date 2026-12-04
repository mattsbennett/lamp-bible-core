import Foundation

/// A design a page drew for a slide (records 0114 and 0115): the page and
/// the settings it was drawn with, the still it drew, and what drew it.
///
/// Read leniently, as a frame is: an unknown key is ignored, and lost when
/// Lamp next writes the deck; a field of the wrong type, or a path that
/// isn't a safe asset path (`LampPresentationDeckValidator.isSafeAssetPath`),
/// reads as absent and is remembered in `unreadable`, for the validators to
/// warn of. A slide whose `design` isn't an object reads as having none
/// (`LampPresentationLenient`).
public struct LampPresentationSlideDesign: Codable, Equatable, Sendable {
    /// The page that drew it, an asset path in the writing's workspace:
    /// recorded, so a later drawing can find it, and never read by core.
    public var page: String?
    /// What the page was given, by name.
    public var settings: [String: Setting]?
    /// The still the page drew, an asset path; see `drawnStill`.
    public var still: String?
    /// What drew the still, and the frames it drew.
    public var drawn: Drawn?
    /// Of the fields, those given as something Lamp can't read, by their
    /// path inside the design (`page`, `settings`, `settings.<name>`,
    /// `still`, `drawn`, `drawn.with`, `drawn.frames`): read as absent, and
    /// kept only so the validators can say so. Never written back.
    public var unreadable: Set<String> = []

    /// One setting's value: true or false, a number, or text.
    public enum Setting: Codable, Equatable, Sendable {
        case bool(Bool)
        case number(Double)
        case text(String)

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            // A true or false first: JSON would hand it to a Double as one.
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Double.self) {
                guard value.isFinite else { throw Self.unreadable(decoder) }
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                guard value.count <= LampPresentationSlideDesign.longestText else { throw Self.unreadable(decoder) }
                self = .text(value)
            } else {
                throw Self.unreadable(decoder)
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .bool(let value): try container.encode(value)
            case .number(let value): try container.encode(value)
            case .text(let value): try container.encode(value)
            }
        }

        private static func unreadable(_ decoder: Decoder) -> DecodingError {
            .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a setting Lamp reads."))
        }
    }

    /// The longest text a setting may hold, as a page may be given it.
    public static let longestText = 200

    /// What drew the still, and the frames it drew.
    public struct Drawn: Codable, Equatable, Sendable {
        /// The fingerprint of what drew the still: opaque to core.
        public var with: String?
        /// The frames as the page gave them, kept so a later drawing can
        /// tell the page's geometry from the author's edits to the slide's
        /// own composition.
        public var frames: [LampPresentationFrame]?

        public init(with: String? = nil, frames: [LampPresentationFrame]? = nil) {
            self.with = with
            self.frames = frames
        }
    }

    public init(page: String? = nil, settings: [String: Setting]? = nil, still: String? = nil, drawn: Drawn? = nil) {
        self.page = page
        self.settings = settings
        self.still = still
        self.drawn = drawn
    }

    /// The still, where it is drawn: given, and a safe asset path. Without
    /// one the slide is drawn as if it had no design.
    public var drawnStill: String? {
        still.flatMap { LampPresentationDeckValidator.isSafeAssetPath($0) ? $0 : nil }
    }

    private enum CodingKeys: String, CodingKey {
        case page, settings, still, drawn
    }

    private enum DrawnKeys: String, CodingKey {
        case with, frames
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unreadable = Set<String>()
        func path(_ key: CodingKeys) -> String? {
            let value = (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil
            guard let value, LampPresentationDeckValidator.isSafeAssetPath(value) else {
                if container.lampGiven(key) { unreadable.insert(key.stringValue) }
                return nil
            }
            return value
        }
        page = path(.page)
        still = path(.still)
        if container.lampGiven(.settings) {
            if let given = try? container.nestedContainer(keyedBy: LampPresentationAnyKey.self, forKey: .settings) {
                var read: [String: Setting] = [:]
                for key in given.allKeys {
                    if let value = try? given.decode(Setting.self, forKey: key) {
                        read[key.stringValue] = value
                    } else {
                        unreadable.insert("settings.\(key.stringValue)")
                    }
                }
                settings = read
            } else {
                unreadable.insert("settings")
            }
        }
        if container.lampGiven(.drawn) {
            if let given = try? container.nestedContainer(keyedBy: DrawnKeys.self, forKey: .drawn) {
                var drawn = Drawn()
                drawn.with = (try? given.decodeIfPresent(String.self, forKey: .with)) ?? nil
                if drawn.with == nil, given.lampGiven(.with) { unreadable.insert("drawn.with") }
                if given.lampGiven(.frames) {
                    // Read as a composition's frames are: one that isn't an
                    // object takes its place, so paths count as the file does.
                    if var list = try? given.nestedUnkeyedContainer(forKey: .frames) {
                        drawn.frames = LampPresentationComposition.frames(in: &list)
                    } else {
                        unreadable.insert("drawn.frames")
                    }
                }
                self.drawn = drawn
            } else {
                unreadable.insert("drawn")
            }
        }
        self.unreadable = unreadable
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(page, forKey: .page)
        try container.encodeIfPresent(settings, forKey: .settings)
        try container.encodeIfPresent(still, forKey: .still)
        if let drawn {
            var nested = container.nestedContainer(keyedBy: DrawnKeys.self, forKey: .drawn)
            try nested.encodeIfPresent(drawn.with, forKey: .with)
            try nested.encodeIfPresent(drawn.frames, forKey: .frames)
        }
    }
}

public extension LampPresentationSlideDesign {
    /// Whether the page drew frames for words: its still has cards or
    /// surfaces laid out for them, which a layout's words would lie across.
    var drewFrames: Bool { !(drawn?.frames ?? []).isEmpty }

    /// The background block a Lamp that doesn't know designs draws for this
    /// one (record 0127): the still, named with `altText`, only where the
    /// page drew no frames; nil where it did, or where no still is drawn.
    func oldPhoneBackground(altText: String) -> LampPresentationBlock? {
        guard let still = drawnStill, !drewFrames else { return nil }
        return LampPresentationBlock(kind: .image, assetPath: still, altText: altText, placement: .background)
    }
}

public extension LampPresentationSlide {
    /// This slide drawing `design`, written as every writer of a design
    /// writes it (record 0127): the design set, and the background blocks
    /// naming its old still or its new one taken away; then, where the page
    /// drew no frames, a background block naming the new still put first,
    /// for a Lamp that doesn't know designs. Other blocks are left alone.
    mutating func write(design: LampPresentationSlideDesign?, altText: String) {
        let stills = Set([self.design?.drawnStill, design?.drawnStill].compactMap { $0 })
        blocks.removeAll { $0.isBackground && $0.assetPath.map(stills.contains) == true }
        self.design = design
        if let block = design?.oldPhoneBackground(altText: altText) { blocks.insert(block, at: 0) }
    }

    /// This slide as a remote that doesn't know designs is sent it (record
    /// 0127): where its design drew frames, without the background blocks
    /// naming the design's still; where it drew none, each such block as
    /// the still is drawn, its id and description and nothing else, so no
    /// clip, loop, tint, wash, focus or motion the room never sees plays or
    /// shows there (Codex, round 2 on item 8). Every other background
    /// block goes too: the still displaced it, so it is drawn nowhere, and
    /// a remote that doesn't know designs would take it as the picture
    /// behind and play its clip (Codex, round 3 on item 8). A slide with no
    /// design drawn is sent as it is.
    var designStillForOlderLamps: Self {
        guard let design, let still = design.drawnStill else { return self }
        var slide = self
        slide.blocks.removeAll { $0.isBackground && $0.assetPath != still }
        if design.drewFrames {
            slide.blocks.removeAll { $0.isBackground && $0.assetPath == still }
        } else {
            slide.blocks = slide.blocks.map { block in
                guard block.isBackground, block.assetPath == still else { return block }
                return LampPresentationBlock(
                    id: block.id, kind: .image, assetPath: still, altText: block.altText, placement: .background
                )
            }
        }
        return slide
    }

    /// Every file this slide names (record 0125): its blocks' files
    /// (`LampPresentationBlock.assetPaths`), then its design's still where
    /// the design is drawn (`LampPresentationSlideDesign.drawnStill`).
    /// Everything that lists a deck's files asks this. A design's page is
    /// not among them: it stays in the writing's workspace, which doesn't
    /// sync, since its own files are named by no deck and would be pruned.
    var assetPaths: [String] {
        blocks.flatMap(\.assetPaths) + [design?.drawnStill].compactMap { $0 }
    }
}

/// Any key an object gives, for an object whose keys are names it chose.
struct LampPresentationAnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}
