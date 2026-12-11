import Foundation
import LampModuleKit
import Testing
@testable import LampCore

struct LampWorkspaceTextFileStoreTests {
    @Test func aMarkAfterADotDoesNotRetitleAHiddenFile() {
        let name = ".\u{301}outline.md"
        #expect(LampWorkspaceDocumentTitle.formatted(name) == name)
        #expect(LampWorkspaceDocumentTitle.formatted("Part-\u{301}Two.md") == "Part \u{301}Two")
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("part/\u{301}two.md") == nil)
    }

    @Test func discoversOnlyTopLevelUserFacingTextDocuments() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        try "# Outline".write(
            to: workspace.appendingPathComponent("outline.md"),
            atomically: true,
            encoding: .utf8
        )
        try "Summary".write(
            to: workspace.appendingPathComponent("summary.txt"),
            atomically: true,
            encoding: .utf8
        )
        try "Main".write(
            to: workspace.appendingPathComponent("draft.md"),
            atomically: true,
            encoding: .utf8
        )
        try Data("Skipped".utf8).write(to: workspace.appendingPathComponent("\u{301}notes.md"))
        try Data([0, 1, 2]).write(to: workspace.appendingPathComponent("presentation.lampdeck"))
        let nested = workspace.appendingPathComponent("context", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try "Source".write(
            to: nested.appendingPathComponent("source.md"),
            atomically: true,
            encoding: .utf8
        )

        let snapshots = try LampWorkspaceTextFileStore.snapshots(
            in: workspace,
            excludingFilenames: ["draft.md"]
        )

        #expect(snapshots.map(\.id) == ["outline.md", "summary.txt"])
        #expect(snapshots.map(\.contents) == ["# Outline", "Summary"])
    }

    @Test func writesOnlySupportedTopLevelDocuments() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let outline = workspace.appendingPathComponent("outline.md")
        try LampWorkspaceTextFileStore.write("# Revised", to: outline, in: workspace)
        #expect(try String(contentsOf: outline, encoding: .utf8) == "# Revised")

        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.write("No", to: workspace.appendingPathComponent("\u{301}notes.md"), in: workspace)
        }
        let nested = workspace.appendingPathComponent("context/source.md")
        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.write("No", to: nested, in: workspace)
        }

        let deck = workspace.appendingPathComponent("slides.lampdeck")
        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.write("No", to: deck, in: workspace)
        }
    }

    @Test func createsMarkdownDocumentsWithNFCFilenames() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingDocumentStore(rootURL: root)
        let workspace = store.folderURL(writingID: "w")
        let composed = "R\u{F6}mer.md"
        let snapshot = try LampWorkspaceTextFileStore.createMarkdownDocument(
            named: "Ro\u{308}mer.md", in: workspace, initialContents: "Romans"
        )

        let url = try store.url(writingID: "w", name: composed)
        #expect(try String(contentsOf: url, encoding: .utf8) == "Romans")
        // Apple hands a file URL's path back decomposed whatever was written,
        // so the bytes are asked of the file only where they are kept.
        #if os(Linux)
        #expect(snapshot.id.utf8.elementsEqual(composed.utf8))
        let names = try FileManager.default.contentsOfDirectory(atPath: workspace.path)
        #expect(names.map { Array($0.utf8) } == [Array(composed.utf8)])
        #endif
    }

    @Test func createsSafeUniquelyNamedMarkdownDocuments() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("Series Outline") == "Series Outline.md")
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("research.markdown") == "research.markdown")
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("notes.txt") == nil)
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("../notes.md") == nil)
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename(".\u{301}notes.md") == nil)
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("\u{301}notes.md") == nil)
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("\u{903}notes") == nil)
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("n-\u{301}otes") == "n-\u{301}otes.md")
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("draft.md") == nil)
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("draft.markdown") == nil)
        #expect(LampWorkspaceTextFileStore.normalizedMarkdownFilename("AGENTS.md") == nil)

        let snapshot = try LampWorkspaceTextFileStore.createMarkdownDocument(
            named: "Series Outline",
            in: workspace,
            initialContents: "# Series Outline\n"
        )
        #expect(snapshot.id == "Series Outline.md")
        #expect(snapshot.contents == "# Series Outline\n")
        #expect(try String(contentsOf: snapshot.url, encoding: .utf8) == "# Series Outline\n")

        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.createMarkdownDocument(
                named: "series outline.MD",
                in: workspace
            )
        }
    }
}
