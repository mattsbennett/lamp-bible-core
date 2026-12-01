import Foundation

/// How a deck sets its words, by role: a heading's weight, case and letter
/// spacing, the body's weight and line spacing, a label's weight, case,
/// letter spacing and line spacing, a citation's weight, case and letter
/// spacing, and how much larger than its prose a frame sets its title
/// (records 0066 and 0104).
///
/// Carried by the deck's theme, a slide's own theme and a composed slide's
/// frame, each partial: a value a layer doesn't give, or gives as something
/// Lamp doesn't draw, falls back to the layer before, and the first layer to
/// Lamp's own type, which is what a deck without any draws.
///
/// Kept as written, so the validator can say what it can't draw; drawn
/// through `LampPresentationResolvedType`. Decoded leniently, so a later
/// addition can't stop a deck opening: an unknown key is ignored and a value
/// of the wrong shape reads as absent.
public struct LampPresentationTypeTokens: Codable, Equatable, Sendable {
    /// Titles, and a column's heading.
    public var heading: LampPresentationTypeStyle?
    /// Every passage: body, scripture and quotation.
    public var body: LampPresentationTypeStyle?
    /// Subtitles and captions: a column's or a frame's label, a word slide's
    /// transliteration, a credit. What it doesn't give is the body's.
    public var label: LampPresentationTypeStyle?
    /// Citations.
    public var citation: LampPresentationTypeStyle?
    /// A frame's title size over its prose size; frames only.
    public var scale: Double?
    /// Of `heading`, `body`, `label`, `citation` and `scale`, those given as something
    /// Lamp can't read: drawn as if absent, and kept only so the validator
    /// can say so. Never written back.
    public var unreadable: Set<String> = []

    public init(
        heading: LampPresentationTypeStyle? = nil,
        body: LampPresentationTypeStyle? = nil,
        label: LampPresentationTypeStyle? = nil,
        citation: LampPresentationTypeStyle? = nil,
        scale: Double? = nil
    ) {
        self.heading = heading
        self.body = body
        self.label = label
        self.citation = citation
        self.scale = scale
    }

    private enum CodingKeys: String, CodingKey {
        case heading, body, label, citation, scale
    }

    /// Throws only where the value isn't an object at all, which whoever
    /// holds it reads as absent.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unreadable = Set<String>()
        func style(_ key: CodingKeys) -> LampPresentationTypeStyle? {
            guard LampPresentationLenientField.given(container, key) else { return nil }
            if let style = try? container.decode(LampPresentationTypeStyle.self, forKey: key) { return style }
            unreadable.insert(key.stringValue)
            return nil
        }
        heading = style(.heading)
        body = style(.body)
        label = style(.label)
        citation = style(.citation)
        scale = LampPresentationLenientField.number(container, .scale, unreadable: &unreadable)
        self.unreadable = unreadable
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(heading, forKey: .heading)
        try container.encodeIfPresent(body, forKey: .body)
        try container.encodeIfPresent(label, forKey: .label)
        try container.encodeIfPresent(citation, forKey: .citation)
        try container.encodeIfPresent(scale, forKey: .scale)
    }

    public subscript(role: LampPresentationTypeRole) -> LampPresentationTypeStyle? {
        get {
            switch role {
            case .heading: heading
            case .body: body
            case .label: label
            case .citation: citation
            }
        }
        set {
            switch role {
            case .heading: heading = newValue
            case .body: body = newValue
            case .label: label = newValue
            case .citation: citation = newValue
            }
        }
    }

    /// These tokens with `top`'s laid over them, value by value: each value
    /// `top` gives that Lamp draws takes the place of this one's. What `top`
    /// gives that Lamp doesn't draw leaves this one's standing.
    public func overlaid(by top: LampPresentationTypeTokens?) -> LampPresentationTypeTokens {
        guard let top else { return self }
        var merged = LampPresentationTypeTokens()
        for role in LampPresentationTypeRole.allCases {
            let base = self[role]
            let over = top[role]
            guard base != nil || over != nil else { continue }
            var style = LampPresentationTypeStyle()
            style.weight = over?.drawnWeight(as: role) != nil ? over?.weight : base?.weight
            style.textCase = over?.drawnCase(as: role) != nil ? over?.textCase : base?.textCase
            style.tracking = over?.drawnTracking(as: role) != nil ? over?.tracking : base?.tracking
            style.leading = over?.drawnLeading(as: role) != nil ? over?.leading : base?.leading
            merged[role] = style
        }
        merged.scale = top.scale.map(\.isFinite) == true ? top.scale : scale
        return merged
    }
}

