import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

/// A deck's deletion passes between this library and a server only where the
/// two agreed on the deck. The first server is the traveller's and the home
/// device's, and the second is the native's.
@MainActor
struct LampSyncDeckDeletionsByServerTests {
    private typealias Devices = LampSyncTwoServers
    private typealias Client = Devices.Client
    private typealias Sync = LampPresentationDeckSync

    private let talk = "Workspaces/Presentations/talk.lampdeck"

    private func store(_ client: Client) -> LampPresentationDeckStore { .init(rootURL: client.library.rootURL) }
    private func file(_ client: Client) -> URL { store(client).deckFileURL(for: "talk") }

    private func save(
        _ title: String, in client: Client, _ devices: Devices, picture: String? = nil, of writing: String? = nil
    ) async throws {
        try await devices.later {
            var deck = LampPresentationDeck(
                id: "talk", title: title, source: writing.map { .init(kind: .writing, id: $0) },
                slides: [.init(layout: .title, blocks: [.init(kind: .title, text: title)])]
            )
            if let picture { deck.slides[0].blocks.append(.init(kind: .image, assetPath: picture, altText: "A picture")) }
            let url = try store(client).save(deck)
            try FileManager.default.setAttributes([.modificationDate: date(devices)], ofItemAtPath: url.path)
        }
    }

    private func date(_ devices: Devices) -> Date { Date(timeIntervalSince1970: Double(devices.now) / 1_000) }

    private func delete(in client: Client, _ devices: Devices) async throws {
        try await devices.later {
            let isGone = try store(client).deleteEverywhere(id: "talk", at: date(devices))
            #expect(isGone)
        }
    }

    private func title(_ data: Data?) -> String? { data.flatMap(LampPresentationDeckStore.stated)?.title }
    private func title(_ client: Client) -> String? { title(try? Data(contentsOf: file(client))) }
    private func title(_ store: Devices.Refusing) -> String? { title(store.body(at: talk)) }

    /// Whether the server's record says the deck was deleted.
    private func isNamed(at store: Devices.Refusing) async throws -> Bool {
        let bundle = try #require(try await LampSyncSettingsStore.read(from: store)).bundle
        return LampSyncBundleLedgers.deckDeletions(in: bundle)?.names("talk") == true
    }

    private func visit(_ devices: Devices, _ account: String?, _ store: Devices.Refusing? = nil) async throws {
        let store = store ?? (account == "user:y" ? devices.second : devices.first)
        try await devices.later { _ = try await devices.traveller.pass(account: account, itsStore: store) }
    }

    // MARK: - One server

    /// What a Mac's own record of the deck can look like when another Mac's
    /// deletion reaches it.
    enum Held: CaseIterable, Sendable {
        case asLeftByThisBuild
        /// Written by a build that kept no account.
        case withNoAccount
        /// The server never named a revision of it.
        case withNoRevision
        case withNoDigest
        /// An older build's, and the first pass of this one had no network,
        /// or stopped once something had been sent.
        case metNoNetworkFirst, cutOffFirst, killedFirst
    }

    /// Leaves the traveller's records of the first server like that.
    private func leave(_ devices: Devices, _ held: Held) async throws {
        guard held != .asLeftByThisBuild else { return }
        let mac = devices.traveller, root = mac.library.rootURL
        var records = LampSyncFileRecords.load(fromLibraryAt: root)
        var record = try #require(records.sources[mac.source]?.files[talk])
        if held == .withNoRevision { (record.installedRevision, record.pendingRevision) = (nil, nil) }
        if held == .withNoDigest { record.uploadedDigest = nil }
        records.sources[mac.source]?.files[talk] = record
        records.sources[mac.source]?.account = nil
        try records.save(toLibraryAt: root)
        if held == .cutOffFirst || held == .killedFirst {
            try await devices.updateTheTraveller()
            for verse in [1_001_001, 1_001_002] {
                try await devices.pass(ending: held == .cutOffFirst ? .cutOff : .killed, note: verse) {
                    try await visit(devices, "user:x")
                }
            }
        }
        guard held == .metNoNetworkFirst else { return }
        devices.first.goOffline(true)
        for _ in 1...2 {
            await #expect(throws: Devices.Refusing.Refused.self) { try await visit(devices, "user:x") }
        }
        devices.first.goOffline(false)
    }

