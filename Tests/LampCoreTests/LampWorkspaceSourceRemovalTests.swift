import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Store operations against a real workspace, without an archive pass.
struct LampWorkspaceSourceRemovalTests {
    // In the past, as real modification times are.
    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private let devotional = "talk-123"

    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library: URL

        init(devotional: String) throws {
            library = root.appendingPathComponent("Library", isDirectory: true)
            try FileManager.default.createDirectory(
                at: library.appendingPathComponent("AgentWorkspaces/Writing/\(devotional)"),
                withIntermediateDirectories: true
            )
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private func workspace(_ library: URL) -> URL {
        library.appendingPathComponent("AgentWorkspaces/Writing/\(devotional)", isDirectory: true)
    }

    private func write(_ text: String, to url: URL, at offset: TimeInterval) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: base.addingTimeInterval(offset)],
            ofItemAtPath: url.path
        )
    }

    private func contextFiles(_ library: URL) -> [String] {
        let context = workspace(library).appendingPathComponent("context").path
        let all = FileManager.default.enumerator(atPath: context)?.allObjects as? [String] ?? []
        return all.filter { !$0.hasPrefix(".") && $0.contains(".") }.sorted()
    }

    @Test(arguments: [false, true])
    @LampWritingWorkspaceFiles
    func aMissingSourceAtUnlinkNeedsAConfirmedRoute(_ redirect: Bool) throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let folder = workspace(fixture.library)
        let file = folder.appendingPathComponent("context/notes/map.pdf")
        let notes = file.deletingLastPathComponent()
        let moved = folder.appendingPathComponent("moved")
        let empty = folder.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
        try write("old", to: file, at: 0)
        let key = "Context/notes/map.pdf"
        var ledger = LampWorkspaceFileLedger()
        try ledger.noteChanges(in: folder)
        try ledger.save(in: folder)
        let digest = try LampSyncContentRevision.digest(forFileAt: file)
        let locks = LockedValue(0)
        try FileLocks.$onAcquisition.withValue({ url in
            guard url.path == file.path, locks.withLock({ $0 += 1; return $0 }) == 2 else { return }
            do {
                try FileManager.default.moveItem(at: notes, to: moved)
                if redirect { try FileManager.default.createSymbolicLink(at: notes, withDestinationURL: empty) }
            } catch { Issue.record(error) }
        }) {
            do {
                try LampWorkspaceContextFileStore.removeDeletedSource(
                    relativePath: "notes/map.pdf", expecting: digest,
                    attachment: .init(presentSince: ledger.presentSince[key], arrivedAt: ledger.arrivedAt[key]),
                    in: folder, libraryRootURL: fixture.library
                )
                #expect(!redirect)
            } catch is LampSyncBundlePass.ChangedDuringPass {
                #expect(redirect)
            }
        }
        #expect(try Data(contentsOf: moved.appendingPathComponent("map.pdf")) == Data("old".utf8))
        let saved = LampWorkspaceFileLedger.load(in: folder)
        #expect(saved.synced?[key] == (redirect ? ledger.synced?[key] : nil))
    }

    @Test @LampWritingWorkspaceFiles
    func publicUnlinkRefusesAnUntrustedIdentity() throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let context = workspace(fixture.library).appendingPathComponent("context")
        let file = context.appendingPathComponent("map.pdf")
        try write("map", to: file, at: 0)
        let verified = try #require(LampVerifiedFileRead.$distrustIdentity.withValue(true) {
            LampVerifiedSource.verify(relativePath: "map.pdf", inContext: context)
        })
        try #require(!verified.read.identityIsTrusted)
        #expect(throws: LampWorkspaceContextFileStore.OffloadError.untrustedVolume("map.pdf")) {
            try LampWorkspaceContextFileStore.unlink(verified, libraryRootURL: fixture.library)
        }
        #expect(try Data(contentsOf: file) == Data("map".utf8))
    }

    @Test(arguments: ["queue", "ledger", "manifest ledger"].filter { $0 == "queue" || geteuid() != 0 })
    @LampWritingWorkspaceFiles
    func bookkeepingFailureStillPrunesTheLastObject(_ failure: String) throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let folder = workspace(fixture.library)
        let file = folder.appendingPathComponent("context/map.pdf")
        try write("map", to: file, at: 0)
        try LampWorkspaceContextFileStore.consolidate(in: folder, libraryRootURL: fixture.library)
        let digest = try LampSyncContentRevision.digest(forFileAt: file)
        let object = fixture.library.appendingPathComponent("AgentWorkspaces/.ContextObjects/" + digest)
        let manager = FileManager.default
        try #require(manager.fileExists(atPath: object.path))
        let metadata = folder.appendingPathComponent(".lamp")
        let key = LampWorkspaceFileLedger.contextKey("map.pdf")
        var ledger = LampWorkspaceFileLedger()
        try ledger.noteChanges(in: folder)
        try ledger.save(in: folder)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: metadata.path) }
        if failure == "queue" {
            try manager.createDirectory(
                at: LampSyncRemovedModules.url(inLibraryAt: fixture.library), withIntermediateDirectories: false
            )
        } else {
            try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: metadata.path)
        }

        #expect(throws: CocoaError.self) {
            if failure == "manifest ledger" {
                return try LampWorkspaceContextFileStore.removeDeletedSource(
                    relativePath: "map.pdf", expecting: digest,
                    attachment: .init(presentSince: ledger.presentSince[key], arrivedAt: ledger.arrivedAt[key]),
                    in: folder, libraryRootURL: fixture.library
                )
            }
            try LampWorkspaceContextFileStore.removeContextItem(
                at: file, from: folder, libraryRootURL: fixture.library
            )
        }
        #expect(!manager.fileExists(atPath: file.path))
        #expect(!manager.fileExists(atPath: object.path))
        let member = try LampWritingWorkspaceLayout.contextPath(folder: devotional, relativePath: "map.pdf")
        let queued = LampSyncRemovedModules.load(fromLibraryAt: fixture.library).removedAt[member]
        #expect((queued != nil) == (failure == "ledger"))
    }

    #if canImport(Darwin)
    // Only Apple lets the fixture override removal by URL.
    @Test(arguments: [false, true]) @LampWritingWorkspaceFiles
    func aPruningFailureStillSettlesTheUnlinkedSource(explicit: Bool) throws {
        struct PruningError: Error {}
        final class RefusePruning: FileManager {
            override func removeItem(at url: URL) throws {
                if url.deletingLastPathComponent().lastPathComponent == ".ContextObjects" { throw PruningError() }
                try super.removeItem(at: url)
            }
        }
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let folder = workspace(fixture.library)
        let file = folder.appendingPathComponent("context/map.pdf")
        try write("old", to: file, at: 0)
        try LampWorkspaceContextFileStore.consolidate(in: folder, libraryRootURL: fixture.library)
        let digest = try LampSyncContentRevision.digest(forFileAt: file)
        let key = "Context/map.pdf"
        var ledger = LampWorkspaceFileLedger()
        try ledger.noteChanges(in: folder)
        ledger.noteLeaving(key)
        try ledger.save(in: folder)
        #expect(throws: PruningError.self) {
            if explicit {
                return try LampWorkspaceContextFileStore.removeContextItem(
                    at: file, from: folder, libraryRootURL: fixture.library, fileManager: RefusePruning()
                )
            }
            try LampWorkspaceContextFileStore.removeDeletedSource(
                relativePath: "map.pdf", expecting: digest,
                attachment: .init(presentSince: ledger.presentSince[key], arrivedAt: ledger.arrivedAt[key]),
                in: folder, libraryRootURL: fixture.library, fileManager: RefusePruning()
            )
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        var saved = LampWorkspaceFileLedger.load(in: folder)
        #expect(saved.synced?[key] == nil)
        #expect(saved.acts[key] == nil)
        if explicit {
            let deletion = try #require(saved.deletedAt[key])
            let member = try LampWritingWorkspaceLayout.contextPath(folder: devotional, relativePath: "map.pdf")
            #expect(LampSyncRemovedModules.load(fromLibraryAt: fixture.library).removedAt[member] == deletion)
        }
        let object = fixture.library.appendingPathComponent("AgentWorkspaces/.ContextObjects/" + digest)
        try FileManager.default.linkItem(at: object, to: file)
        try saved.noteChanges(in: folder)
        #expect(saved.presentSince[key] != nil)
    }
    #endif

    // A privileged process can unlink even from a read-only directory.
    @Test(arguments: ["directory", "file", "unlink error", "unchanged"].filter {
        $0 != "unlink error" || geteuid() != 0
    })
    @LampWritingWorkspaceFiles
    func aRehashedSourceIsCheckedAgainBeforeUnlink(_ scenario: String) throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let folder = workspace(fixture.library)
        let context = folder.appendingPathComponent("context")
        let file = context.appendingPathComponent("map.pdf")
        let child = file.appendingPathComponent("inside.txt")
        try write("old", to: file, at: 0)
        var ledger = LampWorkspaceFileLedger()
        try ledger.noteChanges(in: folder)
        try ledger.save(in: folder)
        let key = LampWorkspaceFileLedger.contextKey("map.pdf")
        let digest = try LampSyncContentRevision.digest(forFileAt: file)
        let manager = FileManager.default
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: context.path) }
        LampWorkspaceContextFileStore.$afterSourceRehash.withValue({ target in
            switch scenario {
            case "directory":
                try manager.removeItem(at: target)
                try manager.createDirectory(at: target, withIntermediateDirectories: false)
                try Data("child".utf8).write(to: child)
            case "file":
                try Data("old".utf8).write(to: target, options: .atomic)
            case "unlink error":
                try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: context.path)
            default: break
            }
        }) {
            do {
                try LampWorkspaceContextFileStore.removeDeletedSource(
                    relativePath: "map.pdf", expecting: digest,
                    attachment: .init(presentSince: ledger.presentSince[key], arrivedAt: ledger.arrivedAt[key]),
                    in: folder, libraryRootURL: fixture.library
                )
                #expect(scenario == "unchanged")
                #expect(!manager.fileExists(atPath: file.path))
            } catch is LampSyncBundlePass.ChangedDuringPass {
                #expect(scenario == "directory" || scenario == "file")
            } catch {
                #expect(scenario == "unlink error")
                #expect((error as NSError).domain == NSPOSIXErrorDomain)
            }
        }
        if scenario == "directory" {
            #expect(try Data(contentsOf: child) == Data("child".utf8))
        } else if scenario != "unchanged" {
            #expect(try Data(contentsOf: file) == Data("old".utf8))
        }
    }

    /// Removing a tool's folder itself queues nothing and walks nothing.
    @Test func removingAtoolsFolderQueuesNothing() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let modules = workspaceURL.appendingPathComponent("context/node_modules", isDirectory: true)
        try write("lib", to: modules.appendingPathComponent("a/index.js"), at: 0)
        try await LampWorkspaceContextFileStore.removeContextItem(at: modules, from: workspaceURL, libraryRootURL: fixture.library)
        #expect(LampSyncRemovedModules.load(fromLibraryAt: fixture.library).removedAt.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: modules.path))
    }

    /// Removing a folder queues the writer's own files in it, not the tool's
    /// output, which was never published.
    @Test func removingAfolderQueuesNoneOfItsToolOutput() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let deck = workspaceURL.appendingPathComponent("context/deck-build", isDirectory: true)
        try write("build", to: deck.appendingPathComponent("build.js"), at: 0)
        try write("lib", to: deck.appendingPathComponent("node_modules/a/index.js"), at: 0)

        try await LampWorkspaceContextFileStore.removeContextItem(at: deck, from: workspaceURL, libraryRootURL: fixture.library)

        let folder = workspaceURL.lastPathComponent
        #expect(LampSyncRemovedModules.load(fromLibraryAt: fixture.library).removedAt.keys.sorted()
            == [try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "deck-build/build.js")])
    }

    @Test func removingAMarkedFolderSkipsHiddenChildren() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspace = workspace(fixture.library)
        let maps = workspace.appendingPathComponent("context/\u{301}maps", isDirectory: true)
        for name in ["book.pdf", ".DS_Store", ".\u{301}hidden/index"] {
            try write(name, to: maps.appendingPathComponent(name), at: 0)
        }
        try await LampWorkspaceContextFileStore.removeContextItem(at: maps, from: workspace, libraryRootURL: fixture.library)
        let key = "Context/\u{301}maps/book.pdf"
        #expect(LampSyncRemovedModules.load(fromLibraryAt: fixture.library).removedAt.keys.sorted()
            == ["Workspaces/Writing/\(workspace.lastPathComponent)/" + key])
        #expect(LampWorkspaceFileLedger.load(in: workspace).deletedAt.keys.sorted() == [key])
    }

    /// Attaching needs the ledger that says which names offloaded sources
    /// still hold; one that will not read refuses the attachment rather than
    /// guess none, which could put a new file over an offloaded one's copy.
    @Test func attachingRefusesOverAnUnreadableLedger() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        try FileManager.default.createDirectory(
            at: workspaceURL.appendingPathComponent("context"), withIntermediateDirectories: true
        )
        let ledgerFile = workspaceURL.appendingPathComponent(".lamp/sync-files.json")
        try FileManager.default.createDirectory(
            at: ledgerFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("not a ledger".utf8).write(to: ledgerFile)
        let outside = fixture.root.appendingPathComponent("history.pdf")
        try write("another", to: outside, at: 0)

        await #expect(throws: LampWorkspaceFileLedger.UnreadableLedger.self) {
            try await LampWorkspaceContextFileStore.addContextItem(
                from: outside, to: workspaceURL, libraryRootURL: fixture.library
            )
        }
        #expect(contextFiles(fixture.library).isEmpty)
    }

    /// Remove reads the ledger before it touches anything: one that will not
    /// read cannot name a folder's offloaded sources, and the save that
    /// refuses it would come after the files had gone.
    @Test func removeTouchesNothingOverAnUnreadableLedger() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let file = workspaceURL.appendingPathComponent("context/history.pdf")
        try write("Daniell", to: file, at: 0)
        let ledgerFile = workspaceURL.appendingPathComponent(".lamp/sync-files.json")
        try FileManager.default.createDirectory(
            at: ledgerFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("not a ledger".utf8).write(to: ledgerFile)

        await #expect(throws: LampWorkspaceFileLedger.UnreadableLedger.self) {
            try await LampWorkspaceContextFileStore.removeContextItem(
                at: file, from: workspaceURL, libraryRootURL: fixture.library
            )
        }
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(LampSyncRemovedModules.load(fromLibraryAt: fixture.library).removedAt.isEmpty)
    }

    /// A folder's removal is queued for the server before its acts are
    /// cleared, as a single source's is.
    @Test func afoldersRemovalIsQueuedBeforeItsActsAreCleared() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LampCore/LampWorkspaceContextFileStore.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let start = try #require(source.range(of: "public static func removeContextItem("))
        let end = try #require(source.range(of: "\n    /// ", range: start.upperBound..<source.endIndex))
        let body = source[start.upperBound..<end.lowerBound]
        let queued = try #require(body.range(of: "LampSyncRemovedModules.update("))
        let cleared = try #require(body.range(of: "ledger.recordDeletion("))
        #expect(queued.lowerBound < cleared.lowerBound)
    }

    /// A tombstone naming one source does not remove a folder put at that
    /// path since.
    @Test func adeletionDoesNotRemoveAfolderStandingWhereTheSourceWas() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let context = workspace(fixture.library).appendingPathComponent("context")
        try FileManager.default.createDirectory(
            at: context.appendingPathComponent("history.pdf"), withIntermediateDirectories: true
        )
        try write("Inside", to: context.appendingPathComponent("history.pdf/page.txt"), at: 0)

        await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) {
            try await LampWorkspaceContextFileStore.removeDeletedSource(
                relativePath: "history.pdf", expecting: nil, attachment: nil, in: workspace(fixture.library), libraryRootURL: fixture.library
            )
        }

        #expect(
            FileManager.default.fileExists(
                atPath: context.appendingPathComponent("history.pdf/page.txt").path
            ),
            "a folder is not the file the tombstone named"
        )
    }

    /// A deletion arriving from another device removes the local copy and
    /// prunes the shared object, and is content with the file being absent —
    /// this Mac may have offloaded it.
    @Test func adeletionFromElsewhereToleratesAnOffloadedSource() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let relative = "sources/history.pdf"

        try await LampWorkspaceContextFileStore.removeDeletedSource(
            relativePath: relative, expecting: nil, attachment: nil,
            in: workspace(fixture.library),
            libraryRootURL: fixture.library
        )

        #expect(contextFiles(fixture.library).isEmpty, "nothing to remove, and no complaint")
    }

    // The offload requires trusted Apple file identities and known attributes.
    #if canImport(Darwin)

    // MARK: - Offloading

    /// A source is not offloaded unless the server has it.
    ///
    /// Offloading deletes the only local copy, so this is the rule the whole
    /// feature rests on: without a record of a completed upload, "free up
    /// space" would be "lose the source".
    @Test func refusesToOffloadAsourceTheServerHasNotTaken() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let context = workspace(fixture.library).appendingPathComponent("context")
        try write("Daniell", to: context.appendingPathComponent("history.pdf"), at: 0)

        await #expect(throws: LampWorkspaceContextFileStore.OffloadError.self) {
            try await LampWorkspaceContextFileStore.offloadSource(
                relativePath: "history.pdf", in: workspace(fixture.library), libraryRootURL: fixture.library,
                observation: LampServerObservation(source: "webdav:example", members: []),
                server: serverAsUploaded(in: "webdav:example", library: fixture.library)
            )
        }
        #expect(
            contextFiles(fixture.library) == ["history.pdf"],
            "and the file is still here"
        )
    }

    /// Offloaded with the server's copy recorded: the file goes, the note
    /// stays, and asking for it back clears the note so a pass fetches it.
    @Test func offloadsAsourceTheServerHolds() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("Daniell", to: context.appendingPathComponent("history.pdf"), at: 0)

        // As a completed upload leaves it.
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: try LampSyncContentRevision.digest(
                forFileAt: context.appendingPathComponent("history.pdf")
            ),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)

        try await LampWorkspaceContextFileStore.offloadSource(
            relativePath: "history.pdf", in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: source, members: [path]),
            server: serverAsUploaded(in: source, library: fixture.library)
        )

        #expect(contextFiles(fixture.library).isEmpty, "the space is back")
        #expect(
            await LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(path),
            "and the pass withholds it rather than fetching it"
        )

        try await LampWorkspaceContextFileStore.fetchSource(
            relativePath: "history.pdf", in: workspaceURL
        )
        #expect(
            await !LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(path),
            "asked for, it is no longer withheld, so the next pass brings it"
        )
    }

    /// The unattended sweep's batch: the records are read once, every note is
    /// written before any file goes, and the two checks the pane does not make
    /// are made here.
    @Test func offloadsAbatchAgainstTheCurrentServerAndTheUploadedBytes() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        for name in ["one.pdf", "two.pdf", "stale.pdf", "elsewhere.pdf"] {
            try write(name, to: context.appendingPathComponent(name), at: 0)
        }
        func path(_ name: String) throws -> String {
            try LampWritingWorkspaceLayout.contextPath(
                folder: workspaceURL.lastPathComponent, relativePath: name
            )
        }
        func digest(_ name: String) throws -> String {
            try LampSyncContentRevision.digest(
                forFileAt: context.appendingPathComponent(name)
            )
        }

        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        let other = LampSyncFileRecords.webDAVSource(URL(string: "https://old.example.com/s/")!)
        var records = LampSyncFileRecords()
        var confirmations: [String: String] = [:]
        for name in ["one.pdf", "two.pdf"] {
            records.recordUpload(
                try path(name), in: source, digest: try digest(name), revision: "\"r1\""
            )
            confirmations[try path(name)] = "\"r1\""
        }
        // Uploaded, then changed on disk since: the digest recorded is not the
        // digest of what is here now.
        records.recordUpload(
            try path("stale.pdf"), in: source, digest: "something-else", revision: "\"r1\""
        )
        confirmations[try path("stale.pdf")] = "\"r1\""
        records.confirmRecorded(confirmations, in: source)
        // Confirmed, but against a server this Mac no longer syncs with.
        records.recordUpload(
            try path("elsewhere.pdf"), in: other,
            digest: try digest("elsewhere.pdf"), revision: "\"r1\""
        )
        records.confirmRecorded([try path("elsewhere.pdf"): "\"r1\""], in: other)
        try records.save(toLibraryAt: fixture.library)

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["one.pdf", "two.pdf", "stale.pdf", "elsewhere.pdf"],
            in: workspaceURL, libraryRootURL: fixture.library, observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library)
        )

        #expect(result.offloaded == ["one.pdf", "two.pdf"])
        #expect(
            result.skipped["stale.pdf"] == .changedSinceUpload,
            """
            A confirmed revision says an upload completed, not that nothing has \
            happened since. The sweep runs with nobody watching, so it checks \
            the bytes it is about to delete are the bytes that went up.
            """
        )
        #expect(
            result.skipped["elsewhere.pdf"] == .notOnTheServer,
            """
            `mayOffload` accepts a confirmation from any server this Mac has \
            ever synced with; after a change of server that would delete the \
            only copy of a file the new one never took.
            """
        )
        #expect(
            contextFiles(fixture.library).sorted() == ["elsewhere.pdf", "stale.pdf"],
            "and the two it would not take are still here"
        )
        let withheld = await LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library)
        #expect(withheld.contains(try path("one.pdf")))
        #expect(withheld.contains(try path("two.pdf")))
        #expect(
            !withheld.contains(try path("stale.pdf")),
            "nothing is noted for a source that stayed, or the pass would withhold a file this Mac holds"
        )
    }

    /// A file that will not go leaves no note behind.
    ///
    /// A note saying "offloaded" on a file that is still here is a lie in the
    /// one direction that shows: the pass would withhold a member this Mac
    /// holds, and the pane would offer Download for a file on disk.
    @Test func asourceThatWillNotGoIsNotMarkedOffloaded() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let folder = context.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write("stuck", to: folder.appendingPathComponent("stuck.pdf"), at: 0)

        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "locked/stuck.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: try LampSyncContentRevision.digest(
                forFileAt: folder.appendingPathComponent("stuck.pdf")
            ),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)

        // Unlinking needs write permission on the containing folder, not the file.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555], ofItemAtPath: folder.path
        )
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: folder.path
            )
        }

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["locked/stuck.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library)
        )

        #expect(result.offloaded.isEmpty)
        #expect(result.skipped["locked/stuck.pdf"] == .couldNotRemove)
        #expect(
            FileManager.default.fileExists(
                atPath: folder.appendingPathComponent("stuck.pdf").path
            ),
            "the file is still here"
        )
        #expect(
            await !LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(path),
            "so it must not be withheld from the pass"
        )
    }

    /// A source put back at an offloaded path is this Mac's again.
    ///
    /// Withholding on the note alone left it withheld for ever and never
    /// uploaded: nothing on the attaching side knew a note was there to
    /// clear. The note says what this Mac let go of; a file at that path says
    /// it has one again, however it got there.
    @Test func asourceAttachedWhereOneWasOffloadedIsNoLongerWithheld() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("first", to: context.appendingPathComponent("history.pdf"), at: 0)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: try LampSyncContentRevision.digest(
                forFileAt: context.appendingPathComponent("history.pdf")
            ),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)

        try await LampWorkspaceContextFileStore.offloadSource(
            relativePath: "history.pdf", in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: source, members: [path]),
            server: serverAsUploaded(in: source, library: fixture.library)
        )
        #expect(await LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(path))

        // The reader attaches something new under the same name.
        try write("second", to: context.appendingPathComponent("history.pdf"), at: 1)
        #expect(
            await !LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(path),
            """
            Otherwise the pane shows it as local while the pass withholds it, \
            and the replacement never reaches the server or the phone.
            """
        )
    }

    /// A nested source is offloaded and fetched by its path, not its name.
    @Test func anestedSourceIsWithheldUnderItsOwnPath() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let notes = context.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try write("nested", to: notes.appendingPathComponent("history.pdf"), at: 0)

        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "notes/history.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: try LampSyncContentRevision.digest(
                forFileAt: notes.appendingPathComponent("history.pdf")
            ),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["notes/history.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library)
        )
        #expect(result.offloaded == ["notes/history.pdf"])
        #expect(
            await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL)
                == ["notes/history.pdf"],
            """
            The ledger holds the path under the context directory. A row that \
            actioned this by its last component would clear a note on a \
            top-level “history.pdf” that does not exist, and leave this one \
            withheld.
            """
        )

        try await LampWorkspaceContextFileStore.fetchSource(
            relativePath: "notes/history.pdf", in: workspaceURL
        )
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL).isEmpty)
    }

    /// The batch deletes the file it checked, not whatever is at the path.
    ///
    /// Every candidate is read before any is deleted, so a batch leaves a
    /// window in which Finder, a restore, or an agent running in this very
    /// workspace can put other bytes at an already-checked path — and those
    /// bytes were never on the server. The hold check runs in exactly that
    /// window, between the verification and each unlink, so it is where the
    /// replacement is made: through the real batch, not a stand-in for it.
    @Test func abatchWillNotDeleteBytesItDidNotVerify() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        for name in ["a.pdf", "b.pdf"] {
            try write(name, to: context.appendingPathComponent(name), at: 0)
            let path = try LampWritingWorkspaceLayout.contextPath(
                folder: workspaceURL.lastPathComponent, relativePath: name
            )
            records.recordUpload(
                path, in: source,
                digest: try LampSyncContentRevision.digest(
                    forFileAt: context.appendingPathComponent(name)
                ),
                revision: "\"r1\""
            )
            records.confirmRecorded([path: "\"r1\""], in: source)
        }
        try records.save(toLibraryAt: fixture.library)

        // Written in place, keeping the inode — the harder case, and the one
        // a process writing over an open path produces.
        let b = context.appendingPathComponent("b.pdf")
        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["a.pdf", "b.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library),
            while: {
                if let handle = try? FileHandle(forWritingTo: b) {
                    try? handle.write(contentsOf: Data("different bytes entirely".utf8))
                    try? handle.close()
                }
                return true
            }
        )

        #expect(result.offloaded == ["a.pdf"], "the one whose bytes did not change goes")
        #expect(
            result.skipped["b.pdf"] == .changedSinceUpload,
            "and the one that changed under it is left alone"
        )
        #expect(
            try String(contentsOf: b, encoding: .utf8) == "different bytes entirely",
            "the bytes that arrived in the window are still here"
        )
        let member = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "b.pdf"
        )
        #expect(
            await !LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(member),
            "and nothing is left noted, so the new bytes go up on the next pass"
        )
    }

    /// The unlink will not remove a folder, whatever has been put at a
    /// checked path. `unlink(2)` refuses one, and the identity check before it
    /// refuses anything that is not a regular file.
    @Test func theUnlinkWillNotRemoveAfolderPutAtAcheckedPath() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("Daniell", to: context.appendingPathComponent("history.pdf"), at: 0)
        let verified = try #require(
            await LampVerifiedSource.verify(relativePath: "history.pdf", inContext: context)
        )

        try FileManager.default.removeItem(at: context.appendingPathComponent("history.pdf"))
        let folder = context.appendingPathComponent("history.pdf", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write("unrelated", to: folder.appendingPathComponent("inside.md"), at: 0)

        await #expect(throws: (any Error).self) {
            try await LampWorkspaceContextFileStore.unlink(verified, libraryRootURL: fixture.library)
        }
        #expect(
            FileManager.default.fileExists(atPath: folder.appendingPathComponent("inside.md").path)
        )
    }

    /// A source asked back stays on the list until it arrives.
    ///
    /// Clearing the note is what lets a pass fetch it, and that also took it
    /// off the list — so a download that failed, or whose server was briefly
    /// unreachable, left no row, no reason and nothing to press again.
    @Test func asourceAskedBackIsStillListedUntilItArrives() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("Daniell", to: context.appendingPathComponent("history.pdf"), at: 0)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: try LampSyncContentRevision.digest(
                forFileAt: context.appendingPathComponent("history.pdf")
            ),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)
        try await LampWorkspaceContextFileStore.offloadSource(
            relativePath: "history.pdf", in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: source, members: [path]),
            server: serverAsUploaded(in: source, library: fixture.library)
        )

        try await LampWorkspaceContextFileStore.fetchSource(
            relativePath: "history.pdf", in: workspaceURL
        )
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL).isEmpty)
        #expect(
            await LampWorkspaceSources.awaitedSourceNames(in: workspaceURL) == ["history.pdf"],
            "still something to show, and something to press again"
        )

        // The pass brings it home.
        try write("Daniell", to: context.appendingPathComponent("history.pdf"), at: 1)
        #expect(
            await LampWorkspaceSources.awaitedSourceNames(in: workspaceURL).isEmpty,
            "and once it is here it is simply a source again"
        )

        // Offloaded a second time: one row, not two.
        try await LampWorkspaceContextFileStore.offloadSource(
            relativePath: "history.pdf", in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: source, members: [path]),
            server: serverAsUploaded(in: source, library: fixture.library)
        )
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL) == ["history.pdf"])
        #expect(
            await LampWorkspaceSources.awaitedSourceNames(in: workspaceURL).isEmpty,
            """
            A source that has been asked back once and let go of again is on \
            the server, not on its way here — otherwise the pane draws it \
            twice, once as each.
            """
        )
    }

    /// Another device's removal of a source neither Mac holds is noticed.
    ///
    /// There is no local file for the plan to delete, so nothing carries the
    /// deletion out here: without this the note survives, the row keeps
    /// saying “On the server”, and a later attachment at that path is
    /// withheld against a member that no longer exists.
    @Test func anOffloadIsForgottenOnlyWhenTheServerRecordsItsDeletion() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("Daniell", to: context.appendingPathComponent("history.pdf"), at: 0)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: try LampSyncContentRevision.digest(
                forFileAt: context.appendingPathComponent("history.pdf")
            ),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)
        try await LampWorkspaceContextFileStore.offloadSource(
            relativePath: "history.pdf", in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: source, members: [path]),
            server: serverAsUploaded(in: source, library: fixture.library)
        )

        // A manifest that records no deletion of it changes nothing — even
        // one that does not count it at all, as an older manifest restored
        // on the server would not.
        await LampWorkspaceSources.forgetActsNoLongerOnTheServer(
            inLibraryAt: fixture.library, deleted: ["something/else"]
        )
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL) == ["history.pdf"])

        // One that records its deletion is the other Mac's removal arriving.
        let forgotten = await LampWorkspaceSources.forgetActsNoLongerOnTheServer(
            inLibraryAt: fixture.library, deleted: [path]
        )
        #expect(forgotten == [path])
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL).isEmpty)
        #expect(
            await LampWorkspaceSources.awaitedSourceNames(in: workspaceURL).isEmpty,
            "and it is not left waiting for something that is never coming"
        )
    }

    /// Attaching a file under an offloaded source's name gives it another
    /// name.
    ///
    /// The disk shows the path free. Given it, the new file would have been
    /// published over the server's copy on the next pass — the reader's
    /// offloaded source overwritten by something else, unasked.
    @Test(arguments: ["inside.pdf", "\u{FF9E}inside.pdf", "\u{301}inside.pdf"])
    func anAttachmentDoesNotTakeAnOffloadedSourcesName(_ child: String) async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        var ledger = LampWorkspaceFileLedger.load(in: workspaceURL)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("notes.pdf"))
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("folder/" + child))
        try await ledger.save(in: workspaceURL)

        let outside = fixture.root.appendingPathComponent("incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try write("a different notes", to: outside.appendingPathComponent("notes.pdf"), at: 0)
        let folder = outside.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write("x", to: folder.appendingPathComponent("other.pdf"), at: 0)

        let file = try await LampWorkspaceContextFileStore.addContextItem(
            from: outside.appendingPathComponent("notes.pdf"), to: workspaceURL, libraryRootURL: fixture.library
        )
        #expect(file?.lastPathComponent == "notes 2.pdf")
        let added = try await LampWorkspaceContextFileStore.addContextItem(
            from: folder, to: workspaceURL, libraryRootURL: fixture.library
        )
        #expect(
            added?.lastPathComponent == "folder 2",
            "a folder cannot land among offloaded files either"
        )
    }

    /// Offload deletes nothing when pressed: it records a request, which
    /// survives the file being here, is not withheld from the server, and can
    /// be withdrawn.
    @Test func offloadIsArequestUntilTheNextSync() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("Daniell", to: context.appendingPathComponent("history.pdf"), at: 0)

        try await LampWorkspaceContextFileStore.queueOffload(relativePath: "history.pdf", in: workspaceURL)
        #expect(FileManager.default.fileExists(atPath: context.appendingPathComponent("history.pdf").path))
        #expect(await LampWorkspaceSources.leavingSourceNames(in: workspaceURL) == ["history.pdf"])
        #expect(
            await LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).isEmpty,
            "still here, so still the server's to receive"
        )
        #expect(await LampWorkspaceSources.requestedOffloads(inLibraryAt: fixture.library).first?.paths == ["history.pdf"])

        // A pass's gather sees the file present; the request is about exactly
        // that file, and must survive it.
        var ledger = LampWorkspaceFileLedger.load(in: workspaceURL)
        ledger.synced = [:]
        ledger.noteChanges(present: [LampWorkspaceFileLedger.contextKey("history.pdf"): 1])
        try await ledger.save(in: workspaceURL)
        #expect(await LampWorkspaceSources.leavingSourceNames(in: workspaceURL) == ["history.pdf"])

        try await LampWorkspaceContextFileStore.cancelOffload(relativePath: "history.pdf", in: workspaceURL)
        #expect(await LampWorkspaceSources.leavingSourceNames(in: workspaceURL).isEmpty)
    }

    /// A request to offload a source that is not on the server yet is not
    /// forgotten by the server's manifest not counting it — it waits.
    @Test func arequestToOffloadSurvivesReconciliation() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("new", to: context.appendingPathComponent("fresh.pdf"), at: 0)
        try await LampWorkspaceContextFileStore.queueOffload(relativePath: "fresh.pdf", in: workspaceURL)

        let fresh = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "fresh.pdf"
        )
        let forgotten = await LampWorkspaceSources.forgetActsNoLongerOnTheServer(
            inLibraryAt: fixture.library, deleted: [fresh]
        )
        #expect(forgotten.isEmpty)
        #expect(await LampWorkspaceSources.leavingSourceNames(in: workspaceURL) == ["fresh.pdf"])
    }

    /// A request that can never be met is dropped and said, rather than tried
    /// after every sync for ever; one that may succeed later stays.
    @Test func arequestIsDroppedOnlyForReasonsThatWillNotChange() {
        typealias Skipped = LampWorkspaceContextFileStore.Skipped
        #expect(Skipped.untrustedVolume.isLasting)
        #expect(Skipped.wouldLoseWhatNoStoreKeeps.isLasting)
        #expect(Skipped.notAsource.isLasting)
        #expect(!Skipped.notOnTheServer.isLasting, "it may finish uploading")
        #expect(!Skipped.serverCopyDiffers.isLasting)
        #expect(!Skipped.changedSinceUpload.isLasting, "it goes up on the next sync")
        #expect(!Skipped.couldNotRemove.isLasting)
    }

    /// A source with a resource fork is not offloaded: neither the digest nor
    /// any store carries the fork, so no download could bring it back.
    @Test func asourceWithAresourceForkStaysHere() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let file = context.appendingPathComponent("forked.pdf")
        try write("data", to: file, at: 0)
        let fork = Data("the resource fork".utf8)
        let set = fork.withUnsafeBytes { bytes in
            setxattr(file.path, XATTR_RESOURCEFORK_NAME, bytes.baseAddress, bytes.count, 0, 0)
        }
        #expect(set == 0)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "forked.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source, digest: try LampSyncContentRevision.digest(forFileAt: file),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["forked.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library)
        )
        #expect(result.skipped["forked.pdf"] == .wouldLoseWhatNoStoreKeeps)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// A source the reader has tagged in Finder stays here: the tags are not
    /// in the bytes, no store keeps them, and a download would bring the file
    /// back without them.
    @Test func atTaggedSourceStaysHere() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let file = context.appendingPathComponent("tagged.pdf")
        try write("data", to: file, at: 0)
        try (file as NSURL).setResourceValue(["Reading"], forKey: .tagNamesKey)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "tagged.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source, digest: try LampSyncContentRevision.digest(forFileAt: file),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["tagged.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library)
        )
        #expect(result.skipped["tagged.pdf"] == .wouldLoseWhatNoStoreKeeps)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// Keep Here wins even after the batch has begun: the request is read
    /// again at the moment the offload would be noted, with nothing
    /// suspending in between.
    @Test func keepHereWinsAfterTheBatchHasStarted() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let file = context.appendingPathComponent("history.pdf")
        try write("Daniell", to: file, at: 0)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source, digest: try LampSyncContentRevision.digest(forFileAt: file),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)
        try await LampWorkspaceContextFileStore.queueOffload(relativePath: "history.pdf", in: workspaceURL)

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["history.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library),
            onlyWhileRequested: true,
            while: {
                // Pressed while the batch was reading the file.
                try? await LampWorkspaceContextFileStore.cancelOffload(
                    relativePath: "history.pdf", in: workspaceURL
                )
                return true
            }
        )
        #expect(result.offloaded.isEmpty)
        #expect(result.skipped["history.pdf"] == .withdrawn)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// Download plans a fetch only for a member the server lists with a
    /// revision. One it does not is not offloaded, whatever its bytes: it
    /// could never come back.
    @Test func amemberTheServerDoesNotListIsNotOffloaded() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let file = workspaceURL.appendingPathComponent("context/history.pdf")
        try write("Daniell", to: file, at: 0)
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: try LampSyncContentRevision.digest(forFileAt: file), revision: "\"r1\"")
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)
        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["history.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: source, members: [path], listed: []),
            server: serverAsUploaded(in: source, library: fixture.library)
        )
        #expect(result.skipped["history.pdf"] == .notOnTheServer)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// Two members whose names differ only in case would land on one name
    /// fetched back, and the pass refuses such a pair: neither is offloaded.
    @Test func membersWhoseNamesFoldTogetherAreNotOffloaded() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let file = workspaceURL.appendingPathComponent("context/history.pdf")
        try write("Daniell", to: file, at: 0)
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        let folder = workspaceURL.lastPathComponent
        let path = try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "history.pdf")
        let other = try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "History.pdf")
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: try LampSyncContentRevision.digest(forFileAt: file), revision: "\"r1\"")
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)
        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["history.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: source, members: [path, other]),
            server: serverAsUploaded(in: source, library: fixture.library)
        )
        #expect(result.skipped["history.pdf"] == .nameCollides)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// A source with something in its way — a file where one of its folders
    /// should be — is not asked back by Download All, refuses its own
    /// Download, is withheld if already asked for, and is drawn as blocked.
    @Test func asourceSomethingStandsInTheWayOfStaysPut() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("a file where a folder was", to: context.appendingPathComponent("Research"), at: 0)
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("Research/history.pdf"))
        ledger.noteWanted(LampWorkspaceFileLedger.contextKey("Research/asked.pdf"))
        try await ledger.save(in: workspaceURL)

        #expect(await LampWorkspaceSources.askForEverySourceOnTheServer(inLibraryAt: fixture.library) == 0)
        await #expect(throws: LampWorkspaceContextFileStore.OffloadError.destinationObstructed("Research/history.pdf")) {
            try await LampWorkspaceContextFileStore.fetchSource(relativePath: "Research/history.pdf", in: workspaceURL)
        }
        let asked = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "Research/asked.pdf"
        )
        #expect(await LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(asked), "withheld, not planned")
        let rows = await LampWorkspaceSourceOffload.rows(inWorkspaceAt: workspaceURL)
        #expect(rows.filter { $0.state == .blockedByAFolder }.map(\.relativePath).sorted()
            == ["Research/asked.pdf", "Research/history.pdf"])
    }

    /// The manifest naming a source neither as a member nor as a deletion —
    /// a tombstone expired, an older manifest restored — marks it; the act,
    /// and so the lock, stays until the reader removes it from the list,
    /// which touches nothing but this Mac's note.
    @Test func asourceTheServerNoLongerNamesWaitsForTheReader() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        try FileManager.default.createDirectory(
            at: workspaceURL.appendingPathComponent("context"), withIntermediateDirectories: true
        )
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("gone.pdf"))
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("kept.pdf"))
        try await ledger.save(in: workspaceURL)
        let folder = workspaceURL.lastPathComponent
        let kept = try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "kept.pdf")

        await LampWorkspaceSources.noteSourcesTheServerDoesNotName(inLibraryAt: fixture.library, members: [kept], deleted: [])
        #expect(await LampWorkspaceSources.unaccountedSourceNames(in: workspaceURL) == ["gone.pdf"])
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).members.count == 2, "the lock still holds")

        // Removing a source the server still names does nothing.
        try await LampWorkspaceContextFileStore.forgetSourceNoLongerOnTheServer(relativePath: "kept.pdf", in: workspaceURL)
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL) == ["gone.pdf", "kept.pdf"])

        try await LampWorkspaceContextFileStore.forgetSourceNoLongerOnTheServer(relativePath: "gone.pdf", in: workspaceURL)
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL) == ["kept.pdf"])
        #expect(await LampWorkspaceSources.unaccountedSourceNames(in: workspaceURL).isEmpty)
    }

    /// Neither the ledger nor the offload sweep walks into a tool's folder:
    /// its files are not sources, and are thousands of them.
    @Test func neitherTheLedgerNorTheSweepWalksIntoAtoolsFolder() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let deck = workspaceURL.appendingPathComponent("context/deck-build", isDirectory: true)
        try write("build", to: deck.appendingPathComponent("build.js"), at: 0)
        try write("lib", to: deck.appendingPathComponent("node_modules/a/index.js"), at: 0)

        let ledgerKeys = try LampWorkspaceSources.workspaceFiles(in: workspaceURL, fileManager: .default).keys
        #expect(ledgerKeys.contains(LampWorkspaceFileLedger.contextKey("deck-build/build.js")))
        #expect(!ledgerKeys.contains { $0.contains("node_modules") })
        let swept = await LampWorkspaceSourceOffload.contextRelativePaths(in: workspaceURL)
        #expect(swept == ["deck-build/build.js"])
    }

    /// A read the server refuses costs nothing from the run's allowance, so
    /// one that fails every time cannot hold back the sources behind it.
    @Test func afailedReadCostsNothingFromTheAllowance() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        var paths: [String: String] = [:]
        for name in ["a.pdf", "b.pdf"] {
            try write("twelve bytes", to: context.appendingPathComponent(name), at: 0)
            let path = try LampWritingWorkspaceLayout.contextPath(
                folder: workspaceURL.lastPathComponent, relativePath: name
            )
            paths[name] = path
            records.recordUpload(
                path, in: source,
                digest: try LampSyncContentRevision.digest(forFileAt: context.appendingPathComponent(name)),
                revision: "\"r1\""
            )
            records.confirmRecorded([path: "\"r1\""], in: source)
        }
        try records.save(toLibraryAt: fixture.library)
        let refused = paths["a.pdf"]!
        let server = LampOffloadServer(source: source, account: "") { path, destination in
            if path == refused { throw URLError(.timedOut) }
            try Data("twelve bytes".utf8).write(to: destination)
            return true
        }
        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["a.pdf", "b.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library), server: server,
            readBudget: 12
        )
        #expect(result.skipped["a.pdf"] == .couldNotReadTheServer)
        #expect(result.offloaded == ["b.pdf"])
        #expect(result.read == 12)
    }

    @Test func aReplacementRequestedDuringReadBackWaitsForTheNextPass() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let folder = workspace(fixture.library)
        let file = folder.appendingPathComponent("context/map.pdf")
        try write("map", to: file, at: 0)
        try await LampWorkspaceContextFileStore.queueOffload(relativePath: "map.pdf", in: folder)
        let path = try LampWritingWorkspaceLayout.contextPath(folder: devotional, relativePath: "map.pdf")
        let source = "webdav:example"
        let bytes = Data("map".utf8)
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: LampSyncContentRevision.digest(for: bytes), revision: "r1")
        records.confirmRecorded([path: "r1"], in: source)
        try records.save(toLibraryAt: fixture.library)
        let server = LampOffloadServer(source: source, account: "") { _, destination in
            try bytes.write(to: file, options: .atomic)
            try await LampWorkspaceContextFileStore.queueOffload(relativePath: "map.pdf", in: folder)
            try bytes.write(to: destination)
            return true
        }
        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["map.pdf"], in: folder, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: server, onlyWhileRequested: true
        )
        #expect(result.skipped["map.pdf"] == .withdrawn)
        #expect(try Data(contentsOf: file) == bytes)
        let next = try await LampWorkspaceContextFileStore.offloadSources(
            ["map.pdf"], in: folder, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library), onlyWhileRequested: true
        )
        #expect(next.offloaded == ["map.pdf"])
    }

    /// A request to offload is about the file it was made about. One put in
    /// its place under the same name is not sent away.
    @Test func arequestGoesWithItsFileNotItsName() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let file = workspaceURL.appendingPathComponent("context/history.pdf")
        try write("Daniell", to: file, at: 0)
        try await LampWorkspaceContextFileStore.queueOffload(relativePath: "history.pdf", in: workspaceURL)
        // Deleted in Finder and another dropped in under the name, with the
        // same bytes, so only which file it is differs.
        try FileManager.default.removeItem(at: file)
        try write("Daniell", to: file, at: 0)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source, digest: try LampSyncContentRevision.digest(forFileAt: file),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["history.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library),
            onlyWhileRequested: true
        )
        #expect(result.offloaded.isEmpty)
        #expect(result.skipped["history.pdf"] == .withdrawn)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(await LampWorkspaceSources.leavingSourceNames(in: workspaceURL).isEmpty)
    }

    /// Removing a file that stands where a folder of offloaded sources used
    /// to be removes the file, and nothing of the folder's.
    @Test func removingAfileTakesNoneOfAfoldersOffloadedChildren() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        var ledger = LampWorkspaceFileLedger.load(in: workspaceURL)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("notes/history.pdf"))
        try await ledger.save(in: workspaceURL)
        // A file put where the folder was.
        try write("a file now", to: workspaceURL.appendingPathComponent("context/notes"), at: 0)

        try await LampWorkspaceContextFileStore.removeContextItem(
            at: workspaceURL.appendingPathComponent("context/notes"),
            from: workspaceURL, libraryRootURL: fixture.library
        )

        let child = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "notes/history.pdf"
        )
        #expect(LampSyncRemovedModules.load(fromLibraryAt: fixture.library).removedAt[child] == nil)
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL) == ["notes/history.pdf"])
    }

    /// No mutation writes a fresh ledger over one that will not read: the
    /// button fails instead, and the file is left for the lock to keep
    /// reading as unknown.
    @Test func amutationRefusesToWriteOverAnUnreadableLedger() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let ledgerFile = workspaceURL.appendingPathComponent(".lamp/sync-files.json")
        try FileManager.default.createDirectory(
            at: ledgerFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let damaged = Data("not a ledger".utf8)
        try damaged.write(to: ledgerFile)
        try write("x", to: workspaceURL.appendingPathComponent("context/other.pdf"), at: 0)

        await #expect(throws: LampWorkspaceFileLedger.UnreadableLedger.self) {
            try await LampWorkspaceContextFileStore.queueOffload(relativePath: "other.pdf", in: workspaceURL)
        }
        await #expect(throws: LampWorkspaceFileLedger.UnreadableLedger.self) {
            try await LampWorkspaceContextFileStore.fetchSource(relativePath: "other.pdf", in: workspaceURL)
        }
        #expect(try Data(contentsOf: ledgerFile) == damaged)
    }

    /// On a case-insensitive volume `History.pdf` and an offloaded
    /// `history.pdf` are one path, so the attachment takes another name —
    /// whichever side carries the capital.
    @Test func anAttachmentDoesNotTakeAnOffloadedNameInAnotherCase() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        var ledger = LampWorkspaceFileLedger.load(in: workspaceURL)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("history.pdf"))
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("NOTES.pdf"))
        try await ledger.save(in: workspaceURL)
        let outside = fixture.root.appendingPathComponent("incoming-case", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        // Different bytes each: an attachment whose bytes are already in the
        // workspace is the file already there, whatever it is called.
        try write("a different history", to: outside.appendingPathComponent("History.pdf"), at: 0)
        try write("different notes", to: outside.appendingPathComponent("notes.pdf"), at: 0)

        let upper = try await LampWorkspaceContextFileStore.addContextItem(
            from: outside.appendingPathComponent("History.pdf"), to: workspaceURL, libraryRootURL: fixture.library
        )
        #expect(upper?.lastPathComponent == "History 2.pdf")
        let lower = try await LampWorkspaceContextFileStore.addContextItem(
            from: outside.appendingPathComponent("notes.pdf"), to: workspaceURL, libraryRootURL: fixture.library
        )
        #expect(lower?.lastPathComponent == "notes 2.pdf")
    }

    /// Opening the writing part way through a batch stops the rest of it.
    @Test func abatchStopsWhenTheWritingIsOpened() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        for name in ["a.pdf", "b.pdf"] {
            try write(name, to: context.appendingPathComponent(name), at: 0)
            let path = try LampWritingWorkspaceLayout.contextPath(
                folder: workspaceURL.lastPathComponent, relativePath: name
            )
            records.recordUpload(
                path, in: source,
                digest: try LampSyncContentRevision.digest(
                    forFileAt: context.appendingPathComponent(name)
                ),
                revision: "\"r1\""
            )
            records.confirmRecorded([path: "\"r1\""], in: source)
        }
        try records.save(toLibraryAt: fixture.library)

        let opened = OpenedPartWay()
        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["a.pdf", "b.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library),
            while: { await opened.stillClosed() }
        )
        #expect(result.offloaded == ["a.pdf"])
        #expect(result.skipped["b.pdf"] == .nowHeld)
        #expect(
            FileManager.default.fileExists(atPath: context.appendingPathComponent("b.pdf").path),
            "the rest of the workspace's sources stay where the reader can see them"
        )
    }

    /// A folder holding a source that is only on the server is not removed:
    /// that would delete the only copy. Download it first.
    @Test(arguments: ["offloaded.pdf", "\u{FF9E}offloaded.pdf", "\u{301}offloaded.pdf"])
    func afolderHoldingAnOffloadedSourceWaitsForItsDownload(_ child: String) async throws {
        let relative = "notes/" + child
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let notes = context.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try write("kept", to: notes.appendingPathComponent("stays.pdf"), at: 0)
        try write("gone", to: notes.appendingPathComponent(child), at: 0)

        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        let offloadedPath = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: relative
        )
        var records = LampSyncFileRecords()
        records.recordUpload(
            offloadedPath, in: source,
            digest: try LampSyncContentRevision.digest(
                forFileAt: notes.appendingPathComponent(child)
            ),
            revision: "\"r1\""
        )
        records.confirmRecorded([offloadedPath: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)
        _ = try await LampWorkspaceContextFileStore.offloadSources(
            [relative], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library)
        )

        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL) == [relative])

        await #expect(throws: LampWorkspaceContextFileStore.OffloadError.waitsForDownload("notes")) {
            try await LampWorkspaceContextFileStore.removeContextItem(
                at: notes, from: workspaceURL, libraryRootURL: fixture.library
            )
        }
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("stays.pdf").path))
        #expect(LampSyncRemovedModules.load(fromLibraryAt: fixture.library).removedAt.isEmpty)
        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL) == [relative])
    }

    /// The server's copy is the proof: an offload goes only where the copy
    /// read back is these bytes. A server holding something else at the path
    /// — whatever the records, the listing or the tags say — keeps the file
    /// here; one that cannot be read does too.
    @Test func anOffloadGoesOnlyWhereTheServersCopyIsTheseBytes() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        var paths: [String: String] = [:]
        for name in ["same.pdf", "other.pdf", "missing.pdf", "unreadable.pdf"] {
            try write(name, to: context.appendingPathComponent(name), at: 0)
            let path = try LampWritingWorkspaceLayout.contextPath(
                folder: workspaceURL.lastPathComponent, relativePath: name
            )
            paths[name] = path
            records.recordUpload(
                path, in: source,
                digest: try LampSyncContentRevision.digest(forFileAt: context.appendingPathComponent(name)),
                revision: "\"r1\""
            )
            records.confirmRecorded([path: "\"r1\""], in: source)
        }
        try records.save(toLibraryAt: fixture.library)
        let held: [String: Data] = [
            paths["same.pdf"]!: Data("same.pdf".utf8),
            paths["other.pdf"]!: Data("another copy".utf8),
        ]
        let unreadable = paths["unreadable.pdf"]!
        let server = LampOffloadServer(source: source, account: "") { path, destination in
            if path == unreadable { throw URLError(.timedOut) }
            guard let data = held[path] else { return false }
            try data.write(to: destination)
            return true
        }

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["same.pdf", "other.pdf", "missing.pdf", "unreadable.pdf"],
            in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library), server: server
        )
        #expect(result.offloaded == ["same.pdf"])
        #expect(result.skipped["other.pdf"] == .serverCopyDiffers)
        #expect(result.skipped["missing.pdf"] == .serverCopyDiffers)
        #expect(result.skipped["unreadable.pdf"] == .couldNotReadTheServer)
        #expect(contextFiles(fixture.library) == ["missing.pdf", "other.pdf", "unreadable.pdf"])
    }

    /// The server is read only as the look was taken: reached as another
    /// account, nothing is read and nothing goes.
    @Test func anOffloadReadsOnlyAsTheLooksAccount() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let file = workspaceURL.appendingPathComponent("context/history.pdf")
        try write("Daniell", to: file, at: 0)
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: try LampSyncContentRevision.digest(forFileAt: file), revision: "\"r1\"")
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["history.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: source, account: "user:anna", members: [path]),
            server: serverAsUploaded(in: source, library: fixture.library, account: "user:ben")
        )
        #expect(result.offloaded.isEmpty)
        #expect(result.skipped["history.pdf"] == .couldNotReadTheServer)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// One run reads back only so much; the rest wait for the next.
    @Test func anOffloadRunReadsBackOnlyItsBudget() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        for name in ["a.pdf", "b.pdf"] {
            try write("twelve bytes", to: context.appendingPathComponent(name), at: 0)
            let path = try LampWritingWorkspaceLayout.contextPath(
                folder: workspaceURL.lastPathComponent, relativePath: name
            )
            records.recordUpload(
                path, in: source,
                digest: try LampSyncContentRevision.digest(forFileAt: context.appendingPathComponent(name)),
                revision: "\"r1\""
            )
            records.confirmRecorded([path: "\"r1\""], in: source)
        }
        try records.save(toLibraryAt: fixture.library)
        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["a.pdf", "b.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library),
            readBudget: 12
        )
        #expect(result.offloaded.count == 1)
        #expect(result.skipped.values.first == .later)

        // What is left of a run's allowance is checked before a read: a file
        // larger than what remains waits, rather than going over.
        let rest = try await LampWorkspaceContextFileStore.offloadSources(
            result.skipped.keys.sorted(), in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library),
            readBudget: 5
        )
        #expect(rest.offloaded.isEmpty)
        #expect(rest.read == 0)
    }

    @Test(arguments: [LampWorkspaceFileLedger.SourceAct.offloaded, .wanted])
    func offloadCannotReplaceAMalformedAct(_ act: LampWorkspaceFileLedger.SourceAct) async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let folder = workspace(fixture.library)
        let name = "a\\b.pdf"
        let key = LampWorkspaceFileLedger.contextKey(name)
        try write("literal", to: folder.appendingPathComponent("context/" + name), at: 0)
        var ledger = LampWorkspaceFileLedger()
        ledger.acts[key] = act
        try await ledger.save(in: folder)

        await #expect(throws: LampWorkspaceContextFileStore.OffloadError.notAsource(name)) {
            try await LampWorkspaceContextFileStore.queueOffload(relativePath: name, in: folder)
        }
        await #expect(throws: LampWorkspaceContextFileStore.OffloadError.waitsForDownload(name)) {
            try await LampWorkspaceContextFileStore.removeContextItem(
                at: folder.appendingPathComponent("context/" + name), from: folder, libraryRootURL: fixture.library
            )
        }
        #expect(LampWorkspaceFileLedger.loadIfReadable(in: folder)?.acts[key] == act)
        #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: fixture.library).unrepresentableCount == 1)
    }

    /// A request to offload is made about a file that is here, or not made.
    @Test func arequestNeedsAfileToBeAbout() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        try FileManager.default.createDirectory(
            at: workspaceURL.appendingPathComponent("context"), withIntermediateDirectories: true
        )
        await #expect(throws: LampWorkspaceContextFileStore.OffloadError.self) {
            try await LampWorkspaceContextFileStore.queueOffload(relativePath: "gone.pdf", in: workspaceURL)
        }
        // Nor through a linked folder, which the gather follows no more than
        // the offload does: the file there is not a source here.
        let elsewhere = fixture.library.appendingPathComponent("elsewhere", isDirectory: true)
        try write("x", to: elsewhere.appendingPathComponent("x.pdf"), at: 0)
        try FileManager.default.createSymbolicLink(
            at: workspaceURL.appendingPathComponent("context/linked"), withDestinationURL: elsewhere
        )
        await #expect(throws: LampWorkspaceContextFileStore.OffloadError.self) {
            try await LampWorkspaceContextFileStore.queueOffload(relativePath: "linked/x.pdf", in: workspaceURL)
        }
        #expect(await LampWorkspaceSources.leavingSourceNames(in: workspaceURL).isEmpty)
    }

    /// Another device's deletion leaves no row waiting for it.
    ///
    /// Asking for a source back records the ask, so that a failed download
    /// still has a row and something to press. Carrying out somebody else's
    /// deletion goes through the same note — and recording an ask there would
    /// leave the pane saying "Coming back" for something that is never
    /// coming.
    @Test func adeletionFromElsewhereLeavesNothingComingBack() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("Daniell", to: context.appendingPathComponent("history.pdf"), at: 0)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: try LampSyncContentRevision.digest(
                forFileAt: context.appendingPathComponent("history.pdf")
            ),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)
        try await LampWorkspaceContextFileStore.offloadSource(
            relativePath: "history.pdf", in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: source, members: [path]),
            server: serverAsUploaded(in: source, library: fixture.library)
        )

        try await LampWorkspaceContextFileStore.removeDeletedSource(
            relativePath: "history.pdf", expecting: nil, attachment: nil, in: workspaceURL, libraryRootURL: fixture.library
        )

        #expect(await LampWorkspaceSources.offloadedSourceNames(in: workspaceURL).isEmpty)
        #expect(
            await LampWorkspaceSources.awaitedSourceNames(in: workspaceURL).isEmpty,
            "and nothing is drawn as on its way"
        )
    }

    /// A workspace holding the same file twice offloads one copy now and the
    /// other on the next sweep.
    ///
    /// A source is a hard link into the library's object store, so two copies
    /// of one file are two links to one inode — and unlinking either moves
    /// that inode's change time. The unlink requires the whole identity,
    /// change time included, because that is the only thing that notices a
    /// file rewritten at the same size with its date put back.
    /// So the twin reads as changed and waits: it is
    /// left un-noted, and the next sweep reads it afresh. Ignoring the change
    /// time made both go at once, and cost that guard.
    @Test func atwinCopyWaitsForTheNextSweep() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("identical", to: context.appendingPathComponent("one.pdf"), at: 0)
        try FileManager.default.linkItem(
            at: context.appendingPathComponent("one.pdf"),
            to: context.appendingPathComponent("two.pdf")
        )

        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        for name in ["one.pdf", "two.pdf"] {
            let path = try LampWritingWorkspaceLayout.contextPath(
                folder: workspaceURL.lastPathComponent, relativePath: name
            )
            records.recordUpload(
                path, in: source,
                digest: try LampSyncContentRevision.digest(
                    forFileAt: context.appendingPathComponent(name)
                ),
                revision: "\"r1\""
            )
            records.confirmRecorded([path: "\"r1\""], in: source)
        }
        try records.save(toLibraryAt: fixture.library)

        let first = try await LampWorkspaceContextFileStore.offloadSources(
            ["one.pdf", "two.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library)
        )
        #expect(first.offloaded == ["one.pdf"])
        #expect(first.skipped["two.pdf"] == .changedSinceUpload)
        let twin = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "two.pdf"
        )
        #expect(
            await !LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).contains(twin),
            "left un-noted, so nothing is withheld for a file still here"
        )

        let second = try await LampWorkspaceContextFileStore.offloadSources(
            ["two.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library)
        )
        #expect(second.offloaded == ["two.pdf"], "read afresh, it goes")
        #expect(contextFiles(fixture.library).isEmpty)
    }

    /// A source rewritten in place at the same size, with its date put back,
    /// between being verified and being unlinked, is left alone.
    ///
    /// The change time is the only thing that notices it,
    /// and those bytes were never on the server.
    @Test func asourceRewrittenWithItsDatePutBackIsNotDeleted() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        let file = context.appendingPathComponent("history.pdf")
        try write("first", to: file, at: 0)
        let path = try LampWritingWorkspaceLayout.contextPath(
            folder: workspaceURL.lastPathComponent, relativePath: "history.pdf"
        )
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/s/")!)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source, digest: try LampSyncContentRevision.digest(forFileAt: file),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        try records.save(toLibraryAt: fixture.library)

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            ["history.pdf"], in: workspaceURL, libraryRootURL: fixture.library,
            observation: everythingRecorded(in: source, library: fixture.library),
            server: serverAsUploaded(in: source, library: fixture.library),
            while: {
                // Same size, written in place, and the exact times put back.
                var original = stat()
                guard stat(file.path, &original) == 0,
                      let handle = try? FileHandle(forWritingTo: file)
                else { return true }
                try? handle.write(contentsOf: Data("other".utf8))
                try? handle.close()
                var times = [original.st_atimespec, original.st_mtimespec]
                _ = utimensat(AT_FDCWD, file.path, &times, 0)
                return true
            }
        )
        #expect(result.offloaded.isEmpty)
        #expect(result.skipped["history.pdf"] == .changedSinceUpload)
        #expect(try String(contentsOf: file, encoding: .utf8) == "other", "the new bytes are still here")
    }

    /// Nothing reopens the source between the check and the unlink.
    ///
    /// The ordinary removal hashes the file and then deletes it, which put a
    /// second read — of a source that may be 90 MB — after the check that
    /// said deleting was safe; anything arriving in that window went
    /// unchecked. The batch carries the digest it already took instead.
    ///
    /// Read from the source, as `WorkspaceFileOwnershipTests` does: the
    /// window is between two calls inside one function, with no seam a test
    /// can reach, and an assertion about the file afterwards passes either
    /// way.
    @Test func thebatchDoesNotReopenAsourceAfterCheckingIt() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LampCore/LampWorkspaceContextFileStore.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let start = try #require(source.range(of: "public static func offloadSources("))
        // To the next declaration at this level: the function holds nested
        // closures, so the first `}` at four spaces is not its end.
        let end = try #require(
            source.range(of: "\n    /// ", range: start.upperBound..<source.endIndex)
        )
        // Code only: the function's own comment names the call it avoids.
        let body = source[start.upperBound..<end.lowerBound]
            .components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        #expect(
            body.contains("try unlink(verified"),
            "the unlink that takes the digest already taken"
        )
        #expect(
            !body.contains("removeSyncedContextFile"),
            """
            `removeSyncedContextFile` hashes the file and then unlinks it, so \
            using it here reopens a source the batch has just finished \
            checking — and deletes whatever the second read found.
            """
        )
    }

    /// Asked for nothing, it reads nothing and writes nothing.
    @Test func anEmptyBatchTouchesNeitherRecordsNorLedger() async throws {
        let fixture = try Fixture(devotional: devotional)
        defer { fixture.remove() }
        let workspaceURL = workspace(fixture.library)
        let context = workspaceURL.appendingPathComponent("context")
        try write("kept", to: context.appendingPathComponent("kept.pdf"), at: 0)

        let result = try await LampWorkspaceContextFileStore.offloadSources(
            [], in: workspaceURL, libraryRootURL: fixture.library,
            observation: LampServerObservation(source: "webdav:example", members: []),
            server: serverAsUploaded(in: "webdav:example", library: fixture.library)
        )
        #expect(result.offloaded.isEmpty)
        #expect(result.skipped.isEmpty)
        #expect(contextFiles(fixture.library) == ["kept.pdf"])
        #expect(await LampWorkspaceSources.offloadedSources(inLibraryAt: fixture.library).isEmpty)
    }
    #endif
}

