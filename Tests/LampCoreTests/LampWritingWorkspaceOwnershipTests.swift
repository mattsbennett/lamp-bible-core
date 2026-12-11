import Foundation
import Testing

/// A writing workspace's tree has one owner, `LampWritingWorkspaceFiles`, so a
/// preparation, a pane's own writes and a sync pass taking a workspace in
/// cannot interleave. Nothing in the language holds that here: in Swift 5
/// mode an unannotated writer is a warning and runs on whoever called it. So
/// this reads the source, as the Mac's `WorkspaceFileOwnershipTests` does for
/// its writers.
struct LampWritingWorkspaceOwnershipTests {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The owner exists, and is an actor of its own rather than the main one
    /// under a new name: it serialises file work, and on the main actor it
    /// would serialise drawing with it.
    @Test func theOwnerIsItsOwnActor() throws {
        let source = try source("Sources/LampCore/LampWritingWorkspace.swift")
        let declaration = try #require(source.range(of: "public actor LampWritingWorkspaceFiles"))
        #expect(source[..<declaration.lowerBound].hasSuffix("@globalActor\n"))
    }

    /// Each of core's writers of a workspace's tree is on the owner, the line
    /// before it says so.
    @Test(arguments: [
        ("Sources/LampCore/LampSyncRemovedModules.swift", "static func queueToolOutput("),
    ])
    func eachWriterIsOnTheOwner(file: String, declaration: String) throws {
        let source = try source(file)
        let found = try #require(source.range(of: declaration), "\(declaration) is gone from \(file)")
        // The whole line above the declaration's own, past its indent.
        let above = source[..<found.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        let before = above.last ?? ""
        #expect(before.contains("@LampWritingWorkspaceFiles"), "\(declaration) is off the owner")
    }
}
