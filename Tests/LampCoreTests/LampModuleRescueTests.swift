import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

@MainActor
struct LampModuleRescueTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let first = 1_001_001
    private let deletion: Int64 = 4_000_000_000_000
    private let path = "Notes/study.lamp"

    private func withClients(
        _ kind: LampModuleKind = .notes, listsRevisions: Bool = true,
        _ body: (Client, Client) async throws -> Void
    ) async throws {
        let local = try Client(sharing: .init(listsRevisions: listsRevisions))
        defer { local.remove() }
        let remote = try Client(sharing: local.store)
        defer { remote.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            try await local.library.createEditableModule(kind: kind, name: "Study", id: "study", renamedAt: 1_000)
            for client in [local, remote] { try await client.hasSyncedBefore() }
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

    @Test func editorWritingRecordsOnlyAFreshPresence() async throws {
        try await withClients(.devotional) { a, _ in
            let library = a.library
            try await saveWriting(a, "Before")
            try await library.deleteEditableModule(id: "study")
            // As a deletion on another device leaves it. Nothing deleted here
            // is recovered.
            try await DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: library.rootURL).path).write {
                try $0.execute(sql: "UPDATE absent_writings SET deleted_here = 0")
            }
            try #require(try await library.heldWriting(id: "original") == nil)
            var expected = try await library.personalDeletionLedger()
            let draft = LampDevotional(id: "original", moduleID: "study", moduleName: "Study",
                                       title: "Dawn", content: "After")
            let result = try #require(try await library.recoverWriting(draft, savedAt: nil))
            let saved = result.writing
            #expect(saved.id != draft.id && UUID(uuidString: saved.id) != nil)
            #expect(saved.moduleID == LampPersonalModule.writing.id && saved.content == "After")
            #expect(try await library.personalDevotional(id: saved.id) == saved)
            let after = try await library.personalDeletionLedger()
            #expect(after.entry(.devotional, draft.id) == expected.entry(.devotional, draft.id))
            let stamp = try #require(after.entry(.devotional, saved.id)?.presentSince)
            expected.recordPresence(.devotional, saved.id, at: stamp)
            #expect(after == expected)
            #expect(try await library.pendingRescueNotices().isEmpty)
        }
    }

    @Test func editorWritingCopiesPicturesAndRewritesLinks() async throws {
        try await withClients(.devotional) { a, _ in
            let library = a.library
            let media = library.rootURL.appendingPathComponent("Media/Devotionals")
            let folder = media.appendingPathComponent("draft")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("sun.png"))
            try Data([2]).write(to: folder.appendingPathComponent("moon.png"))
            try await library.deleteEditableModule(id: "study")
            let draft = LampDevotional(
                id: "draft", moduleID: "study", moduleName: "Study", title: "Dawn",
                content: "![Sun](lamp-media://draft/sun.png) ![Moon](media/m) ![Star](media/s)",
                footnotes: "[Sun](lamp-media://draft/sun.png)",
                mediaJSON: #"[{"id":"m","filename":"moon.png"},{"id":"s","filename":"star.png"}]"#)
            let result = try #require(try await library.recoverWriting(draft, savedAt: nil))
            let saved = result.writing
            #expect(result.droppedPictures)
            #expect(saved.content == "![Sun](lamp-media://\(saved.id)/sun.png) ![Moon](media/m) Star")
            #expect(saved.footnotes == "[Sun](lamp-media://\(saved.id)/sun.png)")
            #expect(saved.mediaJSON?.contains("star.png") == false)
            #expect(try Data(contentsOf: media.appendingPathComponent("\(saved.id)/sun.png")) == Data([1]))
            #expect(try Data(contentsOf: media.appendingPathComponent("\(saved.id)/moon.png")) == Data([2]))
            #expect(result.updatingLinks(in: draft.content + " later") == saved.content + " later")
        }
    }

    @Test func editorWritingLeavesAnotherOwnersPicturesAlone() async throws {
        try await withClients(.devotional) { a, _ in
            let library = a.library
            try await library.deleteEditableModule(id: "study")
            let mine = LampPersonalModule.writing
            _ = try await library.savePersonalDevotional(LampDevotional(
                id: "old", moduleID: mine.id, moduleName: mine.name, title: "Other", content: "Other"))
            let folder = library.rootURL.appendingPathComponent("Media/Devotionals/old")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([3]).write(to: folder.appendingPathComponent("photo.png"))
            let draft = LampDevotional(id: "old", moduleID: "study", moduleName: "Study", title: "Draft",
                                       content: "![Caption](lamp-media://old/photo.png)")
            let result = try #require(try await library.recoverWriting(draft, savedAt: nil))
            #expect(result.droppedPictures && result.writing.content == "Caption")
            #expect(try await library.personalDevotional(id: "old")?.content == "Other")
        }
    }

    private func rescueDawn(_ a: Client) async throws -> (held: Date, copy: LampDevotional) {
        let folder = a.library.rootURL.appendingPathComponent("Media/Devotionals/original")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("sun.png"))
        try await saveWriting(a, "Before ![Sun](lamp-media://original/sun.png)")
        let held = try #require(try await a.library.heldWriting(id: "original")?.lastModified)
        try await remove(a, kind: .devotional)
        try #require(!FileManager.default.fileExists(atPath: folder.path))
        let copy = try #require(try await a.library.personalDevotionals().first)
        return (held, copy)
    }

    private func dawn(_ text: String = "After ![Sun](lamp-media://original/sun.png)") -> LampDevotional {
        LampDevotional(id: "original", moduleID: "study", moduleName: "Study", title: "Dawn", content: text)
    }

    @Test func editorFollowsRescuedWritingAndKeepsItsPictures() async throws {
        try await withClients(.devotional) { a, _ in
            let (held, copy) = try await rescueDawn(a)
            let notices = try await a.library.pendingRescueNotices()
            try #require(notices.count == 1 && notices.first?.writingIDs == [copy.id])
            var ledger = try await a.library.personalDeletionLedger()
            let result = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
                try #require(try await a.library.recoverWriting(dawn(), savedAt: held.addingTimeInterval(0.5)))
            }
            #expect(result.destination == .rescuedCopy && !result.droppedPictures)
            #expect(result.writing.id == copy.id)
            #expect(result.writing.content == "After ![Sun](lamp-media://\(copy.id)/sun.png)")
            #expect(try await a.library.personalDevotionals() == [result.writing])
            #expect(try await a.library.pendingRescueNotices() == notices)
            let file = a.library.rootURL.appendingPathComponent("Media/Devotionals/\(copy.id)/sun.png")
            #expect(try Data(contentsOf: file) == Data([1]))
            let after = try await a.library.personalDeletionLedger()
            let stamp = try #require(after.entry(.devotional, copy.id)?.presentSince)
            #expect(stamp > (ledger.entry(.devotional, copy.id)?.presentSince ?? 0))
            ledger.recordPresence(.devotional, copy.id, at: stamp)
            #expect(after == ledger)
        }
    }

    @Test func editedRescueGetsANeighbourWithPictures() async throws {
        try await withClients(.devotional) { a, _ in
            let (held, copy) = try await rescueDawn(a)
            try await a.library.savePersonalDevotional(LampDevotional(
                id: copy.id, moduleID: copy.moduleID, moduleName: copy.moduleName, title: "Dawn", content: "Other edit"))
            let result = try #require(try await a.library.recoverWriting(dawn(), savedAt: held))
            let id = result.writing.id
            #expect(result.destination == .besideRescuedCopy && id != copy.id && id != "original")
            #expect(try await a.library.personalDevotional(id: copy.id)?.content == "Other edit")
            #expect(try await a.library.personalDevotionals().count == 2)
            #expect(!result.droppedPictures && result.writing.content == "After ![Sun](lamp-media://\(id)/sun.png)")
            let file = a.library.rootURL.appendingPathComponent("Media/Devotionals/\(id)/sun.png")
            #expect(try Data(contentsOf: file) == Data([1]))
        }
    }

    @Test func olderHeldWritingDoesNotReplaceTheRescue() async throws {
        try await withClients(.devotional) { a, _ in
            let (held, copy) = try await rescueDawn(a)
            let result = try #require(try await a.library.recoverWriting(dawn(), savedAt: held.addingTimeInterval(-1)))
            #expect(result.destination == .besideRescuedCopy && result.writing.id != copy.id)
            #expect(try await a.library.personalDevotional(id: copy.id) == copy)
        }
    }

    @Test func editorSweepsOnlyUnclaimedPicturesAfterRecovery() async throws {
        try await withClients(.devotional) { a, _ in
            let (held, copy) = try await rescueDawn(a)
            let media = a.library.rootURL.appendingPathComponent("Media/Devotionals")
            let folder = media.appendingPathComponent("original")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([2]).write(to: folder.appendingPathComponent("moon.png"))
            let draft = dawn("![Moon](lamp-media://original/moon.png)")
            let result = try #require(try await a.library.recoverWriting(draft, savedAt: held))
            #expect(!result.droppedPictures && result.writing.id == copy.id)
            #expect(try Data(contentsOf: media.appendingPathComponent("\(copy.id)/moon.png")) == Data([2]))
            #expect(!FileManager.default.fileExists(atPath: folder.path))

            try await a.library.savePersonalDevotional(LampDevotional(
                id: "original", moduleID: copy.moduleID, moduleName: copy.moduleName, title: "Other", content: "Owner"))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let claimed = folder.appendingPathComponent("private.png")
            try Data([3]).write(to: claimed)
            let other = dawn("![Private](lamp-media://original/private.png)")
            let beside = try #require(try await a.library.recoverWriting(other, savedAt: held))
            #expect(beside.droppedPictures && beside.writing.content == "Private")
            #expect(try Data(contentsOf: claimed) == Data([3]))
        }
    }

    @Test func repeatingRecoveryOnAnEmptyVerseReplacesTheDraft() async throws {
        try await withClients { a, _ in
            try await remove(a)
            let draft = LampVerseNote(moduleID: "study", reference: first, content: "First")
            let saved = try #require(try await a.library.recoverNote(draft))
            #expect(!saved.appended && saved.note.content == "First")
            let revision = LampVerseNote(moduleID: "study", reference: first, content: "Second")
            let repeated = try #require(try await a.library.recoverNote(revision))
            #expect(!repeated.appended)
            #expect(repeated.note.lastModified > saved.note.lastModified)
            #expect(try await a.library.verseNotes(reference: first).map(\.content) == ["Second"])
        }
    }

    private func recover(_ a: Client, _ text: String, moduleID: String = "study") async throws -> LampVerseNote {
        let draft = LampVerseNote(moduleID: moduleID, reference: first, content: text)
        let saved = try #require(try await a.library.recoverNote(draft))
        #expect(try await a.library.verseNotes(reference: first) == [saved.note])
        return saved.note
    }

    private func versePicture(_ a: Client) throws -> URL {
        let folder = try #require(LampLibrary.noteMediaFolderURL(rootURL: a.library.rootURL, reference: first))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("sun.png")
        try Data([42]).write(to: file)
        return file
    }

    private let picture = #"[{"id":"p","filename":"sun.png"}]"#

    private func checkPicture(_ note: LampVerseNote, at file: URL) throws {
        let json = try #require(note.mediaJSON)
        let entries = try JSONDecoder().decode([[String: String]].self, from: Data(json.utf8))
        #expect(entries == [["id": "p", "filename": "sun.png"]])
        #expect(try Data(contentsOf: file) == Data([42]))
    }

    @Test func repeatingRecoveryKeepsTheNoteBeforeTheDivider() async throws {
        try await withClients { a, _ in
            try await remove(a)
            let file = try versePicture(a)
            let original = try #require(try await a.library.setPersonalVerseNote(
                reference: first, title: "Mine", content: "![Sun](media/p)[^1]",
                verseReferences: [first, first + 1], footnotes: [.init(id: "1", kind: "x", content: "See")],
                mediaJSON: picture))
            let draft = LampVerseNote(moduleID: "study", reference: first, content: "First",
                                      verseReferences: [first + 2], footnotes: [.init(id: "2", content: "Old")])
            let saved = try #require(try await a.library.recoverNote(draft))
            #expect(saved.appended && saved.note.lastModified > original.lastModified)
            let repeated = try await recover(a, "Second")
            #expect(repeated.title == "Mine")
            #expect(repeated.content == "![Sun](media/p)[^1]\n\n---\n\nSecond")
            #expect(repeated.verseReferences == [first, first + 1])
            #expect(repeated.footnotes == original.footnotes)
            try checkPicture(repeated, at: file)
        }
    }

    @Test func recoveryAfterAnEditReplacesOnlyItsNewAppend() async throws {
        try await withClients { a, _ in
            try await remove(a)
            let saved = try await recover(a, "First")
            let edited = try #require(try await a.library.setPersonalVerseNote(
                reference: first, content: saved.content + " with my edit"))
            try #require(edited.lastModified > saved.lastModified)
            let second = try await recover(a, "Second")
            #expect(second.content == "First with my edit\n\n---\n\nSecond")
            #expect(second.lastModified > edited.lastModified)
            let third = try await recover(a, "Third")
            #expect(third.content == "First with my edit\n\n---\n\nThird")
            #expect(third.lastModified > second.lastModified)
        }
    }

    @Test func recoveriesFromTwoModulesKeepEachOthersDrafts() async throws {
        try await withClients { a, _ in
            try await remove(a)
            let one = try await recover(a, "One")
            let two = try await recover(a, "Two", moduleID: "other")
            #expect(two.content == "One\n\n---\n\nTwo")
            let revised = try await recover(a, "Two revised", moduleID: "other")
            #expect(revised.content == "One\n\n---\n\nTwo revised")
            let last = try await recover(a, "One revised")
            #expect(last.content == "One\n\n---\n\nTwo revised\n\n---\n\nOne revised")
            #expect(one.lastModified < two.lastModified && two.lastModified < revised.lastModified)
            #expect(revised.lastModified < last.lastModified)
        }
    }

    @Test func ledgerDeletionForgetsTheRecoveryAndItsSnapshot() async throws {
        try await withClients { a, _ in
            try await remove(a)
            try await a.library.setPersonalVerseNote(reference: first, content: "Mine")
            let saved = try await recover(a, "First")
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try #require(try await links(db) == ["study:\(first)"])
            var ledger = try await a.library.personalDeletionLedger()
            ledger.recordDeletion(.note, saved.id, at: deletion)
            try await a.library.mergePersonalDeletionLedger(ledger)
            try await a.library.applyPersonalDeletionLedger()
            try #require(try await a.library.verseNotes(reference: first).isEmpty)
            #expect(try await links(db).isEmpty)
            let repeated = try await recover(a, "Second")
            #expect(repeated.content == "Second")
        }
    }

    @Test func recoveryAppendsAfterALaterSyncImport() async throws {
        try await withClients { a, b in
            try await remove(a)
            let saved = try await recover(a, "First")
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await b.library.setPersonalVerseNote(reference: first, content: "From sync")
            }
            let document = try await b.library.personalNotesDocument(bookNumber: 1)
            let file = b.root.appendingPathComponent(document.suggestedJSONFilename)
            try document.jsonData.write(to: file)
            _ = try await a.library.importPersonalStudyData(from: file, forSync: true)
            let imported = try #require(try await a.library.verseNotes(reference: first).first)
            try #require(imported.content == "From sync" && imported.lastModified > saved.lastModified)
            let repeated = try await recover(a, "Second")
            #expect(repeated.content == "From sync\n\n---\n\nSecond")
            #expect(repeated.lastModified > imported.lastModified)
        }
    }

    @Test func unreadableRecoverySnapshotAppendsAndRelinks() async throws {
        try await withClients { a, _ in
            try await remove(a)
            try await a.library.setPersonalVerseNote(reference: first, content: "Mine")
            _ = try await recover(a, "First")
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { db in
                try db.execute(sql: "UPDATE rescued_items SET before_json = 'broken' WHERE kind = 'notes' AND module_id = 'study'")
                try #require(db.changesCount == 1)
            }
            let second = try await recover(a, "Second")
            #expect(second.content == "Mine\n\n---\n\nFirst\n\n---\n\nSecond")
            let third = try await recover(a, "Third")
            #expect(third.content == "Mine\n\n---\n\nFirst\n\n---\n\nThird")
        }
    }

    @Test func freshRecoveryKeepsDraftFieldsAndReportsMissingPictures() async throws {
        try await withClients { a, _ in
            try await remove(a)
            let file = try versePicture(a)
            let draft = LampVerseNote(
                moduleID: "study", reference: first, title: "Title", content: "![Sun](media/p)[^1]",
                verseReferences: [first, first + 1], footnotes: [.init(id: "1", kind: "x", content: "See")],
                mediaJSON: picture, lastModified: Date(timeIntervalSince1970: 1234))
            let result = try #require(try await a.library.recoverNote(draft))
            #expect(!result.appended && !result.droppedPictures)
            let saved = try #require(try await a.library.verseNotes(reference: first).first)
            #expect(saved == result.note)
            #expect(saved.title == draft.title && saved.content == draft.content)
            #expect(saved.verseReferences == draft.verseReferences)
            #expect(saved.footnotes == draft.footnotes)
            try checkPicture(saved, at: file)
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            let oldSecond = try await db.read { db in
                try Int.fetchOne(db, sql: "SELECT old_second FROM rescued_items WHERE kind = 'notes' AND module_id = 'study'")
            }
            #expect(oldSecond == 1234)

            let missing = LampVerseNote(moduleID: "study", reference: first + 1, content: "![Sun](media/p)",
                                        mediaJSON: picture)
            let lost = try #require(try await a.library.recoverNote(missing))
            #expect(lost.droppedPictures)
            #expect(lost.note.content == "Sun")
            let json = try #require(lost.note.mediaJSON)
            #expect(try JSONDecoder().decode([[String: String]].self, from: Data(json.utf8)).isEmpty)
            #expect(try await a.library.verseNotes(reference: first + 1) == [lost.note])
        }
    }

    @Test func repeatingRecoveryRenamesACollidingFootnoteOnlyOnce() async throws {
        try await withClients { a, _ in
            try await remove(a)
            let file = try versePicture(a)
            try await a.library.setPersonalVerseNote(reference: first, content: "Mine[^1]",
                                                     footnotes: [.init(id: "1", content: "Original")])
            for text in ["First", "Second"] {
                let draft = LampVerseNote(moduleID: "study", reference: first, content: "\(text)[^1] ![Sun](media/p)",
                                          footnotes: [.init(id: "1", content: text)], mediaJSON: picture)
                let result = try #require(try await a.library.recoverNote(draft))
                #expect(result.appended && !result.droppedPictures)
                let saved = try #require(try await a.library.verseNotes(reference: first).first)
                #expect(saved.content == "Mine[^1]\n\n---\n\n\(text)[^1-copy] ![Sun](media/p)")
                #expect(saved.footnotes == [.init(id: "1", content: "Original"), .init(id: "1-copy", content: text)])
                try checkPicture(saved, at: file)
            }
        }
    }

    @Test func repeatingRecoveryRecordsOnlyMyNotesAndQueuesNoNotice() async throws {
        try await withClients { a, _ in
            try await remove(a)
            var expected = try await a.library.personalDeletionLedger()
            for text in ["First", "Second"] {
                let saved = try await recover(a, text)
                #expect(saved.id == "personal-notes:\(first)")
                let after = try await a.library.personalDeletionLedger()
                let stamp = try #require(after.entry(.note, saved.id)?.presentSince)
                #expect(stamp > (expected.entry(.note, saved.id)?.presentSince ?? 0))
                expected.recordPresence(.note, saved.id, at: stamp)
                #expect(after == expected)
                #expect(try await a.library.pendingRescueNotices().isEmpty)
            }
        }
    }

    @Test(arguments: ["erase", "delete", "remove module again"])
    func recoveryLinkIsClearedByRemoval(_ action: String) async throws {
        try await withClients { a, _ in
            try await remove(a)
            let saved = try await recover(a, "First")
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try #require(try await links(db) == ["study:\(first)"])
            switch action {
            case "erase":
                _ = try await a.library.erasePersonalData(kinds: [.notes])
            case "delete":
                try await a.library.deleteVerseNote(id: saved.id)
            default:
                try await a.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 2)
                try await remove(a)
                #expect(try await a.library.verseNotes(reference: first) == [saved])
            }
            #expect(try await links(db).isEmpty)
        }
    }

    @Test func editorReplacesOnlyWhatTheRescueAppended() async throws {
        try await withClients { a, _ in
            try await a.library.setPersonalVerseNote(reference: first, content: "Existing",
                                                     footnotes: [.init(id: "1", content: "Mine")])
            try await note(a, 0, "Before")
            try await note(a, 1, "Before")
            try await remove(a)
            #expect(try await a.library.verseNotes(reference: first).first?.content == "Existing\n\n---\n\nBefore")
            let notice = try #require(try await a.library.pendingRescueNotices().first)
            try await a.library.acknowledgeRescueNotice(id: notice.id)
            for text in ["After", "After again"] {
                for offset in 0...1 {
                    let draft = LampVerseNote(moduleID: "study", reference: first + offset, content: text)
                    let result = try #require(try await a.library.recoverNote(draft))
                    #expect(result.appended == (offset == 0))
                    #expect(result.note.content == (offset == 0 ? "Existing\n\n---\n\n" + text : text))
                    #expect(result.note.footnotes.map(\.content) == (offset == 0 ? ["Mine"] : []))
                    #expect(try await a.library.verseNotes(reference: first + offset) == [result.note])
                }
            }
        }
    }

    private func studyNote(_ a: Client) async throws -> LampVerseNote {
        try #require(try await a.library.verseNotes(reference: first, moduleID: "study").first)
    }

    /// Another writer's save, dated in the same second as the draft's version
    /// or after it, is what sync rescued.
    @Test(arguments: [true, false], [true, false])
    func aRecoveryKeepsARescuedVersionItsDraftNeverHeld(overMine: Bool, sameSecond: Bool) async throws {
        try await withClients { a, _ in
            if overMine { try await a.library.setPersonalVerseNote(reference: first, content: "Mine") }
            try await note(a, 0, "Held")
            let held = try await studyNote(a)
            if sameSecond {
                try await a.library.saveVerseNote(LampVerseNote(
                    id: held.id, moduleID: "study", reference: first, content: "Newer",
                    lastModified: held.lastModified), preserveLastModified: true)
                try #require(try await studyNote(a).lastModified == held.lastModified)
            } else {
                try await note(a, 0, "Newer")
            }
            try await remove(a)
            let rescued = (overMine ? "Mine\n\n---\n\n" : "") + "Newer"
            try #require(try await a.library.verseNotes(reference: first).map(\.content) == [rescued])

            let draft = LampVerseNote(moduleID: "study", reference: first, content: "Draft")
            let result = try #require(try await a.library.recoverNote(draft, over: held))
            #expect(result.appended && result.note.content == rescued + "\n\n---\n\nDraft")
            #expect(try await a.library.verseNotes(reference: first) == [result.note])
            // The next replaces the draft alone, once it holds that one.
            let more = LampVerseNote(moduleID: "study", reference: first, content: "Draft, and more")
            let next = try #require(try await a.library.recoverNote(more, over: draft))
            #expect(next.appended && next.note.content == rescued + "\n\n---\n\nDraft, and more")
            // One begun where there was no note holds none of these.
            let other = LampVerseNote(moduleID: "study", reference: first, content: "Other")
            let last = try #require(try await a.library.recoverNote(other, over: nil))
            #expect(last.appended && last.note.content == next.note.content + "\n\n---\n\nOther")
        }
    }

    @Test(arguments: [true, false], ["as it was", "dated again", "with a picture", "with a lost picture"])
    func aRecoveryReplacesTheRescueOfTheVersionItsDraftHeld(overMine: Bool, held how: String) async throws {
        try await withClients { a, _ in
            if overMine {
                try await a.library.setPersonalVerseNote(reference: first, content: "Mine[^1]",
                                                         footnotes: [.init(id: "1", content: "My own")])
            }
            let hasPicture = how.hasSuffix("picture")
            if how == "with a picture" {
                let folder = a.library.rootURL.appendingPathComponent("Media/Notes/module-study")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data([42]).write(to: folder.appendingPathComponent("sun.png"))
            }
            try await a.library.setPersonalVerseNote(
                reference: first, moduleID: "study", title: "Title", content: "Held[^1]" + (hasPicture ? " ![Sun](media/p)" : ""),
                verseReferences: [first, first + 1], footnotes: [.init(id: "1", kind: "x", content: " See ")],
                mediaJSON: hasPicture ? picture : nil)
            let held = try await studyNote(a)
            if how == "dated again" {
                try await a.library.saveVerseNote(held)
                try #require(try await studyNote(a).lastModified > held.lastModified)
            }
            try await remove(a)
            let rescued = try #require(try await a.library.verseNotes(reference: first).first)
            try #require(rescued.content.contains("Held") && rescued.content.contains("(media/p)") == (how == "with a picture"))
            let draft = LampVerseNote(moduleID: "study", reference: first, content: "Draft")
            let result = try #require(try await a.library.recoverNote(draft, over: held))
            #expect(result.appended == overMine)
            #expect(result.note.content == (overMine ? "Mine[^1]\n\n---\n\n" : "") + "Draft")
            #expect(try await a.library.verseNotes(reference: first) == [result.note])
        }
    }

    /// A caller that can't say what its draft held replaces any rescue.
    @Test func aRecoveryThatNamesNoVersionReplacesTheRescue() async throws {
        try await withClients { a, _ in
            try await note(a, 0, "Held")
            try await note(a, 0, "Newer")
            try await remove(a)
            #expect(try await recover(a, "Draft").content == "Draft")
        }
    }

    @Test func aRecoveryOfWordsMyNotesAlreadyHasWritesNothing() async throws {
        try await withClients { a, _ in
            try await a.library.setPersonalVerseNote(reference: first, content: "Mine")
            try await note(a, 0, "Held")
            let held = try await studyNote(a)
            try await note(a, 0, "Same")
            try await remove(a)
            let rescued = try await a.library.verseNotes(reference: first)
            let draft = LampVerseNote(moduleID: "study", reference: first, content: "Same")
            let result = try #require(try await a.library.recoverNote(draft, over: held))
            #expect(result.appended && [result.note] == rescued)
            #expect(try await a.library.verseNotes(reference: first) == rescued)
        }
    }

    /// Sync can date the same words later, and the module's own rescue may not be on record.
    @Test(arguments: [true, false])
    func aRecoveryOfWordsDatedAgainWritesNothing(overMine: Bool) async throws {
        try await withClients { a, _ in
            if overMine { try await a.library.setPersonalVerseNote(reference: first, content: "Mine") }
            try await note(a, 0, "Held")
            let held = try await studyNote(a)
            try await note(a, 0, "Same")
            try await remove(a)
            let rescued = try #require(try await a.library.verseNotes(reference: first).first)
            try await a.library.saveVerseNote(LampVerseNote(
                id: rescued.id, reference: first, content: rescued.content,
                lastModified: rescued.lastModified.addingTimeInterval(60)), preserveLastModified: true)
            let dated = try await a.library.verseNotes(reference: first)
            try #require(dated != [rescued])
            let draft = LampVerseNote(moduleID: "study", reference: first, content: "Same")
            let result = try #require(try await a.library.recoverNote(draft, over: held))
            #expect([result.note] == dated && result.appended == overMine)
            #expect(try await a.library.verseNotes(reference: first) == dated)
        }
    }

    /// Nothing was rescued, so no link says where the words came from.
    @Test func aRecoveryOfWordsWrittenByHandWritesNothing() async throws {
        try await withClients { a, _ in
            try await a.library.setPersonalVerseNote(reference: first, content: "Same")
            try await a.library.deleteEditableModule(id: "study")
            let mine = try await a.library.verseNotes(reference: first)
            let draft = LampVerseNote(moduleID: "study", reference: first, content: "Same")
            let result = try #require(try await a.library.recoverNote(draft, over: nil))
            #expect([result.note] == mine && !result.appended)
            #expect(try await a.library.verseNotes(reference: first) == mine)
        }
    }

    /// The database keeps text only up to a NUL.
    @Test(arguments: ["title", "text", "pictures"], [true, false])
    func aRecoveryNeverStoresPartOfTheWords(cut part: String, namesTheVersion: Bool) async throws {
        try await withClients { a, _ in
            try await note(a, 0, "Held")
            let held = try await studyNote(a)
            try await remove(a)
            _ = try versePicture(a)
            func files() -> [String] {
                (FileManager.default.enumerator(atPath: a.library.rootURL.appendingPathComponent("Media").path)?
                    .compactMap { $0 as? String } ?? []).sorted()
            }
            let rescued = try await a.library.verseNotes(reference: first), before = files()
            let ledger = try await a.library.personalDeletionLedger()
            let draft = LampVerseNote(
                moduleID: "study", reference: first, title: part == "title" ? "Ti\0tle" : "Title",
                content: part == "text" ? "Before\0After" : "![Sun](media/p)",
                mediaJSON: picture + (part == "pictures" ? "\0" : ""))
            await #expect(throws: LampNoteOperationsTests.hiddenCharacter) {
                _ = namesTheVersion ? try await a.library.recoverNote(draft, over: held)
                    : try await a.library.recoverNote(draft)
            }
            #expect(try await a.library.verseNotes(reference: first) == rescued)
            #expect(try await a.library.personalDeletionLedger() == ledger)
            #expect(!before.isEmpty && files() == before)
        }
    }

    @Test func editorAppendsAfterAnEditToMyNotes() async throws {
        try await withClients { a, _ in
            try await note(a, 0, "Before")
            try await remove(a)
            try await a.library.setPersonalVerseNote(reference: first, content: "Edited elsewhere")
            let draft = LampVerseNote(moduleID: "study", reference: first, content: "After")
            let result = try #require(try await a.library.recoverNote(draft))
            #expect(result.appended && result.note.content == "Edited elsewhere\n\n---\n\nAfter")
            let repeated = try await recover(a, "Revised")
            #expect(repeated.content == "Edited elsewhere\n\n---\n\nRevised")
            #expect(repeated.lastModified > result.note.lastModified)
        }
    }

    @Test func removingTheSameModuleAgainForgetsItsLink() async throws {
        try await withClients(.devotional) { a, _ in
            let (held, copy) = try await rescueDawn(a)
            try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 2)
            try await saveWriting(a, "Agreed")
            try #require(try await a.library.removeEditableModuleDeletedElsewhere(
                id: "study", kind: .devotional, ifUnchangedSince: nil, moduleExportAgreed: true))
            let result = try #require(try await a.library.recoverWriting(dawn("After"), savedAt: held))
            #expect(result.destination == .newItem && result.writing.id != copy.id)
            #expect(try await a.library.personalDevotional(id: copy.id) == copy)
            #expect(try await a.library.pendingRescueNotices().count == 1)
        }
    }

    private func links(_ db: DatabaseQueue) async throws -> [String] {
        try await db.read { try String.fetchAll($0, sql: "SELECT item_key FROM rescued_items ORDER BY item_key") }
    }

    @Test func rescuePrunesMissingDestinations() async throws {
        try await withClients { a, _ in
            try await note(a, 0, "Before")
            try await remove(a)
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try #require(try await links(db) == ["study:\(first)"])
            let saved = try #require(try await a.library.verseNotes(reference: first).first)
            try await a.library.deleteVerseNote(id: saved.id)
            #expect(try await links(db).isEmpty)
        }
        try await withClients(.devotional) { a, _ in
            let (_, copy) = try await rescueDawn(a)
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try #require(try await links(db) == ["original"])
            try await a.library.deletePersonalDevotional(id: copy.id)
            #expect(try await links(db).isEmpty)
            // Even an orphan left by an earlier writer is pruned by the next removal.
            try await db.write { db in
                try db.execute(sql: """
                    INSERT OR REPLACE INTO rescued_items VALUES ('devotional', 'original', 'study', 1, ?, 2, NULL)
                    """, arguments: [copy.id])
            }
            try await a.library.createEditableModule(kind: .notes, name: "Other", id: "other", renamedAt: 2)
            try #require(try await a.library.removeEditableModuleDeletedElsewhere(
                id: "other", kind: .notes, ifUnchangedSince: nil))
            #expect(try await links(db).isEmpty)
        }
    }

    @Test func editorNoteAppendsAndRecordsOnlyMyNotes() async throws {
        try await withClients { a, _ in
            let library = a.library
            try await note(a, 0, "Before")
            try await library.deleteEditableModule(id: "study")
            let draft = LampVerseNote(moduleID: "study", reference: first, title: "Addition", content: "After")
            try await library.setPersonalVerseNote(reference: first, content: "Existing")
            var expected = try await library.personalDeletionLedger()
            let result = try #require(try await library.recoverNote(draft))
            #expect(result.appended && !result.droppedPictures)
            #expect(result.note.content == "Existing\n\n---\n\nAddition\n\nAfter")
            #expect(result.note.moduleID == LampPersonalModule.notes.id)
            #expect(try await library.verseNotes(reference: first) == [result.note])
            let after = try await library.personalDeletionLedger()
            let stamp = try #require(after.entry(.note, result.note.id)?.presentSince)
            #expect(stamp > (expected.entry(.note, result.note.id)?.presentSince ?? 0))
            expected.recordPresence(.note, result.note.id, at: stamp)
            #expect(after == expected)
            #expect(try await library.pendingRescueNotices().isEmpty)
        }
    }

    @Test func emptyEditorDraftsWriteNothing() async throws {
        try await withClients { a, _ in
            let library = a.library
            try await library.deleteEditableModule(id: "study")
            let before = try await library.personalDeletionLedger()
            let note = LampVerseNote(moduleID: "study", reference: first, title: " ", content: "\n")
            let writing = LampDevotional(id: "draft", moduleID: "gone", moduleName: "Gone", title: "", content: " ")
            #expect(try await library.recoverNote(note) == nil)
            #expect(try await library.recoverWriting(writing, savedAt: nil) == nil)
            #expect(try await library.verseNotes(reference: first).isEmpty)
            #expect(try await library.personalDevotionals().isEmpty)
            #expect(try await library.personalDeletionLedger() == before)
            #expect(try await library.pendingRescueNotices().isEmpty)
        }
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
            #expect(notice.noteReferences == [first + 1, first + 2])
            #expect(notice.writingIDs.isEmpty)
        }
    }

    @Test func rescueMovesDocumentsAndMarksToTheNewID() async throws {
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
            let prose = marked("original")
            let outline = marked("original", document: "Outline.md")
            try reviews.save(prose)
            try reviews.save(outline)
            try #require(try documents.write(Data([3]), writingID: "original", name: "Outline.md", replacing: nil))
            let oldPaths = Set(try reviews.paths() + documents.held().keys)
            try #require(oldPaths.count == 3)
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
            #expect(try documents.documents(writingID: "original").isEmpty)
            #expect(try reviews.reviewed().map(\.writingID) == [saved.id, saved.id])
            #expect(try documents.documents(writingID: saved.id).map(\.data) == [Data([3])])
            #expect(Set(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt.keys) == oldPaths)
            let notice = try #require(try await a.library.pendingRescueNotices().first)
            #expect(notice.kind == .devotional && notice.writingTitles == ["Dawn"])
            #expect(!notice.workspaceStayedUnderOldID && !notice.droppedPictures)
            #expect(notice.writingIDs == [saved.id] && notice.noteReferences.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
            #expect(a.lastResult?.rescued == [notice])
            _ = try await a.pass()
            #expect(Set(a.lastOutcome?.tombstoned ?? []) == oldPaths)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt.isEmpty)
            let c = try Client(sharing: a.store)
            defer { c.remove() }
            _ = try await c.pass()
            for client in [a, c] {
                let files = LampSyncWritingFiles(libraryRoot: client.library.rootURL)
                #expect(try files.documents.documents(writingID: saved.id).map(\.data) == [Data([3])])
                #expect(try files.reviews.review(writingID: saved.id).marks == prose.marks)
                #expect(try files.reviews.review(writingID: saved.id, document: "Outline.md").marks == outline.marks)
                #expect(try files.reviews.reviewed().map(\.writingID) == [saved.id, saved.id])
                #expect(try files.documents.documents(writingID: "original").isEmpty)
                _ = try await client.pass()
                #expect(client.lastOutcome?.tombstoned == [])
                try await client.expectQuietPass()
                #expect(client.lastOutcome?.tombstoned == [])
            }
        }
    }

    private func marked(_ id: String, document: String? = nil) -> LampWritingReview {
        LampWritingReview(writingID: id, document: document).markingAssistantChange(
            from: "The fox.", to: "The red fox.", at: Date(timeIntervalSince1970: 1_000))
    }

    private func pending(_ a: Client) async throws -> String {
        try await saveWriting(a, "Unsent")
        let library = LampLibrary(rootURL: a.library.rootURL, movesWritingFiles: false)
        try #require(try await library.removeEditableModuleDeletedElsewhere(
            id: "study", kind: .devotional, ifUnchangedSince: nil))
        return try #require(try await library.personalDevotionals().first?.id)
    }

    private func moves(_ a: Client) async throws -> [String] {
        let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
        return try await db.read { try String.fetchAll($0, sql: "SELECT new_id FROM writing_file_moves") }
    }

    @Test func aKillBeforeTheMoveIsFinishedByTheNextPass() async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            try files.reviews.save(marked("original"))
            // Failing the journal insert must roll the rescue back with it.
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER interrupt BEFORE INSERT ON writing_file_moves
                    BEGIN SELECT RAISE(ABORT, 'interrupted'); END
                    """)
            }
            try await saveWriting(a, "Unsent")
            do {
                _ = try await a.library.removeEditableModuleDeletedElsewhere(
                    id: "study", kind: .devotional, ifUnchangedSince: nil)
                Issue.record("The rescue committed without its move")
            } catch let error as DatabaseError {
                #expect(error.message == "interrupted")
            }
            try #require(try await a.library.heldWriting(id: "original") != nil)
            try await db.write { try $0.execute(sql: "DROP TRIGGER interrupt") }
            let new = try await pending(a)
            try #require(try await moves(a) == [new])
            try #require(try files.documents.documents(writingID: "original").count == 1)
            _ = try await a.pass()
            #expect(try files.documents.documents(writingID: new).map(\.data) == [Data([1])])
            #expect(try files.reviews.review(writingID: new).marks.count == 1)
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func aKillMidMoveLeavesEachFileUnderOneID(taken: Bool) async throws {
        try await withClients(.devotional) { a, _ in
            let root = a.library.rootURL
            let files = LampSyncWritingFiles(libraryRoot: root)
            let new = try await pending(a)
            let source = try files.documents.url(writingID: "original", name: "A.md")
            if taken { try files.documents.write(Data([2]), writingID: new, name: "A.md", replacing: nil) }
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            try files.reviews.save(marked("original"))
            let oldPaths = Set(try files.reviews.paths() + [
                LampWritingWorkspaceLayout.documentPath(writingID: "original", name: "A.md")
            ])
            enum Stop: Error { case here }
            do {
                try await LampSyncWritingFiles.$rename.withValue({ _, _ in EXDEV }) {
                    try await LampSyncWritingFiles.$afterCopy.withValue({ target in
                        #expect(Set(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt.keys) == oldPaths)
                        #expect(FileManager.default.fileExists(atPath: source.path))
                        #expect(try Data(contentsOf: target) == Data([1]))
                        throw Stop.here
                    }) {
                        try await a.library.moveRescuedWritingFiles(device: "Mac")
                    }
                }
                Issue.record("The move never reached the interruption")
            } catch Stop.here {}
            #expect(try await moves(a) == [new])
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 120_000) {
                try await a.library.moveRescuedWritingFiles(device: "Mac")
            }
            #expect(try files.documents.documents(writingID: "original").isEmpty)
            let documents = try files.documents.documents(writingID: new)
            #expect(documents.count == (taken ? 2 : 1))
            #expect(documents.filter { $0.data == Data([1]) }.count == 1)
            #expect(try files.reviews.reviewed().map(\.writingID) == [new])
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test func aFailingMoveDoesNotStopThePass() async throws {
        try await withClients(.devotional) { a, _ in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let original = marked("original")
            try reviews.save(original)
            let url = try reviews.url(writingID: "original")
            try marked("different").encoded().write(to: url)
            try await saveWriting(a, "Unsent")
            try #require(try await a.library.removeEditableModuleDeletedElsewhere(
                id: "study", kind: .devotional, ifUnchangedSince: nil))
            let new = try #require(try await a.library.personalDevotionals().first?.id)
            try #require(try await moves(a) == [new])
            for _ in 1...2 {
                let warned = LockedValue(false)
                _ = try await a.pass(log: { level, message, _ in
                    if level == .warning, message.contains("rescued writing") {
                        warned.withLock { $0 = true }
                    }
                })
                #expect(warned.withLock { $0 })
                #expect(a.store.paths.contains("Writing/writing.lamp"))
                #expect(try await moves(a) == [new])
            }
            try reviews.save(original)
            _ = try await a.pass()
            #expect(try reviews.review(writingID: new).marks == original.marks)
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test func aClientWithItsOwnStoresKeepsTheMove() async throws {
        let a = try Client(movesWritingFiles: false)
        defer { a.remove() }
        let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
        try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1_000)
        try await saveWriting(a, "Unsent")
        try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
        try files.reviews.save(marked("original"))
        try #require(try await a.library.removeEditableModuleDeletedElsewhere(
            id: "study", kind: .devotional, ifUnchangedSince: nil))
        let new = try #require(try await a.library.personalDevotionals().first?.id)
        #expect(try await moves(a) == [new])
        _ = try await a.pass()
        #expect(try await moves(a) == [new])
        // Reopening with the phone's default must leave the same work for its own pass.
        try await LampLibrary(rootURL: a.library.rootURL).moveRescuedWritingFiles(device: "Phone")
        #expect(try await moves(a) == [new])
        #expect(try files.documents.documents(writingID: "original").map(\.data) == [Data([1])])
        #expect(try files.documents.documents(writingID: new).isEmpty)
        #expect(try files.reviews.reviewed().map(\.writingID) == ["original"])
        #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt.isEmpty)
    }

    @Test(arguments: [false, true])
    func deletingTheRescueLeavesItsPendingMoveForTheSweep(upgrading: Bool) async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            try await saveWriting(a, "Unsent")
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            try #require(try await a.library.removeEditableModuleDeletedElsewhere(
                id: "study", kind: .devotional, ifUnchangedSince: nil, inUse: ["original"], asking: { [] }))
            let new = try #require(try await moves(a).first)
            let review = marked("original", document: "A.md")
            try files.reviews.save(review)
            if upgrading {
                let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
                try await db.write { db in
                    try db.execute(sql: """
                        CREATE TRIGGER IF NOT EXISTS writing_file_move_deleted AFTER DELETE ON personal_devotionals
                        WHEN OLD.module_id = 'personal-devotionals' BEGIN
                            DELETE FROM writing_file_moves WHERE new_id = OLD.id;
                        END;
                        """)
                }
            }
            let reopened = LampLibrary(rootURL: a.library.rootURL, movesWritingFiles: true)
            try #require(try await reopened.deletePersonalDevotional(id: new) != nil)
            #expect(try await moves(a) == [new])
            try await reopened.moveRescuedWritingFiles(device: "Mac")
            #expect(try await moves(a).isEmpty)
            #expect(try files.documents.documents(writingID: "original").isEmpty)
            #expect(try files.documents.documents(writingID: new).map(\.data) == [Data([1])])
            #expect(try files.reviews.review(writingID: new, document: "A.md").marks == review.marks)
            let paths = try [LampWritingWorkspaceLayout.documentPath(writingID: new, name: "A.md"),
                             LampSyncFolderLayout.writingReviewPath(writingID: new, document: "A.md")]
            _ = try await a.pass()
            #expect(try files.documents.documents(writingID: new).isEmpty)
            #expect(try files.reviews.reviewed().isEmpty)
            #expect(Set(paths).isSubset(of: a.lastOutcome?.tombstoned ?? []))
        }
    }

    @Test func erasingWritingAloneClearsEvenMovesWithoutADestination() async throws {
        try await withClients(.devotional) { a, _ in
            let new = try await pending(a)
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            // A deleted destination can still have files waiting to move.
            try await db.write { db in
                try db.execute(sql: "INSERT INTO writing_file_moves VALUES ('orphan', 'gone')")
            }
            try await a.library.erasePersonalData(kinds: [.notes])
            #expect(Set(try await moves(a)) == [new, "gone"])
            try await a.library.erasePersonalData(kinds: [.writing])
            #expect(try await moves(a).isEmpty)
        }
    }

    /// The move an erase left waiting is an ordinary one. The pass moves
    /// what it can, the sweep leaves the pictures and the inventory owns
    /// both folders, until every install can be read.
    @Test func aMoveKeptByAnEraseWaitsForThePass() async throws {
        try await withClients(.devotional) { a, _ in
            let (files, new) = try await rescueOpenWriting(a)
            let root = a.library.rootURL
            let folder = root.appendingPathComponent("Media/Devotionals/original")
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "original", at: deletion - 5_000)
            try await a.library.mergePersonalDeletionLedger(ledger)
            let broken = root.appendingPathComponent("Databases/broken.sqlite")
            try Data("not a database".utf8).write(to: broken)
            try await a.library.erasePersonalData(kinds: [.writing])
            try expectDraftFiles(files, under: "original")
            #expect(try await moves(a) == [new])
            for _ in 1...2 {
                _ = try await a.pass(syncsWorkspaceFiles: true, openWritings: { [] })
                #expect(try Data(contentsOf: folder.appendingPathComponent("sun.png")) == Data([1]))
                #expect(try await moves(a) == [new])
                #expect(try files.documents.documents(writingID: "original").isEmpty)
                #expect(try files.documents.documents(writingID: new).map(\.data) == [Data([3])])
                let owned = a.lastResult?.workspaceInventory?.folders.filter { $0.kind == .owned }.map(\.name) ?? []
                #expect(Set(owned).isSuperset(of: ["original", new].map(LampWritingWorkspaceLayout.directoryName)))
            }
            try FileManager.default.removeItem(at: broken)
            _ = try await a.pass(openWritings: { [] })
            #expect(!FileManager.default.fileExists(atPath: folder.path))
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test func marksWithoutADocumentMoveUnderTheirOwnName() async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let new = try await pending(a)
            let review = marked("original", document: "A.md")
            try files.reviews.save(review)
            let paths = try files.reviews.paths()
            try await a.library.moveRescuedWritingFiles(device: "Mac")
            #expect(try await moves(a).isEmpty)
            #expect(try files.reviews.reviewed().map(\.writingID) == [new])
            #expect(try files.reviews.review(writingID: new, document: "A.md").marks == review.marks)
            #expect(Set(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt.keys) == Set(paths))
        }
    }

    /// Writings rescued with their files still to follow, each with a document.
    private func manyPending(_ a: Client, _ ids: [String]) async throws -> LampSyncWritingFiles {
        let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
        for id in ids {
            try await a.library.savePersonalDevotional(LampDevotional(
                id: id, moduleID: "study", moduleName: "Study", title: id, content: "Unsent"))
            try files.documents.write(Data(id.utf8), writingID: id, name: "A.md", replacing: nil)
        }
        try #require(try await LampLibrary(rootURL: a.library.rootURL, movesWritingFiles: false)
            .removeEditableModuleDeletedElsewhere(id: "study", kind: .devotional, ifUnchangedSince: nil))
        return files
    }

    /// The old IDs whose moves wait, in the order they are made.
    private func journal(_ a: Client) async throws -> [String] {
        let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
        return try await db.read { try String.fetchAll($0, sql: "SELECT old_id FROM writing_file_moves ORDER BY rowid DESC") }
    }

    @Test func aPassMovesTheFilesOfOnlySoManyWritings() async throws {
        try await withClients(.devotional) { a, _ in
            let ids = (1...5).map { "w\($0)" }
            let files = try await manyPending(a, ids)
            let order = try await journal(a)
            try #require(order.sorted() == ids)
            for left in [3, 1, 0] {
                _ = try await LampLibrary.$writingMovesPerPass.withValue(2) { try await a.pass() }
                #expect(try await journal(a) == order.suffix(left))
                #expect(a.lastResult?.needsAnotherPass == (left > 0))
                for id in ids {
                    #expect(try files.documents.documents(writingID: id).isEmpty == !order.suffix(left).contains(id))
                }
            }
        }
    }

    /// Fails at every pass, or has its files moved in one and then waits, as a
    /// module that can't be read could own its pictures.
    enum Stuck: CaseIterable { case fails, waitsForItsPictures }

    @Test(arguments: Stuck.allCases)
    func movesThatNeverEndLeaveTheOthersTheirTurn(_ stuck: Stuck) async throws {
        try await withClients(.devotional) { a, _ in
            let root = a.library.rootURL
            let files = try await manyPending(a, ["w1", "w2", "w3", "w4"])
            let order = try await journal(a), first = Set(order.prefix(2))
            for id in first {
                switch stuck {
                case .fails:
                    try FileManager.default.createDirectory(at: files.reviews.directoryURL, withIntermediateDirectories: true)
                    try marked("different").encoded().write(to: files.reviews.url(writingID: id))
                case .waitsForItsPictures:
                    let folder = root.appendingPathComponent("Media/Devotionals/\(id)")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try Data([1]).write(to: folder.appendingPathComponent("sun.png"))
                    try Data("not a database".utf8).write(to: root.appendingPathComponent("Databases/broken.sqlite"))
                }
            }
            var passes = 0
            repeat {
                passes += 1
                _ = try await LampLibrary.$writingMovesPerPass.withValue(1) {
                    try await LampLibrary.$logWritingCleanupFailure.withValue({ _ in }) { try await a.pass() }
                }
            } while a.lastResult?.needsAnotherPass == true && passes < 9
            #expect(passes == (stuck == .fails ? 2 : 4))
            #expect(Set(try await journal(a)) == first)
            for id in order.suffix(2) { #expect(try files.documents.documents(writingID: id).isEmpty) }
        }
    }

    /// Before the next one, or after the last before any leaves the journal.
    @Test(arguments: [3, 1])
    func aCancelledPassStopsBetweenMoves(of count: Int) async throws {
        try await withClients(.devotional) { a, _ in
            let ids = (1...count).map { "w\($0)" }
            let files = try await manyPending(a, ids)
            let placed = LockedValue(0)
            let system = LampExclusivePlacement.Moves.system.rename
            await #expect(throws: CancellationError.self) {
                try await LampSyncWritingFiles.$rename.withValue({ from, to in
                    placed.withLock { $0 += 1 }
                    withUnsafeCurrentTask { $0?.cancel() }
                    return system(from, to)
                }) {
                    // A task of its own, so that only it is cancelled.
                    try await Task { @MainActor in _ = try await a.pass() }.value
                }
            }
            #expect(placed.withLock { $0 } == 1)
            #expect(try await journal(a).count == count)
            _ = try await a.pass()
            #expect(try await journal(a).isEmpty)
            for id in ids { #expect(try files.documents.documents(writingID: id).isEmpty) }
        }
    }

    /// What a document's text became as it was placed, under a kept copy's
    /// name or its own, or since, when the person renamed it.
    enum Placed: CaseIterable { case asItWas, withItsLinksChanged, editedSince, underItsOwnName, renamed }

    /// Marks can be written beside the old document as it goes, or be all a
    /// stopped move left. Where it went is told from the documents, since the
    /// removal queued for it can wait for a server nobody visits.
    @Test(arguments: Placed.allCases)
    func marksWhoseDocumentHasGoneFindWhereItWent(_ placed: Placed) async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let new = try await pending(a)
            let relinked = [.withItsLinksChanged, .underItsOwnName, .renamed].contains(placed)
            let link = relinked ? " ![Sun](lamp-media://original/sun.png)" : ""
            let text = "The red fox." + link
            let review = LampWritingReview(writingID: "original", document: "A.md").markingAssistantChange(
                from: "The fox." + link, to: text, at: Date(timeIntervalSince1970: 1_000))
            try files.reviews.save(review)
            let there = switch placed {
            case .asItWas: text
            case .withItsLinksChanged, .underItsOwnName, .renamed: text.replacing("original", with: new)
            case .editedSince: "Once more. The red fox."
            }
            let copy = switch placed {
            case .underItsOwnName: "A.md"
            case .renamed: "Outline.md"
            default: LampWritingWorkspaceLayout.keptCopyName(
                of: "A.md", device: "Mac", at: Date(timeIntervalSince1970: 1_000))
            }
            // Another device's version, with the same words. It is a match only
            // where nothing has the very text the marks were made in.
            let other = placed == .editedSince || placed == .renamed ? "Another outline." : "Another outline. The red fox."
            if placed != .underItsOwnName {
                try files.documents.write(Data(other.utf8), writingID: new, name: "A.md", replacing: nil)
            }
            try files.documents.write(Data(there.utf8), writingID: new, name: copy, replacing: nil)
            // One with the marked words alone isn't theirs under another name.
            let unrelated = placed == .renamed ? "The red fox." : text
            try files.documents.write(Data(unrelated.utf8), writingID: new, name: "B.md", replacing: nil)
            let path = try LampWritingWorkspaceLayout.documentPath(writingID: "original", name: "A.md")
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) {
                $0.record(path, at: deletion, for: "a server nobody visits")
            }
            try await a.library.moveRescuedWritingFiles(device: "Mac")
            #expect(try await moves(a).isEmpty)
            #expect(try files.reviews.reviewed().map(\.writingID) == [new])
            let moved = try files.reviews.review(writingID: new, document: copy)
            #expect(moved.marks.map(\.id) == review.marks.map(\.id))
            if relinked {
                #expect(moved.marks.flatMap(\.pieces).map(\.anchoredIn) == [LampWritingReview.digest(of: there)])
            }
            let ranges = moved.located(in: there).flatMap(\.ranges).map { (there as NSString).substring(with: $0) }
            #expect(ranges == review.located(in: text).flatMap(\.ranges).map { (text as NSString).substring(with: $0) })
        }
    }

    /// A pass sends no removal of a move that hasn't finished, so marks that
    /// waited for the queue to empty would wait for good.
    @Test(arguments: [false, true])
    func marksWhoseDocumentIsNowhereHoldNothingUp(anotherHasItsName: Bool) async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            _ = try await a.pass()
            let new = try await pending(a)
            let review = marked("original", document: "A.md")
            try files.reviews.save(review)
            try files.documents.remove(writingID: "original", name: "A.md")
            if anotherHasItsName {
                try files.documents.write(Data([2]), writingID: new, name: "A.md", replacing: nil)
            }
            let path = try LampWritingWorkspaceLayout.documentPath(writingID: "original", name: "A.md")
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) { $0.record(path, at: deletion) }
            _ = try await a.pass()
            #expect(try await moves(a).isEmpty)
            #expect(a.lastOutcome?.tombstoned.contains(path) == true)
            #expect(try files.reviews.review(writingID: "original", document: "A.md").marks.isEmpty)
            #expect(try files.reviews.review(writingID: new, document: "A.md").marks.map(\.id) == review.marks.map(\.id))
        }
    }

    @Test func marksWaitForADocumentThatCannotBeRead() async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let new = try await pending(a)
            let review = marked("original", document: "A.md")
            try files.reviews.save(review)
            let copy = LampWritingWorkspaceLayout.keptCopyName(
                of: "A.md", device: "Mac", at: Date(timeIntervalSince1970: 1_000))
            try files.documents.write(Data("The red fox.".utf8), writingID: new, name: copy, replacing: nil)
            struct Locked: Error {}
            await #expect(throws: Locked.self) {
                try await LampSyncWritingFiles.$readDocument.withValue({ _ in throw Locked() }) {
                    try await a.library.moveRescuedWritingFiles(device: "Mac")
                }
            }
            #expect(try await moves(a) == [new])
            #expect(try files.reviews.reviewed().map(\.writingID) == ["original"])
            try await a.library.moveRescuedWritingFiles(device: "Mac")
            #expect(try files.reviews.review(writingID: new, document: copy).marks == review.marks)
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test func aStuckMarksMoveDoesNotUploadTheOriginalDocumentAgain() async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let path = try LampWritingWorkspaceLayout.documentPath(writingID: "original", name: "A.md")
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            _ = try await a.pass()
            try #require(a.lastOutcome?.uploaded.contains(path) == true)
            let new = try await pending(a)
            try files.reviews.save(marked("original", document: "A.md"))
            let url = try files.reviews.url(writingID: "original", document: "A.md")
            try marked("different", document: "A.md").encoded().write(to: url)

            _ = try await a.pass()
            #expect(a.lastOutcome?.uploaded.contains(path) == false)
            let queued = LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL)
            try #require(queued.removedAt[path] != nil)
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 5_000) { try await a.pass() }
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL) == queued)
            #expect(try await moves(a) == [new])
            #expect(try files.documents.documents(writingID: "original").map(\.data) == [Data([1])])
            #expect(a.lastOutcome?.uploaded.contains(path) == false)
        }
    }

    @Test func aFailedReviewMoveFindsTheSameKeptCopyOnRetry() async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let new = try await pending(a)
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            try files.documents.write(Data([2]), writingID: new, name: "A.md", replacing: nil)
            let original = marked("original", document: "A.md")
            try files.reviews.save(original)
            let url = try files.reviews.url(writingID: "original", document: "A.md")
            try marked("different", document: "A.md").encoded().write(to: url)
            do {
                try await a.library.moveRescuedWritingFiles(device: "Mac")
                Issue.record("Accepted a record for another writing")
            } catch LampWritingReviewStore.StoreError.notThisDocument {}
            let copy = try #require(try files.documents.documents(writingID: new).filter(\.isKeptCopy).first)
            #expect(try await moves(a) == [new])
            try files.reviews.save(original)
            try await a.library.moveRescuedWritingFiles(device: "Mac")
            #expect(try files.documents.documents(writingID: new).count == 2)
            #expect(try files.reviews.review(writingID: new, document: copy.name).marks == original.marks)
            #expect(try files.reviews.review(writingID: new, document: "A.md").marks.isEmpty)
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test func aTakenNameKeepsBoth() async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let new = try await pending(a)
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            try files.documents.write(Data([2]), writingID: new, name: "A.md", replacing: nil)
            let incoming = marked("original", document: "A.md")
            let held = marked(new, document: "A.md")
            try files.reviews.save(incoming)
            try files.reviews.save(held)
            try await a.library.moveRescuedWritingFiles(device: nil)
            #expect(try files.reviews.review(writingID: "original", document: "A.md").marks == incoming.marks)
            #expect(try files.reviews.review(writingID: new, document: "A.md").marks == held.marks)
            #expect(try await moves(a) == [new])
            #expect(try files.documents.documents(writingID: "original").count == 1)
            _ = try await a.pass()
            let documents = try files.documents.documents(writingID: new)
            #expect(documents.filter(\.isKeptCopy).map(\.data) == [Data([1])])
            #expect(documents.filter { $0.name == "A.md" }.map(\.data) == [Data([2])])
            #expect(try files.documents.documents(writingID: "original").isEmpty)
            let copy = try #require(documents.filter(\.isKeptCopy).first)
            let moved = try files.reviews.review(writingID: new, document: copy.name)
            #expect(moved.document == copy.name && moved.marks == incoming.marks)
            #expect(try files.reviews.review(writingID: new, document: "A.md").marks == held.marks)
            #expect(try files.reviews.review(writingID: "original", document: "A.md").marks.isEmpty)
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test func marksMergeIntoMarksAlreadyThere() async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let new = try await pending(a)
            let old = marked("original")
            let held = marked(new)
            try files.reviews.save(old)
            try files.reviews.save(held)
            try await a.library.moveRescuedWritingFiles(device: nil)
            let merged = try files.reviews.review(writingID: new)
            #expect(merged.writingID == new)
            #expect(Set(merged.marks.map(\.id)) == Set((old.marks + held.marks).map(\.id)))
            #expect(try files.reviews.reviewed().map(\.writingID) == [new])
        }
    }

    @Test func anOldIDHeldAgainIsNotMoved() async throws {
        try await withClients(.devotional) { a, _ in
            let new = try await pending(a)
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            let review = marked("original")
            try files.reviews.save(review)
            let mine = LampPersonalModule.writing
            _ = try await a.library.savePersonalDevotional(LampDevotional(
                id: "original", moduleID: mine.id, moduleName: mine.name, title: "Other", content: "Other"))
            try await a.library.moveRescuedWritingFiles(device: "Mac")
            #expect(try await moves(a).isEmpty)
            #expect(try files.documents.documents(writingID: "original").count == 1)
            #expect(try files.documents.documents(writingID: new).isEmpty)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt.isEmpty)
            // The move may already have queued its paths before a quit.
            let path = try LampSyncFolderLayout.writingReviewPath(writingID: "original")
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) { $0.record(path, at: deletion) }
            _ = try await a.pass()
            #expect(a.lastOutcome?.tombstoned.contains(path) == false)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
            _ = try await a.pass()
            #expect(try files.reviews.review(writingID: "original").marks == review.marks)
        }
    }

    @Test(arguments: [true, false])
    func anOpenWritingIsNotMovedUntilItRecovers(follows: Bool) async throws {
        try await withClients(.devotional) { a, b in
            _ = try await a.pass()
            try await saveWriting(a, "Draft")
            let held = try #require(try await a.library.heldWriting(id: "original")?.lastModified)
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            try files.reviews.save(marked("original"))
            try await deleteElsewhere(b, path: "Writing/study.lamp")
            _ = try await a.pass(openWritings: { ["original"] })
            let new = try #require(a.lastResult?.rescued.first?.writingIDs.first)
            try #require(try await moves(a) == [new])
            _ = try await a.pass(openWritings: { ["original"] })
            try #require(try files.documents.documents(writingID: "original").count == 1)
            #expect(try files.reviews.reviewed().map(\.writingID) == ["original"])
            let saved = try #require(try await a.library.recoverWriting(
                dawn("After"), savedAt: follows ? held : nil)?.writing)
            #expect((saved.id == new) == follows)
            #expect(try files.documents.documents(writingID: saved.id).map(\.data) == [Data([1])])
            #expect(try files.reviews.reviewed().map(\.writingID) == [saved.id])
            #expect(try await moves(a).isEmpty)
        }
    }

    private func draftFiles(_ a: Client) throws -> LampSyncWritingFiles {
        let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
        try files.documents.write(Data([3]), writingID: "original", name: "Outline.md", replacing: nil)
        try files.reviews.save(marked("original"))
        try files.reviews.save(marked("original", document: "Outline.md"))
        let folder = a.library.rootURL.appendingPathComponent("Media/Devotionals/original")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("sun.png"))
        return files
    }

    private func expectDraftFiles(_ files: LampSyncWritingFiles, under id: String) throws {
        #expect(try files.documents.documents(writingID: id).map(\.data) == [Data([3])])
        for name in [nil, "Outline.md"] {
            let review = try files.reviews.review(writingID: id, document: name)
            #expect(review.marks.map(\.pieces) == marked(id, document: name).marks.map(\.pieces))
        }
        let picture = files.reviews.rootURL.appendingPathComponent("Media/Devotionals/\(id)/sun.png")
        #expect(try Data(contentsOf: picture) == Data([1]))
    }

    private func deletionLedger() throws -> Data {
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, "original", at: deletion)
        return try ledger.encoded()
    }

    private func rescueOpenWriting(_ a: Client) async throws -> (LampSyncWritingFiles, String) {
        let files = try draftFiles(a)
        try await saveWriting(a, dawn().content)
        try a.noteShared("Writing/study.lamp")
        let manifest = try LampSyncLibraryManifest().removing("Writing/study.lamp", at: deletion, revision: nil)
        try await a.store.seed(.init(manifest: manifest))
        _ = try await a.pass(openWritings: { ["original"] })
        let new = try #require(a.lastResult?.rescued.first?.writingIDs.first)
        try #require(try await moves(a) == [new])
        let picture = a.library.rootURL.appendingPathComponent("Media/Devotionals/\(new)/sun.png")
        try #require(try Data(contentsOf: picture) == Data([1]))
        return (files, new)
    }

    @Test func anAgreedModuleWaitsWhenNoMoveCouldRetryCleanup() async throws {
        try await withClients(.devotional) { a, _ in
            try await saveWriting(a, dawn().content)
            _ = try draftFiles(a)
            let root = a.library.rootURL
            let token = UUID()
            defer { LampWritingImportHolds.release(token) }
            LampWritingImportHolds.$item.withValue(token) { LampWritingImportHolds.hold("ORIGINAL", in: root) }
            #expect(try await !a.library.removeEditableModuleDeletedElsewhere(
                id: "study", kind: .devotional, ifUnchangedSince: nil, moduleExportAgreed: true))
            LampWritingImportHolds.release(token)
            #expect(try await a.library.removeEditableModuleDeletedElsewhere(
                id: "study", kind: .devotional, ifUnchangedSince: nil, moduleExportAgreed: true))
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Media/Devotionals/original").path))
        }
    }

    enum Cleanup: CaseIterable { case replay, recovery, module }

    @Test(arguments: Cleanup.allCases)
    func anImportDefersCleanupUntilItsMoveCanFinish(_ cleanup: Cleanup) async throws {
        try await withClients(.devotional) { a, _ in
            switch cleanup {
            case .replay: _ = try await rescueOpenWriting(a)
            case .recovery: _ = try draftFiles(a)
            case .module:
                _ = try draftFiles(a)
                try await saveWriting(a, dawn().content)
            }
            let root = a.library.rootURL
            let file = root.appendingPathComponent("Media/Devotionals/original/new.png")
            let token = UUID()
            defer { LampWritingImportHolds.release(token) }
            LampWritingImportHolds.$item.withValue(token) { LampWritingImportHolds.hold("ORIGINAL", in: root) }
            try Data([2]).write(to: file)
            switch cleanup {
            case .replay: _ = try await a.pass(openWritings: { [] })
            case .recovery: _ = try await a.library.recoverWriting(dawn(), savedAt: nil)
            case .module:
                try #require(try await a.library.removeEditableModuleDeletedElsewhere(
                    id: "study", kind: .devotional, ifUnchangedSince: nil))
            }
            #expect((try? Data(contentsOf: file)) == Data([2]))
            #expect(try await moves(a).count == 1)
            LampWritingImportHolds.release(token)
            _ = try await a.pass(openWritings: { [] })
            #expect(try await moves(a).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
        }
    }

    @Test(arguments: [true, false])
    func aMoveChecksEditorsUnderTheLock(replay: Bool) async throws {
        try await withClients(.devotional) { a, _ in
            if replay {
                _ = try await rescueOpenWriting(a)
            } else {
                _ = try draftFiles(a)
                try await saveWriting(a, dawn().content)
                try a.noteShared("Writing/study.lamp")
                let manifest = try LampSyncLibraryManifest().removing("Writing/study.lamp", at: deletion, revision: nil)
                try await a.store.seed(.init(manifest: manifest))
            }
            let root = a.library.rootURL
            _ = try await a.pass(openWritings: {
                let fd = open(root.appendingPathComponent(".module-ids.lock").path, O_RDWR)
                guard fd >= 0 else { return [] }
                defer { close(fd) }
                return flock(fd, LOCK_EX | LOCK_NB) != 0 && errno == EWOULDBLOCK ? ["original"] : []
            })
            #expect(try await moves(a).count == 1)
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Media/Devotionals/original").path))
        }
    }

    @Test func closingWithoutSavingRemovesTheRescuedWritingsOldPictureFolder() async throws {
        try await withClients(.devotional) { a, _ in
            let (files, new) = try await rescueOpenWriting(a)
            let old = a.library.rootURL.appendingPathComponent("Media/Devotionals/original")
            try #require(FileManager.default.fileExists(atPath: old.path))
            _ = try await a.pass(openWritings: { [] })
            #expect(try await moves(a).isEmpty)
            try expectDraftFiles(files, under: new)
            #expect(!FileManager.default.fileExists(atPath: old.path))
        }
    }

    @Test func anOpenRescuedWritingKeepsItsOldPictureFolder() async throws {
        try await withClients(.devotional) { a, _ in
            let (files, new) = try await rescueOpenWriting(a)
            _ = try await a.pass(openWritings: { ["original"] })
            #expect(try await moves(a) == [new])
            try expectDraftFiles(files, under: "original")
        }
    }

    @Test func aHeldWritingSyncsWhenItsEditorUsesAnotherCase() throws {
        func document(_ id: String) throws -> String {
            try LampWritingWorkspaceLayout.documentPath(writingID: id, name: "A.md")
        }
        func toolOutput(_ id: String) throws -> String {
            try LampWritingWorkspaceLayout.contextPath(
                folder: LampWritingWorkspaceLayout.directoryName(for: id), relativePath: "node_modules/a.js")
        }
        var sweep = LampSyncWritingFiles.Sweep(rows: (["abc"], [], []), inUse: ["Abc"])
        #expect(!sweep.isDraft("abc") && !sweep.isDraft("Abc"))
        #expect(!sweep.withholds(try LampSyncFolderLayout.writingReviewPath(writingID: "abc")))
        #expect(!sweep.withholds(try document("abc")))
        // Its documents are in a folder of their own, and it has no row.
        #expect(sweep.hasDrafts)
        #expect(sweep.withholds(try document("Abc")))
        #expect(!sweep.withholds(try document("ABC")))
        sweep.keep(["abc", "ABC", "Draft"])
        #expect(!sweep.withholds(try document("abc")))
        #expect(sweep.withholds(try document("ABC")))
        #expect(sweep.withholds(try document("Draft")))
        #expect(!sweep.isDraft("ABC") && sweep.isDraft("Draft"))
        let moving = LampSyncWritingFiles.Sweep(rows: (["abc"], ["abc", "Abc"], []), inUse: [])
        #expect(moving.withholds(try toolOutput("Abc")))
        #expect(!moving.withholds(try toolOutput("abc")))
        #expect(!LampSyncWritingFiles.Sweep(rows: (["abc"], [], []), inUse: ["abc"]).hasDrafts)
    }

    @Test func aDraftRecoveredAfterTheLedgerDeletionKeepsItsFiles() async throws {
        try await withClients(.devotional) { a, _ in
            let files = try draftFiles(a)
            try await saveWriting(a, dawn().content)
            let saved = try #require(try await a.library.heldWriting(id: "original")?.lastModified)
            try a.noteShared("Writing/study.lamp")
            let manifest = try LampSyncLibraryManifest().removing("Writing/study.lamp", at: deletion, revision: nil)
            try await a.store.seed(.init(personalDeletions: deletionLedger(), manifest: manifest))
            _ = try await a.pass(openWritings: { ["original"] })
            try #require(try await a.library.editableModule(id: "study") == nil)
            try #require(try await a.library.heldWriting(id: "original") == nil)
            try #require(a.lastResult?.rescued.isEmpty == true)
            let recovery = try #require(try await a.library.recoverWriting(dawn(), savedAt: saved))
            let id = recovery.writing.id
            #expect(id != "original")
            #expect(!recovery.droppedPictures)
            try expectDraftFiles(files, under: id)
            #expect(try files.documents.documents(writingID: "original").isEmpty)
            #expect(try files.reviews.writingIDs() == [id])
        }
    }

    private func myDraft(_ content: String? = nil) -> LampDevotional {
        let mine = LampPersonalModule.writing
        return LampDevotional(id: "original", moduleID: mine.id, moduleName: mine.name,
                              title: "Dawn", content: content ?? dawn().content)
    }

    private func draftDeck(_ a: Client) throws -> LampPresentationDeck {
        var deck = LampPresentationDeck(title: "Dawn", slides: [
            .init(layout: .scripture, blocks: [.init(kind: .title, text: "Dawn")])
        ])
        deck.source = .init(kind: .writing, id: "original")
        let url = try LampPresentationDeckStore(rootURL: a.library.rootURL).save(deck)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)],
                                              ofItemAtPath: url.path)
        return deck
    }

    private func putBack(_ a: Client) async throws {
        try #require(try await a.library.deletePersonalDevotional(id: "original") != nil)
        try await a.library.savePersonalDevotional(myDraft())
    }

    @Test(arguments: [false, true])
    func aRecoveredWritingWaitsForItsFilesAcrossDevices(peerSweeps: Bool) async throws {
        let a = try Client()
        defer { a.remove() }
        let b = try Client(sharing: a.store)
        defer { b.remove() }
        let root = a.library.rootURL
        let files = try draftFiles(a)
        let paths = try files.reviews.paths() + files.documents.held().keys
        let prose = try files.reviews.review(writingID: "original")
        let outline = try files.reviews.review(writingID: "original", document: "Outline.md")
        try #require(paths.count == 3)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            try await a.library.savePersonalDevotional(myDraft())
            _ = try await a.pass()
            _ = try await b.pass()
            try #require(paths.allSatisfy { a.store.body(at: $0) != nil })
        }
        let peerOpen: @MainActor @Sendable () -> Set<String> = { peerSweeps ? [] : ["original"] }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            try #require(try await b.library.deletePersonalDevotional(id: "original") != nil)
            _ = try await b.pass(openWritings: peerOpen)
            try #require(paths.allSatisfy { b.lastOutcome?.tombstoned.contains($0) == peerSweeps })
        }
        // Opening through the same root uses the library default, with automatic moves off.
        let new = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
            _ = try await a.pass(through: root, openWritings: { ["original"] })
            let library = LampLibrary(rootURL: root, movesWritingFiles: false)
            try #require(try await library.heldWriting(id: "original") == nil)
            let recovered = try #require(try await library.recoverWriting(myDraft(), savedAt: nil))
            try #require(recovered.writing.id != "original")
            _ = try await a.pass(through: root, openWritings: { [] })
            try #require(try files.documents.documents(writingID: "original").map(\.data) == [Data([3])])
            _ = try await b.pass(openWritings: peerOpen)
            let downloads = paths.map(a.store.downloads)
            for _ in 0..<2 {
                for client in [a, b] {
                    let broughtDown = try await client.pass(
                        through: client === a ? root : nil, openWritings: client === a ? { [] } : peerOpen
                    )
                    let outcome = try #require(client.lastOutcome)
                    #expect(broughtDown.isEmpty && outcome.uploaded.isEmpty && outcome.failures.isEmpty)
                    #expect(outcome.deletionsNotCarriedOut.isEmpty && outcome.fetchedAgain.isEmpty)
                    #expect(outcome.deletedLocally.isEmpty && outcome.tombstoned.isEmpty && outcome.reaped.isEmpty)
                }
            }
            #expect(paths.map(a.store.downloads) == downloads)
            #expect(paths.allSatisfy { (a.store.body(at: $0) == nil) == peerSweeps })
            #expect(try files.reviews.review(writingID: "original").marks == prose.marks)
            #expect(try files.reviews.review(writingID: "original", document: "Outline.md").marks == outline.marks)
            #expect(try await moves(a) == [recovered.writing.id])
            return recovered.writing.id
        }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 5 * 86_400_000) {
            _ = try await a.pass(openWritings: { [] })
            #expect(try await moves(a).isEmpty)
            let committed = try #require(a.lastOutcome?.written?.bundle.manifest)
            for path in paths {
                #expect(a.store.body(at: path) == nil)
                #expect(committed.entry(at: path)?.isMember == false)
            }
            #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt.isEmpty)
            _ = try await b.pass(openWritings: { [] })
            for client in [a, b] {
                let local = LampSyncWritingFiles(libraryRoot: client.library.rootURL)
                #expect(try local.documents.documents(writingID: "original").isEmpty)
                #expect(try local.documents.documents(writingID: new).map(\.data) == [Data([3])])
                #expect(try local.reviews.reviewed().map(\.writingID) == [new, new])
                #expect(try local.reviews.review(writingID: new).marks == prose.marks)
                #expect(try local.reviews.review(writingID: new, document: "Outline.md").marks == outline.marks)
                try await client.expectQuietPass()
            }
        }
    }

    @Test func aFailedMoveKeepsItsSourcesAndQueuedPathsDuringGather() async throws {
        try await withClients(.devotional) { a, _ in
            let (files, new) = try await rescueOpenWriting(a)
            let paths = Set(try files.reviews.paths() + files.documents.held().keys)
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "original", at: deletion)
            try await a.library.mergePersonalDeletionLedger(ledger)
            enum Stop: Error { case afterCopy }
            try await confirmation { copied in
                try await LampSyncWritingFiles.$afterCopy.withValue({ _ in
                    copied()
                    throw Stop.afterCopy
                }) {
                    _ = try await a.pass(openWritings: { [] })
                }
            }
            #expect(try await moves(a) == [new])
            #expect(Set(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt.keys) == paths)
            #expect(paths.isDisjoint(with: a.lastOutcome?.tombstoned ?? []))
            try expectDraftFiles(files, under: "original")
            _ = try await a.pass()
            #expect(try await moves(a).isEmpty)
            try expectDraftFiles(files, under: new)
        }
    }

    @Test func waitingMovesShareADestinationButKeepTheirOwnFolders() async throws {
        let a = try Client(movesWritingFiles: false)
        defer { a.remove() }
        let root = a.library.rootURL
        let files = LampSyncWritingFiles(libraryRoot: root)
        let ids = ["caf\u{e9}", "cafe\u{301}", "original"]
        try await a.library.savePersonalDevotional(myDraft())
        let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await db.write { db in
            for id in ids {
                try db.execute(sql: "INSERT INTO writing_file_moves VALUES (?, 'new')", arguments: [id])
            }
        }
        for id in ids {
            try files.documents.write(Data([3]), writingID: id, name: "A.md", replacing: nil)
        }
        let paths = try ids.map { try LampWritingWorkspaceLayout.documentPath(writingID: $0, name: "A.md") }
        try LampSyncRemovedModules.update(inLibraryAt: root) { queue in
            for path in paths { queue.record(path, at: deletion) }
        }
        _ = try await a.pass(syncsWorkspaceFiles: true)
        #expect(Set(a.lastOutcome?.uploaded ?? []).intersection(paths) == [paths[2]])
        #expect(Set(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt.keys) == Set(paths.prefix(2)))
        #expect(a.lastResult?.workspaceInventory?.folders.filter { $0.kind == .owned }.count == 3)
        let reopened = LampLibrary(rootURL: root, movesWritingFiles: true)
        try await reopened.moveRescuedWritingFiles(device: "Mac")
        #expect(try await moves(a).isEmpty)
        #expect(try files.documents.documents(writingID: "original").map(\.data) == [Data([3])])
        #expect(try files.documents.documents(writingID: "new").map(\.data) == [Data([3])])
    }

    @Test func deletingAReusedSourceLeavesTheWaitingFilesAlone() async throws {
        try await withClients(.devotional) { a, _ in
            let files = try draftFiles(a)
            let library = LampLibrary(rootURL: a.library.rootURL, movesWritingFiles: false)
            let recovered = try #require(try await library.recoverWriting(myDraft(), savedAt: nil))
            try expectDraftFiles(files, under: "original")
            try await saveWriting(a, "Back")
            // The pass saw a row at gather. It is gone by the locked read.
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "elsewhere", at: deletion)
            try await library.mergePersonalDeletionLedger(ledger)
            let paths = Set(try files.reviews.paths() + files.documents.held().keys)
            try await LampLibrary.$beforeWritingSweep.withValue({
                _ = try await library.deleteEditableModuleWriting(moduleID: "study", id: "original")
            }) {
                _ = try await a.pass(through: library.rootURL)
            }
            #expect(paths.isDisjoint(with: a.lastOutcome?.uploaded ?? []))
            try expectDraftFiles(files, under: "original")
            _ = try await a.pass()
            try expectDraftFiles(files, under: recovered.writing.id)
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test func aWaitingMoveProtectsDecksPicturesAndToolOutput() async throws {
        let a = try Client(movesWritingFiles: false)
        defer { a.remove() }
        let root = a.library.rootURL
        let deck = try draftDeck(a)
        _ = try draftFiles(a)
        let picture = "WritingMedia/\(LampSyncLibrarySide.remoteWritingModuleID)/ORIGINAL/sun.png"
        let folder = LampWritingWorkspaceLayout.directoryName(for: "original")
        let tools = try ["first", "queued"].map {
            try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "node_modules/\($0).js")
        }
        var manifest = LampSyncLibraryManifest()
        for path in tools + [picture] {
            let revision = try #require(try await a.store.write(Data([1]), to: path, condition: .ifAbsent))
            manifest = try manifest.recordingWrite(path, revision: revision, replacing: nil, at: deletion - 1)
        }
        try await a.store.seed(.init(personalDeletions: deletionLedger(), manifest: manifest))
        try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record(tools[1], at: deletion) }
        _ = try await a.library.heldWritingIDs()
        let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await db.write { try $0.execute(sql: "INSERT INTO writing_file_moves VALUES ('original','new')") }
        _ = try await a.pass(syncsWorkspaceFiles: true, openWritings: { [] })
        #expect(try LampPresentationDeckStore(rootURL: root).decks().map(\.id) == [deck.id])
        #expect(try LampPresentationDeckSync.deletions(in: root).isEmpty)
        #expect(try LampPresentationDeckSync.removeDecksOfDeletedWritings(
            heldWritingIDs: [], deletedWritings: try await a.library.personalDeletionLedger(),
            in: root, afterRemovingDecks: {}).isEmpty)
        #expect(a.lastOutcome?.tombstoned.isEmpty == true)
        #expect((tools + [picture]).allSatisfy { a.store.body(at: $0) != nil })
        #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt == [tools[1]: deletion])
        #expect(try Data(contentsOf: root.appendingPathComponent("Media/Devotionals/original/sun.png")) == Data([1]))
    }

    @Test func aPutBackRestoresAgreedDocumentsAndBothKindsOfMarks() async throws {
        try await withClients { a, b in
            let files = try draftFiles(a)
            let paths = try files.reviews.paths() + files.documents.held().keys
            try #require(paths.count == 3)
            try await a.library.savePersonalDevotional(myDraft())
            _ = try await a.pass()
            _ = try await b.pass()
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await b.library.deletePersonalDevotional(id: "original")
                _ = try await b.pass()
                _ = try await a.pass(openWritings: { ["original"] })
            }
            try #require(try await a.library.heldWriting(id: "original") == nil)
            try #require(paths.allSatisfy { a.store.body(at: $0) == nil })
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
                try await a.library.savePersonalDevotional(myDraft())
                _ = try await a.pass()
            }
            for path in paths {
                #expect(a.lastOutcome?.uploaded.contains(path) == true)
                #expect(a.store.body(at: path) != nil)
            }
            try expectDraftFiles(files, under: "original")
        }
    }

    @Test func aWritingEditedAfterItsDeletionKeepsItsDocuments() async throws {
        try await withClients { a, b in
            let files = try draftFiles(a)
            let paths = try files.reviews.paths() + files.documents.held().keys
            try #require(paths.count == 3)
            try await a.library.savePersonalDevotional(myDraft())
            _ = try await a.pass()
            _ = try await b.pass()
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try #require(try await b.library.deletePersonalDevotional(id: "original") != nil)
                _ = try await b.pass()
            }
            for path in paths {
                try #require(b.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == false)
                try #require(a.store.body(at: path) == nil)
            }
            // Only the words changed offline. The document and both marks
            // files still have the bytes this device last sent.
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
                let mine = LampPersonalModule.writing
                try await a.library.savePersonalDevotional(LampDevotional(
                    id: "original", moduleID: mine.id, moduleName: mine.name, title: "Dawn", content: "Edited"))
                _ = try await a.pass()
            }
            #expect(try await a.library.heldWriting(id: "original")?.content == "Edited")
            for path in paths {
                #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
                #expect(a.store.body(at: path) != nil)
            }
            try expectDraftFiles(files, under: "original")
        }
    }

    @Test func aDeckAlreadyNewerThanItsDeletionKeepsItsDate() async throws {
        try await withClients { a, _ in
            let deck = try draftDeck(a)
            let url = LampPresentationDeckStore(rootURL: a.library.rootURL).deckFileURL(for: deck.id)
            try await a.library.savePersonalDevotional(myDraft())
            try await putBack(a)
            var decks = LampPresentationDeckDeletionLedger()
            decks.record(deck.id, at: Date(timeIntervalSince1970: 1_500_000_000))
            try await a.store.seed(.init(deckDeletions: decks.encoded()))
            _ = try await a.pass()
            #expect(LampFileModification.date(of: url) == Date(timeIntervalSince1970: 1_600_000_000))
        }
    }

    @Test func aDeckWithAnUnwritableDateStillUploads() async throws {
        final class RefuseDates: FileManager, @unchecked Sendable {
            override func setAttributes(_ attributes: [FileAttributeKey: Any], ofItemAtPath path: String) throws {
                if path.hasSuffix("." + LampPresentationDeckSync.deckExtension), attributes[.modificationDate] != nil {
                    throw CocoaError(.fileWriteNoPermission)
                }
                try super.setAttributes(attributes, ofItemAtPath: path)
            }
        }
        try await withClients { a, _ in
            let deck = try draftDeck(a)
            let path = try LampSyncFolderLayout.deckPath(deckID: deck.id)
            let url = LampPresentationDeckStore(rootURL: a.library.rootURL).deckFileURL(for: deck.id)
            try await a.library.savePersonalDevotional(myDraft())
            try await putBack(a)
            var decks = LampPresentationDeckDeletionLedger()
            decks.record(deck.id, at: Date(timeIntervalSince1970: 1_700_000_000))
            let manifest = try LampSyncLibraryManifest().removing(path, at: 1_700_000_000_000, revision: nil)
            // Sweeping another writing replans the whole deck ledger before gather.
            var orphan = deck
            orphan.id = UUID().uuidString
            orphan.source = .init(kind: .writing, id: "gone")
            let other = try LampPresentationDeckStore(rootURL: a.library.rootURL).save(orphan)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)],
                                                  ofItemAtPath: other.path)
            var personal = LampPersonalDeletionLedger()
            personal.recordDeletion(.devotional, "gone", at: 1_700_000_000_000)
            try await a.store.seed(.init(personalDeletions: personal.encoded(), deckDeletions: decks.encoded(),
                                         manifest: manifest))
            let pass = LampSyncLibraryPass(
                library: a.library, store: a.store, source: a.source, preferenceSource: a.source,
                workspace: a.root.appendingPathComponent("pass"), defaults: a.defaults, defaultsDomain: a.suiteName,
                fileManager: RefuseDates(), deviceName: "Test device", syncsWorkspaceFiles: false, openWritings: { [] }
            )
            let result = try await pass.run()
            #expect(!FileManager.default.fileExists(atPath: other.path))
            #expect(result.outcome.uploaded.contains(path))
            #expect(a.store.body(at: path) != nil)
            #expect(LampFileModification.date(of: url) == Date(timeIntervalSince1970: 1_600_000_000))
            let downloads = a.store.downloads(of: path)
            _ = try await pass.run()
            #expect(a.store.downloads(of: path) == downloads)
            _ = try await a.pass()
            #expect(a.store.downloads(of: path) == downloads)
            #expect(try #require(LampFileModification.date(of: url)) > Date(timeIntervalSince1970: 1_700_000_000))
        }
    }

    @Test func aWritingPutBackKeepsItsDecksAfterTheSave() async throws {
        try await withClients { a, _ in
            let deck = try draftDeck(a)
            let path = try LampSyncFolderLayout.deckPath(deckID: deck.id)
            let store = LampPresentationDeckStore(rootURL: a.library.rootURL)
            // Words with a missing picture would stay through the deletion.
            try await a.library.savePersonalDevotional(myDraft("Dawn"))
            var decks = LampPresentationDeckDeletionLedger()
            decks.record(deck.id, at: Date(timeIntervalSince1970: Double(deletion) / 1_000))
            // A deck uploaded after the deletion is swept just past that write.
            let manifest = try LampSyncLibraryManifest()
                .recordingWrite(path, revision: "old", replacing: nil, at: deletion + 4_999)
                .removing(path, at: deletion + 5_000, revision: "old")
            try await a.store.seed(.init(personalDeletions: deletionLedger(), deckDeletions: decks.encoded(),
                                         manifest: manifest))
            // The two agreed on the deck, so its deletion counts here.
            var records = LampSyncFileRecords()
            records.recordUpload(path, in: a.source, digest: "old", revision: "old")
            try records.save(toLibraryAt: a.library.rootURL)
            _ = try await a.pass(openWritings: { ["original"] })
            try #require(try await a.library.heldWriting(id: "original") == nil)
            try #require(try store.decks().map(\.id) == [deck.id])
            try #require(try LampPresentationDeckSync.deletions(in: a.library.rootURL) == decks)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 6_000) {
                try await a.library.savePersonalDevotional(myDraft())
            }
            // The second pass must see a live deck despite the persistent deletion.
            for first in [true, false] {
                _ = try await a.pass()
                #expect(a.lastOutcome?.uploaded.contains(path) == first)
                #expect(try store.decks().map(\.id) == [deck.id])
                #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
                let data = try #require(a.store.body(at: path))
                #expect(try LampPresentationDeckStore.decode(data).id == deck.id)
            }
        }
    }

    @Test func anUnreadLedgerFollowsNoTombstoneOfAHeldWriting() async throws {
        try await withClients { a, _ in
            let files = try draftFiles(a)
            let deck = try draftDeck(a)
            let path = try LampSyncFolderLayout.deckPath(deckID: deck.id)
            try await a.library.savePersonalDevotional(myDraft())
            _ = try await a.pass()
            let paths = try files.reviews.paths() + files.documents.held().keys + [path]
            var decks = LampPresentationDeckDeletionLedger()
            decks.record(deck.id, at: Date(timeIntervalSince1970: Double(deletion) / 1_000))
            _ = try await LampSyncSettingsStore.update(in: a.store) { bundle in
                bundle.personalDeletions = Data([0xff])
                bundle.deckDeletions = try decks.encoded()
                for file in paths {
                    let revision = bundle.manifest.entry(at: file)?.revision
                    bundle.manifest = try bundle.manifest.removing(file, at: deletion, revision: revision)
                }
            }
            _ = try await a.pass()
            try expectDraftFiles(files, under: "original")
            #expect(try LampPresentationDeckStore(rootURL: a.library.rootURL).decks().map(\.id) == [deck.id])
            #expect(paths.allSatisfy { a.store.body(at: $0) != nil })
        }
    }

    @Test func aWritingDeletedAgainLosesItsFiles() async throws {
        try await withClients { a, _ in
            let files = try draftFiles(a)
            let deck = try draftDeck(a)
            let path = try LampSyncFolderLayout.deckPath(deckID: deck.id)
            try await a.library.savePersonalDevotional(myDraft())
            try await putBack(a)
            var decks = LampPresentationDeckDeletionLedger()
            decks.record(deck.id, at: Date(timeIntervalSince1970: 1_700_000_000))
            try await a.store.seed(.init(deckDeletions: decks.encoded()))
            _ = try await a.pass()
            try #require(a.store.body(at: path) != nil)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deletePersonalDevotional(id: "original")
                _ = try await a.pass()
            }
            #expect(try files.documents.held().isEmpty)
            #expect(try files.reviews.paths().isEmpty)
            #expect(try LampPresentationDeckStore(rootURL: a.library.rootURL).decks().isEmpty)
            #expect(a.store.body(at: path) == nil)
        }
    }

    /// The deck's file here is gone once swept, so the time is known only on
    /// this pass: it can't wait for the server to give its copy.
    @Test func aSweptDeckPathBeatsAnUploadAfterTheWritingWent() async throws {
        try await withClients { a, _ in
            let deck = try draftDeck(a)
            let path = try LampSyncFolderLayout.deckPath(deckID: deck.id)
            try await a.library.savePersonalDevotional(myDraft())
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 5_000) { try await a.pass() }
            try #require(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.presentSince == deletion + 5_000)
            a.store.beforeRead(path) { throw URLError(.timedOut) }
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deletePersonalDevotional(id: "original")
                _ = try await a.pass()
            }
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion + 5_001)
            #expect(a.store.body(at: path) == nil)
        }
    }

    @Test func marksSurviveASweepEvenWithoutTheirDocument() async throws {
        try await withClients { a, _ in
            try await a.library.savePersonalDevotional(myDraft())
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let review = marked("original", document: "Outline.md")
            try files.reviews.save(review)
            let path = try LampSyncFolderLayout.writingReviewPath(writingID: "original", document: "Outline.md")
            let doc = try LampWritingWorkspaceLayout.documentPath(writingID: "original", name: "Outline.md")
            // The document has returned on the server and is still due here.
            let revision = try await a.store.write(Data([3]), to: doc, condition: .ifAbsent)
            let manifest = try LampSyncLibraryManifest()
                .removing(path, at: deletion, revision: nil)
                .removing(doc, at: deletion, revision: nil)
                .recordingWrite(doc, revision: revision, replacing: nil, at: deletion + 1)
            try await a.store.seed(.init(personalDeletions: deletionLedger(), manifest: manifest))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
                try await a.library.savePersonalDevotional(myDraft())
                _ = try await a.pass()
            }
            #expect(try files.documents.documents(writingID: "original").map(\.data) == [Data([3])])
            #expect(a.store.body(at: path) != nil)
            _ = try await a.pass()
            #expect(a.store.body(at: path) != nil)
            #expect(try files.reviews.paths() == [path])
        }
    }

    @Test func marksSeenBeforeAnotherDeviceRestoresTheDocumentSurvive() async throws {
        try await withClients { b, c in
            // The marks cleanup reads the wall clock, even with the library clock fixed.
            let swept = Int64(Date().timeIntervalSince1970 * 1_000) - 60_000
            let doc = try LampWritingWorkspaceLayout.documentPath(writingID: "original", name: "Outline.md")
            let path = try LampSyncFolderLayout.writingReviewPath(writingID: "original", document: "Outline.md")
            let review = marked("original", document: "Outline.md")
            let survivor = LampSyncWritingFiles(libraryRoot: c.library.rootURL)
            try survivor.documents.write(Data([3]), writingID: "original", name: "Outline.md", replacing: nil)
            for client in [b, c] {
                try await client.library.savePersonalDevotional(myDraft())
                let reviews = LampWritingReviewStore(rootURL: client.library.rootURL)
                try reviews.save(review)
                let url = try reviews.url(writingID: "original", document: "Outline.md")
                try FileManager.default.setAttributes(
                    [.modificationDate: Date(timeIntervalSince1970: Double(swept) / 1_000 - 10)],
                    ofItemAtPath: url.path)
            }
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "original", at: swept)
            let manifest = try LampSyncLibraryManifest()
                .removing(doc, at: swept, revision: nil)
                .removing(path, at: swept, revision: nil)
            try await b.store.seed(.init(personalDeletions: ledger.encoded(), manifest: manifest))

            try await LampLibrary.$fixedMilliseconds.withValue(swept + 60_000) {
                _ = try await b.pass()
                #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == swept)
                _ = try await c.pass()
            }
            try #require(c.store.body(at: doc) == Data([3]))
            #expect(c.store.body(at: path) != nil)
            #expect(try survivor.reviews.review(writingID: "original", document: "Outline.md") == review)
        }
    }

    @Test func marksGoWhenTheDocumentTombstoneStandsWithoutACopy() async throws {
        try await withClients { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let path = try LampSyncFolderLayout.writingReviewPath(writingID: "original", document: "Outline.md")
            let doc = try LampWritingWorkspaceLayout.documentPath(writingID: "original", name: "Outline.md")
            try files.reviews.save(marked("original", document: "Outline.md"))
            let manifest = try LampSyncLibraryManifest()
                .removing(path, at: deletion, revision: nil)
                .removing(doc, at: deletion, revision: nil)
            try await a.store.seed(.init(personalDeletions: deletionLedger(), manifest: manifest))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
                try await a.library.savePersonalDevotional(myDraft())
                _ = try await a.pass()
            }
            #expect(a.store.body(at: path) == nil)
            #expect(try files.reviews.paths().isEmpty)
            try files.documents.write(Data([4]), writingID: "original", name: "Outline.md", replacing: nil)
            _ = try await a.pass()
            #expect(a.store.body(at: path) == nil)
            #expect(try files.reviews.paths().isEmpty)
        }
    }

    @Test func anOpenDraftKeepsItsDeckAndPuttingItBackResumesFileSync() async throws {
        try await withClients { a, _ in
            let files = try draftFiles(a)
            let deck = try draftDeck(a)
            let store = LampPresentationDeckStore(rootURL: a.library.rootURL)
            try await a.library.savePersonalDevotional(myDraft())
            try await a.store.seed(.init(personalDeletions: deletionLedger()))
            _ = try await a.pass(openWritings: { ["original"] })
            try #require(try await a.library.heldWriting(id: "original") == nil)
            #expect(try store.decks().map(\.id) == [deck.id])
            #expect(try LampPresentationDeckSync.deletions(in: a.library.rootURL).isEmpty)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
                _ = try await a.library.savePersonalDevotional(myDraft())
                _ = try await a.pass(openWritings: { ["original"] })
                let paths = Set(try files.reviews.paths() + files.documents.held().keys)
                #expect(paths.isSubset(of: a.lastOutcome?.uploaded ?? []))
                _ = try await a.pass()
            }
            #expect(try await a.library.heldWriting(id: "original") != nil)
            try expectDraftFiles(files, under: "original")
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test func aDiscardedDraftIsSweptOnTheNextPass() async throws {
        try await withClients { a, _ in
            let files = try draftFiles(a)
            let deck = try draftDeck(a)
            let store = LampPresentationDeckStore(rootURL: a.library.rootURL)
            let paths = Set(try files.reviews.paths() + files.documents.held().keys)
            try await a.library.savePersonalDevotional(myDraft())
            try await a.store.seed(.init(personalDeletions: deletionLedger()))
            _ = try await a.pass(openWritings: { ["original"] })
            try #require(try await a.library.heldWriting(id: "original") == nil)
            try expectDraftFiles(files, under: "original")
            try #require(try store.decks().map(\.id) == [deck.id])
            _ = try await a.pass(openWritings: { [] })
            #expect(try files.documents.held().isEmpty)
            #expect(try files.reviews.paths().isEmpty)
            #expect(try store.decks().isEmpty)
            #expect(paths.isSubset(of: Set(a.lastOutcome?.tombstoned ?? [])))
        }
    }

    @Test func anOpenWritingsPathsAreWithheldFromThePlan() async throws {
        try await withClients(listsRevisions: false) { a, _ in
            let files = try draftFiles(a)
            let deck = try draftDeck(a)
            try await a.library.savePersonalDevotional(myDraft())
            let deckPath = try LampSyncFolderLayout.deckPath(deckID: deck.id)
            // A deck awaiting removal can still appear in a folder listing without a revision.
            _ = try await a.store.write(Data([8]), to: deckPath, condition: .ifAbsent)
            let prose = try LampSyncFolderLayout.writingReviewPath(writingID: "original")
            let queued = try LampWritingWorkspaceLayout.documentPath(writingID: "original", name: "Removed.md")
            let picture = "WritingMedia/\(LampSyncLibrarySide.remoteWritingModuleID)/original/other.png"
            var manifest = LampSyncLibraryManifest()
            for path in [prose, deckPath] {
                manifest = try manifest.removing(path, at: deletion, revision: nil)
            }
            for path in [picture, queued] {
                let revision = try #require(try await a.store.write(Data([9]), to: path, condition: .ifAbsent))
                manifest = try manifest.recordingWrite(path, revision: revision, replacing: nil, at: deletion - 1)
            }
            // A review upload can reach the listing before its manifest write.
            let other = try LampSyncFolderLayout.writingReviewPath(writingID: "original", document: "Other.md")
            _ = try await a.store.write(Data([7]), to: other, condition: .ifAbsent)
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) { $0.record(queued, at: deletion) }
            var decks = LampPresentationDeckDeletionLedger()
            decks.record(deck.id, at: Date(timeIntervalSince1970: Double(deletion) / 1_000))
            try await a.store.seed(.init(personalDeletions: deletionLedger(), deckDeletions: decks.encoded(),
                                         manifest: manifest))
            _ = try await a.pass(openWritings: { ["original"] })
            try #require(try await a.library.heldWriting(id: "original") == nil)
            let outcome = try #require(a.lastOutcome)
            #expect(outcome.failures.isEmpty)
            #expect(outcome.deletionsNotCarriedOut.isEmpty)
            #expect(outcome.tombstoned.isEmpty)
            #expect(outcome.deletedLocally.isEmpty)
            #expect(outcome.reaped.isEmpty)
            #expect(outcome.installed.isEmpty)
            let local = Set(try files.reviews.paths() + files.documents.held().keys + [deckPath])
            #expect(local.isDisjoint(with: outcome.uploaded))
            #expect(outcome.missing.isEmpty)
            #expect(a.lastResult?.gaps.isEmpty == true)
            #expect(a.lastResult?.manifest.entry(at: other) == nil)
            #expect(!a.store.asked.contains(deckPath))
            #expect(a.lastResult?.manifest.entry(at: queued)?.isMember == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[queued] == deletion)
            #expect(try LampPresentationDeckStore(rootURL: a.library.rootURL).decks().map(\.id) == [deck.id])
            try expectDraftFiles(files, under: "original")
        }
    }

    @Test func aSecondOpenerDoesNotReplayAFinishedMove() async throws {
        try await withClients(.devotional) { a, _ in
            _ = try await pending(a)
            let path = a.library.rootURL.appendingPathComponent("UserData.sqlite").path
            let first = try DatabaseQueue(path: path)
            let second = try DatabaseQueue(path: path)
            try await first.write { try $0.execute(sql: "DROP TABLE writing_file_moves") }
            let raced = LockedValue(false)
            try await second.writeWithoutTransaction { db in
                try #require(try !db.tableExists("writing_file_moves"))
                // Let the other connection finish the migration and move just
                // before this one acquires SQLite's write lock.
                db.trace { event in
                    guard case let .statement(statement) = event,
                          statement.sql.uppercased().hasPrefix("BEGIN IMMEDIATE") else { return }
                    do {
                        try first.writeWithoutTransaction { other in
                            try LampLibrary.prepareWritingFileMoves(other)
                            try other.execute(sql: "DELETE FROM writing_file_moves")
                            raced.withLock { $0 = other.changesCount == 1 }
                        }
                    } catch { Issue.record(error) }
                }
                defer { db.trace(nil) }
                try LampLibrary.prepareWritingFileMoves(db)
            }
            try #require(raced.withLock { $0 })
            #expect(try await moves(a).isEmpty)
        }
    }

    @Test func standingLinksAreMovedOnce() async throws {
        try await withClients(.devotional) { a, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let new = try await pending(a)
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { try $0.execute(sql: "DROP TABLE writing_file_moves") }
            try files.documents.write(Data([1]), writingID: "original", name: "A.md", replacing: nil)
            try await LampLibrary(rootURL: a.library.rootURL, movesWritingFiles: true)
                .moveRescuedWritingFiles(device: "Mac")
            #expect(try files.documents.documents(writingID: new).map(\.data) == [Data([1])])
            try #require(try files.documents.write(Data([2]), writingID: "original", name: "A.md", replacing: nil))
            try await LampLibrary(rootURL: a.library.rootURL, movesWritingFiles: true)
                .moveRescuedWritingFiles(device: "Mac")
            #expect(try files.documents.documents(writingID: "original").map(\.data) == [Data([2])])
            #expect(try files.documents.documents(writingID: new).count == 1)
        }
    }

    @Test func pictureLostAfterExportDoesNotBlockTheNextPass() async throws {
        try await withClients(.devotional) { a, b in
            _ = try await a.pass()
            let folder = a.library.rootURL.appendingPathComponent("Media/Devotionals/original")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let sun = folder.appendingPathComponent("sun.png")
            try Data([1]).write(to: sun)
            try await saveWriting(a, "![Sun](lamp-media://original/sun.png)")
            try await deleteElsewhere(b, path: "Writing/study.lamp")
            _ = try await a.pass(whileGathering: {
                do { try FileManager.default.removeItem(at: sun) }
                catch { Issue.record(error) }
            })
            try #require(a.lastOutcome?.deletedLocally == ["Writing/study.lamp"])
            let notice = try #require(a.lastResult?.rescued.first)
            #expect(notice.droppedPictures)
            let saved = try #require(try await a.library.personalDevotionals().first)
            #expect(saved.id != "original")
            #expect(saved.content == "Sun")
            _ = try await a.pass()
            #expect(a.lastOutcome?.failures == [])
            #expect(a.lastOutcome?.uploaded.contains("Writing/writing.lamp") == true)
        }
    }

    @Test func aThirdLibraryGetsOnlyTheRescuedNoteAndSettles() async throws {
        try await withClients { a, b in
            let c = try Client(sharing: a.store)
            defer { c.remove() }
            try await note(a, 0, "Agreed")
            _ = try await a.pass()
            try await c.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1_000)
            _ = try await c.pass()
            try #require(try await c.library.agreedItems(moduleID: "study")?.seconds.count == 1)
            try await note(a, 0, "Offline")
            let key = "study:\(first)"
            let before = try await a.library.personalDeletionLedger().entry(.note, key)
            try await deleteElsewhere(b)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
                _ = try await a.pass()
                try #require(a.lastResult?.rescued.first?.noteReferences == [first])
                #expect(try await a.library.personalDeletionLedger().entry(.note, key) == before)
                _ = try await a.pass()
                try #require(a.lastOutcome?.uploaded.contains("Notes/notes.lamp") == true)
                _ = try await c.pass()
                #expect(c.lastOutcome?.deletedLocally == [path])
                for _ in 0..<4 {
                    for client in [a, b, c] {
                        _ = try await client.pass()
                        try #require(client.lastOutcome?.failures.isEmpty == true)
                    }
                }
                for client in [a, b, c] {
                    #expect(try await client.library.editableModule(id: "study") == nil)
                    #expect(try await client.library.installedModules().allSatisfy { $0.id != "study" })
                    let notes = try await client.library.verseNotes()
                    #expect(notes.map(\.reference) == [first])
                    #expect(notes.map(\.content) == ["Offline"])
                    #expect(try await client.library.personalDeletionLedger().entry(.note, key) == before)
                }
                #expect(try await c.library.pendingRescueNotices().isEmpty)
                #expect(a.store.body(at: path) == nil)
                for _ in 0..<2 {
                    for client in [a, b, c] { try await client.expectQuietPass() }
                }
            }
        }
    }

    @Test func aThirdLibraryGetsOnlyTheRescuedWritingAndSettles() async throws {
        try await thirdLibrary(openEditor: false)
    }

    @Test func aThirdLibraryGetsOneDawnAfterEditorRecoveryAndSettles() async throws {
        try await thirdLibrary(openEditor: true)
    }

    private func thirdLibrary(openEditor: Bool) async throws {
        try await withClients(.devotional) { a, b in
            let c = try Client(sharing: a.store)
            defer { c.remove() }
            try await saveWriting(a, "Agreed")
            _ = try await a.pass()
            try await c.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1_000)
            _ = try await c.pass()
            try #require(try await c.library.agreedItems(moduleID: "study")?.seconds.count == 1)
            try await saveWriting(a, "Offline")
            let held = try await a.library.heldWriting(id: "original")?.lastModified
            try await deleteElsewhere(b, path: "Writing/study.lamp")
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
                // C first sees the tombstone together with the new presence.
                // Reusing the old key would make C's module later than the tombstone.
                _ = try await a.pass()
                try #require(a.lastResult?.rescued.count == 1)
                if openEditor {
                    _ = try await a.library.recoverWriting(dawn("After"), savedAt: held)
                }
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
                    let writings = try await client.library.personalDevotionals()
                    #expect(writings.map(\.content) == [openEditor ? "After" : "Offline"])
                    if openEditor { #expect(writings.map(\.title) == ["Dawn"]) }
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

    @Test(arguments: [false, true])
    func recordedExportWithoutItemListNeedsNoRescue(otherSource: Bool) async throws {
        try await withClients { b, a in
            try await note(b, 0, "A")
            try await note(b, 1, "B")
            _ = try await b.pass()
            try await deleteElsewhere(a)
            let root = b.library.rootURL
            let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
            try await db.write { try $0.execute(sql: "DELETE FROM agreed_module_exports") }
            try #require(try await b.library.agreedItems(moduleID: "study") == nil)
            let digest = try #require(b.record(path)?.uploadedDigest)
            if otherSource {
                var records = LampSyncFileRecords.load(fromLibraryAt: root)
                records.recordInstall(path, in: "other", revision: "peer", digest: digest)
                records.recordInstall(path, in: b.source, revision: "earlier", digest: "different")
                try records.save(toLibraryAt: root)
            }
            _ = try await b.pass()
            #expect(b.lastOutcome?.deletedLocally == [path])
            #expect(try await b.library.verseNotes().isEmpty)
            #expect(try await b.library.pendingRescueNotices().isEmpty)
            #expect(b.lastResult?.rescued.isEmpty == true)
        }
    }

    private struct ForeignLibrary: LampSyncPassLibrary {
        let side: LampSyncLibrarySide

        func install(_ path: String, from url: URL) async throws -> String? {
            try await side.install(path, from: url)
        }

        func reconcile(_ downloaded: [String: URL]) async throws -> [String: URL] {
            try await side.reconcile(downloaded)
        }

        func deleteLocally(_ path: String) async throws {
            try await side.deleteLocally(path)
        }

        func deleteLocally(_ path: String, agreedDigest: String?, moduleExportAgreed: Bool) async throws {
            try await side.deleteLocally(path, agreedDigest: agreedDigest, moduleExportAgreed: moduleExportAgreed)
        }
    }

    private func foreignPass(
        _ a: Client, records: inout LampSyncFileRecords, digests: [LampExactID: Set<String>]? = nil,
        expectingExportDifferentFrom recorded: String? = nil
    ) async throws -> (LampSyncBundlePass.Outcome, LampSyncLibrarySide.Learned) {
        let learned = LampSyncLibrarySide.Learned()
        let side = LampSyncLibrarySide(
            library: a.library, workspace: a.root.appendingPathComponent("foreign"), learned: learned,
            readRemote: { _ in throw CocoaError(.fileReadNoSuchFile) }
        )
        let pass = LampSyncBundlePass(
            store: a.store, library: ForeignLibrary(side: side), source: a.source, now: { self.deletion }
        )
        let outcome = try await pass.run(gathering: {
            let exports = try await side.editableCollections { _ in nil }
            var gathered = LampSyncBundlePass.Gathered()
            gathered.local = LampSyncLocalFiles.describe(exports.candidates).files
            gathered.refused = exports.refused
            gathered.moduleDigestsByPath = digests
            if let recorded {
                let file = try #require(gathered.local.first { $0.path == self.path })
                try #require(file.digest != recorded)
            }
            return gathered
        }, records: &records)
        #expect(outcome.failures.isEmpty)
        return (outcome, learned)
    }

    private func downloadThenDelete(_ reader: Client) async throws -> String {
        let sender = try Client(sharing: reader.store)
        defer { sender.remove() }
        let remover = try Client(sharing: reader.store)
        defer { remover.remove() }
        let bytes = try ArrivalFixture.notes()
        let file = sender.root.appendingPathComponent("study.lamp")
        try bytes.write(to: file)
        try await sender.library.install(from: file)
        _ = try await sender.pass()
        try #require(sender.lastOutcome?.uploaded.contains(path) == true)
        try #require(reader.store.body(at: path) == bytes)
        _ = try await reader.pass()
        try #require(reader.lastOutcome?.installed.contains(path) == true)
        let digest = LampSyncContentRevision.digest(for: bytes)
        try #require(reader.record(path)?.uploadedDigest == digest)
        try await deleteElsewhere(remover)
        return digest
    }

    @Test func anUntouchedDownloadWithoutRenamedAtGoesWithItsModule() async throws {
        let reader = try Client()
        defer { reader.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            let digest = try await downloadThenDelete(reader)
            var exported: String?
            _ = try await reader.pass(adoptsEditableModules: true, whileGathering: {
                do {
                    let bytes = try await reader.library.editableModuleArchive(id: "study")
                    exported = LampSyncContentRevision.digest(for: bytes)
                } catch { Issue.record(error) }
            })
            let exportDigest = try #require(exported)
            try #require(exportDigest != digest)
            try #require(reader.lastResult?.adoption.map(\.verdict) == [.adopted])
            try #require(reader.lastOutcome?.deletedLocally == [path])
            #expect(reader.lastResult?.rescued.isEmpty == true)
            #expect(try await reader.library.pendingRescueNotices().isEmpty)
            #expect(try await reader.library.verseNotes().isEmpty)
        }
    }

    private func checkForeignRemoval(
        _ client: Client, records: inout LampSyncFileRecords, digest: String, expected: [String] = []
    ) async throws {
        let (outcome, learned) = try await foreignPass(
            client, records: &records, digests: [LampExactID(path): [digest]], expectingExportDifferentFrom: digest
        )
        try #require(outcome.deletedLocally == [path])
        #expect(try await client.library.editableModule(id: "study") == nil)
        let rescued = try await client.library.verseNotes().map(\.content).sorted()
        #expect(rescued == expected)
        #expect(learned.rescued.map(\.noteCount) == (expected.isEmpty ? [] : [expected.count]))
        #expect(try await client.library.pendingRescueNotices() == learned.rescued)
    }

    @Test func aForeignPassTakesAnUntouchedDownloadWithItsModule() async throws {
        let reader = try Client()
        defer { reader.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            let digest = try await downloadThenDelete(reader)
            var records = LampSyncFileRecords.load(fromLibraryAt: reader.library.rootURL)
            let adopted = try await reader.library.makeInstalledModulesEditable(
                kinds: [.notes], records: records, source: reader.source, removedHere: [:]
            )
            try #require(adopted.map(\.verdict) == [.adopted])
            try await checkForeignRemoval(reader, records: &records, digest: digest)
        }
    }

    @Test func anEditAfterConversionIsStillRescued() async throws {
        let reader = try Client()
        defer { reader.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            let digest = try await downloadThenDelete(reader)
            var records = LampSyncFileRecords.load(fromLibraryAt: reader.library.rootURL)
            let adopted = try await reader.library.makeInstalledModulesEditable(
                kinds: [.notes], records: records, source: reader.source, removedHere: [:]
            )
            try #require(adopted.map(\.verdict) == [.adopted])
            try await note(reader, 0, "Edited")
            try await note(reader, 2, "Added")
            try await checkForeignRemoval(reader, records: &records, digest: digest, expected: ["Added", "Edited"])
        }
    }

    private func moveAndRemove(_ client: Client, editedBefore: Bool = false, editedAfter: Bool = false) async throws {
        let original = try ArrivalFixture.notes()
        let file = client.root.appendingPathComponent("study.lamp")
        let bytes = try editedBefore ? ArrivalFixture.notes(edited: true) : original
        try bytes.write(to: file)
        var records = ArrivalFixture.records(original, source: client.source)
        let digest = LampSyncContentRevision.digest(for: original)
        try #require((LampSyncContentRevision.digest(for: bytes) != digest) == editedBefore)
        try await client.library.importEditableModule(
            from: file, forSync: true, firstConversion: true, records: records, removedHere: [:]
        )
        if editedBefore {
            #expect(try await client.library.agreedItems(moduleID: "study") == nil)
        }
        if editedAfter {
            try await note(client, 0, "Edited")
            try await note(client, 2, "Added")
        }
        let manifest = try LampSyncLibraryManifest().removing(path, at: deletion, revision: "r1")
        try await client.store.seed(.init(manifest: manifest))
        let expected = editedBefore ? ["B", "Edited"] : editedAfter ? ["Added", "Edited"] : []
        try await checkForeignRemoval(client, records: &records, digest: digest, expected: expected)
    }

    @Test func anOwnModuleMovedUnchangedGoesWithItsModule() async throws {
        try await withClients { client, _ in try await moveAndRemove(client) }
    }

    @Test func aNoteEditedBeforeTheMoveLeavesNoList() async throws {
        try await withClients { client, _ in try await moveAndRemove(client, editedBefore: true) }
    }

    @Test func anEditAfterTheMoveIsStillRescued() async throws {
        try await withClients { client, _ in try await moveAndRemove(client, editedAfter: true) }
    }

    @Test func foreignPassUsesRecordedExportWithoutItemList() async throws {
        try await withClients { a, b in
            try await note(a, 0, "A")
            try await note(a, 1, "B")
            _ = try await a.pass()
            try await deleteElsewhere(b)
            let root = a.library.rootURL
            let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
            try await db.write { try $0.execute(sql: "DELETE FROM agreed_module_exports") }
            try #require(try await a.library.agreedItems(moduleID: "study") == nil)
            var records = LampSyncFileRecords.load(fromLibraryAt: root)
            let (outcome, learned) = try await foreignPass(a, records: &records)
            #expect(outcome.deletedLocally == [path])
            #expect(try await a.library.editableModule(id: "study") == nil)
            #expect(try await a.library.verseNotes().isEmpty)
            #expect(learned.rescued.isEmpty)
            #expect(try await a.library.pendingRescueNotices().isEmpty)
        }
    }

    @Test func foreignPassRescuesOnlyTheConflictWithAgreementElsewhere() async throws {
        try await foreignRescue(otherPath: "Notes/caf\u{e9}.lamp", expected: ["Here"])
    }

    @Test func foreignPassRescuesUnsyncedNotesDespiteAPlanningSeed() async throws {
        try await foreignRescue(otherPath: nil, expected: ["Here", "Unsynced"])
    }

    @Test func foreignPassRescuesUnsyncedNotesWithOnlyATwinAgreement() async throws {
        try await foreignRescue(otherPath: "Notes/cafe\u{301}.lamp", expected: ["Here", "Unsynced"])
    }

    private func foreignRescue(otherPath: String?, expected: [String]) async throws {
        let a = try Client()
        defer { a.remove() }
        let peer = try Client()
        defer { peer.remove() }
        let id = "caf\u{e9}"
        let path = "Notes/\(id).lamp"
        for (client, text) in [(a, "Here"), (peer, "Other")] {
            try await client.library.createEditableModule(kind: .notes, name: "Study", id: id, renamedAt: 1_000)
            try await client.library.setPersonalVerseNote(reference: first, moduleID: id, content: text)
        }
        try await a.library.setPersonalVerseNote(reference: first + 1, moduleID: id, content: "Unsynced")
        let file = a.root.appendingPathComponent("peer.lamp")
        try await peer.library.editableModuleArchive(id: id).write(to: file)
        _ = try await a.library.setAsideSyncConflicts(from: file)
        try #require(try await a.library.pendingSyncConflicts().count == 1)
        try #require(try await a.library.agreedItems(moduleID: id) == nil)

        let manifest = try LampSyncLibraryManifest().removing(path, at: deletion, revision: "r1")
        try await a.store.seed(.init(manifest: manifest))
        let bytes = try await a.library.editableModuleArchive(id: id)
        let digest = LampSyncContentRevision.digest(for: bytes)
        var records = LampSyncFileRecords()
        // The engine plans against just one endpoint. A provisional record
        // for a local file need never have reached that endpoint.
        records.recordInstall(path, in: a.source, revision: "r1", digest: otherPath == nil ? digest : "old")
        var digests: [LampExactID: Set<String>] = [LampExactID(path): ["old"]]
        if let otherPath { digests[LampExactID(otherPath), default: []].insert(digest) }

        let (outcome, learned) = try await foreignPass(a, records: &records, digests: digests)
        #expect(outcome.deletedLocally == [path])
        #expect(try await a.library.editableModule(id: id) == nil)
        #expect(try await a.library.verseNotes().map(\.content).sorted() == expected)
        #expect(learned.rescued.first?.noteCount == expected.count)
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
            try await note(a, 1, "B edited")
            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally == [path])
            #expect(try await a.library.verseNotes().map(\.content).sorted() == ["A", "B edited"])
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
                    WHEN EXISTS (SELECT 1 FROM rescued_items)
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
            #expect(try await links(db).isEmpty)
            try await db.write { try $0.execute(sql: "DROP TRIGGER reject_notice") }
            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally == [path])
            #expect(try Data(contentsOf: destination) == Data([1]))
            #expect(try await links(db) == ["study:\(first)"])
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

    @Test func conflictAfterAgreementOverridesTheListedSecond() async throws {
        try await withClients { a, b in
            try await note(a, 0, "Here")
            _ = try await a.pass()
            let agreed = try #require(try await a.library.agreedItems(moduleID: "study"))
            let peer = try Client()
            defer { peer.remove() }
            try await peer.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1_000)
            try await note(peer, 0, "Other")
            let file = a.root.appendingPathComponent("study.lamp")
            try await peer.library.editableModuleArchive(id: "study").write(to: file)
            _ = try await a.library.mergeEditableModuleForSync(from: file, expectedID: "study", expectedKind: .notes)
            try #require(try await a.library.pendingSyncConflicts().count == 1)
            let here = try #require(try await a.library.verseNotes(reference: first, moduleID: "study").first)
            try #require(agreed.seconds[LampExactID(here.id)] == Int(here.lastModified.timeIntervalSince1970))
            try #require(try await a.library.agreedItems(moduleID: "study") == agreed)
            // Another verse rules out the whole-file shortcut.
            try await note(a, 1, "Later")
            try await deleteElsewhere(b)
            _ = try await a.pass()
            #expect(try await a.library.verseNotes(reference: first).map(\.content) == ["Here"])
            #expect(a.lastResult?.rescued.first?.noteReferences == [first, first + 1])
        }
    }

    private func addPicture(_ client: Client) async throws {
        let module = client.library.rootURL.appendingPathComponent("Media/Notes/module-study")
        try FileManager.default.createDirectory(at: module, withIntermediateDirectories: true)
        try Data([2]).write(to: module.appendingPathComponent("new.png"))
        try await client.library.setPersonalVerseNote(reference: first, moduleID: "study",
            content: "After ![New](media/p)", footnotes: [.init(id: "1", content: "[See](media/p)")],
            mediaJSON: #"[{"id":"p","filename":"new.png","future":"kept"}]"#)
    }

    private func remove(_ client: Client, kind: LampModuleKind = .notes) async throws {
        let removed = try await client.library.removeEditableModuleDeletedElsewhere(
            id: "study", kind: kind, ifUnchangedSince: nil)
        try #require(removed)
    }

    @Test func agreementChangedDuringCopyDefersRemoval() async throws {
        try await withClients { a, _ in
            try await note(a, 1, "Agreed")
            _ = try await a.pass()
            try #require(try await a.library.agreedItems(moduleID: "study") != nil)
            try await addPicture(a)
            let root = a.library.rootURL
            let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
            let revision = try #require(try await a.library.editableModuleSaveTimes().first?.revision)
            let removed = try await a.library.removeEditableModuleDeletedElsewhere(
                id: "study", kind: .notes, ifUnchangedSince: revision, beforeMoving: { _ in
                    do { try db.write { try $0.execute(sql: "DELETE FROM agreed_module_exports") } }
                    catch { Issue.record(error) }
                })
            #expect(!removed)
            #expect(try await a.library.agreedItems(moduleID: "study") == nil)
            #expect(try await a.library.verseNotes(moduleID: "study").count == 2)
            #expect(try await a.library.pendingRescueNotices().isEmpty)
            let destination = try #require(LampLibrary.noteMediaFolderURL(rootURL: root, reference: first))
            #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("new.png").path))
        }
    }

    @Test func collidingPictureIDRewritesOnlyIncomingLinks() async throws {
        try await withClients { a, _ in
            let folder = try #require(LampLibrary.noteMediaFolderURL(rootURL: a.library.rootURL, reference: first))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("old.png"))
            try await a.library.setPersonalVerseNote(reference: first, content: "![Old](media/p)",
                mediaJSON: #"[{"id":"p","filename":"old.png"}]"#)
            try await addPicture(a)
            let held = try await studyNote(a)
            try await remove(a)
            let saved = try #require(try await a.library.verseNotes().first)
            let data = try #require(saved.mediaJSON?.data(using: .utf8))
            let entries = try JSONDecoder().decode([[String: String]].self, from: data)
            #expect(entries.first == ["id": "p", "filename": "old.png"])
            let incoming = try #require(entries.first { $0["filename"] == "new.png" })
            let fresh = try #require(incoming["id"])
            #expect(UUID(uuidString: fresh) != nil && incoming["future"] == "kept")
            #expect(saved.content == "![Old](media/p)\n\n---\n\nAfter ![New](media/\(fresh))")
            #expect(saved.footnotes.first?.content == "[See](media/\(fresh))")
            #expect(try Data(contentsOf: folder.appendingPathComponent("new.png")) == Data([2]))
            #expect(try await a.library.pendingRescueNotices().first?.droppedPictures == false)
            // The rescue of the version a draft held is still known by its new picture ID.
            let same = try #require(try await a.library.recoverNote(held, over: held))
            #expect(same.note == saved && same.appended && !same.droppedPictures)
            let draft = LampVerseNote(moduleID: "study", reference: first, content: "Edited ![New](media/p)",
                                      footnotes: held.footnotes, mediaJSON: held.mediaJSON)
            let edited = try #require(try await a.library.recoverNote(draft, over: held)).note.content
            #expect(edited.hasPrefix("![Old](media/p)\n\n---\n\nEdited ![New](media/"))
            #expect(edited.components(separatedBy: "---").count == 2)
        }
    }

    /// The module's note names a file twice, so only its place tells which entry was given a new ID.
    @Test func aRenamedPictureIsKnownByItsPlace() async throws {
        try await withClients { a, _ in
            try await twoOfOnePicture(a, second: "p")
            let held = try await studyNote(a)
            try await remove(a)
            let saved = try #require(try await a.library.verseNotes(reference: first).first)
            let same = try #require(try await a.library.recoverNote(held, over: held))
            #expect(same.note == saved && same.appended)
        }
    }

    /// Another writer gave the picture an ID of its own, which rescuing the draft's version never would.
    @Test func anotherWritersPictureIDIsNotARescues() async throws {
        try await withClients { a, _ in
            try await twoOfOnePicture(a, second: "p")
            let held = try await studyNote(a)
            try await twoOfOnePicture(a, second: "cover")
            try await remove(a)
            let draft = LampVerseNote(moduleID: "study", reference: first, content: "Mine")
            let kept = try #require(try await a.library.recoverNote(draft, over: held)).note.content
            #expect(kept.contains("![Two](media/cover)") && kept.hasSuffix("---\n\nMine"))
        }
    }

    private func twoOfOnePicture(_ a: Client, second: String) async throws {
        try await addPicture(a)
        let folder = try #require(LampLibrary.noteMediaFolderURL(rootURL: a.library.rootURL, reference: first))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("old.png"))
        try await a.library.setPersonalVerseNote(reference: first, content: "![Old](media/p)",
            mediaJSON: #"[{"id":"p","filename":"old.png"}]"#)
        try await a.library.setPersonalVerseNote(
            reference: first, moduleID: "study", content: "![One](media/q) ![Two](media/\(second))", footnotes: [],
            mediaJSON: #"[{"id":"q","filename":"new.png"},{"id":"\#(second)","filename":"new.png"}]"#)
    }

    @Test func unreadableMediaDoesNotBlockAppending() async throws {
        try await withClients { a, _ in
            let raw = #"{ "unknown": 1 }"#
            try await a.library.setPersonalVerseNote(reference: first, content: "Before", mediaJSON: raw)
            try await addPicture(a)
            let held = try await studyNote(a)
            try await remove(a)
            let saved = try #require(try await a.library.verseNotes().first)
            #expect(saved.mediaJSON == raw)
            #expect(saved.content == "Before\n\n---\n\nAfter New")
            #expect(try await a.library.pendingRescueNotices().first?.droppedPictures == true)
            let same = try #require(try await a.library.recoverNote(held, over: held))
            #expect(same.note == saved && same.droppedPictures)
        }
    }

    @Test func emptyWritingGoesWithoutNotice() async throws {
        try await withClients(.devotional) { a, b in
            _ = try await a.pass()
            try await saveWriting(a, "Placeholder")
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { try $0.execute(sql: "UPDATE personal_devotionals SET title = ' ', content = ''") }
            try await deleteElsewhere(b, path: "Writing/study.lamp")
            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally == ["Writing/study.lamp"])
            #expect(try await a.library.personalDevotionals().isEmpty)
            #expect(try await a.library.pendingRescueNotices().isEmpty)
        }
    }

    @Test(arguments: ["draft", "document", "review", "cleared", "source", "chat"])
    func noticeOnlyReportsWorkLeftBehind(item: String) async throws {
        try await withClients(.devotional) { a, _ in
            try await saveWriting(a, "Text")
            let root = a.library.rootURL
            let workspace = LampWritingWorkspace.url(libraryRootURL: root, writingID: "original")
            let file: URL
            switch item {
            case "document": file = workspace.appendingPathComponent("Outline.md")
            case "review", "cleared":
                let store = LampWritingReviewStore(rootURL: root)
                let review = LampWritingReview(writingID: "original")
                try store.save(item == "review" ? review.markingAssistantChange(
                    from: "Old", to: "Text", at: Date(timeIntervalSince1970: 1_000)
                ) : review)
                file = try store.url(writingID: "original")
            case "source": file = workspace.appendingPathComponent("context/notes/Source.txt")
            case "chat": file = LampAgentChatTranscriptStore.directory(in: workspace)
                .appendingPathComponent("native-chat-test.json")
            default: file = workspace.appendingPathComponent(LampWritingWorkspace.draftFilename)
            }
            if item != "review" && item != "cleared" {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([1]).write(to: file)
            }
            let prior = try Data(contentsOf: file)
            try await remove(a, kind: .devotional)
            let notice = try #require(try await a.library.pendingRescueNotices().first)
            // A library that moves files copies its sources and chats.
            #expect(!notice.workspaceStayedUnderOldID)
            if ["document", "review", "cleared"].contains(item) {
                #expect(!FileManager.default.fileExists(atPath: file.path))
            } else {
                #expect(try Data(contentsOf: file) == prior)
            }
        }
    }

    @Test func erasureClearsOnlyItsOwnNoticesInTheWrite() async throws {
        try await withClients { a, _ in
            try await note(a, 0, "Note")
            try await remove(a)
            try await a.library.createEditableModule(kind: .devotional, name: "Talks", id: "talks", renamedAt: 2)
            try await a.library.savePersonalDevotional(LampDevotional(
                id: "original", moduleID: "talks", moduleName: "Talks", title: "Dawn", content: "Writing"))
            try #require(try await a.library.removeEditableModuleDeletedElsewhere(
                id: "talks", kind: .devotional, ifUnchangedSince: nil))
            let both = try await a.library.pendingRescueNotices()
            try #require(both.map(\.kind) == [.notes, .devotional])
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER reject_clear BEFORE DELETE ON rescue_notices
                    BEGIN SELECT RAISE(ABORT, 'erase interrupted'); END
                    """)
            }
            do {
                _ = try await a.library.erasePersonalData(kinds: [.notes])
                Issue.record("Expected the notice deletion to abort the erase")
            } catch is DatabaseError {}
            #expect(try await a.library.verseNotes().count == 1)
            #expect(try await a.library.pendingRescueNotices() == both)
            #expect(try await links(db) == ["original", "study:\(first)"])
            try await db.write { db in
                try db.execute(sql: "DROP TRIGGER reject_clear")
                // Erasing the kind must clear even a link with no destination row.
                try db.execute(sql: """
                    INSERT INTO rescued_items VALUES ('notes', 'missing', 'old', 1, 'gone', 2, NULL)
                    """)
            }
            _ = try await a.library.erasePersonalData(kinds: [.notes])
            #expect(try await a.library.pendingRescueNotices() == [both[1]])
            #expect(try await links(db) == ["original"])
            _ = try await a.library.erasePersonalData(kinds: [.writing])
            #expect(try await a.library.pendingRescueNotices().isEmpty)
            #expect(try await links(db).isEmpty)
        }
    }

    @Test func unreadableNoticeIsLoggedAndSkipped() async throws {
        try await withClients { a, _ in
            try await note(a, 0, "Note")
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { try $0.execute(sql: "INSERT INTO rescue_notices VALUES ('bad', x'FF')") }
            try await remove(a)
            try await confirmation { logged in
                try await LampLibrary.$logUnreadableRescueNotice.withValue({ _ in logged() }) {
                    let notices = try await a.library.pendingRescueNotices()
                    #expect(notices.map(\.noteReferences) == [[first]])
                }
            }
        }
    }

    @Test func missingPicturesLeaveCaptionsAndALegacyBlockPlaceholder() async throws {
        try await withClients(.devotional) { a, _ in
            let url = "lamp-media://original/away.png"
            let text = "View ![Away](\(url)) ![Other](media/other)"
            let blocks = try JSONSerialization.data(withJSONObject: [["type": "image", "mediaId": url]])
            try await a.library.savePersonalDevotional(LampDevotional(
                id: "original", moduleID: "study", moduleName: "Study", title: "Dawn", content: text,
                contentJSON: String(decoding: blocks, as: UTF8.self),
                footnotes: "[See](\(url)) ![](media/other)",
                mediaJSON: #"[{"id":"other","filename":"other.png"}]"#))
            try await remove(a, kind: .devotional)
            let saved = try #require(try await a.library.personalDevotionals().first)
            let data = try #require(saved.contentJSON?.data(using: .utf8))
            let kept = try JSONDecoder().decode([[String: String]].self, from: data)
            #expect(kept.first?["mediaId"] == "[Picture unavailable]")
            #expect(saved.content == "View Away Other")
            #expect(saved.footnotes == "See [Picture unavailable]")
            #expect(saved.mediaJSON == "[]")
            #expect(try await a.library.pendingRescueNotices().first?.droppedPictures == true)
        }
    }
}
