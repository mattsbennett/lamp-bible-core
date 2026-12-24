import Foundation

/// Transfers referenced files as one sync phase. A failed file does not hide
/// later files, but any failure prevents the phase from reporting completion.
public enum LampSyncReferencedMedia {
    public enum DownloadError: LocalizedError, Equatable {
        /// A folder stands where the file goes. It is not the file, and it
        /// is not this phase's to remove: it may hold anything.
        case placeIsAFolder(String)

        public var errorDescription: String? {
            switch self {
            case .placeIsAFolder(let path):
                "\(path): a folder is where its file goes here, so it was not fetched."
            }
        }
    }

    public struct Item: Equatable, Sendable {
        public let remotePath: String
        public let localURL: URL

        public init(remotePath: String, localURL: URL) {
            self.remotePath = remotePath
            self.localURL = localURL
        }
    }

    public static func downloadMissing(
        _ items: [Item],
        fileManager: FileManager = .default,
        readRemote: (String) async throws -> Data?
    ) async throws {
        try await downloadMissing(items, fileManager: fileManager, readRemote: readRemote) { data, url in
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
    }

    /// A read that gives nil says the server has no such file. That is no
    /// failure of the transfer, and the phase goes on without it.
    package static func downloadMissing(
        _ items: [Item], fileManager: FileManager = .default, readRemote: (String) async throws -> Data?,
        place: (Data, URL) throws -> Void
    ) async throws {
        var firstFailure: Error?
        // Thrown only where nothing else failed: a caller may read a folder
        // in the way as "not there yet", and a read that failed beside it
        // must not pass for that. Found by the phone's session.
        var firstFolder: DownloadError?
        for item in items {
            try Task.checkCancellation()
            var isFolder: ObjCBool = false
            if fileManager.fileExists(atPath: item.localURL.path, isDirectory: &isFolder) {
                // A file there is the one named, since a path's bytes never
                // change. A folder there is not, and the phase does not end
                // as if it were. Found by Codex.
                if isFolder.boolValue, firstFolder == nil {
                    firstFolder = .placeIsAFolder(item.remotePath)
                }
                continue
            }
            do {
                guard let data = try await readRemote(item.remotePath) else { continue }
                try place(data, item.localURL)
            } catch {
                if firstFailure == nil { firstFailure = error }
            }
        }
        if let failure = firstFailure ?? firstFolder { throw failure }
    }

    public static func uploadAll(
        _ items: [Item],
        readLocal: (URL) throws -> Data,
        publish: (String, Data) async throws -> Void
    ) async throws {
        var firstFailure: Error?
        for item in items {
            try Task.checkCancellation()
            do {
                let data = try readLocal(item.localURL)
                try await publish(item.remotePath, data)
            } catch {
                if firstFailure == nil { firstFailure = error }
            }
        }
        if let firstFailure { throw firstFailure }
    }
}
