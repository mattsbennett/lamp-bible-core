import Foundation
import Testing
@testable import LampModuleKit

private final class EditBeforeCoordinatedWriteFileManager: FileManager {
    let target: URL
    private var edited = false

    init(target: URL) { self.target = target }

    override func createDirectory(
        at url: URL,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]? = nil
    ) throws {
        if !edited && url.standardizedFileURL == target.deletingLastPathComponent().standardizedFileURL {
            edited = true
            try Data("later edit".utf8).write(to: target)
        }
        try super.createDirectory(
            at: url,
            withIntermediateDirectories: createIntermediates,
            attributes: attributes
        )
    }
}

private final class FailBeforeCoordinatedWriteFileManager: FileManager {
    let target: URL
    private var failed = false

    init(target: URL) { self.target = target }

    override func createDirectory(
        at url: URL,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]? = nil
    ) throws {
        if !failed && url.standardizedFileURL == target.deletingLastPathComponent().standardizedFileURL {
            failed = true
            throw LampSyncFolderPublisher.FolderError.unreadable(target.path)
        }
        try super.createDirectory(
            at: url,
            withIntermediateDirectories: createIntermediates,
            attributes: attributes
        )
    }
}

struct LampSyncFolderPublisherTests {
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-folder-publisher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func downloadsHiddenPlaceholderBeforeSnapshot() async throws {
        for name in ["notes.txt", "\u{FF9E}notes.txt", "notes\u{600}"] {
            try await checkPlaceholder(named: name)
        }
    }

    private func checkPlaceholder(named name: String) async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Remote", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let placeholder = folder.appendingPathComponent("." + name + ".icloud")
        try Data("cloud note".utf8).write(to: placeholder)

        let archive = try await LampSyncFolderPublisher.capture(
            from: folder,
            downloadItem: { original in
                try FileManager.default.moveItem(at: placeholder, to: original)
            }
        )
        #expect(archive.entries.map { Array($0.path.utf8) } == [Array(name.utf8)])
        #expect(archive.entries.first?.data == Data("cloud note".utf8))
    }

    /// A file iCloud holds unresolved conflict versions of stops the capture,
    /// which would otherwise take one side of it as the library.
    @Test func aFileWithUnresolvedVersionsStopsTheCapture() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Remote", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        let theirs = root.appendingPathComponent("theirs")
        try Data("theirs".utf8).write(to: theirs)
        let staged = StagedVersions()

        let archive = try await LampSyncFolderPublisher.capture(
            from: folder, fileManager: .default, downloadItem: { _ in }, conflictVersions: staged.seam
        )
        #expect(archive.entries.map(\.path) == ["notes.txt"])
        staged.add(theirs, to: folder.appendingPathComponent("notes.txt"))
        await #expect(throws: LampSyncFolderPublisher.FolderError.unresolvedVersions("notes.txt")) {
            try await LampSyncFolderPublisher.capture(
                from: folder, fileManager: .default, downloadItem: { _ in }, conflictVersions: staged.seam
            )
        }
    }

    @Test func missingFolderDoesNotLookEmpty() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        await #expect(throws: LampSyncFolderPublisher.FolderError.self) {
            try await LampSyncFolderPublisher.capture(from: root.appendingPathComponent("Missing"))
        }
    }

}
