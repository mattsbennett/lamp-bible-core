import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if !os(iOS)
/// A Trash of a test's own, beside the library it takes from.
final class TestTrash: @unchecked Sendable {
    enum Fault { case refuses, saysItMoved, throwsOnceMoved }

    let folder: URL
    private let lock = NSLock()
    private var asked: [String] = []
    private var faults: [String: Fault] = [:]

    init(_ folder: URL) { self.folder = folder }

    /// The folders a move was tried for, in order.
    var tried: [String] { lock.withLock { asked } }

    func fail(_ name: String, _ fault: Fault?) { lock.withLock { faults[name] = fault } }

    func holds(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
    }

    func take(_ url: URL) throws {
        let name = url.lastPathComponent
        let fault = lock.withLock {
            asked.append(name)
            return faults[name]
        }
        if fault == .refuses {
            throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedFailureReasonErrorKey: "The disk is full."])
        }
        if fault == .saysItMoved { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent(name))
        if fault == .throwsOnceMoved { throw CocoaError(.fileWriteUnknown) }
    }
}

extension LampSyncWorkspaceGate {
    /// Files are numbered for good on the disk a Mac starts from. A test can
    /// run where Lamp trusts no volume, and never lasts long enough to matter.
    static func trustingFiles<T>(_ work: () async throws -> T) async throws -> T {
        try await $trustedDevice.withValue({ (try? LampFileIdentity(url: $0))?.device }, operation: work)
    }
}

/// Which folders a day's check moves to the Trash, and what keeps one here
/// that the check had named.
@MainActor
struct LampSyncWorkspaceRemovalTests {
    private typealias Gate = LampSyncWorkspaceGate
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let fm = FileManager.default
    private let day: Int64 = 86_400_000

    private func name(_ id: String) -> String { LampWritingWorkspaceLayout.directoryName(for: id) }

    private nonisolated func database(_ c: URL) throws -> DatabaseQueue {
        try DatabaseQueue(path: c.appendingPathComponent("UserData.sqlite").path)
    }

    /// Writings deleted long enough ago that the check on day 40 counts their
    /// last day.
    private func fixture(_ ids: [String] = ["a", "b"], body: (Client, TestTrash) async throws -> Void) async throws {
        let c = try Client(movesWritingFiles: false)
        defer { c.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(100 * day) {
            try await c.hasSyncedBefore()
            var ledger = LampPersonalDeletionLedger()
            for id in ids {
                ledger.recordDeletion(.devotional, id, at: 90_000)
                try make(id, in: c)
            }
            try await c.library.mergePersonalDeletionLedger(ledger)
            // Before the library's own connection has looked for it.
            try await database(c.library.rootURL).write { try $0.execute(sql: LampWorkspaceCopies.schema) }
            let trash = TestTrash(c.root.appendingPathComponent("Trash", isDirectory: true))
            try await Gate.trustingFiles {
                try await count(c, 0, trash)
                try await nearlyDue(c, before: 40)
                try await body(c, trash)
            }
        }
    }

    private func folder(_ id: String, in c: Client) -> URL {
        c.documentsRoot.appendingPathComponent(name(id), isDirectory: true)
    }

    private func make(_ id: String, in c: Client) throws {
        let context = folder(id, in: c).appendingPathComponent("context", isDirectory: true)
        try fm.createDirectory(at: context, withIntermediateDirectories: true)
        try Data("Words of \(id)".utf8).write(to: context.appendingPathComponent("a.txt"))
    }

    private func isWhole(_ id: String, in c: Client) -> Bool {
        fm.contents(atPath: folder(id, in: c).appendingPathComponent("context/a.txt").path) == Data("Words of \(id)".utf8)
    }

    private func nearlyDue(_ c: Client, before t: Int64) async throws {
        try await database(c.library.rootURL).write {
            try $0.execute(sql: "UPDATE workspace_waits SET days = 30, last_day = ?", arguments: [t - 1])
        }
    }

    @discardableResult
    private func count(
        _ c: Client, _ t: Int64, _ trash: TestTrash?, manifest: LampSyncLibraryManifest = .init(),
        records: LampSyncFileRecords? = .init(), inUse: Set<String>? = [], asking: LampSyncWritingFiles.InUse? = nil, isAsListed: Bool? = true,
        log: @escaping LampSyncLog = { _, _, _ in }
    ) async throws -> Gate.Result {
        try await LampLibrary.$fixedMilliseconds.withValue(t * day) {
            try await c.library.countWorkspaceDays(
                source: c.source, account: "user:a", inUse: inUse, asking: asking ?? { inUse },
                ledgerMerged: true, manifest: manifest, records: records, log: log, isAsListed: isAsListed,
                trash: trash.map { trash in { try trash.take($0) } })
        }
    }

    /// A whole presentation but for its source, which is put in as given.
    nonisolated static func deck(source: String) throws -> Data {
        let whole = try LampPresentationDeckStore.encodedUnvalidated(
            LampPresentationDeck(id: "d", title: "Deck", slides: [.init(layout: .title, blocks: [])]))
        let marker = "SOURCE"
        var fields = try JSONSerialization.jsonObject(with: whole) as! [String: Any]
        fields["source"] = marker
        let text = String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
        return Data(text.replacingOccurrences(of: "\"\(marker)\"", with: source).utf8)
    }

    @discardableResult
    private func deck(_ c: Client, _ file: String = "d", source: String) throws -> Data {
        let directory = LampPresentationDeckSync.decksDirectory(in: c.library.rootURL)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try Self.deck(source: source)
        try data.write(to: directory.appendingPathComponent(file + ".lampdeck"))
        return data
    }

    // MARK: - Which check moves

    @Test func theCheckThatMarksTheDayMovesWhatItNames() async throws {
        try await fixture { c, trash in
            let bad = c.library.rootURL.appendingPathComponent("Databases/bad.sqlite")
            try fm.createDirectory(at: bad.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("bad".utf8).write(to: bad)
            // The second goes by the modules as the first read them.
            for _ in 1...2 {
                let closed = try await count(c, 40, trash)
                #expect(!closed.finishedTheDay && closed.due.isEmpty && closed.moved.isEmpty)
            }
            #expect(trash.tried == [])
            try fm.removeItem(at: bad)

            let result = try await count(c, 40, trash)
            #expect(result.finishedTheDay && result.ready == [name("a"), name("b")])
            #expect(result.moved == [name("a"), name("b")] && result.unmoved.isEmpty)
            #expect(trash.tried == [name("a"), name("b")])
            for id in ["a", "b"] {
                #expect(!fm.fileExists(atPath: folder(id, in: c).path))
                #expect(fm.contents(atPath: trash.folder.appendingPathComponent(name(id) + "/context/a.txt").path)
                    == Data("Words of \(id)".utf8))
            }
            // Nothing else is touched, and the same day's next check moves nothing.
            #expect(fm.fileExists(atPath: c.documentsRoot.path))
            try make("a", in: c)
            let again = try await count(c, 40, trash)
            #expect(again.alreadyChecked && !again.finishedTheDay && again.due.contains(name("a")))
            #expect(again.moved.isEmpty && trash.tried.count == 2 && isWhole("a", in: c))
        }
    }

    @Test func aFolderIsOnlyCountedWithNoTrashToMoveItTo() async throws {
        try await fixture { c, _ in
            let result = try await count(c, 40, nil)
            #expect(result.ready == [name("a"), name("b")] && result.moved.isEmpty)
            #expect(isWhole("a", in: c) && isWhole("b", in: c))
        }
    }

    @Test func aFolderOnlyOnTheServerIsPassedOver() async throws {
        try await fixture { c, trash in
            try fm.removeItem(at: folder("a", in: c))
            var manifest = LampSyncLibraryManifest()
            for id in ["a", "b"] {
                manifest = try manifest.recordingWrite(
                    "Workspaces/Writing/\(name(id))/Context/a.txt", revision: "v", replacing: nil, at: 1)
            }
            let result = try await count(c, 40, trash, manifest: manifest)
            #expect(result.ready == [name("a"), name("b")])
            #expect(result.moved == [name("b")] && result.unmoved.isEmpty && trash.tried == [name("b")])
        }
    }

    enum Listed: CaseIterable {
        case presentation, writing

        func path(_ id: String) throws -> String {
            switch self {
            case .presentation: try LampSyncFolderLayout.deckPath(deckID: id)
            case .writing: try LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: id)
            }
        }
    }

