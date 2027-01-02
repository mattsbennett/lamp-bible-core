import Foundation
import LampTestSupport
import Testing
@testable import LampCore
@testable import LampModuleKit

/// Whole passes over one deck where an answer is lost, a pass stops, or
/// another Mac writes in between: whoever wins, no version is on no device.
@MainActor
struct LampSyncDeckRaceTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore
    private nonisolated static let sunday = "Workspaces/Presentations/sunday.lampdeck"
    private var sunday: String { Self.sunday }

    private struct Lost: Error {}

    /// A server whose every request can be interrupted: `list`, `get` and
    /// `got`, `head`, `put` and `putted`.
    private final class HookedStore: MemoryStore, @unchecked Sendable {
        typealias Hook = @Sendable (_ op: String, _ path: String) async throws -> Void
        private let lock = NSLock()
        private var _hook: Hook?
        private var _namesDecks = true
        private var _stale: String?
        var hook: Hook? { get { lock.withLock { _hook } } set { lock.withLock { _hook = newValue } } }
        /// Whether a deck's PUT answers with its revision.
        var namesDecks: Bool { get { lock.withLock { _namesDecks } } set { lock.withLock { _namesDecks = newValue } } }
        /// What the server still answers for the deck's revision, if not its own.
        var staleRevision: String? { get { lock.withLock { _stale } } set { lock.withLock { _stale = newValue } } }

        override func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
            try await hook?("list", directory)
            return try await super.list(directory: directory)
        }

        override func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
            try await hook?("get", path)
            let file = try await super.read(path: path, into: url)
            try await hook?("got", path)
            return file
        }

        override func revision(path: String) async throws -> String? {
            try await hook?("head", path)
            if path == LampSyncDeckRaceTests.sunday, let staleRevision { return staleRevision }
            return try await super.revision(path: path)
        }

        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            try await hook?("put", path)
            let revision = try await super.write(data, to: path, condition: condition)
            try await hook?("putted", path)
            return namesDecks || path != LampSyncDeckRaceTests.sunday ? revision : nil
        }
    }

    // MARK: - Helpers

    private func decks(_ client: Client) -> LampPresentationDeckStore { .init(rootURL: client.library.rootURL) }
    private func file(_ client: Client) -> URL { decks(client).deckFileURL(for: "sunday") }

    private func deck(_ title: String, id: String = "sunday") -> LampPresentationDeck {
        LampPresentationDeck(
            id: id, title: title,
            slides: [.init(id: "slide", layout: .title, blocks: [.init(id: "block", kind: .title, text: title)])]
        )
    }

    private func save(_ title: String, in client: Client, at seconds: TimeInterval) throws {
        let url = try decks(client).save(deck(title))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path)
    }

    private func title(_ data: Data?) -> String? { data.flatMap(LampPresentationDeckStore.stated)?.title }
    private func onDisk(_ client: Client) -> String? { title(try? Data(contentsOf: file(client))) }
    private func onServer(_ store: MemoryStore) -> String? { title(store.body(at: sunday)) }

    private func kept(_ client: Client) -> [String: String] {
        let folder = decks(client).decksDirectoryURL
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix("sunday.lampdeck.") }
            .reduce(into: [:]) { $0[String($1.dropFirst("sunday.lampdeck".count))] = title(try? Data(contentsOf: folder.appendingPathComponent($1))) }
    }

    private func recordsFile(_ client: Client) -> URL {
        client.library.rootURL.appendingPathComponent(LampSyncFileRecords.filename)
    }

    /// Clients of one server that agree on the deck.
    private func clients(_ count: Int, of store: HookedStore) async throws -> [Client] {
        let clients = try (0..<count).map { _ in try Client(sharing: store) }
        try save("Agreed", in: clients[0], at: 1_000)
        for client in clients { _ = try await client.pass() }
        return clients
    }

    /// Before and after any pass these tests make.
    private let earlier: TimeInterval = 2_000, later: TimeInterval = 3_000_000_000

    // MARK: - An upload never answered

    enum Unanswered: CaseIterable, Sendable {
        case answerLost, notShownBack
        /// The app stops once the server has it: only what was on disk then is left.
        case appStopped
        /// The same, where this library had no records yet.
        case appStoppedWithoutRecords
    }

    /// Sends the deck as it is, which the server takes and this Mac never hears of.
    private func send(_ client: Client, to store: HookedStore, _ how: Unanswered) async throws {
        let records = recordsFile(client)
        let left = Kept()
        switch how {
        case .answerLost:
            store.hook = { op, path in if op == "putted", path == Self.sunday { throw Lost() } }
        case .notShownBack:
            store.namesDecks = false
            store.staleRevision = try await store.revision(path: sunday)
        case .appStopped, .appStoppedWithoutRecords:
            if how == .appStoppedWithoutRecords { try FileManager.default.removeItem(at: records) }
            store.hook = { op, path in
                guard op == "putted", path == Self.sunday else { return }
                left.data = try? Data(contentsOf: records)
                throw Lost()
            }
        }
        _ = try await client.pass(patience: .immediate)
        store.hook = nil
        store.namesDecks = true
        store.staleRevision = nil
        if how == .appStopped || how == .appStoppedWithoutRecords {
            try #require(left.data).write(to: records)
        }
    }

    private final class Kept: @unchecked Sendable {
        private let lock = NSLock()
        private var _data: Data?
        var data: Data? { get { lock.withLock { _data } } set { lock.withLock { _data = newValue } } }
    }

    @Test(arguments: Unanswered.allCases)
    func aLaterSaveGoesUpOverThisMacsOwnUnansweredOne(how: Unanswered) async throws {
        let store = HookedStore()
        let macs = try await clients(2, of: store)
        defer { macs.forEach { $0.remove() } }
        let mac = macs[0]
        // With no record the two are weighed by when they were saved.
        let weighed = how == .appStoppedWithoutRecords
        try save("Mine 1", in: mac, at: weighed ? later : earlier)
        try await send(mac, to: store, how)
        try #require(onServer(store) == "Mine 1")

        try save("Mine 2", in: mac, at: earlier + 1)
        _ = try await mac.pass()
        #expect(onDisk(mac) == "Mine 2" && onServer(store) == "Mine 2")
        #expect(kept(mac) == (weighed ? [".kept": "Agreed"] : [:]))
        #expect(mac.lastOutcome?.failures == [] && mac.keptDecks == [])
        #expect(mac.record(sunday)?.unanswered == nil)
        _ = try await macs[1].pass()
        #expect(onDisk(macs[1]) == "Mine 2")
        for client in macs { try await client.expectQuietPass() }
    }

    /// The server holds the first of three, and heard of no other.
    @Test func everyUnansweredUploadIsKnown() async throws {
        let store = HookedStore()
        let mac = try await clients(1, of: store)[0]
        defer { mac.remove() }
        try save("Mine 1", in: mac, at: earlier)
        try await send(mac, to: store, .answerLost)
        for title in ["Mine 2", "Mine 3"] {
            try save(title, in: mac, at: earlier)
            store.hook = { op, path in if op == "put", path == Self.sunday { throw Lost() } }
            _ = try await mac.pass()
        }
        store.hook = nil
        #expect(onServer(store) == "Mine 1")
        #expect(mac.record(sunday)?.unanswered?.count == 3)
        try save("Mine 4", in: mac, at: earlier)
        _ = try await mac.pass()
        #expect(onDisk(mac) == "Mine 4" && onServer(store) == "Mine 4")
        #expect(kept(mac).isEmpty)
        #expect(mac.record(sunday)?.unanswered == nil)
    }

    /// Undone to what was agreed, which is a change all the same.
    @Test func aDeckPutBackAfterAnUnansweredUploadStaysPutBack() async throws {
        let store = HookedStore()
        let mac = try await clients(1, of: store)[0]
        defer { mac.remove() }
        try save("Mine 1", in: mac, at: earlier)
        try await send(mac, to: store, .answerLost)
        try save("Agreed", in: mac, at: earlier + 1)
        _ = try await mac.pass()
        #expect(onDisk(mac) == "Agreed" && onServer(store) == "Agreed")
        #expect(kept(mac).isEmpty)
    }

    /// What another device put over it is another version, as ever.
    @Test func anotherMacsVersionOverAnUnansweredOneIsAConflict() async throws {
        let store = HookedStore()
        let macs = try await clients(2, of: store)
        defer { macs.forEach { $0.remove() } }
        try save("Mine 1", in: macs[0], at: earlier)
        try await send(macs[0], to: store, .answerLost)
        _ = try await macs[1].pass()
        try save("Theirs", in: macs[1], at: earlier)
        _ = try await macs[1].pass()
        try save("Mine 2", in: macs[0], at: later)
        _ = try await macs[0].pass()
        #expect(onDisk(macs[0]) == "Mine 2")
        #expect(kept(macs[0]) == [".kept": "Theirs"])
    }

    /// While a deck is being sent, the records on disk are the last pass's
    /// but for what was sent of the decks: not even of one sent just before.
    @Test func onlyADecksRecordChangesBeforeItIsSent() async throws {
        let store = HookedStore()
        let mac = try await clients(1, of: store)[0]
        defer { mac.remove() }
        try await mac.library.setPersonalVerseNote(reference: 1_001_001, content: "In the beginning.")
        let monday = "Workspaces/Presentations/monday.lampdeck"
        try decks(mac).save(deck("Monday", id: "monday"))
        _ = try await mac.pass()
        let before = try Data(contentsOf: recordsFile(mac)), url = recordsFile(mac)
        try await mac.library.setPersonalVerseNote(reference: 1_001_001, content: "Then")
        try save("Mine", in: mac, at: later)
        try decks(mac).save(deck("Monday again", id: "monday"))
        let seen = Kept()
        store.hook = { op, path in
            if op == "put", path == Self.sunday { seen.data = try? Data(contentsOf: url) }
            if op == "putted", path == "Notes/notes.lamp" { throw Lost() }
        }
        _ = try await mac.pass()
        store.hook = nil
        var during = try JSONDecoder().decode(LampSyncFileRecords.self, from: #require(seen.data))
        #expect(during.record(sunday, in: mac.source)?.unanswered?.count == 1)
        #expect(during.record(monday, in: mac.source)?.unanswered?.count == 1)
        for deck in [sunday, monday] { during.sources[mac.source]?.files[deck]?.unanswered = nil }
        #expect(try during == JSONDecoder().decode(LampSyncFileRecords.self, from: before))
        let notes = try #require(mac.record("Notes/notes.lamp"))
        #expect(notes.unanswered == nil)
    }

    /// The server's version, which the manifest doesn't date.
    @Test func aVersionWithNoDateIsNotCalledLater() async throws {
        let store = HookedStore()
        let mac = try await clients(1, of: store)[0]
        defer { mac.remove() }
        _ = try await store.write(
            LampPresentationDeckStore.encodedUnvalidated(deck("Theirs")), to: sunday, condition: .unconditional
        )
        try save("Mine", in: mac, at: later)
        _ = try await mac.pass()
        #expect(onDisk(mac) == "Theirs")
        #expect(kept(mac) == [".kept": "Mine"])
        #expect(mac.keptDecks == ["Theirs, \(sunday), undated, sunday.lampdeck.kept"])
        #expect(mac.lastOutcome?.failures == [])
    }

    /// The manifest names the very version that came down, and an older
    /// Lamp put no date on it.
    @Test func aVersionAnOlderLampLeftUndatedIsNotCalledLater() async throws {
        let store = HookedStore()
        let macs = try await clients(2, of: store)
        defer { macs.forEach { $0.remove() } }
        try save("Theirs", in: macs[1], at: earlier)
        _ = try await macs[1].pass()
        var bundle = try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath)))
        let revision = try await store.revision(path: sunday)
        try #require(bundle.manifest.entry(at: sunday)?.revision == revision)
        bundle.manifest.entries[sunday]?.presentSince = nil
        _ = try await store.write(bundle.encoded(), to: LampSyncFolderLayout.bundlePath, condition: .unconditional)
        try save("Mine", in: macs[0], at: later)
        _ = try await macs[0].pass()
        #expect(onDisk(macs[0]) == "Theirs")
        #expect(macs[0].keptDecks == ["Theirs, \(sunday), undated, sunday.lampdeck.kept"])
    }

    // MARK: - A pass that stops

    /// It settled the deck and could not write the bundle. The next pass
    /// that finishes says so, and only that one.
    @Test(arguments: [true, false])
    func whatAStoppedPassSettledIsSaidByTheNext(savedLaterHere: Bool) async throws {
        let store = HookedStore()
        let macs = try await clients(2, of: store)
        defer { macs.forEach { $0.remove() } }
        let (mac, other) = (macs[0], macs[1])
        try save("Theirs", in: other, at: earlier)
        _ = try await other.pass()
        try save("Mine", in: mac, at: savedLaterHere ? later : earlier)
        // Something more to send, so that there is a bundle to write.
        try decks(mac).save(deck("Monday", id: "monday"))
        for _ in 0..<2 {
            store.hook = { op, path in if op == "put", path == LampSyncFolderLayout.bundlePath { throw Lost() } }
            await #expect(throws: (any Error).self) { try await mac.pass() }
            store.hook = nil
            #expect(kept(mac) == [".kept": savedLaterHere ? "Theirs" : "Mine"])
        }
        let said = (savedLaterHere ? "Mine, \(sunday), savedLaterHere" : "Theirs, \(sunday), sentLaterThere")
            + ", sunday.lampdeck.kept"
        // Said of its own library alone.
        _ = try await other.pass()
        #expect(other.keptDecks == [])
        _ = try await mac.pass()
        #expect(mac.keptDecks == [said])
        _ = try await mac.pass()
        #expect(mac.keptDecks == [])
    }

    @Test func aDamagedDeckAStoppedPassReplacedIsSaidByTheNext() async throws {
        let store = HookedStore()
        let mac = try await clients(1, of: store)[0]
        defer { mac.remove() }
        try Data(#"{"id":"sun"#.utf8).write(to: file(mac))
        try decks(mac).save(deck("Monday", id: "monday"))
        store.hook = { op, path in if op == "put", path == LampSyncFolderLayout.bundlePath { throw Lost() } }
        await #expect(throws: (any Error).self) { try await mac.pass() }
        store.hook = nil
        #expect(onDisk(mac) == "Agreed")
        _ = try await mac.pass()
        #expect(mac.keptDecks == ["Agreed, \(sunday), damaged, sunday.lampdeck.damaged"])
        _ = try await mac.pass()
        #expect(mac.keptDecks == [])
    }

    // MARK: - Two Macs at once

    /// Another Mac's whole pass, with its own version to send, runs inside
    /// this one's: once this one has read the server's copy, or as it sends
    /// over that copy.
    @Test(arguments: ["got", "put"], [true, false])
    func anotherMacsWriteBeforeThisOnesIsNotReplaced(at moment: String, namesDecks: Bool) async throws {
        let store = HookedStore()
        let macs = try await clients(3, of: store)
        defer { macs.forEach { $0.remove() } }
        store.namesDecks = namesDecks
        try save("C", in: macs[2], at: earlier)
        _ = try await macs[2].pass()
        try save("A", in: macs[0], at: later)
        try save("B", in: macs[1], at: later + 1)
        store.hook = { @MainActor @Sendable op, path in
            guard op == moment, path == Self.sunday else { return }
            store.hook = nil
            _ = try await macs[1].pass()
        }
        _ = try await macs[0].pass()
        #expect(store.hook == nil)
        #expect(onDisk(macs[0]) == "A" && onDisk(macs[1]) == "B" && onServer(store) == "B")
        #expect(mentions(macs[0], "The remote file changed before it could be saved."))

        for _ in 0..<3 { for client in macs { _ = try await client.pass() } }
        #expect(Set(macs.map(onDisk) + [onServer(store)]).count == 1)
        let held = Set(macs.flatMap { Array(kept($0).values) } + [onServer(store) ?? ""])
        #expect(held == ["A", "B", "C"])
        for client in macs { try await client.expectQuietPass() }
    }

    /// On a server that names no revision for a write, another Mac takes this
    /// one's version, edits it and sends that before this one has asked what
    /// became of its own. `editsNext` is this Mac's next edit, made before it
    /// has seen the other's.
    @Test(arguments: [true, false])
    func anotherMacsWriteBeforeTheAnswerIsNotTakenForThisOnes(editsNext: Bool) async throws {
        let store = HookedStore()
        let macs = try await clients(2, of: store)
        defer { macs.forEach { $0.remove() } }
        store.namesDecks = false
        try save("A", in: macs[0], at: earlier)
        store.hook = { @MainActor @Sendable op, path in
            guard op == "putted", path == Self.sunday else { return }
            store.hook = nil
            _ = try await macs[1].pass()
            try self.save("B", in: macs[1], at: self.later)
            _ = try await macs[1].pass()
        }
        _ = try await macs[0].pass(patience: .immediate)
        #expect(store.hook == nil)
        #expect(onDisk(macs[0]) == "A" && onServer(store) == "B")
        #expect(macs[0].lastOutcome?.uploaded.contains(sunday) == false)
        #expect(mentions(macs[0], "sent, but the server has not shown it back yet"))
        let theirs = try await store.revision(path: sunday)
        #expect(theirs != nil && macs[0].record(sunday)?.effectiveRevision != theirs)

        if editsNext { try save("A, edited", in: macs[0], at: later + 1) }
        for _ in 0..<3 { for client in macs { _ = try await client.pass() } }
        #expect(Set(macs.map(onDisk) + [onServer(store)]).count == 1)
        let held = Set(macs.flatMap { Array(kept($0).values) } + [onServer(store) ?? ""])
        #expect(held.isSuperset(of: editsNext ? ["B", "A, edited"] : ["B"]))
        for client in macs { try await client.expectQuietPass() }
    }

    /// One small download confirms a deck, and only where the server's
    /// answer to the write named no revision.
    @Test(arguments: [true, false])
    func aDeckIsReadBackOnlyWhereItsWriteNamesNoRevision(namesDecks: Bool) async throws {
        let store = HookedStore()
        let mac = try await clients(1, of: store)[0]
        defer { mac.remove() }
        store.namesDecks = namesDecks
        try save("Mine", in: mac, at: later)
        let before = store.downloads(of: sunday)
        _ = try await mac.pass()
        #expect(onServer(store) == "Mine")
        #expect(mac.lastOutcome?.uploaded == [sunday] && mac.lastOutcome?.failures == [])
        #expect(store.downloads(of: sunday) - before == (namesDecks ? 0 : 1))
        #expect(mac.record(sunday)?.unanswered == nil)
        try await mac.expectQuietPass()
        #expect(store.downloads(of: sunday) - before == (namesDecks ? 0 : 1))
    }

    private func mentions(_ client: Client, _ words: String) -> Bool {
        client.lastOutcome?.failures.contains { $0.contains(words) } == true
    }

    // MARK: - Any order at all

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// One run: which version each was made from, and what happened.
    private final class World {
        var random: Random
        var parent: [String: String] = [:]
        var made: [String] = []
        var log: [String] = []
        /// A pass runs inside another's request.
        var nested = false
        /// Milliseconds, past the clock this Mac really has.
        var now: Int64 = 4_000_000_000_000
        init(seed: UInt64) { random = Random(state: seed) }
        func roll(_ sides: Int) -> Int { Int.random(in: 0..<sides, using: &random) }
        func tick() -> Int64 { now += 1_000; return now }
    }

    /// Two or three Macs edit, sync, fail, stop and lose their records in an
    /// order a fixed seed gives, one pass running inside another's requests.
    /// Every version ever saved is still held somewhere, or one made from it
    /// is; and left alone, they come to agree. An editor holds a deck
    /// open across passes and saves what it made from that.
    @Test(arguments: [true, false], [true, false])
    func noVersionIsEverLost(namesDecks: Bool, fails: Bool) async throws {
        for seed in 0..<6 as Range<UInt64> {
            let world = World(seed: seed &* 7_919 &+ (namesDecks ? 0 : 2) &+ (fails ? 1 : 0))
            let store = HookedStore()
            store.namesDecks = namesDecks
            let macs = try (0..<(2 + world.roll(2))).map { _ in try Client(sharing: store) }
            defer { macs.forEach { $0.remove() } }
            // Each Mac's clock, off by as much as a day.
            let skews = macs.map { _ in [0, 0, -5_000, 5_000, -7_200_000, 86_400_000][world.roll(6)] as Int64 }
            var open: [Int: LampPresentationDeck] = [:]

            func edit(_ mac: Int, from base: LampPresentationDeck?) throws {
                let name = "v\(world.made.count)"
                world.parent[name] = base?.title
                try decks(macs[mac]).save(deck(name), madeFrom: base)
                let saved = world.tick() + skews[mac]
                try FileManager.default.setAttributes(
                    [.modificationDate: Date(timeIntervalSince1970: Double(saved) / 1_000)], ofItemAtPath: file(macs[mac]).path
                )
                world.made.append(name)
                world.log.append("save \(name) on \(mac) from \(base?.title ?? "nothing")")
            }
            func current(_ mac: Int) throws -> LampPresentationDeck? { try decks(macs[mac]).deck(id: "sunday") }
            func run(_ mac: Int, stops: Bool = false) async throws {
                let before = try? Data(contentsOf: recordsFile(macs[mac]))
                do {
                    try await LampLibrary.$fixedMilliseconds.withValue(world.tick() + skews[mac]) {
                        _ = try await macs[mac].pass(patience: .immediate)
                    }
                    world.log.append("pass on \(mac): \(onDisk(macs[mac]) ?? "-") \(kept(macs[mac])), server \(onServer(store) ?? "-")")
                } catch {
                    world.log.append("pass on \(mac) threw: \(onDisk(macs[mac]) ?? "-"), server \(onServer(store) ?? "-")")
                    guard stops, let before else { return }
                    try before.write(to: recordsFile(macs[mac]))
                    world.log.append("  and left the records as they were")
                }
            }
            func lost() -> [String] {
                var held = macs.flatMap { [onDisk($0)].compactMap { $0 } + kept($0).values } + [onServer(store)].compactMap { $0 }
                held += open.values.map(\.title)
                var reached = Set<String>()
                for var version in held {
                    while reached.insert(version).inserted, let from = world.parent[version] { version = from }
                }
                return world.made.filter { !reached.contains($0) }
            }

            try edit(0, from: nil)
            for mac in macs.indices { try await run(mac) }
            for _ in 0..<10 {
                let mac = world.roll(macs.count)
                switch world.roll(12) {
                case 0...2: try edit(mac, from: current(mac))
                case 3: open[mac] = try open[mac] ?? current(mac)
                case 4:
                    if let base = open.removeValue(forKey: mac) { try edit(mac, from: base) }
                case 5:
                    try? FileManager.default.removeItem(at: recordsFile(macs[mac]))
                    world.log.append("records of \(mac) lost")
                default:
                    // By number, or between a deck's write and its answer.
                    let request = world.roll(6), what = world.roll(fails ? 4 : 3)
                    let other = (mac + 1 + world.roll(macs.count - 1)) % macs.count
                    var asked = 0, taken = false
                    store.hook = { @MainActor @Sendable op, path in
                        guard !world.nested, path == Self.sunday else { return }
                        asked += 1
                        guard request == 5 ? op == "putted" && !taken : asked == request + 1 else { return }
                        taken = true
                        world.nested = true
                        defer { world.nested = false }
                        world.log.append("at its \(op):")
                        // Only one that has the deck just sent can send another over it.
                        if op == "putted", what == 2 { try await run(other) }
                        switch what {
                        case 0: try edit(mac, from: current(mac))
                        case 1: try await run(other)
                        case 2:
                            try edit(other, from: current(other))
                            try await run(other)
                        default: throw Lost()
                        }
                    }
                    try await run(mac, stops: fails && world.roll(4) == 0)
                    store.hook = nil
                }
                let gone = lost()
                if !gone.isEmpty {
                    Issue.record("seed \(seed) lost \(gone)\n\(world.log.joined(separator: "\n"))")
                    return
                }
            }
            for (mac, base) in open.sorted(by: { $0.key < $1.key }) { try edit(mac, from: base) }
            open = [:]
            var rounds = 0, quiet = false
            while !quiet, rounds < 6 {
                for mac in macs.indices { try await run(mac) }
                rounds += 1
                quiet = Set(macs.map(onDisk) + [onServer(store)]).count == 1 && macs.allSatisfy {
                    $0.lastOutcome?.failures == [] && $0.lastOutcome?.uploaded == [] && $0.lastResult?.needsAnotherPass == false
                }
            }
            let end = lost()
            let twice = macs.contains { Set(kept($0).values).count != kept($0).count }
            #expect(end.isEmpty && quiet && !twice, "seed \(seed): lost \(end), quiet \(quiet)\n\(world.log.joined(separator: "\n"))")
        }
    }
}
