import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// A writing import's workspace files: the documents and sources a manifest
/// names under a writing, as the reader finds them. Every fixture is made up.
struct LampWritingImportWorkspaceTests {
    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-writing-import-workspace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root.resolvingSymlinksInPath()
    }

    @discardableResult
    private func write(_ text: String, to path: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func manifest(_ json: String, in root: URL) throws {
        try write(json, to: "lamp-import.json", in: root)
    }

    private let talk = "---\ntitle: The Days of Noah\nlastModified: 2026-01-02T10:00:00Z\n---\n\nAs it was in the days of Noah.\n"

    /// A bundle holding one talk, its outline, and a folder of research.
    private func bundle() throws -> URL {
        let root = try scratch().appendingPathComponent("bundle", isDirectory: true)
        try write(talk, to: "talks/noah.md", in: root)
        try write("# Outline\n\n1. The ark\n", to: "talks/noah/outline.md", in: root)
        try write("Flood narratives compared.", to: "talks/noah/research/flood.txt", in: root)
        try write("%PDF-1.4 made up", to: "talks/noah/research/maps/ararat.pdf", in: root)
        try write("%PDF-1.4 a commentary", to: "library/genesis-commentary.pdf", in: root)
        return root
    }

    @Test func aWritingsDocumentsAndSourcesAreFoundUnderIt() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        try manifest("""
            {"formatVersion": 1, "writings": [{"file": "talks/noah.md",
              "documents": [{"file": "talks/noah/outline.md"}],
              "sources": [{"folder": "talks/noah/research"}, {"file": "library/genesis-commentary.pdf"}]}]}
            """, in: root)
        let files = try LampWritingImport.files(at: root)
        #expect(files.count == 1)
        let workspace = try #require(files[0].workspace)
        #expect(workspace.skipped.isEmpty)
        #expect(workspace.files.map(\.kind) == [.document, .source, .source, .source])
        #expect(workspace.files.map(\.name) == [
            "outline.md", "research/flood.txt", "research/maps/ararat.pdf", "genesis-commentary.pdf",
        ])
        #expect(workspace.files.map(\.path) == [
            "bundle/talks/noah/outline.md", "bundle/talks/noah/research/flood.txt",
            "bundle/talks/noah/research/maps/ararat.pdf", "bundle/library/genesis-commentary.pdf",
        ])
        #expect(workspace.files[0].bytes == Int64("# Outline\n\n1. The ark\n".utf8.count))
        #expect(workspace.files[0].byteLimit == LampWritingImportWorkspaceLimits.standard.documentBytes)
        #expect(workspace.files[1].byteLimit == LampWritingImportWorkspaceLimits.standard.sourceBytes)
        #expect(workspace.overLimit == nil)
    }

    @Test func withoutAManifestNothingIsAWorkspaceFile() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let files = try LampWritingImport.files(at: root)
        #expect(!files.isEmpty)
        #expect(files.allSatisfy { $0.workspace == nil })
    }

    @Test func documentsOrSourcesAtTheTopLevelAreRefusedWithTheFix() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        for key in ["documents", "sources"] {
            try manifest("""
                {"writings": [{"file": "talks/noah.md"}], "\(key)": [{"file": "talks/noah/outline.md"}]}
                """, in: root)
            #expect {
                try LampWritingImport.files(at: root)
            } throws: { error in
                let words = error.localizedDescription
                return words.contains("at its top level") && words.contains("under the writing they belong to")
            }
        }
    }

    @Test func pathsThatLeaveTheFolderOrAreNotThereAreRefused() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        for entry in [
            #""documents": [{"file": "../outside.md"}]"#,
            #""sources": [{"file": "/etc/hosts"}]"#,
            #""sources": [{"folder": "talks/./noah"}]"#,
            #""sources": [{"file": "talks/missing.pdf"}]"#,
            #""documents": [{"file": "library/genesis-commentary.pdf"}]"#,
            #""documents": [{"file": "talks/noah/research"}]"#,
            #""sources": [{"file": "talks/noah/research"}]"#,
            #""sources": [{"folder": "library/genesis-commentary.pdf"}]"#,
            #""sources": [{"file": "a", "folder": "b"}]"#,
            // A combining mark after a slash: split on characters, the `..`
            // before it would hide in one part with the name after it.
            #""documents": [{"file": "talks/../\u0301outline.md"}]"#,
            #""sources": [{"file": "talks/noah/../\u0301../library/genesis-commentary.pdf"}]"#,
        ] {
            try manifest(#"{"writings": [{"file": "talks/noah.md", \#(entry)}]}"#, in: root)
            #expect(throws: LampLibraryError.self, "\(entry)") { try LampWritingImport.files(at: root) }
        }
    }

    @Test func linksAreSkippedWhereverTheyAreAndSaid() throws {
        let root = try bundle()
        let outside = root.deletingLastPathComponent().appendingPathComponent("outside", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        try write("secret", to: "private.txt", in: outside)
        let fm = FileManager.default
        // A named file that is a link, a named folder that is a link, a file
        // reached through a linked folder, and a link inside a named folder.
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked.txt"), withDestinationURL: outside.appendingPathComponent("private.txt"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked-folder"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("talks/noah/research/escape"), withDestinationURL: outside)
        try manifest("""
            {"writings": [{"file": "talks/noah.md",
              "documents": [{"file": "linked-folder/notes.md"}],
              "sources": [{"file": "linked.txt"}, {"folder": "linked-folder"},
                          {"file": "linked-folder/private.txt"}, {"folder": "talks/noah/research"}]}]}
            """, in: root)
        let workspace = try #require(try LampWritingImport.files(at: root).first?.workspace)
        #expect(!workspace.files.contains { $0.path.contains("linked") || $0.path.contains("escape") })
        let skipped = Dictionary(uniqueKeysWithValues: workspace.skipped.map { ($0.path, $0.reason) })
        #expect(skipped["bundle/linked.txt"] == LampWritingImportWorkspaceFiles.Reason.link)
        #expect(skipped["bundle/linked-folder"] == LampWritingImportWorkspaceFiles.Reason.link)
        #expect(skipped["bundle/linked-folder/private.txt"] == LampWritingImportWorkspaceFiles.Reason.throughLink)
        #expect(skipped["bundle/linked-folder/notes.md"] == LampWritingImportWorkspaceFiles.Reason.throughLink)
        #expect(skipped["bundle/talks/noah/research/escape"] == LampWritingImportWorkspaceFiles.Reason.link)
        #expect(workspace.sources.map(\.name) == ["research/flood.txt", "research/maps/ararat.pdf"])
    }

    @Test func hiddenEntriesToolFoldersAndInstructionFilesAreSkippedAtAnyDepth() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        try write("x", to: "talks/noah/research/.DS_Store", in: root)
        try write("x", to: "talks/noah/research/.cache/a.txt", in: root)
        try write("x", to: "talks/noah/research/node_modules/pkg/index.js", in: root)
        try write("x", to: "talks/noah/research/maps/Claude.md", in: root)
        try write("x", to: "talks/noah/research/maps/deeper/AGENTS.md", in: root)
        try write("x", to: "talks/noah/research/GEMINI.md", in: root)
        try write("{}", to: "talks/noah/research/opencode.json", in: root)
        try write("x", to: "talks/noah/CLAUDE.md", in: root)
        try write("x", to: "talks/noah/.hidden.md", in: root)
        try manifest("""
            {"writings": [{"file": "talks/noah.md",
              "documents": [{"file": "talks/noah/CLAUDE.md"}, {"file": "talks/noah/.hidden.md"}],
              "sources": [{"folder": "talks/noah/research"}, {"file": "talks/noah/research/GEMINI.md"}]}]}
            """, in: root)
        let workspace = try #require(try LampWritingImport.files(at: root).first?.workspace)
        #expect(workspace.files.map(\.name) == ["research/flood.txt", "research/maps/ararat.pdf"])
        let reasons = Dictionary(workspace.skipped.map { ($0.path, $0.reason) }, uniquingKeysWith: { a, _ in a })
        let reason = LampWritingImportWorkspaceFiles.Reason.self
        #expect(reasons["bundle/talks/noah/CLAUDE.md"] == reason.instructions)
        #expect(reasons["bundle/talks/noah/.hidden.md"] == reason.hidden)
        #expect(reasons["bundle/talks/noah/research/.DS_Store"] == reason.hidden)
        #expect(reasons["bundle/talks/noah/research/.cache"] == reason.hidden)
        #expect(reasons["bundle/talks/noah/research/node_modules"] == reason.toolFolder)
        #expect(reasons["bundle/talks/noah/research/maps/Claude.md"] == reason.instructions)
        #expect(reasons["bundle/talks/noah/research/maps/deeper/AGENTS.md"] == reason.instructions)
        #expect(reasons["bundle/talks/noah/research/GEMINI.md"] == reason.instructions)
        #expect(reasons["bundle/talks/noah/research/opencode.json"] == reason.instructions)
    }

    @Test func aFileNamedInsideAHiddenOrToolFolderIsSkippedAsAWalkWouldSkipIt() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        try write("x", to: "node_modules/pkg/index.js", in: root)
        try write("# Notes", to: ".obsidian/notes.md", in: root)
        try manifest("""
            {"writings": [{"file": "talks/noah.md",
              "documents": [{"file": ".obsidian/notes.md"}],
              "sources": [{"file": "node_modules/pkg/index.js"}, {"folder": "node_modules/pkg"},
                          {"file": "Node_Modules/pkg/index.js"}]}]}
            """, in: root)
        let workspace = try #require(try LampWritingImport.files(at: root).first?.workspace)
        #expect(workspace.files.isEmpty)
        let reason = LampWritingImportWorkspaceFiles.Reason.self
        #expect(workspace.skipped.map(\.reason) == [reason.hidden, reason.toolFolder, reason.toolFolder, reason.toolFolder])
    }

    @Test func aWalkOfEmptyFoldersPastTheLimitIsStillSaid() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        var limits = LampWritingImportWorkspaceLimits.standard
        limits.sources = 1
        for index in 1...111 {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("empty/\(index)"), withIntermediateDirectories: true)
        }
        try manifest("""
            {"writings": [{"file": "talks/noah.md", "sources": [{"folder": "empty"}]}]}
            """, in: root)
        let workspace = try #require(try LampWritingImport.files(at: root, limits: limits).first?.workspace)
        #expect(workspace.files.isEmpty && workspace.skipped.isEmpty)
        #expect(workspace.walkStopped)
        #expect(!workspace.isEmpty)
    }

    @Test func instructionNamesAreComparedAsTheDiskComparesThem() {
        for name in ["AGENTS.md", "claude.md", "Claude.MD", "GEMINI.md", "opencode.json", "OpenCode.jsonc", "CLAUDE.md"] {
            #expect(LampWritingWorkspaceLayout.isInstructionName(name), "\(name)")
        }
        // The long s folds to s, as the disk folds it.
        #expect(LampWritingWorkspaceLayout.isInstructionName("agent\u{017F}.md"))
        for name in ["claude.md.txt", "my-claude.md", "agents.markdown", "outline.md"] {
            #expect(!LampWritingWorkspaceLayout.isInstructionName(name), "\(name)")
        }
    }

    @Test func theStandardLimitsAreTheOwners() {
        let standard = LampWritingImportWorkspaceLimits.standard
        #expect(standard.documents == 50)
        #expect(standard.documentBytes == 1_000_000)
        #expect(standard.sources == 500)
        #expect(standard.sourceBytes == 200_000_000)
        #expect(standard.totalSourceBytes == 1_000_000_000)
    }

    @Test func aFoldersWalkStopsOneSourcePastTheLimit() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        for index in 1...10 { try write("note \(index)", to: "many/\(index).txt", in: root) }
        try manifest("""
            {"writings": [{"file": "talks/noah.md", "sources": [{"folder": "many"}]}]}
            """, in: root)
        var limits = LampWritingImportWorkspaceLimits.standard
        limits.sources = 3
        let over = try #require(try LampWritingImport.files(at: root, limits: limits).first?.workspace)
        #expect(over.sources.count == 4)
        #expect(over.overLimit?.contains("More than 3 source files") == true)
        limits.sources = 10
        let at = try #require(try LampWritingImport.files(at: root, limits: limits).first?.workspace)
        #expect(at.sources.count == 10)
        #expect(at.overLimit == nil)
    }

    @Test func aFolderOfEntriesPassedOverIsNotWalkedWithoutEnd() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        var limits = LampWritingImportWorkspaceLimits.standard
        limits.sources = 1
        // 10 + 100 entries may be seen; 111 hidden files are one too many.
        for index in 1...111 { try write("x", to: "hidden/.\(index)", in: root) }
        try manifest("""
            {"writings": [{"file": "talks/noah.md", "sources": [{"folder": "hidden"}]}]}
            """, in: root)
        let workspace = try #require(try LampWritingImport.files(at: root, limits: limits).first?.workspace)
        #expect(workspace.walkStopped)
        #expect(!workspace.isEmpty)
        // Not one of them listed: the folder held more than may be read.
        #expect(workspace.skipped.isEmpty)
        #expect(workspace.overLimit?.contains("more than 110 entries") == true)
        try FileManager.default.removeItem(at: root.appendingPathComponent("hidden/.111"))
        let fits = try #require(try LampWritingImport.files(at: root, limits: limits).first?.workspace)
        #expect(!fits.walkStopped)
        #expect(fits.overLimit == nil)
    }

    @Test func countsAndTotalsOverTheirLimitsRefuseTheRowsFiles() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        try write("a", to: "docs/a.md", in: root)
        try write("b", to: "docs/b.md", in: root)
        try write(String(repeating: "x", count: 60), to: "big/one.bin", in: root)
        try write(String(repeating: "y", count: 50), to: "big/two.bin", in: root)
        try manifest("""
            {"writings": [{"file": "talks/noah.md",
              "documents": [{"file": "docs/a.md"}, {"file": "docs/b.md"}],
              "sources": [{"folder": "big"}]}]}
            """, in: root)
        var limits = LampWritingImportWorkspaceLimits.standard
        limits.documents = 2
        limits.totalSourceBytes = 110
        #expect(try LampWritingImport.files(at: root, limits: limits).first?.workspace?.overLimit == nil)
        limits.documents = 1
        #expect(try LampWritingImport.files(at: root, limits: limits).first?.workspace?.overLimit?.contains("More than 1 documents") == true)
        limits.documents = 2
        limits.totalSourceBytes = 109
        #expect(try LampWritingImport.files(at: root, limits: limits).first?.workspace?.overLimit?.contains("in all") == true)
        // A file too large on its own is left out of the total, one by one.
        limits.sourceBytes = 55
        let workspace = try #require(try LampWritingImport.files(at: root, limits: limits).first?.workspace)
        #expect(workspace.overLimit == nil)
        #expect(workspace.sources.map(\.isTooLarge) == [true, false])
    }

    @Test func aReadStopsOneBytePastTheLimitAndFollowsNoLink() throws {
        let root = try bundle()
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        try write("12345", to: "sized/five.txt", in: root)
        try manifest("""
            {"writings": [{"file": "talks/noah.md", "sources": [{"folder": "sized"}]}]}
            """, in: root)
        var limits = LampWritingImportWorkspaceLimits.standard
        limits.sourceBytes = 5
        let file = try #require(try LampWritingImport.files(at: root, limits: limits).first?.workspace?.files.first)
        #expect(try file.readDigest().bytes == 5)
        #expect(try file.readContents() == Data("12345".utf8))
        // It grows after it was found.
        try write("123456", to: "sized/five.txt", in: root)
        #expect(throws: LampWritingImportWorkspaceFiles.ReadError.tooLarge(file.path, limit: 5)) { try file.readDigest() }
        #expect(throws: LampWritingImportWorkspaceFiles.ReadError.tooLarge(file.path, limit: 5)) { try file.readContents() }
        // Its folder becomes a link to a folder holding the same name.
        let fm = FileManager.default
        let elsewhere = root.deletingLastPathComponent().appendingPathComponent("elsewhere", isDirectory: true)
        try write("12345", to: "five.txt", in: elsewhere)
        try fm.removeItem(at: root.appendingPathComponent("sized"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("sized"), withDestinationURL: elsewhere)
        #expect(throws: LampWritingImportWorkspaceFiles.ReadError.notAPlainFile("sized/five.txt")) { try file.readDigest() }
        // Or the file itself becomes a link.
        try fm.removeItem(at: root.appendingPathComponent("sized"))
        try fm.createDirectory(at: root.appendingPathComponent("sized"), withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: root.appendingPathComponent("sized/five.txt"), withDestinationURL: elsewhere.appendingPathComponent("five.txt"))
        #expect(throws: LampWritingImportWorkspaceFiles.ReadError.notAPlainFile("sized/five.txt")) { try file.readDigest() }
    }
}
