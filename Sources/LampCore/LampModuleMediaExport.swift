#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(Darwin)
import Darwin
#endif
import Foundation
import GRDB
import LampModuleKit

/// What an export with media carried, or would carry.
public struct LampModuleMediaExport: Equatable, Sendable {
    /// Files carried.
    public var files = 0
    /// Their bytes, together.
    public var bytes: Int64 = 0
    /// Pictures and recordings the module names that are not here.
    public var missing = 0
    /// A book's web addresses: the reader fetches them, and nothing carries
    /// them.
    public var webAddresses = 0
    /// Files here that a module cannot carry, so that an import never meets
    /// what it refuses: empty, larger than `LampModuleMedia.largestFile`,
    /// under a name no folder takes, a second name for one file on a volume
    /// that ignores case, or where another file's folder goes.
    public var notCarried = 0

    /// Whether what would be carried is within `LampModuleMedia.mostFiles`
    /// and `LampModuleMedia.largestTotal`. An export that is not refuses.
    public var isWithinLimits: Bool {
        files <= LampModuleMedia.mostFiles && bytes <= LampModuleMedia.largestTotal
    }

    public init() {}
}

/// Writing a `.lamp` that carries its module's pictures and recordings in a
/// `module_media` table, for the importer (`LampModuleMedia.inspect`) to
/// place: the Mac's export, and `lamp-module embed-media`. Every file is
/// chosen by the importer's own rules (`carriablePath`), so Lamp never
/// writes what it would refuse.
extension LampModuleMedia {
    public enum ExportError: Error, Equatable, LocalizedError {
        /// Only books, commentaries and dictionaries carry media.
        case kindCarriesNoMedia(LampModuleKind)
        /// More files, or more bytes, than an import takes.
        case moreThanLampTakes(LampModuleMediaExport)
        /// A file was not the same from the start of its read to the end.
        case changedWhileRead(String)
        /// The packed module did not unpack to what was packed.
        case notVerified
        /// The module's text is not UTF-8, which an import of a table
        /// requires.
        case notUTF8

        public var errorDescription: String? {
            switch self {
            case .kindCarriesNoMedia(let kind):
                "A \(kind.rawValue) module does not carry pictures or recordings."
            case .moreThanLampTakes(let count):
                "The module's media, \(count.files) files of \(count.bytes) bytes, is more than Lamp imports."
            case .changedWhileRead(let path):
                "\(path) changed while it was being read. Try the export again."
            case .notVerified:
                "The exported module could not be verified."
            case .notUTF8:
                "The module's text is not stored as UTF-8, so Lamp cannot add its pictures to it."
            }
        }
    }

    /// One file to carry: its path in the table, where it is here, and its
    /// size when it was chosen.
    struct Embeddable: Equatable {
        let path: String
        let url: URL
        let size: Int64
    }

