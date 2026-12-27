import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

#if canImport(Darwin)
import Darwin
#else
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
            try await count(c, 0, trash)
            try await nearlyDue(c, before: 40)
            try await body(c, trash)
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
        inUse: Set<String>? = [], asking: LampSyncWritingFiles.InUse? = nil, log: @escaping LampSyncLog = { _, _, _ in }
    ) async throws -> Gate.Result {
        try await LampLibrary.$fixedMilliseconds.withValue(t * day) {
            try await c.library.countWorkspaceDays(
                source: c.source, account: "user:a", inUse: inUse, asking: asking ?? { inUse },
                ledgerMerged: true, manifest: manifest, records: .init(), log: log,
                trash: trash.map { trash in { try trash.take($0) } })
        }
    }

    private func deck(_ c: Client, _ file: String = "d", source: String) throws {
        let directory = LampPresentationDeckSync.decksDirectory(in: c.library.rootURL)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"{"id":"d","source":\#(source)}"#.utf8).write(to: directory.appendingPathComponent(file + ".lampdeck"))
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

    /// Nothing that needs the lock can come between the check and the move,
    /// and nothing on the main actor between who uses it and the move.
    @Test func theMoveIsMadeUnderTheLockOnTheMainActor() async throws {
        try await fixture(["a"]) { c, _ in
            let lock = c.library.rootURL.appendingPathComponent(".module-ids.lock").path
            let result = try await LampLibrary.$fixedMilliseconds.withValue(40 * day) {
                try await c.library.countWorkspaceDays(
                    source: c.source, account: "user:a", inUse: [], asking: { [] },
                    ledgerMerged: true, manifest: .init(), records: .init()
                ) { url in
                    #expect(Thread.isMainThread)
                    let other = open(lock, O_RDWR)
                    #expect(other >= 0 && flock(other, LOCK_EX | LOCK_NB) != 0)
                    close(other)
                    try FileManager.default.removeItem(at: url)
                }
            }
            #expect(result.moved == [name("a")])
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
        case ofTheWriting, ofItInAnotherCase, copiedByHand, fromALaterLamp, unreadable, aLink, savedDuringTheCheck, onlyOnTheServer
        case ofAnotherWriting, ofScripture, ofNothing

        var keeps: Bool {
            switch self {
            case .ofAnotherWriting, .ofScripture, .ofNothing: false
            default: true
            }
        }

        /// Whether it is known to be of the first writing only.
        var isNamed: Bool {
            switch self {
            case .ofTheWriting, .ofItInAnotherCase, .copiedByHand, .fromALaterLamp: true
            default: false
            }
        }
    }

    /// Its pages can be drawn from the folder. One that can't be read could
    /// be of any writing.
    @Test(arguments: Presentation.allCases) func aPresentationKeepsItsWritingsFolder(_ presentation: Presentation) async throws {
        try await fixture { c, trash in
            var manifest = LampSyncLibraryManifest()
            let decks = LampPresentationDeckSync.decksDirectory(in: c.library.rootURL)
            var saveNow: @Sendable () -> Void = {}
            switch presentation {
            case .ofTheWriting: try deck(c, source: #"{"kind":"writing","id":"a"}"#)
            case .ofItInAnotherCase: try deck(c, source: #"{"kind":"devotional","id":"A"}"#)
            case .copiedByHand: try deck(c, "d copy", source: #"{"kind":"writing","id":"a"}"#)
            case .fromALaterLamp: try deck(c, source: #"{"kind":"essay","id":"a","more":1}"#)
            case .ofAnotherWriting: try deck(c, source: #"{"kind":"writing","id":"z"}"#)
            case .ofScripture: try deck(c, source: #"{"kind":"scripture","id":"a"}"#)
            case .ofNothing: try deck(c, source: "null")
            case .unreadable: try deck(c, source: "{")
            case .aLink:
                try fm.createDirectory(at: decks, withIntermediateDirectories: true)
                try fm.createSymbolicLink(
                    at: decks.appendingPathComponent("d.lampdeck"), withDestinationURL: c.root.appendingPathComponent("away"))
            case .savedDuringTheCheck:
                try deck(c, source: "null")
                saveNow = {
                    try? Data(#"{"id":"d","source":{"kind":"writing","id":"a"}}"#.utf8)
                        .write(to: decks.appendingPathComponent("d.lampdeck"))
                }
            case .onlyOnTheServer:
                manifest = try manifest.recordingWrite(
                    LampSyncFolderLayout.deckPath(deckID: "d"), revision: "v", replacing: nil, at: 1)
            }
            let result = try await Gate.$beforeMove.withValue(saveNow) { try await count(c, 40, trash, manifest: manifest) }
            #expect(result.ready == [name("a"), name("b")] && result.unmoved.isEmpty)
            #expect(result.moved == (!presentation.keeps ? [name("a"), name("b")] : presentation.isNamed ? [name("b")] : []))
            #expect(isWhole("a", in: c) == presentation.keeps)
        }
    }

    // MARK: - A move that fails

    @Test(arguments: [TestTrash.Fault.refuses, .saysItMoved]) func aFailedMoveTouchesNothingAndIsTriedTheNextDay(
        fault: TestTrash.Fault
    ) async throws {
        try await fixture { c, trash in
            trash.fail(name("a"), fault)
            let result = try await count(c, 40, trash)
            #expect(result.unmoved == [
                name("a"): fault == .refuses ? "The disk is full." : "The folder is still in its place.",
            ])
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
                "Deleted writings' folders moved to the Trash 1, not movable 1, kept 1",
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
        _ client: Client, second: MemoryStore? = nil, _ work: (_ trash: TestTrash, _ later: Int) async throws -> Void
    ) async throws {
        let trash = TestTrash(client.root.appendingPathComponent("Trash", isDirectory: true))
        let oneDay = 86_400
        try await at(day + oneDay) { try await dailyPass(client, trash) }
        let now = (Int64(Self.start) + Int64(day + oneDay)) / 86_400
        let db = try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
        try await db.write {
            try $0.execute(sql: "UPDATE workspace_waits SET days = 30, last_day = ?", arguments: [now])
            // The passes before these didn't say who they were.
            try $0.execute(sql: "DELETE FROM workspace_servers WHERE account = ''")
        }
        try await at(day + 2 * oneDay) {
            try await dailyPass(client, trash)
            #expect(client.lastResult?.workspaceGate?.moved == [LampWritingWorkspaceLayout.directoryName(for: "w")])
            #expect(!FileManager.default.fileExists(atPath: workspace(client).path))
        }
        try await work(trash, day + 2 * oneDay)
    }

    private func dailyPass(_ client: Client, _ trash: TestTrash, open: Set<String>? = [], second: MemoryStore? = nil) async throws {
        _ = try await client.pass(
            syncsWorkspaceFiles: true, secondStore: second, account: "user:a",
            trash: { try trash.take($0) }, openWritings: { open })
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
                        try await dailyPass(deleter, trash)
                        try await isSettled()
                    }
                }
                // A server first met now is sent nothing and told nothing.
                let second = MemoryStore()
                try await at(now + 20) {
                    for _ in 1...2 {
                        try await dailyPass(deleter, trash, second: second)
                        #expect(second.paths.filter { $0.hasPrefix(member("")) } == [])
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
