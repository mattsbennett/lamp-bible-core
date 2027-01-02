#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import GRDB
@_spi(Testing) @testable import LampCore
import LampModuleKit
import Testing

struct LampEditableModuleTests {
    private let verse = 1_001_001
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var library: LampLibrary { LampLibrary(rootURL: root) }

    private func database() throws -> DatabaseQueue {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
    }

    private func translation(id: String = "text") throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("\(id).lamp")
        _ = try LampModuleCompiler().compile(data: Data(#"""
            {"meta":{"schemaVersion":"1.0","id":"\#(id)","type":"translation","name":"Text",
                     "abbreviation":"T","language":"en"},
             "books":[{"id":"Gen","name":"Genesis","number":1,"testament":"OT","chapters":[
               {"chapter":1,"verses":[{"v":1,"ref":1001001,"content":{"text":"In the beginning"}}]}]}]}
            """#.utf8), sourceFilename: "\(id).json", destinationURL: url)
        return url
    }

    @Test func oldDatabaseKeepsItsNotes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = try database()
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE personal_notes (
                    id TEXT PRIMARY KEY, module_id TEXT NOT NULL, verse_id INTEGER NOT NULL,
                    book INTEGER NOT NULL, chapter INTEGER NOT NULL, verse INTEGER NOT NULL,
                    title TEXT, content TEXT NOT NULL, verse_refs_json TEXT, last_modified INTEGER NOT NULL
                );
                INSERT INTO personal_notes VALUES ('legacy','personal-notes',1001001,1,1,1,NULL,'Kept',NULL,42);
                """)
        }
        let library = self.library
        #expect(try await library.editableModules().isEmpty)
        #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Kept"])
        #expect(try await queue.read { try $0.indexes(on: "personal_notes").contains { $0.columns == ["module_id"] } })
    }

    @Test func mintedIDsAreSharedAcrossKinds() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let first = try await library.createEditableModule(
            kind: .notes, name: "My Study!", description: "Read", author: "A", version: "1", renamedAt: nil
        )
        #expect(first.id == "my-study")
        #expect(first.renamedAt == nil)
        #expect(try await library.createEditableModule(kind: .devotional, name: "My Study").id == "my-study-2")
        #expect(try await library.createEditableModule(kind: .notes, name: "My Study").id == "my-study-3")
        #expect(try await library.createEditableModule(kind: .notes, name: "書").id == "notes-module")
        #expect(try await library.createEditableModule(kind: .devotional, name: "書").id == "writing-module")
        #expect(try await library.editableModule(id: first.id) == first)
        #expect(try await library.editableModules(kind: .devotional).map(\.id) == ["my-study-2", "writing-module"])
    }

    @Test func creationReservesNamesAcrossCase() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        for id in ["Notes", "Writing", "Devotionals", "Bible-Notes"] + LampPersonalModule.allCases.map({ $0.id.uppercased() }) {
            await #expect(throws: LampLibraryError.reservedModuleIdentifier(id)) {
                try await library.createEditableModule(kind: .notes, name: "Rejected", id: id)
            }
        }
    }

    @Test func reservedUnsafeAndTakenIDsThrow() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        _ = try await library.install(from: translation())
        try await library.createEditableModule(kind: .devotional, name: "Taken")
        for id in LampPersonalModule.allCases.map(\.id) + [
            "notes", "writing", "devotionals", "bible-notes", "a+b", ".hidden", ""
        ] {
            await #expect(throws: (any Error).self, "ID \(id)") {
                try await library.createEditableModule(kind: .notes, name: "Rejected", id: id)
            }
        }
        for id in ["text", "taken"] {
            await #expect(throws: LampLibraryError.reservedModuleIdentifier(id)) {
                try await library.createEditableModule(kind: .notes, name: "Rejected", id: id)
            }
        }
        // Swift equates the Kelvin sign with K. SQLite must find the saved key byte for byte.
        try await library.createEditableModule(kind: .notes, name: "Study", id: "K")
        await #expect(throws: LampLibraryError.self) {
            try await library.saveVerseNote(LampVerseNote(
                id: "\u{212A}:1001001", moduleID: "K", reference: verse, content: "Invisible"
            ))
        }
        for id in ["missing", "taken"] {
            await #expect(throws: LampLibraryError.self) {
                try await library.saveVerseNote(LampVerseNote(
                    id: "\(id):1001001", moduleID: id, reference: verse, content: "Rejected"
                ))
            }
        }
    }

    private func studyNotes() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("Study.lamp")
        _ = try LampModuleCompiler().compile(data: Data(#"""
            {"meta":{"schemaVersion":"1.1","id":"Study","type":"notes","name":"Study Notes"},
             "book":"Gen","bookNumber":1,"chapters":[{"chapter":1,"verses":[
               {"sv":1001001,"commentary":{"text":"Beginning"}}]}]}
            """#.utf8), sourceFilename: "Study.json", destinationURL: url)
        return url
    }

    @Test func installedPicturesSurviveACaseOnlyCollision() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        _ = try await library.install(from: studyNotes())
        let folder = root.appendingPathComponent("Media/Notes/module-Study")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let picture = folder.appendingPathComponent("held.png")
        try Data([1]).write(to: picture)
        let minted = try await library.createEditableModule(kind: .notes, name: "Study")
        #expect(minted.id == "study-2")
        try await library.setPersonalVerseNote(reference: verse, moduleID: minted.id, content: "Mine")
        try await library.setPersonalVerseNote(reference: verse, moduleID: minted.id, content: "")
        try await library.deleteEditableModule(id: minted.id)
        await #expect(throws: LampLibraryError.reservedModuleIdentifier("study")) {
            try await library.createEditableModule(kind: .notes, name: "Study", id: "study")
        }
        #expect(try Data(contentsOf: picture) == Data([1]))
    }

    @Test func editableIDReservesItsFolderAcrossCase() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .notes, name: "Study", id: "study")
        await #expect(throws: LampLibraryError.reservedModuleIdentifier("STUDY")) {
            try await library.createEditableModule(kind: .devotional, name: "STUDY", id: "STUDY")
        }
        await #expect(throws: LampLibraryError.reservedModuleIdentifier("Study")) {
            try await library.install(from: studyNotes())
        }
        #expect(try await library.installedModules().isEmpty)
    }

    @Test(arguments: ["study", "Study"])
    func mintingSkipsAnExistingPictureFolder(folderID: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Media/Notes/module-\(folderID)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let picture = folder.appendingPathComponent("old.png")
        try Data([1]).write(to: picture)
        let candidate = root.appendingPathComponent("Media/Notes/module-study")
        let expectedID = FileManager.default.fileExists(atPath: candidate.path) ? "study-2" : "study"
        #expect(try await library.createEditableModule(kind: .notes, name: "Study").id == expectedID)
        #expect(try Data(contentsOf: picture) == Data([1]))
    }

    @Test func explicitIDKeepsPicturesPlacedBeforeConversion() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Media/Notes/module-study")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let picture = folder.appendingPathComponent("held.png")
        try Data([1]).write(to: picture)
        try await library.createEditableModule(kind: .notes, name: "Study", id: "study")
        #expect(try Data(contentsOf: picture) == Data([1]))
    }

    @Test(arguments: ["Databases", "Modules"])
    func anInstallMissingFromTheCatalogReservesItsID(directory: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let key = SHA256.hash(data: Data("study".utf8)).map { String(format: "%02x", $0) }.joined()
        let location = root.appendingPathComponent(directory)
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
        let file = location.appendingPathComponent(key).appendingPathExtension(directory == "Databases" ? "sqlite" : "lamp")
        try Data("damaged".utf8).write(to: file)
        #expect(try await library.installedModules().isEmpty)
        #expect(try await library.createEditableModule(kind: .notes, name: "Study").id == "study-2")
        await #expect(throws: LampLibraryError.reservedModuleIdentifier("study")) {
            try await library.createEditableModule(kind: .notes, name: "Study", id: "study")
        }
    }

    @Test func explicitIDsFitThePictureFolderExactly() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let fits = String(repeating: "é", count: 124)
        #expect(try await library.createEditableModule(kind: .notes, name: "Fits", id: fits).id == fits)
        let over = fits + "a"
        await #expect(throws: LampLibraryError.unsafeModuleIdentifier(over)) {
            try await library.createEditableModule(kind: .notes, name: "Too long", id: over)
        }
    }

    @Test func replacingAnUndatedModuleBetweenPollsChangesTheStamp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .notes, name: "Old", renamedAt: nil)
        try await database().write { db in
            try db.execute(sql: "UPDATE editable_modules SET created = 1")
        }
        let before = try await library.personalChangeStamp()
        try await library.deleteEditableModule(id: "old")
        try await library.createEditableModule(kind: .notes, name: "New", renamedAt: nil)
        #expect(try await library.personalChangeStamp() != before)
    }

    @Test func sameSecondUndatedReplacementChangesTheStamp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let old = try await library.createEditableModule(kind: .notes, name: "Old", renamedAt: nil)
        let before = try await library.personalChangeStamp()
        try await library.deleteEditableModule(id: old.id)
        let new = try await library.createEditableModule(kind: .notes, name: "New", renamedAt: nil)
        // Keep the two creation seconds equal even across a clock tick.
        if new.created != old.created {
            try await database().write { db in
                try db.execute(sql: "UPDATE editable_modules SET created = ?", arguments: [old.created])
            }
        }
        #expect(try await library.personalChangeStamp() != before)
    }

    @Test func rewritingAnUnchangedNoteDoesNotChangeTheStamp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.setPersonalVerseNote(reference: verse, content: "Mine")
        let before = try await library.personalChangeStamp()
        try await database().write { db in
            try db.execute(sql: "UPDATE personal_notes SET content = content")
        }
        #expect(try await library.personalChangeStamp() == before)
    }

    @Test func renameBelowAnotherModulesMaximumChangesTheStamp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .notes, name: "Ahead", renamedAt: 4_000_000_000_000)
        try await library.createEditableModule(kind: .notes, name: "Study", renamedAt: 3_000_000_000_000)
        let before = try await library.personalChangeStamp()
        try await library.renameEditableModule(id: "study", name: "Reading")
        #expect(try await library.personalChangeStamp() != before)
    }

    @Test func writingIsReservedOnlyForCreation() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        await #expect(throws: LampLibraryError.reservedModuleIdentifier("writing")) {
            try await library.createEditableModule(kind: .notes, name: "Rejected", id: "writing")
        }
        #expect(try await library.install(from: translation(id: "writing")).id == "writing")
    }

    @Test func longNamesLeaveRoomForFilenamesAndSuffixes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let name = String(repeating: "a", count: 300)
        let first = try await library.createEditableModule(kind: .notes, name: name)
        let second = try await library.createEditableModule(kind: .devotional, name: name)
        #expect(first.id == String(name.prefix(200)))
        #expect(second.id == first.id + "-2")
        #expect("module-\(first.id)".utf8.count <= 255)
        #expect("\(second.id).lamp".utf8.count <= 255)
        let explicit = String(repeating: "é", count: 150)
        await #expect(throws: LampLibraryError.unsafeModuleIdentifier(explicit)) {
            try await library.createEditableModule(kind: .notes, name: "Rejected", id: explicit)
        }
    }

    @Test func emptyUndatedModuleChangesTheStampOnArrivalAndRemoval() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let before = try await library.personalChangeStamp()
        try await library.createEditableModule(kind: .notes, name: "Study", renamedAt: nil)
        let created = try await library.personalChangeStamp()
        #expect(created != before)
        try await library.deleteEditableModule(id: "study")
        #expect(try await library.personalChangeStamp() != created)
    }

    @Test func recreatedModuleDoesNotInheritPictures() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        let folder = root.appendingPathComponent("Media/Notes/module-study")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("old.png"))
        try await library.deleteEditableModule(id: "study")
        #expect(try await library.createEditableModule(kind: .notes, name: "Study").id == "study")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func searchDatabasesRefreshNotesBeforeAnOffActorRead() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        _ = try await library.searchDatabases(of: .notes)
        try await library.setPersonalVerseNote(reference: verse + 1, content: "Mustard seed")
        let files = try await library.searchDatabases(of: .notes, including: ["personal-notes"])
        #expect(files.flatMap { $0.modules.map(\.id) } == ["personal-notes"])
        let query = LampSearchQuery("Mustard")
        var hits: [LampModuleSearchResult] = []
        for file in files {
            guard let queue = try LampLibrary.openSearchDatabase(at: file.url) else { continue }
            defer { try? queue.close() }
            hits += try await queue.read { db in
                #expect(db.configuration.readonly)
                #expect(try Int.fetchOne(db, sql: "PRAGMA busy_timeout") == 5000)
                let found = try LampModuleSearch.notes(
                    in: db, modules: file.modules, query: query, limit: 10, snippets: false
                )
                return try LampModuleSearch.noteSnippets(for: found, in: db, query: query)
            }
        }
        #expect(hits.map(\.moduleID) == ["personal-notes"])
        #expect(hits.first?.snippet.contains("Mustard") == true)
    }

    @Test func searchDatabasesLeaveIndexColdForEmptySelection() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        #expect(try await library.searchDatabases(of: .notes, including: []).isEmpty)
        #expect(await library.personalIndexQueues.isEmpty)
        let file = try #require(try await library.searchDatabases(of: .notes).first)
        #expect(await library.personalIndexQueues[file.url.path] != nil)
    }

    @Test func searchDatabasesSkipShadowedWritingAndMissingInstall() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("booklet.lamp")
        try LampPersonalWritingFile.archive([writing("one")], moduleID: "booklet", name: "Booklet").write(to: file)
        _ = try await library.install(from: file)
        let listed = try #require(try await library.searchDatabases(of: .devotional, including: ["booklet"]).first)
        let bytes = try Data(contentsOf: listed.url)
        try await library.makeInstalledModulesEditable()
        #expect(try LampLibrary.openSearchDatabase(at: listed.url) == nil)
        try bytes.write(to: listed.url)
        #expect(try await library.installedModules().contains { $0.id == "booklet" })
        let files = try await library.searchDatabases(of: .devotional, including: ["booklet"])
        #expect(files.flatMap { $0.modules.map(\.id) } == ["booklet"])
        #expect(!files.contains { $0.url == listed.url })
    }

    @Test func searchDatabasesSkipOnlyShadowedNotesArchives() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func install(_ id: String) async throws -> URL {
            let file = root.appendingPathComponent("\(id).lamp")
            let note = LampVerseNote(id: "\(id):1001001", reference: verse, content: "Seed")
            try LampPersonalNotesFile.archive([note], moduleID: id, name: id).write(to: file)
            _ = try await library.install(from: file)
            return try #require(library.installedDatabaseURL(moduleID: id))
        }
        let study = try await install("study")
        let bytes = try Data(contentsOf: study)
        try await library.makeInstalledModulesEditable()
        // Recreate the install left by an interruption after conversion.
        try bytes.write(to: study)
        let other = try await install("other")
        #expect(try await library.installedModules().contains { $0.id == "study" })
        let files = try await library.searchDatabases(of: .notes, including: ["study", "other"])
        #expect(files.flatMap { $0.modules.map(\.id) }.sorted() == ["other", "study"])
        #expect(!files.contains { $0.url == study })
        #expect(files.contains { $0.url == other })
    }

    @Test func searchesKeepNotesInTheirOwnModules() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        try await library.plantVerseNote(LampVerseNote(id: "legacy", reference: verse + 1, content: "Earlier"))
        let agent = LampAgentLibrary(library: library, policy: .init(includesPersonalContent: true))
        let hits = try await library.searchModules(query: "Study", kinds: [.notes], moduleIDs: ["study"])
        #expect(hits.map(\.moduleID) == ["study"])
        #expect(hits.map(\.moduleName) == ["Study"])
        #expect(hits.first?.snippet.contains("Study") == true)
        #expect(try await library.searchModules(query: "Study", moduleIDs: ["personal-notes"]).isEmpty)
        #expect(try await library.searchModules(query: "Mine", moduleIDs: ["study"]).isEmpty)
        for (query, count) in [("Study", 1), ("Mine", 1), ("Earlier", 1)] {
            #expect(try await library.searchModules(query: query, kinds: [.notes]).count == count)
            #expect(try await agent.searchLibrary(query: query, kinds: [.notes]).count == count)
        }
    }

    @Test func installingAnEditableIDLeavesTheLibraryAlone() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let url = try translation()
        let module = try await library.createEditableModule(kind: .notes, name: "Text")
        let note = try await library.setPersonalVerseNote(reference: verse, moduleID: "text", content: "Held")
        let before = try await library.installedModules()
        await #expect(throws: LampLibraryError.self) { try await library.installReporting(from: url) }
        #expect(try await library.installedModules() == before)
        #expect(try await library.editableModules() == [module])
        #expect(try await library.verseNotes(reference: verse, moduleID: "text").first == note)
    }

    @Test(arguments: ["text", "Text"])
    func restoreReportsInstallsHeldEditable(id: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LampLibrary(rootURL: root.appendingPathComponent("source"))
        let target = LampLibrary(rootURL: root.appendingPathComponent("target"))
        let backup = root.appendingPathComponent("backup")
        try await source.install(from: translation(id: id))
        try await source.install(from: translation(id: "other"))
        try await source.setPersonalVerseNote(reference: verse, content: "From backup")
        try await source.exportPortableBackup(to: backup)

        let held = try await target.createEditableModule(kind: .notes, name: "Text")
        try await target.setPersonalVerseNote(reference: verse, moduleID: held.id, content: "Local")
        let result = try await target.restorePortableBackup(from: backup)
        #expect(result.skippedInstalls == [.heldByEditableModule(id: id)])
        #expect(try await target.editableModules() == [held])
        #expect(try await target.verseNotes(reference: verse, moduleID: held.id).map(\.content) == ["Local"])
        #expect(try await target.installedModules().map(\.id) == ["other"])
        #expect(try await target.verseNotes(reference: verse).map(\.content) == ["From backup"])
    }

    @Test(arguments: ["installed", "case twin", "other kind"])
    func restoreReportsReservedEditableModules(holder: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LampLibrary(rootURL: root.appendingPathComponent("source"))
        let target = LampLibrary(rootURL: root.appendingPathComponent("target"))
        let backup = root.appendingPathComponent("backup")
        try await source.createEditableModule(kind: .notes, name: "Study")
        try await source.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Incoming")
        if holder == "installed" {
            try await target.install(from: translation(id: "study"))
        } else {
            let twin = holder == "case twin"
            try await target.createEditableModule(kind: twin ? .notes : .devotional, name: "Local",
                                                  id: twin ? "Study" : "study")
        }
        let held = try await target.editableModules()
        let note = try await target.setPersonalVerseNote(reference: verse, content: "Old")
        let key = try #require(note?.id)
        var ledger = try await target.personalDeletionLedger()
        let saved = try #require(ledger.entry(.note, key)?.presentSince)
        ledger.recordDeletion(.note, key, at: saved + 1)
        try await source.mergePersonalDeletionLedger(ledger)
        let folder = source.rootURL.appendingPathComponent("Media/Notes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([42]).write(to: folder.appendingPathComponent("sun.png"))
        try await source.exportPortableBackup(to: backup)

        let result = try await target.restorePortableBackup(from: backup)
        #expect(result.skippedEditableModuleIDs == ["study"])
        #expect(result.editableModules == 0)
        #expect(try await target.editableModules() == held)
        #expect(try await target.installedModules().map(\.id) == (holder == "installed" ? ["study"] : []))
        #expect(try await target.verseNotes(reference: verse).isEmpty)
        #expect(try Data(contentsOf: target.rootURL.appendingPathComponent("Media/Notes/sun.png")) == Data([42]))
    }

    @Test func reusingABackupFolderPreservesItsFiles() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LampLibrary(rootURL: root.appendingPathComponent("source"))
        let backup = root.appendingPathComponent("backup")
        try await source.install(from: translation())
        try await source.exportPortableBackup(to: backup)
        try await source.remove(moduleID: "text")
        try await source.createEditableModule(kind: .notes, name: "Text")
        try await source.setPersonalVerseNote(reference: verse, moduleID: "text", content: "New")
        await #expect(throws: LampLibraryError.backupDestinationInUse) {
            try await source.exportPortableBackup(to: backup)
        }
        let target = LampLibrary(rootURL: root.appendingPathComponent("target"))
        try await target.restorePortableBackup(from: backup)
        #expect(try await target.installedModules().map(\.id) == ["text"])
        #expect(try await target.editableModules().isEmpty)
    }

    @Test(arguments: ["Modules", "EditableModules", "Media"])
    func backupProtectsUnrelatedFiles(folder: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let backup = root.appendingPathComponent("backup")
        let directory = backup.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("unrelated.lamp")
        try Data([42]).write(to: file)
        await #expect(throws: LampLibraryError.backupDestinationInUse) {
            try await library.exportPortableBackup(to: backup)
        }
        #expect(try Data(contentsOf: file) == Data([42]))
        #expect(!FileManager.default.fileExists(atPath: backup.appendingPathComponent("manifest.json").path))
    }

    private func studyAndMine(_ library: LampLibrary) async throws {
        try await library.createEditableModule(kind: .notes, name: "Study")
        try await library.setPersonalVerseNote(reference: verse, content: "Mine", mediaJSON: #"[{"id":"mine"}]"#)
        try await library.setPersonalVerseNote(
            reference: verse, moduleID: "study", content: "Study", mediaJSON: #"[{"id":"study"}]"#
        )
    }

    @Test func aModuleNeverFoldsBackIntoMyNotes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        let control = LampLibrary(rootURL: root.appendingPathComponent("control"))
        let mine = try #require(try await library.verseNotes(reference: verse).first { $0.id == "personal-notes:1001001" })
        try await control.saveVerseNote(mine, preserveLastModified: true)
        try await database().write { db in
            try db.execute(sql: """
                INSERT INTO personal_notes (id,module_id,verse_id,book,chapter,verse,content,last_modified)
                VALUES ('orphan','study',1001001,1,1,1,'Old',1)
                """)
        }
        for (id, content) in [("personal-notes", "Mine"), ("study", "Study")] {
            let rows = try await library.verseNotes(reference: verse, moduleID: id)
            #expect(rows.map(\.content) == [content])
            #expect(rows.map(\.id) == ["\(id):1001001"])
            #expect(try await library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: id) == rows)
        }
        #expect(try await library.verseNotes(bookNumber: 1, chapterNumber: 1) == [mine])
        let bytes = try await control.personalArchive(.notes, moduleID: "notes")
        let document = try await control.personalNotesDocument(bookNumber: 1)
        let media = try await control.personalNotesWithMedia()
        #expect(media == [mine])
        #expect(try await library.personalArchive(.notes, moduleID: "notes") == bytes)
        #expect(try await library.personalNotesDocument(bookNumber: 1) == document)
        #expect(try await library.personalNotesWithMedia() == media)
        #expect(try await library.searchModules(query: "Old", moduleIDs: ["study"]).isEmpty)
        for format in [LampModuleExportFormat.lamp, .markdown] {
            let actual = root.appendingPathComponent("actual")
            let expected = root.appendingPathComponent("expected")
            try await library.exportPersonalModule(.notes, format: format, to: actual)
            try await control.exportPersonalModule(.notes, format: format, to: expected)
            #expect(try Data(contentsOf: actual) == Data(contentsOf: expected))
        }
    }

    @Test func savingReplacesOnlyThatModulesNote() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        try await library.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Edited")
        let rows = try await library.verseNotes(reference: verse, moduleID: "study")
        #expect(rows.map(\.content) == ["Edited"])
        #expect(rows.first?.mediaJSON == #"[{"id":"study"}]"#)
        #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Mine"])
    }

    @Test func deletingOneNoteRecordsItsOwnKey() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        let folder = root.appendingPathComponent("Media/Notes/module-study")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mine = root.appendingPathComponent("Media/Notes/1001001")
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        try await library.setPersonalVerseNote(reference: verse, moduleID: "study", content: "")
        #expect(FileManager.default.fileExists(atPath: mine.path))
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.entry(.note, "study:1001001")?.deletedAt != nil)
        #expect(ledger.entry(.note, "personal-notes:1001001")?.deletedAt == nil)
        #expect(try await library.verseNotes(reference: verse, moduleID: "study").isEmpty)
        #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Mine"])
        #expect(FileManager.default.fileExists(atPath: folder.path), "the module's pictures go with the module")

        // A legacy My Notes ID can look like an editable note's key.
        let legacy = LampVerseNote(id: "study:1001002", reference: verse + 1, content: "Legacy")
        try await library.plantVerseNote(legacy)
        await #expect(throws: LampLibraryError.self) {
            try await library.setPersonalVerseNote(reference: verse + 1, moduleID: "study", content: "")
        }
        #expect(try await library.verseNotes(reference: verse + 1).map(\.content) == ["Legacy"])
    }

    /// Notes share one table keyed by ID, and a legacy My Notes ID can be
    /// spelled like another module's key.
    @Test func aNoteNeverReplacesAnotherModulesNote() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        let refusal = LampLibraryError.invalidPersonalContent("This note belongs to another module.")

        await #expect(throws: refusal) {
            try await library.plantVerseNote(LampVerseNote(id: "study:1001001", reference: verse, content: "Over"))
        }
        #expect(try await library.verseNotes(reference: verse, moduleID: "study").map(\.content) == ["Study"])

        try await library.plantVerseNote(LampVerseNote(id: "study:1001002", reference: verse + 1, content: "Legacy"))
        for keepsTime in [false, true] {
            await #expect(throws: refusal) {
                try await library.saveVerseNote(
                    LampVerseNote(id: "study:1001002", moduleID: "study", reference: verse + 1, content: "Over"),
                    preserveLastModified: keepsTime
                )
            }
        }
        #expect(try await library.verseNotes(reference: verse + 1).map(\.content) == ["Legacy"])
        #expect(try await library.verseNotes(reference: verse + 1, moduleID: "study").isEmpty)
    }

    @Test func anEarlyClockStillAdvancesTheRename() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let ahead: Int64 = 4_000_000_000_000
        try await library.createEditableModule(kind: .notes, name: "Study", renamedAt: ahead)
        try await library.renameEditableModule(id: "study", name: "Renamed")
        let stored = try #require(try await library.editableModule(id: "study"))
        #expect(stored.name == "Renamed")
        #expect(stored.renamedAt == ahead + 1)
    }

    @Test func createAndRenameChangeTheStamp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        for (kind, item) in [(LampModuleKind.notes, LampPersonalItemKind.note), (.devotional, .devotional)] {
            let before = try await library.personalChangeStamp()
            let revision = try await library.personalTableRevision(item)
            let module = try await library.createEditableModule(kind: kind, name: "Study")
            let created = try await library.personalChangeStamp()
            #expect(created != before)
            #expect(try await library.personalTableRevision(item) == revision + 1)
            try await library.renameEditableModule(id: module.id, name: "Reading")
            #expect(try await library.personalChangeStamp() != created)
            #expect(try await library.personalTableRevision(item) == revision + 2)
            try await library.deleteEditableModule(id: module.id)
            #expect(try await library.personalTableRevision(item) == revision + 3)
        }
    }

    @Test func deletingAModuleWithAClientQueueStillRecordsItemDeletions() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        try await library.deleteEditableModule(id: "study", recordingRemoval: false)

        #expect(try await library.editableModule(id: "study") == nil)
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.entry(.note, "study:1001001")?.deletedAt != nil)
        #expect(!FileManager.default.fileExists(atPath: LampSyncRemovedModules.url(inLibraryAt: root).path))
    }

    @Test func aClientQueueGetsTheRemovalStampPastTheRename() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 100)
        try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record("Notes/other.lamp", at: 25) }
        let queue = LampSyncRemovedModules.url(inLibraryAt: root)
        let before = try Data(contentsOf: queue)
        let stamp = try await LampLibrary.$fixedMilliseconds.withValue(50) {
            try await library.deleteEditableModule(id: "study", recordingRemoval: false)
        }

        #expect(stamp == 101)
        #expect(try Data(contentsOf: queue) == before)
    }

    @Test func deletingAModuleByDefaultQueuesItsPathPastTheRename() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 100)
        let stamp = try await LampLibrary.$fixedMilliseconds.withValue(50) {
            try await library.deleteEditableModule(id: "study")
        }
        #expect(stamp == 101)

        #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt == ["Notes/study.lamp": 101])
    }

    @Test func deletingAModuleRecordsEveryNote() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        try await library.setPersonalVerseNote(reference: verse + 1, moduleID: "study", content: "Second")
        try await library.deleteEditableModule(id: "study")
        let ledger = try await library.personalDeletionLedger()
        for id in ["study:1001001", "study:1001002"] {
            #expect(ledger.entry(.note, id)?.deletedAt != nil)
        }
        #expect(try await library.editableModule(id: "study") == nil)
        #expect(try await library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: "study").isEmpty)
        #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Mine"])
    }

    @Test func agentReadsRequireEachEditableModulesPermission() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        _ = try await library.install(from: translation())
        try await library.createEditableModule(kind: .devotional, name: "Daily")
        try await library.savePersonalDevotional(writing("entry", in: "daily", body: "Quiet"))
        try await library.saveHighlightSet(.init(id: "study", name: "Marks", translationID: "text"))
        try await library.saveVerseHighlight(
            translationID: "text", reference: verse, startOffset: 0, endOffset: 2, setID: "study"
        )
        let agent = LampAgentLibrary(library: library, policy: .init(
            allowedModuleIDs: ["text", "personal-notes", "personal-devotionals", "personal-highlights"],
            includesPersonalContent: true
        ))
        func study() async throws -> [LampAgentNote] {
            try await agent.readStudyMaterial(reference: "Genesis 1:1", translationID: "text").notes
        }
        #expect(try await study().map(\.content) == ["Mine"])
        #expect(try await agent.listModules().allSatisfy { !["study", "daily"].contains($0.id) })
        #expect(try await agent.searchLibrary(query: "Study").isEmpty)
        #expect(try await agent.searchLibrary(query: "beginning", moduleIDs: ["study"]).map(\.kind) == [.highlights])
        #expect(try await agent.searchLibrary(query: "Quiet", moduleIDs: ["daily"]).isEmpty)
        await #expect(throws: LampAgentError.moduleNotAllowed("daily")) {
            try await agent.readDevotional(moduleID: "daily", devotionalID: "entry")
        }
        await #expect(throws: LampAgentError.itemNotFound("entry")) {
            try await agent.readDevotional(moduleID: "personal-devotionals", devotionalID: "entry")
        }
        await agent.updatePolicy(.init(allowedModuleIDs: ["text", "study", "daily"], includesPersonalContent: true))
        let modules = try await agent.listModules(kinds: [.notes, .devotional])
        #expect(Set(modules.map(\.name)) == ["Study", "Daily"])
        #expect(modules.allSatisfy { $0.isPersonal })
        #expect(try await study().map(\.moduleID) == ["study"])
        #expect(try await agent.searchLibrary(query: "beginning", moduleIDs: ["study"]).isEmpty)
        #expect(try await agent.searchLibrary(query: "Study").map(\.moduleID) == ["study"])
        #expect(try await agent.searchLibrary(query: "Quiet").map(\.moduleID) == ["daily"])
        #expect(try await agent.readDevotional(moduleID: "daily", devotionalID: "entry").content == "Quiet")
        await agent.updatePolicy(.init(allowedModuleIDs: ["text", "study", "daily"]))
        #expect(try await study().isEmpty)
        #expect(try await agent.searchLibrary(query: "Quiet").isEmpty)
        await #expect(throws: LampAgentError.moduleNotAllowed("daily")) {
            try await agent.readDevotional(moduleID: "daily", devotionalID: "entry")
        }
    }

    private func writing(_ id: String, in moduleID: String = "personal-devotionals", body: String = "Hope") -> LampDevotional {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        return LampDevotional(id: id, moduleID: moduleID, moduleName: "Stale", title: id, content: body,
                              created: date, lastModified: date, isEditable: true)
    }

    private func incomingWritings() async throws -> (LampLibrary, URL) {
        let library = self.library
        try await library.createEditableModule(kind: .devotional, name: "Study")
        for id in ["a", "B"] {
            try await library.savePersonalDevotional(writing(id, in: "study"))
        }
        let file = root.appendingPathComponent("writing.lamp")
        let data = try LampPersonalWritingFile.archive(
            ["a", "b", "c"].map { writing($0, body: "Incoming") }, moduleID: "writing", name: "Writing"
        )
        try data.write(to: file)
        return (library, file)
    }

    @Test(arguments: [false, true])
    func importsContinuePastOtherModules(sync: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, file) = try await incomingWritings()
        if sync {
            let result = try await library.importWritingsForSync(from: file)
            #expect(result.skipped.map(\.id) == ["a", "b"])
        } else {
            let result = try await library.importPersonalDevotional(from: file)
            #expect(result.skippedIDs == ["a", "b"])
            #expect(result.map(\.id) == ["c"])
        }
        #expect(try await library.personalDevotionalIDs() == ["c"])
        #expect(try await library.devotionals(moduleID: "study").map(\.content) == ["Hope", "Hope"])
    }

    @Test func conflictHandInReportsOtherModulesSeparately() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, file) = try await incomingWritings()
        try await library.savePersonalDevotional(writing("c"))
        let result = try await library.setAsideSyncConflicts(from: file)
        #expect(result.skippedIDs == ["a", "b"])
        #expect(result.notHeld.isEmpty)
        #expect(result.setAside == ["c"])
        #expect(try await library.pendingSyncConflicts().count == 1)
    }

    @Test func markdownPlanRejectsOtherModulesBeforeMediaPlacement() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (library, _) = try await incomingWritings()
        let files = ["a", "b", "c"].map { id in
            LampWritingImportFile(path: "\(id).md", markdown: "---\nid: \(id)\ntitle: Talk\n---\nBody.")
        }
        let plan = try await LampWritingImport.plan(files, in: library, workspace: LampWritingImportNoWorkspace())
        #expect(plan.items.map(\.action) == [.rejected, .rejected, .create])
        for item in plan.items.prefix(2) {
            #expect(item.errors == ["This writing belongs to another module."])
        }
    }

    @Test func autosaveDoesNotOpenTheModuleLock() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let saved = try await library.savePersonalDevotional(writing("mine"))
        // Opening a directory for writing fails immediately, even on a system without flock.
        let lock = root.appendingPathComponent(".module-ids.lock")
        try FileManager.default.removeItem(at: lock)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        await #expect(throws: (any Error).self) { try await library.savePersonalDevotional(writing("new")) }
        _ = try await library.savePersonalDevotional(writing("mine", body: "Edited"), overCopySavedAt: saved.lastModified)
        #expect(try await library.personalDevotional(id: "mine")?.content == "Edited")
    }

    @Test func backupCopiesTheDevotionalsLinkItself() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let media = root.appendingPathComponent("Media")
        let target = root.appendingPathComponent("pictures")
        for folder in [media, target] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: media.appendingPathComponent("Devotionals"), withDestinationURL: target)
        let backup = root.appendingPathComponent("backup")
        _ = try await library.exportPortableBackup(to: backup)
        let link = backup.appendingPathComponent("Media/Devotionals")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target.path)
    }

    @Test func deletingOneModuleWritingSweepsOnlyAfterCommit() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let module = try await library.createEditableModule(kind: .devotional, name: "Study", renamedAt: 1)
        let documents = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        let reviews = LampWritingReviewStore(rootURL: root)
        func files(_ id: String) throws -> [URL] {
            [try documents.url(writingID: id, name: "Outline.md"), try reviews.url(writingID: id),
             try reviews.url(writingID: id, document: "Outline.md"),
             root.appendingPathComponent("Media/Devotionals/\(id)/sun.png")]
        }
        for id in ["one", "two"] {
            try await library.savePersonalDevotional(writing(id, in: "study"), preserveLastModified: true)
            #expect(try documents.write(Data([1]), writingID: id, name: "Outline.md", replacing: nil))
            try reviews.save(LampWritingReview(writingID: id))
            try reviews.save(LampWritingReview(writingID: id, document: "Outline.md"))
            let image = try files(id)[3]
            try FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([2]).write(to: image)
        }
        let queue = try database()
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TRIGGER stop_delete BEFORE DELETE ON personal_devotionals
                BEGIN SELECT RAISE(ABORT, 'rollback'); END
                """)
        }
        let before = try await library.personalDeletionLedger()
        await #expect(throws: DatabaseError.self) {
            try await library.deleteEditableModuleWriting(moduleID: "study", id: "one")
        }
        #expect(try await library.personalDeletionLedger() == before)
        for file in try files("one") { #expect(FileManager.default.fileExists(atPath: file.path)) }
        try await queue.write { try $0.execute(sql: "DROP TRIGGER stop_delete") }

        try await library.deleteEditableModuleWriting(moduleID: "study", id: "one")
        #expect(try await library.editableModule(id: "study") == module)
        #expect(try await library.devotionals(moduleID: "study").map(\.id) == ["two"])
        let after = try await library.personalDeletionLedger()
        #expect(after.isDeleted(.devotional, "one", itemModified: nil))
        #expect(after.entry(.devotional, "two") == before.entry(.devotional, "two"))
        #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt.isEmpty)
        for id in ["one", "two"] {
            for file in try files(id) { #expect(FileManager.default.fileExists(atPath: file.path) == (id == "two")) }
        }
    }

    @Test func deletingOneModuleWritingKeepsACaseTwinsFiles() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .devotional, name: "Study", renamedAt: 1)
        for id in ["one", "ONE"] {
            try await library.savePersonalDevotional(writing(id, in: "study"), preserveLastModified: true)
        }
        let reviews = LampWritingReviewStore(rootURL: root)
        try reviews.save(LampWritingReview(writingID: "ONE"))
        let marks = try reviews.url(writingID: "ONE")
        let picture = root.appendingPathComponent("Media/Devotionals/one/sun.png")
        try FileManager.default.createDirectory(at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: picture)
        try await library.deleteEditableModuleWriting(moduleID: "study", id: "one")
        #expect(try await library.devotionals(moduleID: "study").map(\.id) == ["ONE"])
        #expect(FileManager.default.fileExists(atPath: marks.path))
        #expect(FileManager.default.fileExists(atPath: picture.path))
    }

    @Test func deletingAModuleWritingRequiresItsOwner() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        for id in ["study", "other"] {
            try await library.createEditableModule(kind: .devotional, name: id, id: id, renamedAt: 1)
        }
        try await library.savePersonalDevotional(writing("one", in: "other"), preserveLastModified: true)
        try await library.savePersonalDevotional(writing("mine"), preserveLastModified: true)
        let before = try await library.personalDeletionLedger()
        for (module, id) in [("study", "one"), ("study", "mine"), ("study", "missing"), ("personal-devotionals", "mine")] {
            await #expect(throws: LampLibraryError.self) {
                try await library.deleteEditableModuleWriting(moduleID: module, id: id)
            }
        }
        #expect(try await library.personalDeletionLedger() == before)
        #expect(try await library.devotionals(moduleID: "other").map(\.id) == ["one"])
        #expect(try await library.personalDevotionalIDs() == ["mine"])
    }

    @Test func writingDeletionKeepsSourcesAndChats() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .devotional, name: "Study")
        try await library.savePersonalDevotional(writing("one", in: "study"))
        let documents = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        let folder = documents.folderURL(writingID: "one")
        let files = ["Context/source.md", ".lamp/native-chat-test.json"].map { folder.appendingPathComponent($0) }
        for file in files {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.path.utf8).write(to: file)
        }
        try await library.deleteEditableModule(id: "study")
        for file in files { #expect(try Data(contentsOf: file) == Data(file.path.utf8)) }
    }

    @Test func failedSweepsAreLoggedAfterCommit() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .devotional, name: "Study")
        try await library.savePersonalDevotional(writing("one", in: "study"))
        let documents = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        // Neither store can enumerate a regular file as a directory.
        for folder in [LampWritingReviewStore(rootURL: root).directoryURL, documents.folderURL(writingID: "one")] {
            try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: URL(fileURLWithPath: folder.path, isDirectory: false))
        }
        // Corelibs Foundation lists one of these regular files as an empty
        // folder rather than throwing, so Linux sees at least one failure.
        #if canImport(Darwin)
        let failures = 2...2
        #else
        let failures = 1...2
        #endif
        try await confirmation(expectedCount: failures) { logged in
            try await LampLibrary.$logWritingCleanupFailure.withValue({ _ in logged() }) {
                _ = try await library.deleteEditableModule(id: "study")
            }
        }
        #expect(try await library.editableModule(id: "study") == nil)
    }

    @Test func interruptedRemovalKeepsTheEditableList() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let module = try await library.createEditableModule(kind: .devotional, name: "Study")
        let held = try await library.savePersonalDevotional(writing("one", in: module.id), preserveLastModified: true)
        let file = root.appendingPathComponent("study.lamp")
        try await library.editableModuleArchive(id: module.id).write(to: file)
        let other = LampLibrary(rootURL: root.appendingPathComponent("other"))
        _ = try await other.install(from: file)
        let db = try #require(other.installedDatabaseURL(moduleID: module.id))
        let folder = root.appendingPathComponent("Databases")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: db, to: folder.appendingPathComponent(db.lastPathComponent))
        #expect(try await library.devotionals(moduleIDs: [module.id]).first?.isEditable == false)
        let single = try await library.heldWriting(id: held.id)
        let listed = try await library.devotionals(moduleIDs: [module.id], preferringEditable: [LampExactID(module.id)])
        #expect(single == held)
        #expect(listed == [held])
    }

    @Test func installedWritingsDoNotNeedThePersonalDatabase() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let archive = try LampPersonalWritingFile.archive([writing("one")], moduleID: "booklet", name: "Booklet")
        let file = root.appendingPathComponent("booklet.lamp")
        try archive.write(to: file)
        let library = self.library
        _ = try await library.install(from: file)
        try Data("unreadable".utf8).write(to: root.appendingPathComponent("UserData.sqlite"))
        #expect(try await library.devotional(moduleID: "booklet", id: "one")?.content == "Hope")
        #expect(try await library.devotionals(moduleID: "booklet").map(\.id) == ["one"])
    }

    @Test func oldDatabaseKeepsItsWritings() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = try database()
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE personal_devotionals (
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, subtitle TEXT, author TEXT, devotional_date TEXT,
                    tags_json TEXT NOT NULL, category TEXT, series_name TEXT, series_order INTEGER,
                    key_scriptures_json TEXT NOT NULL, summary TEXT, content TEXT NOT NULL, footnotes TEXT,
                    created INTEGER NOT NULL, last_modified INTEGER NOT NULL
                );
                INSERT INTO personal_devotionals (id,title,tags_json,key_scriptures_json,content,created,last_modified)
                VALUES ('old','Kept','[]','[]','Body',1,2);
                """)
        }
        let library = self.library
        #expect(try await library.devotional(id: "old")?.content == "Body")
        #expect(try await library.personalDevotionals().map(\.moduleID) == ["personal-devotionals"])
        try await queue.read { db in
            let column = try #require(try db.columns(in: "personal_devotionals").first { $0.name == "module_id" })
            #expect(column.isNotNull)
            #expect(column.defaultValueSQL == "'personal-devotionals'")
            #expect(try db.primaryKey("personal_devotionals").columns == ["id"])
            #expect(try db.indexes(on: "personal_devotionals").contains { $0.columns.first == "module_id" })
        }
    }

    @Test func writingSavesKeepTheirModuleAcrossRenames() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .devotional, name: "Study")
        let revision = try await library.personalTableRevision(.devotional)
        let draft = writing("one", in: "study")
        let saved = try await library.savePersonalDevotional(draft, preserveLastModified: true)
        #expect(saved.moduleName == "Study")
        #expect(saved.moduleID == "study")
        #expect(try await library.personalTableRevision(.devotional) == revision + 1)
        #expect(try await library.devotionals(moduleID: "study", query: "hope") == [saved])
        #expect(try await library.devotionals(moduleIDs: ["study"]) == [saved])
        #expect(try await library.devotional(moduleID: "study", id: "one") == saved)
        try await library.renameEditableModule(id: "study", name: "Renamed")
        #expect(try await library.devotional(moduleID: "study", id: "one")?.moduleName == "Renamed")
        let edit = writing("one", in: "study", body: "Edited")
        let updated = try #require(try await library.savePersonalDevotional(edit, preserveLastModified: true, onlyOver: saved))
        #expect(updated.moduleName == "Renamed")
        #expect(updated.content == "Edited")
        #expect(try await library.devotionals(moduleID: "study") == [updated])
        let held = try await library.savePersonalDevotional(draft, overCopySavedAt: updated.lastModified)
        let stored = try #require(try await library.devotional(moduleID: "study", id: "one"))
        #expect(held == .saved(stored))
        #expect(stored.content == "Hope")
        #expect(try await library.personalTableRevision(.devotional) == revision + 4)
    }

    @Test func writingOwnershipIsCheckedBeforeEverySave() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .devotional, name: "Study")
        try await library.createEditableModule(kind: .devotional, name: "Other")
        try await library.createEditableModule(kind: .notes, name: "Notes", id: "memo")
        let mine = try await library.savePersonalDevotional(writing("mine"), preserveLastModified: true)
        let theirs = try await library.savePersonalDevotional(writing("one", in: "study"), preserveLastModified: true)
        let revision = try await library.personalTableRevision(.devotional)
        for draft in [writing("new", in: "missing"), writing("new", in: "memo"), writing("new", in: "Study"),
                      writing("mine", in: "study"), writing("one"), writing("one", in: "other"),
                      writing("MINE", in: "study"), writing("ONE")] {
            await #expect(throws: LampLibraryError.self) { try await library.savePersonalDevotional(draft) }
        }
        await #expect(throws: LampLibraryError.self) {
            try await library.savePersonalDevotional(writing("one"), preserveLastModified: true)
        }
        await #expect(throws: LampLibraryError.self) {
            try await library.savePersonalDevotional(writing("one"), overCopySavedAt: .distantPast)
        }
        await #expect(throws: LampLibraryError.self) { try await library.deletePersonalDevotional(id: "one") }
        #expect(try await library.personalDevotionals() == [mine])
        #expect(try await library.devotionals(moduleID: "study") == [theirs])
        #expect(try await library.personalTableRevision(.devotional) == revision)
        #expect(try await library.personalDeletionLedger().isEmpty)
    }

    @Test func aModuleNeverFoldsBackIntoMyWriting() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let control = LampLibrary(rootURL: root.appendingPathComponent("control"))
        let mine = try await library.savePersonalDevotional(writing("mine"), preserveLastModified: true)
        try await control.savePersonalDevotional(mine, preserveLastModified: true)
        try await library.createEditableModule(kind: .devotional, name: "Study")
        try await library.savePersonalDevotional(writing("extra", in: "study", body: "Hope hidden"))
        #expect(try await library.devotionals() == [mine])
        #expect(try await library.devotional(id: "extra") == nil)
        #expect(try await library.devotional(moduleID: "study", id: "mine") == nil)
        #expect(try await library.personalDevotional(id: "extra") == nil)
        #expect(try await library.personalDevotionals(query: "Hope") == [mine])
        #expect(try await library.personalDevotionalIDs() == ["mine"])
        #expect(try await library.personalDevotionalModificationDates().map(\.id) == ["mine"])
        let bytes = try await control.personalArchive(.writing, moduleID: "writing")
        let document = try await control.personalDevotionalDocument(id: "mine")
        #expect(try await library.personalArchive(.writing, moduleID: "writing") == bytes)
        #expect(try await library.personalDevotionalDocument(id: "mine") == document)
        await #expect(throws: LampLibraryError.self) { try await library.personalDevotionalDocument(id: "extra") }
        for query in ["Hope", "hidden"] {
            let expected = try await control.searchModules(query: query, kinds: [.devotional])
            #expect(expected.count == (query == "Hope" ? 1 : 0))
            #expect(try await library.searchModules(
                query: query, kinds: [.devotional], moduleIDs: ["personal-devotionals"]
            ) == expected)
        }
        for format in [LampModuleExportFormat.lamp, .markdown] {
            let a = root.appendingPathComponent("actual")
            let b = root.appendingPathComponent("expected")
            try await library.exportPersonalModule(.writing, format: format, to: a)
            try await control.exportPersonalModule(.writing, format: format, to: b)
            #expect(try Data(contentsOf: a) == Data(contentsOf: b))
        }
        let backup = root.appendingPathComponent("backup")
        for id in ["mine", "extra"] {
            let folder = root.appendingPathComponent("Media/Devotionals/\(id)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("image.png"))
        }
        #expect(try await library.exportPortableBackup(to: backup).devotionalDocumentCount == 1)
        let ledger = backup.appendingPathComponent(LampPortableBackupLayout.deletionLedgerPath)
        let saved = try LampPersonalDeletionLedger.decode(Data(contentsOf: ledger))
        #expect(saved.entry(.devotional, "extra")?.presentSince != nil)
        let media = backup.appendingPathComponent("Media/Devotionals")
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: media.path)) == ["mine", "extra"])
    }

    @Test func deletingWritingModuleCommitsBeforeSweepingFiles() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .devotional, name: "Study")
        let documents = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        let reviews = LampWritingReviewStore(rootURL: root)
        let ids = ["one", "two", "mine"]
        func files(_ id: String) throws -> [URL] {
            [try documents.url(writingID: id, name: "Outline.md"), try reviews.url(writingID: id),
             try reviews.url(writingID: id, document: "Outline.md"),
             root.appendingPathComponent("Media/Devotionals/\(id)/image.png")]
        }
        for id in ids {
            try await library.savePersonalDevotional(writing(id, in: id == "mine" ? "personal-devotionals" : "study"))
            try reviews.save(LampWritingReview(writingID: id))
            try reviews.save(LampWritingReview(writingID: id, document: "Outline.md"))
            #expect(try documents.write(Data("Plan".utf8), writingID: id, name: "Outline.md", replacing: nil))
            let image = try files(id)[3]
            try FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([2]).write(to: image)
        }
        let queue = try database()
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TRIGGER stop_delete BEFORE DELETE ON editable_modules
                BEGIN SELECT RAISE(ABORT, 'rollback'); END
                """)
        }
        let before = try await library.personalDeletionLedger()
        let revision = try await library.personalTableRevision(.devotional)
        await #expect(throws: DatabaseError.self) { try await library.deleteEditableModule(id: "study") }
        #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt.isEmpty)
        #expect(try await library.personalDeletionLedger() == before)
        #expect(try await library.devotionals(moduleID: "study").count == 2)
        for id in ids {
            for url in try files(id) { #expect(FileManager.default.fileExists(atPath: url.path)) }
        }
        try await queue.write { try $0.execute(sql: "DROP TRIGGER stop_delete") }
        try await library.deleteEditableModule(id: "study")
        #expect(try await library.editableModule(id: "study") == nil)
        #expect(try await library.personalTableRevision(.devotional) == revision + 3)
        #expect(try await library.personalDevotionalIDs() == ["mine"])
        let after = try await library.personalDeletionLedger()
        for id in ids {
            #expect(after.isDeleted(.devotional, id, itemModified: nil) == (id != "mine"))
            for url in try files(id) { #expect(FileManager.default.fileExists(atPath: url.path) == (id == "mine")) }
        }
        try await library.createEditableModule(kind: .devotional, name: "Study")
        #expect(try await library.devotionals(moduleID: "study").isEmpty)
    }

    private func saveItem(_ kind: LampModuleKind, in library: LampLibrary, moduleID: String, body: String) async throws {
        if kind == .notes {
            try await library.saveVerseNote(LampVerseNote(
                id: "\(moduleID):\(verse)", moduleID: moduleID, reference: verse, content: body
            ))
        } else {
            try await library.savePersonalDevotional(writing("item-\(moduleID)", in: moduleID, body: body))
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func aCollectionEditCompilesNoEditableModule(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let mine = kind == .notes ? LampPersonalModule.notes.id : LampPersonalModule.writing.id
        try await library.createEditableModule(kind: kind, name: "Study")
        try await saveItem(kind, in: library, moduleID: mine, body: "First")
        _ = try await library.editableModuleArchive(id: "study")
        let warm = await library.personalArchiveCompiles
        try await saveItem(kind, in: library, moduleID: mine, body: "Edited")
        _ = try await library.editableModuleArchive(id: "study")
        #expect(await library.personalArchiveCompiles == warm)
        let queue = try database()
        #expect(try await queue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM personal_revisions WHERE kind LIKE '%:personal-%'")
        } == 0)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func onlyTheChangedModuleRecompiles(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        for id in ["study", "other"] {
            try await library.createEditableModule(kind: kind, name: id)
        }
        var previous = try await library.editableModuleArchive(id: "study")
        _ = try await library.editableModuleArchive(id: "other")
        func checkChange() async throws {
            let warm = await library.personalArchiveCompiles
            _ = try await library.editableModuleArchive(id: "other")
            #expect(await library.personalArchiveCompiles == warm)
            let current = try await library.editableModuleArchive(id: "study")
            #expect(await library.personalArchiveCompiles == warm + 1)
            #expect(current != previous)
            previous = current
        }
        for body in ["First", "Edited"] {
            try await saveItem(kind, in: library, moduleID: "study", body: body)
            try await checkChange()
        }
        try await library.renameEditableModule(id: "study", name: "New name")
        try await checkChange()
        // A note save uses REPLACE. Exercise UPDATE independently, as well as deletion.
        let queue = try database()
        let table = kind == .notes ? "personal_notes" : "personal_devotionals"
        try await queue.write { db in
            try db.execute(sql: "UPDATE \(table) SET content = 'Changed' WHERE module_id = 'study'")
        }
        try await checkChange()
        try await queue.write { db in
            try db.execute(sql: "DELETE FROM \(table) WHERE module_id = 'study'")
        }
        try await checkChange()
    }

    @Test func onlyTheWritingModulesOwnPicturesInvalidateItsArchive() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .devotional, name: "Study")
        try await library.savePersonalDevotional(writing("mine"))
        try await library.savePersonalDevotional(writing("one", in: "study", body: "![sun](lamp-media://one/sun.png)"))
        func picture(_ id: String) throws -> URL {
            let folder = root.appendingPathComponent("Media/Devotionals/\(id)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("sun.png")
            try Data([42]).write(to: file)
            return file
        }
        let own = try picture("one")
        _ = try await library.editableModuleArchive(id: "study")
        let warm = await library.personalArchiveCompiles
        _ = try picture("mine")
        _ = try await library.editableModuleArchive(id: "study")
        #expect(await library.personalArchiveCompiles == warm)
        try FileManager.default.removeItem(at: own)
        await #expect(throws: LampWebDAVCompatibilityError.self) {
            try await library.editableModuleArchive(id: "study")
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func movingAnItemInvalidatesBothModules(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        for id in ["study", "other"] {
            try await library.createEditableModule(kind: kind, name: id, id: id, renamedAt: 1)
        }
        try await saveItem(kind, in: library, moduleID: "study", body: "Moved")
        let before = try await library.editableModuleArchive(id: "study")
        let empty = try await library.editableModuleArchive(id: "other")
        try await database().write { db in
            try db.execute(sql: kind == .notes
                ? "UPDATE personal_notes SET module_id = 'other', id = 'other:' || verse_id WHERE module_id = 'study'"
                : "UPDATE personal_devotionals SET module_id = 'other' WHERE module_id = 'study'")
        }
        #expect(try await library.editableModuleArchive(id: "study") != before)
        #expect(try await library.editableModuleArchive(id: "other") != empty)
    }

    @Test func aReplacementAtTheSameRevisionIsKept() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .notes, name: "Study", renamedAt: 1)
        let before = try #require(try await library.editableModuleSaveTimes().first?.revision)
        try await library.deleteEditableModule(id: "study")
        try await library.createEditableModule(kind: .notes, name: "New", id: "study", renamedAt: 2)
        #expect(try await library.editableModuleSaveTimes().first?.revision.changes == before.changes)
        #expect(try await !library.removeEditableModuleDeletedElsewhere(id: "study", kind: .notes, ifUnchangedSince: before))
        #expect(try await library.editableModule(id: "study")?.name == "New")
    }

    @Test func moduleSaveTimesUseOnlyCurrentItemsAndTheRecord() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .notes, name: "Study", renamedAt: 10)
        try await library.createEditableModule(kind: .notes, name: "Empty", renamedAt: nil)
        try await library.createEditableModule(kind: .devotional, name: "Daily", renamedAt: 40)
        try await library.createEditableModule(kind: .devotional, name: "Other", renamedAt: 50)
        try await LampLibrary.$fixedMilliseconds.withValue(20) {
            try await library.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Study")
            try await library.savePersonalDevotional(writing("one", in: "daily"))
        }
        try await LampLibrary.$fixedMilliseconds.withValue(60) {
            try await library.savePersonalDevotional(writing("two", in: "other"))
        }
        try await database().write { db in
            try LampPersonalLedgerStore.recordSave(db, .note, "study:1001002", at: 99)
            try LampPersonalLedgerStore.recordSave(db, .devotional, "study:1001001", at: 100)
            try LampPersonalLedgerStore.recordSave(db, .note, "personal-notes:1001001", at: 101)
        }
        let modules = try await library.editableModuleSaveTimes()
        let times = LampSyncSavedAt.paths(
            notesLastSaved: nil, writingsLastSaved: nil, highlightSets: [], highlightModuleIDs: [:], decks: [],
            editableModules: modules.map { ($0.module.id, $0.module.kind, $0.savedAt) }
        )
        #expect(times == ["Notes/study.lamp": 20, "Writing/daily.lamp": 40, "Writing/other.lamp": 60])
    }

    private func moduleRevision(_ kind: LampModuleKind, in queue: DatabaseQueue) async throws -> Int64? {
        let key = kind == .notes ? "note:study" : "devotional:study"
        return try await queue.read { db in
            try Int64.fetchOne(db, sql: "SELECT revision FROM personal_revisions WHERE kind = ?", arguments: [key])
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func deletingAModuleDropsItsRevision(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let writer = self.library
        try await writer.createEditableModule(kind: kind, name: "Study")
        let queue = try database()
        #expect(try await moduleRevision(kind, in: queue) == 1)
        try await saveItem(kind, in: writer, moduleID: "study", body: "First")
        let old = try await library.editableModuleArchive(id: "study")
        try await writer.deleteEditableModule(id: "study")
        #expect(try await moduleRevision(kind, in: queue) == nil)
        // Another writer can reuse the ID and reach the very same revision.
        try await writer.createEditableModule(kind: kind, name: "Study")
        try await saveItem(kind, in: writer, moduleID: "study", body: "Replacement")
        #expect(try await moduleRevision(kind, in: queue) == 2)
        #expect(try await library.editableModuleArchive(id: "study") != old)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func oldDatabaseCachesModulesBeforeTheirFirstEdit(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = self.library
        try await writer.createEditableModule(kind: kind, name: "Study")
        try await saveItem(kind, in: writer, moduleID: "study", body: "Before")
        let queue = try database()
        try await queue.write { db in
            let names = try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master WHERE type = 'trigger' AND name GLOB 'module_archive_*'
                """)
            try #require(!names.isEmpty)
            for name in names { try db.execute(sql: "DROP TRIGGER \(name)") }
            try db.execute(sql: "DELETE FROM personal_revisions WHERE kind LIKE '%:%'")
        }
        let library = self.library
        let old = try await library.editableModuleArchive(id: "study")
        #expect(try await library.editableModuleArchive(id: "study") == old)
        #expect(await library.personalArchiveCompiles == 1)
        #expect(try await moduleRevision(kind, in: queue) == nil)
        try await saveItem(kind, in: library, moduleID: "study", body: "After")
        #expect(try await moduleRevision(kind, in: queue) == 1)
        #expect(try await library.editableModuleArchive(id: "study") != old)
        #expect(await library.personalArchiveCompiles == 2)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LAMP_MEASURE_EDITABLE"] == "1"))
    func measureEditableModuleGather() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        for index in 0..<10 {
            let id = "study-\(index)"
            try await library.createEditableModule(kind: .notes, name: id)
            for offset in 0..<200 {
                let reference = verse + (offset / 20) * 1_000 + offset % 20
                try await library.saveVerseNote(LampVerseNote(
                    id: "\(id):\(reference)", moduleID: id, reference: reference, content: "Note \(offset)"
                ))
            }
        }
        let mine = LampPersonalModule.notes.id
        try await saveItem(.notes, in: library, moduleID: mine, body: "First")
        let side = LampSyncLibrarySide(library: library, workspace: root.appendingPathComponent("Gather")) { _ in Data() }
        func gather(_ label: String, expecting count: Int) async throws {
            let before = await library.personalArchiveCompiles
            let start = DispatchTime.now().uptimeNanoseconds
            _ = try await side.editableCollections { _ in nil }
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            let compiles = await library.personalArchiveCompiles - before
            print("editable-measure: \(label) \(ms) ms, \(compiles) compiles")
            #expect(compiles == count)
        }
        try await gather("cold", expecting: 12)
        try await gather("quiet", expecting: 0)
        for id in [mine, "study-0"] {
            for edit in 1...5 {
                try await saveItem(.notes, in: library, moduleID: id, body: "Edit \(edit)")
                // The collection still uses the kind's revision.
                try await gather("\(id) edit \(edit)", expecting: id == mine ? 1 : 2)
            }
        }
    }

    @Test func writingSearchIncludesEditableModulesAndFollowsRenames() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: .devotional, name: "Daily")
        try await library.savePersonalDevotional(writing("essay", in: "daily", body: "Mountain"))
        #expect(try await library.searchModules(query: "Mountain", moduleIDs: ["daily"]).map(\.moduleID) == ["daily"])
        #expect(try await library.searchModules(query: "Mountain", moduleIDs: ["personal-devotionals"]).isEmpty)
        try await library.renameEditableModule(id: "daily", name: "Morning")
        #expect(try await library.searchModules(query: "Mountain").map(\.moduleName) == ["Morning"])
        #expect(try await library.devotionals().isEmpty)
        #expect(try await library.devotionals(query: "Mountain").isEmpty)
        #expect(try await library.devotionals(moduleIDs: ["daily"], query: "Mountain").map(\.moduleName) == ["Morning"])
        #expect(try await library.devotionals(moduleIDs: ["personal-devotionals"], query: "Mountain").isEmpty)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func unchangedSearchReadsThroughAnIndexWriteLock(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: kind, name: "Study")
        try await saveItem(kind, in: library, moduleID: "study", body: "Beginning")
        let hits = try await library.searchModules(query: "Beginning", kinds: [kind])
        #expect(hits.map(\.moduleID) == ["study"])

        let reader = try #require(await library.personalIndexQueues.values.first)
        try await reader.writeWithoutTransaction { try $0.execute(sql: "PRAGMA busy_timeout = 0") }
        var configuration = Configuration()
        configuration.allowsUnsafeTransactions = true
        let writer = try DatabaseQueue(path: reader.path, configuration: configuration)
        try await writer.writeWithoutTransaction { try $0.beginTransaction(.immediate) }
        defer { try? writer.inDatabase { try $0.rollback() } }
        #expect(try await library.searchModules(query: "Beginning", kinds: [kind]) == hits)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func indexRefreshesOnlyChangedModules(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        for id in ["study", "other"] {
            try await library.createEditableModule(kind: kind, name: id)
            try await saveItem(kind, in: library, moduleID: id, body: "Beginning")
        }
        #expect(try await library.searchModules(query: "Beginning", kinds: [kind]).count == 2)
        let name = kind == .notes ? "PersonalNotes" : "PersonalDevotionals"
        let entries = kind == .notes ? "note_entries" : "devotional_entries"
        let index = try DatabaseQueue(path: root.appendingPathComponent("Indexes/\(name).sqlite").path)
        try await index.write { db in
            try db.execute(sql: """
                CREATE TABLE touched(id TEXT);
                CREATE TRIGGER track_other BEFORE DELETE ON \(entries) WHEN OLD.module_id = 'other'
                BEGIN INSERT INTO touched VALUES (OLD.id); END
                """)
        }
        try await saveItem(kind, in: self.library, moduleID: "study", body: "Patience")
        #expect(try await library.searchModules(query: "Patience", kinds: [kind]).map(\.moduleID) == ["study"])
        #expect(try await library.searchModules(query: "Beginning", kinds: [kind]).map(\.moduleID) == ["other"])
        #expect(try await index.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM touched") } == 0)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func deletionRemovesModuleEntriesAndFullTextRows(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: kind, name: "Study")
        try await saveItem(kind, in: library, moduleID: "study", body: "Vanishing")
        #expect(try await library.searchModules(query: "Vanishing", kinds: [kind]).count == 1)
        try await self.library.deleteEditableModule(id: "study")
        let name = kind == .notes ? "PersonalNotes" : "PersonalDevotionals"
        let tables = kind == .notes ? ["note_entries", "note_fts"] : ["devotional_entries", "devotional_entries_fts"]
        let index = try DatabaseQueue(path: root.appendingPathComponent("Indexes/\(name).sqlite").path)
        for table in tables {
            #expect(try await index.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table)") } == 0)
        }
        #expect(try await library.searchModules(query: "Vanishing", kinds: [kind]).isEmpty)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func markdownUsesOnlyTheNamedEditableModule(kind: LampModuleKind) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await library.createEditableModule(kind: kind, name: "Study")
        try await library.renameEditableModule(id: "study", name: "Dawn Reflections")
        let mine = kind == .notes ? LampPersonalModule.notes.id : LampPersonalModule.writing.id
        try await saveItem(kind, in: library, moduleID: mine, body: "Elsewhere")
        try await saveItem(kind, in: library, moduleID: "study", body: "Sunrise")
        let file = root.appendingPathComponent("export.md")
        #expect(try await library.supportedExportFormats(moduleID: "study").contains(.markdown))
        try await library.exportModule(moduleID: "study", format: .markdown, to: file)
        let markdown = try String(contentsOf: file, encoding: .utf8)
        #expect(markdown.hasPrefix("# Dawn Reflections\n"))
        #expect(markdown.contains("Sunrise"))
        #expect(!markdown.contains("Elsewhere"))
    }

    // Only accept a direct equality in the outer WHERE. More complex queries
    // need review before joining the exact statement allowlist.
    private func scopesModule(_ sql: String) -> Bool {
        guard sql.range(of: #"^(select|update|delete)\b"#, options: .regularExpression) != nil,
              sql.dropFirst().range(of: #"\b(select|union|except|intersect|case|between)\b"#,
                                    options: .regularExpression) == nil else { return false }
        var outer = sql
        while let group = outer.range(of: #"\([^()]*\)"#, options: .regularExpression) {
            outer.replaceSubrange(group, with: " ")
        }
        guard let whereClause = outer.range(of: #"\bwhere\b"#, options: .regularExpression) else { return false }
        let tail = outer[whereClause.upperBound...]
        let end = tail.range(of: #"\b(order|group|having|limit|returning)\b"#, options: .regularExpression)
        let clause = tail[..<(end?.lowerBound ?? tail.endIndex)]
        guard clause.range(of: #"\bor\b"#, options: .regularExpression) == nil else { return false }
        return clause.range(
            of: #"(?:^|\band\b)\s*module_id\s*=\s*(?:\?|'personal-notes'|'notes'|'personal-devotionals')\s*(?:$|and\b)"#,
            options: .regularExpression
        ) != nil
    }

    @Test func personalSQLNamesItsModuleOrWorksByID() throws {
        // Each key identifies one row across all modules. Conflicts and imports use the
        // item's key, saves and deletes check its owner, and the ledger applies tombstones by key.
        let byID: Set<String> = [
            // Workspace lookup and sweeps need all held IDs and dates.
            "select id from personal_devotionals",
            "select id, last_modified from personal_devotionals",
            // A deletion coming back to the ledger asks whether its item is held, by its key.
            "select id from personal_notes",
            "select id from personal_devotionals where id = ?",
            // A rescued writing's links and moves are kept while its ID isn't held,
            // whichever module would hold it.
            "select old_id from writing_file_moves where new_id not in (select id from personal_devotionals)",
            // Whether any writing, in whichever module, still has a folder.
            "select id from personal_devotionals union all select old_id from writing_file_moves union all select new_id from writing_file_moves",
            "delete from writing_workspace_copies where old_id in (select id from personal_devotionals)",
            "insert or ignore into writing_workspace_copies (old_id, new_id) select item_key, new_key from rescued_items where kind = 'devotional' and item_key not in (select id from personal_devotionals)",
            "create trigger if not exists copied_writing_stored after insert on personal_devotionals begin delete from writing_workspace_copies where old_id = new.id",
            // Words the last sync held back wait by the writing's ID, and end with its row.
            "create trigger if not exists waiting_writing_deleted after delete on personal_devotionals begin delete from waiting_writings where id = old.id",
            "insert or ignore into waiting_writings (id) select id from personal_devotionals where id = ?",
            "select id, last_modified from personal_devotionals where module_id = ? and id in (select id from waiting_writings)",
            "select id, last_modified from personal_devotionals where id in (select id from waiting_writings)",
            "select d.id, d.module_id, l.present_since from personal_devotionals d left join personal_sync_ledger l on l.kind = ? and l.item_key = d.id where d.id not in (select id from waiting_writings)",
            // Ownership, revision and retained fields are checked by the global writing ID.
            // Conditional writes read the same key back. Ledger deletions span modules.
            "select module_id from personal_devotionals where id = ?",
            "select last_modified from personal_devotionals indexed by idx_personal_devotionals_modified where id = ?",
            "select content, content_json, footnotes, media_json from personal_devotionals where id = ?",
            "select * from personal_devotionals where id = ?",
            "delete from personal_devotionals where id = ?",
            "select id, module_id, last_modified from personal_devotionals where id in ( select item_key from personal_sync_ledger where kind = 'devotional' and deleted_at is not null )",
            // Where a writing's row went, and a document saved since, are kept by its ID.
            "select exists (select 1 from personal_devotionals where id = ?)",
            "insert into absent_writings (id, module_id, deleted_here, saved_at) select id, module_id, ?, null from personal_devotionals where id = ? on conflict(id) do update set module_id = excluded.module_id, deleted_here = excluded.deleted_here, saved_at = null",
            "insert into absent_writings (id, module_id, deleted_here, saved_at) select id, module_id, 1, null from personal_devotionals where true on conflict(id) do nothing",
            "insert into absent_writings (id, module_id, deleted_here, saved_at) select :id, null, 1, null where not exists (select 1 from personal_devotionals where id = :id) and (exists (select 1 from absent_writings where id = :id) or exists (select 1 from personal_sync_ledger where kind = 'devotional' and item_key = :id and deleted_at is not null)) on conflict(id) do update set deleted_here = 1, saved_at = null where module_id is null or module_id = :module",
            #"create trigger if not exists absent_writing_stored after insert on personal_devotionals when exists (select 1 from absent_writings where id = new.id) begin \(lamppersonalledgerstore.documentsavejoin( id: "new.id", savedat: "(select saved_at from absent_writings where id = new.id)" ))"#,
            // A document's save says its writing is present.
            #"insert into personal_sync_ledger (kind, item_key, present_since) select 'devotional', w.id, max(\(savedat), case when l.present_since >= w.last_modified * 1000 then l.present_since else (w.last_modified + 1) * 1000 end) from personal_devotionals w left join personal_sync_ledger l on l.kind = 'devotional' and l.item_key = w.id where w.id = \(id) and \(savedat) is not null on conflict(kind, item_key) do update set present_since = excluded.present_since"#,
            "select * from personal_notes where id = ?",
            "select last_modified from personal_notes where id = ?",
            "select module_id from personal_notes where id = ?",
            "select module_id, verse_id from personal_notes where id = ?",
            "delete from personal_notes where id = ?",
            "select id, module_id, last_modified from personal_notes where id in ( select item_key from personal_sync_ledger where kind = 'note' and deleted_at is not null )",
            // A rescue's link is followed, pruned and cleared by its destination's own key
            // in My Notes or My Writing.
            "select new_key, old_second, new_second, last_modified from rescued_items join personal_devotionals on id = new_key where kind = ? and item_key = ? and rescued_items.module_id = ? and personal_devotionals.module_id = ?",
            "delete from rescued_items where (kind = ? and not exists (select 1 from personal_notes where id = new_key and module_id = ?)) or (kind = ? and not exists (select 1 from personal_devotionals where id = new_key and module_id = ?))",
            "create trigger if not exists rescued_note_deleted after delete on personal_notes when old.module_id = 'personal-notes' begin delete from rescued_items where kind = 'notes' and new_key = old.id",
            "create trigger if not exists rescued_writing_deleted after delete on personal_devotionals when old.module_id = 'personal-devotionals' begin delete from rescued_items where kind = 'devotional' and new_key = old.id"
        ]
        // These triggers read only the changed row's owner. The helper writes
        // personal_revisions, and never reads either personal table.
        var moduleTriggers = Set<String>()
        for (suffix, table, collection, kind) in [
            ("notes", "personal_notes", "personal-notes", "note"),
            ("writings", "personal_devotionals", "personal-devotionals", "devotional")
        ] {
            moduleTriggers.insert(
                "create trigger if not exists module_archive_\(suffix)_move after update of module_id on \(table) "
                + "when old.module_id <> new.module_id and old.module_id <> '\(collection)' "
                + "begin \\(bumpmodulerevision(\"'\(kind):' || old.module_id\")) end"
            )
            for event in ["insert", "update", "delete"] {
                let owner = event == "delete" ? "old.module_id" : "new.module_id"
                moduleTriggers.insert(
                    "create trigger if not exists module_archive_\(suffix)_\(event) after \(event) on \(table) "
                    + "when \(owner) <> '\(collection)' begin \\(bumpmodulerevision(\"'\(kind):' || \(owner)\")) end"
                )
            }
        }
        // These tables belong to installed translations, their metadata or imported highlights.
        // The index tables are in separate derived databases, never UserData.
        let otherTables: Set<String> = [
            #"select text, \(projection("annotations_json")), \(projection("footnotes_json")), \(projection("footnote_refs_json")), \(projection("cross_references_json")) from \(table) where \(condition) limit 1"#,
            #"select ref, text, \(projection) from \(table) where \(condition) order by verse, ref"#,
            #"select text from \(table) where \(condition) order by ref"#,
            #"select v.ref, v.book, b.name as book_name, v.chapter, v.verse, v.text, v.annotations_json from \(table) v \(books) where \(condition) order by v.ref"#,
            #"select distinct book from \(source.table) \(source.translationid == nil ? "" : "where translation_id = ?") order by book"#,
            #"select ref, annotations_json from \(source.table) where \(source.translationid == nil ? "" : "translation_id = ? and ")book = ? and annotations_json is not null"#,
            #"select case when \(checks) then name end as name, \(keytype) as key_type from \(table) where id collate binary = ? limit 2"#,
            #"select ref, text from \(table) where \(condition)ref in (\(placeholders))"#,
            #"select id, translation_id from \(table)"#,
            #"select id, last_modified, indexed_at from \(index.entries) where module_id = ?"#,
            #"delete from \(index.fts) where rowid in (select rowid from \(index.entries) where module_id = ?)"#,
            #"delete from \(index.entries) where module_id = ?"#,
            #"delete from \(index.fts) where rowid = (select rowid from \(index.entries) where id = ?)"#,
            #"delete from \(index.entries) where id = ?"#,
            #"update \(index.entries) set indexed_at = ? where id = ?"#
        ]
        // Outside the library, these readers work on installed module or search databases,
        // and the compiler, inspector and compatibility pass work on portable files.
        let portableTables: [String: Set<String>] = [
            "LampDictionaryArticleSearch": ["articleindex"], "LampDictionaryReader": ["table"],
            "LampCommentaryReader+Resolve": ["table.name"], "LampModuleRecord": ["query.table"],
            "LampStrongsAnalysisReader": ["source.table"], "LampStrongsIndex": ["table"],
            "LampVerseSearch": ["index", "table"], "LampModuleSearch": ["source", "index"],
            "LampModuleMedia": ["tablename"], "LampModuleMediaPreparation": ["tablename"],
            "LampModuleMediaExport": ["tablename"], "LampPortableModuleInspector": ["table"],
            "LampLibrary+Importable": ["table"], "LampPersonalFile": ["table"],
            "LampModuleCompiler": ["table"], "LampSearchWords": ["table"], "LampWebDAVCompatibility": ["table"]
        ]
        let tables = try NSRegularExpression(pattern: #"\b(?:from|join|into|update) \\\(([^)]*)\)"#)
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        // Start at the SQL literal itself so quotes in comments cannot hide the next query.
        let literals = try NSRegularExpression(
            pattern: #"(?i)\"\"\"([\s\S]*?)\"\"\"|\"(?:(?:select|insert|update|delete|replace)\b|[^\"\n]*(?:personal_notes|personal_devotionals))[^\"\n]*\""#
        )
        var checked = 0
        var writings = 0
        func violations(in source: String, name: String) -> [String] {
            var failures: [String] = []
            // The schema migration passes the table name separately to ALTER TABLE.
            var source = source.replacingOccurrences(
                of: #"Self.addColumn("media_json", type: "TEXT", to: "personal_notes","#, with: ""
            )
            .replacingOccurrences(
                of: #"to: "personal_devotionals", existing: devotionalColumns, in: db)"#, with: ""
            )
            // The combined list reads across modules, keeping My Notes and
            // rows whose IDs belong to an editable notes module.
            if name == "LampNotesAndHighlights" {
                source = source
                    .replacingOccurrences(of: #"tables.contains("personal_notes")"#, with: "")
                    .replacingOccurrences(of: #"let table = personal ? "personal_notes" : "note_entries""#, with: "")
            }
            // Only local erasure spans all modules. Keep the same deletes
            // forbidden in every other function, including trigger bodies.
            let text = source as NSString
            var erasure: NSRange?
            if name == "LampLibrary", let start = source.range(of: "private func erasePersonalRows("),
               let end = source[start.upperBound...].range(of: "\n    }") {
                erasure = NSRange(start.lowerBound..<end.lowerBound, in: source)
            }
            for match in literals.matches(in: source, range: NSRange(location: 0, length: text.length)) {
                let literal = text.substring(with: match.range).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if let erasure, erasure.contains(match.range.location),
                   literal == "DELETE FROM personal_notes" || literal == "DELETE FROM personal_devotionals" { continue }
                for part in literal.lowercased().split(separator: ";") {
                    let sql = part.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    let personal = sql.contains("personal_notes") || sql.contains("personal_devotionals")
                    if moduleTriggers.contains(sql) { continue }
                    if sql.hasPrefix("create trigger"), let body = sql.range(of: " begin "),
                       sql[body.upperBound...].hasPrefix("update personal_revisions set revision = revision + 1 where kind = '"),
                       !sql[body.upperBound...].contains("personal_devotionals"),
                       !sql[body.upperBound...].contains("personal_notes") { continue }
                    if (sql.hasPrefix("create table ") || sql.hasPrefix("create index ") || sql.hasPrefix("alter table ")),
                       !sql.contains("select ") { continue }
                    if sql == "pragma table_info(personal_notes)" || sql == "pragma table_info(personal_devotionals)" { continue }
                    guard personal || sql.range(of: #"\b(select|insert|update|delete|replace)\b"#,
                                              options: .regularExpression) != nil else { continue }
                    if name == "LampNotesAndHighlights",
                       sql == #"select n.verse_id as reference, n.id as row_key, \(name) as name, \(owner) as owner, \(changed) as changed, \(refs) as refs, \(excerpt) as excerpt from \(table) n \(join) where \(filter) and n.id is not null"#,
                       source.contains(#"join = "LEFT JOIN editable_modules m ON m.id = n.module_id AND m.kind = 'notes'""#),
                       source.contains(#"filter = "(n.module_id = ? OR (m.id IS NOT NULL AND n.id = n.module_id || ':' || n.verse_id))""#) {
                        continue
                    }
                    for table in tables.matches(in: sql, range: NSRange(sql.startIndex..., in: sql)) {
                        let expression = (sql as NSString).substring(with: table.range(at: 1))
                        let allowed = name == "LampLibrary" ? otherTables.contains(sql)
                            : portableTables[name]?.contains(expression) == true
                        if !allowed { failures.append(sql) }
                    }
                    guard personal else { continue }
                    if sql.contains("personal_devotionals") { writings += 1 } else { checked += 1 }
                    let insert = sql.hasPrefix("insert or replace into personal_notes ( id, module_id,")
                    let writingInsert = sql.hasPrefix("insert into personal_devotionals ( id, module_id,")
                        && sql.contains("on conflict(id) do update set ")
                        && sql.components(separatedBy: "module_id").count == 2
                    if !insert && !writingInsert && !byID.contains(sql) && !scopesModule(sql) { failures.append(sql) }
                }
            }
            return failures
        }

        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.lowercased().contains("personal_notes") || source.lowercased().contains("personal_devotionals")
                    || source.contains(#"\("#) else { continue }
            let name = file.deletingPathExtension().lastPathComponent
            for sql in violations(in: source, name: name) {
                Issue.record("\(file.lastPathComponent) \(sql)")
            }
        }
        #expect(checked >= 15)
        #expect(writings >= 15)

        for mutation in [
            #""DELETE FROM personal_notes""#,
            #""DELETE FROM personal_devotionals""#,
            #""CREATE TABLE snapshot AS SELECT * FROM personal_devotionals""#,
            #""CREATE TRIGGER clear AFTER DELETE ON other BEGIN DELETE FROM personal_devotionals; END""#,
            #""SELECT module_id FROM personal_devotionals""#,
            #""SELECT * FROM personal_devotionals WHERE module_id = ? OR title LIKE ?""#,
            #""SELECT * FROM personal_devotionals WHERE id IN (SELECT id FROM other WHERE module_id = ?)""#,
            #""INSERT INTO personal_devotionals ( id, module_id, title ) VALUES (?, ?, ?) ON CONFLICT(id) DO UPDATE SET module_id = excluded.module_id""#,
            #"source: "personal_notes""#,
            #""SELECT * FROM " + "personal_notes""#,
            #""SELECT * FROM personal_notes WHERE verse_id = ? OR module_id = ?""#,
            #""SELECT * FROM personal_notes WHERE module_id = ? OR verse_id = ?""#,
            #""SELECT * FROM personal_notes WHERE EXISTS (SELECT 1 FROM other WHERE module_id = ?)""#,
            #""SELECT * FROM personal_notes WHERE module_id = ? UNION SELECT * FROM personal_notes""#
        ] {
            #expect(violations(in: mutation, name: "LampLibrary").count == 1, "\(mutation)")
        }
    }
}
