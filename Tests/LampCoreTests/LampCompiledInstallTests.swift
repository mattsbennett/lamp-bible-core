import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

struct LampCompiledInstallTests {
    private typealias Media = LampModuleMediaImportTests
    private typealias Fixture = Media.Fixture
    private let compiler = LampModuleCompiler()

    private static let quiz = #"""
        {"meta":{"schemaVersion":"1.0","id":"Q","type":"quiz","planId":"P","name":"Quiz",
                 "ageGroups":[{"id":"adult","label":"Adult","ageRange":"18+"}]},
         "days":[{"day":1,"readings":[{"sv":1001001,"ev":1001999,"quizzes":{"adult":[{
           "question":{"text":"Who?"},"answer":"God.","theme":"doctrine","christFocused":false,"references":[1001001]
         }]}}]}]}
        """#

    private func unpack(_ result: ModuleCompilationResult) throws -> URL {
        let url = result.outputURL.deletingLastPathComponent().appendingPathComponent("input.sqlite")
        try LampZlib.decompress(fileAt: result.outputURL, to: url)
        return url
    }

    private func compile(_ json: String, id: String, in fixture: Fixture) throws -> ModuleCompilationResult {
        try compiler.compile(
            data: Data(json.utf8), sourceFilename: "\(id).json",
            destinationURL: fixture.root.appendingPathComponent("\(id).lamp")
        )
    }

    private func quiz(in fixture: Fixture) throws -> URL {
        try unpack(compile(Self.quiz, id: "Q", in: fixture))
    }

    @Test func unpackedQuizInstallsAsItsArchiveWithTheCompilersDigest() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try compile(Self.quiz, id: "Q", in: fixture)
        let other = LampLibrary(rootURL: fixture.root.appendingPathComponent("Other"))
        let expected = try await other.installReporting(from: result.outputURL)
        let installed = try await fixture.library.installReporting(compiledDatabaseAt: unpack(result))
        #expect(installed == expected)
        #expect(installed.module.compressedByteCount == result.compressedByteCount)
        let stored = try fixture.stored("Modules", "lamp")
        #expect(try LampSyncContentRevision.digest(forFileAt: stored) == result.sha256)
        let rows = try await fixture.library.quizQuestions(moduleID: "Q", day: 1)
        #expect(rows.map(\.question) == ["Who?"])
        #expect(try await other.quizQuestions(moduleID: "Q", day: 1) == rows)
    }

    // Apple only: copyItem can preserve the source file's UF_HIDDEN flag.
    #if canImport(Darwin)
    @Test(arguments: [false, true])
    func aHiddenSourceInstallsVisiblyForTheLibraryAndSync(unpacked: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try compile(Self.quiz, id: "Q", in: fixture)
        var source = try unpacked ? unpack(result) : result.outputURL
        var values = URLResourceValues()
        values.isHidden = true
        try source.setResourceValues(values)

        let library = fixture.library
        let installed = if unpacked {
            try await library.install(compiledDatabaseAt: source)
        } else {
            try await library.install(from: source)
        }

        #expect(try await library.installedModules() == [installed])
        let files = try await library.installedModuleFiles()
        #expect(files.map(\.module) == [installed])
        let archive = try fixture.stored("Modules", "lamp")
        #expect(try archive.resourceValues(forKeys: [.isHiddenKey]).isHidden == false)
        #expect(try URL(fileURLWithPath: source.path).resourceValues(forKeys: [.isHiddenKey]).isHidden == true)
    }
    #endif

    @Test func aBookWithALongIDInstallsAndSurvivesReinspection() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = String(repeating: "B", count: 16_385)
        let database = fixture.root.appendingPathComponent("book.sqlite")
        try compiler.makeEmptyDatabase(kind: .book, moduleID: id, at: database)
        let queue = try DatabaseQueue(path: database.path)
        try await queue.write { db in
            try db.execute(sql: """
                INSERT INTO book_modules(id, title, language, schema_version) VALUES (?, 'Book', 'en', '1.0')
                """, arguments: [id])
        }
        try queue.close()
        try compiler.finishDatabase(at: database)
        let installed = try await fixture.library.install(compiledDatabaseAt: database)
        #expect(installed.kind == .book)
        #expect(installed.id == id)

        let reopened = LampLibrary(rootURL: fixture.libraryRoot)
        #expect(try await reopened.installedModules() == [installed])
        #expect(await reopened.installedModuleInspections == 1)
    }

    @Test func aDatabaseNamingNoModuleCannotTakeItsFilename() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = fixture.root.appendingPathComponent("plausible.sqlite")
        // A legacy notes database can take a .lamp's name as its ID.
        try await DatabaseQueue(path: url.path).write { db in
            try db.execute(sql: "CREATE TABLE note_entries (id TEXT PRIMARY KEY)")
        }
        await #expect(throws: LampLibraryError.missingModuleMetadata) {
            try await fixture.library.install(compiledDatabaseAt: url)
        }
    }

    @Test func foreignQuizRowsAreRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = try quiz(in: fixture)
        try await DatabaseQueue(path: url.path).writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA foreign_keys = OFF")
            try db.execute(sql: "UPDATE quiz_questions SET quiz_module_id = 'other'")
        }
        await #expect(throws: LampPortableModuleInspector.InspectionError.foreignRows("quiz_questions")) {
            try await fixture.library.install(compiledDatabaseAt: url)
        }
    }

    @Test(arguments: ["WAL", "-wal", "-journal"])
    func unfinishedDatabasesAreRefused(_ state: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = try quiz(in: fixture)
        if state == "WAL" {
            let queue = try DatabaseQueue(path: url.path)
            let mode = try await queue.writeWithoutTransaction { db in
                try String.fetchOne(db, sql: "PRAGMA journal_mode = WAL")
            }
            #expect(mode == "wal")
            try queue.close()
            #expect(!FileManager.default.fileExists(atPath: url.path + "-wal"))
        } else {
            try Data().write(to: URL(fileURLWithPath: url.path + state))
        }
        await #expect(throws: LampLibraryError.databaseNotFinished) {
            try await fixture.library.install(compiledDatabaseAt: url)
        }
    }

    @Test(arguments: [false, true])
    func aDatabaseInOldImportStagingIsRefusedBeforeCleanup(throughLink: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let manager = FileManager.default
        let staging = fixture.libraryRoot.appendingPathComponent(LampLibrary.importStagingFolderName)
        let old = staging.appendingPathComponent("old")
        try manager.createDirectory(at: old, withIntermediateDirectories: true)
        let database = old.appendingPathComponent("input.sqlite")
        try manager.moveItem(at: quiz(in: fixture), to: database)
        try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: old.path)
        let link = fixture.root.appendingPathComponent("link")
        try manager.createSymbolicLink(at: link, withDestinationURL: old)
        let source = throughLink ? link.appendingPathComponent("input.sqlite") : database

        await #expect(throws: LampLibraryError.databaseInImportStaging) {
            try await fixture.library.install(compiledDatabaseAt: source)
        }
        #expect(manager.fileExists(atPath: database.path))
    }

    @Test func thePackerStampsOnlyTheStagedCopy() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = try quiz(in: fixture)
        let original = try Data(contentsOf: url)
        var foreign = original
        foreign.replaceSubrange(96..<100, with: [0, 45, 198, 192])
        try foreign.write(to: url)

        try await fixture.library.install(compiledDatabaseAt: url)

        #expect(try Data(contentsOf: url) == foreign)
        let installed = try fixture.stored("Databases", "sqlite")
        #expect(try Data(contentsOf: installed) == original)
        let packed = try Data(contentsOf: fixture.stored("Modules", "lamp"))
        #expect(try LampZlib.decompress(packed) == original)

        // A staged copy alone cannot protect an input at the final destination.
        try foreign.write(to: installed)
        await #expect(throws: CocoaError.self) {
            try await fixture.library.install(compiledDatabaseAt: installed)
        }
        #expect(try Data(contentsOf: installed) == foreign)
    }

    private func bookWithPicture(in fixture: Fixture, corrupt: Bool = false) throws -> URL {
        let url = try unpack(compile(Media.book, id: "B", in: fixture))
        try DatabaseQueue(path: url.path).write { db in
            try Media.createTable(in: db)
            try Media.insert("figures/one.png", Media.one, in: db)
            if corrupt {
                try db.execute(sql: "UPDATE module_media SET sha256 = ?", arguments: [Media.sha(Media.two)])
            }
        }
        return url
    }

    @Test func aFailedReplacementKeepsBothPreviousFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = try compile(Media.book.replacingOccurrences(of: "Pictures", with: "Earlier"), id: "B", in: fixture)
        let installed = try await fixture.library.install(from: first.outputURL)
        let database = try fixture.stored("Databases", "sqlite")
        let digest = try LampSyncContentRevision.digest(forFileAt: database)
        let replacement = try bookWithPicture(in: fixture, corrupt: true)

        do {
            try await fixture.library.install(compiledDatabaseAt: replacement)
            Issue.record("Installed a picture with the wrong digest")
        } catch LampLibraryError.invalidModuleMedia {}

        #expect(try LampSyncContentRevision.digest(forFileAt: database) == digest)
        #expect(try LampSyncContentRevision.digest(forFileAt: fixture.stored("Modules", "lamp")) == first.sha256)
        #expect(try await fixture.library.installedModules() == [installed])
        let staging = fixture.libraryRoot.appendingPathComponent(LampLibrary.importStagingFolderName)
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)
    }

    @Test func aCachedReaderSeesTheReplacementQuestions() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = try quiz(in: fixture)
        let library = fixture.library
        try await library.install(compiledDatabaseAt: url)
        #expect(try await library.quizQuestions(moduleID: "Q", day: 1).map(\.question) == ["Who?"])
        try await DatabaseQueue(path: url.path).write { db in
            try db.execute(sql: #"UPDATE quiz_questions SET question_json = '{"text":"Why?"}'"#)
        }
        try await library.install(compiledDatabaseAt: url)
        #expect(try await library.quizQuestions(moduleID: "Q", day: 1).map(\.question) == ["Why?"])
    }

    @Test func carriedMediaIsPlacedAndStrippedBeforeTheOnlyPack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = try bookWithPicture(in: fixture)
        let installation = try await fixture.library.installReporting(compiledDatabaseAt: url)
        let packs = await fixture.library.stagedModulePacks
        #expect(packs == 1)
        #expect(installation.media.files == [.init(path: "figures/one.png", outcome: .placed)])
        #expect(try Data(contentsOf: fixture.libraryRoot.appendingPathComponent("Media/Books/B/figures/one.png")) == Media.one)
        #expect(try fixture.tables(in: url).contains("module_media"))
        #expect(try !fixture.tables(in: fixture.stored("Databases", "sqlite")).contains("module_media"))
        let unpacked = fixture.root.appendingPathComponent("stored.sqlite")
        try LampZlib.decompress(fileAt: fixture.stored("Modules", "lamp"), to: unpacked)
        #expect(try !fixture.tables(in: unpacked).contains("module_media"))
    }

    @Test(arguments: ["-journal", "-wal", "-shm"])
    func anExistingSidecarIsPreservedAndPreventsDatabaseCreation(_ suffix: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = fixture.root.appendingPathComponent("empty.sqlite")
        let sidecar = URL(fileURLWithPath: url.path + suffix)
        let original = try Data(contentsOf: quiz(in: fixture))
        try original.write(to: sidecar)

        do {
            try compiler.makeEmptyDatabase(kind: .quiz, moduleID: "Q", at: url)
            Issue.record("Created a database beside an existing \(suffix) file")
        } catch ModuleCompilationError.invalidValue(let path, _) {
            #expect(path == sidecar.path)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try Data(contentsOf: sidecar) == original)
    }

    @Test func aNULInTheModuleIDIsRefusedBeforeCreatingTheDatabase() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = fixture.root.appendingPathComponent("empty.sqlite")
        do {
            try compiler.makeEmptyDatabase(kind: .quiz, moduleID: "Q\0other", at: url)
            Issue.record("Accepted a module ID containing a NUL")
        } catch ModuleCompilationError.invalidValue(path: "/meta/id", expected: _) {}
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    private func example(_ kind: LampModuleKind, asSeries: Bool, in fixture: Fixture) throws -> ModuleCompilationResult {
        switch kind {
        case .quiz: return try compile(Self.quiz, id: "Q", in: fixture)
        case .book: return try compile(Media.book, id: "B", in: fixture)
        case .translation: return try compile(Media.translation, id: "T", in: fixture)
        case .plan:
            return try compile(#"""
                {"meta":{"schemaVersion":"1.0","id":"P","type":"plan","name":"Plan"},
                 "days":[{"day":1,"readings":[{"sv":1001001,"ev":1001999}]}]}
                """#, id: "P", in: fixture)
        case .highlights:
            return try compile(#"""
                {"meta":{"schemaVersion":"1.0","id":"H","type":"highlights","translationId":"T",
                         "themes":[{"color":"#ffcc00","style":0,"name":"Theme"}]},
                 "verses":[{"ref":43001001,"highlights":[{"sc":0,"ec":3,"style":0,"color":"#ffcc00"}]}]}
                """#, id: "H", in: fixture)
        case .notes:
            return try compile(#"""
                {"meta":{"schemaVersion":"1.1","id":"N","type":"notes","name":"Notes"},
                 "book":"Gen","bookNumber":1,"chapters":[{"chapter":1,"verses":[
                    {"sv":1001004,"commentary":{"text":"Waiting with patience."}}]}]}
                """#, id: "N", in: fixture)
        case .devotional:
            return try compile(#"""
                {"meta":{"schemaVersion":"1.1","id":"D","type":"devotional","title":"Daily"},
                 "content":[{"type":"paragraph","content":{"text":"Read on"}}]}
                """#, id: "D", in: fixture)
        case .dictionary:
            return try compile(#"""
                {"meta":{"schemaVersion":"3.1","id":"L","type":"dictionary","name":"Lexicon","keyType":"headword","language":"english"},
                 "entries":[{"key":"sanctuary","lemma":"Sanctuary","division":"S",
                             "blocks":[{"type":"paragraph","content":{"text":"See Temple."}}]}]}
                """#, id: "L", in: fixture)
        case .commentary:
            let volume = #"""
                {"meta":{"schemaVersion":"2.3","id":"V","type":"commentary","seriesAbbrev":"EX","seriesFull":"Example","title":"John"},
                 "book":"John","bookNumber":43,
                 "frontMatter":{"sections":[{"id":"intro","title":"Introduction",
                    "blocks":[{"type":"paragraph","content":{"text":"The author."}}]}]},
                 "chapters":[{"chapter":1,"sections":[{"id":"prologue","title":"Prologue","sv":43001001,
                    "blocks":[{"type":"paragraph","content":{"text":"In the beginning."}}]}]}]}
                """#
            guard asSeries else { return try compile(volume, id: "V", in: fixture) }
            try Data(volume.utf8).write(to: fixture.root.appendingPathComponent("V.json"))
            let series = fixture.root.appendingPathComponent("series.json")
            try Data(#"""
                {"meta":{"schemaVersion":"1.0","id":"EX","type":"commentary-series","name":"Example","abbreviation":"EX"},
                 "volumes":[{"id":"V","book":"John","bookNumber":43,"title":"John"}]}
                """#.utf8).write(to: series)
            return try compiler.compileSeries(seriesURL: series, volumesDirectory: fixture.root)
        }
    }

    @Test(arguments: LampModuleKind.allCases.map(\.rawValue) + ["series"])
    func emptySchemaMatchesTheCompilerAndCopiedRowsAreSearchable(_ name: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let series = name == "series"
        let kind = try #require(series ? .commentary : LampModuleKind(rawValue: name))
        let result = try example(kind, asSeries: series, in: fixture)
        let source = try unpack(result)
        let url = fixture.root.appendingPathComponent("empty.sqlite")
        try compiler.makeEmptyDatabase(kind: kind, moduleID: result.moduleID, at: url, asSeries: series)

        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { db in
            try db.execute(sql: "ATTACH DATABASE ? AS compiled", arguments: [source.path])
            func schema(_ database: String) throws -> [Row] {
                try Row.fetchAll(db, sql: "SELECT type, name, tbl_name, sql FROM \(database).sqlite_master ORDER BY type, name")
            }
            #expect(try schema("main") == schema("compiled"))
            let format = try Row.fetchAll(db, sql: "SELECT * FROM main.module_format")
            #expect(try format == Row.fetchAll(db, sql: "SELECT * FROM compiled.module_format"))

            // Only content rows, never the compiler's indexes or word lists.
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
            for table in result.tableCounts.keys.sorted() {
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM main.\(table)") == 0)
                try db.execute(sql: "INSERT INTO main.\(table) SELECT * FROM compiled.\(table) ORDER BY rowid")
            }
            if kind == .translation {
                // The insert trigger would otherwise hide a missing rebuild.
                try db.execute(sql: "INSERT INTO main.verses_fts(verses_fts) VALUES('delete-all')")
            }
        }
        try queue.close()
        try compiler.finishDatabase(at: url)

        let query = switch kind {
        case .quiz: "God"
        case .plan: "Plan"
        case .book: "pictures"
        case .translation, .commentary, .highlights: "beginning"
        case .dictionary: "sanctuary"
        case .notes: "patience"
        case .devotional: "read"
        }
        try await DatabaseQueue(path: url.path).read { db in
            for (table, count) in result.tableCounts {
                #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)") == count)
            }
            let indexes = try LampSearchWords.indexes(in: db)
            if [.plan, .highlights, .quiz].contains(kind) {
                #expect(indexes.isEmpty)
            } else {
                #expect(indexes.count == (kind == .commentary ? 2 : 1))
            }
            for index in indexes {
                #expect(try LampSearchWords.isCurrent(index: index, in: db))
                let term = index == "commentary_front_matter_fts" ? "author" : query
                #expect(try Int.fetchOne(db, sql: "SELECT rowid FROM \(index) WHERE \(index) MATCH ?", arguments: [term]) != nil)
            }
        }
        if kind == .highlights {
            // A highlight is searched by the words of its verse.
            try await fixture.library.install(from: compile(Media.translation, id: "T", in: fixture).outputURL)
        }
        try await fixture.library.install(compiledDatabaseAt: url)
        let hits = try await fixture.library.searchModules(query: query, kinds: [kind])
        #expect(hits.contains { $0.moduleID == result.moduleID })
    }
}