    enum Order: CaseIterable, Sendable { case recordsFirst, passBetween, deletionFirst }

    @Test(arguments: Held.allCases, Order.allCases)
    func aDeckOfOneServerGoesFromTheOtherMac(held: Held, order: Order) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home) = (devices.traveller, devices.home)
        try await save("Talk", in: home, devices)
        try await devices.atFirst(home)
        try await visit(devices, "user:x")
        try #require(title(mac) == "Talk")
        if order != .deletionFirst { try await leave(devices, held) }
        if order == .passBetween { try await visit(devices, "user:x") }
        try await delete(in: home, devices)
        try await devices.atFirst(home)
        #expect(title(devices.first) == nil)
        if order == .deletionFirst { try await leave(devices, held) }
        for _ in 1...2 {
            try await visit(devices, "user:x")
            #expect(title(mac) == nil)
            #expect(mac.lastOutcome?.failures == [])
        }
        try await devices.atFirst(home)
        #expect(title(devices.first) == nil && title(home) == nil)
    }

    /// The other way: this Mac's own deletion, by the same records.
    @Test(arguments: Held.allCases, [false, true])
    func aDeckDeletedHereGoesFromItsServer(held: Held, deletedFirst: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home) = (devices.traveller, devices.home)
        try await save("Talk", in: home, devices)
        try await devices.atFirst(home)
        try await visit(devices, "user:x")
        if !deletedFirst { try await leave(devices, held) }
        try await delete(in: mac, devices)
        if deletedFirst { try await leave(devices, held) }
        try await visit(devices, "user:x")
        #expect(title(devices.first) == nil && title(mac) == nil)
        try await devices.atFirst(home)
        #expect(title(home) == nil)
    }

    /// With the records gone nothing says the server had it, so it comes back,
    /// and goes the next time.
    /// Deletes the deck on a thread of its own each time a pass comes to the
    /// record, and lets the pass go on once the deletion is written down.
    private final class Deleting: @unchecked Sendable {
        private let lock = NSLock(), store: LampPresentationDeckStore, now: Date, moves: LampExclusivePlacement.Moves
        private var ends: [(ended: DispatchSemaphore, isGone: () -> Bool?)] = []

        init(_ store: LampPresentationDeckStore, at now: Date, moves: LampExclusivePlacement.Moves) {
            (self.store, self.now, self.moves) = (store, now, moves)
        }

        private final class Outcome: @unchecked Sendable { var isGone: Bool? }

        func begin() {
            guard !LampPresentationDeckDeletionRecord.isHeldHere else { return }
            let written = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0), outcome = Outcome()
            Thread.detachNewThread { [store, now, moves] in
                outcome.isGone = try? store.deleteEverywhere(id: "talk", expecting: nil, at: now, moves: moves) { written.signal() }
                written.signal()
                ended.signal()
            }
            written.wait()
            lock.withLock { ends.append((ended, { outcome.isGone })) }
        }

        /// What each deletion answered, nil where it threw.
        func outcomes() -> [Bool?] {
            lock.withLock { ends }.map { ended, isGone in
                ended.wait()
                return isGone()
            }
        }
    }

    /// The deletion is written down before the file goes, and taken back where
    /// the file can't. A pass that comes to the record in between waits.
    @Test(arguments: [false, true]) func aPassNeverSendsADeletionThatIsThenTakenBack(canGo: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let mac = devices.traveller
        try await save("Talk", in: mac, devices)
        try await visit(devices, "user:x")
        try #require(title(devices.first) == "Talk")
        let deleting = try await devices.later {
            Deleting(store(mac), at: date(devices), moves: canGo ? .system : .init(
                rename: { _, _ in EACCES }, link: { _, _ in EACCES }, plainRename: { _, _ in EACCES }
            ))
        }
        try await LampPresentationDeckDeletionRecord.$beforeLocking.withValue({ deleting.begin() }) {
            try await visit(devices, "user:x")
        }
        let outcomes = deleting.outcomes()
        #expect(!outcomes.isEmpty && outcomes.allSatisfy { $0 == (canGo ? true : nil) })
        for _ in 1...2 {
            #expect(title(devices.first) == (canGo ? nil : "Talk") && title(mac) == (canGo ? nil : "Talk"))
            #expect(try await isNamed(at: devices.first) == canGo)
            try await visit(devices, "user:x")
            #expect(mac.lastOutcome?.failures == [])
        }
    }

    @Test(arguments: [false, true]) func withoutRecordsADeckComesBackOnce(deletedHere: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home) = (devices.traveller, devices.home)
        try await save("Talk", in: home, devices)
        for client in [home, mac] { try await devices.atFirst(client) }
        let (deleting, other) = deletedHere ? (mac, home) : (home, mac)
        for round in 1...2 {
            if round == 1 { try FileManager.default.removeItem(at: LampSyncFileRecords.url(inLibraryAt: mac.library.rootURL)) }
            try await delete(in: deleting, devices)
            for client in [deleting, other, deleting] { try await devices.atFirst(client) }
            let expected = round == 1 ? "Talk" : nil
            #expect(title(mac) == expected && title(home) == expected && title(devices.first) == expected)
        }
    }

    /// A server's own deletion is its to carry out, whoever finds it: one the
    /// phone made is only on its record, with the deck's file still there.
    @Test func aDeletionOnTheServersRecordIsCarriedOutByAMacThatNeverHadTheDeck() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await save("Talk", in: devices.home, devices)
        try await devices.atFirst(devices.home)
        try await devices.later {
            try await LampSyncSettingsStore.update(in: devices.first) { bundle in
                try bundle.mergeDeckDeletions(.init(deletedAt: ["talk": date(devices)]))
            }
        }
        for _ in 1...2 {
            try await devices.atFirst()
            #expect(title(devices.first) == nil && title(devices.traveller) == nil)
        }
        try await devices.atFirst(devices.home)
        #expect(title(devices.home) == nil)
    }

    /// And whatever else that Mac deleted: a deck of its own under the same
    /// ID, which was another server's, before the deletion there or after.
    @Test(arguments: [false, true])
    func aServersDeletionIsCarriedOutThereBesideOneThatIsNotIts(laterHere: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, native) = (devices.traveller, devices.native)
        try await save("Native", in: native, devices)
        try await devices.atFirst(native)
        try await save("Talk", in: mac, devices)
        try await devices.atFirst()
        if !laterHere { try await delete(in: mac, devices) }
        try await devices.later {
            try await LampSyncSettingsStore.update(in: devices.second) { bundle in
                try bundle.mergeDeckDeletions(.init(deletedAt: ["talk": date(devices)]))
            }
        }
        if laterHere { try await delete(in: mac, devices) }
        try #require(title(devices.second) == "Native")
        for _ in 1...2 {
            try await devices.atSecond()
            #expect(title(devices.second) == nil && title(mac) == nil)
            #expect(mac.lastOutcome?.failures == [])
        }
        try await devices.atFirst(native)
        #expect(title(native) == nil)
        // The other server still hears of this Mac's own.
        try await devices.atFirst()
        #expect(title(devices.first) == nil)
    }

    /// A writing deleted on the phone takes its deck here, and then on the
    /// server, which said so itself. No record is needed of the deck.
    @Test(arguments: [true, false]) func aDeckGoesFromTheServerWithItsWriting(hasRecords: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, phone) = (devices.traveller, devices.home)
        try await devices.later {
            _ = try await mac.library.savePersonalDevotional(LampDevotional(
                id: "advent", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                title: "Advent", content: "Words", isEditable: true
            ))
        }
        try await save("Talk", in: mac, devices, of: "advent")
        // A sweep dates its removal no later than the real clock.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: file(mac).path)
        try await devices.atFirst()
        func onThePhone() async throws {
            try await devices.later { _ = try await phone.pass(syncsDecks: false) }
        }
        try await onThePhone()
        try await devices.later { _ = try await phone.library.deletePersonalDevotional(id: "advent") }
        try await onThePhone()
        if !hasRecords { try FileManager.default.removeItem(at: LampSyncFileRecords.url(inLibraryAt: mac.library.rootURL)) }
        for _ in 1...2 {
            try await devices.atFirst()
            #expect(try await mac.library.personalDevotionals().isEmpty)
            #expect(title(mac) == nil)
            #expect(title(devices.first) == nil)
        }
    }

    /// Versions kept beside a deck are the person's, and so are the pictures
    /// they show.
    @Test func aKeptVersionAndItsPicturesOutliveTheDeck() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home) = (devices.traveller, devices.home), assets = store(mac).assetsDirectoryURL
        try await save("Talk", in: home, devices, picture: "Assets/shown.png")
        for client in [home, mac] { try await devices.atFirst(client) }
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        for name in ["shown.png", "kept.png"] { try Data(name.utf8).write(to: assets.appendingPathComponent(name)) }
        let kept = file(mac).appendingPathExtension("kept")
        var version = try #require(try store(mac).deck(id: "talk"))
        version.slides[0].blocks[1].assetPath = "Assets/kept.png"
        try store(mac).encoded(version).write(to: kept)
        try await delete(in: home, devices)
        for client in [home, mac] { try await devices.atFirst(client) }
        #expect(title(mac) == nil)
        #expect(title(try? Data(contentsOf: kept)) == "Talk")
        _ = try store(mac).pruneUnreferencedAssets()
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path) == ["kept.png"])
        try await devices.atFirst()
        #expect(FileManager.default.fileExists(atPath: kept.path))
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    /// Whatever two Macs of one server have been through, lost answers, no
    /// network and an update to this build among it, they come to agree, and
    /// a deck they both have goes from both when either deletes it.
    @Test func afterAnyHistoryADeletionReachesTheOtherMac() async throws {
        for seed in UInt64(1)...16 {
            var random = Seeded(state: seed &* 7_919)
            func roll(_ sides: Int) -> Int { Int.random(in: 0..<sides, using: &random) }
            let devices = try Devices()
            defer { devices.remove() }
            let macs = [devices.traveller, devices.home], server = devices.first
            var account: String?, history: [String] = []
            func pass(_ client: Client) async throws {
                do { try await devices.later { _ = try await client.pass(account: account, itsStore: server) } }
                catch is Devices.Refusing.Refused {}
                // One that came down has the real clock's date, before any here.
                if let modified = LampFileModification.date(of: file(client)), modified < Date(timeIntervalSince1970: TimeInterval(LampPinnedClock.secondsAfterAnyRealDate)) {
                    try FileManager.default.setAttributes([.modificationDate: date(devices)], ofItemAtPath: file(client).path)
                }
            }
            func settle() async throws { for client in macs + macs + macs { try await pass(client) } }
            try await save("0", in: macs[0], devices)
            try await settle()
            for step in 1...10 {
                let mac = roll(2), doing = roll(6)
                history.append("\(mac):\(doing)")
                if step == 5 { account = "user:x" }
                switch doing {
                case 0: try await save("\(step)", in: macs[mac], devices)
                case 1 where title(macs[mac]) != nil: try await delete(in: macs[mac], devices)
                case 2: server.goOffline(true)
                case 3: server.loseAnswers(true)
                case 4: server.stopPasses(true)
                default: break
                }
                if doing > 1 { try await pass(macs[mac]) }
                server.goOffline(false)
                server.loseAnswers(false)
                server.stopPasses(false)
            }
            try await settle()
            let titles = macs.map(title)
            #expect(titles[0] == titles[1] && titles[0] == title(server), "seed \(seed): \(history) \(titles)")
            if titles[0] == nil {
                try await save("again", in: macs[roll(2)], devices)
                try await settle()
            }
            try #require(macs.allSatisfy { title($0) != nil }, "seed \(seed): \(history)")
            let mac = roll(2)
            try await delete(in: macs[mac], devices)
            for client in [macs[mac], macs[1 - mac], macs[mac]] { try await pass(client) }
            #expect(macs.allSatisfy { title($0) == nil } && title(server) == nil, "seed \(seed): \(history)")
        }
    }

    // MARK: - Two servers

    /// Each has a deck of this ID, and the traveller deletes the first's.
    @Test(arguments: [false, true]) func aDeletionLeavesTheDeckOfAServerThatNeverHadIt(metWithDecksOff: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home, native) = (devices.traveller, devices.home, devices.native)
        try await save("Native", in: native, devices)
        try await devices.atFirst(native)
        if metWithDecksOff {
            // Met, but for its decks.
            try await devices.later { _ = try await mac.pass(syncsDecks: false, secondStore: devices.second) }
            try #require(try await mac.library.syncServersMet().servers.count == 1)
        }
        try await save("Talk", in: home, devices)
        for client in [home, mac] { try await devices.atFirst(client) }
        try await delete(in: mac, devices)
        try await devices.atSecond()
        #expect(title(devices.second) == "Native" && title(mac) == "Native")
        #expect(try await !isNamed(at: devices.second))
        // And it stays: the old deletion takes it from neither.
        for _ in 1...2 { try await devices.atSecond() }
        #expect(title(devices.second) == "Native" && title(mac) == "Native")
        #expect(try await !isNamed(at: devices.second))
        try await devices.atFirst(native)
        #expect(title(native) == "Native")
        // It is this library's now, and goes from it as any deck does.
        try await delete(in: mac, devices)
        try await devices.atSecond()
        #expect(title(devices.second) == nil)
    }

    /// Both had it, so it goes from both, though only one is there first.
    @Test func aDeletionReachesEveryServerThatHadTheDeck() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await save("Talk", in: devices.home, devices)
        try await devices.atFirst(devices.home)
        try await devices.settle()
        try #require(title(devices.native) == "Talk")
        try await delete(in: devices.traveller, devices)
        try await devices.settle()
        for client in [devices.traveller, devices.home, devices.native] { #expect(title(client) == nil) }
        #expect(title(devices.first) == nil && title(devices.second) == nil)
        // One heard from a server goes on to the other the same way.
        try await save("Again", in: devices.home, devices)
        try await devices.settle()
        try #require(title(devices.native) == "Again")
        try await delete(in: devices.native, devices)
        try await devices.settle()
        for client in [devices.traveller, devices.home, devices.native] { #expect(title(client) == nil) }
        #expect(title(devices.first) == nil && title(devices.second) == nil)
    }

    /// Deleted at the second server, later than this library's was saved,
    /// before the two ever met. A deletion of its path can be the later one,
    /// as where the deck went with its writing.
    @Test(arguments: [false, true])
    func aServersOldDeletionLeavesADeckItNeverGave(itsPathLater: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home, native) = (devices.traveller, devices.home, devices.native)
        try await save("Talk", in: mac, devices)
        for client in [mac, home] { try await devices.atFirst(client) }
        try await save("Native", in: native, devices)
        try await devices.atFirst(native)
        try await delete(in: native, devices)
        try await devices.atFirst(native)
        try #require(try await isNamed(at: devices.second))
        if itsPathLater {
            _ = try await LampSyncSettingsStore.update(in: devices.second) { bundle in
                let deleted = try #require(bundle.manifest.entry(at: talk)?.deletedAt)
                bundle.manifest = try bundle.manifest.removing(talk, at: deleted + 5_000, revision: nil)
                try #require(bundle.manifest.entry(at: talk)?.deletedAt == deleted + 5_000)
            }
        }
        for _ in 1...2 {
            try await devices.atSecond()
            #expect(title(mac) == "Talk" && title(devices.second) == "Talk")
            #expect(mac.lastOutcome?.failures == [])
            for client in [mac, home] { try await devices.atFirst(client) }
            #expect(title(home) == "Talk" && title(devices.first) == "Talk")
        }
        #expect(try await !isNamed(at: devices.first))
        // Agreed on now, so a deletion there takes it here.
        try await devices.atFirst(native)
        try #require(title(native) == "Talk")
        try await delete(in: native, devices)
        try await devices.settle()
        #expect(title(mac) == nil && title(home) == nil)
    }

    /// Another device writes to the server just as this one's record goes in,
    /// so it is worked out again.
    @Test func aRecordWorkedOutAgainStillLeavesOutTheOtherServersDecks() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, native) = (devices.traveller, devices.native)
        try await save("Talk", in: mac, devices)
        try await devices.atFirst()
        try await delete(in: mac, devices)
        try await devices.note(mac, 1_001_001)
        try await devices.note(native, 1_001_002)
        try await devices.atFirst(native)
        devices.second.beforeTheBundleGoes { [second = devices.second] in
            _ = try await LampSyncSettingsStore.update(in: second) { bundle in
                try bundle.mergeDeckDeletions(.init(deletedAt: ["other": Date(timeIntervalSince1970: 1_000)]))
            }
        }
        try await devices.atSecond()
        #expect(!devices.second.isBeforeTheBundleGoes)
        #expect(try await !isNamed(at: devices.second))
    }

    @Test func aDeletionIsNeverToldToAnotherAccountAtTheAddress() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let mac = devices.traveller
        try await save("Native", in: devices.native, devices)
        try await devices.atFirst(devices.native)
        try await save("Talk", in: mac, devices)
        try await visit(devices, "user:x")
        try await delete(in: mac, devices)
        try await visit(devices, "user:y")
        #expect(title(devices.second) == "Native" && title(mac) == "Native")
        #expect(try await !isNamed(at: devices.second))
    }

    // MARK: - Sent, with no answer

    enum ThereNow: CaseIterable, Sendable { case sentFromHere, anotherMacs, nothing, unreadable }

    /// The deck went up and this Mac never heard so. It goes from there only
    /// as a version this Mac sent.
    @Test(arguments: ThereNow.allCases) func aDeckSentWithNoAnswerAndDeleted(there: ThereNow) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home) = (devices.traveller, devices.home), first = devices.first
        try await devices.atFirst()
        try await save("Talk", in: mac, devices)
        first.loseAnswers(true)
        try? await devices.atFirst()
        first.loseAnswers(false)
        try #require(title(first) == "Talk")
        let record = try #require(mac.record(talk))
        try #require(record.unanswered?.count == 1 && record.uploadedDigest == nil && record.effectiveRevision == nil)
        switch there {
        case .sentFromHere, .unreadable: break
        case .anotherMacs:
            try await devices.atFirst(home)
            try await save("Edited", in: home, devices)
            try await devices.atFirst(home)
            try #require(title(first) == "Edited")
        case .nothing:
            try await first.delete(path: talk, condition: .ifRevision(try #require(try await first.revision(path: talk))))
        }
        try await delete(in: mac, devices)
        if there == .unreadable {
            first.refuseData(at: talk)
            try await devices.atFirst()
            #expect(title(first) == "Talk")
            #expect(mac.lastOutcome?.deferred == [talk])
            #expect(try await !isNamed(at: first))
            first.refuseData(at: nil)
        }
        for _ in 1...2 { try await devices.atFirst() }
        #expect(title(first) == (there == .anotherMacs ? "Edited" : nil))
        #expect(title(mac) == (there == .anotherMacs ? "Edited" : nil))
        #expect(try await isNamed(at: first) == (there == .sentFromHere || there == .unreadable))
        guard there == .nothing else { return }
        // Asked once, and not at every pass from then on.
        let asked = first.reads(of: talk)
        try await devices.atFirst()
        #expect(first.reads(of: talk) == asked && mac.record(talk) == nil)
    }

    /// Nor does a deletion there take one that was only sent.
    @Test func aDeckOnlySentIsNotTheServersToDelete() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home) = (devices.traveller, devices.home)
        try await devices.atFirst()
        try await save("Talk", in: mac, devices)
        devices.first.loseAnswers(true)
        try? await devices.atFirst()
        devices.first.loseAnswers(false)
        try await devices.atFirst(home)
        try #require(title(home) == "Talk")
        try await delete(in: home, devices)
        try await devices.atFirst(home)
        try await devices.atFirst()
        #expect(title(mac) == "Talk" && title(devices.first) == "Talk")
    }
}
