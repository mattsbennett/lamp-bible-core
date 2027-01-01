import Foundation
import LampModuleKit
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

    /// A server that knows a file only by the bytes of its name.
    private final class ExactServer: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        override func read(path: String) async throws -> LampSyncRemoteFile? {
            guard paths.contains(where: { LampExactID.same($0, path) }) else { return nil }
            return try await super.read(path: path)
        }

        override func delete(path: String, condition: LampSyncWriteCondition) async throws {
            guard paths.contains(where: { LampExactID.same($0, path) }) else { return }
            try await super.delete(path: path, condition: condition)
        }
    }

    /// The server's copy is the one this Mac last had, which says nothing of
    /// which deck it is.
    @Test(arguments: twins)
    func aDeletionLeavesAnotherDeckThisMacHadAgreedOn(ids: [String]) async throws {
        let mac = try Client(sharing: ExactServer())
        defer { mac.remove() }
        let path = try path(ids[0])
        let file = try save(deck(ids[0], title: "Kept"), in: mac, at: 1_000)
        for _ in 0..<2 { _ = try await mac.pass() }
        let there = try #require(mac.store.body(at: path))
        try FileManager.default.removeItem(at: file)
        try LampPresentationDeckSync.recordDeletion(
            of: ids[1], in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        for _ in 0..<2 { _ = try await mac.pass() }
        #expect(mac.store.body(at: path) == there)
        #expect(try await manifest(mac.store).entry(at: path)?.isMember == true)
        #expect(LampExactID.same(LampPresentationDeckSync.statedID(at: file), ids[0]))
        let read = mac.store.reads(of: path)
        try await mac.expectQuietPass()
        #expect(mac.store.reads(of: path) == read)
    }

    /// The server's copy is read once for its ID, as the deletion goes out,
    /// and neither before nor after.
    @Test(arguments: ["sunday", "a_b", "Caf\u{e9}"], [false, true])
    func aDeletionOfAnAgreedDeckReadsTheServersCopyOnce(id: String, folder: Bool) async throws {
        let mac = try Client(sharing: ExactServer(listsRevisions: !folder, revisionsAreDigests: folder))
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        let path = try path(id)
        try save(deck(id, title: "Talk"), in: mac, at: 1_000)
        for client in [mac, other, mac] { _ = try await client.pass() }
        let read = mac.store.reads(of: path)
        try await mac.expectQuietPass()
        #expect(mac.store.reads(of: path) == read)

        try delete(id, in: mac, at: 4_000_000_000)
        _ = try await mac.pass()
        #expect(mac.store.body(at: path) == nil)
        #expect(mac.lastOutcome?.tombstoned == [path])
        #expect(mac.store.reads(of: path) == read + 1)
        for client in [mac, other, mac] { _ = try await client.pass() }
        #expect(mac.store.reads(of: path) == read + 1)
        #expect(try store(other).decks().isEmpty)
    }

    /// A deletion the server's deck was saved after takes nothing, so the deck
    /// is only downloaded.
    @Test func aDeckSavedSinceItsDeletionIsReadOnce() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try save(deck("sunday", title: "Again"), in: other, at: 1_000)
        _ = try await other.pass()
        try await LampSyncSettingsStore.update(in: mac.store) { bundle in
            try bundle.mergeDeckDeletions(.init(deletedAt: ["sunday": Date(timeIntervalSince1970: 500)]))
        }
        let read = mac.store.reads(of: sunday)
        _ = try await mac.pass()
        #expect(try store(mac).deck(id: "sunday")?.title == "Again")
        #expect(mac.store.reads(of: sunday) == read + 1)
    }

    /// A file sent by a pass that ended before its bundle said so, found at a
    /// path whose deck the server's record deletes.
    @Test(arguments: ["a/b", "a_b"])
    func aDeletionTakesAnUnnamedFileOnlyOfTheDeckItNames(id: String) async throws {
        let mac = try Client()
        defer { mac.remove() }
        _ = try await mac.pass()
        let body = try LampPresentationDeckStore.encodedUnvalidated(deck(id, title: "Sent"))
        _ = try await mac.store.write(body, to: shared, condition: .ifAbsent)
        try await LampSyncSettingsStore.update(in: mac.store) { bundle in
            try bundle.mergeDeckDeletions(.init(deletedAt: ["a_b": Date(timeIntervalSince1970: 4_000_000_000)]))
        }
        for _ in 0..<2 { _ = try await mac.pass() }
        #expect(mac.store.body(at: shared) == (id == "a/b" ? body : nil))
        #expect(try store(mac).decks().map(\.id) == (id == "a/b" ? ["a/b"] : []))
    }

    /// The server names the file with its accents written the other way.
    @Test(arguments: twins[1], twins[1])
    func aDeletionFindsItsDeckUnderAnotherSpellingOfItsPath(name: String, id: String) async throws {
        let mac = try Client(sharing: ExactServer())
        defer { mac.remove() }
        _ = try await mac.pass()
        let path = "Workspaces/Presentations/\(name).lampdeck"
        let body = try LampPresentationDeckStore.encodedUnvalidated(deck(id, title: "Sent"))
        _ = try await mac.store.write(body, to: path, condition: .ifAbsent)
        try await LampSyncSettingsStore.update(in: mac.store) { bundle in
            try bundle.mergeDeckDeletions(.init(deletedAt: [Self.twins[1][0]: Date(timeIntervalSince1970: 4_000_000_000)]))
        }
        for _ in 0..<2 { _ = try await mac.pass() }
        let isTheDeck = LampExactID.same(id, Self.twins[1][0])
        #expect(mac.store.body(at: path) == (isTheDeck ? nil : body))
        #expect(try store(mac).decks().count == (isTheDeck ? 0 : 1))
    }

    /// A copy that states no ID can be a short read, or what is left of
    /// another deck. It is read twice and then left, and the person is told.
    @Test func aDeletionLeavesAServersCopyThatStatesNoDeck() async throws {
        let mac = try Client()
        defer { mac.remove() }
        try save(deck("sunday", title: "Sunday"), in: mac, at: 1_000)
        for _ in 0..<2 { _ = try await mac.pass() }
        let damaged = Data("{".utf8), whole = try #require(mac.store.body(at: sunday))
        func put(_ body: Data) async throws {
            let revision = try #require(try await mac.store.revision(path: sunday))
            _ = try await mac.store.write(body, to: sunday, condition: .ifRevision(revision))
        }
        try await put(damaged)
        try delete("sunday", in: mac, at: 4_000_000_000)
        let read = mac.store.reads(of: sunday)
        for turn in 1...4 {
            _ = try await mac.pass()
            #expect(mac.store.body(at: sunday) == damaged)
            #expect(try await manifest(mac.store).entry(at: sunday)?.isMember == true)
            #expect(mac.store.reads(of: sunday) == read + min(turn, 2))
            #expect(mac.lastOutcome?.deferred == (turn < 3 ? [sunday] : []))
            #expect(said(mac, about: sunday).count == (turn < 3 ? 0 : 1))
        }
        try await put(whole)
        _ = try await mac.pass()
        #expect(mac.store.body(at: sunday) == nil)
        #expect(said(mac, about: sunday) == [])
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
