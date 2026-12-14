import Foundation

/// When a file or folder last changed, read from the file system each time.
///
/// A URL's resource values are kept on the URL once read, so asking the same
/// URL again answers from that, however the file has changed since: four
/// thousand writes in a row read back one date. Every check of whether
/// something moved reads through here, so a URL kept and asked again, now or
/// after a later change, still sees the file as it is.
///
/// By `stat(2)` through `LampFileIdentity`, rather than
/// `attributesOfItem`, which builds a dictionary of every attribute to hand
/// back one of them. The six-second local-work probe asks this of every file
/// of every workspace — 96 ms at two hundred and fifty of them, measured —
/// and this is most of that. The freshness is the same: both read the file
/// each time, which is the whole point of this type.
public enum LampFileModification {
    public static func date(of url: URL) -> Date? {
        guard let identity = try? LampFileIdentity(url: url) else { return nil }
        return date(of: identity)
    }

    package static func date(of identity: LampFileIdentity) -> Date {
        Date(
            timeIntervalSince1970: Double(identity.modifiedSeconds)
                + Double(identity.modifiedNanoseconds) / 1_000_000_000
        )
    }
}
