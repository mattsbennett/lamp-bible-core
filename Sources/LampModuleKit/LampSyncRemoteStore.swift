import Foundation

/// An opaque server revision. Keep ETags exactly as returned by the server;
/// removing quotes or a weak-validator prefix changes HTTP preconditions.
public struct LampSyncRemoteFile: Sendable {
    public let data: Data
    public let revision: String?

    public init(data: Data, revision: String?) {
        self.data = data
        self.revision = revision
    }
}

/// A remote body saved to a local file, with the revision from the same
/// response. `url` is always the one the caller asked for.
public struct LampSyncDownloadedFile: Sendable {
    public let url: URL
    public let revision: String?

    public init(url: URL, revision: String?) {
        self.url = url
        self.revision = revision
    }
}

/// Scratch files for sync bodies too large to hold in memory.
///
/// Each is removed when its work ends. A pass the system kills leaves its
/// file behind, so the name prefix is fixed for a launch sweep to find.
///
/// The phone's sweep (`TemporaryFileSweeper` in the iOS app) runs beside the
/// first pass of a launch, not before it. It lists the temporary directory
/// once, looks only at the entries directly in it, and removes one named
/// `lamp-` and a UUID whose modification date is older than the launch. A
/// scratch file is very often filled by a copy — a folder store's read, the
/// clone an upload is sent from — and a copy keeps its source's date, so a
/// copy of a file last changed yesterday would be such an entry the moment
/// it exists, and the sweep could remove it while it was being read or sent.
///
/// So the scratch this hands out sits in a folder of its own, made when it
/// is asked for. The folder is what the sweep sees, and the folder's date is
/// now, whatever is copied into it.
public enum LampSyncScratchFile {
    public static let prefix = "lamp-sync-"

    /// A fresh scratch name directly in the temporary directory. Nothing is
    /// made there: it is only a name, which callers use for a file of their
    /// own, and for a folder they make themselves.
    ///
    /// A file made at this name is what the launch sweep looks at. One the
    /// caller writes is dated when it is written, which is after the launch.
    /// One filled by a copy keeps its source's date, and the sweep can take
    /// it; fill a copy through `with` instead.
    public static func url() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString)
    }

    /// Runs `body` with a fresh scratch path and removes it afterwards, and
    /// everything beside it, whether `body` returns or throws.
    ///
    /// The path is a file in a folder made for it, so what `body` copies there
    /// is never what the launch sweep judges by its date.
    public static func with<T>(
        isolation: isolated (any Actor)? = #isolation,
        _ body: (URL) async throws -> T
    ) async throws -> T {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await body(folder.appendingPathComponent("body"))
    }

    /// A fresh scratch folder in the temporary directory, made now, which the
    /// caller removes: for work whose files outlive one `with`, or are more
    /// than one.
    static func folder() throws -> URL {
        let folder = url()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}

/// Scratch folders that last as long as their owner needs them, and go
/// together.
struct LampSyncScratchFolders {
    private var folders: [URL] = []

    mutating func folder() throws -> URL {
        let folder = try LampSyncScratchFile.folder()
        folders.append(folder)
        return folder
    }

    func remove() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
    }
}

public struct LampSyncRemoteEntry: Sendable {
    public let path: String
    public let name: String
    public let isDirectory: Bool
    public let revision: String?
    public let modifiedAt: Date?
    public let size: Int64?
    /// Whether the store keeps other copies of the file beside it that nobody
    /// has settled (`LampSyncVersionedStore`). Never so on a server.
    public let hasVersions: Bool

    public init(
        path: String,
        name: String,
        isDirectory: Bool,
        revision: String?,
        modifiedAt: Date?,
        size: Int64?,
        hasVersions: Bool = false
    ) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.revision = revision
        self.modifiedAt = modifiedAt
        self.size = size
        self.hasVersions = hasVersions
    }
}

public enum LampSyncWriteCondition: Sendable, Equatable {
    case unconditional
    case ifAbsent
    case ifRevision(String)
}

/// Path-based remote storage used by sync clients. A conditional write must
/// be checked by the provider as part of the write, not by a prior read.
public protocol LampSyncRemoteStore {
    func list(directory: String) async throws -> [LampSyncRemoteEntry]?

    func read(path: String) async throws -> LampSyncRemoteFile?

    /// Returns the provider's exact revision for a file, if available.
    func revision(path: String) async throws -> String?

