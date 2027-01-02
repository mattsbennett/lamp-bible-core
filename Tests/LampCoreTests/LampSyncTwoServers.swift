import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// `traveller` syncs with `first`, where `home` is too, and with `second`,
/// where `native` is.
@MainActor final class LampSyncTwoServers {
    typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    typealias Refusing = LampSyncServersMetTests.Refusing

    let first = Refusing(), second = Refusing()
    let traveller, home, native: Client
    /// Each change is made after the one before.
    private(set) var now = LampPinnedClock.afterAnyRealDate

    init() throws {
        traveller = try Client(sharing: first)
        home = try Client(sharing: first)
        native = try Client(sharing: second)
    }

    func remove() { for client in [traveller, home, native] { client.remove() } }

    func later<T: Sendable>(_ work: () async throws -> T) async rethrows -> T {
        now += 10_000
        return try await LampLibrary.$fixedMilliseconds.withValue(now) { try await work() }
    }

    func note(_ client: Client, _ verse: Int, _ words: String = "Words") async throws {
        _ = try await later { try await client.library.setPersonalVerseNote(reference: verse, content: words) }
    }

    func delete(_ client: Client, _ verse: Int) async throws {
        try await later { try await client.library.deleteVerseNote(id: Self.key(verse)) }
    }

    func atFirst(_ client: Client? = nil) async throws {
        try await later { _ = try await (client ?? traveller).pass() }
    }

    func atSecond() async throws {
        try await later { _ = try await traveller.pass(secondStore: second) }
    }

    /// Everyone, until nobody has anything left to say.
    func settle() async throws {
        for _ in 1...3 {
            try await atFirst()
            try await atFirst(home)
            try await atSecond()
            try await atFirst(native)
        }
    }

    nonisolated static func key(_ verse: Int) -> String {
        LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: verse)
    }

    func words(_ client: Client, _ verse: Int) async throws -> String? {
        try await client.library.verseNotes(reference: verse).first?.content
    }

    /// Gets as far as its files, and no further.
    func cutOff(_ store: Refusing, _ client: Client? = nil) async throws {
        store.stopPasses(true)
        await #expect(throws: Refusing.Refused.self) {
            try await later {
                _ = try await (client ?? traveller).pass(secondStore: store === first || client != nil ? nil : store)
            }
        }
        store.stopPasses(false)
    }

    // MARK: - The first passes after an update

    /// The traveller as the update finds it: nothing says whose its file
    /// records are, or which servers it has met.
    func updateTheTraveller() async throws {
        let root = traveller.library.rootURL
        var records = LampSyncFileRecords.load(fromLibraryAt: root)
        for source in records.sources.keys {
            records.sources[source]?.account = nil
            records.sources[source]?.isBegun = nil
        }
        try records.save(toLibraryAt: root)
        try await DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: root).path).write {
            try $0.execute(sql: "DELETE FROM sync_servers_met; DELETE FROM sync_ledger_turned;")
        }
    }

    enum Ending: CaseIterable, Sendable {
        case finished
        /// Stopped once a file had gone up, and what it learnt was saved.
        case cutOff
        /// The same, and the app was gone before it could save anything.
        case killed
    }

    /// A pass of the traveller's with a note to send, by `visit`.
    func pass(ending: Ending, note verse: Int, _ visit: () async throws -> Void) async throws {
        try await note(traveller, verse)
        guard ending != .finished else { return try await visit() }
        let file = LampSyncFileRecords.url(inLibraryAt: traveller.library.rootURL), onDisk = Kept()
        first.beforeTheBundleGoes {
            onDisk.records = try Data(contentsOf: file)
            throw Refusing.Refused()
        }
        let writes = first.paths.compactMap { first.body(at: $0) }
        await #expect(throws: Refusing.Refused.self) { try await visit() }
        try #require(!first.isBeforeTheBundleGoes)
        #expect(first.paths.compactMap { first.body(at: $0) } != writes, "it sent the note")
        if ending == .killed { try #require(onDisk.records).write(to: file) }
    }

    private final class Kept: @unchecked Sendable {
        private let lock = NSLock()
        private var data: Data?
        var records: Data? {
            get { lock.withLock { data } }
            set { lock.withLock { data = newValue } }
        }
    }
}
