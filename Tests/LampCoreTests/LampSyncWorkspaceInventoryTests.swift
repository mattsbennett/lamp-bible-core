import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

@MainActor
struct LampSyncWorkspaceInventoryTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Inventory = LampSyncWorkspaceInventory
    private let now: Int64 = 1_900_000_000_000
    private let fm = FileManager.default

    private func run(_ body: (Client) async throws -> Void) async throws {
        let c = try Client(movesWritingFiles: false)
        defer { c.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(now) {
            try await c.hasSyncedBefore()
            try await body(c)
        }
    }

    private func folder(_ id: String) -> String { LampWritingWorkspaceLayout.directoryName(for: id) }

    @discardableResult
    private func put(_ c: Client, _ id: String, _ file: String = "draft.md", _ text: String = "# Private") throws -> URL {
        let url = c.documentsRoot.appendingPathComponent(folder(id)).appendingPathComponent(file)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func deleted(_ c: Client, _ ids: [String]) async throws {
        var ledger = LampPersonalDeletionLedger()
        for id in ids { ledger.recordDeletion(.devotional, id, at: now - 20_000) }
        try await c.library.mergePersonalDeletionLedger(ledger)
    }

    private func report(
        _ c: Client, manager: FileManager = .default,
        manifest: LampSyncLibraryManifest = .init(), observed: Inventory.Observed = .init(),
        unreadable: Bool = false
    ) async throws -> Inventory.Report {
        try await c.library.workspaceInventory.report(
            library: c.library, source: c.source, manifest: manifest, observed: observed,
            unreadableLedger: unreadable, fileManager: manager)
    }

    @Test func fourKindsPreserveBothSpellings() async throws {
        try await run { c in
            let first = "caf\u{e9}", second = "cafe\u{301}"
            for id in [first, second, "gone", "bad", "stray"] { try put(c, id) }
            try await deleted(c, [first, "gone", "bad"])
            try await c.library.savePersonalDevotional(.init(
                id: second, moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Live", content: "Body"))
            try put(c, "bad", ".lamp/sync-files.json", "{")
            var manifest = LampSyncLibraryManifest()
            for id in [second, "bad"] {
                try put(c, id, "context/here.pdf", "A")
                let path = "Workspaces/Writing/\(folder(id))/Context/here.pdf"
                manifest = try manifest.recordingWrite(path, revision: "v", replacing: nil, at: now)
            }
            let result = try await report(c, manifest: manifest)
            #expect(result.folders.allSatisfy { $0.serverOnly.isEmpty })
            let kinds = Dictionary(uniqueKeysWithValues: result.folders.map { ($0.name, $0.kind) })
            #expect(kinds == [folder(first): .owned, folder(second): .owned, folder("gone"): .leftover,
                              folder("bad"): .unknown, folder("stray"): .unrecorded])
            #expect(result.incomplete)
        }
    }

    @Test func unreadablePersonalLedgerMakesFoldersUnknown() async throws {
        try await run { c in
            try put(c, "gone")
            try await deleted(c, ["gone"])
            let result = try await report(c, unreadable: true)
            #expect(result.folders.first?.kind == .unknown)
        }
    }

    @Test func heldOpenAndMoving() async throws {
        try await run { c in
            let ids = ["row", "editor", "old", "new", "saved"]
            for id in ids { try put(c, id) }
            try await c.library.savePersonalDevotional(.init(
                id: "row", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Row", content: "Body"))
            try await deleted(c, ids)
            // No row and no editor, but a document saved since.
            let notes = try put(c, "saved", "notes.md")
            guard case .recorded(.awaitsItsWriting) = LampDocumentSaver.person(
                writingID: "saved", inLibraryAt: c.library.rootURL).record(notes, at: now + 1_000)
            else { Issue.record("waits for its writing"); return }
            let db = try DatabaseQueue(path: c.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            let stamp = now + 1
            try await db.write { db in
                try db.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('old','new')")
                try db.execute(sql: "UPDATE personal_sync_ledger SET deleted_at = ? WHERE item_key = 'row'", arguments: [stamp])
            }
            let result = try await LampSyncLibraryPass(
                library: c.library, store: c.store, source: c.source, preferenceSource: c.source,
                workspace: c.root, defaults: c.defaults, defaultsDomain: c.suiteName,
                deviceName: "Test", syncsWorkspaceFiles: true, openWritings: { ["editor"] }
            ).run()
            let rows = try #require(result.workspaceInventory?.folders)
            #expect(rows.count == ids.count)
            for row in rows { #expect(row.kind == .owned, "\(row.name)") }
        }
    }

    @Test func installedEntryHoldsItsFolder() async throws {
        try await run { publisher in
            let reader = try Client(sharing: publisher.store)
            defer { reader.remove() }
            try await publisher.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await publisher.library.savePersonalDevotional(.init(
                id: "installed", moduleID: "study", moduleName: "Study", title: "Live", content: "Body"))
            _ = try await publisher.pass()
            _ = try await reader.pass()
            try #require(try await reader.library.heldWritingIDs().isEmpty)
            try put(reader, "installed")
            try put(reader, "INSTALLED")
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "installed", at: now + 1)
            ledger.recordDeletion(.devotional, "INSTALLED", at: now + 1)
            try await reader.library.mergePersonalDeletionLedger(ledger)
            let rows = try await report(reader).folders
            #expect(rows.count == 2)
            for row in rows { #expect(row.kind == .owned) }
        }
    }

    @Test func damagedInstallBlocksLeftoversButKeepsKnownOwners() async throws {
        try await run { c in
            for id in ["gone", "live", "stray"] { try put(c, id) }
            try await deleted(c, ["gone"])
            try await c.library.savePersonalDevotional(.init(
                id: "live", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Live", content: "Body"))
            _ = try await c.library.installedModules()
            let database = c.library.rootURL.appendingPathComponent("Databases/damaged.sqlite")
            try Data("damaged".utf8).write(to: database)
            #expect(try await c.library.installedModules().isEmpty)
            let result = try await report(c)
            #expect(result.gaps == [.installs(["damaged.sqlite"])])
            await confirmation { warning in
                result.logTotals { level, message, detail in
                    warning()
                    #expect(level == .warning && detail == nil && !message.contains("damaged"))
                }
            }
            #expect(result.folders.first { $0.name == folder("gone") }?.kind == .unknown)
            #expect(result.folders.first { $0.name == folder("stray") }?.kind == .unknown)
            #expect(result.folders.first { $0.name == folder("live") }?.kind == .owned)
        }
    }

    @Test func equivalentOpenAndMovingIDsProtectExactFolders() async throws {
        try await run { c in
            let composed = "caf\u{e9}", decomposed = "cafe\u{301}"
            // openWritings returns Set<String>, which collapses the two
            // Unicode spellings. Either survivor protects both by filesystem key.
            let open: Set<String> = [composed, decomposed, "EDITOR"]
            try #require(open.count == 2)
            let ids = [composed, decomposed, "editor", "old", "new"]
            for id in ids {
                try put(c, id)
                try await deleted(c, [id])
            }
            let db = try DatabaseQueue(path: c.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { db in
                try db.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('OLD','NEW')")
            }
            _ = try await c.pass(syncsWorkspaceFiles: true, openWritings: { open })
            let rows = try #require(c.lastResult?.workspaceInventory?.folders)
            #expect(Set(rows.map(\.name)) == Set(ids.map(folder)))
            for row in rows { #expect(row.kind == .owned, "\(row.name)") }
        }
    }

    /// A reader holding a writing module that sync installed, and its storage key.
    private func withInstalledWriting(_ body: (Client, String) async throws -> Void) async throws {
        try await run { publisher in
            let reader = try Client(sharing: publisher.store)
            defer { reader.remove() }
            try await publisher.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await publisher.library.savePersonalDevotional(.init(
                id: "installed", moduleID: "study", moduleName: "Study", title: "Live", content: "Body"))
            _ = try await publisher.pass()
            _ = try await reader.pass()
            let file = try #require(try await reader.library.installedModuleFiles().first?.fileURL)
            try put(reader, "installed")
            try put(reader, "gone")
            // Later than the presence that came down with the module.
            var ledger = LampPersonalDeletionLedger()
            for id in ["installed", "gone"] { ledger.recordDeletion(.devotional, id, at: now + 1) }
            try await reader.library.mergePersonalDeletionLedger(ledger)
            try await body(reader, file.deletingPathExtension().lastPathComponent)
        }
    }

    @Test func archiveWithoutItsDatabaseBlocksLeftovers() async throws {
        try await withInstalledWriting { c, key in
            let modules = c.library.rootURL.appendingPathComponent("Modules")
            // No install has this name, so nothing ever reads it as a module.
            try fm.copyItem(at: modules.appendingPathComponent(key + ".lamp"), to: modules.appendingPathComponent("copy.lamp"))
            let whole = try await report(c)
            #expect(whole.gaps.isEmpty)
            #expect(whole.folders.first { $0.name == folder("gone") }?.kind == .leftover)
            #expect(whole.folders.first { $0.name == folder("installed") }?.kind == .owned)

            try fm.removeItem(at: c.library.rootURL.appendingPathComponent("Databases/\(key).sqlite"))
            let broken = try await report(c)
            #expect(broken.gaps == [.installs([key + ".lamp"])])
            #expect(broken.folders.count == 2 && broken.folders.allSatisfy { $0.kind == .unknown })
            #expect(try await c.library.installedModules().isEmpty)
        }
    }

    @Test func unreadableEntriesNameTheirDatabase() async throws {
        try await withInstalledWriting { c, key in
            let db = try DatabaseQueue(path: c.library.rootURL.appendingPathComponent("Databases/\(key).sqlite").path)
            try await db.write { try $0.execute(sql: "ALTER TABLE devotional_entries RENAME COLUMN id TO missing_id") }
            try db.close()
            try #require(try await c.library.installedModules().count == 1)
            let result = try await report(c)
            #expect(result.gaps == [.installs([key + ".sqlite"])])
            #expect(result.folders.count == 2 && result.folders.allSatisfy { $0.kind == .unknown })
        }
    }

    @Test func unreadableModuleListIsSaid() async throws {
        try await run { c in
            try put(c, "gone")
            try await deleted(c, ["gone"])
            let modules = c.library.rootURL.appendingPathComponent("Modules").path
            _ = try await c.library.installedModules()
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: modules)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: modules) }
            let result = try await report(c)
            #expect(result.gaps == [.moduleList])
            #expect(result.folders.first?.kind == .unknown)
        }
    }

    /// The index asks for a folder name for each ID. A name that waits for
    /// both actors is never given if the index is built on either.
    @Test func ownerIndexHoldsUpNeitherActor() async throws {
        try await run { c in
            try await deleted(c, ["gone"])
            let library = c.library
            let index = try await Task { @LampWritingWorkspaceFiles in
                try await library.workspaceOwnerIndex(open: []) { id in
                    let answered = DispatchSemaphore(value: 0)
                    Task.detached {
                        _ = await library.highlightSetFoldCount
                        await Task { @LampWritingWorkspaceFiles in }.value
                        answered.signal()
                    }
                    // Reached only if an actor is held, so this never paces a passing run.
                    return answered.wait(timeout: .now() + 120) == .success ? id : "held up"
                }
            }.value
            #expect(Array(index.byName.keys) == ["gone"])
        }
    }

    @Test func cancelledPassReturnsWithoutAReport() async throws {
        try await run { c in
            // Only the closing manifest contains the new upload, so cancellation follows commit.
            let sent = "Workspaces/Writing/\(folder("new"))/Context/new.pdf"
            try put(c, "new", "context/new.pdf")
            let pass = LampSyncLibraryPass(
                library: c.library, store: c.store, source: c.source, preferenceSource: c.source,
                workspace: c.root.appendingPathComponent("cancelled"), defaults: c.defaults, defaultsDomain: c.suiteName,
                deviceName: "Test", syncsWorkspaceFiles: true, openWritings: { [] },
                observe: { observation in
                    if observation.members.contains(sent) { withUnsafeCurrentTask { $0?.cancel() } }
                })
            let result = try await Task { try await pass.run() }.value
            #expect(result.workspaceInventory == nil)
            #expect(result.outcome.written?.bundle.manifest.entry(at: sent)?.isMember == true)
        }
    }

    @Test func twoExactIDsWithOneFolderNameAreUnknown() throws {
        var owners = Inventory.Owners()
        for id in ["caf\u{e9}", "cafe\u{301}"] {
            owners.ledger[LampExactID(id)] = .init(deletedAt: now)
        }
        let index = owners.index(open: [], directoryName: { _ in "same" })
        let owner = try #require(index.byName["same"])
        #expect(owner.kind(readable: true, unreadableInstall: false) == .unknown)
    }

    @Test func passReportsAnUnreadableServerLedger() async throws {
        try await run { c in
            try put(c, "gone")
            try await deleted(c, ["gone"])
            try await c.store.seed(.init(personalDeletions: Data([0xff])))
            _ = try await c.pass(syncsWorkspaceFiles: true)
            let result = try #require(c.lastResult?.workspaceInventory)
            #expect(result.gaps == [.deletions])
            #expect(result.folders.first?.kind == .unknown)
        }
    }

    /// Each folder says when its writing went, one set aside at this server too.
    @Test func aFolderSaysWhenItsWritingWasDeleted() async throws {
        try await run { c in
            for id in ["gone", "kept", "stray"] { try put(c, id) }
            try await c.library.savePersonalDevotional(.init(
                id: "kept", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Live", content: "Body"))
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "gone", at: 90_000)
            try await c.library.mergePersonalDeletionLedger(ledger)
            func dates() async throws -> [Kinds] {
                let found = try await report(c).folders
                return ["gone", "kept", "stray"].map { id in
                    let name = LampWritingWorkspaceLayout.directoryName(for: id)
                    let row = found.first { $0.name == name }
                    return .init(kind: row?.kind, at: row?.deletedAt)
                }
            }
            let at = Date(timeIntervalSince1970: 90)
            #expect(try await dates() == [.init(kind: .leftover, at: at), .init(kind: .owned), .init(kind: .unrecorded)])
            #expect(try await c.library.isWritingDeleted(id: "gone"))
            // At a server that never had the writing from here.
            try await c.library.startServersMet(records: nil, recordsAbsent: true, settled: [])
            try await LampLibrary.$syncingAt.withValue(.init(source: "second", account: "user:a")) {
                try await c.library.takeDeletionLedger(.init())
            }
            #expect(try await dates() == [.init(kind: .unrecorded, at: at), .init(kind: .owned), .init(kind: .unrecorded)])
            #expect(try await c.library.isWritingDeleted(id: "gone"))
            for id in ["kept", "stray", "never"] { #expect(try await !c.library.isWritingDeleted(id: id)) }
            try await c.library.savePersonalDevotional(.init(
                id: "gone", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Back", content: "Body"))
            #expect(try await !c.library.isWritingDeleted(id: "gone"))
        }
    }

    /// Heard at one server, and not in force at the next.
    @Test func aDeletionHeardAtAnotherServerIsOnRecord() async throws {
        try await run { c in
            try put(c, "stray")
            try await c.library.meetServer(source: "first", account: "user:a")
            try await c.library.meetServer(source: "second", account: "user:a")
            func pass(at source: String, _ ledger: LampPersonalDeletionLedger = .init()) async throws {
                try await LampLibrary.$syncingAt.withValue(.init(source: source, account: "user:a")) {
                    try await c.library.takeDeletionLedger(ledger)
                }
            }
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "stray", at: 90_000)
            try await pass(at: "first", ledger)
            let at = Date(timeIntervalSince1970: 90)
            #expect(try await report(c).folders.map(\.kind) == [.leftover])
            try await pass(at: "second")
            let row = try #require(try await report(c).folders.first)
            #expect(row.kind == .unrecorded && row.deletedAt == at)
        }
    }

    private struct Kinds: Equatable {
        var kind: Inventory.Kind?
        var at: Date?
    }

    @Test func noDeletionIsUnrecorded() async throws {
        try await run { c in
            try put(c, "orphan")
            let row = try #require(try await report(c).folders.first)
            #expect(row.kind == .unrecorded)
            #expect(row.title == "Private")
            #expect(row.disk.topLevel.bytes == 9)
        }
    }

    @Test func unreadableFoldersAreUnknownAndNamed() async throws {
        try await run { c in
            let known = ["gone", "held", "stray"]
            for id in known { try put(c, id) }
            try await deleted(c, ["gone", "new"])
            try await c.library.savePersonalDevotional(.init(
                id: "held", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Live", content: "Body"))
            // A corrupt ledger must invalidate even a folder already in the walk cache.
            _ = try await report(c)
            for id in known + ["new"] { try put(c, id, ".lamp/sync-files.json", "{") }
            let result = try await report(c)
            // An owned folder's contents aren't shown, so its ledger isn't read.
            let unread = ["gone", "stray", "new"].map(folder).sorted()
            #expect(result.folders.count == 4)
            #expect(result.folders.filter { $0.kind == .unknown }.map(\.name) == unread)
            #expect(result.folders.first { $0.name == folder("held") }?.kind == .owned)
            #expect(result.gaps == [.folders(unread)])
        }
    }

    @Test func membersWithoutFolders() async throws {
        try await run { c in
            try await deleted(c, ["gone", "dead"])
            let base = "Workspaces/Writing/\(folder("gone"))/"
            var manifest = LampSyncLibraryManifest()
            var observed = Inventory.Observed()
            for name in ["Context/sub/a.pdf", "Revisions/a.json", "Conversations/native-chat-gpt.json",
                         "EnabledSkills.json", "DeletedFiles.json", "Documents/draft.md", "New/unknown", "Conversations/native-chat-queue-gpt.json"] {
                manifest = try manifest.recordingWrite(base + name, revision: "a", replacing: nil, at: now)
                observed.listed[base + name] = (5, "a")
            }
            manifest = try manifest.removing("Workspaces/Writing/\(folder("dead"))/EnabledSkills.json", at: now, revision: nil)
                .recordingWrite("Workspaces/Skills/abc/SKILL.md", revision: "a", replacing: nil, at: now)
            let result = try await report(c, manifest: manifest, observed: observed)
            #expect(result.folders.count == 1)
            let row = try #require(result.folders.first)
            #expect(row.kind == .leftover)
            #expect(row.disk == Inventory.Contents())
            #expect(row.serverOnly == ["sub/a.pdf"])
            #expect(row.manifest.sources.files == 1 && row.manifest.sources.bytes == 5)
            #expect(row.manifest.chats.files == 1 && row.manifest.chats.bytes == 5)
            #expect(row.manifest.versions.files == 1 && row.manifest.versions.bytes == 5)
            #expect(row.manifest.topLevel.files == 3 && row.manifest.topLevel.bytes == 15)
            #expect(row.manifest.other.files == 2 && row.manifest.other.bytes == 10)
        }
    }

    @Test func offloadsAndLocalShapes() async throws {
        try await run { c in
            let draft = try put(c, "gone")
            try put(c, "gone", ".lamp/native-chat-gpt.json", "{}")
            try put(c, "gone", ".lamp/revisions/v.json", "123")
            try put(c, "gone", "context/sub/here.pdf", "1234")
            try put(c, "gone", "stray/x", "12345")
            try await deleted(c, ["gone"])
            var ledger = LampWorkspaceFileLedger()
            ledger.noteOffloaded("Context/away.pdf")
            try await ledger.save(in: draft.deletingLastPathComponent())
            let base = "Workspaces/Writing/\(folder("gone"))/Context/"
            let manifest = try LampSyncLibraryManifest()
                .recordingWrite(base + "away.pdf", revision: "v", replacing: nil, at: now)
                .recordingWrite(base + "sub/here.pdf", revision: "v", replacing: nil, at: now)
            let result = try await report(c, manifest: manifest)
            let row = try #require(result.folders.first)
            #expect(row.serverOnly == ["away.pdf"])
            #expect(row.offloaded == ["away.pdf"])
            #expect(row.manifest.sources.missingSizes == 2)
            #expect(row.disk.sources.files == 1 && row.disk.sources.bytes == 4)
            #expect(row.disk.chats.files == 1 && row.disk.chats.bytes == 2)
            #expect(row.disk.versions.files == 1 && row.disk.versions.bytes == 3)
            #expect(row.disk.other.files == 2 && row.disk.other.bytes > 5)
        }
    }

    private final class Files: FileManager {
        var onList: ((URL) throws -> Void)?
        private let lock = NSLock()
        private var count = 0
        var calls: Int { lock.withLock { count } }
        override func fileExists(atPath path: String) -> Bool {
            lock.withLock { count += 1 }
            return super.fileExists(atPath: path)
        }
        #if canImport(Darwin)
        override func contentsOfDirectory(
            at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options mask: DirectoryEnumerationOptions = []
        ) throws -> [URL] {
            if url.lastPathComponent != "Writing" { lock.withLock { count += 1 } }
            try onList?(url)
            return try super.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: mask)
        }
        #endif
    }

    @Test func hiddenFilesCountAsOtherExceptInTheWorkspaceStore() async throws {
        try await run { c in
            try put(c, "gone")
            for name in [".DS_Store", "context/.DS_Store", "context/.hidden/deep/file", ".lamp/.DS_Store",
                         ".lamp/revisions/.v.json", ".lamp/revisions/v.json", ".lamp/native-chat-gpt.json"] {
                try put(c, "gone", name)
            }
            try fm.createDirectory(at: c.documentsRoot.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
            let result = try await report(c)
            #expect(result.folders.count == 1)
            let disk = try #require(result.folders.first { $0.name == folder("gone") }?.disk)
            #expect(disk.topLevel.files == 1)
            #expect(disk.sources.files == 0)
            #expect(disk.other.files == 5 && disk.other.bytes == 45)
            #expect(disk.versions.files == 1)
            #expect(disk.chats.files == 1)
        }
    }

    #if canImport(Darwin)
    @Test func unreadableWorkspaceDirectoryIsUnknown() async throws {
        try await run { c in
            try put(c, "gone")
            try await deleted(c, ["gone"])
            let files = Files()
            let name = folder("gone")
            files.onList = { if $0.lastPathComponent == name { throw CocoaError(.fileReadNoPermission) } }
            let result = try await report(c, manager: files)
            #expect(result.incomplete)
            #expect(result.folders.first?.kind == .unknown)
        }
    }

    @Test func cancellationStopsInsideAFolder() async throws {
        try await run { c in
            try put(c, "gone", "context/a.pdf")
            let files = Files()
            files.onList = { url in
                if url.lastPathComponent != "Writing" { withUnsafeCurrentTask { $0?.cancel() } }
            }
            let task = Task { try await report(c, manager: files) }
            await #expect(throws: CancellationError.self) { try await task.value }
            // The folder inside it is never listed.
            #expect(files.calls == 1)
        }
    }

    @Test func cancellationStopsBetweenFolders() async throws {
        try await run { c in
            // Empty folders leave only the check between folders to stop the second listing.
            for id in ["a", "b"] {
                try fm.createDirectory(at: c.documentsRoot.appendingPathComponent(folder(id)), withIntermediateDirectories: true)
            }
            let files = Files()
            files.onList = { url in
                if url.lastPathComponent != "Writing" { withUnsafeCurrentTask { $0?.cancel() } }
            }
            let task = Task { try await report(c, manager: files) }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(files.calls == 1)
        }
    }
    #endif

    @Test func thousandAbsentIDsCostNoFileCalls() async throws {
        try await run { c in
            try await deleted(c, (0..<1_000).map { "gone-\($0)" })
            try #require(try await c.library.workspaceOwners().ledger.count == 1_000)
            let files = Files()
            let result = try await report(c, manager: files)
            #expect(files.calls == 0)
            #expect(!result.incomplete)
            #expect(result.folders.isEmpty)
        }
    }

    @Test func quietReportAndInvalidation() async throws {
        try await run { c in
            let draft = try put(c, "gone")
            try put(c, "gone", "context/sub/a.pdf", "A")
            let stray = try put(c, "gone", "stray/x", "1")
            try await deleted(c, ["gone"])
            let first = try await report(c)
            let files = Files()
            c.store.forgetAsked()
            #expect(try await report(c, manager: files) == first)
            #expect(files.calls == 0)
            #expect(c.store.asked.isEmpty)
            try Data("longer".utf8).write(to: stray)
            #expect(try await report(c).folders.first?.disk.other.bytes == 6)
            try put(c, "gone", "context/sub/b.pdf", "B")
            #expect(try await report(c).folders.first?.disk.sources.files == 2)
            try Data("# Changed".utf8).write(to: draft)
            #expect(try await report(c).folders.first?.title == "Changed")
        }
    }

    @Test func documentsOnlyDoesNothing() async throws {
        try await run { c in
            try put(c, "gone")
            try await deleted(c, ["gone"])
            _ = try await c.pass(syncsWorkspaceFiles: false)
            #expect(c.lastResult?.workspaceInventory == nil)
        }
    }

    @Test func alreadyListedOffloadNeedsNoRequest() async throws {
        try await run { c in
            let draft = try put(c, "gone")
            let base = "Workspaces/Writing/\(folder("gone"))/Context"
            let away = base + "/away.pdf"
            let here = base + "/here.pdf"
            _ = try await c.store.write(Data("Here".utf8), to: here, condition: .ifAbsent)
            let rev = try await c.store.write(Data("There".utf8), to: away, condition: .ifAbsent)
            var ledger = LampWorkspaceFileLedger()
            ledger.noteOffloaded("Context/away.pdf")
            try await ledger.save(in: draft.deletingLastPathComponent())
            let manifest = try LampSyncLibraryManifest().recordingWrite(away, revision: rev, replacing: nil, at: now)
            let listing = await LampSyncLocalFiles.unlistedMembers([here], from: c.store, reportingWorkspaceSizes: true)
            var observed = Inventory.Observed()
            observed.listed = listing.sizes
            let row = try #require(try await report(c, manifest: manifest, observed: observed).folders.first)
            #expect(row.manifest.sources.bytes == 5)
            #expect(row.offloaded == ["away.pdf"])
            #expect(listing.revisions[away] == nil)
            #expect(c.store.asked == [base])
        }
    }

    @Test func aReportWritesNothing() async throws {
        try await run { c in
            for id in ["gone", "stray"] { try put(c, id, "context/here.pdf") }
            try await deleted(c, ["gone"])
            _ = try await c.library.installedModules()
            let queue = LampSyncRemovedModules(removedAt: ["Workspaces/Writing/\(folder("gone"))/Context/here.pdf": now])
            try queue.save(toLibraryAt: c.library.rootURL)
            func hidden() throws -> Set<String> {
                Set(try fm.contentsOfDirectory(atPath: c.library.rootURL.path).filter { $0.hasPrefix(".") && $0.hasSuffix(".json") })
            }
            let records = try hidden()
            // Reading a database can make its side files, so the whole tree is compared from the second report.
            _ = try await report(c)
            let before = try fm.subpathsOfDirectory(atPath: c.library.rootURL.path).sorted()
            try fm.removeItem(at: c.documentsRoot.appendingPathComponent(folder("stray")))
            #expect(try await report(c).folders.count == 1)
            let after = try fm.subpathsOfDirectory(atPath: c.library.rootURL.path).sorted()
            #expect(after == before.filter { !$0.contains(folder("stray")) })
            #expect(try hidden() == records)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: c.library.rootURL) == queue)
        }
    }

    @Test func quietExportKeepsUnorderedActs() async throws {
        try await run { c in
            let workspace = try put(c, "gone").deletingLastPathComponent()
            var ledger = LampWorkspaceFileLedger()
            ledger.synced = [:]
            for n in 0..<12 {
                let key = "Context/away-\(n).pdf"
                ledger.noteOffloaded(key)
                ledger.unaccounted.insert(key)
            }
            try await ledger.save(in: workspace)
            let url = workspace.appendingPathComponent(".lamp/sync-files.json")
            let before = try LampFileIdentity(url: url)
            _ = try await c.pass(syncsWorkspaceFiles: true)
            #expect(try LampFileIdentity(url: url) == before)
            #expect(LampWorkspaceFileLedger.loadIfReadable(in: workspace) == ledger)
        }
    }

    @Test func wholePassLeavesFilesAndManifestAlone() async throws {
        try await run { c in
            let draft = try put(c, "gone")
            let source = try put(c, "gone", "context/here.pdf", "Source")
            let version = try put(c, "gone", ".lamp/revisions/v.json", "{}")
            let tombstone = "Workspaces/Writing/\(folder("dead"))/Context/lost.pdf"
            // An older tombstone keeps reap retries out of the listing check.
            let deletion = now - LampSyncBundlePass.reapRetryWindow - 1
            let manifest = try LampSyncLibraryManifest().removing(tombstone, at: deletion, revision: nil)
            try await c.store.seed(.init(manifest: manifest))
            @MainActor func workspaceRecords() throws -> [String] {
                try fm.contentsOfDirectory(atPath: c.library.rootURL.path).filter { $0.hasPrefix(".lamp-sync-workspace-") }
            }
            _ = try await c.pass(syncsWorkspaceFiles: true)
            #expect(try workspaceRecords().isEmpty)
            let first = try #require(c.lastResult?.workspaceInventory?.folders.first)
            #expect(first.kind == .unrecorded)
            #expect(first.manifest.sources.bytes == 6)
            let before = try #require(c.lastOutcome?.written?.bundle.manifest)
            try #require(before.entry(at: tombstone)?.isMember == false)
            let server = c.store.paths.map { c.store.body(at: $0) }
            let paths = c.store.paths
            let local = [draft, source, version, draft.deletingLastPathComponent().appendingPathComponent(".lamp/sync-files.json")]
            let stamps = try local.map { try LampFileIdentity(url: $0) }
            let queue = LampSyncRemovedModules.load(fromLibraryAt: c.library.rootURL)
            c.store.forgetAsked()
            try await confirmation { line in
                _ = try await c.pass(syncsWorkspaceFiles: true, log: { _, message, detail in
                    if message.hasPrefix("Writing workspaces ") {
                        line()
                        #expect(detail == nil)
                        #expect(!message.contains("Private") && !message.contains("gone") && !message.contains("/"))
                    }
                })
            }
            #expect(try workspaceRecords().isEmpty)
            let outcome = try #require(c.lastOutcome)
            let last = try #require(c.lastResult?.workspaceInventory?.folders.first)
            #expect(last == first)
            #expect(outcome.uploaded.isEmpty && outcome.installed.isEmpty && outcome.reconciled.isEmpty)
            #expect(outcome.deletedLocally.isEmpty && outcome.tombstoned.isEmpty && outcome.reaped.isEmpty)
            #expect(outcome.withheld.isEmpty && outcome.failures.isEmpty)
            #expect(outcome.written?.bundle.manifest == before)
            #expect(c.store.paths == paths)
            #expect(c.store.paths.map { c.store.body(at: $0) } == server)
            #expect(try local.map { try LampFileIdentity(url: $0) } == stamps)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: c.library.rootURL) == queue)
            let base = "Workspaces/Writing/\(folder("gone"))"
            #expect(c.store.asked.filter { $0.hasPrefix("Workspaces/Writing/") }.sorted() == [base + "/Context", base + "/Revisions"])
        }
    }
}
