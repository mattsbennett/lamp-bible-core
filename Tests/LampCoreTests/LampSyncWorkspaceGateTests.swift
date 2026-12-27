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
            try await c.hasSyncedBefore()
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
        inUse: Set<String>? = [], asking: LampSyncWritingFiles.InUse? = nil, merged: Bool = true,
        manifest: LampSyncLibraryManifest = .init(), records: LampSyncFileRecords? = .init(),
        library: LampLibrary? = nil
    ) async throws -> Gate.Result {
        try await LampLibrary.$fixedMilliseconds.withValue(t * day) {
            try await (library ?? c.library).countWorkspaceDays(
                source: source ?? c.source, account: account, inUse: inUse, asking: asking ?? { inUse },
                ledgerMerged: merged, manifest: manifest, records: records, isAsListed: true)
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

    @Test func aDocumentSavedSinceTheDeletionEndsTheWait() async throws {
        try await fixture { c in
            #expect(try await count(c, 0).days == [name("gone"): 0])
            let folder = c.documentsRoot.appendingPathComponent(name("gone"))
            guard case .recorded(.awaitsItsWriting) = LampDocumentSaver.person(
                writingID: "gone", inLibraryAt: c.library.rootURL).record(folder, at: 95_000)
            else { Issue.record("waits for its writing"); return }
            let result = try await count(c, 1)
            #expect(result.days.isEmpty)
            #expect(result.owned == [name("gone")])
            // Someone put it back, and it was deleted again since.
            var later = LampPersonalDeletionLedger()
            later.recordDeletion(.devotional, "gone", at: 96_000)
            try await c.library.mergePersonalDeletionLedger(later)
            #expect(try await count(c, 2).days == [name("gone"): 0])
        }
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
            try await database(c).write {
                try $0.execute(sql: "UPDATE workspace_waits SET rule = 2; UPDATE workspace_gate_runs SET rule = 2")
            }
            let result = try await count(c, 1)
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
            let closed = try await count(c, 0, inUse: nil)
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
            let result = try await count(c, 1, inUse: ["BUSY", "가", "cafe\u{301}"])
            #expect(result.gaps.isEmpty && result.days.isEmpty)
            #expect(result.owned == Set([accent, jamo, "row", "busy", "old", "new"].map(name)))
        }
    }

    /// A copy can wait for a download after the documents have moved.
    @Test(arguments: [false, true]) func aWorkspaceStillToBeCopiedIsProtected(complete: Bool) async throws {
        try await fixture(["old", "new"]) { c in
            try await c.library.savePersonalDevotional(writing("new"))
            try await database(c).write {
                try $0.execute(sql: LampWorkspaceCopies.schema)
                try LampWorkspaceCopies.record($0, from: "old", to: "new")
                if complete { try $0.execute(sql: "UPDATE writing_workspace_copies SET complete = 1") }
            }
            let result = try await count(c, 1)
            #expect(result.gaps.isEmpty)
            #expect(result.owned == Set((complete ? ["new"] : ["old", "new"]).map(name)))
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
            try await install(c, id: "other")
            let path = try #require(c.library.installedDatabaseURL(moduleID: "study"))
            let db = try DatabaseQueue(path: path.path)
            try await db.write {
                try $0.execute(sql: """
                    UPDATE module_format SET module_id = 'other';
                    UPDATE devotional_entries SET id = 'gone';
                    """)
            }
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

    @Test func agreedArchiveAndReplacementDatabaseBothProtect() async throws {
        try await fixture(["gone", "older"]) { c in
            let file = c.root.appendingPathComponent("read-only.lamp")
            try LampPersonalFile.archive(kind: .devotional, moduleID: "study",
                                         schema: LampPersonalFile.metaSchema + LampPersonalWritingFile.schema) { db in
                try LampPersonalWritingFile.write([writing("gone", module: "study")], moduleID: "study", into: db)
                try db.execute(sql: "UPDATE module_meta SET is_editable = 0")
            }.write(to: file)
            _ = try await c.library.install(from: file)
            _ = try await c.pass()
            let archive = try #require(try await c.library.installedModuleFiles().first?.fileURL)
            let agreed = try Data(contentsOf: archive)
            // Leave the files as after just the first rename succeeded.
            try await install(c, id: "older")
            try agreed.write(to: archive)
            try await c.expectQuietPass()
            let manifest = try #require(c.lastResult?.manifest)
            var records = LampSyncFileRecords.load(fromLibraryAt: c.library.rootURL)
            // The passes here didn't say whose they were.
            records.sources[c.source]?.account = "user:a"
            try #require(c.record("Writing/study.lamp")?.effectiveRevision != nil)
            var result = Gate.Result()
            for t: Int64 in 0...31 {
                result = try await count(c, t, manifest: manifest, records: records)
            }
            #expect(result.gaps.isEmpty && result.owned == [name("gone"), name("older")])
            #expect(result.days.isEmpty && result.due.isEmpty)
        }
    }

    @Test func brokenWritingArchiveClosesUntilRepairedInPlace() async throws {
        try await fixture(["gone", "other"]) { c in
            try await install(c, id: "other")
            let archive = try #require(try await c.library.installedModuleFiles().first?.fileURL)
            try Data("bad".utf8).write(to: archive)
            let failed = try await count(c, 1)
            #expect(failed.gaps == [.archive(archive.lastPathComponent)] && failed.days.isEmpty)
            #expect(failed.owned == [name("other")])
            let directory = try LampFileIdentity(url: archive.deletingLastPathComponent())
            try LampPersonalWritingFile.archive([writing("GONE", module: "study")], moduleID: "study").write(to: archive)
            #expect(try LampFileIdentity(url: archive.deletingLastPathComponent()) == directory)
            let repaired = try await count(c, 1)
            #expect(repaired.gaps.isEmpty && repaired.owned == [name("gone"), name("other")])
        }
    }

    @Test func opensOnlyPairedWritingArchivesOnce() async throws {
        try await fixture { c in
            let file = c.root.appendingPathComponent("notes.lamp")
            try LampPersonalNotesFile.archive([], moduleID: "study-notes").write(to: file)
            _ = try await c.library.install(from: file)
            let notes = try #require(try await c.library.installedModuleFiles().first?.fileURL)
            for i in 1...3 { try await install(c, module: "study-\(i)", id: "other-\(i)") }
            try await confirmation(expectedCount: 3) { opened in
                try await Gate.$openingModule.withValue({ url in
                    if url.pathExtension == "lamp" {
                        #expect(url != notes)
                        opened()
                    }
                }) {
                    let first = try await count(c, 1)
                    let repeatCheck = try await count(c, 1)
                    #expect(first.days[name("gone")] == 0 && repeatCheck.alreadyChecked)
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
                try await Gate.$afterModules.withValue(adoption ? attempt : nil) {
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
        inUse: @escaping LampSyncWritingFiles.InUse = { [] }
    ) async throws -> LampSyncLibraryPass.Result {
        try await LampSyncLibraryPass(
            library: c.library, store: c.store, source: c.source, preferenceSource: c.source,
            workspace: c.root, defaults: c.defaults, defaultsDomain: c.suiteName,
            deviceName: "Test", syncsWorkspaceFiles: enabled, openWritings: inUse, workspaceAccount: account).run()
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

    @Test(arguments: [false, true]) func lostInstallCannotEarnThirtyOneDays(leavesDatabase: Bool) async throws {
        try await fixture { c in
            let publisher = try Client(sharing: c.store)
            defer { publisher.remove() }
            try await publisher.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await publisher.library.savePersonalDevotional(writing("GONE", module: "study"))
            _ = try await publisher.pass()
            let path = "Writing/study.lamp"
            #expect(try await c.pass(account: "user:a").contains(path))
            let installed = try #require(try await pass(c).workspaceGate)
            #expect(installed.gaps.isEmpty && installed.owned == [name("gone")])
            #expect(try await c.library.editableModule(id: "study") == nil)
            let db = try #require(c.library.installedDatabaseURL(moduleID: "study"))
            let archive = db.deletingPathExtension().lastPathComponent + ".lamp"
            // A hand install that fails before its archive is in place leaves only its database.
            if leavesDatabase { try await install(c, id: "older") } else { try fm.removeItem(at: db) }
            try fm.removeItem(at: c.library.rootURL.appendingPathComponent("Modules/" + archive))
            let revision = try #require(c.record(path)?.effectiveRevision)
            for t: Int64 in 101...132 {
                c.store.beforeDownload(path) { throw CocoaError(.fileReadUnknown) }
                let run = try await LampLibrary.$fixedMilliseconds.withValue(t * day) { try await pass(c) }
                let gate = try #require(run.workspaceGate)
                #expect(run.outcome.failures.contains { $0.contains(path) })
                #expect(c.record(path)?.effectiveRevision == revision)
                #expect(gate.gaps == [.missingModule(path)] && gate.days.isEmpty && gate.due.isEmpty)
            }
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func exactPathsForAllThreeCopies() async throws {
        let composed = "caf\u{e9}"
        let other = "cafe\u{301}"
        try await fixture { c in
            try await install(c, module: composed, id: "other")
            try await c.library.createEditableModule(kind: .devotional, name: "Book", id: "book-" + composed, renamedAt: 1)
            try await c.library.createEditableModule(kind: .notes, name: "Notes", id: "study", renamedAt: 1)
            var t: Int64 = 0
            for (id, present) in [(composed, true), (other, false), ("book-" + composed, true),
                                   ("book-" + other, false), ("writing", true), ("Writing", false), ("study", false)] {
                let path = "Writing/\(id).lamp"
                let manifest = try LampSyncLibraryManifest().recordingWrite(path, revision: "v", replacing: nil, at: 1)
                var records = LampSyncFileRecords()
                records.recordInstall(path, in: c.source, revision: "v", digest: "d")
                records.sources[c.source]?.account = "user:a"
                let gate = try await count(c, t, manifest: manifest, records: records)
                #expect(gate.gaps == (present ? [] : [.missingModule(path)]))
                #expect(gate.days[name("gone")] == (present ? t / 2 : (t - 1) / 2))
                t += 1
            }
        }
    }

    /// Two accounts can share an address, and one's record of a writing module
    /// can happen to name the other's revision of it.
    @Test func onlyThisAccountsRecordsAgreeOnAWritingModule() async throws {
        try await fixture { c in
            let path = "Writing/writing.lamp"
            let manifest = try LampSyncLibraryManifest().recordingWrite(path, revision: "v", replacing: nil, at: 1)
            var records = LampSyncFileRecords()
            records.recordInstall(path, in: c.source, revision: "v", digest: "d")
            for (t, isTheirs) in [(Int64(0), true), (1, false)] {
                records.sources[c.source]?.account = isTheirs ? "user:b" : "user:a"
                let gate = try await count(c, t, manifest: manifest, records: records)
                #expect(gate.gaps == (isTheirs ? [.revision(path)] : []))
            }
            records.sources[c.source]?.filesOfAnother = [path]
            #expect(try await count(c, 2, manifest: manifest, records: records).gaps == [.revision(path)])
        }
    }

    private func waitCount(_ c: Client) async throws -> Int {
        try await database(c).read { try Int.fetchOne($0, sql: "SELECT count(*) FROM workspace_waits")! }
    }

    @Test func passNeedsEditorSnapshot() async throws {
        try await fixture { c in
            _ = try await c.pass(account: "user:a")
            let missing = try #require(try await pass(c, inUse: { nil }).workspaceGate)
            #expect(missing.gaps == [.holds] && missing.days.isEmpty)
            #expect(try await waitCount(c) == 0)
            let retry = try #require(try await pass(c).workspaceGate)
            #expect(retry.gaps.isEmpty && retry.days[name("gone")] == 0)
        }
    }

    @Test func aWritingInUseHasNoDays() async throws {
        try await fixture { c in
            _ = try await c.pass(account: "user:a")
            let gate = try #require(try await pass(c, inUse: { ["gone"] }).workspaceGate)
            #expect(gate.gaps.isEmpty && gate.owned == [name("gone")] && gate.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func passNeedsAppliedDeletions() async throws {
        try await fixture { c in
            try LampSyncFileRecords().save(toLibraryAt: c.library.rootURL)
            try await c.store.seed(.init())
            let gate = try #require(try await pass(c).workspaceGate)
            #expect(gate.gaps == [.noDeletionsYet] && gate.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func firstPassCanSupplyBothRecordsButCannotCount() async throws {
        try await fixture { c in
            let first = try #require(try await pass(c).workspaceGate)
            #expect(first.gaps == [.noDeletionsYet, .noRecordsYet])
            #expect(first.days.isEmpty && first.due.isEmpty)
            #expect(try await waitCount(c) == 0)
            let next = try #require(try await pass(c).workspaceGate)
            #expect(next.gaps.isEmpty && !next.alreadyChecked && next.days[name("gone")] == 0)
        }
    }

    @Test func missingFileRecordsAlonePreventCounting() async throws {
        try await fixture { c in
            try await c.store.seed(.init(personalDeletions: try LampPersonalDeletionLedger().encoded()))
            let first = try #require(try await pass(c).workspaceGate)
            #expect(first.gaps == [.noRecordsYet] && first.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func damagedInputsAreNotFirstUse() async throws {
        try await fixture { c in
            let bad = Data("broken".utf8)
            try bad.write(to: LampSyncFileRecords.url(inLibraryAt: c.library.rootURL))
            try await c.store.seed(.init(personalDeletions: bad))
            let first = try #require(try await pass(c).workspaceGate)
            #expect(first.gaps == [.deletions, .records] && first.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func unreadableRecordsClose() async throws {
        try await fixture { c in
            let gate = try await count(c, 1, records: nil)
            #expect(gate.gaps == [.records] && gate.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func proofNeedsMerge() async throws {
        try await fixture { c in
            let gate = try await count(c, 1, merged: false)
            #expect(gate.gaps == [.deletions] && gate.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func preEpochCannotStartAWait() async throws {
        try await fixture { c in
            let gate = try await count(c, -1)
            #expect(gate.gaps == [.clock] && gate.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func unreadableDatabaseCloses() async throws {
        try await fixture { c in
            try Data("bad".utf8).write(to: c.library.rootURL.appendingPathComponent("Databases/bad.sqlite"))
            let gate = try await count(c, 1)
            #expect(gate.gaps == [.database("bad.sqlite")] && gate.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func missingEntriesTableCloses() async throws {
        try await fixture { c in
            try await install(c, id: "other")
            let url = try #require(c.library.installedDatabaseURL(moduleID: "study"))
            let db = try DatabaseQueue(path: url.path)
            try await db.write { try $0.execute(sql: "DROP TABLE devotional_entries") }
            try db.close()
            let gate = try await count(c, 1)
            #expect(gate.gaps == [.database(url.lastPathComponent)] && gate.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    private func unreadableRows(_ c: Client, table: String, gap: Gate.Gap) async throws {
        let queue = try database(c)
        let gate = try await Gate.$beforeReading.withValue({
            do {
                try queue.write { try $0.execute(sql: "DROP TABLE " + table) }
            } catch { Issue.record(error) }
        }) {
            try await count(c, 1)
        }
        #expect(gate.gaps == [gap] && gate.days.isEmpty)
        #expect(try await waitCount(c) == 0)
    }

    @Test func unreadableLocalLedgerCloses() async throws {
        try await fixture { try await unreadableRows($0, table: "personal_sync_ledger", gap: .localLedger) }
    }

    @Test func unreadableWritingRowsClose() async throws {
        try await fixture { try await unreadableRows($0, table: "personal_devotionals", gap: .writings) }
    }

    @Test func unreadableMovesClose() async throws {
        try await fixture { try await unreadableRows($0, table: "writing_file_moves", gap: .moves) }
    }

    @Test func unreadableWorkspacesClose() async throws {
        try await fixture { c in
            let path = "Workspaces/Writing/\(name("gone"))/Context/a.pdf"
            let manifest = try LampSyncLibraryManifest().recordingWrite(path, revision: "v", replacing: nil, at: 1)
            let elsewhere = c.root.appendingPathComponent("elsewhere")
            try fm.moveItem(at: c.documentsRoot, to: elsewhere)
            try fm.createSymbolicLink(at: c.documentsRoot, withDestinationURL: elsewhere)
            let gate = try await count(c, 1, manifest: manifest)
            #expect(gate.gaps.contains(.workspaces) && gate.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func unsupportedLockCloses() async throws {
        try await fixture { c in
            let gate = try await Gate.$didLock.withValue({ $0.unlock() }) { try await count(c, 1) }
            #expect(gate.gaps == [.lock] && gate.days.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func changedPairUnderAnotherAccountClears() async throws {
        try await fixture { c in
            try await count(c, 0)
            try await count(c, 1)
            let queue = try database(c)
            try await queue.write { try $0.execute(sql: "UPDATE personal_sync_ledger SET deleted_at = 91") }
            try await count(c, 2, account: "user:b")
            // Restore the old pair so the next run cannot discover the change on its own.
            try await queue.write { try $0.execute(sql: "UPDATE personal_sync_ledger SET deleted_at = 90000") }
            #expect(try await count(c, 3).days[name("gone")] == 0)
        }
    }

    @Test func closedAttemptRechecksOwnersAndInPlaceRepair() async throws {
        try await fixture { c in
            try await install(c, id: "other")
            try await count(c, 0)
            let url = c.library.rootURL.appendingPathComponent("Databases/bad.sqlite")
            try Data("bad".utf8).write(to: url)
            let closed = try await count(c, 1)
            #expect(closed.gaps == [.database("bad.sqlite")] && closed.days[name("gone")] == 0)
            let trusted = LampSyncIdentityTrust.trustsIdentity(ofVolumeAt: url)
            try await Gate.$openingModule.withValue({ _ in
                if trusted { Issue.record("Repeated the failed walk") }
            }) {
                let again = try await count(c, 1)
                #expect(again.gaps == closed.gaps && again.days == closed.days)
                let owned = try await count(c, 1, inUse: ["gone"])
                #expect(owned.owned == [name("gone")] && owned.days.isEmpty)
                #expect(try await waitCount(c) == 0)
            }
            let good = try #require(c.library.installedDatabaseURL(moduleID: "study"))
            try Data(contentsOf: good).write(to: url)
            let repaired = try await count(c, 1)
            #expect(repaired.gaps.isEmpty && repaired.days[name("gone")] == 0)
        }
    }

    @Test func closedDayRetriesNewInstallsAndArchives() async throws {
        try await fixture { c in
            try await count(c, 0)
            let bad = c.library.rootURL.appendingPathComponent("Databases/bad.sqlite")
            try Data("bad".utf8).write(to: bad)
            try await count(c, 1)
            try await install(c)
            let owner = try await count(c, 1)
            #expect(owner.owned == [name("gone")] && owner.days.isEmpty)
            #expect(try await waitCount(c) == 0)
            try fm.removeItem(at: bad)
            let name = String(repeating: "a", count: 64) + ".lamp"
            let archive = c.library.rootURL.appendingPathComponent("Modules/" + name)
            try Data().write(to: archive)
            #expect(try await count(c, 1).gaps == [.archive(name)])
            try fm.removeItem(at: archive)
            #expect(try await count(c, 1).gaps.isEmpty)
        }
    }

    @Test func closedDayExpiresAndInputRepairWalksAgain() async throws {
        try await fixture { c in
            try await install(c, id: "other")
            try await count(c, 1, merged: false)
            try await confirmation(expectedCount: 4) { opened in
                try await Gate.$openingModule.withValue({ _ in opened() }) {
                    let next = try await count(c, 2, merged: false)
                    #expect(next.gaps == [.deletions] && next.days.isEmpty)
                    let retry = try await count(c, 2)
                    #expect(retry.gaps.isEmpty && retry.days[name("gone")] == 0)
                }
            }
        }
    }

    @Test func newWaitNeedsFreshReadsEvenWithTheSameGap() async throws {
        try await fixture(["gone", "bad"]) { c in
            try await install(c, id: "other")
            let ledger = c.documentsRoot.appendingPathComponent(name("bad") + "/.lamp/sync-files.json")
            try Data("bad".utf8).write(to: ledger)
            let first = try await count(c, 1, inUse: ["gone"])
            #expect(first.gaps == [.folder(name("bad"))] && first.days.isEmpty)
            try await confirmation { walked in
                try await Gate.$afterModules.withValue({ walked() }) {
                    let next = try await count(c, 1)
                    #expect(next.gaps == first.gaps && next.days[name("gone")] == 0)
                }
            }
        }
    }

    @Test func repairedGapNeedsFreshReadsEvenWithoutWaits() async throws {
        try await fixture { c in
            try await install(c)
            #expect(try await count(c, 1, merged: false).gaps == [.deletions])
            try await confirmation { walked in
                try await Gate.$afterModules.withValue({ walked() }) {
                    let next = try await count(c, 1)
                    #expect(next.gaps.isEmpty && next.owned == [name("gone")])
                }
            }
        }
    }

    @Test func walOnlyChangeRevealsOwnerOnClosedRetry() async throws {
        try await fixture { c in
            try await install(c, id: "other")
            let url = try #require(c.library.installedDatabaseURL(moduleID: "study"))
            let writer = try DatabaseQueue(path: url.path)
            try await writer.writeWithoutTransaction {
                try $0.execute(sql: "PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0; PRAGMA wal_checkpoint(TRUNCATE)")
            }
            try await count(c, 0)
            let first = try await count(c, 1, merged: false)
            #expect(first.days[name("gone")] == 0)
            let main = try LampFileIdentity(url: url)
            try await writer.write { try $0.execute(sql: "UPDATE devotional_entries SET id = 'gone'") }
            #expect(try LampFileIdentity(url: url) == main)
            let next = try await count(c, 1, merged: false)
            #expect(next.owned == [name("gone")] && next.days.isEmpty)
            #expect(try await waitCount(c) == 0)
            try writer.close()
        }
    }

    @Test func moduleWalkLeavesUserWriterFree() async throws {
        try await fixture { c in
            try await install(c, id: "other")
            let queue = try database(c)
            try await confirmation(expectedCount: 2) { opened in
                try await Gate.$openingModule.withValue({ _ in
                    opened()
                    do {
                        try queue.write { db in
                            try db.execute(sql: "INSERT OR IGNORE INTO writing_file_moves (old_id, new_id) VALUES ('gone', 'new')")
                        }
                    } catch { Issue.record(error) }
                }) {
                    let result = try await count(c, 0)
                    #expect(result.owned == [name("gone")] && result.days.isEmpty)
                }
            }
        }
    }

    @Test func installedOnlyOwnerNeedsNoDeletionRow() async throws {
        try await fixture([]) { c in
            try await install(c)
            try fm.createDirectory(at: c.documentsRoot.appendingPathComponent(name("gone")), withIntermediateDirectories: true)
            let result = try await count(c, 0)
            #expect(result.gaps.isEmpty && result.owned == [name("gone")] && result.days.isEmpty)
        }
    }

    @Test func unrecordedFolderAllowsCompletionButNeverCounts() async throws {
        try await fixture(["gone", "waiting"]) { c in
            try await count(c, 0)
            try fm.removeItem(at: c.documentsRoot.appendingPathComponent(name("gone")))
            let stray = name("stray")
            try fm.createDirectory(at: c.documentsRoot.appendingPathComponent(stray), withIntermediateDirectories: true)
            let closed = try await count(c, 1, merged: false)
            #expect(closed.gaps == [.deletions, .unrecorded(stray)])
            #expect(try await waitCount(c) == 2)
            let checked = try await count(c, 1)
            #expect(checked.gaps == [.unrecorded(stray)] && checked.days == [name("waiting"): 1])
            #expect(try await waitCount(c) == 1)
            await confirmation { logged in
                checked.logTotals { level, _, _ in
                    logged()
                    #expect(level == .notice)
                }
            }
            let again = try await count(c, 1)
            #expect(again.alreadyChecked && again.days == checked.days)
        }
    }

    @Test func waitEndsOnlyAfterBothFoldersDisappear() async throws {
        try await fixture { c in
            try await count(c, 0)
            try fm.removeItem(at: c.documentsRoot.appendingPathComponent(name("gone")))
            let path = "Workspaces/Writing/\(name("gone"))/Context/a.pdf"
            let manifest = try LampSyncLibraryManifest().recordingWrite(path, revision: "v", replacing: nil, at: 1)
            #expect(try await count(c, 1, manifest: manifest).days[name("gone")] == 1)
            // Another account's manifest cannot establish absence here.
            try await count(c, 2, account: "user:b")
            #expect(try await waitCount(c) == 1)
            try await count(c, 2, merged: false)
            #expect(try await waitCount(c) == 1)
            let result = try await count(c, 2)
            #expect(result.days.isEmpty && result.gaps.isEmpty)
            #expect(try await waitCount(c) == 0)
        }
    }

    @Test func sameDayRestoresOnlyThisScope() async throws {
        try await fixture { c in
            try await install(c, id: "other")
            for t: Int64 in 0...31 { try await count(c, t) }
            try await count(c, 31, account: "user:b")
            try await count(c, 31, source: "other")
            let db = try database(c)
            let before = try await db.read { try Int.fetchOne($0, sql: "PRAGMA data_version") }
            try await Gate.$openingModule.withValue({ _ in Issue.record("Repeated a completed walk") }) {
                let due = try await count(c, 31, inUse: ["gone"], library: LampLibrary(rootURL: c.library.rootURL))
                #expect(due.alreadyChecked && due.days == [name("gone"): 31] && due.due == [name("gone")])
                let other = try await count(c, 31, account: "user:b")
                #expect(other.alreadyChecked && other.days == [name("gone"): 0] && other.due.isEmpty)
            }
            let after = try await db.read { try Int.fetchOne($0, sql: "PRAGMA data_version") }
            #expect(before == after)
        }
    }

    @Test func cancellationRollsBackAndRetriesToday() async throws {
        try await fixture { c in
            let task = Task {
                try await Gate.$beforeCommit.withValue({
                    withUnsafeCurrentTask { $0?.cancel() }
                }) { try await count(c, 1) }
            }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(try await waitCount(c) == 0)
            let retry = try await count(c, 1)
            #expect(!retry.alreadyChecked && retry.days[name("gone")] == 0)
        }
    }

    @Test func absentMetadataIsEmptyButLinksAndFilesClose() async throws {
        try await fixture { c in
            let folder = c.documentsRoot.appendingPathComponent(name("gone"))
            let metadata = folder.appendingPathComponent(".lamp")
            let ledger = metadata.appendingPathComponent("sync-files.json")
            let elsewhere = c.root.appendingPathComponent("elsewhere")
            try fm.moveItem(at: ledger, to: elsewhere)
            #expect(try await count(c, 0).days[name("gone")] == 0)
            try fm.createSymbolicLink(at: ledger, withDestinationURL: elsewhere)
            let linked = try await count(c, 1)
            #expect(linked.gaps == [.folder(name("gone"))] && linked.days[name("gone")] == 0)
            try fm.removeItem(at: metadata)
            #expect(try await count(c, 1).days[name("gone")] == 1)
            try Data().write(to: metadata)
            let file = try await count(c, 2)
            #expect(file.gaps == [.folder(name("gone"))] && file.days[name("gone")] == 1)
            try fm.removeItem(at: metadata)
            try fm.createSymbolicLink(at: metadata, withDestinationURL: c.root)
            let directory = try await count(c, 2)
            #expect(directory.gaps == [.folder(name("gone"))] && directory.days[name("gone")] == 1)
        }
    }

    @Test func unavailableHoldsAtReadCloseThePass() async throws {
        try await fixture { c in
            let result = try await pass(c, inUse: { nil })
            let gate = try #require(result.workspaceGate)
            #expect(gate.gaps.contains(.holds) && gate.days.isEmpty)
        }
    }

    @Test func disabledPassDoesNoWork() async throws {
        try await fixture { c in
            _ = try await c.pass(syncsWorkspaceFiles: true)
            let phone = try await pass(c, enabled: false)
            #expect(phone.workspaceGate == nil)
            let rows = try await database(c).read {
                try Int.fetchOne($0, sql: "SELECT (SELECT count(*) FROM workspace_waits) + (SELECT count(*) FROM workspace_gate_runs)")
            }
            #expect(rows == 0)
            let missing = try await pass(c, account: nil)
            #expect(missing.workspaceGate?.gaps == [.account])
        }
    }

    @Test func missingEvidenceAndLinksClose() async throws {
        try await fixture { c in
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
            let unreadable = try await count(c, 1)
            #expect(unreadable.gaps == [.folder(name("gone"))] && unreadable.days.isEmpty)
            try fm.removeItem(at: ledger)
            #expect(try await count(c, 2).days[name("gone")] == 0)
        }
    }

    @Test func onlyMatchingRevisionAtExactPathCounts() async throws {
        try await fixture([]) { c in
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "gone", at: 1)
            try await c.library.mergePersonalDeletionLedger(ledger)
            try await install(c, id: "other")
            let module = "Writing/study.lamp"
            let path = "Workspaces/Writing/\(name("gone"))/Context/a.pdf"
            let manifest = try LampSyncLibraryManifest()
                .recordingWrite(module, revision: "\"2\"", replacing: nil, at: 1)
                .recordingWrite(path, revision: "v", replacing: nil, at: 1)
            var records = LampSyncFileRecords()
            records.recordInstall(module, in: c.source, revision: "1", digest: "2")
            records.sources[c.source]?.account = "user:a"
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
            try await c.library.beganPass(at: c.source, account: marker)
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
            try await count(c, 2, account: "user:b", inUse: ["GONE"], merged: false)
            #expect(try await count(c, 3).days[name("gone")] == 0)
        }
    }

    /// What an older build counted, and goes on writing where both are used.
    @Test func aTableFromAnOlderBuildIsGivenWhatItLacks() async throws {
        try await fixture(["here", "away"]) { c in
            try await Gate.trustingFiles {
                let manifest = try LampSyncLibraryManifest().recordingWrite(
                    "Workspaces/Writing/\(name("away"))/Context/a.pdf", revision: "v", replacing: nil, at: 1)
                try await count(c, 0, manifest: manifest)
                try fm.removeItem(at: c.documentsRoot.appendingPathComponent(name("away")))
                try await c.library.beganPass(at: "second", account: "user:a")
                try await count(c, 1, manifest: manifest)
                let queue = try database(c)
                let lacks = [("workspace_waits", "folder_inode"), ("workspace_waits", "trash_day"),
                             ("workspace_servers", "ahead_day"), ("workspace_gate_runs", "asked_day")]
                try await queue.write { db in
                    for (table, column) in lacks {
                        try db.execute(sql: "ALTER TABLE \(table) DROP COLUMN \(column)")
                    }
                    try db.execute(sql: "UPDATE workspace_waits SET days = 30, last_day = 39")
                }
                let library = LampLibrary(rootURL: c.library.rootURL)
                // It can't say which folder it counted, so the one here starts over.
                let next = try await count(c, 40, manifest: manifest, library: library)
                #expect(next.days == [name("here"): 0, name("away"): 31])
                for (table, column) in lacks {
                    #expect(try await queue.read { try $0.columns(in: table).contains { $0.name == column } }, "\(table) \(column)")
                }
                #expect(try await idleDays(c)["second user:a"] == 1)
                #expect(try await count(c, 41, manifest: manifest, library: library).days[name("here")] == 1)
            }
        }
    }

    // MARK: - Another server's wait

    enum FolderThen: CaseIterable { case stays, goes, isPutBack, isAnother }

    /// A pass here can be the only one to see that the folder went.
    @Test(arguments: FolderThen.allCases) func anotherServersWaitIsForTheFolderItCounted(then: FolderThen) async throws {
        try await deletedAtTwoServers { c in
            try await Gate.trustingFiles {
                let folder = c.documentsRoot.appendingPathComponent(name("gone")), aside = c.root.appendingPathComponent("Aside")
                try await count(c, 0, source: "second")
                try await count(c, 1, source: "second")
                try await count(c, 1)
                if then != .stays { try fm.moveItem(at: folder, to: aside) }
                if then == .isAnother { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
                if then == .isPutBack {
                    try await count(c, 2)
                    try fm.moveItem(at: aside, to: folder)
                }
                try await count(c, 3)
                let days = try await database(c).read {
                    try Int64.fetchOne($0, sql: "SELECT days FROM workspace_waits WHERE source = 'second'")
                }
                #expect(days == ([.stays, .goes].contains(then) ? 1 : nil))
            }
        }
    }

    /// As a pass at that server leaves the ledger.
    private func turn(_ c: Client, to source: String) async throws {
        try await LampLibrary.$syncingAt.withValue(.init(source: source, account: "user:a")) {
            try await c.library.takeDeletionLedger(.init())
        }
    }

    @Test func aDeletionSetAsideAtAnotherServerKeepsItsDaysHere() async throws {
        try await fixture { c in
            for t: Int64 in 0...3 {
                try await turn(c, to: c.source)
                #expect(try await count(c, 2 * t).days == [name("gone"): t])
                // Not met, so the deletion isn't its own.
                try await turn(c, to: "second")
                #expect(try await count(c, 2 * t, source: "second").days.isEmpty)
                #expect(try await count(c, 2 * t + 1, source: "second").days.isEmpty)
                #expect(try await waitCount(c) == 1)
                // Asking after the other server's leaves the ledger at this one.
                #expect(try await c.library.personalDeletionLedger().isDeleted(.devotional, "gone", itemModified: nil) == false)
            }
        }
    }

    /// One server had My Writing when this device's copies went, and not the
    /// module. A wait there for a writing of the module is for no deletion it
    /// knows, though the same one is in force at the other.
    @Test func anotherServersWaitGoesByTheWritingsCollection() async throws {
        try await fixture([]) { c in
            let study = try LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: "study")
            try await c.library.meetServer(source: "second", account: "user:a", apart: [study])
            try await c.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            for (id, module) in [("mine", LampPersonalModule.writing.id), ("lesson", "study")] {
                try await c.library.savePersonalDevotional(writing(id, module: module))
                if module == "study" { _ = try await c.library.deleteEditableModuleWriting(moduleID: module, id: id) }
                else { _ = try await c.library.deletePersonalDevotional(id: id) }
                try fm.createDirectory(
                    at: c.documentsRoot.appendingPathComponent(name(id)), withIntermediateDirectories: true
                )
            }
            // Before any pass has turned the ledger, it reads as everyone's.
            #expect(try await count(c, 0, source: "second").days.count == 2)
            try await turn(c, to: c.source)
            #expect(try await count(c, 0).days.count == 2)
            let there = try await database(c).read {
                try String.fetchAll($0, sql: "SELECT id FROM workspace_waits WHERE source = 'second'")
            }
            #expect(there == ["mine"])
        }
    }

    /// A folder is named by its writing's ID, shortened, and a hash. Those of
    /// these two are the same, and the wait was for one.
    @Test func anotherServersWaitEndsWhereItsFolderHasTwoWritings() async throws {
        let shared = "two-writings-whose-ids-make-one-folder-name-here"
        let id = shared + "gBrLKFf_YeG", twin = shared + "FUZNsJS_9LC"
        try #require(name(id) == name(twin))
        try await fixture([id]) { c in
            try await turn(c, to: c.source)
            #expect(try await count(c, 0).days == [name(id): 0])
            let own = try await c.library.personalDeletionLedger()
            try #require(own.entries(of: .devotional).count == 1)
            // The wait's own entry is the later read, and still matches it.
            let db = try database(c)
            try await db.write { try $0.execute(sql: "DELETE FROM personal_sync_ledger") }
            var other = LampPersonalDeletionLedger()
            other.recordDeletion(.devotional, twin, at: 90_000)
            for ledger in [other, own] { try await c.library.mergePersonalDeletionLedger(ledger) }
            let read = try await db.read { try String.fetchAll($0, sql: "SELECT item_key FROM personal_sync_ledger") }
            try #require(read == [twin, id])
            try await count(c, 1, source: "second")
            let waits = try await db.read { try String.fetchAll($0, sql: "SELECT source FROM workspace_waits") }
            #expect(!waits.contains(c.source))
        }
    }

    /// What can't be read says nothing against a wait.
    @Test func anotherServersWaitStaysWhereItsDeletionsCannotBeRead() async throws {
        try await fixture { c in
            try await turn(c, to: c.source)
            #expect(try await count(c, 0).days == [name("gone"): 0])
            try await turn(c, to: "second")
            let queue = try database(c)
            try await Gate.$beforeReading.withValue({
                do { try queue.write { try $0.execute(sql: "DROP TABLE sync_deletions_set_aside") } }
                catch { Issue.record(error) }
            }) { _ = try await count(c, 1, source: "second") }
            let waits = try await queue.read { try String.fetchAll($0, sql: "SELECT source FROM workspace_waits") }
            #expect(waits == [c.source])
        }
    }

    /// The document was saved after one deletion and before the next. Away
    /// from the server that has the next, only the save is known.
    @Test func aSaveOutrankedByTheDeletionThereLeavesTheWait() async throws {
        try await fixture { c in
            let folder = c.documentsRoot.appendingPathComponent(name("gone"))
            guard case .recorded(.awaitsItsWriting) = LampDocumentSaver.person(
                writingID: "gone", inLibraryAt: c.library.rootURL).record(folder, at: 95_000)
            else { Issue.record("waits for its writing"); return }
            var later = LampPersonalDeletionLedger()
            later.recordDeletion(.devotional, "gone", at: 96_000)
            try await c.library.mergePersonalDeletionLedger(later)
            try await turn(c, to: c.source)
            #expect(try await count(c, 0).days == [name("gone"): 0])
            try await turn(c, to: "second")
            #expect(try await count(c, 1, source: "second").owned == [name("gone")])
            try await turn(c, to: c.source)
            #expect(try await count(c, 2).days == [name("gone"): 1])
            // Saved again while away, the document waits for its writing there too.
            try await turn(c, to: "second")
            guard case .recorded(.awaitsItsWriting) = LampDocumentSaver.person(
                writingID: "gone", inLibraryAt: c.library.rootURL).record(folder, at: 97_000)
            else { Issue.record("waits for its writing"); return }
            #expect(try await waitCount(c) == 1)
            try await count(c, 2, source: "second")
            #expect(try await waitCount(c) == 0)
        }
    }

    // MARK: - Which folders could go

    /// One more counted day ends every wait at the server.
    private func nearlyDue(_ c: Client, at source: String? = nil, before t: Int64) async throws {
        try await database(c).write {
            try $0.execute(sql: "UPDATE workspace_waits SET days = 30, last_day = ? WHERE source = ?",
                           arguments: [t - 1, source ?? c.source])
        }
    }

    private final class Began: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var yet: Bool { lock.withLock { value } }
        func now() { lock.withLock { value = true } }
    }

    /// An editor can open on the writing while the check waits for the lock,
    /// or while it reads the modules.
    @Test(arguments: [false, true]) func aFolderPutToUseBeforeTheCheckReadsTheRowsIsNotReady(duringTheWalk: Bool) async throws {
        try await fixture { c in
            _ = try await pass(c)
            _ = try await pass(c)
            try await nearlyDue(c, before: 131)
            let opened = Began()
            let uses: LampSyncWritingFiles.InUse = { opened.yet ? ["gone"] : [] }
            let result = try await LampLibrary.$fixedMilliseconds.withValue(131 * day) {
                if duringTheWalk {
                    return try await Gate.$afterModules.withValue({ opened.now() }) { try await self.pass(c, inUse: uses) }
                }
                return try await Gate.$didLock.withValue({ _ in opened.now() }) { try await self.pass(c, inUse: uses) }
            }
            let gate = try #require(result.workspaceGate)
            #expect(opened.yet && gate.gaps.isEmpty && !gate.alreadyChecked)
            #expect(gate.ready.isEmpty && gate.due.isEmpty)
            #expect(gate.owned == [name("gone")])
        }
    }

    @Test func onlyTheCheckThatMarksTheDayNamesAReadyFolder() async throws {
        try await fixture { c in
            try await count(c, 0)
            try await nearlyDue(c, before: 40)
            let bad = c.library.rootURL.appendingPathComponent("Databases/bad.sqlite")
            try fm.createDirectory(at: bad.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("bad".utf8).write(to: bad)
            // The second goes by the modules as the first read them.
            for _ in 1...2 {
                let closed = try await count(c, 40)
                #expect(closed.gaps == [.database("bad.sqlite")] && closed.ready.isEmpty)
            }
            try fm.removeItem(at: bad)
            let counted = try await count(c, 40)
            #expect(counted.ready == [name("gone")] && counted.days == [name("gone"): 31])
            let again = try await count(c, 40)
            #expect(again.alreadyChecked && again.due == [name("gone")] && again.ready.isEmpty)
            #expect(try await count(c, 41).ready == [name("gone")])
        }
    }

    @Test func oneUnreadableFolderLeavesNoFolderReady() async throws {
        try await fixture(["gone", "bad"]) { c in
            try await count(c, 0)
            try await nearlyDue(c, before: 40)
            let ledger = c.documentsRoot.appendingPathComponent(name("bad") + "/.lamp/sync-files.json")
            try Data("bad".utf8).write(to: ledger)
            let closed = try await count(c, 40)
            #expect(closed.gaps == [.folder(name("bad"))])
            #expect(closed.due == [name("gone")] && closed.ready.isEmpty)
            try Data("{}".utf8).write(to: ledger)
            #expect(try await count(c, 40).ready == [name("gone"), name("bad")])
        }
    }

    /// Both servers had the writing when it was deleted.
    private func deletedAtTwoServers(body: (Client) async throws -> Void) async throws {
        try await fixture([]) { c in
            try await c.library.meetServer(source: "second", account: "user:a", apart: [])
            try await c.library.savePersonalDevotional(writing("gone"))
            _ = try await c.library.deletePersonalDevotional(id: "gone")
            try fm.createDirectory(at: c.documentsRoot.appendingPathComponent(name("gone")), withIntermediateDirectories: true)
            try await body(c)
        }
    }

    enum Elsewhere: CaseIterable {
        case counting, thirtyDaysBehind, knownOnlyByAWait, knownOnlyByItsFiles, ownedThere, lostRecords, anotherAccountHere
        case recordsOfAnotherAccount, recordsOfTwoAccounts, recordsOfNobodyYet, aFileOfAnotherAccount
        case done, leftBehind, noFileOfTheFolder

        var holds: Bool {
            switch self {
            case .done, .leftBehind, .noFileOfTheFolder: false
            default: true
            }
        }
    }

    /// A server left behind gets no more passes, so its days would never be over.
    @Test(arguments: Elsewhere.allCases)
    func aFolderWaitsForTheOtherServersInUse(elsewhere: Elsewhere) async throws {
        try await deletedAtTwoServers { c in
            func path(_ folder: String) -> String { "Workspaces/Writing/\(folder)/Context/a.pdf" }
            let there = elsewhere == .anotherAccountHere
                ? Gate.Server(source: c.source, account: "user:b")
                : .init(source: "second", account: elsewhere == .knownOnlyByItsFiles ? "" : "user:a")
            var records = LampSyncFileRecords()
            records.recordUpload(path("other"), in: c.source, digest: "d", revision: "1")
            if elsewhere != .lostRecords, there.source != c.source {
                let hasNone: Set<Elsewhere> = [
                    .noFileOfTheFolder, .recordsOfAnotherAccount, .recordsOfTwoAccounts, .recordsOfNobodyYet, .aFileOfAnotherAccount]
                records.recordUpload(path(hasNone.contains(elsewhere) ? "other" : name("gone")),
                                     in: there.source, digest: "d", revision: "1")
                if elsewhere != .knownOnlyByItsFiles { records.sources[there.source]?.account = "user:a" }
                switch elsewhere {
                case .recordsOfAnotherAccount: records.sources[there.source]?.account = "user:c"
                case .recordsOfTwoAccounts: records.sources[there.source]?.isBetweenAccounts = true
                case .recordsOfNobodyYet: records.sources[there.source]?.isBegun = true
                case .aFileOfAnotherAccount: records.sources[there.source]?.filesOfAnother = [path("other")]
                default: break
                }
            }
            try await count(c, 0)
            try await count(c, 90, account: there.account, source: there.source,
                            inUse: elsewhere == .ownedThere ? ["gone"] : [])
            if elsewhere == .ownedThere { try await count(c, 91) }
            if [.thirtyDaysBehind, .leftBehind].contains(elsewhere) {
                try await c.library.beganPass(at: there.source, account: there.account)
                try await database(c).write {
                    // Today's is still to be added.
                    try $0.execute(sql: "UPDATE workspace_servers SET idle_days = ?, last_day = 99 WHERE source = 'second'",
                                   arguments: [elsewhere == .leftBehind ? 31 : 30])
                }
            }
            // As a build from before servers were noted leaves it.
            if [.knownOnlyByAWait, .knownOnlyByItsFiles].contains(elsewhere) {
                try await database(c).write {
                    try $0.execute(sql: "DELETE FROM workspace_gate_runs WHERE source = 'second'; DROP TABLE workspace_servers")
                    guard elsewhere == .knownOnlyByItsFiles else { return }
                    try $0.execute(sql: "DELETE FROM workspace_waits WHERE source = 'second'")
                }
            }
            let library = LampLibrary(rootURL: c.library.rootURL)
            if elsewhere == .done {
                try await database(c).write { try $0.execute(sql: "UPDATE workspace_waits SET days = 31 WHERE source = 'second'") }
            }
            try await database(c).write {
                try $0.execute(sql: "UPDATE workspace_waits SET days = 30, last_day = 99 WHERE source = ? AND account = 'user:a'",
                               arguments: [c.source])
            }
            let result = try await count(c, 100, records: records, library: library)
            #expect(result.gaps.isEmpty && result.due == [name("gone")])
            #expect(result.ready == (elsewhere.holds ? [] : [name("gone")]))
            // With nothing to act on.
            let again = try await count(c, 100, records: records)
            #expect(again.alreadyChecked && again.ready.isEmpty)
        }
    }

    private func idleDays(_ c: Client) async throws -> [String: Int64] {
        try await database(c).read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM workspace_servers").reduce(into: [:]) { days, row in
                days["\(row["source"] as String) \(row["account"] as String)"] = row["idle_days"]
            }
        }
    }

    /// Used every day, with a gap in the check each time, so it has neither a
    /// day nor a wait to show for it.
    @Test func aServerWhoseCheckNeverFinishesHoldsTheFolder() async throws {
        try await deletedAtTwoServers { c in
            var ready: Int64?
            for t: Int64 in 0...70 {
                try await c.library.beganPass(at: c.source, account: "user:a")
                let here = try await count(c, t)
                if !here.ready.isEmpty, ready == nil { ready = t }
                // The last pass there is on day 35.
                guard t <= 35 else { continue }
                #expect(here.due.isEmpty == (t < 31))
                try await c.library.beganPass(at: "second", account: "user:a")
                #expect(try await count(c, t, source: "second", merged: false).days.isEmpty)
            }
            #expect(ready == 67)
        }
    }

    /// The clock was wrong for one check, at this server or at the other.
    @Test(arguments: [false, true]) func aClockFarAheadAddsOneDay(there: Bool) async throws {
        try await deletedAtTwoServers { c in
            try await c.library.beganPass(at: "second", account: "user:a")
            try await count(c, there ? 500 : 100, source: "second")
            if !there {
                try await count(c, 100)
                try await nearlyDue(c, before: 140)
                let ahead = try await count(c, 140)
                #expect(ahead.due == [name("gone")] && ahead.ready.isEmpty)
            }
            var ready: Int64?
            for t: Int64 in 100...140 where ready == nil {
                if try await !count(c, t).ready.isEmpty { ready = t }
            }
            // Put right, the clock starts the count here over, from day 100.
            #expect(ready == 131)
        }
    }

    /// The same dates come round again and again, and only their first time
    /// says that a day has passed.
    @Test(arguments: [101, 5000]) func aClockSetBackLeavesNoServerBehind(other: Int64) async throws {
        try await deletedAtTwoServers { c in
            try await c.library.beganPass(at: "second", account: "user:a")
            for _ in 1...40 { for t in [100, other] { try await count(c, t) } }
            let days = try #require(try await idleDays(c)["second user:a"])
            #expect(days == (other == 101 ? 2 : 1))
        }
    }

    @Test func aDayTwoServersCountIsOneDay() async throws {
        try await fixture { c in
            try await c.library.beganPass(at: "left", account: "user:a")
            let second = LampLibrary(rootURL: c.library.rootURL)
            for t: Int64 in 1...20 {
                for source in [c.source, "second"] {
                    try await count(c, t, source: source)
                    // Another copy of Lamp, over the same library.
                    #expect(try await count(c, t, source: source, library: second).alreadyChecked)
                }
            }
            #expect(try await idleDays(c)["left user:a"] == 20)
        }
    }

    @Test func accountsAtOneAddressAreUsedApart() async throws {
        try await fixture { c in
            for account in ["user:a", "user:b", nil] { try await c.library.beganPass(at: c.source, account: account) }
            for t: Int64 in 1...3 { try await count(c, t) }
            #expect(try await idleDays(c) == ["\(c.source) user:a": 0, "\(c.source) user:b": 3, "\(c.source) ": 3])
            try await c.library.beganPass(at: c.source, account: "user:b")
            #expect(try await idleDays(c) == ["\(c.source) user:a": 0, "\(c.source) user:b": 0, "\(c.source) ": 3])
        }
    }

    enum Unfinished: CaseIterable { case unreachable, cancelled, stoppedBeforeTheServer }

    /// Trying counts as using it, however the pass ends.
    @Test(arguments: Unfinished.allCases) func aPassThatNeverFinishesIsAUseOfItsServer(ending: Unfinished) async throws {
        try await fixture { c in
            try await c.library.beganPass(at: c.source, account: "user:a")
            for t: Int64 in 1...5 { try await count(c, t, source: "second") }
            let place = "\(c.source) user:a"
            try #require(try await idleDays(c)[place] == 5)
            c.store.forgetAsked()
            switch ending {
            case .unreachable:
                c.store.beforeRead(LampSyncFolderLayout.bundlePath) { throw CocoaError(.fileReadUnknown) }
                await #expect(throws: (any Error).self) { try await pass(c) }
            case .cancelled:
                c.store.beforeRead(LampSyncFolderLayout.bundlePath) { withUnsafeCurrentTask { $0?.cancel() } }
                let running = Task { @MainActor in _ = try await pass(c) }
                await #expect(throws: (any Error).self) { try await running.value }
            case .stoppedBeforeTheServer:
                try fm.createDirectory(
                    at: LampSyncRemovedModules.url(inLibraryAt: c.library.rootURL), withIntermediateDirectories: true)
                await #expect(throws: (any Error).self) { try await pass(c) }
                #expect(c.store.asked.isEmpty)
            }
            #expect(try await idleDays(c)[place] == 0)
        }
    }

    /// Nothing is counted between two passes, so the second has nothing to
    /// write, and need not wait for another copy of Lamp that is saving.
    @Test func aServerInDailyUseIsWrittenOnce() async throws {
        try await fixture { c in
            try await c.library.beganPass(at: c.source, account: "user:a")
            var config = Configuration()
            config.allowsUnsafeTransactions = true
            let db = try DatabaseQueue(
                path: c.library.rootURL.appendingPathComponent("UserData.sqlite").path, configuration: config)
            try await db.writeWithoutTransaction { try $0.execute(sql: "BEGIN IMMEDIATE") }
            await #expect(throws: Never.self) { try await c.library.beganPass(at: c.source, account: "user:a") }
            try await db.writeWithoutTransaction { try $0.execute(sql: "ROLLBACK") }
        }
    }

    /// Its days there are over, but not known to be for this deletion.
    @Test func aServerWhoseDeletionsCannotBeReadHoldsTheFolder() async throws {
        try await deletedAtTwoServers { c in
            try await count(c, 90, source: "second")
            try await count(c, 90)
            let queue = try database(c)
            try await queue.write { try $0.execute(sql: "UPDATE workspace_waits SET days = 31, last_day = 99") }
            try #require(try await count(c, 100).ready == [name("gone")])
            let result = try await Gate.$beforeReading.withValue({
                do { try queue.write { try $0.execute(sql: "DROP TABLE sync_deletions_set_aside") } }
                catch { Issue.record(error) }
            }) { try await count(c, 101) }
            #expect(result.due == [name("gone")] && result.ready.isEmpty)
        }
    }

    @Test func quietPassReusesRequestsAndDigests() async throws {
        try await fixture { c in
            let cache = LampSyncDigestCache()
            @MainActor func gather(_ enabled: Bool) async throws -> LampSyncLibraryPass.Result {
                c.store.forgetAsked()
                return try await LampSyncLibraryPass(
                    library: c.library, store: c.store, source: c.source, preferenceSource: c.source,
                    workspace: c.root, defaults: c.defaults, defaultsDomain: c.suiteName,
                    deviceName: "Test", syncsWorkspaceFiles: true, openWritings: { [] }, workspaceAccount: enabled ? "user:a" : nil,
                    digests: cache).run()
            }
            _ = try await gather(false)
            _ = try await gather(false)
            let before = cache.counts().read
            let baseline = try await gather(false)
            let requests = c.store.asked.sorted()
            let reads = cache.counts().read - before
            // Until a pass that says who it is has finished, the records are nobody's.
            #expect(try await gather(true).workspaceGate?.gaps == [.revision("Writing/writing.lamp")])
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
