import Foundation

/// A slide's own theme: whichever of the deck theme's words' colour, accent,
/// typefaces, highlights and type the slide sets apart, laid over the deck's
/// (record 0065).
///
/// It carries no ground. A slide's ground stays its `backgroundColor`, so an
/// app that doesn't know slide themes still draws the slide on it, in
/// whichever of the deck theme's colours reads there.
///
/// Every value is optional and decoded leniently: an unknown key is ignored,
/// and a value of the wrong shape reads as absent, so the slide takes the
/// deck's.
public struct LampPresentationSlideTheme: Codable, Equatable, Sendable {
    public var foregroundColor: String?
    public var accentColor: String?
    public var typeface: String?
    public var headingTypeface: String?
    /// Highlights by name, laid over the deck's: one of the same name takes
    /// its place on this slide.
    public var highlights: [String: String]?
    public var type: LampPresentationTypeTokens?
    /// Of these, those given as something Lamp can't read, by key; and
    /// `highlights.<name>` for a highlight that isn't a word. Drawn as if
    /// absent, and kept only so the validator can say so. Never written back.
    public var unreadable: Set<String> = []
    /// Whether the slide's theme gives a `backgroundColor`, which it doesn't
    /// carry: kept only so the validator can say where a slide's ground goes.
    public var namesGround = false

    public init(
        foregroundColor: String? = nil,
        accentColor: String? = nil,
        typeface: String? = nil,
        headingTypeface: String? = nil,
        highlights: [String: String]? = nil,
        type: LampPresentationTypeTokens? = nil
    ) {
        self.foregroundColor = foregroundColor
        self.accentColor = accentColor
        self.typeface = typeface
        self.headingTypeface = headingTypeface
        self.highlights = highlights
        self.type = type
    }

    private enum CodingKeys: String, CodingKey {
        case foregroundColor, accentColor, typeface, headingTypeface, highlights, type, backgroundColor
    }

    private struct NameKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Throws only where the value isn't an object, which the slide reads as
    /// no theme of its own.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unreadable = Set<String>()
        foregroundColor = LampPresentationLenientField.text(container, .foregroundColor, unreadable: &unreadable)
        accentColor = LampPresentationLenientField.text(container, .accentColor, unreadable: &unreadable)
        typeface = LampPresentationLenientField.text(container, .typeface, unreadable: &unreadable)
        headingTypeface = LampPresentationLenientField.text(container, .headingTypeface, unreadable: &unreadable)
        if LampPresentationLenientField.given(container, .highlights) {
            if let names = try? container.nestedContainer(keyedBy: NameKey.self, forKey: .highlights) {
                var highlights: [String: String] = [:]
                for key in names.allKeys {
                    // One highlight that isn't a word is left out alone.
                    if let value = try? names.decode(String.self, forKey: key) {
                        highlights[key.stringValue] = value
                    } else {
                        unreadable.insert("highlights.\(key.stringValue)")
                    }
                }
                self.highlights = highlights
            } else {
                unreadable.insert("highlights")
            }
        }
        if LampPresentationLenientField.given(container, .type) {
            type = try? container.decode(LampPresentationTypeTokens.self, forKey: .type)
            if type == nil { unreadable.insert("type") }
        }
        namesGround = container.contains(.backgroundColor)
        self.unreadable = unreadable
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(foregroundColor, forKey: .foregroundColor)
        try container.encodeIfPresent(accentColor, forKey: .accentColor)
        try container.encodeIfPresent(typeface, forKey: .typeface)
        try container.encodeIfPresent(headingTypeface, forKey: .headingTypeface)
        try container.encodeIfPresent(highlights, forKey: .highlights)
        try container.encodeIfPresent(type, forKey: .type)
    }
}

extension LampPresentationSlideTheme {
    /// Whether this theme gives no value at all: at most the empty
    /// `highlights` that mark a slide's theme as its own (`markAsCustom()`).
    /// A slide with such a theme is drawn as one with none.
    public var givesNothing: Bool {
        foregroundColor == nil && accentColor == nil && typeface == nil && headingTypeface == nil
            && (highlights ?? [:]).isEmpty && type == nil && unreadable.isEmpty && !namesGround
    }
}

