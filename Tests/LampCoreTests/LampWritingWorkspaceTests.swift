import Foundation
import LampModuleKit
import Testing
@testable import LampCore


/// Finding a writing's workspace from its identifier, which is how a writing
/// tool reaches one: by identifier, never by a path an outside app chose.
struct LampWritingWorkspaceTests {
    private let libraryRoot = URL(fileURLWithPath: "/Users/someone/Lamp/Library")

    /// The folder name is a stored format in all but name: every workspace on
    /// every device already has one. If this value ever changes, the app stops
    /// finding workspaces it made yesterday — and it would find nothing rather
    /// than fail, so nothing else would notice.
    ///
    /// The expected names were computed from the algorithm independently —
    /// FNV-1a over the identifier's UTF-8, basis 14695981039346656037, prime
    /// 1099511628211 — and not read out of this function's own output, so they
    /// would catch the function changing rather than agree with it.
    ///
    /// These are not values to update when they disagree. A disagreement means
    /// the derivation has moved and every existing workspace has been
    /// orphaned.
    @Test func aknownIdentifierKeepsItsFolderName() {
        #expect(
            LampWritingWorkspace.directoryName(for: "7B4E2A10-9C3F-4D21-8A56-0E1F2C3D4B5A")
                == "7B4E2A10-9C3F-4D21-8A56-0E1F2C3D4B5A-e1288be9a6ffbc1d"
        )
        #expect(LampWritingWorkspace.directoryName(for: "abc") == "abc-e71fa2190541574b")
        #expect(LampWritingWorkspace.directoryName(for: "///") == "devotional-eed41417e7153e64")
    }

    @Test func thepathIsUnderTheLibrarysAgentWorkspaces() {
        let url = LampWritingWorkspace.url(libraryRootURL: libraryRoot, writingID: "abc")

        #expect(url.deletingLastPathComponent().path
            == "/Users/someone/Lamp/Library/AgentWorkspaces/Writing")
        #expect(url.lastPathComponent == LampWritingWorkspace.directoryName(for: "abc"))
    }

    /// A library from before writing was renamed keeps its workspaces in
    /// `AgentWorkspaces/Devotionals`. The first ask for the folder moves them,
    /// hard links and all, before anything looks.
    @Test func anEarlierLibrarysWorkspacesAreMovedOnTheFirstAsk() throws {
        let library = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-workspace-move-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: library) }
        let old = library.appendingPathComponent("AgentWorkspaces/Devotionals/talk", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("outline".utf8).write(to: old.appendingPathComponent("outline.md"))
        let objects = library.appendingPathComponent("AgentWorkspaces/.ContextObjects", isDirectory: true)
        try FileManager.default.createDirectory(at: objects, withIntermediateDirectories: true)
        try Data("source".utf8).write(to: objects.appendingPathComponent("object"))
        try FileManager.default.linkItem(
            at: objects.appendingPathComponent("object"), to: old.appendingPathComponent("source.md")
        )

        let root = LampWritingWorkspace.root(libraryRootURL: library)

        #expect(root.lastPathComponent == "Writing")
        #expect(try String(contentsOf: root.appendingPathComponent("talk/outline.md"), encoding: .utf8) == "outline")
        #expect(!FileManager.default.fileExists(atPath: library.appendingPathComponent("AgentWorkspaces/Devotionals").path))
        // The context file is still the same file as its object.
        let linked = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("talk/source.md").path)
        #expect((linked[.referenceCount] as? Int) == 2)
        // Reader chats beside it are not touched.
        #expect(FileManager.default.fileExists(atPath: objects.path))
    }

    /// An old folder that appears after the first move, from an older Lamp
    /// or a restore, is moved on the next ask: nothing is remembered as done.
    @Test func anOldFolderThatAppearsLaterIsMovedToo() throws {
        let library = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-workspace-later-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: library) }
        let root = LampWritingWorkspace.root(libraryRootURL: library)
        let late = library.appendingPathComponent("AgentWorkspaces/Devotionals/late/outline.md")
        try FileManager.default.createDirectory(at: late.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("late".utf8).write(to: late)

        _ = LampWritingWorkspace.root(libraryRootURL: library)

        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("late/outline.md").path))
        #expect(!FileManager.default.fileExists(atPath: library.appendingPathComponent("AgentWorkspaces/Devotionals").path))
    }

    /// Where both folders are there, each workspace the new one lacks is moved
    /// in; one in both stays where it was, nothing merged and nothing deleted.
    @Test func aWorkspaceInBothFoldersIsLeftWhereItWas() throws {
        let library = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-workspace-both-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: library) }
        for path in ["AgentWorkspaces/Devotionals/a/x.md", "AgentWorkspaces/Devotionals/b/old.md",
                     "AgentWorkspaces/Writing/b/new.md"] {
            let url = library.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: url)
        }

        let root = LampWritingWorkspace.root(libraryRootURL: library)

        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("a/x.md").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("b/new.md").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("b/old.md").path))
        #expect(FileManager.default.fileExists(
            atPath: library.appendingPathComponent("AgentWorkspaces/Devotionals/b/old.md").path
        ))
    }

    /// An identifier is not a path, and nothing in it can become one: every
    /// character that is not a letter, digit, hyphen or underscore is replaced,
    /// so a separator or a parent reference cannot survive into the name.
    @Test func anidentifierCannotClimbOutOfTheWorkspacesFolder() {
        for hostile in [
            "../../../../etc/passwd",
            "/etc/passwd",
            "..",
            "a/b/c",
            "~/Library",
        ] {
            let name = LampWritingWorkspace.directoryName(for: hostile)
            #expect(!name.contains("/"), "\(hostile) kept a separator")
            #expect(!name.contains(".."), "\(hostile) kept a parent reference")

            let url = LampWritingWorkspace.url(libraryRootURL: libraryRoot, writingID: hostile)
            #expect(
                url.standardizedFileURL.path.hasPrefix(
                    "/Users/someone/Lamp/Library/AgentWorkspaces/Writing/"
                ),
                "\(hostile) escaped the workspaces folder"
            )
        }
    }

    /// Two writings must never share a folder, however alike their identifiers
    /// read once the unusable characters are replaced.
    @Test func identifiersThatReadAlikeStillGetTheirOwnFolder() {
        let first = LampWritingWorkspace.directoryName(for: "a/b")
        let second = LampWritingWorkspace.directoryName(for: "a:b")

        #expect(first != second, "the hash is what keeps these apart")
        #expect(first.hasPrefix("a_b-"))
        #expect(second.hasPrefix("a_b-"))
    }

    @Test func anidentifierWithNothingUsableStillNamesAFolder() {
        let name = LampWritingWorkspace.directoryName(for: "///")

        #expect(name.hasPrefix("devotional-"))
        #expect(name != "devotional-")
    }

    // MARK: - Reading one

    @Test func awritingWithNoWorkspaceHasNone() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-writing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(
            LampWritingWorkspace.exists(libraryRootURL: root, writingID: "never-opened") == false
        )
    }

    @Test func thedraftAndItsContextAreReadFromTheWorkspace() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-writing-\(UUID().uuidString)", isDirectory: true)
        let workspace = LampWritingWorkspace.url(libraryRootURL: root, writingID: "living-hope")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("# Living Hope\n\nIt asks that we hold to it.\n".utf8).write(
            to: workspace.appendingPathComponent(LampWritingWorkspace.draftFilename)
        )

        #expect(LampWritingWorkspace.exists(libraryRootURL: root, writingID: "living-hope"))
        #expect(
            try LampWritingWorkspace.readDraft(libraryRootURL: root, writingID: "living-hope")
                .contains("hold to it")
        )
        // A workspace without a context document is still usable.
        #expect(
            LampWritingWorkspace.readContext(libraryRootURL: root, writingID: "living-hope") == nil
        )

        try Data("Audience: the Sunday class.\n".utf8).write(
            to: workspace.appendingPathComponent(LampWritingWorkspace.contextFilename)
        )
        #expect(
            LampWritingWorkspace.readContext(libraryRootURL: root, writingID: "living-hope")?
                .contains("Sunday class") == true
        )
    }
}

