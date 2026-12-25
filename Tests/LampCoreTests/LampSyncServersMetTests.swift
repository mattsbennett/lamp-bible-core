import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// The list of servers this device has met: how it starts in a library from
/// before there was one, and which passes add to it. What a pass does by it is
/// in `LampSyncLedgerTurnTests`.
@MainActor
struct LampSyncServersMetTests {
    private typealias Met = LampSyncServersMet
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Collection = LampSyncLibraryPassInstallChecksTests.Collection

    /// A server that won't take, or give, some of its files, or that stops
    /// answering before a pass can name what it sent.
    final class Refusing: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        private let refusals = NSLock()
        private var kinds: Set<LampSyncFileKind> = []
        private var refusesReads = true
        private var isStopping = false
        private var isLosingAnswers = false
        private var isOffline = false
        private var unreadable: String?
        private var beforeBundle: (@Sendable () async throws -> Void)?
        struct Refused: Error {}

        func refuse(_ kinds: Set<LampSyncFileKind>, readsToo: Bool = true) {
            refusals.withLock { (self.kinds, refusesReads) = (kinds, readsToo) }
        }
        /// Takes the files it is sent, and the device never hears that it did.
        func loseAnswers(_ lose: Bool) { refusals.withLock { isLosingAnswers = lose } }
        /// Can't be reached at all.
        func goOffline(_ offline: Bool) { refusals.withLock { isOffline = offline } }
        /// Won't say what is in this file.
        func refuseData(at path: String?) { refusals.withLock { unreadable = path } }
        func stopPasses(_ stop: Bool) { refusals.withLock { isStopping = stop } }

