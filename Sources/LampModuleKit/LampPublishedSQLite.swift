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
    static func stamped(_ database: Data) -> Data {
        guard database.count >= field.upperBound, database.prefix(header.count) == header else { return database }
        let start = database.startIndex
        let range = (start + field.lowerBound)..<(start + field.upperBound)
        guard database[range] != writerVersionBytes else { return database }
        var stamped = database
        stamped.replaceSubrange(range, with: writerVersionBytes)
        return stamped
    }

    public enum Failure: Error, Equatable {
        /// What was packed does not unpack to the stamped file.
        case notVerified
    }

    // Both packers stamp the file where it lies, which every caller has
    // closed by then: stamping a copy read into memory would copy the whole
    // database wherever its SQLite writes another version.

    /// Stamps the SQLite file at `database` in place and packs it in
    /// memory, checked by unpacking it again. The file must be finished:
    /// every connection to it closed. A file that is not a SQLite file is
    /// packed as it is.
    public static func pack(databaseAt database: URL) throws -> Data {
        try stamp(fileAt: database)
        let bytes = try Data(contentsOf: database, options: .mappedIfSafe)
        let packed = try LampZlib.compress(bytes)
        guard (try? LampZlib.decompress(packed)) == bytes else { throw Failure.notVerified }
        return packed
    }

    /// Stamps the SQLite file at `database` in place and packs it into
    /// `url`, file to file, checked by the digest of a streamed unpack, so
    /// neither is ever held in memory. As `pack(databaseAt:)`, the file must
    /// be finished. A `url` that is the database, by any name, is refused
    /// before anything is written: packing over it would destroy it.
    public static func pack(fileAt database: URL, to url: URL) throws {
        guard !isSameFile(database, url) else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EINVAL), userInfo: [NSFilePathErrorKey: url.path])
        }
        try stamp(fileAt: database)
        try LampZlib.compress(fileAt: database, to: url)
        let unpacked = try? LampZlib.sha256OfDecompressed(fileAt: url)
        guard unpacked != nil, unpacked == (try LampSyncContentRevision.digest(forFileAt: database)) else {
            throw Failure.notVerified
        }
    }

    /// Whether `url` already names the file at `database`, through a link or
    /// another path. A `url` with nothing at it is not.
    private static func isSameFile(_ database: URL, _ url: URL) -> Bool {
        var first = stat()
        var second = stat()
        guard stat(database.path, &first) == 0, stat(url.path, &second) == 0 else { return false }
        return first.st_dev == second.st_dev && first.st_ino == second.st_ino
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