    /// Another device can have sent a presentation or a writing that no bundle
    /// names yet, or changed one. A folder's listing says neither.
    @Test(arguments: Listed.allCases, [true, false]) func onlyWhatTheManifestNamesIsOnTheServer(_ listed: Listed, listsRevisions: Bool) async throws {
        typealias Store = LampSyncLibraryPassInstallChecksTests.MemoryStore
        let store = Store(listsRevisions: listsRevisions)
        let path = try listed.path("d"), gone = try listed.path("gone")
        @discardableResult func put(_ path: String, _ text: String) async throws -> String? {
            try await store.write(Data(text.utf8), to: path, condition: .unconditional)
        }
        #expect(await Gate.isAsListed(store, in: .init()))
        let first = try await put(path, "1"), second = try await put(gone, "1")
        let manifest = try LampSyncLibraryManifest()
            .recordingWrite(path, revision: first, replacing: nil, at: 1)
            .recordingWrite(gone, revision: second, replacing: nil, at: 1)
            .removing(gone, at: 2, revision: nil)
        #expect(await Gate.isAsListed(store, in: manifest))
        #expect(await !Gate.isAsListed(store, in: .init()))
        // A deletion that doesn't say which version it was of settles nothing.
        let undated = try LampSyncLibraryManifest().recordingWrite(path, revision: first, replacing: nil, at: 1)
            .removing(gone, at: 2, revision: nil)
        #expect(await !Gate.isAsListed(store, in: undated))
        for changed in [path, gone, try listed.path("new"), try listed.path("D")] {
            let other = store.copy()
            _ = try await other.write(Data("2".utf8), to: changed, condition: .unconditional)
            #expect(await !Gate.isAsListed(other, in: manifest))
        }
    }

    /// Nothing is moved where that can't be said of them, and it is only asked
    /// where a folder is here to be moved.
    @Test func aServerNotAsListedKeepsEveryFolder() async throws {
        try await fixture { c, trash in
            let manifest = try serverHas(["a", "b"]), held = [name("a"): Int64(30), name("b"): 30]
            #expect(try await !count(c, 39, trash, manifest: manifest, isAsListed: nil).asksTheServer)
            let asking = try await count(c, 40, trash, manifest: manifest, isAsListed: nil)
            #expect(asking.asksTheServer && !asking.finishedTheDay && asking.ready.isEmpty)
            let result = try await count(c, 40, trash, manifest: manifest, isAsListed: false)
            #expect(result.finishedTheDay && result.days == held && result.ready.isEmpty && trash.tried == [])
            #expect(try await !count(c, 40, trash, manifest: manifest, isAsListed: nil).asksTheServer)
            #expect(try await count(c, 41, trash, manifest: manifest, isAsListed: nil).asksTheServer)
            #expect(try await count(c, 41, trash, manifest: manifest).moved.count == 2)
            // Nothing of theirs is here any more.
            #expect(try await !count(c, 42, trash, manifest: manifest, isAsListed: nil).asksTheServer)
        }
    }

    /// Nothing says what came of asking, or the check then lacked something.
    /// The folder waits for another day, whichever process checks next.
    @Test func theServerIsAskedOnceADay() async throws {
        try await fixture(["a"]) { c, trash in
            #expect(try await count(c, 40, trash, isAsListed: nil).asksTheServer)
            let gap = try await count(c, 40, trash, records: nil, isAsListed: true)
            #expect(!gap.finishedTheDay && gap.days == [name("a"): 30])
            try await LampLibrary.$fixedMilliseconds.withValue(40 * day) {
                let next = try await LampLibrary(rootURL: c.library.rootURL).countWorkspaceDays(
                    source: c.source, account: "user:a", inUse: [], asking: { [] }, ledgerMerged: true, manifest: .init(),
                    records: .init()) { try trash.take($0) }
                #expect(next.finishedTheDay && next.days == [name("a"): 30] && trash.tried == [])
            }
            #expect(try await count(c, 41, trash, isAsListed: nil).asksTheServer)
        }
    }

    enum InTheWay: CaseIterable {
        case nothing, aGap, aUse, anotherServer, aSourceAskedBack, aPresentation, anUnreadablePresentation, noTrash, aVolume
    }