#if canImport(Darwin)
/// Says the writing is closed once, then open: the reader arriving while the
/// batch is working.
private actor OpenedPartWay {
    private var asked = 0

    func stillClosed() -> Bool {
        asked += 1
        // Asked twice a file: before its server copy is read, and again
        // after, before anything is noted.
        return asked <= 2
    }
}

/// A look at the server whose manifest counts every source this Mac has a
/// record of uploading or downloading — what a pass would see had nothing
/// changed on the server since. Which of them the server really holds is
/// `serverAsUploaded`'s to say.
private func everythingRecorded(in source: String, library: URL) -> LampServerObservation {
    let records = LampSyncFileRecords.load(fromLibraryAt: library)
    let members = (records.sources[source]?.files ?? [:]).filter { $0.value.uploadedDigest != nil }.keys
    return LampServerObservation(source: source, members: Set(members))
}

/// A server holding, at each path this Mac has a record for, the bytes it
/// uploaded: the local file as it is when this is called, where its digest is
/// the recorded one. What `offloadSources` reads back to decide.
private func serverAsUploaded(in source: String, library: URL, account: String = "") -> LampOffloadServer {
    let records = LampSyncFileRecords.load(fromLibraryAt: library)
    var held: [String: Data] = [:]
    for (path, record) in records.sources[source]?.files ?? [:] {
        guard let (folder, relative) = LampWritingWorkspaceLayout.contextFile(ofPath: path) else { continue }
        let file = library.appendingPathComponent("AgentWorkspaces/Writing/\(folder)/context/\(relative)")
        guard let digest = try? LampSyncContentRevision.digest(forFileAt: file),
              digest == record.uploadedDigest,
              let data = try? Data(contentsOf: file) else { continue }
        held[path] = data
    }
    return serverHolding(held, source: source, account: account)
}

/// A server holding exactly `held`.
private func serverHolding(_ held: [String: Data], source: String, account: String = "") -> LampOffloadServer {
    LampOffloadServer(source: source, account: account) { path, destination in
        guard let data = held[path] else { return false }
        try data.write(to: destination)
        return true
    }
}
#endif
