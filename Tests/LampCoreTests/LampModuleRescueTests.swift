import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

@MainActor
struct LampModuleRescueTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let first = 1_001_001
    private let deletion: Int64 = 1_800_000_000_000
    private let path = "Notes/study.lamp"

    private func withClients(
        _ kind: LampModuleKind = .notes, _ body: (Client, Client) async throws -> Void
    ) async throws {
        let local = try Client()
        defer { local.remove() }
        let remote = try Client(sharing: local.store)
        defer { remote.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            try await local.library.createEditableModule(kind: kind, name: "Study", id: "study", renamedAt: 1_000)
            try await body(local, remote)
        }
    }

    // Delete an installed copy. This publishes only the path tombstone,
    // so even an agreed item reaches the decision after the ledger.
    private func deleteElsewhere(_ remote: Client, path: String = "Notes/study.lamp") async throws {
        _ = try await remote.pass()
        try #require(remote.lastOutcome?.installed.contains(path) == true)
        try await remote.library.remove(moduleID: "study")
        try LampSyncRemovedModules.update(inLibraryAt: remote.library.rootURL) { $0.record(path, at: deletion) }
        _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion) { try await remote.pass() }
        try #require(remote.lastOutcome?.tombstoned == [path])
    }

    private func note(_ client: Client, _ offset: Int, _ text: String) async throws {
        try await client.library.setPersonalVerseNote(reference: first + offset, moduleID: "study", content: text)
    }

    private func saveWriting(_ client: Client, _ text: String) async throws {
        try await client.library.savePersonalDevotional(LampDevotional(
            id: "original", moduleID: "study", moduleName: "Study", title: "Dawn", content: text))
    }

    @Test func onlyNewAndEditedNotesMove() async throws {
        try await withClients { a, b in
            try await note(a, 0, "A")
            try await note(a, 1, "B")
            _ = try await a.pass()
            try #require(try await a.library.agreedItems(moduleID: "study")?.seconds.count == 2)
            try await note(a, 1, "B edited")
            try await note(a, 2, "C")
            let before = try await a.library.personalDeletionLedger()
            try await deleteElsewhere(b)
            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally == [path])
            #expect(try await a.library.editableModule(id: "study") == nil)
            #expect(try await a.library.verseNotes(reference: first).isEmpty)
            #expect(try await a.library.verseNotes(reference: first + 1).map(\.content) == ["B edited"])
            #expect(try await a.library.verseNotes(reference: first + 2).map(\.content) == ["C"])
            let after = try await a.library.personalDeletionLedger()
            for verse in first...first + 2 {
                let key = "study:\(verse)"
                #expect(after.entry(.note, key) == before.entry(.note, key))
            }
            let notice = try #require(a.lastResult?.rescued.first)
            #expect(notice.moduleName == "Study" && notice.kind == .notes && notice.noteCount == 2)
            #expect(!notice.appended && !notice.droppedPictures)
        }
    }

    @Test func writingGetsANewIDAndPicturesButLeavesItsWorkspace() async throws {
        try await withClients(.devotional) { a, b in
            _ = try await a.pass()
            let root = a.library.rootURL
            let media = root.appendingPathComponent("Media/Devotionals")
            let folder = media.appendingPathComponent("original")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("sun.png"))
            try Data([2]).write(to: folder.appendingPathComponent("moon.png"))
            let text = "Text ![Sun](lamp-media://original/sun.png) ![Moon](media/m)"
            let blocks = try JSONSerialization.data(withJSONObject: [
                ["type": "paragraph", "content": ["text": text]]
            ])
            try await a.library.savePersonalDevotional(LampDevotional(
                id: "original", moduleID: "study", moduleName: "Study", title: "Dawn", content: text,
                contentJSON: String(decoding: blocks, as: UTF8.self),
                footnotes: "[Sun](lamp-media://original/sun.png)",
                mediaJSON: #"[{"id":"m","filename":"moon.png","future":1}]"#))
            let documents = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
            let reviews = LampWritingReviewStore(rootURL: root)
            try reviews.save(LampWritingReview(writingID: "original"))
            try #require(try documents.write(Data([3]), writingID: "original", name: "Outline.md", replacing: nil))
            try await deleteElsewhere(b, path: "Writing/study.lamp")
            _ = try await a.pass()
            try #require(a.lastOutcome?.deletedLocally == ["Writing/study.lamp"])
            let saved = try #require(try await a.library.personalDevotionals().first)
            #expect(UUID(uuidString: saved.id) != nil)
            #expect(try await a.library.personalDevotional(id: "original") == nil)
            #expect(saved.content == "Text ![Sun](lamp-media://\(saved.id)/sun.png) ![Moon](media/m)")
            #expect(saved.contentJSON != nil && saved.displayMarkdown == saved.content)
            #expect(saved.footnotes == "[Sun](lamp-media://\(saved.id)/sun.png)")
            #expect(saved.mediaJSON?.contains("future") == true)
            #expect(try Data(contentsOf: media.appendingPathComponent("\(saved.id)/sun.png")) == Data([1]))
            #expect(try Data(contentsOf: media.appendingPathComponent("\(saved.id)/moon.png")) == Data([2]))
            #expect(try Data(contentsOf: documents.url(writingID: "original", name: "Outline.md")) == Data([3]))
            #expect(try FileManager.default.fileExists(atPath: reviews.url(writingID: "original").path))
            #expect(!FileManager.default.fileExists(atPath: documents.folderURL(writingID: saved.id).path))
            let notice = try #require(try await a.library.pendingRescueNotices().first)
            #expect(notice.kind == .devotional && notice.writingTitles == ["Dawn"])
            #expect(notice.workspaceStayedUnderOldID && !notice.droppedPictures)
            #expect(a.lastResult?.rescued == [notice])
        }
    }

    @Test func aThirdLibraryGetsOnlyTheRescuedWritingAndSettles() async throws {
        try await withClients(.devotional) { a, b in
            let c = try Client(sharing: a.store)
            defer { c.remove() }
            try await saveWriting(a, "Agreed")
            _ = try await a.pass()
            try await c.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1_000)
            _ = try await c.pass()
            try #require(try await c.library.agreedItems(moduleID: "study")?.seconds.count == 1)
            try await saveWriting(a, "Offline")
            try await deleteElsewhere(b, path: "Writing/study.lamp")
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
                // C first sees the tombstone together with the new presence.
                // Reusing the old key would make C's module later than the tombstone.
                _ = try await a.pass()
                try #require(a.lastResult?.rescued.count == 1)
                _ = try await a.pass()
                try #require(a.lastOutcome?.uploaded.contains("Writing/writing.lamp") == true)
                _ = try await c.pass()
                #expect(c.lastOutcome?.deletedLocally == ["Writing/study.lamp"])
                #expect(try await c.library.editableModule(id: "study") == nil)
                for _ in 0..<4 {
                    for client in [a, b, c] {
                        _ = try await client.pass()
                        try #require(client.lastOutcome?.failures.isEmpty == true)
                    }
                }
                let rescued = try #require(try await a.library.personalDevotionals().first)
                #expect(rescued.id != "original")
                for client in [a, b, c] {
                    #expect(try await client.library.editableModule(id: "study") == nil)
                    #expect(try await client.library.installedModules().allSatisfy { $0.id != "study" })
                    #expect(try await client.library.personalDevotionals().map(\.id) == [rescued.id])
                    #expect(try await client.library.personalDevotionals().map(\.content) == ["Offline"])
                }
                #expect(try await c.library.pendingRescueNotices().isEmpty)
                #expect(a.store.body(at: "Writing/study.lamp") == nil)
                for _ in 0..<2 {
                    for client in [a, b, c] { try await client.expectQuietPass() }
                }
            }
        }
    }

    @Test func appendingKeepsBothNotesAndReportsAnOccupiedPicture() async throws {
        try await withClients { a, b in
            _ = try await a.pass()
            let root = a.library.rootURL
            let existing = try #require(LampLibrary.noteMediaFolderURL(rootURL: root, reference: first))
            let module = root.appendingPathComponent("Media/Notes/module-study")
            for folder in [existing, module] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try Data([1]).write(to: existing.appendingPathComponent("pic.png"))
            try Data([2]).write(to: module.appendingPathComponent("pic.png"))
            try await a.library.setPersonalVerseNote(reference: first, title: "Mine", content: "Before[^1]",
                verseReferences: [first + 1], footnotes: [.init(id: "1", content: "First")])
            try await a.library.setPersonalVerseNote(reference: first, moduleID: "study",
                title: "Second", content: "After[^1] ![View](media/p)", verseReferences: [first + 2],
                footnotes: [.init(id: "1", content: "Next")], mediaJSON: #"[{"id":"p","filename":"pic.png"}]"#)
            try await deleteElsewhere(b)
            _ = try await a.pass()
            let saved = try #require(try await a.library.verseNotes(reference: first).first)
            #expect(saved.title == "Mine")
            #expect(saved.content == "Before[^1]\n\n---\n\nSecond\n\nAfter[^1-copy] View")
            #expect(saved.verseReferences == [first + 1, first + 2])
            #expect(saved.footnotes.map(\.id) == ["1", "1-copy"])
            #expect(try Data(contentsOf: existing.appendingPathComponent("pic.png")) == Data([1]))
            let notice = try #require(try await a.library.pendingRescueNotices().first)
            #expect(notice.appended && notice.droppedPictures)
        }
    }

    @Test func noticeLastsUntilAcknowledged() async throws {
        try await withClients { a, b in
            _ = try await a.pass()
            try await note(a, 0, "Offline")
            try await deleteElsewhere(b)
            _ = try await a.pass()
            let notice = try #require(a.lastResult?.rescued.first)
            let reopened = LampLibrary(rootURL: a.library.rootURL)
            #expect(try await reopened.pendingRescueNotices() == [notice])
            try await reopened.acknowledgeRescueNotice(id: UUID())
            #expect(try await reopened.pendingRescueNotices() == [notice])
            try await reopened.acknowledgeRescueNotice(id: notice.id)
            #expect(try await LampLibrary(rootURL: a.library.rootURL).pendingRescueNotices().isEmpty)
            #expect(try await a.library.verseNotes(reference: first).map(\.content) == ["Offline"])
        }
    }

    @Test func missingAgreementKeepsEveryRow() async throws {
        try await withClients { a, b in
            try await note(a, 0, "A")
            try await note(a, 1, "B")
            _ = try await a.pass()
            try await deleteElsewhere(b)
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { try $0.execute(sql: "DELETE FROM agreed_module_exports") }
            try #require(try await a.library.agreedItems(moduleID: "study") == nil)
            _ = try await a.pass()
            #expect(try await a.library.verseNotes().map(\.content).sorted() == ["A", "B"])
            #expect(a.lastResult?.rescued.first?.noteCount == 2)
        }
    }

    @Test func pendingConflictSurvivesMatchingDigest() async throws {
        try await withClients { a, b in
            let peer = try Client()
            defer { peer.remove() }
            try await peer.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1_000)
            try await note(a, 0, "Here")
            try await note(peer, 0, "Other")
            let file = a.root.appendingPathComponent("study.lamp")
            try await peer.library.editableModuleArchive(id: "study").write(to: file)
            _ = try await a.library.setAsideSyncConflicts(from: file)
            try #require(try await a.library.pendingSyncConflicts().count == 1)
            _ = try await a.pass()
            let agreed = try #require(try await a.library.agreedItems(moduleID: "study"))
            let bytes = try await a.library.editableModuleArchive(id: "study")
            try #require(agreed.digest == LampSyncContentRevision.digest(for: bytes))
            try #require(agreed.seconds.isEmpty)
            try await deleteElsewhere(b)
            _ = try await a.pass()
            #expect(try await a.library.verseNotes(reference: first).map(\.content) == ["Here"])
            #expect(a.lastResult?.rescued.first?.noteCount == 1)
        }
    }

    @Test func failedNoticeRollsBackRescueAndRemoval() async throws {
        try await withClients { a, b in
            _ = try await a.pass()
            let root = a.library.rootURL
            let folder = root.appendingPathComponent("Media/Notes/module-study")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let source = folder.appendingPathComponent("view.png")
            try Data([1]).write(to: source)
            let destination = try #require(LampLibrary.noteMediaFolderURL(rootURL: root, reference: first))
                .appendingPathComponent("view.png")
            try await a.library.setPersonalVerseNote(reference: first, moduleID: "study", content: "Offline",
                mediaJSON: #"[{"id":"v","filename":"view.png"}]"#)
            try await deleteElsewhere(b)
            let before = try await a.library.personalDeletionLedger()
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER reject_notice BEFORE INSERT ON rescue_notices
                    BEGIN SELECT RAISE(ABORT, 'rescue interrupted'); END
                    """)
            }
            _ = try await a.pass()
            #expect(a.lastOutcome?.failures.contains { $0.contains(path) } == true)
            #expect(a.lastOutcome?.deletedLocally.isEmpty == true)
            #expect(a.lastResult?.rescued.isEmpty == true)
            #expect(try await a.library.editableModule(id: "study") != nil)
            #expect(try await a.library.verseNotes(reference: first, moduleID: "study").map(\.content) == ["Offline"])
            #expect(try await a.library.verseNotes().isEmpty)
            #expect(try await a.library.pendingRescueNotices().isEmpty)
            #expect(try await a.library.personalDeletionLedger() == before)
            #expect(try Data(contentsOf: source) == Data([1]))
            #expect(!FileManager.default.fileExists(atPath: destination.path))
            try await db.write { try $0.execute(sql: "DROP TRIGGER reject_notice") }
            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally == [path])
            #expect(try Data(contentsOf: destination) == Data([1]))
        }
    }

    @Test func anAgreedItemGoesWithoutNotice() async throws {
        try await withClients { a, b in
            try await note(a, 0, "Agreed")
            _ = try await a.pass()
            try #require(try await a.library.agreedItems(moduleID: "study")?.seconds.count == 1)
            let before = try await a.library.personalDeletionLedger()
            try await deleteElsewhere(b)
            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally == [path])
            #expect(try await a.library.editableModule(id: "study") == nil)
            #expect(try await a.library.verseNotes().isEmpty)
            #expect(try await a.library.personalDeletionLedger() == before)
            #expect(try await a.library.pendingRescueNotices().isEmpty)
            #expect(a.lastResult?.rescued.isEmpty == true)
        }
    }
}
