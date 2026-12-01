import Foundation

/// What lies behind a composed slide's frame of words, as its author asks
/// for it (record 0071). Lamp still measures the picture under the words and
/// covers it as far as reading needs: a backing can ask for more cover than
/// that, never less.
///
/// Decoded leniently, as a frame is: an unknown word draws the default, and
/// a value of the wrong type reads as absent and is remembered in
/// `unreadable` so the validator can say so.
public struct LampPresentationFrameBacking: Codable, Equatable, Sendable {
    /// `auto`, `shade` or `plate`, kept as written; see `drawnForm`.
    public var form: String?
    /// `text` or `frame`, kept as written; see `drawnFit`.
    public var fit: String?
    /// Design units between the words and the backing's edge; see
    /// `drawnPadding`.
    public var padding: Double?
    /// The backing's corner radius in design units; see `drawnRadius`.
    public var radius: Double?
    /// A theme colour's name (`foreground`, `background`, `accent` or a
    /// highlight's) or `#RRGGBB`: the scrim's colour, or the plate's. Used
    /// only where the frame's words read on it.
    public var color: String?
    /// The least cover Lamp lays, from 0 to 1: a floor under what it
    /// measures, never a ceiling.
    public var opacity: Double?
    /// Of the fields above, those given as something Lamp can't read. Never
    /// written back.
    public var unreadable: Set<String> = []

    public enum Form: String, CaseIterable, Sendable {
        /// The picture blurred and covered only where reading needs it.
        case auto
        /// Always blurred and covered, at least a little.
        case shade
        /// A panel in the backing's colour.
        case plate
    }

    public enum Fit: String, CaseIterable, Sendable {
        /// Hugging the words, every part of a revealing slide's included.
        case text
        /// Filling the frame.
        case frame
    }

    public static let defaultPadding = 24.0
    public static let paddings: ClosedRange<Double> = 0...64
    public static let defaultRadius = 0.0
    public static let radii: ClosedRange<Double> = 0...48
    public static let opacities: ClosedRange<Double> = 0...1

    public init(
        form: String? = nil,
        fit: String? = nil,
        padding: Double? = nil,
        radius: Double? = nil,
        color: String? = nil,
        opacity: Double? = nil
    ) {
        self.form = form
        self.fit = fit
        self.padding = padding
        self.radius = radius
        self.color = color
        self.opacity = opacity
    }

    private enum CodingKeys: String, CodingKey {
        case form, fit, padding, radius, color, opacity
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unreadable = Set<String>()
        form = container.lampLenientText(.form, unreadable: &unreadable)
        fit = container.lampLenientText(.fit, unreadable: &unreadable)
        padding = container.lampLenientNumber(.padding, unreadable: &unreadable)
        radius = container.lampLenientNumber(.radius, unreadable: &unreadable)
        color = container.lampLenientText(.color, unreadable: &unreadable)
        opacity = container.lampLenientNumber(.opacity, unreadable: &unreadable)
        self.unreadable = unreadable
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(form, forKey: .form)
        try container.encodeIfPresent(fit, forKey: .fit)
        try container.encodeIfPresent(padding, forKey: .padding)
        try container.encodeIfPresent(radius, forKey: .radius)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(opacity, forKey: .opacity)
    }

    public var drawnForm: Form { form.flatMap(Form.init(rawValue:)) ?? .auto }
    public var drawnFit: Fit { fit.flatMap(Fit.init(rawValue:)) ?? .text }
    public var drawnPadding: Double { Self.clamped(padding, to: Self.paddings) ?? Self.defaultPadding }
    public var drawnRadius: Double { Self.clamped(radius, to: Self.radii) ?? Self.defaultRadius }
    /// The floor under the cover Lamp measures, or nil where none is asked.
    public var drawnOpacity: Double? { Self.clamped(opacity, to: Self.opacities) }

    static func clamped(_ value: Double?, to range: ClosedRange<Double>) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// A bar beside a composed slide's frame of words, in the frame's accent
/// (record 0071).
public struct LampPresentationFrameRule: Codable, Equatable, Sendable {
    /// `leading`, `top` or `bottom`, kept as written; see `drawnEdge`.
    public var edge: String?
    /// The bar's thickness in design units; see `drawnWeight`.
    public var weight: Double?
    /// Of the fields above, those given as something Lamp can't read. Never
    /// written back.
    public var unreadable: Set<String> = []

    public enum Edge: String, CaseIterable, Sendable {
        case leading
        case top
        case bottom
    }

    public static let defaultWeight = 6.0
    public static let weights: ClosedRange<Double> = 1...16

    public init(edge: String? = nil, weight: Double? = nil) {
        self.edge = edge
        self.weight = weight
    }

