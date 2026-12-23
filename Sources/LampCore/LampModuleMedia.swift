#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import GRDB
import LampModuleKit

/// A module's own pictures and recordings, carried inside a `.lamp` that is
/// being shared, in a `module_media` table: one row per file, its `path` in
/// the module's media folder, its `size`, the `sha256` of its bytes, and the
/// bytes.
///
/// A `.lamp` in a library or on the server never holds the table: an
/// import places the files where sync would, then stores the module without
/// it. A `.lamp` being shared may hold it. Compilers never write it.
///
/// Every check here runs before anything is written, and a table that fails
/// one refuses the whole file. Only books, commentaries and dictionaries
/// place media. The table on any other kind is dropped with nothing placed,
/// and the import says so: an older app must still take in the text of a kind that later
/// gains media.
public enum LampModuleMedia {
    // Bump LampSyncModuleRefusals.rules if media checks change what sync refuses.
    public static let tableName = "module_media"
    /// The plan's proposal (D4), unmeasured, the same on both apps.
    public static let largestFile: Int64 = 512 << 20
    public static let largestTotal: Int64 = 4 << 30
    public static let mostFiles = 20_000
    /// The longest path a row may give, in bytes: the longest a path on
    /// this platform can be (`PATH_MAX`).
    public static let longestPath = 1024

    /// One file the table carries, its row checked.
    struct CarriedFile: Equatable {
        let rowid: Int64
        let path: String
        let size: Int64
        let sha256: String
    }

    /// What a module's table holds.
    enum Carried: Equatable {
        /// No table.
        case none
        /// A table on a kind this version places no media for: `count` rows.
        case skipped(count: Int)
        /// Files to place, and the media the module names, which say where.
        case files([CarriedFile], media: [LampBookMedia])
    }

    /// Whether `kind` places media this version.
    static func placesMedia(_ kind: LampModuleKind) -> Bool {
        kind == .book || kind == .commentary || kind == .dictionary
    }

    // MARK: Reading and checking

    /// Reads and checks the table in the unpacked module at `url`, whose
    /// identity is already checked. The bytes are never loaded: their length
    /// and type are SQLite's.
    static func inspect(databaseAt url: URL, moduleID: String, kind: LampModuleKind) throws -> Carried {
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        defer { try? queue.close() }
        return try queue.read { db in
            let objects = try Row.fetchAll(db, sql: """
                SELECT type, name FROM sqlite_master WHERE name = ? COLLATE NOCASE
                """, arguments: [tableName])
            guard let object = objects.first else { return .none }
            let type: String = object["type"]
            let name: String = object["name"]
            guard objects.count == 1, type == "table", name == tableName else {
                throw refusal("\(tableName) is not a table of that name")
            }
            guard try textIsUTF8(db) else {
                throw refusal("the module's text is not UTF-8")
            }
            let columns = try Row.fetchAll(db, sql: "PRAGMA table_xinfo(\(tableName))")
            guard columns.map({ $0["name"] as String }) == ["path", "size", "sha256", "bytes"],
                  columns.allSatisfy({ ($0["hidden"] as Int) == 0 }) else {
                throw refusal("\(tableName) does not have exactly the columns path, size, sha256 and bytes")
            }
            do {
                _ = try Int64.fetchOne(db, sql: "SELECT rowid FROM \(tableName) LIMIT 1")
            } catch ResultCode.SQLITE_ERROR {
                throw refusal("\(tableName) has no rowid")
            }

            let files = try checkedRows(in: db)
            guard placesMedia(kind) else { return .skipped(count: files.count) }
            let media = try namedMedia(in: db, moduleID: moduleID, kind: kind)
            try checkBelonging(files, to: media, kind: kind)
            return .files(files, media: media)
        }
    }

    /// Whether the module's text is UTF-8, which a module carrying a table
    /// must be: its paths are compared as UTF-8 bytes.
    static func textIsUTF8(_ db: Database) throws -> Bool {
        try String.fetchOne(db, sql: "PRAGMA encoding") == "UTF-8"
    }

