import Foundation
import GRDB
import LampModuleKit
import SQLite3
import Testing
@testable import LampCore

/// A commentary page read once, with what stands above it (step 6, commit
/// 1): the units today's query gave, the units a 2.3 page's parents reach
/// that it does not hold, whether a unit has children anywhere in its
/// module, and the rows a panel folds them into.
struct LampCommentaryReaderTests {
    // MARK: Fixtures

    private final class Fixture {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-commentary-reader-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        /// The archive `json` compiles to, named for its module as the
        /// compiler holds it.
        func archive(_ json: Data) throws -> URL {
            let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
            let id = try #require((object["meta"] as? [String: Any])?["id"] as? String)
            let url = root.appendingPathComponent("\(id).lamp")
            _ = try LampModuleCompiler().compile(data: json, sourceFilename: "\(id).json", destinationURL: url)
            return url
        }

        /// The database `json` compiles to, opened.
        func database(_ json: Data) throws -> DatabaseQueue {
            let archive = try archive(json)
            let url = archive.deletingPathExtension().appendingPathExtension("sqlite")
            try ((Data(contentsOf: archive) as NSData).decompressed(using: .zlib) as Data).write(to: url)
            return try DatabaseQueue(path: url.path)
        }

        func database(_ json: String) throws -> DatabaseQueue {
            try database(Data(json.utf8))
        }
    }

    private static func schemaExample(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas").appendingPathComponent(name)
        return try Data(contentsOf: url)
    }

    /// `LampLibrary.commentary`'s query and row mapping as they stood before
    /// the reader took them over (lamp-bible-core b2edc12), frozen here so
    /// the reader is held to what it replaced.
    private static func frozenCommentary(
        in db: Database,
        module: LampCommentaryReader.Module,
        bookNumber: Int,
        chapterNumber: Int,
        reference: Int?,
        includingEarlierPassages: Bool
    ) throws -> [LampCommentaryUnit] {
        let tables = try LampModuleText.tableNames(in: db)
        guard tables.contains("commentary_units") else { return [] }

        var condition = "book = ? AND chapter = ?"
        var arguments: StatementArguments = [bookNumber, chapterNumber]
        if includingEarlierPassages {
            condition = "book = ? AND (chapter = ? OR (chapter < ? AND COALESCE(ev, sv) >= ?))"
            arguments += [chapterNumber, bookNumber * 1_000_000 + chapterNumber * 1_000]
        }
        let columns = try LampModuleText.columnNames(in: db, table: "commentary_units")
        if columns.contains("module_id") {
            condition = "module_id = ? AND " + condition
            var scoped: StatementArguments = [module.id]
            scoped += arguments
            arguments = scoped
        }
        if let reference {
            condition += " AND ((sv <= ? AND COALESCE(ev, sv) >= ?) OR level = 0)"
            arguments += [reference, reference]
        }
        let parent = columns.contains("parent_id") ? "parent_id" : "NULL AS parent_id"
        let rows = try Row.fetchAll(db, sql: """
            SELECT id, book, chapter, sv, ev, unit_type, level, \(parent), title,
                   introduction_json, translation_json, commentary_json,
                   footnotes_json, order_index
            FROM commentary_units
            WHERE \(condition)
            ORDER BY order_index, sv, level
            """, arguments: arguments)

        return rows.map { row in
            let introductionJSON: String? = row["introduction_json"]
            let translationJSON: String? = row["translation_json"]
            let commentaryJSON: String? = row["commentary_json"]
            let footnotesJSON: String? = row["footnotes_json"]
            let scriptureLinks = [
                introductionJSON,
                translationJSON,
                commentaryJSON,
                footnotesJSON,
            ].flatMap(LampLibrary.annotatedScriptureLinks(fromJSONString:))
            return LampCommentaryUnit(
                unitID: row["id"],
                moduleID: module.id,
                moduleName: module.name,
                seriesAbbreviation: module.abbreviation,
                bookNumber: row["book"],
                chapterNumber: row["chapter"],
                startReference: row["sv"],
                endReference: row["ev"],
                unitType: row["unit_type"],
                level: row["level"],
                parentID: row["parent_id"],
                title: row["title"],
                introduction: LampModuleText.plainText(fromJSONString: introductionJSON, decodingEncodedSpans: true),
                translation: LampModuleText.plainText(fromJSONString: translationJSON, decodingEncodedSpans: true),
                commentary: LampModuleText.plainText(fromJSONString: commentaryJSON, decodingEncodedSpans: true),
                footnotes: LampModuleText.plainText(fromJSONString: footnotesJSON, decodingEncodedSpans: true),
                scriptureLinks: scriptureLinks,
                orderIndex: row["order_index"]
            )
        }
    }

    /// A unit with only the fields the frozen query read.
    private static func asBefore(_ unit: LampCommentaryUnit) -> LampCommentaryUnit {
        LampCommentaryUnit(
            unitID: unit.unitID, moduleID: unit.moduleID, moduleName: unit.moduleName,
            seriesAbbreviation: unit.seriesAbbreviation, bookNumber: unit.bookNumber,
            chapterNumber: unit.chapterNumber, startReference: unit.startReference,
            endReference: unit.endReference, unitType: unit.unitType, level: unit.level,
            parentID: unit.parentID, title: unit.title, introduction: unit.introduction,
            translation: unit.translation, commentary: unit.commentary, footnotes: unit.footnotes,
            scriptureLinks: unit.scriptureLinks, orderIndex: unit.orderIndex
        )
    }

