import Foundation
import GRDB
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
            try await mark(verse, in: kind == .ownID ? id : nil, on: client)
        }

        /// Dated by this clock. `saveVerseHighlight` dates the set by the real
        /// one, so late that no deletion here would ever count.
        func mark(_ verse: Int, in own: String? = nil, on client: Client) async throws {
            try await later {
                if let own {
                    _ = try await client.library.saveHighlightSet(.init(id: own, name: "Marks", translationID: "KJVs"))
                }
                let mark = try await client.library.saveVerseHighlight(
                    translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 7, setID: own
                )
                let database = LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL)
                try await DatabaseQueue(path: database.path).write { [now] in
                    try $0.execute(
                        sql: "UPDATE highlight_sets SET created = ?1, last_modified = ?1 WHERE id = ?2",
                        arguments: [now / 1_000, mark.setID]
                    )
                }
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

    /// The Mac queues nothing: the ledger alone says the set was deleted.
    enum Removal: CaseIterable { case none, queued, stuck }

    /// It goes up in the first pass, and no server or device is told that it
    /// was deleted. The other device takes it as it deletes the old one.
    @Test(arguments: Kind.allCases, Removal.allCases)
    func aSetMadeSinceGoesUpAtOnce(kind: Kind, removal: Removal) async throws {
        let (phone, path) = try await removal == .stuck ? stuck(kind) : synced(kind)
        defer { phone.remove() }
        if removal != .stuck { try await phone.delete(queuing: removal == .queued ? path : nil) }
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

    /// The other device had deleted the old set too, and queued its file.
    @Test func aSetMadeSinceReachesADeviceThatDeletedTheOldOne() async throws {
        let (phone, path) = try await synced(.ownID)
        defer { phone.remove() }
        let peer = phone.peer
        try await phone.delete(queuing: path)
        try await phone.make(verse: 1_001_002)
        try await phone.later { _ = try await peer.library.deleteHighlightSet(id: "set-1") }
        try LampSyncRemovedModules.update(inLibraryAt: peer.library.rootURL) { $0.record(path, at: phone.now + 3) }
        try await phone.pass()
        // The first of these settles its own removal.
        for _ in 1...2 { try await phone.later { _ = try await peer.pass() } }
        #expect(try await verses(peer) == [1_001_002])
        #expect(try LampSyncRemovedModules.read(fromLibraryAt: peer.library.rootURL).removedAt.isEmpty)
        try await phone.pass()
        #expect(try await verses(phone.client) == [1_001_002])
        #expect(setFiles(phone.client.store) == [path])
    }

    /// An earlier build took the old set away and never fetched the new one.
    /// It also told the server that its deletion was of the new file.
    @Test func aDeviceThatNeverGotTheNewSetGetsIt() async throws {
        let (phone, path) = try await synced(.ownID)
        defer { phone.remove() }
        try await phone.delete(queuing: nil)
        let deleted = phone.now
        try await phone.make(verse: 1_001_002)
        try await phone.pass()
        let old = try #require(phone.peer.record(path)?.installedRevision)
        try await phone.peer.library.mergePersonalDeletionLedger(try await phone.library.personalDeletionLedger())
        try await phone.peer.library.applyPersonalDeletionLedger()
        try #require(try await phone.peer.library.highlightSets().isEmpty)
        try await changeManifest(phone.client.store) {
            try $0.removing(path, at: deleted, revision: $0.entry(at: path)?.revision)
        }
        try #require(try entry(path, phone.client.store)?.isMember == true)
        try await phone.later { _ = try await phone.peer.pass() }
        #expect(phone.peer.lastOutcome?.installed == [path])
        #expect(phone.peer.record(path)?.installedRevision != old)
        #expect(try await verses(phone.peer) == [1_001_002])
    }

    private func changeManifest(
        _ store: Store, _ change: (LampSyncLibraryManifest) throws -> LampSyncLibraryManifest
    ) async throws {
        var bundle = try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath)))
        bundle.manifest = try change(bundle.manifest)
        _ = try await store.write(try bundle.encoded(), to: LampSyncFolderLayout.bundlePath, condition: .unconditional)
    }

    /// An older build puts the deleted set's own file back, not having heard.
    /// It is taken in once and brings nothing: the ledger still has the set as
    /// deleted, here and on a device that never had it.
    @Test func theOldSetsFileWrittenAgainBringsNothingBack() async throws {
        let (phone, path) = try await synced(.ownID)
        defer { phone.remove() }
        let store = phone.client.store, bytes = try #require(store.body(at: path))
        try await phone.delete(queuing: path)
        try await phone.pass()
        try await phone.later { _ = try await phone.peer.pass() }
        try #require(setFiles(store).isEmpty)
        let revision = try await store.write(bytes, to: path, condition: .ifAbsent)
        try await changeManifest(store) {
            try $0.recordingWrite(path, revision: revision, replacing: nil, at: phone.now + 5_000)
        }
        let newcomer = try Client(sharing: store)
        defer { newcomer.remove() }
        for visit in 1...3 {
            for client in [phone.client, phone.peer, newcomer] {
                try await phone.later { _ = try await client.pass() }
                #expect(try await client.library.highlightSets().isEmpty)
                #expect(client.lastOutcome?.failures == [])
                if visit > 1 { #expect(client.lastOutcome?.installed == [] && client.lastOutcome?.uploaded == []) }
            }
        }
    }

    /// The old file's date is from a clock that is ahead, past the deletion.
    @Test(arguments: Kind.allCases) func aNewSetReplacesAFileDatedAhead(kind: Kind) async throws {
        let (phone, path) = try await synced(kind)
        defer { phone.remove() }
        try await changeManifest(phone.client.store) {
            let revision = $0.entry(at: path)?.revision
            return try $0.recordingWrite(path, revision: revision, replacing: revision, at: phone.now + 3_600_000)
        }
        try await phone.delete(queuing: nil)
        for client in [phone.client, phone.peer] {
            try await phone.later { _ = try await client.pass() }
            #expect(try await client.library.highlightSets().isEmpty)
        }
        try await phone.make(verse: 1_001_002)
        try await phone.pass()
        try await phone.later { _ = try await phone.peer.pass() }
        #expect(try await verses(phone.peer) == [1_001_002])
    }

    /// Renamed on another device after it was deleted here, a set is back.
    @Test func aSetRenamedSinceComesBackOnce() async throws {
        let (phone, path) = try await synced(.ownID)
        defer { phone.remove() }
        try await phone.later { _ = try await phone.peer.library.deleteHighlightSet(id: "set-1") }
        try await phone.later {
            _ = try await phone.library.saveHighlightSet(.init(id: "set-1", name: "Renamed", translationID: "KJVs"))
        }
        try await phone.pass()
        for visit in 1...3 {
            try await phone.later { _ = try await phone.peer.pass() }
            #expect(try await phone.peer.library.highlightSets().map(\.name) == ["Renamed"])
            // The file goes up again once, without the mark deleted here.
            if visit > 2 { #expect(phone.peer.lastOutcome?.installed == []) }
            try await phone.pass()
            #expect(setFiles(phone.client.store) == [path])
        }
    }

    /// Both servers had the old set at the path, and a device of its own.
    @Test(arguments: [false, true]) func aSetMadeSinceReachesBothServersDevices(isQueued: Bool) async throws {
        let (phone, path) = try await synced(.ownID)
        defer { phone.remove() }
        let native = try Client()
        defer { native.remove() }
        // The second visit meets the server with everything sent.
        for _ in 1...2 { try await phone.pass(native.store) }
        try await phone.later { _ = try await native.pass() }
        try #require(try await verses(native) == [1_001_001] && setFiles(native.store) == [path])
        try await phone.delete(queuing: isQueued ? path : nil)
        try await phone.make(verse: 1_001_002)
        for _ in 1...2 {
            try await phone.pass()
            try await phone.later { _ = try await phone.peer.pass() }
            #expect(try await verses(phone.peer) == [1_001_002])
            try await phone.pass(native.store)
            try await phone.later { _ = try await native.pass() }
            #expect(try await verses(native) == [1_001_002])
            #expect(try phone.waiting.isEmpty)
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
        try await phone.mark(1_001_002, on: native)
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

    /// The other server's set was saved before the removal. Deleted here once
    /// that server was met, it is one set with this device's own, and goes. At
    /// a server only met since, it is kept as any item is, and so goes up.
    @Test(arguments: [false, true])
    func aSetSavedEarlierElsewhereGoesOnlyIfItsServerWasMet(wasMet: Bool) async throws {
        let phone = try Phone(.standard), native = try Client()
        defer { phone.remove(); native.remove() }
        try await phone.later { _ = try await native.pass() }
        if wasMet { try await phone.pass(native.store) }
        try await phone.make(verse: 1_001_001)
        try await phone.pass()
        let path = try #require(setFiles(phone.client.store).first)
        try await phone.mark(1_001_002, on: native)
        try await phone.delete(queuing: path)
        try await phone.later { _ = try await native.pass() }
        try await phone.pass(native.store)
        #expect(try await verses(phone.client) == (wasMet ? [] : [1_001_002]))
        for _ in 1...2 {
            try await phone.pass()
            #expect(setFiles(phone.client.store) == (wasMet ? [] : [path]))
            #expect(try phone.waiting.isEmpty)
        }
        try await phone.later { _ = try await phone.peer.pass() }
        #expect(try await verses(phone.peer) == (wasMet ? [] : [1_001_002]))
    }

    /// The other server's set was saved after the removal, so it counts as one
    /// made here since: the first server is not told of a deletion.
    @Test func aSetSavedSinceElsewhereStaysAtTheFirst() async throws {
        let (phone, path) = try await synced(.standard)
        defer { phone.remove() }
        let native = try Client()
        defer { native.remove() }
        try await phone.delete(queuing: path)
        try await phone.mark(1_001_002, on: native)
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
