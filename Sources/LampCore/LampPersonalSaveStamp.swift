import Foundation

/// When a save or a deletion made on this device is dated: the item's own
/// modification second, and the time the deletion ledger records for it.
///
/// Both come from one stamp, in milliseconds, so the two never disagree. A
/// save dated a second ahead of the clock with its presence left at the clock
/// fell, in the ledger, to the reading that assumes the end of the second, and
/// a deletion made in between came back. A save dated as the copy it followed
/// tied with it, which sync takes for a conflict.
///
/// A copy carried in by sync is not stamped: it keeps its own second.
public enum LampPersonalSaveStamp {
    /// A save's stamp: now, but in a later second than the stored copy it
    /// replaces and than the deletion it follows, and past that second's first
    /// millisecond. The item is stored as this
    /// stamp's second and its presence recorded at the stamp itself, so the
    /// ledger compares that save exactly. `saveStamp` in the model.
    public static func save(now: Int64, storedSecond: Int?, deletedAt: Int64?) -> Int64 {
        let deletionSecond = deletedAt.map { floorDivision($0, by: 1_000) }
        let floor: Int64? = switch (storedSecond.map(Int64.init), deletionSecond) {
        case let (stored?, deleted?): max(stored, deleted)
        case let (stored?, nil): stored
        case let (nil, deleted): deleted
        }
        guard let floor else { return now }
        // Past the next second's first millisecond, which a deletion of that
        // copy takes when the ledger has no exact record of its save: an edit
        // made after such a deletion elsewhere then outranks it, not ties.
        let boundary = startOfSecond(after: floor)
        return max(now, boundary >= latest ? latest : boundary + 1)
    }

    /// A deletion's stamp: now, but after the save it removes, so the
    /// deletion outranks that copy whichever way the ledger reads it. After
    /// its recorded presence, and after the end of the second the copy was
    /// stored as unless the ledger recorded that save exactly: pushed there
    /// too, it would tie with, and so delete, an edit made after it on a
    /// device still holding the copy. `deletionStamp` in the model.
    public static func deletion(now: Int64, presentSince: Int64?, storedSecond: Int?) -> Int64 {
        var stamp = now
        if let presentSince { stamp = max(stamp, presentSince >= latest ? latest : presentSince + 1) }
        if let storedSecond {
            // As the ledger reads it: a presence at or after the start of the
            // copy's second is the record of that save.
            let start = startOfSecond(Int64(storedSecond))
            let exact = presentSince.map { start != .max && $0 >= start } ?? false
            if !exact { stamp = max(stamp, min(latest, startOfSecond(after: Int64(storedSecond)))) }
        }
        return stamp
    }

    /// The latest stamp made, some 285,000 years on. Past it, a malformed
    /// time is not followed: a stamp beyond it would overflow when compared
    /// in milliseconds, or move when it travels through `Date` and back.
    static let latest: Int64 = 9_000_000_000_000_000_000

    /// The start of the second after `second`, in milliseconds. A malformed
    /// second at either end of the range saturates towards that end rather
    /// than trapping, so one far in the past never outranks the clock.
    static func startOfSecond(after second: Int64) -> Int64 {
        let (next, overflowed) = second.addingReportingOverflow(1)
        return overflowed ? .max : startOfSecond(next)
    }

    /// The start of `second`, in milliseconds, saturated as above.
    static func startOfSecond(_ second: Int64) -> Int64 {
        let (milliseconds, outOfRange) = second.multipliedReportingOverflow(by: 1_000)
        guard outOfRange else { return milliseconds }
        return second < 0 ? .min : .max
    }

    private static func floorDivision(_ value: Int64, by divisor: Int64) -> Int64 {
        let quotient = value / divisor
        return (value % divisor != 0 && (value < 0) != (divisor < 0)) ? quotient - 1 : quotient
    }

    /// Milliseconds since 1970, as the ledger keeps them.
    public static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000).rounded(.down))
    }

    /// A stamp that travelled as a time, back in milliseconds: rounded to the
    /// nearest, since it went in as a whole number of them. A malformed time,
    /// a file's, say, saturates: at the far end at the latest stamp, which is
    /// as far as one is followed.
    public static func stamp(of date: Date) -> Int64 {
        let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded()
        if milliseconds >= Double(latest) { return latest }
        if milliseconds <= Double(Int64.min) { return .min }
        return Int64(milliseconds)
    }
}
