import Foundation

/// Which of the entries and senses a plain Strong's number opens a word's
/// lettered number means.
///
/// A word keeps the plain number every lexicon is looked up by (`strongs`)
/// and, where the text letters it, the lettered one beside it (`subKey`,
/// `LampVerseAnnotation`). The lookup is unchanged; this only says where in
/// what it found to open: the sense that names the lettered number in its
/// `subMeanings` (TBESG's Joshua, `G2424K`), or else the entry a lettered
/// mapping row names (`H1254A` to BDB's "create", not "be fat"). It never
/// filters or reorders, and says nothing when nothing matches: the lexicon
/// opens at the top, as before.
public enum LampSubMeaning {
    /// Where to open: the entry, and the sense by its row in the entry's
    /// `outline` when a sense names the number.
    public struct Pick: Equatable, Sendable {
        public let moduleID: String
        public let entryID: String
        public let outlineRow: Int?

        public init(moduleID: String, entryID: String, outlineRow: Int? = nil) {
            self.moduleID = moduleID
            self.entryID = entryID
            self.outlineRow = outlineRow
        }
    }

    /// The lettered number for one plain key of a word: `subKey` is
    /// comma-aligned with `strongs`, so a two-stem word's `H559A,H413` gives
    /// `H559A` for H559 and nothing for H413. Nil where the word has no
    /// lettered number for that key, or the two lists do not line up.
    public static func key(for strongsKey: String, strongs: String?, subKey: String?) -> String? {
        guard let strongs, let subKey else { return nil }
        // Empty fields kept, so the two lists line up position for position.
        let plain = strongs.split(separator: ",", omittingEmptySubsequences: false)
            .map { LampStrongsKey.normalized(trimmed($0).uppercased()) }
        let lettered = subKey.split(separator: ",", omittingEmptySubsequences: false).map(trimmed)
        guard plain.count == lettered.count,
              let index = plain.firstIndex(of: LampStrongsKey.normalized(trimmed(strongsKey).uppercased())) else {
            return nil
        }
        let candidate = lettered[index]
        // A lettered number is its own plain number and one letter: H123A is
        // not H12's.
        guard let letter = candidate.unicodeScalars.last,
              ("A"..."Z").contains(letter) || ("a"..."z").contains(letter),
              LampStrongsKey.normalized(String(candidate.dropLast()).uppercased()) == plain[index] else {
            return nil
        }
        return candidate
    }

    /// From `entries`, the lookup's own results in its order, the sense that
    /// names `subKey`, compared exactly (`H2148z` and `H2148Z` are two
    /// people); else the first entry whose key is among `letteredTargets`, the
    /// targets a lettered mapping row gives (`LampLibrary.lexiconMappings`
    /// with the lettered key). Nil when neither matches.
    public static func pick(
        subKey: String,
        entries: [LampDictionaryResult],
        letteredTargets: [String] = []
    ) -> Pick? {
        for entry in entries {
            if let row = entry.outline.firstIndex(where: { $0.sense.subMeanings.contains(subKey) }) {
                return Pick(moduleID: entry.moduleID, entryID: entry.entryID, outlineRow: row)
            }
        }
        let targets = Set(letteredTargets.map { trimmed($0).uppercased() })
        guard !targets.isEmpty,
              let entry = entries.first(where: { targets.contains($0.key.uppercased()) }) else { return nil }
        return Pick(moduleID: entry.moduleID, entryID: entry.entryID)
    }

    private static func trimmed<Text: StringProtocol>(_ value: Text) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