    /// A 2.3 volume of John: a section on 1:1 whose subsection, and the
    /// passage and note under it, start in chapter 2; a passage on 1:20
    /// whose only note is on 2:10; a note on 1:22 after it, under the
    /// chapter alone.
    private static func lateVolume(id: String = "LATE_John", prefix: String = "") -> String {
        #"""
        {"meta":{"schemaVersion":"2.3","id":"\#(id)","type":"commentary","seriesAbbrev":"\#(id)","seriesFull":"\#(prefix)Late Notes","title":"John"},
         "book":"John","bookNumber":43,
         "chapters":[{"chapter":1,
           "sections":[{"title":"\#(prefix)The Word made flesh","sv":43001001,
             "subsections":[{"title":"\#(prefix)The wedding at Cana","sv":43002001,
               "pericopae":[{"title":"\#(prefix)Water into wine","sv":43002001,
                 "verses":[{"sv":43002003,"commentary":{"text":"\#(prefix)They have no wine."}}]}]}]}],
           "pericopae":[{"title":"\#(prefix)Passage on one","sv":43001020,
             "verses":[{"sv":43002010,"commentary":{"text":"\#(prefix)Filed a chapter later."}}]}],
           "verses":[{"sv":43001022,"commentary":{"text":"\#(prefix)A note after the passage."}}]}]}
        """#
    }

    private static let late = LampCommentaryReader.Module(id: "LATE_John", name: "Late Notes", abbreviation: "LATE_John")

    // MARK: Today's units

    /// Every page of the published examples, 2.2 and 2.3, read every way
    /// a caller asks, gives the units today's query gave, field for field.
    @Test(arguments: ["commentary_example.json", "commentary_simple_example.json", "commentary_rich_example.json"])
    func theExamplesGiveTheUnitsTheyGave(_ name: String) throws {
        let fixture = try Fixture()
        let queue = try fixture.database(try Self.schemaExample(name))
        try queue.read { db in
            let moduleID = try #require(try String.fetchOne(db, sql: "SELECT module_id FROM commentary_units LIMIT 1"))
            let module = LampCommentaryReader.Module(id: moduleID, name: "Example", abbreviation: "EX")
            let chapters = try Row.fetchAll(db, sql: "SELECT DISTINCT book, chapter FROM commentary_units WHERE chapter IS NOT NULL")
            #expect(!chapters.isEmpty)
            var compared = 0
            var linked = 0
            for chapter in chapters {
                let book: Int = chapter["book"]
                let number: Int = chapter["chapter"]
                let verses = try Int.fetchAll(db, sql: "SELECT DISTINCT sv FROM commentary_units WHERE book = ? AND chapter = ?", arguments: [book, number])
                for reference in [nil] + verses.map(Optional.some) {
                    for earlier in [false, true] {
                        let frozen = try Self.frozenCommentary(
                            in: db, module: module, bookNumber: book, chapterNumber: number,
                            reference: reference, includingEarlierPassages: earlier
                        )
                        let read = try LampCommentaryReader.page(
                            in: db, module: module, bookNumber: book, chapterNumber: number,
                            reference: reference, includingEarlierPassages: earlier
                        ).units
                        #expect(read.map(Self.asBefore) == frozen, "\(name) \(book) \(number) \(reference ?? 0) \(earlier)")
                        compared += frozen.count
                        linked += frozen.filter { !$0.scriptureLinks.isEmpty }.count
                    }
                }
            }
            #expect(compared > 0)
            // The examples link scripture, so the mapping of links is held too.
            #expect(linked > 0, "\(name) links no scripture")
        }
    }

    /// The library answers by the reader, so what it gave is what it gives.
    @Test func theLibraryGivesThePagesUnits() async throws {
        let fixture = try Fixture()
        let archive = try fixture.archive(try Self.schemaExample("commentary_rich_example.json"))
        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)
        let pages = try await library.commentaryPages(bookNumber: 43, chapterNumber: 1)
        let units = try await library.commentary(bookNumber: 43, chapterNumber: 1)
        #expect(!units.isEmpty)
        #expect(pages.flatMap(\.units) == units)
        // A 2.3 unit's declared id comes with it.
        #expect(units.contains { $0.declaredID != nil })
    }

    // MARK: What stands above a page

    /// A subsection starting a chapter after its section: the later page
    /// holds the subsection and lists the section beside its units, and the
    /// outline above a note there names it. A passage whose only note is a
    /// chapter later is named above that note too.
    @Test func aLaterPageListsTheSectionItStartsUnder() throws {
        let fixture = try Fixture()
        let queue = try fixture.database(Self.lateVolume())
        try queue.read { db in
            let page = try LampCommentaryReader.page(in: db, module: Self.late, bookNumber: 43, chapterNumber: 2)
            #expect(page.units.map(\.title) == ["The wedding at Cana", "Water into wine", nil, nil], "\(page.units.map(\.title))")
            #expect(page.ancestors.map(\.title) == ["The Word made flesh", "Passage on one"], "\(page.ancestors)")
            // Never among the units, or a panel would draw it.
            #expect(Set(page.ancestors.map(\.id)).isDisjoint(with: page.units.map(\.id)))
            let outline = LampCommentaryOutline(page)
            let wine = try #require(page.units.first { $0.commentary == "They have no wine." })
            #expect(outline.sections(above: wine) == ["The Word made flesh", "The wedding at Cana", "Water into wine"])
            let later = try #require(page.units.first { $0.commentary == "Filed a chapter later." })
            #expect(outline.sections(above: later) == ["Passage on one"])

            // With the verse asked for, the subsection and its passage are
            // filtered off the page and stand above it too.
            let verse = try LampCommentaryReader.page(in: db, module: Self.late, bookNumber: 43, chapterNumber: 2, reference: 43002003)
            #expect(verse.units.map(\.commentary) == ["They have no wine."])
            #expect(verse.ancestors.map(\.title) == ["The Word made flesh", "The wedding at Cana", "Water into wine"])
            #expect(LampCommentaryOutline(verse).sections(above: verse.units[0]) == ["The Word made flesh", "The wedding at Cana", "Water into wine"])
        }
    }

    /// A passage whose only child is filed a chapter later has children, so
    /// it is no heading, and the note after it on its own page is not read
    /// as under it. The section whose subsection starts later is none either.
    @Test func aPassageWhoseOnlyChildIsLaterIsNoHeading() throws {
        let fixture = try Fixture()
        let queue = try fixture.database(Self.lateVolume())
        try queue.read { db in
            let page = try LampCommentaryReader.page(in: db, module: Self.late, bookNumber: 43, chapterNumber: 1)
            #expect(page.units.map(\.title) == ["The Word made flesh", "Passage on one", nil], "\(page.units.map(\.title))")
            let passage = try #require(page.units.first { $0.title == "Passage on one" })
            #expect(passage.hasChildren)
            #expect(!LampCommentaryOutline.isHeading(passage))
            #expect(page.units.first?.hasChildren == true)
            let note = try #require(page.units.last)
            #expect(!note.hasChildren)
            #expect(LampCommentaryOutline(page).sections(above: note) == [])
        }
    }

    /// The agent reads pages: a note whose section starts a chapter before
    /// it is served under that section.
    @Test func theAgentServesANoteUnderASectionInAnEarlierChapter() async throws {
        let fixture = try Fixture()
        let archive = try fixture.archive(Data(Self.lateVolume().utf8))
        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)
        let agent = LampAgentLibrary(library: library)
        let wine = try await agent.readCommentary(reference: "John 2:3").units
        #expect(wine.map(\.commentary) == ["They have no wine."])
        #expect(wine.first?.sections == ["The Word made flesh", "The wedding at Cana", "Water into wine"])
        let after = try await agent.readCommentary(reference: "John 1:22").units
        #expect(after.map(\.commentary) == ["A note after the passage."])
        #expect(after.first?.sections == nil, "a passage with a later child was read as a heading")
    }

    // MARK: A database of several modules

    /// The volume's rows as the phone holds them: one database of two
    /// modules, each row's id and parent named `<module>:<id>`, as
    /// `ModuleSyncManager.copyCommentaryUnits` writes them. Each page gives
    /// the volume file's answers, and nothing of the other module.
    @Test func aPhoneShapedDatabaseGivesTheSameAnswers() throws {
        let fixture = try Fixture()
        let volume = try fixture.database(Self.lateVolume())
        let other = try fixture.database(Self.lateVolume(id: "OTHER_John", prefix: "Other "))
        let otherModule = LampCommentaryReader.Module(id: "OTHER_John", name: "Other Notes")

        func shared(prefixed: Bool) throws -> DatabaseQueue {
            let queue = try DatabaseQueue(path: fixture.root.appendingPathComponent("shared-\(prefixed)-\(UUID().uuidString).sqlite").path)
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: "ATTACH DATABASE ? AS volume", arguments: [volume.path])
                try db.execute(sql: "ATTACH DATABASE ? AS other", arguments: [other.path])
                // No key on `id`: with ids as written, both modules hold one.
                try db.execute(sql: "CREATE TABLE commentary_units AS SELECT * FROM volume.commentary_units WHERE 0")
                try db.execute(sql: "CREATE INDEX idx_parent ON commentary_units(parent_id)")
                let columns = try LampModuleText.orderedColumnNames(in: db, table: "commentary_units")
                // Prefixed, the other module is its own compiled volume, as
                // the phone holds two. As written, it is this volume's rows
                // again, retitled: the compiler names a unit for its module,
                // so only a copy gives two modules the same ids, and only
                // then does the module scope have anything to keep apart.
                for (alias, module) in [("volume", Self.late.id), (prefixed ? "other" : "volume", otherModule.id)] {
                    let retitled = !prefixed && module == otherModule.id
                    let source = columns.map { column -> String in
                        switch column {
                        case "module_id": return "'\(module)'"
                        case "id" where prefixed: return "'\(module):' || id"
                        case "parent_id" where prefixed: return "'\(module):' || parent_id"
                        case "title" where retitled: return "'Other ' || title"
                        default: return column
                        }
                    }
                    try db.execute(sql: """
                        INSERT INTO commentary_units (\(columns.joined(separator: ", ")))
                        SELECT \(source.joined(separator: ", ")) FROM \(alias).commentary_units
                        """)
                }
                // The other module's passage on 1:20 loses its note, so a
                // child of the same id in this module must not answer for it.
                try db.execute(sql: """
                    DELETE FROM commentary_units WHERE module_id = ? AND sv = 43002010
                    """, arguments: [otherModule.id])
            }
            return queue
        }

        func stripped(_ id: String?, _ module: String, prefixed: Bool) -> String? {
            guard prefixed, let id else { return id }
            return id.hasPrefix("\(module):") ? String(id.dropFirst(module.count + 1)) : "unprefixed \(id)"
        }
        /// What a page answers, the ids as the volume's file names them.
        func answers(_ page: LampCommentaryPage, module: String, prefixed: Bool) -> [String] {
            let outline = LampCommentaryOutline(page)
            return page.units.map { unit in
                [
                    stripped(unit.unitID, module, prefixed: prefixed) ?? "∅",
                    stripped(unit.parentID, module, prefixed: prefixed) ?? "∅",
                    unit.moduleID, unit.title ?? "∅", unit.commentary ?? "∅", "\(unit.orderIndex)",
                    "children \(unit.hasChildren)", "heading \(LampCommentaryOutline.isHeading(unit))",
                    outline.sections(above: unit).joined(separator: " > "),
                ].joined(separator: " | ")
            } + page.ancestors.map { ancestor in
                [
                    "above", stripped(ancestor.unitID, module, prefixed: prefixed) ?? "∅",
                    stripped(ancestor.parentID, module, prefixed: prefixed) ?? "∅",
                    ancestor.moduleID, ancestor.title ?? "∅", "\(ancestor.level)", "\(ancestor.orderIndex)",
                ].joined(separator: " | ")
            } + outline.rows(of: page.units).map { row in
                "row \(stripped(row.unit.unitID, module, prefixed: prefixed) ?? "∅") \(row.titles)"
            }
        }

        for prefixed in [true, false] {
            let phone = try shared(prefixed: prefixed)
            // As written, the two modules' ids are alike, so only the
            // module scope keeps one's rows from answering for the other's.
            let alike = try phone.read { db in
                try Int.fetchOne(db, sql: """
                    SELECT count(*) FROM commentary_units a JOIN commentary_units b
                    ON a.id = b.id AND a.module_id = ? AND b.module_id = ?
                    """, arguments: [Self.late.id, otherModule.id]) ?? 0
            }
            #expect(prefixed ? alike == 0 : alike > 0, "prefixed \(prefixed): \(alike) ids alike")
            for (chapter, verse) in [(1, 43001022), (2, 43002003)] {
                for reference in [nil, verse] as [Int?] {
                    let expected = try volume.read { db in
                        answers(try LampCommentaryReader.page(in: db, module: Self.late, bookNumber: 43, chapterNumber: chapter, reference: reference), module: Self.late.id, prefixed: false)
                    }
                    let found = try phone.read { db in
                        answers(try LampCommentaryReader.page(in: db, module: Self.late, bookNumber: 43, chapterNumber: chapter, reference: reference), module: Self.late.id, prefixed: prefixed)
                    }
                    #expect(!expected.isEmpty)
                    #expect(found == expected, "prefixed \(prefixed), chapter \(chapter), verse \(reference ?? 0)")
                    #expect(!found.joined().contains("Other"), "the other module crossed in")
                }
            }
            // The other module's passage, its note gone, is a heading of its
            // own, though this module's passage of the same id has a child.
            let otherPage = try phone.read { db in
                try LampCommentaryReader.page(in: db, module: otherModule, bookNumber: 43, chapterNumber: 1)
            }
            let passage = try #require(otherPage.units.first { $0.title == "Other Passage on one" })
            #expect(!passage.hasChildren, "prefixed \(prefixed)")
            #expect(LampCommentaryOutline.isHeading(passage))
            #expect(otherPage.units.allSatisfy { $0.moduleID == otherModule.id && $0.title?.hasPrefix("Other") != false })
        }
    }

    // MARK: A panel's rows

    /// Two sibling sections at one verse, the first holding a passage
    /// there, are listed heading, heading, passage: they stay two rows, not
    /// one trail reading the first as the second's parent. A section over a
    /// subsection over a passage, all title only, folds into the passage's
    /// row.
    @Test func siblingHeadingsStayTwoRowsAndAChainFolds() throws {
        let fixture = try Fixture()
        let queue = try fixture.database(#"""
        {"meta":{"schemaVersion":"2.3","id":"ROWS_John","type":"commentary","seriesAbbrev":"RW","seriesFull":"Row Notes","title":"John"},
         "book":"John","bookNumber":43,
         "chapters":[
           {"chapter":3,
            "sections":[{"title":"Outer","sv":43003001,
              "subsections":[{"title":"Inner","sv":43003001,
                "pericopae":[{"title":"Deepest","sv":43003001,
                  "verses":[{"sv":43003001,"commentary":{"text":"A note at three one."}}]}]}]}]},
           {"chapter":4,
            "sections":[{"title":"First","sv":43004001,
                          "pericopae":[{"title":"Its passage","sv":43004001,
                            "verses":[{"sv":43004001,"commentary":{"text":"A note at four one."}}]}]},
                        {"title":"Second","sv":43004001}]},
           {"chapter":5,
            "pericopae":[{"title":"A passage heading","sv":43005001},
                         {"title":"The next passage","sv":43005002,
                          "verses":[{"sv":43005002,"commentary":{"text":"A note at five two."}}]}]}]}
        """#)
        let module = LampCommentaryReader.Module(id: "ROWS_John", name: "Row Notes")
        try queue.read { db in
            let chain = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 3)
            #expect(chain.units.map { $0.title ?? $0.commentary ?? "∅" } == ["Outer", "Inner", "Deepest", "A note at three one."])
            let chainRows = LampCommentaryOutline(chain).rows(of: chain.units)
            #expect(chainRows.map { $0.unit.title ?? $0.unit.commentary ?? "∅" } == ["Deepest", "A note at three one."])
            #expect(chainRows.map(\.titles) == [["Outer", "Inner"], []])

            let siblings = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 4)
            #expect(siblings.units.map { $0.title ?? $0.commentary ?? "∅" } == ["First", "Second", "Its passage", "A note at four one."])
            let rows = LampCommentaryOutline(siblings).rows(of: siblings.units)
            #expect(rows.map { $0.unit.title ?? $0.unit.commentary ?? "∅" } == ["First", "Second", "Its passage", "A note at four one."])
            #expect(rows.allSatisfy { $0.trail.isEmpty }, "\(rows.map(\.titles))")
            // Second has no children, so it heads what follows it at its
            // level; First contains the passage.
            #expect(siblings.units.map(LampCommentaryOutline.isHeading) == [false, true, false, false])

            // Two title-only passages side by side, neither under the other,
            // as NIC lists most of its adjacent headings: two headings, not
            // one trail (the owner's decision, 2026-11-28).
            let passages = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 5)
            #expect(passages.units.map { $0.title ?? $0.commentary ?? "∅" } == ["A passage heading", "The next passage", "A note at five two."])
            let passageRows = LampCommentaryOutline(passages).rows(of: passages.units)
            #expect(passageRows.map { $0.unit.title ?? $0.unit.commentary ?? "∅" } == ["A passage heading", "The next passage", "A note at five two."])
            #expect(passageRows.allSatisfy { $0.trail.isEmpty }, "\(passageRows.map(\.titles))")
        }
    }

    /// A titled unit whose notes are all it says has text: no heading over
    /// the units after it, and no fold into a trail, where its notes would
    /// be hidden.
    @Test func aUnitWhoseNotesAreItsTextIsNoHeadingAndDoesNotFold() {
        func unit(
            _ id: String, parent: String? = nil, title: String?, footnotes: String? = nil,
            commentary: String? = nil, order: Int, hasChildren: Bool = false
        ) -> LampCommentaryUnit {
            LampCommentaryUnit(
                unitID: id, moduleID: "M", moduleName: "M", bookNumber: 43, chapterNumber: 1,
                startReference: 43001001, endReference: nil, unitType: "pericope", level: 1,
                parentID: parent, title: title, commentary: commentary, footnotes: footnotes,
                orderIndex: order, hasChildren: hasChildren
            )
        }
        // A heading's place: notes and a title, nothing under it, then a note.
        let notes = unit("notes", title: "With notes", footnotes: "The comment is the note.", order: 0)
        let next = unit("next", title: nil, commentary: "A later note.", order: 1)
        #expect(LampCommentaryOutline.hasText(notes))
        #expect(!LampCommentaryOutline.hasProse(notes))
        #expect(!LampCommentaryOutline.isHeading(notes))
        let flat = LampCommentaryOutline(LampCommentaryPage(units: [notes, next]))
        #expect(flat.sections(above: next) == [])

        // A trail's place: notes and a title over a title-only child.
        let over = unit("over", title: "Over", footnotes: "A note on the whole.", order: 0, hasChildren: true)
        let under = unit("under", parent: "over", title: "Under", order: 1, hasChildren: true)
        let note = unit("note", parent: "under", title: nil, commentary: "A note.", order: 2)
        let rows = LampCommentaryOutline(LampCommentaryPage(units: [over, under, note])).rows(of: [over, under, note])
        #expect(rows.map(\.unit.unitID) == ["over", "under", "note"])
        #expect(rows.allSatisfy { $0.trail.isEmpty }, "\(rows.map(\.titles))")
    }

    /// A unit whose notes are all it has is not served as commentary, and is
    /// no heading over the next passage; a container's notes, its whole
    /// source scope, stay behind with it.
    @Test func theAgentLeavesAUnitWhoseNotesAreAllItHas() async throws {
        let fixture = try Fixture()
        let archive = try fixture.archive(Data(#"""
        {"meta":{"schemaVersion":"2.2","id":"NOTED_John","type":"commentary","seriesAbbrev":"NT","seriesFull":"Noted","title":"John"},
         "book":"John","bookNumber":43,
         "footnotes":[{"id":"1","label":"1","content":{"text":"The scope's note."}}],
         "chapters":[{"chapter":1,"pericopae":[
           {"id":"notes","title":"Notes only (1:1)","sv":43001001,"ev":43001001,
            "footnotes":[{"id":"n","content":{"text":"The comment is the note."}}]},
           {"id":"container","title":"A container (1:2–5)","sv":43001002,"ev":43001005,"footnoteIds":["1"],"content":[
             {"type":"commentary","content":{"text":"The passage's exposition."}}
           ]}
         ]}]}
        """#.utf8))
        // The container holding its scope's notes, as one did before core
        // placed each note with the block citing it, and an older module's
        // still may: core now gives it none while a block has text.
        let database = fixture.root.appendingPathComponent("noted.sqlite")
        try ((Data(contentsOf: archive) as NSData).decompressed(using: .zlib) as Data).write(to: database)
        let queue = try DatabaseQueue(path: database.path)
        try await queue.write { db in
            try db.execute(sql: """
                UPDATE commentary_units SET footnotes_json = '[{"id":"1","content":{"text":"The scope''s note."}}]'
                WHERE title = 'A container (1:2–5)'
                """)
            #expect(db.changesCount == 1)
        }
        try queue.close()
        try ((Data(contentsOf: database) as NSData).compressed(using: .zlib) as Data).write(to: archive)
        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)
        let units = try await LampAgentLibrary(library: library).readCommentary(reference: "John 1:1-5").units
        #expect(units.map(\.commentary) == ["The passage's exposition."], "\(units.map(\.title))")
        #expect(units.allSatisfy { $0.footnotes?.contains("The comment is the note.") != true })
        #expect(units.first?.sections == ["A container (1:2–5)"], "a unit whose notes are all it has was read as a heading")
    }

    /// A 2.2 verse with no words of its own carries its chapter's notes, as
    /// the compiler hands them down; served, they came as that verse's
    /// comment, ahead of the exposition (found by Codex).
    @Test func theAgentLeavesAVerseCarryingOnlyItsChaptersNotes() async throws {
        let fixture = try Fixture()
        let archive = try fixture.archive(Data(#"""
        {"meta":{"schemaVersion":"2.2","id":"INHERIT_John","type":"commentary","seriesAbbrev":"IN","seriesFull":"Inherited","title":"John"},
         "book":"John","bookNumber":43,
         "chapters":[{"chapter":1,
           "footnotes":[{"id":"c","content":{"text":"A note on the whole chapter."}}],
           "verses":[{"sv":43001001},{"sv":43001002,"commentary":{"text":"The exposition."}}]}]}
        """#.utf8))
        let library = LampLibrary(rootURL: fixture.root.appendingPathComponent("Library"))
        _ = try await library.install(from: archive)
        // The bare verse holds the chapter's note, so the case is the one meant.
        let read = try await library.commentary(bookNumber: 43, chapterNumber: 1)
        let bare = try #require(read.first { $0.startReference == 43001001 })
        #expect(bare.footnotes?.contains("A note on the whole chapter.") == true, "\(bare.footnotes ?? "none")")
        let units = try await LampAgentLibrary(library: library).readCommentary(reference: "John 1:1-2").units
        #expect(units.map(\.commentary) == ["The exposition."], "\(units.map(\.reference))")
    }

    /// `order_index` numbers one volume, so in a series a heading of one
    /// book is not above a note of another, at the root or above an
    /// ancestor fetched for a page (found by Codex).
    @Test func aHeadingIsReadAboveNotesOfItsOwnBookOnly() {
        func unit(
            _ id: String, book: Int, parent: String? = nil, title: String?, commentary: String? = nil,
            order: Int, hasChildren: Bool = false
        ) -> LampCommentaryUnit {
            LampCommentaryUnit(
                unitID: id, moduleID: "SERIES", moduleName: "Series", bookNumber: book, chapterNumber: 1,
                startReference: book * 1_000_000 + 1_001, endReference: nil, unitType: "pericope", level: 1,
                parentID: parent, title: title, commentary: commentary, orderIndex: order, hasChildren: hasChildren
            )
        }
        let genesisHeading = unit("gen-heading", book: 1, title: "A Genesis heading", order: 1)
        let genesis = LampCommentaryPage(units: [genesisHeading])
        let exodusNote = unit("ex-note", book: 2, title: nil, commentary: "An Exodus note.", order: 2)
        let exodusUnder = unit("ex-under", book: 2, parent: "ex-section", title: nil, commentary: "Under a section.", order: 3)
        let exodus = LampCommentaryPage(units: [exodusNote, exodusUnder], ancestors: [
            LampCommentaryAncestor(unitID: "ex-section", moduleID: "SERIES", bookNumber: 2, parentID: nil, title: "An Exodus section", level: 1, orderIndex: 2),
        ])
        var outline = LampCommentaryOutline(genesis)
        outline.add(exodus)
        #expect(outline.sections(above: exodusNote) == [])
        #expect(outline.sections(above: exodusUnder) == ["An Exodus section"])
        // Within its own book, the heading heads what follows it.
        let genesisNote = unit("gen-note", book: 1, title: nil, commentary: "A Genesis note.", order: 2)
        outline.add(genesisNote)
        #expect(outline.sections(above: genesisNote) == ["A Genesis heading"])
    }

    /// A 2.3 section whose body is an uncaptioned picture has blocks and no
    /// plain text: it does not fold into the trail of a title-only unit
    /// under it, and alone it is no heading over the notes after it (found
    /// by Codex).
    @Test func aSectionThatIsOnlyAPictureNeitherFoldsNorHeads() throws {
        let fixture = try Fixture()
        let picture = #"[{"type":"image","mediaId":"pic"}]"#
        let queue = try fixture.database(#"""
        {"meta":{"schemaVersion":"2.3","id":"PIC_John","type":"commentary","seriesAbbrev":"PC","seriesFull":"Pictured","title":"John"},
         "book":"John","bookNumber":43,
         "media":[{"id":"pic","type":"image","filename":"pic.png","mimeType":"image/png","width":10,"height":10,"alt":"A picture"}],
         "chapters":[
           {"chapter":6,
            "sections":[{"title":"Pictured over","sv":43006001,"blocks":\#(picture),
              "subsections":[{"title":"Under the picture","sv":43006001,
                "pericopae":[{"title":"Its passage","sv":43006001,
                  "verses":[{"sv":43006002,"commentary":{"text":"Six two."}}]}]}]}]},
           {"chapter":7,
            "sections":[{"title":"A picture alone","sv":43007001,"blocks":\#(picture)}],
            "verses":[{"sv":43007002,"commentary":{"text":"Seven two."}}]}]}
        """#)
        let module = LampCommentaryReader.Module(id: "PIC_John", name: "Pictured")
        try queue.read { db in
            let over = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 6)
            let pictured = try #require(over.units.first { $0.title == "Pictured over" })
            // The case meant: blocks, and no words for any reader to show.
            #expect(pictured.hasBlocks)
            #expect(!LampCommentaryOutline.hasProse(pictured) && pictured.footnotes == nil)
            let rows = LampCommentaryOutline(over).rows(of: over.units)
            #expect(rows.map { $0.unit.title ?? $0.unit.commentary ?? "∅" } == ["Pictured over", "Its passage", "Six two."])
            #expect(rows.map(\.titles) == [[], ["Under the picture"], []])

            let alone = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 7)
            #expect(alone.units.map { $0.title ?? $0.commentary ?? "∅" } == ["A picture alone", "Seven two."])
            #expect(!LampCommentaryOutline.isHeading(alone.units[0]))
            #expect(LampCommentaryOutline(alone).sections(above: alone.units[1]) == [])
            // A unit of a 2.2 volume, or a 2.3 one in words, has none.
            #expect(!alone.units[1].hasBlocks)
        }
    }

    /// An empty block list is no body, though the schema allows it and it is
    /// stored: a title-only section with `blocks: []` still folds into its
    /// subsection's trail, and alone it still heads the note after it
    /// (found by Codex).
    @Test func aSectionWithAnEmptyBlockListIsStillTitleOnly() throws {
        let fixture = try Fixture()
        let queue = try fixture.database(#"""
        {"meta":{"schemaVersion":"2.3","id":"EMPTY_John","type":"commentary","seriesAbbrev":"EM","seriesFull":"Empty","title":"John"},
         "book":"John","bookNumber":43,
         "chapters":[
           {"chapter":8,
            "sections":[{"title":"Empty over","sv":43008001,"blocks":[],
              "subsections":[{"title":"Empty under","sv":43008001,
                "pericopae":[{"title":"Its passage","sv":43008001,
                  "verses":[{"sv":43008002,"commentary":{"text":"Eight two."}}]}]}]}]},
           {"chapter":9,
            "sections":[{"title":"An empty leaf","sv":43009001,"blocks":[]}],
            "verses":[{"sv":43009002,"commentary":{"text":"Nine two."}}]}]}
        """#)
        let module = LampCommentaryReader.Module(id: "EMPTY_John", name: "Empty")
        try queue.read { db in
            // The case meant: the empty lists are stored.
            #expect(try String.fetchAll(db, sql: "SELECT blocks_json FROM commentary_units WHERE title IN ('Empty over', 'An empty leaf')") == ["[]", "[]"])
            let over = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 8)
            #expect(!over.units.contains { $0.hasBlocks })
            let rows = LampCommentaryOutline(over).rows(of: over.units)
            #expect(rows.map { $0.unit.title ?? $0.unit.commentary ?? "∅" } == ["Its passage", "Eight two."])
            #expect(rows.map(\.titles) == [["Empty over", "Empty under"], []])

            let leaf = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 9)
            #expect(leaf.units.map { $0.title ?? $0.commentary ?? "∅" } == ["An empty leaf", "Nine two."])
            #expect(LampCommentaryOutline.isHeading(leaf.units[0]))
            #expect(LampCommentaryOutline(leaf).sections(above: leaf.units[1]) == ["An empty leaf"])
        }
    }

    /// A file whose `module_id` is INTEGER, as an archive built elsewhere may
    /// be: the module is matched with the column's affinity in every lookup,
    /// so the children and ancestors the page's rows name are found, as the
    /// page's own rows are (found by Codex).
    @Test func aModuleIDOfIntegerAffinityIsMatchedInEveryLookup() throws {
        let fixture = try Fixture()
        let queue = try DatabaseQueue(path: fixture.root.appendingPathComponent("integer-module.sqlite").path)
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE commentary_units (
                    id TEXT PRIMARY KEY, module_id INTEGER NOT NULL, book INTEGER NOT NULL, chapter INTEGER,
                    sv INTEGER NOT NULL, ev INTEGER, unit_type TEXT NOT NULL, level INTEGER NOT NULL,
                    parent_id TEXT, title TEXT, introduction_json TEXT, translation_json TEXT,
                    commentary_json TEXT, footnotes_json TEXT, order_index INTEGER NOT NULL
                );
                CREATE INDEX idx_parent ON commentary_units(parent_id);
                INSERT INTO commentary_units VALUES
                    ('s', 42, 43, 1, 43001001, NULL, 'section', 1, NULL, 'A section', NULL, NULL, NULL, NULL, 0),
                    ('p', 42, 43, 2, 43002001, NULL, 'pericope', 1, 's', 'A passage', NULL, NULL, NULL, NULL, 1),
                    ('n', 42, 43, 2, 43002002, NULL, 'verse', 1, 'p', NULL, NULL, NULL, '{"text":"A note."}', NULL, 2);
                """)
        }
        try queue.read { db in
            #expect(try String.fetchOne(db, sql: "SELECT typeof(module_id) FROM commentary_units LIMIT 1") == "integer")
            let module = LampCommentaryReader.Module(id: "42", name: "Numbered")
            let page = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 2)
            #expect(page.units.map(\.unitID) == ["p", "n"])
            #expect(page.units.map(\.hasChildren) == [true, false])
            #expect(page.ancestors.map(\.title) == ["A section"])
            #expect(LampCommentaryOutline(page).sections(above: page.units[1]) == ["A section", "A passage"])
        }
    }

    // MARK: Cost

    /// Children are asked for once a page, not once a unit: a file without
    /// an index on `parent_id`, which the importer does not require, gives
    /// the same answers, and its page costs no more than a few times the
    /// indexed one. A correlated `EXISTS` a unit scanned the whole table for
    /// each unit, 3 s for one chapter of NIC (found by Codex).
    @Test func aPageAsksForChildrenOnceWithOrWithoutAnIndex() throws {
        // One chapter of 200 notes, each under a passage of its own, among
        // two chapters more of the same.
        func chapter(_ number: Int) -> String {
            let passages = (1...100).map { verse in
                let sv = 43_000_000 + number * 1_000 + verse
                return #"{"id":"p\#(number)-\#(verse)","title":"Passage \#(number):\#(verse)","sv":\#(sv),"verses":[{"sv":\#(sv),"commentary":{"text":"Note \#(number):\#(verse)."}}]}"#
            }
            return #"{"chapter":\#(number),"pericopae":[\#(passages.joined(separator: ","))]}"#
        }
        let fixture = try Fixture()
        let queue = try fixture.database(#"""
        {"meta":{"schemaVersion":"2.3","id":"MANY_John","type":"commentary","seriesAbbrev":"MN","seriesFull":"Many Notes","title":"John"},
         "book":"John","bookNumber":43,"chapters":[\#((1...3).map(chapter).joined(separator: ","))]}
        """#)
        let module = LampCommentaryReader.Module(id: "MANY_John", name: "Many Notes")
        /// What the page answers, and the SQLite instructions run reading it.
        func read(_ db: Database) throws -> (answers: [String], steps: Int) {
            let counter = StepCounter()
            let context = Unmanaged.passUnretained(counter).toOpaque()
            sqlite3_progress_handler(db.sqliteConnection, 1, { context in
                Unmanaged<StepCounter>.fromOpaque(context!).takeUnretainedValue().steps += 1
                return 0
            }, context)
            defer { sqlite3_progress_handler(db.sqliteConnection, 0, nil, nil) }
            let page = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 2)
            let answers = page.units.map { "\($0.unitID) \($0.hasChildren)" }
            return (answers, counter.steps)
        }
        let indexed = try queue.read(read)
        #expect(indexed.answers.count == 200)
        #expect(indexed.answers.filter { $0.hasSuffix("true") }.count == 100)

        // The phone's layout: one database, an index on `module_id` and one
        // on `parent_id`, no `ANALYZE` statistics, and the page's module
        // 40,000 rows larger than the page. Children are found by
        // `parent_id`'s index, not by visiting the module (found by Codex).
        let shared = try DatabaseQueue(path: fixture.root.appendingPathComponent("shared-many.sqlite").path)
        try shared.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS volume", arguments: [queue.path])
            try db.execute(sql: "CREATE TABLE commentary_units AS SELECT * FROM volume.commentary_units WHERE 0")
            try db.execute(sql: "CREATE INDEX idx_comm_units_module ON commentary_units(module_id)")
            try db.execute(sql: "CREATE INDEX idx_comm_units_parent ON commentary_units(parent_id)")
            try db.execute(sql: "CREATE INDEX idx_comm_units_book_chapter ON commentary_units(book, chapter)")
            try db.execute(sql: "INSERT INTO commentary_units SELECT * FROM volume.commentary_units")
            try db.execute(sql: """
                WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 40000)
                INSERT INTO commentary_units (id, module_id, book, chapter, sv, unit_type, level, order_index, search_text)
                SELECT 'filler-' || i, 'MANY_John', 43, 10 + i / 1000, 43010000 + i, 'verse', 1, 100000 + i, '' FROM n
                """)
            try db.execute(sql: "DETACH DATABASE volume")
        }
        try shared.read { db in
            #expect(try !db.tableExists("sqlite_stat1"))
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_units WHERE module_id = 'MANY_John'") == 40_600)
            let plan = try Row.fetchAll(
                db, sql: "EXPLAIN QUERY PLAN " + LampCommentaryReader.parentsSQL(count: 3, scoped: true),
                arguments: ["a", "b", "c", module.id]
            ).map { $0["detail"] as String }.joined(separator: "; ")
            #expect(plan.contains("idx_comm_units_parent") && !plan.contains("idx_comm_units_module"), "\(plan)")
        }
        let phone = try shared.read(read)
        #expect(phone.answers == indexed.answers)
        // Measured: 12,218 instructions against the volume file's 12,343;
        // read by `module_id`'s index, which visited the module's 40,600
        // rows, 376,418.
        #expect(phone.steps < indexed.steps * 4, "volume \(indexed.steps), shared \(phone.steps)")

        let indexes = try queue.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'commentary_units' AND sql LIKE '%parent_id%'")
        }
        #expect(!indexes.isEmpty)
        try queue.write { db in
            for index in indexes { try db.execute(sql: "DROP INDEX \(index)") }
        }
        let unindexed = try queue.read(read)
        #expect(unindexed.answers == indexed.answers)
        // One scan of the table's 600 rows, not one a unit: measured, about
        // 1.3 times the indexed page's instructions; an EXISTS a unit ran 200
        // scans, at 31 times.
        #expect(unindexed.steps < indexed.steps * 4, "indexed \(indexed.steps), unindexed \(unindexed.steps)")
    }
}

/// SQLite instructions counted by a progress handler.
private final class StepCounter {
    var steps = 0
}
