import Foundation
import LampModuleKit
import LampTestSupport
import Testing
@testable import LampCore

/// Whole passes over decks that share a filename, or whose file was renamed
/// by hand: no deck is sent over, taken over or removed for another.
@MainActor
struct LampSyncDeckFilePassTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore

    private func deck(_ id: String, title: String, writing: String? = nil) -> LampPresentationDeck {
        LampPresentationDeck(
            id: id, title: title, source: writing.map { .init(kind: .writing, id: $0) },
            slides: [.init(layout: .title, blocks: [.init(kind: .title, text: title)])]
        )
    }

    private func store(_ client: Client) -> LampPresentationDeckStore {
        LampPresentationDeckStore(rootURL: client.library.rootURL)
    }

    @discardableResult
    private func save(_ deck: LampPresentationDeck, in client: Client, at seconds: TimeInterval) throws -> URL {
        let url = try store(client).save(deck)
        try date(url, at: seconds)
        return url
    }

    private func date(_ url: URL, at seconds: TimeInterval) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path
        )
    }

    /// A file named for one deck that holds another, as renaming one leaves it.
    private func place(_ deck: LampPresentationDeck, named name: String, in client: Client, at seconds: TimeInterval) throws -> URL {
        let folder = store(client).decksDirectoryURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try LampPresentationDeckStore.encodedUnvalidated(deck).write(to: url)
        try date(url, at: seconds)
        return url
    }

    private func delete(_ id: String, in client: Client, at seconds: TimeInterval) throws {
        try LampPresentationDeckSync.recordDeletion(
            of: id, in: client.library.rootURL, at: Date(timeIntervalSince1970: seconds)
        )
        try store(client).delete(id: id)
    }

    private func manifest(_ store: MemoryStore) async throws -> LampSyncLibraryManifest {
        try #require(try await LampSyncSettingsStore.read(from: store)).bundle.manifest
    }

    private func said(_ client: Client, about path: String) -> [String] {
        client.lastOutcome?.failures.filter { $0.hasPrefix("\(path): ") } ?? []
    }

    private let shared = "Workspaces/Presentations/a_b.lampdeck"
    private let advent = "Workspaces/Presentations/advent.lampdeck"

    @Test func aRenamedDeckIsNeitherSentNorDownloadedOverNorRemoved() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        let renamed = try place(deck("easter", title: "Easter"), named: "advent.lampdeck", in: mac, at: 1_000)
        let mine = try Data(contentsOf: renamed)

        _ = try await mac.pass()
        #expect(mac.store.body(at: advent) == nil)
        #expect(said(mac, about: advent) == [
            "\(advent): it holds “Easter”, so it stays on this Mac and isn’t synced.",
        ])

        // The deck the name does belong to arrives.
        try save(deck("advent", title: "Advent"), in: other, at: 1_000)
        _ = try await other.pass()
        let theirs = try #require(mac.store.body(at: advent))
        for _ in 0..<2 {
            _ = try await mac.pass()
            #expect(try Data(contentsOf: renamed) == mine)
            #expect(mac.store.body(at: advent) == theirs)
            #expect(mac.store.downloads(of: advent) == 0)
            #expect(said(mac, about: advent).count == 1)
        }

        // Its deletion here, by its ID, is not this Mac's to publish.
        try LampPresentationDeckSync.recordDeletion(
            of: "advent", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        _ = try await mac.pass()
        #expect(mac.store.body(at: advent) == theirs)
        #expect(try await manifest(mac.store).entry(at: advent)?.isMember == true)

        // Nor does one elsewhere, of either deck, take the file here.
        try LampPresentationDeckSync.recordDeletion(
            of: "easter", in: other.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        try delete("advent", in: other, at: 4_000_000_000)
        _ = try await other.pass()
        for _ in 0..<2 { _ = try await mac.pass() }
        #expect((try? Data(contentsOf: renamed)) == mine)
    }

    @Test(arguments: [["a/b", "a_b"], ["a_b", "a/b"]])
    func anArrivingDeckNeverReplacesAnotherDecksFile(ids: [String]) async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck(ids[1], title: "Good Friday"), in: other, at: 3_000_000_000)
        _ = try await other.pass()
        let theirs = try #require(mac.store.body(at: shared))
        let mine = try save(deck(ids[0], title: "Easter Talk"), in: mac, at: 1_000)
        let before = try Data(contentsOf: mine)

        for _ in 0..<3 {
            _ = try await mac.pass()
            #expect(try Data(contentsOf: mine) == before)
            #expect(mac.store.body(at: shared) == theirs)
            #expect(said(mac, about: shared) == [
                "\(shared): “Good Friday” on the server wasn’t installed. Lamp would keep it in the same file as "
                    + "“Easter Talk” on this Mac, which was left as it is and isn’t synced.",
            ])
            // Refused once, it isn't fetched again to be refused again.
            #expect(mac.store.downloads(of: shared) == 1)
        }
        // An edit here is no reason to write over the deck there either.
        try save(deck(ids[0], title: "Easter Talk 2"), in: mac, at: 4_000_000_000)
        _ = try await mac.pass()
        #expect(mac.store.body(at: shared) == theirs)
        #expect(try store(mac).deck(id: ids[0])?.title == "Easter Talk 2")
        // Another revision of it is looked at, and refused in its turn.
        try save(deck(ids[1], title: "Good Friday 2"), in: other, at: 4_000_000_000)
        _ = try await other.pass()
        for _ in 0..<2 { _ = try await mac.pass() }
        #expect(mac.store.downloads(of: shared) == 2)
        #expect(said(mac, about: shared).count == 1)

        // Deleting the deck here makes room for it. The deletion is not
        // published at the path, which is known to hold the other one.
        try delete(ids[0], in: mac, at: 4_100_000_000)
        _ = try await mac.pass()
        #expect(try store(mac).deck(id: ids[1])?.title == "Good Friday 2")
        #expect(said(mac, about: shared) == [])
        try await mac.expectQuietPass()
        #expect(mac.store.body(at: shared) != nil)
        #expect(try await manifest(mac.store).entry(at: shared)?.isMember == true)
    }

    /// A deck refused for its name holds up nothing else both sides changed.
    @Test func aRefusedDeckLeavesTheMergesBesideItAlone() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        for (client, id, verse) in [(other, "a_b", 1_001_001), (mac, "a/b", 1_001_002)] {
            try save(deck(id, title: id), in: client, at: 1_000)
            try await client.library.setPersonalVerseNote(reference: verse, content: id)
            _ = try await client.pass()
        }
        #expect(said(mac, about: shared).count == 1)
        for (id, verse) in [("a_b", 1_001_001), ("a/b", 1_001_002)] {
            #expect(try await mac.library.verseNotes(reference: verse).map(\.content) == [id])
        }
    }

    /// A deck on the server under a name that is not its own, and one that
    /// states no ID, are refused and said so, without a download a pass.
    @Test func aServersMisnamedOrDamagedDeckIsNotInstalled() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let torn = "Workspaces/Presentations/torn.lampdeck"
        let easter = try LampPresentationDeckStore.encodedUnvalidated(deck("easter", title: "Easter"))
        try await mac.store.write(easter, to: advent, condition: .ifAbsent)
        try await mac.store.write(Data(#"{"id":"to"#.utf8), to: torn, condition: .ifAbsent)
        for pass in 1...4 {
            _ = try await mac.pass()
            #expect(LampSyncLocalFiles.decks(inLibraryAt: mac.library.rootURL).candidates.isEmpty)
            #expect(said(mac, about: advent) == [
                "\(advent): the server’s copy holds “Easter”, which Lamp keeps under another name, so it wasn’t installed.",
            ])
            #expect(said(mac, about: torn) == [
                "\(torn): Lamp can’t tell which presentation the server’s copy holds, so it wasn’t installed.",
            ])
            #expect(mac.store.downloads(of: advent) == 1)
            // Twice, in case the first came short.
            #expect(mac.store.downloads(of: torn) == min(pass, 2))
        }
        #expect(mac.store.body(at: advent) == easter)
    }

    private let sunday = "Workspaces/Presentations/sunday.lampdeck"
    private let torn = Data(#"{"id":"sund"#.utf8)

    /// A deck's file cut short here, with a good copy on the server.
    @Test func aDamagedDeckIsBroughtBackAndItsFileKept() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let file = try save(deck("sunday", title: "Sunday"), in: mac, at: 1_000)
        _ = try await mac.pass()
        let good = try #require(mac.store.body(at: sunday))
        // Deleted once, and made again since: that is no reason to take the
        // copy on the server.
        try LampPresentationDeckSync.recordDeletion(
            of: "sunday", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 500)
        )
        for (kept, torn) in [("sunday.lampdeck.damaged", Data("{".utf8)), ("sunday.lampdeck.damaged-2", torn)] {
            try torn.write(to: file)
            _ = try await mac.pass()
            #expect(try Data(contentsOf: file) == good)
            #expect(try Data(contentsOf: file.deletingLastPathComponent().appendingPathComponent(kept)) == torn)
            #expect(mac.store.body(at: sunday) == good)
            #expect(mac.keptDecks == ["Sunday, \(sunday), damaged, \(kept)"])
            #expect(mac.lastOutcome?.failures == [])
            #expect(mac.lastOutcome?.fetchedAgain == [])
            try await mac.expectQuietPass()
        }
        #expect(try store(mac).decks().map(\.title) == ["Sunday"])
        #expect(try Data(contentsOf: file.appendingPathExtension("damaged")) == Data("{".utf8), "the first is kept too")
    }

    /// With no good copy to put in its place, a damaged file stays, and is
    /// neither sent nor deleted.
    @Test(arguments: [false, true])
    func aDamagedDeckWithNoGoodCopyStaysAsItIs(onTheServer: Bool) async throws {
        let mac = try Client()
        defer { mac.remove() }
        let theirs = Data(#"{"id":"su"#.utf8)
        if onTheServer {
            try await mac.store.write(theirs, to: sunday, condition: .ifAbsent)
            try await mac.store.seed(.init(manifest: LampSyncLibraryManifest().recordingWrite(
                sunday, revision: try #require(try await mac.store.revision(path: sunday)), replacing: nil, at: 1_000_000
            )))
        }
        let file = try save(deck("sunday", title: "Sunday"), in: mac, at: 1_000)
        try torn.write(to: file)
        try LampPresentationDeckSync.recordDeletion(
            of: "sunday", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 500)
        )
        for _ in 0..<3 {
            _ = try await mac.pass()
            #expect(try Data(contentsOf: file) == torn)
            #expect(mac.store.body(at: sunday) == (onTheServer ? theirs : nil))
            #expect(said(mac, about: sunday) == [onTheServer
                ? "\(sunday): Lamp can’t tell which presentation the server’s copy holds, so it wasn’t installed."
                : "\(sunday): Lamp can’t tell which presentation it holds, so it stays on this Mac and isn’t synced."])
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
            .filter { $0.contains("damaged") } == [])
    }

    /// A damaged file older than its deck's deletion brings nothing back.
    @Test func aDeckDeletedSinceItsFileWasDamagedStaysDeleted() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let file = try save(deck("sunday", title: "Sunday"), in: mac, at: 1_000)
        _ = try await mac.pass()
        try torn.write(to: file)
        try date(file, at: 1_000)
        // As the phone deletes one: its ID, and no path.
        try LampPresentationDeckSync.recordDeletion(
            of: "sunday", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        for _ in 0..<2 {
            #expect(try await mac.pass().isEmpty)
            #expect(try Data(contentsOf: file) == torn)
            #expect(mac.store.body(at: sunday) == nil)
        }
        #expect(try await manifest(mac.store).entry(at: sunday)?.isMember == false)
    }

    /// The server's copy was planned over what the gather saw, and a deck
    /// saved since is newer than that.
    @Test(arguments: [false, true])
    func aDeckSavedWhileItsServerCopyComesDownIsKept(overADamagedFile: Bool) async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck("sunday", title: "Server"), in: other, at: 1_000)
        _ = try await other.pass()
        if overADamagedFile {
            let file = try save(deck("sunday", title: "Lost"), in: mac, at: 1_000)
            try torn.write(to: file)
        }
        let saved = store(mac)
        mac.store.beforeDownload(sunday) { [newer = deck("sunday", title: "Saved now")] in
            try saved.save(newer)
        }
        _ = try await mac.pass()
        #expect(try saved.deck(id: "sunday")?.title == "Saved now")
        #expect(mac.lastOutcome?.changedDuringPass == [sunday])
        #expect(said(mac, about: sunday) == [])
        for client in [mac, other] { _ = try await client.pass() }
        #expect(try store(other).deck(id: "sunday")?.title == "Saved now")
        try await mac.expectQuietPass()
    }

    /// No agreement says which is newer here, and the later save wins only
    /// over an older copy of itself.
    @Test func aNewerDeckIsNotWrittenOverAnotherWithNoAgreement() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck("a_b", title: "Good Friday"), in: other, at: 1_000)
        _ = try await other.pass()
        let theirs = mac.store.body(at: shared)
        try save(deck("a/b", title: "Easter Talk"), in: mac, at: 3_000_000_000)
        for _ in 0..<2 {
            _ = try await mac.pass()
            #expect(mac.store.body(at: shared) == theirs)
            #expect(said(mac, about: shared).count == 1)
            #expect(try store(mac).decks().map(\.title) == ["Easter Talk"])
        }
    }

    private final class ServerThatStops: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        private let lock = NSLock()
        private var stopped: String?
        func stopReading(_ path: String?) { lock.withLock { stopped = path } }

        override func read(path: String) async throws -> LampSyncRemoteFile? {
            if lock.withLock({ stopped == path }) { throw URLError(.timedOut) }
            return try await super.read(path: path)
        }
    }

    /// Whose the server's copy is could not be asked, so the deletion waits
    /// and the pass owes a retry.
    @Test func aDeletionWaitsForAServerThatCannotSayWhoseItsCopyIs() async throws {
        let server = ServerThatStops()
        let mac = try Client(sharing: server)
        defer { mac.remove() }
        let other = try Client(sharing: server)
        defer { other.remove() }
        try save(deck("sunday", title: "Theirs"), in: other, at: 1_000)
        for client in [other, mac] { _ = try await client.pass() }
        // Changed since this Mac had it.
        try save(deck("sunday", title: "Changed"), in: other, at: 3_000_000_000)
        _ = try await other.pass()
        try delete("sunday", in: mac, at: 4_000_000_000)
        server.stopReading(sunday)
        _ = try await mac.pass()
        #expect(server.body(at: sunday) != nil)
        #expect(mac.lastOutcome?.deferred == [sunday])
        #expect(try store(mac).decks().isEmpty)
        server.stopReading(nil)
        _ = try await mac.pass()
        #expect(server.body(at: sunday) == nil)
        #expect(mac.lastOutcome?.deferred == [])
    }

    /// The refusals remembered between passes, unreadable: each is looked at
    /// again once, and nothing is written over for want of them.
    @Test func damagedRefusalsCostADownloadAndNoDeck() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck("a_b", title: "Good Friday"), in: other, at: 3_000_000_000)
        _ = try await other.pass()
        let mine = try save(deck("a/b", title: "Easter Talk"), in: mac, at: 1_000)
        let before = try Data(contentsOf: mine), theirs = try #require(mac.store.body(at: shared))
        _ = try await mac.pass()
        let refusals = mac.library.rootURL.appendingPathComponent(".lamp-sync-deck-refusals.json")
        try #require(FileManager.default.fileExists(atPath: refusals.path))
        try Data("[{".utf8).write(to: refusals)
        var warnings: [String] = []
        for _ in 0..<2 {
            _ = try await mac.pass(log: { level, message, _ in if level == .warning { warnings.append(message) } })
            #expect(try Data(contentsOf: mine) == before)
            #expect(mac.store.body(at: shared) == theirs)
            #expect(said(mac, about: shared).count == 1)
            #expect(mac.store.downloads(of: shared) == 2)
        }
        #expect(warnings == ["Could not read deck refusals. Sync will retry those decks."])
    }

    /// Whose the server's copy is decides whether a deletion here is
    /// published at its path, whatever this Mac knew of it before.
    @Test(arguments: ["a/b", "a_b"])
    func aDeletionTakesTheServersCopyOnlyOfTheDeckItNames(id: String) async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck("a_b", title: "Good Friday"), in: mac, at: 1_000)
        for client in [mac, other] { _ = try await client.pass() }
        let file = store(other).deckFileURL(for: "a_b")
        // Changed since this Mac looked, and before it deletes its own.
        try FileManager.default.removeItem(at: file)
        try save(deck(id, title: "Changed"), in: other, at: 3_000_000_000)
        _ = try await other.pass()
        try delete("a_b", in: mac, at: 4_000_000_000)
        _ = try await mac.pass()
        #expect(try await manifest(mac.store).entry(at: shared)?.isMember == (id == "a/b"))
        #expect(try store(mac).decks().map(\.id) == (id == "a/b" ? ["a/b"] : []))
    }

    /// Two IDs given one file name, and two that only look the same.
    private static let twins = [["a/b", "a_b"], ["Caf\u{e9}", "Cafe\u{301}"], ["Cafe\u{301}", "Caf\u{e9}"]]

    private func path(_ id: String) throws -> String {
        try LampSyncFolderLayout.deckPath(deckID: LampPresentationDeckStore.storageKey(for: id))
    }

    /// A server that knows a file only by the bytes of its name, and can be
    /// made to refuse what is asked of its decks.
    private final class ExactServer: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        var refusesReads = false
        var refusesWrites = false
        var losesAnswers = false

        private func holds(_ path: String) -> Bool { paths.contains { LampExactID.same($0, path) } }
        private func isDeck(_ path: String) -> Bool { LampSyncFolderLayout.kind(of: path) == .deck }

        override func read(path: String) async throws -> LampSyncRemoteFile? {
            if refusesReads, isDeck(path) { throw URLError(.timedOut) }
            return holds(path) ? try await super.read(path: path) : nil
        }

        override func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if refusesWrites, isDeck(path) { throw URLError(.timedOut) }
            let revision = try await super.write(fileAt: url, to: path, condition: condition)
            if losesAnswers, isDeck(path) { throw URLError(.networkConnectionLost) }
            return revision
        }

        override func delete(path: String, condition: LampSyncWriteCondition) async throws {
            if holds(path) { try await super.delete(path: path, condition: condition) }
        }
    }

    private func record(_ path: String, of client: Client) -> LampSyncFileRecords.Record? {
        LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL).record(path, in: client.source)
    }

    private func recordsFile(_ client: Client) -> URL { LampSyncFileRecords.url(inLibraryAt: client.library.rootURL) }

    /// The records as a Lamp that doesn't keep which deck it was leaves them.
    private func forgetStatedDecks(_ client: Client) throws {
        let before = try #require(String(data: Data(contentsOf: recordsFile(client)), encoding: .utf8))
        let after = before
            .replacingOccurrences(of: #""statedDeck":"([^"\\]|\\.)*",?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: ",}", with: "}")
        try #require(after != before)
        try Data(after.utf8).write(to: recordsFile(client))
    }

    enum Exchange: CaseIterable, Sendable { case sent, taken, agreedBefore }

    /// The server's copy is the one this Mac last had, which its path and its
    /// revision don't say is another deck's.
    @Test(arguments: twins, Exchange.allCases)
    func aDeletionLeavesAnotherDeckThisMacHadAgreedOn(ids: [String], by exchange: Exchange) async throws {
        let mac = try Client(sharing: ExactServer())
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        let path = try path(ids[0])
        try save(deck(ids[0], title: "Kept"), in: exchange == .sent ? mac : other, at: 1_000)
        if exchange != .sent { _ = try await other.pass() }
        _ = try await mac.pass()
        if exchange == .agreedBefore {
            try forgetStatedDecks(mac)
            try #require(record(path, of: mac)?.uploadedDigest != nil && record(path, of: mac)?.statedDeck == nil)
            try await mac.expectQuietPass()
        }
        #expect(LampExactID.same(record(path, of: mac)?.statedDeck, ids[0]))
        let there = try #require(mac.store.body(at: path)), file = store(mac).deckFileURL(for: ids[0])
        try FileManager.default.removeItem(at: file)
        try LampPresentationDeckSync.recordDeletion(
            of: ids[1], in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        for _ in 0..<2 { _ = try await mac.pass() }
        #expect(mac.store.body(at: path) == there)
        #expect(try await manifest(mac.store).entry(at: path)?.isMember == true)
        #expect(LampExactID.same(LampPresentationDeckSync.statedID(at: file), ids[0]))
    }

    /// Nothing is asked of the server's copy, so a server that can't give it
    /// holds no deletion up.
    @Test(arguments: ["sunday", "a_b"], [false, true])
    func aDeletionOfAnAgreedDeckGoesAtOnceUnread(id: String, folder: Bool) async throws {
        let server = ExactServer(listsRevisions: !folder, revisionsAreDigests: folder)
        let mac = try Client(sharing: server)
        defer { mac.remove() }
        let path = try path(id)
        try save(deck(id, title: "Talk"), in: mac, at: 1_000)
        _ = try await mac.pass()
        server.refusesReads = true
        try delete(id, in: mac, at: 4_000_000_000)
        server.forgetAsked()
        _ = try await mac.pass()
        #expect(server.body(at: path) == nil)
        #expect(mac.lastOutcome?.tombstoned == [path] && mac.lastOutcome?.deferred == [])
        #expect(server.reads(of: path) == 0)
        try await mac.expectQuietPass()
    }

    /// The deck here was swapped since the exchange, and couldn't be sent.
    @Test func aFileSwappedSinceTheExchangeSaysNothingOfTheServersCopy() async throws {
        let server = ExactServer(), mac = try Client(sharing: server)
        defer { mac.remove() }
        try save(deck("a_b", title: "Agreed"), in: mac, at: 1_000)
        _ = try await mac.pass()
        try forgetStatedDecks(mac)
        let file = store(mac).deckFileURL(for: "a_b")
        try FileManager.default.removeItem(at: file)
        try save(deck("a/b", title: "Swapped"), in: mac, at: 2_000)
        server.refusesWrites = true
        _ = try await mac.pass()
        let agreed = try #require(record(shared, of: mac))
        #expect(agreed.uploadedDigest != nil && agreed.statedDeck == nil)
        try FileManager.default.removeItem(at: file)
        try LampPresentationDeckSync.recordDeletion(
            of: "a_b", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        _ = try await mac.pass()
        #expect(server.body(at: shared) == nil)
    }

    /// What the copy before stated says nothing of the one there now.
    @Test func aCopyChangedSinceIsAskedWhichDeckItIs() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck("a/b", title: "Before"), in: mac, at: 1_000)
        for client in [mac, other] { _ = try await client.pass() }
        try #require(record(shared, of: mac)?.statedDeck == "a/b")
        for client in [mac, other] { try FileManager.default.removeItem(at: store(client).deckFileURL(for: "a/b")) }
        try save(deck("a_b", title: "After"), in: other, at: 3_000_000_000)
        _ = try await other.pass()
        try LampPresentationDeckSync.recordDeletion(
            of: "a_b", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        _ = try await mac.pass()
        #expect(mac.store.body(at: shared) == nil)
    }

    /// The server took the deck's file over the one agreed on, and its answer
    /// was lost, so the record speaks for neither.
    @Test func aDeckSentWithNoAnswerIsDeletedOverTheOneAgreedOn() async throws {
        let server = ExactServer(), mac = try Client(sharing: server)
        defer { mac.remove() }
        try save(deck("a/b", title: "Agreed"), in: mac, at: 1_000)
        _ = try await mac.pass()
        try FileManager.default.removeItem(at: store(mac).deckFileURL(for: "a/b"))
        try save(deck("a_b", title: "Sent"), in: mac, at: 2_000)
        server.losesAnswers = true
        _ = try await mac.pass()
        server.losesAnswers = false
        let kept = try #require(record(shared, of: mac))
        try #require(kept.statedDeck == "a/b" && kept.unanswered?.count == 1)
        try #require(LampPresentationDeckSync.statedID(in: server.body(at: shared) ?? Data()) == "a_b")
        try delete("a_b", in: mac, at: 4_000_000_000)
        _ = try await mac.pass()
        #expect(server.body(at: shared) == nil)
        #expect(try store(mac).decks().isEmpty)
    }

    /// Two accounts at one address, each with a deck of its own at one path,
    /// whose copies have one revision. The second's first pass begins with
    /// the first's records, and once it ends they say so.
    @Test(arguments: [true, false]) func anotherAccountsRecordHoldsNoDeletionBack(firstPass: Bool) async throws {
        let mac = try Client(sharing: ExactServer())
        defer { mac.remove() }
        let other = try Client(sharing: ExactServer())
        defer { other.remove() }
        try save(deck("a/b", title: "Theirs"), in: mac, at: 1_000)
        _ = try await mac.pass(account: "user:x")
        try save(deck("a_b", title: "Ours"), in: other, at: 1_000)
        _ = try await other.pass(account: "user:y")
        try await LampSyncSettingsStore.update(in: other.store) { bundle in
            try bundle.mergeDeckDeletions(.init(deletedAt: ["a_b": Date(timeIntervalSince1970: 4_000_000_000)]))
        }
        try FileManager.default.removeItem(at: store(mac).deckFileURL(for: "a/b"))
        var records = LampSyncFileRecords.load(fromLibraryAt: mac.library.rootURL)
        try #require(records.record(shared, in: mac.source)?.statedDeck == "a/b")
        let there = try await manifest(other.store).entry(at: shared)?.revision
        try #require(there != nil && records.record(shared, in: mac.source)?.effectiveRevision == there)
        #expect(records.sources[mac.source]?.account == "user:x")
        if !firstPass {
            records.sources[mac.source]?.account = "user:y"
            records.sources[mac.source]?.filesOfAnother = [shared]
            try records.save(toLibraryAt: mac.library.rootURL)
        }
        _ = try await mac.pass(account: "user:y", itsStore: other.store)
        #expect(other.store.body(at: shared) == nil)
    }

    /// A folder has no account, and its record speaks for it all the same.
    @Test func aDeletionLeavesAnotherDeckAgreedOnInAFolder() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-deck-folder-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Sync", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = TemporaryDefaults("LampSyncDeckFilePassTests.")
        defer { defaults.remove() }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        let source = LampSyncFileRecords.folderSource(folder)
        func pass() async throws {
            _ = try await LampSyncLibraryPass(
                library: library, store: LampSyncDirectoryStore(root: folder), source: source, preferenceSource: source,
                workspace: root.appendingPathComponent("pass-\(UUID().uuidString)", isDirectory: true),
                defaults: defaults.defaults, defaultsDomain: defaults.name, deviceName: "Test device",
                syncsWorkspaceFiles: false, openWritings: { [] }
            ).run()
        }
        let file = try LampPresentationDeckStore(rootURL: library.rootURL).save(deck("a/b", title: "Kept"))
        try date(file, at: 1_000)
        try await pass()
        let records = LampSyncFileRecords.load(fromLibraryAt: library.rootURL)
        try #require(records.record(shared, in: source)?.statedDeck == "a/b")
        try #require(records.sources[source]?.account == nil)
        let there = try Data(contentsOf: folder.appendingPathComponent(shared))
        try FileManager.default.removeItem(at: file)
        try LampPresentationDeckSync.recordDeletion(
            of: "a_b", in: library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        for _ in 0..<2 { try await pass() }
        #expect((try? Data(contentsOf: folder.appendingPathComponent(shared))) == there)
        #expect(LampPresentationDeckSync.statedID(at: file) == "a/b")
    }

    /// Noted once, for a deck agreed on before, and then left alone.
    @Test func aQuietPassAsksAndWritesNothingMore() async throws {
        let mac = try Client()
        defer { mac.remove() }
        try save(deck("sunday", title: "Sunday"), in: mac, at: 1_000)
        for _ in 0..<2 { _ = try await mac.pass() }
        let noted = try Data(contentsOf: recordsFile(mac))
        mac.store.forgetAsked()
        try await mac.expectQuietPass()
        let asked = mac.store.asked
        try forgetStatedDecks(mac)
        for _ in 0..<2 {
            mac.store.forgetAsked()
            try await mac.expectQuietPass()
            #expect(mac.store.asked == asked)
            #expect(try Data(contentsOf: recordsFile(mac)) == noted)
            #expect(mac.store.reads(of: sunday) == 0 && mac.store.downloads(of: sunday) == 0)
        }
    }


    /// A deletion here that isn't the server's, beside one there of an ID
    /// that only looks the same.
    @Test func aServersDeletionIsNotTakenForOneHereThatLooksTheSame() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        let ids = Self.twins[1], path = try path(ids[0])
        try save(deck(ids[0], title: "Kept"), in: other, at: 1_000)
        _ = try await other.pass()
        let there = try #require(mac.store.body(at: path))
        try await LampSyncSettingsStore.update(in: mac.store) { bundle in
            try bundle.mergeDeckDeletions(.init(deletedAt: [ids[1]: Date(timeIntervalSince1970: 3_900_000_000)]))
        }
        try LampPresentationDeckSync.recordDeletion(
            of: ids[0], in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        _ = try await mac.pass()
        #expect(mac.store.body(at: path) == there)
        #expect(try await manifest(mac.store).entry(at: path)?.isMember == true)
    }

    /// The path is this Mac's deck's too, and it never had the other one.
    @Test func aDeletionHereLeavesADeckThisMacNeverHad() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck("a/b", title: "Easter Talk"), in: other, at: 1_000)
        _ = try await other.pass()
        try LampPresentationDeckSync.recordDeletion(
            of: "a_b", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        _ = try await mac.pass()
        #expect(try await manifest(mac.store).entry(at: shared)?.isMember == true)
        #expect(try store(mac).deck(id: "a/b")?.title == "Easter Talk")
        try await mac.expectQuietPass()
    }

    /// Deleted after the pass read what it will publish, and before it looked
    /// at the decks: the path goes with the ID that says whose it was.
    @Test func aDeckDeletedDuringAPassIsPublishedWithItsID() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck("sunday", title: "Sunday"), in: mac, at: 1_000)
        _ = try await mac.pass()
        _ = try await other.pass()
        // Asked once as the ledgers are applied, before the contribution is
        // read, and next as the gather begins.
        var asked = 0
        _ = try await mac.pass(openWritings: {
            asked += 1
            if asked == 2 { try? self.delete("sunday", in: mac, at: 4_000_000_000) }
            return []
        })
        let bundle = try #require(try await LampSyncSettingsStore.read(from: mac.store)).bundle
        #expect(bundle.manifest.entry(at: sunday)?.isMember == false)
        #expect(LampSyncBundleLedgers.deckDeletions(in: bundle)?.names("sunday") == true)
        _ = try await other.pass()
        #expect(try store(other).decks().isEmpty)
        #expect(said(other, about: sunday) == [])
    }

    /// The server's copy at a path this Mac last published, replaced there
    /// by an older Lamp with the other deck.
    @Test func aDeckThatReplacedOursOnTheServerIsNotTakenOverIt() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let old = try Client(sharing: mac.store)
        defer { old.remove() }
        let mine = try save(deck("a/b", title: "Easter Talk"), in: mac, at: 1_000)
        let before = try Data(contentsOf: mine)
        _ = try await mac.pass()
        _ = try await old.pass()
        _ = try place(deck("a_b", title: "Good Friday"), named: "a_b.lampdeck", in: old, at: 3_000_000_000)
        _ = try await old.pass()
        let theirs = try #require(mac.store.body(at: shared))
        try #require(theirs != before)

        let fetched = mac.store.downloads(of: shared)
        for _ in 0..<3 {
            _ = try await mac.pass()
            #expect(try Data(contentsOf: mine) == before)
            #expect(mac.store.body(at: shared) == theirs)
            #expect(said(mac, about: shared) == [
                "\(shared): “Good Friday” on the server wasn’t installed. Lamp would keep it in the same file as "
                    + "“Easter Talk” on this Mac, which was left as it is and isn’t synced.",
            ])
            #expect(mac.store.downloads(of: shared) == fetched + 1)
        }
    }

    @Test(arguments: ["sunday", "a/b"])
    func anArrivingDeckReplacesItsOwnOlderCopy(id: String) async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck(id, title: "First"), in: other, at: 1_000)
        _ = try await other.pass()
        _ = try await mac.pass()
        #expect(try store(mac).deck(id: id)?.title == "First")
        try save(deck(id, title: "Second"), in: other, at: 3_000_000_000)
        _ = try await other.pass()
        _ = try await mac.pass()
        #expect(try store(mac).deck(id: id)?.title == "Second")
        #expect(mac.lastOutcome?.failures == [])
        try await mac.expectQuietPass()
    }

    /// Another Mac's deletion of the deck this Mac's deck shares a name with.
    @Test func aDeletionElsewhereLeavesTheDeckItDoesNotName() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck("a_b", title: "Good Friday"), in: other, at: 1_000)
        _ = try await other.pass()
        let mine = try save(deck("a/b", title: "Easter Talk"), in: mac, at: 1_000)
        let before = try Data(contentsOf: mine)
        try delete("a_b", in: other, at: 4_000_000_000)
        _ = try await other.pass()
        for _ in 0..<2 {
            _ = try await mac.pass()
            #expect((try? Data(contentsOf: mine)) == before)
            #expect(said(mac, about: shared) == [
                "\(shared): the presentation deleted on another device isn’t the one on this Mac, “Easter Talk”, "
                    + "which was left as it is and syncs once it’s changed.",
            ])
        }
        try save(deck("a/b", title: "Easter Talk 2"), in: mac, at: 4_100_000_000)
        _ = try await mac.pass()
        #expect(said(mac, about: shared) == [])
        #expect(mac.store.body(at: shared) != nil)
    }

    @Test func onlyAnIDThatIsItsOwnFilenameIsTombstoned() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        // Kept by an older Lamp under a name the store would not give it.
        let spaced = "Workspaces/Presentations/a b.lampdeck"
        try save(deck("sunday", title: "Sunday"), in: mac, at: 1_000)
        _ = try await mac.pass()
        for id in ["a b", "sunday"] { try delete(id, in: mac, at: 4_000_000_000) }
        _ = try await mac.pass()
        let after = try await manifest(mac.store)
        #expect(after.entry(at: spaced) == nil)
        #expect(after.entry(at: "Workspaces/Presentations/sunday.lampdeck")?.isMember == false)

        // The deck in the file is the one the ledger is asked about, not
        // the one the file is named for.
        try save(deck("a/b", title: "Easter Talk"), in: mac, at: 1_000)
        try LampPresentationDeckSync.recordDeletion(
            of: "a_b", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        _ = try await mac.pass()
        #expect(try await manifest(mac.store).entry(at: shared)?.isMember == true)
        #expect(mac.store.body(at: shared) != nil)
    }
}
