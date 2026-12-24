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
        for _ in 0..<2 { _ = try await mac.pass() }
        #expect(try store(mac).decks().map(\.title) == ["Mine"])
        #expect(mac.store.body(at: upper) != nil)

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

    /// The path a deck came by is the path it is kept and looked for at.
    @Test func aDeckThatArrivesTakesTheCaseItCameUnder() async throws {
        let mac = try Client()
        defer { mac.remove() }
        try place(deck("talk", title: "First"), named: "Talk.lampdeck", in: mac, at: 1_000)
        let incoming = mac.root.appendingPathComponent("incoming")
        try LampPresentationDeckStore.encodedUnvalidated(deck("talk", title: "Second")).write(to: incoming)
        let side = LampSyncLibrarySide(library: mac.library, workspace: mac.root) { _ in Data() }
        try await side.install(lower, from: incoming)
        #expect(try names(mac) == ["talk.lampdeck"])
        #expect(try store(mac).deck(id: "talk")?.title == "Second")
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