    /// Presentations are read, and the server is asked, only where nothing
    /// else keeps the folder.
    @Test(arguments: InTheWay.allCases) func theServerIsAskedLast(_ found: InTheWay) async throws {
        try await fixture(["a"]) { c, trash in
            switch found {
            case .anotherServer: try await alsoWaits(c, days: 29)
            case .aPresentation: try deck(c, source: #"{"kind":"writing","id":"a"}"#)
            case .anUnreadablePresentation: try deck(c, source: "{")
            case .aSourceAskedBack:
                let folder = folder("a", in: c)
                try await Task { @LampWritingWorkspaceFiles in
                    var ledger = LampWorkspaceFileLedger.load(in: folder)
                    let key = LampWorkspaceFileLedger.contextKey("away.txt")
                    _ = ledger.noteOffloaded(key)
                    ledger.noteWanted(key)
                    try ledger.save(in: folder)
                }.value
            default: break
            }
            let trusted = Gate.trustedDevice
            let result = try await Gate.$trustedDevice.withValue({ found == .aVolume ? nil : trusted($0) }) {
                if found == .aVolume {
                    try await database(c.library.rootURL).write { try $0.execute(sql: "UPDATE workspace_waits SET folder_inode = 0") }
                }
                return try await count(
                    c, 40, found == .noTrash ? nil : trash, records: found == .aGap ? nil : .init(),
                    inUse: found == .aUse ? ["a"] : [], isAsListed: nil)
            }
            #expect(result.asksTheServer == (found == .nothing))
            #expect(result.ready.isEmpty && result.days[name("a")] != 31)
            #expect(result.finishedTheDay == ![.nothing, .aGap].contains(found))
        }
    }

    /// Nothing that needs the lock can come between the check and the move,
    /// and nothing on the main actor between who uses it and the move.
    @Test func theMoveIsMadeUnderTheLockOnTheMainActor() async throws {
        try await fixture(["a"]) { c, _ in
            let lock = c.library.rootURL.appendingPathComponent(".module-ids.lock").path
            let result = try await LampLibrary.$fixedMilliseconds.withValue(40 * day) {
                try await c.library.countWorkspaceDays(
                    source: c.source, account: "user:a", inUse: [], asking: { [] },
                    ledgerMerged: true, manifest: .init(), records: .init(), isAsListed: true
                ) { url in
                    // Linux's test runner has the main actor on another thread.
                    #if canImport(Darwin)
                    #expect(Thread.isMainThread)
                    #endif
                    let other = open(lock, O_RDWR)
                    #expect(other >= 0 && flock(other, LOCK_EX | LOCK_NB) != 0)
                    close(other)
                    try FileManager.default.removeItem(at: url)
                }
            }
            #expect(result.moved == [name("a")])
        }
    }

    // MARK: - Which folder was counted

    enum PutBack: CaseIterable { case fromTheTrash, madeAnew, fromAnEarlierLamp }

    /// The server still has files of the writing, so the wait goes on without
    /// a folder. One that comes back is given its own 30 days.
    @Test(arguments: PutBack.allCases) func aFolderPutBackStartsOver(_ how: PutBack) async throws {
        try await fixture(["a"]) { c, trash in
            let manifest = try serverHas(["a"])
            #expect(try await count(c, 40, trash, manifest: manifest).moved == [name("a")])
            #expect(try await count(c, 41, trash, manifest: manifest).days == [name("a"): 31])
            switch how {
            case .fromTheTrash:
                try fm.moveItem(at: trash.folder.appendingPathComponent(name("a")), to: folder("a", in: c))
            case .madeAnew:
                try make("a", in: c)
            case .fromAnEarlierLamp:
                try make("a", in: c)
                let now = c.documentsRoot
                let earlier = now.deletingLastPathComponent().appendingPathComponent("Devotionals", isDirectory: true)
                try fm.createDirectory(at: earlier, withIntermediateDirectories: true)
                try fm.moveItem(at: now.appendingPathComponent(name("a")), to: earlier.appendingPathComponent(name("a")))
                try #require(!fm.fileExists(atPath: now.appendingPathComponent(name("a")).path))
                _ = LampWritingWorkspace.root(libraryRootURL: c.library.rootURL)
            }
            try #require(isWhole("a", in: c))
            let next = try await count(c, 42, trash, manifest: manifest)
            #expect(next.finishedTheDay && next.days == [name("a"): 0] && next.ready.isEmpty)
            for t: Int64 in 43...72 { try await count(c, t, trash, manifest: manifest) }
            try? fm.removeItem(at: trash.folder)
            #expect(isWhole("a", in: c) && trash.tried.count == 1)
            #expect(try await count(c, 73, trash, manifest: manifest).moved == [name("a")])
        }
    }

    /// Between two days another folder can take the place of the one counted.
    @Test func anotherFolderInItsPlaceStartsOver() async throws {
        try await fixture { c, trash in
            try fm.moveItem(at: folder("a", in: c), to: c.root.appendingPathComponent("Aside", isDirectory: true))
            try make("a", in: c)
            let result = try await count(c, 40, trash)
            #expect(result.days == [name("a"): 0, name("b"): 31] && result.moved == [name("b")])
            #expect(isWhole("a", in: c))
        }
    }

    /// And between the check and the move.
    @Test func theFolderMovedIsTheOneTheCheckSaw() async throws {
        try await fixture(["a"]) { c, trash in
            let folder = folder("a", in: c), aside = c.root.appendingPathComponent("Aside", isDirectory: true)
            let result = try await Gate.$beforeMove.withValue({
                do {
                    try FileManager.default.moveItem(at: folder, to: aside)
                    try FileManager.default.copyItem(at: aside, to: folder)
                } catch { Issue.record(error) }
            }) { try await count(c, 40, trash) }
            #expect(result.ready == [name("a")] && result.moved.isEmpty && result.unmoved.isEmpty)
            #expect(isWhole("a", in: c) && trash.tried == [])
        }
    }

    /// The same folder, reached through another put in the library's place.
    /// SQLite refuses a database whose file has moved, and Lamp's own check
    /// doesn't need it to.
    @Test func theLibraryIsTheOneWhoseDatabaseIsOpen() async throws {
        try await fixture(["a"]) { c, trash in
            let root = c.library.rootURL, folder = folder("a", in: c)
            let aside = c.root.appendingPathComponent("Aside", isDirectory: true)
            let result = try await Gate.$beforeMove.withValue({
                do {
                    let fm = FileManager.default
                    try fm.moveItem(at: root, to: aside)
                    try fm.createDirectory(at: root, withIntermediateDirectories: true)
                    for part in try fm.contentsOfDirectory(atPath: aside.path) {
                        try fm.moveItem(at: aside.appendingPathComponent(part), to: root.appendingPathComponent(part))
                    }
                } catch { Issue.record(error) }
            }) { try await count(c, 40, trash) }
            #expect(result.ready == [name("a")] && result.moved.isEmpty && trash.tried == [])
            #expect(fm.fileExists(atPath: folder.path))
        }
        for isSame in [false, true] {
            try await fixture(["a"]) { c, trash in
                let root = c.library.rootURL
                let gate = Gate(
                    source: c.source, account: "user:a", ledgerMerged: true, manifest: .init(), records: .init(),
                    root: root, opened: try .init(at: isSame ? root : c.root), files: fm, storageKey: { $0 },
                    turnLedger: { _, _ in })
                let queue = try database(root)
                var attempt: Gate.Attempt?
                let presentations = try Gate.Presentations(of: gate)
                var result = try await gate.count(
                    queue, now: 40 * day, attempt: &attempt, presentations: presentations, mayAsk: false,
                    log: { _, _, _ in }, asking: { [] })
                await gate.remove(&result, on: 40, in: queue, asking: { [] }, presentations: presentations, log: { _, _, _ in }, to: { try trash.take($0) })
                #expect(result.ready == [name("a")] && result.moved == (isSame ? [name("a")] : []))
            }
        }
    }

    /// No folder there can be told from another, so none is moved. One that
    /// comes back where there was none is still known for another.
    @Test func aVolumeWhoseNumbersCannotBeTrustedMovesNothing() async throws {
        try await fixture(["a"]) { c, trash in
            let manifest = try serverHas(["a"])
            try await Gate.$trustedDevice.withValue({ _ in nil }) {
                #expect(try await count(c, 40, trash, manifest: manifest).days == [name("a"): 0])
                try await nearlyDue(c, before: 41)
                for t: Int64 in 41...42 {
                    let over = try await count(c, t, trash, manifest: manifest)
                    #expect(over.ready == [name("a")] && over.moved.isEmpty && over.unmoved.isEmpty)
                }
                #expect(isWhole("a", in: c) && trash.tried == [])
                try fm.removeItem(at: folder("a", in: c))
                #expect(try await count(c, 43, trash, manifest: manifest).days == [name("a"): 31])
                try make("a", in: c)
                #expect(try await count(c, 44, trash, manifest: manifest).days == [name("a"): 0])
            }
        }
    }

    private func inodes(_ c: Client) async throws -> [String: Int64?] {
        try await database(c.library.rootURL).read { db in
            try Row.fetchAll(db, sql: "SELECT source, folder_inode FROM workspace_waits")
                .reduce(into: [:]) { $0[$1["source"]] = .some($1["folder_inode"]) }
        }
    }

    /// The waits have it that the folder went before it does. Lamp may be
    /// stopped before anything more is written, and a folder there again is
    /// then one put back, though it is the very one that was counted.
    @Test func theWaitsHearOfTheMoveBeforeItIsMade() async throws {
        try await fixture(["a"]) { c, trash in
            let root = c.library.rootURL, folder = folder("a", in: c), manifest = try serverHas(["a"])
            let aside = c.root.appendingPathComponent("Aside", isDirectory: true)
            let result = try await LampLibrary.$fixedMilliseconds.withValue(40 * day) {
                try await c.library.countWorkspaceDays(
                    source: c.source, account: "user:a", inUse: [], asking: { [] },
                    ledgerMerged: true, manifest: manifest, records: .init(), isAsListed: true
                ) { url in
                    // As another connection finds it: what is on the disk.
                    let wait = try self.database(root).read { try Row.fetchOne($0, sql: "SELECT * FROM workspace_waits") }
                    #expect(wait?["folder_inode"] as Int64? == nil && wait?["trash_day"] as Int64? == 40)
                    try FileManager.default.moveItem(at: url, to: aside)
                }
            }
            #expect(result.moved == [name("a")])
            try fm.moveItem(at: aside, to: folder)
            #expect(try await count(c, 41, trash, manifest: manifest).days == [name("a"): 0])
        }
    }

    /// A database that takes no word of a move gets none made, and one that
    /// can't be told of a failed one starts the days again. Both are logged.
    @Test(arguments: [true, false]) func whatCannotBeWrittenDownIsSaid(atOnce: Bool) async throws {
        try await fixture(["a"]) { c, trash in
            let said = LogLines()
            trash.fail(name("a"), .refuses)
            try await database(c.library.rootURL).write {
                try $0.execute(sql: """
                    CREATE TRIGGER stop BEFORE UPDATE ON workspace_waits WHEN NEW.folder_inode IS \(atOnce ? "" : "NOT") NULL
                    BEGIN SELECT RAISE(ABORT, 'full'); END
                    """)
            }
            let result = try await count(c, 40, trash, log: { _, message, _ in said.add(message) })
            #expect(result.moved.isEmpty && result.unmoved.count == (atOnce ? 0 : 1) && isWhole("a", in: c))
            #expect(trash.tried.count == (atOnce ? 0 : 1))
            #expect(said.all.contains("What became of a deleted writing's folder couldn't be written down"))
            try await database(c.library.rootURL).write { try $0.execute(sql: "DROP TRIGGER stop") }
            if !atOnce { #expect(try await count(c, 41, trash).days == [name("a"): 0]) }
        }
    }

    /// With the folder nowhere to be seen, for once, nothing says that the move
    /// failed. The very one that was counted may be put back.
    @Test(arguments: [true, false]) func aMoveThatCannotBeSeenIsNotTakenBack(itThrew: Bool) async throws {
        try await fixture(["a"]) { c, trash in
            let folder = folder("a", in: c), all = c.documentsRoot, manifest = try serverHas(["a"])
            let aside = c.root.appendingPathComponent("Aside", isDirectory: true), said = LogLines()
            let result = try await LampLibrary.$fixedMilliseconds.withValue(40 * day) {
                try await c.library.countWorkspaceDays(
                    source: c.source, account: "user:a", inUse: [], asking: { [] },
                    ledgerMerged: true, manifest: manifest, records: .init(), log: { _, message, _ in said.add(message) },
                    isAsListed: true
                ) { url in
                    let fm = FileManager.default
                    try fm.moveItem(at: url, to: aside)
                    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: all.path)
                    if itThrew { throw CocoaError(.fileWriteUnknown) }
                }
            }
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: all.path)
            // The person hears of it only where the move said that it failed.
            #expect(result.moved.isEmpty && result.unmoved.count == (itThrew ? 1 : 0))
            #expect(said.all.contains("Whether a deleted writing's folder went to the Trash couldn't be seen") == !itThrew)
            try fm.moveItem(at: aside, to: folder)
            #expect(try await count(c, 41, trash, manifest: manifest).days == [name("a"): 0])
            #expect(trash.tried == [])
        }
    }

    enum Occupant: CaseIterable { case aFolder, aLink, aFile, theSame }