/// One role's type as written: each value kept as given, so the validator
/// can say what Lamp doesn't draw; see `LampPresentationTypeRole` for which
/// a role takes.
public struct LampPresentationTypeStyle: Codable, Equatable, Sendable {
    /// `regular`, `medium`, `semibold`, `bold` or `heavy`; a passage or
    /// citation goes no heavier than `semibold`.
    public var weight: String?
    /// `none`, `uppercase` or `small-caps`, on headings, labels and
    /// citations only. Written `case` in the deck.
    public var textCase: String?
    /// Letter spacing in em, from −0.02 to 0.25; headings, labels and
    /// citations.
    public var tracking: Double?
    /// Line spacing as a fraction of the size, from 0 to 0.5; body and
    /// labels.
    public var leading: Double?
    /// Of these, those given as something other than a word or a number.
    /// Never written back.
    public var unreadable: Set<String> = []

    public init(weight: String? = nil, textCase: String? = nil, tracking: Double? = nil, leading: Double? = nil) {
        self.weight = weight
        self.textCase = textCase
        self.tracking = tracking
        self.leading = leading
    }

    private enum CodingKeys: String, CodingKey {
        case weight
        case textCase = "case"
        case tracking, leading
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unreadable = Set<String>()
        weight = LampPresentationLenientField.text(container, .weight, unreadable: &unreadable)
        textCase = LampPresentationLenientField.text(container, .textCase, unreadable: &unreadable)
        tracking = LampPresentationLenientField.number(container, .tracking, unreadable: &unreadable)
        leading = LampPresentationLenientField.number(container, .leading, unreadable: &unreadable)
        self.unreadable = unreadable
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(weight, forKey: .weight)
        try container.encodeIfPresent(textCase, forKey: .textCase)
        try container.encodeIfPresent(tracking, forKey: .tracking)
        try container.encodeIfPresent(leading, forKey: .leading)
    }

    /// The weight drawn for `role`, nil where none is given or it isn't one
    /// `role` is set in.
    public func drawnWeight(as role: LampPresentationTypeRole) -> LampPresentationTypeWeight? {
        weight.flatMap(LampPresentationTypeWeight.init(rawValue:)).flatMap { role.weights.contains($0) ? $0 : nil }
    }

    /// The case drawn for `role`, nil where none is given, it isn't a case
    /// Lamp draws, or `role` is never set in one.
    public func drawnCase(as role: LampPresentationTypeRole) -> LampPresentationTypeCase? {
        guard role.takesCase else { return nil }
        return textCase.flatMap(LampPresentationTypeCase.init(rawValue:))
    }

    /// The letter spacing drawn for `role`, in em, clamped.
    public func drawnTracking(as role: LampPresentationTypeRole) -> Double? {
        guard role.takesTracking, let tracking, tracking.isFinite else { return nil }
        return min(max(tracking, LampPresentationResolvedType.trackings.lowerBound), LampPresentationResolvedType.trackings.upperBound)
    }

    /// The line spacing drawn for `role`, as a fraction of the size, clamped.
    public func drawnLeading(as role: LampPresentationTypeRole) -> Double? {
        guard role.takesLeading, let leading, leading.isFinite else { return nil }
        return min(max(leading, LampPresentationResolvedType.leadings.lowerBound), LampPresentationResolvedType.leadings.upperBound)
    }
}

/// Which words a type style sets.
public enum LampPresentationTypeRole: String, CaseIterable, Sendable {
    case heading
    case body
    /// Subtitles and captions (record 0104): set as the body is where the
    /// type gives a label nothing of its own, and alone among the words
    /// around a passage able to take a case and spacing.
    case label
    case citation

