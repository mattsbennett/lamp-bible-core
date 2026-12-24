import Foundation
import GRDB
@_spi(Testing) @testable import LampCore
import LampModuleKit
import Testing

/// A document the person saved after its writing was deleted on another
/// device brings the writing back, and nothing else does.
@MainActor
struct LampSyncDocumentSavePassTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore
    private let deletion: Int64 = 2_000_000_000_000
    private let draft = Data("Draft".utf8), edit = Data("Written later".utf8)
    private let path = try! LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")

    enum First: CaseIterable { case deleting, saving }

    /// Counts what each path is written, besides holding it.
    private final class CountingStore: MemoryStore, @unchecked Sendable {
        private let counts = NSLock()
        private var writes: [String] = []
        func takeWrites() -> [String] {
            counts.withLock { defer { writes = [] }; return writes.sorted() }
        }
        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            let revision = try await super.write(data, to: path, condition: condition)
            counts.withLock { writes.append(path) }
            return revision
        }
    }

    // MARK: - Two devices

    private func at<T>(_ time: Int64, _ body: () async throws -> T) async throws -> T {
        try await LampLibrary.$fixedMilliseconds.withValue(time, operation: body)
    }

    private func documents(_ client: Client) -> LampWritingDocumentStore {
        LampWritingDocumentStore(rootURL: client.documentsRoot)
    }

    private func reviews(_ client: Client) -> LampWritingReviewStore {
        LampWritingReviewStore(rootURL: client.library.rootURL)
    }

    private func database(_ client: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
    }

    private func person(_ client: Client, _ id: String = "w") -> LampDocumentSaver {
        .person(writingID: id, inLibraryAt: client.library.rootURL)
    }

    private func date(_ client: Client, _ name: String, _ time: Int64) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: Double(time) / 1_000)],
            ofItemAtPath: try documents(client).url(writingID: "w", name: name).path
        )
    }

    /// Written by nobody the ledger hears of, as an agent writes.
    private func write(_ client: Client, _ body: Data, replacing old: Data? = nil, at time: Int64) throws {
        try #require(try documents(client).write(body, writingID: "w", name: "outline.md", replacing: old))
        try date(client, "outline.md", time)
    }

    @discardableResult
    private func save(
        _ client: Client, _ body: Data, name: String = "outline.md", replacing old: Data? = nil, at time: Int64
    ) async throws -> LampDocumentSaveFate? {
        let outcome = try await at(time) {
            try documents(client).write(body, writingID: "w", name: name, replacing: old, savedBy: person(client))
        }
        try date(client, name, time)
        guard case .recorded(let fate) = outcome else { return nil }
        return fate
    }

    private func pass(_ clients: [Client], onTheMac: Bool = true, open: Set<String> = [], at time: Int64) async throws {
        for client in clients {
            _ = try await at(time) {
                try await client.pass(syncsWorkspaceFiles: onTheMac, syncsDecks: onTheMac,
                                      adoptsEditableModules: true, openWritings: { open })
            }
        }
    }

    private struct Held: Equatable {
        var row: String?
        var documents: [Data]
        var marks: Int
        static let nothing = Held(row: nil, documents: [], marks: 0)
    }

    private func held(_ client: Client) async throws -> Held {
        Held(row: try await client.library.heldWriting(id: "w")?.content,
             documents: try documents(client).documents(writingID: "w").map(\.data),
             marks: try reviews(client).review(writingID: "w", document: "outline.md").marks.count)
    }

    private func entry(_ client: Client) async throws -> LampPersonalDeletionLedger.Entry? {
        try await client.library.writingDeletion(id: "w")
    }

    private func writing(module: String = LampPersonalModule.writing.id) -> LampDevotional {
        LampDevotional(id: "w", moduleID: module, moduleName: "Writing", title: "Dawn", content: "Dawn")
    }

    /// `count` devices holding one writing with a marked document.
    private func withClients(
        _ count: Int = 2, onTheMac: Bool = true, module: String = LampPersonalModule.writing.id,
        store: MemoryStore = MemoryStore(), _ body: ([Client]) async throws -> Void
    ) async throws {
        var clients: [Client] = []
        defer { for client in clients { client.remove() } }
        for _ in 0..<count { clients.append(try Client(sharing: store)) }
        let a = clients[0]
        try await at(deletion - 10_000) {
            if module != LampPersonalModule.writing.id {
                _ = try await a.library.createEditableModule(kind: .devotional, name: "Study", id: module, renamedAt: 1_000)
            }
            _ = try await a.library.savePersonalDevotional(writing(module: module))
        }
        try write(a, draft, at: deletion - 10_000)
        let mark = LampWritingReview.Mark(
            pieces: [.init(text: "Draft", before: "", after: "", hint: 0)],
            markedAt: Date(timeIntervalSince1970: Double(deletion - 10_000) / 1_000), turnID: nil
        )
        _ = try reviews(a).save(LampWritingReview(writingID: "w", document: "outline.md", marks: [mark]))
        try await pass(clients, onTheMac: onTheMac, at: deletion - 9_000)
        // The first installs a module, the second makes it editable.
        if module != LampPersonalModule.writing.id { try await pass(clients, onTheMac: onTheMac, at: deletion - 8_000) }
        for client in clients {
            try #require(try await held(client) == Held(row: "Dawn", documents: [draft], marks: 1))
        }
        try await body(clients)
    }

    private func delete(_ client: Client, at time: Int64) async throws {
        try await at(time) { _ = try #require(try await client.library.deletePersonalDevotional(id: "w")) }
    }

    private func expectQuiet(_ clients: [Client], onTheMac: Bool = true, at time: Int64) async throws {
        for client in clients {
            let down = try await at(time) {
                try await client.pass(syncsWorkspaceFiles: onTheMac, syncsDecks: onTheMac,
                                      adoptsEditableModules: true, openWritings: { [] })
            }
            #expect(down.isEmpty)
            #expect(client.lastOutcome?.uploaded.isEmpty == true)
            #expect(client.lastOutcome?.deletedLocally.isEmpty == true)
        }
    }

    // MARK: - The rule

    @Test(arguments: First.allCases, [true, false])
    func aDocumentSavedAfterTheDeletionBringsTheWritingBack(_ first: First, onTheMac: Bool) async throws {
        let store = MemoryStore()
        try await withClients(onTheMac: onTheMac, store: store) { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            #expect(try await save(b, edit, replacing: draft, at: deletion + 5_000) == .kept)
            let order = first == .deleting ? [a, b, a, b] : [b, a, b, a]
            try await pass(order, onTheMac: onTheMac, at: deletion + 10_000)
            for client in [a, b] {
                #expect(try await held(client) == Held(row: "Dawn", documents: [edit], marks: 1))
                #expect(try await entry(client) == .init(presentSince: deletion + 5_000, deletedAt: deletion))
            }
            #expect(store.body(at: path) == edit)
            try await expectQuiet([a, b], onTheMac: onTheMac, at: deletion + 20_000)
            // An older build reads this as it reads a text save.
            let sent = try await b.library.personalDeletionLedger().encoded()
            let file = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
            #expect(Set(file.keys) == ["formatVersion", "items"])
            let item = try #require((file["items"] as? [String: [String: [String: Any]]])?["devotional"]?["w"])
            #expect(Set(item.keys) == ["presentSince", "deletedAt"])
        }
    }

    @Test(arguments: First.allCases)
    func aDocumentSavedBeforeTheDeletionGoesWithTheWriting(_ first: First) async throws {
        let store = MemoryStore()
        try await withClients(store: store) { clients in
            let (a, b) = (clients[0], clients[1])
            #expect(try await save(b, edit, replacing: draft, at: deletion - 5_000) == .kept)
            try await delete(a, at: deletion)
            try await pass(first == .deleting ? [a, b, a, b] : [b, a, b, a], at: deletion + 10_000)
            for client in [a, b] { #expect(try await held(client) == .nothing) }
            #expect(store.body(at: path) == nil)
        }
    }

    @Test func aWritingDeletedAgainStaysDeleted() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            try await save(b, edit, replacing: draft, at: deletion + 5_000)
            try await pass([a, b, a, b], at: deletion + 10_000)
            try #require(try await held(a).row == "Dawn")
            try await delete(a, at: deletion + 20_000)
            try await pass([b, a, b, a], at: deletion + 30_000)
            for client in clients { #expect(try await held(client) == .nothing) }
        }
    }

    @Test(arguments: [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]])
    func twoSaversAgreeInEveryOrder(_ order: [Int]) async throws {
        try await withClients(3) { clients in
            try await delete(clients[0], at: deletion)
            try await save(clients[1], edit, replacing: draft, at: deletion + 5_000)
            try await save(clients[2], edit, name: "notes.md", at: deletion + 6_000)
            for turn in 0..<3 { try await pass(order.map { clients[$0] }, at: deletion + 10_000 + Int64(turn)) }
            for client in clients {
                let found = try await held(client)
                #expect(found.row == "Dawn")
                #expect(found.documents == [edit, edit])
                #expect(try await entry(client) == .init(presentSince: deletion + 6_000, deletedAt: deletion))
            }
        }
    }

    // MARK: - What isn't the person's save

    @Test func onlyThePersonsSaveIsRecorded() async throws {
        try await withClients { clients in
            let b = clients[1]
            let store = documents(b)
            let before = try await entry(b)
            func changed(_ source: LampDocumentPublication.Source) async throws {
                let name = "\(source).md"
                let url = try store.url(writingID: "w", name: name)
                let itsPath = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: name)
                // Exhaustive, so a new source has to say here what it does.
                switch source {
                case .localSave:
                    #expect(try store.write(edit, writingID: "w", name: name, replacing: nil))
                    #expect(try store.write(draft, writingID: "w", name: name, replacing: edit))
                case .download:
                    _ = try store.takeInDocument(
                        downloaded: edit, path: itsPath, agreedDigest: nil, localDevice: "B"
                    )
                case .keptCopy:
                    #expect(try store.write(draft, writingID: "w", name: name, replacing: nil))
                    let taken = try store.takeInDocument(
                        downloaded: edit, path: itsPath, agreedDigest: nil, localDevice: "B"
                    )
                    #expect(taken.copy != nil)
                case .remoteRemoval:
                    #expect(try store.write(draft, writingID: "w", name: name, replacing: nil))
                    _ = try store.removeDocument(path: itsPath, agreedDigest: nil, localDevice: "B")
                case .creation:
                    _ = try LampWorkspaceTextFileStore.createMarkdownDocument(
                        named: name, in: store.folderURL(writingID: "w"), initialContents: "An agent's"
                    )
                case .trash, .localRemoval:
                    #expect(try store.write(draft, writingID: "w", name: name, replacing: nil))
                    try store.remove(writingID: "w", name: name)
                case .imported:
                    try LampWritingDocumentStore.placeExclusively(edit, at: url, source: .imported) {
                        try edit.write(to: url, options: .withoutOverwriting)
                    }
                }
            }
            for source: LampDocumentPublication.Source in [
                .download, .keptCopy, .remoteRemoval, .localSave, .creation, .trash, .localRemoval, .imported,
            ] {
                try await at(deletion + 5_000) { try await changed(source) }
                #expect(try await entry(b) == before, "\(source)")
            }
            try date(b, "outline.md", deletion + 5_000)
            #expect(try await entry(b) == before)
        }
    }

    @Test func anUnchangedOrRefusedSaveRecordsNothing() async throws {
        try await withClients { clients in
            let b = clients[1]
            let before = try await entry(b)
            let folder = documents(b).folderURL(writingID: "w")
            let outline = folder.appendingPathComponent("outline.md")
            try await at(deletion + 5_000) {
                guard case .nothingToRecord? = try documents(b).write(
                    draft, writingID: "w", name: "outline.md", replacing: draft, savedBy: person(b)
                ) else { Issue.record("the same bytes are no save"); return }
                #expect(try documents(b).write(
                    edit, writingID: "w", name: "outline.md", replacing: edit, savedBy: person(b)) == nil)
                let same = try await LampWorkspaceTextFileStore.writeOpened(
                    "Draft", to: outline, in: folder, expecting: .force, savedBy: person(b))
                guard case .nothingToRecord = same.outcome else { Issue.record("already current"); return }
                let refused = try await LampWorkspaceTextFileStore.writeOpened(
                    "Mine", to: outline, in: folder, expecting: .text("Other"), savedBy: person(b))
                #expect(refused.result == .changed("Draft"))
                #expect(throws: (any Error).self) {
                    try LampWorkspaceTextFileStore.createMarkdownDocument(
                        named: "Outline.md", in: folder, initialContents: "Mine", savedBy: person(b))
                }
            }
            #expect(try await entry(b) == before)
        }
    }

    @Test func eachOfThePersonsWritersRecordsItsSave() async throws {
        try await withClients { clients in
            let b = clients[1]
            let folder = documents(b).folderURL(writingID: "w")
            try await save(b, edit, replacing: draft, at: deletion + 1)
            #expect(try await entry(b)?.presentSince == deletion + 1)
            try await at(deletion + 2) {
                _ = try await LampWorkspaceTextFileStore.writeOpened(
                    "Again", to: folder.appendingPathComponent("outline.md"), in: folder,
                    expecting: .text("Written later"), savedBy: person(b))
            }
            #expect(try await entry(b)?.presentSince == deletion + 2)
            try await at(deletion + 3) {
                _ = try await LampWorkspaceTextFileStore.writeOpened(
                    "Made again", to: folder.appendingPathComponent("plan.md"), in: folder,
                    expecting: .absent, savedBy: person(b))
            }
            #expect(try await entry(b)?.presentSince == deletion + 3)
            try await at(deletion + 4) {
                _ = try LampWorkspaceTextFileStore.createMarkdownDocument(
                    named: "recovered", in: folder, initialContents: "Recovered", savedBy: person(b))
            }
            #expect(try await entry(b)?.presentSince == deletion + 4)
        }
    }

    // MARK: - Between the record and the bytes

    @Test func theSaveIsRecordedBeforeTheBytesLand() async throws {
        try await withClients { clients in
            let b = clients[1]
            let url = try documents(b).url(writingID: "w", name: "outline.md")
            let database = try database(b)
            let seen = Seen()
            let (saver, draft, time) = (person(b), draft, deletion + 5_000)
            try await LampDocumentSaver.$betweenRecordAndWrite.withValue({
                let presence = try? database.read { try LampPersonalLedgerStore.entry($0, .devotional, "w")?.presentSince }
                seen.set(presence == time && (try? Data(contentsOf: url)) == draft)
            }) {
                try await at(time) {
                    _ = try documents(b).write(edit, writingID: "w", name: "outline.md", replacing: draft, savedBy: saver)
                }
            }
            #expect(seen.value == true)
        }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Bool?
        var value: Bool? { lock.withLock { stored } }
        func set(_ value: Bool) { lock.withLock { stored = value } }
    }

    @Test func aDeletionElsewhereBetweenTheRecordAndTheBytesTakesNothing() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            try await pass([a], at: deletion + 1_000)
            let file = try documents(b).url(writingID: "w", name: "outline.md")
            guard case .recorded(.kept) = person(b).record(file, at: deletion + 5_000) else {
                Issue.record("the row is held"); return
            }
            try await pass([b], at: deletion + 6_000)
            #expect(try await held(b) == Held(row: "Dawn", documents: [draft], marks: 1))
            try write(b, edit, replacing: draft, at: deletion + 5_000)
            try await pass([a, b, a], at: deletion + 10_000)
            for client in clients {
                #expect(try await held(client) == Held(row: "Dawn", documents: [edit], marks: 1))
            }
        }
    }

    /// The later deletion wins, and the save is told so. The file that lands
    /// after it is an ordinary leftover: the next pass here sweeps it, and
    /// sends it nowhere.
    @Test func aDeletionHereBetweenTheRecordAndTheBytesWins() async throws {
        let store = MemoryStore()
        try await withClients(store: store) { clients in
            let (a, b) = (clients[0], clients[1])
            let outcome = try await save(edit, name: "later.md", in: b, at: deletion - 1) {
                #expect(try await entry(b)?.presentSince == deletion - 1)
                try await delete(b, at: deletion)
            }
            guard case .recorded(.deletedHere)? = outcome else { Issue.record("deleted since"); return }
            try await pass([b, a, b, a], at: deletion + 10_000)
            for client in clients { #expect(try await held(client) == .nothing) }
            #expect(store.body(at: path) == nil)
            // A view that outlived the deletion saves again.
            #expect(try await save(b, edit, at: deletion + 20_000) == .deletedHere)
            try await pass([b, a, b, a], at: deletion + 30_000)
            for client in clients { #expect(try await held(client) == .nothing) }
        }
    }

    @Test func aSaveDuringTheApplyIsReadByIt() async throws {
        try await withClients { clients in
            let b = clients[1]
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(deletedAt: deletion), kind: .devotional, key: "w")
            try await b.library.mergePersonalDeletionLedger(ledger)
            let (saver, time) = (person(b), deletion + 1)
            let file = try documents(b).url(writingID: "w", name: "outline.md")
            try await LampLibrary.$beforeApplyingDeletions.withValue({ _ = saver.record(file, at: time) }) {
                try await b.library.applyPersonalDeletionLedger()
            }
            #expect(try await held(b).row == "Dawn")
        }
    }

    /// A row with no record of its save counts as present to the end of the
    /// second it is stored as. A save early in that second says no less.
    @Test(arguments: [true, false])
    func aSaveNeverMakesItsOwnWritingDeleted(waited: Bool) async throws {
        try await withClients(1) { clients in
            let (b, start) = (clients[0], deletion - 10_000)
            let database = try database(b)
            try await database.write { db in
                try db.execute(sql: "DELETE FROM personal_sync_ledger")
                guard waited else { return }
                try db.execute(sql: "CREATE TABLE kept_row AS SELECT * FROM personal_devotionals")
                try LampAbsentWritings.note(db, removing: "w", deletedHere: false)
                try db.execute(sql: "DELETE FROM personal_devotionals")
            }
            #expect(try await save(b, edit, replacing: draft, at: start + 200) == (waited ? .awaitsItsWriting : .kept))
            if waited {
                try await database.write { try $0.execute(sql: "INSERT INTO personal_devotionals SELECT * FROM kept_row") }
            }
            for (time, stays) in [(start + 500, true), (start + 1_000, false)] {
                var ledger = LampPersonalDeletionLedger()
                ledger.set(.init(deletedAt: time), kind: .devotional, key: "w")
                try await b.library.mergePersonalDeletionLedger(ledger)
                try await b.library.applyPersonalDeletionLedger()
                #expect(try await held(b).row == (stays ? "Dawn" : nil))
            }
        }
    }

    /// The copy handed back is the one stored, whole seconds and all.
    @Test func aWritingPutBackIsAnsweredAsStored() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            let text = try #require(try await b.library.heldWriting(id: "w"))
            let revision = try #require(text.lastModified)
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            let back = try await at(deletion + 5_500) { try await b.library.putBackWriting(text, heldAt: revision) }
            let stored = try #require(try await b.library.heldWriting(id: "w"))
            #expect(back == .saved(stored))
        }
    }

    enum Restored: CaseIterable { case byItsEditor, asAnUndoRestoresIt }

    /// Present from the moment it was saved, not to the end of that second:
    /// a deletion elsewhere in between is a real one.
    @Test(arguments: Restored.allCases)
    func aWritingPutBackAfterASaveIsPresentFromItsOwnTime(_ how: Restored) async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            let text = try #require(try await b.library.heldWriting(id: "w"))
            let revision = try #require(text.lastModified)
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            #expect(try await save(b, edit, replacing: draft, at: deletion + 5_200) == .awaitsItsWriting)
            try await at(deletion + 5_300) {
                switch how {
                case .byItsEditor: _ = try await b.library.putBackWriting(text, heldAt: revision)
                case .asAnUndoRestoresIt:
                    let copy = LampDevotional(
                        id: "w", moduleID: text.moduleID, moduleName: text.moduleName, title: "Dawn", content: "Dawn",
                        lastModified: Date(timeIntervalSince1970: Double(deletion / 1_000 + 5)))
                    _ = try await b.library.savePersonalDevotional(copy, preserveLastModified: true, onlyOver: nil)
                }
            }
            try #require(try await held(b).row == "Dawn")
            #expect(try await entry(b) == .init(presentSince: deletion + 5_300, deletedAt: deletion))
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(deletedAt: deletion + 5_500), kind: .devotional, key: "w")
            try await b.library.mergePersonalDeletionLedger(ledger)
            try await b.library.applyPersonalDeletionLedger()
            #expect(try await held(b).row == nil)
        }
    }

    // MARK: - A library that can't be told

    @Test(arguments: [true, false])
    func theWordsAreWrittenWhetherOrNotTheSaveCanBeRecorded(freed: Bool) async throws {
        try await withClients { clients in
            let b = clients[1]
            // Another connection's write, holding the file.
            var configuration = Configuration()
            configuration.allowsUnsafeTransactions = true
            let busy = try DatabaseQueue(
                path: LampLibrary.userDatabaseURL(inLibraryAt: b.library.rootURL).path, configuration: configuration)
            try await busy.writeWithoutTransaction { try $0.execute(sql: "BEGIN IMMEDIATE") }
            let release: @Sendable () -> Void = {
                try? busy.writeWithoutTransaction { try $0.execute(sql: "ROLLBACK") }
            }
            let time = deletion + 5_000
            let saver = LampDocumentSaver.person(writingID: "w", inLibraryAt: b.library.rootURL, waitingUpTo: 0)
            let outcome = try await LampDocumentSaver.$betweenRecordAndWrite.withValue(freed ? release : nil) {
                try await at(time) {
                    try documents(b).write(edit, writingID: "w", name: "outline.md", replacing: draft, savedBy: saver)
                }
            }
            #expect(try documents(b).documents(writingID: "w").map(\.data) == [edit])
            if freed {
                guard case .recorded(.kept)? = outcome else { Issue.record("tried once more"); return }
            } else {
                guard case .notRecorded(let unrecorded)? = outcome else { Issue.record("said so"); return }
                release()
                // Dated by the save, however late the library hears of it.
                guard case .recorded(.kept) = unrecorded.retry() else { Issue.record("recorded late"); return }
            }
            #expect(try await entry(b)?.presentSince == time)
        }
    }

    // MARK: - The row has gone

    @Test(arguments: [true, false])
    func aSaveBesideARowThatHasGoneKeepsItsFilesUntilTheTextReturns(onTheMac: Bool) async throws {
        try await withClients(onTheMac: onTheMac) { clients in
            let (a, b) = (clients[0], clients[1])
            let revision = try #require(try await b.library.heldWriting(id: "w")?.lastModified)
            let text = try #require(try await b.library.heldWriting(id: "w"))
            var deck = LampPresentationDeck(title: "Dawn", slides: [
                .init(layout: .scripture, blocks: [.init(kind: .title, text: "Dawn")]),
            ])
            deck.source = .init(kind: .writing, id: "w")
            let decks = LampPresentationDeckStore(rootURL: b.library.rootURL)
            let deckURL = try decks.save(deck)
            // Before the real clock too, which is as late as the sweep dates.
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: deckURL.path
            )
            try await delete(a, at: deletion)
            // Open on B as the deletion arrives.
            try await pass([a, b], onTheMac: onTheMac, open: ["w"], at: deletion + 1_000)
            try #require(try await held(b).row == nil)
            #expect(try await save(b, edit, replacing: draft, at: deletion + 5_000) == .awaitsItsWriting)
            // The app died. No editor is open for any later pass.
            for turn in 0..<3 {
                try await pass([b, a], onTheMac: onTheMac, at: deletion + 10_000 + Int64(turn))
                #expect(try await held(b) == Held(row: nil, documents: [edit], marks: 1))
                #expect(FileManager.default.fileExists(atPath: deckURL.path))
            }
            #expect(try await held(a) == .nothing)
            // As the Mac sweeps decks outside a pass.
            #expect(try LampPresentationDeckSync.removeDecksOfDeletedWritings(
                heldWritingIDs: [], deletedWritings: try await b.library.personalDeletionLedger(),
                in: b.library.rootURL, afterRemovingDecks: {}).isEmpty)
            #expect(FileManager.default.fileExists(atPath: deckURL.path))
            try await at(deletion + 11_000) {
                guard case .saved = try await b.library.putBackWriting(text, heldAt: revision) else {
                    Issue.record("the text goes back"); return
                }
            }
            try await pass([b, a, b, a], onTheMac: onTheMac, at: deletion + 20_000)
            for client in clients {
                #expect(try await held(client) == Held(row: "Dawn", documents: [edit], marks: 1))
            }
        }
    }

    @Test func aSaveDatedAtOrBeforeTheDeletionItFollowsHoldsNothing() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            #expect(try await save(b, edit, replacing: draft, at: deletion) == .before)
            try await pass([b], at: deletion + 10_000)
            #expect(try await held(b) == .nothing)
        }
    }

    /// The person's save outlives a deletion made before it, even one that
    /// arrives after someone else has put the writing back.
    @Test func aWaitingSaveJoinsTheLedgerAsTheRowReturns() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            try await save(b, edit, replacing: draft, at: deletion + 50_000)
            var back = LampPersonalDeletionLedger()
            back.set(.init(presentSince: deletion + 10_000), kind: .devotional, key: "w")
            try await b.library.mergePersonalDeletionLedger(back)
            _ = try await b.library.savePersonalDevotional(writing(), preserveLastModified: true)
            #expect(try await entry(b) == .init(presentSince: deletion + 50_000, deletedAt: deletion))
            var again = LampPersonalDeletionLedger()
            again.set(.init(deletedAt: deletion + 20_000), kind: .devotional, key: "w")
            try await b.library.mergePersonalDeletionLedger(again)
            try await b.library.applyPersonalDeletionLedger()
            #expect(try await held(b).row == "Dawn")
            #expect(try await database(b).read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM absent_writings") } == 0)
        }
    }

    /// A writing the deleting device never had goes with its module, and no
    /// ledger says so.
    @Test func aWritingThatWentWithItsModuleWaitsWithoutADeletion() async throws {
        try await withClients(1) { clients in
            let a = clients[0]
            try await database(a).write { db in
                try db.execute(sql: "DELETE FROM personal_sync_ledger WHERE item_key = 'w'")
                try LampAbsentWritings.note(db, removing: "w", deletedHere: false)
                try db.execute(sql: "DELETE FROM personal_devotionals")
            }
            #expect(try await save(a, edit, replacing: draft, at: deletion) == .awaitsItsWriting)
            #expect(try LampLibrary.deckSweepRows(at: a.library.rootURL, using: .default).awaiting == ["w"])
            _ = try await a.library.savePersonalDevotional(writing(), preserveLastModified: true)
            #expect(try await entry(a)?.presentSince == deletion)
        }
    }

    // MARK: - Deleted here

    @Test func aWritingDeletedHereIsNeverPutBackByItsEditor() async throws {
        try await withClients { clients in
            let b = clients[1]
            let text = try #require(try await b.library.heldWriting(id: "w"))
            let revision = try #require(text.lastModified)
            try await delete(b, at: deletion)
            #expect(try await save(b, edit, replacing: draft, at: deletion + 5_000) == .deletedHere)
            // Another library over the same files: the answer is stored.
            let relaunched = LampLibrary(rootURL: b.library.rootURL)
            let back = try await at(deletion + 6_000) {
                try await relaunched.putBackWriting(text, heldAt: revision)
            }
            #expect(back == .deletedHere)
            #expect(try await held(b).row == nil)
            // Brought back on purpose, then deleted on another device.
            try await at(deletion + 7_000) { _ = try await b.library.savePersonalDevotional(text) }
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(deletedAt: deletion + 20_000), kind: .devotional, key: "w")
            try await b.library.mergePersonalDeletionLedger(ledger)
            try await b.library.applyPersonalDeletionLedger()
            try #require(try await held(b).row == nil)
            try await at(deletion + 30_000) {
                guard case .saved = try await b.library.putBackWriting(text, heldAt: revision) else {
                    Issue.record("deleted elsewhere this time"); return
                }
            }
        }
    }

    enum LateDeletion: CaseIterable { case byID, ifUnchanged, fromItsModule, fromItsModuleOnceGone, itsModuleOnceGone }

    /// Another device's deletion took the row, and the person then deletes
    /// the writing here too, with a view of it still open.
    @Test(arguments: LateDeletion.allCases, [true, false])
    func aDeletionHereAfterTheRowHasGoneIsTheLastWord(_ how: LateDeletion, saveWaiting: Bool) async throws {
        let module = how == .byID || how == .ifUnchanged ? LampPersonalModule.writing.id : "study"
        try await withClients(module: module) { clients in
            let (a, b) = (clients[0], clients[1])
            let text = try #require(try await b.library.heldWriting(id: "w"))
            let revision = try #require(text.lastModified)
            _ = try await at(deletion) {
                if module == "study" { _ = try await a.library.deleteEditableModuleWriting(moduleID: module, id: "w") }
                else { _ = try await a.library.deletePersonalDevotional(id: "w") }
            }
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            try #require(try await held(b).row == nil)
            if saveWaiting {
                #expect(try await save(b, edit, replacing: draft, at: deletion + 2_000) == .awaitsItsWriting)
            }
            let database = try database(b)
            if how == .fromItsModuleOnceGone || how == .itsModuleOnceGone {
                try await database.write { try $0.execute(sql: "DELETE FROM editable_modules WHERE id = 'study'") }
            }
            let ledger = { @Sendable () throws -> [Row] in
                try database.read { try Row.fetchAll($0, sql: "SELECT * FROM personal_sync_ledger ORDER BY kind, item_key") }
            }
            let line = { @Sendable () throws -> String? in
                try database.read {
                    try String.fetchOne($0, sql: """
                        SELECT module_id || ' ' || deleted_here || ' ' || COALESCE(saved_at, '-') FROM absent_writings WHERE id = 'w'
                        """)
                }
            }
            let before = try ledger()
            try #require(try line() == "\(module) 0 \(saveWaiting ? String(deletion + 2_000) : "-")")
            try await at(deletion + 3_000) {
                switch how {
                case .byID:
                    let deleted = try await b.library.deletePersonalDevotional(id: "w")
                    #expect(deleted == nil)
                case .ifUnchanged:
                    let deleted = try await b.library.deletePersonalDevotional(id: "w", onlyIf: text)
                    #expect(!deleted)
                case .fromItsModule, .fromItsModuleOnceGone:
                    await #expect(throws: LampLibraryError.self) {
                        try await b.library.deleteEditableModuleWriting(moduleID: "study", id: "w")
                    }
                case .itsModuleOnceGone:
                    await #expect(throws: LampLibraryError.self) { try await b.library.deleteEditableModule(id: "study") }
                }
            }
            #expect(try line() == "\(module) 1 -")
            #expect(try ledger() == before)
            let old = saveWaiting ? edit : draft
            #expect(try await save(b, Data("Stale".utf8), replacing: old, at: deletion + 4_000) == .deletedHere)
            let back = try await at(deletion + 5_000) { try await b.library.putBackWriting(text, heldAt: revision) }
            #expect(back == .deletedHere)
            // Its view closed, the ordinary sweep takes what the save held.
            try await pass([b, a, b], at: deletion + 10_000)
            for client in clients { #expect(try await held(client) == .nothing) }
        }
    }

    /// Known only from the ledger, or not at all, or from another module.
    @Test func aDeletionHereMarksOnlyAWritingThisLibraryKnowsHasGone() async throws {
        try await withClients(1) { clients in
            let library = clients[0].library
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(deletedAt: deletion), kind: .devotional, key: "older")
            ledger.set(.init(presentSince: deletion), kind: .devotional, key: "present")
            // Deleted once and put back, so still held, by another module.
            ledger.set(.init(presentSince: deletion + 1, deletedAt: deletion), kind: .devotional, key: "w")
            try await library.mergePersonalDeletionLedger(ledger)
            let database = try database(clients[0])
            try await database.write {
                try $0.execute(sql: "INSERT INTO absent_writings (id, module_id, deleted_here, saved_at) VALUES ('theirs', 'journal', 0, 5)")
            }
            for id in ["older", "present", "never"] { #expect(try await library.deletePersonalDevotional(id: id) == nil) }
            for id in ["theirs", "w", "never"] {
                await #expect(throws: LampLibraryError.self) {
                    try await library.deleteEditableModuleWriting(moduleID: "study", id: id)
                }
            }
            let lines = { @Sendable () throws -> [String] in
                try database.read {
                    try String.fetchAll($0, sql: """
                        SELECT id || ' ' || COALESCE(module_id, '-') || ' ' || deleted_here || ' ' || COALESCE(saved_at, '-')
                        FROM absent_writings ORDER BY id
                        """)
                }
            }
            // Asked for by ID it was in My Writing, or in the module its copy names.
            #expect(try await library.deletePersonalDevotional(id: "theirs") == nil)
            func copy(_ id: String, in module: String) -> LampDevotional {
                LampDevotional(id: id, moduleID: module, moduleName: "Journal", title: "Dawn", content: "Dawn")
            }
            let mine = LampPersonalModule.writing.id
            for copy in [copy("theirs", in: mine), copy("other", in: "journal")] {
                #expect(try await !library.deletePersonalDevotional(id: "theirs", onlyIf: copy))
            }
            #expect(try lines() == ["older - 1 -", "theirs journal 0 5"])
            #expect(try await library.heldWriting(id: "w") != nil)
            // Its own module may say so, and so may a copy of it from there.
            await #expect(throws: LampLibraryError.self) {
                try await library.deleteEditableModuleWriting(moduleID: "journal", id: "theirs")
            }
            #expect(try lines() == ["older - 1 -", "theirs journal 1 -"])
            try await database.write { try $0.execute(sql: "UPDATE absent_writings SET deleted_here = 0") }
            #expect(try await !library.deletePersonalDevotional(id: "theirs", onlyIf: copy("theirs", in: "journal")))
            #expect(try lines() == ["older - 0 -", "theirs journal 1 -"])
        }
    }

    /// `deletedElsewhereFirst`: the row had already gone when its module was
    /// deleted here, so the module's own deletion listed no such writing.
    @Test(arguments: [true, false])
    func aModuleMadeAgainUnderItsIDTakesNoStaleWriting(deletedElsewhereFirst: Bool) async throws {
        try await withClients(module: "study") { clients in
            let (a, b) = (clients[0], clients[1])
            let text = try #require(try await b.library.heldWriting(id: "w"))
            let revision = try #require(text.lastModified)
            if deletedElsewhereFirst {
                _ = try await at(deletion) { try await a.library.deleteEditableModuleWriting(moduleID: "study", id: "w") }
                try await pass([a, b], open: ["w"], at: deletion + 1_000)
                try #require(try await held(b).row == nil)
                #expect(try await save(b, edit, replacing: draft, at: deletion + 2_000) == .awaitsItsWriting)
            }
            _ = try await at(deletion + 3_000) { try await b.library.deleteEditableModule(id: "study") }
            #expect(try await b.library.putBackWriting(text, heldAt: revision) == .deletedHere)
            _ = try await at(deletion + 4_000) {
                try await b.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: deletion + 4_000)
            }
            let old = try documents(b).documents(writingID: "w").first?.data
            #expect(try await save(b, Data("Stale".utf8), replacing: old, at: deletion + 5_000) == .deletedHere)
            let back = try await at(deletion + 6_000) {
                try await b.library.putBackWriting(text, heldAt: revision)
            }
            #expect(back == .deletedHere)
            try await pass([b, a, b, a], at: deletion + 10_000)
            #expect(try await held(b) == .nothing)
        }
    }

    /// Another device deletes the whole module. Its writing goes as the pass
    /// opens and the module as it closes. The person saves between the two,
    /// or once the module's rows have gone and before its files do.
    @Test(arguments: [true, false])
    func aSaveDuringAModulesRemovalKeepsItsDocument(beforeTheModuleGoes: Bool) async throws {
        try await withClients(onTheMac: false, module: "study") { clients in
            let (a, b) = (clients[0], clients[1])
            _ = try await at(deletion) { try await a.library.deleteEditableModule(id: "study") }
            try await pass([a], onTheMac: false, at: deletion + 1_000)
            let (store, saver, edit, time) = (documents(b), person(b), edit, deletion + 5_000)
            let (seen, database, draft) = (Seen(), try database(b), draft)
            let save: @Sendable () -> Void = {
                guard seen.value == nil else { return }
                let old = (try? store.documents(writingID: "w"))?.first?.data
                guard old == nil || old == draft, case .recorded(.awaitsItsWriting)? = try? store.write(
                    edit, writingID: "w", name: "outline.md", replacing: old, savedBy: saver
                ) else { return }
                seen.set(true)
            }
            _ = try await at(time) {
                try await b.pass(syncsDecks: false, adoptsEditableModules: true, openWritings: {
                    let modules = try? database.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM editable_modules") }
                    if !beforeTheModuleGoes, modules == 0 { save() }
                    return []
                }, whileGathering: { if beforeTheModuleGoes { save() } })
            }
            try #require(seen.value == true)
            #expect(try await b.library.editableModule(id: "study") == nil)
            #expect(try documents(b).documents(writingID: "w").map(\.data) == [edit])
        }
    }

    // MARK: - A sweep already under way

    /// In the order a pass removes them.
    enum Swept: CaseIterable {
        case deck, marks, document, picture

        func names(_ url: URL) -> Bool {
            switch self {
            case .deck: url.pathExtension == "lampdeck"
            case .marks: url.pathExtension == "json"
            case .document: url.pathExtension == "md"
            case .picture: url.lastPathComponent == "w"
            }
        }
    }

    enum Wanted: CaseIterable { case aSave, theRow }

    /// What `client` still holds beside "w", by kind.
    private func files(_ client: Client) throws -> [Swept: Int] {
        let root = client.library.rootURL
        let pictures = root.appendingPathComponent("Media/Devotionals/w")
        return try [
            .deck: LampPresentationDeckStore(rootURL: root).decks().count,
            .marks: reviews(client).review(writingID: "w", document: "outline.md").marks.count,
            .document: documents(client).documents(writingID: "w").filter { $0.name != "later.md" }.count,
            .picture: ((try? FileManager.default.contentsOfDirectory(atPath: pictures.path)) ?? []).count,
        ]
    }

    /// Every kind of file, beside a row that is about to be swept.
    private func furnish(_ client: Client) throws -> URL {
        let root = client.library.rootURL
        var deck = LampPresentationDeck(title: "Dawn", slides: [
            .init(layout: .scripture, blocks: [.init(kind: .title, text: "Dawn")]),
        ])
        deck.source = .init(kind: .writing, id: "w")
        let deckURL = try LampPresentationDeckStore(rootURL: root).save(deck)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: deckURL.path)
        #expect(try documents(client).write(draft, writingID: "w", name: "notes.md", replacing: nil))
        try date(client, "notes.md", deletion - 5_000)
        let pictures = root.appendingPathComponent("Media/Devotionals/w")
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try draft.write(to: pictures.appendingPathComponent("sun.png"))
        let source = documents(client).folderURL(writingID: "w").appendingPathComponent("context/source.txt")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try draft.write(to: source)
        #expect(try files(client) == [.deck: 1, .marks: 1, .document: 2, .picture: 1])
        return source
    }

    /// No editor is open, and the pass has read who owns the files. The
    /// writing is wanted from the moment each kind's first would go: by a
    /// save, or by its row.
    @Test(arguments: Swept.allCases, Wanted.allCases)
    func nothingGoesOnceTheWritingIsWanted(as kind: Swept, by wanted: Wanted) async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            let source = try furnish(b)
            let database = try database(b)
            try await database.write { try $0.execute(sql: "CREATE TABLE kept_row AS SELECT * FROM personal_devotionals") }
            try await delete(a, at: deletion)
            try await pass([a], at: deletion + 1_000)
            let (store, saver, edit) = (documents(b), person(b), edit)
            let seen = Seen()
            try await LampAbsentWritings.$beforeRemoving.withValue({ url in
                guard seen.value == nil, kind.names(url) else { return }
                switch wanted {
                case .aSave:
                    let outcome = try? store.write(edit, writingID: "w", name: "later.md", replacing: nil, savedBy: saver)
                    guard case .recorded(.awaitsItsWriting)? = outcome else { return }
                    seen.set(true)
                case .theRow:
                    let returned: Void? = try? database.write { db -> Void in
                        try db.execute(sql: "INSERT INTO personal_devotionals SELECT * FROM kept_row")
                        try LampPersonalLedgerStore.joinDocumentSave(db, beside: "w", at: Self.returned)
                    }
                    seen.set(returned != nil)
                }
            }) {
                try await pass([b], at: deletion + 10_000)
            }
            try #require(seen.value == true)
            let order = Swept.allCases
            let kept = order[order.firstIndex(of: kind)!...]
            @MainActor func expectKept() throws {
                let found = try files(b)
                for each in kept { #expect(found[each] == (each == .document ? 2 : 1), "\(each)") }
                #expect(FileManager.default.fileExists(atPath: source.path))
            }
            try expectKept()
            // Still there once later passes have planned, with nothing open.
            try await pass([b, a, b], at: deletion + 20_000)
            try expectKept()
            if wanted == .aSave {
                #expect(try documents(b).documents(writingID: "w").contains { $0.name == "later.md" && $0.data == edit })
            }
        }
    }

    private nonisolated static let returned: Int64 = 2_000_000_009_000

    /// This device is the first to sweep, so the server's copies are only as
    /// safe as the files here.
    @Test(arguments: [Swept.deck, .marks, .picture])
    func theServerKeepsWhatIsKeptHere(from kind: Swept) async throws {
        let store = MemoryStore()
        try await withClients(1, store: store) { clients in
            let b = clients[0]
            _ = try furnish(b)
            _ = try await at(deletion - 4_000) {
                try await b.library.savePersonalDevotional(LampDevotional(
                    id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Dawn", content: "Dawn",
                    mediaJSON: #"[{"id":"sun","type":"image","filename":"sun.png"}]"#))
            }
            try await pass([b, b], at: deletion - 1_000)
            let pictures = LampSyncFolderLayout.devotionalMediaDirectory + "/"
            let published = store.paths.filter {
                $0.hasPrefix(pictures) || $0.hasPrefix("Workspaces/") || $0.hasSuffix(".lampdeck")
            }
            let names = published.map { ($0 as NSString).lastPathComponent }
            try #require(Set(names).isSuperset(of: ["sun.png", "notes.md", "outline.md"]))
            try #require(names.contains { $0.hasSuffix(".lampdeck") })
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(deletedAt: deletion), kind: .devotional, key: "w")
            try await b.library.mergePersonalDeletionLedger(ledger)
            let (documents, saver, edit) = (documents(b), person(b), edit)
            let seen = Seen()
            try await LampAbsentWritings.$beforeRemoving.withValue({ url in
                guard seen.value == nil, kind.names(url),
                      case .recorded(.awaitsItsWriting)? = try? documents.write(
                          edit, writingID: "w", name: "later.md", replacing: nil, savedBy: saver) else { return }
                seen.set(true)
            }) {
                try await pass([b], at: deletion + 10_000)
            }
            try #require(seen.value == true)
            // Not taken down and put up again: another device would lose them.
            // The deck goes before the others, and has a ledger of its own.
            let kept = kind == .deck ? published : published.filter { !$0.hasSuffix(".lampdeck") }
            for later in [0, 20_000, 30_000] as [Int64] {
                if later > 0 { try await pass([b], at: deletion + later) }
                let manifest = try #require(b.lastResult?.manifest)
                let removed = LampSyncRemovedModules.load(fromLibraryAt: b.library.rootURL).removedAt
                let gone = kept.filter {
                    store.body(at: $0) == nil || manifest.entry(at: $0)?.isMember != true || removed[$0] != nil
                        || store.downloads(of: $0) > 0
                }
                #expect(gone.isEmpty, "\(gone)")
                // Nothing is sent of a writing whose text isn't there.
                #expect(!store.paths.contains { $0.hasSuffix("/later.md") })
                let bundle = try #require(b.lastOutcome?.written).bundle
                let decks = LampSyncBundleLedgers.deckDeletions(in: bundle) ?? .init()
                #expect(decks.isEmpty == (kind == .deck))
            }
            #expect(try files(b)[.picture] == 1)
        }
    }

    /// The files here went in a sweep that never got to say so. Only the
    /// server's are left, and nothing here to ask about one by one. A save
    /// lands as the sweep ends, or once it has.
    @Test(arguments: [true, false])
    func theServerKeepsWhatIsNoLongerHere(asTheSweepEnds: Bool) async throws {
        let store = MemoryStore()
        try await withClients(1, store: store) { clients in
            let b = clients[0]
            _ = try furnish(b)
            _ = try await at(deletion - 4_000) {
                try await b.library.savePersonalDevotional(LampDevotional(
                    id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Dawn", content: "Dawn",
                    mediaJSON: #"[{"id":"sun","type":"image","filename":"sun.png"}]"#))
            }
            let text = try #require(try await b.library.heldWriting(id: "w"))
            let revision = try #require(text.lastModified)
            try await pass([b, b], at: deletion - 1_000)
            // The deck had already gone, by its own ledger.
            let published = store.paths.filter {
                $0.hasPrefix(LampSyncFolderLayout.devotionalMediaDirectory + "/")
                    || $0.hasPrefix("Workspaces/") && !$0.hasSuffix(".lampdeck")
            }
            let kinds = Set(published.map { ($0 as NSString).pathExtension })
            try #require(kinds.isSuperset(of: ["png", "md", "json"]))
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(deletedAt: deletion), kind: .devotional, key: "w")
            try await b.library.mergePersonalDeletionLedger(ledger)
            let (documents, reviews, saver, edit) = (documents(b), reviews(b), person(b), edit)
            for document in ["outline.md", "notes.md"] {
                try FileManager.default.removeItem(at: documents.url(writingID: "w", name: document))
            }
            try reviews.remove(writingID: "w", document: "outline.md")
            try FileManager.default.removeItem(at: b.library.rootURL.appendingPathComponent("Media/Devotionals/w"))
            let seen = Seen()
            let save: @Sendable () -> Void = {
                guard seen.value == nil, case .recorded(.awaitsItsWriting)? = try? documents.write(
                    edit, writingID: "w", name: "later.md", replacing: nil, savedBy: saver) else { return }
                seen.set(true)
            }
            try await LampLibrary.$beforeLastSweepLook.withValue({ if asTheSweepEnds { save() } }) {
                _ = try await at(deletion + 10_000) {
                    try await b.pass(syncsWorkspaceFiles: true, adoptsEditableModules: true, openWritings: { [] },
                                     whileGathering: { if !asTheSweepEnds { save() } })
                }
            }
            try #require(seen.value == true)
            let manifest = try #require(b.lastResult?.manifest)
            let gone = published.filter { store.body(at: $0) == nil || manifest.entry(at: $0)?.isMember != true }
            #expect(gone.isEmpty, "\(gone)")
            #expect(store.paths.contains { $0.hasSuffix("/later.md") } == !asTheSweepEnds)
            // They are what the writing comes back to.
            _ = try await at(deletion + 11_000) { try await b.library.putBackWriting(text, heldAt: revision) }
            try await pass([b, b], at: deletion + 20_000)
            #expect(try documents.documents(writingID: "w").map(\.name).sorted() == ["later.md", "notes.md", "outline.md"])
            let found = try files(b)
            #expect(found[.marks] == 1 && found[.picture] == 1)
        }
    }

    /// Another device published the deck's own deletion. It is true, so it
    /// stands, and the deck kept here is dated past it as its writing returns.
    @Test func aDeckAnotherDeviceDeletedWithItsWritingComesBackWithIt() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            _ = try furnish(b)
            let text = try #require(try await b.library.heldWriting(id: "w"))
            let revision = try #require(text.lastModified)
            try await pass([b, a], at: deletion - 1_000)
            try #require(try files(a)[.deck] == 1)
            try await delete(a, at: deletion)
            try await pass([a], at: deletion + 1_000)
            try #require(try files(a)[.deck] == 0)
            let (documents, saver, edit) = (documents(b), person(b), edit)
            let seen = Seen()
            try await LampAbsentWritings.$beforeRemoving.withValue({ url in
                guard seen.value == nil, Swept.deck.names(url),
                      case .recorded(.awaitsItsWriting)? = try? documents.write(
                          edit, writingID: "w", name: "later.md", replacing: nil, savedBy: saver) else { return }
                seen.set(true)
            }) {
                try await pass([b], at: deletion + 10_000)
            }
            try #require(seen.value == true)
            let ledger = try LampPresentationDeckSync.loadDeletions(
                in: LampPresentationDeckSync.decksDirectory(in: b.library.rootURL), fileManager: .default)
            #expect(ledger.deletedAt.count == 1)
            #expect(try files(b)[.deck] == 1 && files(a)[.deck] == 0)
            _ = try await at(deletion + 11_000) { try await b.library.putBackWriting(text, heldAt: revision) }
            try await pass([b, a, b, a], at: deletion + 20_000)
            #expect(try files(b)[.deck] == 1 && files(a)[.deck] == 1)
        }
    }

    // MARK: - A rescued writing

    enum AsFilesMove: CaseIterable { case nothing, savedAgain, markedAgain, siblingWaits }

    /// Recovery moves the old ID's files to the new writing, and with them
    /// everything the old ID was waiting for. A document or marks saved since
    /// follow at the next move. The pictures were copied. The folder of them goes,
    /// unless a writing whose ID the file system reads alike wants it. The
    /// sources and Lamp's own files stay, and nothing waits for those.
    @Test(arguments: AsFilesMove.allCases)
    func aSaveStopsWaitingOnceItsFilesHaveMoved(_ also: AsFilesMove) async throws {
        let again = also == .savedAgain || also == .markedAgain
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            let text = try #require(try await b.library.heldWriting(id: "w"))
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            #expect(try await save(b, edit, replacing: draft, at: deletion + 5_000) == .awaitsItsWriting)
            let (documents, saver, edit, time) = (documents(b), person(b), edit, deletion + 7_000)
            let reviews = reviews(b)
            let since = LampWritingReview(writingID: "w", marks: [.init(
                pieces: [.init(text: "Dawn", before: "", after: "", hint: 0)],
                markedAt: Date(timeIntervalSince1970: Double(deletion + 7_000) / 1_000), turnID: nil)])
            let seen = Seen()
            let pictures = b.library.rootURL.appendingPathComponent("Media/Devotionals/w")
            try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
            try draft.write(to: pictures.appendingPathComponent("sun.png"))
            try putSources(b)
            if also == .siblingWaits {
                try await database(b).write {
                    try $0.execute(sql: "INSERT INTO absent_writings (id, module_id, deleted_here, saved_at) VALUES ('W', NULL, 0, 5)")
                }
            }
            let recovered = try await LampSyncWritingFiles.$afterCopy.withValue({ _ in
                if also == .markedAgain { _ = try reviews.save(since); seen.set(true) }
                guard also == .savedAgain, seen.value == nil, case .recorded(.awaitsItsWriting)? = try LampLibrary.$fixedMilliseconds
                    .withValue(time, operation: {
                        try documents.write(edit, writingID: "w", name: "later.md", replacing: nil, savedBy: saver)
                    }) else { return }
                seen.set(true)
            }) {
                try await at(deletion + 6_000) { try await b.library.recoverWriting(text, savedAt: nil) }
            }
            try #require(again == (seen.value == true))
            let id = try #require(recovered).writing.id
            #expect(try documents.documents(writingID: id).map(\.data) == [edit])
            if again {
                let (waiting, moving) = (try awaiting(b), try await b.library.pendingWritingMoveSourceIDs())
                #expect(waiting == ["w"] && moving == ["w"])
                #expect(FileManager.default.fileExists(atPath: pictures.path))
                try await b.library.moveRescuedWritingFiles(device: nil)
                #expect(try documents.documents(writingID: id).map(\.name).contains("later.md") == (also == .savedAgain))
                #expect(try reviews.review(writingID: id).marks == (also == .markedAgain ? since.marks : []))
            }
            #expect(try awaiting(b) == (also == .siblingWaits ? ["W"] : []))
            #expect(try await b.library.pendingWritingMoveSourceIDs().isEmpty)
            #expect(FileManager.default.fileExists(atPath: pictures.path) == (also == .siblingWaits))
            #expect(try documents.documents(writingID: "w").isEmpty)
        }
    }

    /// Another process's write, which keeps every save here from being recorded.
    private final class BusyLibrary: @unchecked Sendable {
        private let queue: DatabaseQueue

        init(_ client: Client) throws {
            var configuration = Configuration()
            configuration.allowsUnsafeTransactions = true
            queue = try DatabaseQueue(
                path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path, configuration: configuration)
        }

        func begin() throws { try queue.writeWithoutTransaction { try $0.execute(sql: "BEGIN IMMEDIATE") } }
        func end() { try? queue.writeWithoutTransaction { try $0.execute(sql: "ROLLBACK") } }
    }

    /// A save on a thread of its own, held between its first record and its
    /// bytes until `during` has run.
    private func save(
        _ body: Data, name: String, in client: Client, at time: Int64, holdingBytesFor during: () async throws -> Void
    ) async throws -> LampDocumentSaveOutcome? {
        let (store, saver, go) = (documents(client), person(client), DispatchSemaphore(value: 0))
        let (recorded, reached) = AsyncStream<Void>.makeStream()
        let save = Task.detached {
            try await withCheckedThrowingContinuation { done in
                Thread.detachNewThread {
                    done.resume(with: Result {
                        try LampLibrary.$fixedMilliseconds.withValue(time) {
                            try LampDocumentSaver.$betweenRecordAndWrite.withValue({ reached.finish(); go.wait() }) {
                                try store.write(body, writingID: "w", name: name, replacing: nil, savedBy: saver)
                            }
                        }
                    })
                    reached.finish()
                }
            }
        }
        for await _ in recorded {}
        let ran = await Result { try await during() }
        go.signal()
        let outcome = try await save.value
        try ran.get()
        return outcome
    }

    enum Late: CaseIterable {
        case savedBeforeTheLook, anEarlierSaveHeardOfBeforeTheLook, savedDuringTheLook, writtenAfterTheMove
        var keepsTheMove: Bool { self == .savedBeforeTheLook || self == .anEarlierSaveHeardOfBeforeTheLook }
    }

    /// A document the move never listed stays beside the old ID. It is still
    /// owed to the copy, so nothing may stop waiting for it or sweep it, and
    /// the next move takes it. If none is left, the next pass makes one, where
    /// the library remembers the copy. Told from the folder, whatever the clock
    /// says. The library is one save's or the look's at a time, so a save
    /// during the look is told of once it has ended.
    @Test(arguments: Late.allCases, [true, false])
    func aDocumentTheMoveDidNotListIsStillOwed(_ late: Late, oneClock: Bool) async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            let text = try #require(try await b.library.heldWriting(id: "w"))
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            let moved = deletion + 6_000
            let time = { (other: Int64) in oneClock ? moved : other }
            #expect(try await save(b, edit, replacing: draft, at: time(deletion + 5_500)) == .awaitsItsWriting)
            let (store, busy, edit, seen) = (documents(b), try BusyLibrary(b), edit, Seen())
            let early = time(deletion + 5_000)
            let impatient = LampDocumentSaver.person(writingID: "w", inLibraryAt: b.library.rootURL, waitingUpTo: 0)
            let write = { @Sendable () throws -> LampDocumentSaveOutcome? in
                try store.write(edit, writingID: "w", name: "later.md", replacing: nil, savedBy: impatient)
            }
            let unheard = LockedValue<LampUnrecordedDocumentSave?>(nil)
            var recovered: LampWritingRecovery?
            func recover() async throws {
                recovered = try await LampSyncWritingFiles.$afterCopy.withValue({ _ in
                    guard late.keepsTheMove, seen.value == nil else { return }
                    if late == .savedBeforeTheLook {
                        guard case .recorded(.awaitsItsWriting)? = try write() else { return }
                    } else {
                        try busy.begin()
                        let outcome = try LampLibrary.$fixedMilliseconds.withValue(early) { try write() }
                        busy.end()
                        guard case .notRecorded(let save)? = outcome,
                              case .recorded(.awaitsItsWriting) = save.retry() else { return }
                    }
                    seen.set(true)
                }) {
                    try await LampLibrary.$afterMoveLook.withValue({
                        guard late == .savedDuringTheLook, seen.value == nil,
                              case .notRecorded(let save)? = try? write() else { return }
                        seen.set(true)
                        unheard.withLock { $0 = save }
                    }) {
                        try await at(moved) { try await b.library.recoverWriting(text, savedAt: nil) }
                    }
                }
            }
            if late == .writtenAfterTheMove {
                let outcome = try await save(edit, name: "later.md", in: b, at: time(deletion + 5_700)) {
                    try await recover()
                    #expect(try await b.library.pendingWritingMoveSourceIDs().isEmpty)
                }
                guard case .recorded(.awaitsItsWriting)? = outcome else { Issue.record("still owed"); return }
            } else {
                try await recover()
                try #require(seen.value == true)
                if late == .savedDuringTheLook {
                    guard case .recorded(.awaitsItsWriting) = unheard.withLock({ $0 })?.retry()
                    else { Issue.record("still owed"); return }
                }
            }
            let id = try #require(recovered).writing.id
            #expect(try store.documents(writingID: id).map(\.name) == ["outline.md"])
            #expect(try store.documents(writingID: "w").map(\.name) == ["later.md"])
            #expect(try awaiting(b) == ["w"])
            #expect(try await b.library.pendingWritingMoveSourceIDs() == (late.keepsTheMove ? ["w"] : []))
            // Its editor has switched to the copy.
            try await pass([b, b], at: deletion + 20_000)
            let after = try LampLibrary.deckSweepRows(at: b.library.rootURL, using: .default)
            #expect(try store.documents(writingID: id).map(\.name) == ["later.md", "outline.md"])
            #expect(try store.documents(writingID: "w").isEmpty)
            #expect(after.awaiting.isEmpty && after.moving.isEmpty)
        }
    }

    /// Two IDs the file system reads alike share a folder of pictures. One
    /// move has finished and waits only for the other to be done with it.
    @Test func aFinishedMoveEndsItsWaitWhileAnotherNeedsTheSharedPictures() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            #expect(try await save(b, edit, replacing: draft, at: deletion + 5_000) == .awaitsItsWriting)
            // Its name is taken there, and no device name settles that yet.
            for (id, body) in [("W", edit), ("noon", draft)] {
                #expect(try documents(b).write(body, writingID: id, name: "notes.md", replacing: nil))
            }
            try await database(b).write {
                try $0.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('w', 'dusk'), ('W', 'noon')")
            }
            try await b.library.moveRescuedWritingFiles(device: nil)
            #expect(try documents(b).documents(writingID: "dusk").map(\.data) == [edit])
            let rows = try LampLibrary.deckSweepRows(at: b.library.rootURL, using: .default)
            #expect(rows.awaiting.isEmpty && Set(rows.moving) == ["w", "W"])
        }
    }

    private func putSources(_ client: Client) throws {
        let folder = documents(client).folderURL(writingID: "w")
        for path in ["context/source.txt", ".lamp/notes.json"] {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try draft.write(to: url)
        }
    }

    private func awaiting(_ client: Client) throws -> [String] {
        try LampLibrary.deckSweepRows(at: client.library.rootURL, using: .default).awaiting
    }

    /// The writing is here as its save is first recorded. Its module then
    /// goes, deleted elsewhere, and the writing is rescued with its files,
    /// before the bytes land beside the old ID. The next pass takes them to
    /// the copy, unless the library has no record of it.
    @Test(arguments: [true, false])
    func aDocumentWrittenAfterItsWritingWasRescuedIsWaitedFor(copyKnown: Bool) async throws {
        try await withClients(onTheMac: false, module: "study") { clients in
            let (a, b) = (clients[0], clients[1])
            try await at(deletion - 2_000) {
                _ = try await b.library.savePersonalDevotional(LampDevotional(
                    id: "w", moduleID: "study", moduleName: "Study", title: "Dawn", content: "Unsent"))
            }
            _ = try await at(deletion - 1_000) { try await a.library.deleteEditableModule(id: "study") }
            try await pass([a], onTheMac: false, at: deletion - 500)
            let outcome = try await save(edit, name: "later.md", in: b, at: deletion) {
                let removed = try await b.library.removeEditableModuleDeletedElsewhere(
                    id: "study", kind: .devotional, ifUnchangedSince: nil)
                try #require(removed)
            }
            guard case .recorded(.awaitsItsWriting)? = outcome else { Issue.record("still owed"); return }
            try #require(try await held(b).row == nil)
            let copy = try #require(try await b.library.personalDevotionals().first)
            #expect(try documents(b).documents(writingID: copy.id).map(\.name) == ["outline.md"])
            #expect(try awaiting(b) == ["w"])
            if !copyKnown { try await database(b).write { try $0.execute(sql: "DELETE FROM writing_workspace_copies") } }
            try await pass([b, b], onTheMac: false, at: deletion + 10_000)
            #expect(try documents(b).documents(writingID: "w").map(\.data) == (copyKnown ? [] : [edit]))
            #expect(try documents(b).documents(writingID: copy.id).map(\.name) == (copyKnown ? ["later.md"] : []) + ["outline.md"])
            #expect(try awaiting(b) == (copyKnown ? [] : ["w"]))
        }
    }

    enum HeardOf: CaseIterable {
        case beforeTheMove, asFilesMove, afterwards, afterwardsWithNoRecordOfTheRow
        case afterwardsAndWrittenSince, afterwardsAndDeletedHere
    }

    /// A save the library was too busy to take down, tried again before a
    /// recovery moves its file, as it does, or once it has. It went with the
    /// others, so nothing is left to wait for. One written after the move is
    /// still beside the old ID.
    @Test(arguments: HeardOf.allCases)
    func aSaveHeardOfLateWaitsOnlyIfItsFileStayed(_ heard: HeardOf) async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            let text = try #require(try await b.library.heldWriting(id: "w"))
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            let documents = documents(b)
            let early = try await unrecorded(b, "early.md", at: deletion + 5_000)
            if heard == .beforeTheMove {
                guard case .recorded(.awaitsItsWriting) = early.retry() else { Issue.record("waits"); return }
            }
            let seen = Seen()
            let recovered = try await LampSyncWritingFiles.$afterCopy.withValue({ _ in
                guard heard == .asFilesMove, seen.value == nil, case .recorded = early.retry() else { return }
                seen.set(true)
            }) {
                try await at(deletion + 6_000) { try await b.library.recoverWriting(text, savedAt: nil) }
            }
            try #require((heard == .asFilesMove) == (seen.value == true))
            let id = try #require(recovered).writing.id
            #expect(try documents.documents(writingID: id).map(\.name).contains("early.md"))
            switch heard {
            case .beforeTheMove, .asFilesMove: break
            case .afterwards, .afterwardsWithNoRecordOfTheRow:
                if heard == .afterwardsWithNoRecordOfTheRow {
                    try await database(b).write { try $0.execute(sql: "DELETE FROM absent_writings") }
                }
                guard case .recorded(.kept) = early.retry() else { Issue.record("waited for"); return }
            case .afterwardsAndWrittenSince:
                let since = try await unrecorded(b, "since.md", at: deletion + 7_000)
                guard case .recorded(.awaitsItsWriting) = since.retry(),
                      case .recorded(.kept) = early.retry() else { Issue.record("not waited for"); return }
            case .afterwardsAndDeletedHere:
                _ = try await b.library.deletePersonalDevotional(id: "w")
                guard case .recorded(.deletedHere) = early.retry() else { Issue.record("deleted here"); return }
            }
            #expect(try awaiting(b) == (heard == .afterwardsAndWrittenSince ? ["w"] : []))
        }
    }

    /// Written with the library busy throughout.
    private func unrecorded(_ client: Client, _ name: String, at time: Int64) async throws -> LampUnrecordedDocumentSave {
        let busy = try BusyLibrary(client)
        try busy.begin()
        defer { busy.end() }
        let outcome = try await at(time) {
            try documents(client).write(edit, writingID: "w", name: name, replacing: nil, savedBy: .person(
                writingID: "w", inLibraryAt: client.library.rootURL, waitingUpTo: 0))
        }
        guard case .notRecorded(let save)? = outcome else { throw CocoaError(.featureUnsupported) }
        return save
    }

    /// Recorded before its bytes and not after them, the save could have
    /// been looked for and given up on in between. So it is reported.
    @Test func aSaveRecordedOnlyBeforeItsBytesIsReported() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            let busy = try BusyLibrary(b)
            let outcome = try await LampDocumentSaver.$betweenRecordAndWrite.withValue({ try? busy.begin() }) {
                try await at(deletion + 5_000) {
                    try documents(b).write(edit, writingID: "w", name: "later.md", replacing: nil, savedBy: .person(
                        writingID: "w", inLibraryAt: b.library.rootURL, waitingUpTo: 0))
                }
            }
            busy.end()
            guard case .notRecorded(let save)? = outcome else { Issue.record("said so"); return }
            try await database(b).write { try LampAbsentWritings.endWait($0, "w") }
            guard case .recorded(.awaitsItsWriting) = save.retry() else { Issue.record("waits again"); return }
            #expect(try awaiting(b) == ["w"])
        }
    }

    @Test func anEarlierSaveHeardOfLateDoesNotDateTheWaitBack() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            let early = try await unrecorded(b, "early.md", at: deletion + 4_000)
            #expect(try await save(b, edit, replacing: draft, at: deletion + 5_000) == .awaitsItsWriting)
            guard case .recorded(.awaitsItsWriting) = early.retry() else { Issue.record("waits"); return }
            let saved = try await database(b).read { try Int64.fetchOne($0, sql: "SELECT saved_at FROM absent_writings") }
            #expect(saved == deletion + 5_000)
        }
    }

    enum Left: CaseIterable { case aFailedWrite, aRemovedDocument, onlySources, aRetiredMove, anUnreadableFolder }

    /// No move ran, or none that looked. A pass asks the folder itself.
    @Test(arguments: Left.allCases)
    func aWaitForNoDocumentEndsAtTheNextPass(_ left: Left) async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            let store = documents(b)
            let folder = store.folderURL(writingID: "w")
            if left == .aFailedWrite {
                try store.remove(writingID: "w", name: "outline.md")
                await #expect(throws: (any Error).self) {
                    try await LampDocumentSaver.$betweenRecordAndWrite.withValue({
                        try? FileManager.default.removeItem(at: folder)
                    }) {
                        try await at(deletion + 5_000) {
                            try store.write(edit, writingID: "w", name: "later.md", replacing: nil, savedBy: person(b))
                        }
                    }
                }
            } else {
                #expect(try await save(b, edit, replacing: draft, at: deletion + 5_000) == .awaitsItsWriting)
                if left != .anUnreadableFolder { try store.remove(writingID: "w", name: "outline.md") }
            }
            if left == .onlySources { try putSources(b) }
            if left == .aRetiredMove {
                // Gone to its copy, and a writing named alike stored since.
                _ = try await b.library.savePersonalDevotional(LampDevotional(
                    id: "W", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Noon", content: "Noon"))
                try await database(b).write {
                    try $0.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('w', 'new')")
                }
            }
            #expect(try awaiting(b) == ["w"])
            if left == .anUnreadableFolder {
                try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
            }
            _ = try? await pass([b], at: deletion + 10_000)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            #expect(try awaiting(b) == (left == .anUnreadableFolder ? ["w"] : []))
            try await pass([b], at: deletion + 20_000)
            // The writing named alike shares its marks, which go only once
            // the document's own removal is on the server.
            if left == .aRetiredMove { try await pass([b], at: deletion + 30_000) }
            #expect(try await held(b) == (left == .anUnreadableFolder ? Held(row: nil, documents: [edit], marks: 1) : .nothing))
        }
    }

    enum WantedBy: CaseIterable { case aWaitingSave, anOpenEditor, aSaveAsTheSweepEnds }

    /// Another writing's ID differs only in case. It has the marks and the
    /// pictures, but documents are kept by the exact ID, so "w" has its own.
    /// One saved here waits to sync, and one untouched here is not removed
    /// for the deletion another device published. A move is given up, since
    /// the shared folders aren't free, and the save goes on waiting.
    @Test(arguments: WantedBy.allCases)
    func aWritingNamedAlikeLeavesTheDocumentsOfOneStillWanted(_ wanted: WantedBy) async throws {
        let store = CountingStore()
        try await withClients(store: store) { clients in
            let (a, b) = (clients[0], clients[1])
            #expect(try documents(a).write(draft, writingID: "w", name: "notes.md", replacing: nil))
            try date(a, "notes.md", deletion - 7_000)
            try await pass([a, b], at: deletion - 6_000)
            try #require(try documents(b).documents(writingID: "w").map(\.name).sorted() == ["notes.md", "outline.md"])
            try await delete(a, at: deletion)
            try await pass([a], at: deletion + 1_000)
            _ = try await b.library.savePersonalDevotional(LampDevotional(
                id: "W", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Noon", content: "Noon"))
            if wanted == .aWaitingSave {
                try await pass([b], open: ["w"], at: deletion + 2_000)
                #expect(try await save(b, edit, replacing: draft, at: deletion + 5_000) == .awaitsItsWriting)
                try await database(b).write {
                    try $0.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('w', 'new')")
                }
                try await b.library.moveRescuedWritingFiles(device: "B")
                let rows = try LampLibrary.deckSweepRows(at: b.library.rootURL, using: .default)
                #expect(rows.moving.isEmpty && rows.awaiting == ["w"])
            } else if wanted == .anOpenEditor {
                try write(b, edit, replacing: draft, at: deletion + 5_000)
            }
            _ = store.takeWrites()
            let (files, saver, edit, draft) = (documents(b), person(b), edit, draft)
            let seen = Seen()
            try await LampLibrary.$beforeLastSweepLook.withValue({
                guard wanted == .aSaveAsTheSweepEnds, seen.value == nil,
                      case .recorded(.awaitsItsWriting)? = try? files.write(
                          edit, writingID: "w", name: "outline.md", replacing: draft, savedBy: saver) else { return }
                seen.set(true)
            }) {
                try await pass([b], open: wanted == .anOpenEditor ? ["w"] : [], at: deletion + 10_000)
            }
            #expect(seen.value == (wanted == .aSaveAsTheSweepEnds ? true : nil))
            let left = Dictionary(uniqueKeysWithValues: try files.documents(writingID: "w").map { ($0.name, $0.data) })
            #expect(left == ["outline.md": edit, "notes.md": draft])
            let folder = LampWritingWorkspaceLayout.directoryName(for: "w")
            #expect(store.takeWrites().filter { $0.contains(folder) } == [])
            #expect(b.lastOutcome?.deletedLocally.filter { $0.contains(folder) } == [])
        }
    }

    enum DeletedHere: CaseIterable { case itself, itsModule, afterARecovery }

    /// The text can't be put back under its ID, and no copy of it is made.
    @Test(arguments: DeletedHere.allCases)
    func aWritingDeletedHereIsNotRecovered(_ how: DeletedHere) async throws {
        try await withClients(1, module: how == .itsModule ? "study" : LampPersonalModule.writing.id) { clients in
            let library = clients[0].library
            let text = try #require(try await library.heldWriting(id: "w"))
            let saved = try #require(text.lastModified)
            if how == .afterARecovery {
                try await database(clients[0]).write { db in
                    try LampAbsentWritings.note(db, removing: "w", deletedHere: false)
                    try db.execute(sql: "DELETE FROM personal_devotionals")
                }
                let copy = try #require(try await library.recoverWriting(text, savedAt: saved)).writing
                // Followed by any later recovery, which would write over it.
                try await database(clients[0]).write { db in
                    try db.execute(sql: """
                        INSERT INTO rescued_items (kind, item_key, module_id, old_second, new_key, new_second)
                        SELECT 'devotional', 'w', ?, ?, id, last_modified FROM personal_devotionals WHERE id = ?
                        """, arguments: [text.moduleID, Int(saved.timeIntervalSince1970), copy.id])
                }
            }
            if how == .itsModule { _ = try await library.deleteEditableModule(id: "study") }
            else { _ = try await library.deletePersonalDevotional(id: "w") }
            let before = try await library.personalDevotionals()
            #expect(before.count == (how == .afterARecovery ? 1 : 0))
            #expect(try await library.recoverWriting(text, savedAt: saved) == nil)
            #expect(try await library.personalDevotionals() == before)
        }
    }

    // MARK: - A module's removal

    enum SavedMeanwhile: CaseIterable { case afterTheDeletion, beforeIt, mergedFromElsewhere }

    /// A device that only installed the module deletes it, so no ledger says
    /// anything of the writing. The save comes once the pass has read when
    /// the module was last saved. It changes no row, and still puts the
    /// removal off, once. The next pass weighs it against the deletion.
    @Test(arguments: SavedMeanwhile.allCases)
    func aSaveDuringThePassPutsAModulesRemovalOff(_ save: SavedMeanwhile) async throws {
        let store = MemoryStore()
        try await withClients(onTheMac: false, module: "study", store: store) { clients in
            let b = clients[1]
            let module = try LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: "study")
            let deletion = deletion
            _ = try await LampSyncSettingsStore.update(in: store) {
                $0.manifest = try $0.manifest.removing(module, at: deletion, revision: nil)
            }
            let (files, saver, edit, seen) = (documents(b), person(b), edit, Seen())
            let time = save == .afterTheDeletion ? deletion + 5_000 : deletion - 500
            _ = try await at(deletion + 10_000) {
                try await b.pass(syncsDecks: false, adoptsEditableModules: true, openWritings: { [] }, whileGathering: {
                    do {
                        if save == .mergedFromElsewhere {
                            var ledger = LampPersonalDeletionLedger()
                            ledger.set(.init(presentSince: time), kind: .devotional, key: "w")
                            try await b.library.mergePersonalDeletionLedger(ledger)
                        } else {
                            let outcome = try LampLibrary.$fixedMilliseconds.withValue(time) {
                                try files.write(edit, writingID: "w", name: "later.md", replacing: nil, savedBy: saver)
                            }
                            guard case .recorded(.kept) = outcome else { return }
                        }
                        seen.set(true)
                    } catch { Issue.record(error) }
                })
            }
            try #require(seen.value == true)
            #expect(b.lastOutcome?.changedDuringPass == [module])
            #expect(try await entry(b)?.presentSince == time)
            let names = save == .mergedFromElsewhere ? ["outline.md"] : ["later.md", "outline.md"]
            #expect(try await held(b).row == "Dawn")
            #expect(try await held(b).marks == 1)
            #expect(try files.documents(writingID: "w").map(\.name).sorted() == names)
            try await pass([b], onTheMac: false, at: deletion + 20_000)
            #expect(b.lastOutcome?.changedDuringPass == [])
            let kept = save == .afterTheDeletion
            #expect((try await b.library.editableModule(id: "study") != nil) == kept)
            #expect(try await held(b).row == (kept ? "Dawn" : nil))
            let server = try #require(try await LampSyncSettingsStore.read(from: store))
            #expect(server.bundle.manifest.entry(at: module)?.isMember == kept)
            if kept {
                #expect(try files.documents(writingID: "w").map(\.name).sorted() == names)
                try await expectQuiet([b], onTheMac: false, at: deletion + 30_000)
            }
        }
    }

    /// The removal reads what to rescue, copies its pictures and only then
    /// writes. A save can come between.
    @Test func aSaveWhileARescueIsPreparedPutsTheRemovalOff() async throws {
        try await withClients(onTheMac: false, module: "study") { clients in
            let b = clients[1]
            let folder = b.library.rootURL.appendingPathComponent("Media/Devotionals/sun")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try draft.write(to: folder.appendingPathComponent("sun.png"))
            _ = try await b.library.savePersonalDevotional(LampDevotional(
                id: "sun", moduleID: "study", moduleName: "Study", title: "Sun", content: "![Sun](lamp-media://sun/sun.png)"))
            let (files, saver, edit, seen) = (documents(b), person(b), edit, Seen())
            let time = deletion
            func remove() async throws -> Bool {
                let states = try await b.library.editableModuleSaveTimes()
                return try await b.library.removeEditableModuleDeletedElsewhere(
                    id: "study", kind: .devotional, ifUnchangedSince: try #require(states.first?.revision),
                    beforeMoving: { _ in
                        guard seen.value == nil, case .recorded(.kept)? = try? LampLibrary.$fixedMilliseconds.withValue(
                            time + 4_000_000_000_000, operation: {
                                try files.write(edit, writingID: "w", name: "later.md", replacing: nil, savedBy: saver)
                            }) else { return }
                        seen.set(true)
                    })
            }
            let removed = try await remove()
            try #require(seen.value == true)
            #expect(!removed)
            #expect(try await held(b).row == "Dawn")
            #expect(try files.documents(writingID: "w").map(\.name).sorted() == ["later.md", "outline.md"])
            #expect(try await b.library.pendingRescueNotices().isEmpty)
            let again = try await remove()
            #expect(again)
        }
    }

    /// The same, where a module's removal clears what its writings left.
    @Test func nothingGoesFromARemovedModuleOnceItsWritingIsWanted() async throws {
        try await withClients(onTheMac: false, module: "study") { clients in
            let b = clients[1]
            let source = try furnish(b)
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(deletedAt: deletion), kind: .devotional, key: "w")
            try await b.library.mergePersonalDeletionLedger(ledger)
            try await b.library.applyPersonalDeletionLedger()
            try #require(try await held(b).row == nil)
            let (store, saver, edit) = (documents(b), person(b), edit)
            let seen = Seen()
            try await LampAbsentWritings.$beforeRemoving.withValue({ url in
                guard seen.value == nil, Swept.marks.names(url),
                      case .recorded(.awaitsItsWriting)? = try? store.write(
                          edit, writingID: "w", name: "later.md", replacing: nil, savedBy: saver) else { return }
                seen.set(true)
            }) {
                _ = try await at(deletion + 10_000) {
                    try #require(try await b.library.removeEditableModuleDeletedElsewhere(
                        id: "study", kind: .devotional, ifUnchangedSince: nil, moduleExportAgreed: true,
                        writingsRemovedByLedger: ["w"]
                    ))
                }
            }
            try #require(seen.value == true)
            #expect(try files(b) == [.deck: 1, .marks: 1, .document: 2, .picture: 1])
            #expect(FileManager.default.fileExists(atPath: source.path))
        }
    }

    /// With the library busy, or gone, nobody can say the writing is unwanted.
    @Test func aFileStaysWhileTheLibraryCannotBeAsked() async throws {
        try await withClients(1) { clients in
            let root = clients[0].library.rootURL
            var configuration = Configuration()
            configuration.allowsUnsafeTransactions = true
            let busy = try DatabaseQueue(
                path: LampLibrary.userDatabaseURL(inLibraryAt: root).path, configuration: configuration)
            try await clients[0].library.deletePersonalDevotional(id: "w")
            var removed = 0
            let ask = {
                try LampAbsentWritings.removing(
                    "w", at: root, sharingFiles: false, in: LampDocumentSaveFate.connection(inLibraryAt: root)
                ) { removed += 1 }
            }
            try busy.inDatabase { try $0.execute(sql: "BEGIN IMMEDIATE") }
            let whileBusy = try ask()
            try busy.inDatabase { try $0.execute(sql: "COMMIT") }
            #expect(whileBusy == "w" && removed == 0)
            let after = try ask()
            #expect(after == nil && removed == 1)
        }
    }

    // MARK: - Erase

    @Test(arguments: [true, false])
    func noWaitingSaveOutlivesAnErase(includingLedger: Bool) async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await delete(a, at: deletion)
            try await pass([a, b], open: ["w"], at: deletion + 1_000)
            try await save(b, edit, replacing: draft, at: deletion + 5_000)
            _ = try await at(deletion + 6_000) {
                try await b.library.savePersonalDevotional(LampDevotional(
                    id: "mine", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Dusk", content: "Dusk"))
            }
            _ = try await at(deletion + 7_000) { try await b.library.deletePersonalDevotional(id: "mine") }
            let database = try database(b)
            let rows = { @Sendable () throws -> [String] in
                try database.read {
                    try String.fetchAll($0, sql: """
                        SELECT id || ' ' || deleted_here || ' ' || COALESCE(saved_at, '-') FROM absent_writings ORDER BY id
                        """)
                }
            }
            let before = try rows()
            #expect(before == ["mine 1 -", "w 0 \(deletion + 5_000)"])
            // An erase that never commits forgets nothing.
            try await b.library.savePersonalDevotional(LampDevotional(
                id: "kept", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Noon", content: "Noon"))
            try await database.write {
                try $0.execute(sql: """
                    CREATE TRIGGER stop BEFORE DELETE ON personal_devotionals BEGIN SELECT RAISE(ABORT, 'stop'); END
                    """)
            }
            await #expect(throws: DatabaseError.self) {
                try await b.library.erasePersonalData(kinds: [.writing], includingLedger: includingLedger)
            }
            #expect(try rows() == before)
            try await database.write { try $0.execute(sql: "DROP TRIGGER stop") }
            try await b.library.erasePersonalData(kinds: [.writing], includingLedger: includingLedger)
            // With the ledger kept, all it took counts as deleted here.
            #expect(try rows() == (includingLedger ? [] : ["kept 1 -", "mine 1 -", "w 1 -"]))
        }
    }

    /// The writing had been deleted once and brought back, so the kept
    /// ledger alone would let a later save wait for it.
    @Test func anEditorLeftOpenCannotPutBackWhatWasErased() async throws {
        try await withClients { clients in
            let b = clients[1]
            let text = try #require(try await b.library.heldWriting(id: "w"))
            let revision = try #require(text.lastModified)
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(presentSince: deletion + 1_000, deletedAt: deletion), kind: .devotional, key: "w")
            try await b.library.mergePersonalDeletionLedger(ledger)
            _ = try await at(deletion + 2_000) { try await b.library.erasePersonalData(kinds: [.writing]) }
            let old = try documents(b).documents(writingID: "w").first?.data
            #expect(try await save(b, edit, replacing: old, at: deletion + 5_000) == .deletedHere)
            let back = try await at(deletion + 6_000) { try await b.library.putBackWriting(text, heldAt: revision) }
            #expect(back == .deletedHere)
            #expect(try await held(b).row == nil)
            // Sync bringing it in again is not a stale editor.
            _ = try await b.library.savePersonalDevotional(text, preserveLastModified: true)
            #expect(try await save(b, draft, replacing: edit, at: deletion + 7_000) == .kept)
        }
    }

    // MARK: - Older libraries, and the cost

    @Test func aLibraryFromBeforeTheRecordGainsIt() async throws {
        try await withClients { clients in
            let (a, b) = (clients[0], clients[1])
            try await database(b).write {
                try $0.execute(sql: "DROP TRIGGER absent_writing_stored; DROP TABLE absent_writings")
            }
            // Read without a library, as the Mac sweeps decks.
            #expect(try LampLibrary.deckSweepRows(at: b.library.rootURL, using: .default).awaiting.isEmpty)
            let library = LampLibrary(rootURL: b.library.rootURL)
            #expect(try await library.heldWriting(id: "w") != nil)
            try await delete(a, at: deletion)
            #expect(try await save(b, edit, replacing: draft, at: deletion + 5_000) == .kept)
        }
    }

    /// An editor can save before `LampLibrary` has opened a library that an
    /// older build left.
    @Test func aSaveBeforeTheLibraryOpensAddsTheRecord() async throws {
        try await withClients(1) { clients in
            let database = try database(clients[0])
            let older = { @Sendable () throws in
                try database.write { try $0.execute(sql: "DROP TRIGGER absent_writing_stored; DROP TABLE absent_writings") }
            }
            try older()
            #expect(try await save(clients[0], edit, replacing: draft, at: deletion) == .kept)
            #expect(try await entry(clients[0])?.presentSince == deletion)
            try older()
            try await database.write {
                try $0.execute(sql: """
                    CREATE TABLE kept_row AS SELECT * FROM personal_devotionals;
                    DELETE FROM personal_devotionals;
                    UPDATE personal_sync_ledger SET deleted_at = present_since + 1 WHERE item_key = 'w'
                    """)
            }
            #expect(try await save(clients[0], draft, replacing: edit, at: deletion + 1_000) == .awaitsItsWriting)
            try await database.write { try $0.execute(sql: "INSERT INTO personal_devotionals SELECT * FROM kept_row") }
            #expect(try await entry(clients[0])?.presentSince == deletion + 1_000)
        }
    }

    /// The document is sent either way, in the same requests.
    @Test func recordingASaveSendsNothingMore() async throws {
        var sent: [[[String]]] = []
        for recorded in [true, false] {
            let store = CountingStore()
            try await withClients(store: store) { clients in
                let (a, b) = (clients[0], clients[1])
                try await pass([a, b], at: deletion)
                _ = store.takeWrites()
                if recorded { try await save(b, edit, replacing: draft, at: deletion + 1_000) }
                else { try write(b, edit, replacing: draft, at: deletion + 1_000) }
                var writes: [[String]] = []
                for client in [b, a, b, a] {
                    try await pass([client], at: deletion + 5_000)
                    writes.append(store.takeWrites())
                }
                sent.append(writes)
            }
        }
        #expect(sent[0] == sent[1])
        #expect(sent[0].first?.contains(path) == true)
        #expect(sent[0].suffix(2).allSatisfy { $0.isEmpty })
    }
}
