import Foundation
import Testing
@testable import LampCore
@testable import LampModuleKit

#if canImport(Darwin)
/// A pass that stages under `/private/var`, as an iPhone's temporary folder
/// is, still gathers every document it copied there.
struct LampSyncPrivateStagingTests {
    @Test func documentsStagedUnderAPrivateFolderAreGathered() async throws {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("private-staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(root.path.hasPrefix("/private/"))
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let folder = LampWritingWorkspaceLayout.directoryName(for: "writing-1")
        let workspace = library.appendingPathComponent("AgentWorkspaces/Writing/\(folder)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try Data("# Outline\n".utf8).write(to: workspace.appendingPathComponent("outline.md"))
        let exports = root.appendingPathComponent("Run/Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)

        let found = try await LampSyncLocalFiles.workspaceFiles(
            inLibraryAt: library, stagingIn: exports, includingWorkspaceFiles: false
        )
        #expect(found.map(\.path) == ["Workspaces/Writing/\(folder)/Documents/outline.md"])
        #expect(found.map(\.kind) == [.writingDocument])
    }
}
#endif
