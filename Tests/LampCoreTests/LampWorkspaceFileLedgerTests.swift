import Foundation
import LampModuleKit
import Testing
@testable import LampCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

struct LampWorkspaceFileLedgerTests {
    private struct Fixture {
        let library: URL
        let workspace: URL

        init() throws {
            library = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-workspace-ledger-\(UUID().uuidString)", isDirectory: true)
            workspace = LampWritingWorkspace.root(libraryRootURL: library)
                .appendingPathComponent("talk-123", isDirectory: true)
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: library) }
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test(arguments: [false, true])
    @LampWritingWorkspaceFiles
    func aReturnBeforeInventoryOutlivesOnlyTheRemovalMadeHere(_ partial: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let key = "Context/notes/map.pdf"
        let remote = "Context/remote.pdf"
        let old = "Context/old.pdf"
        var ledger = LampWorkspaceFileLedger()
        if partial { ledger.noteSynced("Documents/outline.md", modified: 1) }
        ledger.recordDeletion(of: key, now: Date(timeIntervalSince1970: 20))
        var other = LampWorkspaceFileLedger()
        other.recordDeletion(of: remote, now: Date(timeIntervalSince1970: 20))
        ledger.merge(other.portable)
        try ledger.save(in: fixture.workspace)
        ledger = try #require(LampWorkspaceFileLedger.loadIfReadable(in: fixture.workspace))
        let files: [String: Int64] = [key: 1, old: 2, remote: 3]
        ledger.noteChanges(present: files, now: Date(timeIntervalSince1970: 10))
        #expect(ledger.arrivedAt == [key: 10_000, old: 10_000, remote: 10_000])
        #expect(ledger.presentSince == [key: 20_001])
        #expect(ledger.deletedAt == [key: 20_000, remote: 20_000])
        #expect(!ledger.isDeleted(key, modified: 1))
        #expect(ledger.isDeleted(remote, modified: 3))
        let portable = ledger.portable
        ledger.noteChanges(present: [:], now: Date(timeIntervalSince1970: 30))
        #expect(ledger.portable == portable)
        ledger.recordSynced([key: 1], now: Date(timeIntervalSince1970: 40))
        ledger.noteChanges(present: [key: 1], now: Date(timeIntervalSince1970: 50))
        #expect(ledger.arrivedAt[key] == 40_000)
        #expect(ledger.portable == portable)
        ledger.noteChanges(present: [:])
        ledger.noteChanges(present: [key: 1], now: Date(timeIntervalSince1970: 60))
        #expect(ledger.presentSince[key] == 60_000)
    }

    @Test(arguments: [false, true])
    func anIncompleteListingDoesNotMakeAnOldSourceAReturn(_ importing: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let key = "Context/notes/map.pdf"
        let file = fixture.workspace.appendingPathComponent("context/notes/map.pdf")
        try write("old", to: file)
        var ledger = LampWorkspaceFileLedger()
        let now = Date(timeIntervalSince1970: 10)
        ledger.noteChanges(present: [key: 1], in: fixture.workspace, now: now)
        ledger.deletedAt[key] = 20_000

        // The walk missed the file. A direct lookup still finds it.
        if importing {
            ledger.recordSynced([:], in: fixture.workspace, now: now)
        } else {
            ledger.noteChanges(present: [:], in: fixture.workspace, now: now)
        }
        #expect(ledger.synced?[key] == 1)
        ledger.noteChanges(present: [key: 1], in: fixture.workspace, now: now)
        #expect(ledger.presentSince[key] == nil)
        #expect(ledger.isDeleted(key, modified: 1))

        try FileManager.default.removeItem(at: file)
        ledger.noteChanges(present: [:], in: fixture.workspace, now: now)
        try write("back", to: file)
        ledger.noteChanges(present: [key: 1], in: fixture.workspace, now: now)
        #expect(ledger.presentSince[key] == 20_001)
    }

    @Test func aLegacyRemovalBeforeInventoryStillCounts() throws {
        let json = Data(#"{"deletedAt":{"Context/map.pdf":2000}}"#.utf8)
        var ledger = try JSONDecoder().decode(LampWorkspaceFileLedger.self, from: json)
        ledger.noteChanges(present: ["Context/map.pdf": 1], now: Date(timeIntervalSince1970: 1))
        #expect(ledger.presentSince == ["Context/map.pdf": 2_001])
    }

    @Test func aReturnAfterInventoryCoversDeletionEvenOnASlowClock() {
        let key = "Context/map.pdf"
        var ledger = LampWorkspaceFileLedger()
        ledger.noteChanges(present: [:])
        ledger.deletedAt[key] = 2_000
        let now = Date(timeIntervalSince1970: 1)
        ledger.noteChanges(present: [key: 1], now: now)
        #expect(ledger.presentSince[key] == 2_001)
        #expect(ledger.recordDeletion(of: key, now: now) == 2_001)
        #expect(ledger.deletedAt[key] == 2_001)
    }

    @Test func anImpossibleReturnLeavesTheStampAloneAndCompletesInventory() {
        let key = "Context/map.pdf"
        var ledger = LampWorkspaceFileLedger()
        ledger.synced = [:]
        ledger.deletedAt[key] = .max
        ledger.presentSince[key] = 8
        ledger.noteChanges(present: [key: 1], now: Date(timeIntervalSince1970: 1))
        #expect(ledger.presentSince[key] == 8)
        #expect(ledger.synced == [key: 1])
        #expect(ledger.arrivedAt[key] == 1_000)
    }

    @Test func aMissingLedgerIsEmptyAndAnUnreadableLedgerIsUnknown() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = LampAgentChatTranscriptStore.directory(in: fixture.workspace)
            .appendingPathComponent("sync-files.json")

        #expect(LampWorkspaceFileLedger.loadIfReadable(in: fixture.workspace) == LampWorkspaceFileLedger())

        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        #expect(LampWorkspaceFileLedger.loadIfReadable(in: fixture.workspace) == nil)
    }

