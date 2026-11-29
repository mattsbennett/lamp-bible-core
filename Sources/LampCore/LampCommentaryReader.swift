import Foundation
import GRDB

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

    /// The units of `module` filed in a chapter, and the units above them it
    /// lacks.
    ///
    /// A unit is stored under the chapter its passage starts in. With
    /// `includingEarlierPassages`, the units of a passage that starts in an
    /// earlier chapter and runs into this one are read too, as Mark 8:34–9:1
    /// is for Mark 9. With `reference`, only the units covering that verse,
    /// and each chapter's introduction (level 0).
    public static func page(
        in db: Database,
        module: Module,
        bookNumber: Int,
        chapterNumber: Int,
        reference: Int? = nil,
        includingEarlierPassages: Bool = false
    ) throws -> LampCommentaryPage {
        let tables = try LampModuleText.tableNames(in: db)
        guard tables.contains("commentary_units") else { return LampCommentaryPage(units: []) }
        let columns = try LampModuleText.columnNames(in: db, table: "commentary_units")
        let scoped = columns.contains("module_id")
        let hasParent = columns.contains("parent_id")

        var condition = "u.book = ? AND u.chapter = ?"
        var arguments: StatementArguments = [bookNumber, chapterNumber]
        if includingEarlierPassages {
            condition = "u.book = ? AND (u.chapter = ? OR (u.chapter < ? AND COALESCE(u.ev, u.sv) >= ?))"
            arguments += [chapterNumber, bookNumber * 1_000_000 + chapterNumber * 1_000]
        }
        if scoped {
            condition = "u.module_id = ? AND " + condition
            var moduleFirst: StatementArguments = [module.id]
            moduleFirst += arguments
            arguments = moduleFirst
        }
        if let reference {
            condition += " AND ((u.sv <= ? AND COALESCE(u.ev, u.sv) >= ?) OR u.level = 0)"
            arguments += [reference, reference]
        }
        func optional(_ name: String) -> String {
            columns.contains(name) ? "u.\(name)" : "NULL AS \(name)"
        }
        // A body of blocks is a list holding one: the schema allows
        // `blocks: []`, which is stored, and counted as set it took a titled
        // unit with no body out of the outline (found by Codex). Text that is
        // not JSON counts as set, so nothing stored is hidden.
        let hasBlocks = columns.contains("blocks_json")
            ? "CASE WHEN u.blocks_json IS NULL THEN 0 WHEN json_valid(u.blocks_json) THEN json_array_length(u.blocks_json) > 0 ELSE 1 END"
            : "0"
        let rows = try Row.fetchAll(db, sql: """
            SELECT u.id, u.book, u.chapter, u.sv, u.ev, u.unit_type, u.level, \(optional("parent_id")), u.title,
                   u.introduction_json, u.translation_json, u.commentary_json,
                   u.footnotes_json, u.order_index, \(optional("suffix")), \(optional("declared_id")),
                   \(hasBlocks) AS has_blocks
            FROM commentary_units u
            WHERE \(condition)
            ORDER BY u.order_index, u.sv, u.level
            """, arguments: arguments)
        let parents = hasParent
            ? try parents(among: rows.map { $0["id"] as String }, in: db, module: module, scoped: scoped)
            : []

        let units = rows.map { row in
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
                orderIndex: row["order_index"],
                hasChildren: parents.contains(row["id"]),
                suffix: row["suffix"],
                declaredID: row["declared_id"],
                hasBlocks: row["has_blocks"]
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
    ) throws -> Set<String> {
        var found = Set<String>()
        let ids = Array(Set(ids)).sorted()
        for start in stride(from: 0, to: ids.count, by: batch) {
            let chunk = Array(ids[start..<min(start + batch, ids.count)])
            var arguments = StatementArguments(chunk)
            if scoped { arguments += [module.id] }
            found.formUnion(try String.fetchAll(
                db, sql: parentsSQL(count: chunk.count, scoped: scoped), arguments: arguments
            ))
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
    /// the module does not hold, ends there.
    private static func ancestors(
        of units: [LampCommentaryUnit], in db: Database, module: Module, scoped: Bool
    ) throws -> [LampCommentaryAncestor] {
        var known = Set(units.map(\.unitID))
        var wanted = Set(units.compactMap(\.parentID)).subtracting(known)
        var found: [LampCommentaryAncestor] = []
        while !wanted.isEmpty {
            known.formUnion(wanted)
            var generation: [LampCommentaryAncestor] = []
            let ids = wanted.sorted()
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
                    """, arguments: arguments).map { row in
                    LampCommentaryAncestor(
                        unitID: row["id"], moduleID: module.id, bookNumber: row["book"], parentID: row["parent_id"],
                        title: row["title"], level: row["level"], orderIndex: row["order_index"]
                    )
                }
            }
            found += generation
            wanted = Set(generation.compactMap(\.parentID)).subtracting(known)
        }
        return found.sorted { ($0.orderIndex, $0.unitID) < ($1.orderIndex, $1.unitID) }
    }
}
