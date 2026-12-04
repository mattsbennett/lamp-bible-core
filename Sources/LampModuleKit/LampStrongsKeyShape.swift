import Foundation

/// The shape of a Strong's key, read alike by core's lookups and the module
/// inspector, which cannot reach LampCore: `LampStrongsKey` forwards here.
public enum LampStrongsKeyShape {
    /// Keeps the language and suffix while removing case and numeric zero padding.
    /// String operations avoid treating two overflowing numbers as the same key.
    public static func normalized(_ key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let prefix: String
        if trimmed.hasPrefix("TH") {
            prefix = "TH"
        } else if trimmed.hasPrefix("H") || trimmed.hasPrefix("G") {
            prefix = String(trimmed.prefix(1))
        } else {
            prefix = ""
        }
        let rest = trimmed.dropFirst(prefix.count)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return trimmed }
        let unpadded = digits.drop { $0 == "0" }
        return prefix + (unpadded.isEmpty ? "0" : String(unpadded))
            + String(rest.dropFirst(digits.count))
    }

    /// The key a query names when it is nothing but a Strong's key, G, H or
    /// TH, its number, and at most one letter after it ("G26", "h0430",
    /// "H1234a", "TH8799"), normalized. Nil for anything else, so a word such
    /// as "Galatians" stays a word.
    public static func typedKey(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let prefix = trimmed.hasPrefix("TH") ? "TH"
            : trimmed.first == "H" || trimmed.first == "G" ? String(trimmed.prefix(1)) : nil
        guard let prefix else { return nil }
        let rest = trimmed.dropFirst(prefix.count)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        let suffix = rest.dropFirst(digits.count)
        guard !digits.isEmpty, digits.count <= 5, suffix.count <= 1,
              suffix.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        return normalized(trimmed)
    }
}
