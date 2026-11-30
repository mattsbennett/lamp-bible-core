import Foundation

/// The one reading of a whole number in decoded JSON, for every module part
/// that takes one: a translation's cross-references, notes and poetry lines,
/// a commentary's offsets and passages, and a commentary series' book
/// numbers and years, in the compilers, the inspection and core's readers.
public enum LampJSONNumber {
    /// A whole number as JSON writes one, not a fraction or a Boolean,
    /// which Foundation would read as a number; judged exactly, in an `Int`.
    ///
    /// A decimal Foundation keeps exactly (`NSDecimalNumber`, as
    /// `JSONSerialization` reads 1.000000000000000001) is whole only where
    /// its exact value is: compared as the Double nearest it, it was read as
    /// 1. A double is whole where it is finite, integral and fits; an
    /// integer where it fits. Found by Codex, reviewing the translation
    /// track's commit 7; the poetry lines, the commentary blocks and the
    /// series compiler kept rounded copies until they were moved here.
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

    /// A number as the phone's `JSONDecoder` reads an `Int`: exactly where
    /// `wholeNumber` reads one, and otherwise by the nearest Double, where
    /// that is finite, integral and fits, so 1.000000000000000001 is 1. Not
    /// a Boolean. For judging only what the phone can decode, which a module
    /// is refused for failing (record 0090, refuse only what the phone
    /// cannot read): a commentary's older-reader text and a translation
    /// note's markers. What core draws keeps to `wholeNumber`.
    public static func phoneInteger(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        if let whole = wholeNumber(number) { return whole }
        let double = number.doubleValue
        guard double.isFinite, double.rounded() == double else { return nil }
        return Int(exactly: double)
    }
}