    /// The weights this role may be set in. A passage, a label and a
    /// citation go no heavier than semibold, so their emphasis, drawn bold,
    /// is always heavier than the words around it and never rests on colour
    /// alone.
    public var weights: [LampPresentationTypeWeight] {
        switch self {
        case .heading: LampPresentationTypeWeight.allCases
        case .body, .label, .citation: [.regular, .medium, .semibold]
        }
    }

    /// Whether this role may be set in capitals or small capitals: never a
    /// passage, where uppercase would erase the difference between LORD and
    /// Lord. A label is the author's own words about a passage, not the
    /// passage (record 0104).
    public var takesCase: Bool { self != .body }
    public var takesTracking: Bool { self != .body }
    public var takesLeading: Bool { self == .body || self == .label }

    /// The role a block's words are set as, where the layout doesn't say: a
    /// title is a heading, a citation a citation, a subtitle or a caption a
    /// label, and the rest passages.
    public init(_ kind: LampPresentationBlockKind) {
        switch kind {
        case .title: self = .heading
        case .citation: self = .citation
        case .subtitle, .caption: self = .label
        default: self = .body
        }
    }
}

public enum LampPresentationTypeWeight: String, CaseIterable, Comparable, Sendable {
    case regular
    case medium
    case semibold
    case bold
    case heavy

    public static func < (lhs: Self, rhs: Self) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    /// The weight emphasised words are drawn in, among words of this weight
    /// set as `role`: bold, as Lamp always has, which for a passage or a
    /// citation is at least a step heavier than the words around it, since
    /// neither goes past semibold. A heading's emphasis stays bold too, as
    /// it was drawn before type could be chosen.
    public func emphasis(as role: LampPresentationTypeRole) -> LampPresentationTypeWeight {
        switch role {
        case .heading: .bold
        case .body, .label, .citation: max(.bold, Self.allCases.first { $0 > self } ?? .heavy)
        }
    }
}

public enum LampPresentationTypeCase: String, CaseIterable, Sendable {
    case none
    case uppercase
    case smallCaps = "small-caps"

    /// `text` as it is shown in this case: in capitals for `uppercase`,
    /// as it is otherwise, since small capitals are the face's own. Display
    /// only: what is stored, read aloud and checked is the block's own text.
    public func shown(_ text: String) -> String {
        self == .uppercase ? text.uppercased() : text
    }
}

/// The type Lamp draws, worked out from every layer that gives some: the
/// deck's theme, a slide's own theme, and a frame (record 0066).
public struct LampPresentationResolvedType: Equatable, Sendable {
    public struct Style: Equatable, Sendable {
        /// Nil where no layer gives one: the weight the layout sets this
        /// role in where it stands, which is what Lamp has always drawn.
        public var weight: LampPresentationTypeWeight?
        public var textCase: LampPresentationTypeCase = .none
        /// Letter spacing, in em.
        public var tracking: Double = 0
        /// Line spacing, as a fraction of the size.
        public var leading: Double = LampPresentationResolvedType.standardLeading

        public init(
            weight: LampPresentationTypeWeight? = nil,
            textCase: LampPresentationTypeCase = .none,
            tracking: Double = 0,
            leading: Double = LampPresentationResolvedType.standardLeading
        ) {
            self.weight = weight
            self.textCase = textCase
            self.tracking = tracking
            self.leading = leading
        }
    }

    public var heading = Style()
    public var body = Style()
    public var label = Style()
    public var citation = Style()
    /// A frame's title size over its prose size.
    public var scale: Double = LampPresentationComposition.headingScale

    /// Lamp's own type, which a deck that gives none draws.
    public static let standard = LampPresentationResolvedType()

    public static let standardLeading = 0.12
    public static let trackings: ClosedRange<Double> = -0.02...0.25
    public static let leadings: ClosedRange<Double> = 0...0.5
    public static let scales: ClosedRange<Double> = 1...3.5

    public init() {}

