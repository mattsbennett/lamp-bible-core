import Foundation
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
    private(set) var now: Int64 = 1_800_000_000_000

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
}
