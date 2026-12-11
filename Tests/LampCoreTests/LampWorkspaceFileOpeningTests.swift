import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// Any file inside the workspace can now be opened, at any depth — but only
/// inside it, and only if it is text.
struct LampWorkspaceFileOpeningTests {
    private func makeWorkspace() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lamp-open-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("deck"), withIntermediateDirectories: true
        )
        return root
    }

    @Test func aFileInASubdirectoryOpens() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("deck/presentation.lampdeck")
        try #"{"slides":[]}"#.write(to: file, atomically: true, encoding: .utf8)

        let snapshot = try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: workspace)
        #expect(snapshot.contents == #"{"slides":[]}"#)
        #expect(LampWorkspaceTextFileStore.relativePath(of: file, in: workspace)
            == "deck/presentation.lampdeck")
    }

    /// The listing deliberately leaves these out; that is a reason not to show
    /// them, not a reason to refuse to open them.
    @Test func aFileTheListingLeavesOutStillOpens() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("AGENTS.md")
        try "Instructions".write(to: file, atomically: true, encoding: .utf8)

        let listed = try LampWorkspaceTextFileStore.snapshots(
            in: workspace, excludingFilenames: ["AGENTS.md"]
        )
        #expect(listed.isEmpty)
        #expect(try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: workspace).contents
            == "Instructions")
    }

    @Test func aFileOutsideTheWorkspaceIsRefused() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let outside = workspace.deletingLastPathComponent()
            .appendingPathComponent("elsewhere-\(UUID().uuidString).md")
        try "Not yours".write(to: outside, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: outside) }

        #expect(LampWorkspaceTextFileStore.relativePath(of: outside, in: workspace) == nil)
        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.openableSnapshot(at: outside, in: workspace)
        }
    }

    @Test func aDistinctSiblingWithAnEquivalentNameIsOutside() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = root.appendingPathComponent("Caf\u{e9}", isDirectory: true)
        let sibling = root.appendingPathComponent("Cafe\u{301}", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false)
        // Some volumes resolve both spellings to the same directory.
        guard !FileManager.default.fileExists(atPath: sibling.path) else { return }
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: false)
        let file = sibling.appendingPathComponent("notes.md")
        try "original".write(to: file, atomically: true, encoding: .utf8)

        #expect(LampWorkspaceTextFileStore.relativePath(of: file, in: workspace) == nil)
        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.writeOpened("changed", to: file, in: workspace)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "original")
    }

    /// `..` must not be a way out, however the path is spelled.
    @Test func climbingOutWithDotDotIsRefused() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let outside = workspace.deletingLastPathComponent()
            .appendingPathComponent("climb-\(UUID().uuidString).md")
        try "Not yours".write(to: outside, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: outside) }

        let climbed = workspace
            .appendingPathComponent("deck")
            .appendingPathComponent("..")
            .appendingPathComponent("..")
            .appendingPathComponent(outside.lastPathComponent)
        #expect(LampWorkspaceTextFileStore.relativePath(of: climbed, in: workspace) == nil)
    }

    @Test func bytesThatAreNotTextAreRefused() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("image.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0xFF, 0xFE]).write(to: file)

        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: workspace)
        }
    }

    @Test func aFileOpenedInASubdirectoryCanBeSavedBack() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("deck/notes.md")
        try "before".write(to: file, atomically: true, encoding: .utf8)

        try LampWorkspaceTextFileStore.writeOpened("after", to: file, in: workspace)
        #expect(try String(contentsOf: file, encoding: .utf8) == "after")
    }

    @Test func savingOutsideTheWorkspaceIsRefused() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let outside = workspace.deletingLastPathComponent()
            .appendingPathComponent("escape-\(UUID().uuidString).md")
        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.writeOpened("x", to: outside, in: workspace)
        }
        #expect(!FileManager.default.fileExists(atPath: outside.path))
    }
}
