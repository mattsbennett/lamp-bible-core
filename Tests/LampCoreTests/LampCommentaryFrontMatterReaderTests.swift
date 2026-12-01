import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// A commentary's front matter and media, read (step 6, commit 4): the books
/// holding front matter, a book's sections as an outline, one section's
/// blocks as a book section's are decoded, and each volume's media, from a
/// volume's file, a series file and a database of several modules alike.
struct LampCommentaryFrontMatterReaderTests {
    // MARK: Fixtures

    private final class Fixture {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-commentary-front-matter-\(UUID().uuidString)", isDirectory: true)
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
            // Named for its module, as the compiler holds it, in a folder of
            // its own.
            let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(id).lamp")
            _ = try LampModuleCompiler().compile(data: json, sourceFilename: "\(id).json", destinationURL: url)
            return try open(url)
        }

        /// The database the series `EXRS` compiles to, of `volumes` given as
        /// book number, book name and JSON, each kept without its own
        /// description, which a series has no place for.
        func series(_ volumes: [(number: Int, book: String, json: Data)]) throws -> DatabaseQueue {
            let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("volumes"), withIntermediateDirectories: true)
            var listed: [[String: Any]] = []
            for volume in volumes {
                var object = try #require(try JSONSerialization.jsonObject(with: volume.json) as? [String: Any])
                var meta = try #require(object["meta"] as? [String: Any])
                let id = try #require(meta["id"] as? String)
                meta["description"] = nil
                object["meta"] = meta
                try JSONSerialization.data(withJSONObject: object).write(to: folder.appendingPathComponent("volumes/\(id).json"))
                listed.append(["id": id, "book": volume.book, "bookNumber": volume.number, "title": volume.book])
            }
            let manifest: [String: Any] = [
                "meta": ["schemaVersion": "1.0", "id": "EXRS", "type": "commentary-series", "name": "Example Rich Series", "abbreviation": "EXRS"],
                "volumes": listed,
            ]
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("series.json"))
            let result = try LampModuleCompiler().compileSeries(
                seriesURL: folder.appendingPathComponent("series.json"),
                volumesDirectory: folder.appendingPathComponent("volumes", isDirectory: true)
            )
            return try open(result.outputURL)
        }
    }

    private static let series = LampCommentaryReader.Module(id: "EXRS", name: "Example Rich Series")

    private static func schemaExample(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas").appendingPathComponent(name)
        return try Data(contentsOf: url)
    }

    private static let rich = LampCommentaryReader.Module(id: "EXR_John", name: "Example Rich Notes", abbreviation: "EXR")
    private static let other = LampCommentaryReader.Module(id: "OTHER_John", name: "Other Notes")

    /// The rich example as JSON objects.
    private static func richExample() throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: schemaExample("commentary_rich_example.json")) as? [String: Any])
    }

    /// The rich example, its front matter given in an order no sort of ids,
    /// titles or depths gives back: `zeta` holding `alpha` and `mu`, then
    /// `beta`; and, with `prefix`, its id, titles and media renamed, so a
    /// second module's rows are told apart.
    private static func orderedVolume(id: String = "EXR_John", prefix: String = "") throws -> Data {
        var root = try richExample()
        var meta = try #require(root["meta"] as? [String: Any])
        meta["id"] = id
        root["meta"] = meta
        func section(_ id: String, _ children: [[String: Any]] = []) -> [String: Any] {
            var section: [String: Any] = [
                "id": id, "title": "\(prefix)Section \(id)",
                "blocks": [["type": "paragraph", "content": ["text": "\(prefix)The words of \(id)."]]],
            ]
            if !children.isEmpty { section["sections"] = children }
            return section
        }
        root["frontMatter"] = ["sections": [section("zeta", [section("alpha"), section("mu")]), section("beta")]]
        if !prefix.isEmpty {
            root["media"] = (try #require(root["media"] as? [[String: Any]])).map { entry in
                var entry = entry
                if let alt = entry["alt"] as? String { entry["alt"] = prefix + alt }
                return entry
            }
        }
        return try JSONSerialization.data(withJSONObject: root)
    }

    /// Blocks written one way each time, to be compared as text.
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    /// What every read gives of `module`, each line naming a section by its
    /// book and section id, never its row's id.
    private static func answers(in db: Database, module: LampCommentaryReader.Module) throws -> [String] {
        var lines: [String] = []
        for book in try LampCommentaryReader.frontMatterBooks(in: db, module: module) {
            lines.append("book \(book)")
            for section in try LampCommentaryReader.frontMatterSections(in: db, module: module, bookNumber: book) {
                lines.append([
                    section.id, section.moduleID, "\(section.bookNumber)", section.sectionID,
                    section.parentSectionID ?? "∅", section.title, "\(section.depth)", "\(section.orderIndex)",
                ].joined(separator: " | "))
                let page = try #require(try LampCommentaryReader.frontMatterSection(
                    in: db, module: module, bookNumber: book, sectionID: section.sectionID
                ))
                #expect(page.section == section)
                lines.append("blocks \(String(decoding: try Self.encoder.encode(page.blocks), as: UTF8.self))")
            }
            lines += try LampCommentaryReader.media(in: db, module: module, bookNumber: book).map { "media \(book) \($0.id) \($0.alt ?? "∅")" }
        }
        lines += try LampCommentaryReader.media(in: db, module: module).map { "media \($0.id) \($0.filename) \($0.alt ?? "∅")" }
        return lines
    }

    // MARK: A volume's file

    /// The compiled rich example's front matter and media, read from its
    /// file: the sections in their stored order, nested ones under their
    /// parents, and each section's blocks what the book reader decodes from
    /// the example's own JSON.
    @Test func theRichExampleReadsItsFrontMatterAndMedia() throws {
        let fixture = try Fixture()
        let json = try Self.schemaExample("commentary_rich_example.json")
        let volume = try fixture.database(json)
        let example = try Self.richExample()
        let frontMatter = try #require(example["frontMatter"] as? [String: Any])
        let intro = try #require((frontMatter["sections"] as? [[String: Any]])?.first)
        let outline = try #require((intro["sections"] as? [[String: Any]])?.first)
        func decoded(_ section: [String: Any]) throws -> [LampBookContentBlock] {
            let blocks = try JSONSerialization.data(withJSONObject: try #require(section["blocks"]))
            return LampPortableBookJSON.decodeArray(String(decoding: blocks, as: UTF8.self), as: LampBookContentBlock.self).items
        }
        let mediaJSON = try JSONSerialization.data(withJSONObject: try #require(example["media"]))
        let media = LampPortableBookJSON.decodeArray(String(decoding: mediaJSON, as: UTF8.self), as: LampBookMedia.self).items
        #expect(media.map(\.id) == ["prologue-map", "talk"])

        try volume.read { db in
            #expect(try LampCommentaryReader.frontMatterBooks(in: db, module: Self.rich) == [43])
            let sections = try LampCommentaryReader.frontMatterSections(in: db, module: Self.rich, bookNumber: 43)
            #expect(sections == [
                LampCommentaryFrontMatterSection(
                    moduleID: "EXR_John", bookNumber: 43, sectionID: "intro", parentSectionID: nil,
                    title: "Introduction to John", depth: 0, orderIndex: 0
                ),
                LampCommentaryFrontMatterSection(
                    moduleID: "EXR_John", bookNumber: 43, sectionID: "outline", parentSectionID: "intro",
                    title: "Outline", depth: 1, orderIndex: 1
                ),
            ])
            let introPage = try #require(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 43, sectionID: "intro"))
            #expect(introPage.section == sections[0])
            #expect(introPage.blocks == (try decoded(intro)))
            #expect(introPage.blocks.map(\.type) == ["heading", "paragraph"])
            let outlinePage = try #require(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 43, sectionID: "outline"))
            #expect(outlinePage.blocks == (try decoded(outline)))
            #expect(outlinePage.blocks.count == 1)
            // And what the book reader decodes from the stored JSON.
            let stored = try String.fetchOne(db, sql: "SELECT blocks_json FROM commentary_front_matter WHERE section_id = 'intro'")
            #expect(introPage.blocks == LampPortableBookJSON.decodeArray(stored, as: LampBookContentBlock.self).items)

            #expect(try LampCommentaryReader.media(in: db, module: Self.rich) == media)
            #expect(try LampCommentaryReader.media(in: db, module: Self.rich, bookNumber: 43) == media)

            // Nothing for a section, book or module the file does not hold.
            #expect(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 43, sectionID: "absent") == nil)
            #expect(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 44, sectionID: "intro") == nil)
            #expect(try LampCommentaryReader.frontMatterSections(in: db, module: Self.rich, bookNumber: 44).isEmpty)
            #expect(try LampCommentaryReader.media(in: db, module: Self.rich, bookNumber: 44).isEmpty)
            #expect(try LampCommentaryReader.frontMatterBooks(in: db, module: Self.other).isEmpty)
            #expect(try LampCommentaryReader.frontMatterSections(in: db, module: Self.other, bookNumber: 43).isEmpty)
            #expect(try LampCommentaryReader.media(in: db, module: Self.other).isEmpty)
        }
    }

    /// Sections come back in the order the volume gives them, a parent
    /// before its children, by no sort of their ids, titles or depths.
    @Test func sectionsComeBackInTheirStoredOrder() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(try Self.orderedVolume())
        let sections = try volume.read { db in
            try LampCommentaryReader.frontMatterSections(in: db, module: Self.rich, bookNumber: 43)
        }
        #expect(sections.map(\.sectionID) == ["zeta", "alpha", "mu", "beta"])
        #expect(sections.map(\.parentSectionID) == [nil, "zeta", "zeta", nil])
        #expect(sections.map(\.depth) == [0, 1, 1, 0])
    }

    // MARK: A series file

    /// A series file holds no `module_id`: its front matter and media are the
    /// series module's, read as a volume's file gives them.
    @Test func aSeriesFileGivesTheVolumesAnswers() throws {
        let fixture = try Fixture()
        let volumeJSON = try Self.orderedVolume()
        let expected = try fixture.database(volumeJSON).read { db in try Self.answers(in: db, module: Self.rich) }

        let series = try fixture.series([(43, "John", volumeJSON)])
        let module = Self.series
        let found = try series.read { db in
            #expect(try !LampModuleText.columnNames(in: db, table: "commentary_front_matter").contains("module_id"))
            #expect(try !LampModuleText.columnNames(in: db, table: "commentary_books").contains("module_id"))
            return try Self.answers(in: db, module: module)
        }
        #expect(!expected.isEmpty)
        #expect(found == expected.map { $0.replacingOccurrences(of: "EXR_John", with: "EXRS") }, "\(found.joined(separator: "\n"))")
    }

    /// An entry two volumes of a series give alike is kept in both, as the
    /// compiler keeps it: each volume's own list is whole, and the series'
    /// media hold it once, the first volume's in book order.
    @Test func mediaTwoVolumesGiveAlikeIsTheSeriesOnce() throws {
        let fixture = try Fixture()
        let example = try Self.richExample()
        let map = try #require((example["media"] as? [[String: Any]])?.first)
        let mark: [String: Any] = [
            "meta": ["schemaVersion": "2.3", "id": "EXR_Mark", "type": "commentary", "seriesAbbrev": "EXR", "seriesFull": "Example Rich Notes", "title": "Example Rich Notes on Mark"],
            "book": "Mark", "bookNumber": 41,
            "media": [map, ["id": "mark-only", "type": "image", "filename": "mark-only.png", "mimeType": "image/png"]],
            "chapters": [["chapter": 1, "verses": [["sv": 41001001, "blocks": [
                ["type": "image", "mediaId": "prologue-map"], ["type": "image", "mediaId": "mark-only"],
            ]]]]],
        ]
        let series = try fixture.series([
            (43, "John", try Self.schemaExample("commentary_rich_example.json")),
            (41, "Mark", try JSONSerialization.data(withJSONObject: mark)),
        ])
        try series.read { db throws in
            #expect(try LampCommentaryReader.media(in: db, module: Self.series).map(\.id) == ["prologue-map", "mark-only", "talk"])
            #expect(try LampCommentaryReader.media(in: db, module: Self.series, bookNumber: 41).map(\.id) == ["prologue-map", "mark-only"])
            #expect(try LampCommentaryReader.media(in: db, module: Self.series, bookNumber: 43).map(\.id) == ["prologue-map", "talk"])

            // An entry whose id is kept is not decoded: three of the four.
            var decoded: [String] = []
            let media = try LampCommentaryReader.seriesMedia(in: db, module: Self.series) { json in
                decoded.append(json)
                return try? JSONDecoder().decode(LampBookMedia.self, from: Data(json.utf8))
            }
            #expect(media.map(\.id) == ["prologue-map", "mark-only", "talk"])
            #expect(decoded.count == 3, "\(decoded)")
            #expect(try media == LampCommentaryReader.media(in: db, module: Self.series))

            // The first copy that decodes is kept: Mark's failing, John's.
            var failed = false
            let later = try LampCommentaryReader.seriesMedia(in: db, module: Self.series) { json in
                let entry = try? JSONDecoder().decode(LampBookMedia.self, from: Data(json.utf8))
                if entry?.id == "prologue-map", !failed {
                    failed = true
                    return nil
                }
                return entry
            }
            #expect(later.map(\.id) == ["mark-only", "prologue-map", "talk"])
        }
    }

    /// A module id holding a NUL names no module: bound, it would end there,
    /// and `EXR_John` followed by a NUL read `EXR_John`. Every read gives
    /// none.
    @Test func aModuleIDWithANulReadsNothing() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(try Self.schemaExample("commentary_rich_example.json"))
        let cut = LampCommentaryReader.Module(id: "EXR_John\0extra", name: "Cut")
        try volume.read { db throws in
            #expect(try !Self.answers(in: db, module: Self.rich).isEmpty)
            #expect(try LampCommentaryReader.frontMatterBooks(in: db, module: cut).isEmpty)
            #expect(try LampCommentaryReader.frontMatterSections(in: db, module: cut, bookNumber: 43).isEmpty)
            #expect(try LampCommentaryReader.frontMatterSection(in: db, module: cut, bookNumber: 43, sectionID: "intro") == nil)
            #expect(try LampCommentaryReader.media(in: db, module: cut).isEmpty)
            #expect(try LampCommentaryReader.media(in: db, module: cut, bookNumber: 43).isEmpty)
        }
    }

    /// Tables imported `WITHOUT ROWID`, as an installer keeps them, read as
    /// the compiled file does; and a volume whose `media_json` is not a JSON
    /// list gives none, not an error.
    @Test func tablesWithoutRowidReadAsTheVolumeDoes() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(try Self.orderedVolume())
        let expected = try volume.read { db in try Self.answers(in: db, module: Self.rich) }
        let copy = try DatabaseQueue(path: fixture.root.appendingPathComponent("without-rowid.sqlite").path)
        try copy.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS volume", arguments: [volume.path])
            try db.execute(sql: """
                CREATE TABLE commentary_books (
                    id TEXT PRIMARY KEY, module_id TEXT NOT NULL, book_number INTEGER NOT NULL, media_json TEXT
                ) WITHOUT ROWID
                """)
            try db.execute(sql: """
                CREATE TABLE commentary_front_matter (
                    id TEXT PRIMARY KEY, module_id TEXT NOT NULL, book_number INTEGER NOT NULL,
                    section_id TEXT NOT NULL, parent_id TEXT, title TEXT NOT NULL, depth INTEGER NOT NULL,
                    order_index INTEGER NOT NULL, blocks_json TEXT NOT NULL, search_text TEXT NOT NULL DEFAULT ''
                ) WITHOUT ROWID
                """)
            try db.execute(sql: "INSERT INTO commentary_books SELECT id, module_id, book_number, media_json FROM volume.commentary_books")
            try db.execute(sql: """
                INSERT INTO commentary_front_matter
                SELECT id, module_id, book_number, section_id, parent_id, title, depth, order_index, blocks_json, search_text
                FROM volume.commentary_front_matter
                """)
            // Volumes of the module whose media are not a list of entries.
            try db.execute(sql: """
                INSERT INTO commentary_books VALUES
                    ('EXR_John:44', 'EXR_John', 44, 'not json'),
                    ('EXR_John:45', 'EXR_John', 45, '{"id": "an-object"}'),
                    ('EXR_John:46', 'EXR_John', 46, '[1, "two", {"id": 3}, {"type": "image"}]')
                """)
        }
        let found = try copy.read { db in try Self.answers(in: db, module: Self.rich) }
        #expect(!expected.isEmpty)
        #expect(found == expected, "\(found.joined(separator: "\n"))")
        try copy.read { db throws in
            for book in [44, 45, 46] {
                #expect(try LampCommentaryReader.media(in: db, module: Self.rich, bookNumber: book).isEmpty)
            }
        }
    }

    // MARK: Section ids as bytes

    /// Composed `é` and `e` with a combining accent are two section ids in
    /// one book, as the compiler and SQLite hold them: two sections, two
    /// ids, each opening its own, and a child naming its own parent.
    @Test func sectionIDsDifferingOnlyInTheirBytesAreTwo() throws {
        let composed = "\u{E9}"
        let decomposed = "e\u{301}"
        #expect(composed == decomposed, "Swift's String equality no longer merges them, so this test holds less")
        var root = try Self.richExample()
        func section(_ id: String, _ title: String, _ children: [[String: Any]] = []) -> [String: Any] {
            var section: [String: Any] = ["id": id, "title": title, "blocks": [["type": "paragraph", "content": ["text": "The words of \(title)."]]]]
            if !children.isEmpty { section["sections"] = children }
            return section
        }
        root["frontMatter"] = ["sections": [
            section(composed, "Composed"),
            section(decomposed, "Decomposed", [section("child", "Child")]),
        ]]
        let fixture = try Fixture()
        let volume = try fixture.database(try JSONSerialization.data(withJSONObject: root))
        try volume.read { db in
            let sections = try LampCommentaryReader.frontMatterSections(in: db, module: Self.rich, bookNumber: 43)
            #expect(sections.map(\.title) == ["Composed", "Decomposed", "Child"])
            #expect(Set(sections.map(\.id)).count == 3, "\(sections.map(\.id))")
            #expect(sections[0].sectionID.utf8.elementsEqual(composed.utf8))
            #expect(sections[1].sectionID.utf8.elementsEqual(decomposed.utf8))
            #expect(sections[2].parentSectionID.map { Array($0.utf8) } == Array(decomposed.utf8))
            for (id, title) in [(composed, "Composed"), (decomposed, "Decomposed")] {
                let page = try #require(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 43, sectionID: id))
                #expect(page.section.title == title)
                #expect(page.section.sectionID.utf8.elementsEqual(id.utf8))
                #expect(page.blocks.first?.content?.text == "The words of \(title).")
            }
        }
        // Equal only where every field's bytes are.
        func made(_ id: String, parent: String?) -> LampCommentaryFrontMatterSection {
            LampCommentaryFrontMatterSection(moduleID: "M", bookNumber: 43, sectionID: id, parentSectionID: parent, title: "T", depth: 0, orderIndex: 0)
        }
        #expect(made(composed, parent: nil) != made(decomposed, parent: nil))
        #expect(made(composed, parent: nil).id != made(decomposed, parent: nil).id)
        #expect(made("a", parent: composed) != made("a", parent: decomposed))
        #expect(made("a", parent: composed) == made("a", parent: composed))
        #expect(made("a", parent: nil) != made("a", parent: composed))
        // Written so no id holds another's `:`.
        #expect(made("a:b", parent: nil).id == "M:43:a%3Ab")
    }

    /// A page carries its stored `blocks_json` as read, for a view to key
    /// its drawing by, and the outline built from the reader's sections
    /// opens and nests as the example does (0108).
    @Test func aPageCarriesItsStoredBlocksAndTheOutlineReadsTheExample() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(try Self.schemaExample("commentary_rich_example.json"))
        try volume.read { db in
            let stored = try String.fetchAll(
                db, sql: "SELECT blocks_json FROM commentary_front_matter WHERE section_id IN ('intro', 'outline') ORDER BY section_id"
            )
            let intro = try #require(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 43, sectionID: "intro"))
            let outline = try #require(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 43, sectionID: "outline"))
            #expect(stored.count == 2)
            #expect(intro.blocksJSON == stored.first)
            #expect(outline.blocksJSON == stored.last)
            #expect(intro.blocksJSON != outline.blocksJSON)

            let contents = LampCommentaryFrontMatterContents(
                sections: try LampCommentaryReader.frontMatterSections(in: db, module: Self.rich, bookNumber: 43)
            )
            #expect(contents.entryTitle == "Introduction to John")
            #expect(contents.entrySectionID == "intro")
            #expect(contents.ancestors(of: "outline").map(\.sectionID) == ["intro"])
            #expect(contents.below("intro").map(\.sectionID) == ["outline"])
        }
    }

    /// No section id holds a NUL, so one asked for with a NUL opens nothing:
    /// bound, it would end there and open the section before it.
    @Test func aSectionIDWithANulOpensNothing() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(try Self.schemaExample("commentary_rich_example.json"))
        try volume.read { db throws in
            #expect(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 43, sectionID: "intro") != nil)
            #expect(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 43, sectionID: "intro\0extra") == nil)
            #expect(try LampCommentaryReader.frontMatterSection(in: db, module: Self.rich, bookNumber: 43, sectionID: "intro\0") == nil)
        }
    }

    // MARK: A database of several modules

    /// The front matter and media as the phone holds them: one database of
    /// two modules, `ModuleSyncManager.copyCommentaryFrontMatter` and the
    /// books' copy writing each module's rows beside the other's. Each module
    /// reads as its own file does, and nothing of the other crosses in.
    @Test func aPhoneShapedDatabaseGivesTheSameAnswers() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(try Self.orderedVolume())
        let otherVolume = try fixture.database(try Self.orderedVolume(id: Self.other.id, prefix: "Other "))

        func shared(prefixed: Bool) throws -> DatabaseQueue {
            let queue = try DatabaseQueue(path: fixture.root.appendingPathComponent("shared-\(prefixed)-\(UUID().uuidString).sqlite").path)
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: "ATTACH DATABASE ? AS volume", arguments: [volume.path])
                try db.execute(sql: "ATTACH DATABASE ? AS other", arguments: [otherVolume.path])
                // No key on `id`: with ids as written, both modules hold one.
                for table in ["commentary_books", "commentary_front_matter"] {
                    try db.execute(sql: "CREATE TABLE \(table) AS SELECT * FROM volume.\(table) WHERE 0")
                }
                // The phone's indexes.
                try db.execute(sql: "CREATE INDEX idx_front_section ON commentary_front_matter(module_id, book_number, section_id)")
                try db.execute(sql: "CREATE INDEX idx_front_parent ON commentary_front_matter(parent_id, order_index)")
                try db.execute(sql: "CREATE INDEX idx_books_module ON commentary_books(module_id)")
                try db.execute(sql: "CREATE INDEX idx_books_book ON commentary_books(book_number)")
                // Prefixed, the other module is its own compiled volume, its
                // rows renamed per module as the phone renames a series'.
                // As written, it is this volume's rows again, retitled, so
                // only the module scope keeps the two apart. Each copy is
                // written last row first, so the rows' order on disk is not
                // their reading order.
                for (alias, module) in [("volume", Self.rich.id), (prefixed ? "other" : "volume", Self.other.id)] {
                    let retitled = !prefixed && module == Self.other.id
                    for table in ["commentary_books", "commentary_front_matter"] {
                        let columns = try LampModuleText.orderedColumnNames(in: db, table: table)
                        let source = columns.map { column -> String in
                            switch column {
                            case "module_id": return "'\(module)'"
                            case "id" where prefixed: return "'\(module):' || id"
                            case "parent_id" where prefixed: return "'\(module):' || parent_id"
                            case "title" where retitled: return "'Other ' || title"
                            case "media_json" where retitled: return "replace(media_json, '\"alt\":\"', '\"alt\":\"Other ')"
                            default: return column
                            }
                        }
                        try db.execute(sql: """
                            INSERT INTO \(table) (\(columns.joined(separator: ", ")))
                            SELECT \(source.joined(separator: ", ")) FROM \(alias).\(table) ORDER BY rowid DESC
                            """)
                    }
                }
                // The other module's `alpha` loses its parent, so this
                // module's `zeta` of the same id must not answer for it.
                try db.execute(sql: """
                    DELETE FROM commentary_front_matter WHERE module_id = ? AND section_id = 'zeta'
                    """, arguments: [Self.other.id])
            }
            return queue
        }

        let expected = try volume.read { db in try Self.answers(in: db, module: Self.rich) }
        #expect(expected.count > 10)
        #expect(expected.contains("media prologue-map prologue-map.png A chart of the prologue"))
        for prefixed in [true, false] {
            let phone = try shared(prefixed: prefixed)
            let found = try phone.read { db in try Self.answers(in: db, module: Self.rich) }
            #expect(found == expected, "prefixed \(prefixed):\n\(found.joined(separator: "\n"))\nexpected:\n\(expected.joined(separator: "\n"))")
            #expect(!found.joined().contains("Other"), "the other module crossed in")

            let otherFound = try phone.read { db in try Self.answers(in: db, module: Self.other) }
            let otherSections = try phone.read { db in
                try LampCommentaryReader.frontMatterSections(in: db, module: Self.other, bookNumber: 43)
            }
            #expect(otherSections.map(\.sectionID) == ["alpha", "mu", "beta"], "prefixed \(prefixed)")
            #expect(otherSections.map(\.parentSectionID) == [nil, nil, nil], "prefixed \(prefixed)")
            #expect(otherSections.allSatisfy { $0.moduleID == Self.other.id && $0.title.hasPrefix("Other ") })
            let otherMedia = try phone.read { db in try LampCommentaryReader.media(in: db, module: Self.other) }
            #expect(otherMedia.map(\.id) == ["prologue-map", "talk"])
            #expect(otherMedia.first?.alt == "Other A chart of the prologue", "prefixed \(prefixed)")
            #expect(otherFound.filter { $0.hasPrefix("blocks") }.count == 3)
        }
    }

    // MARK: Older files

    /// A file built before step 4 has no front-matter table and no
    /// `media_json`, and a 2.2 volume has the table empty and the column
    /// NULL: each reads as none, without throwing. So does a database with
    /// no commentary at all.
    @Test func aFileWithoutFrontMatterOrMediaReadsAsNone() throws {
        let fixture = try Fixture()
        let beforeStepFour = try fixture.database(try Self.schemaExample("commentary_rich_example.json"))
        try beforeStepFour.writeWithoutTransaction { db in
            try db.execute(sql: "DROP TABLE commentary_front_matter_fts")
            try db.execute(sql: "DROP TABLE commentary_front_matter")
            try db.execute(sql: "ALTER TABLE commentary_books DROP COLUMN media_json")
        }
        let plain = try fixture.database(try Self.schemaExample("commentary_example.json"))
        let plainModule = try plain.read { db in
            LampCommentaryReader.Module(id: try #require(try String.fetchOne(db, sql: "SELECT module_id FROM commentary_books")), name: "Plain")
        }
        let empty = try DatabaseQueue(path: fixture.root.appendingPathComponent("empty.sqlite").path)

        /// Every read of `module`, each one's answer counted.
        func found(in db: Database, module: LampCommentaryReader.Module) throws -> [Int] {
            var counts = [try LampCommentaryReader.frontMatterBooks(in: db, module: module).count]
            for book in [0, 40, 43] {
                counts.append(try LampCommentaryReader.frontMatterSections(in: db, module: module, bookNumber: book).count)
                counts.append(try LampCommentaryReader.frontMatterSection(in: db, module: module, bookNumber: book, sectionID: "intro") == nil ? 0 : 1)
                counts.append(try LampCommentaryReader.media(in: db, module: module, bookNumber: book).count)
            }
            counts.append(try LampCommentaryReader.media(in: db, module: module).count)
            return counts
        }
        let none = Array(repeating: 0, count: 11)
        #expect(try beforeStepFour.read { db in try found(in: db, module: Self.rich) } == none)
        #expect(try plain.read { db in try found(in: db, module: plainModule) } == none)
        #expect(try empty.read { db in try found(in: db, module: Self.rich) } == none)
        // The rest of the file before step 4 still reads.
        let page = try beforeStepFour.read { db in
            try LampCommentaryReader.page(in: db, module: Self.rich, bookNumber: 43, chapterNumber: 1)
        }
        #expect(!page.units.isEmpty)
    }
}
