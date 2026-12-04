import Foundation

/// What a dictionary's `keyType` says about its keys, read alike by core,
/// the compiler and the phone.
public enum LampDictionaryKeyType {
    /// The key type of a dictionary keyed by its headwords, such as a Bible
    /// dictionary's articles, rather than by Strong's or a lexicon's own
    /// numbers.
    public static let headword = "headword"

    /// Whether a stored key type says the dictionary is keyed by headword:
    /// as written, ignoring case and surrounding space. None is not.
    public static func isHeadword(_ stored: String?) -> Bool {
        stored?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == headword
    }
}
