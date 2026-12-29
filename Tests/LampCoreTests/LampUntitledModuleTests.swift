import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// A damaged or hand-made file can hold a NULL title. GRDB stops the app on
/// one read as a plain String, so each must be refused or named another way.
@MainActor
struct LampUntitledModuleTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client

    /// The least of each layout that `inspectDatabase` tells apart.
    enum Layout: String, CaseIterable, Sendable {
        case translation, translations, dictionary, series, book, plan, quiz
        case commentary, notes, writing, highlights, highlightSets

        /// Its readers take the name from the file, so it can't do without.
        var needsAName: Bool {
            switch self {
            case .translation, .translations, .dictionary, .series, .book, .plan, .quiz: true
            case .commentary, .notes, .writing, .highlights, .highlightSets: false
            }
        }

        var kind: LampModuleKind {
            switch self {
            case .translation, .translations: .translation
            case .dictionary: .dictionary
            case .series, .commentary: .commentary
            case .book: .book
            case .plan: .plan
            case .quiz: .quiz
            case .notes: .notes
            case .writing: .devotional
            case .highlights, .highlightSets: .highlights
            }
        }

        /// `name` and `id` as SQL: a quoted string or NULL.
        func sql(id: String, name: String) -> String {
            switch self {
            case .translation:
                """
                CREATE TABLE translation_meta (id TEXT, name TEXT, abbreviation TEXT, language TEXT);
                INSERT INTO translation_meta VALUES (\(id), \(name), NULL, NULL);
                """
            case .translations:
                """
                CREATE TABLE translations (id TEXT, name TEXT, abbreviation TEXT, language TEXT);
                INSERT INTO translations VALUES (\(id), \(name), NULL, NULL);
                """
            case .dictionary:
                """
                CREATE TABLE module_metadata (id TEXT, name TEXT, language TEXT);
                INSERT INTO module_metadata VALUES (\(id), \(name), NULL);
                """
            case .series:
                """
                CREATE TABLE series_meta (id TEXT, name TEXT, abbreviation TEXT, language TEXT);
                INSERT INTO series_meta VALUES (\(id), \(name), NULL, NULL);
                """
            case .book:
                """
                CREATE TABLE book_modules (id TEXT, title TEXT, language TEXT);
                INSERT INTO book_modules VALUES (\(id), \(name), NULL);
                """
            case .plan:
                "CREATE TABLE plans (id TEXT, name TEXT); INSERT INTO plans VALUES (\(id), \(name));"
            case .quiz:
                "CREATE TABLE quiz_modules (id TEXT, name TEXT); INSERT INTO quiz_modules VALUES (\(id), \(name));"
            case .commentary:
                """
                CREATE TABLE commentary_books (module_id TEXT, title TEXT, book_number INTEGER);
                INSERT INTO commentary_books VALUES (\(id), \(name), 1);
                """
            case .notes:
                """
                CREATE TABLE module_meta (id TEXT, name TEXT);
                INSERT INTO module_meta VALUES (\(id), \(name));
                \(LampPersonalNotesFile.schema)
                """
            case .writing:
                """
                CREATE TABLE module_meta (id TEXT, name TEXT);
                INSERT INTO module_meta VALUES (\(id), \(name));
                \(LampPersonalWritingFile.schema)
                """
            case .highlights:
                """
                CREATE TABLE module_meta (id TEXT);
                INSERT INTO module_meta VALUES (\(id));
                CREATE TABLE highlight_meta (id TEXT, name TEXT, translation_id TEXT);
                INSERT INTO highlight_meta VALUES ('set', \(name), 'BSBs');
                """
            case .highlightSets:
                """
                CREATE TABLE highlight_sets (id TEXT, module_id TEXT, name TEXT, translation_id TEXT);
                INSERT INTO highlight_sets VALUES ('set', \(id), \(name), 'BSBs');
                """
            }
        }

        func file(in root: URL, id: String = "'study'", name: String) throws -> URL {
            try LampUntitledModuleTests.pack(sql(id: id, name: name), named: "study", in: root)
        }
    }

    nonisolated static func pack(_ sql: String, named name: String, in root: URL) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = folder.appendingPathComponent("module.sqlite")
        let queue = try DatabaseQueue(path: database.path)
        try queue.write { try $0.execute(sql: sql) }
        try queue.close()
        let file = folder.appendingPathComponent("\(name).lamp")
        try LampPublishedSQLite.pack(fileAt: database, to: file)
        return file
    }

    /// The archive at `source`, with `sql` run on its database.
    private static func changed(_ source: URL, in root: URL, by sql: String) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = folder.appendingPathComponent("module.sqlite")
        try LampZlib.decompress(Data(contentsOf: source)).write(to: database)
        let queue = try DatabaseQueue(path: database.path)
        try queue.write { try $0.execute(sql: sql) }
        try queue.close()
        let file = folder.appendingPathComponent(source.lastPathComponent)
        try LampPublishedSQLite.pack(fileAt: database, to: file)
        return file
    }

    @Test(arguments: Layout.allCases)
    func aFileWithNoTitleIsRefusedOrNamedByItsID(_ layout: Layout) async throws {
        let client = try Client()
        defer { client.remove() }
        let named = try await client.library.install(from: layout.file(in: client.root, name: "'Study'"))
        #expect(named.name == "Study")
        #expect(named.kind == layout.kind)
        try await client.library.remove(moduleID: "study")

        let untitled = try layout.file(in: client.root, name: "NULL")
        if layout.needsAName {
            await #expect(throws: LampLibraryError.missingModuleMetadata) {
                try await client.library.install(from: untitled)
            }
            #expect(try await client.library.installedModules().isEmpty)
        } else {
            #expect(try await client.library.install(from: untitled).name == "study")
        }
    }

    @Test(arguments: Layout.allCases.filter(\.needsAName))
    func aFileWithNoIdentifierIsRefused(_ layout: Layout) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try layout.file(in: client.root, id: "NULL", name: "'Study'")
        await #expect(throws: LampLibraryError.missingModuleMetadata) {
            try await client.library.install(from: file)
        }
    }

    @Test(arguments: Layout.allCases.filter(\.needsAName))
    func syncRefusesAnUntitledDownloadOnceAndTakesTheRest(_ layout: Layout) async throws {
        let client = try Client()
        defer { client.remove() }
        let path = try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(layout.kind), moduleID: "study")
        let good = "Books/zeal.lamp"
        try await client.store.seed(.init())
        _ = try await client.store.write(
            fileAt: layout.file(in: client.root, name: "NULL"), to: path, condition: .ifAbsent
        )
        _ = try await client.store.write(
            fileAt: SyncModuleFixture.studyBook(in: client.root, id: "zeal"), to: good, condition: .ifAbsent
        )

        #expect(try await client.pass().contains(good))
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        #expect(try await client.library.installedModules().map(\.id) == ["zeal"])

        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.store.downloads(of: path) == 1)
    }

    /// An installed notes or writing file is read in place, so a row its
    /// reader can't decode would stop the app each time it was opened.
    @Test func anInstallWithARowItsReaderCannotDecodeIsRefused() async throws {
        let client = try Client()
        defer { client.remove() }
        for (fixture, table, column) in [
            (SyncModuleFixture.study, "note_entries", "content"), (.daily, "devotional_entries", "title")
        ] {
            let whole = try fixture.file(in: client.root, content: "Daybreak")
            let file = try Self.changed(whole, in: client.root, by: Self.emptying(column, of: table))
            await #expect(throws: LampPortableModuleInspector.InspectionError.missingImportSchema("\(table).\(column)")) {
                try await client.library.install(from: file)
            }
        }
        #expect(try await client.library.installedModules().isEmpty)
    }

    /// The same table without its NOT NULL constraints, and with one row's
    /// value taken away.
    private static func emptying(_ column: String, of table: String) -> String {
        """
        CREATE TABLE loose AS SELECT * FROM \(table);
        DROP TABLE \(table);
        ALTER TABLE loose RENAME TO \(table);
        UPDATE \(table) SET \(column) = NULL;
        """
    }

    /// The reader's own collections are merged, not installed. A pass that
    /// left the row out would then publish the collection without it.
    @Test func syncLeavesACollectionItCannotDecodeAsItIs() async throws {
        let client = try Client()
        defer { client.remove() }
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let folder = client.root.appendingPathComponent("Collections", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let notes = folder.appendingPathComponent("notes.lamp")
        try LampPersonalNotesFile.archive(rows: [
            .init(id: "notes:1001001", moduleID: "notes", reference: 1_001_001, content: "Daybreak",
                  verseReferencesJSON: "[]", footnotesJSON: "[]", lastModified: 1_700_000_000)
        ], moduleID: "notes", name: "My Notes").write(to: notes)
        let writing = folder.appendingPathComponent("writing.lamp")
        try LampPersonalWritingFile.archive([
            LampDevotional(id: "morning", moduleID: "writing", moduleName: "My Writing", title: "Morning",
                           content: "Daybreak", created: stamp, lastModified: stamp, isEditable: true)
        ], moduleID: "writing").write(to: writing)
        let marks = """
            CREATE TABLE module_format (module_id TEXT, module_type TEXT);
            INSERT INTO module_format VALUES ('marks', 'highlights');
            CREATE TABLE highlight_meta (id TEXT, name TEXT, description TEXT, translation_id TEXT,
                created INTEGER, last_modified INTEGER);
            INSERT INTO highlight_meta VALUES ('set', NULL, NULL, 'BSBs', 1700000000, 1700000000);
            CREATE TABLE highlights (id INTEGER PRIMARY KEY, ref INTEGER, sc INTEGER, ec INTEGER, style INTEGER, color TEXT);
            INSERT INTO highlights VALUES (1, 1001001, 0, 5, 0, NULL);
            CREATE TABLE highlight_themes (color TEXT, style INTEGER, name TEXT, description TEXT);
            """
        let files = [
            "Notes/notes.lamp": try Self.changed(notes, in: client.root, by: Self.emptying("content", of: "note_entries")),
            "Writing/writing.lamp":
                try Self.changed(writing, in: client.root, by: Self.emptying("title", of: "devotional_entries")),
            "Highlights/marks.lamp": try Self.pack(
                marks + "INSERT INTO highlight_themes VALUES ('FFCC00', 0, NULL, NULL);", named: "marks", in: client.root
            )
        ]
        // The reader's notes and writing merge as one group, which the first
        // failure ends, so each file has a server and a library of its own.
        for (path, file) in files {
            let client = try Client()
            defer { client.remove() }
            try await client.library.setPersonalVerseNote(
                reference: 1_001_002, moduleID: LampPersonalModule.notes.id, content: "Mine"
            )
            _ = try await client.library.savePersonalDevotional(LampDevotional(
                id: "mine", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Mine",
                content: "Mine", isEditable: true
            ))
            let good = "Books/zeal.lamp"
            try await client.store.seed(.init())
            _ = try await client.store.write(fileAt: file, to: path, condition: .ifAbsent)
            _ = try await client.store.write(
                fileAt: SyncModuleFixture.studyBook(in: client.root, id: "zeal"), to: good, condition: .ifAbsent
            )
            #expect(try await client.pass().contains(good))
            for pass in 1...2 {
                let failures = client.lastOutcome?.failures ?? []
                #expect(failures.count == 1, "\(path): \(failures)")
                #expect(client.lastOutcome?.uploaded.contains(path) == false)
                #expect(client.store.downloads(of: path) == pass)
                _ = try await client.pass()
            }
            #expect(try await client.library.verseNotes().map(\.content) == ["Mine"])
            #expect(try await client.library.personalDevotionals().map(\.title) == ["Mine"])
            #expect(try await client.library.highlightSets().isEmpty)
        }

        // A set with no name, and a mark with no colour, are taken in.
        let whole = try Self.pack(marks, named: "marks", in: client.root)
        #expect(try await client.library.importPersonalStudyData(from: whole).importedCount == 1)
        // One with no verse, or no place in it, can't be, nor can the marks beside it.
        for column in ["ref", "sc"] {
            let placeless = try Self.pack(marks + """
                INSERT INTO highlights VALUES (2, 1001002, 0, 5, 0, NULL);
                UPDATE highlights SET \(column) = NULL WHERE id = 2;
                """, named: "marks", in: client.root)
            await #expect(throws: LampLibraryError.unsupportedModuleSchema) {
                try await client.library.importPersonalStudyData(from: placeless)
            }
        }
    }

    /// Installed before such a file was refused, it is still listed, read
    /// and searched, and sync reads a writing to learn its pictures.
    @Test func whatWasInstalledBeforeWithoutAValueCanStillBeRead() async throws {
        for (fixture, table, column) in [
            (SyncModuleFixture.daily, "devotional_entries", "title"), (.daily, "devotional_entries", "content_json"),
            (.study, "note_entries", "content"), (.study, "note_entries", "id")
        ] {
            let client = try Client()
            defer { client.remove() }
            let whole = try fixture.file(in: client.root, content: "Daybreak")
            try await client.library.install(from: whole)
            let damaged = try Self.changed(whole, in: client.root, by: Self.emptying(column, of: table))
            let folder = client.library.rootURL.appendingPathComponent("Databases")
            let name = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path).first)
            try LampZlib.decompress(Data(contentsOf: damaged)).write(to: folder.appendingPathComponent(name))

            let library = LampLibrary(rootURL: client.library.rootURL)
            if fixture == .daily {
                #expect(try await library.devotionals(moduleID: "daily").map(\.title) == [column == "title" ? "Untitled" : "Morning"])
                let found = try await library.searchModules(
                    query: column == "title" ? "Daybreak" : "Morning", kinds: [.devotional]
                )
                #expect(found.map(\.title) == [column == "title" ? "Untitled" : "Morning"])
            } else {
                let notes = try await library.moduleVerseNotes(
                    moduleID: "study", bookNumber: 1, chapterNumber: 1
                )
                #expect(notes.map(\.content) == [column == "content" ? "" : "Daybreak"])
                if column == "content" {
                    #expect(try await library.notesAndHighlights().items.map(\.excerpt) == [""])
                } else {
                    #expect(try await library.searchModules(query: "Daybreak", kinds: [.notes]).count == 1)
                }
            }
        }
    }

    @Test func installedMarksInAnUnnamedSetAreListedByTheirModule() async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try Self.pack("""
            CREATE TABLE module_format (module_id TEXT, module_type TEXT);
            INSERT INTO module_format VALUES ('marks', 'highlights');
            CREATE TABLE highlight_meta (id TEXT, name TEXT, description TEXT, translation_id TEXT,
                created INTEGER, last_modified INTEGER);
            INSERT INTO highlight_meta VALUES ('set', NULL, NULL, 'BSBs', 1700000000, 1700000000);
            CREATE TABLE highlights (id INTEGER PRIMARY KEY, ref INTEGER, sc INTEGER, ec INTEGER, style INTEGER, color TEXT);
            INSERT INTO highlights VALUES (1, 1001001, 0, 5, 0, NULL);
            """, named: "marks", in: client.root)
        let module = try await client.library.install(from: file)
        #expect(module.name == "marks")
        #expect(try await client.library.notesAndHighlights().items.map(\.moduleName) == ["marks"])
    }

    @Test func aTranslationWithAnUnnumberedBookIsRefused() async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try Self.pack(Layout.translation.sql(id: "'study'", name: "'Study'") + """
            CREATE TABLE books (id INT, book_id TEXT, name TEXT, testament TEXT, chapter_count INTEGER);
            INSERT INTO books VALUES (NULL, 'Gen', 'Genesis', 'OT', 50);
            """, named: "study", in: client.root)
        await #expect(throws: LampLibraryError.unsupportedModuleSchema) {
            try await client.library.install(from: file)
        }
    }
}
