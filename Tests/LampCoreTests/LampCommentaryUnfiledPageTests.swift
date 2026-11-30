import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// The page of a book's units filed under no chapter, which a link opens
/// with a nil chapter and the phone reads for the outline above the note,
/// and every page's reading of stored numbers, exactly as the resolver
/// reads them.
struct LampCommentaryUnfiledPageTests {
    /// A folder of databases, removed with it.
    private final class Folder {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-commentary-unfiled-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func queue(_ sql: String, arguments: StatementArguments = []) throws -> DatabaseQueue {
            let queue = try DatabaseQueue(path: root.appendingPathComponent("\(UUID().uuidString).sqlite").path)
            try queue.write { try $0.execute(sql: sql, arguments: arguments) }
            return queue
        }
    }

    private final class Fixture {
        let folder: Folder
        let queue: DatabaseQueue

        /// Book 43 of LOOSE: a section and a verse in chapter 1, a verse in
        /// chapter 2, and under no chapter a section with a verse below it
        /// and a verse below chapter 1's section. Then verses whose chapter
        /// is no whole number, 1.5 (its passage running into chapter 2),
        /// the text '2' and a BLOB, and one whose chapter is the REAL 2.0, a
        /// whole one; and two under no chapter whose end is no whole number,
        /// a text and 21:32.5. Beside them, units under no chapter in
        /// another book and in another module. Rows are inserted out of the
        /// module's order. The chapter column declares no type, so SQLite
        /// keeps 2.0 and '2' as given: an INTEGER column would store both
        /// as 2.
        init() throws {
            folder = try Folder()
            queue = try folder.queue("""
                CREATE TABLE commentary_units (
                    id TEXT PRIMARY KEY, module_id TEXT NOT NULL, book INTEGER NOT NULL, chapter,
                    sv INTEGER NOT NULL, ev INTEGER, unit_type TEXT NOT NULL, level INTEGER NOT NULL,
                    parent_id TEXT, title TEXT, suffix TEXT, introduction_json TEXT, translation_json TEXT,
                    commentary_json TEXT, footnotes_json TEXT, order_index INTEGER NOT NULL, blocks_json TEXT
                );
                INSERT INTO commentary_units VALUES
                    ('below', 'LOOSE', 43, NULL, 43021015, 43021017, 'verse', 2, 'top', NULL, NULL, NULL, NULL, '{"text":"Feed my sheep."}', NULL, 4, NULL),
                    ('c1s', 'LOOSE', 43, 1, 43001001, 43001018, 'section', 1, NULL, 'The Word', NULL, NULL, NULL, NULL, NULL, 0, NULL),
                    ('top', 'LOOSE', 43, NULL, 43021001, 43021025, 'section', 1, NULL, 'Epilogue', NULL, NULL, NULL, NULL, NULL, 3, NULL),
                    ('textend', 'LOOSE', 43, NULL, 43021030, 'the end', 'verse', 1, NULL, NULL, NULL, NULL, NULL, '{"text":"A text end."}', NULL, 10, NULL),
                    ('c2v', 'LOOSE', 43, 2, 43002001, NULL, 'verse', 1, NULL, NULL, NULL, NULL, NULL, '{"text":"Cana."}', NULL, 5, NULL),
                    ('stray', 'LOOSE', 43, NULL, 43001005, NULL, 'verse', 2, 'c1s', NULL, NULL, NULL, NULL, '{"text":"The light shines."}', NULL, 2, NULL),
                    ('c1v', 'LOOSE', 43, 1, 43001002, NULL, 'verse', 2, 'c1s', NULL, NULL, NULL, NULL, '{"text":"In the beginning."}', NULL, 1, NULL),
                    ('texty', 'LOOSE', 43, '2', 43002007, NULL, 'verse', 1, NULL, NULL, NULL, NULL, NULL, '{"text":"A text chapter."}', NULL, 8, NULL),
                    ('half', 'LOOSE', 43, 1.5, 43001010, 43002003, 'verse', 1, NULL, NULL, NULL, NULL, NULL, '{"text":"Half a chapter."}', NULL, 6, NULL),
                    ('halfend', 'LOOSE', 43, NULL, 43021031, 43021032.5, 'verse', 1, NULL, NULL, NULL, NULL, NULL, '{"text":"Half a verse."}', NULL, 11, NULL),
                    ('blobby', 'LOOSE', 43, x'02', 43002009, NULL, 'verse', 1, NULL, NULL, NULL, NULL, NULL, '{"text":"A BLOB chapter."}', NULL, 9, NULL),
                    ('whole', 'LOOSE', 43, 2.0, 43002005, NULL, 'verse', 1, NULL, NULL, NULL, NULL, NULL, '{"text":"A whole REAL chapter."}', NULL, 7, NULL),
                    ('acts', 'LOOSE', 44, NULL, 44001001, NULL, 'verse', 1, NULL, NULL, NULL, NULL, NULL, '{"text":"Another book."}', NULL, 0, NULL),
                    ('other', 'OTHER', 43, NULL, 43021015, 43021017, 'verse', 1, NULL, NULL, NULL, NULL, NULL, '{"text":"Another module."}', NULL, 0, NULL);
                """)
        }
    }

