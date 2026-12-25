import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

struct LampLibraryTests {
    /// Without editable modules, both projections agree with My Writing.
    @Test func thecheapIdentifierQueryNamesTheSameWritings() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-ids-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }
        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))

        #expect(try await library.personalDevotionalIDs().isEmpty)

        for title in ["First", "Second", "Third"] {
            _ = try await library.savePersonalDevotional(
                LampDevotional(
                    id: "", moduleID: "personal-devotionals", moduleName: "My Writing",
                    title: title, content: "Something written.", isEditable: true
                )
            )
        }
        let whole = Set(try await library.personalDevotionals().map(\.id))
        #expect(whole.count == 3)
        #expect(try await library.personalDevotionalIDs() == whole)
        #expect(Set(try await library.heldWritingIDs()) == whole)

        let gone = try #require(whole.first)
        try await library.deletePersonalDevotional(id: gone)
        #expect(try await library.personalDevotionalIDs() == whole.subtracting([gone]))
    }

    /// The dates the Mac's source-offload sweep runs on, asked for without
    /// reading every writing's body.
    @Test func thecheapDateQueryAgreesWithTheWritingsThemselves() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-dates-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }
        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))

        #expect(try await library.heldWritingModificationDates().isEmpty)

        for title in ["First", "Second"] {
            _ = try await library.savePersonalDevotional(
                LampDevotional(
                    id: "", moduleID: "personal-devotionals", moduleName: "My Writing",
                    title: title, content: "Something written.", isEditable: true
                )
            )
        }

        let dates = try await library.heldWritingModificationDates()
        let writings = try await library.personalDevotionals()
        #expect(dates.count == writings.count)
        for writing in writings {
            #expect(
                dates.first { $0.id == writing.id }?.modified == writing.lastModified,
                """
                The sweep decides whether to delete this Mac's only copy of a \
                source by this date, so it has to be the same date the writing \
                itself carries — to the second, which is all the column keeps.
                """
            )
        }

        let gone = try #require(writings.first?.id)
        try await library.deletePersonalDevotional(id: gone)
        #expect(try await library.heldWritingModificationDates().contains { $0.id == gone } == false)
    }

    /// Two ids that differ only in Unicode form keep a date each.
    ///
    /// Swift compares strings by canonical equivalence, so a dictionary keyed
    /// by id holds one of them — and each writing's workspace folder is named
    /// from its id's bytes, so the sweep would judge one writing by the
    /// other's date.
    @Test func idsThatDifferOnlyInUnicodeFormKeepTheirOwnDates() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-date-bytes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }
        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        let composed = "writing-\u{00E9}"
        let decomposed = "writing-e\u{0301}"
        #expect(composed == decomposed, "one string to Swift")
        #expect(Array(composed.utf8) != Array(decomposed.utf8), "two ids to SQLite")
        for (id, title) in [(composed, "One"), (decomposed, "Two")] {
            _ = try await library.savePersonalDevotional(
                LampDevotional(
                    id: id, moduleID: "personal-devotionals", moduleName: "My Writing",
                    title: title, content: "Something written.", isEditable: true
                )
            )
        }

        let dates = try await library.heldWritingModificationDates()
        #expect(
            dates.filter { $0.id == composed }.count == 2,
            "both rows come back, rather than one overwriting the other"
        )
    }

    /// A held save's check reads one writing's date from the index, not its
    /// row: by the primary key it walked a long writing's body pages inside
    /// the write, 98 page-cache hits against 2 for a 300 KB writing.
    @Test func aHeldSavesCheckNeverReadsTheWritingsBody() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-held-plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }
        let root = fixtureURL.appendingPathComponent("Library")
        let library = LampLibrary(rootURL: root)
        _ = try await library.savePersonalDevotional(
            LampDevotional(
                id: "W", moduleID: "personal-devotionals", moduleName: "My Writing",
                title: "Something", content: String(repeating: "x", count: 15_000),
                isEditable: true
            )
        )

        let queue = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        let indexSQL = try await queue.read { db in
            try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE name = 'idx_personal_devotionals_modified'")
        }
        #expect(try #require(indexSQL).contains("--") == false)
        let plan = try await queue.read { db in
            try String.fetchAll(
                db,
                sql: "EXPLAIN QUERY PLAN " + LampLibrary.heldWritingRevisionStatement,
                arguments: ["W"],
                adapter: ColumnMapping(["0": "detail"])
            )
        }.joined(separator: " / ")
        #expect(plan.contains("COVERING INDEX idx_personal_devotionals_modified"), "The plan is “\(plan)”.")
    }

    @Test(arguments: [LampLibrary.personalDevotionalDatesStatement, LampLibrary.heldWritingDatesStatement])
    func thewritingDateQueryNeverReadsAwritingsBody(statement: String) async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-date-plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }
        let root = fixtureURL.appendingPathComponent("Library")
        let library = LampLibrary(rootURL: root)
        _ = try await library.savePersonalDevotional(
            LampDevotional(
                id: "", moduleID: "personal-devotionals", moduleName: "My Writing",
                title: "Something", content: String(repeating: "x", count: 15_000),
                isEditable: true
            )
        )

        let queue = try DatabaseQueue(
            path: root.appendingPathComponent("UserData.sqlite").path
        )
        let plan = try await queue.read { db in
            try String.fetchAll(
                db,
                sql: "EXPLAIN QUERY PLAN " + statement,
                adapter: ColumnMapping(["0": "detail"])
            )
        }.joined(separator: " / ")
        #expect(
            plan.contains("COVERING INDEX"),
            """
            The plan is “\(plan)”. Without a covering index this is a scan of \
            the table, which walks each writing's body to reach the date at the \
            end of its row.
            """
        )
    }

    @Test func commentarySeriesUsesItsOwnNameInsteadOfTheFirstBookTitle() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-series-metadata-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("TEST_SERIES.lamp")
        _ = try LampModuleCompiler().compile(data: Data(#"""
        {"meta":{"schemaVersion":"2.2","seriesAbbrev":"NIC","seriesFull":"New International Commentary","title":"Commentary on Genesis"},
         "book":"Gen","bookNumber":1,"chapters":[{"chapter":1,"verses":[{"sv":1001001,"commentary":{"text":"A comment"}}]}]}
        """#.utf8), sourceFilename: "TEST_SERIES.json", destinationURL: archiveURL)
        let databaseURL = root.appendingPathComponent("source.sqlite")
        let data = try LampZlib.decompress(Data(contentsOf: archiveURL))
        try data.write(to: databaseURL)
        let queue = try DatabaseQueue(path: databaseURL.path)
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE series_meta (
                    id TEXT, name TEXT, abbreviation TEXT, description TEXT, editor TEXT,
                    publisher TEXT, testament TEXT, language TEXT, website TEXT,
                    editor_preface_json TEXT, introduction_json TEXT, abbreviations_json TEXT,
                    bibliography_json TEXT, volumes_json TEXT
                );
                INSERT INTO series_meta (id,name,abbreviation,language)
                VALUES ('TEST_SERIES','New International Commentary','NIC','english');
                """)
        }
        try (LampZlib.compress(Data(contentsOf: databaseURL))).write(to: archiveURL)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let module = try await library.install(from: archiveURL)
        #expect(module.id == "TEST_SERIES")
        #expect(module.name == "New International Commentary")
        #expect(module.abbreviation == "NIC")
        #expect(try await library.commentary(bookNumber: 1, chapterNumber: 1).count == 1)
    }

    /// A commentary carrying the columns and the table a richer format adds
    /// is still installed, read and found by what reads commentary today.
    ///
    /// The richer format (Documentation/RichModulesPlan.md) adds
    /// `commentary_units.blocks_json` and `declared_id`,
    /// `commentary_books.media_json` and a `commentary_front_matter` table, and keeps a text projection in the
    /// columns that are read now. That only works if a reader that knows none
    /// of them is unbothered by them: the import check must not refuse them,
    /// and the read and the search must not trip on them.
    @Test func acommentaryWithTheRicherFormatsAdditionsStillReads() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-rich-commentary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("RICH_Gen.lamp")
        _ = try LampModuleCompiler().compile(data: Data(#"""
        {"meta":{"schemaVersion":"2.2","id":"RICH_Gen","seriesAbbrev":"RICH","seriesFull":"Rich Notes","title":"Notes on Genesis"},
         "book":"Gen","bookNumber":1,"chapters":[{"chapter":1,
           "sections":[{"id":"creation","title":"Creation","sv":1001001,"ev":1001031}],
           "verses":[{"sv":1001001,"commentary":{"text":"The firmament divides the waters."}}]}]}
        """#.utf8), sourceFilename: "RICH_Gen.json", destinationURL: archiveURL)
        let databaseURL = root.appendingPathComponent("source.sqlite")
        try (LampZlib.decompress(Data(contentsOf: archiveURL))).write(to: databaseURL)
        let queue = try DatabaseQueue(path: databaseURL.path)
        try await queue.write { db in
            // Added only where the compiler has not made them already, so the
            // check is of reading them, not of what the compiler writes.
            // Found by Codex.
            if try !db.columns(in: "commentary_units").contains(where: { $0.name == "blocks_json" }) {
                try db.execute(sql: "ALTER TABLE commentary_units ADD COLUMN blocks_json TEXT")
            }
            if try !db.columns(in: "commentary_books").contains(where: { $0.name == "media_json" }) {
                try db.execute(sql: "ALTER TABLE commentary_books ADD COLUMN media_json TEXT")
            }
            if try !db.columns(in: "commentary_units").contains(where: { $0.name == "declared_id" }) {
                try db.execute(sql: "ALTER TABLE commentary_units ADD COLUMN declared_id TEXT")
            }
            try db.execute(sql: "UPDATE commentary_units SET declared_id = 'creation' WHERE unit_type = 'section'")
            try db.execute(sql: """
                UPDATE commentary_units SET blocks_json = '[{"type":"paragraph","content":{"text":"The firmament divides the waters."}}]'
                    WHERE unit_type = 'verse';
                UPDATE commentary_books SET media_json = '[{"id":"m1","type":"image","filename":"gen/m1.jpg"}]';
                CREATE TABLE IF NOT EXISTS commentary_front_matter (
                    id TEXT PRIMARY KEY, module_id TEXT NOT NULL, book_number INTEGER NOT NULL,
                    section_id TEXT NOT NULL, parent_id TEXT, title TEXT NOT NULL,
                    depth INTEGER NOT NULL, order_index INTEGER NOT NULL,
                    blocks_json TEXT NOT NULL, search_text TEXT NOT NULL DEFAULT ''
                );
                CREATE VIRTUAL TABLE IF NOT EXISTS commentary_front_matter_fts USING fts5(
                    title, search_text, content='commentary_front_matter', content_rowid='rowid'
                );
                """)
        }
        try queue.close()
        try (LampZlib.compress(Data(contentsOf: databaseURL))).write(to: archiveURL)

        _ = try LampPortableModuleInspector.inspect(
            compressedData: try Data(contentsOf: archiveURL), requireImportSchema: true
        )
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let module = try await library.install(from: archiveURL)
        #expect(module.kind == .commentary)
        let read = try await library.commentary(bookNumber: 1, chapterNumber: 1)
        // The section that carries a declared id comes back too: a reader
        // that dropped it would pass every check on the note. Found by Codex.
        #expect(read.contains { $0.unitType == "section" && $0.title == "Creation" }, "read \(read.map(\.unitType))")
        let entries = read.filter { $0.unitType == "verse" }
        #expect(entries.count == 1)
        // Which column a reader that knows `blocks_json` takes its words from
        // is step 6's to test; this one holds a reader that knows neither.
        // The note's words, from the projection kept in `commentary_json`:
        // a unit read back blank would still be counted, and still found by
        // its separate search text. Found by Codex, reviewing the test.
        #expect(entries.first?.commentary?.contains("The firmament divides the waters.") == true,
                "read \(entries.first?.commentary ?? "nothing")")
        let found = try await library.searchModules(query: "firmament", kinds: [.commentary])
        #expect(found.count == 1, "found \(found)")
    }

    /// A series compiled in core installs, reads volume by volume and is
    /// found by search, as one the modules repository's Python wrote is.
    @Test func aseriesCompiledInCoreInstallsAndReads() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-core-series-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("volumes"), withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(#"""
        {"meta":{"schemaVersion":"1.0","id":"PAIR","type":"commentary-series","name":"Paired Notes","abbreviation":"PR"},
         "volumes":[{"id":"PR_Gen","book":"Gen","bookNumber":1},{"id":"PR_Exod","book":"Exod","bookNumber":2}]}
        """#.utf8).write(to: root.appendingPathComponent("series.json"))
        for (id, book, number, words) in [
            ("PR_Gen", "Gen", 1, "The firmament divides the waters."),
            ("PR_Exod", "Exod", 2, "The bush burned and was not consumed."),
        ] {
            try Data(#"""
            {"meta":{"schemaVersion":"2.2","id":"\#(id)","type":"commentary","seriesAbbrev":"PR","seriesFull":"Paired Notes","title":"Notes on \#(book)"},
             "book":"\#(book)","bookNumber":\#(number),"chapters":[{"chapter":1,"verses":[{"sv":\#(number * 1_000_000 + 1_001),"commentary":{"text":"\#(words)"}}]}]}
            """#.utf8).write(to: root.appendingPathComponent("volumes/\(id).json"))
        }
        let built = try LampModuleCompiler().compileSeries(
            seriesURL: root.appendingPathComponent("series.json"),
            volumesDirectory: root.appendingPathComponent("volumes", isDirectory: true)
        )
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let module = try await library.install(from: built.outputURL)
        #expect(module.id == "PAIR")
        #expect(module.kind == .commentary)
        #expect(module.name == "Paired Notes")
        #expect(try await library.commentary(bookNumber: 1, chapterNumber: 1).first?.commentary?.contains("firmament") == true)
        #expect(try await library.commentary(bookNumber: 2, chapterNumber: 1).first?.commentary?.contains("bush") == true)
        #expect(try await library.searchModules(query: "consumed", kinds: [.commentary]).count == 1)
    }

    @Test func installsLegacyCompactHighlightsWithoutUsingSetIDAsModuleID() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-legacy-highlight-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("source.sqlite")
        let archiveURL = root.appendingPathComponent("highlight-module.lamp")
        let queue = try DatabaseQueue(path: databaseURL.path)
        try await queue.write { db in
            try db.execute(sql: "CREATE TABLE highlight_meta (id TEXT, name TEXT, translation_id TEXT)")
            try db.execute(sql: "INSERT INTO highlight_meta VALUES ('set-uuid', 'My Set', 'TEST')")
            try db.execute(sql: """
                CREATE TABLE highlights (
                    id INTEGER, ref INTEGER, sc INTEGER, ec INTEGER, style INTEGER, color TEXT
                )
                """)
            try db.execute(sql: "INSERT INTO highlights VALUES (1, 43003016, 0, 4, 0, 'FFCC00')")
            try db.execute(sql: "INSERT INTO highlights VALUES (2, 43003000, 0, 4, 0, 'FFCC00')")
            try db.execute(sql: "INSERT INTO highlights VALUES (3, 43002999, 0, 4, 0, 'FFCC00')")
        }
        let archive = try LampZlib.compress(Data(contentsOf: databaseURL))
        try archive.write(to: archiveURL)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let installed = try await library.install(from: archiveURL)
        #expect(installed.id == "highlight-module")
        #expect(installed.kind == .highlights)
        let highlights = try await library.moduleVerseHighlights(
            moduleID: "highlight-module", reference: 43_003_016
        )
        #expect(highlights.first?.setID == "set-uuid")
        let chapter = try await library.moduleVerseHighlights(
            moduleID: "highlight-module", bookNumber: 43, chapterNumber: 3
        )
        #expect(chapter.map(\.reference) == [43_003_000, 43_003_016])
    }

    @Test func personalStudyImportRejectsForeignOwnedArchiveRows() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-personal-ownership-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let source = LampLibrary(rootURL: root.appendingPathComponent("Source"))
        let target = LampLibrary(rootURL: root.appendingPathComponent("Target"))
        try await source.saveVerseNote(LampVerseNote(
            id: "personal-notes:43003016", reference: 43_003_016,
            content: "Remote note", lastModified: Date(timeIntervalSince1970: 1_700_000_000)
        ), preserveLastModified: true)
        _ = try await source.saveVerseHighlight(
            translationID: "TEST", reference: 43_003_016,
            startOffset: 0, endOffset: 4, color: "#ffcc00"
        )

        for (module, corruptSQL) in [
            (LampPersonalModule.notes, "UPDATE note_entries SET module_id = 'foreign'"),
            (LampPersonalModule.highlights, "UPDATE module_meta SET id = 'foreign'")
        ] {
            let archiveURL = root.appendingPathComponent("\(module.id).lamp")
            let databaseURL = root.appendingPathComponent("\(module.id).sqlite")
            try await source.exportPersonalModule(module, format: .lamp, to: archiveURL)
            let databaseData = try LampZlib.decompress(Data(contentsOf: archiveURL))
            try databaseData.write(to: databaseURL)
            let queue = try DatabaseQueue(path: databaseURL.path)
            try await queue.write { db in
                try db.execute(sql: corruptSQL)
            }
            let corruptArchive = try LampZlib.compress(Data(contentsOf: databaseURL))
            try corruptArchive.write(to: archiveURL)

            await #expect(throws: LampPortableModuleInspector.InspectionError.self) {
                _ = try await target.importPersonalStudyData(from: archiveURL)
            }
        }
        #expect(try await target.verseNotes(reference: 43_003_016).isEmpty)
        #expect(try await target.verseHighlights(
            translationID: "TEST", reference: 43_003_016
        ).isEmpty)

        // Mac downloads into a temporary filename. A legacy notes archive
        // without module_format must use module_meta rather than that name.
        let legacyURL = root.appendingPathComponent("random-download-name.lamp")
        let legacyDatabaseURL = root.appendingPathComponent("legacy-notes.sqlite")
        try await source.exportPersonalModule(.notes, format: .lamp, to: legacyURL)
        let legacyData = try LampZlib.decompress(Data(contentsOf: legacyURL))
        try legacyData.write(to: legacyDatabaseURL)
        let legacyQueue = try DatabaseQueue(path: legacyDatabaseURL.path)
        try await legacyQueue.write { db in
            try db.execute(sql: "DROP TABLE module_format")
        }
        let legacyArchive = try LampZlib.compress(Data(contentsOf: legacyDatabaseURL))
        try legacyArchive.write(to: legacyURL)
        #expect(try await target.importPersonalStudyData(from: legacyURL).importedCount == 1)
        #expect(try await target.verseNotes(reference: 43_003_016).first?.content == "Remote note")
    }

    private func installSelectedDictionary(at root: URL) async throws -> LampLibrary {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let sourceURL = root.appendingPathComponent("source.sqlite")
        let archiveURL = root.appendingPathComponent("selected.lamp")
        let queue = try DatabaseQueue(path: sourceURL.path)
        try await queue.write { db in
            try db.execute(sql: "CREATE TABLE module_format (module_id TEXT, module_type TEXT)")
            try db.execute(sql: "INSERT INTO module_format VALUES ('selected', 'dictionary')")
            try db.execute(sql: "CREATE TABLE module_metadata (id TEXT, name TEXT, language TEXT)")
            try db.execute(sql: "INSERT INTO module_metadata VALUES ('selected', 'Installed dictionary', 'en')")
            try db.execute(sql: "CREATE TABLE dictionary_entries (id TEXT, module_id TEXT)")
            try db.execute(sql: "INSERT INTO dictionary_entries VALUES ('selected:G1', 'selected')")
        }
        try (LampZlib.compress(Data(contentsOf: sourceURL))).write(to: archiveURL)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archiveURL)
        return library
    }

    private func withInstalledDatabase(_ check: (LampLibrary, URL) throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-probe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await installSelectedDictionary(at: root)
        let url = try #require(library.installedDatabaseURL(moduleID: "selected"))
        try check(library, url)
    }

    @Test func databaseProbeMissingEntry() async throws {
        try await withInstalledDatabase { library, url in
            try FileManager.default.removeItem(at: url)
            #expect(try !library.installedDatabaseExists(moduleID: "selected"))
        }
    }

    @Test func databaseProbePresentEntry() async throws {
        try await withInstalledDatabase { (library, _) throws in
            #expect(try library.installedDatabaseExists(moduleID: "selected"))
        }
    }

    @Test func databaseProbeUnreadableEntry() async throws {
        try await withInstalledDatabase { library, url in
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
            #expect(try library.installedDatabaseExists(moduleID: "selected"))
        }
    }

    @Test func databaseProbeDanglingLink() async throws {
        try await withInstalledDatabase { library, url in
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "missing")
            #expect(try library.installedDatabaseExists(moduleID: "selected"))
        }
    }

    @Test(.enabled(if: geteuid() != 0, "root can search a directory without execute permission"))
    func databaseProbeDeniedSearch() async throws {
        try await withInstalledDatabase { library, url in
            let folder = url.deletingLastPathComponent().path
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: folder)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
            let error = #expect(throws: LampLibrary.InstalledDatabaseLookupError.self) {
                try library.installedDatabaseExists(moduleID: "selected")
            }
            #expect(error?.code == EACCES)
        }
    }

    @Test func databaseProbeNonDirectory() async throws {
        try await withInstalledDatabase { library, url in
            let folder = url.deletingLastPathComponent()
            try FileManager.default.removeItem(at: folder)
            try Data().write(to: URL(fileURLWithPath: folder.path, isDirectory: false))
            let error = #expect(throws: LampLibrary.InstalledDatabaseLookupError.self) {
                try library.installedDatabaseExists(moduleID: "selected")
            }
            #expect(error?.code == ENOTDIR)
        }
    }

    @Test func databaseProbeMissingFolder() async throws {
        try await withInstalledDatabase { library, url in
            let folder = url.deletingLastPathComponent()
            try FileManager.default.removeItem(at: folder)
            #expect(try !library.installedDatabaseExists(moduleID: "selected"))
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }
    }

    @Test func databaseProbeAgreesWithInventory() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-probe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await installSelectedDictionary(at: root)
        let files = try await library.installedModuleFiles()
        #expect(files.map(\.module.id) == ["selected"])
        for file in files {
            #expect(try library.installedDatabaseExists(moduleID: file.module.id))
        }

        let url = try #require(library.installedDatabaseURL(moduleID: "selected"))
        let temporary = root.appendingPathComponent("renamed")
        try FileManager.default.moveItem(at: url, to: temporary)
        try FileManager.default.moveItem(at: temporary, to: url.deletingPathExtension().appendingPathExtension("SQLITE"))
        #expect(try await library.installedModuleFiles().isEmpty)
    }

    @Test func installedDatabaseOpensReadOnlyAtItsStorageKey() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-database-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await installSelectedDictionary(at: root)
        #expect(library.installedDatabaseURL(moduleID: "missing") == nil)
        let file = try #require(try await library.installedModuleFiles().first)
        let url = try #require(library.installedDatabaseURL(moduleID: "selected"))
        #expect(url == library.rootURL.appendingPathComponent("Databases")
            .appendingPathComponent(file.fileURL.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("sqlite"))

        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        let count = try await queue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM dictionary_entries WHERE module_id = 'selected'")
        }
        #expect(count == 1)
        try queue.close()
        try FileManager.default.removeItem(at: url)
        #expect(library.installedDatabaseURL(moduleID: "selected") == nil)
    }

    @Test func installedDatabaseLookupNeedsNoArchive() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-no-archive-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await installSelectedDictionary(at: root)
        let file = try #require(try await library.installedModuleFiles().first)
        let url = try #require(library.installedDatabaseURL(moduleID: "selected"))
        try FileManager.default.removeItem(at: file.fileURL)
        let reopened = LampLibrary(rootURL: library.rootURL)
        #expect(reopened.installedDatabaseURL(moduleID: "selected") == url)
    }

    /// A per-file sync needs each module's kind and file, and places it by
    /// its ID: the file on disk is named by the library's storage key.
    @Test func anInstalledModuleIsListedWithItsFileAndSyncPath() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-module-files-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await installSelectedDictionary(at: root)

        let files = try await library.installedModuleFiles()
        #expect(files.map(\.module.id) == ["selected"])
        let file = try #require(files.first)
        #expect(file.module.kind == .dictionary && !file.module.isBundled)
        #expect(FileManager.default.fileExists(atPath: file.fileURL.path))
        #expect(file.fileURL.lastPathComponent != "selected.lamp")
        #expect(try file.syncPath() == "Dictionaries/selected.lamp")
    }

    /// A module is read from the file its storage key names. A copy under
    /// another name is never opened, and listing it gave sync two files for
    /// one module, of which it published the first: the user's NAS kept an
    /// old NIC for a week that way, while the Mac read the new one.
    @Test func amoduleCopyUnderAnotherNameIsNotPartOfTheLibrary() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-module-strays-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        func archive(named name: String) async throws -> (database: URL, archive: URL) {
            let databaseURL = root.appendingPathComponent("\(UUID().uuidString).sqlite")
            let queue = try DatabaseQueue(path: databaseURL.path)
            try await queue.write { db in
                try db.execute(sql: "CREATE TABLE module_format (module_id TEXT, module_type TEXT)")
                try db.execute(sql: "INSERT INTO module_format VALUES ('selected', 'dictionary')")
                try db.execute(sql: "CREATE TABLE module_metadata (id TEXT, name TEXT, language TEXT)")
                try db.execute(sql: "INSERT INTO module_metadata VALUES ('selected', ?, 'en')", arguments: [name])
                try db.execute(sql: "CREATE TABLE dictionary_entries (id TEXT, module_id TEXT)")
                try db.execute(sql: "INSERT INTO dictionary_entries VALUES ('selected:G1', 'selected')")
            }
            try queue.close()
            let archiveURL = databaseURL.deletingPathExtension().appendingPathExtension("lamp")
            try (LampZlib.compress(Data(contentsOf: databaseURL)))
                .write(to: archiveURL)
            return (databaseURL, archiveURL)
        }
        let libraryURL = root.appendingPathComponent("Library")
        let library = LampLibrary(rootURL: libraryURL)
        _ = try await library.install(from: try await archive(named: "Installed dictionary").archive)
        let installed = try #require(try await library.installedModuleFiles().first)

        // An older copy of the same module, left under a name that is not its key.
        let older = try await archive(named: "Older dictionary")
        let stray = String(repeating: "0", count: 64)
        try FileManager.default.copyItem(
            at: older.database,
            to: libraryURL.appendingPathComponent("Databases/\(stray).sqlite")
        )
        try FileManager.default.copyItem(
            at: older.archive,
            to: libraryURL.appendingPathComponent("Modules/\(stray).lamp")
        )

        let files = try await library.installedModuleFiles()
        #expect(files.map(\.fileURL.lastPathComponent) == [installed.fileURL.lastPathComponent],
                "sync was handed a second file for one module")
        #expect(try await library.installedModules().map(\.name) == ["Installed dictionary"])

        try await library.remove(moduleID: "selected")
        #expect(try await library.installedModules().isEmpty,
                "removed, and still listed from a copy nothing opens")
    }

    @Test func installRejectsForeignOwnedRowsBeforeReplacingModule() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-owned-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.sqlite")
        let archiveURL = root.appendingPathComponent("selected.lamp")
        let queue = try DatabaseQueue(path: sourceURL.path)
        try await queue.write { db in
            try db.execute(sql: "CREATE TABLE module_format (module_id TEXT, module_type TEXT)")
            try db.execute(sql: "INSERT INTO module_format VALUES ('selected', 'dictionary')")
            try db.execute(sql: "CREATE TABLE module_metadata (id TEXT, name TEXT, language TEXT)")
            try db.execute(sql: "INSERT INTO module_metadata VALUES ('selected', 'Installed dictionary', 'en')")
            try db.execute(sql: "CREATE TABLE dictionary_entries (id TEXT, module_id TEXT)")
            try db.execute(sql: "INSERT INTO dictionary_entries VALUES ('selected:G1', 'selected')")
        }
        let installedArchive = try LampZlib.compress(Data(contentsOf: sourceURL))
        try installedArchive.write(to: archiveURL)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archiveURL)

        try await queue.write { db in
            try db.execute(sql: "UPDATE dictionary_entries SET module_id = 'foreign'")
        }
        let mixedArchive = try LampZlib.compress(Data(contentsOf: sourceURL))
        try mixedArchive.write(to: archiveURL)
        await #expect(throws: LampPortableModuleInspector.InspectionError.self) {
            _ = try await library.install(from: archiveURL)
        }
        let installedURL = try #require(FileManager.default.contentsOfDirectory(
            at: library.rootURL.appendingPathComponent("Modules", isDirectory: true),
            includingPropertiesForKeys: nil
        ).first { $0.pathExtension == "lamp" })
        #expect(try Data(contentsOf: installedURL) == installedArchive)
        #expect(try await library.installedModules().first?.name == "Installed dictionary")
    }

    @Test func equalTimePersonalEditsStopPortableImport() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-equal-time-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }
        let source = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Source"))
        let target = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Target"))
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)

        try await source.saveVerseNote(LampVerseNote(
            id: "personal-notes:43003016",
            reference: 43_003_016,
            content: "remote note",
            lastModified: timestamp
        ), preserveLastModified: true)
        try await target.saveVerseNote(LampVerseNote(
            id: "personal-notes:43003016",
            reference: 43_003_016,
            content: "local note",
            lastModified: timestamp
        ), preserveLastModified: true)
        let noteDocument = try await source.personalNotesDocument(bookNumber: 43)
        let noteURL = fixtureURL.appendingPathComponent(noteDocument.suggestedJSONFilename)
        try noteDocument.jsonData.write(to: noteURL)
        do {
            _ = try await target.importPersonalStudyData(from: noteURL)
            Issue.record("Equal-time note edits must stop the import")
        } catch LampLibraryError.importConflict(_) {
            #expect(try await target.verseNotes(reference: 43_003_016).first?.content == "local note")
        }

        let remoteDevotional = LampDevotional(
            id: "equal-time-devotional",
            moduleID: "personal-devotionals",
            moduleName: "My Writing",
            title: "Remote title",
            content: "Same body",
            created: timestamp,
            lastModified: timestamp
        )
        let localDevotional = LampDevotional(
            id: "equal-time-devotional",
            moduleID: "personal-devotionals",
            moduleName: "My Writing",
            title: "Local title",
            content: "Same body",
            created: timestamp,
            lastModified: timestamp
        )
        try await source.savePersonalDevotional(remoteDevotional, preserveLastModified: true)
        try await target.savePersonalDevotional(localDevotional, preserveLastModified: true)
        let devotionalDocument = try await source.personalDevotionalDocument(id: remoteDevotional.id)
        let devotionalURL = fixtureURL.appendingPathComponent(devotionalDocument.suggestedJSONFilename)
        try devotionalDocument.jsonData.write(to: devotionalURL)
        do {
            _ = try await target.importPersonalDevotional(from: devotionalURL)
            Issue.record("Equal-time devotional edits must stop the import")
        } catch LampLibraryError.importConflict(_) {
            #expect(try await target.personalDevotionals().first?.title == "Local title")
        }
    }

    @Test func importsPersonalNotesAndDevotionalsFromMarkdown() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-markdown-import-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }
        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))

        let notesURL = fixtureURL.appendingPathComponent("John.md")
        try Data(#"""
        ---
        book: John
        ---

        ## Chapter 1

        ### 1:1

        **Title:** First note

        The Word is eternal.

        A note[^one].

        ### Footnotes

        Some further reflection about the note.

        ### Verses 2-3

        The Word is with God and creates.

        ### Footnotes

        - **two:** A second footnote.

        ---

        [^one]: An explanatory footnote.
        """#.utf8).write(to: notesURL)
        let notesResult = try await library.importPersonalMarkdown(from: notesURL, as: .notes)
        #expect(notesResult.importedCount == 2)
        let notes = try await library.verseNotes(bookNumber: 43, chapterNumber: 1)
        #expect(notes.map(\.reference) == [43_001_001, 43_001_002])
        #expect(notes.first?.title == "First note")
        #expect(notes.last?.verseReferences == [43_001_002, 43_001_003])
        #expect(notes.first?.content.contains("A note[^one].") == true)
        #expect(notes.first?.content.contains("Some further reflection") == true)
        #expect(notes.first?.footnotes.first?.content == "An explanatory footnote.")
        #expect(notes.last?.footnotes.first?.content == "A second footnote.")

        let devotionalURL = fixtureURL.appendingPathComponent("hope.md")
        try Data(#"""
        ---
        title: Living Hope
        date: 08-09
        tags: hope, grace
        author: A Reader
        series:
          id: "daily"
          name: "Daily Hope"
          order: 2
        keyScriptures:
          - ref: "John 1:1"
            sv: 43001001
            ev: 43001002
        ---

        Hope does not disappoint.
        """#.utf8).write(to: devotionalURL)
        let devotionalResult = try await library.importPersonalMarkdown(
            from: devotionalURL,
            as: .devotionals
        )
        #expect(devotionalResult.importedCount == 1)
        let devotionals = try await library.personalDevotionals()
        #expect(devotionals.first?.title == "Living Hope")
        #expect(devotionals.first?.author == "A Reader")
        #expect(devotionals.first?.tags == ["hope", "grace"])
        #expect(devotionals.first?.seriesName == "Daily Hope")
        #expect(devotionals.first?.seriesOrder == 2)
        #expect(devotionals.first?.keyScriptures.first?.startReference == 43_001_001)
        #expect(devotionals.first?.content == "Hope does not disappoint.")
    }

    @Test func importsRichDevotionalMarkdownMetadata() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-rich-markdown-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }
        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        let sourceURL = fixtureURL.appendingPathComponent("writing.md")
        try Data(#"""
        # My Writing

        ## Morning Hope

        *Beginning well*

        **Author:** A Reader | **Date:** 2026-08-03 | **Tags:** hope, morning | **Category:** reflection | **Series:** Daily Hope | **Series Order:** 1

        **Scripture:** John 1:1

        > **Summary:** God gives hope.

        Begin the day remembering creation.

        ### Footnotes

        [^one]: A footnote.
        """#.utf8).write(to: sourceURL)
        let imported = try await library.importPersonalMarkdown(from: sourceURL, as: .devotionals)
        #expect(imported.importedCount == 1)
        let entry = try #require(try await library.personalDevotionals().first)
        #expect(entry.title == "Morning Hope")
        #expect(entry.subtitle == "Beginning well")
        #expect(entry.author == "A Reader")
        #expect(entry.date == "2026-08-03")
        #expect(entry.tags == ["hope", "morning"])
        #expect(entry.category == "reflection")
        #expect(entry.seriesName == "Daily Hope")
        #expect(entry.seriesOrder == 1)
        #expect(entry.keyScriptures.first?.startReference == 43_001_001)
        #expect(entry.summary == "God gives hope.")
        #expect(entry.content == "Begin the day remembering creation.")
        #expect(entry.footnotes == "[^one]: A footnote.")
    }

    @Test func roundTripsRichMultiDevotionalMarkdownWithBodyHeadings() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-rich-markdown-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LampLibrary(rootURL: root.appendingPathComponent("Source"))
        try await source.savePersonalDevotional(LampDevotional(
            id: "rich-writing",
            moduleID: LampPersonalModule.writing.id,
            moduleName: LampPersonalModule.writing.name,
            title: "Morning Hope",
            subtitle: "Beginning well",
            author: "A Reader",
            date: "2026-08-03",
            tags: ["hope", "morning"],
            category: "reflection",
            seriesName: "Daily Hope",
            seriesOrder: 1,
            keyScriptures: [LampScriptureLink(
                text: "John 1:1", startReference: 43_001_001
            )],
            summary: "God gives hope.",
            content: "Opening paragraph.[^one]\n\n## A body heading\n\nMore detail.",
            footnotes: "[^one]: A footnote."
        ))
        try await source.savePersonalDevotional(LampDevotional(
            id: "second-writing",
            moduleID: LampPersonalModule.writing.id,
            moduleName: LampPersonalModule.writing.name,
            title: "Evening Peace",
            content: "A second entry."
        ))
        let url = root.appendingPathComponent("writing.md")
        try await source.exportPersonalModule(.writing, format: .markdown, to: url)
        let markdown = try String(contentsOf: url, encoding: .utf8)
        #expect(markdown.contains("## A body heading"))

        let target = LampLibrary(rootURL: root.appendingPathComponent("Target"))
        #expect(try await target.importPersonalMarkdown(from: url, as: .devotionals)
            .importedCount == 2)
        let entries = try await target.personalDevotionals()
        let rich = try #require(entries.first { $0.title == "Morning Hope" })
        #expect(rich.subtitle == "Beginning well")
        #expect(rich.author == "A Reader")
        #expect(rich.date == "2026-08-03")
        #expect(rich.tags == ["hope", "morning"])
        #expect(rich.category == "reflection")
        #expect(rich.seriesName == "Daily Hope")
        #expect(rich.seriesOrder == 1)
        #expect(rich.keyScriptures.first?.startReference == 43_001_001)
        #expect(rich.summary == "God gives hope.")
        #expect(rich.content.contains("## A body heading"))
        // Exported Markdown numbers footnotes by the order they are first
        // referred to, so an exported document reads 1, 2, 3 whatever the
        // writing labelled them. The label is the writer's shorthand; the
        // number is what a reader is shown, so the number is what travels.
        #expect(rich.content.contains("Opening paragraph.[^1]"))
        #expect(rich.footnotes == "[^1]: A footnote.")
    }

    @Test func planCalendarRoundTripsStableLeapDaySlots() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))

        let augustSixth = try #require(LampPlanCalendar.date(
            forDayNumber: 219,
            year: 2026,
            calendar: calendar
        ))
        #expect(calendar.dateComponents([.year, .month, .day], from: augustSixth)
            == DateComponents(year: 2026, month: 8, day: 6))
        #expect(LampPlanCalendar.dayNumber(for: augustSixth, calendar: calendar) == 219)

        #expect(LampPlanCalendar.date(forDayNumber: 60, year: 2026, calendar: calendar) == nil)
        let marchFirst = try #require(LampPlanCalendar.date(
            forDayNumber: 61,
            year: 2026,
            calendar: calendar
        ))
        #expect(calendar.dateComponents([.month, .day], from: marchFirst)
            == DateComponents(month: 3, day: 1))

        let leapDay = try #require(LampPlanCalendar.date(
            forDayNumber: 60,
            year: 2024,
            calendar: calendar
        ))
        #expect(calendar.dateComponents([.month, .day], from: leapDay)
            == DateComponents(month: 2, day: 29))
        #expect(LampPlanCalendar.dayNumber(for: leapDay, calendar: calendar) == 60)
    }

    /// A search across translations named one by one, as the Mac names every
    /// one installed, hears from each rather than filling from the first; and
    /// what one translation doesn't use passes to the next.
    @Test func aSearchAcrossNamedTranslationsHearsFromEach() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-library-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }
        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))

        for (id, verses) in [("AAA", 4), ("BBB", 4), ("CCC", 0)] {
            let words = (1...4).map { verse in
                let text = verse <= verses ? "light number \(verse)" : "dark number \(verse)"
                return #"{"v": \#(verse), "content": {"text": "\#(text)", "annotations": [{"type": "strongs", "start": 0, "end": 5, "data": {"strongs": "G5457"}}]}}"#
            }
            let moduleURL = fixtureURL.appendingPathComponent("\(id).lamp")
            _ = try LampModuleCompiler().compile(
                data: Data(#"""
                {
                  "meta": {"schemaVersion": "1.0", "id": "\#(id)", "type": "translation", "name": "\#(id)", "abbreviation": "\#(id)", "language": "en"},
                  "books": [{
                    "id": "John", "name": "John", "number": 43, "testament": "NT",
                    "chapters": [{"chapter": 1, "verses": [\#(words.joined(separator: ","))]}]
                  }]
                }
                """#.utf8),
                sourceFilename: "\(id).json",
                destinationURL: moduleURL
            )
            _ = try await library.install(from: moduleURL)
        }

        let named: Set<String> = ["AAA", "BBB", "CCC"]
        let found = try await library.searchTranslations(query: "light", moduleIDs: named, limit: 4)
        #expect(Dictionary(grouping: found, by: \.translationID).mapValues(\.count) == ["AAA": 2, "BBB": 2])
        let byStrongs = try await library.searchTranslationsByStrongs(key: "G5457", moduleIDs: named, limit: 6)
        #expect(Dictionary(grouping: byStrongs, by: \.translationID).mapValues(\.count) == ["AAA": 2, "BBB": 2, "CCC": 2])
        #expect(try await library.searchTranslations(query: "light", moduleIDs: ["AAA"], limit: 4).count == 4)
    }

    @Test func installsAndReadsCompiledTranslation() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-library-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let moduleURL = fixtureURL.appendingPathComponent("TEST.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.0",
                "id": "TEST",
                "type": "translation",
                "name": "Test Translation",
                "abbreviation": "TST",
                "language": "en"
              },
              "books": [{
                "id": "Gen",
                "name": "Genesis",
                "number": 1,
                "testament": "OT",
                "chapters": [{
                  "chapter": 1,
                  "headings": [{"beforeVerse": 1, "level": 1, "text": "Creation"}],
                  "verses": [
                    {
                      "v": 1, "ref": 1001001,
                      "content": {
                        "text": "In the beginning",
                        "annotations": [{
                          "type": "strongs", "start": 0, "end": 2,
                          "data": {"strongs": "H7225", "lemma": "רֵאשִׁית", "morphology": "N-fs",
                                   "gloss": "in beginning", "subKey": "H7225G"}
                        }],
                        "footnote_refs": [{"id": "a", "offset": 2}]
                      },
                      "footnotes": [{
                        "id": "a", "type": "alternate",
                        "content": {"text": "Or, When God began to create"}
                      }],
                      "paragraph": true,
                      "poetry": {"indent": 1, "stanzaBreak": true}
                    },
                    {
                      "v": 2, "ref": 1001002,
                      "content": {
                        "text": "The earth was formless",
                        "annotations": [{"type": "added", "start": 10, "end": 13}]
                      }
                    }
                  ]
                }]
              }]
            }
            """#.utf8),
            sourceFilename: "TEST.json",
            destinationURL: moduleURL
        )

        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        let installed = try await library.install(from: moduleURL)
        #expect(installed.id == "TEST")
        #expect(installed.kind == .translation)

        let modules = try await library.installedModules()
        #expect(modules == [installed])
        #expect(try await library.supportedExportFormats(moduleID: "TEST") == [.lamp])
        let exportedModuleURL = fixtureURL.appendingPathComponent("TEST-exported.lamp")
        try await library.exportModule(moduleID: "TEST", format: .lamp, to: exportedModuleURL)
        #expect(try Data(contentsOf: exportedModuleURL) == Data(contentsOf: moduleURL))

        let books = try await library.translationBooks(moduleID: "TEST")
        #expect(books.count == 1)
        #expect(books.first?.name == "Genesis")

        let chapter = try await library.chapter(
            moduleID: "TEST",
            bookNumber: 1,
            chapterNumber: 1
        )
        #expect(chapter.verses.count == 2)
        #expect(chapter.verses.first?.beginsParagraph == true)
        #expect(chapter.verses.first?.annotations.first?.strongs == "H7225")
        // The word's gloss and lettered number are read beside the plain key, which
        // stays what lexicons are looked up by; a tag without them has neither.
        #expect(chapter.verses.first?.annotations.first?.gloss == "in beginning")
        #expect(chapter.verses.first?.annotations.first?.subKey == "H7225G")
        #expect(chapter.verses.last?.annotations.first?.gloss == nil)
        #expect(chapter.verses.last?.annotations.first?.subKey == nil)
        #expect(chapter.verses.first?.hasFootnotes == true)
        #expect(chapter.verses.first?.poetry == LampVersePoetry(indent: 1, stanzaBreak: true))
        #expect(chapter.verses.last?.annotations.first?.kind == "added")
        #expect(chapter.verses.last?.annotations.first?.text == "was")
        #expect(chapter.headings.first?.text == "Creation")
        #expect(try await library.translationWordCount(
            moduleID: "TEST",
            startReference: 1_001_001,
            endReference: 1_001_002
        ) == 7)

        let studyData = try #require(try await library.verseStudyData(
            moduleID: "TEST",
            reference: 1_001_001
        ))
        #expect(studyData.lexicalAnnotations.first?.strongs == "H7225")
        #expect(studyData.lexicalAnnotations.first?.lemma == "רֵאשִׁית")
        #expect(studyData.lexicalAnnotations.first?.text == "In")
        #expect(studyData.footnotes.first?.content == "Or, When God began to create")
        #expect(studyData.footnoteReferences.first?.offset == 2)

        let searchResults = try await library.searchTranslations(query: "formless")
        #expect(searchResults.count == 1)
        #expect(searchResults.first?.displayReference == "Genesis 1:2")
        #expect(searchResults.first?.translationID == "TEST")
        #expect(try await library.searchTranslations(query: "   ").isEmpty)

        let dictionaryURL = fixtureURL.appendingPathComponent("TEST_DICT.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "2.1", "id": "TEST_DICT",
                "type": "dictionary", "name": "Test Dictionary"
              },
              "entries": [{
                "key": "G1", "lemma": "alpha", "transliteration": "a",
                "senses": [{
                  "partOfSpeech": "noun", "shortDefinition": "first letter",
                  "definition": [{
                    "type": "paragraph",
                    "text": "The first letter of the Greek alphabet. See John 1:1.",
                    "annotations": [{
                      "type": "scripture", "start": 44, "end": 52,
                      "text": "John 1:1", "data": {"sv": 43001001}
                    }]
                  }],
                  "derivation": {
                    "text": "from G25 (ἀγαπάω)",
                    "annotations": [{
                      "type": "strongs", "start": 5, "end": 17,
                      "text": "G25 (ἀγαπάω)", "data": {"strongs": "G25"}
                    }]
                  },
                  "references": [{"sv": 43001002, "ev": 43001003}]
                }]
              }]
            }
            """#.utf8),
            sourceFilename: "TEST_DICT.json",
            destinationURL: dictionaryURL
        )
        _ = try await library.install(from: dictionaryURL)
        let dictionaryResults = try await library.searchDictionaries(query: "alpha")
        #expect(dictionaryResults.first?.key == "G1")
        #expect(dictionaryResults.first?.senses.first?.definition == "The first letter of the Greek alphabet. See John 1:1.")
        let dictionarySense = try #require(dictionaryResults.first?.senses.first)
        #expect(dictionarySense.derivation == "from G25 (ἀγαπάω)")
        #expect(dictionarySense.dictionaryLinks == [
            LampDictionaryLink(text: "G25 (ἀγαπάω)", key: "G25", field: .derivation, range: 5..<17),
        ])
        #expect(dictionarySense.scriptureLinks.contains {
            $0.text == "John 1:1" && $0.startReference == 43_001_001
        })
        #expect(dictionarySense.scriptureLinks.contains {
            $0.text == nil
                && $0.startReference == 43_001_002
                && $0.endReference == 43_001_003
        })

        let commentaryURL = fixtureURL.appendingPathComponent("TEST_COMM.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "2.1", "id": "TEST_COMM",
                "seriesAbbrev": "TC", "seriesFull": "Test Commentary",
                "title": "Genesis"
              },
              "book": "Gen", "bookNumber": 1,
              "chapters": [{
                "chapter": 1,
                "verses": [{
                  "sv": 1001001,
                  "commentary": {
                    "text": "A comment on creation. See John 1:1-3.",
                    "annotations": [{
                      "type": "scripture", "start": 27, "end": 37,
                      "text": "John 1:1-3", "data": {"sv": 43001001, "ev": 43001003}
                    }]
                  }
                }]
              }]
            }
            """#.utf8),
            sourceFilename: "TEST_COMM.json",
            destinationURL: commentaryURL
        )
        _ = try await library.install(from: commentaryURL)
        let commentary = try await library.commentary(
            bookNumber: 1,
            chapterNumber: 1,
            reference: 1_001_001
        )
        #expect(commentary.first?.seriesAbbreviation == "TC")
        #expect(commentary.first?.commentary == "A comment on creation. See John 1:1-3.")
        #expect(commentary.first?.scriptureLinks.first?.displayDescription == "John 1:1-3")
        #expect(commentary.first?.scriptureLinks.first?.startReference == 43_001_001)

        try await library.remove(moduleID: "TEST")
        try await library.remove(moduleID: "TEST_DICT")
        try await library.remove(moduleID: "TEST_COMM")
        #expect(try await library.installedModules().isEmpty)
    }

    @Test func searchesFullTranslationSchema() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-full-schema-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let databaseURL = fixtureURL.appendingPathComponent("FULL.sqlite")
        do {
            let queue = try DatabaseQueue(path: databaseURL.path)
            try await queue.write { db in
                try db.execute(sql: """
                    CREATE TABLE translations (
                        id TEXT PRIMARY KEY, name TEXT NOT NULL,
                        abbreviation TEXT, language TEXT
                    );
                    CREATE TABLE translation_books (
                        id TEXT PRIMARY KEY, translation_id TEXT NOT NULL,
                        book_number INTEGER NOT NULL, book_id TEXT NOT NULL,
                        name TEXT NOT NULL, testament TEXT NOT NULL,
                        chapter_count INTEGER NOT NULL
                    );
                    CREATE TABLE translation_verses (
                        id INTEGER PRIMARY KEY, translation_id TEXT NOT NULL,
                        ref INTEGER NOT NULL, book INTEGER NOT NULL,
                        chapter INTEGER NOT NULL, verse INTEGER NOT NULL,
                        text TEXT NOT NULL, paragraph INTEGER DEFAULT 0,
                        annotations_json TEXT
                    );
                    CREATE VIRTUAL TABLE translation_verses_fts USING fts5(
                        text, content='translation_verses', content_rowid='id'
                    );
                    INSERT INTO translations VALUES ('FULL', 'Full Translation', 'FUL', 'en');
                    INSERT INTO translation_books VALUES ('FULL:43', 'FULL', 43, 'John', 'John', 'NT', 21);
                    INSERT INTO translation_verses VALUES (1, 'FULL', 43001005, 43, 1, 5, 'The light shines in the darkness', 1, NULL);
                    UPDATE translation_verses
                    SET annotations_json = '[{"type":"strongs","start":4,"end":9,"data":{"strongs":"G5457"}}'
                    WHERE id = 1;
                    INSERT INTO translation_verses_fts(translation_verses_fts) VALUES('rebuild');
                    """)
            }
        }

        let databaseData = try Data(contentsOf: databaseURL)
        let compressedData = try LampZlib.compress(databaseData)
        let moduleURL = fixtureURL.appendingPathComponent("FULL.lamp")
        try compressedData.write(to: moduleURL)

        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let results = try await library.searchTranslations(query: "light darkness")
        #expect(results.first?.displayReference == "John 1:5")
        #expect(try await library.searchTranslations(query: "\"light shines\"").count == 1)
        #expect(try await library.searchTranslations(query: "shin").count == 1)
        #expect(try await library.searchTranslations(query: "light", bookRange: 1...39).isEmpty)
        #expect(try await library.searchTranslations(query: "light", bookRange: 40...66).count == 1)
        #expect(try await library.searchTranslationsByStrongs(key: "G5457").count == 1)
        #expect(try await library.searchTranslationsByStrongs(key: "G5457", bookRange: 1...39).isEmpty)
        #expect(try await library.searchModules(
            query: "", kinds: [.translation], strongsKey: "G5457"
        ).first?.startReference == 43_001_005)
        _ = try await library.saveVerseHighlight(
            translationID: "FULL", reference: 43_001_005,
            startOffset: 4, endOffset: 9, color: "#FFCC00"
        )
        let colorResults = try await library.searchModules(
            query: "", kinds: [.highlights], highlightColors: ["FFCC00"]
        )
        #expect(colorResults.first?.highlightColor == "FFCC00")
        #expect(colorResults.first?.snippet == "The <mark>light</mark> shines in the darkness")
        #expect(try await library.searchModules(
            query: "", kinds: [.highlights], highlightColors: ["00FF00"]
        ).isEmpty)
        #expect(try await library.searchModules(
            query: "light", kinds: [.highlights], highlightColors: ["00FF00"]
        ).isEmpty)
        // By style and by theme, and the list of every highlight, each
        // result drawn in its own style.
        _ = try await library.saveVerseHighlight(
            translationID: "FULL", reference: 43_001_005,
            startOffset: 24, endOffset: 32, style: .underlineDotted, color: "34C759"
        )
        let dotted = try await library.searchModules(
            query: "", kinds: [.highlights], highlightStyles: [.underlineDotted]
        )
        #expect(dotted.map(\.snippet) == ["The light shines in the <mark>darkness</mark>"])
        #expect(dotted.first?.highlightStyle == .underlineDotted)
        #expect(colorResults.first?.highlightStyle == .highlight)
        #expect(try await library.searchModules(
            query: "", kinds: [.highlights],
            highlightThemes: [LampHighlightMark(color: "34C759", style: .underlineDotted)]
        ).map(\.snippet) == ["The light shines in the <mark>darkness</mark>"])
        #expect(try await library.searchModules(
            query: "", kinds: [.highlights],
            highlightThemes: [LampHighlightMark(color: "34C759", style: .highlight)]
        ).isEmpty)
        #expect(try await library.searchModules(query: "", kinds: [.highlights]).isEmpty, "no words, no marks, no list")
        #expect(try await library.highlightColorsInUse() == ["FFCC00", "34C759"])
        #expect(Set(try await library.searchModules(
            query: "", kinds: [.highlights], listsHighlights: true
        ).map(\.snippet)) == ["The <mark>light</mark> shines in the darkness", "The light shines in the <mark>darkness</mark>"])

        let chapter = try await library.chapter(
            moduleID: "FULL",
            bookNumber: 43,
            chapterNumber: 1
        )
        #expect(chapter.verses.first?.text == "The light shines in the darkness")
        let studyData = try #require(try await library.verseStudyData(
            moduleID: "FULL",
            reference: 43_001_005
        ))
        #expect(studyData.isEmpty)
    }

    private func installTestPlan(at fixtureURL: URL) async throws -> LampLibrary {
        let moduleURL = fixtureURL.appendingPathComponent("TEST_PLAN.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.0", "id": "TEST_PLAN", "type": "plan",
                "name": "Test Plan", "description": "Read every day",
                "author": "Lamp Bible", "duration": 2, "readingsPerDay": 2
              },
              "days": [{
                "day": 1,
                "readings": [
                  {"sv": 1001001, "ev": 1001999},
                  {"sv": 43003016, "ev": 43003016}
                ]
              }]
            }
            """#.utf8),
            sourceFilename: "TEST_PLAN.json",
            destinationURL: moduleURL
        )

        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        let installed = try await library.install(from: moduleURL)
        #expect(installed.kind == .plan)

        return library
    }

    @Test func discardKeepsAReplacementInstalledAfterTheCheck() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await installTestPlan(at: root)
        let archive = try #require(try await library.installedModuleFiles().first?.fileURL)
        // Identical bytes and identical dates still belong to different installs.
        let date = Date(timeIntervalSince1970: 1_800_000_001)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: archive.path)
        let observed = try LampFileIdentity(url: archive)
        let other = LampLibrary(rootURL: library.rootURL)
        try await other.install(from: root.appendingPathComponent("TEST_PLAN.lamp"))
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: archive.path)
        let replacement = try LampFileIdentity(url: archive)
        try #require(replacement != observed)
        #expect(try await !library.discardInstalledCopy(moduleID: "TEST_PLAN", ifUnchangedSince: observed))
        #expect(try LampFileIdentity(url: archive) == replacement)
        #expect(try await library.installedModuleFiles().count == 1)
    }

    @Test func thePublicSaveTimeIgnoresAnEpochStamp() {
        #expect(LampSyncSavedAt.installedModuleSavedAt(
            digest: "new", record: nil, modified: Date(timeIntervalSince1970: 0)
        ) == nil)
    }

    @Test func discardingInstalledCopyKeepsPlanProgressAndSyncRecords() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-plan-library-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let library = try await installTestPlan(at: fixtureURL)
        let archive = try #require(try await library.installedModuleFiles().first?.fileURL)
        let database = try #require(library.installedDatabaseURL(moduleID: "TEST_PLAN"))
        let words = library.rootURL.appendingPathComponent("Indexes/Words")
            .appendingPathComponent(database.lastPathComponent)
        try FileManager.default.createDirectory(at: words, withIntermediateDirectories: true)
        try await library.setPlanSelected(moduleID: "TEST_PLAN", selected: true)
        try await library.setReadingCompleted(
            planID: "TEST_PLAN", day: 1, readingIndex: 0, year: 2026, completed: true
        )
        let progress = try await library.planProgressLedger()
        let deletions = try await library.personalDeletionLedger()

        let observed = try LampFileIdentity(url: archive)
        #expect(try await library.discardInstalledCopy(moduleID: "TEST_PLAN", ifUnchangedSince: observed))

        #expect(!FileManager.default.fileExists(atPath: archive.path))
        #expect(!FileManager.default.fileExists(atPath: database.path))
        #expect(!FileManager.default.fileExists(atPath: words.path))
        #expect(try await library.selectedPlanIDs() == ["TEST_PLAN"])
        #expect(try await library.completedReadings().map(\.id) == ["TEST_PLAN_1_0_2026"])
        #expect(try await library.planProgressLedger() == progress)
        #expect(try await library.personalDeletionLedger() == deletions)
        #expect(LampSyncRemovedModules.load(fromLibraryAt: library.rootURL).removedAt.isEmpty)
    }

    @Test func installsReadsAndTracksReadingPlan() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-plan-library-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let library = try await installTestPlan(at: fixtureURL)
        let plans = try await library.readingPlans()
        #expect(plans.first?.name == "Test Plan")
        #expect(plans.first?.duration == 2)

        let day = try #require(try await library.readingPlanDay(moduleID: "TEST_PLAN", day: 1))
        #expect(day.readings.count == 2)
        #expect(day.readings.first?.displayDescription == "Genesis 1")
        #expect(day.readings.last?.displayDescription == "John 3:16")

        try await library.setPlanSelected(moduleID: "TEST_PLAN", selected: true)
        #expect(try await library.selectedPlanIDs() == ["TEST_PLAN"])
        try await library.setReadingCompleted(
            planID: "TEST_PLAN",
            day: 1,
            readingIndex: 0,
            year: 2026,
            completed: true
        )
        let completed = try await library.completedReadings(planID: "TEST_PLAN", year: 2026)
        #expect(completed.count == 1)
        // The phone's format. The Mac's old "TEST_PLAN_1_r0_2026" named the
        // same reading differently, so synced together it counted twice.
        #expect(completed.first?.id == "TEST_PLAN_1_0_2026")
        // The reading names itself the same way the library stored it. Three
        // places once spelled this ID and only one was moved, so every reading
        // showed as unread and none could be unticked.
        let firstReading = try #require(day.readings.first)
        #expect(
            completed.first?.id
                == firstReading.completionID(planID: "TEST_PLAN", day: 1, year: 2026)
        )

        try await library.setReadingCompleted(
            planID: "TEST_PLAN",
            day: 1,
            readingIndex: 0,
            year: 2026,
            completed: false
        )
        #expect(try await library.completedReadings().isEmpty)
        try await library.setReadingCompleted(
            planID: "TEST_PLAN", day: 1, readingIndex: 1, year: 2026, completed: true
        )
        try await library.remove(moduleID: "TEST_PLAN")
        let ledger = try await library.planProgressLedger()
        #expect(ledger.selections["TEST_PLAN"]?.deletedAt != nil)
        #expect(ledger.readings["TEST_PLAN_1_1_2026"]?.deletedAt != nil)
        #expect(try await library.completedReadings().isEmpty)
        #expect(try await library.selectedPlanIDs().isEmpty)
    }

    /// A module that isn't a plan can share a plan's ID (notes and writing
    /// modules are installed files now too). Removing it leaves the plan's
    /// progress, which would otherwise be unticked on every device.
    @Test func removingAModuleThatIsNotAPlanKeepsThatIDsPlanProgress() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-not-a-plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library", isDirectory: true))

        try await library.setPlanSelected(moduleID: "daily", selected: true)
        try await library.setReadingCompleted(
            planID: "daily", day: 1, readingIndex: 0, year: 2026, completed: true
        )

        let book = root.appendingPathComponent("daily.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {"meta":{"schemaVersion":"1.0","id":"daily","type":"book","title":"Daily","language":"en"},
             "sections":[{"id":"one","type":"chapter","title":"One",
               "content":[{"type":"paragraph","content":{"text":"A lamp to the feet."}}]}]}
            """#.utf8),
            sourceFilename: "daily.json", destinationURL: book
        )
        _ = try await library.install(from: book)
        try await library.remove(moduleID: "daily")

        #expect(try await library.selectedPlanIDs() == ["daily"])
        #expect(try await library.completedReadings(planID: "daily", year: 2026).count == 1)
    }

    /// A library written by an older Mac holds reading IDs with an "r" before
    /// the index. Opening it rewrites them, so the two apps agree about what a
    /// reading is called and a finished day is not completed twice over.
    @Test func rewritesOldReadingIDsToThePhonesFormat() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-reading-ids-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        // Opened once so the schema exists, then written behind the library's
        // back as an older version would have.
        let library = LampLibrary(rootURL: fixtureURL)
        _ = try await library.completedReadings()
        let queue = try DatabaseQueue(
            path: fixtureURL.appendingPathComponent("UserData.sqlite").path
        )
        try await queue.write { db in
            try db.execute(sql: """
                INSERT INTO completed_readings (id, plan_id, day, reading_index, year, completed_at)
                VALUES ('TEST_PLAN_3_r1_2026', 'TEST_PLAN', 3, 1, 2026, ?)
                """, arguments: [Date()])
        }

        let reopened = LampLibrary(rootURL: fixtureURL)
        let completed = try await reopened.completedReadings(planID: "TEST_PLAN", year: 2026)

        #expect(completed.count == 1, "the reading is the same one, not a second")
        #expect(completed.first?.id == "TEST_PLAN_3_1_2026")
        #expect(completed.first?.day == 3)
        #expect(completed.first?.readingIndex == 1, "the columns that held the truth are untouched")
    }

    /// The app, each lamp-mcp and sync open one library at once. Each newly
    /// opened, as a process is, they make UserData's tables together and read
    /// and write it together, and none of them fails for the others.
    @Test func librariesOpenedTogetherWaitForEachOther() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-together-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        for trial in 0..<8 {
            if trial.isMultiple(of: 2) {
                try? FileManager.default.removeItem(at: fixtureURL.appendingPathComponent("UserData.sqlite"))
            }
            let libraries = (0..<3).map { _ in LampLibrary(rootURL: fixtureURL) }
            try await withThrowingTaskGroup(of: Void.self) { group in
                for (index, library) in libraries.enumerated() {
                    group.addTask {
                        _ = try await library.savePersonalDevotional(LampDevotional(
                            id: "writing-\(trial)-\(index)", moduleID: "personal-devotionals", moduleName: "My Writing",
                            title: "Writing \(index)", tags: [], content: "Waiting together.", isEditable: true
                        ))
                        _ = try await library.searchModules(query: "together", kinds: [.devotional])
                        _ = try await library.completedReadings()
                    }
                }
                try await group.waitForAll()
            }
        }
        let library = LampLibrary(rootURL: fixtureURL)
        #expect(try await library.personalDevotionals().count == 6, "the last two trials' three writings each")
    }

    // MARK: - Plan progress as it travels

    private func planLibrary() throws -> (LampLibrary, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-plan-progress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return (LampLibrary(rootURL: url), url)
    }

    /// Unticking deletes the row, so without a record of when, another device's
    /// older tick outranks it and the reading comes back.
    @Test func anuntickIsRememberedAfterItsRowHasGone() async throws {
        let (library, url) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: url) }

        try await library.setReadingCompleted(
            planID: "PLAN", day: 1, readingIndex: 0, year: 2026, completed: true
        )
        try await library.setReadingCompleted(
            planID: "PLAN", day: 1, readingIndex: 0, year: 2026, completed: false
        )

        let ledger = try await library.planProgressLedger()
        #expect(ledger.completedReadings.isEmpty, "the tick was taken back")
        #expect(
            ledger.readings["PLAN_1_0_2026"]?.deletedAt != nil,
            "and when it was taken back is recorded, which is what outranks the other device"
        )
    }

    /// What a device already holds travels even though nothing recorded it:
    /// progress from before this ledger existed is still that person's.
    @Test func progressWithNoRecordStillTravels() async throws {
        let (library, url) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: url) }
        try await library.setPlanSelected(moduleID: "PLAN", selected: true)
        try await library.setReadingCompleted(
            planID: "PLAN", day: 2, readingIndex: 1, year: 2026, completed: true
        )

        let ledger = try await library.planProgressLedger()

        #expect(ledger.selectedPlanIDs == ["PLAN"])
        #expect(ledger.completedReadings.keys.contains("PLAN_2_1_2026"))
    }

    /// The other device's record arrives, and the rows follow it: a reading it
    /// ticked appears here, and one it unticked disappears.
    @Test func anotherDevicesRecordMovesTheRows() async throws {
        let (library, url) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: url) }
        try await library.setReadingCompleted(
            planID: "PLAN", day: 1, readingIndex: 0, year: 2026, completed: true
        )

        var incoming = LampSyncPlanProgress()
        incoming.recordCompletion("PLAN_5_0_2026", at: 9_000_000_000_000)
        incoming.recordUncompletion("PLAN_1_0_2026", at: 9_000_000_000_000)
        incoming.recordSelection("PLAN", at: 9_000_000_000_000)
        try await library.mergePlanProgressLedger(incoming)

        #expect(try await library.applyPlanProgress())

        let completed = try await library.completedReadings(year: 2026)
        #expect(completed.map(\.id) == ["PLAN_5_0_2026"])
        #expect(try await library.selectedPlanIDs() == ["PLAN"])
        let arrived = try #require(completed.first)
        #expect(arrived.day == 5, "the row's parts come from the ID it arrived under")
        #expect(arrived.planID == "PLAN")
    }

    /// The Mac publishes what it just received before the phone can send its offline drop.
    @Test func planProgressReceivedLateCannotUndoAnOfflineDrop() async throws {
        let (phone, phoneURL) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: phoneURL) }
        let (mac, macURL) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: macURL) }

        // Give the phone a fixed local choice so only the Mac receives it through sync.
        _ = try await phone.selectedPlanIDs()
        let queue = try DatabaseQueue(path: phoneURL.appendingPathComponent("UserData.sqlite").path)
        try await queue.write { db in
            try db.execute(
                sql: "INSERT INTO selected_plans (plan_id, selected_at) VALUES ('p', ?)",
                arguments: [Date(timeIntervalSince1970: 1)]
            )
        }
        var bundle = LampSyncSettingsBundle()
        try await LampSyncBundleLedgers.contribute(for: nil, from: phone, to: &bundle)

        var choices = try await phone.planProgressLedger()
        choices.recordDeselection("p", at: 2_000)
        try await phone.mergePlanProgressLedger(choices)
        try await phone.applyPlanProgress()
        #expect(try await phone.selectedPlanIDs().isEmpty)

        try await LampSyncBundleLedgers.apply(bundle, to: mac, afterRemovingDecks: {})
        #expect(try await mac.selectedPlanIDs() == ["p"])
        #expect(try await storedSelection(in: macURL) == Date(timeIntervalSince1970: 1))
        try await LampSyncBundleLedgers.contribute(for: nil, from: mac, to: &bundle)
        #expect(LampSyncBundleLedgers.planProgress(in: bundle)?.selections["p"]?.presentSince == 1_000)

        try await LampSyncBundleLedgers.apply(bundle, to: phone, afterRemovingDecks: {})
        try await LampSyncBundleLedgers.contribute(for: nil, from: phone, to: &bundle)
        try await LampSyncBundleLedgers.apply(bundle, to: mac, afterRemovingDecks: {})
        for library in [phone, mac] {
            #expect(try await library.selectedPlanIDs().isEmpty)
            #expect(try await library.planProgressLedger().selectedPlanIDs.isEmpty)
        }
    }

    private func storedSelection(in root: URL) async throws -> Date? {
        let queue = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        return try await queue.read { db in
            try Date.fetchOne(db, sql: "SELECT selected_at FROM selected_plans WHERE plan_id = 'p'")
        }
    }

    @Test func planProgressWithoutASelectionTimeLosesToTheFirstDrop() async throws {
        let (library, url) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: url) }
        var incoming = LampSyncPlanProgress()
        incoming.recordHeld(completed: [:], selected: ["p": 0])
        try await library.mergePlanProgressLedger(incoming)
        try await library.applyPlanProgress()

        #expect(try await storedSelection(in: url) == Date(timeIntervalSince1970: 0))

        incoming.recordDeselection("p", at: 1)
        try await library.mergePlanProgressLedger(incoming)
        try await library.applyPlanProgress()
        #expect(try await library.selectedPlanIDs().isEmpty)
    }

    /// A stored date can read back a millisecond early. Late would outrank the choice it came from.
    @Test func aStoredSelectionTimeNeverReadsBackLater() async throws {
        let (library, url) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: url) }
        var incoming = LampSyncPlanProgress()
        for n in 0..<1_000 { incoming.recordSelection("p\(n)", at: 1_790_000_000_000 + Int64(n) * 1_009) }
        try await library.mergePlanProgressLedger(incoming)
        try await library.applyPlanProgress()

        #expect(try await library.planProgressLedger() == incoming)
        #expect(try await library.applyPlanProgress() == false)
    }

    @Test func planProgressAppliedTwiceLeavesTheSelectionAlone() async throws {
        let (library, url) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: url) }
        var incoming = LampSyncPlanProgress()
        incoming.recordSelection("p", at: 1_001)
        try await library.mergePlanProgressLedger(incoming)
        #expect(try await library.applyPlanProgress())
        let first = try #require(await storedSelection(in: url))

        #expect(try await library.applyPlanProgress() == false)
        #expect(try await storedSelection(in: url) == first)
        #expect(try await library.planProgressLedger() == incoming)
    }

    /// Applying twice must not undo itself or keep reporting work.
    @Test func applyingTheSameRecordAgainChangesNothing() async throws {
        let (library, url) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: url) }
        var incoming = LampSyncPlanProgress()
        incoming.recordCompletion("PLAN_5_0_2026", at: 9_000_000_000_000)
        try await library.mergePlanProgressLedger(incoming)
        #expect(try await library.applyPlanProgress())

        #expect(try await library.applyPlanProgress() == false)
        #expect(try await library.completedReadings(year: 2026).count == 1)
    }

    /// Sync asks this to decide whether this device has anything to publish,
    /// so a write that did not move it is a change that never leaves the Mac.
    @Test func everyKindOfPersonalChangeMovesTheStamp() async throws {
        let (library, url) = try planLibrary()
        defer { try? FileManager.default.removeItem(at: url) }

        let first = try await library.personalChangeStamp()
        #expect(try await library.personalChangeStamp() == first, "nothing has happened yet")

        try await library.setReadingCompleted(
            planID: "PLAN", day: 1, readingIndex: 0, year: 2026, completed: true
        )
        let afterTick = try await library.personalChangeStamp()
        #expect(afterTick != first)

        // An untick deletes the row. Were the stamp read from the rows rather
        // than the ledger, taking something back would look like nothing.
        try await library.setReadingCompleted(
            planID: "PLAN", day: 1, readingIndex: 0, year: 2026, completed: false
        )
        let afterUntick = try await library.personalChangeStamp()
        #expect(afterUntick != afterTick)

        try await library.setPersonalVerseNote(
            reference: 43_003_016, title: "John", content: "A note", footnotes: nil
        )
        #expect(try await library.personalChangeStamp() != afterUntick)
    }

    /// A plan's day and year are counted in a fixed calendar, not the device's.
    /// Counted in the device's, a Mac set to the Buddhist calendar files this
    /// year's progress under 2569 and shares nothing with the phone.
    @Test func planDaysAndYearsDoNotFollowTheDevicesCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "UTC") ?? .current
        let date = Date(timeIntervalSince1970: 1_772_323_200)  // 2026-03-01 UTC

        #expect(buddhist.component(.year, from: date) == 2569, "the device would say this")
        #expect(LampPlanCalendar.year(for: date) == 2026, "a plan says this")
        #expect(
            LampPlanCalendar.dayNumber(for: date)
                == LampPlanCalendar.dayNumber(for: date, calendar: .init(identifier: .iso8601))
        )
    }

    /// The phone derives `plan_id` from the first `_` of its own IDs, so a plan
    /// called `the_bible_companion` is stored there as `the`. Those rows reach
    /// this database through sync, and rebuilding an ID from their columns
    /// would turn a correct ID into a wrong one. Only the Mac's own old form is
    /// rewritten.
    @Test func arowFromThePhoneIsLeftAlone() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-reading-ids-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let library = LampLibrary(rootURL: fixtureURL)
        _ = try await library.completedReadings()
        let queue = try DatabaseQueue(
            path: fixtureURL.appendingPathComponent("UserData.sqlite").path
        )
        try await queue.write { db in
            try db.execute(sql: """
                INSERT INTO completed_readings (id, plan_id, day, reading_index, year, completed_at)
                VALUES ('the_bible_companion_60_0_2026', 'the', 60, 0, 2026, ?)
                """, arguments: [Date()])
        }

        let reopened = LampLibrary(rootURL: fixtureURL)
        let completed = try await reopened.completedReadings(year: 2026)

        #expect(completed.first?.id == "the_bible_companion_60_0_2026")
    }

    /// Both forms of the same reading collapse rather than refusing to open the
    /// library, which a primary-key clash would otherwise do.
    @Test func thetwoFormsOfOneReadingCollapseToOne() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-reading-ids-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let library = LampLibrary(rootURL: fixtureURL)
        _ = try await library.completedReadings()
        let queue = try DatabaseQueue(
            path: fixtureURL.appendingPathComponent("UserData.sqlite").path
        )
        try await queue.write { db in
            for id in ["TEST_PLAN_3_r1_2026", "TEST_PLAN_3_1_2026"] {
                try db.execute(sql: """
                    INSERT INTO completed_readings (id, plan_id, day, reading_index, year, completed_at)
                    VALUES (?, 'TEST_PLAN', 3, 1, 2026, ?)
                    """, arguments: [id, Date()])
            }
        }

        let reopened = LampLibrary(rootURL: fixtureURL)
        let completed = try await reopened.completedReadings(planID: "TEST_PLAN", year: 2026)

        #expect(completed.count == 1)
        #expect(completed.first?.id == "TEST_PLAN_3_1_2026")
    }

    @Test func persistsPersonalVerseNotesAndHighlights() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-study-data-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        let reference = 43_003_016

        let savedNote = try #require(try await library.setPersonalVerseNote(
            reference: reference,
            content: "God's love is the center of this verse."
        ))
        #expect(savedNote.id == "personal-notes:\(reference)")
        #expect(savedNote.bookNumber == 43)
        #expect(savedNote.chapterNumber == 3)
        #expect(try await library.verseNotes(reference: reference).first?.content == savedNote.content)
        #expect(try await library.verseNotes(bookNumber: 43, chapterNumber: 3).count == 1)

        _ = try await library.setPersonalVerseNote(
            reference: reference,
            title: "Gospel",
            content: "An updated observation.",
            verseReferences: [reference, reference + 1],
            footnotes: [LampVerseFootnote(id: "1", kind: "study", content: "A supporting note.")]
        )
        let updatedNote = try #require(try await library.verseNotes(reference: reference).first)
        #expect(updatedNote.title == "Gospel")
        #expect(updatedNote.content == "An updated observation.")
        #expect(updatedNote.verseReferences == [reference, reference + 1])
        #expect(updatedNote.footnotes.first?.content == "A supporting note.")

        let customSet = try await library.saveHighlightSet(LampHighlightSet(
            id: "sermon-highlights",
            name: "Sermon Notes",
            description: "Highlights for sermon preparation",
            translationID: "TEST"
        ))
        #expect(try await library.highlightSets(translationID: "TEST") == [customSet])

        let highlight = try await library.saveVerseHighlight(
            translationID: "TEST",
            reference: reference,
            startOffset: 0,
            endOffset: 12,
            style: .highlight,
            color: "#ffcc00"
        )
        #expect(highlight.color == "FFCC00")
        #expect(highlight.setID == "personal-highlights:TEST")
        let customHighlight = try await library.saveVerseHighlight(
            translationID: "TEST",
            reference: reference,
            startOffset: 13,
            endOffset: 18,
            style: .underlineDashed,
            color: "34C759",
            setID: customSet.id
        )
        #expect(try await library.verseHighlights(
            translationID: "TEST",
            reference: reference
        ) == [highlight, customHighlight])
        #expect(try await library.verseHighlights(
            translationID: "TEST",
            bookNumber: 43,
            chapterNumber: 3
        ) == [highlight, customHighlight])
        #expect(try await library.verseHighlights(
            translationID: "OTHER",
            reference: reference
        ).isEmpty)

        try await library.deleteVerseHighlight(id: highlight.id)
        #expect(try await library.verseHighlights(
            translationID: "TEST",
            reference: reference
        ) == [customHighlight])

        try await library.deleteHighlightSet(id: customSet.id)
        #expect(try await library.highlightSets(translationID: "TEST").count == 1)
        #expect(try await library.verseHighlights(
            translationID: "TEST",
            reference: reference
        ).isEmpty)

        _ = try await library.setPersonalVerseNote(reference: reference, content: "")
        #expect(try await library.verseNotes(reference: reference).isEmpty)
    }

    @Test func exportsAndImportsPortableLibraryBackup() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-backup-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let source = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Source"))
        _ = try await source.setPersonalVerseNote(
            reference: 43_003_016,
            title: "Love",
            content: "A synced note."
        )
        _ = try await source.saveVerseHighlight(
            translationID: "TEST",
            reference: 43_003_016,
            startOffset: 0,
            endOffset: 4,
            color: "FFCC00"
        )
        let customSet = try await source.saveHighlightSet(LampHighlightSet(
            id: "sermon-preparation",
            name: "Sermon Preparation",
            translationID: "TEST"
        ))
        _ = try await source.saveHighlightTheme(LampHighlightTheme(
            setID: customSet.id,
            color: "34C759",
            style: .underlineDotted,
            name: "Promises",
            description: "Promises to revisit"
        ))
        _ = try await source.saveVerseHighlight(
            translationID: "TEST",
            reference: 43_003_016,
            startOffset: 5,
            endOffset: 9,
            style: .underlineDotted,
            color: "34C759",
            setID: customSet.id
        )
        let attachment = fixtureURL.appendingPathComponent(".image.png")
        let attachmentData = Data("portable image".utf8)
        try attachmentData.write(to: attachment)
        let storedAttachment = try await source.storePersonalDevotionalMedia(
            from: attachment,
            devotionalID: "synced-devotional"
        )
        #expect(storedAttachment.lastPathComponent.hasPrefix(".image-"))
        let devotionalContent = "![Image](lamp-media://synced-devotional/\(storedAttachment.lastPathComponent))"
        let mediaMetadata = """
        [{"id":"lamp-media://synced-devotional/\(storedAttachment.lastPathComponent)",
          "type":"image","filename":"\(storedAttachment.lastPathComponent)",
          "mimeType":"image/png","alt":"Portable image description"}]
        """
        _ = try await source.savePersonalDevotional(LampDevotional(
            id: "synced-devotional",
            moduleID: "personal-devotionals",
            moduleName: "My Writing",
            title: "Synced Devotional",
            content: devotionalContent,
            mediaJSON: mediaMetadata
        ))

        let backupURL = fixtureURL.appendingPathComponent("Backup", isDirectory: true)
        let summary = try await source.exportPortableBackup(to: backupURL)
        #expect(summary.noteDocumentCount == 1)
        #expect(summary.highlightDocumentCount == 2)
        #expect(summary.devotionalDocumentCount == 1)
        #expect(FileManager.default.fileExists(atPath: backupURL.appendingPathComponent("manifest.json").path))
        let portableAttachmentPath = "Media/Devotionals/synced-devotional/\(storedAttachment.lastPathComponent)"
        let portableAttachment = backupURL.appendingPathComponent(portableAttachmentPath)
        #expect(try Data(contentsOf: portableAttachment) == attachmentData)
        let archive = try LampSyncArchive.create(from: backupURL)
        #expect(archive.entries.first { $0.path == portableAttachmentPath }?.data == attachmentData)

        let destination = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Destination"))
        let imported = try await destination.receive(exportAt: backupURL)
        #expect(imported.studyEntries == 3)
        #expect(imported.devotionals == 1)
        #expect(try await destination.verseNotes(reference: 43_003_016).first?.content == "A synced note.")
        #expect(try await destination.verseHighlights(
            translationID: "TEST",
            reference: 43_003_016
        ).count == 2)
        #expect(try await destination.highlightSets(translationID: "TEST")
            .contains { $0.name == "Sermon Preparation" })
        let syncedCustomSet = try #require(try await destination.highlightSets(translationID: "TEST")
            .first { $0.name == "Sermon Preparation" })
        #expect(try await destination.highlightThemes(setID: syncedCustomSet.id).first?.name == "Promises")
        #expect(try await destination.personalDevotionals().first?.title == "Synced Devotional")
        #expect(try await destination.personalDevotionals().first?.content == devotionalContent)
        #expect(try await destination.personalDevotionals().first?.mediaReferences.first?.alt
            == "Portable image description")
        #expect(try Data(contentsOf: fixtureURL.appendingPathComponent("Destination").appendingPathComponent(portableAttachmentPath)) == attachmentData)
    }

    @Test func installsAndReadsPortableStudyModules() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-study-module-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let notesURL = fixtureURL.appendingPathComponent("portable_notes.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.1", "id": "portable_notes",
                "type": "notes", "name": "Portable Notes"
              },
              "book": "John", "bookNumber": 43,
              "chapters": [{
                "chapter": 3,
                "verses": [{
                  "sv": 43003016, "commentary": "A portable observation.",
                  "lastModified": 1700000000
                }]
              }]
            }
            """#.utf8),
            sourceFilename: "portable_notes.json",
            destinationURL: notesURL
        )
        let highlightsURL = fixtureURL.appendingPathComponent("portable_highlights.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.0", "id": "portable_highlights",
                "type": "highlights", "name": "Portable Highlights",
                "translationId": "TEST"
              },
              "verses": [{
                "ref": 43003016,
                "highlights": [{"sc": 0, "ec": 8, "style": 0, "color": "FFCC00"}]
              }]
            }
            """#.utf8),
            sourceFilename: "portable_highlights.json",
            destinationURL: highlightsURL
        )

        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        let notesModule = try await library.install(from: notesURL)
        let highlightsModule = try await library.install(from: highlightsURL)
        #expect(notesModule.kind == .notes)
        #expect(notesModule.name == "Portable Notes")
        #expect(highlightsModule.kind == .highlights)
        #expect(highlightsModule.name == "Portable Highlights")

        let notes = try await library.moduleVerseNotes(
            moduleID: "portable_notes",
            reference: 43_003_016
        )
        #expect(notes.first?.content == "A portable observation.")
        let highlights = try await library.moduleVerseHighlights(
            moduleID: "portable_highlights",
            reference: 43_003_016
        )
        #expect(highlights.first?.translationID == "TEST")
        #expect(highlights.first?.endOffset == 8)
        #expect(try await library.supportedExportFormats(moduleID: "portable_notes")
            == [.lamp, .markdown])
        #expect(try await library.supportedExportFormats(moduleID: "portable_highlights")
            == [.lamp])
        let markdownURL = fixtureURL.appendingPathComponent("portable_notes.md")
        try await library.exportModule(
            moduleID: "portable_notes",
            format: .markdown,
            to: markdownURL
        )
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        #expect(markdown.contains("# Portable Notes"))
        #expect(markdown.contains("## John\n\n### Chapter 3\n\n#### 3:16"))
        #expect(markdown.contains("A portable observation."))
        #expect(try await library.installedModules().map(\.kind) == [.highlights, .notes])
    }

    @Test func createsSearchesExportsAndDeletesPersonalDevotionals() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-personal-devotional-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        let saved = try await library.savePersonalDevotional(LampDevotional(
            id: "morning-hope",
            moduleID: "personal-devotionals",
            moduleName: "My Writing",
            title: "Morning Hope",
            subtitle: "Beginning well",
            author: "Author",
            date: "2026-08-03",
            tags: ["hope", "morning"],
            category: "reflection",
            seriesName: "Daily Hope",
            seriesOrder: 1,
            keyScriptures: [LampScriptureLink(
                text: "Genesis 1:1",
                startReference: 1_001_001
            )],
            summary: "God gives hope.",
            content: "Begin the day remembering creation.",
            footnotes: "A footnote"
        ))

        #expect(saved.isEditable)
        #expect(saved.moduleID == "personal-devotionals")
        #expect(saved.moduleName == "My Writing")
        #expect(try await library.personalDevotionals(query: "creation").first?.id == saved.id)
        #expect(try await library.devotionals().first?.title == "Morning Hope")
        let searchResults = try await library.searchModules(
            query: "creation",
            kinds: [.devotional]
        )
        #expect(searchResults.first?.moduleID == "personal-devotionals")
        #expect(try await library.searchModules(
            query: "Morning creation", kinds: [.devotional]
        ).first?.id == searchResults.first?.id)
        #expect(try await library.searchModules(
            query: "creation", kinds: [.devotional],
            devotionalCriteria: LampDevotionalSearchCriteria(
                monthDay: "08-03", tags: ["hope"], categories: ["reflection"]
            )
        ).first?.id == searchResults.first?.id)
        #expect(try await library.searchModules(
            query: "creation", kinds: [.devotional],
            devotionalCriteria: LampDevotionalSearchCriteria(categories: ["prayer"])
        ).isEmpty)

        let document = try await library.personalDevotionalDocument(id: saved.id)
        #expect(document.kind == .devotional)
        let outputURL = fixtureURL.appendingPathComponent("morning-hope.lamp")
        let build = try LampModuleCompiler().compile(
            data: document.jsonData,
            sourceFilename: document.suggestedJSONFilename,
            destinationURL: outputURL
        )
        #expect(build.kind == .devotional)
        #expect(build.tableCounts["devotional_entries"] == 1)

        let attachmentSource = fixtureURL.appendingPathComponent("photo.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: attachmentSource)
        let storedAttachment = try await library.storePersonalDevotionalMedia(
            from: attachmentSource,
            devotionalID: saved.id
        )
        #expect(FileManager.default.fileExists(atPath: storedAttachment.path))
        #expect(storedAttachment.path.contains("Media/Devotionals/morning-hope"))

        try await library.deletePersonalDevotional(id: saved.id)
        #expect(try await library.personalDevotionals().isEmpty)

        let jsonURL = fixtureURL.appendingPathComponent(document.suggestedJSONFilename)
        try document.jsonData.write(to: jsonURL)
        #expect(try await library.importPersonalDevotional(from: jsonURL).first?.id == saved.id)
        try await library.deletePersonalDevotional(id: saved.id)
        #expect(try await library.importPersonalDevotional(from: outputURL).first?.title == saved.title)
    }

    @Test func savesPartiallyAuthoredPersonalDevotionals() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-partial-devotional-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        let bodyOnly = try await library.savePersonalDevotional(LampDevotional(
            id: "body-only",
            moduleID: "personal-devotionals",
            moduleName: "My Writing",
            title: "",
            content: "A thought that does not have a title yet."
        ))
        #expect(bodyOnly.title == "Untitled")
        #expect(bodyOnly.content == "A thought that does not have a title yet.")

        let titleOnly = try await library.savePersonalDevotional(LampDevotional(
            id: "title-only",
            moduleID: "personal-devotionals",
            moduleName: "My Writing",
            title: "An Outline",
            content: ""
        ))
        #expect(titleOnly.title == "An Outline")
        #expect(titleOnly.content.isEmpty)

        let titleOnlyDocument = try await library.personalDevotionalDocument(id: titleOnly.id)
        let titleOnlyURL = fixtureURL.appendingPathComponent("title-only.json")
        try titleOnlyDocument.jsonData.write(to: titleOnlyURL)
        try await library.deletePersonalDevotional(id: titleOnly.id)
        let importedTitleOnly = try #require(
            try await library.importPersonalDevotional(from: titleOnlyURL).first
        )
        #expect(importedTitleOnly.title == "An Outline")
        #expect(importedTitleOnly.content.isEmpty)
    }

    @Test func exportsPersonalStudyDataThroughPortableFormats() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-study-export-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let sourceLibrary = LampLibrary(rootURL: fixtureURL.appendingPathComponent("SourceLibrary"))
        try await sourceLibrary.saveVerseNote(LampVerseNote(
            id: "personal-notes:43003016",
            reference: 43_003_016,
            title: "The Gospel",
            content: "A saved observation for export.",
            verseReferences: [43_003_016, 43_003_017],
            footnotes: [LampVerseFootnote(id: "1", kind: "explanation", content: "A saved footnote.")],
            lastModified: Date(timeIntervalSince1970: 1_700_000_000)
        ), preserveLastModified: true)
        _ = try await sourceLibrary.saveVerseHighlight(
            translationID: "TEST",
            reference: 43_003_016,
            startOffset: 2,
            endOffset: 11,
            style: .underlineSolid,
            color: "#34c759"
        )
        _ = try await sourceLibrary.saveHighlightSet(LampHighlightSet(
            id: "alternate-highlights",
            name: "Alternate Translation Highlights",
            translationID: "ALT",
            created: Date(timeIntervalSince1970: 1_700_000_000),
            lastModified: Date(timeIntervalSince1970: 1_700_000_001)
        ))
        _ = try await sourceLibrary.saveVerseHighlight(
            translationID: "ALT",
            reference: 43_003_017,
            startOffset: 0,
            endOffset: 4,
            color: "#ffcc00",
            setID: "alternate-highlights"
        )
        _ = try await sourceLibrary.saveHighlightTheme(LampHighlightTheme(
            setID: "alternate-highlights",
            color: "FFCC00",
            style: .highlight,
            name: "Promises"
        ))
        _ = try await sourceLibrary.savePersonalDevotional(LampDevotional(
            id: "personal-writing-export",
            moduleID: LampPersonalModule.writing.id,
            moduleName: LampPersonalModule.writing.name,
            title: "Portable Writing",
            tags: ["export"],
            content: "A personal writing entry for export.",
            created: Date(timeIntervalSince1970: 1_700_000_000),
            lastModified: Date(timeIntervalSince1970: 1_700_000_001)
        ))

        #expect(LampLibrary.supportedExportFormats(for: .writing) == [.lamp, .markdown])
        #expect(LampLibrary.supportedExportFormats(for: .notes) == [.lamp, .markdown])
        #expect(LampLibrary.supportedExportFormats(for: .highlights) == [.lamp])
        let personalWritingURL = fixtureURL.appendingPathComponent("personal-devotionals.lamp")
        let personalNotesURL = fixtureURL.appendingPathComponent("personal-notes.lamp")
        let personalHighlightsURL = fixtureURL.appendingPathComponent("personal-highlights.lamp")
        let personalWritingMarkdownURL = fixtureURL.appendingPathComponent("personal-devotionals.md")
        let personalNotesMarkdownURL = fixtureURL.appendingPathComponent("personal-notes.md")
        try await sourceLibrary.exportPersonalModule(.writing, format: .lamp, to: personalWritingURL)
        try await sourceLibrary.exportPersonalModule(.notes, format: .lamp, to: personalNotesURL)
        try await sourceLibrary.exportPersonalModule(.highlights, format: .lamp, to: personalHighlightsURL)
        try await sourceLibrary.exportPersonalModule(
            .writing,
            format: .markdown,
            to: personalWritingMarkdownURL
        )
        try await sourceLibrary.exportPersonalModule(
            .notes,
            format: .markdown,
            to: personalNotesMarkdownURL
        )
        #expect(try String(contentsOf: personalWritingMarkdownURL, encoding: .utf8)
            .contains("## Portable Writing"))
        let notesMarkdown = try String(contentsOf: personalNotesMarkdownURL, encoding: .utf8)
        #expect(notesMarkdown.contains("## John\n\n### Chapter 3\n\n#### 3:16-17"))
        #expect(notesMarkdown.contains("[^43-3:16-1]: A saved footnote."))

        let markdownImportLibrary = LampLibrary(
            rootURL: fixtureURL.appendingPathComponent("MarkdownImportLibrary")
        )
        #expect(try await markdownImportLibrary.importPersonalMarkdown(
            from: personalNotesMarkdownURL, as: .notes
        ).importedCount == 1)
        let markdownImportedNote = try #require(
            try await markdownImportLibrary.verseNotes(bookNumber: 43, chapterNumber: 3).first
        )
        #expect(markdownImportedNote.title == "The Gospel")
        #expect(markdownImportedNote.verseReferences == [43_003_016, 43_003_017])
        #expect(markdownImportedNote.footnotes.first?.content == "A saved footnote.")
        #expect(try await markdownImportLibrary.importPersonalMarkdown(
            from: personalWritingMarkdownURL, as: .devotionals
        ).importedCount == 1)

        let personalImportLibrary = LampLibrary(
            rootURL: fixtureURL.appendingPathComponent("PersonalImportLibrary")
        )
        #expect(try await personalImportLibrary.importPersonalDevotional(
            from: personalWritingURL
        ).first?.title == "Portable Writing")
        #expect(try await personalImportLibrary.importPersonalStudyData(
            from: personalNotesURL
        ).importedCount == 1)
        #expect(try await personalImportLibrary.importPersonalStudyData(
            from: personalHighlightsURL
        ).importedCount == 2)
        #expect(try await personalImportLibrary.highlightSets().contains {
            $0.id == "alternate-highlights"
                && $0.name == "Alternate Translation Highlights"
                && $0.translationID == "ALT"
        })
        #expect(try await personalImportLibrary.highlightThemes(
            setID: "alternate-highlights"
        ).first?.name == "Promises")

        let notesDocument = try await sourceLibrary.personalNotesDocument(bookNumber: 43)
        let highlightsDocument = try await sourceLibrary.personalHighlightsDocument(
            translationID: "TEST"
        )
        #expect(notesDocument.suggestedJSONFilename == "personal-notes-john.json")
        #expect(highlightsDocument.suggestedModuleFilename == "personal-highlights-TEST.lamp")

        let inspector = ModuleJSONInspector()
        let notesInspection = try inspector.inspect(notesDocument.jsonData)
        let highlightsInspection = try inspector.inspect(highlightsDocument.jsonData)
        #expect(notesInspection.canCompile)
        #expect(notesInspection.statistics["notes"] == 1)
        #expect(highlightsInspection.canCompile)
        #expect(highlightsInspection.statistics["highlights"] == 1)
        let notesJSON = try #require(
            JSONSerialization.jsonObject(with: notesDocument.jsonData) as? [String: Any]
        )
        let chapters = try #require(notesJSON["chapters"] as? [[String: Any]])
        let verses = try #require(chapters.first?["verses"] as? [[String: Any]])
        #expect(verses.first?["title"] as? String == "The Gospel")
        #expect(verses.first?["ev"] as? Int == 43_003_017)

        let notesJSONURL = fixtureURL.appendingPathComponent(notesDocument.suggestedJSONFilename)
        let highlightsJSONURL = fixtureURL.appendingPathComponent(highlightsDocument.suggestedJSONFilename)
        try notesDocument.jsonData.write(to: notesJSONURL)
        try highlightsDocument.jsonData.write(to: highlightsJSONURL)
        let editableLibrary = LampLibrary(rootURL: fixtureURL.appendingPathComponent("EditableLibrary"))
        let notesImport = try await editableLibrary.importPersonalStudyData(from: notesJSONURL)
        let highlightsImport = try await editableLibrary.importPersonalStudyData(from: highlightsJSONURL)
        #expect(notesImport.importedCount == 1)
        #expect(highlightsImport.importedCount == 1)
        let editableNote = try #require(try await editableLibrary.verseNotes(
            reference: 43_003_016
        ).first)
        #expect(editableNote.title == "The Gospel")
        #expect(editableNote.footnotes.first?.content == "A saved footnote.")
        #expect(try await editableLibrary.verseHighlights(
            translationID: "TEST",
            reference: 43_003_016
        ).first?.style == .underlineSolid)
        let duplicateNotesImport = try await editableLibrary.importPersonalStudyData(from: notesJSONURL)
        let duplicateHighlightsImport = try await editableLibrary.importPersonalStudyData(
            from: highlightsJSONURL
        )
        #expect(duplicateNotesImport.importedCount == 0)
        #expect(duplicateNotesImport.skippedCount == 1)
        #expect(duplicateHighlightsImport.importedCount == 0)
        #expect(duplicateHighlightsImport.skippedCount == 1)
        try await sourceLibrary.saveVerseNote(LampVerseNote(
            id: "personal-notes:43003016",
            reference: 43_003_016,
            title: "The Gospel",
            content: "A newer imported observation.",
            lastModified: Date(timeIntervalSince1970: 1_700_000_001)
        ), preserveLastModified: true)
        let updatedNotesDocument = try await sourceLibrary.personalNotesDocument(bookNumber: 43)
        let updatedNotesURL = fixtureURL.appendingPathComponent("updated-notes.json")
        try updatedNotesDocument.jsonData.write(to: updatedNotesURL)
        let updatedImport = try await editableLibrary.importPersonalStudyData(from: updatedNotesURL)
        #expect(updatedImport.importedCount == 1)
        #expect(try await editableLibrary.verseNotes(
            reference: 43_003_016
        ).first?.content == "A newer imported observation.")

        let notesURL = fixtureURL.appendingPathComponent(notesDocument.suggestedModuleFilename)
        let highlightsURL = fixtureURL.appendingPathComponent(highlightsDocument.suggestedModuleFilename)
        _ = try LampModuleCompiler().compile(
            data: notesDocument.jsonData,
            sourceFilename: notesDocument.suggestedJSONFilename,
            destinationURL: notesURL
        )
        _ = try LampModuleCompiler().compile(
            data: highlightsDocument.jsonData,
            sourceFilename: highlightsDocument.suggestedJSONFilename,
            destinationURL: highlightsURL
        )

        let targetLibrary = LampLibrary(rootURL: fixtureURL.appendingPathComponent("TargetLibrary"))
        _ = try await targetLibrary.install(from: notesURL)
        _ = try await targetLibrary.install(from: highlightsURL)
        let importedNote = try #require(try await targetLibrary.moduleVerseNotes(
            moduleID: notesDocument.moduleID,
            reference: 43_003_016
        ).first)
        let importedHighlight = try #require(try await targetLibrary.moduleVerseHighlights(
            moduleID: highlightsDocument.moduleID,
            reference: 43_003_016
        ).first)
        #expect(importedNote.title == "The Gospel")
        #expect(importedNote.content == "A saved observation for export.")
        #expect(importedHighlight.style == .underlineSolid)
        #expect(importedHighlight.color == "34C759")

        let lampImportLibrary = LampLibrary(rootURL: fixtureURL.appendingPathComponent("LampImportLibrary"))
        let notesLampImport = try await lampImportLibrary.importPersonalStudyData(from: notesURL)
        let highlightsLampImport = try await lampImportLibrary.importPersonalStudyData(from: highlightsURL)
        #expect(notesLampImport.importedCount == 1)
        #expect(highlightsLampImport.importedCount == 1)
        #expect(try await lampImportLibrary.verseNotes(reference: 43_003_016).first?.title == "The Gospel")
        #expect(try await lampImportLibrary.verseHighlights(
            translationID: "TEST",
            reference: 43_003_016
        ).first?.color == "34C759")
    }

    @Test func readsCombinedBundledModulesAndRemainingModuleKinds() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-bundled-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let databaseURL = fixtureURL.appendingPathComponent("bundled.sqlite")
        do {
            let queue = try DatabaseQueue(path: databaseURL.path)
            try await queue.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA journal_mode = DELETE")
                try db.execute(sql: #"""
                    CREATE TABLE translations (
                        id TEXT PRIMARY KEY, name TEXT NOT NULL, abbreviation TEXT,
                        language TEXT, description TEXT
                    );
                    CREATE TABLE translation_books (
                        id INTEGER PRIMARY KEY, translation_id TEXT, book_number INTEGER,
                        book_id TEXT, name TEXT, testament TEXT, chapter_count INTEGER
                    );
                    CREATE TABLE translation_verses (
                        id INTEGER PRIMARY KEY, translation_id TEXT, ref INTEGER,
                        book INTEGER, chapter INTEGER, verse INTEGER, text TEXT,
                        paragraph INTEGER, annotations_json TEXT, footnotes_json TEXT,
                        footnote_refs_json TEXT, poetry_json TEXT
                    );
                    CREATE TABLE lexicons (
                        id TEXT PRIMARY KEY, name TEXT, language TEXT
                    );
                    CREATE TABLE dictionary_entries (
                        id INTEGER PRIMARY KEY, module_id TEXT, key TEXT, lemma TEXT,
                        transliteration TEXT, pronunciation TEXT, senses_json TEXT,
                        metadata_json TEXT, search_text TEXT
                    );
                    CREATE TABLE lexicon_mappings (
                        id INTEGER PRIMARY KEY AUTOINCREMENT, mapping_id TEXT,
                        source_key TEXT, target_keys_json TEXT
                    );
                    CREATE TABLE modules (
                        id TEXT PRIMARY KEY, type TEXT, name TEXT, series_abbrev TEXT
                    );
                    CREATE TABLE commentary_units (
                        id TEXT PRIMARY KEY, module_id TEXT, book INTEGER, chapter INTEGER,
                        sv INTEGER, ev INTEGER, unit_type TEXT, level INTEGER, title TEXT,
                        introduction_json TEXT, translation_json TEXT, commentary_json TEXT,
                        footnotes_json TEXT, order_index INTEGER
                    );
                    CREATE TABLE devotional_entries (
                        id TEXT PRIMARY KEY, module_id TEXT, title TEXT, subtitle TEXT,
                        author TEXT, date TEXT, tags TEXT, category TEXT, series_name TEXT,
                        series_order INTEGER, key_scriptures_json TEXT, summary_json TEXT,
                        content_json TEXT, footnotes_json TEXT, created INTEGER,
                        last_modified INTEGER, search_text TEXT
                    );
                    CREATE TABLE plans (
                        id TEXT PRIMARY KEY, name TEXT, description TEXT, author TEXT,
                        full_description TEXT, duration INTEGER, readings_per_day INTEGER
                    );
                    CREATE TABLE plan_days (
                        plan_id TEXT, day INTEGER, readings_json TEXT
                    );
                    CREATE TABLE quiz_modules (
                        id TEXT PRIMARY KEY, plan_id TEXT, name TEXT, description TEXT,
                        questions_per_reading INTEGER, age_groups_json TEXT
                    );
                    CREATE TABLE quiz_questions (
                        id INTEGER PRIMARY KEY, quiz_module_id TEXT, day INTEGER,
                        sv INTEGER, ev INTEGER, age_group TEXT, question_index INTEGER,
                        question_json TEXT, answer_json TEXT, theme TEXT,
                        christ_focused INTEGER, references_json TEXT,
                        cross_references_json TEXT
                    );

                    INSERT INTO translations VALUES ('BIBLE', 'Bundled Bible', 'BB', 'en', NULL);
                    INSERT INTO translation_books VALUES (1, 'BIBLE', 1, 'Gen', 'Genesis', 'OT', 1);
                    INSERT INTO translation_verses VALUES (
                        1, 'BIBLE', 1001001, 1, 1, 1, 'In the beginning', 1,
                        NULL, NULL, NULL, NULL
                    );
                    INSERT INTO lexicons VALUES ('DICT', 'Bundled Dictionary', 'en');
                    INSERT INTO dictionary_entries VALUES (
                        1, 'DICT', 'G1', 'alpha', NULL, NULL,
                        '[{"definition":"first"}]', NULL, 'first'
                    );
                    INSERT INTO dictionary_entries VALUES (
                        2, 'DICT', 'BDB3', 'ab', NULL, NULL,
                        '[{"definition":"BDB first"}]', NULL, 'BDB first'
                    );
                    INSERT INTO dictionary_entries VALUES (
                        3, 'DICT', 'BDB9264', 'ab', NULL, NULL,
                        '[{"definition":"BDB second"}]', NULL, 'BDB second'
                    );
                    INSERT INTO lexicon_mappings (mapping_id, source_key, target_keys_json)
                    VALUES ('strongs_hebrew_to_bdb', 'H3', '["BDB3","BDB9264"]');
                    INSERT INTO modules VALUES ('COMM', 'commentary', 'Bundled Commentary', 'BC');
                    INSERT INTO modules VALUES ('DEV', 'devotional', 'Bundled Devotionals', NULL);
                    INSERT INTO commentary_units VALUES (
                        'c1', 'COMM', 1, 1, 1001001, NULL, 'verse', 1, NULL,
                        NULL, NULL, '"Creation commentary"', NULL, 0
                    );
                    INSERT INTO devotional_entries VALUES (
                        'dev1', 'DEV', 'Creation Hope', NULL, 'Author', '2026-08-02',
                        'hope', 'reflection', NULL, NULL,
                        '[{"sv":1001001,"label":"Genesis 1:1"}]',
                        '"A summary"',
                        '[{"type":"paragraph","content":{"text":"A devotional body"}}]',
                        NULL, 1700000000, 1700000001, 'Creation Hope A devotional body'
                    );
                    INSERT INTO plans VALUES ('PLAN', 'Bundled Plan', NULL, NULL, NULL, 1, 1);
                    INSERT INTO plan_days VALUES ('PLAN', 1, '[{"sv":1001001,"ev":1001999}]');
                    INSERT INTO quiz_modules VALUES (
                        'QUIZ', 'PLAN', 'Bundled Quiz', NULL, 1,
                        '[{"id":"adult","label":"Adult","ageRange":"18+"}]'
                    );
                    INSERT INTO quiz_questions VALUES (
                        1, 'QUIZ', 1, 1001001, 1001999, 'adult', 0,
                        '{"text":"Who created?","annotations":[{"type":"scripture","start":0,"end":3,"text":"Who","data":{"sv":1001001,"ev":1001002}}]}',
                        '{"text":"God created.","annotations":[{"type":"scripture","start":0,"end":3,"text":"God","data":{"sv":1001003}}]}',
                        'doctrine', 0,
                        '[1001001]', '[]'
                    );
                    """#)
            }
        }

        let archiveURL = fixtureURL.appendingPathComponent("bundled_modules.db.zlib")
        let databaseData = try Data(contentsOf: databaseURL)
        let compressedData = try LampZlib.compress(databaseData)
        try compressedData.write(to: archiveURL)
        let library = LampLibrary(
            rootURL: fixtureURL.appendingPathComponent("Library"),
            bundledModulesArchiveURL: archiveURL
        )

        let modules = try await library.installedModules()
        #expect(modules.count == 6)
        #expect(modules.filter { !$0.isBundled }.isEmpty)
        #expect(library.installedDatabaseURL(moduleID: "BIBLE") == nil)
        #expect(try await library.chapter(moduleID: "BIBLE", bookNumber: 1, chapterNumber: 1)
            .verses.first?.text == "In the beginning")
        #expect(try await library.searchDictionaries(query: "alpha").first?.moduleID == "DICT")
        #expect(try await library.lexiconMappings(sourceKey: "h0003") == ["BDB3", "BDB9264"])
        let mappedEntries = try await library.dictionaryEntries(
            keys: try await library.lexiconMappings(sourceKey: "H3")
        )
        #expect(mappedEntries.map(\.key) == ["BDB3", "BDB9264"])
        #expect(try await library.commentary(bookNumber: 1, chapterNumber: 1).first?.moduleID == "COMM")
        #expect(try await library.devotionals().first?.content == "A devotional body")
        #expect(try await library.readingPlans().first?.id == "PLAN")
        #expect(try await library.quizModules(planID: "PLAN").first?.id == "QUIZ")
        let questions = try await library.quizQuestions(moduleID: "QUIZ", day: 1, ageGroup: "adult")
        #expect(questions.first?.question == "Who created?")
        #expect(questions.first?.answer == "God created.")
        #expect(questions.first?.questionAnnotations.first?.startReference == 1_001_001)
        #expect(questions.first?.questionAnnotations.first?.endReference == 1_001_002)
        #expect(questions.first?.answerAnnotations.first?.startReference == 1_001_003)

        let creationResults = try await library.searchModules(query: "Creation")
        #expect(creationResults.contains { $0.kind == .commentary && $0.moduleID == "COMM" })
        #expect(creationResults.contains { $0.kind == .devotional && $0.moduleID == "DEV" })
        let quizResults = try await library.searchModules(query: "God", kinds: [.quiz])
        #expect(quizResults.first?.moduleID == "QUIZ")
        #expect(quizResults.first?.startReference == 1_001_001)
        let planResults = try await library.searchModules(query: "Bundled", kinds: [.plan])
        #expect(planResults.first?.moduleID == "PLAN")
    }
}
