import Foundation
import GRDB
import LampModuleKit

/// A chapter of one commentary as a reader lists it: its units, and the units
/// above them that the chapter does not hold.
///
/// A 2.3 unit is filed under its own verse's chapter and keeps its parent by
/// `parent_id`, so a subsection starting a chapter after its section is on
/// that later chapter's page while its section is not. An outline above a
/// note there needs the section, and drawing it would put a heading on a page
/// it does not start on, so it comes back beside the units, never among them.
public struct LampCommentaryPage: Equatable, Sendable {
    /// The units filed in the chapter, in the order a reader lists them.
    public let units: [LampCommentaryUnit]
    /// Every unit that a page unit's `parent_id` chain reaches and the page
    /// does not hold, in the module's order.
    public let ancestors: [LampCommentaryAncestor]

    public init(units: [LampCommentaryUnit], ancestors: [LampCommentaryAncestor] = []) {
        self.units = units
        self.ancestors = ancestors
    }
}

/// A unit above a page, read only for its place in the outline.
public struct LampCommentaryAncestor: Identifiable, Equatable, Sendable {
    public var id: String { "\(moduleID):\(unitID)" }

    public let unitID: String
    public let moduleID: String
    /// The book it is filed under: `orderIndex` numbers one volume, so a
    /// series' units are ordered against each other only within a book.
    public let bookNumber: Int
    public let parentID: String?
    public let title: String?
    public let level: Int
    public let orderIndex: Int

    public init(
        unitID: String, moduleID: String, bookNumber: Int, parentID: String?, title: String?, level: Int, orderIndex: Int
    ) {
        self.unitID = unitID
        self.moduleID = moduleID
        self.bookNumber = bookNumber
        self.parentID = parentID
        self.title = title
        self.level = level
        self.orderIndex = orderIndex
    }
}

/// Reads a commentary's chapters from a module database, whichever app holds
/// it and however: a volume's own file, a series file without `module_id`, or
/// a database holding several modules (the Mac's bundled one, the phone's
/// shared one), where every read is scoped to the module asked for, as
/// `LampModuleSearch.commentary(in:)` is.
public enum LampCommentaryReader {
    /// The module a page is read for, as its units name it.
    public struct Module: Hashable, Sendable {
        public let id: String
        public let name: String
        public let abbreviation: String?

        public init(id: String, name: String, abbreviation: String? = nil) {
            self.id = id
            self.name = name
            self.abbreviation = abbreviation
        }
    }

    /// Ancestors and children are asked for this many ids at a time, under
    /// SQLite's limit on a statement's arguments.
    static let batch = 500

    /// A stored text column as words, or nil where it holds none, or a
    /// value that is not text in UTF-8: an imported archive can hold a
    /// BLOB there, and read as `String?` it stopped the app. Read as none,
    /// the unit is drawn by what else it holds (found by Codex). The page
    /// and the link resolver read a row's text by it.
    static func text(_ row: Row, _ column: String) -> String? {
        String.fromDatabaseValue(row[column] as DatabaseValue)
    }

    /// A stored number as a whole number, or nil for one that is not: a
    /// fractional REAL, one out of range, text, a BLOB or NULL. Exact, not
    /// GRDB's `Int`, which truncates a REAL and stops the app on text: 2.0
    /// is 2, and 43002025.5 is no verse. The page and the link resolver
    /// read a chapter by it, so a link's row is on the page it names.
    static func wholeNumber(_ row: Row, _ column: String) -> Int? {
        switch (row[column] as DatabaseValue).storage {
        case .int64(let value): return Int(exactly: value)
        case .double(let value): return Int(exactly: value)
        default: return nil
        }
    }

    /// True in SQL where `column` holds a number `wholeNumber` reads, so a
    /// statement filters and compares by the values the page reads. SQLite's
    /// `CAST` of a REAL beyond an integer's range gives the nearest, which
    /// the REAL is not equal to, so it is no whole number here as it is to
    /// `Int(exactly:)`.
    static func isWhole(_ column: String) -> String {
        "(typeof(\(column)) = 'integer' OR (typeof(\(column)) = 'real' AND \(column) = CAST(\(column) AS INTEGER)))"
    }

    /// `column` where it holds a whole number, and NULL where `wholeNumber`
    /// reads none: SQLite orders text and BLOBs above every number, so a
    /// text end compared as stored ran a passage to the end of the book.
    static func whole(_ column: String) -> String {
        "CASE WHEN \(isWhole(column)) THEN \(column) END"
    }

    /// The rows whose chapter `wholeNumber` reads as none, NULL among them:
    /// a page with no chapter holds them, as a link to one opens there.
    static let unfiledChapter = "NOT \(isWhole("u.chapter"))"

