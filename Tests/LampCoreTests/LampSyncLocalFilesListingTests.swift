#if canImport(Darwin)
import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// How often a gather lists a folder. Apart from the other gathering tests
/// because Linux's Foundation declares the listing by URL in an extension,
/// where it cannot be overridden and so cannot be counted.
struct LampSyncLocalFilesListingTests {
    private func makeDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-local-listings-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ contents: String, at relativePath: String, in library: URL) throws {
        let url = library.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
    }

    /// The gather lists `Media/Commentaries` once and each commentary's
    /// folder once, however many pictures the manifest names: a member's
    /// check does not list the folders again.
    @Test(arguments: LampSyncLocalFilesTests.plainKinds)
    func theGatherListsEachFolderOnce(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let folders = 50, each = 6
        var paths: [String] = []
        for f in 0..<folders {
            for p in 0..<each {
                try write("p", at: "Media/\(kind.folder)/c\(f)/plate-\(p).png", in: library)
                paths.append("\(kind.mediaDirectory)/c\(f)/plate-\(p).png")
            }
        }
        let ids = (0..<folders).map { "c\($0)" }
        let counting = CountingFileManager()
        let placement = LampPlainMediaPlacement(
            libraryRoot: library, kind: kind, modulesHere: ids, remotePaths: paths, fileManager: counting
        )

        let found = LampSyncLocalFiles.plainMedia(
            modules: ids, remotePaths: paths, placement: placement, fileManager: counting
        )

        #expect(found.refused.isEmpty)
        #expect(found.candidates.count == folders * each)
        #expect(counting.listings <= 2 * folders + 5, "\(counting.listings) listings for \(paths.count) pictures")
        // And folds each name about once: a folder's spelling is asked once
        // an ID, of the names that fold as it does.
        #expect(placement.folds <= 3 * paths.count + 4 * folders, "\(placement.folds) folds for \(paths.count) pictures")
    }
}

/// A file manager that counts the folders it is asked to list.
final class CountingFileManager: FileManager, @unchecked Sendable {
    private let lock = NSLock()
    private var _listings = 0
    var listings: Int { lock.withLock { _listings } }

    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        lock.withLock { _listings += 1 }
        return try super.contentsOfDirectory(atPath: path)
    }

    override func contentsOfDirectory(
        at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options mask: FileManager.DirectoryEnumerationOptions = []
    ) throws -> [URL] {
        lock.withLock { _listings += 1 }
        return try super.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: mask)
    }
}
#endif