    /// What is at the old path right after the move can be another. Only the
    /// very folder that was counted says that the move failed.
    @Test(arguments: Occupant.allCases) func anotherAtTheOldPathIsNotTheOneThatWent(_ occupant: Occupant) async throws {
        try await fixture(["a"]) { c, trash in
            let folder = folder("a", in: c), manifest = try serverHas(["a"])
            let aside = c.root.appendingPathComponent("Aside", isDirectory: true)
            let result = try await LampLibrary.$fixedMilliseconds.withValue(40 * day) {
                try await c.library.countWorkspaceDays(
                    source: c.source, account: "user:a", inUse: [], asking: { [] },
                    ledgerMerged: true, manifest: manifest, records: .init(), isAsListed: true
                ) { url in
                    let fm = FileManager.default
                    try fm.moveItem(at: url, to: aside)
                    switch occupant {
                    case .aFolder: try fm.copyItem(at: aside, to: url)
                    case .aLink: try fm.createSymbolicLink(at: url, withDestinationURL: aside)
                    case .aFile: try Data("a".utf8).write(to: url)
                    case .theSame: try fm.moveItem(at: aside, to: url)
                    }
                }
            }
            #expect(result.moved == (occupant == .theSame ? [] : [name("a")]))
            #expect(result.unmoved.count == (occupant == .theSame ? 1 : 0))
            let counted = try await inodes(c)[c.source] ?? nil
            #expect((counted == nil) == (occupant != .theSame))
            guard occupant == .aFolder else { return }
            try #require(fm.fileExists(atPath: folder.path))
            #expect(try await count(c, 41, trash, manifest: manifest).days == [name("a"): 0])
        }
    }

    /// A move that failed while the clock was far ahead doesn't hold the
    /// folder until the day it showed, by this server's wait or another's.
    @Test(arguments: [true, false]) func aFailedMoveIsForgottenWithTheClockThatDatedIt(isHere: Bool) async throws {
        try await fixture(["a"]) { c, trash in
            trash.fail(name("a"), .refuses)
            #expect(try await count(c, 400, trash).unmoved.count == 1)
            trash.fail(name("a"), nil)
            if !isHere {
                // Its own days went on as they should, and only the try is off.
                try await database(c.library.rootURL).write {
                    try $0.execute(sql: "UPDATE workspace_waits SET days = 5, last_day = 40")
                }
            }
            #expect(try await count(c, 41, trash).days == [name("a"): isHere ? 0 : 6])
            try await nearlyDue(c, before: 72)
            #expect(try await count(c, 72, trash).moved == [name("a")])
        }
    }

    /// The folder is the same one for every server, and so is its going.
    @Test func everyServersWaitHearsThatTheFolderWent() async throws {
        try await fixture(["a"]) { c, trash in
            // Its days are over at another server too, which had the writing.
            try await alsoWaits(c, days: 31)
            let before = try await inodes(c)
            #expect(before.count == 2 && before.values.allSatisfy { ($0 ?? 0) > 0 })
            trash.fail(name("a"), .refuses)
            #expect(try await count(c, 40, trash).unmoved.keys.sorted() == [name("a")])
            #expect(try await inodes(c) == before)
            trash.fail(name("a"), nil)
            // Nor does the other server's check try it again that day.
            let second = try await LampLibrary.$fixedMilliseconds.withValue(40 * day) {
                try await c.library.countWorkspaceDays(
                    source: "second", account: "user:a", inUse: [], asking: { [] }, ledgerMerged: true, manifest: .init(),
                    records: .init(), isAsListed: true) { try trash.take($0) }
            }
            #expect(second.ready == [name("a")] && second.moved.isEmpty && trash.tried.count == 1)
            #expect(try await count(c, 41, trash).moved == [name("a")])
            #expect(try await inodes(c) == [c.source: nil, "second": nil])
        }
    }