    /// The units of `module` filed in a chapter, and the units above them it
    /// lacks.
    ///
    /// A unit is stored under the chapter its passage starts in. With
    /// `includingEarlierPassages`, the units of a passage that starts in an
    /// earlier chapter and runs into this one are read too, as Mark 8:34–9:1
    /// is for Mark 9. With `reference`, only the units covering that verse,
    /// and each chapter's introduction (level 0). A nil `chapterNumber` reads
    /// the book's units filed under no whole chapter, as a link may open one
    /// (`LinkedRow`), and ignores `includingEarlierPassages`.
    ///
    /// Every stored number is read exactly (`wholeNumber`), as the resolver
    /// reads it. A row whose book, `sv`, level or `order_index` is no whole
    /// number is passed over, as the resolver gives a row without a whole
    /// book no place; an `ev` that is not whole is none, and the passage
    /// ends where it starts.
    public static func page(
        in db: Database,
        module: Module,
        bookNumber: Int,
        chapterNumber: Int?,
        reference: Int? = nil,
        includingEarlierPassages: Bool = false
    ) throws -> LampCommentaryPage {
        let tables = try LampModuleText.tableNames(in: db)
        guard tables.contains("commentary_units") else { return LampCommentaryPage(units: []) }
        let columns = try LampModuleText.columnNames(in: db, table: "commentary_units")
        let scoped = columns.contains("module_id")
        let hasParent = columns.contains("parent_id")

        let end = "COALESCE(\(whole("u.ev")), u.sv)"
        var condition = "u.book = ? AND \(unfiledChapter)"
        var arguments: StatementArguments = [bookNumber]
        if let chapterNumber {
            // Only a whole chapter is on a numbered page, a whole REAL among
            // them, as SQLite compares 2.0 = 2 as numbers. A file whose
            // chapter column is TEXT stores every chapter as text, which the
            // resolver reads as none, so it has only the page of no chapter:
            // every volume Lamp compiles declares the column INTEGER.
            condition = "u.book = ? AND \(isWhole("u.chapter")) AND u.chapter = ?"
            arguments += [chapterNumber]
            if includingEarlierPassages {
                condition = """
                    u.book = ? AND \(isWhole("u.chapter")) AND (u.chapter = ? OR (u.chapter < ? AND \(end) >= ?))
                    """
                arguments += [chapterNumber, bookNumber * 1_000_000 + chapterNumber * 1_000]
            }
        }
        if scoped {
            condition = "u.module_id = ? AND " + condition
            var moduleFirst: StatementArguments = [module.id]
            moduleFirst += arguments
            arguments = moduleFirst
        }
        if let reference {
            condition += " AND ((u.sv <= ? AND \(end) >= ?) OR u.level = 0)"
            arguments += [reference, reference]
        }
        func optional(_ name: String) -> String {
            columns.contains(name) ? "u.\(name)" : "NULL AS \(name)"
        }
        let rows = try Row.fetchAll(db, sql: """
            SELECT u.id, u.book, u.chapter, u.sv, u.ev, u.unit_type, u.level, \(optional("parent_id")), u.title,
                   u.introduction_json, u.translation_json, u.commentary_json,
                   u.footnotes_json, u.order_index, \(optional("suffix")), \(optional("declared_id")),
                   \(optional("blocks_json"))
            FROM commentary_units u
            WHERE \(condition)
            ORDER BY u.order_index, u.sv, u.level
            """, arguments: arguments)
        let placed = rows.compactMap { row -> (row: Row, book: Int, start: Int, level: Int, order: Int)? in
            guard let book = wholeNumber(row, "book"), let start = wholeNumber(row, "sv"),
                  let level = wholeNumber(row, "level"), let order = wholeNumber(row, "order_index")
            else { return nil }
            return (row, book, start, level, order)
        }
        let parents = hasParent
            ? try parents(among: placed.map { $0.row["id"] as String }, in: db, module: module, scoped: scoped)
            : []

        let units = placed.map { place in
            let row = place.row
            let introductionJSON = text(row, "introduction_json")
            let translationJSON = text(row, "translation_json")
            let commentaryJSON = text(row, "commentary_json")
            let footnotesJSON = text(row, "footnotes_json")
            // The unit reads its scripture links from these columns when
            // asked (`LampCommentaryUnit.scriptureLinks`).
            return LampCommentaryUnit(
                unitID: row["id"],
                moduleID: module.id,
                moduleName: module.name,
                seriesAbbreviation: module.abbreviation,
                bookNumber: place.book,
                chapterNumber: wholeNumber(row, "chapter"),
                startReference: place.start,
                endReference: wholeNumber(row, "ev"),
                unitType: row["unit_type"],
                level: place.level,
                parentID: row["parent_id"],
                title: row["title"],
                introduction: LampModuleText.plainText(fromJSONString: introductionJSON, decodingEncodedSpans: true),
                translation: LampModuleText.plainText(fromJSONString: translationJSON, decodingEncodedSpans: true),
                commentary: LampModuleText.plainText(fromJSONString: commentaryJSON, decodingEncodedSpans: true),
                footnotes: LampModuleText.plainText(fromJSONString: footnotesJSON, decodingEncodedSpans: true),
                orderIndex: place.order,
                hasChildren: parents.contains(LampExactID(row["id"])),
                suffix: row["suffix"],
                declaredID: row["declared_id"],
                introductionJSON: introductionJSON,
                translationJSON: translationJSON,
                commentaryJSON: commentaryJSON,
                footnotesJSON: footnotesJSON,
                blocksJSON: text(row, "blocks_json")
            )
        }
        let ancestors = hasParent
            ? try ancestors(of: units, in: db, module: module, scoped: scoped)
            : []
        return LampCommentaryPage(units: units, ancestors: ancestors)
    }

