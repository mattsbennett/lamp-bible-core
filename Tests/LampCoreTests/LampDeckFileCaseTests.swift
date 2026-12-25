#if canImport(Darwin)
import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// Decks on a disk that opens one file by its name in any case, as the Mac's
/// does: `Talk.lampdeck` is where the store keeps both `talk` and `Talk`.
@MainActor
struct LampDeckFileCaseTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client

    private let upper = "Workspaces/Presentations/Talk.lampdeck"
    private let lower = "Workspaces/Presentations/talk.lampdeck"

    private func deck(_ id: String, title: String) -> LampPresentationDeck {
        LampPresentationDeck(
            id: id, title: title, slides: [.init(layout: .title, blocks: [.init(kind: .title, text: title)])]
        )
    }

    private func store(_ client: Client) -> LampPresentationDeckStore {
        LampPresentationDeckStore(rootURL: client.library.rootURL)
    }

    /// As a save over a file of the other case leaves it.
    private func place(_ deck: LampPresentationDeck, named name: String, in client: Client, at seconds: TimeInterval) throws {
        let folder = store(client).decksDirectoryURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try LampPresentationDeckStore.encodedUnvalidated(deck).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path
        )
        try #require(store(client).ignoresCase, "these tests need a disk that ignores case")
    }

    private func names(_ client: Client) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: store(client).decksDirectoryURL.path)
            .filter { $0.hasSuffix(".lampdeck") }.sorted()
    }

    @Test func aDeckWhoseNameDiffersOnlyInCaseSyncsAndIsDeleted() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try place(deck("talk", title: "First"), named: "Talk.lampdeck", in: other, at: 1_000)
        _ = try await other.pass()
        #expect(other.lastOutcome?.failures == [])
        _ = try await mac.pass()
        #expect(mac.lastOutcome?.failures == [])
        #expect(try store(mac).deck(id: "talk")?.title == "First")
        #expect(try names(mac) == ["Talk.lampdeck"])
        try await mac.expectQuietPass()

        // Edited here, it goes up to the path it came from.
        try store(mac).save(deck("talk", title: "Second"))
        _ = try await mac.pass()
        _ = try await other.pass()
        #expect(try store(other).deck(id: "talk")?.title == "Second")
        #expect(mac.store.body(at: lower) == nil)

        // Deleted here, it goes from that path, and from the other Mac.
        try LampPresentationDeckSync.recordDeletion(
            of: "talk", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        try store(mac).delete(id: "talk")
        #expect(try names(mac) == [])
        _ = try await mac.pass()
        #expect(mac.store.body(at: upper) == nil)
        _ = try await other.pass()
        #expect(try names(other) == [])
        _ = try await mac.pass()
        #expect(try names(mac) == [])
        #expect(mac.lastOutcome?.failures == [])
    }

    /// Two IDs that differ in case are two decks, however the disk names them.
    @Test func decksWhoseIDsDifferOnlyInCaseNeverReplaceEachOther() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try place(deck("Talk", title: "Theirs"), named: "Talk.lampdeck", in: other, at: 3_000_000_000)
        _ = try await other.pass()
        try place(deck("talk", title: "Mine"), named: "talk.lampdeck", in: mac, at: 1_000)
        #expect(throws: LampPresentationDeckStoreError.fileHoldsAnotherDeck(saving: "Theirs", holding: "Mine")) {
            try store(mac).save(deck("Talk", title: "Theirs"))
        }
        for _ in 0..<3 {
            _ = try await mac.pass()
            #expect(try store(mac).decks().map(\.title) == ["Mine"])
            #expect(mac.store.body(at: upper) != nil && mac.store.body(at: lower) == nil)
            #expect(mac.lastOutcome?.failures == [
                "\(upper): “Theirs” on the server wasn’t installed. Lamp would keep it in the same file as "
                    + "“Mine” on this Mac, which was left as it is and isn’t synced.",
            ])
            #expect(mac.store.reads(of: upper) == 1, "asked whose it is once")
        }

        // The ledger's `talk` is not the `Talk` on the server.
        try LampPresentationDeckSync.recordDeletion(
            of: "talk", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        try store(mac).delete(id: "talk")
        _ = try await mac.pass()
        #expect(mac.store.body(at: upper) != nil)
        #expect(try store(mac).decks().map(\.title) == ["Theirs"])
    }

    /// The deletion names the deck, and a restore finds it, by its ID.
    @Test func aDeletionAndARestoreFindADeckUnderAnotherCase() throws {
        let mac = try Client()
        defer { mac.remove() }
        try place(deck("talk", title: "First"), named: "Talk.lampdeck", in: mac, at: 1_000)
        let root = mac.library.rootURL
        let backup = mac.root.appendingPathComponent("backup", isDirectory: true)
        let folder = backup.appendingPathComponent(LampPresentationDeckPortableLayout.directoryPath, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let older = folder.appendingPathComponent("talk.lampdeck")
        try LampPresentationDeckStore.encodedUnvalidated(deck("talk", title: "Older")).write(to: older)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 500)], ofItemAtPath: older.path)
        #expect(try LampPresentationDeckSync.importDecks(from: backup, into: root) == [])
        #expect(try store(mac).decks().map(\.title) == ["First"], "the newer copy here stays")
        let gone = LampPresentationDeckDeletionLedger(deletedAt: ["talk": Date(timeIntervalSince1970: 2_000)])
        #expect(try LampPresentationDeckSync.applyDeletions(gone, in: root) == ["talk"])
        #expect(try names(mac) == [])
    }

    /// The gather held the deck at one path. What comes down at another was
    /// never weighed against it.
    @Test func aDeckArrivingUnderAnotherCaseThanTheOneGatheredIsNotPutOverIt() async throws {
        let mac = try Client()
        defer { mac.remove() }
        try place(deck("talk", title: "First"), named: "Talk.lampdeck", in: mac, at: 1_000)
        let incoming = mac.root.appendingPathComponent("incoming")
        try LampPresentationDeckStore.encodedUnvalidated(deck("talk", title: "Second")).write(to: incoming)
        let learned = LampSyncLibrarySide.Learned()
        let file = store(mac).decksDirectoryURL.appendingPathComponent("Talk.lampdeck")
        learned.note(gatheredDecks: [LampExactID(upper): try LampDatabaseFileRevision(url: file)])
        let side = LampSyncLibrarySide(library: mac.library, workspace: mac.root, learned: learned) { _ in Data() }
        await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) { try await side.install(lower, from: incoming) }
        #expect(try store(mac).deck(id: "talk")?.title == "First")
        try await side.install(upper, from: incoming)
        #expect(try store(mac).deck(id: "talk")?.title == "Second")
    }

    // MARK: - One deck under two spellings

    private func body(_ client: Client, _ path: String) throws -> String? {
        try client.store.body(at: path).map { try LampPresentationDeckStore.decode($0).title }
    }

    private func rename(_ from: String, to name: String, in client: Client) throws {
        let folder = store(client).decksDirectoryURL
        try #require(Darwin.rename(
            folder.appendingPathComponent(from).path, folder.appendingPathComponent(name).path
        ) == 0)
        try #require(try names(client) == [name])
    }

    /// Two rounds settle whatever there was to settle, and the third does nothing.
    private func settle(_ clients: [Client]) async throws {
        for _ in 0..<2 {
            for client in clients {
                _ = try await client.pass()
                #expect(client.lastOutcome?.failures == [])
            }
        }
        for client in clients { try await client.expectQuietPass() }
    }

    /// The person changes the case of a deck's file, on one Mac of two.
    @Test func aDeckRenamedInCaseKeepsEveryEdit() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try place(deck("talk", title: "First"), named: "talk.lampdeck", in: mac, at: 1_000)
        try await settle([mac, other])
        try rename("talk.lampdeck", to: "Talk.lampdeck", in: mac)
        try await settle([mac, other])
        #expect(try body(mac, lower) == "First")
        // Edited here before a pass has seen the new name, then there.
        for (client, name, title) in [(mac, "Talk.lampdeck", "Second"), (other, "talk.lampdeck", "Third")] {
            try rename("talk.lampdeck", to: name, in: client)
            try store(client).save(deck("talk", title: title))
            try await settle([client, client === mac ? other : mac])
            #expect(try body(mac, lower) == title)
            for each in [mac, other] {
                #expect(try store(each).decks().map(\.title) == [title])
                #expect(try names(each) == ["talk.lampdeck"])
            }
            #expect(mac.store.body(at: upper) == nil)
        }
    }

    /// The server's `Talk.lampdeck` states `talk`, and the store names the
    /// deck made again `talk.lampdeck`.
    @Test func aDeckDeletedAndMadeAgainIsNotReplacedByTheOneDeleted() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try place(deck("talk", title: "Old"), named: "Talk.lampdeck", in: other, at: 1_000)
        try await settle([other, mac])
        try LampPresentationDeckSync.recordDeletion(
            of: "talk", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 2_000)
        )
        try store(mac).delete(id: "talk")
        try store(mac).save(deck("talk", title: "New"))
        try #require(try names(mac) == ["talk.lampdeck"])
        try await settle([mac, other])
        #expect(try body(mac, upper) == "New")
        #expect(mac.store.body(at: lower) == nil)
        for each in [mac, other] { #expect(try store(each).decks().map(\.title) == ["New"]) }
    }

    /// A backup restored where there were no decks, older or newer than what
    /// the server has under the other case.
    @Test(arguments: [500.0, 3_000_000_000])
    func aRestoredDeckMeetsTheServersCopyUnderAnotherCase(restored: Double) async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try place(deck("talk", title: "Server"), named: "Talk.lampdeck", in: other, at: 1_000)
        try await settle([other])
        let backup = mac.root.appendingPathComponent("backup", isDirectory: true)
        let folder = backup.appendingPathComponent(LampPresentationDeckPortableLayout.directoryPath, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("talk.lampdeck")
        try LampPresentationDeckStore.encodedUnvalidated(deck("talk", title: "Restored")).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: restored)], ofItemAtPath: file.path
        )
        #expect(try LampPresentationDeckSync.importDecks(from: backup, into: mac.library.rootURL) == [])
        try #require(try names(mac) == ["talk.lampdeck"])
        _ = try await mac.pass()
        // The one that lost is kept, and said to be.
        #expect(mac.lastOutcome?.failures.count == 1)
        #expect(mac.lastOutcome?.failures.first?.hasSuffix("kept beside it, as “Talk.lampdeck.kept”.") == true)
        let kept = store(mac).decksDirectoryURL.appendingPathComponent("Talk.lampdeck.kept")
        #expect(LampPresentationDeckStore.stated(in: try Data(contentsOf: kept))?.title == (restored > 1_000 ? "Server" : "Restored"))
        try await settle([mac, other])
        let newest = restored > 1_000 ? "Restored" : "Server"
        #expect(try body(mac, upper) == newest)
        #expect(mac.store.body(at: lower) == nil)
        for each in [mac, other] { #expect(try store(each).decks().map(\.title) == [newest]) }
    }

    private let wayOut = "Where its newest version is, export it, delete it, let Lamp sync, then import it. "
        + "That deletes the versions on your other devices, so export any you want from those first."

    /// A library that already has both, as an older Lamp left it, keeps what
    /// each Mac has until the person says which is the newest.
    @Test func bothSpellingsOnTheServerWaitForThePerson() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let other = try Client(sharing: mac.store)
        defer { other.remove() }
        try place(deck("talk", title: "First"), named: "talk.lampdeck", in: mac, at: 1_000)
        try await settle([mac, other])
        let old = try LampPresentationDeckStore.encodedUnvalidated(deck("talk", title: "Left behind"))
        let revision = try #require(try await mac.store.write(old, to: upper, condition: .ifAbsent))
        var bundle = try #require(try await LampSyncSettingsStore.read(from: mac.store)).bundle
        bundle.manifest = try bundle.manifest.recordingWrite(upper, revision: revision, replacing: nil, at: 1_000_000)
        _ = try await mac.store.write(bundle.encoded(), to: LampSyncFolderLayout.bundlePath, condition: .unconditional)
        try store(mac).save(deck("talk", title: "Newest"))
        let reason = "the server has it in files whose names differ only in case, “Talk.lampdeck” and “talk.lampdeck”, "
            + "so it isn’t synced. " + wayOut
        for _ in 0..<2 {
            for (client, title) in [(mac, "Newest"), (other, "First")] {
                _ = try await client.pass()
                #expect(client.lastOutcome?.failures == ["\(lower): \(reason)"])
                #expect(try store(client).decks().map(\.title) == [title])
            }
        }
        #expect(try body(mac, upper) == "Left behind")
        #expect(try body(mac, lower) == "First")

        // One with neither takes neither, and is told the same.
        let empty = try Client(sharing: mac.store)
        defer { empty.remove() }
        _ = try await empty.pass()
        #expect(try store(empty).decks().isEmpty)
        #expect(empty.lastOutcome?.failures == [upper, lower].map {
            "\($0): another file in the library differs from it only in case: \(upper), \(lower). \(wayOut)"
        })

        // What the message says to do.
        let exported = try #require(try store(mac).deck(id: "talk"))
        try LampPresentationDeckSync.recordDeletion(of: "talk", in: mac.library.rootURL)
        try store(mac).delete(id: "talk")
        _ = try await mac.pass()
        #expect(mac.store.body(at: upper) == nil && mac.store.body(at: lower) == nil)
        try store(mac).save(exported)
        try await settle([mac, other])
        for each in [mac, other] { #expect(try store(each).decks().map(\.title) == ["Newest"]) }
    }

    /// A file put on the server by hand, which the library's list lacks.
    @Test func aDeckIsNotFetchedOverTheOneHereUnderTheOtherCase() async throws {
        let mac = try Client()
        defer { mac.remove() }
        try place(deck("talk", title: "Mine"), named: "talk.lampdeck", in: mac, at: 1_000)
        try await settle([mac])
        let dropped = try LampPresentationDeckStore.encodedUnvalidated(deck("talk", title: "Dropped in"))
        _ = try await mac.store.write(dropped, to: upper, condition: .ifAbsent)
        for _ in 0..<2 {
            _ = try await mac.pass()
            #expect(try store(mac).decks().map(\.title) == ["Mine"])
            #expect(try body(mac, lower) == "Mine")
            #expect(mac.lastOutcome?.failures == [
                "\(upper): another file in the library differs from it only in case: \(lower)",
            ])
        }
    }

    private final class ServerThatAnswersShort: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        private let lock = NSLock()
        private var short: (path: String, times: Int)?
        func shorten(_ path: String, times: Int) { lock.withLock { short = (path, times) } }

        override func read(path: String) async throws -> LampSyncRemoteFile? {
            guard let file = try await super.read(path: path) else { return nil }
            let isShort = lock.withLock {
                guard let left = short, left.path == path, left.times > 0 else { return false }
                short = (path, left.times - 1)
                return true
            }
            return isShort ? LampSyncRemoteFile(data: file.data.prefix(8), revision: file.revision) : file
        }
    }

    /// Whose the server's copy is, asked and answered with part of it. Once
    /// is asked again. The same answer twice is refused, and not asked for
    /// a third time.
    @Test(arguments: [1, 2])
    func aShortReadOfTheOtherSpellingIsAskedForAgain(times: Int) async throws {
        let server = ServerThatAnswersShort()
        let mac = try Client(sharing: server)
        defer { mac.remove() }
        let other = try Client(sharing: server)
        defer { other.remove() }
        try place(deck("talk", title: "First"), named: "Talk.lampdeck", in: other, at: 1_000)
        try await settle([other])
        try place(deck("talk", title: "Mine"), named: "talk.lampdeck", in: mac, at: 3_000_000_000)
        server.shorten(upper, times: times)
        for pass in 1...times {
            _ = try await mac.pass()
            #expect(mac.lastOutcome?.deferred == (pass == 1 ? [upper] : []))
            #expect(mac.lastOutcome?.failures == (pass == 1 ? [] : [
                "\(upper): Lamp can’t tell which presentation the server’s copy holds, so it wasn’t installed.",
            ]))
            #expect(try store(mac).decks().map(\.title) == ["Mine"])
            #expect(try body(mac, upper) == "First" && server.body(at: lower) == nil)
        }
        let reads = server.reads(of: upper)
        _ = try await mac.pass()
        #expect(try body(mac, upper) == (times == 1 ? "Mine" : "First"))
        if times == 2 { #expect(server.reads(of: upper) == reads) }
    }

    /// `é` in one scalar on the server, and in two in the names Apple lists.
    @Test func aNameWhoseAccentIsWrittenAnotherWayIsNotReadEveryPass() async throws {
        let mac = try Client()
        defer { mac.remove() }
        let path = "Workspaces/Presentations/caf\u{E9}.lampdeck"
        let theirs = try LampPresentationDeckStore.encodedUnvalidated(deck("caf\u{E9}", title: "First"))
        let revision = try #require(try await mac.store.write(theirs, to: path, condition: .ifAbsent))
        try await mac.store.seed(.init(manifest: LampSyncLibraryManifest().recordingWrite(
            path, revision: revision, replacing: nil, at: 1_000_000
        )))
        _ = try await mac.pass()
        #expect(try store(mac).decks().map(\.title) == ["First"])
        let reads = mac.store.reads(of: path)
        for _ in 0..<2 {
            try await mac.expectQuietPass()
            #expect(mac.store.reads(of: path) == reads)
        }
        // It is still synced at the server's path.
        try store(mac).save(deck("caf\u{E9}", title: "Second"))
        _ = try await mac.pass()
        #expect(try body(mac, path) == "Second")
        #expect(mac.store.paths.filter { $0.hasSuffix(".lampdeck") } == [path])
    }

    /// A second name for a deck's file is no more its own than a copy is.
    @Test func aSecondNameForADecksFileIsNotItsOwn() throws {
        let mac = try Client()
        defer { mac.remove() }
        try place(deck("talk", title: "First"), named: "talk.lampdeck", in: mac, at: 1_000)
        let folder = store(mac).decksDirectoryURL
        try FileManager.default.linkItem(
            at: folder.appendingPathComponent("talk.lampdeck"), to: folder.appendingPathComponent("advent.lampdeck")
        )
        #expect(LampSyncLocalFiles.decks(inLibraryAt: mac.library.rootURL).candidates.map(\.path) == [lower])
    }

    private final class Watching: FileManager, @unchecked Sendable {
        private let lock = NSLock()
        private var looks: [Bool] = []
        var onTheMainThread: [Bool] { lock.withLock { looks } }

        override func contentsOfDirectory(
            at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options mask: DirectoryEnumerationOptions = []
        ) throws -> [URL] {
            if url.lastPathComponent == LampPresentationDeckStore.assetsDirectoryName {
                lock.withLock { looks.append(Thread.isMainThread) }
            }
            return try super.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: mask)
        }
    }

    /// The gather lists the pictures in the same call that reads the decks.
    @Test func thePassReadsDecksOffTheMainThread() async throws {
        let mac = try Client()
        defer { mac.remove() }
        try place(deck("talk", title: "First"), named: "talk.lampdeck", in: mac, at: 1_000)
        let watching = Watching()
        _ = try await mac.pass(fileManager: watching)
        #expect(watching.onTheMainThread == [false])
    }
}
#endif
