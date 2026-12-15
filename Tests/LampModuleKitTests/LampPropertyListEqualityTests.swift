import Foundation
@testable import LampModuleKit
import LampTestSupport
import Testing

/// The portable comparison of property-list values, held to Apple's
/// `isEqual` on the Mac, and to the same answers off Apple, where a Swift
/// value is no `NSObject` and `isEqual` can't be asked.
struct LampPropertyListEqualityTests {
    struct Case: CustomStringConvertible, @unchecked Sendable {
        let lhs: Any
        let rhs: Any
        let same: Bool
        var description: String { "\(lhs) vs \(rhs)" }
    }

    static let cases: [Case] = [
        Case(lhs: "a", rhs: "a", same: true),
        Case(lhs: "a", rhs: "b", same: false),
        Case(lhs: NSString(string: "a"), rhs: "a", same: true),
        Case(lhs: 1, rhs: 1, same: true),
        Case(lhs: 1, rhs: 1.0, same: true),
        Case(lhs: 1, rhs: 2, same: false),
        Case(lhs: NSNumber(value: 3), rhs: 3, same: true),
        Case(lhs: Int64(7), rhs: 7, same: true),
        Case(lhs: Int64(9_007_199_254_740_992), rhs: Int64(9_007_199_254_740_993), same: false),
        Case(lhs: Int64(9_007_199_254_740_993), rhs: Int64(9_007_199_254_740_993), same: true),
        Case(lhs: 2.5, rhs: 2.5, same: true),
        Case(lhs: 2.5, rhs: 2, same: false),
        Case(lhs: UInt64(1) << 63, rhs: (UInt64(1) << 63) + 1, same: false),
        Case(lhs: UInt64(1) << 63, rhs: UInt64(1) << 63, same: true),
        Case(lhs: Double.nan, rhs: Double.nan, same: true),
        Case(lhs: Double.nan, rhs: 1.0, same: false),
        Case(lhs: -0.0, rhs: 0.0, same: true),
        Case(lhs: Double.infinity, rhs: Double.infinity, same: true),
        Case(lhs: Double.infinity, rhs: -Double.infinity, same: false),
        // Spellings Swift's `==` takes for one string, kept apart by bytes.
        Case(lhs: "K", rhs: "\u{212A}", same: false),
        Case(lhs: "\u{E9}", rhs: "e\u{301}", same: false),
        // As keys, Apple finds them one, comparing a Swift dictionary's keys
        // as Swift does.
        Case(lhs: ["K": 1] as [String: Any], rhs: ["\u{212A}": 1] as [String: Any], same: true),
        Case(lhs: ["k": "K"] as [String: Any], rhs: ["k": "\u{212A}"] as [String: Any], same: false),
        Case(lhs: true, rhs: true, same: true),
        Case(lhs: true, rhs: false, same: false),
        Case(lhs: true, rhs: 1, same: true),
        Case(lhs: false, rhs: 0, same: true),
        Case(lhs: "1", rhs: 1, same: false),
        Case(lhs: Data([1, 2]), rhs: Data([1, 2]), same: true),
        Case(lhs: Data([1, 2]), rhs: Data([2, 1]), same: false),
        Case(lhs: Date(timeIntervalSince1970: 5), rhs: Date(timeIntervalSince1970: 5), same: true),
        Case(lhs: Date(timeIntervalSince1970: 5), rhs: Date(timeIntervalSince1970: 6), same: false),
        Case(lhs: [1, "a"] as [Any], rhs: [1, "a"] as [Any], same: true),
        Case(lhs: [1, "a"] as [Any], rhs: ["a", 1] as [Any], same: false),
        Case(lhs: [1] as [Any], rhs: [1, 1] as [Any], same: false),
        Case(lhs: ["k": 1] as [String: Any], rhs: ["k": 1] as [String: Any], same: true),
        Case(lhs: ["k": 1] as [String: Any], rhs: ["k": 2] as [String: Any], same: false),
        Case(lhs: ["k": 1] as [String: Any], rhs: ["j": 1] as [String: Any], same: false),
        Case(lhs: ["k": 1] as [String: Any], rhs: ["k": 1, "j": 2] as [String: Any], same: false),
        Case(
            lhs: ["k": ["n": [1, "x"] as [Any]] as [String: Any]] as [String: Any],
            rhs: ["k": ["n": [1, "x"] as [Any]] as [String: Any]] as [String: Any],
            same: true
        ),
        Case(lhs: "a", rhs: ["a"] as [Any], same: false),
    ]

    @Test(arguments: cases)
    func theValuesAreComparedByValue(_ pair: Case) {
        #expect(LampPropertyListEquality.portablySame(pair.lhs, pair.rhs) == pair.same)
        #expect(LampPropertyListEquality.portablySame(pair.rhs, pair.lhs) == pair.same, "either way round")
        #expect(LampPropertyListEquality.same(pair.lhs, pair.rhs) == pair.same)
        #if canImport(Darwin)
        #expect((pair.lhs as? NSObject)?.isEqual(pair.rhs) == pair.same, "as Apple answers")
        #endif
    }

    @Test func nothingIsOnlyTheSameAsNothing() {
        #expect(LampPropertyListEquality.same(nil, nil))
        #expect(!LampPropertyListEquality.same(1, nil))
        #expect(!LampPropertyListEquality.same(nil, "a"))
    }

    /// What a pass compares: settings read back from `UserDefaults` against
    /// the same settings as they were planned.
    @Test func settingsReadBackFromUserDefaultsAreTheSameAsTheyWereWritten() throws {
        let temporary = TemporaryDefaults("lamp-plist-equality-")
        let defaults = temporary.defaults
        let name = temporary.name
        defer { temporary.remove() }
        let settings: [String: Any] = [
            "size": 17, "scale": 1.25, "on": true, "face": "Charter",
            "tags": ["a", "b"], "nested": ["k": 1],
        ]
        defaults.setPersistentDomain(settings, forName: name)
        let read = try #require(defaults.persistentDomain(forName: name))
        #expect(LampPropertyListEquality.same(read, settings))
        #expect(!LampPropertyListEquality.same(read, settings.merging(["size": 18]) { $1 }))
    }
}
