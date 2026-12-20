import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

struct LampCommentaryShelfTests {
    private func volume(
        _ id: String, _ books: Set<Int>, series: String? = nil, frontMatter: Set<Int> = []
    ) -> LampInstalledModule {
        LampInstalledModule(
            id: id, kind: .commentary, name: "Notes on \(id)", abbreviation: id,
            commentary: .init(books: books, series: series, frontMatterBooks: frontMatter)
        )
    }

    @Test func wholeBibleThenNamedSeriesThenSingleVolumes() throws {
        let shelf = LampCommentaryShelf([
            volume("Psalms", [19]), volume("Romans", [45], series: "NIC"),
            volume("Old", Set(1...39), series: "Studies"),
            volume("All", Set(1...66), series: "Study Bible"),
            volume("John", [43], series: "NIC"), volume("New", Set(40...66), series: "Studies")
        ])
        #expect(shelf.sections.map(\.title) == ["Whole Bible", "NIC", "Studies", "Single Volumes"])
        #expect(shelf.sections.map { $0.rows.map(\.moduleID) } == [["All"], ["John", "Romans"], ["Old", "New"], ["Psalms"]])
        #expect(shelf.sections.flatMap(\.rows).compactMap(\.coverageLine) ==
                ["Whole Bible", "John", "Romans", "Old Testament", "New Testament", "Psalms"])
        let row = try #require(shelf.sections.first?.rows.first)
        #expect(row.series == "Study Bible")
        #expect(row.abbreviation == "All")
        #expect(row.name == "Notes on All")
        #expect(!row.hasFrontMatter)
    }

    @Test func theShelfExcludesCrossReferencesHiddenModulesAndExactDuplicates() {
        let excluded: [LampInstalledModule] = [
            .init(id: "Bible", kind: .translation, name: "Bible"),
            volume("crossrefs", [1]), volume("tske", [1]), volume("Hidden", [1]),
            .init(id: "crossrefs_Gen", kind: .commentary, name: "References", abbreviation: "XRef"),
            .init(id: "tske_Gen", kind: .commentary, name: "Treasury", abbreviation: "TSKe")
        ]
        #expect(LampCommentaryShelf(excluded, hiddenIDs: ["Hidden"]).sections.isEmpty)
        let pair = [volume("é", [1]), volume("e\u{301}", [2])]
        let modules = excluded + pair + pair
        let shelf = LampCommentaryShelf(modules, hiddenIDs: ["Hidden"])
        #expect(shelf.sections.flatMap(\.rows).map(\.id) == pair.map { LampExactID($0.id) })
    }

    @Test func partialVolumesOpenAtTheCurrentOrFirstAvailableBook() throws {
        let shelf = LampCommentaryShelf([volume("Gospels", [43, 40, 42], frontMatter: [43, 42])])
        let row = try #require(shelf.sections.first?.rows.first)
        #expect(row.coverageLine == "Matthew, Luke, John")
        #expect(row.openingBook(current: 43) == 43)
        #expect(row.openingBook(current: 41) == 40)
        #expect(row.hasFrontMatter)
        #expect(row.openingBook(current: 43, introduction: true) == 43)
        #expect(row.openingBook(current: 40, introduction: true) == 42)
    }

    @Test func booksBeyondRevelationAreNamedOnlyForPartialCoverage() {
        let shelf = LampCommentaryShelf([
            volume("All", Set(1...67)), volume("Old", Set(1...39).union([67])),
            volume("New", Set(40...67)), volume("Partial", [43, 67]), volume("Extra", [67])
        ])
        let rows = shelf.sections.flatMap(\.rows)
        #expect(rows.map(\.coverage) == [.wholeBible, .oldTestament, .newTestament, .books(2), .books(1)])
        #expect(rows.map(\.coverageLine) == [
            "Whole Bible with Apocrypha", "Old Testament with Apocrypha", "New Testament with Apocrypha",
            "John, Book 67", "Book 67"
        ])
    }

    @Test func aCompiledVolumeAndSeriesKeepTheirMetadataAcrossLaunches() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let volumes = root.appendingPathComponent("volumes")
        try FileManager.default.createDirectory(at: volumes, withIntermediateDirectories: true)
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Schemas/commentary_rich_example.json")
        let data = try Data(contentsOf: example)
        var volume = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var meta = try #require(volume["meta"] as? [String: Any])
        meta["description"] = nil
        volume["meta"] = meta
        try JSONSerialization.data(withJSONObject: volume).write(to: volumes.appendingPathComponent("EXR_John.json"))
        let manifest = root.appendingPathComponent("series.json")
        try Data(#"""
        {"meta":{"schemaVersion":"1.0","id":"EXRS","type":"commentary-series","name":"Collected Notes","abbreviation":"EXRS"},
         "volumes":[{"id":"EXR_John","book":"John","bookNumber":43,"title":"John"}]}
        """#.utf8).write(to: manifest)
        let libraryRoot = root.appendingPathComponent("Library")
        let library = LampLibrary(rootURL: libraryRoot)
        let file = root.appendingPathComponent("EXR_John.lamp")
        let compiler = LampModuleCompiler()
        _ = try compiler.compile(data: data, sourceFilename: "EXR_John.json", destinationURL: file)
        _ = try await library.install(from: file)
        let series = try compiler.compileSeries(seriesURL: manifest, volumesDirectory: volumes)
        _ = try await library.install(from: series.outputURL)
        _ = try await library.installedModules()
        let next = LampLibrary(rootURL: libraryRoot)
        let shelf = LampCommentaryShelf(try await next.installedModules())
        #expect(await next.installedModuleInspections == 0)
        #expect(shelf.sections.map(\.title) == ["Collected Notes", "Example Rich Notes"])
        #expect(shelf.sections.flatMap(\.rows).map(\.books) == [[43], [43]])
        #expect(shelf.sections.flatMap(\.rows).map(\.frontMatterBooks) == [[43], [43]])
    }

    @Test func theSharedDatabaseScopesBooksAndFrontMatterByModule() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let database = root.appendingPathComponent("bundle.sqlite")
        try await DatabaseQueue(path: database.path).write { db in
            try db.execute(sql: """
                CREATE TABLE modules(id TEXT, type TEXT, name TEXT, series_abbrev TEXT);
                INSERT INTO modules VALUES ('A', 'commentary', 'John', 'GOS'), ('a', 'commentary', 'Tobit', 'TOB');
                CREATE TABLE commentary_books(module_id TEXT COLLATE NOCASE, book_number INTEGER, series_full TEXT);
                INSERT INTO commentary_books VALUES ('A', 43, 'Gospels'), ('a', 67, 'Studies'), ('A', 2.5, 'Bad');
                CREATE TABLE commentary_front_matter(
                    id, module_id TEXT COLLATE NOCASE, book_number, section_id, parent_id, title, depth, order_index, blocks_json);
                INSERT INTO commentary_front_matter(module_id, book_number) VALUES ('A', 43), ('a', 67), ('a', 'bad');
                """)
        }
        let archive = root.appendingPathComponent("bundled_modules.db.zlib")
        try LampZlib.compress(Data(contentsOf: database)).write(to: archive)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"), bundledModulesArchiveURL: archive)
        let shelf = LampCommentaryShelf(try await library.installedModules())
        let rows = shelf.sections.flatMap(\.rows)
        #expect(shelf.sections.map(\.title) == ["Gospels", "Studies"])
        #expect(rows.map(\.books) == [[43], [67]])
        #expect(rows.map(\.frontMatterBooks) == [[43], [67]])
        #expect(try await library.commentaryFrontMatterBooks(moduleID: "a") == [67])
        let row = try #require(rows.first { $0.moduleID == "a" })
        #expect(row.openingBook(current: 43) == 67)
        #expect(row.openingBook(current: 43, introduction: true) == 67)
    }
}