    /// Every row, each column of the type it must be, each size its bytes'
    /// length, within the limits. Values are read only once their type is
    /// known: reading a blob as text stops the app. A path or digest is read
    /// only once SQLite has said its length is within bounds, so a row
    /// whose path is hundreds of megabytes is refused, not loaded.
    private static func checkedRows(in db: Database) throws -> [CarriedFile] {
        let rows = try Row.fetchCursor(db, sql: """
            SELECT rowid,
                   typeof(path) AS path_type, typeof(size) AS size_type,
                   typeof(sha256) AS sha_type, typeof(bytes) AS bytes_type,
                   CASE WHEN typeof(path) = 'text' THEN octet_length(path) END AS path_length,
                   CASE WHEN typeof(path) = 'text' AND octet_length(path) <= \(longestPath)
                        THEN CAST(path AS BLOB) END AS path_bytes,
                   CASE WHEN typeof(size) = 'integer' THEN size END AS size,
                   CASE WHEN typeof(sha256) = 'text' THEN octet_length(sha256) END AS sha_length,
                   CASE WHEN typeof(sha256) = 'text' AND octet_length(sha256) = 64
                        THEN CAST(sha256 AS BLOB) END AS sha_bytes,
                   CASE WHEN typeof(bytes) = 'blob' THEN length(bytes) END AS length
            FROM \(tableName) ORDER BY rowid
            """)
        var files: [CarriedFile] = []
        var total: Int64 = 0
        let hex = Set("0123456789abcdef".utf8)
        while let row = try rows.next() {
            guard (row["path_type"] as String) == "text", (row["size_type"] as String) == "integer",
                  (row["sha_type"] as String) == "text", (row["bytes_type"] as String) == "blob" else {
                throw refusal("a row's columns are not text, integer, text and blob")
            }
            guard (row["path_length"] as Int) <= longestPath else {
                throw refusal("a path is longer than \(longestPath) bytes")
            }
            let pathBytes = (row["path_bytes"] as Data?) ?? Data()
            guard !pathBytes.contains(0), let path = String(data: pathBytes, encoding: .utf8),
                  Data(path.utf8) == pathBytes else {
                throw refusal("a path is not UTF-8 text")
            }
            let shaBytes = (row["sha_bytes"] as Data?) ?? Data()
            guard (row["sha_length"] as Int) == 64, shaBytes.count == 64, shaBytes.allSatisfy(hex.contains) else {
                throw refusal("\(path)'s sha256 is not 64 lowercase hex digits")
            }
            let size: Int64 = row["size"]
            let length: Int64 = row["length"]
            guard size >= 1, size == length, size <= largestFile else {
                throw refusal("\(path) is \(length) bytes, not its size of \(size), or is empty or too large")
            }
            total += size
            guard total <= largestTotal, files.count < mostFiles else {
                throw refusal("the module carries more media than Lamp takes")
            }
            files.append(CarriedFile(
                rowid: row["rowid"], path: path, size: size, sha256: String(decoding: shaBytes, as: UTF8.self)
            ))
        }
        return files
    }

    /// The media the module itself names: a book's in `book_modules`, a
    /// commentary's in each volume's `media_json`, a dictionary's in each
    /// article's, decoded as a reader decodes them.
    static func namedMedia(in db: Database, moduleID: String, kind: LampModuleKind) throws -> [LampBookMedia] {
        switch kind {
        case .commentary:
            return try LampCommentaryReader.media(in: db, module: .init(id: moduleID, name: moduleID))
        case .dictionary:
            return try LampDictionaryReader.media(
                in: db, module: .init(id: moduleID, name: moduleID, isHeadword: false)
            )
        default:
            let json = try String.fetchOne(db, sql: """
                SELECT CASE WHEN typeof(media_json) = 'text' THEN media_json END
                FROM book_modules WHERE id = ?
                """, arguments: [moduleID])
            return LampPortableBookJSON.decodeArray(json, as: LampBookMedia.self).items
        }
    }

    /// The folder rules a kind's media follows.
    package static func folderKind(_ kind: LampModuleKind) -> LampBookMediaFiles.Kind {
        switch kind {
        case .dictionary: .dictionary
        case .commentary: .commentary
        default: .book
        }
    }

    /// Whether `entry` is a book's web address, which the reader fetches and
    /// never looks for on disk (`LampBookMediaFiles.url`). Found by Codex.
    static func isWebAddress(_ entry: LampBookMedia, kind: LampModuleKind) -> Bool {
        guard folderKind(kind) == .book, let scheme = URL(string: entry.filename)?.scheme?.lowercased()
        else { return false }
        return scheme == "https" || scheme == "http"
    }

    /// The path a module may carry `entry` under: the path the passes keep
    /// it under, for an image or a recording that is not a web address. The
    /// importer allows only these, and the exporter writes only these.
    static func carriablePath(of entry: LampBookMedia, kind: LampModuleKind) -> String? {
        guard entry.type == "image" || entry.type == "audio", !isWebAddress(entry, kind: kind) else { return nil }
        return LampBookMediaFiles.relativePath(forFilename: entry.filename, kind: folderKind(kind))
    }

    /// Every row is a file the module names (`carriablePath`), compared as
    /// bytes. No two are one name on a volume that ignores case, and none
    /// lies in another's place.
    private static func checkBelonging(_ files: [CarriedFile], to media: [LampBookMedia], kind: LampModuleKind) throws {
        let allowed = Set(media.compactMap { carriablePath(of: $0, kind: kind).map { Array($0.utf8) } })
        var keys = Set<String>()
        var folders = Set<String>()
        for file in files {
            guard allowed.contains(Array(file.path.utf8)) else {
                throw refusal("\(file.path) is not a picture or recording the module names")
            }
            guard keys.insert(LampBookMediaFiles.fileSystemKey(file.path)).inserted else {
                throw refusal("\(file.path) is another file's name on this device")
            }
            let parts = LampPath.components(file.path)
            for end in parts.indices.dropLast() {
                folders.insert(LampBookMediaFiles.fileSystemKey(parts[...end].joined(separator: "/")))
            }
        }
        if let clash = files.first(where: { folders.contains(LampBookMediaFiles.fileSystemKey($0.path)) }) {
            throw refusal("\(clash.path) is another file's folder")
        }
    }