    /// Which of `ids` anything in the whole module sits under, not only in
    /// this chapter: judged by the chapter's rows, a passage whose only child
    /// is filed a chapter later read as a heading over unrelated notes (found
    /// by Codex). Asked for the page at once: an `EXISTS` a row scanned the
    /// whole table for each unit of a file without an index on `parent_id`,
    /// which the importer does not require, 3 s for one chapter of NIC
    /// (found by Codex). Recorded edge: such a file still scans the table
    /// once a batch, about 681,000 instructions for a 151-unit page of NIC
    /// (measured by Codex). Every volume core compiles has the index, and so
    /// does the phone's shared database, so only an archive built elsewhere
    /// without it is slow, and slow is all it is.
    private static func parents(
        among ids: [String], in db: Database, module: Module, scoped: Bool
    ) throws -> Set<LampExactID> {
        var found = Set<LampExactID>()
        let ids = Set(ids.map(LampExactID.init)).sorted().map(\.string)
        for start in stride(from: 0, to: ids.count, by: batch) {
            let chunk = Array(ids[start..<min(start + batch, ids.count)])
            var arguments = StatementArguments(chunk)
            if scoped { arguments += [module.id] }
            found.formUnion(try String.fetchAll(
                db, sql: parentsSQL(count: chunk.count, scoped: scoped), arguments: arguments
            ).map(LampExactID.init))
        }
        return found
    }

    /// Which of `count` ids are parents, the module given last where
    /// `scoped`. The module filters the rows `parent_id`'s index finds and is
    /// never itself the index read: on the phone's shared database, with an
    /// index on each and no `ANALYZE`, SQLite took `module_id`'s and visited
    /// every row of the module, 361,000 instructions for a 200-unit page
    /// (found by Codex).
    static func parentsSQL(count: Int, scoped: Bool) -> String {
        let module = scoped ? " AND \(moduleFilter)" : ""
        return """
            SELECT DISTINCT parent_id FROM commentary_units
            WHERE parent_id IN (\(Array(repeating: "?", count: count).joined(separator: ", ")))\(module)
            """
    }

    /// The module, matched as the page query matches it but by an expression
    /// no index answers, so it steers no plan. `+module_id` did that too, but
    /// dropped the column's affinity: in a file whose `module_id` is
    /// INTEGER, a stored 42 stopped matching the bound "42", and children and
    /// ancestors the page's own rows name were not found (found by Codex).
    static let moduleFilter = "(module_id = ?) IS TRUE"

    /// The units a page's `parent_id` chains reach that the page lacks,
    /// asked for a generation at a time. A chain that loops, or names a unit
    /// the module does not hold, ends there. Ids are told apart by their
    /// bytes (`LampExactID`), as SQLite finds them.
    private static func ancestors(
        of units: [LampCommentaryUnit], in db: Database, module: Module, scoped: Bool
    ) throws -> [LampCommentaryAncestor] {
        var known = Set(units.map { LampExactID($0.unitID) })
        var wanted = Set(units.compactMap(\.parentID).map(LampExactID.init)).subtracting(known)
        var found: [LampCommentaryAncestor] = []
        while !wanted.isEmpty {
            known.formUnion(wanted)
            var generation: [LampCommentaryAncestor] = []
            let ids = wanted.sorted().map(\.string)
            for start in stride(from: 0, to: ids.count, by: batch) {
                let chunk = Array(ids[start..<min(start + batch, ids.count)])
                var arguments = StatementArguments(chunk)
                var condition = "id IN (\(chunk.map { _ in "?" }.joined(separator: ", ")))"
                // As for parents: found by `id`, filtered by module.
                if scoped {
                    condition += " AND \(moduleFilter)"
                    arguments += [module.id]
                }
                generation += try Row.fetchAll(db, sql: """
                    SELECT id, book, parent_id, title, level, order_index
                    FROM commentary_units
                    WHERE \(condition)
                    """, arguments: arguments).compactMap { row in
                    // Read as the page's units are: one whose book, level or
                    // order is no whole number is passed over, and its
                    // chain ends there.
                    guard let book = wholeNumber(row, "book"), let level = wholeNumber(row, "level"),
                          let order = wholeNumber(row, "order_index")
                    else { return nil }
                    return LampCommentaryAncestor(
                        unitID: row["id"], moduleID: module.id, bookNumber: book, parentID: row["parent_id"],
                        title: row["title"], level: level, orderIndex: order
                    )
                }
            }
            found += generation
            wanted = Set(generation.compactMap(\.parentID).map(LampExactID.init)).subtracting(known)
        }
        return found.sorted { ($0.orderIndex, LampExactID($0.unitID)) < ($1.orderIndex, LampExactID($1.unitID)) }
    }
}