/// Tool output under a writing's sources, queued for removal from the server
/// as a reader's removal would be. The ledger and sweep skip tool
/// folders together in `LampWorkspaceSourceRemovalTests`.
struct LampToolOutputQueueTests {
    private func library() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-tool-output-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// Only tool output is queued, once, and the queue is written only when
    /// something is added: its date is a client's "work to publish" signal.
    @Test func toolOutputIsQueuedOnceAndTheQueueWrittenOnlyWhenItGrows() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = try LampWritingWorkspaceLayout.contextPath(folder: "w", relativePath: "deck-build/node_modules/a/index.js")
        let own = try LampWritingWorkspaceLayout.contextPath(folder: "w", relativePath: "deck-build/build.js")
        let members: [(path: String, presentSince: Int64?)] = [(lib, 1), (own, 1)]

        #expect(try await LampSyncRemovedModules.queueToolOutput(amongMembers: members, from: "a", inLibraryAt: root) == [lib])
        let queue = LampSyncRemovedModules.url(inLibraryAt: root)
        let dated = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: dated], ofItemAtPath: queue.path)

        #expect(try await LampSyncRemovedModules.queueToolOutput(amongMembers: members, from: "a", inLibraryAt: root).isEmpty)
        #expect(LampFileModification.date(of: queue) == dated, "written again with nothing added")
        #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt.keys.sorted() == [lib])
    }

    /// Dated past the member's own write, so a clock behind the uploader's
    /// cannot make the removal lose to it.
    @Test func aRemovalIsDatedPastTheMembersWrite() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let here = try LampWritingWorkspaceLayout.contextPath(folder: "w", relativePath: "deck/node_modules/here.js")
        let future: Int64 = 4_102_444_800_000  // 2100, ahead of the clock given

        // This device's clock behind the member's write, by a date of its own.
        _ = try await LampSyncRemovedModules.queueToolOutput(
            amongMembers: [(here, future)], from: "a", inLibraryAt: root, at: Date(timeIntervalSince1970: 1_600_000_000)
        )

        #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt[here] == future + 1)
    }
}