    // MARK: Staging and stripping

    /// Copies each file's bytes out of the module at `databaseURL` into
    /// `folder`, a chunk at a time by SQLite's incremental blob I/O, checking
    /// each count and digest against its row. Returns where each went, in
    /// order. `afterEachChunk` is for a test to sample the footprint.
    static func stage(
        _ files: [CarriedFile], from databaseURL: URL, into folder: URL, afterEachChunk: () -> Void = {}
    ) throws -> [URL] {
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        defer { try? queue.close() }
        let chunkSize = 1 << 20
        let chunk = UnsafeMutableRawPointer.allocate(byteCount: chunkSize, alignment: 16)
        defer { chunk.deallocate() }
        return try queue.read { db in
            try files.enumerated().map { index, file in
                var blob: OpaquePointer?
                let opened = sqlite3_blob_open(db.sqliteConnection, "main", tableName, "bytes", file.rowid, 0, &blob)
                guard opened == SQLITE_OK, let blob else {
                    throw blobError(opened)
                }
                defer { sqlite3_blob_close(blob) }
                guard Int64(sqlite3_blob_bytes(blob)) == file.size else {
                    throw refusal("\(file.path)'s bytes are not its size")
                }
                let url = folder.appendingPathComponent("media-\(index)")
                let output = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
                guard output >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                defer { close(output) }
                var hasher = SHA256()
                var offset: Int64 = 0
                while offset < file.size {
                    let count = Int(min(Int64(chunkSize), file.size - offset))
                    let read = sqlite3_blob_read(blob, chunk, Int32(count), Int32(offset))
                    guard read == SQLITE_OK else {
                        throw blobError(read)
                    }
                    hasher.update(bufferPointer: UnsafeRawBufferPointer(start: chunk, count: count))
                    var written = 0
                    while written < count {
                        let wrote = write(output, chunk + written, count - written)
                        if wrote < 0, errno == EINTR { continue }
                        guard wrote > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                        written += wrote
                    }
                    offset += Int64(count)
                    afterEachChunk()
                }
                let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                guard digest == file.sha256 else {
                    throw refusal("\(file.path)'s bytes do not match its sha256")
                }
                return url
            }
        }
    }

    /// Only corruption reported by the incoming blob read identifies
    /// damaged content. Local database and temporary I/O failures can retry.
    static func blobError(_ code: Int32) -> Error {
        let error = DatabaseError(resultCode: ResultCode(rawValue: code))
        if error.resultCode == .SQLITE_CORRUPT { return LampPortableModuleInspector.InspectionError.invalidArchive }
        return error
    }

    /// Writes the module at `databaseURL` without its table to `strippedURL`,
    /// compacted. `databaseURL` is the import's own scratch copy: the table
    /// is dropped from it in place first, unjournalled, its freed pages not
    /// zeroed, since nothing else ever reads it.
    ///
    /// Foreign keys are off: with them on, as GRDB has them, the drop is a
    /// delete of every row first, and a table whose rows reference the
    /// media's `ON DELETE CASCADE` would lose them. Found by Codex.
    static func strip(_ databaseURL: URL, to strippedURL: URL) throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = false
        let queue = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        defer { try? queue.close() }
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = OFF")
            try db.execute(sql: "PRAGMA secure_delete = OFF")
            try db.execute(sql: "DROP TABLE \(tableName)")
            try db.execute(sql: "VACUUM INTO ?", arguments: [strippedURL.path])
        }
    }

    static func refusal(_ reason: String) -> LampLibraryError {
        .invalidModuleMedia(reason)
    }
}

/// What an import did with the media a module carried.
public struct LampModuleMediaReport: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// The file went in where sync would put it.
        case placed
        /// The same bytes were there already.
        case alreadyHere
        /// Nothing was written, for `Reason`; the module installed.
        case leftAlone(Reason)
    }

    public enum Reason: Equatable, Sendable {
        /// Another file of that name is there, and is kept. A changed
        /// picture needs a new name (the owner's decision, D6).
        case otherBytes
        /// A folder, a link or anything but a file is there, or where one of
        /// its folders should be.
        case notAFile
        /// The module's folder is not one this library writes it into: it
        /// is reached through a link, shared with a module of another
        /// spelling, or, for a commentary, its ID is not a plain name, so
        /// its pictures do not sync (`LampBookMediaFiles.unsynced`).
        case noPlaceHere
    }

    public struct File: Equatable, Sendable {
        public let path: String
        public let outcome: Outcome
    }

    /// Each file the module carried, in the table's order.
    public internal(set) var files: [File] = []
    /// Files carried by a kind this version places none for: dropped, and
    /// nothing placed.
    public internal(set) var skippedForKind = 0

    public init() {}
}

/// A module installed, and what was done with the media it carried.
public struct LampModuleInstallation: Equatable, Sendable {
    public let module: LampInstalledModule
    public let media: LampModuleMediaReport
}
