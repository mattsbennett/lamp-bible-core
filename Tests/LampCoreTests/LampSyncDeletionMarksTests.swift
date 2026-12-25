import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// What is kept beside the deletion ledger, and which servers a deletion is
/// judged to belong to by it. `LampSyncLedgerTurnTests` has what a pass does
/// with the answer.
@MainActor
struct LampSyncDeletionMarksTests {
    private typealias Marks = LampSyncDeletionMarks
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Refusing = LampSyncServersMetTests.Refusing

    private let second = LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!)
    private let notes = "Notes/notes.lamp"

    private func database(_ client: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
    }

    private func key(_ verse: Int, in module: String = LampPersonalModule.notes.id) -> String {
        LampLibrary.noteID(moduleID: module, reference: verse)
    }

    /// Both tables, as they are.
    private func kept(_ client: Client) async throws -> [String] {
        try await database(client).read { db in
            try String.fetchAll(db, sql: """
                SELECT kind || ' ' || item_key || ' ' || COALESCE(last_met, '-') FROM sync_deletion_marks
                UNION ALL SELECT 'aside ' || kind || ' ' || item_key || ' ' || COALESCE(last_met, '-')
                FROM sync_deletions_set_aside ORDER BY 1
                """)
        }
    }

    private func origin(_ client: Client, _ kind: LampPersonalItemKind, _ key: String) async throws -> Marks.Origin? {
        try await database(client).read { try Marks.origin($0, kind, key) }
    }

    /// Whether this device's own deletion belongs to the server, read as the
    /// library holds it, in force or set aside.
    private func belongs(
        _ client: Client, _ kind: LampPersonalItemKind, _ key: String, at source: String,
        setPaths: [LampExactID: String] = [:]
    ) async throws -> Bool {
        let server = try #require(try await client.library.syncServersMet().server(source: source, account: nil))
        let module = try await database(client).read { try LampAbsentWritings.module(of: key, $0) }
        let aside = try await database(client).read {
            try Row.fetchOne($0, sql: """
                SELECT last_met FROM sync_deletions_set_aside WHERE kind = ? AND item_key = ? AND server = 0
                """, arguments: [kind.rawValue, key])
        }
        let lastMet: Int64?
        switch (aside, try await origin(client, kind, key)) {
        case (let row?, nil): lastMet = row["last_met"]
        case (nil, .own(let own)): lastMet = own
        default: throw LampLibraryError.moduleNotFound(key)
        }
        let path = Marks.collection(of: kind, key, writingModule: module, setPaths: setPaths)
        return LampSyncServersMet.belongs(
            lastMet: lastMet, to: server.number(ofDeletion: kind, inCollection: path)
        )
    }

    private func note(_ client: Client, _ verses: Int..., in module: String = LampPersonalModule.notes.id) async throws {
        for verse in verses {
            _ = try await client.library.setPersonalVerseNote(reference: verse, moduleID: module, content: "Words")
        }
    }

    private func write(_ client: Client, _ id: String, in module: String = LampPersonalModule.writing.id) async throws {
        _ = try await client.library.savePersonalDevotional(LampDevotional(
            id: id, moduleID: module, moduleName: "Writing", title: id, content: "Words", isEditable: true
        ))
    }

    private func deleteWriting(_ client: Client, _ id: String, in module: String? = nil) async throws {
        if let module {
            _ = try await client.library.deleteEditableModuleWriting(moduleID: module, id: id)
        } else {
            _ = try await client.library.deletePersonalDevotional(id: id)
        }
    }

    private func writingModule(_ client: Client, _ id: String) async throws -> String {
        try await client.library.createEditableModule(kind: .devotional, name: id, id: id, renamedAt: 1_000)
        return try LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: id)
    }

    // MARK: - When a number is given

    /// The server never had this device's copy of the note.
    @Test func aDeletionWhileItsCollectionIsApartIsNeverThatServers() async throws {
        let client = try Client()
        defer { client.remove() }
        try await note(client, 1_001_001, 1_001_002)
        try await write(client, "w")
        _ = try await client.pass()
        let store = Refusing()
        store.refuse([.module(.notes)])
        _ = try await client.pass(secondStore: store)
        #expect(try await kept(client).isEmpty)
        try await client.library.deleteVerseNote(id: key(1_001_001))
        try await deleteWriting(client, "w")
        #expect(try await !belongs(client, .note, key(1_001_001), at: second))

        store.refuse([])
        _ = try await client.pass(secondStore: store)
        let met = try #require(try await client.library.syncServersMet().server(source: second, account: nil))
        try #require(met.collections.contains { $0.path == notes && $0.number != nil })
        #expect(try await !belongs(client, .note, key(1_001_001), at: second))
        #expect(try await belongs(client, .note, key(1_001_001), at: client.source))
        // Nothing was apart where this one was.
        #expect(try await belongs(client, .devotional, "w", at: second))
        #expect(try await belongs(client, .devotional, "w", at: client.source))
        // The server has the rest of the notes now.
        try await client.library.deleteVerseNote(id: key(1_001_002))
        #expect(try await belongs(client, .note, key(1_001_002), at: second))
    }

    @Test func aServerMetLaterOwnsNoDeletionBeforeIt() async throws {
        let client = try Client()
        defer { client.remove() }
        try await note(client, 1_001_001, 1_001_002)
        try await client.library.deleteVerseNote(id: key(1_001_001))
        _ = try await client.pass()
        #expect(try await !belongs(client, .note, key(1_001_001), at: client.source))
        try await client.library.deleteVerseNote(id: key(1_001_002))
        _ = try await client.pass(secondStore: Refusing())
        #expect(try await belongs(client, .note, key(1_001_002), at: client.source))
        #expect(try await !belongs(client, .note, key(1_001_002), at: second))
        #expect(try await kept(client) == ["aside note \(key(1_001_001)) 0", "aside note \(key(1_001_002)) 1"])
        // The first number written is the one it keeps.
        try await client.library.meetServer(source: "third", account: nil)
        #expect(try await kept(client) == ["aside note \(key(1_001_001)) 0", "aside note \(key(1_001_002)) 1"])
    }

    /// Most people have one server and nothing apart there.
    @Test func oneServerWithNothingApartWritesNothing() async throws {
        let client = try Client()
        defer { client.remove() }
        try await note(client, 1_001_001, 1_001_002, 1_001_003)
        _ = try await client.pass()
        // As a library from before the list: the file records name the server.
        try await database(client).write { try $0.execute(sql: "DELETE FROM sync_servers_met") }
        for verse in [1_001_001, 1_001_002, 1_001_003] {
            try await client.library.deleteVerseNote(id: key(verse))
            for _ in 1...2 {
                _ = try await client.pass()
                #expect(client.lastOutcome?.failures == [])
            }
            #expect(try await belongs(client, .note, key(verse), at: client.source))
        }
        #expect(try await kept(client).isEmpty)
    }

    /// Both are taken to have had every deletion so far, as they had until now.
    @Test func whatAnEarlierLibraryDeletedStaysEveryServersItSyncedWith() async throws {
        let client = try Client()
        defer { client.remove() }
        try await note(client, 1_001_001, 1_001_002)
        try await client.library.deleteVerseNote(id: key(1_001_001))
        var records = LampSyncFileRecords()
        for source in [client.source, second] {
            records.recordInstall("Notes/study.lamp", in: source, revision: "1", digest: "d")
        }
        try records.save(toLibraryAt: client.library.rootURL)
        _ = try await client.pass()
        #expect(try await client.library.syncServersMet().servers.map(\.source).count == 2)
        #expect(try await belongs(client, .note, key(1_001_001), at: client.source))
        #expect(try await belongs(client, .note, key(1_001_001), at: second))
        #expect(try await kept(client).isEmpty)
    }

    /// An older build's deletion says nothing of the mark on the one before.
    @Test func aMarkCountsOnlyForTheDeletionItWasPutOn() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await note(client, 1_001_001)
        try await library.deleteVerseNote(id: key(1_001_001))
        try await library.meetServer(source: "a", account: nil)
        #expect(try await origin(client, .note, key(1_001_001)) == .own(lastMet: 0))
        try await note(client, 1_001_001)
        let note = key(1_001_001)
        try await database(client).write {
            try LampPersonalLedgerStore.recordDeletion($0, .note, note, at: 4_000_000_000_000)
            try $0.execute(sql: "DELETE FROM personal_notes")
        }
        #expect(try await origin(client, .note, key(1_001_001)) == .own(lastMet: nil))
        #expect(try await belongs(client, .note, key(1_001_001), at: "a"))
        try await library.meetServer(source: "b", account: nil)
        #expect(try await belongs(client, .note, key(1_001_001), at: "a"))
        #expect(try await !belongs(client, .note, key(1_001_001), at: "b"))
    }

    @Test func whatIsSetAsideIsNumberedAndWhatWasHeardIsNot() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await library.meetServer(source: "a", account: nil)
        try await note(client, 1_001_001)
        try await library.deleteVerseNote(id: key(1_001_001))
        try await database(client).write {
            try $0.execute(sql: """
                INSERT INTO sync_deletion_marks (kind, item_key, deleted_at)
                SELECT kind, item_key, deleted_at FROM personal_sync_ledger;
                INSERT INTO sync_deletions_set_aside (kind, item_key, deleted_at, last_met)
                VALUES ('note', 'x:1', 5, NULL), ('note', 'x:2', 5, 0)
                """)
        }
        try await library.meetServer(source: "b", account: nil)
        #expect(try await origin(client, .note, key(1_001_001)) == .heard)
        #expect(try await kept(client) == ["aside note x:1 1", "aside note x:2 0", "note \(key(1_001_001)) -"])
        #expect(try await origin(client, .note, "x:1") == nil)
    }

    // MARK: - The collection it was in

    @Test func aWritingIsJudgedByTheModuleItWasIn() async throws {
        let client = try Client()
        defer { client.remove() }
        let study = try await writingModule(client, "study")
        for id in ["early", "late"] { try await write(client, id, in: "study") }
        try await write(client, "mine")
        try await client.library.meetServer(source: "a", account: nil, apart: [study])
        try await deleteWriting(client, "early", in: "study")
        try await deleteWriting(client, "mine")
        #expect(try await !belongs(client, .devotional, "early", at: "a"))
        try await client.library.meetServer(source: "a", account: nil, agreed: [study])
        try await deleteWriting(client, "late", in: "study")
        #expect(try await !belongs(client, .devotional, "early", at: "a"))
        #expect(try await belongs(client, .devotional, "mine", at: "a"))
        #expect(try await belongs(client, .devotional, "late", at: "a"))
    }

    /// Its row can have gone before anything noted the module.
    @Test func aWritingOfNoKnownModuleIsNobodysWhileOneIsApart() async throws {
        let client = try Client()
        defer { client.remove() }
        let study = try await writingModule(client, "study")
        for id in ["early", "late"] { try await write(client, id) }
        try await client.library.meetServer(source: "whole", account: nil, apart: [notes])
        try await client.library.meetServer(source: "a", account: nil, apart: [study])
        func forgetModules() async throws {
            try await database(client).write { try $0.execute(sql: "UPDATE absent_writings SET module_id = NULL") }
        }
        try await deleteWriting(client, "early")
        try await forgetModules()
        #expect(try await !belongs(client, .devotional, "early", at: "a"))
        // The notes apart at this one have nothing to do with it.
        #expect(try await belongs(client, .devotional, "early", at: "whole"))
        try await client.library.meetServer(source: "a", account: nil, agreed: [study])
        try await deleteWriting(client, "late")
        try await forgetModules()
        #expect(try await !belongs(client, .devotional, "early", at: "a"))
        #expect(try await belongs(client, .devotional, "late", at: "a"))
    }

    @Test(arguments: [true, false])
    func aWritingStoredAgainElsewhereIsJudgedByItsLastModule(firstIsApart: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        let one = try await writingModule(client, "one"), two = try await writingModule(client, "two")
        try await client.library.meetServer(source: "a", account: nil, apart: [firstIsApart ? one : two])
        for module in ["one", "two"] {
            try await write(client, "w", in: module)
            try await deleteWriting(client, "w", in: module)
        }
        #expect(try await belongs(client, .devotional, "w", at: "a") == firstIsApart)
    }

    @Test func eachKindNamesItsCollection() {
        let paths = [LampExactID("set"): "Highlights/psalms.lamp"]
        func path(_ kind: LampPersonalItemKind, _ key: String, module: String? = nil) -> String? {
            Marks.collection(of: kind, key, writingModule: module, setPaths: paths)
        }
        #expect(path(.note, key(1_001_001)) == notes)
        #expect(path(.note, key(1_001_001, in: "a:b")) == (try? LampSyncFolderLayout.modulePath(kind: .notes, moduleID: "a:b")))
        #expect(path(.note, key(1_001_001, in: "study")) == "Notes/study.lamp")
        #expect(path(.note, "study") == nil)
        #expect(path(.highlightSet, "set") == "Highlights/psalms.lamp")
        #expect(path(.highlight, LampPersonalDeletionLedger.highlightKey(
            setID: "set", reference: 1, start: 0, end: 1, style: 0, color: nil
        )) == "Highlights/psalms.lamp")
        #expect(path(.highlightTheme, LampPersonalDeletionLedger.highlightThemeKey(setID: "set", color: "F", style: 0))
            == "Highlights/psalms.lamp")
        #expect(path(.highlightSet, "other") == nil)
        #expect(path(.devotional, "w") == nil)
        for (module, collection) in [
            (LampPersonalModule.writing.id, LampSyncLocalDeletion.writingCollectionID), ("study", "study"),
        ] {
            #expect(path(.devotional, "w", module: module)
                == (try? LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: collection)))
        }
    }

    // MARK: - A client's own store

    private func ledger(_ verse: Int, deletedAt: Int64 = 1_700_000_000_000) -> LampPersonalDeletionLedger {
        var ledger = LampPersonalDeletionLedger()
        ledger.set(.init(presentSince: nil, deletedAt: deletedAt), kind: .note, key: key(verse))
        return ledger
    }

    @Test func theOldStoresDeletionsFollowTheLastWordAboutIt() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        let old = key(1_001_001)
        try await library.mergePersonalDeletionLedger(ledger(1_001_001), lastSyncedAt: "a")
        #expect(try await belongs(client, .note, old, at: "a"))
        try await library.mergePersonalDeletionLedger(ledger(1_001_001), lastSyncedAt: nil)
        #expect(try await !belongs(client, .note, old, at: "a"))
        try await library.mergePersonalDeletionLedger(ledger(1_001_001), lastSyncedAt: "a")
        #expect(try await belongs(client, .note, old, at: "a"))
        try await library.mergePersonalDeletionLedger(ledger(1_001_001), lastSyncedAt: "b")
        #expect(try await belongs(client, .note, old, at: "b"))
        #expect(try await kept(client).isEmpty)
        // A server met since never had that store's copies.
        try await library.meetServer(source: "c", account: nil)
        try await library.mergePersonalDeletionLedger(ledger(1_001_001), lastSyncedAt: "b")
        #expect(try await belongs(client, .note, old, at: "b"))
        #expect(try await !belongs(client, .note, old, at: "c"))
    }

    /// The client speaks for its own deletions, not for this library's.
    @Test func aLaterDeletionOfThisLibrarysOwnKeepsItsNumber() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await library.meetServer(source: "a", account: nil)
        try await note(client, 1_001_001)
        try await library.deleteVerseNote(id: key(1_001_001))
        try await library.mergePersonalDeletionLedger(ledger(1_001_001), lastSyncedAt: "b")
        #expect(try await belongs(client, .note, key(1_001_001), at: "a"))
        #expect(try await !belongs(client, .note, key(1_001_001), at: "b"))
        try await library.mergePersonalDeletionLedger(ledger(1_001_001), lastSyncedAt: nil)
        #expect(try await belongs(client, .note, key(1_001_001), at: "a"))
    }

    // MARK: - Beside the ledger

    @Test func aMarkFollowsItsDeletionToTheSetsRealName() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await library.saveVerseHighlight(translationID: "KJVs", reference: 1_001_001, startOffset: 0, endOffset: 7)
        func key(_ set: String, _ verse: Int) -> String {
            LampPersonalDeletionLedger.highlightKey(setID: set, reference: verse, start: 0, end: 7, style: 0, color: nil)
        }
        let old = "personal-highlights-KJVs", real = "personal-highlights:KJVs"
        let rows = [(key(old, 1), 5), (key(old, 2), 5), (key(real, 2), 9), (key(old, 3), 9), (key(real, 3), 5)]
        try await database(client).write { db in
            for (key, time) in rows {
                try LampPersonalLedgerStore.recordDeletion(db, .highlight, key, at: Int64(time))
            }
        }
        try await library.meetServer(source: "a", account: nil)
        // The real name's second deletion is made after that.
        let later = key(real, 2)
        try await database(client).write { try LampPersonalLedgerStore.recordDeletion($0, .highlight, later, at: 10) }
        try await library.mergePersonalDeletionLedger(.init())
        #expect(try await origin(client, .highlight, key(old, 1)) == nil)
        #expect(try await origin(client, .highlight, key(real, 1)) == .own(lastMet: 0))
        #expect(try await origin(client, .highlight, key(real, 2)) == .own(lastMet: nil))
        #expect(try await origin(client, .highlight, key(real, 3)) == .own(lastMet: 0))
        #expect(try await kept(client).allSatisfy { !$0.contains(old) })
    }

    @Test func erasingAKindsLedgerErasesWhatIsBesideIt() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        var ledger = LampPersonalDeletionLedger()
        for kind in LampPersonalItemKind.allCases {
            ledger.set(.init(presentSince: 1, deletedAt: 2), kind: kind, key: "gone")
        }
        try await library.mergePersonalDeletionLedger(ledger)
        try await library.meetServer(source: "a", account: nil)
        try await database(client).write {
            try $0.execute(sql: """
                INSERT INTO sync_deletions_set_aside (kind, item_key, deleted_at, last_met)
                SELECT kind, item_key, deleted_at, last_met FROM sync_deletion_marks
                """)
        }
        let every = LampPersonalItemKind.allCases.flatMap { ["\($0.rawValue) gone 0", "aside \($0.rawValue) gone 0"] }.sorted()
        #expect(try await kept(client) == every)
        try await library.erasePersonalData(kinds: Set(LampPersonalDataKind.allCases))
        #expect(try await kept(client) == every)
        try await library.erasePersonalData(kinds: [.notes], includingLedger: true)
        #expect(try await kept(client) == every.filter { !$0.contains("note ") })
        try await library.erasePersonalData(kinds: [.highlights], includingLedger: true)
        #expect(try await kept(client) == ["aside devotional gone 0", "devotional gone 0"])
        try await library.erasePersonalData(kinds: [.writing], includingLedger: true)
        #expect(try await kept(client).isEmpty)
    }

    /// A server's deletion waits here with its item held, dated ahead of this
    /// device's clock. Then the person deletes the item too.
    @Test func whatIsDeletedByHandIsDeletedEverywhereThoughAServerSaidSoFirst() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library, now: Int64 = 1_800_000_000_000
        let mark = LampVerseHighlightKey(setID: "set", reference: 19_001_001, startOffset: 0, endOffset: 7)
        try await LampLibrary.$fixedMilliseconds.withValue(now) {
            try await note(client, 1_001_001)
            try await write(client, "w")
            _ = try await library.saveHighlightSet(LampHighlightSet(id: "set", name: "Set", translationID: "KJVs"))
            try await library.saveVerseHighlight(
                translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 7, setID: "set"
            )
            _ = try await client.pass()
        }
        let items: [(LampPersonalItemKind, String)] = [
            (.note, key(1_001_001)), (.devotional, "w"), (.highlight, mark.ledgerKey),
        ]
        var said = LampPersonalDeletionLedger()
        for (kind, key) in items { said.recordDeletion(kind, key, at: now + 60_000) }
        try await LampLibrary.$syncingAt.withValue(.init(source: second)) { try await library.takeDeletionLedger(said) }
        for (kind, key) in items { try #require(try await origin(client, kind, key) == .heard) }
        try await LampLibrary.$fixedMilliseconds.withValue(now + 10) {
            try await library.deleteVerseNote(id: key(1_001_001))
            _ = try await library.deletePersonalDevotional(id: "w")
            _ = try await library.deleteVerseHighlight(key: mark)
        }
        for (kind, key) in items { #expect(try await origin(client, kind, key) == .own(lastMet: nil)) }
        _ = try await client.pass()
        let bundle = try LampSyncSettingsBundle.decode(#require(client.store.body(at: LampSyncFolderLayout.bundlePath)))
        let sent = try #require(LampSyncBundleLedgers.personalDeletions(in: bundle))
        for (kind, key) in items { #expect(sent.isDeleted(kind, key, itemModified: nil)) }
    }
}
