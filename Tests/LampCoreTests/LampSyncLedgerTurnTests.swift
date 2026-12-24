import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// What a pass does with the deletions of a device that syncs with more than
/// one server, and that a device with one is as it was.
@MainActor
struct LampSyncLedgerTurnTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Store = LampSyncLibraryPassInstallChecksTests.MemoryStore
    private typealias Refusing = LampSyncServersMetTests.Refusing

    private let secondSource = LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!)
    private let notes = "Notes/notes.lamp"
    private let defaultSet = "personal-highlights:KJVs"

    /// `traveller` syncs with `first`, where `home` is too, and with `second`,
    /// where `native` is.
    @MainActor private final class Devices {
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
            try await later { try await client.library.deleteVerseNote(id: key(verse)) }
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
    }

    private nonisolated static func key(_ verse: Int) -> String {
        LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: verse)
    }

    private func words(_ client: Client, _ verse: Int) async throws -> String? {
        try await client.library.verseNotes(reference: verse).first?.content
    }

    private func onServer(_ store: Store, _ reader: Client, _ verse: Int) async throws -> String? {
        let copy = try Client(sharing: store.copy())
        defer { copy.remove() }
        return try await copy.reading(notes).verseNotes(reference: verse).first?.content
    }

    private func ledger(of store: Store) throws -> LampPersonalDeletionLedger {
        guard let body = store.body(at: LampSyncFolderLayout.bundlePath) else { return .init() }
        return LampSyncBundleLedgers.personalDeletions(in: try LampSyncSettingsBundle.decode(body)) ?? .init()
    }

    private func records(_ verse: Int, deletedAt store: Store) throws -> Bool {
        try ledger(of: store).isDeleted(.note, Self.key(verse), itemModified: nil)
    }

    private func database(_ client: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
    }

    private func origin(_ client: Client, _ kind: LampPersonalItemKind, _ key: String) async throws -> LampSyncDeletionMarks.Origin? {
        try await database(client).read { try LampSyncDeletionMarks.origin($0, kind, key) }
    }

    /// How many deletions are set aside, and how many of the marks have a number.
    private func beside(_ client: Client) async throws -> [Int] {
        try await database(client).read { db in
            try ["sync_deletions_set_aside", "sync_deletion_marks WHERE last_met IS NOT NULL"].map {
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \($0)") ?? 0
            }
        }
    }

    // MARK: - An item of the other library's, back where one was deleted

    /// The first library's note was deleted before the second was met.
    @Test func aNoteTakenInElsewhereStaysWhereItsTwinWasDeleted() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        try await devices.note(devices.native, 1_001_001, "Theirs")
        try await devices.atFirst(devices.native)
        try await devices.note(traveller, 1_001_001, "Mine")
        try await devices.atFirst()
        try await devices.delete(traveller, 1_001_001)
        try await devices.atFirst()

        for visit in 1...3 {
            try await devices.atSecond()
            #expect(try await words(traveller, 1_001_001) == "Theirs")
            #expect(try !records(1_001_001, deletedAt: devices.second))
            if visit > 1 { #expect(traveller.lastOutcome?.uploaded == []) }
            try await devices.atFirst()
            #expect(try await words(traveller, 1_001_001) == "Theirs")
            #expect(traveller.lastOutcome?.uploaded == (visit == 1 ? [notes] : []))
        }
        try await devices.settle()
        for client in [traveller, devices.home, devices.native] {
            #expect(try await words(client, 1_001_001) == "Theirs")
        }
    }

    /// Nobody here ever held the note the first library deleted.
    @Test func whatWasOnlyHeardStaysTheServersItWasHeardFrom() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        try await devices.note(devices.home, 1_001_001, "Home's")
        try await devices.atFirst(devices.home)
        try await devices.delete(devices.home, 1_001_001)
        try await devices.atFirst(devices.home)
        try await devices.note(devices.native, 1_001_001, "Theirs")
        try await devices.atFirst(devices.native)

        try await devices.atFirst()
        #expect(try await origin(traveller, .note, Self.key(1_001_001)) == .heard)
        try await devices.atSecond()
        #expect(try await words(traveller, 1_001_001) == "Theirs")
        #expect(try !records(1_001_001, deletedAt: devices.second))
        // Heard there again, and it still says nothing of this one.
        try await devices.atFirst()
        #expect(try await words(traveller, 1_001_001) == "Theirs")
        try await devices.settle()
        for client in [traveller, devices.home, devices.native] {
            #expect(try await words(client, 1_001_001) == "Theirs")
        }
        // Deleted by someone who has it, it goes from everyone.
        try await devices.delete(devices.home, 1_001_001)
        try await devices.settle()
        for client in [traveller, devices.home, devices.native] {
            #expect(try await words(client, 1_001_001) == nil)
        }
    }

    // MARK: - A deletion both servers are owed

    @Test func aDeletionHeardOfWhatIsHeldHereGoesOnToTheOtherServer() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await devices.note(devices.traveller, 1_001_001)
        try await devices.settle()
        try #require(try await words(devices.native, 1_001_001) == "Words")
        try await devices.delete(devices.home, 1_001_001)
        try await devices.atFirst(devices.home)
        try await devices.atFirst()
        #expect(try await words(devices.traveller, 1_001_001) == nil)
        #expect(try await origin(devices.traveller, .note, Self.key(1_001_001)) == .own(lastMet: nil))
        try await devices.atSecond()
        #expect(try records(1_001_001, deletedAt: devices.second))
        try await devices.atFirst(devices.native)
        #expect(try await words(devices.native, 1_001_001) == nil)
    }

    /// The time heard later is the first server's. The other is told this
    /// device's own.
    @Test func aLaterDeletionHeardLeavesThisDevicesOwnToGoElsewhere() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        try await devices.note(traveller, 1_001_001)
        try await devices.settle()
        try await devices.delete(traveller, 1_001_001)
        let own = devices.now
        try await devices.delete(devices.home, 1_001_001)
        let heard = devices.now
        try await devices.atFirst(devices.home)
        for _ in 1...2 {
            try await devices.atFirst()
            #expect(try ledger(of: devices.first).entry(.note, Self.key(1_001_001))?.deletedAt == heard)
            #expect(try await origin(traveller, .note, Self.key(1_001_001)) == .heard)
            try await devices.atSecond()
            #expect(try ledger(of: devices.second).entry(.note, Self.key(1_001_001))?.deletedAt == own)
            #expect(try await origin(traveller, .note, Self.key(1_001_001)) == .own(lastMet: nil))
        }
    }

    @Test func aSetTakenByTheLedgerIsNamedWithItsThemesAndGoesOn() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        _ = try await traveller.holding(.highlights)
        try await devices.settle()
        try #require(try await devices.native.library.highlightSets().map(\.id) == ["set-1"])
        try await devices.later { _ = try await devices.home.library.deleteHighlightSet(id: "set-1") }
        try await devices.atFirst(devices.home)
        try await devices.atFirst()
        let removed = try #require(traveller.lastResult?.removed.items)
        #expect(removed.map(\.kind) == [.highlight, .highlightSet, .highlightTheme])
        for item in removed { #expect(try await origin(traveller, item.kind, item.id.string) == .own(lastMet: nil)) }
        try await devices.atSecond()
        try await devices.atFirst(devices.native)
        #expect(try await devices.native.library.highlightSets().isEmpty)
    }

    // MARK: - A server that hasn't had this device's copy

    @Test func aDeletionMadeDuringAFailedFirstPassIsNotSent() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await devices.note(devices.native, 1_001_001, "Theirs")
        try await devices.atFirst(devices.native)
        try await devices.note(devices.traveller, 1_001_001, "Mine")
        try await devices.atFirst()
        devices.second.stopPasses(true)
        await #expect(throws: Refusing.Refused.self) { try await devices.atSecond() }
        try await devices.delete(devices.traveller, 1_001_001)
        await #expect(throws: Refusing.Refused.self) { try await devices.atSecond() }
        devices.second.stopPasses(false)
        for _ in 1...2 { try await devices.atSecond() }
        #expect(try !records(1_001_001, deletedAt: devices.second))
        try await devices.atFirst(devices.native)
        #expect(try await words(devices.native, 1_001_001) != nil)
    }

    /// The pass has read the ledger and then fetches the other library's file.
    @Test func aDeletionMadeWhileTheFileComesDownIsNotOfWhatIsInIt() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.traveller.library
        try await devices.note(devices.native, 1_001_001, "Theirs")
        try await devices.atFirst(devices.native)
        try await devices.note(devices.traveller, 1_001_001, "Mine")
        try await devices.atFirst()
        let later = devices.now + 1_000_000
        devices.second.beforeDownload(notes) {
            try await LampLibrary.$fixedMilliseconds.withValue(later) {
                try await library.deleteVerseNote(id: Self.key(1_001_001))
            }
        }
        try await devices.atSecond()
        try #require(!devices.second.isArmed(notes))
        #expect(try await words(devices.traveller, 1_001_001) == "Theirs")
        #expect(try await onServer(devices.second, devices.native, 1_001_001) == "Theirs")
        #expect(try !records(1_001_001, deletedAt: devices.second))
    }

    /// The second server is met, all but its notes.
    @Test func aCollectionApartKeepsItsNotesAndSendsNoDeletionOfThem() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        for verse in 1_001_001...1_001_004 { try await devices.note(devices.native, verse, "Theirs") }
        try await devices.atFirst(devices.native)
        try await devices.delete(devices.native, 1_001_001)
        try await devices.atFirst(devices.native)
        for verse in 1_001_001...1_001_004 { try await devices.note(traveller, verse, "Mine") }
        _ = try await traveller.holding(.highlights)
        try await devices.atFirst()
        devices.second.refuse([.module(.notes)])
        try await devices.atSecond()
        let server = try #require(try await traveller.library.syncServersMet().server(source: secondSource, account: nil))
        try #require(server.collections.contains(.init(path: notes)))
        try #require(!server.collections.contains { $0.path.hasPrefix("Highlights/") })

        try await devices.delete(traveller, 1_001_002)
        try await devices.later { try await traveller.library.deleteVerseHighlights(setID: "set-1", reference: 19_001_001) }
        for visit in 1...3 {
            try await devices.atSecond()
            #expect(try await words(traveller, 1_001_001) == "Mine")
            #expect(try !records(1_001_002, deletedAt: devices.second))
            // One made here, and one there, since that server was turned to.
            if visit == 1 {
                try await devices.delete(traveller, 1_001_003)
                try await devices.delete(devices.native, 1_001_004)
                try await devices.atFirst(devices.native)
            } else {
                #expect(try !records(1_001_003, deletedAt: devices.second))
                #expect(try await words(traveller, 1_001_004) == "Mine")
            }
            #expect(try ledger(of: devices.second).entries(of: .highlight).values.contains { $0.isDeleted(itemModified: nil) })
        }
        devices.second.refuse([])
        try await devices.settle()
        for client in [traveller, devices.home, devices.native] {
            #expect(try await words(client, 1_001_001) == "Mine")
            #expect(try await words(client, 1_001_002) == "Theirs")
            #expect(try await words(client, 1_001_003) == "Theirs")
            #expect(try await words(client, 1_001_004) == "Mine")
        }
        // Agreed on now, so its deletions are.
        try await devices.delete(traveller, 1_001_002)
        try await devices.settle()
        for client in [traveller, devices.home, devices.native] { #expect(try await words(client, 1_001_002) == nil) }
    }

    // MARK: - A pass stopped anywhere

    private enum Stop: String, CaseIterable, Sendable { case turned, merged, removed, published, filesOnly }

    /// The first server's deletion of a note held here, this device's own of
    /// another, and one of a note only the first ever had from here. Whatever
    /// a pass got to, and whichever server is next, all three come out alike.
    @Test(arguments: Stop.allCases, [true, false])
    private func aStoppedPassLeavesTheNextOneRight(stop: Stop, nextIsFirst: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller, library = traveller.library
        try await devices.note(devices.native, 1_001_003, "Theirs")
        try await devices.atFirst(devices.native)
        for verse in 1_001_001...1_001_003 { try await devices.note(traveller, verse) }
        try await devices.atFirst()
        try await devices.delete(traveller, 1_001_003)
        try await devices.atFirst()
        try await devices.atSecond()
        try await devices.atFirst(devices.home)
        try await devices.delete(devices.home, 1_001_001)
        try await devices.atFirst(devices.home)
        try await devices.delete(traveller, 1_001_002)

        // It was at the second, so all of these turn the ledger.
        let place = LampSyncServersMet.Place(source: traveller.source)
        let said = try ledger(of: devices.first)
        try await devices.later {
            switch stop {
            case .turned:
                _ = try await LampLibrary.$syncingAt.withValue(place) { try await library.personalDeletionLedger() }
            case .merged:
                try await LampLibrary.$syncingAt.withValue(place) { try await library.takeDeletionLedger(said) }
                #expect(try await origin(traveller, .note, Self.key(1_001_001)) == .heard)
                #expect(try await words(traveller, 1_001_001) != nil)
            case .removed:
                try await LampLibrary.$syncingAt.withValue(place) {
                    try await library.takeDeletionLedger(said)
                    _ = try await library.applyLedgerReportingRemovals()
                }
                #expect(try await origin(traveller, .note, Self.key(1_001_001)) == .own(lastMet: nil))
            case .published:
                // The bundle went, and nothing after it.
                let before = LampSyncFileRecords.load(fromLibraryAt: library.rootURL)
                _ = try await traveller.pass()
                try before.save(toLibraryAt: library.rootURL)
            case .filesOnly:
                devices.first.stopPasses(true)
                await #expect(throws: Refusing.Refused.self) { _ = try await traveller.pass() }
                devices.first.stopPasses(false)
            }
        }
        if nextIsFirst { try await devices.atFirst() } else { try await devices.atSecond() }
        if nextIsFirst { try await devices.atSecond() } else { try await devices.atFirst() }
        try await devices.settle()
        for client in [traveller, devices.home, devices.native] {
            #expect(try await words(client, 1_001_001) == nil)
            #expect(try await words(client, 1_001_002) == nil)
            #expect(try await words(client, 1_001_003) == "Theirs")
        }
    }

    /// A backup can be restored between the two halves. It is nobody's pass,
    /// and carries out nothing it can't place.
    @Test func outsideAPassWhatWasOnlyHeardWaits() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.traveller.library
        try await devices.note(devices.traveller, 1_001_001)
        try await devices.atFirst()
        var said = LampPersonalDeletionLedger()
        said.recordDeletion(.note, Self.key(1_001_001), at: devices.now + 60_000)
        try await LampLibrary.$syncingAt.withValue(.init(source: secondSource)) { try await library.takeDeletionLedger(said) }
        try await library.applyPersonalDeletionLedger()
        #expect(try await words(devices.traveller, 1_001_001) == "Words")
        try await LampLibrary.$syncingAt.withValue(.init(source: secondSource)) {
            _ = try await library.applyLedgerReportingRemovals()
        }
        #expect(try await words(devices.traveller, 1_001_001) == "Words")
    }

    // MARK: - Beside the turn

    /// The set this device's deletion was of took another name while the
    /// deletion was aside.
    @Test func aDeletionComesBackUnderTheNameItsSetHasNow() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller, library = traveller.library
        func highlight(_ set: String, _ verse: Int) -> String {
            LampPersonalDeletionLedger.highlightKey(setID: set, reference: verse, start: 0, end: 7, style: 0, color: nil)
        }
        for set in ["a", "b"] {
            _ = try await library.saveHighlightSet(LampHighlightSet(id: set, name: set, translationID: "KJVs"))
            for verse in [19_001_001, 19_001_002] {
                try await library.saveVerseHighlight(translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 7, setID: set)
            }
        }
        try await library.saveVerseHighlight(translationID: "KJVs", reference: 19_001_003, startOffset: 0, endOffset: 7, setID: "a")
        try await devices.atFirst()
        try await devices.later { try await library.deleteVerseHighlights(setID: "a", reference: 19_001_003) }
        try await devices.atFirst()
        try await devices.atSecond()
        try #require(try await beside(traveller)[0] == 1)
        try #require(try await library.foldHighlightSet("a", into: "b") != nil)
        try await devices.atFirst()
        #expect(try ledger(of: devices.first).isDeleted(.highlight, highlight("b", 19_001_003), itemModified: nil))
        #expect(try await beside(traveller)[0] == 0)
        let rows = try await database(traveller).read {
            try String.fetchAll($0, sql: "SELECT item_key FROM personal_sync_ledger WHERE deleted_at IS NOT NULL")
        }
        #expect(rows.contains(highlight("b", 19_001_003)))
    }

    /// A set can take its file's name with no fold.
    @Test func aDeletionTakesItsSetsNameAsItComesBack() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.library.saveHighlightSet(LampHighlightSet(id: "now", name: "Now", translationID: "KJVs"))
        _ = try await client.pass()
        let place = LampSyncServersMet.Place(source: client.source), deletion = Int64(1_700_000_000_000)
        let rows = try await database(client).write { db in
            try LampSyncDeletionMarks.setAside(db, .init(
                kind: .highlightSet, key: "before", presentSince: nil, deletedAt: deletion, lastMet: nil
            ))
            try LampSyncLedgerTurn.turn(
                db, to: place, now: deletion + 5, renaming: { $1 == "before" ? "now" : $1 },
                holdings: { _ in [LampExactID("now"): .init()] }
            )
            return try Row.fetchAll(db, sql: """
                SELECT item_key, present_since > deleted_at AS kept FROM personal_sync_ledger WHERE deleted_at IS NOT NULL
                """)
        }
        #expect(rows.map { $0["item_key"] as String } == ["now"])
        #expect(rows.map { $0["kept"] as Bool? } == [true])
        #expect(try await beside(client)[0] == 0)
    }

    @Test func aClientsOwnPassKeepsWhatAnotherServersDeletionCantMean() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        for verse in [1_001_001, 1_001_002] { try await devices.note(traveller, verse) }
        try await devices.atFirst()
        func receive(_ verse: Int, from source: String) async throws {
            var said = LampPersonalDeletionLedger()
            said.recordDeletion(.note, Self.key(verse), at: devices.now + 60_000)
            let side = LampSyncLibrarySide(
                library: traveller.library, workspace: traveller.root.appendingPathComponent("own"),
                pendingErasure: try await traveller.library.pendingErasure()
            ) { _ in throw LampLibraryError.moduleNotFound("none") }
            try await side.applyPersonalDeletionLedger(said, from: .init(source: source))
        }
        try await receive(1_001_001, from: secondSource)
        #expect(try await words(traveller, 1_001_001) == "Words")
        // Nor is it this device's own, to be sent home as that.
        try await receive(1_001_005, from: secondSource)
        try await devices.atFirst()
        #expect(try !records(1_001_005, deletedAt: devices.first))
        #expect(try !records(1_001_001, deletedAt: devices.first))
        #expect(try await words(traveller, 1_001_001) == "Words")
        try await receive(1_001_002, from: traveller.source)
        #expect(try await words(traveller, 1_001_002) == nil)
        #expect(try await origin(traveller, .note, Self.key(1_001_002)) == .own(lastMet: nil))
    }

    /// An older build has the ledger as it is turned, and no more.
    @Test func anOlderBuildsPassLosesNothingSetAsideOrInForce() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller, library = traveller.library
        for verse in 1_001_001...1_001_003 { try await devices.note(traveller, verse) }
        try await devices.atFirst()
        try await devices.atFirst(devices.home)
        try await devices.delete(traveller, 1_001_001)
        try await devices.atSecond()
        try #require(try await beside(traveller) == [1, 0])

        // Its own merge and removal, and its whole ledger sent.
        try await devices.delete(devices.home, 1_001_003)
        try await devices.atFirst(devices.home)
        try await devices.delete(traveller, 1_001_002)
        try await library.mergePersonalDeletionLedger(ledger(of: devices.first))
        try await library.applyPersonalDeletionLedger()
        #expect(try await words(traveller, 1_001_003) == nil)

        try await devices.settle()
        #expect(try records(1_001_001, deletedAt: devices.first))
        for verse in [1_001_002, 1_001_003] {
            for store in [devices.first, devices.second] { #expect(try records(verse, deletedAt: store)) }
        }
        #expect(try !records(1_001_001, deletedAt: devices.second))
    }

    // MARK: - The files of a writing deleted here

    /// Its files would otherwise be nobody's: kept here for good, and sent.
    @Test func aWritingDeletedBeforeAServerIsMetLeavesNoFileHereOrThere() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller, library = traveller.library
        let files = LampSyncWritingFiles(libraryRoot: library.rootURL)
        func write(_ id: String) async throws {
            try await devices.later {
                _ = try await library.savePersonalDevotional(LampDevotional(
                    id: id, moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: id, content: id,
                    isEditable: true
                ))
                try files.documents.write(Data([1]), writingID: id, name: "A.md", replacing: nil)
                try files.reviews.save(LampWritingReview(writingID: id).markingAssistantChange(
                    from: "The fox.", to: "The red fox.", at: Date(timeIntervalSince1970: 1_000)
                ))
            }
        }
        func named(_ store: Store) -> Set<String> {
            Set(store.paths.filter { [.writingDocument, .writingReview].contains(LampSyncFolderLayout.kind(of: $0)) })
        }
        for id in ["kept", "gone"] { try await write(id) }
        try await devices.atFirst()
        try #require(named(devices.first).count == 4)
        try await devices.later { _ = try await library.deletePersonalDevotional(id: "gone") }
        try await write("early")
        try await devices.later { _ = try await library.deletePersonalDevotional(id: "early") }

        for _ in 1...2 { try await devices.atSecond() }
        #expect(try Set(files.documents.held().keys).union(files.reviews.paths()) == named(devices.second))
        #expect(named(devices.second).count == 2)
        #expect(traveller.lastOutcome?.uploaded == [])
        // The first had them, and is told on return.
        try await devices.atFirst()
        #expect(named(devices.first) == named(devices.second))
    }

    @Test func aBackupDoesNotBringBackWhatWasDeletedHereAndSetAside() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.traveller.library
        for verse in [1_001_001, 1_001_002] { try await devices.note(devices.traveller, verse) }
        try await devices.atFirst()
        let backup = devices.traveller.root.appendingPathComponent("Backup", isDirectory: true)
        _ = try await library.exportPortableBackup(to: backup)
        try await devices.delete(devices.traveller, 1_001_001)
        try await devices.atSecond()
        try #require(try await beside(devices.traveller)[0] == 1)
        _ = try await library.restorePortableBackup(from: backup)
        #expect(try await words(devices.traveller, 1_001_001) == nil)
        #expect(try await words(devices.traveller, 1_001_002) == "Words")
        try await devices.atFirst()
        #expect(try records(1_001_001, deletedAt: devices.first))
    }

    /// A deletion can come after the pass's last look at the ledger and
    /// before it numbers the server.
    @Test func theLedgerIsTurnedAgainOnceANumberIsGiven() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Words")
        _ = try await client.pass()
        let second = LampSyncServersMet.Place(source: secondSource)
        let library = client.library
        try await LampLibrary.$syncingAt.withValue(second) {
            _ = try await library.personalDeletionLedger()
            try await library.deleteVerseNote(id: Self.key(1_001_001))
            try await library.meetServer(source: secondSource, account: nil)
            #expect(try await library.personalDeletionLedger().entry(.note, Self.key(1_001_001))?.deletedAt == nil)
        }
        #expect(try await beside(client)[0] == 1)
    }

    // MARK: - One server

    /// What a build from before any of this would have sent: the server's own
    /// record with this device's whole ledger joined to it.
    private func expected(_ client: Client, at store: Store) async throws -> Data {
        var whole = try ledger(of: store)
        try whole.merge(await database(client).read { db in
            var ledger = LampPersonalDeletionLedger()
            for row in try Row.fetchAll(db, sql: "SELECT * FROM personal_sync_ledger") {
                guard let kind = LampPersonalItemKind(rawValue: row["kind"]) else { continue }
                ledger.set(.init(presentSince: row["present_since"], deletedAt: row["deleted_at"]), kind: kind, key: row["item_key"])
            }
            return ledger
        })
        return try whole.encoded()
    }

    private func published(_ store: Store) throws -> Data? {
        try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath))).personalDeletions
    }

    /// Three devices: one updated from a build with no list, one new, and one
    /// that an older build still runs on.
    @Test func oneServerIsSentWhatItAlwaysWasAndNothingIsKeptBeside() async throws {
        let store = Store()
        let updated = try Client(sharing: store), fresh = try Client(sharing: store), older = try Client(sharing: store)
        defer { for client in [updated, fresh, older] { client.remove() } }
        for client in [updated, fresh, older] { _ = try await client.library.highlightSets() }
        for verse in 1_001_001...1_001_020 {
            _ = try await updated.library.setPersonalVerseNote(reference: verse, content: "Words")
        }
        _ = try await updated.holding(.highlights)
        try await older.library.setPersonalVerseNote(reference: 1_002_001, content: "Words")
        _ = try await older.pass()
        try await updated.library.deleteVerseNote(id: Self.key(1_001_001))
        _ = try await updated.pass()
        /// An older build neither reads nor keeps any of the tables.
        func forgetTables(_ client: Client) async throws {
            try await database(client).write {
                try $0.execute(sql: """
                    DELETE FROM sync_servers_met; DELETE FROM sync_ledger_turned;
                    DELETE FROM sync_deletion_marks; DELETE FROM sync_deletions_set_aside
                    """)
            }
        }
        try await forgetTables(updated)

        var verse = 1_001_002
        for round in 1...4 {
            for client in [updated, fresh, older] {
                if round > 1 || client !== fresh {
                    try await client.library.deleteVerseNote(id: Self.key(verse))
                    verse += 1
                }
                if round == 3, client === fresh { _ = try await client.library.deleteHighlightSet(id: "set-1") }
                if client === older { try await forgetTables(older) }
                let sent = try await expected(client, at: store)
                _ = try await client.pass()
                #expect(client.lastOutcome?.failures == [])
                #expect(try published(store) == sent)
                #expect(try await beside(client) == [0, 0])
            }
        }
        for client in [updated, fresh, older] { _ = try await client.pass() }
        for client in [updated, fresh, older] {
            #expect(try await client.library.verseNotes().map(\.reference).filter { $0 < verse }.isEmpty)
            #expect(try await client.library.highlightSets().isEmpty)
            #expect(try await words(client, 1_001_020) == "Words")
        }
    }

    /// However much is in the ledger, heard or this device's own, a pass with
    /// nothing new writes nothing to it and sends nothing.
    @Test func aQuietPassWritesNothingAboutTheLedger() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Words")
        _ = try await client.pass()
        try await client.library.deleteVerseNote(id: Self.key(1_001_001))
        _ = try await client.pass()
        var bundle = try LampSyncSettingsBundle.decode(#require(client.store.body(at: LampSyncFolderLayout.bundlePath)))
        var said = try ledger(of: client.store)
        for verse in 1...500 { said.recordDeletion(.note, "study:\(verse)", at: 1_700_000_000_000 + Int64(verse)) }
        bundle.personalDeletions = try said.encoded()
        let revision = try #require(try await client.store.revision(path: LampSyncFolderLayout.bundlePath))
        _ = try await client.store.write(
            bundle.encoded(), to: LampSyncFolderLayout.bundlePath, condition: .ifRevision(revision)
        )
        _ = try await client.pass()
        #expect(try await origin(client, .note, "study:1") == .heard)

        let tables = ["personal_sync_ledger", "sync_deletion_marks", "sync_deletions_set_aside", "sync_servers_met", "sync_ledger_turned"]
        try await database(client).write { db in
            try db.execute(sql: "CREATE TABLE touched (name TEXT)")
            for table in tables {
                for change in ["INSERT", "UPDATE", "DELETE"] {
                    try db.execute(sql: """
                        CREATE TRIGGER touched_\(table)_\(change) AFTER \(change) ON \(table)
                        BEGIN INSERT INTO touched VALUES ('\(change) \(table)'); END
                        """)
                }
            }
        }
        let sent = try await client.store.revision(path: LampSyncFolderLayout.bundlePath)
        for _ in 1...3 { _ = try await client.pass() }
        #expect(try await client.store.revision(path: LampSyncFolderLayout.bundlePath) == sent)
        let touched = try await database(client).read { try String.fetchAll($0, sql: "SELECT DISTINCT name FROM touched") }
        #expect(touched == [])
    }

    /// Forty rounds of edits at the server a person always uses, with passes
    /// that stop, refuse files or can't be read, and visits elsewhere.
    @Test(arguments: [UInt64(1), 2, 3])
    func aDeletionAlwaysReachesTheServerAlwaysUsed(seed: UInt64) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        var state = seed &* 0x9E37_79B9_7F4A_7C15
        func roll(_ sides: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % sides
        }
        func fail(_ store: Refusing, _ how: Int) {
            store.stopPasses(how == 0)
            store.refuse(how == 1 ? [.module(.notes)] : [], readsToo: how == 1 && roll(2) == 0)
        }
        let verses = Array(1_001_001...1_001_012)
        for verse in verses { try await devices.note(traveller, verse) }
        try await devices.atFirst()
        var deleted: Set<Int> = []
        for round in 1...40 {
            let verse = verses[roll(verses.count)]
            if deleted.contains(verse), roll(3) == 0 {
                try await devices.note(traveller, verse, "Again")
                deleted.remove(verse)
            } else if try await words(traveller, verse) != nil {
                try await devices.delete(traveller, verse)
                deleted.insert(verse)
            }
            let store = round > 20 && roll(3) == 0 ? devices.second : devices.first
            fail(store, roll(4))
            if store === devices.second {
                try? await devices.atSecond()
                // One deleted before that server had been met can come back
                // from it, once.
                for verse in deleted where try await words(traveller, verse) != nil { deleted.remove(verse) }
            } else {
                try? await devices.atFirst()
                for verse in deleted { #expect(try await words(traveller, verse) == nil) }
            }
            fail(store, 9)
        }
        try await devices.atFirst()
        try await devices.atFirst(devices.home)
        try #require(deleted.count > 2)
        for verse in deleted {
            #expect(try records(verse, deletedAt: devices.first))
            #expect(try await words(devices.home, verse) == nil)
        }
    }
}