    private enum CodingKeys: String, CodingKey {
        case edge, weight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unreadable = Set<String>()
        edge = container.lampLenientText(.edge, unreadable: &unreadable)
        weight = container.lampLenientNumber(.weight, unreadable: &unreadable)
        self.unreadable = unreadable
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(edge, forKey: .edge)
        try container.encodeIfPresent(weight, forKey: .weight)
    }

    public var drawnEdge: Edge { edge.flatMap(Edge.init(rawValue:)) ?? .leading }
    public var drawnWeight: Double {
        LampPresentationFrameBacking.clamped(weight, to: Self.weights) ?? Self.defaultWeight
    }

    /// The room between a frame's words and its rule, in design units; the
    /// ring a rule is judged over runs as far again past it.
    public static let gap = 16.0

    /// How far past its frame's words the rule and the ring it is judged
    /// over can reach, in design units: the gap, the bar, and the gap
    /// again. Nothing else may lie there unjudged, a picture a frame holds
    /// among them (record 0080).
    public var reach: Double { 2 * Self.gap + drawnWeight }
}

extension KeyedDecodingContainer {
    /// Whether `key` holds something other than null.
    func lampGiven(_ key: Key) -> Bool {
        contains(key) && (try? decodeNil(forKey: key)) != true
    }

    /// A number at `key`, or nil; given as anything else, `key` is added to
    /// `unreadable`. A true or false is not a number, though JSON would hand
    /// it to a Double as one.
    func lampLenientNumber(_ key: Key, unreadable: inout Set<String>) -> Double? {
        let value = (try? decode(Bool.self, forKey: key)) != nil
            ? nil
            : (try? decodeIfPresent(Double.self, forKey: key)) ?? nil
        if value == nil, lampGiven(key) { unreadable.insert(key.stringValue) }
        return value
    }

    /// Words at `key`, or nil; given as anything else, `key` is added to
    /// `unreadable`.
    func lampLenientText(_ key: Key, unreadable: inout Set<String>) -> String? {
        let value = (try? decodeIfPresent(String.self, forKey: key)) ?? nil
        if value == nil, lampGiven(key) { unreadable.insert(key.stringValue) }
        return value
    }

    /// An object at `key`, or nil; given as anything else, `key` is added to
    /// `unreadable`.
    func lampLenientObject<T: Decodable>(_ type: T.Type, _ key: Key, unreadable: inout Set<String>) -> T? {
        let value = (try? decodeIfPresent(type, forKey: key)) ?? nil
        if value == nil, lampGiven(key) { unreadable.insert(key.stringValue) }
        return value
    }
}

extension LampPresentationTheme {
    /// The theme's names for its colours, as a frame's `ink` or a backing's
    /// `color` may give them.
    public static let frameColorNames = ["foreground", "background", "accent"]

    /// The `#RRGGBB` a frame's `ink` or a backing's `color` names: one of
    /// `frameColorNames`, `#RRGGBB` itself, or a highlight's name. Nil for
    /// anything else, which Lamp ignores (record 0071). A hex spelling is
    /// always the colour it spells, never a highlight named so, which both
    /// validators warn of.
    public func frameColor(_ named: String?) -> String? {
        guard let named else { return nil }
        switch named {
        case "foreground": return foregroundColor
        case "background": return backgroundColor
        case "accent": return accentColor
        default:
            if Self.isFrameHex(named) { return named }
            return highlights?[named]
        }
    }

    /// `#` and six hex digits, exactly.
    static func isFrameHex(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        guard scalars.count == 7, scalars[0] == "#" else { return false }
        return scalars.dropFirst().allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) || ("A"..."F").contains($0) }
    }
}

extension LampPresentationFrame {
    /// What the frame's author asks of its words' look, for Lamp to check
    /// against what lies behind them: the ink it names, the backing's
    /// colour as the ground it is read on (each only where Lamp can read
    /// it), and the backing's form and floor, which set the cover drawn.
    public func readabilityPreference(theme: LampPresentationTheme) -> LampPresentationBackdrop.Preference {
        let ink = theme.frameColor(ink).flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
        let scrim = theme.frameColor(backing?.color).flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
        return .init(ink: ink, scrim: scrim, form: backing?.drawnForm ?? .auto, floor: backing?.drawnOpacity)
    }

    /// How far, in design units, the frame's words stand in from each of
    /// its edges: a shade's or a plate's padding, which lies inside the
    /// frame so the backing stays within it and never reaches under another
    /// frame's words (record 0071); none otherwise.
    public var wordsInset: Double {
        guard let backing, backing.drawnForm != .auto else { return 0 }
        return backing.drawnPadding
    }

