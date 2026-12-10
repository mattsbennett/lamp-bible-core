import Foundation

/// Whether two property-list values, as `UserDefaults` and
/// `PropertyListSerialization` hand them out, are the same value.
///
/// On Apple that is `NSObject.isEqual`, which compares the bridged objects by
/// value. Off Apple a Swift `String`, `Int` or dictionary is no `NSObject`, so
/// that question answers false for two equal values, and settings unchanged
/// since a pass planned would read as changed during it.
///
/// The portable body compares each value's exact form (`Exact`): a string by
/// its UTF-8 bytes, so two spellings Swift's `==` finds equal stay apart, as
/// `isEqual` keeps them; a number as a whole signed or unsigned integer where
/// it is one, a `Bool` as 0 or 1 and a fraction by its bits, so large
/// integers never round together and an unchanged NaN equals itself; data and
/// dates as stored; arrays in order; and dictionaries by key, keys compared
/// as Swift compares strings, since Apple bridges a Swift dictionary's keys
/// with Swift's own equality and finds two spellings one key. The Mac's
/// tests hold it to `isEqual` over a table of values, edges included. Only
/// what a property list can hold has an exact form: anything else is unequal
/// to everything.
public enum LampPropertyListEquality {
    public static func same(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case (let left?, let right?):
            #if canImport(Darwin)
            return (left as? NSObject)?.isEqual(right) == true
            #else
            return portablySame(left, right)
            #endif
        default: return false
        }
    }

    /// Two dictionaries with the same keys holding the same values.
    public static func same(_ lhs: [String: Any], _ rhs: [String: Any]) -> Bool {
        #if canImport(Darwin)
        return NSDictionary(dictionary: lhs).isEqual(to: rhs)
        #else
        return portablySame(lhs, rhs)
        #endif
    }

    static func portablySame(_ lhs: Any, _ rhs: Any) -> Bool {
        guard let left = Exact(lhs), let right = Exact(rhs) else { return false }
        return left == right
    }

    /// A property-list value in a form two equal values share exactly.
    indirect enum Exact: Equatable {
        case string([UInt8])
        case signed(Int64)
        /// Only above `Int64.max`: below it a whole number is `signed`.
        case unsigned(UInt64)
        /// A number with a fraction, or too large to be whole, by its bits,
        /// with every NaN one NaN.
        case fraction(UInt64)
        case data(Data)
        case date(UInt64)
        case array([Exact])
        case dictionary([String: Exact])

        init?(_ value: Any) {
            switch value {
            case let string as String: self = .string(Array(string.utf8))
            case let string as NSString: self = .string(Array((string as String).utf8))
            case let data as Data: self = .data(data)
            case let date as Date: self = .date(date.timeIntervalSinceReferenceDate.bitPattern)
            case let dictionary as [String: Any]:
                var exact: [String: Exact] = [:]
                for (key, value) in dictionary {
                    guard let form = Exact(value) else { return nil }
                    exact[key] = form
                }
                self = .dictionary(exact)
            case let array as [Any]:
                var exact: [Exact] = []
                for element in array {
                    guard let form = Exact(element) else { return nil }
                    exact.append(form)
                }
                self = .array(exact)
            default:
                guard let number = Self.number(value) else { return nil }
                self = number
            }
        }

        private static func number(_ value: Any) -> Exact? {
            switch value {
            case let bool as Bool: .signed(bool ? 1 : 0)
            case let int as Int: .signed(Int64(int))
            case let int as Int64: .signed(int)
            case let int as Int32: .signed(Int64(int))
            case let int as UInt: whole(UInt64(int))
            case let int as UInt64: whole(int)
            case let double as Double: real(double)
            case let float as Float: real(Double(float))
            case let number as NSNumber: bridged(number)
            default: nil
            }
        }

        private static func whole(_ value: UInt64) -> Exact {
            value <= UInt64(Int64.max) ? .signed(Int64(value)) : .unsigned(value)
        }

        /// A double as the whole number it is, where it is one in range, so
        /// 1 and 1.0 agree, as `NSNumber` has them.
        private static func real(_ value: Double) -> Exact {
            if value.isNaN { return .fraction(Double.nan.bitPattern) }
            if value.rounded() == value {
                if value >= -0x1p63, value < 0x1p63 { return .signed(Int64(value)) }
                if value >= 0, value < 0x1p64 { return .unsigned(UInt64(value)) }
            }
            return .fraction(value.bitPattern)
        }

        private static func bridged(_ number: NSNumber) -> Exact {
            switch String(cString: number.objCType) {
            case "f", "d": real(number.doubleValue)
            case "Q", "L", "I", "S", "C": whole(number.uint64Value)
            default: .signed(number.int64Value)
            }
        }
    }
}