    /// Returns the new revision only when it is supplied by the write response.
    func write(
        _ data: Data,
        to path: String,
        condition: LampSyncWriteCondition
    ) async throws -> String?
    /// Saves a file's body to `url`, replacing whatever is there, and returns
    /// the revision from the same response, or nil when there is no file.
    ///
    /// A store that can should stream the body to disk. The archive is the
    /// whole library, and a phone that holds it in memory beside its unpacked
    /// form is stopped by the system. The default reads it into memory first.
    func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile?
    /// Writes the file at `url` as `write` writes data, and returns what it
    /// returns. A store that can should send it from disk; the default reads
    /// it through a mapping and calls `write`.
    func write(
        fileAt url: URL,
        to path: String,
        condition: LampSyncWriteCondition
    ) async throws -> String?
    /// Deletes the file at `path` if it is still at `condition`, checked as
    /// part of the delete. A file already gone counts as deleted; a file at
    /// another revision is a refusal, and stays.
    ///
    /// This is how a tombstoned file is reaped. The default throws
    /// `LampSyncRemoteStoreError.deleteUnsupported`, so a store that has not
    /// implemented it fails the reap visibly rather than never reaping.
    func delete(path: String, condition: LampSyncWriteCondition) async throws
    /// The first `count` bytes of a file, with its revision, or nil when there
    /// is no file. Enough to tell an archive by its start without fetching a
    /// library-sized body. A store that can should ask for only those bytes;
    /// the default reads the whole file to disk and keeps the start. A
    /// wrapper should forward it, or it fetches the whole file.
    func readPrefix(path: String, count: Int) async throws -> LampSyncRemoteFile?
}

public enum LampSyncRemoteStoreError: Error, Equatable {
    case deleteUnsupported
}

/// A store that keeps two devices' copies of a file side by side instead of
/// refusing the later write, as iCloud Drive keeps conflict versions.
///
/// Its plain `read` refuses a file with unresolved versions, so a reader that
/// doesn't merge them stops rather than overwriting one. A wrapper around a
/// store like this must adopt this protocol too and forward it, or the
/// settings bundle stops at the first conflict.
public protocol LampSyncVersionedStore: LampSyncRemoteStore {
    /// The file saved to `destination`, and each unresolved version of it
    /// saved to a scratch file of its own, which the caller removes. Each
    /// revision names the bytes saved. Nil with no versions when nothing is
    /// there.
    func readWithVersions(
        path: String, into destination: URL
    ) async throws -> (current: LampSyncDownloadedFile?, versions: [LampSyncDownloadedFile])

    /// Writes `data` over the file if it is still at `revision`, then marks
    /// resolved the versions whose revisions are named, in one coordinated
    /// write. A version not named stays for the next read. A file that moved
    /// is a refusal, as for any conditional write, and so is a named version
    /// that is no longer there unresolved: `data` has what it said, and
    /// whoever took it away may have discarded that. Both are settled before
    /// anything is written.
    func resolveVersions(
        of path: String, writing data: Data, ifRevision revision: String, resolving versions: Set<String>
    ) async throws -> String

    /// Marks resolved the versions whose revisions are named, and writes
    /// nothing, where the file is still at `revision` and every one of them is
    /// still there. Either being otherwise is a refusal, and none is resolved.
    ///
    /// Each copy named is gone for good. Ask it only where the file at
    /// `revision` has all they said.
    func resolveVersions(of path: String, keeping revision: String, resolving versions: Set<String>) async throws

    /// Whether the file has unresolved versions, without reading it.
    func hasVersions(path: String) async throws -> Bool
}

/// A store whose whole library is under a folder on this device, which can go
/// missing: its disk isn't mounted, or iCloud Drive is signed out of.
///
/// A folder nobody has synced with yet may not be there either. So a store
/// reads a missing one as empty until it's told otherwise, and no write makes
/// it. A wrapper around a store like this must adopt this protocol too and
/// forward it, or a missing folder is taken for a new library.
public protocol LampSyncRootedStore: LampSyncRemoteStore {
    /// This store for a device that has synced here before: while its folder
    /// is missing every call throws.
    func requiringRoot() -> Self
    /// This store for a first sync: makes the folder now if it isn't there,
    /// though not the one that holds it, and requires it from then on. One
    /// already required is never made.
    func makingRoot() throws -> Self
}

public extension LampSyncRemoteStore {
    func readPrefix(path: String, count: Int) async throws -> LampSyncRemoteFile? {
        try await LampSyncScratchFile.with { scratch in
            guard let file = try await read(path: path, into: scratch) else { return nil }
            let handle = try FileHandle(forReadingFrom: file.url)
            defer { try? handle.close() }
            return LampSyncRemoteFile(data: try handle.read(upToCount: max(count, 0)) ?? Data(), revision: file.revision)
        }
    }

    func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
        guard let file = try await read(path: path) else { return nil }
        try file.data.write(to: url, options: .atomic)
        return LampSyncDownloadedFile(url: url, revision: file.revision)
    }

    func write(
        fileAt url: URL,
        to path: String,
        condition: LampSyncWriteCondition
    ) async throws -> String? {
        try await write(Data(contentsOf: url, options: .alwaysMapped), to: path, condition: condition)
    }

    func delete(path: String, condition: LampSyncWriteCondition) async throws {
        throw LampSyncRemoteStoreError.deleteUnsupported
    }
}
