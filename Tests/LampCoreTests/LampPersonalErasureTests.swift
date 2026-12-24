import Foundation
import GRDB
@testable import LampCore
import LampModuleKit
import Testing

struct LampPersonalErasureTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let verse = 1_001_001
    private let all = Set(LampPersonalDataKind.allCases)
    private let notes = ["Notes/1001001", "Notes/module-study"]
    private let writings = ["Devotionals/mine", "Devotionals/one"]
    private let noteKeys: Set<String> = ["editable:study", "note:notes", "note:another"]
    private let writingKeys: Set<String> = ["editable:talks", "devotional:writing"]

    private func database() throws -> DatabaseQueue {
        try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
    }

    private func picture(_ folder: String) -> URL {
        root.appendingPathComponent("Media/\(folder)/picture.png")
    }

    private func put(_ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(file.path.utf8).write(to: file)
    }

    private func save(_ library: LampLibrary, id: String, module: String, body: String) async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try await library.savePersonalDevotional(LampDevotional(
            id: id, moduleID: module, moduleName: "Writing", title: id, content: body,
            created: date, lastModified: date, isEditable: true
        ))
    }

    private func file(_ id: String) -> URL { root.appendingPathComponent("\(id).lamp") }

    private func seed(_ library: LampLibrary) async throws {
        let mark = try await library.saveVerseHighlight(
            translationID: "text", reference: verse, startOffset: 0, endOffset: 2
        )
        try await library.saveHighlightTheme(LampHighlightTheme(
            setID: mark.setID, color: "34C759", style: .underlineDotted, name: "Promises"
        ))
        try await library.setPersonalVerseNote(reference: verse, content: "My note")
        try await save(library, id: "mine", module: LampPersonalModule.writing.id, body: "My writing")
        for (id, kind) in [("study", LampModuleKind.notes), ("talks", .devotional)] {
            try await library.createEditableModule(
                kind: kind, name: "Held \(id)", description: "Description", author: "Author",
                version: "2", id: id, renamedAt: 1234
            )
            for body in ["Arriving", "Local"] {
                if kind == .notes {
                    try await library.setPersonalVerseNote(reference: verse, moduleID: id, content: body)
                } else {
                    try await save(library, id: "one", module: id, body: body)
                }
                if body == "Arriving" {
                    try await library.editableModuleArchive(id: id).write(to: file(id))
                }
            }
            let result = try await library.setAsideSyncConflicts(from: file(id))
            try #require(result.setAside.count == 1)
        }
        for folder in notes + writings { try put(picture(folder)) }
        var ledger = LampPersonalDeletionLedger()
        for item in LampPersonalItemKind.allCases {
            ledger.set(.init(presentSince: 1, deletedAt: 2), kind: item, key: "gone")
        }
        try await library.mergePersonalDeletionLedger(ledger)
        var records = LampSyncFileRecords()
        records.recordInstall("Notes/study.lamp", in: "source", revision: "r1")
        try records.save(toLibraryAt: root)
        try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record("Writing/old.lamp", at: 1) }
    }

    private func warm(_ library: LampLibrary) async throws {
        _ = try await library.personalArchive(.notes, moduleID: "notes")
        _ = try await library.personalArchive(.notes, moduleID: "another")
        _ = try await library.personalArchive(.writing, moduleID: "writing")
        for id in ["study", "talks"] { _ = try await library.editableModuleArchive(id: id) }
        #expect(await library.cachedPersonalArchiveKeys == noteKeys.union(writingKeys))
    }

    private func syncFiles() throws -> [Data] {
        try [LampSyncRemovedModules.filename, LampSyncFileRecords.filename].map {
            try Data(contentsOf: root.appendingPathComponent($0))
        }
    }

    // Read conflicts directly. pendingSyncConflicts() prunes newly unheld
    // items and would hide a failure to erase them in the transaction.
    private func tables() async throws -> [String: [String]] {
        try await database().read { db in
            var result: [String: [String]] = [:]
            for table in ["highlight_sets", "highlights", "highlight_themes", "personal_notes", "personal_devotionals",
                          "editable_modules", "personal_revisions", "personal_sync_ledger", "sync_conflicts",
                          "absent_writings", "writing_workspace_copies", "copied_workspace_files"]
                where try db.tableExists(table) {
                result[table] = try Row.fetchAll(db, sql: "SELECT rowid, * FROM \(table) ORDER BY rowid").map(\.description)
            }
            // Each erase of the highlights gives this row another number.
            result["personal_revisions"]?.removeAll { $0.contains("highlight_history") }
            return result
        }
    }

    private func revision(_ key: String) async throws -> Int64? {
        try await database().read {
            try Int64.fetchOne($0, sql: "SELECT revision FROM personal_revisions WHERE kind = ?", arguments: [key])
        }
    }

    @Test(arguments: LampPersonalDataKind.allCases)
    func erasingOneKindLeavesTheOthersAlone(kind: LampPersonalDataKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await seed(library)
        try await warm(library)
        let held = try await library.editableModules()
        let ledger = try await library.personalDeletionLedger()
        let files = try syncFiles()
        let before = try await tables()
        let noteRevision = try await library.personalRevision(of: .note)
        let writingRevision = try await library.personalRevision(of: .devotional)
        var archives: [String: Data] = [:]
        for module in LampPersonalModule.allCases {
            archives[module.id] = try await library.exportedPersonalArchiveForTesting(module)
        }
        for module in held { archives[module.id] = try await library.editableModuleArchive(id: module.id) }

        let result = try await library.erasePersonalData(kinds: [kind])
        let after = try await tables()
        let expected = kind == .highlights ? LampPersonalErasure.Counts(rows: 3)
            : LampPersonalErasure.Counts(rows: 2, modules: 1, conflicts: 1, foldersRemoved: 2)
        #expect(result[kind] == expected)
        for other in all.subtracting([kind]) { #expect(result[other] == .init()) }
        #expect(try await library.personalDeletionLedger() == ledger)
        #expect(after["personal_sync_ledger"] == before["personal_sync_ledger"])
        #expect(try syncFiles() == files)
        let keys = (kind == .notes ? [] : noteKeys).union(kind == .writing ? [] : writingKeys)
        #expect(await library.cachedPersonalArchiveKeys == keys)
        #expect((try await library.personalRevision(of: .note) != noteRevision) == (kind == .notes))
        #expect((try await library.personalRevision(of: .devotional) != writingRevision) == (kind == .writing))
        let conflicts = try await database().read { try String.fetchSet($0, sql: "SELECT kind FROM sync_conflicts") }
        #expect(conflicts.contains("note") == (kind != .notes))
        #expect(conflicts.contains("devotional") == (kind != .writing))
        let fresh = LampLibrary(rootURL: root)
        for (target, module, tables) in [
            (LampPersonalDataKind.notes, LampPersonalModule.notes, ["personal_notes"]),
            (.writing, .writing, ["personal_devotionals"]),
            (.highlights, .highlights, ["highlight_sets", "highlights", "highlight_themes"])
        ] {
            for table in tables { #expect(after[table] == (target == kind ? [] : before[table])) }
            if target != kind {
                #expect(try await fresh.exportedPersonalArchiveForTesting(module) == archives[module.id])
            }
            for record in held where record.kind == module.kind {
                let key = (target == .notes ? "note:" : "devotional:") + record.id
                #expect(try await fresh.editableModule(id: record.id) == (target == kind ? nil : record))
                #expect((try await revision(key) == nil) == (target == kind))
                if target != kind { #expect(try await fresh.editableModuleArchive(id: record.id) == archives[record.id]) }
            }
        }
        for folder in notes + writings {
            let erased = notes.contains(folder) ? kind == .notes : kind == .writing
            #expect(FileManager.default.fileExists(atPath: picture(folder).deletingLastPathComponent().path) != erased)
        }
        #expect(try await library.erasePersonalData(kinds: [kind]) == .init())
        #expect(try await tables() == after)
        for module in held where try await library.editableModule(id: module.id) == nil {
            try await library.createEditableModule(kind: module.kind, name: "Retry", id: module.id)
        }
    }

    @Test(arguments: LampPersonalDataKind.allCases)
    func includingLedgerErasesOnlyTheSelectedEntries(kind: LampPersonalDataKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await seed(library)
        let before = try await library.personalDeletionLedger().entries
        let selected: Set<LampPersonalItemKind> = switch kind {
        case .notes: [.note]
        case .writing: [.devotional]
        case .highlights: [.highlightSet, .highlight, .highlightTheme]
        }
        let result = try await library.erasePersonalData(kinds: [kind], includingLedger: true)
        let count = selected.reduce(0) { $0 + (before[$1]?.count ?? 0) }
        #expect(result[kind].ledgerRows == count)
        #expect(try await library.personalDeletionLedger().entries == before.filter { !selected.contains($0.key) })
        #expect(try await library.erasePersonalData(kinds: [kind], includingLedger: true) == .init())
    }

    @Test func keepingModulesLetsArrivalsMergeIntoEmptyRecords() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await seed(library)
        try await warm(library)
        let held = try await library.editableModules()
        let before = try await tables()
        let study = try #require(try await revision("note:study"))
        let talks = try #require(try await revision("devotional:talks"))
        let result = try await library.erasePersonalData(kinds: all, includingLedger: true, keepingModules: true)
        for kind in [LampPersonalDataKind.notes, .writing] {
            #expect(result[kind].modules == 0)
            #expect(result[kind].rows == 2)
            #expect(result[kind].foldersRemoved == 2)
            #expect(result[kind].conflicts == 1)
        }
        #expect(await library.cachedPersonalArchiveKeys.isEmpty)
        #expect(try await library.editableModules() == held)
        let after = try await tables()
        #expect(after["editable_modules"] == before["editable_modules"])
        for table in ["personal_notes", "personal_devotionals", "sync_conflicts", "personal_sync_ledger"] {
            #expect(after[table] == [])
        }
        for folder in notes + writings {
            #expect(!FileManager.default.fileExists(atPath: picture(folder).deletingLastPathComponent().path))
        }
        #expect(try await revision("note:study") == study + 1)
        #expect(try await revision("devotional:talks") == talks + 1)
        #expect(try await library.erasePersonalData(kinds: all, includingLedger: true, keepingModules: true) == .init())
        for record in held {
            let span = try await library.mergeEditableModuleForSync(
                from: file(record.id), expectedID: record.id, expectedKind: record.kind
            )
            #expect(span.result.heldRecord != nil)
            #expect(span.result.module == record)
            #expect(span.result.importedCount == 1)
        }
        #expect(try await library.verseNotes(reference: verse, moduleID: "study").first?.content == "Arriving")
        #expect(try await library.devotionals(moduleID: "talks").first?.content == "Arriving")
        #expect(try await library.installedModules().isEmpty)
        #expect(try await library.personalDeletionLedger().isEmpty)
    }

    @Test func startingFreshKeepsDeletedNotesOutOfArrivals() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await seed(library)
        let deletedVerse = verse + 1
        let key = LampLibrary.noteID(moduleID: "study", reference: deletedVerse)
        let copy = try #require(try await library.setPersonalVerseNote(
            reference: deletedVerse, moduleID: "study", content: "Old copy"
        ))
        try await library.editableModuleArchive(id: "study").write(to: file("study"))
        try await library.deleteVerseNote(id: key)
        let ledger = try await library.personalDeletionLedger()
        let deletedAt = try #require(ledger.entry(.note, key)?.deletedAt)
        try #require(deletedAt > Int64(copy.lastModified.timeIntervalSince1970) * 1_000)
        let bytes = try ledger.encoded()
        let before = try await tables()

        try await library.erasePersonalData(kinds: all, includingLedger: false, keepingModules: true)

        let after = try await tables()
        #expect(after["editable_modules"] == before["editable_modules"])
        for table in ["highlight_sets", "highlights", "highlight_themes", "personal_notes", "personal_devotionals"] {
            #expect(after[table] == [])
        }
        #expect(try await library.personalDeletionLedger().encoded() == bytes)
        let span = try await library.mergeEditableModuleForSync(
            from: file("study"), expectedID: "study", expectedKind: .notes
        )
        #expect(span.result.importedCount == 1)
        #expect(try await library.verseNotes(reference: deletedVerse, moduleID: "study").isEmpty)
        #expect(try await library.verseNotes(reference: verse, moduleID: "study").first?.content == "Local")
    }

    @Test func rollbackKeepsAllKindsFilesAndCaches() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await seed(library)
        try await database().write { db in
            try db.execute(sql: """
                CREATE TRIGGER stop_erase BEFORE DELETE ON personal_sync_ledger
                WHEN OLD.kind = 'devotional' BEGIN SELECT RAISE(ABORT, 'rollback'); END
                """)
        }
        try await warm(library)
        let before = try await tables()
        let files = try syncFiles()
        await #expect(throws: DatabaseError.self) {
            try await library.erasePersonalData(kinds: all, includingLedger: true)
        }
        #expect(try await tables() == before)
        #expect(try syncFiles() == files)
        #expect(await library.cachedPersonalArchiveKeys == noteKeys.union(writingKeys))
        for folder in notes + writings {
            #expect(try Data(contentsOf: picture(folder)) == Data(picture(folder).path.utf8))
        }
    }

    @Test func failedRemovalIsLoggedAndWorkspacesAndReviewsStay() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #if canImport(Darwin)
        final class RefuseOne: FileManager, @unchecked Sendable {
            override func removeItem(at url: URL) throws {
                if url.lastPathComponent == "one" { throw CocoaError(.fileWriteNoPermission) }
                try super.removeItem(at: url)
            }
        }
        let library = LampLibrary(rootURL: root, fileManager: RefuseOne())
        try await seed(library)
        #else
        // Corelibs cannot override removal by URL. Supply a folder the
        // library must refuse to remove through a link instead.
        let library = LampLibrary(rootURL: root)
        try await seed(library)
        let folderURL = picture("Devotionals/one").deletingLastPathComponent()
        let target = root.appendingPathComponent("linked")
        try FileManager.default.moveItem(at: folderURL, to: target)
        try FileManager.default.createSymbolicLink(at: folderURL, withDestinationURL: target)
        #endif
        let documents = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        let reviews = LampWritingReviewStore(rootURL: root)
        var saved: [URL: Data] = [:]
        for id in ["mine", "one"] {
            let folder = documents.folderURL(writingID: id)
            let source = folder.appendingPathComponent("Context/source.md")
            let chat = folder.appendingPathComponent(".lamp/native-chat-test.json")
            try put(source)
            try put(chat)
            try reviews.save(LampWritingReview(writingID: id))
            #expect(try documents.write(Data([42]), writingID: id, name: "Outline.md", replacing: nil))
            for file in [source, chat, try reviews.url(writingID: id), try documents.url(writingID: id, name: "Outline.md")] {
                saved[file] = try Data(contentsOf: file)
            }
        }
        try await confirmation { logged in
            let result = try await LampLibrary.$logErasureFailure.withValue({ _ in logged() }) {
                try await library.erasePersonalData(kinds: [.writing])
            }
            #expect(result[.writing].folderRemovalFailures == 1)
            #expect(result[.writing].foldersRemoved == 1)
        }
        #expect(try await library.heldWritingIDs().isEmpty)
        #expect(FileManager.default.fileExists(atPath: picture("Devotionals/one").path))
        #expect(!FileManager.default.fileExists(atPath: picture("Devotionals/mine").path))
        for (url, data) in saved { #expect(try Data(contentsOf: url) == data) }
    }

    @Test func orphanRowsCannotClaimOtherModulesPictures() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.createEditableModule(kind: .notes, name: "Empty", id: "empty")
        try await database().write { db in
            try db.execute(sql: """
                INSERT INTO personal_notes (id,module_id,verse_id,book,chapter,verse,content,last_modified)
                VALUES ('orphan','installed',1001001,1,1,1,'Old',1)
                """)
        }
        let other = picture("Notes/module-installed")
        try put(other)
        try put(picture("Notes/module-empty"))
        let result = try await library.erasePersonalData(kinds: [.notes])
        #expect(result[.notes] == .init(rows: 1, modules: 1, foldersRemoved: 1))
        #expect(try await revision("note:installed") == nil)
        #expect(try Data(contentsOf: other) == Data(other.path.utf8))
        #expect(!FileManager.default.fileExists(atPath: picture("Notes/module-empty").path))
    }

    /// A recovered writing whose files still wait to move from "old", with
    /// pictures under both IDs.
    private func waitingMove(_ library: LampLibrary) async throws -> String {
        try await save(library, id: "old", module: LampPersonalModule.writing.id, body: "Before")
        try await library.deletePersonalDevotional(id: "old")
        // As a deletion on another device leaves it. Nothing deleted here is
        // recovered.
        try await database().write { try $0.execute(sql: "UPDATE absent_writings SET deleted_here = 0") }
        let draft = LampDevotional(id: "old", moduleID: LampPersonalModule.writing.id, moduleName: "Writing",
                                   title: "old", content: "After", isEditable: true)
        let saved = try #require(try await library.recoverWriting(draft, savedAt: nil)).writing.id
        try #require(saved != "old")
        try #require(try await library.pendingWritingMoveSourceIDs() == ["old"])
        try put(picture("Devotionals/old"))
        try put(picture("Devotionals/\(saved)"))
        return saved
    }

    @Test(arguments: [false, true])
    func erasureTakesThePicturesOfAWaitingMove(notesOnly: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, movesWritingFiles: false)
        let saved = try await waitingMove(library)
        let result = try await library.erasePersonalData(kinds: [notesOnly ? .notes : .writing])
        #expect(FileManager.default.fileExists(atPath: picture("Devotionals/old").path) == notesOnly)
        #expect(FileManager.default.fileExists(atPath: picture("Devotionals/\(saved)").path) == notesOnly)
        #expect(try await library.pendingWritingMoveSourceIDs() == (notesOnly ? ["old"] : []))
        #expect(result[.writing].foldersRemoved == (notesOnly ? 0 : 2))
    }

    enum Unreadable: CaseIterable { case database, entries, archive }

    /// Nothing can say whether the module holds a writing with the move's
    /// old ID, so its folder stays and the move stays to name it.
    @Test(arguments: Unreadable.allCases, [false, true])
    func erasureKeepsTheMoveWhileAnInstallCannotBeRead(_ unreadable: Unreadable, owned: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let maker = LampLibrary(rootURL: root.appendingPathComponent("Maker"))
        try await maker.createEditableModule(kind: .devotional, name: "Talks", id: "talks")
        try await save(maker, id: owned ? "OLD" : "other", module: "talks", body: "Installed")
        let archive = root.appendingPathComponent("talks.lamp")
        try await maker.editableModuleArchive(id: "talks").write(to: archive)
        let library = LampLibrary(rootURL: root, movesWritingFiles: false)
        let saved = try await waitingMove(library)
        try await library.install(from: archive)
        let key = try #require(try await library.installedModuleFiles().first).fileURL
            .deletingPathExtension().lastPathComponent
        let installed = root.appendingPathComponent("Databases/\(key).sqlite")
        let whole = try Data(contentsOf: installed)
        switch unreadable {
        case .database: try Data("not a database".utf8).write(to: installed)
        case .archive: try FileManager.default.removeItem(at: installed)
        case .entries:
            let db = try DatabaseQueue(path: installed.path)
            try await db.write { try $0.execute(sql: "ALTER TABLE devotional_entries RENAME COLUMN id TO missing_id") }
            try db.close()
        }

        for _ in 1...2 {
            _ = try await library.erasePersonalData(kinds: [.writing])
            #expect(FileManager.default.fileExists(atPath: picture("Devotionals/old").path))
            #expect(try await library.pendingWritingMoveSourceIDs() == ["old"])
        }
        // An unreadable entry list has always kept every folder it might own.
        #expect(FileManager.default.fileExists(atPath: picture("Devotionals/\(saved)").path) == (unreadable == .entries))
        // The retry a pass makes can't tell either.
        let mover = LampLibrary(rootURL: root, movesWritingFiles: true)
        try await mover.moveRescuedWritingFiles(device: "Mac")
        #expect(FileManager.default.fileExists(atPath: picture("Devotionals/old").path))
        #expect(try await library.pendingWritingMoveSourceIDs() == ["old"])

        try whole.write(to: installed)
        _ = try await library.erasePersonalData(kinds: [.writing])
        #expect(FileManager.default.fileExists(atPath: picture("Devotionals/old").path) == owned)
        #expect(try await library.pendingWritingMoveSourceIDs().isEmpty)
    }

    enum Folder: CaseIterable { case missing, empty, unreadable }

    /// A folder that can't be listed might hold a picture.
    @Test(arguments: Folder.allCases, [false, true])
    func aMoveWithNoPicturesGoesEvenIfAnInstallCannotBeRead(_ state: Folder, erasing: Bool) async throws {
        let fm = FileManager.default
        let folder = picture("Devotionals/old").deletingLastPathComponent()
        defer {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? fm.removeItem(at: root)
        }
        let library = LampLibrary(rootURL: root, movesWritingFiles: !erasing)
        if erasing {
            _ = try await waitingMove(library)
        } else {
            _ = try await waitingMove(LampLibrary(rootURL: root, movesWritingFiles: false))
        }
        switch state {
        case .missing: try fm.removeItem(at: folder)
        case .empty: try fm.removeItem(at: picture("Devotionals/old"))
        case .unreadable: try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        }
        try Data("not a database".utf8).write(to: root.appendingPathComponent("Databases/broken.sqlite"))
        if erasing {
            _ = try await library.erasePersonalData(kinds: [.writing])
        } else {
            try await library.moveRescuedWritingFiles(device: "Mac")
        }
        #expect(try await library.pendingWritingMoveSourceIDs() == (state == .unreadable ? ["old"] : []))
    }

    /// The erase can't remove the pictures, and neither can the retry. The
    /// move is all that names them, so it waits until something can.
    @Test func aRetryKeepsTheMoveWhileItsPicturesStay() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let library = LampLibrary(rootURL: root, movesWritingFiles: true)
        _ = try await waitingMove(LampLibrary(rootURL: root, movesWritingFiles: false))
        let folder = picture("Devotionals/old").deletingLastPathComponent()
        let elsewhere = root.appendingPathComponent("Elsewhere")
        try fm.moveItem(at: folder, to: elsewhere)
        try fm.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
        let result = try await LampLibrary.$logErasureFailure.withValue({ _ in }) {
            try await library.erasePersonalData(kinds: [.writing])
        }
        #expect(result[.writing].folderRemovalFailures == 1)
        for _ in 1...2 {
            try await library.moveRescuedWritingFiles(device: "Mac")
            #expect(try await library.pendingWritingMoveSourceIDs() == ["old"])
        }
        #expect(fm.fileExists(atPath: elsewhere.appendingPathComponent("picture.png").path))
        try fm.removeItem(at: folder)
        try fm.moveItem(at: elsewhere, to: folder)
        try await library.moveRescuedWritingFiles(device: "Mac")
        #expect(!fm.fileExists(atPath: folder.path))
        #expect(try await library.pendingWritingMoveSourceIDs().isEmpty)
    }

    /// The files go with everything else, so nothing is left to copy, and no
    /// document saved beside an old ID is left to follow it.
    @Test(arguments: [false, true]) func erasingTheWritingsForgetsTheirWorkspaceCopies(includingLedger: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, movesWritingFiles: true)
        try await save(library, id: "new", module: LampPersonalModule.writing.id, body: "Body")
        try await database().write { db in
            try LampWorkspaceCopies.record(db, from: "old", to: "new")
            try db.execute(sql: "INSERT INTO copied_workspace_files VALUES ('old', 'new', 'Table.csv', '')")
            try LampAbsentWritings.keepWaiting(db, "old", savedAt: 5)
            #expect(try LampWorkspaceCopies.lateSaves(db).map(\.old) == ["old"])
        }
        _ = try await library.erasePersonalData(kinds: [.notes])
        var left = try await tables()
        #expect(left["writing_workspace_copies"]?.count == 1 && left["copied_workspace_files"]?.count == 1)
        #expect(left["absent_writings"]?.count == 1)
        _ = try await library.erasePersonalData(kinds: [.writing], includingLedger: includingLedger)
        left = try await tables()
        #expect(left["writing_workspace_copies"] == [] && left["copied_workspace_files"] == [])
        let absent = try await database().read {
            try String.fetchAll($0, sql: "SELECT id || ' ' || deleted_here || ' ' || COALESCE(saved_at, '-') FROM absent_writings ORDER BY id")
        }
        #expect(absent == (includingLedger ? [] : ["new 1 -", "old 1 -"]))
    }

    /// "OLD" has a document whose name is taken where it's going, so it
    /// can't move until a pass says which device to name the copy after.
    /// The two can share a folder, so its pictures and both moves wait.
    @Test func picturesWaitForEveryMoveThatNamesTheirFolder() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, movesWritingFiles: true)
        _ = try await waitingMove(LampLibrary(rootURL: root, movesWritingFiles: false))
        try await database().write {
            try $0.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('OLD', 'other')")
        }
        let documents = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        for (id, byte) in [("OLD", UInt8(1)), ("other", 2)] {
            #expect(try documents.write(Data([byte]), writingID: id, name: "A.md", replacing: nil))
        }
        try await library.moveRescuedWritingFiles(device: nil)
        #expect(FileManager.default.fileExists(atPath: picture("Devotionals/old").path))
        #expect(Set(try await library.pendingWritingMoveSourceIDs()) == ["old", "OLD"])
        try await library.moveRescuedWritingFiles(device: "Mac")
        #expect(!FileManager.default.fileExists(atPath: picture("Devotionals/old").path))
        #expect(try await library.pendingWritingMoveSourceIDs().isEmpty)
    }

    #if canImport(Darwin)
    /// Neither move can clear what the other has still to copy.
    @Test func picturesWaitForEveryMoveThatCopiesThem() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, movesWritingFiles: true), fm = FileManager.default
        let saved = try await waitingMove(LampLibrary(rootURL: root, movesWritingFiles: false))
        try await database().write {
            try $0.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('OLD', 'other')")
        }
        let original = picture("Devotionals/old"), blocked = picture("Devotionals/other").deletingLastPathComponent()
        try Data("in the way".utf8).write(to: blocked)
        for _ in 0..<2 { try await library.moveRescuedWritingFiles(device: "Mac") }
        #expect(fm.fileExists(atPath: original.path))
        #expect(Set(try await library.pendingWritingMoveSourceIDs()) == ["old", "OLD"])
        try fm.removeItem(at: blocked)
        let bytes = try Data(contentsOf: original)
        try await library.moveRescuedWritingFiles(device: "Mac")
        #expect(try Data(contentsOf: picture("Devotionals/other")) == bytes)
        // The kept writing has its own picture of that name.
        let spare = picture("Devotionals/\(saved)").deletingLastPathComponent()
            .appendingPathComponent(LampMovedWritingMedia.spareName(for: "picture.png", from: "old"))
        #expect(try Data(contentsOf: spare) == bytes)
        #expect(!fm.fileExists(atPath: original.path))
        #expect(try await library.pendingWritingMoveSourceIDs().isEmpty)
    }

    @Test func aRetryKeepsTheMoveWhenRemovingItsPicturesFails() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        final class RefuseOld: FileManager, @unchecked Sendable {
            override func removeItem(at url: URL) throws {
                if url.lastPathComponent == "old" { throw CocoaError(.fileWriteNoPermission) }
                try super.removeItem(at: url)
            }
        }
        _ = try await waitingMove(LampLibrary(rootURL: root, movesWritingFiles: false))
        let refusing = LampLibrary(rootURL: root, fileManager: RefuseOld(), movesWritingFiles: true)
        try await confirmation { logged in
            try await LampLibrary.$logWritingCleanupFailure.withValue({ _ in logged() }) {
                try await refusing.moveRescuedWritingFiles(device: "Mac")
            }
        }
        #expect(try await refusing.pendingWritingMoveSourceIDs() == ["old"])
        #expect(FileManager.default.fileExists(atPath: picture("Devotionals/old").path))
    }
    #endif

    /// A store whose library is erased as soon as a writing is saved.
    private struct ErasingStore<Store: LampWritingImportStore>: LampWritingImportStore {
        let store: Store
        let library: LampLibrary
        func importableWritings() async throws -> [LampDevotional] { try await store.importableWritings() }
        func writingDeletion(id: String) async throws -> LampPersonalDeletionLedger.Entry? {
            try await store.writingDeletion(id: id)
        }
        func writingRefusal(id: String) async throws -> String? { try await store.writingRefusal(id: id) }
        func saveImportedWriting(_ writing: LampDevotional, expecting current: LampDevotional?) async throws -> LampDevotional? {
            let saved = try await store.saveImportedWriting(writing, expecting: current)
            try await library.erasePersonalData(kinds: [.writing])
            return saved
        }
        func recordWritingsPresent(_ ids: [String]) async throws { try await store.recordWritingsPresent(ids) }
        func deleteImportedWriting(id: String, expecting current: LampDevotional) async throws -> Bool { false }
        func storeImportedMedia(from url: URL, writingID: String) async throws -> String {
            try await store.storeImportedMedia(from: url, writingID: writingID)
        }
        func removeImportedMedia(writingID: String, filename: String) async throws {
            try await store.removeImportedMedia(writingID: writingID, filename: filename)
        }
        var supportsDecks: Bool { false }
        func importableDecks() async throws -> [LampPresentationDeck] { [] }
        func saveImportedDeck(
            _ deck: LampPresentationDeck, assets: [String: URL], expecting current: LampPresentationDeck?
        ) async throws -> Bool { false }
        func deleteImportedDeck(id: String, expecting current: LampPresentationDeck) async throws -> Bool { false }
    }

    /// Import a writing called "old" with one new picture.
    private func importOld(to store: some LampWritingImportStore) async throws -> LampWritingImportResult {
        let png = Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        let source = root.appendingPathComponent("new.png")
        try png.write(to: source)
        let files = [LampWritingImportFile(
            path: "old.md", markdown: "---\nid: old\ntitle: Dawn\n---\n\nNew ![Sun](new.png)",
            attachments: ["new.png": source]
        )]
        let plan = try await LampWritingImport.plan(files, in: store, workspace: LampWritingImportNoWorkspace())
        let item = try #require(plan.items.first)
        try #require(item.canImport && item.writingID == "old")
        return try await LampWritingImport.apply(
            plan, selecting: [item.id], to: store, workspace: LampWritingImportNoWorkspace())
    }

    enum Arrival: CaseIterable { case new, update, saved }

    /// An import copies its pictures before it saves its row. One that will
    /// still arrive keeps them, and the erased writing's own go regardless.
    @Test(arguments: Arrival.allCases, [false, true])
    func erasureDuringAnImportTakesOnlyTheErasedPictures(_ arrival: Arrival, collections: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, movesWritingFiles: false)
        let fm = FileManager.default
        let original = picture("Devotionals/old")
        if arrival == .update {
            try await save(library, id: "old", module: LampPersonalModule.writing.id, body: "Before")
            try put(original)
        } else {
            _ = try await waitingMove(library)
        }
        let store = library.writingImportStore(newWritingsInto: LampPersonalModule.writing.id)
        let result: LampWritingImportResult
        if arrival == .saved {
            result = collections ? try await importOld(to: ErasingStore(store: store, library: library))
                : try await importOld(to: ErasingStore(store: library, library: library))
        } else {
            result = try await LampWritingImportHolds.$afterCopy.withValue({
                do { try await library.erasePersonalData(kinds: [.writing]) } catch { Issue.record(error) }
                #expect(!fm.fileExists(atPath: original.path))
            }) {
                collections ? try await importOld(to: store) : try await importOld(to: library)
            }
        }

        let left = (try? fm.contentsOfDirectory(atPath: original.deletingLastPathComponent().path)) ?? []
        #expect(try await library.pendingWritingMoveSourceIDs().isEmpty)
        #expect(LampWritingImportHolds.open(in: root).isEmpty)
        if arrival == .new {
            try #require(result.imported.count == 1)
            let media = try #require(try await library.personalDevotional(id: "old")).mediaReferences
            #expect(media.count == 1 && media.map(\.filename) == left)
        } else {
            #expect(result.refused.count == (arrival == .update ? 1 : 0))
            #expect(try await library.heldWritingIDs().isEmpty)
            #expect(left == [])
        }
    }

    /// Updating a writing takes no module lock, so another library's erase can
    /// start the moment the save commits. It takes the row and its pictures.
    @Test func anEraseRightAfterAnImportCommitsTakesItsPictures() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let other = LampLibrary(rootURL: root)
        try await save(library, id: "old", module: LampPersonalModule.writing.id, body: "Before")
        try put(picture("Devotionals/old"))
        let (requests, queue) = AsyncStream<Task<Void, Error>>.makeStream()
        let result = try await LampWritingImportHolds.$afterCommit.withValue({
            let erased = DispatchSemaphore(value: 0)
            queue.yield(Task.detached(executorPreference: OwnThread()) {
                defer { erased.signal() }
                try await other.erasePersonalData(kinds: [.writing])
            })
            // A sweep that reads the holds first and the rows after must
            // still find the files spoken for.
            #expect(LampWritingImportHolds.open(in: root) == ["old"])
            #expect(erased.wait(timeout: .now() + 30) == .success)
        }) {
            try await importOld(to: library)
        }
        queue.finish()
        var erases = 0
        for await request in requests {
            try await request.value
            erases += 1
        }
        #expect(erases == 1)
        #expect(result.imported.count == 1)
        #expect(try await library.heldWritingIDs().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: picture("Devotionals/old").deletingLastPathComponent().path))
        #expect(LampWritingImportHolds.open(in: root).isEmpty)
    }

    /// A save that rolls back leaves the pictures waiting for a row.
    @Test func aRolledBackSaveKeepsItsHold() throws {
        let token = UUID()
        defer { LampWritingImportHolds.release(token) }
        try LampWritingImportHolds.$item.withValue(token) {
            LampWritingImportHolds.hold("old", file: "new.png", in: root)
            #expect(throws: CancellationError.self) {
                try LampWritingImportHolds.savingRow { saved in
                    saved()
                    #expect(LampWritingImportHolds.files(in: root).isEmpty)
                    throw CancellationError()
                }
            }
            #expect(LampWritingImportHolds.files(in: root).values.first == ["new.png"])
            LampWritingImportHolds.savingRow { _ in }
            #expect(LampWritingImportHolds.files(in: root).values.first == ["new.png"])
            LampWritingImportHolds.savingRow { saved in saved() }
            #expect(LampWritingImportHolds.open(in: root).isEmpty)
        }
    }

    /// Two IDs that differ by case name one folder or two, as the volume
    /// has it. Each folder goes, and is counted, once.
    @Test func erasureCountsEachFolderOnce() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, movesWritingFiles: false)
        try await save(library, id: "old", module: LampPersonalModule.writing.id, body: "Body")
        try await database().write { db in
            try db.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('OLD', 'new'), ('old', 'new')")
        }
        let parent = root.appendingPathComponent("Media/Devotionals")
        for id in ["old", "OLD"] { try put(picture("Devotionals/\(id)")) }
        let folders = try FileManager.default.contentsOfDirectory(atPath: parent.path).count
        let result = try await library.erasePersonalData(kinds: [.writing])
        #expect(result[.writing] == .init(rows: 1, foldersRemoved: folders))
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty)
        #expect(try await library.pendingWritingMoveSourceIDs().isEmpty)
    }

    /// A folder that can't be removed is reported once, and the moves that
    /// name it wait for the next erase.
    @Test func aFolderThatStaysIsReportedOnceAndStillNamed() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, movesWritingFiles: false)
        try await save(library, id: "old", module: LampPersonalModule.writing.id, body: "Body")
        try await database().write { db in
            try db.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES ('old', 'new'), ('OLD', 'new')")
        }
        let elsewhere = root.appendingPathComponent("Elsewhere/picture.png")
        try put(elsewhere)
        let folder = picture("Devotionals/old").deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere.deletingLastPathComponent())
        let shared = FileManager.default.fileExists(atPath: picture("Devotionals/OLD").path)
        try await confirmation { logged in
            let result = try await LampLibrary.$logErasureFailure.withValue({ _ in logged() }) {
                try await library.erasePersonalData(kinds: [.writing])
            }
            #expect(result[.writing] == .init(rows: 1, folderRemovalFailures: 1))
        }
        #expect(FileManager.default.fileExists(atPath: elsewhere.path))
        #expect(Set(try await library.pendingWritingMoveSourceIDs()) == (shared ? ["old", "OLD"] : ["old"]))
        try FileManager.default.removeItem(at: folder)
        try put(picture("Devotionals/old"))
        #expect(try await library.erasePersonalData(kinds: [.writing])[.writing] == .init(foldersRemoved: 1))
        #expect(try await library.pendingWritingMoveSourceIDs().isEmpty)
    }

    /// `other` stands for another process with its own connection to the
    /// index. It works whether or not the index has been built again since.
    @Test(arguments: [LampPersonalDataKind.notes, .writing], [false, true])
    func erasureTakesTheSearchIndex(kind: LampPersonalDataKind, rebuilt: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let other = LampLibrary(rootURL: root)
        func write(_ text: String) async throws {
            try await library.setPersonalVerseNote(reference: verse, content: text)
            try await save(library, id: "mine", module: LampPersonalModule.writing.id, body: text)
        }
        func count(_ word: String, _ kind: LampPersonalDataKind, in library: LampLibrary) async throws -> Int {
            try await library.searchModules(query: word, kinds: [kind == .notes ? .notes : .devotional]).count
        }
        try await write("Secretword")
        for library in [library, other] {
            for kind in [LampPersonalDataKind.notes, .writing] {
                try #require(try await count("secretword", kind, in: library) == 1)
            }
        }
        let indexes = root.appendingPathComponent("Indexes")
        let names = [LampPersonalDataKind.notes: "PersonalNotes.sqlite", .writing: "PersonalDevotionals.sqlite"]
        let name = try #require(names[kind])
        for suffix in ["-journal", "-wal", "-shm"] {
            try Data("Secretword".utf8).write(to: indexes.appendingPathComponent(name + suffix))
        }

        let index = indexes.appendingPathComponent(name)
        // What an earlier edit leaves in the pages it frees.
        try await DatabaseQueue(path: index.path).writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA secure_delete = OFF; CREATE TABLE old (text TEXT)")
            try db.execute(sql: "INSERT INTO old VALUES (?)", arguments: [String(repeating: "Oldfalcon ", count: 900)])
            try db.execute(sql: "DROP TABLE old")
        }
        try #require(try holds("Secretword", index) && holds("Oldfalcon", index))
        let file = LampDatabaseFileIdentity(try LampDatabaseFileRevision.identity(of: index))

        _ = try await library.erasePersonalData(kinds: [kind])

        #expect(try !holds("Secretword", index) && !holds("Oldfalcon", index))
        #expect(try await DatabaseQueue(path: index.path).read {
            try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM indexed_modules")
        } == 0)
        let kept: LampPersonalDataKind = kind == .notes ? .writing : .notes
        #expect(try holds("Secretword", indexes.appendingPathComponent(try #require(names[kept]))))
        #expect(try await count("secretword", kept, in: library) == 1)
        try await write("Fresh")
        for library in rebuilt ? [library, other, library] : [other, library] {
            #expect(try await count("secretword", kind, in: library) == 0)
            #expect(try await count("fresh", kind, in: library) == 1)
        }
        #expect(try !holds("Secretword", index) && !holds("secretword", index))
        // Emptied where it was, so no library was left with another file.
        #expect(LampDatabaseFileIdentity(try LampDatabaseFileRevision.identity(of: index)) == file)
    }

    /// Whether the database at `url`, or a file SQLite keeps beside it, has `word`.
    private func holds(_ word: String, _ url: URL) throws -> Bool {
        try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(url.lastPathComponent) }
            .contains { try Data(contentsOf: $0).range(of: Data(word.utf8)) != nil }
    }

    /// One writing under one ID and saved second, whatever it says.
    private func write(_ text: String, in library: LampLibrary) async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try await library.savePersonalDevotional(LampDevotional(
            id: "mine", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Title",
            content: text, created: date, lastModified: date, isEditable: true
        ), preserveLastModified: true, onlyOver: nil)
    }

    private func count(_ word: String, in library: LampLibrary) async throws -> Int {
        try await library.searchModules(query: word, kinds: [.devotional]).count
    }

    /// The reader has asked which files to search, and opened one, when
    /// another library erases.
    @Test func aSearchUnderWayDuringAnEraseFindsNothing() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.setPersonalVerseNote(reference: verse, content: "Secretword")
        let file = try #require(try await library.searchDatabases(of: .notes).first)
        let reader = try #require(try LampLibrary.openSearchDatabase(at: file.url))
        defer { try? reader.close() }
        func hits() async throws -> Int {
            try await reader.read {
                try LampModuleSearch.notes(
                    in: $0, modules: file.modules, query: LampSearchQuery("secretword"), limit: 10, snippets: false
                ).count
            }
        }
        try #require(try await hits() == 1)
        _ = try await LampLibrary(rootURL: root).erasePersonalData(kinds: [.notes])
        #expect(try await hits() == 0)
    }

    /// Another version of the library changes the index while it's open here.
    @Test func anOpenIndexThatLosesItsTablesIsMadeAgainInPlace() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await write("Fresh", in: library)
        try #require(try await count("fresh", in: library) == 1)
        let index = root.appendingPathComponent("Indexes/PersonalDevotionals.sqlite")
        let file = LampDatabaseFileIdentity(try LampDatabaseFileRevision.identity(of: index))
        try await DatabaseQueue(path: index.path).write {
            try $0.execute(sql: """
                DROP TABLE devotional_entries; DROP TABLE devotional_entries_fts; DROP TABLE indexed_modules;
                PRAGMA user_version = 0;
                """)
        }
        #expect(try await count("fresh", in: library) == 1)
        #expect(LampDatabaseFileIdentity(try LampDatabaseFileRevision.identity(of: index)) == file)
    }

    /// The app quits between the erase's commit and clearing the index. The
    /// old entry has the ID and second of the writing that came back.
    @Test func anIndexWaitingToBeClearedDoesNotAnswer() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await write("Secretword", in: library)
        try #require(try await count("secretword", in: library) == 1)
        let index = root.appendingPathComponent("Indexes/PersonalDevotionals.sqlite")
        let old = try Data(contentsOf: index)
        _ = try await library.erasePersonalData(kinds: [.writing])
        try await write("Fresh", in: library)
        try old.write(to: index)
        try await database().write {
            try $0.execute(sql: "INSERT INTO personal_revisions (kind, revision) VALUES ('erased_writing_index', 1)")
        }
        #expect(try await count("secretword", in: library) == 0)
        #expect(try await count("fresh", in: library) == 1)
        _ = try await library.pendingErasure()
        #expect(try await uncleared().isEmpty)
        #expect(try !holds("Secretword", index))
        #expect(try await count("fresh", in: library) == 1)
    }

    #if canImport(Darwin)
    /// One that can't be read has no lock to take, so it's removed whole.
    /// The file goes last: once it has, a journal there may be another's.
    @Test func aDamagedIndexIsRemovedByTheErase() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        final class Noting: FileManager, @unchecked Sendable {
            let removed = Logged()
            override func removeItem(atPath path: String) throws {
                removed.add(path)
                try super.removeItem(atPath: path)
            }
        }
        let files = Noting()
        let library = LampLibrary(rootURL: root, fileManager: files)
        try await write("Secretword", in: library)
        try #require(try await count("secretword", in: library) == 1)
        let index = root.appendingPathComponent("Indexes/PersonalDevotionals.sqlite")
        for suffix in ["", "-journal"] {
            try Data("Secretword, not a database".utf8).write(to: URL(fileURLWithPath: index.path + suffix))
        }
        _ = try await library.erasePersonalData(kinds: [.writing])
        #expect(try await uncleared().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Indexes").path) == [])
        #expect(files.removed.last == index.path)
        try await write("Fresh", in: library)
        #expect(try await count("fresh", in: library) == 1)
    }
    #endif

    /// The erased index held the same writing saved in the same second, and
    /// both libraries still have it open.
    @Test func aSearchNoticesAnIndexBuiltAgainByAnotherLibrary() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let other = LampLibrary(rootURL: root)
        try await write("Secretword", in: library)
        for library in [library, other] { try #require(try await count("secretword", in: library) == 1) }
        _ = try await library.erasePersonalData(kinds: [.writing])
        try await write("Fresh", in: library)
        let index = root.appendingPathComponent("Indexes/PersonalDevotionals.sqlite")
        var built: [LampDatabaseFileIdentity] = []
        for library in [library, other] {
            #expect(try await count("secretword", in: library) == 0)
            #expect(try await count("fresh", in: library) == 1)
            built.append(.init(try LampDatabaseFileRevision.identity(of: index)))
        }
        #expect(built[0] == built[1])
    }

    // MARK: - Words left in the library's file

    /// Erased writings and notes, and what an edit had already replaced.
    private let words = ["Zebrafinch", "Quokkanote", "Oldfalcon"]

    private func occurrences() throws -> [Int] {
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let data = try files.filter { $0.lastPathComponent.hasPrefix("UserData.sqlite") }
            .reduce(into: Data()) { $0 += try Data(contentsOf: $1) }
        return words.map { word in
            var count = 0
            var from = data.startIndex
            while let found = data.range(of: Data(word.utf8), in: from..<data.endIndex) {
                count += 1
                from = found.upperBound
            }
            return count
        }
    }

    private func uncleared() async throws -> [String] {
        try await database().read {
            try String.fetchAll($0, sql: "SELECT kind FROM personal_revisions WHERE kind LIKE 'erased%' ORDER BY kind")
        }
    }

    /// One writing and one note by the library, then 39 of each beside them.
    private func fill(_ library: LampLibrary) async throws {
        func body(_ word: String) -> String { String(repeating: word + " ", count: 900) }
        try await save(library, id: "w1", module: LampPersonalModule.writing.id, body: body("Oldfalcon"))
        try await library.setPersonalVerseNote(
            reference: verse + 1, content: String(repeating: "Quokkanote ", count: 40)
        )
        let copies = "WITH RECURSIVE n(i) AS (SELECT 2 UNION ALL SELECT i + 1 FROM n WHERE i < 40)"
        try await database().write { db in
            try db.execute(sql: """
                \(copies) INSERT INTO personal_devotionals
                    (id, module_id, title, tags_json, key_scriptures_json, content, created, last_modified)
                    SELECT 'w' || i, module_id, title, tags_json, key_scriptures_json, content, created, last_modified
                    FROM n, personal_devotionals;
                \(copies) INSERT INTO personal_notes
                    (id, module_id, verse_id, book, chapter, verse, content, last_modified)
                    SELECT module_id || ':' || (verse_id + i), module_id, verse_id + i, book, chapter, verse + i, content,
                        last_modified FROM n, personal_notes;
                """)
        }
        // Builds of SQLite differ in what they leave in a freed page.
        try await database().writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA secure_delete = OFF")
            try db.execute(sql: "UPDATE personal_devotionals SET content = 'Short' WHERE rowid > 20")
            try db.execute(sql: "UPDATE personal_devotionals SET content = ? WHERE rowid <= 20", arguments: [body("Zebrafinch")])
        }
        let found = try occurrences()
        try #require(found.allSatisfy { $0 > 0 })
    }

    /// `second` stands for lamp-mcp or a sync pass with the file open.
    @Test(arguments: [false, true])
    func erasureLeavesNoErasedWordsInTheFile(second: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await fill(library)
        for id in ["first", "study"] { try await library.createEditableModule(kind: .notes, name: id, id: id) }
        try await library.deleteEditableModule(id: "first")
        let mark = try await library.saveVerseHighlight(
            translationID: "text", reference: verse, startOffset: 0, endOffset: 2
        )
        let revisions = "SELECT rowid, * FROM personal_revisions WHERE kind IN ('note:study', 'highlight') ORDER BY kind"
        let open = second ? try database() : nil
        defer { try? open?.close() }
        let kept = try await database().read { try Row.fetchAll($0, sql: revisions).map(\.description) }
        let held = try await open?.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM personal_devotionals") }
        try #require(held == (second ? 40 : nil))

        _ = try await library.erasePersonalData(kinds: [.notes, .writing], keepingModules: true)

        #expect(try occurrences() == [0, 0, 0])
        #expect(try await uncleared().isEmpty)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(files.filter { $0.hasPrefix("UserData") } == ["UserData.sqlite"])
        // A module's archive and index are told apart by its counter's rowid.
        let after = try await database().read { try Row.fetchAll($0, sql: revisions).map(\.description) }
        #expect(kept.count == 2 && after.count == 2 && after[0] == kept[0])
        #expect(try await database().read {
            try Int.fetchOne($0, sql: "SELECT rowid FROM personal_revisions WHERE kind = 'note:study'") ?? 0
        } < 0)
        #expect(try await library.verseHighlights(translationID: "text", reference: verse).map(\.id) == [mark.id])
        // Only the search indexes, whose tables are made again, are full-text.
        #expect(try await database().read {
            try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sqlite_master WHERE sql LIKE 'CREATE VIRTUAL%'")
        } == 0)
        guard let open else { return }
        #expect(try await open.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM personal_devotionals") } == 0)
        try await open.write { try $0.execute(sql: "UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'note'") }
        #expect(try await open.read { try String.fetchOne($0, sql: "PRAGMA integrity_check") } == "ok")
    }

    enum Retry: CaseIterable { case reopen, pass, erase }

    /// The rows are gone and their words overwritten before the file is
    /// compacted, so a reader that stops that part costs only a retry.
    @Test(arguments: Retry.allCases)
    func aCompactionThatFailsIsTriedAgain(by retry: Retry) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await fill(library)
        var configuration = Configuration()
        configuration.allowsUnsafeTransactions = true
        let reader = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path, configuration: configuration)
        try await confirmation { logged in
            try await LampLibrary.$logErasureFailure.withValue({ _ in logged() }) {
                try await LampLibrary.$compact.withValue({ db in
                    try reader.unsafeRead {
                        try $0.beginTransaction(.deferred)
                        _ = try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM personal_devotionals")
                    }
                    try db.execute(sql: "PRAGMA busy_timeout = 0")
                    try db.execute(sql: "VACUUM")
                }) {
                    let result = try await library.erasePersonalData(kinds: [.notes, .writing])
                    #expect(result[.writing].rows == 40 && result[.notes].rows == 40)
                }
            }
        }
        var left = try occurrences()
        #expect(left[0] == 0 && left[1] == 0)
        try #require(left[2] > 0)
        #expect(try await uncleared() == ["erased_free_pages"])
        try reader.unsafeRead { try $0.rollback() }

        switch retry {
        case .reopen: #expect(try await LampLibrary(rootURL: root).heldWritingIDs().isEmpty)
        case .pass: _ = try await library.pendingErasure()
        case .erase: _ = try await library.erasePersonalData(kinds: [.highlights])
        }
        left = try occurrences()
        #expect(left == [0, 0, 0])
        #expect(try await uncleared().isEmpty)
    }

    /// `library` erases again, and can't compact, while `other` is still
    /// compacting for the first erase. The second erase's mark is its own.
    @Test func aSlowRetryLeavesALaterErasesMark() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let other = LampLibrary(rootURL: root)
        try await fill(library)
        _ = try await other.heldWritingIDs()
        let failing: @Sendable (Database) throws -> Void = { _ in throw CocoaError(.fileWriteOutOfSpace) }
        _ = try await LampLibrary.$logErasureFailure.withValue({ _ in }) {
            try await LampLibrary.$compact.withValue(failing) { try await library.erasePersonalData(kinds: [.writing]) }
        }
        try #require(try await uncleared() == ["erased_free_pages"])
        let (requests, queue) = AsyncStream<Task<Void, Error>>.makeStream()
        _ = try await LampLibrary.$compact.withValue({ db in
            let done = DispatchSemaphore(value: 0)
            queue.yield(Task.detached(executorPreference: OwnThread()) {
                defer { done.signal() }
                _ = try await library.pendingErasure()
                let left = try await uncleared()
                #expect(left == [])
                _ = try await LampLibrary.$logErasureFailure.withValue({ _ in }) {
                    try await LampLibrary.$compact.withValue(failing) {
                        try await library.erasePersonalData(kinds: [.writing])
                    }
                }
            })
            #expect(done.wait(timeout: .now() + 30) == .success)
            try db.execute(sql: "VACUUM")
        }) { try await other.pendingErasure() }
        queue.finish()
        for await request in requests { try await request.value }
        #expect(try await uncleared() == ["erased_free_pages"])
        _ = try await other.pendingErasure()
        #expect(try await uncleared().isEmpty)
    }

    /// In WAL mode a compaction can finish and leave the words in the main
    /// file, or in the log. A reader of the old pages keeps them there.
    @Test(arguments: [false, true])
    func erasureEmptiesTheWriteAheadLog(reading: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        _ = try await library.heldWritingIDs()
        var configuration = Configuration()
        configuration.allowsUnsafeTransactions = true
        let open = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path, configuration: configuration)
        defer { try? open.close() }
        try await open.writeWithoutTransaction { try $0.execute(sql: "PRAGMA journal_mode = WAL") }
        try await fill(library)
        try open.unsafeRead {
            if reading { try $0.beginTransaction(.deferred) }
            _ = try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM personal_devotionals")
        }
        let logged = Logged()
        let result = try await LampLibrary.$logErasureFailure.withValue({ logged.add($0) }) {
            try await LampLibrary.$compact.withValue({
                try $0.execute(sql: "PRAGMA busy_timeout = 0")
                try LampLibrary.rewrite($0)
            }) { try await library.erasePersonalData(kinds: [.notes, .writing]) }
        }
        #expect(result[.writing].rows == 40)
        #expect(logged.count == (reading ? 1 : 0))
        #expect(try await uncleared() == (reading ? ["erased_free_pages"] : []))
        if reading {
            #expect(try occurrences().allSatisfy { $0 > 0 })
            // A retry that can't finish leaves the log no longer than it was.
            let log = root.appendingPathComponent("UserData.sqlite-wal")
            let length = try Data(contentsOf: log).count
            for _ in 0..<2 {
                _ = try await LampLibrary.$logErasureFailure.withValue({ logged.add($0) }) {
                    try await library.pendingErasure()
                }
            }
            #expect(logged.count == 3)
            #expect(try Data(contentsOf: log).count == length)
            try open.unsafeRead { try $0.rollback() }
            _ = try await library.pendingErasure()
        }
        #expect(try occurrences() == [0, 0, 0])
        #expect(try await uncleared().isEmpty)
    }

    // MARK: - Another file at the same path

    /// SQLite can refuse to set this itself. It is four bytes of the header.
    private func setSchemaVersion(of file: URL, to version: Int) throws {
        let handle = try FileHandle(forWritingTo: file)
        try handle.seek(toOffset: 40)
        try handle.write(contentsOf: withUnsafeBytes(of: UInt32(version).bigEndian) { Data($0) })
        try handle.close()
        let queue = try DatabaseQueue(path: file.path)
        try #require(try queue.read { try Int.fetchOne($0, sql: "PRAGMA schema_version") } == version)
        try queue.close()
    }

    enum Change: CaseIterable { case compacted, erased, earlier, advanced, overtaken, swapped, another }

    /// `library` folded "b" into "a", and a reader still marks under "b".
    /// Another library's compaction leaves that alone and its erase ends it.
    /// So does a copy put in place without the fold, by whichever one thing
    /// shows it: fewer changes, an older schema, another file or another run.
    @Test(arguments: Change.allCases)
    func aFoldIsFollowedOnlyInTheFileThatHoldsIt(_ change: Change) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let other = LampLibrary(rootURL: root)
        let file = root.appendingPathComponent("UserData.sqlite")
        func set(_ id: String, in library: LampLibrary) async throws {
            _ = try await library.saveHighlightSet(.init(
                id: id, name: id, translationID: "text", created: Date(timeIntervalSince1970: 1_700_000_000)))
        }
        func mark() async throws -> String {
            try await library.saveVerseHighlight(
                translationID: "text", reference: verse, startOffset: 0, endOffset: 2, setID: "b").setID
        }
        try await set("a", in: library)
        let copy = root.appendingPathComponent("copy.sqlite")
        if change == .another {
            let folder = root.appendingPathComponent("Another")
            try await set("a", in: LampLibrary(rootURL: folder))
            try FileManager.default.moveItem(at: folder.appendingPathComponent("UserData.sqlite"), to: copy)
        } else {
            try FileManager.default.copyItem(at: file, to: copy)
        }
        try await database().writeWithoutTransaction { try $0.execute(sql: "VACUUM") }
        try await set("b", in: library)
        _ = try #require(try await library.foldHighlightSet("b", into: "a"))
        try #require(try await mark() == "a")

        switch change {
        case .compacted: _ = try await other.erasePersonalData(kinds: [.notes])
        case .erased:
            _ = try await other.erasePersonalData(kinds: [.highlights])
            try await set("a", in: other)
        case .earlier, .advanced, .overtaken, .swapped, .another:
            let schema = try await database().read { try Int.fetchOne($0, sql: "PRAGMA schema_version") ?? 0 }
            let queue = try DatabaseQueue(path: copy.path)
            if change != .earlier, change != .advanced {
                try await queue.write {
                    try $0.execute(sql: "UPDATE personal_revisions SET revision = revision + 100 WHERE kind = 'highlight'")
                }
            }
            try queue.close()
            if change != .overtaken { try setSchemaVersion(of: copy, to: change == .advanced ? schema + 9 : schema) }
            if change == .swapped {
                try FileManager.default.removeItem(at: file)
                try FileManager.default.moveItem(at: copy, to: file)
            } else {
                // Written over, the file keeps its device and inode.
                let data = try Data(contentsOf: copy)
                let handle = try FileHandle(forWritingTo: file)
                try handle.write(contentsOf: data)
                try handle.truncate(atOffset: UInt64(data.count))
                try handle.close()
            }
        }
        if change == .advanced {
            // Other edits pass the count at the fold before anyone marks under "b".
            _ = try await library.highlightSets()
            try await database().write {
                try $0.execute(sql: "UPDATE personal_revisions SET revision = revision + 100 WHERE kind = 'highlight'")
            }
        }
        #expect(try await mark() == (change == .compacted ? "a" : "b"))
        // The file's own changes pass the count at the fold, still without it.
        try await database().write {
            try $0.execute(sql: """
                DELETE FROM highlight_sets WHERE id = 'b';
                UPDATE personal_revisions SET revision = revision + 100 WHERE kind = 'highlight';
                """)
        }
        #expect(try await mark() == (change == .compacted ? "a" : "b"))
    }

    // MARK: - The commit is the point of no return

    enum Before: CaseIterable { case lock, rows, ledger, marker, commit }

    /// The last kind's step fails, after the others have done theirs.
    @Test(arguments: Before.allCases)
    func aFailureBeforeTheCommitErasesNothing(_ step: Before) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, movesWritingFiles: false)
        try await seed(library)
        _ = try await waitingMove(library)
        // What an interrupted conversion leaves. Its removal comes last, so
        // only the commit can fail after it.
        let modules = root.appendingPathComponent("Modules")
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        // An installed file is named by the SHA-256 of its module ID.
        let name = "0c87ed818fb90f3f88faa6b362cf1e99025f3c1248f8fe513cdb38d03d9dce65.lamp"
        if step != .commit {
            try FileManager.default.copyItem(at: file("study"), to: modules.appendingPathComponent(name))
        }
        for query in ["my note", "after"] { try #require(try await !library.searchModules(query: query).isEmpty) }
        let trigger: String? = switch step {
        case .lock: nil
        case .rows: """
            CREATE TRIGGER stop BEFORE DELETE ON personal_devotionals
            BEGIN SELECT RAISE(ABORT, 'stop'); END
            """
        case .ledger: """
            CREATE TRIGGER stop BEFORE DELETE ON personal_sync_ledger WHEN OLD.kind = 'devotional'
            BEGIN SELECT RAISE(ABORT, 'stop'); END
            """
        case .marker: """
            CREATE TRIGGER stop BEFORE INSERT ON personal_revisions WHEN NEW.kind = 'erased_free_pages'
            BEGIN SELECT RAISE(ABORT, 'stop'); END
            """
        // SQLite looks for the parent row only as it commits.
        case .commit: """
            CREATE TABLE parent (id INTEGER PRIMARY KEY);
            CREATE TABLE child (id INTEGER REFERENCES parent(id) DEFERRABLE INITIALLY DEFERRED);
            CREATE TRIGGER stop AFTER DELETE ON personal_devotionals BEGIN INSERT INTO child VALUES (1); END;
            """
        }
        if let trigger { try await database().write { try $0.execute(sql: trigger) } }
        try await warm(library)
        let lock = root.appendingPathComponent(".module-ids.lock")
        if step == .lock {
            try FileManager.default.removeItem(at: lock)
            try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        }
        func state() async throws -> [String: [String]] {
            var state = try await tables()
            state["moves"] = try await library.pendingWritingMoveSourceIDs()
            state["pending"] = try await library.pendingErasure().paths
            state["archives"] = await library.cachedPersonalArchiveKeys.sorted()
            for folder in ["Media", "Indexes", "Modules"] {
                state[folder] = try FileManager.default.subpathsOfDirectory(
                    atPath: root.appendingPathComponent(folder).path).sorted()
            }
            return state
        }
        let before = try await state()
        try #require(before["Indexes"]?.count == 2)
        try #require(before["Modules"]?.count == (step == .commit ? 0 : 1))
        await #expect(throws: (any Error).self) {
            try await library.erasePersonalData(kinds: all, includingLedger: true)
        }
        #expect(try await state() == before)
    }

    enum After: CaseIterable {
        case pictures, installs, moves, compaction, marker, cancelled
        #if canImport(Darwin)
        case index, file
        #endif
    }

    #if canImport(Darwin)
    private final class Failing: FileManager, @unchecked Sendable {
        let step: After
        let database: String
        /// Set once the library is ready to erase.
        var armed = false
        init(_ step: After, database: String) {
            (self.step, self.database) = (step, database)
            super.init()
        }
        override func removeItem(at url: URL) throws {
            // The first thing the erase removes after its commit is a picture.
            if armed, step == .file { chmod(database, 0) }
            try super.removeItem(at: url)
        }
        override func removeItem(atPath path: String) throws {
            if armed, step == .index { throw CocoaError(.fileWriteNoPermission) }
            try super.removeItem(atPath: path)
        }
    }
    #endif

    @Test(arguments: After.allCases)
    func aFailureAfterTheCommitStillReturns(_ step: After) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("UserData.sqlite").path
        #if canImport(Darwin)
        let failing = Failing(step, database: file)
        let library = LampLibrary(rootURL: root, fileManager: failing, movesWritingFiles: false)
        #else
        let library = LampLibrary(rootURL: root, movesWritingFiles: false)
        #endif
        try await seed(library)
        _ = try await waitingMove(library)
        for query in ["my note", "after"] { try #require(try await !library.searchModules(query: query).isEmpty) }
        if step == .pictures {
            for name in ["Notes/module-study", "Devotionals/one"] {
                let folder = picture(name).deletingLastPathComponent()
                try FileManager.default.removeItem(at: folder)
                try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: root)
            }
        }
        if step == .installs {
            let broken = try DatabaseQueue(path: root.appendingPathComponent("Databases/broken.sqlite").path)
            try await broken.write { try $0.execute(sql: "CREATE TABLE devotional_entries (missing_id TEXT)") }
            try broken.close()
        }
        let trigger: String? = switch step {
        case .moves: """
            CREATE TRIGGER stop BEFORE DELETE ON writing_file_moves BEGIN SELECT RAISE(ABORT, 'stop'); END
            """
        case .marker: """
            CREATE TRIGGER stop BEFORE DELETE ON personal_revisions WHEN OLD.kind LIKE 'erased%'
            BEGIN SELECT RAISE(ABORT, 'stop'); END
            """
        default: nil
        }
        if let trigger { try await database().write { try $0.execute(sql: trigger) } }
        #if canImport(Darwin)
        if step == .index {
            // Too damaged to empty, so only removing them is left.
            for name in ["PersonalNotes.sqlite", "PersonalDevotionals.sqlite"] {
                try Data("not a database".utf8).write(to: root.appendingPathComponent("Indexes/\(name)"))
            }
        }
        failing.armed = true
        #endif
        let logged = Logged()
        let result = try await LampLibrary.$logErasureFailure.withValue({ logged.add($0) }) {
            try await LampLibrary.$compact.withValue({ db in
                if step == .compaction { throw CocoaError(.fileWriteOutOfSpace) }
                if step == .cancelled { withUnsafeCurrentTask { $0?.cancel() } }
                try db.execute(sql: "VACUUM")
            }) {
                let task = Task {
                    if step == .cancelled { withUnsafeCurrentTask { $0?.cancel() } }
                    return try await library.erasePersonalData(kinds: all, includingLedger: true)
                }
                return try await task.value
            }
        }
        chmod(file, 0o600)
        #expect(result[.notes].rows == 2 && result[.writing].rows == 3 && result[.highlights].rows == 3)
        var messages: [After: Int] = [.installs: 0, .cancelled: 0, .pictures: 2, .marker: 3]
        #if canImport(Darwin)
        messages[.index] = 2
        #endif
        #expect(logged.count >= (messages[step] ?? 1))
        let after = try await tables()
        for table in ["highlight_sets", "highlights", "highlight_themes", "personal_notes", "personal_devotionals",
                      "editable_modules", "personal_sync_ledger", "sync_conflicts"] {
            #expect(after[table] == [])
        }
    }

    private final class Logged: @unchecked Sendable {
        private let lock = NSLock()
        private var messages: [String] = []
        func add(_ message: String) { lock.withLock { messages.append(message) } }
        var count: Int { lock.withLock { messages.count } }
        var last: String? { lock.withLock { messages.last } }
    }

        /// Its live words go before it is compacted. A retry doesn't wait for
    /// a search that is reading it.
    @Test(arguments: [LampPersonalDataKind.notes, .writing])
    func anIndexNotYetClearedIsClearedLater(kind: LampPersonalDataKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.setPersonalVerseNote(reference: verse, content: "Secretword")
        try await save(library, id: "mine", module: LampPersonalModule.writing.id, body: "Secretword")
        try #require(try await library.searchModules(query: "secretword").count == 2)
        let mark = kind == .notes ? "erased_note_index" : "erased_writing_index"
        let logged = Logged()
        _ = try await LampLibrary.$logErasureFailure.withValue({ logged.add($0) }) {
            try await LampLibrary.$compact.withValue({ _ in throw CocoaError(.fileWriteOutOfSpace) }) {
                let result = try await library.erasePersonalData(kinds: [kind])
                #expect(result[kind].rows == 1)
            }
        }
        #expect(logged.count == 2)
        #expect(try await uncleared() == ["erased_free_pages", mark])
        let names = [LampPersonalDataKind.notes: "PersonalNotes.sqlite", .writing: "PersonalDevotionals.sqlite"]
        let index = root.appendingPathComponent("Indexes/\(try #require(names[kind]))")
        #expect(try !holds("Secretword", index) && !holds("secretword", index))

        var configuration = Configuration()
        configuration.allowsUnsafeTransactions = true
        let reader = try DatabaseQueue(path: index.path, configuration: configuration)
        defer { try? reader.close() }
        try reader.unsafeRead {
            try $0.beginTransaction(.deferred)
            _ = try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM indexed_modules")
        }
        _ = try await LampLibrary.$logErasureFailure.withValue({ logged.add($0) }) {
            try await LampLibrary(rootURL: root).pendingErasure()
        }
        #expect(try await uncleared() == [mark])
        try reader.unsafeRead { try $0.rollback() }
        _ = try await library.pendingErasure()
        #expect(try await uncleared().isEmpty)
        for name in names.values { #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Indexes/\(name)").path)) }
    }

    #if canImport(Darwin)
    @Test func anIndexThatCannotBeLookedForIsClearedLater() async throws {
        let folder = root.appendingPathComponent("Indexes")
        defer {
            chmod(folder.path, 0o755)
            try? FileManager.default.removeItem(at: root)
        }
        let library = LampLibrary(rootURL: root)
        try await library.setPersonalVerseNote(reference: verse, content: "Secretword")
        try #require(try await library.searchModules(query: "secretword").count == 1)
        let index = folder.appendingPathComponent("PersonalNotes.sqlite")
        try #require(chmod(folder.path, 0) == 0)
        let logged = Logged()
        _ = try await LampLibrary.$logErasureFailure.withValue({ logged.add($0) }) {
            try await library.erasePersonalData(kinds: [.notes])
        }
        #expect(logged.count == 1)
        #expect(try await uncleared() == ["erased_note_index"])
        try #require(chmod(folder.path, 0o755) == 0)
        try #require(try holds("Secretword", index) || holds("secretword", index))
        _ = try await library.pendingErasure()
        #expect(try await uncleared().isEmpty)
        #expect(try !holds("Secretword", index) && !holds("secretword", index))
    }
    #endif

    @Test func erasureRequiresTheModuleIDLock() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await seed(library)
        let before = try await tables()
        let lock = root.appendingPathComponent(".module-ids.lock")
        try FileManager.default.removeItem(at: lock)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        await #expect(throws: (any Error).self) { try await library.erasePersonalData(kinds: all) }
        #expect(try await tables() == before)
    }

    @Test func missingFoldersAreFreeAndLinkedTreesAreLeftAlone() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.setPersonalVerseNote(reference: verse, content: "No pictures")
        try await save(library, id: "one", module: LampPersonalModule.writing.id, body: "Linked")
        let outside = root.appendingPathComponent("other/one/photo.png")
        try put(outside)
        let link = root.appendingPathComponent("Media/Devotionals")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("other"))
        try await confirmation { logged in
            let result = try await LampLibrary.$logErasureFailure.withValue({ _ in logged() }) {
                try await library.erasePersonalData(kinds: all)
            }
            #expect(result[.notes] == .init(rows: 1))
            #expect(result[.writing] == .init(rows: 1, folderRemovalFailures: 1))
        }
        #expect(try Data(contentsOf: outside) == Data(outside.path.utf8))
    }

    @Test func emptyLibraryReturnsZeroCounts() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let result = try await library.erasePersonalData(kinds: all, includingLedger: true)
        for kind in all { #expect(result[kind] == .init()) }
        #expect(try await library.erasePersonalData(kinds: []) == .init())
        #expect(try await library.personalDeletionLedger().isEmpty)
    }
}
