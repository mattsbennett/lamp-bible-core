import Foundation
import Testing
@testable import LampModuleKit

/// What kind of number `JSONSerialization` hands over, read the same on every
/// platform, and the reading used off Apple checked against Apple's own.
struct LampJSONNumberKindTests {
    /// JSON text, whether it is a Boolean, whether a number is held as a
    /// floating point, and its whole number and phone integer.
    static let table: [(json: String, boolean: Bool, floating: Bool?, whole: Int?, phone: Int?)] = [
        ("true", true, nil, nil, nil),
        ("false", true, nil, nil, nil),
        ("0", false, false, 0, 0),
        ("1", false, false, 1, 1),
        ("-1", false, false, -1, -1),
        ("1.0", false, true, 1, 1),
        ("1e0", false, true, 1, 1),
        ("1E2", false, true, 100, 100),
        ("1.5", false, true, nil, nil),
        ("-0.0", false, true, 0, 0),
        ("9223372036854775807", false, false, Int.max, Int.max),
        // 2^63, one past an Int.
        ("9223372036854775808", false, false, nil, nil),
        // 2^64, which Foundation keeps as a decimal.
        ("18446744073709551616", false, true, nil, nil),
        // A decimal whose nearest Double is 1: not whole, but the phone reads 1.
        ("1.000000000000000001", false, true, nil, 1),
    ]

    @Test func jsonKindsReadTheSameOnEveryPlatform() throws {
        for row in Self.table {
            let value = try Self.decoded(row.json)
            #expect(LampJSONNumber.isBoolean(value) == row.boolean, "\(row.json)")
            #expect((LampJSONNumber.number(value) == nil) == row.boolean, "\(row.json)")
            if let floating = row.floating {
                #expect(LampJSONNumber.isFloatingPoint(try #require(value as? NSNumber)) == floating, "\(row.json)")
            }
            #expect(LampJSONNumber.wholeNumber(value) == row.whole, "\(row.json)")
            #expect(LampJSONNumber.phoneInteger(value) == row.phone, "\(row.json)")
        }
        for words in [#""true""#, #""1""#, "null", "[]", "{}"] {
            let value = try Self.decoded(words)
            #expect(!LampJSONNumber.isBoolean(value), "\(words)")
            #expect(LampJSONNumber.number(value) == nil, "\(words)")
        }
        #expect(!LampJSONNumber.isBoolean(nil))
        #expect(LampJSONNumber.isBoolean(true) && LampJSONNumber.isBoolean(false))
        #expect(!LampJSONNumber.isBoolean(1) && !LampJSONNumber.isBoolean(0))
    }