    /// The files `media` would carry from `folders`, by the importer's own
    /// rules, and what they come to. A file named twice is carried once:
    /// a series' volumes share one folder. A path is taken only once a file
    /// it can carry is found for it, so a later entry the reader finds under
    /// its literal name still is. A commentary's spellings go by the
    /// importer's rule: the first entry of a name takes it, found or not, as
    /// `LampBookMediaFiles.referencedMedia` does. Found by Codex.
    static func embeddable(
        _ media: [LampBookMedia], moduleID: String, kind: LampModuleKind, folders: LampBookMediaFiles.Folders,
        fileManager: FileManager = .default
    ) -> (files: [Embeddable], count: LampModuleMediaExport) {
        var count = LampModuleMediaExport()
        var chosen: [Embeddable] = []
        var paths = Set<[UInt8]>()
        var missed = Set<[UInt8]>()
        var refused = Set<[UInt8]>()
        var identities: [[UInt8]: [Int64]] = [:]
        var keys = Set<String>()
        var firstSpellings: [String: [UInt8]] = [:]
        let find = LampBookMediaFiles.lookUp(in: folders, fileManager: fileManager)
        for entry in media where entry.type == "image" || entry.type == "audio" {
            if isWebAddress(entry, kind: kind) {
                count.webAddresses += 1
                continue
            }
            guard let path = carriablePath(of: entry, kind: kind),
                  path.utf8.count <= longestPath, !path.utf8.contains(0),
                  isPlaceable(path, moduleID: moduleID, kind: kind) else {
                count.notCarried += 1
                continue
            }
            let bytes = Array(path.utf8)
            // Named again: the same file, or another the reader shows under
            // the other name, which only one path can carry. Found by Codex.
            if let carried = identities[bytes] {
                var other = stat()
                if let url = find(entry.filename), url.isFileURL, lstat(url.path, &other) == 0,
                   [Int64(other.st_dev), Int64(other.st_ino)] != carried {
                    count.notCarried += 1
                }
                continue
            }
            let key = LampBookMediaFiles.fileSystemKey(path)
            if kind == .commentary, firstSpellings[key, default: bytes] != bytes {
                refused.insert(bytes)
                continue
            }
            if kind == .commentary { firstSpellings[key] = bytes }
            // A file, reached without links (`LampBookMediaFiles.url`).
            var info = stat()
            guard let url = find(entry.filename),
                  url.isFileURL, lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                missed.insert(bytes)
                continue
            }
            guard info.st_size >= 1, Int64(info.st_size) <= largestFile,
                  kind == .commentary || keys.insert(key).inserted else {
                refused.insert(bytes)
                continue
            }
            paths.insert(bytes)
            identities[bytes] = [Int64(info.st_dev), Int64(info.st_ino)]
            chosen.append(Embeddable(path: path, url: url, size: Int64(info.st_size)))
        }
        count.missing = missed.subtracting(paths).subtracting(refused).count
        count.notCarried += refused.subtracting(paths).count
        var folderKeys = Set<String>()
        for file in chosen {
            let parts = LampPath.components(file.path)
            for end in parts.indices.dropLast() {
                folderKeys.insert(LampBookMediaFiles.fileSystemKey(parts[...end].joined(separator: "/")))
            }
        }
        let carried = chosen.filter { !folderKeys.contains(LampBookMediaFiles.fileSystemKey($0.path)) }
        count.notCarried += chosen.count - carried.count
        count.files = carried.count
        count.bytes = carried.reduce(0) { $0 + $1.size }
        return (carried, count)
    }

    /// Adds a `module_media` table holding `files` to the database at
    /// `databaseURL`, each read a chunk at a time into an incremental blob
    /// write and hashed on the way, so no file is ever in memory. Each is
    /// read through one descriptor and must be the size it was when chosen,
    /// the same file, and unchanged when it has been read: the book pass
    /// replaces a picture in place, and one being replaced would otherwise
    /// go in short. `prepare` and `afterEachChunk` are for a test.
    static func embed(
        _ files: [Embeddable], into databaseURL: URL,
        prepare: (Database) -> Void = { _ in }, afterEachChunk: (Embeddable) -> Void = { _ in }
    ) throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = false
        let queue = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        defer { try? queue.close() }
        let chunkSize = 1 << 20
        let chunk = UnsafeMutableRawPointer.allocate(byteCount: chunkSize, alignment: 16)
        defer { chunk.deallocate() }
        try queue.writeWithoutTransaction { db in
            prepare(db)
            // An import refuses a table in a module whose text is not UTF-8.
            // Found by Codex.
            guard try textIsUTF8(db) else { throw ExportError.notUTF8 }
            // The export's own scratch copy, which nothing else reads.
            try db.execute(sql: "PRAGMA journal_mode = OFF")
            try db.inTransaction {
                try db.execute(sql: "DROP TABLE IF EXISTS \(tableName)")
                try db.execute(sql: """
                    CREATE TABLE \(tableName) (
                        path TEXT NOT NULL PRIMARY KEY, size INTEGER NOT NULL,
                        sha256 TEXT NOT NULL, bytes BLOB NOT NULL)
                    """)
                for file in files {
                    try write(file, in: db, chunk: chunk, chunkSize: chunkSize) { afterEachChunk(file) }
                }
                return .commit
            }
        }
    }

    /// Whether an import would have a place for `path` at all: the server
    /// path sync would give it, which a commentary or dictionary whose ID is
    /// not a plain name has none of. Found by Codex.
    static func isPlaceable(_ path: String, moduleID: String, kind: LampModuleKind) -> Bool {
        if kind == .commentary {
            guard let remote = try? LampSyncFolderLayout.commentaryMediaPath(moduleID: moduleID, filename: path)
            else { return false }
            return LampSyncFolderLayout.kind(of: remote) == .commentaryMedia
        }
        if kind == .dictionary {
            guard let remote = try? LampSyncFolderLayout.dictionaryMediaPath(moduleID: moduleID, filename: path)
            else { return false }
            return LampSyncFolderLayout.kind(of: remote) == .dictionaryMedia
        }
        guard let remote = try? LampSyncFolderLayout.bookMediaPath(moduleID: moduleID, path: path) else { return false }
        return LampSyncFolderLayout.kind(of: remote) == .bookMedia
    }

    /// One file's row: its bytes written into a `zeroblob` of its size, and
    /// then its digest into a placeholder of a digest's length, each in
    /// place by blob I/O: an `UPDATE` would rewrite the row, reading the
    /// whole of its bytes into memory. Found by Codex.
    private static func write(
        _ file: Embeddable, in db: Database, chunk: UnsafeMutableRawPointer, chunkSize: Int,
        afterEachChunk: () -> Void
    ) throws {
        let changed = ExportError.changedWhileRead(file.path)
        let input = open(file.url.path, O_RDONLY | O_NONBLOCK)
        guard input >= 0 else { throw changed }
        defer { close(input) }
        var before = stat()
        guard fstat(input, &before) == 0, before.st_mode & S_IFMT == S_IFREG, Int64(before.st_size) == file.size
        else { throw changed }
        try db.execute(
            sql: "INSERT INTO \(tableName) (path, size, sha256, bytes) VALUES (?, ?, ?, zeroblob(?))",
            arguments: [file.path, file.size, String(repeating: "0", count: 64), file.size]
        )
        let rowid = db.lastInsertedRowID
        func opened(_ column: String) throws -> OpaquePointer {
            var blob: OpaquePointer?
            guard sqlite3_blob_open(db.sqliteConnection, "main", tableName, column, rowid, 1, &blob) == SQLITE_OK,
                  let blob else {
                throw DatabaseError(message: "\(file.path)'s row cannot be written")
            }
            return blob
        }
        let blob = try opened("bytes")
        defer { sqlite3_blob_close(blob) }
        var hasher = SHA256()
        var offset: Int64 = 0
        while offset < file.size {
            let read = systemRead(input, chunk, Int(min(Int64(chunkSize), file.size - offset)))
            if read < 0, errno == EINTR { continue }
            guard read > 0 else { throw changed }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: chunk, count: read))
            guard sqlite3_blob_write(blob, chunk, Int32(read), Int32(offset)) == SQLITE_OK else {
                throw DatabaseError(message: "\(file.path)'s bytes cannot be written")
            }
            offset += Int64(read)
            afterEachChunk()
        }
        // Nothing past its size, the same size and date as at the start,
        // and still the file at its place.
        var after = stat()
        var here = stat()
        guard systemRead(input, chunk, 1) == 0, fstat(input, &after) == 0,
              after.st_size == before.st_size,
              modificationTime(after) == modificationTime(before),
              lstat(file.url.path, &here) == 0, here.st_dev == before.st_dev, here.st_ino == before.st_ino
        else { throw changed }
        let digest = Array(hasher.finalize().map { String(format: "%02x", $0) }.joined().utf8)
        let digestBlob = try opened("sha256")
        defer { sqlite3_blob_close(digestBlob) }
        guard sqlite3_blob_write(digestBlob, digest, Int32(digest.count), 0) == SQLITE_OK else {
            throw DatabaseError(message: "\(file.path)'s digest cannot be written")
        }
    }

    /// Writes the module `.lamp` at `source` to `destination` carrying the
    /// pictures and recordings it names that are in the folders `folders`
    /// gives for its ID and kind. Unpacked, filled and packed in a scratch
    /// folder on `destination`'s volume, checked by a streamed digest, then
    /// put at `destination` in one rename. Returns what it carried.
    public static func writeCarryingMedia(
        moduleAt source: URL,
        to destination: URL,
        folders: (_ moduleID: String, _ kind: LampModuleKind) throws -> LampBookMediaFiles.Folders,
        fileManager: FileManager = .default
    ) throws -> LampModuleMediaExport {
        // A file of another name is refused by an import before it is
        // read. Found by Codex.
        guard destination.pathExtension.lowercased() == "lamp" else {
            throw LampLibraryError.invalidFileExtension
        }
        let scratch = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true
        )
        defer { try? fileManager.removeItem(at: scratch) }
        let database = scratch.appendingPathComponent("module.sqlite")
        try LampLibrary.unpack(source, to: database)
        let module = try exportable(databaseAt: database, verifyIntegrity: true)
        let media = try named(in: database, moduleID: module.id, kind: module.kind)
        let (files, count) = embeddable(
            media, moduleID: module.id, kind: module.kind, folders: try folders(module.id, module.kind),
            fileManager: fileManager
        )
        guard count.isWithinLimits else { throw ExportError.moreThanLampTakes(count) }
        try embed(files, into: database)
        // What is written is what an import takes: its checks, asked of the
        // filled module, find the same module carrying the same files.
        let filled = try LampLibrary.importable(databaseAt: database, fallbackID: nil)
        guard filled.module.id == module.id, filled.module.kind == module.kind,
              case .files(let carried, _) = filled.media,
              carried.count == count.files, carried.reduce(0, { $0 + $1.size }) == count.bytes else {
            throw ExportError.notVerified
        }
        let size = try fileManager.attributesOfItem(atPath: database.path)[.size] as? Int64 ?? 0
        guard size <= LampZlib.largestModule else { throw LampLibraryError.moduleTooLarge }
        let packed = scratch.appendingPathComponent("module.lamp")
        do {
            try LampPublishedSQLite.pack(fileAt: database, to: packed)
        } catch LampPublishedSQLite.Failure.notVerified {
            throw ExportError.notVerified
        }
        // And stripped, as an import stores it, it still reads as itself.
        // Last, since stripping drops the table from the scratch copy.
        let stripped = scratch.appendingPathComponent("stripped.sqlite")
        try strip(database, to: stripped)
        let storedAs = try LampLibrary.inspectDatabase(at: stripped, fallbackID: nil, compressedByteCount: 0)
        guard storedAs.id == module.id, storedAs.kind == module.kind else { throw ExportError.notVerified }
        try LampLibrary.replace(destination, withFileAt: packed)
        return count
    }

    /// What `writeCarryingMedia` would carry for the unpacked module at
    /// `databaseURL`, `moduleID` of `kind`, from `folders`, writing nothing.
    public static func countCarried(
        databaseAt databaseURL: URL,
        moduleID: String,
        kind: LampModuleKind,
        folders: LampBookMediaFiles.Folders,
        fileManager: FileManager = .default
    ) throws -> LampModuleMediaExport {
        guard placesMedia(kind) else { return LampModuleMediaExport() }
        // Throws where the export would: a module it cannot carry media in
        // is not one with nothing to carry. Checked at install, so without
        // its `quick_check`.
        let module = try exportable(databaseAt: databaseURL, verifyIntegrity: false)
        guard module.id == moduleID, module.kind == kind else { throw ExportError.notVerified }
        let media = try named(in: databaseURL, moduleID: moduleID, kind: kind)
        return embeddable(media, moduleID: moduleID, kind: kind, folders: folders, fileManager: fileManager).count
    }

    /// The names, relative to a module's media folder, that
    /// `writeCarryingMedia` looks for the unpacked module's media under, each
    /// once, in the order it looks: a book's name decoded and then as
    /// written, never a path an export leaves out (a web address, a video,
    /// one too long or placed nowhere, a commentary's second spelling). For
    /// a caller that fetches them first from where the passes keep them
    /// (`LampSyncFolderLayout.bookMediaPath`), as the phone does from its
    /// library to send a module to someone. Asked of the export itself, by
    /// a lookup in a folder that holds nothing, so the two never differ;
    /// throws where the export would, as `countCarried` does.
    public static func carriablePaths(
        databaseAt databaseURL: URL, moduleID: String, kind: LampModuleKind
    ) throws -> [String] {
        guard placesMedia(kind) else { return [] }
        // Throws where the export would, before it looks for any file, so
        // nothing is fetched for a module it refuses.
        let module = try exportable(databaseAt: databaseURL, verifyIntegrity: false)
        guard module.id == moduleID, module.kind == kind else { throw ExportError.notVerified }
        let media = try named(in: databaseURL, moduleID: moduleID, kind: kind)
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("lamp-carriable-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("media", isDirectory: true)
        let asked = AskedFiles()
        _ = embeddable(
            media, moduleID: moduleID, kind: kind,
            folders: .init(read: [folder], install: folder, anchor: root, kindOnly: [folder], kind: folderKind(kind)),
            fileManager: asked
        )
        // By bytes: a name opening with a combining mark would join the `/`
        // before it as one character, and a prefix by characters miss it.
        let prefix = Array((folder.path + "/").utf8)
        var seen = Set<[UInt8]>()
        return asked.paths.compactMap { path -> String? in
            let bytes = Array(path.utf8)
            guard bytes.starts(with: prefix), seen.insert(Array(bytes.dropFirst(prefix.count))).inserted else { return nil }
            return String(decoding: bytes.dropFirst(prefix.count), as: UTF8.self)
        }
    }

    /// A file manager that finds nothing and remembers each file it was
    /// asked about.
    private final class AskedFiles: FileManager, @unchecked Sendable {
        private(set) var paths: [String] = []
        override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
            paths.append(path)
            throw CocoaError(.fileReadNoSuchFile)
        }
    }

    /// The module at `databaseURL` as an import reads it, if an export can
    /// carry its media: one an import takes (`LampLibrary.importable`, with
    /// no name but its own), of a kind that places media, and in UTF-8,
    /// which an import requires once it carries a table. Shared by the
    /// export and its count, so the count throws where the export would.
    static func exportable(databaseAt databaseURL: URL, verifyIntegrity: Bool) throws -> LampInstalledModule {
        let module = try LampLibrary.importable(
            databaseAt: databaseURL, fallbackID: nil, verifyIntegrity: verifyIntegrity
        ).module
        guard placesMedia(module.kind) else { throw ExportError.kindCarriesNoMedia(module.kind) }
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        defer { try? queue.close() }
        guard try queue.read({ try textIsUTF8($0) }) else { throw ExportError.notUTF8 }
        return module
    }

    private static func named(in databaseURL: URL, moduleID: String, kind: LampModuleKind) throws -> [LampBookMedia] {
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        defer { try? queue.close() }
        return try queue.read { try namedMedia(in: $0, moduleID: moduleID, kind: kind) }
    }
}
