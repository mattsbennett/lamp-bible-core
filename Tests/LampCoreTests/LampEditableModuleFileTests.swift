import Foundation
import GRDB
@_spi(Testing) @testable import LampCore
import LampModuleKit
import Testing

struct LampEditableModuleFileTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let media = #"[{"id":"pic","type":"image","filename":"sun.png","mimeType":"image/png"}]"#
    private let moment = Date(timeIntervalSince1970: 1_700_000_000)
    private let verse = 1_001_001

    private func file(_ data: Data) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("renamed-by-hand.lamp")
        try data.write(to: file)
        return file
    }

    private func picture(_ path: String, in library: LampLibrary) throws {
        let folder = library.rootURL.appendingPathComponent("Media/\(path)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["sun.png", "orphan.png"] {
            try Data([42]).write(to: folder.appendingPathComponent(name))
        }
    }

    private func checkHeader(_ bytes: Data, id: String, kind: LampModuleKind) async throws {
        let url = root.appendingPathComponent(UUID().uuidString)
        try LampZlib.decompress(bytes, to: url)
        let queue = try DatabaseQueue(path: url.path)
        let header = try await queue.read { db in
            let format = try #require(try Row.fetchOne(db, sql: "SELECT * FROM module_format"))
            let meta = try #require(try Row.fetchOne(db, sql: "SELECT * FROM module_meta"))
            return (
                kind: format["module_type"] as String?, id: format["module_id"] as String?,
                owner: meta["id"] as String?, editable: meta["is_editable"] as Int?,
                renamed: meta["renamed_at"] as Int64?, name: meta["name"] as String?,
                description: meta["description"] as String?, author: meta["author"] as String?,
                version: meta["version"] as String?
            )
        }
        #expect(header.kind == kind.rawValue)
        #expect(header.id == id)
        #expect(header.owner == id)
        #expect(header.editable == 1)
        #expect(header.renamed == 4_000_000_000_001)
        #expect(header.name == "Dawn")
        #expect(header.description == "Morning")
        #expect(header.author == "Reader")
        #expect(header.version == "2")
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func archiveRoundTrip(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = LampLibrary(rootURL: root.appendingPathComponent("a"))
        let b = LampLibrary(rootURL: root.appendingPathComponent("b"))
        let id = try await a.createEditableModule(
            kind: kind, name: "Morning", description: "Morning", author: "Reader", version: "2",
            id: "study", renamedAt: 4_000_000_000_000
        ).id
        try await a.renameEditableModule(id: id, name: "Dawn")
        for library in [a, b] {
            try picture(kind == .notes ? "Notes/module-study" : "Devotionals/a", in: library)
        }
        if kind == .notes {
            for v in [verse + 1, verse] {
                try await a.saveVerseNote(LampVerseNote(
                    id: "\(id):\(v)", moduleID: id, reference: v, title: "Title", content: "Verse \(v)",
                    verseReferences: [verse + 2], footnotes: [.init(id: "a", kind: "note", content: "See")],
                    mediaJSON: media, lastModified: moment
                ), preserveLastModified: true)
            }
        } else {
            for key in ["b", "a"] {
                try await a.savePersonalDevotional(LampDevotional(
                    id: key, moduleID: id, moduleName: "Dawn", title: "Same", tags: ["one", "two"],
                    seriesName: "Talks", seriesOrder: 1, summary: "Summary", content: "Body \(key)",
                    footnotes: "Text", mediaJSON: key == "a" ? media : nil, created: moment, lastModified: moment
                ), preserveLastModified: true)
            }
        }
        let bytes = try await a.editableModuleArchive(id: id)
        try await checkHeader(bytes, id: id, kind: kind)
        let url = try file(bytes)
        let result = try await b.importEditableModule(from: url, forSync: true)
        #expect(result.module.id == id)
        #expect(result.module.renamedAt == 4_000_000_000_001)
        #expect(result.importedCount == 2)
        #expect(try await b.personalDeletionLedger().isEmpty)
        let again = try await b.importEditableModule(from: url, forSync: true)
        #expect(again.importedCount == 0)
        #expect(again.skippedCount == 2)
        #expect(try await b.pendingSyncConflicts().isEmpty)
        let files = try await b.editableModuleMedia(id: id)
        #expect(files.missing.isEmpty)
        let expected = kind == .notes ? "NoteMedia/study/sun.png" : "WritingMedia/study/a/sun.png"
        #expect(files.candidates.map(\.path) == [expected])
        if kind == .notes {
            let rows = try await a.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: id)
            #expect(try await b.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: id) == rows)
            #expect(try await b.verseNotes(reference: verse).isEmpty)
        } else {
            let rows = try await a.devotionals(moduleID: id)
            #expect(try await b.devotionals(moduleID: id) == rows)
            #expect(try await b.personalDevotionals().isEmpty)
        }
        #expect(try await b.editableModuleArchive(id: id) == bytes)
    }

    @Test func portableBackupRestoresEditableRecordsItemsAndPictures() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LampLibrary(rootURL: root.appendingPathComponent("source"))
        let target = LampLibrary(rootURL: root.appendingPathComponent("target"))
        let backup = root.appendingPathComponent("backup")
        try await source.createEditableModule(
            kind: .notes, name: "Study", description: "First", author: "Reader", version: "2",
            renamedAt: 4_000_000_000_000
        )
        try await source.renameEditableModule(id: "study", name: "Dawn")
        try await source.createEditableModule(kind: .devotional, name: "Daily", renamedAt: nil)
        try await source.createEditableModule(kind: .notes, name: "Empty", renamedAt: nil)
        // Make creation distinct from the restore second without a clock wait.
        let db = try DatabaseQueue(path: source.rootURL.appendingPathComponent("UserData.sqlite").path)
        try await db.write { try $0.execute(sql: "UPDATE editable_modules SET created = 1234") }
        try picture("Notes/module-study", in: source)
        try picture("Devotionals/essay", in: source)
        try await source.setPersonalVerseNote(reference: verse, content: "Mine")
        try await source.setPersonalVerseNote(reference: verse, moduleID: "study", content: "First light", mediaJSON: media)
        try await source.savePersonalDevotional(LampDevotional(
            id: "essay", moduleID: "daily", moduleName: "Daily", title: "Today", content: "Hope", mediaJSON: media
        ))
        let records = try await source.editableModules().filter { $0.id != "empty" }
        let summary = try await source.exportPortableBackup(to: backup)
        #expect(summary.moduleCount == 3)
        #expect(summary.noteDocumentCount == 1)
        #expect(summary.devotionalDocumentCount == 0)
        #expect(try await target.restorePortableBackup(from: backup).editableModules == 2)
        #expect(try await target.editableModules() == records)
        #expect(try await target.installedModules().isEmpty)
        #expect(try await target.verseNotes(reference: verse).map(\.content) == ["Mine"])
        #expect(try await target.personalDevotionals().isEmpty)
        #expect(try await target.verseNotes(reference: verse, moduleID: "study").first?.content == "First light")
        #expect(try await target.devotional(moduleID: "daily", id: "essay")?.content == "Hope")
        for (id, folder) in [("study", "Notes/module-study"), ("daily", "Devotionals/essay")] {
            let files = try await target.editableModuleMedia(id: id)
            #expect(files.missing.isEmpty)
            #expect(files.candidates.count == 1)
            #expect(try Data(contentsOf: target.rootURL.appendingPathComponent("Media/\(folder)/sun.png")) == Data([42]))
            let expected = try await source.editableModuleArchive(id: id)
            #expect(try await target.editableModuleArchive(id: id) == expected)
        }

        // Held modules still merge, even when the archive has no new rows.
        try await target.createEditableModule(kind: .notes, name: "Earlier", id: "empty", renamedAt: nil)
        try await target.renameEditableModule(id: "study", name: "Later")
        try await target.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Newer")
        try await target.setPersonalVerseNote(reference: verse + 1, moduleID: "study", content: "Also here")
        #expect(try await target.restorePortableBackup(from: backup).editableModules == 3)
        #expect(try await target.editableModule(id: "empty")?.name == "Empty")
        #expect(try await target.editableModule(id: "study")?.name == "Later")
        #expect(try await target.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: "study")
            .map(\.content) == ["Newer", "Also here"])
    }

    @Test(arguments: [true, false])
    func restoreKeepsDeletedModulesOut(queued: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("library"))
        let backup = root.appendingPathComponent("backup")
        try await library.createEditableModule(kind: .notes, name: "Study")
        try await library.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Old")
        try await library.createEditableModule(kind: .devotional, name: "Daily")
        try await library.savePersonalDevotional(LampDevotional(
            id: "essay", moduleID: "daily", moduleName: "Daily", title: "Today", content: "Old"
        ))
        try await library.exportPortableBackup(to: backup)
        try await library.deleteEditableModule(id: "study")
        try await library.deleteEditableModule(id: "daily")
        let paths = ["Notes/study.lamp", "Writing/daily.lamp"]
        if !queued { try LampSyncRemovedModules.forget(paths, inLibraryAt: library.rootURL) }
        let before = LampSyncRemovedModules.load(fromLibraryAt: library.rootURL)
        #expect(before.removedAt.keys.sorted() == (queued ? paths : []))
        let stamp = try await library.personalChangeStamp()
        let result = try await library.restorePortableBackup(from: backup)
        #expect(result.editableModules == 0)
        #expect(try await library.editableModules().isEmpty)
        #expect(LampSyncRemovedModules.load(fromLibraryAt: library.rootURL) == before)
        #expect(try await library.personalChangeStamp() == stamp)
    }

    @Test func restoreRecreatesOnlyModulesWithSurvivingItems() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LampLibrary(rootURL: root.appendingPathComponent("source"))
        let target = LampLibrary(rootURL: root.appendingPathComponent("target"))
        for id in ["study", "other"] {
            try await source.createEditableModule(kind: .notes, name: id)
            for v in [verse, verse + 1] {
                try await source.setPersonalVerseNote(reference: v, moduleID: id, content: "Before")
            }
            try await target.importEditableModule(from: file(source.editableModuleArchive(id: id)), forSync: true)
            try await target.deleteEditableModule(id: id)
        }
        let key = LampLibrary.noteID(moduleID: "study", reference: verse)
        let deletion = try #require(try await target.personalDeletionLedger().entry(.note, key)?.deletedAt)
        try await source.saveVerseNote(LampVerseNote(
            id: key, moduleID: "study", reference: verse, content: "After",
            lastModified: Date(timeIntervalSince1970: Double(deletion / 1_000 + 2))
        ), preserveLastModified: true)
        let backup = root.appendingPathComponent("backup")
        try await source.exportPortableBackup(to: backup)
        #expect(try await target.restorePortableBackup(from: backup).editableModules == 1)
        #expect(try await target.editableModules().map(\.id) == ["study"])
        #expect(try await target.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: "study")
            .map(\.content) == ["After"])
        #expect(LampSyncRemovedModules.load(fromLibraryAt: target.rootURL).removedAt.keys.sorted() == ["Notes/other.lamp"])
    }

    @Test func restoreAppliesDeletionsBeforeAPictureConflict() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LampLibrary(rootURL: root.appendingPathComponent("source"))
        let target = LampLibrary(rootURL: root.appendingPathComponent("target"))
        let note = try await target.setPersonalVerseNote(reference: verse, content: "Old")
        let key = try #require(note?.id)
        var ledger = try await target.personalDeletionLedger()
        let saved = try #require(ledger.entry(.note, key)?.presentSince)
        ledger.set(.init(presentSince: saved, deletedAt: saved + 1), kind: .note, key: key)
        try await source.mergePersonalDeletionLedger(ledger)
        for library in [source, target] { try picture("Notes", in: library) }
        let picture = target.rootURL.appendingPathComponent("Media/Notes/sun.png")
        try Data([99]).write(to: picture)
        let backup = root.appendingPathComponent("backup")
        try await source.exportPortableBackup(to: backup)
        await #expect(throws: CocoaError.self) { try await target.restorePortableBackup(from: backup) }
        #expect(try await target.verseNotes(reference: verse).isEmpty)
        #expect(try Data(contentsOf: picture) == Data([99]))
    }

    @Test func versionOneBackupWithoutEditableModulesStillRestores() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let target = LampLibrary(rootURL: root.appendingPathComponent("target"))
        try await target.createEditableModule(kind: .notes, name: "Study")
        try await target.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Here")
        let backup = root.appendingPathComponent("old")
        let folder = backup.appendingPathComponent("Devotionals")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"""
            {"formatVersion":1,"generatedAt":"2026-01-01T00:00:00Z","summary":{
            "moduleCount":0,"noteDocumentCount":0,"highlightDocumentCount":0,"devotionalDocumentCount":1}}
            """#.utf8).write(to: backup.appendingPathComponent("manifest.json"))
        try Data(#"""
            {"meta":{"schemaVersion":"1.1","id":"old","type":"devotional","title":"Older","tags":[],
             "keyScriptures":[],"created":1700000000,"lastModified":1700000000},
             "content":[{"type":"paragraph","content":{"text":"Yesterday"}}]}
            """#.utf8).write(to: folder.appendingPathComponent("old.json"))
        let restored = try await target.restorePortableBackup(from: backup)
        #expect(restored.devotionals == 1)
        #expect(restored.editableModules == 0)
        #expect(try await target.personalDevotional(id: "old")?.content == "Yesterday")
        #expect(try await target.verseNotes(reference: verse, moduleID: "study").map(\.content) == ["Here"])
    }

    // ModuleSyncManager.notesArchive and writingsArchive hand these stored
    // rows to core. In particular the phone writes [] for both missing lists,
    // and an old note's id need not have been minted from its verse.
    @Test func phoneFilesHaveNoRenameTime() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let notes = try file(LampPersonalNotesFile.archive(rows: [
            .init(id: "old-key", moduleID: "study", reference: verse, content: "Phone",
                  verseReferencesJSON: "[]", footnotesJSON: "[]", mediaJSON: media, lastModified: 42)
        ], moduleID: "study", name: "Z", description: "Old", author: "A", version: "1"))
        let database = root.appendingPathComponent("phone.sqlite")
        try LampZlib.decompress(Data(contentsOf: notes), to: database)
        let columns = try await DatabaseQueue(path: database.path).read { db in
            try db.columns(in: "module_meta").map(\.name)
        }
        #expect(!columns.contains("renamed_at"))
        let first = try await library.importEditableModule(from: notes)
        #expect(first.module.renamedAt == nil)
        #expect(first.module.description == "Old")
        #expect(first.importedCount == 1)
        let row = try #require(try await library.verseNotes(reference: verse, moduleID: "study").first)
        #expect(row.id == "study:1001001")
        #expect(row.mediaJSON == media)
        #expect(try await library.personalDeletionLedger().entry(.note, row.id)?.presentSince != nil)
        let renamed = try await library.renameEditableModule(id: "study", name: "A")
        #expect(try await library.importEditableModule(from: notes, forSync: true).module == renamed)

        let writings = try file(LampPersonalWritingFile.archive(rows: [
            .init(id: "w", moduleID: "talks", title: "First", tags: "hope,light", seriesID: "s",
                  seriesName: "Lent", seriesOrder: 1, contentJSON: "Prose", created: 41,
                  lastModified: 42, isReadOnly: 0, mediaJSON: media)
        ], moduleID: "talks", name: "Talks"))
        let second = try await library.importEditableModule(from: writings)
        #expect(second.module.renamedAt == nil)
        #expect(second.importedCount == 1)
        let writing = try #require(try await library.devotional(moduleID: "talks", id: "w"))
        #expect(writing.content == "Prose")
        #expect(writing.tags == ["hope", "light"])
        #expect(writing.mediaJSON == media)
        #expect(try await library.personalDeletionLedger().entry(.devotional, "w")?.presentSince != nil)
    }

    @Test func editingModuleDetailsAdvancesTheStampWithoutARename() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let original = try await library.createEditableModule(
            kind: .notes, name: "Study", description: "Old", version: "1", renamedAt: 100
        )
        let updated = try await LampLibrary.$fixedMilliseconds.withValue(50) {
            try await library.updateEditableModule(id: original.id, name: "Study", description: nil,
                                                   author: "A", version: "2")
        }
        #expect(updated.renamedAt == 101)
        #expect(updated.created == original.created)
        #expect(updated.description == nil)
        #expect(updated.author == "A")
        #expect(updated.version == "2")
        #expect(try await library.editableModule(id: original.id) == updated)
        let renamed = try await LampLibrary.$fixedMilliseconds.withValue(200) {
            try await library.renameEditableModule(id: original.id, name: "Later")
        }
        #expect(renamed.renamedAt == 200)
        #expect(renamed.author == "A")
        #expect(renamed.version == "2")
    }

    @Test func theLaterModuleDetailsWinOnBothDevices() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = LampLibrary(rootURL: root.appendingPathComponent("A"))
        let b = LampLibrary(rootURL: root.appendingPathComponent("B"))
        for device in [a, b] {
            try await device.createEditableModule(kind: .devotional, name: "Study", version: "1", renamedAt: 1)
        }
        // The earlier edit would win a byte-order tie. Exchange the two
        // original exports so each device sees the opposite arrival order.
        _ = try await LampLibrary.$fixedMilliseconds.withValue(10) {
            try await a.updateEditableModule(id: "study", name: "Z", description: "Earlier", author: "Z", version: "3")
        }
        _ = try await LampLibrary.$fixedMilliseconds.withValue(20) {
            try await b.updateEditableModule(id: "study", name: "Study", description: "Later", author: nil)
        }
        let earlier = try await a.editableModuleArchive(id: "study")
        let later = try await b.editableModuleArchive(id: "study")
        try await a.importEditableModule(from: file(later), forSync: true)
        try await b.importEditableModule(from: file(earlier), forSync: true)
        for device in [a, b] {
            let record = try #require(try await device.editableModule(id: "study"))
            #expect(record.renamedAt == 20)
            #expect(record.name == "Study")
            #expect(record.description == "Later")
            #expect(record.author == nil)
            #expect(record.version == "1")
        }
    }

    @Test func recordJoinTakesOneWholeRecordByBytes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = LampLibrary(rootURL: root.appendingPathComponent("a"))
        let b = LampLibrary(rootURL: root.appendingPathComponent("b"))
        for time: Int64? in [nil, 0, 8] {
            let id = "study-\(time ?? 10)"
            try await a.createEditableModule(kind: .notes, name: "Cafe\u{301}", author: "Z", id: id, renamedAt: time)
            try await b.createEditableModule(kind: .notes, name: "Café", id: id, renamedAt: time)
            let expected = try await b.editableModuleArchive(id: id)
            let incoming = try file(expected)
            let joined = try await a.importEditableModule(from: incoming, forSync: true).module
            #expect(joined.name.utf8.elementsEqual("Café".utf8))
            #expect(joined.author == nil)
            #expect(try await a.editableModuleArchive(id: id) == expected)
        }
        typealias Rules = LampSyncEditableModules
        let old = Rules.ModuleRecord(name: "Z", renamedAt: 0)
        let new = Rules.ModuleRecord(name: "A", renamedAt: 1)
        let undated = Rules.ModuleRecord(name: "ZZ", renamedAt: nil)
        #expect(Rules.joinRecord(old, new) == new)
        #expect(Rules.joinRecord(undated, old) == old)
        #expect(Rules.joinRecord(old, undated) == old)
        #expect(Rules.stampRecord(now: 1, held: .max) == nil)
    }

    @Test func notesMergeInTheirModuleAndHandImportRollsBackOnConflict() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = LampLibrary(rootURL: root.appendingPathComponent("a"))
        let b = LampLibrary(rootURL: root.appendingPathComponent("b"))
        try await a.createEditableModule(kind: .notes, name: "After", id: "study", renamedAt: 2)
        let before = try await b.createEditableModule(kind: .notes, name: "Before", id: "study", renamedAt: 1)
        try await b.setPersonalVerseNote(reference: verse, content: "Mine")
        for (index, time) in [201, 199, 200, 200].enumerated() {
            let v = verse + index
            for (library, text, second) in [(a, "Other", time), (b, "Here", 200)] {
                try await library.saveVerseNote(LampVerseNote(
                    id: "study:\(v)", moduleID: "study", reference: v, content: text,
                    lastModified: Date(timeIntervalSince1970: Double(second))
                ), preserveLastModified: true)
            }
        }
        try await b.deleteVerseNote(id: "study:1001003")
        let url = try file(try await a.editableModuleArchive(id: "study"))
        await #expect(throws: LampLibraryError.importConflict("Your note on Genesis 1:4")) {
            try await b.importEditableModule(from: url)
        }
        #expect(try await b.editableModule(id: "study") == before)
        #expect(try await b.verseNotes(reference: verse, moduleID: "study").first?.content == "Here")
        let result = try await b.importEditableModule(from: url, forSync: true)
        #expect(result.module.name == "After")
        #expect(result.importedCount == 1)
        #expect(result.skippedCount == 3)
        let rows = try await b.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: "study")
        #expect(rows.map(\.content) == ["Other", "Here", "Here"])
        #expect(rows.map(\.reference) == [verse, verse + 1, verse + 3])
        #expect(try await b.verseNotes(reference: verse).map(\.content) == ["Mine"])
        #expect(try await b.pendingSyncConflicts().map(\.itemKey) == ["study:1001004"])
        let key = "note:study:1001004"
        try await b.discardSyncConflict(id: key)
        let handIn = try await b.setAsideSyncConflicts(from: url)
        #expect(handIn.setAside == ["study:1001002", "study:1001004"])
        #expect(handIn.notHeld == ["study:1001003"])
        _ = try await b.resolveSyncConflict(id: key, keeping: .otherDevice)
        #expect(try await b.verseNotes(reference: verse + 3, moduleID: "study").first?.content == "Other")
    }

    @Test(arguments: [false, true])
    func writingSkipAndConflictStayInTheirModules(sync: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.createEditableModule(kind: .devotional, name: "Talks", id: "talks")
        for (id, owner) in [("a", LampPersonalModule.writing.id), ("c", "talks")] {
            try await library.savePersonalDevotional(LampDevotional(
                id: id, moduleID: owner, moduleName: "Held", title: "Here", content: "Here", lastModified: moment
            ), preserveLastModified: true)
        }
        let url = try file(LampPersonalWritingFile.archive(rows: (sync ? ["a", "b", "c"] : ["a", "b"]).map {
            .init(id: $0, moduleID: "talks", title: "Title \($0)", contentJSON: "Other",
                  created: 1, lastModified: 1_700_000_000)
        }, moduleID: "talks", name: "Talks"))
        let result = try await library.importEditableModule(from: url, forSync: sync)
        #expect(result.skippedIDs == ["a"])
        #expect(result.skipped.map(\.title) == ["Title a"])
        #expect(result.importedCount == 1)
        #expect(try await library.personalDevotional(id: "a")?.content == "Here")
        #expect(try await library.devotional(moduleID: "talks", id: "b")?.content == "Other")
        guard sync else { return }
        #expect(try await library.pendingSyncConflicts().map(\.id) == ["devotional:c"])
        try await library.discardSyncConflict(id: "devotional:c")
        let handIn = try await library.setAsideSyncConflicts(from: url)
        #expect(handIn.skippedIDs == ["a"])
        #expect(handIn.setAside == ["c"])
        _ = try await library.resolveSyncConflict(id: "devotional:c", keeping: .otherDevice)
        #expect(try await library.devotional(moduleID: "talks", id: "c")?.content == "Other")
        #expect(try await library.personalDevotional(id: "c") == nil)
    }

    @Test func legacyPhoneFileWithoutFormatOrEditability() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let bytes = try LampPersonalFile.archive(kind: .notes, moduleID: "study", schema: """
            DROP TABLE module_format;
            CREATE TABLE module_meta (id TEXT PRIMARY KEY, name TEXT);
            CREATE TABLE note_entries (
                id TEXT PRIMARY KEY, module_id TEXT, verse_id INTEGER, book INTEGER, chapter INTEGER,
                verse INTEGER, content TEXT, last_modified INTEGER
            );
            """) { db in
                try db.execute(sql: """
                    INSERT INTO module_meta VALUES ('study','Old');
                    INSERT INTO note_entries VALUES ('n','study',1001001,1,1,1,'Copy',20);
                    """)
            }
        let url = try file(bytes)
        let result = try await library.importEditableModule(from: url, forSync: true)
        #expect(result.module.renamedAt == nil)
        #expect(result.module.name == "Old")
        #expect(result.importedCount == 1)
        try await library.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Here")
        #expect(try await library.setAsideSyncConflicts(from: url).setAside == ["study:1001001"])
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func missingVersionUsesPhoneDefault(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = LampLibrary(rootURL: root.appendingPathComponent("a"))
        let b = LampLibrary(rootURL: root.appendingPathComponent("b"))
        try await a.createEditableModule(kind: kind, name: "Study", id: "study", renamedAt: nil)
        try await b.createEditableModule(kind: kind, name: "Study", version: LampModuleCompiler.formatVersion,
                                         id: "study", renamedAt: nil)
        let expected = try await b.editableModuleArchive(id: "study")
        #expect(try await a.editableModuleArchive(id: "study") == expected)
    }

    @Test(arguments: [Int64(-1), Int64.max, 0, Int64.max - 1])
    func importedRenameNeedsAValidSuccessor(time: Int64) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LampLibrary(rootURL: root.appendingPathComponent("source"))
        let library = LampLibrary(rootURL: root.appendingPathComponent("target"))
        try await source.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: time)
        let url = try file(try await source.editableModuleArchive(id: "study"))
        let result = try await library.importEditableModule(from: url)
        let expected: Int64? = time == -1 || time == Int64.max ? nil : time
        #expect(result.module.renamedAt == expected)
        try await library.renameEditableModule(id: "study", name: "Later")
    }

    @Test(arguments: ["writing", "devotionals"])
    func legacyWritingCollectionCanSetAsideWhatItImports(id: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let url = try file(LampPersonalWritingFile.archive(rows: [
            .init(id: "one", moduleID: LampPersonalModule.writing.id, title: "First", contentJSON: "Other", created: 1)
        ], moduleID: id))
        let imported = try await library.importPersonalDevotional(from: url)
        #expect(imported.map(\.id) == ["one"])
        try await library.savePersonalDevotional(LampDevotional(
            id: "one", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "First", content: "Here"
        ))
        #expect(try await library.setAsideSyncConflicts(from: url).setAside == ["one"])
    }

    @Test(arguments: [false, true])
    func foreignRowsAndLegacyKeysCannotCrossModules(sync: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let url = try file(LampPersonalWritingFile.archive(rows: [
            .init(id: "one", moduleID: "different", title: "Foreign", contentJSON: "Other", created: 1)
        ], moduleID: "talks"))
        await #expect(throws: LampPortableModuleInspector.InspectionError.foreignRows("devotional_entries")) {
            try await library.importEditableModule(from: url, forSync: true)
        }
        await #expect(throws: LampPortableModuleInspector.InspectionError.foreignRows("devotional_entries")) {
            try await library.setAsideSyncConflicts(from: url)
        }
        let key = "study:1001001"
        try await library.plantVerseNote(LampVerseNote(id: key, reference: verse, content: "Legacy"))
        let incoming = LampVerseNote(id: key, moduleID: "study", reference: verse, title: "First", content: "Other",
                                     lastModified: Date(timeIntervalSince1970: 4_000_000_000))
        let next = LampVerseNote(id: "study:1001002", moduleID: "study", reference: verse + 1, content: "Next")
        try LampPersonalNotesFile.archive([incoming, next], moduleID: "study").write(to: url)
        let result = try await library.importEditableModule(from: url, forSync: sync)
        #expect(result.importedCount == 1)
        #expect(result.skippedCount == 1)
        #expect(result.skippedIDs == [key])
        #expect(result.skipped.first?.title == "First")
        #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Legacy"])
        #expect(try await library.verseNotes(reference: verse, moduleID: "study").isEmpty)
        #expect(try await library.verseNotes(reference: verse + 1, moduleID: "study").map(\.content) == ["Next"])
        #expect(try await library.setAsideSyncConflicts(from: url).skippedIDs == [key])
        #expect(try await library.pendingSyncConflicts().isEmpty)
    }

    @Test func refusesReadOnlyAndRepeatedVerses() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let bytes = try LampPersonalFile.archive(
            kind: .notes, moduleID: "study", schema: LampPersonalFile.metaSchema + LampPersonalNotesFile.schema
        ) { db in
            try db.execute(sql: "INSERT INTO module_meta(id,name,is_editable) VALUES ('study','Study',0)")
        }
        let url = try file(bytes)
        for sync in [false, true] {
            await #expect(throws: LampLibraryError.invalidPersonalContent("This module is read-only.")) {
                try await library.importEditableModule(from: url, forSync: sync)
            }
        }
        let copies = ["first", "second"].map { LampVerseNote(id: $0, reference: verse, content: $0) }
        try LampPersonalNotesFile.archive(copies, moduleID: "study").write(to: url)
        await #expect(throws: LampLibraryError.invalidPersonalContent("A module with two notes on one verse is read-only.")) {
            try await library.importEditableModule(from: url)
        }
        #expect(try await library.editableModules().isEmpty)
    }
}