    /// `wordsInset` as the frame can hold it on a slide `gridWidth` design
    /// units wide and 900 high: no more than leaves a unit of room for its
    /// words across and down, so the words with their padding never run
    /// past the frame as it was declared.
    public func wordsInset(onGrid gridWidth: Double) -> Double {
        let across = (width ?? 0) * gridWidth
        let down = (height ?? 0) * 900
        return max(0, min(wordsInset, (across - 1) / 2, (down - 1) / 2))
    }

    /// The frame's words' colours on a plain `ground`, where nothing lies
    /// behind them to measure: the ink the author names where it reaches
    /// 4.5:1 on it, else the theme's that reads (`LampPresentationTheme
    /// .ink(on:)`); the accent and highlights kept where they reach 3:1.
    /// Nil where the ground can't be read.
    ///
    /// `lamp`, where given, is Lamp's own choice on that ground in place of
    /// the theme's: a slide with a theme of its own gives its words'
    /// colours there (`LampPresentationSlide.groundInk(over:on:)`).
    public func ink(
        on ground: String, theme: LampPresentationTheme, lamp: LampPresentationInk? = nil
    ) -> (ink: LampPresentationInk, usedPreferred: Bool)? {
        guard let groundColor = LampPresentationColor(hex: ground), let lamp = lamp ?? theme.ink(on: ground) else { return nil }
        guard let named = theme.frameColor(ink), let color = LampPresentationColor(hex: named) else {
            return (lamp, false)
        }
        let contrast = LampPresentationColor.contrast(color, groundColor)
        guard contrast >= LampPresentationBackdrop.targetContrast else { return (lamp, false) }
        func reads(_ hex: String?) -> Bool {
            hex.flatMap(LampPresentationColor.init(hex:)).map {
                LampPresentationColor.contrast($0, groundColor) >= LampPresentationBackdrop.accentContrast
            } ?? false
        }
        // The theme's colour where it reads, else Lamp's own for that role
        // where Lamp found one that does (a slide's falls back to the
        // deck's, record 0065), else the frame's ink. Lamp's own is only
        // its words' colour where nothing of the role read, which leaves
        // the frame's ink.
        func kept(_ hex: String, lamp other: String?) -> String {
            let found = other == lamp.text ? nil : other
            return [hex, found].compactMap { $0 }.first(where: reads) ?? named
        }
        return (
            LampPresentationInk(
                text: named,
                accent: kept(theme.accentColor, lamp: lamp.accent),
                highlights: Dictionary(uniqueKeysWithValues: (theme.highlights ?? [:]).map { name, hex in
                    (name, kept(hex, lamp: lamp.highlights[name]))
                }),
                contrast: contrast
            ),
            true
        )
    }
}

/// A composed slide's frame on the slide's plain ground, where there is no
/// picture to measure (record 0071): the plate laid there, if any, and the
/// words' colours on it.
public struct LampPresentationPlainFrameLook: Equatable, Sendable {
    /// The words' colours; nil leaves them to the slide, as any word on it.
    public var ink: LampPresentationInk?
    /// The plate's colour and opacity, where one is drawn.
    public var plate: String?
    public var plateOpacity: Double
    /// The colour the words are read on: the ground, or the plate over it.
    public var reading: String
    /// Whether the ink, or the plate's colour, the frame named was not used.
    public var inkOverruled: Bool
    public var colorOverruled: Bool
}

extension LampPresentationFrame {
    /// Whether this frame's backing lays a cover however quiet the picture
    /// under its words is: a shade, a plate, or an opacity above 0, the
    /// floor under Lamp's own (record 0071). Lamp's automatic cover is laid
    /// only where the words need it, which only the drawing knows, so the
    /// validator warns of an overlap only for a frame that asks for one
    /// (record 0106).
    public var asksForCover: Bool {
        guard let backing else { return false }
        return backing.drawnForm != .auto || (backing.drawnOpacity ?? 0) > 0
    }

