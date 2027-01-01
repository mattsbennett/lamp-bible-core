import Foundation

/// An id Lamp stores or a link names, compared by the one rule every id is
/// compared by: byte for byte, as its UTF-8.
///
/// The rule covers a commentary unit's row id and declared id, a
/// front-matter section's id, a block's id and the outline's keys built
/// from them. SQLite compares `TEXT` by its bytes, and the stored JSON holds
/// an id as the bytes it was written in, so `café` written composed (`é`,
/// U+00E9) and decomposed (`e` and U+0301) are two ids. Swift's `String`
/// compares and hashes canonically equivalent text as equal, so a `String`
/// key took the two for one: a unit's parent that differed from a unit on
/// the page only in its form was taken for that unit and never read, and a
/// link to one of two such ids could open the other. Kept in a
/// `LampExactID`, an id is equal only to the same bytes, as SQLite has it.
public struct LampExactID: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let string: String

    public init(_ string: String) {
        self.string = string
    }

    public static func == (lhs: LampExactID, rhs: LampExactID) -> Bool {
        lhs.string.utf8.elementsEqual(rhs.string.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(string.utf8.count)
        for byte in string.utf8 { hasher.combine(byte) }
    }

    /// In the order SQLite's `BINARY` collation sorts the same ids.
    public static func < (lhs: LampExactID, rhs: LampExactID) -> Bool {
        lhs.string.utf8.lexicographicallyPrecedes(rhs.string.utf8)
    }

    public var description: String { string }

    /// Whether two ids are one by this rule.
    public static func same(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (lhs?, rhs?): LampExactID(lhs) == LampExactID(rhs)
        default: false
        }
    }

    /// Whether a key of one is a key of the other in other bytes: two ids
    /// that a join of the dictionaries would make one entry of. Two values
    /// that are `harmless` to join don't count.
    package static func respells<Ours, Theirs>(
        _ ours: [String: Ours], _ theirs: [String: Theirs], unless harmless: (Ours, Theirs) -> Bool = { _, _ in false }
    ) -> Bool {
        theirs.contains { key, theirs in
            ours.index(forKey: key).map { !same(ours[$0].key, key) && !harmless(ours[$0].value, theirs) } == true
        }
    }
}