    /// `phoneInteger` reads an offset as the phone's `JSONDecoder` reads an
    /// `Int`, on every platform: Linux's Foundation keeps these as decimals
    /// and converts a decimal to a Double with error, so 0.9999999999999999
    /// read as 1 there. Found by Codex. Left out: 9007199254740993.0,
    /// 9223372036854775807.0 and -9223372036854775808.0, which Apple's
    /// `JSONSerialization` holds as Doubles, so the text core stores for
    /// them is not the text given, and the decoder reads the two differently
    /// (no offset is that large).
    @Test func aPhoneIntegerIsWhatJSONDecoderReads() throws {
        struct Offset: Decodable { let offset: Int }
        for text in [
            "1", "1.0", "1e0", "1.5", "0.9999999999999999", "0.99999999999999999", "1.000000000000000001",
            "1.0000000000000002", "2.0000000000000004", "9223372036854775807", "9223372036854775808",
            "18446744073709551616", "123456789012345678901234567890", "-0.0", "-1",
            "9223372036854775295.1", "-9223372036854775808.5",
            "4.000000000000000000000000000000001",
        ] {
            let phone = try? JSONDecoder().decode(Offset.self, from: Data(#"{"offset": \#(text)}"#.utf8)).offset
            #expect(LampJSONNumber.phoneInteger(try Self.decoded(text)) == phone, "\(text)")
        }
        #expect(LampJSONNumber.double(NSDecimalNumber(string: "0.9999999999999999")) == 0.9999999999999999)
        #expect(LampJSONNumber.double(NSDecimalNumber(string: "1.0000000000000002")) == 1.0000000000000002)
        #expect(LampJSONNumber.double(NSDecimalNumber(string: "1.000000000000000001")) == 1)
        #expect(LampJSONNumber.double(NSNumber(value: 2.0000000000000004)) == 2.0000000000000004)
        #expect(LampJSONNumber.double(NSDecimalNumber.notANumber).isNaN)
    }

    /// Apple's Foundation reads `-1e500` as negative infinity, and Linux's
    /// refuses the text. A non-finite number is no whole number either way;
    /// the readers' own tests hand one over directly
    /// (`jsonWithNegativeInfinity`), so they pass on both.
    @Test func aNumberPastADoubleIsInfinityOnAppleAndRefusedElsewhere() throws {
        #if canImport(Darwin)
        #expect((try Self.decoded("-1e500") as? NSNumber)?.doubleValue == -.infinity)
        #else
        #expect(throws: (any Error).self) { try Self.decoded("-1e500") }
        #endif
        for unwritable in [-Double.infinity, .infinity, .nan] {
            #expect(LampJSONNumber.wholeNumber(NSNumber(value: unwritable)) == nil)
            #expect(LampJSONNumber.phoneInteger(NSNumber(value: unwritable)) == nil)
        }
        let infinite = try #require(try jsonWithNegativeInfinity(#"{"a": [-1e500]}"#) as? [String: [NSNumber]])
        #expect(infinite["a"]?.first?.doubleValue == -.infinity)
    }

    #if canImport(Darwin)
    /// Off Apple the kinds are read without CoreFoundation. Here both
    /// readings can run, so they are held to the same answers, over what JSON
    /// decodes to and over numbers Swift makes, an `Int8` among them, whose
    /// type code is a Boolean's.
    @Test func theReadingOffAppleAgreesWithApples() throws {
        var numbers = try Self.table.map { try #require(try Self.decoded($0.json) as? NSNumber) }
        numbers += [
            NSNumber(value: true), NSNumber(value: false), true as NSNumber, false as NSNumber,
            NSNumber(value: Int8(1)), NSNumber(value: Int8(0)), NSNumber(value: UInt8(1)), NSNumber(value: Int16(1)),
            NSNumber(value: Int64.max), NSNumber(value: UInt64.max), NSNumber(value: Float(1)), NSNumber(value: Float(1.5)),
            NSNumber(value: Double.nan), NSNumber(value: -Double.infinity), 1 as NSNumber, 1.0 as NSNumber,
            NSDecimalNumber(string: "2.5"), NSDecimalNumber(string: "2"),
        ]
        for number in numbers {
            let label = "\(number) (\(String(cString: number.objCType)))"
            #expect(LampJSONNumber.portableIsBoolean(number) == LampJSONNumber.isBoolean(number), "\(label)")
            if !LampJSONNumber.isBoolean(number) {
                #expect(LampJSONNumber.portableIsFloatingPoint(number) == LampJSONNumber.isFloatingPoint(number), "\(label)")
            }
        }
    }
    #endif

    private static func decoded(_ json: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
    }
}

/// Decoded JSON in which each `-1e500` is a negative infinity, as Apple's
/// Foundation reads it, on every platform: Linux's refuses the text. For
/// tests of a number JSON cannot hold.
func jsonWithNegativeInfinity(_ text: String) throws -> Any {
    let marker = "lamp-test-negative-infinity"
    let stand = text.replacingOccurrences(of: "-1e500", with: "\"\(marker)\"")
    func infinite(_ value: Any) -> Any {
        switch value {
        case let string as String where string == marker: NSNumber(value: -Double.infinity)
        case let array as [Any]: array.map(infinite)
        case let object as [String: Any]: object.mapValues(infinite)
        default: value
        }
    }
    return infinite(try JSONSerialization.jsonObject(with: Data(stand.utf8), options: .fragmentsAllowed))
}

extension LampJSONNumberKindTests {
    /// A range holds a decimal by its exact value, not by the Double nearest
    /// it. Found by Codex.
    @Test func aRangeHoldsADecimalExactly() throws {
        let unit: ClosedRange<Double> = 0...1
        for (text, inside) in [
            ("0", true), ("1", true), ("0.5", true), ("1.0", true), ("-0.0", true),
            ("1.00000000000000011101", false), ("-0.000000000000000000001", false),
            ("0.99999999999999999999", true), ("1.5", false), ("-1", false),
        ] {
            let number = try #require(LampJSONNumber.number(try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)))
            #expect(LampJSONNumber.number(number, isIn: unit) == inside, "\(text)")
        }
        #expect(LampJSONNumber.number(NSDecimalNumber(string: "-0.0000000000000000000001"), isIn: 0...Double.infinity) == false)
        #expect(LampJSONNumber.number(NSDecimalNumber(string: "1e30"), isIn: 0...Double.infinity))
        #expect(!LampJSONNumber.number(NSDecimalNumber.notANumber, isIn: 0...Double.infinity))
        #expect(!LampJSONNumber.number(NSNumber(value: Double.infinity), isIn: 0...Double.infinity))
        #expect(!LampJSONNumber.number(NSNumber(value: Double.nan), isIn: 0...1))
    }
}