    /// "second" had the writing too, and has counted `days` of the wait.
    private func alsoWaits(_ c: Client, days: Int64) async throws {
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, "a", at: 90_000)
        try await c.library.mergePersonalDeletionLedger(ledger, lastSyncedAt: "second", account: "user:a")
        try await database(c.library.rootURL).write {
            try $0.execute(sql: """
                INSERT INTO workspace_waits
                SELECT 'second', account, folder, id, present_since, deleted_at, last_day, ?, rule, folder_inode, trash_day
                FROM workspace_waits
                """, arguments: [days])
        }
    }

    enum Refusal: CaseIterable { case aPresentation, anUnreadablePresentation, aServerNotAsListed, aGap }

    /// A day on which this server's check refuses the folder is no last day of
    /// its wait, though it had been over, so another server's check that knows
    /// nothing of it can't go by it.
    @Test(arguments: Refusal.allCases, [30, 31] as [Int64])
    func aServerThatRefusesAFolderHoldsItEverywhere(_ refusal: Refusal, days: Int64) async throws {
        try await fixture(["a"]) { c, trash in
            try await alsoWaits(c, days: 30)
            try await database(c.library.rootURL).write {
                try $0.execute(sql: "UPDATE workspace_waits SET days = ? WHERE source <> 'second'", arguments: [days])
            }
            var manifest = LampSyncLibraryManifest()
            let decks = LampPresentationDeckSync.decksDirectory(in: c.library.rootURL)
            switch refusal {
            case .aPresentation: try deck(c, source: #"{"kind":"writing","id":"a"}"#)
            case .anUnreadablePresentation:
                manifest = try manifest.recordingWrite(LampSyncFolderLayout.deckPath(deckID: "d"), revision: "v", replacing: nil, at: 1)
            case .aServerNotAsListed, .aGap: break
            }
            let here = try await count(
                c, 40, trash, manifest: manifest, records: refusal == .aGap ? nil : .init(),
                isAsListed: refusal != .aServerNotAsListed)
            #expect(here.days == [name("a"): 30] && here.ready.isEmpty)
            // The other server's never knew of it.
            try? fm.removeItem(at: decks)
            let there = try await second(c, 40, trash)
            #expect(there.days == [name("a"): 31] && there.ready.isEmpty && trash.tried == [])
            // Once it no longer refuses, the folder goes.
            #expect(try await count(c, 41, trash).moved == [name("a")])
        }
    }

    /// The pass stopped while it asked the server, whose wait was over before.
    /// Another server's check then finishes its own, and can't go by it.
    @Test(arguments: [30, 31] as [Int64]) func aServerStillBeingAskedHoldsTheFolderEverywhere(days: Int64) async throws {
        try await fixture(["a"]) { c, trash in
            try await alsoWaits(c, days: 30)
            try await database(c.library.rootURL).write {
                try $0.execute(sql: "UPDATE workspace_waits SET days = ? WHERE source <> 'second'", arguments: [days])
            }
            #expect(try await count(c, 40, trash, isAsListed: nil).asksTheServer)
            let there = try await second(c, 40, trash)
            #expect(there.days == [name("a"): 31] && there.ready.isEmpty && trash.tried == [])
            #expect(isWhole("a", in: c))
            // A yes finishes the wait that same day.
            #expect(try await count(c, 41, trash, isAsListed: nil).asksTheServer)
            #expect(try await count(c, 41, trash).moved == [name("a")])
        }
    }

    /// The check at "second", which knows nothing of the first server.
    private func second(_ c: Client, _ t: Int64, _ trash: TestTrash) async throws -> Gate.Result {
        try await LampLibrary.$fixedMilliseconds.withValue(t * day) {
            try await c.library.countWorkspaceDays(
                source: "second", account: "user:a", inUse: [], asking: { [] }, ledgerMerged: true, manifest: .init(),
                records: .init(), isAsListed: true) { try trash.take($0) }
        }
    }

    private func serverHas(_ ids: [String]) throws -> LampSyncLibraryManifest {
        try ids.reduce(LampSyncLibraryManifest()) { manifest, id in
            try manifest.recordingWrite("Workspaces/Writing/\(name(id))/Context/a.txt", revision: "v", replacing: nil, at: 1)
        }
    }

    // MARK: - What keeps a folder

    /// An answer to who uses what is good for one move.
    @Test(arguments: [true, false]) func whoUsesAWritingIsAskedAgainBeforeEachMove(known: Bool) async throws {
        try await fixture(["a", "b", "c"]) { c, trash in
            let result = try await count(c, 40, trash, asking: {
                trash.holds(LampWritingWorkspaceLayout.directoryName(for: "a")) ? (known ? ["b"] : nil) : []
            })
            #expect(result.ready == [name("a"), name("b"), name("c")])
            #expect(result.moved == (known ? [name("a"), name("c")] : [name("a")]))
            #expect(trash.tried.contains(name("b")) == false && result.unmoved.isEmpty)
            #expect(isWhole("b", in: c) && isWhole("c", in: c) == !known)
        }
    }

    enum Returned: CaseIterable { case aRow, anotherCaseOfTheRow, aSave, aMove, aNewDeletion, aPresence, aFolderCopy }

    /// Written straight to the database, as nothing in Lamp can under the lock.
    @Test(arguments: Returned.allCases) func aWritingBackByTheMoveKeepsItsFolder(as returned: Returned) async throws {
        try await fixture { c, trash in
            let root = c.library.rootURL, folder = folder("a", in: c)
            let row = LampDevotional(
                id: returned == .anotherCaseOfTheRow ? "A" : returned == .aFolderCopy ? "n" : "a", moduleID: LampPersonalModule.writing.id,
                moduleName: "Writing", title: "Back", content: "Body")
            // A library of its own makes the row, so that its columns are right.
            let spare = LampLibrary(rootURL: c.root.appendingPathComponent("Spare"))
            try await spare.savePersonalDevotional(row)
            let spareFile = LampLibrary.userDatabaseURL(inLibraryAt: spare.rootURL).path
            @Sendable func addRow(_ queue: DatabaseQueue) throws {
                try queue.writeWithoutTransaction { db in
                    try db.execute(sql: "ATTACH ? AS spare", arguments: [spareFile])
                    try db.execute(sql: "INSERT OR IGNORE INTO personal_devotionals SELECT * FROM spare.personal_devotionals")
                }
            }
            let result = try await Gate.$beforeMove.withValue({
                do {
                    let queue = try self.database(root)
                    switch returned {
                    case .aRow, .anotherCaseOfTheRow:
                        try addRow(queue)
                    case .aSave:
                        guard case .recorded(.awaitsItsWriting) = LampDocumentSaver.person(
                            writingID: "a", inLibraryAt: root).record(folder, at: 95_000)
                        else { Issue.record("waits for its writing"); return }
                    case .aMove:
                        try queue.write { try $0.execute(sql: "INSERT OR IGNORE INTO writing_file_moves (old_id, new_id) VALUES ('a', 'n')") }
                    case .aFolderCopy:
                        try addRow(queue)
                        try queue.write { try LampWorkspaceCopies.record($0, from: "a", to: "n") }
                    case .aNewDeletion:
                        try queue.write { try $0.execute(sql: "UPDATE personal_sync_ledger SET deleted_at = 95000 WHERE item_key = 'a'") }
                    case .aPresence:
                        try queue.write { try $0.execute(sql: "UPDATE personal_sync_ledger SET present_since = 95000 WHERE item_key = 'a'") }
                    }
                } catch { Issue.record(error) }
            }) { try await count(c, 40, trash) }
            #expect(result.ready == [name("a"), name("b")])
            #expect(result.moved == [name("b")] && trash.tried == [name("b")] && result.unmoved.isEmpty)
            #expect(isWhole("a", in: c))
        }
    }

    /// Sync's ledger can hold only one of them, so the other's folder would be
    /// fetched back.
    @Test func twoSpellingsOfOneIDKeepBothFolders() async throws {
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        try #require(composed == decomposed && name(composed) != name(decomposed))
        try await fixture([composed, "b"]) { c, trash in
            try make(decomposed, in: c)
            try await database(c.library.rootURL).write {
                try $0.execute(sql: """
                    INSERT INTO personal_sync_ledger (kind, item_key, present_since, deleted_at)
                    SELECT kind, ?, present_since, deleted_at FROM personal_sync_ledger WHERE item_key = 'b'
                    """, arguments: [decomposed])
            }
            let result = try await count(c, 40, trash)
            #expect(result.gaps.isEmpty && result.days == [name("b"): 31] && result.moved == [name("b")])
            #expect(isWhole(composed, in: c) && isWhole(decomposed, in: c))
        }
    }

    enum Swapped: CaseIterable { case theFolder, theWay, aFile }

    @Test(arguments: Swapped.allCases) func aLinkOrAFileIsNeverMoved(in swapped: Swapped) async throws {
        try await fixture(["a"]) { c, trash in
            let folder = folder("a", in: c), all = c.documentsRoot
            let aside = c.root.appendingPathComponent("Aside", isDirectory: true)
            let result = try await Gate.$beforeMove.withValue({
                do {
                    let fm = FileManager.default
                    switch swapped {
                    case .theFolder:
                        try fm.moveItem(at: folder, to: aside)
                        try fm.createSymbolicLink(at: folder, withDestinationURL: aside)
                    case .theWay:
                        try fm.moveItem(at: all, to: aside)
                        try fm.createSymbolicLink(at: all, withDestinationURL: aside)
                    case .aFile:
                        try fm.removeItem(at: folder)
                        try Data("a".utf8).write(to: folder)
                    }
                } catch { Issue.record(error) }
            }) { try await count(c, 40, trash) }
            #expect(result.ready == [name("a")] && result.moved.isEmpty && result.unmoved.isEmpty)
            #expect(trash.tried == [])
            #expect(fm.fileExists(atPath: folder.path))
        }
    }

    enum Presentation: CaseIterable {
        case ofTheWriting, ofItInAnotherCase, copiedByHand
        case fromALaterLamp, unreadable, brokenPages, aLink, savedDuringTheCheck
        case onlyOnTheServer, newerOnTheServer, neverAgreed, changedHereSince, agreedByAnotherAccount
        case ofAnotherWriting, ofScripture, ofNothing, sameOnTheServer

        var keeps: Bool {
            switch self {
            case .ofAnotherWriting, .ofScripture, .ofNothing, .sameOnTheServer: false
            default: true
            }
        }

        /// Whether it is known to be of the first writing only.
        var isNamed: Bool {
            switch self {
            case .ofTheWriting, .ofItInAnotherCase, .copiedByHand: true
            default: false
            }
        }
    }

    /// Its pages can be drawn from the folder. One that can't be read, here or
    /// on the server, could be of any writing.
    @Test(arguments: Presentation.allCases) func aPresentationKeepsItsWritingsFolder(_ presentation: Presentation) async throws {
        try await fixture { c, trash in
            var manifest = LampSyncLibraryManifest(), records = LampSyncFileRecords()
            let decks = LampPresentationDeckSync.decksDirectory(in: c.library.rootURL)
            let path = try LampSyncFolderLayout.deckPath(deckID: "d")
            var saveNow: @Sendable () -> Void = {}
            switch presentation {
            case .ofTheWriting: try deck(c, source: #"{"kind":"writing","id":"a"}"#)
            case .ofItInAnotherCase: try deck(c, source: #"{"kind":"devotional","id":"A"}"#)
            case .copiedByHand: try deck(c, "d copy", source: #"{"kind":"writing","id":"a"}"#)
            case .fromALaterLamp: try deck(c, source: #"{"kind":"essay","id":"z","more":1}"#)
            case .ofAnotherWriting: try deck(c, source: #"{"kind":"writing","id":"z"}"#)
            case .ofScripture: try deck(c, source: #"{"kind":"scripture","id":"a"}"#)
            case .ofNothing: try deck(c, source: "null")
            case .unreadable: try deck(c, source: "{")
            case .brokenPages:
                try deck(c, source: "null")
                try Data(#"{"id":"d","source":null,"slides":7}"#.utf8).write(to: decks.appendingPathComponent("d.lampdeck"))
            case .aLink:
                try fm.createDirectory(at: decks, withIntermediateDirectories: true)
                try fm.createSymbolicLink(
                    at: decks.appendingPathComponent("d.lampdeck"), withDestinationURL: c.root.appendingPathComponent("away"))
            case .savedDuringTheCheck:
                try deck(c, source: "null")
                saveNow = {
                    try? Self.deck(source: #"{"kind":"writing","id":"a"}"#)
                        .write(to: decks.appendingPathComponent("d.lampdeck"), options: .atomic)
                }
            case .onlyOnTheServer:
                manifest = try manifest.recordingWrite(path, revision: "v", replacing: nil, at: 1)
            case .newerOnTheServer, .neverAgreed, .changedHereSince, .agreedByAnotherAccount, .sameOnTheServer:
                let data = try deck(c, source: "null")
                manifest = try manifest.recordingWrite(path, revision: "\"2\"", replacing: nil, at: 1)
                guard presentation != .neverAgreed else { break }
                records.recordUpload(
                    path, in: c.source,
                    digest: presentation == .changedHereSince ? "other" : LampSyncContentRevision.digest(for: data),
                    revision: presentation == .newerOnTheServer ? "\"1\"" : "\"2\"")
                records.sources[c.source]?.account = presentation == .agreedByAnotherAccount ? "user:b" : "user:a"
            }
            let result = try await Gate.$beforeMove.withValue(saveNow) {
                try await count(c, 40, trash, manifest: manifest, records: records)
            }
            let goes: Set<String> = !presentation.keeps ? [name("a"), name("b")] : presentation.isNamed ? [name("b")] : []
            #expect(result.ready == (presentation == .savedDuringTheCheck ? [name("a"), name("b")] : goes))
            #expect(result.moved == goes && result.unmoved.isEmpty)
            #expect(isWhole("a", in: c) == presentation.keeps)
        }
    }

    enum Sources: CaseIterable {
        case letGo, back
        case askedBack, letGoDuringTheCheck, askedBackDuringTheCheck, unreadableList, aLaterLampsList
    }

    /// One let go to the server stays there, as the person was told. With the
    /// folder goes what kept Lamp to that server.
    @Test(arguments: [Sources.letGo, .back]) func aSourceOnlyOnTheServerKeepsNoFolder(_ sources: Sources) async throws {
        try await sourcesDecide(sources, stays: false)
    }

    /// The request is in the folder's list alone, and so is all that says what
    /// became of its sources.
    @Test(arguments: Sources.allCases.filter { $0 != .letGo && $0 != .back })
    func aSourceAskedBackKeepsItsFolder(_ sources: Sources) async throws {
        try await sourcesDecide(sources, stays: true)
    }

    private func sourcesDecide(_ sources: Sources, stays: Bool) async throws {
        try await fixture { c, trash in
            let folder = folder("a", in: c), root = c.library.rootURL
            let manifest = try serverHas(["a", "b"])
            let list = folder.appendingPathComponent(".lamp/sync-files.json")
            func note(_ name: String, wanted: Bool) async throws -> Data {
                try await Task { @LampWritingWorkspaceFiles in
                    var ledger = LampWorkspaceFileLedger.load(in: folder)
                    let key = LampWorkspaceFileLedger.contextKey(name)
                    _ = ledger.noteOffloaded(key)
                    if wanted { ledger.noteWanted(key) }
                    try ledger.save(in: folder)
                    return try Data(contentsOf: list)
                }.value
            }
            var later: Data?
            switch sources {
            case .letGo: _ = try await note("away.txt", wanted: false)
            case .back: _ = try await note("a.txt", wanted: true)
            case .askedBack: _ = try await note("away.txt", wanted: true)
            case .letGoDuringTheCheck:
                later = try await note("away.txt", wanted: false)
                try fm.removeItem(at: list)
            case .askedBackDuringTheCheck:
                later = try await note("away.txt", wanted: true)
                _ = try await note("away.txt", wanted: false)
            case .unreadableList:
                _ = try await note("a.txt", wanted: true)
                later = Data("{".utf8)
            case .aLaterLampsList:
                _ = try await note("a.txt", wanted: true)
                later = Data(#"{"formatVersion":2}"#.utf8)
            }
            let result = try await Gate.$beforeMove.withValue({ [later] in
                try? later?.write(to: list, options: .atomic)
            }) { try await count(c, 40, trash, manifest: manifest) }
            #expect(result.ready == [name("a"), name("b")] && result.unmoved.isEmpty)
            #expect(result.moved == (stays ? [name("b")] : [name("a"), name("b")]))
            #expect(isWhole("a", in: c) == stays)
            #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: root).isConfirmedEmpty == (!stays || sources == .aLaterLampsList))
            // A list that can't be read is never one with nothing on it.
            let isUnknown = sources == .unreadableList || sources == .aLaterLampsList
            for (id, count) in [("a", isUnknown ? nil : stays ? 1 : 0), ("b", 0)] {
                #expect(await LampWorkspaceSources.countOnlyOnTheServer(ofWriting: id, inLibraryAt: root) == count)
            }
            #expect(await LampWorkspaceSources.countOnlyOnTheServer(ofWriting: "a", askedBackToo: false, inLibraryAt: root)
                == (isUnknown ? nil : sources == .letGoDuringTheCheck ? 1 : 0))
            guard sources == .askedBack else { return }
            // Nor on any later day.
            let next = try await count(c, 41, trash, manifest: manifest)
            #expect(next.ready.contains(name("a")) && next.moved.isEmpty && isWhole("a", in: c))
        }
    }

    enum NoList: CaseIterable { case noFolder, aLink, aFile, aLaterLampsList, noList }

    /// A person about to delete the writing is told of none only where Lamp
    /// could look.
    @Test(arguments: NoList.allCases) func onlyAFolderThatCanBeReadHasNoSourcesAway(_ found: NoList) async throws {
        try await fixture(["a"]) { c, _ in
            let folder = folder("a", in: c), aside = c.root.appendingPathComponent("Aside", isDirectory: true)
            switch found {
            case .noList: break
            case .aLaterLampsList:
                let list = LampWorkspaceFileLedger.url(in: folder)
                try fm.createDirectory(at: list.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(#"{"formatVersion":2}"#.utf8).write(to: list)
            case .noFolder, .aLink, .aFile:
                try fm.moveItem(at: folder, to: aside)
                if found == .aLink { try fm.createSymbolicLink(at: folder, withDestinationURL: aside) }
                if found == .aFile { try Data("a".utf8).write(to: folder) }
            }
            #expect(await LampWorkspaceSources.countOnlyOnTheServer(ofWriting: "a", inLibraryAt: c.library.rootURL)
                == ([.noFolder, .noList].contains(found) ? 0 : nil))
        }
    }

    // MARK: - A move that fails

    @Test(arguments: [TestTrash.Fault.refuses, .saysItMoved]) func aFailedMoveTouchesNothingAndIsTriedTheNextDay(
        fault: TestTrash.Fault
    ) async throws {
        try await fixture { c, trash in
            trash.fail(name("a"), fault)
            try Data("# Dawn\n\nWords".utf8)
                .write(to: folder("a", in: c).appendingPathComponent(LampWritingWorkspace.draftFilename))
            let result = try await count(c, 40, trash)
            #expect(result.unmoved == [name("a"): .init(
                title: "Dawn", reason: fault == .refuses ? "The disk is full." : "The folder is still in its place.")])
            #expect(result.moved == [name("b")])
            #expect(isWhole("a", in: c))

            // Not again that day.
            #expect(try await count(c, 40, trash).unmoved.isEmpty)
            #expect(trash.tried == [name("a"), name("b")])

            #expect(try await count(c, 41, trash).unmoved.keys.sorted() == [name("a")])
            #expect(isWhole("a", in: c))
            trash.fail(name("a"), nil)
            let last = try await count(c, 42, trash)
            #expect(last.moved == [name("a")] && last.unmoved.isEmpty && last.finishedTheDay)
        }
    }

    @Test func aFailedMoveIsNotTriedAgainWithTheClockSetBack() async throws {
        try await fixture(["a"]) { c, trash in
            trash.fail(name("a"), .refuses)
            var tried: [Int] = []
            for t: Int64 in [40, 41, 40, 41, 12, 41, 42] {
                try await count(c, t, trash)
                tried.append(trash.tried.count)
            }
            #expect(tried == [1, 2, 2, 2, 2, 2, 3])
        }
    }

    @Test func aFolderThatWentIsMovedWhateverWasThrown() async throws {
        try await fixture { c, trash in
            trash.fail(name("a"), .throwsOnceMoved)
            let result = try await count(c, 40, trash)
            #expect(result.moved == [name("a"), name("b")] && result.unmoved.isEmpty)
        }
    }

    @Test func aStoppedPassMovesNoMore() async throws {
        try await fixture { c, trash in
            let running = Task { @MainActor in
                try await Gate.$beforeMove.withValue({ withUnsafeCurrentTask { $0?.cancel() } }) {
                    try await count(c, 40, trash)
                }
            }
            _ = try? await running.value
            // The one under way when it was stopped is finished.
            #expect(trash.tried == [name("a")] && isWhole("b", in: c))
        }
    }

    /// A log may be read by anyone, so its message names no folder.
    @Test func theLogCountsWhatMoved() async throws {
        try await fixture(["a", "b", "c"]) { c, trash in
            trash.fail(name("a"), .refuses)
            try deck(c, source: #"{"kind":"writing","id":"b"}"#)
            let said = LogLines()
            try await count(c, 40, trash, log: { _, message, _ in said.add(message) })
            #expect(said.all == [
                "A deleted writing's folder couldn't be moved to the Trash",
                "Deleted writings' folders moved to the Trash 1, not movable 1, kept 0",
            ])
        }
    }

    private final class LogLines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        var all: [String] { lock.withLock { lines } }
        func add(_ line: String) { lock.withLock { lines.append(line) } }
    }
}

// MARK: - What sync does afterwards

extension LampDeletedWritingFilesSyncTests {
    /// Passes a day apart, the second of which ends the folder's wait.
    private func moved(
        _ client: Client, _ work: (_ trash: TestTrash, _ later: Int) async throws -> Void
    ) async throws {
        let trash = TestTrash(client.root.appendingPathComponent("Trash", isDirectory: true))
        try await LampSyncWorkspaceGate.trustingFiles {
            try await moved(client, to: trash)
            try await work(trash, day + 2 * 86_400)
        }
    }

    private func moved(_ client: Client, to trash: TestTrash) async throws {
        let oneDay = 86_400
        // The passes before these didn't say who they were, so the first that
        // does can't count a day yet.
        try await at(day + oneDay) { for _ in 1...2 { try await dailyPass(client, trash) } }
        try await lastDayIsNext(client, after: day + oneDay)
        try await at(day + 2 * oneDay) {
            try await dailyPass(client, trash)
            #expect(client.lastResult?.workspaceGate?.moved == [LampWritingWorkspaceLayout.directoryName(for: "w")])
            #expect(!FileManager.default.fileExists(atPath: workspace(client).path))
        }
    }

    /// As though every day but one had been counted by `second`.
    private func lastDayIsNext(_ client: Client, after second: Int) async throws {
        let now = (Int64(Self.start) + Int64(second)) / 86_400
        let db = try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
        try await db.write {
            try $0.execute(sql: "UPDATE workspace_waits SET days = 30, last_day = ?", arguments: [now])
            // The passes before these didn't say who they were.
            try $0.execute(sql: "DELETE FROM workspace_servers WHERE account = ''")
        }
    }

    private func dailyPass(
        _ client: Client, _ trash: TestTrash, open: Set<String>? = [], known: Set<String> = [], second: MemoryStore? = nil
    ) async throws {
        _ = try await client.pass(
            syncsWorkspaceFiles: true, secondStore: second, account: "user:a",
            trash: { try trash.take($0) }, openWritings: { open }, knownOpen: known)
        #expect(client.lastOutcome?.failures == [])
    }

    /// The server's copies stay as they are, whoever syncs and wherever.
    @Test func aFolderInTheTrashIsNeitherFetchedNorSentNorRecordedAsDeleted() async throws {
        try await deletedWriting { deleter, other in
            let before = try members(deleter.store), stored = deleter.store.paths
            try #require(before.isSuperset(of: ["Context/Notes.txt", "Context/Maps.txt", "Conversations/native-chat-claude.json"]))
            try await moved(deleter) { trash, now in
                @MainActor func isSettled() async throws {
                    #expect(try ours(deleter) == [])
                    #expect(try members(deleter.store) == before)
                    #expect(try manifest(deleter.store).tombstones.filter { $0.path.hasPrefix(member("")) } == [])
                    #expect(deleter.store.paths.filter { $0.hasPrefix(member("")) } == stored.filter { $0.hasPrefix(member("")) })
                    #expect(!FileManager.default.fileExists(atPath: workspace(deleter).path))
                    #expect(try await removalsWaiting(deleter) == [])
                }
                try await isSettled()
                try await at(now + 10) {
                    for _ in 1...2 {
                        deleter.store.forgetAsked()
                        try await dailyPass(deleter, trash)
                        try await isSettled()
                        #expect(deleter.store.asked.filter { $0.hasPrefix(member("")) } == [])
                    }
                }
                // A server first met now is sent nothing and told nothing, and
                // what it has of the writing stays there.
                let second = MemoryStore(), third = try Client(sharing: second)
                defer { third.remove() }
                try await at(now + 20) {
                    try await save("Theirs", at: now + 11, on: third)
                    try await pass(third)
                    try await attach("Theirs.txt", on: third)
                    try await pass(third)
                    try await third.library.deletePersonalDevotional(id: "w")
                    try await pass(third)
                    let theirs = second.paths.filter { $0.hasPrefix(member("")) }, counted = try members(second)
                    try #require(counted.contains("Context/Theirs.txt"))
                    for _ in 1...2 {
                        second.forgetAsked()
                        try await dailyPass(deleter, trash, second: second)
                        #expect(second.asked.filter { $0.hasPrefix(member("")) } == [])
                        #expect(try ours(deleter) == [])
                        #expect(second.paths.filter { $0.hasPrefix(member("")) } == theirs)
                        #expect(try members(second) == counted)
                        #expect(try manifest(second).tombstones.filter { $0.path.hasPrefix(member("")) } == [])
                        #expect(!FileManager.default.fileExists(atPath: workspace(deleter).path))
                    }
                }
                try await at(now + 86_400) {
                    try await dailyPass(deleter, trash)
                    try await isSettled()
                }
                #expect(trash.tried == [LampWritingWorkspaceLayout.directoryName(for: "w")])
                // The other Mac's own copy is its own to move.
                let kept = contents(other)
                try await at(now + 86_410) {
                    for _ in 1...2 { try await pass(other) }
                    #expect(contents(other) == kept)
                }
            }
        }
    }

    /// A folder's listing says nothing of a presentation another Mac has just
    /// changed, so the file itself is asked before the move.
    @Test(arguments: [true, false]) func aPresentationChangedInAFolderKeepsTheFolder(isChanged: Bool) async throws {
        let store = MemoryStore(listsRevisions: false)
        try await deletedWriting(store: store) { deleter, _ in
            let oneDay = 86_400, decks = LampPresentationDeckSync.decksDirectory(in: deleter.library.rootURL)
            let path = try LampSyncFolderLayout.deckPath(deckID: "d")
            let trash = TestTrash(deleter.root.appendingPathComponent("Trash", isDirectory: true))
            try await LampSyncWorkspaceGate.trustingFiles {
                try await at(day + oneDay) {
                    try FileManager.default.createDirectory(at: decks, withIntermediateDirectories: true)
                    try LampSyncWorkspaceRemovalTests.deck(source: "null").write(to: decks.appendingPathComponent("d.lampdeck"))
                    for _ in 1...2 { try await dailyPass(deleter, trash) }
                    try #require(try manifest(store).entry(at: path)?.isMember == true)
                }
                try await lastDayIsNext(deleter, after: day + oneDay)
                if isChanged {
                    _ = try await store.write(
                        LampSyncWorkspaceRemovalTests.deck(source: #"{"kind":"writing","id":"w"}"#), to: path, condition: .unconditional)
                }
                for later in 2...3 {
                    try await at(day + later * oneDay) { try await dailyPass(deleter, trash) }
                    #expect(trash.tried.count == (isChanged ? 0 : 1))
                }
            }
        }
    }

    /// Another Mac sends a writing before the bundle that says so.
    @Test(arguments: [true, false]) func aWritingSentBeforeItsBundleKeepsTheFolder(isChanged: Bool) async throws {
        let store = MemoryStore(listsRevisions: false)
        try await deletedWriting(store: store) { deleter, _ in
            let oneDay = 86_400, path = "Writing/writing.lamp"
            let trash = TestTrash(deleter.root.appendingPathComponent("Trash", isDirectory: true))
            try await LampSyncWorkspaceGate.trustingFiles {
                try await at(day + oneDay) {
                    try await save("Kept", id: "kept", at: day + oneDay, on: deleter)
                    for _ in 1...3 { try await dailyPass(deleter, trash) }
                    try #require(try manifest(store).entry(at: path)?.isMember == true)
                }
                try await lastDayIsNext(deleter, after: day + oneDay)
                if isChanged {
                    _ = try await store.write(#require(store.body(at: path)), to: path, condition: .unconditional)
                }
                try await at(day + 2 * oneDay) {
                    for _ in 1...2 { try await dailyPass(deleter, trash) }
                    #expect(trash.tried.count == (isChanged ? 0 : 1))
                }
            }
        }
    }

    /// Another version of the bundle can say that the writing is back.
    @Test func moreThanOneVersionOfTheBundleKeepsEveryFolder() async throws {
        let store = LampSyncLibraryPassSettingsTests.VersionedStore()
        try await deletedWriting(store: store) { deleter, _ in
            let oneDay = 86_400
            let trash = TestTrash(deleter.root.appendingPathComponent("Trash", isDirectory: true))
            try await LampSyncWorkspaceGate.trustingFiles {
                try await at(day + oneDay) { for _ in 1...2 { try await dailyPass(deleter, trash) } }
                try await lastDayIsNext(deleter, after: day + oneDay)
                store.arrive(try LampSyncSettingsBundle(macSettings: Data("other Mac".utf8)).encoded())
                try await at(day + 2 * oneDay) {
                    for _ in 1...2 { try await dailyPass(deleter, trash) }
                    #expect(trash.tried == [])
                }
                try #require(try await !store.hasVersions(path: LampSyncSettingsStore.path))
                try await at(day + 3 * oneDay) { try await dailyPass(deleter, trash) }
                #expect(trash.tried.count == 1)
            }
        }
    }

    /// Nor when it comes only once the pass has read the bundle.
    @Test func aVersionThatComesDuringTheCheckKeepsEveryFolder() async throws {
        let store = LampSyncLibraryPassSettingsTests.VersionedStore()
        try await deletedWriting(store: store) { deleter, _ in
            let oneDay = 86_400
            let trash = TestTrash(deleter.root.appendingPathComponent("Trash", isDirectory: true))
            let other = try LampSyncSettingsBundle(macSettings: Data("other Mac".utf8)).encoded()
            try await LampSyncWorkspaceGate.trustingFiles {
                try await at(day + oneDay) { for _ in 1...2 { try await dailyPass(deleter, trash) } }
                try await lastDayIsNext(deleter, after: day + oneDay)
                try await at(day + 2 * oneDay) {
                    await #expect(throws: LampSyncLibraryPass.PassError.mergingCopies(combined: false)) {
                        try await LampSyncWorkspaceGate.$afterModules.withValue({ store.arrive(other) }) {
                            try await dailyPass(deleter, trash)
                        }
                    }
                    #expect(trash.tried == [])
                    for _ in 1...2 { try await dailyPass(deleter, trash) }
                    #expect(trash.tried == [])
                }
                try #require(try await !store.hasVersions(path: LampSyncSettingsStore.path))
                try await at(day + 3 * oneDay) { try await dailyPass(deleter, trash) }
                #expect(trash.tried.count == 1)
            }
        }
    }

    enum Folder: CaseIterable { case here, inTheTrash, inTheTrashAndOpen }

    /// A deletion that doesn't say which copy it took can't take the one there
    /// now, which another device can have put there since.
    @Test(arguments: Folder.allCases) func aDeletionThatNamesNoCopyClearsNothingAway(_ folder: Folder) async throws {
        try await deletedWriting { deleter, _ in
            let path = member("Context/Another.txt"), theirs = Data("Another's".utf8), store = deleter.store
            @MainActor func check(_ trash: TestTrash) async throws {
                try await tombstone(["Context/Another.txt"], at: day, in: store)
                try #require(try manifest(store).entry(at: path)?.namesACopy == false)
                _ = try await store.write(theirs, to: path, condition: .ifAbsent)
                for _ in 1...2 {
                    try await dailyPass(deleter, trash, open: folder == .inTheTrashAndOpen ? ["w"] : [])
                    #expect(store.body(at: path) == theirs)
                    #expect(deleter.lastOutcome?.reaped == [])
                    #expect(!sources(deleter).contains("Another.txt"))
                    #expect(try manifest(store).entry(at: path)?.isMember == false)
                }
            }
            if folder == .here {
                try await at(day + 10) { try await check(TestTrash(deleter.root.appendingPathComponent("Trash", isDirectory: true))) }
            } else {
                try await moved(deleter) { trash, now in try await at(now + 10) { try await check(trash) } }
            }
        }
    }

    /// Any writing could be in use, so nothing is known to be left alone. What
    /// went to the Trash still mustn't come back.
    @Test func aFolderInTheTrashStaysThereWhileNobodyCanSayWhatIsInUse() async throws {
        try await deletedWriting { deleter, _ in
            let before = try members(deleter.store)
            try await moved(deleter) { trash, now in
                try await at(now + 10) {
                    for _ in 1...2 {
                        try await dailyPass(deleter, trash, open: nil)
                        #expect(try ours(deleter) == [])
                        #expect(!FileManager.default.fileExists(atPath: workspace(deleter).path))
                        #expect(try members(deleter.store) == before)
                    }
                }
            }
        }
    }

    /// Another copy put on the server where one was deleted is nobody's to
    /// fetch, whoever may be using what.
    @Test func aFilePutBackOnTheServerIsNotFetchedWhileUseIsUnknown() async throws {
        try await deletedWriting { deleter, _ in
            try await moved(deleter) { trash, now in
                try await at(now + 10) {
                    try await tombstone(["Context/Maps.txt"], at: now + 10, in: deleter.store)
                    let maps = member("Context/Maps.txt")
                    _ = try await deleter.store.write(Data("Another's".utf8), to: maps, condition: .unconditional)
                    for _ in 1...2 {
                        try await dailyPass(deleter, trash, open: nil)
                        #expect(try ours(deleter) == [])
                        #expect(!FileManager.default.fileExists(atPath: workspace(deleter).path))
                        #expect(deleter.store.body(at: maps) == Data("Another's".utf8))
                    }
                }
            }
        }
    }

    /// Nor does it take the place of this Mac's own, where the folder is
    /// still here.
    @Test func aFilePutBackOnTheServerTakesNoPlaceHereWhileUseIsUnknown() async throws {
        try await deletedWriting { deleter, _ in
            let trash = TestTrash(deleter.root.appendingPathComponent("Trash", isDirectory: true))
            try await at(day + 10) {
                let store = deleter.store, rests = ["Context/Maps.txt", Self.chat], before = contents(deleter)
                let chat = try #require(store.body(at: member(Self.chat)))
                try await tombstone(rests, at: day + 10, in: store)
                let words = String(decoding: chat, as: UTF8.self).replacingOccurrences(of: "dawn", with: "dusk")
                for rest in rests {
                    _ = try await store.write(Data(words.utf8), to: member(rest), condition: .unconditional)
                }
                for _ in 1...2 {
                    try await dailyPass(deleter, trash, open: nil)
                    #expect(try ours(deleter) == [])
                    #expect(contents(deleter) == before)
                    for rest in rests { #expect(store.body(at: member(rest)) == Data(words.utf8)) }
                }
            }
        }
    }

    /// One writing is open in an editor, and a chat runs whose writing isn't
    /// known. The first still gets what others add to it.
    @Test func aWritingKnownToBeOpenSyncsWholeWhileUseIsUnknown() async throws {
        try await deletedWriting { deleter, other in
            let trash = TestTrash(deleter.root.appendingPathComponent("Trash", isDirectory: true))
            try await at(day + 10) {
                try await pass(other, open: ["w"])
                try #require(try members(other.store).contains("Context/Unsent.txt"))
                try await dailyPass(deleter, trash, open: nil)
                #expect(sources(deleter) == ["Notes.txt", "Maps.txt"])
                try await dailyPass(deleter, trash, open: nil, known: ["W"])
                #expect(sources(deleter) == ["Notes.txt", "Maps.txt", "Unsent.txt"])
            }
            // Nor does a deletion of the server's copies end its chat.
            try await at(day + 20) {
                try await tombstone([Self.chat], at: day + 20, in: deleter.store)
                try await dailyPass(deleter, trash, open: nil)
                #expect(try !members(deleter.store).contains(Self.chat))
                try await dailyPass(deleter, trash, open: nil, known: ["w"])
                #expect(try members(deleter.store).contains(Self.chat))
            }
        }
    }

    /// A server that answers nothing more once told to stop.
    final class StoppingStore: MemoryStore, @unchecked Sendable {
        private let stopping = NSLock()
        nonisolated(unsafe) private var hasStopped = false
        func stop(_ stop: Bool = true) { stopping.withLock { hasStopped = stop } }

        override func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
            if stopping.withLock({ hasStopped }) { throw URLError(.networkConnectionLost) }
            return try await super.list(directory: directory)
        }
    }

    /// The day is done with, so nothing else would ever say it.
    @Test func aFailedMoveIsToldThoughThePassThenFails() async throws {
        let store = StoppingStore()
        try await deletedWriting(store: store) { deleter, _ in
            let trash = TestTrash(deleter.root.appendingPathComponent("Trash", isDirectory: true))
            try await moved(deleter) { _, now in
                // Another folder of the writing's, whose days are over as well.
                try FileManager.default.createDirectory(at: workspace(deleter), withIntermediateDirectories: true)
                try await at(now + 86_400) { try await dailyPass(deleter, trash) }
                let db = try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: deleter.library.rootURL).path)
                try await db.write { try $0.execute(sql: "UPDATE workspace_waits SET days = 30") }
                let told = Told()
                try await at(now + 2 * 86_400) {
                    await #expect(throws: URLError.self) {
                        try await deleter.pass(
                            syncsWorkspaceFiles: true, account: "user:a",
                            trash: { _ in
                                store.stop()
                                throw CocoaError(.fileWriteOutOfSpace)
                            }, checkedWorkspaces: { told.add($0) })
                    }
                }
                #expect(told.all.map(\.unmoved.count) == [1] && told.all.first?.finishedTheDay == true)
            }
        }
    }

    private final class Told: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [LampSyncWorkspaceGate.Result] = []
        var all: [LampSyncWorkspaceGate.Result] { lock.withLock { results } }
        func add(_ result: LampSyncWorkspaceGate.Result) { lock.withLock { results.append(result) } }
    }

    @Test func aWritingThatReturnsHasItsServerFilesDownAgain() async throws {
        try await deletedWriting { deleter, _ in
            let before = try members(deleter.store)
            try await moved(deleter) { trash, now in
                try await at(now + 10) {
                    try await save("Back", at: now + 10, on: deleter)
                    for _ in 1...3 { try await dailyPass(deleter, trash) }
                    #expect(sources(deleter) == ["Notes.txt", "Maps.txt"])
                    #expect(contents(deleter)["context/Notes.txt"] == Data("The words of Notes.txt".utf8))
                    #expect(chatWords(deleter) == ["What is dawn?"])
                    #expect(try members(deleter.store).isSuperset(of: before))
                    #expect(deleter.lastResult?.workspaceGate?.ready.isEmpty == true)
                }
                #expect(trash.tried.count == 1)
            }
        }
    }
}
#endif