    @Test func aLegacyDocumentKeyBeginningWithAMarkKeepsItsStoredBytes() {
        let legacy = "Documents/\u{301}cafe\u{301}.md"
        #expect(LampWorkspaceFileLedger.normalized(legacy).utf8.elementsEqual(legacy.utf8))
    }

    @Test func aLeadingMarkSurvivesLedgerKeyExtraction() {
        let name = "\u{301}outline.md"
        let document = LampWorkspaceFileLedger.documentKey(name)
        let context = LampWorkspaceFileLedger.contextKey(name)
        #expect(LampWorkspaceFileLedger.documentName(forKey: document) == name)
        #expect(LampWorkspaceFileLedger.documentName(forKey: context) == nil)
        #expect(LampWorkspaceFileLedger.contextPath(forKey: context) == name)
        #expect(LampWorkspaceFileLedger.contextPath(forKey: document) == nil)
    }

    @Test func aLeadingMarkSurvivesTheLedgerAndSourceInventory() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let paths = ["\u{301}outline.pdf", "notes/\u{903}history.pdf", "\u{20DD}notes/a.pdf"]
        let members = paths.map { "Workspaces/Writing/talk-123/Context/" + $0 }
        var ledger = LampWorkspaceFileLedger()
        for (path, member) in zip(paths, members) {
            let key = LampWorkspaceFileLedger.contextKey(path)
            ledger.noteOffloaded(key)
            ledger.presentSince[key] = 42
            let source = try #require(LampWritingWorkspaceLayout.contextFile(ofPath: member))
            #expect(source.relativePath.utf8.elementsEqual(path.utf8))
            #expect(LampSyncFolderLayout.kind(of: member) == .workspaceFile)
            #expect(try LampWritingWorkspaceLayout.contextPath(folder: "talk-123", relativePath: path) == member)
        }
        try await ledger.save(in: fixture.workspace)
        let stored = LampWorkspaceFileLedger.load(in: fixture.workspace)
        #expect(Set(stored.contextActs().keys) == Set(paths))
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: fixture.workspace) == paths.sorted())
        let inventory = await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library)
        #expect(inventory.isComplete && inventory.members == members.sorted())
        #expect(await LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library) == Set(members))
        let times = await LampWorkspaceSources.sourceAttachmentTimes(inLibraryAt: fixture.library)
        #expect(times == Dictionary(uniqueKeysWithValues: members.map { ($0, 42) }))
        for path in paths {
            try write("source", to: fixture.workspace.appendingPathComponent("context/" + path))
        }
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isConfirmedEmpty)
        try write("outline", to: fixture.workspace.appendingPathComponent("\u{301}outline.md"))
        try write("kept", to: fixture.workspace.appendingPathComponent("context/notes/kept.pdf"))
        let files = try LampWorkspaceSources.workspaceFiles(in: fixture.workspace, fileManager: .default)
        let keys = paths.map { "Context/" + $0 } + ["Documents/\u{301}outline.md", "Context/notes/kept.pdf"]
        #expect(Set(files.keys) == Set(keys))
    }

    @Test func onlyConfirmedDocumentAbsenceAdvancesTheLedger() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let name = "\u{301}cafe\u{301}.md"
        let key = LampWorkspaceFileLedger.documentKey(name)
        let file = fixture.workspace.appendingPathComponent(name)
        try write("here", to: file)
        var ledger = LampWorkspaceFileLedger()
        let unresolved: [String: Int64] = ["Documents/draft.md": 1, "Documents/a/b.md": 2, "Other/notes.md": 3]
        ledger.synced = unresolved
        ledger.synced?[key] = 4
        ledger.synced?["Documents/gone.md"] = 5
        ledger.synced?["Context/gone.pdf"] = 6
        let unavailable = fixture.workspace.appendingPathComponent("unavailable")
        let unknown = ledger.noteChanges(present: [:], in: unavailable)
        #expect(unknown.isEmpty && ledger.deletedAt.isEmpty)
        #expect(ledger.synced?["Documents/gone.md"] == 5)
        // Even an inventory that skipped the live file can settle another document.
        let deleted = ledger.noteChanges(present: [:], in: fixture.workspace)
        #expect(deleted == ["Documents/gone.md"])
        #expect(ledger.deletedAt == ["Documents/gone.md": 5])
        ledger.recordSynced([:], in: fixture.workspace)
        #expect(ledger.synced?[key] == 4)
        try FileManager.default.removeItem(at: file)
        let next = try ledger.noteChanges(in: fixture.workspace)
        #expect(next == [key])
        #expect(ledger.deletedAt[key] == 4)
        #expect(ledger.synced == unresolved)
    }

    @Test(arguments: ["Context/notes/\u{301}maps/book.pdf", "Context/\u{102B}history.pdf"],
          [LampWorkspaceFileLedger.SourceAct.offloaded, .wanted])
    func aMarkedSourceAloneHoldsTheLock(key: String, act: LampWorkspaceFileLedger.SourceAct) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var ledger = LampWorkspaceFileLedger()
        ledger.acts[key] = act
        try await ledger.save(in: fixture.workspace)

        let inventory = await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library)
        #expect(inventory.isComplete && inventory.members == ["Workspaces/Writing/talk-123/" + key])
    }

    @Test func aMarkedWorkspaceAloneHoldsTheLock() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let workspace = LampWritingWorkspace.url(libraryRootURL: fixture.library, writingID: "\u{301}talk")
        try #require(workspace.lastPathComponent.unicodeScalars.first == "\u{301}")
        var ledger = LampWorkspaceFileLedger()
        ledger.noteWanted("Context/history.pdf")
        try await ledger.save(in: workspace)

        let inventory = await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library)
        let member = "Workspaces/Writing/\(workspace.lastPathComponent)/Context/history.pdf"
        let folders = try LampWorkspaceSources.workspaces(in: fixture.library).map(\.lastPathComponent)
        #expect(folders.contains(workspace.lastPathComponent))
        #expect(inventory.isComplete && inventory.members == [member])
    }

    @Test(arguments: ["Documents/history.pdf", "Context/", "Context/../history.pdf",
                      "Context//history.pdf", "Context/history.pdf\0other", "Context/a\\b.pdf"])
    func aMalformedOutstandingKeyIsKnownButHasNoMember(_ key: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try write("outside", to: fixture.workspace.appendingPathComponent("history.pdf"))
        try write("inside", to: fixture.workspace.appendingPathComponent("context/history.pdf"))
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded(key)
        try await ledger.save(in: fixture.workspace)
        let inventory = await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library)
        #expect(!inventory.isComplete)
        #expect(!inventory.hasReadFailure)
        #expect(inventory.unrepresentableCount == 1)
        #expect(inventory.hasOutstandingActs && inventory.members.isEmpty)
    }

    @Test(arguments: [LampWorkspaceFileLedger.SourceAct.offloaded, .wanted])
    func aGatherKeepsAMalformedActEvenWhenItsLiteralFileExists(_ act: LampWorkspaceFileLedger.SourceAct) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let key = "Context/a\\b.pdf"
        try write("here", to: fixture.workspace.appendingPathComponent("context/a\\b.pdf"))
        #expect(!LampWorkspaceSources.isReadableSource("a\\b.pdf", in: fixture.workspace))
        var ledger = LampWorkspaceFileLedger()
        ledger.acts[key] = act
        ledger.offloadedDigest[key] = "original"
        try await ledger.save(in: fixture.workspace)
        try #require(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isComplete == false)

        await ledger.checkReturns(inContextOf: fixture.workspace, sayChanged: false)
        try ledger.noteChanges(in: fixture.workspace)
        try await ledger.save(in: fixture.workspace)
        let reloaded = try #require(LampWorkspaceFileLedger.loadIfReadable(in: fixture.workspace))
        #expect(reloaded.synced?[key] != nil)
        #expect(reloaded.acts[key] == act)
        #expect(reloaded.offloadedDigest[key] == "original")
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isComplete == false)
    }

    @Test(arguments: ["history.pdf", "Context/notes//book.pdf"])
    func anIncompleteInventoryKeepsKnownOffloads(_ otherKey: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded("Context/history.pdf")
        ledger.noteWanted(otherKey)
        try await ledger.save(in: fixture.workspace)

        let inventory = await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library)
        #expect(!inventory.isComplete)
        #expect(inventory.unrepresentableCount == 1)
        #expect(inventory.members == ["Workspaces/Writing/talk-123/Context/history.pdf"])
    }

    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func anUnreadableRegularFileDoesNotAnswerAWantedAct() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var ledger = LampWorkspaceFileLedger()
        ledger.noteWanted("Context/history.pdf")
        try await ledger.save(in: fixture.workspace)
        let file = fixture.workspace.appendingPathComponent("context/history.pdf")
        try write("here", to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        let member = "Workspaces/Writing/talk-123/Context/history.pdf"
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members == [member])

        try ledger.noteChanges(in: fixture.workspace)
        try await ledger.save(in: fixture.workspace)
        var reloaded = try #require(LampWorkspaceFileLedger.loadIfReadable(in: fixture.workspace))
        #expect(reloaded.synced?["Context/history.pdf"] != nil)
        #expect(reloaded.acts["Context/history.pdf"] == .wanted)
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members == [member])

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try reloaded.noteChanges(in: fixture.workspace)
        #expect(reloaded.acts["Context/history.pdf"] == nil)
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isConfirmedEmpty)
    }

    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func downloadAllSkipsUnreadableAndMalformedSourcesAndStillAsksForTheRest() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = fixture.workspace.appendingPathComponent("context/blocked.pdf")
        try write("local", to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        var ledger = LampWorkspaceFileLedger()
        for name in ["blocked.pdf", "a\\b.pdf", "away.pdf"] {
            ledger.noteOffloaded("Context/" + name)
        }
        try await ledger.save(in: fixture.workspace)

        #expect(await LampWorkspaceSources.askForEverySourceOnTheServer(inLibraryAt: fixture.library) == 1)
        let saved = try #require(LampWorkspaceFileLedger.loadIfReadable(in: fixture.workspace))
        #expect(saved.acts["Context/blocked.pdf"] == .offloaded)
        #expect(saved.acts["Context/a\\b.pdf"] == .offloaded)
        #expect(saved.acts["Context/away.pdf"] == .wanted)
        let inventory = await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library)
        #expect(inventory.unreadableMembers == ["Workspaces/Writing/talk-123/Context/blocked.pdf"])
        #expect(inventory.unrepresentableCount == 1)
    }

    @Test func anInteriorMarkSurvivesTheLedgerAndSourceInventory() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let name = "out-\u{301}line.pdf"
        let key = "Context/" + name
        let member = "Workspaces/Writing/talk-123/" + key
        #expect(LampWorkspaceFileLedger.isContextKey(key))
        #expect(LampWorkspaceFileLedger.isDocumentKey("Documents/\u{301}outline.md"))
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded(key)
        ledger.presentSince[key] = 42
        ledger.unaccounted.insert(key)
        ledger.offloadedDigest[key] = "earlier"
        try await ledger.save(in: fixture.workspace)
        #expect(ledger.contextActs() == [name: .offloaded])
        #expect(ledger.contextPaths(withAct: .offloaded) == [name])
        #expect(await LampWorkspaceSources.unaccountedSourceNames(in: fixture.workspace) == [name])
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members == [member])
        #expect(await LampWorkspaceSources.sourceAttachmentTimes(inLibraryAt: fixture.library) == [member: 42])

        try write("replacement", to: fixture.workspace.appendingPathComponent("context/" + name))
        let files = try LampWorkspaceSources.workspaceFiles(in: fixture.workspace, fileManager: .default)
        #expect(files[key] != nil)
        await ledger.checkReturns(inContextOf: fixture.workspace, sayChanged: true)
        try await ledger.save(in: fixture.workspace)
        let notices = await LampWorkspaceSources.takeReturnNotices(inLibraryAt: fixture.library)
        #expect(notices.changed == [name])
        ledger.synced = [key: 1]
        let deleted = ledger.noteChanges(present: [:])
        #expect(deleted.isEmpty)
        #expect(ledger.deletedAt.isEmpty)
    }

    @Test
    @LampWritingWorkspaceFiles
    func serverInventoryUsesTheLedgerItChecked() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded("Context/history.pdf")
        try ledger.save(in: fixture.workspace)
        let inventory = LampWorkspaceSources.sourcesOnlyOnTheServer(in: [fixture.workspace], fileManager: .default) {
            let checked = LampWorkspaceFileLedger.loadIfReadable(in: $0)
            // Even if the ledger becomes unreadable, the checked copy still holds the offload.
            let file = LampAgentChatTranscriptStore.directory(in: $0).appendingPathComponent("sync-files.json")
            try? Data("unreadable".utf8).write(to: file)
            return checked
        }
        #expect(LampWorkspaceFileLedger.loadIfReadable(in: fixture.workspace) == nil)
        #expect(inventory.isComplete)
        #expect(inventory.members == ["Workspaces/Writing/talk-123/Context/history.pdf"])
    }

    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func anUnsearchableDestinationKeepsAWantedSourceWithheld() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let context = fixture.workspace.appendingPathComponent("context", isDirectory: true)
        try FileManager.default.createDirectory(at: context, withIntermediateDirectories: true)
        var ledger = LampWorkspaceFileLedger()
        ledger.noteWanted("Context/history.pdf")
        try await ledger.save(in: fixture.workspace)
        #expect(!LampWorkspaceSources.destinationIsObstructed("history.pdf", inContextOf: fixture.workspace))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: context.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: context.path) }
        #expect(LampWorkspaceSources.destinationIsObstructed("history.pdf", inContextOf: fixture.workspace))
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members
            == ["Workspaces/Writing/talk-123/Context/history.pdf"])
        #expect(await LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library)
            == ["Workspaces/Writing/talk-123/Context/history.pdf"])
    }

    /// A folder at an offloaded file's path does not count as the file
    /// being here.
    ///
    /// Counting it lifted the withholding, so the next pass tried to install
    /// the server's copy over a directory and broke the workspace's import.
    @Test func afolderAtAnOffloadedPathKeepsItWithheld() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let context = fixture.workspace.appendingPathComponent("context")
        let member = try LampWritingWorkspaceLayout.contextPath(
            folder: fixture.workspace.lastPathComponent, relativePath: "history.pdf"
        )
        var ledger = LampWorkspaceFileLedger.load(in: fixture.workspace)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("history.pdf"))
        try await ledger.save(in: fixture.workspace)
        try FileManager.default.createDirectory(
            at: context.appendingPathComponent("history.pdf", isDirectory: true),
            withIntermediateDirectories: true
        )

        #expect(await LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(member))
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members == [member])
    }

    /// Only the manifest of the server the offloads went to may settle them.
    ///
    /// Another server's manifest never counted them; forgetting them on its
    /// word made them vanish while their only copy sat on the server they
    /// went to. And within that server, a missing record is no reason to
    /// keep a row: another device's deletion reaps the record, and requiring
    /// one left the source drawn as on the server for ever.
    @Test func onlyTheHoldingServersManifestSettlesAnOffload() async throws {
        let held = "webdav:https://nas.example.com/s/"
        #expect(LampWorkspaceSources.mayReconcileOffloads(withManifestOf: held, heldBy: held))
        #expect(!LampWorkspaceSources.mayReconcileOffloads(withManifestOf: "webdav:https://other/", heldBy: held))

        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: fixture.workspace.lastPathComponent, relativePath: "history.pdf"
        )
        var ledger = LampWorkspaceFileLedger.load(in: fixture.workspace)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("history.pdf"))
        try await ledger.save(in: fixture.workspace)
        // No record at all: reaped when another device deleted it.

        let gone = await LampWorkspaceSources.forgetActsNoLongerOnTheServer(
            inLibraryAt: fixture.library, deleted: [path]
        )
        #expect(gone == [path])
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: fixture.workspace).isEmpty)
    }

    /// While offloads are outstanding, sync can be turned off and back on to
    /// the server they went to, and pointed nowhere else.
    ///
    /// The server is the one written down when the first offload began, not
    /// one inferred from records: a record is a memory of a past upload, and
    /// an old server holding one may since have lost or replaced the file.
    @Test func syncCannotLeaveTheServerTheOffloadsWentTo() {
        let held = "webdav:https://nas.example.com/s/"
        let other = "webdav:https://other.example.com/s/"
        #expect(LampWorkspaceSources.mayPointSync(at: nil, heldBy: held), "off changes no server")
        #expect(LampWorkspaceSources.mayPointSync(at: held, heldBy: held), "and back on returns to it")
        #expect(!LampWorkspaceSources.mayPointSync(at: other, heldBy: held), "but nowhere else")
        #expect(LampWorkspaceSources.mayPointSync(at: other, heldBy: nil), "and with nothing held, anywhere")
    }

    /// Download All is the way out: every offloaded source is asked back, and
    /// the list the lock is shown from holds until they have arrived, not
    /// merely been asked for — one on its way still exists only on the old
    /// server.
    @Test func downloadAllAsksForEverySourceAndTheLockHoldsUntilTheyArrive() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let context = fixture.workspace.appendingPathComponent("context")
        var ledger = LampWorkspaceFileLedger.load(in: fixture.workspace)
        for name in ["a.pdf", "b.pdf"] {
            ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey(name))
        }
        try await ledger.save(in: fixture.workspace)

        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members.count == 2)

        let asked = await LampWorkspaceSources.askForEverySourceOnTheServer(inLibraryAt: fixture.library)
        #expect(asked == 2)
        #expect(await LampWorkspaceSources.awaitedSourceNames(in: fixture.workspace) == ["a.pdf", "b.pdf"])
        #expect(
            await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members.count == 2,
            "asked for is not here"
        )

        try write("a", to: context.appendingPathComponent("a.pdf"))
        try write("b", to: context.appendingPathComponent("b.pdf"))
        #expect(
            await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isConfirmedEmpty,
            "arrived"
        )
    }

    /// A folder on the way replaced by a link does not make an offloaded
    /// source look present.
    ///
    /// The leaf is a regular file through the link, but the gather follows
    /// no links and has no source there. Counting it as here would hide the
    /// Download row and lift the lock on the server with nothing restored.
    @Test func anOffloadedSourceBehindALinkedFolderIsStillOnTheServer() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let context = fixture.workspace.appendingPathComponent("context")
        try FileManager.default.createDirectory(at: context, withIntermediateDirectories: true)
        var ledger = LampWorkspaceFileLedger.load(in: fixture.workspace)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("notes/history.pdf"))
        try await ledger.save(in: fixture.workspace)

        let elsewhere = fixture.library.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try write("a file of the same name", to: elsewhere.appendingPathComponent("history.pdf"))
        try write("another file", to: elsewhere.appendingPathComponent("\u{301}history.pdf"))
        try FileManager.default.createSymbolicLink(
            at: context.appendingPathComponent("notes"), withDestinationURL: elsewhere
        )

        #expect(!LampWorkspaceSources.isHere("notes/\u{301}history.pdf", inContextOf: fixture.workspace))
        #expect(LampWorkspaceSources.destinationIsObstructed("notes/\u{301}history.pdf", inContextOf: fixture.workspace))
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: fixture.workspace) == ["notes/history.pdf"])
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members.count == 1)
    }

    /// An inventory that could not be read says so, rather than reading as
    /// empty — which would lift the lock that guards the only copies.
    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func anUnreadableInventoryIsNotAnEmptyOne() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let writing = fixture.workspace.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: fixture.workspace, withIntermediateDirectories: true)
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isConfirmedEmpty, "readable and empty")

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: writing.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: writing.path)
        }
        #expect(
            await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isComplete == false,
            "unreadable, which is not the same"
        )
    }

    #if canImport(Darwin)
    // Only Darwin lets a FileManager override the URL listing. Return a child
    // that disappeared after the listing, before its attributes could be read.
    @Test func anUnreadableChildMakesTheInventoryUnknown() async throws {
        final class MissingChild: FileManager, @unchecked Sendable {
            override func contentsOfDirectory(
                at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?,
                options mask: FileManager.DirectoryEnumerationOptions
            ) throws -> [URL] {
                try super.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: mask)
                    + [url.appendingPathComponent("gone", isDirectory: true)]
            }
        }
        let fixture = try Fixture()
        defer { fixture.remove() }
        var ledger = LampWorkspaceFileLedger()
        ledger.presentSince["Context/replacement.pdf"] = 123
        ledger.noteOffloaded("Context/history.pdf")
        try await ledger.save(in: fixture.workspace)
        let times = await LampWorkspaceSources.sourceAttachmentTimes(
            inLibraryAt: fixture.library, fileManager: MissingChild()
        )
        #expect(times == ["Workspaces/Writing/talk-123/Context/replacement.pdf": 123])
        let inventory = await LampWorkspaceSources.sourcesOnlyOnTheServer(
            inLibraryAt: fixture.library, fileManager: MissingChild()
        )
        #expect(!inventory.isComplete)
        #expect(inventory.hasReadFailure)
        #expect(inventory.unrepresentableCount == 0)
        #expect(inventory.members == ["Workspaces/Writing/talk-123/Context/history.pdf"])
    }
    #endif

    /// A ledger in a folder Lamp may not search is unreadable, not absent:
    /// asking whether it exists answers no, and an empty ledger then would
    /// lift the lock with sources only on the server.
    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func aledgerBehindAdeniedFolderIsUnreadable() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("history.pdf"))
        try FileManager.default.createDirectory(at: fixture.workspace, withIntermediateDirectories: true)
        try await ledger.save(in: fixture.workspace)
        let lamp = fixture.workspace.appendingPathComponent(".lamp", isDirectory: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: lamp.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lamp.path) }

        #expect(LampWorkspaceFileLedger.loadIfReadable(in: fixture.workspace) == nil)
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isComplete == false)
    }

    /// The folder holding every workspace, unsearchable, is an inventory
    /// that could not be read — not an empty one.
    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func aworkspaceFolderLampMayNotSearchIsUnknown() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: fixture.workspace, withIntermediateDirectories: true)
        let agentWorkspaces = fixture.workspace.deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: agentWorkspaces.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agentWorkspaces.path) }
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isComplete == false)
    }

    /// Download All leaves out a source a folder stands at: it cannot land,
    /// and its failure would stop every other source in the workspace.
    @Test func downloadAllLeavesOutAsourceAfolderHides() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let context = fixture.workspace.appendingPathComponent("context")
        try FileManager.default.createDirectory(
            at: context.appendingPathComponent("hidden.pdf", isDirectory: true), withIntermediateDirectories: true
        )
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("hidden.pdf"))
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("other.pdf"))
        try await ledger.save(in: fixture.workspace)

        #expect(await LampWorkspaceSources.askForEverySourceOnTheServer(inLibraryAt: fixture.library) == 1)
        #expect(await LampWorkspaceSources.awaitedSourceNames(in: fixture.workspace) == ["other.pdf"])
    }

    /// A link at a source's path stands in its way as surely as a folder:
    /// the import refuses to write through it.
    @Test func alinkAtAsourcesPathStandsInItsWay() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let context = fixture.workspace.appendingPathComponent("context")
        let elsewhere = fixture.library.appendingPathComponent("elsewhere.pdf")
        try write("x", to: elsewhere)
        try FileManager.default.createDirectory(at: context, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: context.appendingPathComponent("history.pdf"), withDestinationURL: elsewhere
        )
        #expect(LampWorkspaceSources.destinationIsObstructed("history.pdf", inContextOf: fixture.workspace))
        #expect(!LampWorkspaceSources.destinationIsObstructed("free.pdf", inContextOf: fixture.workspace))
    }

    /// Tool output is cleaned up whatever this device had done to it: nothing
    /// under a tool's folder is kept for an offload mark. And a cleanup is
    /// dated past the member's own write, so a clock behind the uploader's
    /// cannot make it lose to it.
    @Test func toolOutputIsCleanedUpWhateverItsMarkAndPostdatesTheWrite() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(
            at: fixture.workspace.appendingPathComponent("context"), withIntermediateDirectories: true
        )
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("deck/node_modules/away.js"))
        try await ledger.save(in: fixture.workspace)
        let folder = fixture.workspace.lastPathComponent
        let away = try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "deck/node_modules/away.js")
        let here = try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "deck/node_modules/here.js")
        let future: Int64 = 4_102_444_800_000  // 2100, ahead of any clock here

        let added = try await LampSyncRemovedModules.queueToolOutput(
            amongMembers: [(away, 1), (here, future)], inLibraryAt: fixture.library
        )
        #expect(added == [away, here])
        #expect(LampSyncRemovedModules.load(fromLibraryAt: fixture.library).removedAt[here] == future + 1)
        // And not withheld, which would strip the tombstone its removal needs.
        #expect(await !LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(away))
    }

    /// A context folder that is itself a link is no way to a source: the
    /// gather never goes there.
    @Test func alinkedContextFolderIsNotPresence() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try? FileManager.default.removeItem(at: fixture.workspace.appendingPathComponent("context"))
        let elsewhere = fixture.library.appendingPathComponent("elsewhere-context", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try write("same name", to: elsewhere.appendingPathComponent("history.pdf"))
        try FileManager.default.createDirectory(at: fixture.workspace, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: fixture.workspace.appendingPathComponent("context"), withDestinationURL: elsewhere
        )
        var ledger = LampWorkspaceFileLedger.load(in: fixture.workspace)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("history.pdf"))
        try await ledger.save(in: fixture.workspace)

        #expect(await LampWorkspaceSources.offloadedSourceNames(in: fixture.workspace) == ["history.pdf"])
    }

    /// A ledger that is there and will not read keeps the lock: it may hold
    /// the last offload, and reading it as empty would lift the lock while
    /// the only copy sat on the server.
    @Test func anUnreadableLedgerKeepsTheLock() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var ledger = LampWorkspaceFileLedger.load(in: fixture.workspace)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("history.pdf"))
        try await ledger.save(in: fixture.workspace)
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members.count == 1)

        try Data("not a ledger".utf8).write(
            to: fixture.workspace.appendingPathComponent(".lamp/sync-files.json")
        )
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).isComplete == false)
    }

    /// A folder linked to another folder inside the context directory is not
    /// a way to an offloaded source: it resolves inside, and the gather still
    /// follows no links.
    @Test func afolderLinkedWithinTheContextDirectoryIsNotPresence() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let context = fixture.workspace.appendingPathComponent("context")
        let other = context.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try write("same name", to: other.appendingPathComponent("history.pdf"))
        try FileManager.default.createSymbolicLink(
            at: context.appendingPathComponent("maps"), withDestinationURL: other
        )
        var ledger = LampWorkspaceFileLedger.load(in: fixture.workspace)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("maps/history.pdf"))
        try await ledger.save(in: fixture.workspace)

        #expect(await LampWorkspaceSources.offloadedSourceNames(in: fixture.workspace) == ["maps/history.pdf"])
    }

    /// A ledger written before `offloaded` existed still decodes.
    ///
    /// Adding a property to a `Codable` struct does **not** make its key
    /// optional: Swift's synthesized `Decodable` still demands it, and
    /// `load` answers a *fresh* ledger when decoding fails. Every
    /// `sync-files.json` on disk would have been discarded on the first
    /// launch after this change, losing `synced` — so a file removed before
    /// the next sync would have come back. A reviewer caught it.
    @Test func readsAledgerWrittenBeforeOffloadingExisted() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(
            at: fixture.workspace.appendingPathComponent(".lamp"), withIntermediateDirectories: true
        )
        // Exactly the shape an older build wrote: no `offloaded` key.
        let old = """
            {
              "formatVersion": 1,
              "synced": { "Context/map.txt": 1000 },
              "deletedAt": { "Context/gone.txt": 2000 },
              "presentSince": { "Context/map.txt": 1000 }
            }
            """
        try Data(old.utf8).write(
            to: fixture.workspace.appendingPathComponent(".lamp/sync-files.json")
        )

        let ledger = LampWorkspaceFileLedger.load(in: fixture.workspace)

        #expect(ledger.synced?["Context/map.txt"] == 1_000, "what was present survived")
        #expect(ledger.deletedAt["Context/gone.txt"] == 2_000, "and what was deleted")
        #expect(ledger.acts.isEmpty)
    }

    /// One act per path, by construction, and each verb is an assignment.
    @Test func eachSourceHoldsOneActAndEachVerbSetsIt() {
        let key = LampWorkspaceFileLedger.contextKey("history.pdf")
        var ledger = LampWorkspaceFileLedger()
        ledger.synced = [key: 7]

        let baseline = ledger.noteOffloaded(key)
        #expect(baseline == 7)
        #expect(ledger.acts[key] == .offloaded)
        #expect(ledger.synced?[key] == nil)

        ledger.noteWanted(key)
        #expect(ledger.acts[key] == .wanted, "asking back replaces the offload; it cannot be both")

        ledger.forgetAct(key, restoring: baseline)
        #expect(ledger.acts[key] == nil)
        #expect(ledger.synced?[key] == 7, "an attempt that did not go through leaves nothing behind")

        ledger.noteWanted(key)
        ledger.recordDeletion(of: key)
        #expect(ledger.acts[key] == nil, "a deleted source is neither on the server nor on its way")

        ledger.noteOffloaded(key)
        ledger.noteChanges(present: [key: 1])
        #expect(ledger.acts[key] == .offloaded, "metadata alone cannot answer an act")
        ledger.recordSynced([key: 1])
        #expect(ledger.acts[key] == .offloaded)
    }

    /// What a pass installs arrives here, though the gather never sees it.
    ///
    /// A pass installs sources between the gather's note and the record of
    /// what is now present, so the gather's own stamp never runs for them —
    /// and a source downloaded into a closed, idle writing read as settled,
    /// and the next sweep could take it straight back.
    @Test func asourceApassInstalledArrivesNow() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try write("download", to: fixture.workspace.appendingPathComponent("context/downloaded.pdf"))
        let key = LampWorkspaceFileLedger.contextKey("downloaded.pdf")
        var ledger = LampWorkspaceFileLedger()
        ledger.synced = [:]
        ledger.noteWanted(key)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        ledger.recordSynced([key: 1], in: fixture.workspace, now: now)

        #expect(ledger.arrivedAt[key] == LampWorkspaceFileLedger.milliseconds(now))
        #expect(
            ledger.isNewHere(key, now: now, grace: 60),
            "left alone for the grace, like anything else that has just arrived"
        )
        #expect(ledger.acts[key] == nil, "and the ask is answered")
    }

    /// The portable timestamp that settles deletions is not moved by an
    /// arrival here. Another Mac judges a deletion against it, and a download
    /// on this device is not a fact about when the source came to be.
    @Test func anArrivalHereLeavesTheSharedTimestampAlone() {
        let key = LampWorkspaceFileLedger.contextKey("downloaded.pdf")
        var ledger = LampWorkspaceFileLedger()
        ledger.synced = [:]
        ledger.presentSince[key] = 5
        ledger.recordSynced([key: 1], now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(ledger.presentSince[key] == 5)
    }

    /// A source attached to a workspace that had never synced still gets the
    /// grace. The first pass records what is there and returns, and used to
    /// return before stamping anything.
    @Test func thefirstPassStillStampsArrival() {
        let key = LampWorkspaceFileLedger.contextKey("attached.pdf")
        var ledger = LampWorkspaceFileLedger()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        ledger.noteChanges(present: [key: 1], now: now)
        #expect(ledger.arrivedAt[key] == LampWorkspaceFileLedger.milliseconds(now))
        #expect(ledger.presentSince[key] == nil, "the shared timestamp is still not touched")
    }

    @Test func theFirstInventoryReconcilesActsWithoutInferringChanges() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try write("returned", to: fixture.workspace.appendingPathComponent("context/back.pdf"))
        var ledger = LampWorkspaceFileLedger()
        ledger.noteLeaving("Context/gone.pdf")
        ledger.noteLeaving("Context/still.pdf")
        ledger.noteWanted("Context/back.pdf")
        ledger.noteOffloaded("Context/away.pdf")
        let present: [String: Int64] = ["Context/still.pdf": 1, "Context/back.pdf": 2]
        let deleted = ledger.noteChanges(present: present, in: fixture.workspace, now: Date(timeIntervalSince1970: 10))
        #expect(ledger.contextActs() == ["still.pdf": .leaving, "away.pdf": .offloaded])
        #expect(deleted.isEmpty && ledger.deletedAt.isEmpty && ledger.presentSince.isEmpty)
        #expect(ledger.synced == present)
        #expect(ledger.arrivedAt == ["Context/still.pdf": 10_000, "Context/back.pdf": 10_000])
        ledger.noteChanges(present: ["Context/gone.pdf": 3])
        #expect(ledger.contextPaths(withAct: .leaving).isEmpty)
    }

    /// A request to offload a file goes when the file does: a file attached
    /// at the same path later is not the one the reader asked about.
    @Test func arequestToOffloadGoesWithItsFile() {
        let key = LampWorkspaceFileLedger.contextKey("big.pdf")
        var ledger = LampWorkspaceFileLedger()
        ledger.noteChanges(present: [key: 1])
        ledger.noteLeaving(key)
        ledger.noteChanges(present: [key: 1])
        #expect(ledger.contextPaths(withAct: .leaving) == ["big.pdf"])

        ledger.noteChanges(present: [:])
        ledger.noteChanges(present: [key: 2])
        #expect(ledger.contextPaths(withAct: .leaving).isEmpty)

        // Attached since the last pass, asked about, and gone before the
        // next: never synced, and still not carried over to a newcomer.
        let fresh = LampWorkspaceFileLedger.contextKey("fresh.pdf")
        ledger.noteLeaving(fresh)
        ledger.noteChanges(present: [key: 2])
        ledger.noteChanges(present: [key: 2, fresh: 3])
        #expect(ledger.contextPaths(withAct: .leaving).isEmpty)
    }

    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func aFailedFirstListingStillRecordsTheLandedDocument() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let workspace = fixture.workspace
        let landed = Date(timeIntervalSince1970: 1_700_000_000)
        let file = workspace.appendingPathComponent("outline.md")
        try write("Outline", to: file)
        try write("Other", to: workspace.appendingPathComponent("other.md"))
        let source = LampWorkspaceFileLedger.contextKey("history.pdf")
        try write("History", to: workspace.appendingPathComponent("context/history.pdf"))
        // The pass can write the ledger but cannot list the workspace.
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: workspace.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: workspace.path) }
            #expect(throws: (any Error).self) {
                try LampWorkspaceSources.workspaceFiles(in: workspace, fileManager: .default)
            }
            await LampWorkspaceFileLedger.didSync(
                document: "outline.md", in: workspace, modified: landed, fileManager: .default
            )
        }
        let key = LampWorkspaceFileLedger.documentKey("outline.md")
        var ledger = LampWorkspaceFileLedger.load(in: workspace)
        #expect(ledger.synced == [key: LampWorkspaceFileLedger.milliseconds(landed)])
        try FileManager.default.removeItem(at: file)
        let files = try LampWorkspaceSources.workspaceFiles(in: workspace, fileManager: .default)
        let deleted = ledger.noteChanges(present: files.mapValues(\.modified), in: workspace, now: landed)
        #expect(deleted == [key])
        #expect(ledger.synced?[source] != nil)
        #expect(ledger.arrivedAt[source] == LampWorkspaceFileLedger.milliseconds(landed))
        #expect(ledger.presentSince[source] == nil)
        let added = LampWorkspaceFileLedger.contextKey("added.pdf")
        var next = files.mapValues(\.modified)
        next[added] = 1
        ledger.noteChanges(present: next, now: landed)
        #expect(ledger.presentSince[added] == LampWorkspaceFileLedger.milliseconds(landed))
    }

    /// Trashed by the writer after a pass put it there and before the pass
    /// noted it synced: still held at the last sync, so the next export sees
    /// the writer's deletion and publishes it, rather than the pass taking
    /// the document back.
    @Test func aDocumentTrashedBeforeItIsNotedSyncedStaysTheWritersDeletion() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let landed = Date(timeIntervalSince1970: 1_700_000_000)

        await LampWorkspaceFileLedger.didSync(
            document: "outline.md", in: fixture.workspace, modified: landed, fileManager: .default
        )

        let key = LampWorkspaceFileLedger.documentKey("outline.md")
        #expect(LampWorkspaceFileLedger.load(in: fixture.workspace).synced?[key]
            == LampWorkspaceFileLedger.milliseconds(landed))
        #expect(await LampWorkspaceFileLedger.lastSyncHeld(document: "outline.md", in: fixture.workspace))
        var next = LampWorkspaceFileLedger.load(in: fixture.workspace)
        #expect(try next.noteChanges(in: fixture.workspace) == [key])
        #expect(next.deletedAt[key] == LampWorkspaceFileLedger.milliseconds(landed))
        #expect(try next.noteChanges(in: fixture.workspace).isEmpty)
    }
}
