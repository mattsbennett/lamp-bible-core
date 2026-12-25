import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

/// The phone deletes a highlight set and then queues the removal of its file,
/// a few milliseconds after the ledger dates the deletion. Run through the
/// real pass, as the phone does it.
@MainActor
struct LampSyncHighlightRemovalsTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Store = LampSyncLibraryPassInstallChecksTests.MemoryStore

    /// A translation's default set has one ID and one path however often it
    /// is made. A set of the reader's own has a new ID each time, and can
    /// still be given the path of the one before.
    enum Kind: CaseIterable { case ownID, standard }

    /// Time moves only where a test says, so that each deletion, removal and
    /// save has a known order.
    @MainActor private final class Phone {
        let client = try! Client(), peer: Client, kind: Kind
        var now: Int64 = 1_700_000_000_000
        private var made = 0
        var library: LampLibrary { client.library }
        private var id: String { kind == .standard ? "personal-highlights:KJVs" : "set-\(made)" }

        init(_ kind: Kind) throws {
            self.kind = kind
            peer = try Client(sharing: client.store)
            if kind == .ownID {
                client.seedHighlightModuleIDs = ["set-1": "kjvs-highlights", "set-2": "kjvs-highlights"]
            }
        }

        func remove() { client.remove(); peer.remove() }

        func later<T>(_ work: () async throws -> T) async throws -> T {
            now += 10_000
            return try await LampLibrary.$fixedMilliseconds.withValue(now) { try await work() }
        }

        func make(verse: Int) async throws {
            made += 1
            try await later {
                if kind == .ownID {
                    _ = try await library.saveHighlightSet(.init(id: id, name: "Marks", translationID: "KJVs"))
                }
                _ = try await library.saveVerseHighlight(
                    translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 7, setID: id
                )
            }
        }

        /// The ledger's time for it, and the queue's 3 ms after.
        func delete(queuing path: String?) async throws {
            try await later { _ = try await library.deleteHighlightSet(id: id) }
            if let path { try queue(path) }
        }

        func queue(_ path: String) throws {
            try LampSyncRemovedModules.update(inLibraryAt: library.rootURL) { $0.record(path, at: now + 3) }
        }

        func pass(_ other: Store? = nil) async throws {
            try await later { _ = try await client.pass(secondStore: other) }
            #expect(client.lastOutcome?.failures == [])
        }

        var waiting: [String: Int64] {
            get throws { try LampSyncRemovedModules.read(fromLibraryAt: library.rootURL).removedAt }
        }
    }

    private func setFiles(_ store: Store) -> [String] {
        store.paths.filter { LampSyncFolderLayout.kind(of: $0) == .module(.highlights) }
    }

    private func entry(_ path: String, _ store: Store) throws -> LampSyncLibraryManifest.Entry? {
        try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath)))
            .manifest.entry(at: path)
    }

    private func verses(_ client: Client) async throws -> [Int] {
        var found: [Int] = []
        for verse in [1_001_001, 1_001_002] {
            found += try await client.library.verseHighlights(translationID: "KJVs", reference: verse).map(\.reference)
        }
        return found
    }

    /// A set made, sent, and had by another device.
    private func synced(_ kind: Kind) async throws -> (Phone, path: String) {
        let phone = try Phone(kind)
        try await phone.make(verse: 1_001_001)
        try await phone.pass()
        try await phone.later { _ = try await phone.peer.pass() }
        try #require(try await verses(phone.peer) == [1_001_001])
        return (phone, try #require(setFiles(phone.client.store).first))
    }

    @Test(arguments: Kind.allCases)
    func aSetsRemovalQueuedAfterItsDeletionIsDoneInOnePass(kind: Kind) async throws {
        let (phone, path) = try await synced(kind)
        defer { phone.remove() }
        try await phone.delete(queuing: path)
        try await phone.pass()
        #expect(setFiles(phone.client.store).isEmpty)
        #expect(try phone.waiting.isEmpty)
        try await phone.later { _ = try await phone.peer.pass() }
        #expect(try await verses(phone.peer) == [])
    }

    /// As an earlier build left it: the server was told at the ledger's time,
    /// and the removal waits for good.
    private func stuck(_ kind: Kind) async throws -> (Phone, path: String) {
        let (phone, path) = try await synced(kind)
        try await phone.delete(queuing: path)
        let queue = LampSyncRemovedModules.url(inLibraryAt: phone.library.rootURL)
        let left = try Data(contentsOf: queue), deleted = phone.now
        try LampSyncRemovedModules.forget([path], inLibraryAt: phone.library.rootURL)
        try await phone.pass()
        try left.write(to: queue)
        try #require(try entry(path, phone.client.store)?.deletedAt == deleted && !phone.waiting.isEmpty)
        return (phone, path)
    }

    @Test(arguments: Kind.allCases) func aRemovalAlreadyStuckIsReleased(kind: Kind) async throws {
        let (phone, path) = try await stuck(kind)
        defer { phone.remove() }
        try await phone.pass()
        #expect(try phone.waiting.isEmpty)
        #expect(try entry(path, phone.client.store)?.isMember == false)
    }

    /// It goes up in the first pass, and no server or device is told that it
    /// was deleted.
    @Test(arguments: Kind.allCases, [false, true])
    func aSetMadeSinceGoesUpAtOnce(kind: Kind, wasStuck: Bool) async throws {
        let (phone, path) = try await wasStuck ? stuck(kind) : synced(kind)
        defer { phone.remove() }
        if !wasStuck { try await phone.delete(queuing: path) }
        let before = try entry(path, phone.client.store)?.deletedAt
        try await phone.make(verse: 1_001_002)
        for _ in 1...2 {
            try await phone.pass()
            #expect(setFiles(phone.client.store) == [path])
            let now = try entry(path, phone.client.store)
            #expect(now?.isMember == true && now?.deletedAt == before)
            #expect(try phone.waiting.isEmpty)
            #expect(try await verses(phone.client) == [1_001_002])
            try await phone.later { _ = try await phone.peer.pass() }
            #expect(try await verses(phone.peer) == [1_001_002])
        }
    }

    /// The set's copy was gathered already. Its removal isn't an earlier one's.
    @Test(arguments: Kind.allCases) func aSetDeletedDuringAPassStillGoes(kind: Kind) async throws {
        let (phone, path) = try await synced(kind)
        defer { phone.remove() }
        try await phone.later {
            _ = try await phone.client.pass(whileGathering: { try? await phone.delete(queuing: path) })
        }
        #expect(setFiles(phone.client.store).isEmpty)
        #expect(try phone.waiting.isEmpty)
    }

    /// Deleted for one server, then again after the other's copy came down.
    /// The ledger has one time for both, and the queue one for each.
    @Test func eachServerHearsOfItsOwnRemoval() async throws {
        let (phone, path) = try await synced(.standard)
        defer { phone.remove() }
        let native = try Client()
        defer { native.remove() }
        try await phone.later {
            try await native.library.saveVerseHighlight(
                translationID: "KJVs", reference: 1_001_002, startOffset: 0, endOffset: 7
            )
        }
        try await phone.later { _ = try await native.pass() }
        try #require(setFiles(native.store) == [path])
        try await phone.delete(queuing: path)
        try await phone.pass(native.store)
        try #require(try await verses(phone.client) == [1_001_002] && !phone.waiting.isEmpty)
        try await phone.delete(queuing: path)
        try await phone.pass()
        #expect(setFiles(phone.client.store).isEmpty)
        #expect(try !phone.waiting.isEmpty)
        try await phone.pass(native.store)
        #expect(setFiles(native.store).isEmpty)
        #expect(try phone.waiting.isEmpty)
    }

    /// The other server's set was saved after the removal, so it counts as one
    /// made here since: the first server is not told of a deletion.
    @Test func aSetSavedSinceElsewhereStaysAtTheFirst() async throws {
        let (phone, path) = try await synced(.standard)
        defer { phone.remove() }
        let native = try Client()
        defer { native.remove() }
        try await phone.delete(queuing: path)
        try await phone.later {
            try await native.library.saveVerseHighlight(
                translationID: "KJVs", reference: 1_001_002, startOffset: 0, endOffset: 7
            )
        }
        try await phone.later { _ = try await native.pass() }
        try await phone.pass(native.store)
        try #require(try await verses(phone.client) == [1_001_002])
        for _ in 1...2 {
            try await phone.pass()
            #expect(try entry(path, phone.client.store)?.isMember == true)
            #expect(try entry(path, phone.client.store)?.deletedAt == nil)
            #expect(try phone.waiting.isEmpty)
        }
        try await phone.later { _ = try await phone.peer.pass() }
        #expect(try await verses(phone.peer) == [1_001_002])
    }
}
