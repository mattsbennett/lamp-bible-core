import Foundation
import Testing
@testable import LampModuleKit

/// Foundation's inline intents as core defines them for where Foundation
/// does not, held to Apple's own.
struct LampInlineIntentTests {
    /// Each intent and its raw value, by the name Foundation gives it.
    static let intents: [(name: String, intent: LampInlineIntent)] = [
        ("emphasized", .emphasized), ("stronglyEmphasized", .stronglyEmphasized), ("code", .code),
        ("strikethrough", .strikethrough), ("softBreak", .softBreak), ("lineBreak", .lineBreak),
        ("inlineHTML", .inlineHTML), ("blockHTML", .blockHTML),
    ]

    #if canImport(Darwin)
    /// Every intent Apple's Foundation has, at the same raw value, and the
    /// attribute under the same name, so a run reads the same off Apple.
    @Test func theIntentsAreApplesOwn() {
        let apple: [String: InlinePresentationIntent] = [
            "emphasized": .emphasized, "stronglyEmphasized": .stronglyEmphasized, "code": .code,
            "strikethrough": .strikethrough, "softBreak": .softBreak, "lineBreak": .lineBreak,
            "inlineHTML": .inlineHTML, "blockHTML": .blockHTML,
        ]
        #expect(Set(Self.intents.map(\.name)) == Set(apple.keys))
        for (name, intent) in Self.intents {
            #expect(intent.rawValue == apple[name]?.rawValue, "\(name)")
        }
        #expect(LampInlineIntentAttribute.name == AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.name)
    }
    #endif

    /// The intents are distinct flags, which a run unions as words nest.
    @Test func eachIntentIsAFlagOfItsOwn() {
        let all = Self.intents.reduce(into: LampInlineIntent()) { $0.formUnion($1.intent) }
        #expect(all.rawValue.nonzeroBitCount == Self.intents.count)
        for (name, intent) in Self.intents {
            #expect(intent.rawValue.nonzeroBitCount == 1, "\(name)")
        }
    }

    /// A run holds its intent under the attribute, and off Apple under
    /// Foundation's names too.
    @Test func aRunHoldsItsIntent() {
        var text = AttributedString("bold")
        text[LampInlineIntentAttribute.self] = [.stronglyEmphasized, .emphasized]
        #expect(text.runs.first?[LampInlineIntentAttribute.self] == [.stronglyEmphasized, .emphasized])
        #if !canImport(Darwin)
        #expect(text.runs.first?.inlinePresentationIntent == [.stronglyEmphasized, .emphasized])
        text.inlinePresentationIntent = .code
        #expect(text.runs.first?[AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self] == .code)
        #endif
    }
}
