import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// A server's deletion leaves what this device held before the two met, and
/// takes a copy that came from that server. A first sync that was cut off
/// leaves the two side by side, and so does a collection that stays apart.
@MainActor
struct LampSyncFirstContactsTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Devices = LampSyncTwoServers

    private let secondSource = LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!)
    private let verse = 1_001_001
    private let defaultSet = "personal-highlights:KJVs"

    private func database(_ client: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
    }

    /// How many servers are written down, and how many items held before them.
    private func written(_ client: Client) async throws -> [Int] {
        try await database(client).read { db in
            [try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_first_contacts") ?? -1,
             try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_held_before") ?? -1]
        }
    }

    /// Whether the server's own record has the note as deleted.
    private func deleted(_ verse: Int, at store: Devices.Refusing) throws -> Bool {
        let bundle = try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath)))
        return LampSyncBundleLedgers.personalDeletions(in: bundle)?.isDeleted(.note, Devices.key(verse), itemModified: nil) == true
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
            #expect(try await written(phone) == [1, 0])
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

    // MARK: - What was held before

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
        #expect(try await written(devices.traveller) == [1, 1])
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
        // Kept from the second already, and so not written down there.
        #expect(try await written(traveller) == [2, 2])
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
            #expect(try await written(traveller) == [1, 0])
        }
        // Nothing is apart there any more.
        devices.second.refuse([])
        for _ in 1...2 { try await devices.atSecond() }
        #expect(try await written(traveller) == [0, 0])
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
    /// Where the first was cut off, that is before the server is met.
    @Test(arguments: [false, true])
    func aHighlightStaysAsAnotherLibrarysDefaultSetJoinsItsOwn(firstVisitCutOff: Bool) async throws {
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
        try await devices.atFirst(home)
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
        if firstVisitCutOff {
            #expect(try await traveller.library.verseHighlights(translationID: "KJVs", reference: 43_003_016).count == 1)
        }
        for _ in 1...2 {
            try await devices.atFirst()
            try await devices.atFirst(home)
        }
        for client in [traveller, home] {
            #expect(try await client.library.verseHighlights(translationID: "KJVs", reference: 43_003_016).count == 1)
        }
    }

    // MARK: - The record

    @Test func whatIsTakenInAfterAnEraseGoesByTheServersDeletions() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        try await devices.note(native, verse, "Theirs")
        try await devices.atFirst(native)
        for verse in [verse, 1_001_002] { try await devices.note(traveller, verse, "Mine") }
        _ = try await traveller.holding(.highlights)
        // Its first ledger read, and no more.
        try await LampLibrary.$syncingAt.withValue(.init(source: secondSource)) {
            _ = try await traveller.library.personalDeletionLedger()
        }
        let before = try await written(traveller)
        try await traveller.library.erasePersonalData(kinds: [.notes])
        #expect(try await written(traveller) == [1, before[1] - 2])
        try await devices.cutOff(devices.second)
        try #require(try await devices.words(traveller, verse) == "Theirs")
        try await devices.delete(native, verse)
        try await devices.atFirst(native)
        for _ in 1...2 { try await devices.atSecond() }
        #expect(try await devices.words(traveller, verse) == nil)
    }

    @Test func onlyAServerNotYetMetIsWrittenDown() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller, library = traveller.library
        _ = try await library.saveHighlightSet(LampHighlightSet(id: "set-1", name: "Psalms", translationID: "KJVs"))
        try await library.saveVerseHighlight(
            translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 7, setID: "set-1"
        )
        try await library.saveHighlightTheme(.init(
            setID: "set-1", color: "112233", style: .highlight, name: "Hope", description: ""
        ))
        try await devices.note(traveller, verse)
        try await devices.later {
            _ = try await library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dawn", content: "Dawn",
                isEditable: true
            ))
        }
        try await devices.note(devices.home, 1_001_002)
        try await devices.atFirst(devices.home)
        try await devices.cutOff(devices.first)
        // Every kind.
        let kinds = try await database(traveller).read {
            try String.fetchAll($0, sql: "SELECT DISTINCT kind FROM sync_held_before ORDER BY kind")
        }
        #expect(kinds == LampPersonalItemKind.allCases.map(\.rawValue).sorted())
        try await devices.atFirst()
        #expect(try await written(traveller) == [0, 0])
        try await devices.atFirst()
        #expect(try await written(traveller) == [0, 0])

        // Reached with nobody to give, and then as somebody.
        for account in [nil, "user:one", nil] {
            try await LampLibrary.$syncingAt.withValue(.init(source: secondSource, account: account)) {
                _ = try await library.personalDeletionLedger()
            }
            #expect(try await written(traveller)[0] == 1)
        }
        try await LampLibrary.$syncingAt.withValue(.init(source: secondSource, account: "user:two")) {
            _ = try await library.personalDeletionLedger()
        }
        #expect(try await written(traveller)[0] == 2)
        try await library.erasePersonalData(kinds: Set(LampPersonalDataKind.allCases), includingLedger: true)
        #expect(try await written(traveller) == [0, 0])
    }
}
