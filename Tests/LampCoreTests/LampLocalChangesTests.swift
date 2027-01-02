import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// A client asks `personalChangeStamp()` whether anything changed here since
/// its last good pass began. Every save and deletion changes it, whatever the
/// clocks say. So does what a pass takes in, and one pass follows that; a
/// pass that finds nothing new leaves it alone, or passes would never end.
@MainActor
struct LampLocalChangesTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Collection = LampSyncLibraryPassInstallChecksTests.Collection

    private let now = LampPinnedClock.afterAnyRealDate
    private let verse = 1_001_005

    private func at<T: Sendable>(_ time: Int64, _ work: () async throws -> T) async rethrows -> T {
        try await LampLibrary.$fixedMilliseconds.withValue(time) { try await work() }
    }

    private func writing(_ id: String, _ words: String) -> LampDevotional {
        LampDevotional(id: id, moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: id, content: words)
    }

    private func database(_ client: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
    }

    enum Edit: String, CaseIterable, Sendable {
        case note, noteDeleted, writing, writingDeleted, highlight, highlightDeleted
        case set, setDeleted, theme, themeDeleted, reading, readingUndone, planFollowed, planDropped
        case moduleRenamed, moduleDeleted
    }

    /// What the edits work on, all of it saved in the ordinary way.
    private func fill(_ library: LampLibrary) async throws {
        try await library.setPersonalVerseNote(reference: verse, content: "Words")
        try await library.savePersonalDevotional(writing("w", "Words"))
        _ = try await library.saveHighlightSet(LampHighlightSet(id: "set-1", name: "Psalms", translationID: "KJVs"))
        try await make(.highlight, in: library)
        try await make(.theme, in: library)
        try await library.createEditableModule(kind: .notes, name: "Study", id: "study")
    }

    private func make(_ edit: Edit, in library: LampLibrary, words: String = "New words") async throws {
        switch edit {
        case .note: try await library.setPersonalVerseNote(reference: verse, content: words)
        case .noteDeleted: try await library.deleteVerseNote(id: LampLibrary.noteID(
            moduleID: LampPersonalModule.notes.id, reference: verse))
        case .writing: try await library.savePersonalDevotional(writing("w", words))
        case .writingDeleted: try await library.deletePersonalDevotional(id: "w")
        case .highlight: try await library.saveVerseHighlight(
            translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 7, setID: "set-1")
        case .highlightDeleted: try await library.deleteVerseHighlights(setID: "set-1", reference: verse)
        case .set: _ = try await library.saveHighlightSet(
            LampHighlightSet(id: "set-1", name: words, translationID: "KJVs"))
        case .setDeleted: try await library.deleteHighlightSet(id: "set-1")
        case .theme: try await library.saveHighlightTheme(LampHighlightTheme(
            setID: "set-1", color: "FFCC00", style: .highlight, name: words))
        case .themeDeleted: try await library.deleteHighlightTheme(setID: "set-1", color: "FFCC00", style: .highlight)
        case .reading, .readingUndone: try await library.setReadingCompleted(
            planID: "plan", day: 1, readingIndex: 0, year: 2026, completed: edit == .reading)
        case .planFollowed, .planDropped: try await library.setPlanSelected(
            moduleID: "plan", selected: edit == .planFollowed)
        case .moduleRenamed: try await library.renameEditableModule(id: "study", name: words)
        case .moduleDeleted: try await library.deleteEditableModule(id: "study")
        }
    }

    /// A client that starts a pass whenever the mark isn't the one it read
    /// before its last.
    @MainActor private final class Poll {
        let client: Client
        private var noted: Int64?
        private let pass: () async throws -> Void

        /// `pass` for one that isn't at the client's own server.
        init(_ client: Client, pass: (() async throws -> Void)? = nil) {
            self.client = client
            self.pass = pass ?? { _ = try await client.pass() }
        }

        /// A pass the mark didn't start.
        func sync() async throws {
            let mark = try await client.library.personalChangeStamp()
            try await pass()
            try #require(client.lastOutcome?.failures == [])
            noted = mark
        }

        /// How many passes the mark starts before it is quiet.
        func passes() async throws -> Int {
            for count in 0..<6 {
                if try await client.library.personalChangeStamp() == noted { return count }
                try await sync()
            }
            return .max
        }
    }

    /// Both holding the same, and nothing left to say.
    private func settle(_ polls: [Poll]) async throws {
        for _ in 1...2 { for poll in polls { try await poll.sync(); _ = try await poll.passes() } }
        for poll in polls {
            try await poll.sync()
            try #require(try await poll.passes() == 0)
        }
    }

    // MARK: - What counts

    @Test(arguments: Edit.allCases)
    func anEditCountsWhileSomethingIsDatedAhead(_ edit: Edit) async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await at(now) { try await fill(library) }
        try await at(now + 60_000) {
            try await library.savePersonalDevotional(writing("fast", "Ahead"))
            try await library.setPlanSelected(moduleID: "ahead", selected: true)
        }
        let before = try await library.personalChangeStamp()
        try await at(now + 1_000) { try await make(edit, in: library) }
        #expect(try await library.personalChangeStamp() != before)
    }

    /// The same edit again, in one millisecond and then later in its second.
    @Test(arguments: [Edit.note, .writing, .set, .theme, .reading, .planFollowed, .moduleRenamed])
    func twoSavesInOneMomentBothCount(_ edit: Edit) async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await at(now) { try await fill(library) }
        var seen = [try await library.personalChangeStamp()]
        for (time, words) in [(now, "One"), (now, "Two"), (now + 1, "Three")] {
            try await at(time) { try await make(edit, in: library, words: words) }
            seen.append(try await library.personalChangeStamp())
        }
        #expect(Set(seen).count == 4)
    }

    /// lamp-mcp, or a build from before the mark, on the same file.
    @Test func aWriteFromOutsideThisLibraryCounts() async throws {
        let client = try Client()
        defer { client.remove() }
        let before = try await client.library.personalChangeStamp()
        try await LampLibrary(rootURL: client.library.rootURL).setPersonalVerseNote(reference: verse, content: "Helper's")
        let between = try await client.library.personalChangeStamp()
        #expect(between != before)
        try await database(client).write { db in
            try LampPersonalLedgerStore.recordSave(db, .note, "older", at: 1)
        }
        let after = try await client.library.personalChangeStamp()
        #expect(after != between)
        // Undone with its edit: neither is there without the other.
        try await database(client).writeWithoutTransaction { db in
            try db.inTransaction {
                try LampPersonalLedgerStore.recordSave(db, .note, "lost", at: 1)
                return .rollback
            }
        }
        #expect(try await client.library.personalChangeStamp() == after)
    }

    /// Whatever an app noted before there was a mark, the first look after
    /// the update is of something else.
    @Test func aLibraryFromBeforeTheMarkStartsWithWork() async throws {
        let client = try Client()
        defer { client.remove() }
        try await at(now) { try await client.library.setPersonalVerseNote(reference: verse, content: "Words") }
        let noted = try await client.library.personalChangeStamp()
        let schema = try await database(client).write { db -> Int in
            let triggers = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'trigger' AND name GLOB '*_local_*'")
            for name in triggers { try db.execute(sql: "DROP TRIGGER \(name)") }
            try db.execute(sql: "DELETE FROM personal_revisions WHERE kind = 'local_change'")
            try LampPersonalLedgerStore.recordSave(db, .note, "older", at: 1)
            return triggers.count
        }
        try #require(schema == 7)
        let updated = LampLibrary(rootURL: client.library.rootURL)
        let first = try await updated.personalChangeStamp()
        #expect(first != noted)
        // Not the latest time in the ledger, which is what was noted then.
        #expect(first != now)
        #expect(try await updated.personalChangeStamp() == first)
        try await updated.setPersonalVerseNote(reference: verse, content: "After")
        #expect(try await updated.personalChangeStamp() != first)
    }

    /// A count would come back to the number noted after as many edits.
    @Test func aLibraryPutBackFromAnEarlierCopyNeverLooksSent() async throws {
        let client = try Client()
        defer { client.remove() }
        let copy = try DatabaseQueue()
        try await client.library.setPersonalVerseNote(reference: verse, content: "Kept")
        try await database(client).backup(to: copy)
        try await client.library.setPersonalVerseNote(reference: verse, content: "Lost")
        let sent = try await client.library.personalChangeStamp()
        try copy.backup(to: database(client))
        let library = LampLibrary(rootURL: client.library.rootURL)
        #expect(try await library.personalChangeStamp() != sent)
        try await library.setPersonalVerseNote(reference: verse, content: "Different")
        #expect(try await library.personalChangeStamp() != sent)
    }

    @Test func anEditMadeWhileAPassRunsStillCounts() async throws {
        let client = try Client(), other = try Client(sharing: client.store)
        defer { client.remove(); other.remove() }
        try await at(now + 60_000) {
            try await other.library.savePersonalDevotional(writing("fast", "Ahead"))
            _ = try await other.pass()
        }
        // Later than anything the pass brings, so no time tells of the edit.
        let library = client.library
        try await at(now + 120_000) { try await library.savePersonalDevotional(writing("faster", "Further ahead")) }
        let before = try await library.personalChangeStamp()
        let verse = verse
        _ = try await at(now) {
            try await client.pass(whileGathering: {
                _ = try? await library.setPersonalVerseNote(reference: verse, content: "Meanwhile")
            })
        }
        try #require(try await library.personalDevotional(id: "fast") != nil)
        try #require(try await library.verseNotes(reference: verse).first?.content == "Meanwhile")
        #expect(try await library.personalChangeStamp() != before)
    }

    @Test func anEraseOfTheLedgerCounts() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.setPersonalVerseNote(reference: verse, content: "Words")
        let before = try await client.library.personalChangeStamp()
        try await client.library.erasePersonalData(kinds: [.notes], includingLedger: true)
        #expect(try await client.library.personalChangeStamp() != before)
    }

    @Test func beingToldTheSameAgainIsNoChange() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await at(now) {
            try await fill(library)
            try await make(.noteDeleted, in: library)
            try await make(.reading, in: library)
        }
        let before = try await library.personalChangeStamp()
        try await library.mergePersonalDeletionLedger(library.personalDeletionLedger())
        #expect(try await library.personalChangeStamp() == before)
        try await library.mergePlanProgressLedger(library.planProgressLedger())
        #expect(try await library.personalChangeStamp() == before)
        try await database(client).write { try $0.execute(sql: "UPDATE editable_modules SET name = name") }
        #expect(try await library.personalChangeStamp() == before)
    }

    // MARK: - What a pass takes in

    /// Dated ahead of the device it arrives at. That device passes once more
    /// and has nothing to say, so the first has nothing to hear.
    @Test(arguments: Edit.allCases)
    func onePassFollowsAnArrivalAndThenNone(_ edit: Edit) async throws {
        let store = LampSyncLibraryPassInstallChecksTests.MemoryStore()
        let home = Poll(try Client(sharing: store)), away = Poll(try Client(sharing: store))
        defer { home.client.remove(); away.client.remove() }
        try await at(now) {
            try await fill(home.client.library)
            // Held there too, or the module would arrive as one installed.
            try await away.client.library.createEditableModule(kind: .notes, name: "Older", id: "study", renamedAt: 1)
            if edit == .readingUndone { try await make(.reading, in: home.client.library) }
            if edit == .planDropped { try await make(.planFollowed, in: home.client.library) }
            try await settle([home, away])
        }
        try await at(now + 60_000) {
            try await make(edit, in: home.client.library)
            #expect(try await home.passes() == 1)
        }
        let said = store.body(at: LampSyncFolderLayout.bundlePath)
        try await at(now + 1_000) {
            try await away.sync()
            #expect(try await away.passes() == 1)
        }
        #expect(away.client.lastOutcome?.uploaded == [])
        #expect(store.body(at: LampSyncFolderLayout.bundlePath) == said)
        let (here, there) = (home.client.library, away.client.library)
        #expect(try await there.personalDeletionLedger() == here.personalDeletionLedger())
        #expect(try await there.planProgressLedger() == here.planProgressLedger())
        #expect(try await there.editableModules().map(\.name) == here.editableModules().map(\.name))
        try await at(now + 61_000) {
            try await home.sync()
            #expect(try await home.passes() == 0)
        }
    }

    /// A plan's file goes from every device, and with it what was read.
    @Test(arguments: [true, false])
    func aPlanRemovedElsewhereGoesOnce(followed: Bool) async throws {
        let store = LampSyncLibraryPassInstallChecksTests.MemoryStore()
        let home = Poll(try Client(sharing: store)), away = Poll(try Client(sharing: store))
        defer { home.client.remove(); away.client.remove() }
        let library = home.client.library
        try await at(now) {
            _ = try await library.installReadingPlan(LampReadingPlanRequest(
                name: "Luke", tracks: [.init(passages: [LampPlanPassage("Luke")])], readingDays: 4,
                start: Date(timeIntervalSince1970: 1_800_000_000)
            ).draft(id: "plan", calendar: Calendar(identifier: .gregorian)))
            if followed {
                try await make(.planFollowed, in: library)
                try await make(.reading, in: library)
            }
            try await settle([home, away])
        }
        try #require(try await away.client.library.installedModules().map(\.id) == ["plan"])
        try await at(now + 60_000) {
            let plan = try #require(try await library.installedModules().first)
            try await library.removeQueuingForSync(plan, at: Date(timeIntervalSince1970: Double(now + 60_000) / 1_000))
            #expect(try await home.passes() == 1)
        }
        let said = try await library.planProgressLedger()
        try await at(now + 120_000) {
            try await away.sync()
            try #require(try await away.client.library.installedModules().isEmpty)
            #expect(try await away.passes() == 1)
        }
        #expect(try await away.client.library.planProgressLedger() == said)
        #expect(try await away.client.library.selectedPlanIDs().isEmpty)
        #expect(try await away.client.library.completedReadings(year: 2026).isEmpty)
        try await at(now + 120_000) {
            try await home.sync()
            #expect(try await home.passes() == 0)
        }
    }

    /// The other side of `aNoteTakenInElsewhereStaysWhereItsTwinWasDeleted`.
    /// Going to another server sets a deletion aside, and coming back finds
    /// the note present here, which only this device can say.
    @Test func onePassFollowsAChangeOfServer() async throws {
        let devices = try LampSyncTwoServers()
        defer { devices.remove() }
        let traveller = devices.traveller
        try await devices.note(devices.native, 1_001_001, "Theirs")
        try await devices.atFirst(devices.native)
        try await devices.note(traveller, 1_001_001, "Mine")
        try await devices.atFirst()
        try await devices.atFirst(devices.home)
        try await devices.delete(traveller, 1_001_001)
        try await devices.atFirst()
        try await devices.atFirst(devices.home)
        try #require(try await devices.words(devices.home, 1_001_001) == nil)

        let second = Poll(traveller) { try await devices.atSecond() }
        try await second.sync()
        try #require(try await devices.words(traveller, 1_001_001) == "Theirs")
        #expect(try await second.passes() == 1)
        let first = Poll(traveller) { try await devices.atFirst() }
        try await first.sync()
        #expect(try await first.passes() == 1)
        let home = Poll(devices.home) { try await devices.atFirst(devices.home) }
        try await home.sync()
        #expect(try await devices.words(devices.home, 1_001_001) == "Theirs")
        #expect(try await home.passes() == 1)
        try await first.sync()
        #expect(try await first.passes() == 0)
    }

    /// The set a phone made by default folds into the reader's, which only a
    /// pass that starts with both here can do.
    @Test func aDefaultHighlightSetThatArrivesIsFoldedAndSent() async throws {
        let store = LampSyncLibraryPassInstallChecksTests.MemoryStore()
        let phone = Poll(try Client(sharing: store)), mac = Poll(try Client(sharing: store))
        let fresh = try Client(sharing: store)
        defer { phone.client.remove(); mac.client.remove(); fresh.remove() }
        func mark(_ client: Client, _ set: String?, _ offset: Int) async throws {
            try await client.library.saveVerseHighlight(
                translationID: "KJVs", reference: verse, startOffset: offset, endOffset: offset + 1, setID: set)
        }
        let reader = "personal-highlights:KJVs"
        try await at(now + 60_000) {
            _ = try await phone.client.library.saveHighlightSet(
                LampHighlightSet(id: "phone", name: "My KJV Highlights", translationID: "KJV"))
            try await phone.client.library.recordHighlightSetModuleID("kjv-highlights", forSet: "phone")
            try await mark(phone.client, "phone", 1)
            try await phone.sync()
        }
        try await at(now) {
            try await mark(mac.client, nil, 0)
            try await mac.sync()
            try #require(try await mac.client.library.highlightSets().count == 2)
            // The fold, then the phone's own keys, which the server still has.
            #expect(try await mac.passes() == 3)
        }
        #expect(try await mac.client.library.highlightSets().map(\.id) == [reader])
        _ = try await fresh.pass()
        let sent = try await fresh.library.verseHighlights(translationID: "KJVs", reference: verse).map(\.key)
        #expect(sent.filter { $0.setID == reader }.map(\.startOffset) == [0, 1])
        try await at(now + 61_000) {
            try await phone.sync()
            #expect(try await phone.passes() == 3)
            #expect(try await phone.client.library.highlightSets().map(\.id) == [reader])
            try await mac.sync()
            #expect(try await mac.passes() == 0)
        }
    }

    /// Under the name a set's file had before it could hold a colon, a
    /// deletion means nothing until the set itself is here.
    @Test func aDeletionUnderAFlattenedKeyIsDoneOnceItsSetIsHere() async throws {
        let home = try Client(), away = Poll(try Client(sharing: home.store))
        defer { home.remove(); away.client.remove() }
        let (key, bundlePath) = try await at(now) {
            let key = try await home.library.saveVerseHighlight(
                translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 1, setID: nil).key
            _ = try await home.pass()
            return (key.ledgerKey, LampSyncFolderLayout.bundlePath)
        }
        var bundle = try LampSyncSettingsBundle.decode(#require(home.store.body(at: bundlePath)))
        var ledger = try #require(LampSyncBundleLedgers.personalDeletions(in: bundle))
        let flattened = key.replacingOccurrences(of: "personal-highlights:KJVs", with: "personal-highlights-KJVs")
        try #require(flattened != key)
        ledger.set(.init(presentSince: nil, deletedAt: now + 1_000), kind: .highlight, key: flattened)
        bundle.personalDeletions = try ledger.encoded()
        _ = try await home.store.write(bundle.encoded(), to: bundlePath, condition: .unconditional)
        try await at(now + 2_000) {
            try await away.sync()
            try #require(try await away.client.library.highlightSets().count == 1)
            #expect(try await away.passes() == 2)
        }
        #expect(try await away.client.library.verseHighlights(translationID: "KJVs", reference: verse).isEmpty)
    }

    // MARK: - What a file brings in

    enum Ledger: CaseIterable, Sendable { case absent, held }

    /// The files of a backup are made for sync, and only its ledger says when
    /// anything in it was saved.
    @Test(arguments: Ledger.allCases, Collection.allCases)
    private func aRestoreCountsWhereItBringsSomethingIn(ledger: Ledger, collection: Collection) async throws {
        let home = try Client(), away = try Client()
        defer { home.remove(); away.remove() }
        let folder = home.root.appendingPathComponent("backup")
        try await at(now) {
            _ = try await home.holding(collection)
            try await home.library.exportPortableBackup(to: folder)
        }
        let file = try #require(try LampPortableBackupFolder(directory: folder, fileManager: .default).ledger)
        if ledger == .absent {
            try FileManager.default.removeItem(at: file)
        } else {
            try await away.library.mergePersonalDeletionLedger(.decode(Data(contentsOf: file)))
        }
        // The module's own record is no news here.
        for module in try await home.library.editableModules() {
            try await away.library.createEditableModule(
                kind: module.kind, name: module.name, id: module.id, renamedAt: module.renamedAt)
        }
        let before = try await away.library.personalChangeStamp()
        try await away.library.restorePortableBackup(from: folder)
        let restored = try await away.library.personalChangeStamp()
        #expect(restored != before)
        let found: Bool = switch collection {
        case .notes, .notesModule: try await !away.library.verseNotes(
            bookNumber: 1, chapterNumber: 1, moduleID: collection == .notes ? LampPersonalModule.notes.id : "study"
        ).isEmpty
        case .highlights: try await !away.library.verseHighlights(translationID: "KJVs", reference: 19_001_001).isEmpty
        case .writing: try await away.library.personalDevotional(id: "advent") != nil
        case .writingModule: try await away.library.heldWriting(id: "advent") != nil
        }
        #expect(found)
        try await away.library.restorePortableBackup(from: folder)
        #expect(try await away.library.personalChangeStamp() == restored, "nothing was left to bring in")
    }

    /// A client moving its own store in, module by module, into one it has
    /// already made.
    @Test func aConversionCounts() async throws {
        let home = try Client(), away = try Client()
        defer { home.remove(); away.remove() }
        let device = try await at(now) { try await home.holding(.notesModule) }
        let file = home.root.appendingPathComponent("study.lamp")
        try #require(home.store.body(at: device.path)).write(to: file)
        try await away.library.importEditableModule(from: file, forSync: true, firstConversion: true)
        // As it is made before its items come, with the same record.
        try await database(away).write { try $0.execute(sql: "DELETE FROM personal_notes") }
        let before = try await away.library.personalChangeStamp()
        try await away.library.importEditableModule(from: file, forSync: true, firstConversion: true)
        #expect(try await away.library.personalChangeStamp() != before)
    }
}
