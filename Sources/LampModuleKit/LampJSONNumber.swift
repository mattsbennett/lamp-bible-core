import Foundation

/// The one reading of a whole number in decoded JSON, for every module part
/// that takes one: a translation's cross-references, notes and poetry lines,
/// a commentary's offsets and passages, and a commentary series' book
/// numbers and years, in the compilers, the inspection and core's readers.
/// Also what kind of number `JSONSerialization` handed over, which only
/// Apple's CoreFoundation can be asked directly.
///
/// Platforms differ before any of this runs: Apple's `JSONSerialization`
/// keeps as a Double some numbers Linux's keeps as an exact decimal, so
/// 0.99999999999999999 is the whole number 1 on Apple and no whole number on
/// Linux, the stricter reading. Text Apple has already rounded can't be
/// read back. Where a bound decides, a decimal is compared exactly
/// (`number(_:isIn:)`), and a phone integer asks the decoder; `double(_:)`
/// is otherwise the nearest Double.
public enum LampJSONNumber {
    /// Whether a decoded JSON value is `true` or `false`. Foundation hands a
    /// Boolean over as an `NSNumber`, which also reads as 1 or 0.
    public static func isBoolean(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        #if canImport(Darwin)
        return CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        return portableIsBoolean(number)
        #endif
    }

    /// A decoded JSON number, not a Boolean.
    public static func number(_ value: Any?) -> NSNumber? {
        guard let number = value as? NSNumber, !isBoolean(number) else { return nil }
        return number
    }

    /// A number as the nearest Double, which is how Swift's `JSONDecoder`
    /// reads one. A decimal goes through its digits: Linux's Foundation
    /// converts one with error, reading 1.0000000000000002 as
    /// 1.0000000000000004 and 0.9999999999999999 as 1, and it keeps as
    /// decimals numbers Apple's keeps as doubles. Found by Codex.
    public static func double(_ number: NSNumber) -> Double {
        if let decimal = number as? NSDecimalNumber, let double = Double(decimal.stringValue) { return double }
        return number.doubleValue
    }

    /// Whether a finite number lies in a range. A decimal is compared
    /// exactly: the Double nearest it can round it into the range, as
    /// 1.00000000000000011101 rounds to 1. Found by Codex. The bounds are
    /// compared as the decimals their shortest text spells.
    public static func number(_ number: NSNumber, isIn range: ClosedRange<Double>) -> Bool {
        guard let exact = number as? NSDecimalNumber else {
            let double = number.doubleValue
            return double.isFinite && range.contains(double)
        }
        guard !exact.decimalValue.isNaN else { return false }
        if range.lowerBound.isFinite, exact.compare(NSDecimalNumber(string: "\(range.lowerBound)")) == .orderedAscending {
            return false
        }
        if range.upperBound.isFinite, exact.compare(NSDecimalNumber(string: "\(range.upperBound)")) == .orderedDescending {
            return false
        }
        return true
    }

    /// Whether a number that is not a Boolean is held as a binary floating
    /// point, as `JSONSerialization` holds `1.0`, `1e0` and the decimals it
    /// keeps exactly, rather than as an integer.
    public static func isFloatingPoint(_ number: NSNumber) -> Bool {
        #if canImport(Darwin)
        return CFNumberIsFloatType(number)
        #else
        return portableIsFloatingPoint(number)
        #endif
    }

    /// Off Apple, a Boolean is an instance of the class Foundation gives
    /// `true`, on Linux as on Apple. Its type code would not do: on Apple
    /// an `Int8` has a Boolean's.
    static func portableIsBoolean(_ number: NSNumber) -> Bool {
        type(of: number) == type(of: NSNumber(value: true))
    }

    /// Off Apple, a floating point is a number whose type code is a
    /// double's or a float's.
    static func portableIsFloatingPoint(_ number: NSNumber) -> Bool {
        let code = number.objCType.pointee
        return code == CChar(UInt8(ascii: "d")) || code == CChar(UInt8(ascii: "f"))
    }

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
        guard let number = number(value) else { return nil }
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
        if isFloatingPoint(number) {
            let double = number.doubleValue
            guard double.isFinite, double.rounded() == double else { return nil }
            return Int(exactly: double)
        }
        return Int(exactly: number)
    }

    /// A number as the phone's `JSONDecoder` reads an `Int`: exactly where
    /// `wholeNumber` reads one, and otherwise as `JSONDecoder` reads the text
    /// `JSONSerialization` stores for it, so 1.000000000000000001 is 1. Not
    /// a Boolean. For judging only what the phone can decode, which a module
    /// is refused for failing (record 0090, refuse only what the phone
    /// cannot read): a commentary's older-reader text and a translation
    /// note's markers. What core draws keeps to `wholeNumber`.
    ///
    /// The decoder is asked, not modelled: the nearest Double misjudges a
    /// fraction near Int's ends, such as 9223372036854775295.1, which rounds
    /// to a whole Double the decoder still refuses. Found by Codex. Only a
    /// number that is not whole gets that far.
    public static func phoneInteger(_ value: Any?) -> Int? {
        guard let number = number(value) else { return nil }
        if let whole = wholeNumber(number) { return whole }
        // JSONSerialization raises, past any `try?`, on a number JSON cannot
        // hold.
        guard double(number).isFinite,
              let stored = try? JSONSerialization.data(withJSONObject: number, options: .fragmentsAllowed) else { return nil }
        return try? JSONDecoder().decode(Int.self, from: stored)
    }
}
