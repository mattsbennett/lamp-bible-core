import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// Moving one of a writing workspace’s documents to the Trash.
struct LampWorkspaceDocumentTrashTests {
    private func workspace() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-trash-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A trasher that records what it was given, and what the file held as
    /// it went, and moves nothing to the real Trash.
    private final class Trasher: @unchecked Sendable {
        var trashed: [URL] = []
        var contents: [String] = []
        func trash(_ url: URL) throws {
            trashed.append(url)
            contents.append((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            try FileManager.default.removeItem(at: url)
        }
    }

    @Test func aDocumentOfTheWritingsOwnIsMoved() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("outline.md")
        try "An outline.".write(to: file, atomically: true, encoding: .utf8)
        let trasher = Trasher()
        try await LampWorkspaceTextFileStore.moveToTrash(file, in: root, trash: { try trasher.trash($0) })
        #expect(trasher.trashed == [file])
        #expect(trasher.contents == ["An outline."])
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// The file changed after the editor read it: nothing is written or
    /// moved, for the editor to look again.
    @Test func aFileThatChangedSinceItWasReadIsLeftAlone() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("outline.md")
        try Data("As read.".utf8).write(to: file)
        let watch = LampDocumentPublication.watch(file)
        let saved = try await LampWorkspaceTextFileStore.writeOpened(
            "Rewritten meanwhile.", to: file, in: root, expecting: .text("As read.")
        )
        let edit = try #require(saved.publication)
        let trasher = Trasher()
        await #expect(throws: LampWorkspaceTextFileStore.TrashRefusal.fileChanged("outline.md")) {
            try await LampWorkspaceTextFileStore.moveToTrash(
                file, in: root, expecting: "As read.", trash: { try trasher.trash($0) }
            )
        }
        #expect(trasher.trashed.isEmpty)
        #expect(watch.latest == edit)
        #expect(try String(contentsOf: file, encoding: .utf8) == "Rewritten meanwhile.")
    }

    @LampWritingWorkspaceFiles
    @Test func trashExcludesAnEditThroughTheMoveAndTheNextSaveSeesRemoval() throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingDocumentStore(rootURL: root)
        let folder = store.folderURL(writingID: "w")
        let original = Data("original".utf8)
        try store.write(original, writingID: "w", name: "outline.md", replacing: nil)
        let file = folder.appendingPathComponent("outline.md")
        let writers = DispatchGroup()
        defer { writers.wait() }
        let removal = try LampWorkspaceTextFileStore.moveToTrash(file, in: folder, expecting: "original") { url in
            // A single-file writer can try the lock without entering the workspace actor.
            let attempted = DispatchSemaphore(value: 0)
            let contention = Outcome()
            DispatchQueue.global().async(group: writers) {
                defer { attempted.signal() }
                do {
                    let saved = try FileLocks.$onContention.withValue({ destination in
                        contention.set(destination.path)
                        attempted.signal()
                    }) {
                        try store.write(Data("edit".utf8), writingID: "w", name: "outline.md", replacing: original)
                    }
                    #expect(!saved)
                } catch { Issue.record(error) }
            }
            attempted.wait()
            #expect(contention.value == url.path)
            #expect(try Data(contentsOf: url) == original)
            try FileManager.default.removeItem(at: url)
        }
        let save = try LampWorkspaceTextFileStore.writeOpened("mine", to: file, in: folder, expecting: .text("original"))
        #expect(save.result == .removed && save.observed.generation == removal.generation)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// Never the draft, a file Lamp writes for the assistant, a file below
    /// the top (a context file is removed by its own act), a file outside
    /// the workspace, or a link.
    @Test func whatIsNotTheWritersOwnDocumentIsRefused() async throws {
        let root = try workspace()
        let outside = try workspace()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        let context = root.appendingPathComponent("context", isDirectory: true)
        try FileManager.default.createDirectory(at: context, withIntermediateDirectories: true)
        let elsewhere = outside.appendingPathComponent("elsewhere.md")
        var refused = [
            root.appendingPathComponent("draft.md"),
            root.appendingPathComponent("AGENTS.md"),
            root.appendingPathComponent("CLAUDE.md"),
            context.appendingPathComponent("source.md"),
            elsewhere,
        ]
        for file in refused {
            try "Text.".write(to: file, atomically: true, encoding: .utf8)
        }
        let link = root.appendingPathComponent("linked.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)
        refused.append(link)

        let trasher = Trasher()
        for file in refused {
            await #expect(throws: (any Error).self, "\(file.lastPathComponent)") {
                try await LampWorkspaceTextFileStore.moveToTrash(file, in: root, trash: { try trasher.trash($0) })
            }
        }
        #expect(trasher.trashed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: elsewhere.path))
    }

    @Test func trashAcceptsKnownTextWithNullButUndoStillRequiresExactBytes() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("notes.md")
        let text = "a\0b"
        try Data(("\u{FEFF}" + text).utf8).write(to: file)
        var unreadable: [URL] = []
        #expect(try LampWorkspaceTextFileStore.snapshots(in: root, unreadable: { unreadable.append($0) }).isEmpty)
        #expect(unreadable == [file])
        let trasher = Trasher()
        await #expect(throws: LampWorkspaceTextFileStore.TrashRefusal.fileChanged("notes.md")) {
            try await LampWorkspaceTextFileStore.moveToTrash(
                file, in: root, expectingBytes: Data(text.utf8), trash: { try trasher.trash($0) }
            )
        }
        #expect(trasher.trashed.isEmpty)
        try await LampWorkspaceTextFileStore.moveToTrash(
            file, in: root, expecting: text, trash: { try trasher.trash($0) }
        )
        #expect(trasher.trashed == [file])
    }

    /// A file with a byte-order mark reads as the editor read it, so it is
    /// not taken to have changed; one that no longer reads as text is.
    @Test func theFileIsComparedAsTheEditorReadsIt() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let marked = root.appendingPathComponent("marked.md")
        try (Data([0xEF, 0xBB, 0xBF]) + Data("With a mark.".utf8)).write(to: marked)
        let read = try LampWorkspaceTextFileStore.openableSnapshot(at: marked, in: root).contents
        let trasher = Trasher()
        try await LampWorkspaceTextFileStore.moveToTrash(marked, in: root, expecting: read, trash: { try trasher.trash($0) })
        #expect(trasher.trashed == [marked])

        let binary = root.appendingPathComponent("binary.md")
        try Data([0xFF, 0xFE, 0x00, 0xC3]).write(to: binary)
        await #expect(throws: LampWorkspaceTextFileStore.TrashRefusal.fileChanged("binary.md")) {
            try await LampWorkspaceTextFileStore.moveToTrash(binary, in: root, expecting: "As read.", trash: { try trasher.trash($0) })
        }
        #expect(FileManager.default.fileExists(atPath: binary.path))
    }
}
