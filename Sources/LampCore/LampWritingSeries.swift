import Foundation

/// A writing's series, as its writer names it.
///
/// A series is stored as it was typed, as a kind is, and told apart folded:
/// "Parables of the Kingdom" and "parables of the  kingdom" are one series,
/// so a list grouped by series or filtered to one holds both. Unlike a kind,
/// a series has no suggestions and no old names to snap to.
public enum LampWritingSeries {
    /// The series as shown: its name with the spaces around it trimmed, or
    /// nil for none.
    public static func name(_ stored: String?) -> String? {
        let name = stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    /// What tells one series from another: case and runs of spaces aside.
    public static func foldedKey(_ stored: String?) -> String? {
        name(stored).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
    }

    /// The spelling each series a library holds is shown in, by its folded
    /// key: the one more of its writings use, a tie to the earlier in order,
    /// as `LampWritingCategory.spellingsHeld` names a kind.
    public static func spellingsHeld(_ stored: [String?]) -> [String: String] {
        LampWritingCategory.mostUsedSpellings(stored.compactMap(name), key: foldedKey)
    }
}