        /// Runs once, as a pass is about to name what it sent.
        func beforeTheBundleGoes(_ hook: @escaping @Sendable () async throws -> Void) { refusals.withLock { beforeBundle = hook } }
        var isBeforeTheBundleGoes: Bool { refusals.withLock { beforeBundle != nil } }

        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path == LampSyncFolderLayout.bundlePath, case .ifRevision = condition, refusals.withLock({ isStopping }) {
                throw Refused()
            }
            if path == LampSyncFolderLayout.bundlePath {
                let hook = refusals.withLock { defer { beforeBundle = nil }; return beforeBundle }
                try await hook?()
            }
            return try await super.write(data, to: path, condition: condition)
        }

        private func check(_ path: String) throws {
            guard let kind = LampSyncFolderLayout.kind(of: path), refusals.withLock({ kinds.contains(kind) }) else { return }
            throw Refused()
        }

        override func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            try check(path)
            let revision = try await super.write(fileAt: url, to: path, condition: condition)
            if refusals.withLock({ isLosingAnswers }) { throw Refused() }
            return revision
        }

        override func read(path: String) async throws -> LampSyncRemoteFile? {
            if refusals.withLock({ isOffline || unreadable == path }) { throw Refused() }
            return try await super.read(path: path)
        }

        override func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
            if refusals.withLock({ refusesReads }) { try check(path) }
            return try await super.read(path: path, into: url)
        }
    }

    /// The collections a pass said it had exchanged and left apart.
    private final class Logged: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String] = []
        var apart: [String] { lock.withLock { paths } }
        var log: LampSyncLog {
            { [self] _, message, detail in
                guard message.hasPrefix("Exchanged") else { return }
                lock.withLock { paths.append(detail ?? "") }
            }
        }
    }

    private let second = LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!)

    private func sources(_ client: Client) async throws -> [String?] {
        try await client.library.syncServersMet().servers.map(\.source)
    }

    /// The numbers of the collections apart at a server, by path.
    private func apart(_ client: Client, at source: String? = nil) async throws -> [String: Int64?] {
        let server = try await client.library.syncServersMet().server(source: source ?? client.source, account: nil)
        return Dictionary(uniqueKeysWithValues: try #require(server).collections.map { ($0.path, $0.number) })
    }

    /// A pass that got as far as its files and no further.
    private func stoppedPass(_ client: Client, at store: Refusing) async throws {
        store.stopPasses(true)
        await #expect(throws: Refusing.Refused.self) { _ = try await client.pass(secondStore: store) }
        store.stopPasses(false)
    }

    private func database(_ client: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
    }

    private func records(_ sources: [String], files: Bool = true) -> LampSyncFileRecords {
        var records = LampSyncFileRecords()
        for source in sources {
            if files { records.recordInstall("Notes/notes.lamp", in: source, revision: "1", digest: "d") }
            records.setHighlightModuleID("kjv-highlights", forSet: "set", in: source)
        }
        return records
    }

    // MARK: - Which server is which

    @Test func anAccountNobodyGaveIsTakenForTheOneAsked() {
        let met = Met(servers: [
            .init(number: 3, source: "a", account: "user:two"), .init(number: 1, source: "a", account: "user:one"),
            .init(number: 2, source: "b"),
        ])
        #expect(met.server(source: "a", account: "user:one")?.number == 1)
        #expect(met.server(source: "a", account: "user:two")?.number == 3)
        #expect(met.server(source: "a", account: "user:three") == nil)
        #expect(met.server(source: "a", account: "") == nil)
        #expect(met.server(source: "a", account: nil)?.number == 3)
        #expect(met.server(source: "b", account: "user:one")?.number == 2)
        #expect(met.server(source: "c", account: nil) == nil)
        // Two spellings of one address are two sources, as the records have them.
        #expect(Met(servers: [.init(number: 1, source: "\u{e9}")]).server(source: "e\u{301}", account: nil) == nil)
    }

    /// The files went both ways and the server's record is written. What a
    /// client does after that is its own.
    @Test func aServerIsMetThoughTheClientFailsToSaveItsSettings() async throws {
        struct Interrupted: Error {}
        struct FailingPart: LampSyncLibraryPass.SettingsPart {
            func receive(_ snapshot: LampSyncSettingsStore.Snapshot) async throws {}
            func contribute(_ bundle: inout LampSyncSettingsBundle) throws {}
            func committed(_ written: LampSyncSettingsStore.Snapshot) throws { throw Interrupted() }
        }
        let client = try Client()
        defer { client.remove() }
        _ = try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Words")
        await #expect(throws: Interrupted.self) { _ = try await client.pass(settings: .client(FailingPart())) }
        #expect(try await sources(client) == [client.source])
    }

    // MARK: - Starting the list

    @Test func theListStartsFromTheServersTheRecordsHoldFilesOf() async throws {
        let client = try Client()
        defer { client.remove() }
        var kept = records(["b", "a"])
        // A mistyped address leaves a set's name and nothing else.
        kept.setHighlightModuleID("kjv-highlights", forSet: "set", in: "mistyped")
        try await client.library.startServersMet(records: kept, recordsAbsent: false, settled: ["c"])
        #expect(try await client.library.syncServersMet().servers == [
            .init(number: 1, source: "a"), .init(number: 2, source: "b"),
        ])
        // Once. What a pass leaves later is no proof that it finished.
        try await client.library.startServersMet(records: records(["later"]), recordsAbsent: false, settled: [])
        #expect(try await sources(client) == ["a", "b"])
    }

    @Test func aNewLibraryHasMetNobody() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.startServersMet(records: nil, recordsAbsent: true, settled: [])
        #expect(try await sources(client).isEmpty)
        try await client.library.startServersMet(records: records(["later"]), recordsAbsent: false, settled: [])
        #expect(try await sources(client).isEmpty)
    }

    @Test(arguments: [true, false])
    func withoutRecordsTheOtherMarksOfAPassNameTheServers(absent: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.library.syncServersMet()
        try await database(client).write {
            // Every platform but the phone has it already.
            try $0.execute(sql: """
                CREATE TABLE IF NOT EXISTS workspace_gate_runs (source TEXT, account TEXT, day INTEGER, rule INTEGER);
                INSERT INTO workspace_gate_runs (source, account, day, rule) VALUES ('a', 'user:x', 1, 3), ('a', 'user:y', 1, 3)
                """)
        }
        try await client.library.startServersMet(records: nil, recordsAbsent: absent, settled: ["a", "b"])
        #expect(try await client.library.syncServersMet().servers == [
            .init(number: 1, source: "a", account: "user:x"), .init(number: 2, source: "a", account: "user:y"),
            .init(number: 3, source: "b"),
        ])
    }

    /// Records that are there and can't be read are proof of having synced.
    @Test func aLibraryThatPlainlySyncedHasMetTheNextServerItFinishesWith() async throws {
        let client = try Client()
        defer { client.remove() }
        let store = Refusing()
        _ = try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Mine")
        try Data("not records".utf8).write(to: LampSyncFileRecords.url(inLibraryAt: client.library.rootURL))
        try await stoppedPass(client, at: store)
        // Not finished with, so it is still anybody.
        #expect(try await client.library.syncServersMet().servers == [.init(number: 1, source: nil)])
        #expect(try await client.library.syncServersMet().server(source: second, account: nil) != nil)

        _ = try await client.pass(secondStore: store)
        #expect(try await client.library.syncServersMet().servers == [.init(number: 1, source: second)])
        // And only that one: the next is a stranger until it is met.
        #expect(try await client.library.syncServersMet().server(source: client.source, account: nil) == nil)
        _ = try await client.pass()
        #expect(try await sources(client) == [second, client.source])
    }

    /// Left listed, it would be taken for every stranger after.
    @Test func aServerNobodyCouldNameGoesOnceOneIsMet() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await library.startServersMet(records: nil, recordsAbsent: false, settled: [])
        try await library.mergePersonalDeletionLedger(.init(), lastSyncedAt: "a")
        #expect(try await sources(client) == [nil, "a"])
        try await library.meetServer(source: "a", account: nil)
        #expect(try await sources(client) == ["a"])
        #expect(try await library.syncServersMet().server(source: "stranger", account: nil) == nil)
    }

    @Test func aModulesLastAgreedCopyIsProofOfHavingSynced() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.holding(.notesModule)
        try await database(client).write { try $0.execute(sql: "DELETE FROM sync_servers_met") }
        try await client.library.startServersMet(records: nil, recordsAbsent: true, settled: [])
        #expect(try await sources(client) == [nil])
    }

    /// Settings are remembered as agreed only by a pass that finished.
    @Test func settingsAgreedWithAServerNameItWhenTheRecordsAreGone() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.pass()
        try await database(client).write { try $0.execute(sql: "DELETE FROM sync_servers_met") }
        try FileManager.default.removeItem(at: LampSyncFileRecords.url(inLibraryAt: client.library.rootURL))
        try await stoppedPass(client, at: Refusing())
        #expect(try await sources(client) == [client.source])
    }

    /// An older build has no such table, and its passes leave records only.
    @Test func aLibraryAnOlderBuildSyncedHasMetItsServers() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.pass()
        try await database(client).write { try $0.execute(sql: "DROP TABLE sync_servers_met") }
        client.defaults.removePersistentDomain(forName: client.suiteName)
        let updated = LampLibrary(rootURL: client.library.rootURL)
        #expect(try await updated.syncServersMet().servers.isEmpty)
        try await stoppedPass(client, at: Refusing())
        #expect(try await sources(client) == [client.source])
    }

    // MARK: - Meeting a server

    @Test func aPassThatFinishesMeetsItsServerOnce() async throws {
        let client = try Client()
        defer { client.remove() }
        let other = Refusing()
        for _ in 1...2 {
            _ = try await client.pass()
            #expect(try await client.library.syncServersMet().servers == [.init(number: 1, source: client.source)])
        }
        for _ in 1...2 {
            _ = try await client.pass(secondStore: other)
            _ = try await client.pass()
            #expect(try await client.library.syncServersMet().servers == [
                .init(number: 1, source: client.source), .init(number: 2, source: second),
            ])
        }
    }

    private static let personal: [(Collection, LampSyncFileKind)] = [
        (.notes, .module(.notes)), (.writing, .module(.devotionals)), (.highlights, .module(.highlights)),
        (.notesModule, .module(.notes)), (.writingModule, .module(.devotionals)),
    ]

    /// However long the server refuses it, only its own deletions wait.
    @Test(arguments: personal.indices)
    func aCollectionTheServerWillNotTakeIsApartThere(index: Int) async throws {
        let (collection, kind) = Self.personal[index]
        let client = try Client()
        defer { client.remove() }
        let path = try await client.holding(collection).path
        let other = Refusing()
        other.refuse([kind])
        for _ in 1...2 {
            _ = try await client.pass(secondStore: other)
            #expect(client.lastOutcome?.failures.isEmpty == false)
            #expect(try await sources(client) == [client.source, second])
            let apart = try await apart(client, at: second)
            #expect(apart[path] == .some(nil))
            #expect(apart.allSatisfy { $0.value == nil && LampSyncFolderLayout.kind(of: $0.key) == kind })
        }
        let met = try #require(try await client.library.syncServersMet().server(source: second, account: nil))
        #expect(met.number == 2)
        #expect(met.number(ofCollection: path) == nil)
        #expect(met.number(ofCollection: "Notes/made-since.lamp") == 2)
        #expect(try await self.apart(client).isEmpty)

        let given = try await database(client).read { try Int64.fetchOne($0, sql: "SELECT MAX(number) FROM sync_servers_met") }
        other.refuse([])
        _ = try await client.pass(secondStore: other)
        let agreed = try #require(try await client.library.syncServersMet().server(source: second, account: nil))
        #expect(agreed.number == 2)
        // Later than any number given while it was apart, so what was deleted
        // from it meanwhile stays out of the server's reach.
        let number = try #require(agreed.number(ofCollection: path))
        #expect(number > (given ?? .max))
        #expect(agreed.collections.allSatisfy { $0.number != nil })
        _ = try await client.pass(secondStore: other)
        #expect(try await client.library.syncServersMet().server(source: second, account: nil) == agreed)
        // The next server's number is later still.
        try await client.library.meetServer(source: "third", account: nil)
        #expect(try #require(try await client.library.syncServersMet().servers.last).number > number)
    }

    /// It is named among the failures, and nothing of it goes.
    @Test func aCollectionThatCannotBeExportedIsApart() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
        _ = try await client.library.setPersonalVerseNote(reference: 1_001_001, moduleID: "study", content: "Mine")
        try await database(client).write { try $0.execute(sql: "UPDATE personal_notes SET media_json = 'damaged'") }
        _ = try await client.pass()
        try #require(client.lastOutcome?.failures.count == 1)
        #expect(client.store.body(at: "Notes/study.lamp") == nil)
        #expect(try await apart(client) == ["Notes/study.lamp": nil])
    }

    /// The rest of My Writing goes, so the server has met it.
    @Test func aWritingThatWaitsForItsPictureLeavesNothingApart() async throws {
        let client = try Client()
        defer { client.remove() }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try await client.library.savePersonalDevotional(LampDevotional(
            id: "a", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "a", content: "Draft",
            mediaJSON: #"[{"id":"x","type":"image","filename":"x.png"}]"#, created: date, lastModified: date
        ), preserveLastModified: true)
        _ = try await client.pass()
        try #require(client.lastResult?.heldWritings.map(\.title) == ["a"])
        #expect(try await apart(client).isEmpty)
    }

    /// The first pass over a library writes records of a server it never
    /// finished with. The list doesn't start again from those.
    @Test func aStoppedFirstPassMeetsNobodyWhateverItRecorded() async throws {
        let client = try Client()
        defer { client.remove() }
        let store = Refusing()
        _ = try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Mine")
        for _ in 1...2 {
            try await stoppedPass(client, at: store)
            let kept = LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL)
            try #require(kept.sources[second]?.files.isEmpty == false)
            #expect(try await sources(client).isEmpty)
        }
        _ = try await client.pass(secondStore: store)
        #expect(try await sources(client) == [second])
        #expect(try await apart(client, at: second).isEmpty)
    }

    /// The bundle names it, and its file is gone. No pass can agree on that,
    /// and everything else is met all the same.
    @Test func aModuleTheServerHasLostIsApartUntilItIsBack() async throws {
        let publisher = try Client()
        let reader = try Client(sharing: publisher.store)
        defer { publisher.remove(); reader.remove() }
        let path = try await publisher.holding(.notesModule).path
        let body = try #require(publisher.store.body(at: path))
        try await publisher.store.delete(path: path, condition: .unconditional)
        for _ in 1...2 {
            _ = try await reader.pass()
            #expect(try await sources(reader) == [reader.source])
            #expect(try await apart(reader) == [path: nil])
        }
        _ = try await publisher.store.write(body, to: path, condition: .ifAbsent)
        _ = try await reader.pass()
        #expect(try #require(try await apart(reader)[path] ?? nil) > 1)
    }

    @Test func aCollectionThatDidNotArriveIsApart() async throws {
        let store = Refusing()
        let publisher = try Client(sharing: store)
        let reader = try Client(sharing: store)
        defer { publisher.remove(); reader.remove() }
        let path = try await publisher.holding(.notesModule).path
        store.refuse([.module(.notes)])
        _ = try await reader.pass()
        #expect(try await apart(reader)[path] == .some(nil))
        store.refuse([])
        _ = try await reader.pass()
        #expect(try await apart(reader)[path] != .some(nil))
        #expect(try await apart(reader)[path] != nil)
    }

    /// The server had this device's copies already, so a bad day takes none
    /// of their deletions from it.
    @Test func aFailureAtAServerMetAlreadyPutsNothingApart() async throws {
        let store = Refusing()
        let client = try Client(sharing: store)
        defer { client.remove() }
        _ = try await client.holding(.notes)
        _ = try await client.library.setPersonalVerseNote(reference: 1_001_002, content: "Later")
        store.refuse([.module(.notes)])
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures.isEmpty == false)
        #expect(try await client.library.syncServersMet().servers == [.init(number: 1, source: client.source)])
    }

    /// A device can stop between sending a file and naming it in the bundle.
    /// Nobody who only takes the file corrects the name.
    @Test func aManifestBehindItsFilePutsNothingApart() async throws {
        let publisher = try Client()
        let reader = try Client(sharing: publisher.store)
        defer { publisher.remove(); reader.remove() }
        let path = try await publisher.holding(.notesModule).path
        let behind = try #require(try await LampSyncSettingsStore.read(from: publisher.store)).bundle.manifest
        _ = try await publisher.library.setPersonalVerseNote(reference: 1_001_002, moduleID: "study", content: "Later")
        _ = try await publisher.pass()
        _ = try await LampSyncSettingsStore.update(in: publisher.store) { $0.manifest = behind }

        _ = try await reader.pass()
        let named = try #require(try await LampSyncSettingsStore.read(from: publisher.store)).bundle.manifest
        try #require(reader.record(path)?.effectiveRevision != named.entry(at: path)?.revision)
        #expect(try await apart(reader).isEmpty)
    }

    /// An edit made while the pass ran hasn't gone up.
    @Test func aCollectionChangedDuringThePassWaitsForTheNext() async throws {
        let publisher = try Client()
        let reader = try Client(sharing: publisher.store)
        defer { publisher.remove(); reader.remove() }
        _ = try await publisher.holding(.notes)
        _ = try await reader.library.setPersonalVerseNote(reference: 1_001_002, content: "Mine")
        let library = reader.library
        _ = try await LampSyncLibrarySide.$beforeMergeExport.withValue({ _ in
            _ = try await library.setPersonalVerseNote(reference: 1_001_003, content: "During the merge")
        }) {
            try await reader.pass()
        }
        try #require(reader.lastOutcome?.changedDuringPass == ["Notes/notes.lamp"])
        #expect(try await apart(reader) == ["Notes/notes.lamp": nil])
        _ = try await reader.pass()
        #expect(try #require(try await apart(reader)["Notes/notes.lamp"] ?? nil) > 1)
    }

    /// The file came and was merged, so what keeps it apart is worth a line.
    @Test func aCollectionStillApartAfterItsFileCameIsLogged() async throws {
        let store = Refusing()
        let publisher = try Client(sharing: store)
        let reader = try Client(sharing: store)
        defer { publisher.remove(); reader.remove() }
        _ = try await publisher.holding(.notes)
        _ = try await reader.library.setPersonalVerseNote(reference: 1_001_002, content: "Mine")
        let logged = Logged()
        store.refuse([.module(.notes)], readsToo: false)
        _ = try await reader.pass(log: logged.log)
        #expect(try await apart(reader) == ["Notes/notes.lamp": nil])
        #expect(logged.apart == ["Notes/notes.lamp"])
        // Nothing comes or goes, and then it agrees.
        _ = try await reader.pass(log: logged.log)
        store.refuse([])
        _ = try await reader.pass(log: logged.log)
        #expect(try #require(try await apart(reader)["Notes/notes.lamp"] ?? nil) > 1)
        #expect(logged.apart == ["Notes/notes.lamp"])
    }

    @Test func aServerWhoseDeletionsCannotBeReadIsMetByTheNextPass() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Mine")
        try await client.store.seed(.init(personalDeletions: Data("not a ledger".utf8)))
        _ = try await client.pass()
        #expect(try await sources(client).isEmpty)
        // This device's own replaced them.
        _ = try await client.pass()
        #expect(try await sources(client) == [client.source])
    }

    /// Each thing that says a collection is not yet the same here and there.
    @Test func aCollectionIsAgreedOnlyOnceItHasGoneBothWays() throws {
        let path = "Notes/study.lamp"
        let outer = try LampSyncLibraryManifest()
            .recordingWrite(path, revision: "\"2\"", replacing: nil, at: 1_000)
            .recordingWrite("Translations/kjv.lamp", revision: "\"9\"", replacing: nil, at: 1_000)
        let unnamed = try LampSyncLibraryManifest().recordingWrite(path, revision: nil, replacing: nil, at: 1_000)
        var kept = LampSyncFileRecords()
        kept.recordInstall(path, in: "a", revision: "W/\"2\"", digest: "d")
        func finished(
            held: Set<String> = [], exported: Set<String> = [],
            planned: LampSyncLibraryManifest? = nil, manifest: LampSyncLibraryManifest? = nil, records: LampSyncFileRecords? = nil,
            _ change: (inout LampSyncBundlePass.Outcome) -> Void = { _ in }
        ) -> Bool {
            var outcome = LampSyncBundlePass.Outcome()
            change(&outcome)
            let found = Met.collections(
                .init(exported: Array(exported), kept: held, manifest: planned ?? manifest ?? outer),
                outcome: outcome, manifest: manifest ?? outer, records: records ?? kept, source: "a"
            )
            #expect(found.agreed.isDisjoint(with: found.apart))
            #expect(found.agreed.union(found.apart).allSatisfy(Met.isPersonal))
            #expect(found.agreed.isSuperset(of: Met.alwaysHeld))
            return found.apart.isEmpty
        }
        #expect(finished())
        #expect(finished { $0.failures = ["Translations/kjv.lamp: no", "Notes/study.lamp.png: no"] })
        #expect(!finished { $0.failures = ["\(path): no"] })
        #expect(!finished { $0.changedDuringPass = [path] })
        // Never taken, taken from another server, or since written over.
        #expect(!finished(records: .init()))
        var elsewhere = LampSyncFileRecords()
        elsewhere.recordInstall(path, in: "b", revision: "\"2\"", digest: "d")
        #expect(!finished(records: elsewhere))
        var older = LampSyncFileRecords()
        older.recordInstall(path, in: "a", revision: "\"1\"", digest: "d")
        #expect(!finished(planned: .init(), records: older))
        // The same difference before the pass began is a manifest that is
        // behind its file. The pass had the file to go by, if it looked.
        #expect(finished(records: older))
        #expect(!finished(records: older) { $0.withheld = [path] })
        #expect(!finished(records: older) { $0.deferred = [path] })
        older.recordInstall(path, in: "a", revision: "\"1\"", digest: nil)
        #expect(!finished(records: older))
        // A download without a revision is agreed, unless this device had
        // something to add to it: that hasn't gone up.
        for member in [outer, unnamed] {
            var unmarked = LampSyncFileRecords()
            unmarked.recordInstall(path, in: "a", revision: nil, digest: "d")
            #expect(finished(manifest: member, records: unmarked))
            unmarked.rememberOffers(["row": "1"], at: path, in: "a")
            #expect(!finished(manifest: member, records: unmarked))
            unmarked.recordInstall(path, in: "a", revision: "\"2\"", digest: "d")
            #expect(finished(manifest: member, records: unmarked))
        }
        // Held here and not there: only a deletion explains it.
        #expect(!finished(exported: ["Notes/mine.lamp"]))
        #expect(finished(held: ["Notes/mine.lamp"]))
        #expect(!finished(held: ["Notes/mine.lamp"]) { $0.withheld = ["Notes/mine.lamp"] })
        // One the server has deleted is neither, so it agrees on nothing.
        let deleted = try outer.removing("Notes/mine.lamp", at: 2_000, revision: nil)
        let found = Met.collections(
            .init(exported: ["Notes/mine.lamp"], kept: [String](), manifest: deleted),
            outcome: .init(), manifest: deleted, records: kept, source: "a"
        )
        #expect(!found.agreed.union(found.apart).contains("Notes/mine.lamp"))
        #expect(found.agreed.contains(path))
    }

    /// The list is written when a server is met and by nothing after, and a
    /// pass that can't write it is none the worse.
    @Test func onlyAMeetingWritesTheList() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.pass()
        try await database(client).write { db in
            for change in ["INSERT", "UPDATE", "DELETE"] {
                try db.execute(sql: """
                    CREATE TRIGGER no_\(change) BEFORE \(change) ON sync_servers_met
                    BEGIN SELECT RAISE(ABORT, 'written'); END
                    """)
            }
        }
        final class Lines: @unchecked Sendable { var all: [String] = [] }
        let lines = Lines()
        _ = try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Mine")
        _ = try await client.pass(log: { _, message, _ in lines.all.append(message) })
        #expect(!lines.all.contains { $0.contains("has been met") })
        let other = Refusing()
        _ = try await client.pass(log: { _, message, _ in lines.all.append(message) }, secondStore: other)
        #expect(lines.all.filter { $0.contains("has been met") }.count == 1)
        #expect(other.body(at: "Notes/notes.lamp") != nil)
        #expect(try await sources(client) == [client.source])
    }

    /// Decks and workspace files have ledgers of their own.
    @Test(arguments: [(true, false), (false, false), (false, true), (true, true)])
    func aPartThatIsOffOrFailsLeavesThePersonalOnesMet(decks: Bool, workspaces: Bool) async throws {
        let store = Refusing()
        let client = try Client(sharing: store)
        defer { client.remove() }
        _ = try LampPresentationDeckStore(rootURL: client.library.rootURL).save(LampPresentationDeck(id: "deck", title: "Talk", slides: [
            .init(layout: .scripture, blocks: [.init(kind: .title, text: "Talk")])
        ]))
        store.refuse([.deck])
        _ = try await client.pass(syncsWorkspaceFiles: workspaces, syncsDecks: decks)
        #expect(client.lastOutcome?.failures.isEmpty == !decks)
        #expect(try await sources(client) == [client.source])
    }

    @Test func aModuleLeftOnTheServerIsApartUntilItIsTaken() async throws {
        let publisher = try Client()
        let reader = try Client(sharing: publisher.store)
        defer { publisher.remove(); reader.remove() }
        let path = try await publisher.holding(.notesModule).path
        _ = try await reader.pass(setAside: [.init(source: reader.source, path: path)])
        #expect(reader.record(path) == nil)
        #expect(try await apart(reader) == [path: nil])
        _ = try await reader.pass()
        #expect(try #require(try await apart(reader)[path] ?? nil) > 1)
    }

    @Test func theAccountGivenJoinsTheServerTheRecordsNamed() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await library.startServersMet(records: records(["a"]), recordsAbsent: false, settled: [])
        try await library.meetServer(source: "a", account: nil)
        #expect(try await library.syncServersMet().servers == [.init(number: 1, source: "a")])
        try await library.meetServer(source: "a", account: "user:x")
        #expect(try await library.syncServersMet().servers == [.init(number: 1, source: "a", account: "user:x")])
        // The same address as somebody else is another server.
        try await library.meetServer(source: "a", account: "user:y")
        try await library.meetServer(source: "a", account: nil)
        #expect(try await library.syncServersMet().servers == [
            .init(number: 1, source: "a", account: "user:x"), .init(number: 2, source: "a", account: "user:y"),
        ])
    }

    @Test func aPassMeetsItsServerAsTheAccountItWasReachedAs() async throws {
        let client = try Client()
        defer { client.remove() }
        for account in ["user:x", "user:y"] {
            _ = try await LampSyncLibraryPass(
                library: client.library, store: client.store, source: client.source, preferenceSource: client.source,
                workspace: client.root, defaults: client.defaults, defaultsDomain: client.suiteName,
                deviceName: "Test device", syncsWorkspaceFiles: false, openWritings: { [] }, workspaceAccount: account
            ).run()
        }
        #expect(try await client.library.syncServersMet().servers.map(\.account) == ["user:x", "user:y"])
    }

    @Test func twoProcessesOverOneLibraryAgreeOnTheNumbers() async throws {
        let client = try Client()
        defer { client.remove() }
        // Each opens the file for itself, as another process does.
        let libraries = (0..<4).map { _ in LampLibrary(rootURL: client.library.rootURL) }
        _ = try await client.library.syncServersMet()
        let kept = records(["a", "b"])
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, library) in libraries.enumerated() {
                group.addTask {
                    try await library.startServersMet(records: kept, recordsAbsent: false, settled: [])
                    try await library.meetServer(source: "shared", account: "")
                    try await library.meetServer(source: "own-\(index)", account: "")
                }
            }
            try await group.waitForAll()
        }
        let servers = try await client.library.syncServersMet().servers
        #expect(servers.map(\.number) == Array(1...7))
        #expect(Set(servers.compactMap(\.source)) == ["a", "b", "shared", "own-0", "own-1", "own-2", "own-3"])
        #expect(servers.prefix(2).map(\.source) == ["a", "b"])
    }

    /// Two that both saw no list, before either had the file to itself.
    @Test func aSecondStartFindsTheListStarted() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.library.syncServersMet()
        for source in ["a", "b"] {
            let kept = records([source])
            try await database(client).write {
                try Met.start($0, records: kept, recordsAbsent: false, settled: [])
            }
        }
        #expect(try await sources(client) == ["a"])
    }

    // MARK: - A client's earlier store

    private func deletion(of key: String) -> LampPersonalDeletionLedger {
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.note, key, at: 1_700_000_000_000)
        return ledger
    }

    @Test func aClientNamesTheServerItsOwnStoreLastSyncedWith() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await library.mergePersonalDeletionLedger(deletion(of: "one"), lastSyncedAt: second)
        #expect(try await library.personalDeletionLedger().entry(.note, "one")?.deletedAt == 1_700_000_000_000)
        // The ledger can come in parts, and each says the same.
        try await library.mergePersonalDeletionLedger(deletion(of: "two"), lastSyncedAt: second)
        #expect(try await library.syncServersMet().servers == [.init(number: 1, source: second, isNamedOnly: true)])
        // The records it brings over name every server it ever met, and say
        // nothing of which one its deletions went to.
        try records([client.source, second]).save(toLibraryAt: library.rootURL)
        let refusing = Refusing()
        try await stoppedPass(client, at: refusing)
        #expect(try await library.syncServersMet().servers == [.init(number: 1, source: second, isNamedOnly: true)])
        // The old store exchanged these there, whatever fails now.
        refusing.refuse([.module(.notes)])
        _ = try await client.pass(secondStore: refusing)
        #expect(try await library.syncServersMet().servers == [.init(number: 1, source: second)])
    }

    @Test func aClientWhoseStoreNeverSyncedHasMetNobody() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.mergePersonalDeletionLedger(deletion(of: "one"), lastSyncedAt: nil)
        try await client.library.startServersMet(records: records(["a"]), recordsAbsent: false, settled: ["b"])
        #expect(try await sources(client).isEmpty)
        #expect(try await client.library.personalDeletionLedger().entry(.note, "one") != nil)
    }

    /// A move that stopped can be tried again after the old store has synced
    /// somewhere else.
    @Test func theLastWordAboutTheOldStoreStandsUntilAPassFinishes() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await library.mergePersonalDeletionLedger(.init(), lastSyncedAt: "a")
        try await library.mergePersonalDeletionLedger(.init(), lastSyncedAt: "b")
        try await library.mergePersonalDeletionLedger(.init(), lastSyncedAt: nil)
        #expect(try await sources(client) == ["b"])
        try await library.meetServer(source: "b", account: nil)
        try await library.meetServer(source: "d", account: nil, apart: ["Notes/notes.lamp"])
        try await library.mergePersonalDeletionLedger(.init(), lastSyncedAt: "c")
        #expect(try await sources(client) == ["b", "d", "c"])
        #expect(try await apart(client, at: "d") == ["Notes/notes.lamp": nil])
    }

    @Test func anOrdinaryLedgerNamesNobody() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.mergePersonalDeletionLedger(deletion(of: "one"))
        try await client.library.startServersMet(records: records(["a"]), recordsAbsent: false, settled: [])
        #expect(try await sources(client) == ["a"])
    }

    // MARK: - Erasing

    @Test func erasingEverythingWithItsLedgerForgetsTheServers() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.holding(.notes)
        let every = Set(LampPersonalDataKind.allCases)
        // A move to another server erases every kind and keeps the ledger.
        try await client.library.erasePersonalData(kinds: every, keepingModules: true)
        #expect(try await sources(client) == [client.source])
        // A move of one kind from an earlier store that is given up.
        try await client.library.erasePersonalData(kinds: [.notes], includingLedger: true)
        #expect(try await sources(client) == [client.source])
        try await client.library.erasePersonalData(kinds: every, includingLedger: true)
        #expect(try await sources(client).isEmpty)
        // The records still name it, and it is a stranger until a pass ends.
        try #require(LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL).sources[client.source] != nil)
        _ = try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "After")
        try await stoppedPass(client, at: Refusing())
        #expect(try await sources(client).isEmpty)
        _ = try await client.pass()
        // A number is never given twice.
        #expect(try await client.library.syncServersMet().servers == [.init(number: 2, source: client.source)])
    }
}
