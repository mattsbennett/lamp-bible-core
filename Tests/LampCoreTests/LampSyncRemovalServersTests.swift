import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// A module or file removed here goes from the servers that had it from this
/// device or gave it, whenever each is next visited, and from no other.
@MainActor
struct LampSyncRemovalServersTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Devices = LampSyncTwoServers
    private typealias Queue = LampSyncRemovedModules

    private let book = "Books/study.lamp", module = "Notes/study.lamp"
    private let firstSource = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/sync/")!)
    private let secondSource = LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!)

    private func installed(_ client: Client) async throws -> [String] {
        try await client.library.installedModules().filter { $0.kind == .book }.map(\.id)
    }

    /// Of notes and writings, editable or as they came.
    private func modules(_ client: Client) async throws -> [String] {
        try await client.library.installedModules().filter { $0.kind != .book }.map(\.id)
            + client.library.editableModules().map(\.id)
    }

    private func installBook(_ client: Client, title: String = "Study") async throws {
        _ = try await client.library.install(from: SyncModuleFixture.studyBook(in: client.root, title: title))
    }

    private func removeBook(_ devices: Devices, _ client: Client) async throws {
        let found = try #require(try await client.library.installedModules().first { $0.id == "study" })
        try await devices.later {
            try await client.library.removeQueuingForSync(found, at: Date(timeIntervalSince1970: Double(devices.now) / 1_000))
        }
    }

    private func queue(_ client: Client) throws -> Queue { try Queue.read(fromLibraryAt: client.library.rootURL) }

    /// Which of the two servers the removal still waits for.
    private func named(_ path: String, _ client: Client) throws -> [Bool] {
        let queue = try queue(client)
        return [firstSource, secondSource].map { queue.isNamed(path, for: $0) }
    }

    private func queueFile(_ client: Client) throws -> [String: Any] {
        let data = try Data(contentsOf: Queue.url(inLibraryAt: client.library.rootURL))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// As a build that knows only the times leaves it.
    private func rewriteAsAnOlderBuild(_ client: Client) throws {
        let kept = try queueFile(client).filter { $0.key == "removedAt" }
        try JSONSerialization.data(withJSONObject: kept).write(to: Queue.url(inLibraryAt: client.library.rootURL))
    }

    private func recordsFile(_ client: Client) -> URL { LampSyncFileRecords.url(inLibraryAt: client.library.rootURL) }

    private func bookIsOn(_ store: Devices.Refusing) -> Bool { store.paths.contains(book) }

    // MARK: - Every server that had it

    @Test func aBookDeletedDuringAnUnfinishedFirstSyncGoesEverywhere() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home) = (devices.traveller, devices.home)
        try await installBook(home)
        try await devices.atFirst(home)
        try await devices.note(phone, 1_001_001)
        try await devices.cutOff(devices.first)
        try #require(try await installed(phone) == ["study"])
        try await removeBook(devices, phone)
        try await devices.cutOff(devices.first)
        try #require(try await phone.library.syncServersMet().servers.isEmpty)
        #expect(try queue(phone).removedAt[book] != nil)
        // Before the server is met, and never back on the way.
        for _ in 1...2 {
            try await devices.atFirst()
            #expect(!bookIsOn(devices.first))
            #expect(try await installed(phone).isEmpty)
            #expect(try queue(phone).removedAt.isEmpty)
            try await devices.atFirst(home)
            #expect(try await installed(home).isEmpty)
        }
    }

    /// Both devices have a module "study". The server never takes the
    /// phone's, but the phone has taken the server's.
    @Test func aModuleDeletedWhileItIsApartGoesEverywhere() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home) = (devices.traveller, devices.home), path = "Writing/study.lamp"
        for (client, id) in [(home, "a"), (phone, "b")] {
            try await client.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await devices.later {
                _ = try await client.library.savePersonalDevotional(LampDevotional(
                    id: id, moduleID: "study", moduleName: "Study", title: id, content: "Words", isEditable: true
                ))
            }
            if client === home { try await devices.atFirst(home) }
        }
        devices.first.refuse([.module(.devotionals)], readsToo: false)
        try await devices.atFirst()
        let met = try #require(try await phone.library.syncServersMet().servers.first)
        try #require(met.collections.contains { $0.path == path && $0.number == nil })
        try #require(phone.record(path) != nil)
        try await devices.later { _ = try await phone.library.deleteEditableModule(id: "study") }
        devices.first.refuse([])
        for _ in 1...2 {
            try await devices.atFirst()
            #expect(!devices.first.paths.contains(path))
            #expect(try await modules(phone).isEmpty)
            #expect(try queue(phone).removedAt.isEmpty)
            try await devices.atFirst(home)
            #expect(try await modules(home).isEmpty)
        }
    }

    /// The server's own module of that name is another one.
    @Test func aModuleNeverExchangedStaysOnTheServer() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home) = (devices.traveller, devices.home)
        for client in [home, phone] {
            try await client.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
            try await devices.later {
                _ = try await client.library.setPersonalVerseNote(reference: 1_001_001, moduleID: "study", content: "Words")
            }
        }
        try await devices.atFirst(home)
        try await devices.later { _ = try await phone.library.deleteEditableModule(id: "study") }
        try #require(try queue(phone).removedAt[module] != nil)
        for _ in 1...2 {
            try await devices.atFirst()
            try await devices.atFirst(home)
        }
        #expect(devices.first.paths.contains(module))
        #expect(try await home.library.verseNotes(reference: 1_001_001, moduleID: "study").count == 1)
        #expect(try await modules(phone) == ["study"])
        #expect(try queue(phone).removedAt.isEmpty)
    }

    // MARK: - And no other

    /// The second server's book at the same path is another book. The first
    /// takes it in as any other new one, once its own is gone.
    @Test(arguments: [1, 2, 3])
    func aBookRemovedForOneServerStaysAtTheOther(visits: Int) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        try await installBook(native, title: "Another study")
        try await devices.atFirst(native)
        try await installBook(home)
        try await devices.atFirst(home)
        try await devices.atFirst()
        try await removeBook(devices, traveller)
        #expect(try named(book, traveller) == [true, false])
        for _ in 1...visits {
            try await devices.atSecond()
            #expect(traveller.lastOutcome?.tombstoned == [])
            #expect(traveller.lastOutcome?.deletedLocally == [])
            try await devices.atFirst(native)
            #expect(try await installed(traveller) == ["study"])
            #expect(try await installed(native) == ["study"])
            #expect(bookIsOn(devices.second))
            #expect(try named(book, traveller) == [true, false])
        }
        try await devices.atFirst()
        try await devices.atFirst(home)
        #expect(!bookIsOn(devices.first))
        #expect(try await installed(home).isEmpty)
        #expect(try queue(traveller).removedAt.isEmpty)
        try await devices.settle()
        for store in [devices.first, devices.second] { #expect(bookIsOn(store)) }
        for client in [traveller, home, native] { #expect(try await title(client) == "Another study") }
    }

    /// The first server is told that its own book went. What the second gave
    /// is still shared with the second, and goes when that is deleted there.
    @Test func tellingOneServerForgetsNothingOfTheOther() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        try await installBook(native, title: "Another study")
        try await devices.atFirst(native)
        try await installBook(home)
        try await devices.atFirst(home)
        try await devices.atFirst()
        try await removeBook(devices, traveller)
        try await devices.atSecond()
        try await devices.atFirst()
        #expect(!bookIsOn(devices.first))
        #expect(try await title(traveller) == "Another study")
        try await removeBook(devices, native)
        try await devices.atFirst(native)
        #expect(!bookIsOn(devices.second))
        try await devices.atSecond()
        #expect(traveller.lastOutcome?.deletedLocally == [book])
        #expect(try await installed(traveller).isEmpty)
        #expect(!bookIsOn(devices.second))
    }

    @Test func aBookOnBothServersGoesFromEachAsItIsVisited() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        try await installBook(traveller)
        try await devices.settle()
        for client in [home, native] { try #require(try await installed(client) == ["study"]) }
        try await removeBook(devices, traveller)
        #expect(try named(book, traveller) == [true, true])
        try await devices.atFirst()
        try await devices.atFirst(home)
        #expect(try await installed(home).isEmpty)
        #expect(try named(book, traveller) == [false, true])
        #expect(try queue(traveller).removedAt.count == 1)
        try await devices.atSecond()
        try await devices.atFirst(native)
        #expect(try await installed(native).isEmpty)
        #expect(try queue(traveller).removedAt.isEmpty)
        try await devices.settle()
        for client in [traveller, home, native] { #expect(try await installed(client).isEmpty) }
    }

    /// What a pass writes down of the servers is no work for another pass:
    /// not one that stopped, nor one after which another server still waits.
    @Test func aRemovalStillWaitingIsNoNewWork() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller, root = traveller.library.rootURL
        try await installBook(traveller)
        try await devices.settle()
        try await removeBook(devices, traveller)
        let work = LampSyncLocalWork.marks(inLibraryAt: root)[Queue.filename]
        try #require(work != nil)
        for stops in [true, false] {
            let before = try queue(traveller)
            devices.first.stopPasses(stops)
            do { try await devices.atFirst() } catch is Devices.Refusing.Refused {}
            try #require(try queue(traveller) != before)
            #expect(try named(book, traveller) == [stops, true])
            #expect(LampSyncLocalWork.marks(inLibraryAt: root)[Queue.filename] == work)
        }
        try await devices.atSecond()
        #expect(try queue(traveller).removedAt.isEmpty)
        #expect(LampSyncLocalWork.marks(inLibraryAt: root)[Queue.filename] != work)
    }

    /// Exported for the second server, which has yet to have it, and deleted
    /// before it was sent.
    @Test func aModuleDeletedAsAnotherServerIsVisitedIsNotSentThere() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller, library = traveller.library
        try await library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
        try await devices.atFirst()
        try await devices.later {
            _ = try await traveller.pass(secondStore: devices.second, whileGathering: {
                do { _ = try await library.deleteEditableModule(id: "study") } catch { Issue.record(error) }
            })
        }
        try #require(try await library.editableModules().isEmpty)
        #expect(!devices.second.paths.contains(module))
        #expect(try named(module, traveller) == [true, false])
        try await devices.atFirst()
        #expect(!devices.first.paths.contains(module))
        #expect(try queue(traveller).removedAt.isEmpty)
    }

    // MARK: - Two accounts at one address

    /// The first server is one account's and the second another's, at the one
    /// address, whose file records they share. Each has a book of the same
    /// name, and the traveller has the first's.
    private func atTwoAccounts() async throws -> Devices {
        let devices = try Devices()
        try await installBook(devices.native, title: "Another study")
        try await devices.atFirst(devices.native)
        // The two servers' revisions of the book are different ones.
        try await devices.note(devices.home, 1_001_001)
        try await devices.atFirst(devices.home)
        try await installBook(devices.home)
        try await devices.atFirst(devices.home)
        try await visit(devices, "user:x")
        try #require(try await installed(devices.traveller) == ["study"])
        try #require(records(devices.traveller)?.effectiveRevision != nil)
        return devices
    }

    private func records(_ client: Client) -> LampSyncFileRecords.Record? { client.record(book) }

    private func visit(_ devices: Devices, _ account: String?, _ store: Devices.Refusing? = nil) async throws {
        let store = store ?? (account == "user:y" ? devices.second : devices.first)
        try await devices.later { _ = try await devices.traveller.pass(account: account, itsStore: store) }
    }

    private func isNamed(_ client: Client, as account: String?) throws -> Bool {
        try queue(client).isNamed(book, for: firstSource, account: account)
    }

    @Test func aRemovalIsNeverToldToAnotherAccountAtTheAddress() async throws {
        let devices = try await atTwoAccounts()
        defer { devices.remove() }
        let (mac, home, native) = (devices.traveller, devices.home, devices.native)
        try await removeBook(devices, mac)
        try #require(try isNamed(mac, as: "user:x"))
        // Listed after the first of these.
        for _ in 1...3 {
            try await visit(devices, "user:y")
            #expect(mac.lastOutcome?.tombstoned == [])
            #expect(bookIsOn(devices.second))
            #expect(try isNamed(mac, as: "user:x") && !isNamed(mac, as: "user:y"))
        }
        try await visit(devices, "user:x")
        #expect(!bookIsOn(devices.first))
        #expect(try queue(mac).removedAt.isEmpty)
        try await devices.atFirst(home)
        #expect(try await installed(home).isEmpty)
        try await devices.atFirst(native)
        #expect(try await installed(native) == ["study"])
    }

    /// The records are whoever's was there last.
    @Test func aRemovalAfterSeveralAccountsIsForTheLast() async throws {
        let devices = try await atTwoAccounts()
        defer { devices.remove() }
        let mac = devices.traveller
        for account in ["user:y", "user:x"] { try await visit(devices, account) }
        try await removeBook(devices, mac)
        #expect(try isNamed(mac, as: "user:x") && !isNamed(mac, as: "user:y"))
        try await visit(devices, "user:x")
        #expect(!bookIsOn(devices.first))
        #expect(try queue(mac).removedAt.isEmpty)
        try await visit(devices, "user:y")
        #expect(bookIsOn(devices.second))
        #expect(try await installed(mac) == ["study"])
        // Come back once from there, it goes from there.
        try await removeBook(devices, mac)
        #expect(try isNamed(mac, as: "user:y"))
        try await visit(devices, "user:y")
        #expect(!bookIsOn(devices.second))
    }

    /// Whose copy the book here is can't be told, so it comes back.
    @Test func aRemovalAfterAnotherAccountsPassStoppedIsForNobody() async throws {
        let devices = try await atTwoAccounts()
        defer { devices.remove() }
        let mac = devices.traveller
        devices.second.stopPasses(true)
        await #expect(throws: Devices.Refusing.Refused.self) { try await visit(devices, "user:y") }
        devices.second.stopPasses(false)
        try await removeBook(devices, mac)
        #expect(try !isNamed(mac, as: "user:x") && !isNamed(mac, as: "user:y") && !isNamed(mac, as: nil))
        try await visit(devices, "user:x")
        #expect(mac.lastOutcome?.tombstoned == [])
        #expect(bookIsOn(devices.first) && bookIsOn(devices.second))
        #expect(try await installed(mac) == ["study"])
        #expect(try queue(mac).removedAt.isEmpty)
        // And once only.
        try await removeBook(devices, mac)
        try await visit(devices, "user:x")
        #expect(!bookIsOn(devices.first) && bookIsOn(devices.second))
        #expect(try await installed(mac).isEmpty)
    }

    private func saveDeck(_ client: Client) throws {
        _ = try LampPresentationDeckStore(rootURL: client.library.rootURL).save(LampPresentationDeck(id: "deck", title: "Talk", slides: [
            .init(layout: .scripture, blocks: [.init(kind: .title, text: "Talk")])
        ]))
    }

    /// Killed as the other account's book comes down, and as late as just
    /// before the records are saved. They are in one file with whose they are,
    /// which is also written before each deck is sent.
    @Test(arguments: [false, true], [false, true])
    func aKillLeavesTheRecordsNobodys(late: Bool, sendingADeck: Bool) async throws {
        let devices = try await atTwoAccounts()
        defer { devices.remove() }
        let mac = devices.traveller, file = recordsFile(mac), then = LockedData()
        if sendingADeck { try saveDeck(mac) }
        let keep: @Sendable () throws -> Void = { then.data = try Data(contentsOf: file) }
        if late { devices.second.beforeTheBundleGoes { try keep() } }
        else { devices.second.beforeDownload(book) { try keep() } }
        try await visit(devices, "user:y")
        #expect(LampSyncFileRecords.load(fromLibraryAt: mac.library.rootURL).sources[firstSource]?.account == "user:y")
        try #require(then.data).write(to: file)
        try await removeBook(devices, mac)
        for account in ["user:y", "user:x"] {
            #expect(try !isNamed(mac, as: account))
            try await visit(devices, account)
            #expect(mac.lastOutcome?.tombstoned == [])
        }
        #expect(bookIsOn(devices.first) && bookIsOn(devices.second))
    }

    /// The first records there have ever been, written as a deck is sent by a
    /// pass that is killed.
    @Test func recordsBegunByAKilledPassAreItsAccounts() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let mac = devices.traveller, file = recordsFile(mac), then = LockedData()
        try await installBook(devices.home)
        try await devices.atFirst(devices.home)
        try await installBook(devices.native, title: "Another study")
        try await devices.atFirst(devices.native)
        try saveDeck(mac)
        devices.first.beforeTheBundleGoes { then.data = try Data(contentsOf: file) }
        try await visit(devices, "user:x")
        try #require(then.data).write(to: file)
        try #require(records(mac) != nil)
        try await removeBook(devices, mac)
        #expect(try isNamed(mac, as: "user:x") && !isNamed(mac, as: "user:y"))
        try await visit(devices, "user:y")
        #expect(bookIsOn(devices.second))
        try await visit(devices, "user:x")
        #expect(!bookIsOn(devices.first))
    }

    /// The other account's server wouldn't give its book, so the one here is
    /// still the first's, and so is its record.
    @Test(arguments: [false, true]) func aFileTheOtherAccountsServerNeverGaveIsNotItsOwn(givenByAPassThatStops: Bool) async throws {
        let devices = try await atTwoAccounts()
        defer { devices.remove() }
        let mac = devices.traveller
        devices.second.refuse([.module(.books)])
        for _ in 1...2 { try await visit(devices, "user:y") }
        try #require(try await mac.library.syncServersMet().servers.count == 2)
        if givenByAPassThatStops {
            devices.second.refuse([])
            try await devices.note(mac, 1_001_002)
            devices.second.stopPasses(true)
            await #expect(throws: Devices.Refusing.Refused.self) { try await visit(devices, "user:y") }
            devices.second.stopPasses(false)
            try await removeBook(devices, mac)
            #expect(try isNamed(mac, as: "user:y"))
            return
        }
        try await removeBook(devices, mac)
        #expect(try !isNamed(mac, as: "user:y"))
        devices.second.refuse([])
        try await visit(devices, "user:y")
        #expect(bookIsOn(devices.second))
        try #require(try await installed(mac) == ["study"])
        // Given at last, it is.
        try await removeBook(devices, mac)
        #expect(try isNamed(mac, as: "user:y"))
        try await visit(devices, "user:y")
        #expect(!bookIsOn(devices.second) && bookIsOn(devices.first))
    }

    /// Nor is a deck only sent there, with no answer.
    @Test func aDeckSentWithNoAnswerIsStillTheOtherAccounts() {
        var records = LampSyncFileRecords()
        let deck = "Workspaces/Presentations/deck.lampdeck"
        func pass(as account: String, _ change: (inout LampSyncFileRecords) -> Void) -> [String?] {
            let start = records
            _ = records.beginPass(in: firstSource, as: account)
            change(&records)
            records.endPass(in: firstSource, as: account, since: start, manifest: .init())
            return records.servers(holding: deck).map(\.account)
        }
        #expect(pass(as: "user:x") { $0.recordUpload(deck, in: firstSource, digest: "a", revision: "1") } == ["user:x"])
        for digest in ["b", "c"] {
            #expect(pass(as: "user:y") { $0.recordSending(deck, in: firstSource, digest: digest) }.isEmpty)
        }
        #expect(pass(as: "user:y") { $0.recordUpload(deck, in: firstSource, digest: "c", revision: "2") } == ["user:y"])
    }

    /// The other account's until the manifest names the copy recorded here.
    @Test func aFileFoundOnTheServerIsItsAccounts() throws {
        var records = LampSyncFileRecords(), manifest = LampSyncLibraryManifest()
        func pass(as account: String, _ change: (inout LampSyncFileRecords) -> Void = { _ in }) -> [String?] {
            let start = records
            _ = records.beginPass(in: firstSource, as: account)
            change(&records)
            records.endPass(in: firstSource, as: account, since: start, manifest: manifest)
            return records.servers(holding: book).map(\.account)
        }
        #expect(pass(as: "user:x") { $0.recordUpload(book, in: firstSource, digest: "a", revision: "1") } == ["user:x"])
        for _ in 1...2 { #expect(pass(as: "user:y").isEmpty) }
        manifest = try manifest.recordingWrite(book, revision: "1", replacing: nil, at: 1_000)
        #expect(pass(as: "user:y") == ["user:y"])
        manifest = .init()
        #expect(pass(as: "user:y") == ["user:y"])
    }

    /// Records nobody spoke for can be another account's than the first to
    /// finish, whether or not one of its passes stopped before.
    @Test(arguments: [false, true]) func recordsNobodySpokeForAreAskedAbout(stoppedFirst: Bool) {
        var records = LampSyncFileRecords()
        records.recordUpload(book, in: firstSource, digest: "a", revision: "1")
        if stoppedFirst {
            let start = records
            let mustBeSaved = records.beginPass(in: firstSource, as: "user:y")
            #expect(!mustBeSaved)
            records.recordUpload(module, in: firstSource, digest: "b", revision: "2")
            records.stopPass(in: firstSource, since: start)
            #expect(records.servers(holding: module).map(\.account) == ["user:y"])
        }
        let start = records
        _ = records.beginPass(in: firstSource, as: "user:y")
        records.endPass(in: firstSource, as: "user:y", since: start, manifest: .init(), listing: [module: "2"])
        #expect(records.servers(holding: book).isEmpty)
        #expect(records.servers(holding: module).map(\.account) == (stoppedFirst ? ["user:y"] : []))
    }

    /// A pass that can't say who it is takes the address for one account's,
    /// unless there have been two.
    @Test(arguments: [false, true]) func aPassWithNoAccount(others: Bool) async throws {
        let devices = try await atTwoAccounts()
        defer { devices.remove() }
        let mac = devices.traveller
        if others { for account in ["user:y", "user:x"] { try await visit(devices, account) } }
        try await removeBook(devices, mac)
        try #require(try isNamed(mac, as: "user:x"))
        try await visit(devices, nil)
        #expect(bookIsOn(devices.first) == others)
        #expect(try queue(mac).removedAt.isEmpty == !others)
        try await visit(devices, "user:x")
        #expect(!bookIsOn(devices.first))
    }

    /// A build from before says neither which servers a removal is for nor
    /// whose the records are.
    @Test(arguments: [false, true]) func anOlderBuildsRemovalAtAnAddressWithAccounts(others: Bool) async throws {
        let devices = try await atTwoAccounts()
        defer { devices.remove() }
        let mac = devices.traveller
        if others { for account in ["user:y", "user:x"] { try await visit(devices, account) } }
        try await removeBook(devices, mac)
        try rewriteAsAnOlderBuild(mac)
        var kept = LampSyncFileRecords.load(fromLibraryAt: mac.library.rootURL)
        kept.sources[firstSource]?.account = nil
        try kept.save(toLibraryAt: mac.library.rootURL)
        try await visit(devices, "user:x")
        #expect(bookIsOn(devices.first) == others)
        #expect(try await installed(mac) == (others ? ["study"] : []))
        guard others else { return }
        // Back once. The records say whose they are again by now.
        try await removeBook(devices, mac)
        try #require(try isNamed(mac, as: "user:x"))
        try await visit(devices, "user:x")
        #expect(!bookIsOn(devices.first) && bookIsOn(devices.second))
    }

    // MARK: - The first passes after an update

    private typealias Skills = LampWorkspaceSkillStore

    /// One of every kind of file a removal is queued for, made on `client`.
    private func makeOneOfEach(_ client: Client) async throws {
        try await installBook(client)
        for (kind, id) in [(LampModuleKind.notes, "sermons"), (.devotional, "essays")] {
            try await client.library.createEditableModule(kind: kind, name: id, id: id, renamedAt: 1)
        }
        _ = try await client.library.setPersonalVerseNote(reference: 1_001_009, moduleID: "sermons", content: "Words")
        for (id, module) in [("w", LampPersonalModule.writing.id), ("essay", "essays")] {
            _ = try await client.library.savePersonalDevotional(LampDevotional(
                id: id, moduleID: module, moduleName: module, title: id, content: "Words", isEditable: true
            ))
        }
        for file in files(client) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("---\nname: word-study\ndescription: Words\n---\nWords".utf8).write(to: file)
        }
    }

    /// A source, a document and a skill.
    private func files(_ client: Client) -> [URL] {
        let folder = client.documentsRoot.appendingPathComponent(LampWritingWorkspaceLayout.directoryName(for: "w"))
        return [
            folder.appendingPathComponent("context/map.txt"), folder.appendingPathComponent("outline.md"),
            Skills.catalogDirectory(in: client.library.rootURL).appendingPathComponent("word-study/SKILL.md"),
        ]
    }

    private var paths: [String] {
        get throws {
            let folder = LampWritingWorkspaceLayout.directoryName(for: "w")
            return try [
                book, "Notes/sermons.lamp", "Writing/essays.lamp",
                LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "map.txt"),
                LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md"),
                LampWritingWorkspaceLayout.skillPath(name: "word-study", relativePath: "SKILL.md"),
            ]
        }
    }

    private func holdings(_ client: Client) async throws -> [String] {
        try await (installed(client) + modules(client).filter { ["sermons", "essays"].contains($0) }
            + files(client).filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.lastPathComponent)).sorted()
    }

    private func removeOneOfEach(_ devices: Devices, _ client: Client) async throws {
        let root = client.library.rootURL
        try await removeBook(devices, client)
        for id in ["sermons", "essays"] {
            // As it came, or edited here.
            let found = try await client.library.installedModules().first { $0.id == id }
            try await devices.later {
                guard let found else { return _ = try await client.library.deleteEditableModule(id: id) }
                try await client.library.removeQueuingForSync(
                    found, at: Date(timeIntervalSince1970: Double(devices.now) / 1_000)
                )
            }
        }
        let made = files(client), queued = try paths
        try await devices.later {
            let now = devices.now
            try await Skills.deleteSkill(named: "word-study", in: root, now: Date(timeIntervalSince1970: Double(now) / 1_000))
            for file in made.prefix(2) { try FileManager.default.removeItem(at: file) }
            try Queue.update(inLibraryAt: root) { queue in for path in queued[3...4] { queue.record(path, at: now) } }
        }
        try #require(try await holdings(client).isEmpty)
        try #require(try Set(queue(client).removedAt.keys) == Set(queued))
    }

    /// One Mac, one server and one account. What was removed goes, whatever
    /// became of the passes before it, and whether an older build queued it.
    @Test(arguments: Devices.Ending.allCases, [false, true])
    func whatIsRemovedAfterAnUpdateGoes(ending: LampSyncTwoServers.Ending, removedBefore: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home) = (devices.traveller, devices.home), paths = try paths
        func pass(_ client: Client) async throws {
            try await devices.later {
                _ = try await client.pass(syncsWorkspaceFiles: true, account: client === mac ? "user:x" : nil)
            }
        }
        try await devices.later { try await makeOneOfEach(home) }
        for client in [home, mac] { try await pass(client) }
        try #require(Set(paths).isSubset(of: devices.first.paths))
        let held = try await holdings(mac)
        try #require(held == ["SKILL.md", "essays", "map.txt", "outline.md", "sermons", "study"])
        if removedBefore {
            try await removeOneOfEach(devices, mac)
            try rewriteAsAnOlderBuild(mac)
        }
        try await devices.updateTheTraveller()
        for verse in [1_001_001, 1_001_002] {
            try await devices.pass(ending: ending, note: verse) { try await pass(mac) }
        }
        if !removedBefore { try await removeOneOfEach(devices, mac) }
        for _ in 1...2 {
            for client in [mac, home] {
                try await pass(client)
                // An app tries again where a pass held something back.
                if client.lastOutcome?.deferred.isEmpty == false { try await pass(client) }
                #expect(client.lastOutcome?.deferred == [])
                #expect(try await holdings(client) == [])
            }
            #expect(paths.filter(devices.first.paths.contains) == [])
        }
        #expect(try queue(mac).removedAt.isEmpty)
    }

    /// The pass that stopped was one account's, and the next is another's,
    /// whose book is another book.
    @Test(arguments: [Devices.Ending.cutOff, .killed])
    func afterAnUpdateAnotherAccountIsStillAnother(ending: LampSyncTwoServers.Ending) async throws {
        let devices = try await atTwoAccounts()
        defer { devices.remove() }
        let mac = devices.traveller
        try await devices.updateTheTraveller()
        try await devices.pass(ending: ending, note: 1_001_002) { try await visit(devices, "user:x") }
        // With nothing saved, nothing says there was an account.
        if ending == .killed { try await visit(devices, "user:x") }
        try await removeBook(devices, mac)
        #expect(try isNamed(mac, as: "user:x"))
        for account in ["user:y", "user:y", "user:x"] {
            try await visit(devices, account)
            #expect(bookIsOn(devices.second))
        }
        #expect(!bookIsOn(devices.first))
    }

    /// Named by the first pass to see it, which is another account's: from the
    /// records as that pass found them.
    @Test func aRemovalWithoutNamesIsAskedOfTheRecordsAsTheyWere() async throws {
        let devices = try await atTwoAccounts()
        defer { devices.remove() }
        let mac = devices.traveller
        try await removeBook(devices, mac)
        try rewriteAsAnOlderBuild(mac)
        try await visit(devices, "user:y")
        #expect(bookIsOn(devices.second))
        #expect(try isNamed(mac, as: "user:x") && !isNamed(mac, as: "user:y"))
        try await visit(devices, "user:x")
        #expect(!bookIsOn(devices.first))
    }

    private final class LockedData: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: Data?
        var data: Data? {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }
    }

    /// Deleted once it was sent and before anything recorded it.
    @Test func aModuleDeletedAsItGoesUpGoesOnTheNextPass() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home) = (devices.traveller, devices.home)
        try await devices.atFirst()
        let library = phone.library
        try await library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
        devices.first.beforeTheBundleGoes { _ = try await library.deleteEditableModule(id: "study") }
        try await devices.atFirst()
        try #require(!devices.first.isBeforeTheBundleGoes && devices.first.paths.contains(module))
        #expect(try queue(phone).removedAt[module] != nil)
        #expect(try named(module, phone) == [false, false])
        for _ in 1...2 {
            try await devices.atFirst()
            try await devices.atFirst(home)
        }
        #expect(!devices.first.paths.contains(module))
        #expect(try await modules(phone).isEmpty)
        #expect(try await modules(home).isEmpty)
        #expect(try queue(phone).removedAt.isEmpty)
    }

    /// An older build wrote no names, so there is nobody to tell.
    @Test(arguments: [true, false])
    func aNamedRemovalOutlivesTheRecords(named: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home) = (devices.traveller, devices.home)
        try await installBook(phone)
        try await devices.atFirst()
        try await devices.atFirst(home)
        try await removeBook(devices, phone)
        if !named { try rewriteAsAnOlderBuild(phone) }
        try FileManager.default.removeItem(at: recordsFile(phone))
        for _ in 1...2 {
            try await devices.atFirst()
            try await devices.atFirst(home)
        }
        #expect(bookIsOn(devices.first) == !named)
        for client in [phone, home] { #expect(try await installed(client) == (named ? [] : ["study"])) }
        #expect(try queue(phone).removedAt.isEmpty)
    }

    @Test func aRemovalMadeWhileTheRecordsWereUnreadableIsNamedByTheNextPass() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home) = (devices.traveller, devices.home)
        try await installBook(phone)
        try await devices.atFirst()
        try await devices.atFirst(home)
        let records = recordsFile(phone), kept = try Data(contentsOf: records)
        try Data("not records".utf8).write(to: records)
        try await removeBook(devices, phone)
        #expect(try named(book, phone) == [false, false])
        try kept.write(to: records)
        try await devices.atFirst()
        try await devices.atFirst(home)
        #expect(!bookIsOn(devices.first))
        #expect(try await installed(home).isEmpty)
        #expect(try queue(phone).removedAt.isEmpty)
    }

    /// `stale` leaves names that were written for an earlier removal.
    @Test(arguments: [false, true])
    func aQueueAnOlderBuildWroteIsAskedAboutAgain(stale: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        try await installBook(native, title: "Another study")
        try await devices.atFirst(native)
        try await installBook(traveller)
        try await devices.atFirst()
        try await removeBook(devices, traveller)
        try rewriteAsAnOlderBuild(traveller)
        if stale {
            var file = try queueFile(traveller)
            file["servers"] = [book: ["removedAt": 1, "names": [["server": ["source": secondSource], "removedAt": 1]]] as [String: Any]]
            try JSONSerialization.data(withJSONObject: file).write(to: Queue.url(inLibraryAt: traveller.library.rootURL))
        }
        #expect(try named(book, traveller) == [false, false])
        try await devices.atSecond()
        #expect(traveller.lastOutcome?.tombstoned == [])
        #expect(bookIsOn(devices.second))
        #expect(try named(book, traveller) == [true, false])
        try await devices.atFirst()
        #expect(!bookIsOn(devices.first))
        #expect(try queue(traveller).removedAt.isEmpty)
    }

    /// The erase forgets what was agreed at every path it names, which can
    /// be this one, and not what was removed before it.
    @Test func aRemovalMadeBeforeAWipeStillReachesItsServer() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home) = (devices.traveller, devices.home)
        try await phone.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
        try await devices.atFirst()
        try await devices.atFirst(home)
        try #require(try await modules(home) == ["study"])
        try await devices.later { _ = try await phone.library.deleteEditableModule(id: "study") }
        try await phone.library.erasePersonalData(kinds: [.notes])
        try await DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: phone.library.rootURL).path).write {
            try $0.execute(sql: "INSERT INTO pending_erasure (path) VALUES (?)", arguments: [module])
        }
        try await devices.atSecond()
        #expect(phone.record(module) == nil)
        try await devices.atFirst()
        try await devices.atFirst(home)
        #expect(!devices.first.paths.contains(module))
        #expect(try await modules(home).isEmpty)
    }

    /// A wipe forgets what was agreed for the modules it erases. One deleted
    /// before it isn't among them, so its records can still name an older
    /// build's removal: for the server that had it, and no other.
    @Test func aRemovalWithoutNamesFromBeforeAWipeIsForItsServerAlone() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home, native) = (devices.traveller, devices.home, devices.native)
        for client in [phone, native] {
            try await client.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
            try await devices.atFirst(client)
        }
        try await devices.atFirst(home)
        try await devices.later { _ = try await phone.library.deleteEditableModule(id: "study") }
        try rewriteAsAnOlderBuild(phone)
        try await phone.library.erasePersonalData(kinds: [.notes])
        try #require(phone.record(module) != nil)
        try await devices.atSecond()
        #expect(phone.lastOutcome?.tombstoned == [])
        #expect(try named(module, phone) == [true, false])
        try await devices.atFirst()
        #expect(phone.lastOutcome?.tombstoned == [module])
        #expect(!devices.first.paths.contains(module) && devices.second.paths.contains(module))
        try await devices.atFirst(native)
        #expect(try await modules(native) == ["study"])
    }

    /// Nothing says whose an older build's removal of a module the wipe erased
    /// is, even where a pass that was running saves the records again.
    @Test(arguments: [false, true]) func aRemovalWithoutNamesIsForNobodyAfterAWipe(asAPassRuns: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home, native) = (devices.traveller, devices.home, devices.native)
        for client in [phone, native] {
            try await client.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
            try await devices.atFirst(client)
        }
        try await devices.atFirst(home)
        let root = phone.library.rootURL, url = Queue.url(inLibraryAt: root)
        let removed = try JSONSerialization.data(withJSONObject: ["removedAt": [module: devices.now + 5_000]])
        let wipe: @Sendable () async throws -> Void = { [module, library = phone.library] in
            try await library.erasePersonalData(kinds: [.notes])
            try await DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: root).path).write {
                try $0.execute(sql: "INSERT OR IGNORE INTO pending_erasure (path) VALUES (?)", arguments: [module])
            }
            try removed.write(to: url)
        }
        if asAPassRuns {
            try await devices.note(phone, 1_001_001)
            devices.first.beforeTheBundleGoes(wipe)
            try await devices.atFirst()
            try #require(phone.record(module) != nil, "saved again")
        } else {
            try await wipe()
        }
        try #require(try queue(phone).removedAt[module] != nil)
        for _ in 1...2 {
            try await devices.atSecond()
            #expect(phone.lastOutcome?.tombstoned == [])
            try await devices.atFirst()
            #expect(phone.lastOutcome?.tombstoned == [])
        }
        #expect(try queue(phone).removedAt.isEmpty)
        for store in [devices.first, devices.second] { #expect(store.paths.contains(module)) }
        for client in [home, native] {
            try await devices.atFirst(client)
            #expect(try await modules(client) == ["study"])
        }
    }

    /// What this device agreed with the server went with the wipe, so one
    /// made and deleted since is not the server's.
    @Test func aModuleMadeAndDeletedAfterAWipeIsNotTheServers() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home) = (devices.traveller, devices.home)
        try await phone.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
        try await devices.atFirst()
        try await devices.atFirst(home)
        try await phone.library.erasePersonalData(kinds: [.notes])
        try await phone.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
        try await devices.later { _ = try await phone.library.deleteEditableModule(id: "study") }
        #expect(try named(module, phone) == [false, false])
        try await devices.atFirst()
        try await devices.atFirst(home)
        #expect(devices.first.paths.contains(module))
        #expect(try await modules(home) == ["study"])
    }

    // MARK: - What a pass queues for itself

    /// No record names it: this device never had it. The server won't let it
    /// go yet, and each pass finds it queued already.
    @Test func toolOutputIsQueuedOnceForEachServer() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let client = devices.traveller, folder = LampWritingWorkspaceLayout.directoryName(for: "w")
        let tool = try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "deck/node_modules/a.js")
        for store in [devices.first, devices.second] {
            let revision = try await store.write(Data("x".utf8), to: tool, condition: .ifAbsent)
            try await store.seed(.init(manifest: LampSyncLibraryManifest().recordingWrite(
                tool, revision: revision, replacing: nil, at: 1_000
            )))
            store.stopPasses(true)
        }
        func pass(at store: Devices.Refusing) async throws {
            try await devices.later {
                _ = try await client.pass(syncsWorkspaceFiles: true, secondStore: store === devices.second ? store : nil)
            }
        }
        await #expect(throws: (any Error).self) { try await pass(at: devices.first) }
        #expect(try named(tool, client) == [true, false])
        let url = Queue.url(inLibraryAt: client.library.rootURL), written = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: url.path)
        await #expect(throws: (any Error).self) { try await pass(at: devices.first) }
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date == written)
        // The second server has one too, found while the first still waits.
        await #expect(throws: (any Error).self) { try await pass(at: devices.second) }
        #expect(try named(tool, client) == [true, true])
        for store in [devices.first, devices.second] {
            store.stopPasses(false)
            try await pass(at: store)
            #expect(!store.paths.contains(tool))
        }
        #expect(try queue(client).removedAt.isEmpty)
    }

    // MARK: - A server named by a client

    /// The phone hands over what its old store still had to tell the second
    /// server, while a removal of the same file waits for the first.
    @Test(arguments: [false, true]) func aHandedOverRemovalJoinsTheOneWaiting(isLater: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home, native) = (devices.traveller, devices.home, devices.native)
        for client in [phone, native] {
            try await installBook(client)
            try await devices.atFirst(client)
        }
        try await devices.atFirst(home)
        try #require(bookIsOn(devices.first) && bookIsOn(devices.second))
        try await removeBook(devices, phone)
        let removed = try #require(try queue(phone).removedAt[book]), handed = removed + (isLater ? 1_000 : -1_000)
        try Queue.update(inLibraryAt: phone.library.rootURL) { $0.record(book, at: handed, for: secondSource) }
        #expect(try queue(phone).removedAt == [book: max(removed, handed)])
        #expect(try named(book, phone) == [true, true])
        for _ in 1...2 {
            try await devices.atSecond()
            #expect(!bookIsOn(devices.second))
            try await devices.atFirst()
            #expect(!bookIsOn(devices.first))
            #expect(try await installed(phone).isEmpty)
        }
        #expect(try queue(phone).removedAt.isEmpty)
        for client in [home, native] {
            try await devices.atFirst(client)
            #expect(try await installed(client).isEmpty)
        }
    }

    /// Saves another version of the book on the server's other device.
    private func rewriteBook(_ devices: Devices, _ client: Client, _ title: String) async throws {
        try await devices.later { try await installBook(client, title: title) }
        try await devices.atFirst(client)
        try #require(client.lastOutcome?.uploaded.contains(book) == true)
    }

    /// The version of the book a device holds.
    private func title(_ client: Client) async throws -> String? {
        try await client.library.installedModules().first { $0.id == "study" }?.name
    }

    /// Removed for the first server, whose other device then saves it again.
    /// The second server's own comes down here and is removed too. The first
    /// server's was written after the removal it is told of, and stays. The
    /// second's was written after the first removal and before its own, and goes.
    /// The first's then goes to the second, which never had it.
    @Test(arguments: [false, true]) func eachServerIsToldWhenItsOwnWasRemoved(secondFirst: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mac, home, native) = (devices.traveller, devices.home, devices.native)
        try await installBook(home)
        for client in [home, mac] { try await devices.atFirst(client) }
        try await removeBook(devices, mac)
        try await rewriteBook(devices, home, "Saved since")
        try await rewriteBook(devices, native, "Another study")
        try await devices.atSecond()
        try #require(try await title(mac) == "Another study")
        try await removeBook(devices, mac)
        #expect(try named(book, mac) == [true, true])
        var isTold = false
        for isSecond in secondFirst ? [true, false, true, false] : [false, true, false, true, false] {
            if isSecond {
                try await devices.atSecond()
                #expect(bookIsOn(devices.second) == isTold)
                isTold = true
            } else {
                try await devices.atFirst()
                #expect(mac.lastOutcome?.tombstoned == [])
                #expect(try await title(mac) == "Saved since")
            }
            #expect(bookIsOn(devices.first))
        }
        #expect(try queue(mac).removedAt.isEmpty)
        for client in [home, native] { try await devices.atFirst(client) }
        for client in [home, native] { #expect(try await title(client) == "Saved since") }
    }

    /// The phone's first pass over this library, with what its old store still
    /// had to tell each server handed over at once.
    @Test(arguments: [false, true]) func everyServersRemovalsAreHandedOverAtOnce(inOrder: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home, native) = (devices.traveller, devices.home, devices.native)
        try await devices.later {}
        let atFirst = devices.now
        for client in [home, native] { try await rewriteBook(devices, client, "Saved since") }
        try await devices.later {}
        let atSecond = devices.now, root = phone.library.rootURL
        var removals = Queue()
        let handed = [(atFirst, firstSource), (atSecond, secondSource)]
        for (time, source) in inOrder ? handed : handed.reversed() { removals.record(book, at: time, for: source) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Queue.update(inLibraryAt: root) { $0 = removals }
        #expect(try queue(phone).removedAt == [book: atSecond])
        #expect(try await phone.library.removalsWaiting(at: firstSource) == [book: atFirst])
        #expect(try await phone.library.removalsWaiting(at: secondSource) == [book: atSecond])

        try await devices.atSecond()
        #expect(!bookIsOn(devices.second))
        #expect(try queue(phone).removedAt == [book: atFirst])
        try await devices.atFirst()
        #expect(bookIsOn(devices.first))
        #expect(try await title(phone) == "Saved since")
        #expect(try queue(phone).removedAt.isEmpty)
        for client in [home, native] { try await devices.atFirst(client) }
        #expect(try await title(home) == "Saved since")
        #expect(try await title(native) == nil)
    }

    /// A module's removal is looked at again as the server is told. The time
    /// another server is told of doesn't call it off.
    @Test func aModuleHandedOverForTwoServersGoesFromBoth() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, home, native) = (devices.traveller, devices.home, devices.native)
        for client in [home, native] {
            try await client.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1)
            try await devices.atFirst(client)
        }
        try await devices.later {}
        let now = devices.now, root = phone.library.rootURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Queue.update(inLibraryAt: root) {
            $0.record(module, at: now, for: firstSource)
            $0.record(module, at: now + 1, for: secondSource)
        }
        try await devices.atFirst()
        #expect(phone.lastOutcome?.tombstoned == [module])
        #expect(try named(module, phone) == [false, true])
        try await devices.atSecond()
        #expect(phone.lastOutcome?.tombstoned == [module])
        #expect(try queue(phone).removedAt.isEmpty)
        for client in [home, native] {
            try await devices.atFirst(client)
            #expect(try await modules(client).isEmpty)
        }
    }

    /// What a client is told a server is still to hear of. Where that can't
    /// be known, the removal is among it.
    @Test func aRemovalWaitsAtTheServersItNames() async throws {
        let root = try library(records: [(book, "a")])
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root), records = LampSyncFileRecords.load(fromLibraryAt: root)
        func waiting(_ source: String, _ account: String? = nil) async throws -> [String: Int64] {
            try await library.removalsWaiting(at: source, account: account)
        }
        func change(_ change: (inout Queue) -> Void) throws { try Queue.updateNamingNone(inLibraryAt: root, change) }
        try change {
            $0.record(book, at: 5, for: "a", account: "x")
            $0.record(module, at: 6, for: "b")
        }
        #expect(try await waiting("a", "x") == [book: 5])
        #expect(try await waiting("a") == [book: 5])
        #expect(try await waiting("a", "y").isEmpty)
        #expect(try await waiting("b", "y") == [module: 6])
        #expect(try await waiting("c").isEmpty)
        // Not asked of the records yet.
        try change { $0.record(module, at: 7) }
        #expect(try await waiting("c") == [module: 7])
        try change { _ = $0.judge(by: records, at: .init("c")) }
        // No record says whose that one was, so it is the earlier one's again.
        #expect(try await waiting("c").isEmpty)
        #expect(try await waiting("b") == [module: 7])
        // Once there have been two accounts, one without can act for neither.
        for account in ["x", "y"] {
            for source in ["a", "b"] { try await library.meetServer(source: source, account: account) }
        }
        for account in [nil, "x", "y"] { #expect(try await waiting("b", account).isEmpty) }
        #expect(try await waiting("a") == [book: 5])
        try change { $0.settle([book], carried: [book: 5], at: .init("a", account: "x")) }
        #expect(try await waiting("a").isEmpty)
    }

    // MARK: - A server never visited again

    /// The removal waits for ever, and asks nothing of anything made since.
    @Test func aRemovalForAServerNeverVisitedAgainIsNoTrouble() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native), lessons = "Notes/lessons.lamp"
        try await installBook(traveller)
        try await traveller.library.createEditableModule(kind: .notes, name: "Lessons", id: "lessons", renamedAt: 1)
        try await devices.atFirst()
        try await removeBook(devices, traveller)
        try await devices.later { _ = try await traveller.library.deleteEditableModule(id: "lessons") }
        for _ in 1...2 { try await devices.atSecond() }
        #expect(try named(book, traveller) == [true, false] && named(lessons, traveller) == [true, false])
        let url = Queue.url(inLibraryAt: traveller.library.rootURL), written = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: url.path)
        for _ in 1...2 {
            try await devices.atSecond()
            #expect(traveller.lastOutcome?.tombstoned == [])
            #expect(traveller.lastOutcome?.uploaded == [])
        }
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date == written)

        // A module made again but not taken off the list, as if Lamp quit
        // between the two. It syncs here all the same.
        let waiting = try Data(contentsOf: url)
        try await traveller.library.createEditableModule(kind: .notes, name: "Lessons", id: "lessons", renamedAt: 1)
        #expect(try queue(traveller).removedAt.keys.sorted() == [book])
        try waiting.write(to: url)
        // And the book picked again.
        try await installBook(traveller)
        for _ in 1...2 { try await devices.atSecond() }
        #expect(devices.second.paths.contains(lessons) && bookIsOn(devices.second))
        #expect(try await installed(traveller) == ["study"])
        #expect(try await traveller.library.editableModules().map(\.id) == ["lessons"])
        // The pick is this device's newest word on the book everywhere.
        #expect(try queue(traveller).removedAt.keys.sorted() == [lessons])
        try await devices.atFirst(native)
        #expect(try await installed(native) == ["study"])
    }

    // MARK: - The queue

    private func library(records: [(path: String, source: String)] = []) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-removals-\(UUID().uuidString)")
        var kept = LampSyncFileRecords()
        for (path, source) in records { kept.recordInstall(path, in: source, revision: "1") }
        try kept.save(toLibraryAt: root)
        return root
    }

    /// A String finds a name spelled with other bytes. Another file or server it isn't.
    @Test func aNameIsMatchedByItsBytes() throws {
        let composed = "Books/caf\u{E9}.lamp", decomposed = "Books/cafe\u{301}.lamp"
        let source = "webdav:https://a.example/\u{E9}/", other = "webdav:https://a.example/e\u{301}/"
        try #require(composed == decomposed && source == other)
        let root = try library(records: [(composed, source)])
        defer { try? FileManager.default.removeItem(at: root) }
        let files = LampSyncFileRecords.load(fromLibraryAt: root)
        try Queue.update(inLibraryAt: root) { $0.record(composed, at: 1) }
        var queue = try Queue.read(fromLibraryAt: root)
        #expect(queue.isNamed(composed, for: source) && !queue.isNamed(composed, for: other))
        #expect(queue.judge(by: files, at: .init(other)).isEmpty)
        queue.settle([composed], carried: [composed: 1], at: .init(other))
        #expect(queue.judge(by: files, at: .init(source)) == [composed: 1])

        try Queue.forget([composed], inLibraryAt: root)
        try Queue.update(inLibraryAt: root) { $0.record(decomposed, at: 1) }
        queue = try Queue.read(fromLibraryAt: root)
        #expect(!queue.isNamed(decomposed, for: source))
        #expect(queue.judge(by: files, at: .init(source)).isEmpty)
        #expect(queue.removedAt.isEmpty)
    }

    @Test func aRemovalTakenBackLeavesTheEarlierOnesServers() throws {
        let root = try library(records: [(book, "b")])
        defer { try? FileManager.default.removeItem(at: root) }
        try Queue.updateNamingNone(inLibraryAt: root) { $0.record(book, at: 100, for: "a") }
        let before = try Queue.read(fromLibraryAt: root)
        let withdraw = try Queue.recordForRemoval(
            of: LampInstalledModule(id: "study", kind: .book, name: "Study"), inLibraryAt: root,
            at: Date(timeIntervalSince1970: 5), fileManager: .default
        )
        let queue = try Queue.read(fromLibraryAt: root)
        #expect(queue.removedAt == [book: 5_000])
        // Made again later, it is for the servers of both.
        #expect(queue.isNamed(book, for: "a") && queue.isNamed(book, for: "b"))
        try withdraw()
        #expect(try Queue.read(fromLibraryAt: root) == before)
    }

    @Test func theServersFollowARemovalToFormatFour() throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = "Devotionals/sermons.lamp", new = "Writing/sermons.lamp"
        try JSONSerialization.data(withJSONObject: [
            "removedAt": [old: 5, new: 6],
            "servers": [
                old: ["removedAt": 5, "names": [
                    ["server": ["source": "a"], "removedAt": 5], ["server": ["source": "c"], "removedAt": 4],
                ]] as [String: Any],
                new: ["removedAt": 6, "names": [
                    ["server": ["source": "b"], "removedAt": 6], ["server": ["source": "c"], "removedAt": 2],
                ]] as [String: Any],
            ],
        ]).write(to: Queue.url(inLibraryAt: root))
        var queue = try Queue.read(fromLibraryAt: root)
        #expect(queue.removedAt == [new: 6])
        // Each at its own time.
        for (source, time) in [("a", 5), ("b", 6), ("c", 4)] as [(String, Int64)] {
            #expect(queue.judge(by: .init(), at: .init(source)) == [new: time])
        }
    }

    /// The servers a removal is for, and the time each is told.
    private func times(_ queue: Queue, _ path: String, _ sources: [String]) -> [Int64?] {
        sources.map { queue.waiting(at: .init($0))[path] }
    }

    /// Made again here, a removal is of the copy that came since from a server
    /// that isn't waiting. Where none did, it is the same servers' again.
    @Test func aRemovalMadeAgainIsForWhoeverHadTheFile() {
        func files(_ sources: String...) -> LampSyncFileRecords {
            var files = LampSyncFileRecords()
            for source in sources { files.recordInstall(book, in: source, revision: "1") }
            return files
        }
        for (holders, wanted) in [
            (["a"], [3, nil]), (["a", "b"], [1, 3]), (["b"], [1, 3]), ([], [3, nil]),
        ] as [([String], [Int64?])] {
            var queue = Queue()
            queue.record(book, at: 1, for: "a")
            queue.record(book, at: 3)
            #expect(queue.removedAt == [book: 3])
            let files = holders.reduce(into: files()) { $0.recordInstall(book, in: $1, revision: "1") }
            _ = queue.judge(by: files, at: .init("c"))
            #expect(times(queue, book, ["a", "b"]) == wanted)
            #expect(queue.removedAt == [book: wanted.compactMap { $0 }.max() ?? 0])
            // The same removal, told again.
            let before = queue
            for (index, time) in wanted.enumerated() where time != nil { queue.record(book, at: wanted[index] ?? 0) }
            #expect(queue == before)
        }
    }

    /// One hears, and the other still waits at its own time.
    @Test func aServerThatHearsLeavesTheOthersTheirTimes() {
        var queue = Queue()
        for (source, time) in [("a", 1), ("b", 3)] as [(String, Int64)] { queue.record(book, at: time, for: source) }
        queue.settle([book], carried: [book: 0], at: .init("a"))
        #expect(times(queue, book, ["a", "b"]) == [1, 3])
        // Its own time, not the latest.
        queue.settle([book], carried: [book: 1], at: .init("a"))
        #expect(times(queue, book, ["a", "b"]) == [nil, 3])
        queue.record(book, at: 1, for: "a")
        queue.settle([book], carried: [book: 3], at: .init("b"))
        #expect(queue.removedAt == [book: 1])
        #expect(times(queue, book, ["a", "b"]) == [1, nil])
        // Removed again as the pass that told it ran.
        queue.record(book, at: 5)
        queue.settle([book], carried: [book: 1], at: .init("a"))
        #expect(queue.removedAt == [book: 5])
    }

    @Test func serversThatCannotBeReadLoseNoRemoval() throws {
        let root = try library(records: [(book, "a")])
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(#"{"removedAt":{"\#(book)":5},"servers":7}"#.utf8).write(to: Queue.url(inLibraryAt: root))
        var queue = try Queue.read(fromLibraryAt: root)
        #expect(queue.removedAt == [book: 5])
        let files = LampSyncFileRecords.load(fromLibraryAt: root)
        #expect(queue.judge(by: files, at: .init("a")) == [book: 5])
    }
}
