import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

/// Both spellings can coexist in SQLite even on a volume where two
/// filenames differing only in normalization cannot.
struct LampUnicodeIdentityTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func database(in root: URL, sql: String) async throws -> URL {
        let dbURL = root.appendingPathComponent("source.sqlite")
        try await DatabaseQueue(path: dbURL.path).write { db in try db.execute(sql: sql) }
        return dbURL
    }

    @Test func unicodeBundleIDsKeepTheFirstModuleUntilALocalTwinShadowsIt() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = try await database(in: root, sql: """
            CREATE TABLE translations (id TEXT PRIMARY KEY, name TEXT, abbreviation TEXT, language TEXT);
            INSERT INTO translations VALUES ('Café', 'First', 'A', 'en'), ('Cafe\u{301}', 'Second', 'B', 'en');
            CREATE TABLE translation_books (translation_id TEXT, book_number INTEGER, chapter_count INTEGER);
            INSERT INTO translation_books VALUES ('Café', 1, 50), ('Cafe\u{301}', 2, 40);
            """)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"), bundledModulesArchiveURL: bundle)
        let modules = try await library.installedModules()
        #expect(modules.map(\.name) == ["First"])
        #expect(modules.map(\.coveredBooks) == [[1: 50, 2: 40]])

        let local = root.appendingPathComponent("Cafe\u{301}.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data("""
            {"meta":{"schemaVersion":"1.0","id":"Cafe\u{301}","type":"translation","name":"Local","abbreviation":"L","language":"en","versification":"eng"},
             "books":[{"id":"Gen","name":"Genesis","number":1,"testament":"OT","chapters":[
               {"chapter":1,"verses":[{"v":1,"content":{"text":"In the beginning"}}]}]}]}
            """.utf8),
            sourceFilename: "Cafe\u{301}.json", destinationURL: local
        )
        try await library.install(from: local)
        let installed = try await library.installedModules()
        #expect(installed.map(\.name) == ["Local"])
        #expect(installed.map { LampExactID($0.id) } == [LampExactID("Cafe\u{301}")])
    }

    @Test func agentRefusesARepeatedBookNumberEvenForAChapterInBothRows() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = try await database(in: root, sql: """
            CREATE TABLE translations (id TEXT PRIMARY KEY, name TEXT, abbreviation TEXT, language TEXT);
            INSERT INTO translations VALUES ('T', 'Translation', 'T', 'en');
            CREATE TABLE translation_books (
                translation_id TEXT, book_number INTEGER, book_id TEXT, name TEXT, testament TEXT, chapter_count INTEGER
            );
            INSERT INTO translation_books VALUES ('T', 1, 'Gen', 'Café', 'OT', 1), ('T', 1, 'Gen', 'Cafe\u{301}', 'OT', 2);
            CREATE TABLE translation_verses (
                translation_id TEXT, ref INTEGER, book INTEGER, chapter INTEGER, verse INTEGER, text TEXT, paragraph INTEGER
            );
            INSERT INTO translation_verses VALUES ('T', 1001001, 1, 1, 1, 'In the beginning', 0);
            """)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"), bundledModulesArchiveURL: bundle)
        let agent = LampAgentLibrary(library: library)
        await #expect(throws: LampAgentError.repeatedBookNumber(moduleID: "T", book: 1)) {
            try await agent.readPassage(reference: "Genesis 1")
        }
    }

    @Test func unicodeDevotionalImportMatchesOnlyTheExactWriting() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        for (id, body) in [("Café", "First"), ("Cafe\u{301}", "Second")] {
            try await library.savePersonalDevotional(LampDevotional(
                id: id, moduleID: "personal-devotionals", moduleName: "My Writing",
                title: body, content: body, created: time, lastModified: time
            ), preserveLastModified: true)
        }
        let file = root.appendingPathComponent("writing.json")
        for id in ["Café", "Cafe\u{301}"] {
            let document = try await library.personalDevotionalDocument(id: id)
            #expect(LampExactID.same(document.moduleID, id))
            try document.jsonData.write(to: file)
            #expect(try await library.importPersonalDevotional(from: file, forSync: true).isEmpty)
        }
        #expect(try await library.pendingSyncConflicts().isEmpty)
        #expect(try await library.personalDevotionals().map(\.content) == ["First", "Second"])
    }

    private let ambiguousSets = LampLibraryError.invalidPersonalContent(
        "Two highlight set IDs have different Unicode spellings of the same text."
    )

    @Test(arguments: ["T", "U", nil])
    func highlightSetTwinsLeaveTheLibraryUnchanged(secondTranslation: String?) async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try await database(in: root, sql: """
            CREATE TABLE highlight_sets (
                id TEXT PRIMARY KEY, module_id TEXT, name TEXT, description TEXT, translation_id TEXT,
                created INTEGER, last_modified INTEGER
            );
            INSERT INTO highlight_sets VALUES ('Café', 'source', 'First', NULL, 'T', 1, 2),
                                              ('Cafe\u{301}', 'source', 'Second', NULL, '\(secondTranslation ?? "T")', 3, 4);
            CREATE TABLE highlights (
                id INTEGER PRIMARY KEY, set_id TEXT, ref INTEGER, sc INTEGER, ec INTEGER, style INTEGER, color TEXT
            );
            INSERT INTO highlights VALUES (1, 'Café', 1001001, 0, 1, 0, NULL), (2, 'Cafe\u{301}', 1001001, 2, 3, 0, NULL);
            CREATE TABLE highlight_themes (set_id TEXT, color TEXT, style INTEGER, name TEXT, description TEXT);
            INSERT INTO highlight_themes VALUES ('Café', 'FFFF00', 0, 'One', NULL), ('Cafe\u{301}', '00FF00', 0, 'Two', NULL);
            \(secondTranslation == nil ? "DELETE FROM highlights; DELETE FROM highlight_themes;" : "")
            """)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let source = root.appendingPathComponent("source.lamp")
        try LampZlib.compress(Data(contentsOf: db)).write(to: source)
        let saved = try await library.saveVerseHighlight(
            translationID: "T", reference: 1001001, startOffset: 4, endOffset: 5, setID: "Café"
        )
        let sets = try await library.highlightSets()
        let ledger = try await library.personalDeletionLedger()
        await #expect(throws: ambiguousSets) {
            try await library.importPersonalStudyData(from: source)
        }
        #expect(try await library.highlightSets() == sets)
        #expect(try await library.verseHighlights(translationID: "T", reference: 1001001) == [saved])
        #expect(try await library.verseHighlights(translationID: "U", reference: 1001001).isEmpty)
        #expect(try await library.highlightThemes(setID: "Café").isEmpty)
        #expect(try await library.highlightThemes(setID: "Cafe\u{301}").isEmpty)
        #expect(try await library.personalDeletionLedger() == ledger)
    }

    private func compactHighlightTwins(in root: URL) async throws -> Data {
        let db = try await database(in: root, sql: """
            CREATE TABLE highlight_meta (
                id TEXT PRIMARY KEY, name TEXT, description TEXT, translation_id TEXT, created INTEGER, last_modified INTEGER
            );
            INSERT INTO highlight_meta VALUES ('Café', 'First', NULL, 'T', 1, 2),
                                              ('Cafe\u{301}', 'Second', NULL, 'U', 3, 4);
            CREATE TABLE highlights (
                id INTEGER PRIMARY KEY, ref INTEGER, sc INTEGER, ec INTEGER, style INTEGER, color TEXT
            );
            INSERT INTO highlights VALUES (1, 1001001, 0, 1, 0, NULL);
            """)
        return try LampZlib.compress(Data(contentsOf: db))
    }

    @Test func refusedSyncImportDoesNotCreateALibrary() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let source = root.appendingPathComponent("source.lamp")
        try await compactHighlightTwins(in: root).write(to: source)
        await #expect(throws: ambiguousSets) {
            try await library.importHighlightSetForSync(from: source, setID: "Café", moduleID: "source")
        }
        #expect(!FileManager.default.fileExists(atPath: library.rootURL.path))
    }

    @Test @MainActor func syncReportsTheRefusedFileWithoutLearningItsSet() async throws {
        let client = try LampSyncLibraryPassInstallChecksTests.Client()
        defer { client.remove() }
        _ = try await client.pass()
        // A set without a recorded module makes the pass discover mappings before installing.
        try await client.library.saveHighlightSet(.init(id: "local", name: "Here", translationID: "T"))
        let path = "Highlights/source.lamp"
        let data = try await compactHighlightTwins(in: client.root)
        _ = try await client.store.write(data, to: path, condition: .ifAbsent)
        let installed = try await client.pass()
        #expect(!installed.contains(path))
        #expect(client.lastOutcome?.failures == ["\(path): \(ambiguousSets.localizedDescription)"])
        #expect(try await client.library.highlightSets().map(\.id) == ["local"])
        let records = LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL)
        #expect(records.sources.values.allSatisfy { $0.highlightModuleIDsBySet["Café"] == nil })
    }

    private func twinModules(for client: LampSyncLibraryPassInstallChecksTests.Client) async throws -> [String: URL] {
        var files: [String: URL] = [:]
        for (module, id) in [("one", "Café"), ("two", "Cafe\u{301}")] {
            let folder = client.root.appendingPathComponent(module)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let db = try await database(in: folder, sql: """
                CREATE TABLE highlight_meta (id TEXT, name TEXT, translation_id TEXT);
                INSERT INTO highlight_meta VALUES ('\(id)', 'Set', 'T');
                CREATE TABLE highlights (id INTEGER, ref INTEGER, sc INTEGER, ec INTEGER, style INTEGER, color TEXT);
                INSERT INTO highlights VALUES (1, 1001001, 0, 1, 0, NULL);
                """)
            let path = "Highlights/\(module).lamp"
            let data = try LampZlib.compress(Data(contentsOf: db))
            let url = folder.appendingPathComponent("\(module).lamp")
            try data.write(to: url)
            files[path] = url
            _ = try await client.store.write(data, to: path, condition: .ifAbsent)
        }
        return files
    }

    @Test @MainActor func syncRefusesTwinSpellingsAcrossTwoModulesBeforeMergingEither() async throws {
        let client = try LampSyncLibraryPassInstallChecksTests.Client()
        defer { client.remove() }
        let files = try await twinModules(for: client)
        let side = LampSyncLibrarySide(library: client.library, workspace: client.root) { _ in Data() }
        let error = LampLibraryError.invalidPersonalContent("Highlights/two.lamp: \(ambiguousSets.localizedDescription)")
        await #expect(throws: error) { try await LampSyncHighlightModules.discover(in: client.store) }
        await #expect(throws: error) { try await side.reconcile(files) }
        #expect(try await client.library.highlightSets().isEmpty)
    }

    @Test(arguments: [false, true]) @MainActor
    func separateSyncInstallsReportTheConflictingFile(discovering: Bool) async throws {
        let client = try LampSyncLibraryPassInstallChecksTests.Client()
        defer { client.remove() }
        _ = try await client.pass()
        if discovering {
            try await client.library.saveHighlightSet(.init(id: "local", name: "Here", translationID: "T"))
        }
        _ = try await twinModules(for: client)
        let installed = try await client.pass()
        #expect(!installed.contains("Highlights/two.lamp"))
        #expect(client.lastOutcome?.failures.contains("Highlights/two.lamp: \(ambiguousSets.localizedDescription)") == true)
        let sets = try await client.library.highlightSets()
        #expect(!sets.contains { LampExactID.same($0.id, "Cafe\u{301}") })
    }

    @Test @MainActor func syncNamesTheRefusedFileWhenBothCopiesChanged() async throws {
        let client = try LampSyncLibraryPassInstallChecksTests.Client()
        defer { client.remove() }
        let path = try await client.holding(.highlights).path
        try await client.library.saveVerseHighlight(
            translationID: "KJVs", reference: 19_001_002, startOffset: 0, endOffset: 4, setID: "set-1"
        )
        let revision = try #require(try await client.store.revision(path: path))
        let data = try await compactHighlightTwins(in: client.root)
        _ = try await client.store.write(data, to: path, condition: .ifRevision(revision))
        let installed = try await client.pass()
        #expect(!installed.contains(path))
        let failure = try #require(client.lastOutcome?.failures.first)
        #expect(failure.contains(path))
        #expect(failure.contains(ambiguousSets.localizedDescription))
        #expect(try await client.library.highlightSets().map(\.id) == ["set-1"])
        #expect(client.store.body(at: path) == data)
    }
}
