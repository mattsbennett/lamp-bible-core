import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// Any file inside the workspace can now be opened, at any depth — but only
/// inside it, and only if it is text.
@LampWritingWorkspaceFiles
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
            try LampWorkspaceTextFileStore.writeOpened("changed", to: file, in: workspace, expecting: .text("original"))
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

    @Test func aMissingDirectoryBeforeDotDotIsRefused() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("missing/../notes.md", isDirectory: false)
        try #require(file.pathComponents.contains(".."))
        #if canImport(Darwin)
        #expect(LampDocumentPublication.path(file) == file.path)
        #endif
        #expect {
            try LampWorkspaceTextFileStore.observeOpened(at: file, in: workspace)
        } throws: { ($0 as? CocoaError)?.code == .fileReadNoPermission }
    }

    @Test func companionMetadataDistinguishesAbsenceFromFailure() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let directory = workspace.appendingPathComponent("archive.md")
        let target = workspace.appendingPathComponent("draft.txt")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try Data("draft".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(
            at: workspace.appendingPathComponent("link.md"), withDestinationURL: target
        )
        var unreadable: [URL] = []
        let files = try LampWorkspaceTextFileStore.snapshots(in: workspace, unreadable: { unreadable.append($0) })
        #expect(files.map(\.url) == [target])
        #expect(unreadable.isEmpty)

        let gone = workspace.appendingPathComponent("gone.md", isDirectory: false)
        #expect(try !LampWorkspaceTextFileStore.isRegularCompanion(gone))
        let invalid = workspace.appendingPathComponent(String(repeating: "x", count: 512) + ".md", isDirectory: false)
        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.isRegularCompanion(invalid)
        }
    }

    @Test func openingDistinguishesMissingFilesFromObservationFailures() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("gone.md")
        #expect {
            try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: workspace)
        } throws: { ($0 as? CocoaError)?.code == .fileReadNoSuchFile }

        let tooLong = workspace.appendingPathComponent(String(repeating: "x", count: 512))
        #expect {
            try LampWorkspaceTextFileStore.openableSnapshot(at: tooLong, in: workspace)
        } throws: { ($0 as? CocoaError)?.code == .fileReadUnknown }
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

        #expect(try LampWorkspaceTextFileStore.writeOpened("after", to: file, in: workspace, expecting: .text("before")).result
            == .saved(previous: "before"))
        #expect(try String(contentsOf: file, encoding: .utf8) == "after")

        // The pushed editor can still replace an existing file or keep a removed one.
        try LampWorkspaceTextFileStore.writeOpened("replace", to: file, in: workspace)
        #expect(try Data(contentsOf: file) == Data("replace".utf8))
        try FileManager.default.removeItem(at: file)
        try LampWorkspaceTextFileStore.writeOpened("keep", to: file, in: workspace)
        #expect(try Data(contentsOf: file) == Data("keep".utf8))
    }

    @Test(arguments: [
        ("a\0b", "ab"),
        ("before", "a\0b"),
        ("\u{FEFF}before", "after"),
        ("before", "\u{FEFF}after"),
    ])
    func theMacWriterSavesTheSubmittedUTF8(original: String, edit: String) throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("notes.md")
        try Data(original.utf8).write(to: file)
        try LampWorkspaceTextFileStore.writeOpened(edit, to: file, in: workspace)
        #expect(try Data(contentsOf: file) == Data(edit.utf8))
    }

    @Test func theMacWriterReplacesAnEquivalentSpelling() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("notes.md")
        try Data("Cafe\u{301}".utf8).write(to: file)
        let submitted = "Caf\u{e9}"
        try LampWorkspaceTextFileStore.writeOpened(submitted, to: file, in: workspace)
        #expect(try Data(contentsOf: file) == Data(submitted.utf8))
    }

    @Test func aDirectoryLinkWithinTheWorkspaceCannotOpenAnEditableTab() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let directory = workspace.appendingPathComponent("deck")
        let file = directory.appendingPathComponent("notes.md")
        try Data("original".utf8).write(to: file)
        let link = workspace.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)
        let alias = link.appendingPathComponent("notes.md")

        #expect(try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: workspace).contents == "original")
        #expect(throws: CocoaError.self) {
            try LampWorkspaceTextFileStore.openableSnapshot(at: alias, in: workspace)
        }
        #expect(throws: CocoaError.self) {
            try LampWorkspaceTextFileStore.writeOpened("edit", to: alias, in: workspace, expecting: .force)
        }
        #expect(try Data(contentsOf: file) == Data("original".utf8))
    }

    @Test func companionsWithNullAreUnreadableAndCannotBeOpenedOrCreated() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let existing = workspace.appendingPathComponent("existing.md")
        try Data("a\0b".utf8).write(to: existing)
        var unreadable: [URL] = []
        #expect(try LampWorkspaceTextFileStore.snapshots(in: workspace, unreadable: { unreadable.append($0) }).isEmpty)
        #expect(unreadable.count == 1)
        #expect(throws: CocoaError.self) {
            try LampWorkspaceTextFileStore.openableSnapshot(at: existing, in: workspace)
        }
        #expect(throws: CocoaError.self) {
            try LampWorkspaceTextFileStore.createMarkdownDocument(
                named: "new.md", in: workspace, initialContents: "a\0b"
            )
        }
        #expect(!FileManager.default.fileExists(atPath: workspace.appendingPathComponent("new.md").path))
    }

    @Test func submittedNullCannotReplaceOrRecreateText() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("notes.md")
        #expect(throws: CocoaError.self) {
            try LampWorkspaceTextFileStore.writeOpened("a\0b", to: file, in: workspace, expecting: .absent)
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try Data("original".utf8).write(to: file)
        for expectation in [LampWorkspaceTextFileStore.Expectation.text("original"), .force] {
            #expect(throws: CocoaError.self) {
                try LampWorkspaceTextFileStore.writeOpened("a\0b", to: file, in: workspace, expecting: expectation)
            }
            #expect(try Data(contentsOf: file) == Data("original".utf8))
        }
        #expect(try LampWorkspaceTextFileStore.writeOpened("edit", to: file, in: workspace, expecting: .force).result
            == .saved(previous: "original"))
    }

    @Test func recreationPublishesTheCompleteStagedFileExclusively() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        // A hand-opened file bypasses the companion name check, so only
        // exclusive placement can protect the intervening creation below.
        let file = workspace.appendingPathComponent("notes")
        let text = "first line\nlast line"
        var staged: LampExclusivePlacement.FileIdentity?
        let result = try LampWritingDocumentStore.writeOpened(text, to: file, in: workspace, expecting: .force) { url in
            #expect(try Data(contentsOf: url) == Data(text.utf8))
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(try LampWorkspaceTextFileStore.snapshots(in: workspace).isEmpty)
            staged = try #require(LampExclusivePlacement.FileIdentity(of: url))
        }
        #expect(result.result == .saved(previous: nil))
        #expect(staged != nil)
        #expect(LampExclusivePlacement.FileIdentity(of: file) == staged)
        #expect(try Data(contentsOf: file) == Data(text.utf8))

        try FileManager.default.removeItem(at: file)
        #expect(throws: (any Error).self) {
            try LampWritingDocumentStore.writeOpened(text, to: file, in: workspace, expecting: .absent) { _ in
                try Data("other".utf8).write(to: file, options: .withoutOverwriting)
            }
        }
        #expect(try Data(contentsOf: file) == Data("other".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: workspace.path).sorted() == ["deck", "notes"])
    }

    @Test func recreationRefusesACaseVariantBeforeExclusivePlacement() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("Notes.md")
        let renamed = workspace.appendingPathComponent("notes.md")
        // Introduce the other spelling after the absence check even on
        // volumes where it would otherwise be read as the original.
        #expect {
            try LampWritingDocumentStore.writeOpened("edit", to: file, in: workspace, expecting: .absent) { _ in
                try Data("other".utf8).write(to: renamed, options: .withoutOverwriting)
            }
        } throws: { error in
            (error as? CocoaError)?.code == .fileWriteFileExists
        }
        #expect(try Data(contentsOf: renamed) == Data("other".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: workspace.path).sorted() == ["deck", "notes.md"])
    }

    @Test func anEditPreservesTheFilesSignatureAndAllSubmittedScalars() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("marked.md")
        let signature = Data([0xef, 0xbb, 0xbf])
        try (signature + Data("initial".utf8)).write(to: file)
        #expect(try LampWorkspaceTextFileStore.snapshots(in: workspace).first?.contents == "initial")
        let edit = "Cafe\u{301}\u{FEFF}."
        #expect(try LampWorkspaceTextFileStore.writeOpened(edit, to: file, in: workspace, expecting: .force).result
            == .saved(previous: "initial"))
        #expect(try Data(contentsOf: file) == signature + Data(edit.utf8))
        let opened = try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: workspace)
        #expect(opened.contents.utf8.elementsEqual(edit.utf8))
        #expect(try LampWorkspaceTextFileStore.writeOpened("next", to: file, in: workspace, expecting: .text(edit)).result
            == .saved(previous: edit))
        #expect(try Data(contentsOf: file) == signature + Data("next".utf8))

        // Only the first of two existing marks is the file's signature.
        let literal = "\u{FEFF}text"
        try (signature + Data(literal.utf8)).write(to: file)
        let marked = try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: workspace)
        #expect(marked.contents.utf8.elementsEqual(literal.utf8))
        let revised = marked.contents + " edited"
        #expect(try LampWorkspaceTextFileStore.writeOpened(revised, to: file, in: workspace, expecting: .text(literal)).result
            == .saved(previous: literal))
        #expect(try Data(contentsOf: file) == signature + Data((literal + " edited").utf8))
    }

    @Test(arguments: [true, false])
    func aLiteralLeadingMarkDoesNotHideAConflict(removed: Bool) throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("notes.md")
        try Data("\u{FEFF}\u{FEFF}text".utf8).write(to: file)
        let opened = try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: workspace)
        if removed {
            try FileManager.default.removeItem(at: file)
        } else {
            try Data("incoming".utf8).write(to: file)
        }
        let result = try LampWorkspaceTextFileStore.writeOpened(
            opened.contents + " edited", to: file, in: workspace, expecting: .text(opened.contents)
        )
        #expect(result.result == (removed ? .removed : .changed("incoming")))
        if removed {
            #expect(!FileManager.default.fileExists(atPath: file.path))
        } else {
            #expect(try Data(contentsOf: file) == Data("incoming".utf8))
        }
    }

    @Test func aLiteralLeadingMarkCannotBecomeASignature() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("notes.md")
        let submitted = "\u{FEFF}typed"
        #expect(throws: CocoaError.self) {
            try LampWorkspaceTextFileStore.createMarkdownDocument(
                named: "notes.md", in: workspace, initialContents: submitted
            )
        }
        #expect(throws: CocoaError.self) {
            try LampWorkspaceTextFileStore.writeOpened(submitted, to: file, in: workspace, expecting: .absent)
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let original = Data("original".utf8)
        try original.write(to: file)
        #expect {
            try LampWorkspaceTextFileStore.writeOpened(submitted, to: file, in: workspace, expecting: .force)
        } throws: { ($0 as? CocoaError)?.code == .fileWriteInapplicableStringEncoding }
        #expect(try Data(contentsOf: file) == original)
        #expect(throws: CocoaError.self) {
            try LampWorkspaceTextFileStore.writeOpened(submitted, to: file, in: workspace, expecting: .text("original"))
        }
        #expect(try Data(contentsOf: file) == original)
    }

    @Test func identicalTextPreservesBytesAndDateAndForceReturnsTheDisplacedText() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("deck/outline")
        let original = Data([0xef, 0xbb, 0xbf]) + Data("Cafe\u{301}".utf8)
        try original.write(to: file)
        let text = try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: workspace).contents
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        for expectation in [LampWorkspaceTextFileStore.Expectation.text("stale"), .absent, .force] {
            let answer = try LampWorkspaceTextFileStore.writeOpened(
                text.precomposedStringWithCanonicalMapping, to: file, in: workspace, expecting: expectation
            )
            guard case .alreadyCurrent(let observed) = answer.result else {
                Issue.record("Unexpected result \(answer)")
                return
            }
            #expect(observed.utf8.elementsEqual(text.utf8))
            #expect(try Data(contentsOf: file) == original)
            #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date == date)
        }
        let answer = try LampWorkspaceTextFileStore.writeOpened("restore", to: file, in: workspace, expecting: .force)
        guard case .saved(let previous?) = answer.result else { Issue.record("Unexpected result \(answer)"); return }
        #expect(previous.utf8.elementsEqual(text.utf8))
        #expect(try Data(contentsOf: file) == Data("\u{FEFF}restore".utf8))
        try FileManager.default.removeItem(at: file)
        #expect(try LampWorkspaceTextFileStore.writeOpened("again", to: file, in: workspace, expecting: .force).result
            == .saved(previous: nil))
        #expect(try Data(contentsOf: file) == Data("again".utf8))
    }

    @Test func anUnreadableOrUnsafeDestinationIsNeverAbsentOrReplaced() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let file = workspace.appendingPathComponent("notes.md")
        let directory = workspace.appendingPathComponent("deck")
        let link = workspace.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)
        let dangling = workspace.appendingPathComponent("missing.md")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: directory.appendingPathComponent("gone"))
        for bytes in [Data([0xff]), Data([0])] {
            try bytes.write(to: file)
            for expectation in [LampWorkspaceTextFileStore.Expectation.text("a"), .absent, .force] {
                for url in [file, directory, dangling, link.appendingPathComponent("new.md")] {
                    #expect(throws: (any Error).self) {
                        try LampWorkspaceTextFileStore.writeOpened("edit", to: url, in: workspace, expecting: expectation)
                    }
                }
            }
            #expect(try Data(contentsOf: file) == bytes)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        #expect(try FileManager.default.attributesOfItem(atPath: dangling.path)[.type] as? FileAttributeType == .typeSymbolicLink)
    }

    @Test func savingOutsideTheWorkspaceIsRefused() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let outside = workspace.deletingLastPathComponent()
            .appendingPathComponent("escape-\(UUID().uuidString).md")
        #expect {
            try LampWorkspaceTextFileStore.writeOpened("x", to: outside, in: workspace)
        } throws: { ($0 as? CocoaError)?.code == .fileWriteNoPermission }
        #expect(throws: (any Error).self) {
            try LampWorkspaceTextFileStore.writeOpened("x", to: outside, in: workspace, expecting: .absent)
        }
        #expect(!FileManager.default.fileExists(atPath: outside.path))
    }
}