extension LampPresentationTheme {
    /// This theme as `slide`, a slide's own, sets it apart: each colour it
    /// gives as `#RRGGBB` in place of this one's, each typeface it names,
    /// its highlights over these by name, and its type laid over this
    /// theme's value by value. What it gives that Lamp can't draw leaves
    /// this theme's standing. The ground is always this theme's; a slide's
    /// own is its `backgroundColor` (record 0065).
    public func applying(_ slide: LampPresentationSlideTheme?) -> LampPresentationTheme {
        guard let slide else { return self }
        var theme = self
        if let color = slide.foregroundColor, Self.isHexColor(color) { theme.foregroundColor = color }
        if let color = slide.accentColor, Self.isHexColor(color) { theme.accentColor = color }
        if let face = slide.typeface, !face.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            theme.typeface = face
        }
        if let face = slide.headingTypeface, !face.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            theme.headingTypeface = face
        }
        let drawn = (slide.highlights ?? [:]).filter { name, value in
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Self.isHexColor(value)
        }
        if !drawn.isEmpty {
            theme.highlights = (highlights ?? [:]).merging(drawn) { _, slide in slide }
        }
        if let type = slide.type {
            theme.type = (self.type ?? LampPresentationTypeTokens()).overlaid(by: type)
        }
        return theme
    }

    /// Six-digit hex with its `#`, as the validator asks of every colour.
    static func isHexColor(_ value: String) -> Bool {
        value.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil
    }
}

extension LampPresentationSlide {
    /// The deck's `theme` as this slide draws it: with its own laid over it.
    public func drawnTheme(over theme: LampPresentationTheme) -> LampPresentationTheme {
        theme.applying(self.theme)
    }

    /// The palette Lamp chooses this slide's words' colours from (record
    /// 0065): the drawn theme, but with the deck's own foreground and
    /// ground as the pair it chooses between, so a colour of the slide's
    /// own that doesn't read leaves the deck's in its place, never a pair
    /// that reads on nothing. The slide's own words' colour is offered on
    /// top of it, and used where it reads (`readingPreference`,
    /// `groundInk(over:on:)`).
    public func readingTheme(over deck: LampPresentationTheme) -> LampPresentationTheme {
        var theme = drawnTheme(over: deck)
        theme.foregroundColor = deck.foregroundColor
        theme.backgroundColor = deck.backgroundColor
        return theme
    }

    /// The slide's own words' colour, for Lamp to check over a picture as
    /// it checks a frame's ink: used where it reads, else Lamp's own. Nil
    /// where the slide gives none Lamp draws.
    public var readingPreference: LampPresentationBackdrop.Preference? {
        guard let color = theme?.foregroundColor, LampPresentationTheme.isHexColor(color) else { return nil }
        return .init(ink: color)
    }

    /// The words' colours on this slide's plain ground (`ground`, else its
    /// own `backgroundColor`, else the deck's) where it has a ground or a
    /// theme of its own; nil for a slide with neither, whose words take
    /// the deck theme's colours as they always have.
    ///
    /// Its own words' colour where it reaches 4.5:1 there, else whichever
    /// of the deck's two colours reads more. Its accent and each highlight
    /// where they reach 3:1, else the deck's of the same role where that
    /// does, else the words' colour.
    public func groundInk(over deck: LampPresentationTheme, on given: String? = nil) -> LampPresentationInk? {
        let drawsOwnTheme = theme.map { !$0.givesNothing } ?? false
        let own = backgroundColor.flatMap { LampPresentationTheme.isHexColor($0) ? $0 : nil }
        let ground: String
        if let given {
            ground = given
        } else if let own {
            ground = own
        } else if drawsOwnTheme {
            ground = deck.backgroundColor
        } else if let backgroundColor {
            // A ground that isn't a colour, and no theme: as before.
            ground = backgroundColor
        } else {
            return nil
        }
        let reading = readingTheme(over: deck)
        guard var ink = reading.ink(on: ground, preferring: theme), let groundColor = LampPresentationColor(hex: ground)
        else { return nil }
        // A theme that gives nothing, such as Custom's mark alone, is drawn
        // as no theme: the deck's ink, unchosen.
        guard drawsOwnTheme else { return ink }
        func reads(_ hex: String?) -> Bool {
            hex.flatMap(LampPresentationColor.init(hex:)).map { LampPresentationColor.contrast($0, groundColor) >= 3 } ?? false
        }
        let text = ink.text
        ink.accent = [reading.accentColor, deck.accentColor].first(where: reads) ?? text
        for (name, value) in reading.highlights ?? [:] {
            ink.highlights[name] = [value, deck.highlights?[name]].compactMap { $0 }.first(where: reads) ?? text
        }
        return ink
    }
}
