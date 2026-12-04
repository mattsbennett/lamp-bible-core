import Foundation

/// A finished SQLite file as Lamp publishes it: its writer version fixed,
/// then packed.
///
/// A SQLite file's header holds, at bytes 96–99, the version of the SQLite
/// that last wrote it. The same content written by two versions of SQLite,
/// on two devices or across an OS update, would have two digests, and each
/// device would publish its own copy over the other's. So every published
/// SQLite file says 3054000 there, the version macOS 27 and iOS 27 write.
/// Changing the value costs every device one republish of each editable
/// collection, once.
///
/// Only those four bytes change. Whether a reader can open the file is
/// bytes 18–19; bytes 24–27 and 92–95, the change counter and the count it
/// was at when the version was written, are left as SQLite wrote them.
public enum LampPublishedSQLite {
    /// The writer version every published SQLite file carries.
    public static let writerVersion: UInt32 = 3_054_000

    private static let header = Data("SQLite format 3\u{0}".utf8)
    private static let field = 96..<100

    private static var writerVersionBytes: Data {
        withUnsafeBytes(of: writerVersion.bigEndian) { Data($0) }
    }

    /// `database` with its writer version set to `writerVersion`. Bytes
    /// that are not a SQLite file are returned as they are, and so is a
    /// file that already says `writerVersion`, without a copy: on macOS 27
    /// and iOS 27 that is every file, and a copy would be database-sized.
    public static func stamped(_ database: Data) -> Data {
        guard database.count >= field.upperBound, database.prefix(header.count) == header else { return database }
        let start = database.startIndex
        let range = (start + field.lowerBound)..<(start + field.upperBound)
        guard database[range] != writerVersionBytes else { return database }
        var stamped = database
        stamped.replaceSubrange(range, with: writerVersionBytes)
        return stamped
    }

    /// `database` stamped, packed, and checked by unpacking it again.
    public static func pack(_ database: Data) throws -> Data {
        let stamped = stamped(database)
        let packed = try LampZlib.compress(stamped)
        guard try LampZlib.decompress(packed) == stamped else {
            throw LampZlib.DecompressionError.invalidData
        }
        return packed
    }

    /// Stamps the SQLite file at `database` in place, then packs it into
    /// `url`. The file must be finished: every connection to it closed.
    /// A file that is not a SQLite file is packed as it is.
    public static func pack(fileAt database: URL, to url: URL) throws {
        try stamp(fileAt: database)
        try LampZlib.compress(fileAt: database, to: url)
    }

    /// Sets the writer version of the SQLite file at `url` in place.
    static func stamp(fileAt url: URL) throws {
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        guard let start = try handle.read(upToCount: field.upperBound),
              start.count == field.upperBound, start.prefix(header.count) == header
        else { return }
        try handle.seek(toOffset: UInt64(field.lowerBound))
        try handle.write(contentsOf: writerVersionBytes)
    }
}
