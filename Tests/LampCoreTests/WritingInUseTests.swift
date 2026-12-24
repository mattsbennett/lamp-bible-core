import Foundation
import GRDB
@testable import LampCore
import LampModuleKit
import Testing

/// A writing's files are left alone while anyone is using them, however late
/// they started, however soon they stopped, and whoever couldn't say.
@Suite(.serialized) @MainActor
struct WritingInUseTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let deletion: Int64 = 1_900_000_000_000
    private let mine = LampPersonalModule.writing

    private func withClient(_ body: (Client) async throws -> Void) async throws {
        let a = try Client()
        defer { a.remove() }
        try await a.hasSyncedBefore()
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) { try await body(a) }
    }

    private func save(_ a: Client, module: String? = nil) async throws {
        try await a.library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: module ?? mine.id, moduleName: "Writing", title: "Dawn", content: "Dawn",
            mediaJSON: #"[{"id":"s","type":"image","filename":"sun.png"}]"#))
    }

    private func pictureFolder(_ a: Client) -> URL {
        a.library.rootURL.appendingPathComponent("Media/Devotionals/w", isDirectory: true)
    }

    /// A deck, a picture, a document and its marks, all from long before the
    /// deletion.
    private func files(_ a: Client) throws {
        let root = a.library.rootURL
        var deck = LampPresentationDeck(title: "Dawn", slides: [
            .init(layout: .scripture, blocks: [.init(kind: .title, text: "Dawn")]),
        ])
        deck.source = .init(kind: .writing, id: "w")
        let url = try LampPresentationDeckStore(rootURL: root).save(deck)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: url.path)
        try FileManager.default.createDirectory(at: pictureFolder(a), withIntermediateDirectories: true)
        try Data([1]).write(to: pictureFolder(a).appendingPathComponent("sun.png"))
        try LampWritingDocumentStore(rootURL: a.documentsRoot)
            .write(Data([3]), writingID: "w", name: "Outline.md", replacing: nil)
        try LampWritingReviewStore(rootURL: root).save(
            LampWritingReview(writingID: "w").markingAssistantChange(from: "One", to: "One more"))
    }

    /// Which of them are still here.
    private func left(_ a: Client, under id: String = "w") throws -> [String] {
        let root = a.library.rootURL
        let sun = root.appendingPathComponent("Media/Devotionals/\(id)/sun.png")
        return [
            try LampPresentationDeckStore(rootURL: root).decks().contains { $0.source?.id == id } ? "deck" : nil,
            FileManager.default.fileExists(atPath: sun.path) ? "picture" : nil,
            try LampWritingDocumentStore(rootURL: a.documentsRoot).documents(writingID: id).isEmpty ? nil : "document",
            FileManager.default.fileExists(atPath: try LampWritingReviewStore(rootURL: root).url(writingID: id).path)
                ? "marks" : nil,
        ].compactMap(\.self)
    }

    private let all = ["deck", "picture", "document", "marks"]

    private func ledger() throws -> LampPersonalDeletionLedger {
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, "w", at: deletion)
        return ledger
    }

    private func database(_ a: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: a.library.rootURL).path)
    }

    /// An editor can open on a writing after the sync began and before its
    /// deletion arrives.
    @Test func anEditorOpenedAsTheDeletionArrivesKeepsItsDeck() async throws {
        try await withClient { a in
            try await save(a)
            try files(a)
            try await a.store.seed(.init(personalDeletions: ledger().encoded()))
            let rows = try database(a)
            _ = try await a.pass(openWritings: {
                let here = (try? rows.read {
                    try String.fetchAll($0, sql: "SELECT id FROM personal_devotionals")
                })?.isEmpty == false
                return here ? [] : ["w"]
            })
            try #require(try await a.library.heldWriting(id: "w") == nil)
            #expect(try left(a) == all)
            _ = try await a.pass(openWritings: { [] })
            #expect(try left(a) == [])
        }
    }

    /// While the client can't say what it is using, nothing of a writing
    /// without a row goes, here or on the server, or is sent there as it
    /// stands, whether or not anyone recorded a deletion.
    @Test(arguments: [true, false])
    func nothingGoesWhileTheClientCannotSay(deletionRecorded: Bool) async throws {
        try await withClient { a in
            try await save(a)
            try files(a)
            _ = try await a.pass(syncsWorkspaceFiles: true, openWritings: { [] })
            let members = a.store.paths.filter { path in
                [.devotionalMedia, .writingDocument, .writingReview, .deck]
                    .contains(LampSyncFolderLayout.kind(of: path))
            }
            try #require(members.count == 4, "\(a.store.paths)")
            let rows = try database(a)
            try await rows.write { try $0.execute(sql: "DELETE FROM personal_devotionals") }
            if deletionRecorded {
                try await a.library.mergePersonalDeletionLedger(ledger())
            } else {
                try await rows.write { try $0.execute(sql: "DELETE FROM personal_sync_ledger") }
            }
            let added = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "Notes.md")
            if !deletionRecorded {
                try LampWritingDocumentStore(rootURL: a.documentsRoot)
                    .write(Data([4]), writingID: "w", name: "Notes.md", replacing: nil)
            }
            for _ in 0..<2 {
                _ = try await a.pass(syncsWorkspaceFiles: true, openWritings: { nil })
                #expect(a.store.body(at: added) == nil)
                #expect(try left(a) == all)
                #expect(a.lastOutcome?.tombstoned.isEmpty == true)
                #expect(members.allSatisfy { a.store.body(at: $0) != nil })
            }
            _ = try await a.pass(syncsWorkspaceFiles: true, openWritings: { [] })
            #expect(try left(a) == (deletionRecorded ? [] : all))
            #expect((a.store.body(at: added) != nil) == !deletionRecorded)
            #expect(members.allSatisfy { a.store.body(at: $0) == nil } == deletionRecorded)
        }
    }

    /// The module was deleted on another device, taking a writing whose words
    /// had all been sent. A chat on it began before, and ends as it goes.
    @Test(arguments: [["w"], ["W"], nil] as [Set<String>?])
    func aUseThatEndsAsTheModuleGoesStillKeepsTheFiles(earlier: Set<String>?) async throws {
        try await withClient { a in
            _ = try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1_000)
            try await save(a, module: "study")
            try files(a)
            let rows = try database(a)
            try await rows.write { try $0.execute(sql: "DELETE FROM personal_devotionals") }
            #expect(try await a.library.removeEditableModuleDeletedElsewhere(
                id: "study", kind: .devotional, ifUnchangedSince: nil, writingsRemovedByLedger: ["w"],
                inUse: earlier, asking: { [] }))
            #expect(try left(a) == all)
        }
    }

    enum Other: CaseIterable { case uses, cannotSay }

    /// Another editor on a writing whose module has gone, or a chat in its
    /// folder, keeps the documents it is reading. The recovered writing gets
    /// them at the first pass with nobody there.
    @Test(arguments: Other.allCases)
    func aRecoveryLeavesTheFilesToWhoeverElseHasThem(other: Other) async throws {
        try await withClient { a in
            try files(a)
            let draft = LampDevotional(id: "w", moduleID: "lost", moduleName: "Lost", title: "Dawn", content: "After")
            let recovery = try await a.library.recoverWriting(
                draft, savedAt: nil, reserving: { _ in true }, inUse: { other == .uses ? ["w"] : nil })
            let new = try #require(recovery?.writing.id)
            #expect(try left(a) == all)
            _ = try await a.pass(openWritings: { other == .uses ? ["w"] : nil })
            #expect(try left(a) == all)
            _ = try await a.pass(openWritings: { [] })
            #expect(try left(a).filter { $0 != "deck" } == [])
            #expect(try left(a, under: new).filter { $0 != "deck" } == ["picture", "document", "marks"])
        }
    }

    /// With nobody else there they go at once.
    @Test func aRecoveryTakesTheFilesNobodyElseIsUsing() async throws {
        try await withClient { a in
            try files(a)
            let draft = LampDevotional(id: "w", moduleID: "lost", moduleName: "Lost", title: "Dawn", content: "After")
            let recovery = try await a.library.recoverWriting(
                draft, savedAt: nil, reserving: { _ in true }, inUse: { ["another"] })
            let new = try #require(recovery?.writing.id)
            #expect(try left(a, under: new).filter { $0 != "deck" } == ["picture", "document", "marks"])
        }
    }

    /// Files a rescued copy has still to be given stay when their writing is
    /// deleted here. A writing saved again under its old ID normally ends the
    /// link, so this one is put in the table by hand.
    @Test func aDeleteHereLeavesWhatACopyStillNeeds() async throws {
        try await withClient { a in
            _ = try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1_000)
            try await save(a, module: "study")
            try await a.library.savePersonalDevotional(LampDevotional(
                id: "new", moduleID: mine.id, moduleName: mine.name, title: "Dawn", content: "Dawn"))
            try files(a)
            let rows = try database(a)
            try await rows.write {
                try $0.execute(sql: "INSERT INTO writing_workspace_copies (old_id, new_id) VALUES ('w', 'new')")
            }
            try await a.library.deleteEditableModuleWriting(moduleID: "study", id: "w")
            #expect(try left(a) == all)
            try await rows.write { try $0.execute(sql: "UPDATE writing_workspace_copies SET complete = 1") }
            _ = try await a.pass(openWritings: { [] })
            #expect(try left(a) == [])
        }
    }
}
