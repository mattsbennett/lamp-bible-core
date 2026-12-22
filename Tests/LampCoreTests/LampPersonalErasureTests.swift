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
                          "editable_modules", "personal_revisions", "personal_sync_ledger", "sync_conflicts"] {
                result[table] = try Row.fetchAll(db, sql: "SELECT rowid, * FROM \(table) ORDER BY rowid").map(\.description)
            }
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

    @Test func aMoveWithNoPicturesGoesEvenIfAnInstallCannotBeRead() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, movesWritingFiles: false)
        _ = try await waitingMove(library)
        try FileManager.default.removeItem(at: picture("Devotionals/old").deletingLastPathComponent())
        try Data("not a database".utf8).write(to: root.appendingPathComponent("Databases/broken.sqlite"))
        _ = try await library.erasePersonalData(kinds: [.writing])
        #expect(try await library.pendingWritingMoveSourceIDs().isEmpty)
    }

    /// The library, but it is erased as soon as a writing is saved.
    private struct ErasingStore: LampWritingImportStore {
        let library: LampLibrary
        func importableWritings() async throws -> [LampDevotional] { try await library.importableWritings() }
        func writingDeletion(id: String) async throws -> LampPersonalDeletionLedger.Entry? {
            try await library.writingDeletion(id: id)
        }
        func writingRefusal(id: String) async throws -> String? { try await library.writingRefusal(id: id) }
        func saveImportedWriting(_ writing: LampDevotional, expecting current: LampDevotional?) async throws -> LampDevotional? {
            let saved = try await library.saveImportedWriting(writing, expecting: current)
            try await library.erasePersonalData(kinds: [.writing])
            return saved
        }
        func recordWritingsPresent(_ ids: [String]) async throws {}
        func deleteImportedWriting(id: String, expecting current: LampDevotional) async throws -> Bool { false }
        func storeImportedMedia(from url: URL, writingID: String) async throws -> String {
            try await library.storeImportedMedia(from: url, writingID: writingID)
        }
        func removeImportedMedia(writingID: String, filename: String) async throws {
            try await library.removeImportedMedia(writingID: writingID, filename: filename)
        }
        var supportsDecks: Bool { false }
        func importableDecks() async throws -> [LampPresentationDeck] { [] }
        func saveImportedDeck(
            _ deck: LampPresentationDeck, assets: [String: URL], expecting current: LampPresentationDeck?
        ) async throws -> Bool { false }
        func deleteImportedDeck(id: String, expecting current: LampPresentationDeck) async throws -> Bool { false }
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
        let png = Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        let source = root.appendingPathComponent("new.png")
        try png.write(to: source)
        let files = [LampWritingImportFile(
            path: "old.md", markdown: "---\nid: old\ntitle: Dawn\n---\n\nNew ![Sun](new.png)",
            attachments: ["new.png": source]
        )]
        let store = library.writingImportStore(newWritingsInto: LampPersonalModule.writing.id)
        func apply(to store: some LampWritingImportStore) async throws -> LampWritingImportResult {
            let plan = try await LampWritingImport.plan(files, in: store, workspace: LampWritingImportNoWorkspace())
            let item = try #require(plan.items.first)
            try #require(item.canImport && item.writingID == "old")
            return try await LampWritingImport.apply(
                plan, selecting: [item.id], to: store, workspace: LampWritingImportNoWorkspace())
        }
        let result: LampWritingImportResult
        if arrival == .saved {
            result = try await apply(to: ErasingStore(library: library))
        } else {
            result = try await LampWritingImportHolds.$afterCopy.withValue({
                do { try await library.erasePersonalData(kinds: [.writing]) } catch { Issue.record(error) }
                #expect(!fm.fileExists(atPath: original.path))
            }) {
                collections ? try await apply(to: store) : try await apply(to: library)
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

        _ = try await library.erasePersonalData(kinds: [kind])

        let files = try FileManager.default.contentsOfDirectory(atPath: indexes.path)
        #expect(!files.contains { $0.hasPrefix(name) })
        #expect(await library.personalIndexQueues[indexes.appendingPathComponent(name).path] == nil)
        let kept: LampPersonalDataKind = kind == .notes ? .writing : .notes
        #expect(files.contains(try #require(names[kept])))
        #expect(try await count("secretword", kept, in: library) == 1)
        try await write("Fresh")
        for library in rebuilt ? [library, other, library] : [other, library] {
            #expect(try await count("secretword", kind, in: library) == 0)
            #expect(try await count("fresh", kind, in: library) == 1)
        }
        #expect(try Data(contentsOf: indexes.appendingPathComponent(name)).range(of: Data("Secretword".utf8)) == nil)
    }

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
