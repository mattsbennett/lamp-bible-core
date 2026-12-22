import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

#if !os(iOS)
@MainActor
struct LampSyncWorkspaceGateTests {
    private typealias Gate = LampSyncWorkspaceGate
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let fm = FileManager.default
    private let day: Int64 = 86_400_000
    private let date = Date(timeIntervalSince1970: 40)

    private func name(_ id: String) -> String { LampWritingWorkspaceLayout.directoryName(for: id) }

    private func database(_ c: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: c.library.rootURL.appendingPathComponent("UserData.sqlite").path)
    }

    private func fixture(_ ids: [String] = ["gone"], body: (Client) async throws -> Void) async throws {
        let c = try Client(movesWritingFiles: false)
        defer { c.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(100 * day) {
            var ledger = LampPersonalDeletionLedger()
            for id in ids {
                ledger.recordDeletion(.devotional, id, at: 90_000)
                let metadata = c.documentsRoot.appendingPathComponent(name(id) + "/.lamp")
                try fm.createDirectory(at: metadata, withIntermediateDirectories: true)
                try Data("{}".utf8).write(to: metadata.appendingPathComponent("sync-files.json"))
            }
            try await c.library.mergePersonalDeletionLedger(ledger)
            try await body(c)
        }
    }

    @discardableResult
    private func count(
        _ c: Client, _ t: Int64, account: String? = "user:a", source: String? = nil,
        holds: Set<String>? = [], open: Set<String> = [], merged: Bool = true,
        manifest: LampSyncLibraryManifest = .init(), records: LampSyncFileRecords? = .init(),
        library: LampLibrary? = nil
    ) async throws -> Gate.Result {
        try await LampLibrary.$fixedMilliseconds.withValue(t * day) {
            try await (library ?? c.library).countWorkspaceDays(
                source: source ?? c.source, account: account, holds: holds, open: open,
                ledgerMerged: merged, manifest: manifest, records: records)
        }
    }

    private func writing(_ id: String, module: String = LampPersonalModule.writing.id) -> LampDevotional {
        .init(id: id, moduleID: module, moduleName: "Study", title: "Title", content: "Body",
              created: date, lastModified: date)
    }

    private func install(_ c: Client, module: String = "study", id: String = "gone") async throws {
        let file = c.root.appendingPathComponent("install.lamp")
        try LampPersonalWritingFile.archive([writing(id, module: module)], moduleID: module, name: "Study").write(to: file)
        _ = try await c.library.install(from: file)
    }

    @Test func laterDaysOnly() async throws {
        try await fixture { c in
            var days: [Int64?] = []
            for t: Int64 in [0, 7, 14, 21, 28, 26, 28] {
                days.append(try await count(c, t).days[name("gone")])
            }
            #expect(days == [0, 1, 2, 3, 4, 4, 4])
        }
    }

    @Test func dueAfterThirtyOneIncrements() async throws {
        try await fixture { c in
            for t: Int64 in 0...32 {
                let result = try await count(c, t)
                if t == 0 || t >= 30 {
                    #expect(result.days[name("gone")] == min(t, 31))
                    #expect(result.due.contains(name("gone")) == (t >= 31))
                }
            }
            #expect(fm.fileExists(atPath: c.documentsRoot.appendingPathComponent(name("gone")).path))
        }
    }

    @Test func clockCorrectionRestarts() async throws {
        try await fixture { c in
            try await count(c, 0)
            #expect(try await count(c, 3650).days[name("gone")] == 1)
            #expect(try await count(c, 1).days[name("gone")] == 0)
        }
    }

    @Test func bothDatesMustMatch() async throws {
        try await fixture(["present", "older"]) { c in
            try await count(c, 0)
            try await count(c, 1)
            try await database(c).write { db in
                try db.execute(sql: """
                    UPDATE personal_sync_ledger SET present_since = 1 WHERE item_key = 'present';
                    UPDATE personal_sync_ledger SET deleted_at = deleted_at - 1 WHERE item_key = 'older';
                    """)
            }
            let result = try await count(c, 2)
            #expect(result.days[name("present")] == 0)
            #expect(result.days[name("older")] == 0)
        }
    }

    @Test func damagedCountersStartOver() async throws {
        try await fixture(["high", "low", "future", "past"]) { c in
            try await count(c, 0)
            try await count(c, 1)
            try await database(c).write { db in
                try db.execute(sql: """
                    UPDATE workspace_waits SET days = 9223372036854775807 WHERE id = 'high';
                    UPDATE workspace_waits SET days = -2 WHERE id = 'low';
                    UPDATE workspace_waits SET last_day = 9223372036854775807 WHERE id = 'future';
                    UPDATE workspace_waits SET last_day = -1 WHERE id = 'past';
                    """)
            }
            let result = try await count(c, 2)
            #expect(result.days.count == 4 && result.days.values.allSatisfy { $0 == 0 })
        }
    }

    @Test func newRuleStartsEveryWaitOver() async throws {
        try await fixture(["one", "two"]) { c in
            try await count(c, 0)
            try await count(c, 1)
            try await database(c).write { try $0.execute(sql: "UPDATE workspace_waits SET rule = 0") }
            let result = try await count(c, 2)
            #expect(result.days.count == 2 && result.days.values.allSatisfy { $0 == 0 })
        }
    }

    @Test func accountsAndAddressesCountApart() async throws {
        try await fixture { c in
            try await count(c, 0)
            try await count(c, 1)
            #expect(try await count(c, 2, account: "user:b").days[name("gone")] == 0)
            #expect(try await count(c, 2, source: "other").days[name("gone")] == 0)
            #expect(try await count(c, 2).days[name("gone")] == 2)
        }
    }

    @Test func missingHoldsCloseEvenOnAQuietLibrary() async throws {
        try await fixture { c in
            let closed = try await count(c, 0, holds: nil)
            #expect(closed.gaps == [.holds] && closed.days.isEmpty)
            #expect(try await count(c, 1).days[name("gone")] == 0)
        }
    }

    @Test func ownersUseFilesystemKeys() async throws {
        let accent = "caf\u{e9}"
        let jamo = "\u{1100}\u{1161}"
        try await fixture([accent, jamo, "row", "busy", "old", "new"]) { c in
            try await c.library.savePersonalDevotional(writing("ROW"))
            try await database(c).write {
                try $0.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('OLD', 'NEW')")
            }
            let result = try await count(c, 1, holds: ["BUSY", "가"], open: ["cafe\u{301}"])
            #expect(result.gaps.isEmpty && result.days.isEmpty)
            #expect(result.owned == Set([accent, jamo, "row", "busy", "old", "new"].map(name)))
        }
    }

    @Test func bothModuleSpellingsProtect() async throws {
        try await fixture(["first", "second"]) { c in
            try await install(c, module: "caf\u{e9}", id: "first")
            try await install(c, module: "cafe\u{301}", id: "second")
            let result = try await count(c, 1)
            #expect(result.gaps.isEmpty && result.owned == [name("first"), name("second")])
        }
    }

    @Test func metadataCannotHideAnEntry() async throws {
        try await fixture { c in
            try await install(c)
            let path = try #require(c.library.installedDatabaseURL(moduleID: "study"))
            let db = try DatabaseQueue(path: path.path)
            try await db.write { try $0.execute(sql: "UPDATE module_format SET module_id = 'other'") }
            try db.close()
            let result = try await count(c, 1)
            #expect(result.gaps.isEmpty && result.owned == [name("gone")])
        }
    }

    @Test func missingDatabaseNamesArchive() async throws {
        try await fixture { c in
            let archive = String(repeating: "a", count: 64) + ".lamp"
            try Data().write(to: c.library.rootURL.appendingPathComponent("Modules/" + archive))
            let result = try await count(c, 1)
            #expect(result.gaps == [.archive(archive)] && result.days.isEmpty)
            await confirmation { logged in
                result.logTotals { level, text, detail in
                    logged()
                    #expect(level == .warning && !text.contains(archive) && detail == nil)
                }
            }
        }
    }

    @Test func ownerCancelsDueWaitAcrossGap() async throws {
        try await fixture { c in
            for t: Int64 in 0...31 { try await count(c, t) }
            let bad = c.library.rootURL.appendingPathComponent("Databases/bad.sqlite")
            try await install(c)
            try Data("bad".utf8).write(to: bad)
            let result = try await count(c, 32)
            #expect(result.owned == [name("gone")] && result.gaps == [.database("bad.sqlite")])
            let rows = try await database(c).read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM workspace_waits") }
            #expect(rows == 0)
            try await c.library.remove(moduleID: "study")
            try fm.removeItem(at: bad)
            #expect(try await count(c, 33).days[name("gone")] == 0)
        }
    }

    @Test func sameDayAndEmptyLibrarySkipModules() async throws {
        try await fixture { c in
            try await install(c, id: "other")
            try await count(c, 1)
            let db = try database(c)
            let before = try await db.read { try Int.fetchOne($0, sql: "PRAGMA data_version") }
            let result = try await Gate.$openingModule.withValue({ _ in Issue.record("Opened a module twice") }) {
                try await count(c, 1, library: LampLibrary(rootURL: c.library.rootURL))
            }
            let after = try await db.read { try Int.fetchOne($0, sql: "PRAGMA data_version") }
            #expect(before == after && result.alreadyChecked)
        }
        try await fixture([]) { c in
            try await install(c, id: "other")
            try fm.createDirectory(at: c.documentsRoot, withIntermediateDirectories: true)
            try Data().write(to: c.documentsRoot.appendingPathComponent(".DS_Store"))
            try Data().write(to: c.documentsRoot.appendingPathComponent("unrelated"))
            var ledger = LampPersonalDeletionLedger()
            for n in 1...1000 { ledger.recordDeletion(.devotional, "gone\(n)", at: 42) }
            try await c.library.mergePersonalDeletionLedger(ledger)
            let result = try await Gate.$openingModule.withValue({ _ in Issue.record("Opened without folders") }) {
                try await count(c, 1)
            }
            #expect(result.days.isEmpty && result.gaps.isEmpty)
        }
    }

    /// The competing library either reaches the held lock or finishes.
    /// Observing the contention distinguishes the lock from SQLite's own wait.
    private func race(_ c: Client, adoption: Bool) async throws {
        let other = LampLibrary(rootURL: c.library.rootURL)
        let copy = writing("gone")
        let (tasks, pending) = AsyncStream<Task<Void, Error>>.makeStream()
        try await confirmation { blocked in
            let attempt: @Sendable () -> Void = {
                let reached = DispatchSemaphore(value: 0)
                pending.yield(Task.detached {
                    defer { reached.signal() }
                    try await LampFileLock.$onContention.withValue({ url in
                        #expect(url.lastPathComponent == ".module-ids.lock")
                        blocked()
                        reached.signal()
                    }) {
                        try await LampLibrary.$fixedMilliseconds.withValue(9_000_000) {
                            if adoption {
                                _ = try await other.makeInstalledModulesEditable(records: nil, source: "test")
                            } else {
                                _ = try await other.savePersonalDevotional(copy)
                            }
                        }
                    }
                })
                reached.wait()
            }
            let result = try await Gate.$beforeReading.withValue(adoption ? nil : attempt) {
                try await Gate.$afterRows.withValue(adoption ? attempt : nil) {
                    try await count(c, 0)
                }
            }
            pending.finish()
            for await task in tasks { try await task.value }
            if adoption {
                #expect(result.owned == [name("gone")])
                #expect(try await other.editableModule(id: "study") != nil)
            } else {
                #expect(result.days[name("gone")] == 0)
                #expect(try await other.heldWritingIDs() == ["gone"])
            }
        }
    }

    @Test func saveWaitsForGate() async throws {
        try await fixture { try await race($0, adoption: false) }
    }

    @Test func adoptionWaitsAcrossRowsAndModules() async throws {
        try await fixture { c in
            try await install(c)
            try await race(c, adoption: true)
        }
    }

    private func pass(
        _ c: Client, enabled: Bool = true, account: String? = "user:a",
        holds: (@MainActor @Sendable () -> Set<String>)? = { [] }
    ) async throws -> LampSyncLibraryPass.Result {
        try await LampSyncLibraryPass(
            library: c.library, store: c.store, source: c.source, preferenceSource: c.source,
            workspace: c.root, defaults: c.defaults, defaultsDomain: c.suiteName,
            deviceName: "Test", syncsWorkspaceFiles: enabled, workspaceAccount: account,
            workspaceHolds: holds).run()
    }

    @Test func failedDownloadClosesUntilInstalled() async throws {
        try await fixture { c in
            let publisher = try Client(sharing: c.store)
            defer { publisher.remove() }
            try await publisher.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await publisher.library.savePersonalDevotional(writing("GONE", module: "study"))
            _ = try await publisher.pass()
            let path = "Writing/study.lamp"
            c.store.beforeDownload(path) { throw CocoaError(.fileReadUnknown) }
            let failed = try await pass(c)
            #expect(failed.outcome.failures.contains { $0.contains(path) })
            #expect(failed.workspaceGate?.gaps.contains(.revision(path)) == true)
            #expect(failed.workspaceGate?.days.isEmpty == true)
            let retry = try await pass(c)
            #expect(retry.broughtDown.contains(path))
            // The gather precedes the transfer. Its first sight of this install
            // is on the pass after the successful retry.
            let installed = try #require(try await pass(c).workspaceGate)
            #expect(installed.gaps.isEmpty && installed.owned == [name("gone")])
        }
    }

    @Test func disabledPassDoesNoWork() async throws {
        try await fixture { c in
            _ = try await c.pass(syncsWorkspaceFiles: true)
            #expect(c.lastResult?.workspaceGate == nil)
            let phone = try await pass(c, enabled: false) {
                Issue.record("Asked a documents-only client for holds")
                return []
            }
            #expect(phone.workspaceGate == nil)
            let rows = try await database(c).read {
                try Int.fetchOne($0, sql: "SELECT (SELECT count(*) FROM workspace_waits) + (SELECT count(*) FROM workspace_gate_runs)")
            }
            #expect(rows == 0)
            let missing = try await pass(c, account: nil)
            #expect(missing.workspaceGate?.gaps == [.account])
            let closed = try await pass(c, holds: nil)
            #expect(closed.workspaceGate?.gaps.contains(.holds) == true)
        }
    }

    @Test func missingEvidenceAndLinksClose() async throws {
        try await fixture { c in
            let failed = try await count(c, -1, merged: false, records: nil)
            #expect(failed.gaps == [.clock, .deletions, .records] && failed.days.isEmpty)
            let folder = c.documentsRoot.appendingPathComponent(name("gone"))
            let moved = c.root.appendingPathComponent("elsewhere")
            try fm.moveItem(at: folder, to: moved)
            try fm.createSymbolicLink(at: folder, withDestinationURL: moved)
            let linked = try await count(c, 0)
            #expect(linked.days.isEmpty && linked.gaps == [.folder(name("gone"))])
            try fm.removeItem(at: folder)
            try fm.moveItem(at: moved, to: folder)
            let ledger = folder.appendingPathComponent(".lamp/sync-files.json")
            try Data("bad".utf8).write(to: ledger)
            #expect(try await count(c, 1).gaps == [.folder(name("gone"))])
            try fm.removeItem(at: ledger)
            #expect(try await count(c, 2).gaps == [.folder(name("gone"))])
        }
    }

    @Test func onlyMatchingRevisionAtExactPathCounts() async throws {
        try await fixture([]) { c in
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "gone", at: 1)
            try await c.library.mergePersonalDeletionLedger(ledger)
            let module = "Writing/study.lamp"
            let path = "Workspaces/Writing/\(name("gone"))/Context/a.pdf"
            let manifest = try LampSyncLibraryManifest()
                .recordingWrite(module, revision: "\"2\"", replacing: nil, at: 1)
                .recordingWrite(path, revision: "v", replacing: nil, at: 1)
            var records = LampSyncFileRecords()
            records.recordInstall(module, in: c.source, revision: "1", digest: "2")
            let old = try await count(c, 1, manifest: manifest, records: records)
            #expect(old.gaps == [.revision(module)] && old.days.isEmpty)
            records.recordUpload(module, in: c.source, digest: "own", revision: "2")
            let current = try await count(c, 2, manifest: manifest, records: records)
            #expect(current.days[name("gone")] == 0 && current.gaps.isEmpty)
        }
    }

    @Test func waitsStayOutOfPortableCopies() async throws {
        try await fixture { c in
            let marker = "only-local-account"
            let library = LampLibrary(rootURL: c.library.rootURL)
            let ledger = try await library.personalDeletionLedger()
            let revision = try await c.library.personalRevision(of: .devotional)
            try await count(c, 0, account: marker)
            #expect(try await c.library.personalRevision(of: .devotional) == revision)
            #expect(try await library.personalDeletionLedger() == ledger)
            let backup = c.root.appendingPathComponent("backup")
            try await library.exportPortableBackup(to: backup)
            let archive = try LampSyncArchive.create(from: backup)
            _ = try archive.portableBackupManifest()
            #expect(!archive.entries.contains { $0.path.contains("UserData") || $0.data.range(of: Data(marker.utf8)) != nil })
            let restored = LampLibrary(rootURL: c.root.appendingPathComponent("restore"))
            _ = try await restored.restorePortableBackup(from: backup)
            #expect(try await restored.personalDeletionLedger() == ledger)
            #expect(try await count(c, 1, account: marker, library: library).days[name("gone")] == 1)
        }
    }

    @Test func observationUnderAnotherAccountCancelsTheLocalWait() async throws {
        try await fixture { c in
            try await count(c, 0)
            try await count(c, 1)
            try await count(c, 2, account: "user:b", holds: ["GONE"], merged: false)
            #expect(try await count(c, 3).days[name("gone")] == 0)
        }
    }

    @Test func quietPassReusesRequestsAndDigests() async throws {
        try await fixture { c in
            let cache = LampSyncDigestCache()
            let holds: @MainActor @Sendable () -> Set<String> = { [] }
            @MainActor func gather(_ enabled: Bool) async throws -> LampSyncLibraryPass.Result {
                c.store.forgetAsked()
                return try await LampSyncLibraryPass(
                    library: c.library, store: c.store, source: c.source, preferenceSource: c.source,
                    workspace: c.root, defaults: c.defaults, defaultsDomain: c.suiteName,
                    deviceName: "Test", syncsWorkspaceFiles: true, workspaceAccount: enabled ? "user:a" : nil,
                    workspaceHolds: enabled ? holds : nil, digests: cache).run()
            }
            _ = try await gather(false)
            _ = try await gather(false)
            let before = cache.counts().read
            let baseline = try await gather(false)
            let requests = c.store.asked.sorted()
            let reads = cache.counts().read - before
            for first in [true, false] {
                let prior = cache.counts().read
                let counted = try await gather(true)
                let gate = try #require(counted.workspaceGate)
                #expect(gate.gaps.isEmpty && gate.alreadyChecked == !first)
                if first { #expect(gate.days[name("gone")] == 0) }
                #expect(c.store.asked.sorted() == requests)
                #expect(cache.counts().read - prior == reads)
                #expect(counted.manifest == baseline.manifest)
            }
        }
    }

    @Test func listedSpellingCannotHideLocalLedger() async throws {
        try await fixture { c in
            let folder = name("gone")
            let original = c.documentsRoot.appendingPathComponent(folder)
            try Data("bad".utf8).write(to: original.appendingPathComponent(".lamp/sync-files.json"))
            try fm.moveItem(at: original, to: c.documentsRoot.appendingPathComponent(folder.uppercased()))
            let path = "Workspaces/Writing/\(folder)/Context/a.pdf"
            let manifest = try LampSyncLibraryManifest().recordingWrite(path, revision: "1", replacing: nil, at: 1)
            let result = try await count(c, 0, manifest: manifest)
            if fm.fileExists(atPath: original.path) {
                #expect(result.gaps.contains(.folder(folder)) && result.days.isEmpty)
            } else {
                #expect(result.days[folder] == 0)
            }
        }
    }
}
#endif
