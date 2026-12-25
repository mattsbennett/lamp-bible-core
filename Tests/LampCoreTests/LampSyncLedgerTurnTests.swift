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
    private typealias Devices = LampSyncTwoServers

    private let secondSource = LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!)
    private let notes = "Notes/notes.lamp"
    private let defaultSet = "personal-highlights:KJVs"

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

    /// A deletion of this device's own comes back at the first server, and one
    /// it heard at the second. Each finds a note saved since, whose save says
    /// so already.
    @Test func aNoteSavedSinceIsNotDatedAgainAsADeletionComesBack() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native), own = 1_001_001, heard = 1_001_002
        func saved(_ verse: Int) async throws -> Int64? {
            let entry = try await database(traveller).read { try LampPersonalLedgerStore.entry($0, .note, Self.key(verse)) }
            try #require(entry?.deletedAt != nil)
            return entry?.presentSince
        }
        try await devices.note(traveller, own, "Mine")
        try await devices.atFirst()
        try await devices.delete(traveller, own)
        try await devices.atFirst()
        try await devices.note(native, heard, "Theirs")
        try await devices.atFirst(native)
        try await devices.delete(native, heard)
        try await devices.note(native, own, "Theirs")
        let ownSaved = devices.now
        try await devices.atFirst(native)
        try await devices.atSecond()
        try #require(try await words(traveller, own) == "Theirs")
        try #require(try await origin(traveller, .note, Self.key(heard)) == .heard)

        try await devices.atFirst()
        #expect(try await saved(own) == ownSaved)
        try await devices.note(traveller, heard, "Mine")
        let heardSaved = devices.now
        try await devices.atFirst()
        try await devices.atSecond()
        #expect(try await saved(heard) == heardSaved)
        // With nothing new, neither server is written to again.
        try await devices.settle()
        func sent() -> [Data?] { [devices.first, devices.second].map { $0.body(at: LampSyncFolderLayout.bundlePath) } }
        let before = sent()
        for _ in 1...2 {
            try await devices.atFirst()
            try await devices.atSecond()
        }
        #expect(sent() == before)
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
                holdings: { _ in [LampExactID("now")] }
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
                try saveDeck(of: id, for: traveller)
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
        #expect(try decks(traveller) == ["kept"])
        #expect(devices.second.paths.filter { LampSyncFolderLayout.kind(of: $0) == .deck }.count == 1)
        #expect(traveller.lastOutcome?.uploaded == [])
        // The first had them, and is told on return.
        try await devices.atFirst()
        #expect(named(devices.first) == named(devices.second))
    }

    private func saveDeck(of writing: String, for client: Client) throws {
        var deck = LampPresentationDeck(title: writing, slides: [
            .init(layout: .scripture, blocks: [.init(kind: .title, text: writing)]),
        ])
        deck.source = .init(kind: .writing, id: writing)
        let url = try LampPresentationDeckStore(rootURL: client.library.rootURL).save(deck)
        // Older than any deletion here.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: url.path)
    }

    private func decks(_ client: Client) throws -> [String] {
        try LampPresentationDeckStore(rootURL: client.library.rootURL).decks().compactMap { $0.source?.id }.sorted()
    }

    private func documents(_ client: Client, _ id: String = "w") throws -> [String] {
        try LampSyncWritingFiles(libraryRoot: client.library.rootURL).documents.documents(writingID: id).map(\.name)
    }

    /// With a document of its own, as another library's writing under the ID has.
    private func saveWriting(_ client: Client, document: String?, in devices: Devices) async throws {
        try await devices.later {
            _ = try await client.library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dawn", content: "Dawn",
                isEditable: true
            ))
            if let document {
                try LampSyncWritingFiles(libraryRoot: client.library.rootURL).documents
                    .write(Data([1]), writingID: "w", name: document, replacing: nil)
            }
        }
    }

    private enum Visit: String, CaseIterable, Sendable { case whole, cutOff, refusedThenHome, refused }

    /// Two copies of one library, each with its own server. The writing is
    /// deleted at one, and has a document and slides at the other.
    /// With no document, nothing but the slides says there is one there.
    @Test(arguments: Visit.allCases, [true, false])
    private func aDeletedWritingLeavesTheOtherLibrarysDocumentAndSlides(visit: Visit, document: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        try await saveWriting(traveller, document: "A.md", in: devices)
        try await devices.atFirst()
        try await saveWriting(native, document: document ? "B.md" : nil, in: devices)
        try saveDeck(of: "w", for: native)
        for _ in 1...2 { try await devices.atFirst(native) }
        try await devices.later { _ = try await traveller.library.deletePersonalDevotional(id: "w") }
        try await devices.atFirst()

        switch visit {
        case .whole: try await devices.atSecond()
        case .cutOff: try await devices.cutOff(devices.second)
        case .refused, .refusedThenHome:
            // Its slides come down, and the writing doesn't.
            devices.second.refuse([.module(.devotionals)])
            try await devices.atSecond()
            devices.second.refuse([])
            try #require(try decks(traveller) == ["w"])
            try #require(try await traveller.library.personalDevotional(id: "w") == nil)
            // As the app does whenever a writing is deleted.
            #expect(try await traveller.library.removeDecksOfDeletedWritings(inUse: { [] }) {} == [])
        }
        if visit == .cutOff || visit == .refusedThenHome { try await devices.atFirst() }
        for _ in 1...3 {
            try await devices.atSecond()
            try await devices.atFirst(native)
            try await devices.atFirst()
        }
        #expect(try await native.library.personalDevotional(id: "w") != nil)
        #expect(try documents(native) == (document ? ["B.md"] : []))
        #expect(try decks(native) == ["w"])
    }

    /// Nothing can say what the first server has of its files, so none go yet.
    @Test func aDeletedWritingsDocumentIsNotSentOnWhileItsCleanupWaits() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        try await saveWriting(traveller, document: "A.md", in: devices)
        try await devices.atFirst()
        let folder = LampSyncWritingFiles(libraryRoot: traveller.library.rootURL).documents.folderURL(writingID: "w")
        let record = try #require(try FileManager.default.subpathsOfDirectory(atPath: folder.path)
            .first { $0.hasSuffix("sync-files.json") })
        try Data("not json".utf8).write(to: folder.appendingPathComponent(record))
        try await devices.later { _ = try await traveller.library.deletePersonalDevotional(id: "w") }
        try await devices.atFirst()
        try #require(try documents(traveller) == ["A.md"])
        for _ in 1...2 { try await devices.atSecond() }
        #expect(try documents(traveller) == ["A.md"])
        #expect(!devices.second.paths.contains { LampSyncFolderLayout.kind(of: $0) == .writingDocument })
    }

    /// The deletion of the first is still aside. The row can go with no
    /// deletion of its own, as where a library is mended by hand.
    @Test func aWritingMadeAgainKeepsItsDocumentThoughItsRowIsLost() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        try await saveWriting(traveller, document: "A.md", in: devices)
        try await devices.atFirst()
        try await devices.later { _ = try await traveller.library.deletePersonalDevotional(id: "w") }
        for _ in 1...2 { try await devices.atSecond() }
        try #require(try await beside(traveller)[0] == 1)
        try await saveWriting(traveller, document: "Again.md", in: devices)
        try await database(traveller).write { try $0.execute(sql: "DELETE FROM personal_devotionals WHERE id = 'w'") }
        for _ in 1...2 { try await devices.atSecond() }
        #expect(try documents(traveller) == ["Again.md"])
    }

    @Test func aWritingTheServerNamesAnyFileOfIsNotOneItHasNothingOf() throws {
        let gone: [String: Int64] = ["Document": 1, "Marks": 2, "Picture": 3, "Nothing": 4]
        let paths = [
            try LampWritingWorkspaceLayout.documentPath(writingID: "Document", name: "A.md"),
            try LampSyncFolderLayout.writingReviewPath(writingID: "Marks"),
            try LampSyncFolderLayout.devotionalMediaPath(
                moduleID: LampPersonalModule.writing.id, devotionalID: "Picture", filename: "sun.png"
            ), "Notes/notes.lamp",
        ]
        #expect(LampSyncWritingFiles.unknown(gone, toAServerWith: paths) == ["Nothing": 4])
        #expect(LampSyncWritingFiles.unknown(gone, toAServerWith: [String]()) == gone)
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

    // MARK: - Words that can't go out

    /// A writing whose picture link leads nowhere waits here, and the second
    /// server deletes one of its ID. Not yet met, it deleted something else,
    /// so the writing is present there again. Met, it deleted the earlier
    /// words it had: these stay here and wait for their picture. Either way
    /// the first server hears nothing of it, and both have them once mended.
    @Test(arguments: [false, true])
    func wordsWaitingOverABadLinkOutliveAnotherServersDeletion(isMet: Bool) async throws {
        let devices = try LampSyncTwoServers()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        func save(_ client: LampSyncTwoServers.Client, _ text: String) async throws {
            try await devices.later {
                _ = try await client.library.savePersonalDevotional(LampDevotional(
                    id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "w", content: text,
                    isEditable: true
                ))
            }
        }
        func words(_ client: LampSyncTwoServers.Client) async throws -> String? {
            try await client.library.storedWritings(moduleID: LampPersonalModule.writing.id).first { $0.id == "w" }?.content
        }
        let bad = "Words ![Sun](lamp-media://w/sun.png) after"
        try await save(isMet ? traveller : native, "First")
        if isMet { try await devices.settle() } else {
            try await devices.atFirst()
            try await devices.atFirst(native)
        }
        try #require(try await words(native) == "First")
        // No pass has yet found that these can't go out.
        try await save(traveller, bad)
        try await devices.later { _ = try await native.library.deletePersonalDevotional(id: "w") }
        try await devices.atFirst(native)

        try await devices.atSecond()
        #expect(try await words(traveller) == bad)
        #expect(traveller.lastResult?.heldWritings.map(\.title) == ["w"])
        // The server isn't told that the writing is there until it can be.
        func isDeletedThere() async throws -> Bool {
            try await traveller.library.personalDeletionLedger().isDeleted(.devotional, "w", itemModified: nil)
        }
        #expect(try await isDeletedThere() == isMet)
        for _ in 1...2 {
            try await devices.atFirst()
            try await devices.atFirst(home)
            #expect(try await words(home) == (isMet ? "First" : nil))
            try await devices.atSecond()
            #expect(try await words(traveller) == bad)
            #expect(try await isDeletedThere() == isMet)
        }

        let picture = traveller.library.rootURL.appendingPathComponent("Media/Devotionals/w/sun.png")
        try FileManager.default.createDirectory(at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("sun".utf8).write(to: picture)
        try await devices.settle()
        for client in [traveller, home, native] { #expect(try await words(client) == bad) }
    }

    private static let unmended = "Words ![Sun](lamp-media://w/sun.png) after"

    private func write(_ text: String, on client: Client) async throws {
        _ = try await client.library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "w", content: text,
            isEditable: true
        ))
    }

    private func writing(_ client: Client) async throws -> String? {
        try await client.library.storedWritings(moduleID: LampPersonalModule.writing.id).first { $0.id == "w" }?.content
    }

    private func mend(_ client: Client, _ name: String = "sun") throws {
        let picture = client.library.rootURL.appendingPathComponent("Media/Devotionals/w/\(name).png")
        try FileManager.default.createDirectory(at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(name.utf8).write(to: picture)
    }

    /// Both servers and everyone at them have a writing, and the traveller's
    /// later words wait for a picture.
    private func waitingWords(at store: Refusing? = nil, in devices: Devices) async throws {
        try await devices.later { try await write("First", on: devices.traveller) }
        try await devices.settle()
        for client in [devices.home, devices.native] { try #require(try await writing(client) == "First") }
        try await devices.later { try await write(Self.unmended, on: devices.traveller) }
        try await devices.later { _ = try await devices.traveller.pass(secondStore: store) }
        try #require(try await devices.traveller.library.isWritingWaiting("w", inModule: LampPersonalModule.writing.id))
    }

    private enum Sent: CaseIterable {
        case whole, cutOff, unanswered
        /// And then the file changes there, so the words are met in a merge.
        case unansweredThenChanged
    }

    /// The words reach one server, and the other still holds a deletion made
    /// before they did, by someone who never saw them.
    @Test(arguments: Sent.allCases, [false, true])
    private func wordsSentToOneServerOutliveTheOthersEarlierDeletion(sent: Sent, secondIsFirst: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller
        let (near, far) = secondIsFirst ? (devices.second, devices.first) : (devices.first, devices.second)
        let (deleter, neighbour) = secondIsFirst ? (devices.home, devices.native) : (devices.native, devices.home)
        func visit(_ store: Refusing) async throws {
            try await devices.later { _ = try await traveller.pass(secondStore: store) }
        }
        try await waitingWords(at: near, in: devices)
        try await devices.later { _ = try await deleter.library.deletePersonalDevotional(id: "w") }
        try await devices.atFirst(deleter)
        try mend(traveller)
        switch sent {
        case .whole: try await visit(near)
        case .cutOff:
            near.stopPasses(true)
            await #expect(throws: Refusing.Refused.self) { try await visit(near) }
            near.stopPasses(false)
        case .unanswered, .unansweredThenChanged:
            near.loseAnswers(true)
            _ = try? await visit(near)
            near.loseAnswers(false)
            // The server has them, and they are still down as waiting.
            try #require(try await traveller.library.isWritingWaiting("w", inModule: LampPersonalModule.writing.id))
            if sent == .unansweredThenChanged {
                try await devices.atFirst(neighbour)
                try #require(try await writing(neighbour) == Self.unmended)
                try await devices.later {
                    _ = try await neighbour.library.savePersonalDevotional(LampDevotional(
                        id: "x", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "x",
                        content: "Another", isEditable: true
                    ))
                }
                try await devices.atFirst(neighbour)
            }
            try await visit(near)
        }
        #expect(try await !traveller.library.isWritingWaiting("w", inModule: LampPersonalModule.writing.id))
        try await visit(far)
        #expect(try await writing(traveller) == Self.unmended)
        try await devices.settle()
        for client in [traveller, devices.home, devices.native] {
            #expect(try await writing(client) == Self.unmended)
        }
    }

    /// The person deletes the writing as its words go up. A deletion made here is final.
    @Test func aDeletionMadeHereAsWaitingWordsGoUpStands() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller, library = traveller.library
        try await waitingWords(in: devices)
        try mend(traveller)
        devices.first.beforeTheBundleGoes { _ = try await library.deletePersonalDevotional(id: "w") }
        try await devices.atFirst()
        try #require(!devices.first.isBeforeTheBundleGoes)
        #expect(try await library.personalDeletionLedger().isDeleted(.devotional, "w", itemModified: nil))
        try await devices.settle()
        for client in [traveller, devices.home, devices.native] { #expect(try await writing(client) == nil) }
    }

    /// Words saved as the earlier ones go up are the ones that stay, and
    /// those that can't go out themselves wait in their turn.
    @Test(arguments: [false, true])
    func wordsSavedAsWaitingOnesGoUpAreKept(waitThemselves: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let traveller = devices.traveller, library = traveller.library, native = devices.native
        let later = waitThemselves ? "Later ![Moon](lamp-media://w/moon.png)" : "Later"
        try await waitingWords(in: devices)
        try await devices.later { _ = try await native.library.deletePersonalDevotional(id: "w") }
        try await devices.atFirst(native)
        try mend(traveller)
        devices.first.beforeTheBundleGoes {
            _ = try await library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "w", content: later,
                isEditable: true
            ))
        }
        try await devices.atFirst()
        try #require(!devices.first.isBeforeTheBundleGoes)
        try await devices.settle()
        #expect(try await writing(traveller) == later)
        if waitThemselves {
            #expect(try await library.isWritingWaiting("w", inModule: LampPersonalModule.writing.id))
            #expect(try await writing(devices.home) == Self.unmended)
            try mend(traveller, "moon")
            try await devices.settle()
        }
        for client in [traveller, devices.home, native] { #expect(try await writing(client) == later) }
    }

    /// A device's own deletion comes back at the first server and finds the
    /// writing taken in again at the second, so it is dated present. That is
    /// no save of words the server lacks, though they can't go out from here.
    @Test func aWritingDatedAsADeletionComesBackIsNotWaiting() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        func saved() async throws -> Int64? {
            try await database(traveller).read { try LampPersonalLedgerStore.entry($0, .devotional, "w")?.presentSince }
        }
        try await LampSyncLibrarySide.$publishesWritingsAsWritten.withValue(true) {
            try await devices.later { for client in [home, native] { try await write(Self.unmended, on: client) } }
            for client in [home, native, traveller] { try await devices.atFirst(client) }
            try await devices.later { _ = try await traveller.library.deletePersonalDevotional(id: "w") }
            try await devices.atSecond()
        }
        try #require(try await writing(traveller) == Self.unmended)
        let there = try ledger(of: devices.first), before = try await saved()
        try #require(before != nil && there.entries(of: .devotional)["w"]?.presentSince == before)
        try await devices.later {
            try await LampLibrary.$syncingAt.withValue(.init(source: traveller.source)) {
                try await traveller.library.takeDeletionLedger(there)
            }
        }
        try #require(try await saved() == devices.now)
        #expect(try await !traveller.library.isWritingWaiting("w", inModule: LampPersonalModule.writing.id))
    }

    /// With one server its deletions are heard before the words go out.
    @Test func withOneServerWaitingWordsAreNotSavedAgain() async throws {
        let client = try Client()
        defer { client.remove() }
        func at(_ time: Int64, _ work: () async throws -> Void) async throws {
            try await LampLibrary.$fixedMilliseconds.withValue(1_800_000_000_000 + time) { try await work() }
        }
        func saved() async throws -> Int64? {
            try await client.library.personalDeletionLedger().entries(of: .devotional)["w"]?.presentSince
        }
        try await at(0) { try await write(Self.unmended, on: client) }
        try await at(10_000) { _ = try await client.pass() }
        try #require(try await client.library.isWritingWaiting("w", inModule: LampPersonalModule.writing.id))
        let before = try await saved()
        try mend(client)
        try await at(20_000) { _ = try await client.pass() }
        #expect(try await !client.library.isWritingWaiting("w", inModule: LampPersonalModule.writing.id))
        #expect(try await saved() == before)
    }
}