    /// The frame's look on a plain `ground` (record 0071). Only a plate in a
    /// colour of its own shows there. A named ink is kept where it reaches
    /// 4.5:1 on what it is read on, else the theme's ink that does; a plate
    /// is raised from its opacity as far as reading needs, and where no
    /// opacity lets any ink read on its colour, the colour is overruled for
    /// the theme's ground that reads best. `lamp` is Lamp's own ink on a
    /// colour, which on a slide with its own theme is the slide's where it
    /// reads (record 0065); absent, the theme's.
    public func plainLook(
        on ground: String,
        theme: LampPresentationTheme,
        lamp: ((String) -> LampPresentationInk?)? = nil
    ) -> LampPresentationPlainFrameLook? {
        let lampInk = lamp ?? { theme.ink(on: $0) }
        guard let groundColor = LampPresentationColor(hex: ground) else { return nil }
        let named = theme.frameColor(ink).flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
        let target = LampPresentationBackdrop.targetContrast
        guard backing?.drawnForm == .plate,
              let plate = theme.frameColor(backing?.color), let plateColor = LampPresentationColor(hex: plate)
        else {
            guard named != nil, let chosen = ink(on: ground, theme: theme, lamp: lampInk(ground)) else {
                return .init(ink: nil, plate: nil, plateOpacity: 0, reading: ground, inkOverruled: false, colorOverruled: false)
            }
            return .init(
                ink: chosen.ink, plate: nil, plateOpacity: 0, reading: ground,
                inkOverruled: Self.replaced(named, by: chosen.ink.text), colorOverruled: false
            )
        }
        let least = backing?.drawnOpacity ?? 1
        let opacities = Array(stride(from: least, to: 1, by: 0.01)) + [1]
        func reading(at opacity: Double) -> String { "#" + groundColor.under(plateColor, opacity: opacity).hex }
        // The named ink at the least opacity that lets it read; else the
        // theme's at the least that lets that read.
        if named != nil {
            for opacity in opacities {
                if let chosen = ink(on: reading(at: opacity), theme: theme, lamp: lampInk(reading(at: opacity))), chosen.usedPreferred {
                    return .init(
                        ink: chosen.ink, plate: plate, plateOpacity: opacity, reading: reading(at: opacity),
                        inkOverruled: false, colorOverruled: false
                    )
                }
            }
        }
        for opacity in opacities {
            if let lamp = lampInk(reading(at: opacity)), lamp.contrast >= target {
                return .init(
                    ink: lamp, plate: plate, plateOpacity: opacity, reading: reading(at: opacity),
                    inkOverruled: Self.replaced(named, by: lamp.text), colorOverruled: false
                )
            }
        }
        // No ink reads on this colour: the plate takes the theme's ground
        // its words read best on, solid.
        let grounds = [theme.backgroundColor, theme.foregroundColor]
        let best = grounds.max { (lampInk($0)?.contrast ?? 0) < (lampInk($1)?.contrast ?? 0) } ?? theme.backgroundColor
        let chosen = ink(on: best, theme: theme, lamp: lampInk(best))
        return .init(
            ink: chosen?.ink ?? lampInk(best), plate: best, plateOpacity: 1, reading: best,
            inkOverruled: Self.replaced(named, by: chosen?.ink.text ?? lampInk(best)?.text),
            colorOverruled: true
        )
    }

    /// Whether an ink the frame named was replaced by another: an ink kept
    /// because the theme has none that reads better is not.
    static func replaced(_ named: String?, by drawn: String?) -> Bool {
        guard let named else { return false }
        guard let drawn else { return true }
        return !LampPresentationBackdrop.sameHex(named, drawn)
    }
}

extension LampPresentationSlide {
    /// The look of the frame `frame`, holding a chart and standing over a
    /// picture behind the slide (record 0094, after Codex's fourth round):
    /// the frame's plain-ground look on its solid plate, so the picture
    /// takes no part. The frame is drawn as `standingAChart` draws it, its
    /// backing's colour `background` where it names none Lamp can read,
    /// and judged in the slide's drawn theme with the slide's ink before
    /// the deck's (`groundInk(over:on:)`), as every plain frame is. So
    /// `plainLook(on:theme:lamp:)`'s order holds: the backing's colour
    /// stands where the frame's ink reads on it at 4.5:1, else where Lamp's
    /// does; else the plate takes the theme's ground Lamp's ink reads best
    /// on, with the ink chosen again there. Nil where no plate's colour
    /// can be read. A colour named that Lamp can't read is overruled, as one
    /// that gives way is; one not named is the background asked for, and
    /// not (Codex, round 5 on 0094).
    public func heldChartLook(
        in frame: LampPresentationFrame, over deck: LampPresentationTheme
    ) -> LampPresentationPlainFrameLook? {
        let theme = drawnTheme(over: deck)
        var standing = frame.standingAChart
        // A colour given as something that isn't a name, such as a number,
        // is unread as a name Lamp doesn't know is (Codex, round 6).
        let unread = theme.frameColor(standing.backing?.color).flatMap(LampPresentationColor.init(hex:)) == nil
            || standing.backing?.unreadable.contains("color") == true
        if unread { standing.backing?.color = "background" }
        guard let plate = theme.frameColor(standing.backing?.color),
              var look = standing.plainLook(on: plate, theme: theme, lamp: { groundInk(over: deck, on: $0) })
        else { return nil }
        if unread { look.colorOverruled = true }
        return look
    }
}
