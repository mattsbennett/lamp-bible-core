import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// A commentary's front matter searched where a request asks for it (step 6,
/// commit 6), and the place each commentary hit opens: a unit's passage, or
/// a front-matter section by its book and section id.
struct LampCommentaryFrontMatterSearchTests {
    // MARK: Fixtures

    private final class Fixture {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-commentary-front-matter-search-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        /// The database a compiled archive holds, opened.
        func open(_ archive: URL) throws -> DatabaseQueue {
            let url = root.appendingPathComponent("\(UUID().uuidString).sqlite")
            try ((Data(contentsOf: archive) as NSData).decompressed(using: .zlib) as Data).write(to: url)
            return try DatabaseQueue(path: url.path)
        }

        /// The database `json` compiles to as a volume of its own.
        func database(_ json: Data) throws -> DatabaseQueue {
            let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
            let id = try #require((object["meta"] as? [String: Any])?["id"] as? String)
            let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(id).lamp")
            _ = try LampModuleCompiler().compile(data: json, sourceFilename: "\(id).json", destinationURL: url)
            return try open(url)
        }

        /// The database the series `EXRS` compiles to, of `json` alone as its
        /// volume on John, kept without its description, which a series has
        /// no place for.
        func series(_ json: Data) throws -> DatabaseQueue {
            let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("volumes"), withIntermediateDirectories: true)
            var object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
            var meta = try #require(object["meta"] as? [String: Any])
            let id = try #require(meta["id"] as? String)
            meta["description"] = nil
            object["meta"] = meta
            try JSONSerialization.data(withJSONObject: object).write(to: folder.appendingPathComponent("volumes/\(id).json"))
            let manifest: [String: Any] = [
                "meta": ["schemaVersion": "1.0", "id": "EXRS", "type": "commentary-series", "name": "Example Rich Series", "abbreviation": "EXRS"],
                "volumes": [["id": id, "book": "John", "bookNumber": 43, "title": "John"]],
            ]
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("series.json"))
            let result = try LampModuleCompiler().compileSeries(
                seriesURL: folder.appendingPathComponent("series.json"),
                volumesDirectory: folder.appendingPathComponent("volumes", isDirectory: true)
            )
            return try open(result.outputURL)
        }

        /// The rich example as a file built before step 4: no front-matter
        /// table or index, and no unit's blocks or declared id.
        func beforeStepFour() throws -> DatabaseQueue {
            let queue = try database(try LampCommentaryFrontMatterSearchTests.richExample())
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: "DROP TABLE commentary_front_matter_fts")
                try db.execute(sql: "DROP TABLE commentary_front_matter")
                try db.execute(sql: "ALTER TABLE commentary_units DROP COLUMN blocks_json")
                try db.execute(sql: "ALTER TABLE commentary_units DROP COLUMN declared_id")
            }
            return queue
        }

        /// The phone's database of `volumes`, each given as its file and its
        /// module: their units and front matter in one pair of tables, each
        /// row with its `module_id`, a section's `id` and `parent_id` renamed
        /// per module as the phone renames them, and each copy written last
        /// row first, so the order on disk is not the reading order. With
        /// `indexed`, the phone's search indexes over both tables, named as
        /// core's are; without, none.
        func shared(_ volumes: [(queue: DatabaseQueue, module: String)], indexed: Bool) throws -> DatabaseQueue {
            let queue = try DatabaseQueue(path: root.appendingPathComponent("shared-\(UUID().uuidString).sqlite").path)
            try queue.writeWithoutTransaction { db in
                for (index, volume) in volumes.enumerated() {
                    try db.execute(sql: "ATTACH DATABASE ? AS v\(index)", arguments: [volume.queue.path])
                }
                // No key on `id`, so neither module's rows are refused.
                for table in ["commentary_units", "commentary_front_matter"] {
                    try db.execute(sql: "CREATE TABLE \(table) AS SELECT * FROM v0.\(table) WHERE 0")
                }
                for (index, volume) in volumes.enumerated() {
                    for table in ["commentary_units", "commentary_front_matter"] {
                        let columns = try LampModuleText.orderedColumnNames(in: db, table: table)
                        let source = columns.map { column -> String in
                            switch column {
                            case "module_id": return "'\(volume.module)'"
                            case "id" where table == "commentary_front_matter": return "'\(volume.module):' || id"
                            case "parent_id" where table == "commentary_front_matter": return "'\(volume.module):' || parent_id"
                            default: return column
                            }
                        }
                        try db.execute(sql: """
                            INSERT INTO \(table) (\(columns.joined(separator: ", ")))
                            SELECT \(source.joined(separator: ", ")) FROM v\(index).\(table) ORDER BY rowid DESC
                            """)
                    }
                }
                for index in volumes.indices { try db.execute(sql: "DETACH DATABASE v\(index)") }
                guard indexed else { return }
                try db.execute(sql: """
                    CREATE VIRTUAL TABLE commentary_units_fts USING fts5(
                        title, search_text, footnotes_text, content='commentary_units', content_rowid='rowid');
                    INSERT INTO commentary_units_fts(commentary_units_fts) VALUES('rebuild');
                    CREATE VIRTUAL TABLE commentary_front_matter_fts USING fts5(
                        title, search_text, content='commentary_front_matter', content_rowid='rowid');
                    INSERT INTO commentary_front_matter_fts(commentary_front_matter_fts) VALUES('rebuild');
                    """)
            }
            return queue
        }
    }

    static func richExample() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas").appendingPathComponent("commentary_rich_example.json")
        return try Data(contentsOf: url)
    }

    /// The rich example as another module, `OTHER_John`, its introduction
    /// naming a scribe where the example's names a disciple.
    private static func otherVolume() throws -> Data {
        var root = try #require(try JSONSerialization.jsonObject(with: richExample()) as? [String: Any])
        var meta = try #require(root["meta"] as? [String: Any])
        meta["id"] = Self.other.id
        root["meta"] = meta
        var frontMatter = try #require(root["frontMatter"] as? [String: Any])
        var sections = try #require(frontMatter["sections"] as? [[String: Any]])
        sections[0]["blocks"] = [["type": "paragraph", "content": ["text": "The other volume names a scribe."]]]
        frontMatter["sections"] = sections
        root["frontMatter"] = frontMatter
        return try JSONSerialization.data(withJSONObject: root)
    }

    private static let rich = LampSearchedModule(id: "EXR_John", name: "Example Rich Notes")
    private static let series = LampSearchedModule(id: "EXRS", name: "Example Rich Series")
    private static let other = LampSearchedModule(id: "OTHER_John", name: "Other Notes")

    /// Commentary units in one database with a `module_id` on each, as
    /// `LampModuleSearchTests` builds them: no front-matter table.
    private struct Unit {
        let id: String
        let module: String
        let sv: Int
        var title: String? = nil
        var text = ""
        var notes = ""
    }

    private static func unitDatabase(_ units: [Unit]) throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE commentary_units (
                    id TEXT PRIMARY KEY, module_id TEXT NOT NULL, book INTEGER NOT NULL, chapter INTEGER,
                    sv INTEGER NOT NULL, ev INTEGER, unit_type TEXT, level INTEGER, parent_id TEXT,
                    title TEXT, suffix TEXT, introduction_json TEXT, translation_json TEXT, commentary_json TEXT,
                    footnotes_json TEXT, search_text TEXT NOT NULL DEFAULT '', order_index INTEGER NOT NULL DEFAULT 0,
                    footnotes_text TEXT NOT NULL DEFAULT '');
                CREATE VIRTUAL TABLE commentary_units_fts USING fts5(
                    title, search_text, footnotes_text, content='commentary_units', content_rowid='rowid');
                """)
            for (index, unit) in units.enumerated() {
                try db.execute(sql: """
                    INSERT INTO commentary_units
                    (id, module_id, book, chapter, sv, title, commentary_json, search_text,
                     footnotes_json, footnotes_text, order_index)
                    VALUES (?, ?, 1, 1, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        unit.id, unit.module, unit.sv, unit.title,
                        unit.text.isEmpty ? nil : #"{"text":"\#(unit.text)"}"#,
                        [unit.title, unit.text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"),
                        unit.notes.isEmpty ? nil : #"[{"id":"1","content":{"text":"\#(unit.notes)"}}]"#,
                        unit.notes, index,
                    ])
            }
            try db.execute(sql: "INSERT INTO commentary_units_fts(commentary_units_fts) VALUES('rebuild')")
        }
        return queue
    }

    /// The units of `LampModuleSearchTests`' commentary fixtures, together.
    private static func searchFixture() throws -> DatabaseQueue {
        try unitDatabase([
            Unit(id: "x1", module: "X", sv: 1_001_001, text: "Hope in the morning."),
            Unit(id: "y1", module: "Y", sv: 1_001_002, text: "Hope at noon."),
            Unit(id: "notes", module: "X", sv: 1_001_003, text: "Waiting here.", notes: "Hope here."),
            Unit(id: "text", module: "Y", sv: 1_001_004, text: "A long wait, and then hope here."),
            Unit(id: "title", module: "X", sv: 1_001_005, title: "Hope", text: "Waiting here."),
        ])
    }

    private static let fixtureModules = [LampSearchedModule(id: "X", name: "Ex"), LampSearchedModule(id: "Y", name: "Why")]
    private static let fixtureQueries = ["hope", "here", "*ope", "\"hope here\"", "waiting"]

    /// Words in the units only, the front matter only, and both; within
    /// words; and together.
    private static let queries = [
        "disciple", "gospel", "outline", "word", "prologue", "\"the word\"", "*ciple", "*rolog", "witness john", "cana",
    ]

    /// Every field of a result but `place`, as `today` records them.
    static func describe(_ result: LampModuleSearchResult) -> String {
        [
            result.id, result.kind.rawValue, result.moduleID, result.moduleName, result.title, result.subtitle ?? "∅",
            result.snippet, result.startReference.map(String.init) ?? "∅", result.endReference.map(String.init) ?? "∅",
            result.highlightColor ?? "∅", result.highlightStyle.map { "\($0)" } ?? "∅", "\(result.holdsPhrase)",
            result.entryKey ?? "∅", result.glosses.joined(separator: ","),
        ].joined(separator: " | ")
    }

    /// What `today` records for `file` and `query`.
    private static func recorded(_ file: String, _ query: String) -> [String] {
        let prefix = "\(file) \(query) :: "
        return Self.today.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    /// What `today` records for `file` and `query` through `gather`: the
    /// fixture's own lines, and for a compiled file, its direct ones.
    private static func gatheredToday(_ file: String, _ query: String) -> [String] {
        recorded(file == "fixture" ? "gathered-fixture" : file, query)
    }

    /// A commentary search of `queue` through `gather`, its snippets cut
    /// after the merge, with its front matter where `frontMatter`.
    private static func gathered(
        _ queue: DatabaseQueue, modules: [LampSearchedModule], query: String, frontMatter: Bool
    ) throws -> [LampModuleSearchResult] {
        let database = LampModuleSearchDatabase(id: "db", modules: modules, read: { body in try queue.read { try body($0) } })
        let sources = LampModuleSearchSources<LampModuleSearchResult>(
            shape: .core,
            databases: { $0 == .commentary ? [database] : [] },
            results: { hits, _, _, _ in hits },
            translations: { [] }, verses: nil, dictionaries: nil, plans: nil, highlights: nil
        )
        let request = LampModuleSearchRequest(query: query, kinds: [.commentary], includesCommentaryFrontMatter: frontMatter)
        return try #require(try LampModuleSearch.gather(request, perKind: 20, from: sources)).ranked(limit: 40)
    }

    private static func isFrontMatter(_ result: LampModuleSearchResult) -> Bool {
        if case .commentaryFrontMatter = result.place { true } else { false }
    }

    // MARK: The flag off

    /// Without the flag, every search finds what it found before front
    /// matter was searched, field for field (`today`), over the search
    /// fixtures' units, the compiled rich example as a volume and as a
    /// series, and the example built before step 4: from `commentary`
    /// directly and through `gather`.
    @Test func withTheFlagOffResultsAreTodays() throws {
        let fixture = try Fixture()
        let files: [(name: String, queue: DatabaseQueue, modules: [LampSearchedModule], queries: [String])] = [
            ("fixture", try Self.searchFixture(), Self.fixtureModules, Self.fixtureQueries),
            ("volume", try fixture.database(try Self.richExample()), [Self.rich], Self.queries),
            ("series", try fixture.series(try Self.richExample()), [Self.series], Self.queries),
            ("before", try fixture.beforeStepFour(), [Self.rich], Self.queries),
        ]
        var compared = 0
        for file in files {
            for query in file.queries {
                let expected = Self.recorded(file.name, query)
                compared += expected.count
                let direct = try file.queue.read { db in
                    try LampModuleSearch.commentary(in: db, modules: file.modules, query: LampSearchQuery(query), limit: 20)
                }
                #expect(direct.map(Self.describe) == expected, "\(file.name) \(query), directly")
                let expectedGathered = Self.gatheredToday(file.name, query)
                if file.name == "fixture" { compared += expectedGathered.count }
                let found = try Self.gathered(file.queue, modules: file.modules, query: query, frontMatter: false)
                #expect(found.map(Self.describe) == expectedGathered, "\(file.name) \(query), gathered")
                #expect(!found.contains(where: Self.isFrontMatter))
                // Every unit hit opens its unit.
                #expect(found.allSatisfy { $0.place != nil }, "\(file.name) \(query)")
            }
        }
        #expect(compared == Self.today.count, "every recorded line compared")
        // The words only the front matter holds find nothing.
        #expect(Self.recorded("volume", "disciple").isEmpty)
    }

    // MARK: The flag on

    /// With the flag, a word only the front matter holds is found, with its
    /// snippet, opening its section; a word both hold finds the units it
    /// found before and the section besides. A volume's file and a series
    /// file alike, through `gather` and directly.
    @Test func withTheFlagTheFrontMatterIsFound() throws {
        let fixture = try Fixture()
        let files: [(name: String, queue: DatabaseQueue, module: LampSearchedModule)] = [
            ("volume", try fixture.database(try Self.richExample()), Self.rich),
            ("series", try fixture.series(try Self.richExample()), Self.series),
        ]
        for file in files {
            for query in ["disciple", "*ciple", "whom jesus loved"] {
                let found = try Self.gathered(file.queue, modules: [file.module], query: query, frontMatter: true)
                #expect(found.count == 1, "\(file.name) \(query)")
                let hit = try #require(found.first)
                #expect(hit.kind == .commentary)
                #expect(hit.moduleID == file.module.id)
                #expect(hit.moduleName == file.module.name)
                #expect(hit.title == "Introduction to John")
                #expect(hit.subtitle == "John")
                #expect(hit.id == "commentary-front-matter:\(file.module.id):43:intro")
                #expect(hit.place == .commentaryFrontMatter(moduleID: file.module.id, book: 43, sectionID: "intro", anchor: nil))
                #expect(hit.startReference == nil && hit.endReference == nil)
                #expect(hit.snippet.contains("<mark>"), "\(file.name) \(query): \(hit.snippet)")
                #expect(hit.snippet.contains("names its author only as the"), "\(file.name) \(query): \(hit.snippet)")
                #expect(hit.holdsPhrase == (query == "whom jesus loved"), "\(file.name) \(query)")
                // Cut at once, the same snippet.
                let direct = try file.queue.read { db in
                    try LampModuleSearch.commentaryFrontMatter(in: db, modules: [file.module], query: LampSearchQuery(query), limit: 5)
                }
                #expect(direct == found, "\(file.name) \(query)")
            }
            // A nested section, found by its title.
            let outline = try Self.gathered(file.queue, modules: [file.module], query: "outline", frontMatter: true)
            #expect(outline.filter(Self.isFrontMatter).map(\.place) == [
                .commentaryFrontMatter(moduleID: file.module.id, book: 43, sectionID: "outline", anchor: nil),
            ])
            // Every unit hit as before, in its order.
            for query in Self.queries {
                let found = try Self.gathered(file.queue, modules: [file.module], query: query, frontMatter: true)
                #expect(found.filter { !Self.isFrontMatter($0) }.map(Self.describe) == Self.recorded(file.name, query), "\(file.name) \(query)")
            }
        }
    }

    /// A section matched only in its text, tying with a module's units,
    /// takes its turn beside them, not after every one: front matter is its
    /// own stream in the merge (0109). Through `gather` and the merge of
    /// core's own results alike.
    @Test func aSectionTyingWithUnitsTakesTurnsWithThem() throws {
        var root = try #require(try JSONSerialization.jsonObject(with: Self.richExample()) as? [String: Any])
        var frontMatter = try #require(root["frontMatter"] as? [String: Any])
        var sections = try #require(frontMatter["sections"] as? [[String: Any]])
        sections[0]["blocks"] = [["type": "paragraph", "content": ["text": "A zephyr crosses the introduction."]]]
        frontMatter["sections"] = sections
        root["frontMatter"] = frontMatter
        var chapters = try #require(root["chapters"] as? [[String: Any]])
        var verses = try #require(chapters[0]["verses"] as? [[String: Any]])
        for verse in 2...7 {
            verses.append(["sv": 43_001_000 + verse, "blocks": [["type": "paragraph", "content": ["text": "A zephyr passes verse \(verse)."]]]])
        }
        chapters[0]["verses"] = verses
        root["chapters"] = chapters
        let fixture = try Fixture()
        let queue = try fixture.database(try JSONSerialization.data(withJSONObject: root))

        let found = try Self.gathered(queue, modules: [Self.rich], query: "zephyr", frontMatter: true)
        #expect(found.filter { !Self.isFrontMatter($0) }.count == 6)
        let section = try #require(found.firstIndex(where: Self.isFrontMatter))
        #expect(section == 1, "\(found.map(\.title))")

        let merged = LampModuleSearch.ranked(
            Array(found.filter { !Self.isFrontMatter($0) }) + found.filter(Self.isFrontMatter),
            by: LampSearchQuery("zephyr"), limit: 40
        )
        #expect(merged.firstIndex(where: Self.isFrontMatter) == 1, "\(merged.map(\.title))")
    }

    /// `withSnippet` and `withPhrase` keep the place a result opens.
    @Test func copiesKeepThePlace() {
        let place = LampApplicationLink.commentaryFrontMatter(moduleID: "EXR_John", book: 43, sectionID: "intro", anchor: nil)
        let result = LampModuleSearchResult(
            id: "commentary-front-matter:EXR_John:43:intro", kind: .commentary, moduleID: "EXR_John",
            moduleName: "Example", title: "Introduction", snippet: "", place: place
        )
        #expect(result.withSnippet("cut").place == place)
        #expect(result.withSnippet("cut").snippet == "cut")
        #expect(result.withPhrase().place == place)
        #expect(result.withPhrase().holdsPhrase)
    }

    // MARK: Places

    /// Each hit's place, written as a URL and read back, is the same place,
    /// and names the row it was found in: a unit by its passage, suffix and
    /// declared id, a section by its book and section id.
    @Test func eachPlaceRoundTripsAndNamesItsRow() throws {
        let fixture = try Fixture()
        let files: [(name: String, queue: DatabaseQueue, module: LampSearchedModule)] = [
            ("volume", try fixture.database(try Self.richExample()), Self.rich),
            ("series", try fixture.series(try Self.richExample()), Self.series),
        ]
        for file in files {
            var units: [String: LampApplicationLink] = [:]
            var sections: Set<String> = []
            for query in Self.queries + ["introduction", "first sign", "levites", "made", "john"] {
                for hit in try Self.gathered(file.queue, modules: [file.module], query: query, frontMatter: true) {
                    let place = try #require(hit.place, "\(file.name) \(hit.id)")
                    let url = try #require(place.placeURL, "\(file.name) \(hit.id)")
                    #expect(LampApplicationLink(url: url) == place, "\(url)")
                    switch place {
                    case .commentaryPassage(let moduleID, let reference, let endReference, let suffix, let unit, let anchor):
                        let id = String(hit.id.dropFirst("commentary:\(hit.moduleID):".count))
                        let row = try #require(try file.queue.read { db in
                            try Row.fetchOne(db, sql: "SELECT sv, ev, suffix, declared_id FROM commentary_units WHERE id = ?", arguments: [id])
                        })
                        #expect(moduleID == file.module.id)
                        #expect(reference == row["sv"] as Int)
                        #expect(endReference == row["ev"] as Int?)
                        #expect(suffix == (row["suffix"] as String?).flatMap { $0.isEmpty ? nil : $0 })
                        #expect(unit == row["declared_id"] as String?)
                        #expect(anchor == nil)
                        units[id] = place
                    case .commentaryFrontMatter(let moduleID, let book, let sectionID, let anchor):
                        let title = try file.queue.read { db in
                            try String.fetchOne(db, sql: """
                                SELECT title FROM commentary_front_matter WHERE book_number = ? AND section_id = ?
                                """, arguments: [book, sectionID])
                        }
                        #expect(moduleID == file.module.id)
                        #expect(title == hit.title)
                        #expect(anchor == nil)
                        sections.insert(sectionID)
                    default:
                        Issue.record("\(file.name) \(hit.id) opens \(place)")
                    }
                }
            }
            // Units of every kind of address were among them.
            func passage(_ place: LampApplicationLink?) -> (suffix: String?, unit: String?)? {
                guard case .commentaryPassage(_, _, _, let suffix, let unit, _) = place else { return nil }
                return (suffix, unit)
            }
            #expect(Set(units.values.compactMap { passage($0)?.unit }) == ["prologue", "witness"], "\(file.name)")
            #expect(units.values.contains { passage($0)?.suffix == "a" }, "\(file.name)")
            #expect(units.values.contains { passage($0).map { $0.unit == nil && $0.suffix == nil } == true }, "\(file.name)")
            #expect(sections == ["intro", "outline"], "\(file.name)")
        }
    }

    // MARK: A database of several modules

    /// The phone's database of two modules, with its indexes and without:
    /// each module asked for finds only its own units and sections, each
    /// opening its own module, with its own section's snippet.
    @Test func aPhoneShapedDatabaseGivesEachModuleItsOwnHits() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(try Self.richExample())
        let otherVolume = try fixture.database(try Self.otherVolume())
        for indexed in [true, false] {
            let phone = try fixture.shared([(volume, Self.rich.id), (otherVolume, Self.other.id)], indexed: indexed)
            func search(_ query: String, _ modules: [LampSearchedModule]) throws -> [LampModuleSearchResult] {
                try Self.gathered(phone, modules: modules, query: query, frontMatter: true)
            }
            func sectionPlace(_ module: LampSearchedModule) -> LampApplicationLink {
                .commentaryFrontMatter(moduleID: module.id, book: 43, sectionID: "intro", anchor: nil)
            }

            let disciple = try search("disciple", [Self.rich, Self.other])
            #expect(disciple.map(\.place) == [sectionPlace(Self.rich)], "indexed \(indexed)")
            #expect(disciple.first?.moduleName == Self.rich.name)
            #expect(try search("disciple", [Self.other]).isEmpty, "indexed \(indexed)")

            let scribe = try search("scribe", [Self.rich, Self.other])
            #expect(scribe.map(\.place) == [sectionPlace(Self.other)], "indexed \(indexed)")
            #expect(scribe.first?.snippet.contains("<mark>scribe</mark>") == true)
            #expect(try search("scribe", [Self.rich]).isEmpty, "indexed \(indexed)")

            // Both modules' introductions, each with its own words.
            let introductions = try search("introduction", [Self.rich, Self.other])
            #expect(
                introductions.sorted { $0.moduleID < $1.moduleID }.map(\.place) == [sectionPlace(Self.rich), sectionPlace(Self.other)],
                "indexed \(indexed)"
            )
            for hit in introductions {
                #expect(hit.id == "commentary-front-matter:\(hit.moduleID):43:intro")
                #expect(hit.snippet.contains(hit.moduleID == Self.other.id ? "scribe" : "disciple"), "indexed \(indexed): \(hit.snippet)")
            }
            let otherIntroduction = try search("introduction", [Self.other])
            #expect(otherIntroduction.map(\.place) == [sectionPlace(Self.other)], "indexed \(indexed)")
            #expect(otherIntroduction.first?.snippet.contains("scribe") == true, "indexed \(indexed)")

            // Units likewise, each opening its own module.
            let cana = try search("cana", [Self.other])
            #expect(cana.map(\.id) == ["commentary:OTHER_John:OTHER_John:43:verse:2:6:43002001"], "indexed \(indexed)")
            #expect(cana.first?.place == .commentaryPassage(
                moduleID: Self.other.id, reference: 43_002_001, endReference: nil, suffix: nil, unit: nil, anchor: nil
            ))
            let both = try search("cana", [Self.rich, Self.other])
            #expect(Set(both.map(\.moduleID)) == [Self.rich.id, Self.other.id], "indexed \(indexed)")
            for hit in both {
                guard case .commentaryPassage(let moduleID, _, _, _, _, _) = hit.place else {
                    Issue.record("\(hit.id) opens \(String(describing: hit.place))")
                    continue
                }
                #expect(moduleID == hit.moduleID)
            }
        }
    }

    // MARK: Older files

    /// A file built before step 4 searches as it did, with the flag on or
    /// off: no front matter to find, and no unit named by a declared id.
    /// So does a database of units alone.
    @Test func anOlderFileSearchesAsTodayWithTheFlagOnOrOff() throws {
        let fixture = try Fixture()
        let files: [(name: String, queue: DatabaseQueue, modules: [LampSearchedModule], queries: [String])] = [
            ("before", try fixture.beforeStepFour(), [Self.rich], Self.queries),
            ("fixture", try Self.searchFixture(), Self.fixtureModules, Self.fixtureQueries),
        ]
        for file in files {
            for query in file.queries {
                for frontMatter in [false, true] {
                    let found = try Self.gathered(file.queue, modules: file.modules, query: query, frontMatter: frontMatter)
                    #expect(found.map(Self.describe) == Self.gatheredToday(file.name, query), "\(file.name) \(query) \(frontMatter)")
                    for hit in found {
                        guard case .commentaryPassage(_, _, _, _, let unit, _) = hit.place else {
                            Issue.record("\(hit.id) opens \(String(describing: hit.place))")
                            continue
                        }
                        #expect(unit == nil)
                    }
                }
                let sections = try file.queue.read { db in
                    try LampModuleSearch.commentaryFrontMatter(in: db, modules: file.modules, query: LampSearchQuery(query), limit: 5)
                }
                #expect(sections.isEmpty)
            }
        }
    }

    // MARK: With the index and without

    /// The rich example, its introduction telling of the résurrection.
    private static func accentedVolume() throws -> Data {
        var root = try #require(try JSONSerialization.jsonObject(with: richExample()) as? [String: Any])
        var frontMatter = try #require(root["frontMatter"] as? [String: Any])
        var sections = try #require(frontMatter["sections"] as? [[String: Any]])
        sections[0]["blocks"] = [["type": "paragraph", "content": ["text": "The Gospel ends with the résurrection."]]]
        frontMatter["sections"] = sections
        root["frontMatter"] = frontMatter
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// The index, with its list of words, and the fallback without it find
    /// the same sections, with the same snippets, holding the words together
    /// alike: an accented word asked for plainly, with its accent, and
    /// within words; and a title's words, together within it or not.
    @Test func theIndexAndTheFallbackFindTheSameSections() throws {
        let fixture = try Fixture()
        let indexed = try fixture.database(try Self.accentedVolume())
        try indexed.write { db in try LampSearchWords.rebuild(index: "commentary_front_matter_fts", in: db) }
        let fallback = try fixture.database(try Self.accentedVolume())
        try fallback.writeWithoutTransaction { db in try db.execute(sql: "DROP TABLE commentary_front_matter_fts") }
        // The index answers a term found within words from its list.
        let asked = try indexed.read { db in
            try LampModuleSearch.indexQuery(LampSearchQuery("*esurr"), index: "commentary_front_matter_fts", in: db)
        }
        #expect(asked?.match != nil)

        func found(_ queue: DatabaseQueue, _ query: String) throws -> [String] {
            try queue.read { db in
                try LampModuleSearch.commentaryFrontMatter(in: db, modules: [Self.rich], query: LampSearchQuery(query), limit: 10)
            }.map { Self.describe($0) + " | \(String(describing: $0.place))" }
        }
        let expected: [String: (sections: Int, phrase: Bool)] = [
            "resurrection": (1, false), "résurrection": (1, false), "*esurr": (1, false), "*urrec": (1, false),
            "with the resurrection": (1, true), "john introduction": (1, false), "introduction to john": (1, true),
            "\"introduction to john\"": (1, false),
            // A quoted phrase whole within one field: the title's last word
            // and the text's first are no phrase. Two terms may fall in two.
            "\"john introduction\"": (0, false), "\"the gospel\" john": (1, false),
        ]
        for (query, expectation) in expected {
            let withIndex = try found(indexed, query)
            #expect(withIndex.count == expectation.sections, "\(query)")
            #expect(withIndex.allSatisfy { $0.contains(" | \(expectation.phrase) | ") }, "\(query): \(withIndex)")
            #expect(try found(fallback, query) == withIndex, "\(query)")
        }
    }

    // MARK: The library

    /// The Mac's library searches front matter only when asked, by kind or
    /// not, and its hits open their section.
    @Test func theLibraryForwardsTheFlag() async throws {
        let fixture = try Fixture()
        let archive = fixture.root.appendingPathComponent("EXR_John.lamp")
        _ = try LampModuleCompiler().compile(data: try Self.richExample(), sourceFilename: "EXR_John.json", destinationURL: archive)
        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)
        let place = LampApplicationLink.commentaryFrontMatter(moduleID: Self.rich.id, book: 43, sectionID: "intro", anchor: nil)

        #expect(try await library.searchModules(query: "disciple", kinds: [.commentary]).isEmpty)
        let merged = try await library.searchModules(query: "disciple", kinds: [.commentary], includesCommentaryFrontMatter: true)
        #expect(merged.map(\.place) == [place])
        #expect(merged.first?.snippet.contains("<mark>disciple</mark>") == true)

        #expect(try await library.searchModulesByKind(query: "disciple").isEmpty)
        let byKind = try await library.searchModulesByKind(query: "disciple", includesCommentaryFrontMatter: true)
        #expect(byKind.map(\.kind) == [.commentary])
        #expect(byKind.first?.results.map(\.place) == [place])

        // A word the units hold finds them as before, with the flag or without.
        let units = try await library.searchModules(query: "cana", kinds: [.commentary])
        #expect(units.count == 1)
        #expect(try await library.searchModules(query: "cana", kinds: [.commentary], includesCommentaryFrontMatter: true) == units)
    }

    // MARK: Each place opens its own row

    /// The rich example with an introduction to chapter 2, which the
    /// compiler files at 2:1 with no suffix or declared id: the passage of
    /// the note on 2:1 too, whose link opens the note.
    private static func collidingVolume() throws -> Data {
        var root = try #require(try JSONSerialization.jsonObject(with: richExample()) as? [String: Any])
        var chapters = try #require(root["chapters"] as? [[String: Any]])
        chapters[1]["introduction"] = ["text": "A wedding feast opens the chapter."]
        root["chapters"] = chapters
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// The row a hit was found in, by its stored id: a unit's from the hit's
    /// id, a section's from its table by the place's book and section id.
    private static func rowID(of hit: LampModuleSearchResult, in db: Database) throws -> String? {
        switch hit.place {
        case .commentaryFrontMatter(let moduleID, let book, let sectionID, _):
            let scoped = try LampModuleText.columnNames(in: db, table: "commentary_front_matter").contains("module_id")
            return try String.fetchOne(db, sql: """
                SELECT id FROM commentary_front_matter WHERE book_number = ? AND section_id = ?\(scoped ? " AND module_id = ?" : "")
                """, arguments: scoped ? [book, sectionID, moduleID] : [book, sectionID])
        default:
            return String(hit.id.dropFirst("commentary:\(hit.moduleID):".count))
        }
    }

    /// Every hit's place, followed as both apps follow a link
    /// (`LampCommentaryReader.resolve`), opens the row the hit was found
    /// in, its id the same bytes: in a volume, a series, the phone's
    /// database of two modules, and a volume whose chapter introduction
    /// shares its passage with the note on the first verse, which is given
    /// no place, the note's link opening the note.
    @Test func eachPlaceResolvesToItsOwnRow() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(try Self.richExample())
        let otherVolume = try fixture.database(try Self.otherVolume())
        let colliding = try fixture.database(try Self.collidingVolume())
        let files: [(name: String, queue: DatabaseQueue, modules: [LampSearchedModule])] = [
            ("volume", volume, [Self.rich]),
            ("series", try fixture.series(try Self.richExample()), [Self.series]),
            ("phone", try fixture.shared([(volume, Self.rich.id), (otherVolume, Self.other.id)], indexed: true), [Self.rich, Self.other]),
            ("colliding", colliding, [Self.rich]),
        ]
        let queries = Self.queries + ["introduction", "first sign", "levites", "made", "john", "scribe", "feast", "third"]
        var opened = 0
        var placeless: [String] = []
        for file in files {
            for query in queries {
                for hit in try Self.gathered(file.queue, modules: file.modules, query: query, frontMatter: true) {
                    guard let place = hit.place else {
                        placeless.append("\(file.name) \(hit.id)")
                        continue
                    }
                    try file.queue.read { db in
                        let destination = try LampCommentaryReader.resolve(place, in: db)
                        let own = try #require(try Self.rowID(of: hit, in: db), "\(file.name) \(hit.id)")
                        switch destination {
                        case .unit(let row, _), .frontMatter(let row, _):
                            #expect(LampExactID(row.id) == LampExactID(own), "\(file.name) \(hit.id) opens \(row.id)")
                        default:
                            Issue.record("\(file.name) \(hit.id) opens \(String(describing: destination))")
                        }
                    }
                    opened += 1
                }
            }
        }
        #expect(opened > 50)
        // Only the introduction that shares the note's passage.
        #expect(Set(placeless) == ["colliding commentary:EXR_John:EXR_John:43:chapter_intro:2"], "\(placeless)")
        let notePlace = LampApplicationLink.commentaryPassage(
            moduleID: Self.rich.id, reference: 43_002_001, endReference: nil, suffix: nil, unit: nil, anchor: nil
        )
        let cana = try Self.gathered(colliding, modules: [Self.rich], query: "cana", frontMatter: false)
        #expect(cana.map(\.place) == [notePlace])

        // Given once kept: found without snippets, a unit hit has no place;
        // the snippets' cut gives each the place its row names where that
        // place opens it, as a search cut with its snippets does at once.
        let kept: [(text: String, places: [LampApplicationLink?])] = [("feast", [nil]), ("cana", [notePlace])]
        for (text, expected) in kept {
            let query = LampSearchQuery(text)
            let (bare, cut, direct) = try colliding.read { db in
                let bare = try LampModuleSearch.commentary(in: db, modules: [Self.rich], query: query, limit: 5, snippets: false)
                return (
                    bare,
                    try LampModuleSearch.commentarySnippets(for: bare, in: db, query: query),
                    try LampModuleSearch.commentary(in: db, modules: [Self.rich], query: query, limit: 5)
                )
            }
            #expect(bare.map(\.place) == [nil], "\(text)")
            #expect(cut.map(\.place) == expected, "\(text)")
            #expect(direct == cut, "\(text)")
        }
        // No hit found without snippets carries a place, in any file.
        for file in files {
            for query in queries {
                let bare = try file.queue.read { db in
                    try LampModuleSearch.commentary(in: db, modules: file.modules, query: LampSearchQuery(query), limit: 20, snippets: false)
                }
                #expect(bare.allSatisfy { $0.place == nil }, "\(file.name) \(query)")
            }
        }
    }

    /// A section held twice under one book and section id, as a table
    /// without a key can hold it, is found once: the row its link opens,
    /// the first in reading order. The other row's link would open the
    /// first, so its hit is passed over.
    @Test func aSectionHeldTwiceIsFoundOnce() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(try Self.richExample())
        let otherVolume = try fixture.database(try Self.otherVolume())
        let phone = try fixture.shared([(volume, Self.rich.id), (otherVolume, Self.other.id)], indexed: true)
        try phone.write { db in
            let columns = try LampModuleText.orderedColumnNames(in: db, table: "commentary_front_matter")
            let source = columns.map { column -> String in
                switch column {
                case "id": return "'EXR_John:held-again'"
                case "order_index": return "order_index + 100"
                default: return column
                }
            }
            try db.execute(sql: """
                INSERT INTO commentary_front_matter (\(columns.joined(separator: ", ")))
                SELECT \(source.joined(separator: ", ")) FROM commentary_front_matter
                WHERE module_id = 'EXR_John' AND section_id = 'intro'
                """)
            try db.execute(sql: "INSERT INTO commentary_front_matter_fts(commentary_front_matter_fts) VALUES('rebuild')")
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_front_matter WHERE section_id = 'intro'") == 3)
        }
        for query in ["disciple", "introduction"] {
            let hits = try Self.gathered(phone, modules: [Self.rich], query: query, frontMatter: true)
                .filter(Self.isFrontMatter)
            #expect(hits.map(\.place) == [
                .commentaryFrontMatter(moduleID: Self.rich.id, book: 43, sectionID: "intro", anchor: nil),
            ], "\(query)")
        }
    }

    /// Two units on one passage whose ids differ only in their Unicode
    /// form: the link opens the first, so only its hit has a place. Taken
    /// as one id, as Swift's `String` equality takes them, the second's
    /// hit opened the first.
    @Test func idsDifferingOnlyInTheirBytesAreTwoRows() throws {
        let queue = try Self.unitDatabase([
            Unit(id: "n\u{E9}", module: "X", sv: 1_001_001, text: "Hope composed."),
            Unit(id: "ne\u{301}", module: "X", sv: 1_001_001, text: "Hope decomposed."),
        ])
        let hits = try Self.gathered(queue, modules: [Self.fixtureModules[0]], query: "hope", frontMatter: false)
        #expect(hits.count == 2)
        let composed = try #require(hits.first { $0.id.utf8.elementsEqual("commentary:X:n\u{E9}".utf8) })
        let decomposed = try #require(hits.first { $0.id.utf8.elementsEqual("commentary:X:ne\u{301}".utf8) })
        #expect(composed.place == .commentaryPassage(
            moduleID: "X", reference: 1_001_001, endReference: nil, suffix: nil, unit: nil, anchor: nil
        ))
        #expect(decomposed.place == nil)
    }

    // MARK: Files that declare their own collation, and ids with a NUL

    /// A database of units and front matter as a file built outside Lamp may
    /// declare them, `module_id` and `id` `NOCASE`, with the phone's search
    /// indexes. Each row is given as SQL, so an id may hold a NUL.
    private static func declaredDatabase(
        units: [(id: String, module: String, sv: Int, text: String)],
        sections: [(id: String, module: String, text: String)]
    ) throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE commentary_units (
                    id TEXT COLLATE NOCASE, module_id TEXT COLLATE NOCASE NOT NULL, book INTEGER NOT NULL, chapter INTEGER,
                    sv INTEGER NOT NULL, ev INTEGER, unit_type TEXT, level INTEGER, parent_id TEXT,
                    title TEXT, suffix TEXT, introduction_json TEXT, translation_json TEXT, commentary_json TEXT,
                    footnotes_json TEXT, search_text TEXT NOT NULL DEFAULT '', order_index INTEGER NOT NULL DEFAULT 0,
                    footnotes_text TEXT NOT NULL DEFAULT '', blocks_json TEXT, declared_id TEXT);
                CREATE VIRTUAL TABLE commentary_units_fts USING fts5(
                    title, search_text, footnotes_text, content='commentary_units', content_rowid='rowid');
                CREATE TABLE commentary_front_matter (
                    id TEXT COLLATE NOCASE, module_id TEXT COLLATE NOCASE NOT NULL, book_number INTEGER NOT NULL,
                    section_id TEXT COLLATE NOCASE NOT NULL, parent_id TEXT, title TEXT NOT NULL, depth INTEGER NOT NULL,
                    order_index INTEGER NOT NULL, blocks_json TEXT NOT NULL, search_text TEXT NOT NULL DEFAULT '');
                CREATE VIRTUAL TABLE commentary_front_matter_fts USING fts5(
                    title, search_text, content='commentary_front_matter', content_rowid='rowid');
                """)
            for (index, unit) in units.enumerated() {
                try db.execute(sql: """
                    INSERT INTO commentary_units (id, module_id, book, chapter, sv, unit_type, level, commentary_json,
                        search_text, order_index)
                    VALUES (\(unit.id), ?, 1, 1, ?, 'verse', 1, ?, ?, ?)
                    """, arguments: [unit.module, unit.sv, #"{"text":"\#(unit.text)"}"#, unit.text, index])
            }
            for (index, section) in sections.enumerated() {
                try db.execute(sql: """
                    INSERT INTO commentary_front_matter (id, module_id, book_number, section_id, parent_id, title, depth,
                        order_index, blocks_json, search_text)
                    VALUES (\(section.id), ?, 43, 'intro', NULL, 'Introduction', 0, ?, ?, ?)
                    """, arguments: [
                        section.module, index,
                        #"[{"type":"paragraph","content":{"text":"\#(section.text)"}}]"#, "Introduction " + section.text,
                    ])
            }
            try db.execute(sql: "INSERT INTO commentary_units_fts(commentary_units_fts) VALUES('rebuild')")
            try db.execute(sql: "INSERT INTO commentary_front_matter_fts(commentary_front_matter_fts) VALUES('rebuild')")
        }
        return queue
    }

    /// Declared `NOCASE`, `sib` and `SIB` are two units, and `M` and `m` two
    /// modules: each hit is scoped to the module asked for by its bytes, and
    /// takes its snippet and place from its own row, not the other's,
    /// which comes first in the file.
    @Test func aFileDeclaringItsIdsNoCaseKeepsThemApart() throws {
        let queue = try Self.declaredDatabase(
            units: [
                ("'sib'", "m", 1_001_003, "Hope in another module."),
                ("'SIB'", "M", 1_001_002, "Waiting in hope upper."), ("'sib'", "M", 1_001_001, "Hope in lower."),
            ],
            sections: [("'SIB'", "m", "The scribe speaks."), ("'sib'", "M", "The disciple speaks.")]
        )
        let module = LampSearchedModule(id: "M", name: "Em")
        let units = try Self.gathered(queue, modules: [module], query: "hope", frontMatter: false)
        #expect(units.count == 2)
        #expect(units.allSatisfy { $0.moduleID == "M" }, "\(units.map(\.id))")
        for hit in units {
            let upper = hit.id.utf8.elementsEqual("commentary:M:SIB".utf8)
            #expect(hit.snippet.contains(upper ? "upper" : "lower"), "\(hit.id): \(hit.snippet)")
            #expect(hit.place == .commentaryPassage(
                moduleID: "M", reference: upper ? 1_001_002 : 1_001_001, endReference: nil, suffix: nil, unit: nil, anchor: nil
            ), "\(hit.id)")
        }
        let sections = try Self.gathered(queue, modules: [module], query: "introduction", frontMatter: true)
        #expect(sections.map(\.place) == [.commentaryFrontMatter(moduleID: "M", book: 43, sectionID: "intro", anchor: nil)])
        #expect(sections.first?.snippet.contains("disciple") == true, "\(sections.first?.snippet ?? "")")
    }

    /// A row whose id holds a NUL is read only up to it, as another row's
    /// id: it is passed over, unit or section, and the row it would pass
    /// for keeps its own hit, snippet and place.
    @Test func anIDHoldingANulIsPassedOver() throws {
        let queue = try Self.declaredDatabase(
            units: [("'n'", "M", 1_001_001, "Hope at first."), ("'n' || char(0) || 'x'", "M", 1_001_001, "Hope hidden.")],
            sections: [("'f'", "M", "The disciple speaks."), ("'f' || char(0) || 'x'", "M", "The hidden disciple.")]
        )
        let module = LampSearchedModule(id: "M", name: "Em")
        let units = try Self.gathered(queue, modules: [module], query: "hope", frontMatter: false)
        #expect(units.map(\.id) == ["commentary:M:n"])
        #expect(units.first?.snippet.contains("first") == true)
        #expect(units.first?.place != nil)
        let sections = try Self.gathered(queue, modules: [module], query: "disciple", frontMatter: true)
        #expect(sections.map(\.place) == [.commentaryFrontMatter(moduleID: "M", book: 43, sectionID: "intro", anchor: nil)])
        #expect(sections.first?.snippet.contains("speaks") == true, "\(sections.first?.snippet ?? "")")
    }
}
