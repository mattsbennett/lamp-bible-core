import Foundation

/// What lies behind a composed slide's frame of words, as its author asks
/// for it (record 0064). Lamp still measures the picture under the words and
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
/// (record 0064).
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
    /// `frameColorNames`, a highlight's name, or `#RRGGBB` itself. Nil for
    /// anything else, which Lamp ignores (record 0064).
    public func frameColor(_ named: String?) -> String? {
        guard let named else { return nil }
        switch named {
        case "foreground": return foregroundColor
        case "background": return backgroundColor
        case "accent": return accentColor
        default:
            if let highlight = highlights?[named] { return highlight }
            return Self.isFrameHex(named) ? named : nil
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
    /// What the frame's author asks of its words' colours, for Lamp to check
    /// against what lies behind them: the ink it names, and the backing's
    /// colour as the ground it is read on. Nil where it names neither, or
    /// names only what Lamp can't read.
    public func readabilityPreference(theme: LampPresentationTheme) -> LampPresentationBackdrop.Preference? {
        let ink = theme.frameColor(ink).flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
        let scrim = theme.frameColor(backing?.color).flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
        guard ink != nil || scrim != nil else { return nil }
        return .init(ink: ink, scrim: scrim, solid: backing?.drawnForm == .plate)
    }

    /// The frame's words' colours on a plain `ground`, where nothing lies
    /// behind them to measure: the ink the author names where it reaches
    /// 4.5:1 on it, else the theme's that reads (`LampPresentationTheme
    /// .ink(on:)`); the accent and highlights kept where they reach 3:1.
    /// Nil where the ground can't be read.
    public func ink(on ground: String, theme: LampPresentationTheme) -> (ink: LampPresentationInk, usedPreferred: Bool)? {
        guard let groundColor = LampPresentationColor(hex: ground), let lamp = theme.ink(on: ground) else { return nil }
        guard let named = theme.frameColor(ink), let color = LampPresentationColor(hex: named) else {
            return (lamp, false)
        }
        let contrast = LampPresentationColor.contrast(color, groundColor)
        guard contrast >= LampPresentationBackdrop.targetContrast else { return (lamp, false) }
        func kept(_ hex: String) -> String {
            let reads = LampPresentationColor(hex: hex).map {
                LampPresentationColor.contrast($0, groundColor) >= LampPresentationBackdrop.accentContrast
            } ?? false
            return reads ? hex : named
        }
        return (
            LampPresentationInk(
                text: named,
                accent: kept(theme.accentColor),
                highlights: (theme.highlights ?? [:]).mapValues(kept),
                contrast: contrast
            ),
            true
        )
    }
}