    /// The type `layers` draw, the last laid over the rest.
    public init(_ layers: LampPresentationTypeTokens?...) {
        self.init(layers: layers)
    }

    public init(layers: [LampPresentationTypeTokens?]) {
        let tokens = layers.reduce(LampPresentationTypeTokens()) { $0.overlaid(by: $1) }
        // `allCases` lists the body before a label, which falls back to
        // what the body draws.
        for role in LampPresentationTypeRole.allCases {
            // A label is set as the body is where no layer gives it its
            // own: its weight and leading, which is all the body draws, so
            // a body's case or tracking, never drawn, isn't drawn on a
            // label either (record 0104).
            let fallback = role == .label ? body : Style()
            guard let written = tokens[role] else {
                self[role] = fallback
                continue
            }
            var style = Style()
            style.weight = written.drawnWeight(as: role) ?? fallback.weight
            style.textCase = written.drawnCase(as: role) ?? fallback.textCase
            style.tracking = written.drawnTracking(as: role) ?? fallback.tracking
            style.leading = written.drawnLeading(as: role) ?? fallback.leading
            self[role] = style
        }
        if let scale = tokens.scale, scale.isFinite {
            self.scale = min(max(scale, Self.scales.lowerBound), Self.scales.upperBound)
        }
    }

    public subscript(role: LampPresentationTypeRole) -> Style {
        get {
            switch role {
            case .heading: heading
            case .body: body
            case .label: label
            case .citation: citation
            }
        }
        set {
            switch role {
            case .heading: heading = newValue
            case .body: body = newValue
            case .label: label = newValue
            case .citation: citation = newValue
            }
        }
    }
}

/// A value that reads as absent, rather than stopping the deck opening, when
/// it isn't of the shape Lamp knows, and remembers that it couldn't be read
/// so the validator can say so: a slide's theme, a theme's type.
@propertyWrapper
public struct LampPresentationLenient<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    /// Set anew, it is a value or none, never unreadable.
    public var wrappedValue: Value? {
        didSet { isUnreadable = false }
    }
    /// Whether the deck gave something here Lamp couldn't read.
    public var isUnreadable: Bool

    public init(wrappedValue: Value?) {
        self.wrappedValue = wrappedValue
        isUnreadable = false
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            wrappedValue = nil
            isUnreadable = false
        } else if let value = try? container.decode(Value.self) {
            wrappedValue = value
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
    /// An absent lenient value is none, not a missing key.
    public func decode<Value>(
        _ type: LampPresentationLenient<Value>.Type, forKey key: Key
    ) throws -> LampPresentationLenient<Value> {
        try decodeIfPresent(type, forKey: key) ?? .init(wrappedValue: nil)
    }
}

extension KeyedEncodingContainer {
    /// None is written as no key, as every other optional is.
    public mutating func encode<Value>(_ value: LampPresentationLenient<Value>, forKey key: Key) throws {
        try encodeIfPresent(value.wrappedValue, forKey: key)
    }
}

/// Reading one value of a lenient shape: a word or a number where one is
/// given, else none, remembered as unreadable when something else was.
enum LampPresentationLenientField {
    /// Whether `key` holds something other than null.
    static func given<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) -> Bool {
        container.contains(key) && (try? container.decodeNil(forKey: key)) != true
    }

    static func number<Key: CodingKey>(
        _ container: KeyedDecodingContainer<Key>, _ key: Key, unreadable: inout Set<String>
    ) -> Double? {
        // A true or false is not a number, though JSON would hand it to a
        // Double as one.
        let value = (try? container.decode(Bool.self, forKey: key)) != nil
            ? nil
            : (try? container.decodeIfPresent(Double.self, forKey: key)) ?? nil
        if value == nil, given(container, key) { unreadable.insert(key.stringValue) }
        return value
    }

    static func text<Key: CodingKey>(
        _ container: KeyedDecodingContainer<Key>, _ key: Key, unreadable: inout Set<String>
    ) -> String? {
        let value = (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil
        if value == nil, given(container, key) { unreadable.insert(key.stringValue) }
        return value
    }
}
