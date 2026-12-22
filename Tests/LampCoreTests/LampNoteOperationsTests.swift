import Foundation
import GRDB
@_spi(Testing) @testable import LampCore
import LampModuleKit
import Testing

struct LampNoteOperationsTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let first = 1_001_000
    private let second = 1_001_001
    private let third = 1_001_002

    @Test func aPublicSaveRefusesAnotherKeyWithoutChangingMyNotes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let moduleID = LampPersonalModule.notes.id
        try await library.setPersonalVerseNote(reference: second, content: "Original")
        let rows = try await library.verseNotes(moduleID: moduleID)
        let ledger = try await library.personalDeletionLedger()
        let revision = try await library.personalRevision(of: .note)
        let stray = LampVerseNote(id: "study:1001001", reference: second, content: "Held")
        await #expect(throws: LampLibraryError.invalidPersonalContent("The note ID must match its module and verse.")) {
            try await library.saveVerseNote(stray)
        }
        #expect(try await library.verseNotes(moduleID: moduleID) == rows)
        #expect(try await library.personalDeletionLedger() == ledger)
        #expect(try await library.personalRevision(of: .note) == revision)
    }

    @Test func aPlantedNoteStillRequiresTheVersesOwnKeyForAPublicSave() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let stray = LampVerseNote(id: "study:1001001", reference: second, content: "Held")
        let planted = try await library.plantVerseNote(stray)
        #expect(try await library.verseNotes(reference: second) == [planted])
        await #expect(throws: LampLibraryError.invalidPersonalContent("The note ID must match its module and verse.")) {
            try await library.saveVerseNote(planted, preserveLastModified: true)
        }
        let own = LampVerseNote(id: "personal-notes:1001001", reference: second, content: "Mine")
        let saved = try await library.saveVerseNote(own)
        #expect(try await library.verseNotes(reference: second).contains(saved))
    }

    @Test func aCollectionReadsAsItsChaptersInOrder() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.createEditableModule(kind: .notes, name: "Study")
        try await library.setPersonalVerseNote(reference: second, moduleID: "study", content: "Another module")
        for reference in [43_003_016, second, 1_002_001, first] {
            try await library.setPersonalVerseNote(
                reference: reference, title: "Title", content: "Text", verseReferences: [second],
                footnotes: [.init(id: "a", content: "Aside")], mediaJSON: "[]"
            )
        }
        // My Notes can also hold several old IDs on a verse.
        for (id, time) in [("z", 200), ("b", 100), ("a", 100)] {
            let note = LampVerseNote(id: id, reference: first, content: id,
                                     lastModified: Date(timeIntervalSince1970: Double(time)))
            try await library.plantVerseNote(note, preserveLastModified: true)
        }
        var chapters: [LampVerseNote] = []
        for (book, chapter) in [(1, 1), (1, 2), (43, 3)] {
            chapters += try await library.verseNotes(bookNumber: book, chapterNumber: chapter)
        }
        let notes = try await library.verseNotes(moduleID: "personal-notes")
        #expect(notes.count == 7)
        #expect(notes == chapters)
        let study = try await library.verseNotes(moduleID: "study")
        #expect(study.map(\.content) == ["Another module"])
    }

    @Test func anEditKeepsTheShownNotesDetailsAndLeavesItsOldKeyAlone() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let shown = LampVerseNote(
            id: "study:1001001", moduleID: LampPersonalModule.notes.id, reference: second, content: "Original",
            verseReferences: [third], footnotes: [.init(id: "f", kind: "note", content: "Aside")],
            mediaJSON: #"[{"filename":"sun.png"}]"#, lastModified: Date(timeIntervalSince1970: 4_000_000_000)
        )
        try await library.saveVerseNote(LampVerseNote(
            id: "personal-notes:1001001", reference: second, content: "Older",
            lastModified: Date(timeIntervalSince1970: 100)
        ), preserveLastModified: true)
        try await library.plantVerseNote(shown, preserveLastModified: true)
        // Remove the presence recorded by planting the row so any ledger write here is visible.
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: "DELETE FROM personal_sync_ledger WHERE kind = 'note' AND item_key = ?",
                           arguments: [shown.id])
        }
        #expect(try await library.verseNotes(reference: second).first == shown)
        try await library.setPersonalVerseNote(reference: second, content: "Creation")
        let rows = try await library.verseNotes(reference: second)
        #expect(rows.map(\.id) == ["personal-notes:1001001"])
        #expect(rows.first?.verseReferences == shown.verseReferences)
        #expect(rows.first?.footnotes == shown.footnotes)
        #expect(rows.first?.mediaJSON == shown.mediaJSON)
        #expect(try await library.personalDeletionLedger().entry(.note, shown.id) == nil)
    }

    @Test func aBatchMovesOneShownNoteAndDeletesAnotherInOneRevision() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        for verse in [second, third] {
            try await library.plantVerseNote(LampVerseNote(
                id: "study:\(verse)", moduleID: LampPersonalModule.notes.id, reference: verse, content: "Original",
                verseReferences: [first], lastModified: Date(timeIntervalSince1970: 4_000_000_000)
            ), preserveLastModified: true)
        }
        let folder = try #require(LampLibrary.noteMediaFolderURL(rootURL: root, reference: third))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ledger = try await library.personalDeletionLedger()
        let before = try await library.personalRevision(of: .note)
        try await library.applyVerseNoteOperations([
            .save(reference: second, edit: .init(content: "Creation")),
            .delete(reference: third)
        ])
        #expect(try await library.personalRevision(of: .note).changes == before.changes + 1)
        let rows = try await library.verseNotes(moduleID: LampPersonalModule.notes.id)
        #expect(rows.map(\.id) == ["personal-notes:1001001"])
        #expect(rows.first?.content == "Creation")
        #expect(rows.first?.verseReferences == [first])
        #expect(rows.first?.lastModified == Date(timeIntervalSince1970: 4_000_000_001))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        let after = try await library.personalDeletionLedger()
        #expect(after.isDeleted(.note, "personal-notes:1001002", itemModified: 4_000_000_000))
        for verse in [second, third] {
            let id = "study:\(verse)"
            #expect(after.entry(.note, id) == ledger.entry(.note, id))
        }
    }

    @Test func aSaveLeavesAnOlderStrayButABlankSaveEmptiesTheVerse() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let older = LampVerseNote(
            id: "study:1001001", moduleID: LampPersonalModule.notes.id, reference: second,
            content: "Older", lastModified: Date(timeIntervalSince1970: 100)
        )
        try await library.plantVerseNote(older, preserveLastModified: true)
        try await library.saveVerseNote(LampVerseNote(
            id: "personal-notes:1001001", reference: second, content: "Shown",
            lastModified: Date(timeIntervalSince1970: 200)
        ), preserveLastModified: true)
        try await library.setPersonalVerseNote(reference: second, content: "Creation")
        let rows = try await library.verseNotes(reference: second)
        #expect(rows.map(\.id) == ["personal-notes:1001001", older.id])
        #expect(rows.first?.content == "Creation")
        #expect(rows.last == older)
        try await library.setPersonalVerseNote(reference: second, content: " ")
        #expect(try await library.verseNotes(reference: second).isEmpty)
    }

    @Test func orderedEditsPublishOneRevisionAndRecordEachDeletion() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.createEditableModule(kind: .notes, name: "Study")
        for reference in [first, second, third] {
            try await library.saveVerseNote(
                .init(id: "study:\(reference)", moduleID: "study", reference: reference, content: "Original",
                      lastModified: Date(timeIntervalSince1970: 4_000_000_000)), preserveLastModified: true
            )
        }
        try await library.setPersonalVerseNote(reference: second, content: "My Notes")
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        func counters() async throws -> [Int64] {
            try await database.read { db in
                try Int64.fetchAll(db, sql: """
                    SELECT revision FROM personal_revisions WHERE kind IN ('note', 'note:study') ORDER BY kind
                    """) + Int64.fetchAll(db, sql: "PRAGMA data_version")
            }
        }
        let before = try await counters()
        #expect(before.count == 3)
        let footnotes = [LampVerseFootnote(id: "f", kind: "note", content: "Footnote")]
        try await library.applyVerseNoteOperations([
            .delete(reference: first),
            .save(reference: second, edit: .init(title: " ", content: "\n")),
            .delete(reference: third),
            .save(reference: third, edit: .init(content: "", verseReferences: [second],
                                                footnotes: footnotes, mediaJSON: "[]")),
            .save(reference: third, edit: .init(title: "  Last  ", content: "Last edit")),
            .save(reference: 1_002_001, edit: .init(content: "New"))
        ], moduleID: "study")
        #expect(try await counters() == before.map { $0 + 1 })
        let notes = try await library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: "study")
        #expect(notes.count == 1)
        let saved = try #require(notes.first)
        #expect(saved.reference == third)
        #expect(saved.title == "  Last  ")
        #expect(saved.content == "Last edit")
        #expect(saved.verseReferences == [second])
        #expect(saved.footnotes == footnotes)
        #expect(saved.mediaJSON == "[]")
        #expect(saved.lastModified == Date(timeIntervalSince1970: 4_000_000_002))
        #expect(try await library.verseNotes(reference: 1_002_001, moduleID: "study").first?.content == "New")
        #expect(try await library.verseNotes(reference: second).first?.content == "My Notes")
        let ledger = try await library.personalDeletionLedger()
        for reference in [first, second, third] {
            #expect(ledger.entry(.note, "study:\(reference)")?.deletedAt == 4_000_000_000_001)
        }
        #expect(ledger.entry(.note, saved.id)?.presentSince == 4_000_000_002_001)
    }

    @Test func aMiddleFailureRollsBackTheBatchAndKeepsPictures() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.setPersonalVerseNote(reference: first, content: "Original")
        let owner = LampLibrary.noteMediaOwnerID(first)
        let folder = try #require(LampPortableDevotionalMedia.folderURL(rootURL: root, scope: .note, ownerID: owner))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse_note BEFORE INSERT ON personal_notes WHEN NEW.content = 'Refused'
                BEGIN SELECT RAISE(ABORT, 'refused note'); END
                """)
        }
        let before = try await library.verseNotes(bookNumber: 1, chapterNumber: 1)
        let revision = try await library.personalRevision(of: .note)
        let ledger = try await library.personalDeletionLedger()
        await #expect(throws: DatabaseError.self) {
            try await library.applyVerseNoteOperations([
                .delete(reference: first),
                .save(reference: second, edit: .init(content: "New")),
                .save(reference: third, edit: .init(content: "Refused")),
                .save(reference: first, edit: .init(content: "Later"))
            ])
        }
        #expect(try await library.verseNotes(bookNumber: 1, chapterNumber: 1) == before)
        #expect(try await library.personalRevision(of: .note) == revision)
        #expect(try await library.personalDeletionLedger() == ledger)
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func deletingAbsentNotesLeavesBothRevisionsAlone() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.createEditableModule(kind: .notes, name: "Study")
        try await library.setPersonalVerseNote(reference: third, moduleID: "study", content: "Existing")
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        func moduleRevision() async throws -> Int64? {
            try await database.read { db in
                try Int64.fetchOne(db, sql: "SELECT revision FROM personal_revisions WHERE kind = 'note:study'")
            }
        }
        let revision = try await library.personalRevision(of: .note)
        let module = try #require(try await moduleRevision())
        try await library.applyVerseNoteOperations([
            .delete(reference: first), .delete(reference: second)
        ], moduleID: "study")
        #expect(try await library.personalRevision(of: .note) == revision)
        #expect(try await moduleRevision() == module)
    }

    @Test func aBlankSaveWithoutANoteRecordsNoDeletion() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.createEditableModule(kind: .notes, name: "Study")
        for module in [LampPersonalModule.notes.id, "study"] {
            let id = LampLibrary.noteID(moduleID: module, reference: first)
            #expect(try await library.setPersonalVerseNote(reference: first, moduleID: module, content: " \n") == nil)
            #expect(try await library.personalDeletionLedger().entry(.note, id) == nil, "\(module)")

            // Clearing a note that is there still deletes it.
            try await library.setPersonalVerseNote(reference: first, moduleID: module, content: "Words")
            try await library.setPersonalVerseNote(reference: first, moduleID: module, content: " ")
            #expect(try await library.verseNotes(reference: first, moduleID: module).isEmpty)
            #expect(try await library.personalDeletionLedger().entry(.note, id)?.deletedAt != nil, "\(module)")
        }
        await #expect(throws: LampLibraryError.self) {
            try await library.setPersonalVerseNote(reference: first, moduleID: "gone", content: " ")
        }
    }

    @Test func aTextOnlyReplacementSweepsTheDeletedNotesPicture() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.setPersonalVerseNote(
            reference: first, content: "Original", mediaJSON: #"[{"filename":"old.png"}]"#
        )
        let owner = LampLibrary.noteMediaOwnerID(first)
        let folder = try #require(LampPortableDevotionalMedia.folderURL(rootURL: root, scope: .note, ownerID: owner))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("old.png"))
        try await library.applyVerseNoteOperations([
            .delete(reference: first), .save(reference: first, edit: .init(content: "x"))
        ])
        #expect(try await library.verseNotes(reference: first).first?.content == "x")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func anEditableModuleKeepsItsFolderUntilRemoval() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.createEditableModule(kind: .notes, name: "Study")
        try await library.setPersonalVerseNote(reference: first, moduleID: "study", content: "One")
        let owner = LampLibrary.noteModuleMediaOwnerID("study")
        let folder = try #require(LampPortableDevotionalMedia.folderURL(rootURL: root, scope: .note, ownerID: owner))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A module adopted before per-module revisions gets its first one with this edit.
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: "DELETE FROM personal_revisions WHERE kind = 'note:study'")
        }
        try await library.applyVerseNoteOperations([
            .delete(reference: first),
            .save(reference: second, edit: .init(content: "Two", mediaJSON: #"[{"filename":"kept.png"}]"#))
        ], moduleID: "study")
        let revision = try await database.read { db in
            try Int.fetchOne(db, sql: "SELECT revision FROM personal_revisions WHERE kind = 'note:study'")
        }
        #expect(revision == 1)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        try await library.applyVerseNoteOperations([.delete(reference: second)], moduleID: "study")
        #expect(FileManager.default.fileExists(atPath: folder.path))
        try await library.deleteEditableModule(id: "study")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
}
