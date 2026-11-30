import Foundation

/// A translation verse's cross-references, as its module JSON's
/// `verse.crossReferences` gives them and `verses.cross_references_json`
/// stores them:
///
/// ```
/// [{ "label"?: String, "offset": Int, "refs": [{ "sv": Int, "ev"?: Int }], "text"?: String }]
/// ```
///
/// - `offset` counts code points into `content.text`, as every translation
///   offset does (record 0090). A marker inside a Character is drawn at
///   that Character's end.
/// - `refs` are in the translation's own numbering, so a reader opens them
///   in that translation, unmapped (0074's link rule). `ev` is given only
///   where it differs from `sv`. They may be empty where `text` is given.
/// - `label` is the printed letter, and `text` the printed entry.
/// - At one offset, a footnote marker comes before a cross-reference.
///
/// The rules the inspection and core's reader share.
public enum LampVerseCrossReferences {
    /// Whether `reference` is a verse a cross-reference can name: BBCCCVVV
    /// in a Bible book, 1 to 66, with a chapter. A verse 0 is a psalm's
    /// title, so it is one.
    public static func isVerseReference(_ reference: Int) -> Bool {
        (1...66).contains(reference / 1_000_000) && reference / 1_000 % 1_000 > 0
    }

    /// A whole number as JSON writes one, not a fraction or a Boolean,
    /// which Foundation would read as a number; judged exactly, in an `Int`.
    ///
    /// A decimal Foundation keeps exactly (`NSDecimalNumber`, as
    /// `JSONSerialization` reads 1.000000000000000001) is whole only where
    /// its exact value is: compared as the Double nearest it, it was read as
    /// 1. A double is whole where it is integral and fits. Found by Codex.
    /// The one rule for a translation's cross-references and notes, read by
    /// the inspection and core's reader alike.
    public static func wholeNumber(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        if let decimal = number as? NSDecimalNumber {
            var exact = decimal.decimalValue
            guard !exact.isNaN else { return nil }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &exact, 0, .plain)
            guard rounded == exact else { return nil }
            // Through its digits, so one past an Int is none rather than
            // wrapped.
            return Int(NSDecimalNumber(decimal: rounded).stringValue)
        }
        if CFNumberIsFloatType(number) {
            let double = number.doubleValue
            guard double.isFinite, double.rounded() == double else { return nil }
            return Int(exactly: double)
        }
        return Int(exactly: number)
    }

    /// The code-point offsets into `text` that fall between two Characters,
    /// its start and its end among them.
    public static func characterBoundaries(in text: String) -> Set<Int> {
        var boundaries: Set<Int> = [0]
        var offset = 0
        for character in text {
            offset += character.unicodeScalars.count
            boundaries.insert(offset)
        }
        return boundaries
    }
}
