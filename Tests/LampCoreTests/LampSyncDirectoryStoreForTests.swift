import Foundation
@testable import LampModuleKit

// One copy in each test target that builds a folder store or captures a
// folder: LampModuleKitTests and LampCoreTests.

extension LampSyncDirectoryStore.ConflictVersions {
    /// A folder that never holds conflict versions.
    static let empty = Self(unresolved: { _ in [] }, resolve: { _, _ in })
}

extension LampSyncDirectoryStore.Coordination {
    /// No coordination: the body runs at once on the URL given.
    static let uncoordinated = Self { url, _, body in try body(url) }
}

#if !canImport(Darwin)
/// Off Apple core offers no folder store, as nothing there keeps another
/// writer out (`LampSyncDirectoryStore`), and no iCloud. Tests build one with the Apple
/// initialiser's arguments, uncoordinated, since none of them races a writer.
extension LampSyncDirectoryStore {
    init(
        root: URL,
        downloadTimeout: Duration = .seconds(30),
        conflictVersions: ConflictVersions = .empty,
        startDownloading: @escaping @Sendable (URL) throws -> Void = { _ in }
    ) {
        self.init(
            root: root, downloadTimeout: downloadTimeout, conflictVersions: conflictVersions,
            coordination: .uncoordinated, startDownloading: startDownloading
        )
    }
}

/// The same of a folder's capture, which is Apple's for the same reason.
extension LampSyncFolderPublisher {
    static func capture(
        from folder: URL,
        fileManager: FileManager = .default,
        downloadItem: ((URL) throws -> Void)? = nil
    ) async throws -> LampSyncArchive {
        try await capture(
            from: folder, fileManager: fileManager, downloadItem: downloadItem ?? { _ in },
            conflictVersions: .empty
        )
    }
}
#endif
