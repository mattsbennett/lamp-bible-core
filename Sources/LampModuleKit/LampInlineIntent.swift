import Foundation

/// Foundation's inline presentation intents (emphasis, code, strikethrough)
/// for where Foundation has none: Linux's has `AttributedString` but not the
/// attributes Apple's Markdown parser sets.
///
/// Compiled on every platform, so the Mac's tests hold its raw values and
/// its attribute's name to Apple's own. Off Apple, it stands under
/// Foundation's names: `InlinePresentationIntent`, the attribute
/// `AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute`,
/// and a run's `inlinePresentationIntent`. So core marks emphasis the same
/// way on every platform, and a reader written against Apple's names reads
/// it unchanged.
public struct LampInlineIntent: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let emphasized = Self(rawValue: 1 << 0)
    public static let stronglyEmphasized = Self(rawValue: 1 << 1)
    public static let code = Self(rawValue: 1 << 2)
    public static let strikethrough = Self(rawValue: 1 << 5)
    public static let softBreak = Self(rawValue: 1 << 6)
    public static let lineBreak = Self(rawValue: 1 << 7)
    public static let inlineHTML = Self(rawValue: 1 << 8)
    public static let blockHTML = Self(rawValue: 1 << 9)

    /// The name of the attribute that holds a run's intent: Foundation's.
    static let attributeName = "NSInlinePresentationIntent"
}

#if canImport(Darwin)
/// The attribute holding a run's `LampInlineIntent`, which on Apple only the
/// tests use. Public, it would trap: it shares Foundation's attribute name, so
/// a run's `inlinePresentationIntent` would find a `LampInlineIntent` where
/// it casts to Foundation's type. Found by Codex.
enum LampInlineIntentAttribute: CodableAttributedStringKey {
    typealias Value = LampInlineIntent
    static let name = LampInlineIntent.attributeName
}
#else
/// The attribute holding a run's `LampInlineIntent`, under Foundation's
/// attribute name.
public enum LampInlineIntentAttribute: CodableAttributedStringKey {
    public typealias Value = LampInlineIntent
    public static let name = LampInlineIntent.attributeName
}

public typealias InlinePresentationIntent = LampInlineIntent

public extension AttributeScopes.FoundationAttributes {
    typealias InlinePresentationIntentAttribute = LampInlineIntentAttribute
}

public extension AttributeScopes {
    /// Where a run's `inlinePresentationIntent` is found off Apple.
    struct LampInlineAttributes: AttributeScope {
        public let inlinePresentationIntent: LampInlineIntentAttribute
    }

    var lampInline: LampInlineAttributes.Type { LampInlineAttributes.self }
}

public extension AttributeDynamicLookup {
    subscript<T: AttributedStringKey>(
        dynamicMember keyPath: KeyPath<AttributeScopes.LampInlineAttributes, T>
    ) -> T {
        self[T.self]
    }
}
#endif
