import Foundation
import LampModuleKit
import Testing

/// A lexicon's keys as a reader matches them: a key a Strong's lookup will
/// never open in a headword dictionary, and two keys a case-blind lookup
/// takes for one, are warned of where they are written (record 0144).
struct LampDictionaryKeyCheckTests {
    private func issues(keyType: String?, keys: [String]) throws -> ModuleInspection {
        let keyTypeField = keyType.map { #", "keyType": "\#($0)""# } ?? ""
        let entries = keys.map { #"{"key": "\#($0)", "lemma": "\#($0)", "senses": [{"definition": "d"}]}"# }
            .joined(separator: ", ")
        return try ModuleJSONInspector().inspect(Data("""
        {
          "meta": {"schemaVersion": "2.1", "id": "d", "type": "dictionary", "name": "D"\(keyTypeField)},
          "entries": [\(entries)]
        }
        """.utf8))
    }

    @Test func aStrongsShapedKeyInAHeadwordDictionaryIsWarnedOfAndStillCompiles() throws {
        let result = try issues(keyType: "headword", keys: ["agape", "G0026", "Galatians"])
        #expect(result.canCompile)
        let warnings = result.issues.filter { $0.severity == .warning && $0.message.contains("Strong's") }
        #expect(warnings.map(\.path) == ["/entries/1/key"])
    }

    @Test func aStrongsDictionarysKeysAreNotWarnedOf() throws {
        let result = try issues(keyType: "strongs", keys: ["G26", "H1"])
        #expect(result.issues.filter { $0.message.contains("Strong's") || $0.message.contains("case") }.isEmpty)
    }

    @Test func twoKeysEqualButForCaseAreWarnedOfAndAccentedLettersAreNot() throws {
        let result = try issues(keyType: nil, keys: ["Abba", "abba", "Élan", "élan"])
        #expect(result.canCompile)
        let warnings = result.issues.filter { $0.severity == .warning && $0.message.contains("only in case") }
        // NOCASE folds ASCII letters alone, so É and é are two keys to it.
        #expect(warnings.map(\.path) == ["/entries/1/key"])
    }

    /// NOCASE compares bytes: a composed é and an e with a combining accent
    /// are two keys to it, though Swift calls them equal. Found by Codex.
    @Test func keysEqualOnlyAsUnicodeAreNotWarnedOf() throws {
        let result = try issues(keyType: nil, keys: ["Caf\u{E9}", "CAFE\u{301}"])
        #expect(result.issues.filter { $0.message.contains("only in case") }.isEmpty)
    }

    /// A key is stored up to its first NUL, so it is checked as stored.
    /// Found by Codex.
    @Test func aKeyIsCheckedAsStoredUpToANul() throws {
        let result = try issues(keyType: "headword", keys: ["G26\\u0000suffix"])
        #expect(result.issues.contains { $0.severity == .warning && $0.message.contains("Strong's") })
    }
}