    private static let module = LampCommentaryReader.Module(id: "LOOSE", name: "Loose Notes")

    /// A nil chapter gives the book's units filed under no whole chapter,
    /// in the module's order, and the units above them the page lacks; the
    /// outline names each one's sections. `includingEarlierPassages`
    /// changes nothing, and `reference` narrows as on a chapter's page. An
    /// end that is no whole number is none, and a passage ending there
    /// covers its first verse alone.
    @Test func aNilChapterReadsTheUnitsFiledUnderNone() throws {
        let fixture = try Fixture()
        try fixture.queue.read { db in
            // The cases meant: each number stored as given.
            #expect(try String.fetchAll(db, sql: """
                SELECT typeof(chapter) || typeof(ev) FROM commentary_units
                WHERE id IN ('half', 'texty', 'blobby', 'whole', 'textend', 'halfend') ORDER BY order_index
                """) == ["realinteger", "realnull", "textnull", "blobnull", "nulltext", "nullreal"])
            let page = try LampCommentaryReader.page(in: db, module: Self.module, bookNumber: 43, chapterNumber: nil)
            #expect(page.units.map(\.unitID) == ["stray", "top", "below", "half", "texty", "blobby", "textend", "halfend"])
            #expect(page.units.allSatisfy { $0.chapterNumber == nil && $0.moduleID == "LOOSE" })
            #expect(page.ancestors.map(\.unitID) == ["c1s"])
            #expect(page.units.map(\.hasChildren) == [false, true, false, false, false, false, false, false])
            #expect(page.units.suffix(2).map(\.endReference) == [nil, nil])
            #expect(page.units.first { $0.unitID == "half" }?.endReference == 43002003)

            let outline = LampCommentaryOutline(page)
            let below = try #require(page.units.first { $0.unitID == "below" })
            #expect(outline.sections(above: below) == ["Epilogue"])
            let stray = try #require(page.units.first { $0.unitID == "stray" })
            #expect(outline.sections(above: stray) == ["The Word"])

            let earlier = try LampCommentaryReader.page(
                in: db, module: Self.module, bookNumber: 43, chapterNumber: nil, includingEarlierPassages: true
            )
            #expect(earlier == page)
            let verse = try LampCommentaryReader.page(in: db, module: Self.module, bookNumber: 43, chapterNumber: nil, reference: 43021016)
            #expect(verse.units.map(\.unitID) == ["top", "below"])
            // Compared as stored, the text end ran past every verse.
            let last = try LampCommentaryReader.page(in: db, module: Self.module, bookNumber: 43, chapterNumber: nil, reference: 43021031)
            #expect(last.units.map(\.unitID) == ["halfend"])
        }
    }

    /// A chapter's page reads as it did, without the units filed under no
    /// whole chapter, a passage from chapter 1.5 running into it among
    /// them, and with a unit whose chapter is a whole REAL.
    @Test func aChapterPageLeavesOutTheUnitsFiledUnderNone() throws {
        let fixture = try Fixture()
        try fixture.queue.read { db in
            let first = try LampCommentaryReader.page(in: db, module: Self.module, bookNumber: 43, chapterNumber: 1)
            #expect(first.units.map(\.unitID) == ["c1s", "c1v"])
            #expect(first.ancestors.isEmpty)
            for earlier in [false, true] {
                let second = try LampCommentaryReader.page(
                    in: db, module: Self.module, bookNumber: 43, chapterNumber: 2, includingEarlierPassages: earlier
                )
                #expect(second.units.map(\.unitID) == ["c2v", "whole"], "\(earlier)")
                #expect(second.units.map(\.chapterNumber) == [2, 2], "\(earlier)")
            }
        }
    }

    /// A link to a unit resolves to the chapter the page holding it is read
    /// by: none for a unit filed under no chapter, or under 1.5 or a text,
    /// and 2 for one filed under 2.0. That page holds the unit and the
    /// other does not, so the phone can show its note under its sections.
    @Test(arguments: [
        (43021015, 43021017, "below", nil, ["Epilogue"]),
        (43001010, 43002003, "half", nil, []),
        (43002007, nil, "texty", nil, []),
        (43002009, nil, "blobby", nil, []),
        (43002005, nil, "whole", 2, []),
    ] as [(Int, Int?, String, Int?, [String])])
    func aLinkToAUnitOpensOnItsPage(
        reference: Int, endReference: Int?, id: String, chapter: Int?, sections: [String]
    ) throws {
        let fixture = try Fixture()
        try fixture.queue.read { db in
            let link = LampApplicationLink.commentaryPassage(
                moduleID: "LOOSE", reference: reference, endReference: endReference, suffix: nil, unit: nil, anchor: nil
            )
            guard case let .unit(row, block: nil) = try LampCommentaryReader.resolve(link, in: db) else {
                Issue.record("the link opens no unit")
                return
            }
            #expect(LampExactID(row.id) == LampExactID(id))
            #expect(row.bookNumber == 43 && row.chapterNumber == chapter)
            func holds(_ chapterNumber: Int?) throws -> LampCommentaryUnit? {
                try LampCommentaryReader.page(
                    in: db, module: Self.module, bookNumber: row.bookNumber, chapterNumber: chapterNumber
                ).units.first { LampExactID($0.unitID) == LampExactID(row.id) }
            }
            let page = try LampCommentaryReader.page(
                in: db, module: Self.module, bookNumber: row.bookNumber, chapterNumber: row.chapterNumber
            )
            let unit = try #require(try holds(row.chapterNumber))
            #expect(unit.chapterNumber == chapter)
            #expect(LampCommentaryOutline(page).sections(above: unit) == sections)
            if row.chapterNumber != nil {
                #expect(try holds(nil) == nil)
            }
        }
    }

    /// A file whose chapter column is TEXT stores every chapter as text,
    /// which the resolver reads as none: its units are on the page of no
    /// chapter, and on no numbered one.
    @Test func aFileWhoseChaptersAreTextHasOnlyThePageOfNone() throws {
        let folder = try Folder()
        let queue = try folder.queue("""
            CREATE TABLE commentary_units (
                id TEXT PRIMARY KEY, module_id TEXT NOT NULL, book INTEGER NOT NULL, chapter TEXT,
                sv INTEGER NOT NULL, ev INTEGER, unit_type TEXT NOT NULL, level INTEGER NOT NULL,
                parent_id TEXT, title TEXT, introduction_json TEXT, translation_json TEXT,
                commentary_json TEXT, footnotes_json TEXT, order_index INTEGER NOT NULL
            );
            INSERT INTO commentary_units VALUES
                ('two', 'TEXT', 43, 2, 43002001, NULL, 'verse', 1, NULL, NULL, NULL, NULL, '{"text":"Filed under 2."}', NULL, 0),
                ('none', 'TEXT', 43, NULL, 43002002, NULL, 'verse', 1, NULL, NULL, NULL, NULL, '{"text":"Filed under none."}', NULL, 1);
            """)
        let module = LampCommentaryReader.Module(id: "TEXT", name: "Text Chapters")
        try queue.read { db in
            #expect(try String.fetchOne(db, sql: "SELECT typeof(chapter) FROM commentary_units WHERE id = 'two'") == "text")
            for earlier in [false, true] {
                #expect(try LampCommentaryReader.page(
                    in: db, module: module, bookNumber: 43, chapterNumber: 2, includingEarlierPassages: earlier
                ).units.isEmpty, "\(earlier)")
            }
            let page = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: nil)
            #expect(page.units.map(\.unitID) == ["two", "none"])
            let link = LampApplicationLink.commentaryPassage(
                moduleID: "TEXT", reference: 43002001, endReference: nil, suffix: nil, unit: nil, anchor: nil
            )
            guard case let .unit(row, block: nil) = try LampCommentaryReader.resolve(link, in: db) else {
                Issue.record("the link opens no unit")
                return
            }
            #expect(LampExactID(row.id) == LampExactID("two") && row.chapterNumber == nil)
        }
    }

    /// How a number is stored in a fuzzed column.
    private enum Stored: String, CaseIterable {
        case integer, wholeReal, fractionalReal, text, blob

        func value(_ number: Int) -> DatabaseValueConvertible {
            switch self {
            case .integer: return number
            case .wholeReal: return Double(number)
            case .fractionalReal: return Double(number) + 0.5
            case .text: return String(number)
            case .blob: return Data([0xFF, 0xFE])
            }
        }
    }

    /// Every numeric column a page reads of a unit, and of an ancestor.
    private static let unitColumns = ["book", "chapter", "sv", "ev", "level", "order_index"]
    private static let ancestorColumns = ["book", "level", "order_index"]

    /// Book 43 of FUZZ, in a file whose numeric columns declare no type, so
    /// each value is kept as stored. In chapter 3, a verse for each numeric
    /// column and each way of storing a number, that column alone stored so
    /// (`<column>-<kind>`); an `ev` stored so runs into chapter 4. In
    /// chapter 2, a section for each column an ancestor is read by and
    /// each way (`anc-<column>-<kind>`), each above a plain verse in
    /// chapter 3. Every row declares its id, so a link opens it whatever
    /// its end, which a link by passage alone cannot.
    private static func fuzzed(in folder: Folder) throws -> DatabaseQueue {
        var sql = """
            CREATE TABLE commentary_units (
                id TEXT PRIMARY KEY, module_id TEXT NOT NULL, book, chapter, sv, ev, unit_type TEXT NOT NULL, level,
                parent_id TEXT, title TEXT, suffix TEXT, declared_id TEXT, introduction_json TEXT, translation_json TEXT,
                commentary_json TEXT, footnotes_json TEXT, order_index, blocks_json TEXT
            );
            """
        var arguments: [DatabaseValueConvertible?] = []
        func insert(_ id: String, _ values: [String: DatabaseValueConvertible?]) {
            let names = ["id", "module_id", "book", "chapter", "sv", "ev", "unit_type", "level", "parent_id", "title",
                         "declared_id", "commentary_json", "order_index"]
            let given: [String: DatabaseValueConvertible?] = [
                "id": id, "module_id": "FUZZ", "unit_type": "verse", "declared_id": id,
                "commentary_json": #"{"text":"A note."}"#,
            ].merging(values) { $1 }
            sql += "INSERT INTO commentary_units (\(names.joined(separator: ", "))) VALUES (\(names.map { _ in "?" }.joined(separator: ", ")));\n"
            arguments += names.map { given[$0] ?? nil }
        }
        var index = 0
        for column in unitColumns {
            for kind in Stored.allCases {
                let sv = 43_003_001 + index
                var values: [String: DatabaseValueConvertible?] = [
                    "book": 43, "chapter": 3, "sv": sv, "ev": nil, "level": 2, "order_index": index,
                ]
                let plain: Int = column == "ev" ? 43_004_001 + index : (values[column] ?? nil) as? Int ?? 0
                values[column] = kind.value(plain)
                insert("\(column)-\(kind.rawValue)", values)
                index += 1
            }
        }
        for column in ancestorColumns {
            for kind in Stored.allCases {
                let ancestor = "anc-\(column)-\(kind.rawValue)"
                var values: [String: DatabaseValueConvertible?] = [
                    "book": 43, "chapter": 2, "sv": 43_002_001 + index, "level": 1, "order_index": 100 + index,
                    "unit_type": "section", "title": ancestor,
                ]
                values[column] = kind.value((values[column] ?? nil) as? Int ?? 0)
                insert(ancestor, values)
                insert("kid-\(column)-\(kind.rawValue)", [
                    "book": 43, "chapter": 3, "sv": 43_003_101 + index, "level": 2, "order_index": 200 + index,
                    "parent_id": ancestor,
                ])
                index += 1
            }
        }
        return try folder.queue(sql, arguments: StatementArguments(arguments))
    }

    /// Every page of a file whose every numeric column holds, in some row,
    /// an integer, a whole REAL, a fractional REAL, text and a BLOB reads
    /// without stopping, and every unit on a page is one the resolver opens
    /// with that book, chapter and passage: on that chapter's page, or for
    /// a page with earlier passages, an earlier chapter's.
    @Test func everyStoredNumberIsReadAsTheResolverReadsIt() throws {
        let folder = try Folder()
        let queue = try Self.fuzzed(in: folder)
        let module = LampCommentaryReader.Module(id: "FUZZ", name: "Fuzzed")
        try queue.read { db in
            #expect(try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM commentary_units WHERE typeof(chapter) = 'real' AND chapter = 3
                """) == 1)
            for chapter in [nil, 2, 3, 4] as [Int?] {
                for earlier in [false, true] {
                    for reference in [nil, 43_003_010, 43_004_020] as [Int?] {
                        let page = try LampCommentaryReader.page(
                            in: db, module: module, bookNumber: 43, chapterNumber: chapter,
                            reference: reference, includingEarlierPassages: earlier
                        )
                        for unit in page.units {
                            let context = "\(unit.unitID) on \(chapter.map(String.init) ?? "none") \(earlier) \(reference ?? 0)"
                            let link = LampApplicationLink.commentaryPassage(
                                moduleID: "FUZZ", reference: unit.startReference, endReference: unit.endReference,
                                suffix: nil, unit: unit.declaredID, anchor: nil
                            )
                            guard case let .unit(row, _) = try LampCommentaryReader.resolve(link, in: db) else {
                                Issue.record("\(context): the link opens no unit")
                                continue
                            }
                            #expect(LampExactID(row.id) == LampExactID(unit.unitID), "\(context)")
                            #expect(row.bookNumber == unit.bookNumber && row.chapterNumber == unit.chapterNumber, "\(context)")
                            #expect(row.startReference == unit.startReference && row.endReference == unit.endReference, "\(context)")
                            if let chapter, earlier {
                                #expect(row.chapterNumber.map { $0 <= chapter } == true, "\(context)")
                            } else {
                                #expect(row.chapterNumber == chapter, "\(context)")
                            }
                        }
                    }
                }
            }

            func ids(_ chapter: Int?, earlier: Bool = false) throws -> Set<String> {
                Set(try LampCommentaryReader.page(
                    in: db, module: module, bookNumber: 43, chapterNumber: chapter, includingEarlierPassages: earlier
                ).units.map(\.unitID))
            }
            let whole: [Stored] = [.integer, .wholeReal]
            #expect(try ids(nil) == ["chapter-fractionalReal", "chapter-text", "chapter-blob"])
            let third = Set(Self.unitColumns.flatMap { column in
                (column == "ev" ? Stored.allCases : whole).map { "\(column)-\($0.rawValue)" }
            }).union(Self.ancestorColumns.flatMap { column in Stored.allCases.map { "kid-\(column)-\($0.rawValue)" } })
            #expect(try ids(3) == third)
            #expect(try ids(4, earlier: true) == ["ev-integer", "ev-wholeReal"])
            let ancestors = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 3).ancestors
            #expect(Set(ancestors.map(\.unitID)) == Set(Self.ancestorColumns.flatMap { column in
                whole.map { "anc-\(column)-\($0.rawValue)" }
            }))
        }
    }
}
