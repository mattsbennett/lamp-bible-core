import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// Until a server is met, a deletion goes between it and this device only
/// where the item came from there. A first sync that was cut off leaves the
/// server's items and this device's own side by side, and so does a collection
/// that stays apart.
@MainActor
struct LampSyncTakenInTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Devices = LampSyncTwoServers

    private let secondSource = LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!)
    private let verse = 1_001_001
    private let defaultSet = "personal-highlights:KJVs"

    private func database(_ client: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
    }

    /// How many servers are written down, and how many items taken in from them.
    private func written(_ client: Client) async throws -> [Int] {
        try await database(client).read { db in
            [try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_first_contacts") ?? -1,
             try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_taken_in") ?? -1]
        }
    }

    /// Whether the server's own record has the note as deleted.
    private func deleted(_ verse: Int, at store: Devices.Refusing) throws -> Bool {
        try deleted(Devices.key(verse), at: store)
    }

    private func deleted(_ note: String, at store: Devices.Refusing) throws -> Bool {
        let bundle = try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath)))
        return LampSyncBundleLedgers.personalDeletions(in: bundle)?.isDeleted(.note, note, itemModified: nil) == true
    }

    // MARK: - A new device at the only server

    /// The Mac is `home`, and the new phone `traveller`.
    @Test(arguments: [1, 2, 3], [false, true])
    func aNoteDeletedWhileANewPhonesFirstSyncWasCutOffStaysDeleted(cuts: Int, deletedEachTime: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, mac) = (devices.traveller, devices.home)
        for verse in 1_001_001...1_001_005 { try await devices.note(mac, verse) }
        for _ in 1...2 { try await devices.atFirst(mac) }
        for cut in 1...cuts {
            // Something to say, or a pass has nothing to be cut off in.
            if cut > 1 { try await devices.note(phone, 2_001_000 + cut, "The phone's") }
            try await devices.cutOff(devices.first)
            #expect(try await written(phone)[0] == 1)
            if cut == 1 { try #require(try await devices.words(phone, verse) != nil) }
            let isBack = try await devices.words(mac, verse) != nil
            if cut == 1 || (deletedEachTime && isBack) { try await devices.delete(mac, verse) }
            try await devices.atFirst(mac)
        }
        for _ in 1...3 {
            try await devices.atFirst()
            try await devices.atFirst(mac)
            #expect(try await devices.words(mac, verse) == nil)
        }
        #expect(try await devices.words(phone, verse) == nil)
        #expect(try await devices.words(phone, 1_001_002) == "Words")
        #expect(try await written(phone) == [0, 0])
    }

    /// The server never takes the phone's own notes, so its first sync ends
    /// with them apart.
    @Test func aDeletedNoteStaysDeletedWhileANewPhonesOwnNotesAreRefused() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, mac) = (devices.traveller, devices.home), tablet = try Client(sharing: devices.first)
        defer { tablet.remove() }
        for verse in 1_001_001...1_001_005 { try await devices.note(mac, verse) }
        for client in [mac, tablet, mac] { try await devices.atFirst(client) }
        try await devices.note(phone, 2_001_001, "The phone's")
        func phonePass() async throws {
            devices.first.refuse([.module(.notes)], readsToo: false)
            try await devices.atFirst()
            devices.first.refuse([])
        }
        try await phonePass()
        let server = try await phone.library.syncServersMet().server(source: phone.source, account: nil)
        try #require(server?.collections == [.init(path: "Notes/notes.lamp")])
        try #require(try await devices.words(phone, verse) != nil)
        try await devices.delete(mac, verse)
        for _ in 1...3 {
            try await devices.atFirst(mac)
            try await phonePass()
            try await devices.atFirst(tablet)
            try await devices.atFirst(mac)
            for client in [mac, phone, tablet] { #expect(try await devices.words(client, verse) == nil) }
        }
        #expect(try await devices.words(phone, 2_001_001) == "The phone's")
    }

    @Test func aWritingDeletedWhileANewPhonesFirstSyncWasCutOffTakesItsFilesWithIt() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, mac) = (devices.traveller, devices.home)
        try await devices.later {
            _ = try await mac.library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dawn", content: "Dawn",
                isEditable: true
            ))
        }
        func files(_ client: Client) -> LampSyncWritingFiles { LampSyncWritingFiles(libraryRoot: client.library.rootURL) }
        try files(mac).documents.write(Data([1]), writingID: "w", name: "A.md", replacing: nil)
        for _ in 1...2 { try await devices.atFirst(mac) }
        try await devices.cutOff(devices.first)
        try #require(try await phone.library.personalDevotional(id: "w") != nil)
        try await devices.later { _ = try await mac.library.deletePersonalDevotional(id: "w") }
        try await devices.atFirst(mac)
        for _ in 1...3 {
            try await devices.atFirst()
            try await devices.atFirst(mac)
            for client in [phone, mac] {
                #expect(try await client.library.personalDevotional(id: "w") == nil)
                #expect(try files(client).documents.held().isEmpty)
            }
        }
        #expect(!devices.first.paths.contains { LampSyncFolderLayout.kind(of: $0) == .writingDocument })
    }

    // MARK: - Deletions made here

    private enum NotFinished: CaseIterable, Sendable { case cutOff, ownNotesRefused }

    /// Its first sync has brought the Mac's notes down and is not over.
    @Test(arguments: NotFinished.allCases)
    private func aNoteDeletedOnANewPhoneGoesFromTheMacToo(first: NotFinished) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, mac) = (devices.traveller, devices.home)
        for verse in 1_001_001...1_001_005 { try await devices.note(mac, verse) }
        for _ in 1...2 { try await devices.atFirst(mac) }
        try await devices.note(phone, 2_001_001, "The phone's")
        func phonePass() async throws {
            devices.first.refuse(first == .ownNotesRefused ? [.module(.notes)] : [], readsToo: false)
            try await devices.atFirst()
            devices.first.refuse([])
        }
        if first == .cutOff { try await devices.cutOff(devices.first) } else { try await phonePass() }
        try #require(try await devices.words(phone, verse) != nil)
        try await devices.delete(phone, verse)
        for _ in 1...3 {
            try await phonePass()
            try await devices.atFirst(mac)
            for client in [phone, mac] { #expect(try await devices.words(client, verse) == nil) }
        }
        #expect(try await devices.words(mac, 1_001_002) == "Words")
    }

    @Test func aNoteTriedOutOnANewPhoneAndDeletedLeavesTheMacsOnThatVerse() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, mac) = (devices.traveller, devices.home)
        for verse in 1_001_001...1_001_005 { try await devices.note(mac, verse, "The Mac's") }
        for _ in 1...2 { try await devices.atFirst(mac) }
        devices.first.refuse([.module(.notes)])
        try await devices.atFirst()
        devices.first.refuse([])
        try #require(try await devices.words(phone, verse) == nil)
        try await devices.note(phone, verse, "Trying it out")
        try await devices.delete(phone, verse)
        for _ in 1...3 {
            try await devices.atFirst()
            try await devices.atFirst(mac)
            for client in [phone, mac] { #expect(try await devices.words(client, verse) == "The Mac's") }
        }
    }

    @Test func aNoteDeletedAtHomeBetweenVisitsLeavesTheOtherLibrarysOnThatVerse() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        try await devices.note(native, verse, "Theirs")
        for _ in 1...2 { try await devices.atFirst(native) }
        try await devices.note(traveller, 2_001_001, "Mine")
        try await devices.atFirst()
        devices.second.refuse([.module(.notes)])
        try await devices.cutOff(devices.second)
        devices.second.refuse([])
        try await devices.atFirst()
        try #require(try await devices.words(traveller, verse) == nil)
        try await devices.note(traveller, verse, "Mine")
        try await devices.atFirst()
        try await devices.delete(traveller, verse)
        try await devices.atFirst()
        try await devices.settle()
        for client in [traveller, home, native] { #expect(try await devices.words(client, verse) == "Theirs") }
    }

    /// A set of one ID deleted at the first server, and one made since at the
    /// second. A set takes its second from the machine's clock, so it is given
    /// the test's.
    private func aSetDeletedAtHome(_ devices: Devices) async throws {
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        for (client, name, verse) in [(traveller, "Mine", 19_001_002), (native, "Theirs", 19_001_003)] {
            try await devices.later {
                _ = try await client.library.saveHighlightSet(LampHighlightSet(id: "psalms", name: name, translationID: "KJVs"))
                try await mark(client, "psalms", verse)
            }
            let second = devices.now / 1_000
            try await database(client).write {
                try $0.execute(sql: "UPDATE highlight_sets SET created = ?, last_modified = ?", arguments: [second, second])
            }
            guard client === traveller else { continue }
            try await devices.atFirst()
            try await devices.atFirst(home)
            try await devices.later { _ = try await traveller.library.deleteHighlightSet(id: "psalms") }
            try await devices.atFirst()
            try await devices.atFirst(home)
        }
    }

    private func expectTheirs(_ clients: [Client]) async throws {
        for client in clients {
            #expect(try await client.library.highlightSets().map(\.name) == ["Theirs"])
            for (verse, count) in [(19_001_002, 0), (19_001_003, 1)] {
                #expect(try await client.library.verseHighlights(translationID: "KJVs", reference: verse).count == count)
            }
        }
    }

    /// The deletion is aside as the visit takes theirs in and their server is
    /// met. It was not of that, and is not theirs to hear of.
    @Test func aSetDeletedAtHomeLeavesTheOtherLibrarysOfThatID() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        let tablet = try Client(sharing: devices.second)
        defer { tablet.remove() }
        try await aSetDeletedAtHome(devices)
        for client in [native, tablet, native] { try await devices.atFirst(client) }
        try await devices.atSecond()
        let server = try await traveller.library.syncServersMet().server(source: secondSource, account: nil)
        try #require(server?.collections.allSatisfy { $0.number != nil } == true)
        try await expectTheirs([traveller])
        try await devices.atSecond()
        let bundle = try LampSyncSettingsBundle.decode(#require(devices.second.body(at: LampSyncFolderLayout.bundlePath)))
        let said = try #require(LampSyncBundleLedgers.personalDeletions(in: bundle)?.entry(.highlightSet, "psalms"))
        #expect(said.deletedAt == nil)
        for _ in 1...2 {
            try await devices.atFirst()
            try await devices.atSecond()
            try await devices.settle()
            try await devices.atFirst(tablet)
        }
        try await expectTheirs([traveller, home, native, tablet])
    }

    /// Their set is one a build from before saves were recorded made, and its
    /// library has been opened by this one since. Only the set's own second
    /// says it is later than the deletion that finds it at home.
    @Test(arguments: [false, true])
    func aSetWithNoRecordOfItsSaveStaysAsAnOldDeletionComesBack(firstVisitCutOff: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        try await aSetDeletedAtHome(devices)
        try await database(native).write { try $0.execute(sql: "DELETE FROM personal_sync_ledger") }
        for _ in 1...2 { try await devices.atFirst(native) }
        try await devices.note(traveller, 2_001_001, "Mine")
        if firstVisitCutOff { try await devices.cutOff(devices.second) } else { try await devices.atSecond() }
        try await expectTheirs([traveller])
        try await devices.atFirst()
        try await expectTheirs([traveller])
        try await devices.settle()
        try await expectTheirs([traveller, home, native])
    }

    /// Where the phone's own notes were refused, its first sync is over and
    /// they are what joins as this one finishes.
    @Test(arguments: NotFinished.allCases)
    private func aNoteDeletedAsANewPhonesFirstSyncFinishesGoesFromTheMacToo(first: NotFinished) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (phone, mac) = (devices.traveller, devices.home), verse = verse
        for verse in 1_001_001...1_001_005 { try await devices.note(mac, verse) }
        for _ in 1...2 { try await devices.atFirst(mac) }
        try await devices.note(phone, 2_001_001, "The phone's")
        if first == .cutOff { try await devices.cutOff(devices.first) } else {
            devices.first.refuse([.module(.notes)], readsToo: false)
            try await devices.atFirst()
            devices.first.refuse([])
            try #require(try await phone.library.syncServersMet().servers.count == 1)
        }
        try #require(try await devices.words(phone, verse) != nil)
        devices.first.beforeTheBundleGoes { try await phone.library.deleteVerseNote(id: Devices.key(verse)) }
        try await devices.atFirst()
        #expect(!devices.first.isBeforeTheBundleGoes)
        #expect(try await written(phone) == [0, 0])
        for _ in 1...3 {
            try await devices.atFirst()
            try await devices.atFirst(mac)
        }
        for client in [phone, mac] { #expect(try await devices.words(client, verse) == nil) }
    }

    // MARK: - What this device brought

    @Test func aNoteBroughtFromHomeStaysAfterAFirstVisitThatWasCutOff() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await devices.note(devices.home, verse, "Home's")
        try await devices.note(devices.native, verse, "Theirs")
        try await devices.atFirst(devices.native)
        try await devices.delete(devices.native, verse)
        try await devices.atFirst(devices.native)
        try #require(try deleted(verse, at: devices.second))
        // It has nothing of home's to bring yet.
        try await devices.note(devices.traveller, 2_001_001, "Mine")
        try await devices.cutOff(devices.second)
        #expect(try await written(devices.traveller) == [0, 0])
        try await devices.atFirst(devices.home)
        try await devices.atFirst()
        try #require(try await devices.words(devices.traveller, verse) == "Home's")

        try await devices.atSecond()
        #expect(try await devices.words(devices.traveller, verse) == "Home's")
        try await devices.settle()
        for client in [devices.traveller, devices.home, devices.native] {
            #expect(try await devices.words(client, verse) == "Home's")
        }
    }

    /// Neither first sync finishes until both have begun. Each server once
    /// deleted a note on the verse the other has one on.
    @Test func twoNewServersEachLeaveTheNoteTheOtherGave() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native), other = 1_001_002
        try await devices.note(home, verse, "Home's")
        try await devices.note(native, other, "Theirs")
        for (client, verse) in [(home, other), (native, verse)] {
            try await devices.note(client, verse, "Gone")
            try await devices.atFirst(client)
            try await devices.delete(client, verse)
            try await devices.atFirst(client)
        }
        try #require(try deleted(other, at: devices.first) && deleted(verse, at: devices.second))
        try await devices.note(traveller, 2_001_001, "Mine")
        try await devices.cutOff(devices.first)
        try await devices.cutOff(devices.second)
        // Home's from the first. From the second theirs, and home's as it was
        // kept there.
        #expect(try await written(traveller) == [2, 3])
        try await devices.settle()
        for client in [traveller, home, native] {
            #expect(try await devices.words(client, verse) == "Home's")
            #expect(try await devices.words(client, other) == "Theirs")
        }
        #expect(try await written(traveller) == [0, 0])
    }

    /// The second server's notes stay apart, so each deletion there finds it
    /// still unmet.
    @Test func aNoteIsKeptFromAnotherServersDeletionOnlyOnce() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        try await devices.note(traveller, verse, "Mine")
        try await devices.atFirst()
        devices.second.refuse([.module(.notes)])
        for visit in 1...2 {
            devices.second.refuse([])
            try await devices.note(native, verse, "Theirs")
            try await devices.atFirst(native)
            try await devices.delete(native, verse)
            try await devices.atFirst(native)
            devices.second.refuse([.module(.notes)])
            for _ in 1...2 {
                try await devices.atSecond()
                #expect(try await devices.words(traveller, verse) == (visit == 1 ? "Mine" : nil))
            }
            #expect(try await written(traveller) == [1, 1])
        }
        // Nothing is apart there any more.
        devices.second.refuse([])
        for _ in 1...2 { try await devices.atSecond() }
        #expect(try await written(traveller) == [0, 0])
    }

    /// A note kept from the server's old deletion never came from there. Its
    /// own deletion leaves one made there since, on the same verse.
    @Test(arguments: NotFinished.allCases)
    private func aNoteKeptAndThenDeletedLeavesTheOtherLibrarysNewOne(first: NotFinished) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        try await devices.note(traveller, verse, "Mine")
        for other in [verse, 1_001_002] { try await devices.note(native, other, "Theirs") }
        try await devices.atFirst(native)
        try await devices.delete(native, verse)
        try await devices.atFirst(native)
        // Either way the note never goes there.
        devices.second.refuse([.module(.notes)], readsToo: false)
        if first == .cutOff { try await devices.cutOff(devices.second) } else { try await devices.atSecond() }
        devices.second.refuse([])
        try #require(try await devices.words(traveller, verse) == "Mine")
        #expect(try await written(traveller) == [1, 2])

        try await devices.note(native, verse, "New")
        try await devices.atFirst(native)
        try await devices.delete(traveller, verse)
        try await devices.atSecond()
        try await devices.atFirst(native)
        #expect(try await devices.words(native, verse) == "New")
        try await devices.settle()
        for client in [traveller, home, native] { #expect(try await devices.words(client, verse) == "New") }
        #expect(try await written(traveller) == [0, 0])
    }

    /// One can be made as the pass that meets the server ends, too late for
    /// the turn to set it aside.
    @Test func aDeletionOfANoteOnlyKeptIsMarkedAsItsServerIsMet() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let place = LampSyncServersMet.Place(source: secondSource)
        _ = try await devices.traveller.library.personalDeletionLedger()
        let origins = try await database(devices.traveller).write { db in
            for (key, kept) in [("kept", true), ("taken", false)] {
                try LampPersonalLedgerStore.write(db, .note, key, .init(presentSince: nil, deletedAt: 5))
                try LampSyncTakenIn.add(db, at: place, .note, key, kept: kept)
            }
            try LampSyncDeletionMarks.markBeforeANumber(db, at: place)
            return try ["kept", "taken"].map { try LampSyncDeletionMarks.origin(db, .note, $0) }
        }
        #expect(origins == [.own(lastMet: 0), .own(lastMet: nil)])
    }

    /// Once the server's own copy comes down it is taken in, though this
    /// device's was kept there before.
    @Test func aNoteKeptAndThenReplacedByTheServersGoesWithItsDeletion() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        try await devices.note(traveller, verse, "Mine")
        try await devices.atFirst()
        for other in [verse, 1_001_002] { try await devices.note(native, other, "Theirs") }
        try await devices.atFirst(native)
        try await devices.delete(native, verse)
        try await devices.atFirst(native)
        func visit() async throws {
            devices.second.refuse([.module(.notes)], readsToo: false)
            try await devices.atSecond()
            devices.second.refuse([])
        }
        try await visit()
        try #require(try await devices.words(traveller, verse) == "Mine")
        try await devices.note(native, verse, "New")
        try await devices.atFirst(native)
        try await visit()
        try #require(try await devices.words(traveller, verse) == "New")
        try await devices.delete(traveller, verse)
        try await devices.settle()
        for client in [traveller, home, native] { #expect(try await devices.words(client, verse) == nil) }
    }

    private enum SetSent: CaseIterable { case bothHadIt, cutOff, killed }

    /// The set's file is at the server, and the set is deleted before the
    /// server has a number for it. That server's copy comes back once, as
    /// anything else would. Where both had the set, this device has taken the
    /// file in and was refused its own. Theirs has no marks, whose deletions
    /// would have the file written again. A visit cut off as it sent the file
    /// saves its revision and whose it is; an app killed there saves neither,
    /// and the file is then one it has never seen.
    @Test(arguments: SetSent.allCases)
    private func aSetDeletedHereComesBackOnceFromAServerThatHasItsFile(sent: SetSent) async throws {
        let bothHadIt = sent == .bothHadIt
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        for client in bothHadIt ? [traveller, native] : [traveller] {
            try await devices.later {
                _ = try await client.library.saveHighlightSet(LampHighlightSet(id: "psalms", name: "Mine", translationID: "KJVs"))
                if client === traveller { try await mark(client, "psalms", 19_001_002) }
            }
            let second = devices.now / 1_000
            try await database(client).write {
                try $0.execute(sql: "UPDATE highlight_sets SET created = ?, last_modified = ?", arguments: [second, second])
            }
        }
        try await devices.atFirst()
        try await devices.atFirst(home)
        if bothHadIt {
            try await devices.atFirst(native)
            devices.second.refuse([.module(.highlights)], readsToo: false)
            try await devices.atSecond()
            devices.second.refuse([])
            let server = try await traveller.library.syncServersMet().server(source: secondSource, account: nil)
            try #require(server?.collections.map(\.number) == [nil])
        } else {
            let records = LampSyncFileRecords.load(fromLibraryAt: traveller.library.rootURL)
            try await devices.cutOff(devices.second)
            if sent == .killed { try records.save(toLibraryAt: traveller.library.rootURL) }
        }
        try #require(devices.second.paths.contains { LampSyncFolderLayout.kind(of: $0) == .module(.highlights) })
        func delete() async throws { try await devices.later { _ = try await traveller.library.deleteHighlightSet(id: "psalms") } }
        func names(_ client: Client) async throws -> [String] { try await client.library.highlightSets().map(\.name) }
        try await delete()
        for _ in 1...2 { try await devices.atFirst(native) }
        try #require(try await names(native) == ["Mine"])
        // Straight back. A visit to the first server has the file forgotten.
        try await devices.atSecond()
        #expect(try await names(traveller) == ["Mine"])
        try await devices.settle()
        for client in [traveller, home, native] {
            #expect(try await names(client) == ["Mine"])
            #expect(try await client.library.verseHighlights(translationID: "KJVs", reference: 19_001_002).count == (bothHadIt ? 0 : 1))
        }
        try await delete()
        try await devices.settle()
        for client in [traveller, home, native] { #expect(try await names(client) == []) }
    }

    /// A visit is cut off before this set's file goes. Another device's set
    /// then takes the name chosen for it, and the two stay two sets.
    @Test func aNameWithNoFileIsLeftToWhoeverPublishesFirst() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        for (client, id) in [(traveller, "Psalms"), (native, "psalms")] {
            try await devices.later {
                _ = try await client.library.saveHighlightSet(LampHighlightSet(id: id, name: id, translationID: "KJVs"))
            }
        }
        devices.second.refuse([.module(.highlights)], readsToo: false)
        try await devices.cutOff(devices.second)
        devices.second.refuse([])
        try await devices.atFirst(native)
        for _ in 1...2 {
            try await devices.atSecond()
            try await devices.atFirst(native)
        }
        for client in [traveller, native] {
            #expect(try await Set(client.library.highlightSets().map(\.id)) == ["Psalms", "psalms"])
        }
        #expect(devices.second.paths.filter { $0.hasPrefix("Highlights/") }.count == 2)
    }

    private enum LeftAlone: CaseIterable { case twoFiles, deletedThereToo, unnamed }

    /// Both libraries have a module "study", and the second server won't take
    /// this device's. Then its own device deletes the module. With nothing
    /// left on either side to agree on, it isn't apart any more, or every pass
    /// would judge the whole ledger again. What was deleted here while it was
    /// apart is still not that server's, whatever takes the name there next.
    @Test func aCollectionGoneFromBothSidesIsNoLongerApart() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        let study = "Notes/study.lamp", gone = LampLibrary.noteID(moduleID: "study", reference: verse)
        func create(_ client: Client, _ verses: Int...) async throws {
            try await devices.later {
                try await client.library.createEditableModule(
                    kind: .notes, name: "Study", id: "study", renamedAt: devices.now
                )
                for verse in verses {
                    _ = try await client.library.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Words")
                }
            }
        }
        func met() async throws -> LampSyncServersMet.Server {
            try #require(try await traveller.library.syncServersMet().server(source: secondSource, account: nil))
        }
        func isTurnNeeded() async throws -> Bool {
            try await database(traveller).read { try LampSyncLedgerTurn.isNeeded($0, at: .init(source: secondSource)) }
        }
        try await create(native, verse + 1)
        try await devices.atFirst(native)
        try await create(traveller, verse, verse + 2)
        try await devices.atFirst()
        devices.second.refuse([.module(.notes)], readsToo: false)
        try await devices.atSecond()
        try #require(try await met().number(ofCollection: study) == nil)
        try #require(try await isTurnNeeded())
        try await devices.later { try await traveller.library.deleteVerseNote(id: gone) }
        try await devices.later { _ = try await native.library.deleteEditableModule(id: "study") }
        try await devices.atFirst(native)
        devices.second.refuse([])

        try await devices.atSecond()
        try #require(try await traveller.library.editableModules().isEmpty)
        #expect(try await met().collections.allSatisfy { $0.number != nil })
        #expect(try await written(traveller) == [0, 0])
        // The new number is one more thing to turn for, once.
        try await devices.atSecond()
        #expect(try await !isTurnNeeded())
        #expect(try !deleted(gone, at: devices.second))

        try await create(native, verse)
        try await devices.atFirst(native)
        try await devices.settle()
        #expect(try await native.library.verseNotes(reference: verse, moduleID: "study").map(\.id) == [gone])
    }

    /// A set deleted here is no reason to fetch, visit after visit, a file
    /// that brings nothing. It is of another set, that has two files there; or
    /// that server's own deletion takes the set as well; or nothing here says
    /// whose it is, and it is then left at the server as it is.
    @Test(arguments: LeftAlone.allCases)
    private func aSetDeletedHereHasNoFileFetchedAtEveryVisit(why: LeftAlone) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        let other = try Client(sharing: devices.second)
        defer { other.remove() }
        func save(_ client: Client, _ id: String, as module: String? = nil) async throws {
            if let module { client.seedHighlightModuleIDs = [id: module] }
            try await devices.later {
                _ = try await client.library.saveHighlightSet(LampHighlightSet(id: id, name: id, translationID: "KJVs"))
                try await mark(client, id, 19_001_002)
            }
        }
        func delete(_ client: Client, _ id: String) async throws {
            try await devices.later { _ = try await client.library.deleteHighlightSet(id: id) }
        }
        switch why {
        case .twoFiles:
            for (client, module) in [(native, "one"), (other, "two")] {
                try await save(client, "psalms", as: module)
                try await devices.atFirst(client)
            }
        case .deletedThereToo:
            try await save(native, "mine", as: "theirs")
            try await devices.atFirst(native)
            try await delete(native, "mine")
            try await devices.atFirst(native)
        case .unnamed: break
        }
        try await save(traveller, "mine")
        try await devices.atFirst()
        if why != .twoFiles { try await devices.cutOff(devices.second) }
        if why == .unnamed {
            var records = LampSyncFileRecords.load(fromLibraryAt: traveller.library.rootURL)
            records.sources[secondSource]?.highlightModuleIDsBySet = [:]
            try records.save(toLibraryAt: traveller.library.rootURL)
        }
        try await delete(traveller, "mine")
        try await devices.atFirst(native)
        try await devices.atSecond()
        let files = devices.second.paths.filter { LampSyncFolderLayout.kind(of: $0) == .module(.highlights) }
        try #require(files.count == (why == .twoFiles ? 2 : 1))
        let fetched = files.map(devices.second.downloads)
        // One of the two is sent what the other had.
        if why == .twoFiles { try await devices.atSecond() }
        for _ in 1...3 {
            try await devices.atSecond()
            #expect(traveller.lastOutcome?.uploaded == [])
        }
        #expect(files.map(devices.second.downloads) == fetched)
        #expect(files.allSatisfy { devices.second.body(at: $0) != nil })
        #expect(try await traveller.library.highlightSets().map(\.id) == (why == .twoFiles ? ["psalms"] : []))
    }

    /// Leaves two sets here that both had one mark and one theme. The other
    /// device deleted them from its own set before this one took that in.
    private func shareAMark(_ devices: Devices, with other: Client, visit: () async throws -> Void) async throws {
        for (client, set) in [(devices.traveller, "mine"), (other, "theirs")] {
            try await devices.later {
                _ = try await client.library.saveHighlightSet(LampHighlightSet(id: set, name: set, translationID: "KJVs"))
                for verse in [19_001_001, 19_001_002] { try await mark(client, set, verse) }
                try await client.library.saveHighlightTheme(.init(
                    setID: set, color: "112233", style: .highlight, name: "Hope", description: ""
                ))
            }
        }
        try await devices.atFirst()
        try await devices.atFirst(other)
        try await unmark(devices, other, "theirs")
        try await devices.atFirst(other)
        try await visit()
        try #require(try await devices.traveller.library.highlightSets().count == 2)
    }

    private func unmark(_ devices: Devices, _ client: Client, _ set: String) async throws {
        try await devices.later {
            try await client.library.deleteVerseHighlights(setID: set, reference: 19_001_001)
            try await client.library.deleteHighlightTheme(setID: set, color: "112233", style: .highlight)
        }
    }

    private func fold(_ devices: Devices, into survivor: String) async throws {
        let library = devices.traveller.library
        try await devices.later {
            try #require(try await library.foldHighlightSet(survivor == "mine" ? "theirs" : "mine", into: survivor) != nil)
        }
    }

    private func expectTheMark(_ clients: [Client], in set: String, held: Bool) async throws {
        for client in clients {
            let marks = try await client.library.verseHighlights(translationID: "KJVs", reference: 19_001_001)
            #expect(marks.contains { $0.setID == set } == held)
            #expect(try await client.library.highlightThemes(setID: set).map(\.name) == (held ? ["Hope"] : []))
        }
    }

    /// Both servers are met. Whichever set the other joins, what the second
    /// once deleted was never this device's.
    @Test(arguments: ["mine", "theirs"])
    func aMarkStaysAsItsSetAndAnotherLibrarysAreFolded(survivor: String) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home) = (devices.traveller, devices.home)
        try await shareAMark(devices, with: devices.native) { try await devices.atSecond() }
        try #require(try await traveller.library.syncServersMet().servers.count == 2)
        try await fold(devices, into: survivor)
        try await devices.atSecond()
        try await expectTheMark([traveller], in: survivor, held: true)
        try await devices.settle()
        try await expectTheMark([traveller, home], in: survivor, held: true)
    }

    /// With one server every deletion is of the one library, and one made
    /// here was meant wherever it was made.
    @Test(arguments: ["mine", "theirs"], [false, true])
    func aDeletionOfThisLibrarysTakesTheMarkFromBothSetsAsTheyAreFolded(survivor: String, madeHere: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home) = (devices.traveller, devices.home)
        if madeHere {
            try await shareAMark(devices, with: devices.native) { try await devices.atSecond() }
            try await devices.later {
                try await mark(traveller, "theirs", 19_001_001)
                try await traveller.library.saveHighlightTheme(.init(
                    setID: "theirs", color: "112233", style: .highlight, name: "Hope", description: ""
                ))
            }
            try await unmark(devices, traveller, "theirs")
        } else {
            try await shareAMark(devices, with: home) { try await devices.atFirst() }
        }
        try await fold(devices, into: survivor)
        for _ in 1...2 { try await devices.atFirst() }
        try await expectTheMark([traveller], in: survivor, held: false)
    }

    @Test func aHighlightStaysThoughItsSetJoinedAnotherAfterTheFirstVisit() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        func highlight(_ client: Client, _ set: String, verse: Int = 19_001_001) async throws {
            try await devices.later {
                try await client.library.saveVerseHighlight(
                    translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 7, setID: set
                )
            }
        }
        for (client, sets) in [(traveller, ["old", "new"]), (native, ["new"])] {
            for set in sets {
                try await devices.later {
                    _ = try await client.library.saveHighlightSet(LampHighlightSet(id: set, name: set, translationID: "KJVs"))
                }
            }
        }
        try await highlight(traveller, "old")
        try await devices.atFirst()
        try await devices.cutOff(devices.second)
        try await devices.later { try #require(try await traveller.library.foldHighlightSet("old", into: "new") != nil) }
        // The same mark, by the name the traveller's has now.
        for verse in [19_001_001, 19_001_002] { try await highlight(native, "new", verse: verse) }
        try await devices.atFirst(native)
        try await devices.later { try await native.library.deleteVerseHighlights(setID: "new", reference: 19_001_001) }
        try await devices.atFirst(native)

        try await devices.atSecond()
        #expect(try await traveller.library.verseHighlights(translationID: "KJVs", reference: 19_001_001).count == 1)
        try await devices.atFirst()
        try await devices.atFirst(devices.home)
        #expect(try await devices.home.library.verseHighlights(translationID: "KJVs", reference: 19_001_001)
            .contains { $0.setID == "new" })
    }

    /// The other library's default set came from a phone, under an ID of its
    /// own. It joins this one's on the second visit, and brings its deletions.
    /// Where the first was cut off, that is before the server is met. With no
    /// other device at home, this one's is the only copy.
    @Test(arguments: [false, true], [false, true])
    func aHighlightStaysAsAnotherLibrarysDefaultSetJoinsItsOwn(firstVisitCutOff: Bool, homeHasIt: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        func highlight(_ client: Client, _ verse: Int, in set: String? = nil) async throws {
            try await devices.later {
                try await client.library.saveVerseHighlight(
                    translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 9, setID: set
                )
            }
        }
        for verse in [43_003_016, 43_003_017] { try await highlight(traveller, verse) }
        try await devices.atFirst()
        if homeHasIt { try await devices.atFirst(home) }
        try await devices.later {
            _ = try await native.library.saveHighlightSet(LampHighlightSet(
                id: "phone-set", name: "My KJVS Highlights", translationID: "KJVs"
            ))
            try await native.library.recordHighlightSetModuleID("kjvs-highlights", forSet: "phone-set")
        }
        for verse in [43_003_016, 43_003_018] { try await highlight(native, verse, in: "phone-set") }
        try await devices.atFirst(native)
        try await devices.later { try await native.library.deleteVerseHighlights(setID: "phone-set", reference: 43_003_016) }
        try await devices.atFirst(native)

        if firstVisitCutOff { try await devices.cutOff(devices.second) } else { try await devices.atSecond() }
        try #require(try await traveller.library.highlightSets().count == 2)
        try await devices.atSecond()
        try #require(try await traveller.library.highlightSets().count == 1)
        #expect(try await traveller.library.verseHighlights(translationID: "KJVs", reference: 43_003_016).count == 1)
        for _ in 1...2 {
            try await devices.atFirst()
            try await devices.atFirst(home)
        }
        for client in [traveller, home] {
            #expect(try await client.library.verseHighlights(translationID: "KJVs", reference: 43_003_016).count == 1)
        }
    }

    // MARK: - The record

    private func taken(_ client: Client, _ kind: LampPersonalItemKind) async throws -> Set<String> {
        try await database(client).read {
            try Set(String.fetchAll($0, sql: "SELECT item_key FROM sync_taken_in WHERE kind = ?", arguments: [kind.rawValue]))
        }
    }

    private func write(_ client: Client, _ id: String, _ words: String) async throws {
        _ = try await client.library.savePersonalDevotional(LampDevotional(
            id: id, moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: id, content: words,
            isEditable: true
        ))
    }

    private func mark(_ client: Client, _ set: String, _ verse: Int) async throws {
        try await client.library.saveVerseHighlight(
            translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 7, setID: set
        )
    }

    /// What the server has is written down where its copy is the one here now.
    @Test func onlyTheServersOwnCopiesAreTakenIn() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (mine, theirs) = (devices.traveller, devices.native)
        /// Both save it, `first` before the other.
        func both(_ index: Int, first: Client, _ firstWords: String, then: Client, _ words: String, together: Bool = false) async throws {
            func save(_ client: Client, _ words: String) async throws {
                _ = try await client.library.setPersonalVerseNote(reference: 1_001_000 + index, content: words)
                try await write(client, "w\(index)", words)
            }
            try await devices.later {
                try await save(first, firstWords)
                if together { try await save(then, words) }
            }
            if !together { try await devices.later { try await save(then, words) } }
        }
        try await devices.note(theirs, 1_001_001)
        try await devices.later { try await write(theirs, "w1", "New") }
        try await both(2, first: mine, "Mine", then: theirs, "Later")
        try await both(3, first: theirs, "Alike", then: mine, "Alike")
        try await both(4, first: theirs, "Theirs", then: mine, "Later")
        try await both(5, first: theirs, "Theirs", then: mine, "Mine", together: true)
        try await devices.note(mine, 1_001_006)
        try await devices.later { try await write(mine, "w6", "Mine") }

        for (client, sets) in [(mine, ["both", "mine"]), (theirs, ["both", "theirs"])] {
            for set in sets {
                try await devices.later {
                    _ = try await client.library.saveHighlightSet(LampHighlightSet(id: set, name: set, translationID: "KJVs"))
                    try await mark(client, set, 19_001_001)
                    try await client.library.saveHighlightTheme(.init(
                        setID: set, color: "112233", style: .highlight, name: client === mine ? "Mine" : "Theirs", description: ""
                    ))
                }
            }
            try await devices.later { try await mark(client, "both", client === mine ? 19_001_002 : 19_001_003) }
        }
        try await devices.atFirst(theirs)
        try await devices.cutOff(devices.second)

        #expect(try await mine.library.pendingSyncConflicts().count == 2)
        #expect(try await taken(mine, .note) == Set([1_001_001, 1_001_002, 1_001_003].map(Devices.key)))
        #expect(try await taken(mine, .devotional) == ["w1", "w2", "w3"])
        #expect(try await taken(mine, .highlightSet) == ["theirs"])
        let marks = try await taken(mine, .highlight).map { $0.split(separator: "\u{1F}").prefix(2).joined(separator: " ") }
        #expect(marks.sorted() == ["both 19001001", "both 19001003", "theirs 19001001"])
        let themes = try await taken(mine, .highlightTheme).map { $0.split(separator: "\u{1F}")[0] }
        #expect(themes.sorted() == ["both", "theirs"])
    }

    /// A client brings its own notes in through the same door, with no pass
    /// running. A server already met has no use for the record.
    @Test func aConversionAndAServerAlreadyMetWriteNothingDown() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        try await devices.note(devices.home, verse)
        try await devices.atFirst(devices.home)
        let file = traveller.root.appendingPathComponent("notes.lamp")
        try #require(devices.first.body(at: "Notes/notes.lamp")).write(to: file)
        _ = try await traveller.library.importNotesForSync(from: file, firstConversion: true)
        try #require(try await devices.words(traveller, verse) != nil)
        #expect(try await written(traveller) == [0, 0])

        try await devices.atFirst()
        try await devices.note(devices.home, 1_001_002)
        try await devices.atFirst(devices.home)
        try await devices.atFirst()
        try #require(try await devices.words(traveller, 1_001_002) != nil)
        #expect(try await written(traveller) == [0, 0])
    }

    /// An installed copy can have come from anywhere, though a pass converts it.
    @Test func anInstalledModuleMadeEditableIsNotTakenIn() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home) = (devices.traveller, devices.home)
        for (kind, folder) in [(LampModuleKind.notes, "Notes"), (.devotional, "Writing")] {
            let id = "study-\(folder.lowercased())"
            try await home.library.createEditableModule(kind: kind, name: "Study", id: id)
            if kind == .notes {
                try await home.library.setPersonalVerseNote(reference: verse, moduleID: id, content: "Words")
            } else {
                _ = try await home.library.savePersonalDevotional(LampDevotional(
                    id: "advent", moduleID: id, moduleName: "Study", title: "Advent", content: "Words", isEditable: true
                ))
            }
            try await devices.atFirst(home)
            let file = traveller.root.appendingPathComponent("\(id).lamp")
            try #require(devices.first.body(at: "\(folder)/\(id).lamp")).write(to: file)
            _ = try await traveller.library.installReporting(from: file)
        }
        let made = try await LampLibrary.$syncingAt.withValue(.init(source: traveller.source)) {
            try await traveller.library.makeInstalledModulesEditable()
        }
        #expect(made.count == 2 && made.allSatisfy { $0.verdict == .adopted })
        #expect(try await written(traveller) == [0, 0])
    }

    /// The set folded into, and a theme it had already, are still this
    /// device's own.
    @Test func whatWasTakenInOfASetGoesByTheNameItIsFoldedTo() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        for (client, set, colors) in [(traveller, "mine", ["112233"]), (native, "theirs", ["112233", "445566"])] {
            try await devices.later {
                _ = try await client.library.saveHighlightSet(LampHighlightSet(id: set, name: set, translationID: "KJVs"))
                try await mark(client, set, client === native ? 19_001_001 : 19_001_002)
                for color in colors {
                    try await client.library.saveHighlightTheme(.init(
                        setID: set, color: color, style: .highlight, name: set, description: ""
                    ))
                }
            }
        }
        try await devices.atFirst(native)
        try await devices.cutOff(devices.second)
        try #require(try await written(traveller) == [1, 4])
        try #require(try await traveller.library.foldHighlightSet("theirs", into: "mine") != nil)
        #expect(try await taken(traveller, .highlightSet) == [])
        #expect(try await taken(traveller, .highlight) == [
            LampPersonalDeletionLedger.highlightKey(
                setID: "mine", reference: 19_001_001, start: 0, end: 7, style: 0, color: nil
            ),
        ])
        #expect(try await taken(traveller, .highlightTheme).map { $0.split(separator: "\u{1F}").prefix(2) } == [["mine", "445566"]])
    }

    /// What was only kept stays so by its new name, unless the name it takes
    /// is of one that was taken in.
    @Test func whatWasKeptOfASetIsStillNotTakenInOnceItIsFolded() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let place = LampSyncServersMet.Place(source: secondSource)
        _ = try await devices.traveller.library.personalDeletionLedger()
        let found = try await database(devices.traveller).write { db in
            for (key, kept) in [("old\u{1F}1", true), ("old\u{1F}2", false), ("old\u{1F}3", true), ("new\u{1F}2", true), ("new\u{1F}3", false)] {
                try LampSyncTakenIn.add(db, at: place, .highlight, key, kept: kept)
            }
            try LampSyncTakenIn.rename(db, held: []) { $1.replacingOccurrences(of: "old", with: "new") }
            return try ["new\u{1F}1", "new\u{1F}2", "new\u{1F}3", "old\u{1F}1"].map {
                try [LampSyncTakenIn.has(db, at: place, .highlight, $0),
                     LampSyncTakenIn.has(db, at: place, .highlight, $0, orKept: true)]
            }
        }
        #expect(found == [[false, true], [true, true], [true, true], [false, false]])
    }

    /// An import that can't write one down doesn't keep its rows either.
    @Test func whatIsTakenInIsWrittenDownWithItsRowsOrNotAtAll() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let phone = devices.traveller
        for verse in [verse, 1_001_002] { try await devices.note(devices.home, verse) }
        try await devices.atFirst(devices.home)
        let file = phone.root.appendingPathComponent("notes.lamp")
        try #require(devices.first.body(at: "Notes/notes.lamp")).write(to: file)
        _ = try await phone.library.personalDeletionLedger()
        let database = try database(phone)
        func takeIn() async throws {
            _ = try await LampLibrary.$syncingAt.withValue(.init(source: phone.source)) {
                try await phone.library.importNotesForSync(from: file)
            }
        }
        try await database.write {
            try $0.execute(sql: """
                CREATE TRIGGER stopped BEFORE INSERT ON sync_taken_in WHEN NEW.item_key LIKE '%1001002'
                BEGIN SELECT RAISE(ABORT, 'stopped'); END
                """)
        }
        await #expect(throws: DatabaseError.self) { try await takeIn() }
        #expect(try await devices.words(phone, verse) == nil)
        #expect(try await written(phone) == [0, 0])
        try await database.write { try $0.execute(sql: "DROP TRIGGER stopped") }
        try await takeIn()
        #expect(try await devices.words(phone, verse) != nil)
        #expect(try await written(phone) == [1, 2])
    }

    @Test func whatIsBroughtBackAfterAnEraseIsThisDevicesOwn() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        try await devices.note(native, verse, "Theirs")
        try await devices.later { try await write(native, "w", "Theirs") }
        try await devices.atFirst(native)
        try await devices.note(traveller, 2_001_001, "Mine")
        try await devices.cutOff(devices.second)
        #expect(try await written(traveller) == [1, 2])
        try await traveller.library.erasePersonalData(kinds: [.notes])
        #expect(try await written(traveller) == [1, 1])
        try await devices.note(traveller, verse, "Mine")
        try await devices.delete(native, verse)
        try await devices.atFirst(native)
        for _ in 1...2 { try await devices.atSecond() }
        #expect(try await devices.words(traveller, verse) == "Mine")
    }

    @Test func aServerIsWrittenDownUntilItIsMet() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home) = (devices.traveller, devices.home)
        try await devices.later {
            _ = try await home.library.saveHighlightSet(LampHighlightSet(id: "set-1", name: "Psalms", translationID: "KJVs"))
            try await mark(home, "set-1", 19_001_001)
            try await home.library.saveHighlightTheme(.init(
                setID: "set-1", color: "112233", style: .highlight, name: "Hope", description: ""
            ))
            try await write(home, "w", "Dawn")
        }
        try await devices.note(home, verse)
        try await devices.atFirst(home)
        try await devices.note(traveller, 2_001_001)
        try await devices.cutOff(devices.first)
        for kind in LampPersonalItemKind.allCases { #expect(try await taken(traveller, kind).count == 1) }
        #expect(try await written(traveller) == [1, LampPersonalItemKind.allCases.count])
        for _ in 1...2 {
            try await devices.atFirst()
            #expect(try await written(traveller) == [0, 0])
        }

        // Reached with nobody to give, and then as somebody.
        func take(as account: String?) async throws {
            try await database(traveller).write {
                try LampSyncTakenIn.add($0, at: .init(source: secondSource, account: account), .note, Devices.key(verse))
            }
        }
        for account in [nil, "user:one", nil] {
            try await take(as: account)
            #expect(try await written(traveller) == [1, 1])
        }
        try await take(as: "user:two")
        #expect(try await written(traveller) == [2, 2])
        try await traveller.library.erasePersonalData(kinds: Set(LampPersonalDataKind.allCases), includingLedger: true)
        #expect(try await written(traveller) == [0, 0])
    }
}
