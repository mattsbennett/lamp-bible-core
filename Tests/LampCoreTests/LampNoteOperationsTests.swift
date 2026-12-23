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

    // MARK: - Checked saves

    private static let modules = [LampPersonalModule.notes.id, "study"]
    private static let picture = #"[{"filename":"lamp.png","id":"a"}]"#

    /// What a refused save must leave as it was.
    private struct Stored: Equatable {
        let notes: [LampVerseNote]
        let ledger: LampPersonalDeletionLedger
        let changes: Int64
    }

    private func stored(_ library: LampLibrary, _ module: String) async throws -> Stored {
        Stored(notes: try await library.verseNotes(moduleID: module),
               ledger: try await library.personalDeletionLedger(),
               changes: Int64(try await library.personalRevision(of: .note).changes))
    }

    private func shown(_ library: LampLibrary, _ module: String) async throws -> LampVerseNote? {
        try await library.verseNotes(reference: second, moduleID: module).first
    }

    /// The library an app holds, and another process's on the same files.
    private func libraries() async throws -> (LampLibrary, elsewhere: LampLibrary) {
        let library = LampLibrary(rootURL: root)
        try await library.createEditableModule(kind: .notes, name: "Study")
        return (library, LampLibrary(rootURL: root))
    }

    private func note(
        _ content: String, in module: String, title: String? = "Title", references: [Int] = [1_001_001],
        footnotes: [LampVerseFootnote] = [.init(id: "1", kind: "note", content: "Footnote")],
        media: String? = picture, second: Int = 4_000_000_000
    ) -> LampVerseNote {
        LampVerseNote(
            id: LampLibrary.noteID(moduleID: module, reference: self.second), moduleID: module,
            reference: self.second, title: title, content: content, verseReferences: references,
            footnotes: footnotes, mediaJSON: media, lastModified: Date(timeIntervalSince1970: Double(second))
        )
    }

    @Test(arguments: modules) func aCheckedSaveOverTheHeldNoteIsAnOrdinarySave(module: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        guard case .saved(let first) = try await library.savePersonalVerseNote(
            .init(content: "First"), reference: second, moduleID: module, over: nil
        ) else { Issue.record("a verse with no note was refused"); return }
        #expect(try await shown(library, module) == first)

        // A copy from a fast clock, so the save's date is known.
        try await library.saveVerseNote(note("Held", in: module), preserveLastModified: true)
        let held = try #require(try await shown(library, module))
        let before = try await stored(library, module)
        let outcome = try await library.savePersonalVerseNote(
            .init(title: "Title", content: "Edited"), reference: second, moduleID: module, over: held
        )
        #expect(outcome == .saved(note("Edited", in: module, second: 4_000_000_001)))
        let after = try await stored(library, module)
        #expect(after.notes == [note("Edited", in: module, second: 4_000_000_001)])
        #expect(after.changes == before.changes + 1)
        #expect(after.ledger.entry(.note, held.id)?.presentSince == 4_000_000_001_001)
    }

    @Test(arguments: modules) func aCheckedSaveLeavesANoteChangedElsewhere(module: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, elsewhere) = try await libraries()
        let changes: [(String, LampVerseNote)] = [
            ("title", note("Held", in: module, title: "Theirs")),
            ("text", note("Theirs", in: module)),
            ("references", note("Held", in: module, references: [1_001_001, 1_001_002])),
            ("footnotes", note("Held", in: module, footnotes: [.init(id: "1", kind: "note", content: "Theirs")])),
            ("media", note("Held", in: module, media: #"[{"filename":"theirs.png","id":"a"}]"#))
        ]
        for (field, theirs) in changes {
            try await library.saveVerseNote(note("Held", in: module), preserveLastModified: true)
            let held = try #require(try await shown(library, module))
            // Dated as the held copy was, so only what it says can tell them apart.
            try await elsewhere.saveVerseNote(theirs, preserveLastModified: true)
            let before = try await stored(library, module)
            let outcome = try await library.savePersonalVerseNote(
                .init(title: "Title", content: "Mine"), reference: second, moduleID: module, over: held
            )
            #expect(outcome == .changed(theirs), "\(field)")
            #expect(try await stored(library, module) == before, "\(field)")
        }
    }

    @Test(arguments: modules) func aCheckedSaveLeavesANoteMadeOrDeletedElsewhere(module: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, elsewhere) = try await libraries()
        let theirs = try #require(try await elsewhere.setPersonalVerseNote(
            reference: second, moduleID: module, content: "Theirs"
        ))
        var before = try await stored(library, module)
        #expect(try await library.savePersonalVerseNote(
            .init(content: "Mine"), reference: second, moduleID: module, over: nil
        ) == .changed(theirs))
        #expect(try await stored(library, module) == before)

        try await elsewhere.deleteVerseNote(id: theirs.id)
        before = try await stored(library, module)
        #expect(try await library.savePersonalVerseNote(
            .init(content: "Mine"), reference: second, moduleID: module, over: theirs
        ) == .changed(nil))
        #expect(try await stored(library, module) == before)
    }

    static let hiddenCharacter = LampLibraryError.invalidPersonalContent(
        "This note has a hidden character (NUL) that Lamp can\u{2019}t save."
    )

    enum Way: CaseIterable { case edit, operations, checked, whole }

    private func save(
        _ note: LampVerseNote, by way: Way, over held: LampVerseNote?, to library: LampLibrary
    ) async throws {
        let edit = LampLibrary.VerseNoteEdit(title: note.title, content: note.content, mediaJSON: note.mediaJSON)
        switch way {
        case .edit:
            try await library.setPersonalVerseNote(
                reference: note.reference, moduleID: note.moduleID, title: note.title, content: note.content,
                mediaJSON: note.mediaJSON)
        case .operations:
            try await library.applyVerseNoteOperations([
                .save(reference: third, edit: .init(content: "Earlier in the batch")),
                .save(reference: note.reference, edit: edit),
            ], moduleID: note.moduleID)
        case .checked:
            _ = try await library.savePersonalVerseNote(
                edit, reference: note.reference, moduleID: note.moduleID, over: held)
        case .whole: try await library.saveVerseNote(note)
        }
    }

    /// The database keeps text only up to a NUL, so a save with one stores nothing.
    @Test(arguments: modules, Way.allCases)
    func noSaveStoresPartOfTheWords(module: String, way: Way) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        try await library.saveVerseNote(note("Held", in: module), preserveLastModified: true)
        let held = try #require(try await shown(library, module))
        let before = try await stored(library, module)
        let cut = [note("Edited", in: module, title: "Ti\0tle"), note("Before\0After", in: module),
                   note("Edited", in: module, media: "[]\0")]
        for note in cut {
            await #expect(throws: Self.hiddenCharacter) { try await save(note, by: way, over: held, to: library) }
            #expect(try await stored(library, module) == before)
        }
        // A footnote is stored whole.
        let footnote = LampVerseFootnote(id: "1", content: "Before\0After")
        try await library.setPersonalVerseNote(
            reference: second, moduleID: module, content: "Edited", footnotes: [footnote])
        #expect(try await shown(library, module)?.footnotes == [footnote])
    }

    /// Bound, `study\0x` would find Study.
    @Test(arguments: Way.allCases) func aModuleIDWithANULNamesNoModule(way: Way) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        try await library.saveVerseNote(note("Held", in: "study"), preserveLastModified: true)
        let held = try #require(try await shown(library, "study"))
        let before = try await stored(library, "study"), id = "study\0x"
        await #expect(throws: LampLibraryError.moduleNotFound(id)) {
            try await save(note("Edited", in: id), by: way, over: held, to: library)
        }
        await #expect(throws: LampLibraryError.moduleNotFound(id)) {
            try await library.applyVerseNoteOperations([.delete(reference: second)], moduleID: id)
        }
        #expect(try await stored(library, "study") == before)
    }

    /// One note a file got wrong doesn't end the import of the rest.
    @Test func anImportCutsANoteAtANULAndGoesOn() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        let file = root.appendingPathComponent("genesis.md")
        try Data("# Genesis\n\n## Chapter 1\n\n### 1:1\n\nBefore\0After\n\n### 1:2\n\nThe next\n".utf8).write(to: file)
        #expect(try await library.importPersonalMarkdown(from: file, as: .notes).importedCount == 2)
        #expect(try await library.verseNotes().map(\.content) == ["Before", "The next"])
        // The phone's import stores a dated note this way.
        try await library.saveVerseNote(note("Before\0After", in: "study"), preserveLastModified: true)
        #expect(try await shown(library, "study")?.content == "Before")
    }

    @Test(arguments: modules) func aNoteOnlyDatedAgainIsStillTheHeldOne(module: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, elsewhere) = try await libraries()
        try await library.saveVerseNote(note("Held", in: module), preserveLastModified: true)
        let held = try #require(try await shown(library, module))
        // The phone writes the same media with its keys in another order.
        let respelled = #"[{"id":"a","filename":"lamp.png"}]"#
        try await elsewhere.saveVerseNote(
            note("Held", in: module, media: respelled, second: 4_000_000_060), preserveLastModified: true
        )
        #expect(try await library.savePersonalVerseNote(
            .init(title: "Title", content: "Mine"), reference: second, moduleID: module, over: held
        ) == .saved(note("Mine", in: module, media: respelled, second: 4_000_000_061)))
    }

    @Test(arguments: modules) func anEditAlreadyStoredIsSavedWithoutAWrite(module: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, elsewhere) = try await libraries()
        let theirs = try #require(try await elsewhere.setPersonalVerseNote(
            reference: second, moduleID: module, title: "Title", content: "Same"
        ))
        let before = try await stored(library, module)
        for held in [nil, note("Held", in: module), theirs] {
            #expect(try await library.savePersonalVerseNote(
                .init(title: "Title", content: "Same"), reference: second, moduleID: module, over: held
            ) == .saved(theirs))
        }
        #expect(try await stored(library, module) == before)
    }

    /// Swift calls two spellings of an accent equal. The file doesn't.
    @Test func aCheckedSaveTellsTwoSpellingsApart() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, elsewhere) = try await libraries()
        let module = LampPersonalModule.notes.id
        let (joined, split) = ("caf\u{E9}", "cafe\u{301}")
        try #require(joined == split)
        func texts(_ note: LampVerseNote?) -> [[UInt8]] {
            guard let note else { return [] }
            return ([note.title ?? "", note.content] + note.footnotes.flatMap { [$0.id, $0.content] }).map { Array($0.utf8) }
        }
        func spelled(_ field: Int, _ word: String) -> LampVerseNote {
            func text(_ place: Int) -> String { place == field ? word : joined }
            return note(text(1), in: module, title: text(0), footnotes: [.init(id: text(2), kind: "note", content: text(3))])
        }
        for field in 0..<4 {
            let (held, theirs) = (spelled(field, joined), spelled(field, split))
            try await elsewhere.saveVerseNote(theirs, preserveLastModified: true)
            let outcome = try await library.savePersonalVerseNote(
                .init(content: "Mine"), reference: second, moduleID: module, over: held
            )
            #expect(outcome == .changed(theirs), "\(field)")
            #expect(texts(try await shown(library, module)) == texts(theirs), "\(field)")

            _ = try await library.savePersonalVerseNote(
                .init(title: held.title, content: held.content, footnotes: held.footnotes),
                reference: second, moduleID: module, over: theirs
            )
            #expect(texts(try await shown(library, module)) == texts(held), "\(field)")
        }
    }

    @Test(arguments: modules) func aBlankCheckedSaveChangesNothing(module: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        let blank = LampLibrary.VerseNoteEdit(title: " ", content: "\n", footnotes: [], mediaJSON: "[]")
        var before = try await stored(library, module)
        #expect(try await library.savePersonalVerseNote(
            blank, reference: second, moduleID: module, over: nil
        ) == .blank)
        #expect(try await stored(library, module) == before)

        try await library.saveVerseNote(note("Held", in: module), preserveLastModified: true)
        let owner = module == LampPersonalModule.notes.id
            ? LampLibrary.noteMediaOwnerID(second) : LampLibrary.noteModuleMediaOwnerID(module)
        let folder = try #require(LampPortableDevotionalMedia.folderURL(rootURL: root, scope: .note, ownerID: owner))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("lamp.png"))
        let held = try #require(try await shown(library, module))
        before = try await stored(library, module)
        #expect(try await library.savePersonalVerseNote(
            blank, reference: second, moduleID: module, over: held
        ) == .blank)
        #expect(try await stored(library, module) == before)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("lamp.png").path))
    }

    /// The Mac takes this error as its cue to keep the words in My Notes, so
    /// neither refusal may come before it.
    @Test func aCheckedSaveIntoADeletedModuleThrowsBeforeItCompares() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, elsewhere) = try await libraries()
        let held = try await library.setPersonalVerseNote(reference: second, moduleID: "study", content: "Held")
        try await elsewhere.deleteEditableModule(id: "study")
        for (content, held) in [("Mine", held), ("Mine", nil), (" ", held)] {
            await #expect(throws: LampLibraryError.moduleNotFound("study"), "\(content), \(held == nil)") {
                try await library.savePersonalVerseNote(
                    .init(content: content), reference: second, moduleID: "study", over: held
                )
            }
        }
    }

    @Test func aCheckedSaveComparesWithTheRowMyNotesShows() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        let module = LampPersonalModule.notes.id
        let hidden = note("Hidden", in: module, second: 100)
        let stray = LampVerseNote(
            id: "study:1001001", reference: second, content: "Shown",
            lastModified: Date(timeIntervalSince1970: 4_000_000_000)
        )
        try await library.saveVerseNote(hidden, preserveLastModified: true)
        try await library.plantVerseNote(stray, preserveLastModified: true)
        let before = try await stored(library, module)
        #expect(try await library.savePersonalVerseNote(
            .init(content: "Mine"), reference: second, over: hidden
        ) == .changed(stray))
        #expect(try await stored(library, module) == before)

        let saved = LampVerseNote(
            id: "personal-notes:1001001", reference: second, content: "Mine",
            lastModified: Date(timeIntervalSince1970: 4_000_000_001)
        )
        #expect(try await library.savePersonalVerseNote(
            .init(content: "Mine"), reference: second, over: stray
        ) == .saved(saved))
        #expect(try await library.verseNotes(reference: second) == [saved])
    }

    @Test func aCheckedSaveLeavesAnotherVersesNoteThatHasItsID() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        let module = LampPersonalModule.notes.id
        let other = LampVerseNote(
            id: "personal-notes:1001001", reference: 1_001_002, content: "Another verse's",
            lastModified: Date(timeIntervalSince1970: 100)
        )
        try await library.plantVerseNote(other, preserveLastModified: true)
        let before = try await stored(library, module)
        await #expect(throws: LampLibraryError.invalidPersonalContent("A note on another verse has this note's ID.")) {
            try await library.savePersonalVerseNote(.init(content: "Mine"), reference: 1_001_001, over: nil)
        }
        #expect(try await stored(library, module) == before)
        #expect(try await library.verseNotes(reference: 1_001_002) == [other])
    }

    @Test func aNoteHeldForAnotherVerseOrModuleIsNotTheStoredOne() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        let stored = note("Held", in: "study")
        try await library.saveVerseNote(stored, preserveLastModified: true)
        let otherVerse = LampVerseNote(
            id: "study:1001002", moduleID: "study", reference: third, title: stored.title, content: stored.content,
            verseReferences: stored.verseReferences, footnotes: stored.footnotes, mediaJSON: stored.mediaJSON
        )
        for held in [otherVerse, note("Held", in: LampPersonalModule.notes.id)] {
            #expect(try await library.savePersonalVerseNote(
                .init(content: "Mine"), reference: second, moduleID: "study", over: held
            ) == .changed(stored), "\(held.id)")
        }
        #expect(try await shown(library, "study") == stored)
    }

    /// A stored footnote is read back trimmed. A caller holding the note a
    /// save returned must not have its next save refused for that.
    @Test(arguments: modules) func aNoteASaveReturnedIsHeldAsALoadedOneIs(module: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        let footnotes = [LampVerseFootnote(id: "1", kind: "note", content: " Footnote\n")]
        let ordinary = try await library.setPersonalVerseNote(
            reference: second, moduleID: module, content: "One", footnotes: footnotes
        )
        let outcome = try await library.savePersonalVerseNote(
            .init(content: "Two", footnotes: footnotes), reference: second, moduleID: module, over: ordinary
        )
        let shown = try #require(try await shown(library, module))
        #expect(shown.content == "Two")
        #expect(outcome == .saved(shown))
    }

    /// Whichever of two notes was read back, they say the same, or don't.
    @Test func twoNotesCompareAlikeInEitherOrder() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        func footnoted(_ content: String) -> LampVerseNote {
            LampVerseNote(reference: second, content: "One", footnotes: [.init(id: "1", kind: "note", content: content)])
        }
        let given = footnoted(" Footnote\n")
        let saved = try await library.setPersonalVerseNote(
            reference: second, content: given.content, footnotes: given.footnotes
        )
        let loaded = try #require(try await shown(library, LampPersonalModule.notes.id))
        try #require(loaded.footnotes.first?.content == "Footnote")
        for (one, other, areSame) in [
            (try #require(saved), loaded, true), (given, footnoted("Footnote "), true),
            (given, footnoted("Another"), false), (loaded, footnoted(" footnote"), false),
        ] {
            #expect(try LampLibrary.saysTheSame(one, other) == areSame)
            #expect(try LampLibrary.saysTheSame(other, one) == areSame)
        }
    }

    /// Another process that writes between the comparison and the save would
    /// be written over, so it must find the file already claimed.
    @Test func nothingLandsBetweenTheComparisonAndTheSave() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await libraries()
        let held = try await library.setPersonalVerseNote(reference: second, content: "Held")
        let path = root.appendingPathComponent("UserData.sqlite").path
        let intruder = try DatabaseQueue(path: path)
        let refusals = LockedValue<[ResultCode]>([])
        let outcome = try await LampLibrary.$beforeCheckedNoteWrite.withValue({
            do {
                try intruder.write { try $0.execute(sql: "UPDATE personal_notes SET content = 'Theirs'") }
                Issue.record("another connection wrote between the comparison and the save")
            } catch let error as DatabaseError {
                refusals.withLock { $0.append(error.resultCode) }
            }
        }) {
            try await library.savePersonalVerseNote(.init(content: "Mine"), reference: second, over: held)
        }
        #expect(refusals.withLock { $0 } == [.SQLITE_BUSY])
        #expect(outcome == .saved(try #require(try await library.verseNotes(reference: second).first)))
    }
}
