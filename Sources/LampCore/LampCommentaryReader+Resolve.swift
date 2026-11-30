import Foundation
import GRDB
import LampModuleKit

extension LampCommentaryReader {
    /// A stored row a commentary link opens: a unit, or a section of a
    /// volume's front matter. Two rows are one where their ids are the same
    /// bytes (`LampExactID`): two sections whose ids differ only in their
    /// Unicode form are two rows.
    public struct LinkedRow: Hashable, Sendable {
        /// The row's stored id: a unit's is the `unitID` its page gives it.
        public let id: String
        /// The Bible book the row is filed under.
        public let bookNumber: Int
        /// The chapter a unit is filed under, whose page lists it; nil for
        /// front matter, and for a unit filed under none.
        public let chapterNumber: Int?
        /// The id its author gave a front-matter section, by which its book
        /// and this id open it with `frontMatterSection`; nil for a unit.
        public let sectionID: String?
        /// A unit's passage, its `sv` and `ev`, by which a reader opens it;
        /// nil for front matter, for a unit without an end, and for a value
        /// that is not a whole number. Not part of the row's equality: the
        /// row's id names them.
        public let startReference: Int?
        public let endReference: Int?

        public init(
            id: String, bookNumber: Int, chapterNumber: Int?, sectionID: String? = nil,
            startReference: Int? = nil, endReference: Int? = nil
        ) {
            self.id = id
            self.bookNumber = bookNumber
            self.chapterNumber = chapterNumber
            self.sectionID = sectionID
            self.startReference = startReference
            self.endReference = endReference
        }

        public static func == (lhs: LinkedRow, rhs: LinkedRow) -> Bool {
            LampExactID(lhs.id) == LampExactID(rhs.id)
                && lhs.bookNumber == rhs.bookNumber && lhs.chapterNumber == rhs.chapterNumber
                && LampExactID.same(lhs.sectionID, rhs.sectionID)
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(LampExactID(id))
            hasher.combine(bookNumber)
            hasher.combine(chapterNumber)
            hasher.combine(sectionID.map(LampExactID.init))
        }
    }

    /// The block a link's anchor names: the row holding it, which is the row
    /// the link opens or one below it, and where it is among the blocks a
    /// reader draws of that row (`LampCommentaryStoredBody`).
    public struct LinkedBlock: Hashable, Sendable {
        public let row: LinkedRow
        public let anchor: LampBlockAnchor

        public init(row: LinkedRow, anchor: LampBlockAnchor) {
            self.row = row
            self.anchor = anchor
        }
    }

    /// Where a commentary link opens.
    public enum LinkDestination: Hashable, Sendable {
        /// A unit, and the block its anchor names where one was found.
        case unit(LinkedRow, block: LinkedBlock?)
        /// A front-matter section, and the block its anchor names where one
        /// was found.
        case frontMatter(LinkedRow, block: LinkedBlock?)
        /// No unit the link names: its passage, which is what a reader
        /// opened for every commentary link before units were named.
        case passage(reference: Int, endReference: Int?)
    }

    /// The row a commentary link opens, and the block its anchor names: the
    /// one answer both apps follow.
    ///
    /// - With `unit`, the unit at the link's `sv` that declares that id, and
    ///   at its `ev` where one is given; of several, the first in the
    ///   module's order.
    /// - Without, the unit whose passage is exactly the link's: its `sv`,
    ///   its end, which is `sv` where none is given, and its suffix. A verse
    ///   note comes before a pericope before a section, and a chapter's
    ///   introduction after every other.
    /// - Where none matches, the passage.
    /// - A front-matter link opens the section of that id in that book's
    ///   volume. Nil where the module holds none: no passage stands in for
    ///   front matter.
    /// - An anchor is the block of that id in the row found, or else in the
    ///   rows below it, in the module's order. A row below may be filed
    ///   under another chapter, so the block carries its own row. Only a
    ///   block a reader draws is found: of a unit, one of the blocks
    ///   `LampCommentaryStoredBody.parts` gives the row, which are none
    ///   where the row's text stands in for blocks that draw nothing; of a
    ///   front-matter section, one of the blocks the front-matter reader
    ///   gives it. The rows below are read one at a time, until one holds
    ///   the block.
    ///
    /// Every id is compared by its bytes (`LampExactID`), in SQL by
    /// `COLLATE BINARY`, whatever collation a file declares on its column.
    /// Every read is scoped to the link's module where the file holds
    /// `module_id`, so a database of several modules answers for the one
    /// named alone. Nil for a link that is no commentary place, and for one
    /// whose module, unit, suffix or section holds a NUL, which SQLite would
    /// bind as the id before it; an anchor is never bound, so it may hold
    /// one.
    public static func resolve(_ link: LampApplicationLink, in db: Database) throws -> LinkDestination? {
        switch link {
        case let .commentaryPassage(moduleID, reference, endReference, suffix, unit, anchor):
            // A link built in code has passed no reading of a URL or target.
            guard ![moduleID, unit, suffix].contains(where: LampApplicationLink.holdsNUL) else { return nil }
            let passage = LinkDestination.passage(reference: reference, endReference: endReference)
            guard let found = try linkedUnit(
                in: db, moduleID: moduleID, reference: reference, endReference: endReference,
                suffix: suffix, declaredID: unit
            ) else { return passage }
            return .unit(found.row, block: try anchor.flatMap {
                try block($0, from: found, in: db, table: .units, moduleID: moduleID)
            })
        case let .commentaryFrontMatter(moduleID, book, sectionID, anchor):
            guard ![moduleID, sectionID].contains(where: LampApplicationLink.holdsNUL),
                  let found = try linkedFrontMatter(in: db, moduleID: moduleID, book: book, sectionID: sectionID)
            else { return nil }
            return .frontMatter(found.row, block: try anchor.flatMap {
                try block($0, from: found, in: db, table: .frontMatter, moduleID: moduleID)
            })
        default:
            return nil
        }
    }

    /// A row found, with what a reader draws it from.
    private struct Found {
        let row: LinkedRow
        let body: Body
    }

    /// What a reader draws a row from, read when an anchor is looked for.
    private struct Body {
        let row: Row
        let table: Table

        /// The blocks a reader draws of the row, chosen as it chooses them:
        /// a unit's by `LampCommentaryStoredBody.parts`, whose text stands
        /// in for blocks that draw nothing; a front-matter section's as the
        /// front-matter reader gives them, every block that decodes, since
        /// it has no text to stand in. Each column is read as the page reads
        /// it, a value that is not text in UTF-8 as none.
        var drawnBlocks: [LampBookContentBlock] {
            guard table == .units else { return LampCommentaryReader.frontMatterBlocks(row) }
            func text(_ column: String) -> String? { LampCommentaryReader.text(row, column) }
            for part in LampCommentaryStoredBody.parts(
                unitType: text("unit_type") ?? "", blocksJSON: text("blocks_json"),
                introductionJSON: text("introduction_json"), translationJSON: text("translation_json"),
                commentaryJSON: text("commentary_json")
            ) {
                if case let .blocks(blocks) = part { return blocks }
            }
            return []
        }
    }

    /// The two tables a link lands in, by the columns they share in
    /// meaning.
    private enum Table {
        case units, frontMatter

        var name: String { self == .units ? "commentary_units" : "commentary_front_matter" }
        var book: String { self == .units ? "book" : "book_number" }

        /// The columns a body is read from, each as the file holds it.
        func bodyColumns(_ columns: Set<String>) -> String {
            let names = self == .units
                ? ["unit_type", "introduction_json", "translation_json", "commentary_json", "blocks_json"]
                : ["blocks_json"]
            return names.map { columns.contains($0) ? $0 : "NULL AS \($0)" }.joined(separator: ", ")
        }
    }

    /// The module, matched by its bytes and by an expression no index
    /// answers, as a page's ancestors match it.
    private static let binaryModuleFilter = "(module_id = ? COLLATE BINARY) IS TRUE"

    /// A row whose id holds no NUL character, and a Bible book a page can
    /// be read by. GRDB reads a stored id only up to its first NUL, so one
    /// holding a NUL would be read as another row's id, and no link can
    /// name it, links refusing a NUL in a key; a row with no book names no
    /// page. Such a row is passed over wherever the resolver reads one. The
    /// NUL is looked for as a character, not a byte: every id of a UTF-16
    /// database holds zero bytes.
    private static func addressable(book: String) -> String {
        "instr(id, char(0)) = 0 AND \(book) IS NOT NULL"
    }

    /// A row's id, or nil for one no link can name: not text in UTF-8.
    /// Recorded edge: SQLite keeps a BLOB id and a TEXT id of the same
    /// bytes as two keys, and read as text here they are one id; only an
    /// archive built outside Lamp holds a BLOB id.
    private static func storedID(of row: Row) -> String? {
        String.fromDatabaseValue(row["id"] as DatabaseValue)
    }

    /// A row's book, chapter and passage, or nil for a row whose book is
    /// not a whole number, which names no page. A chapter or verse that is
    /// not one is none. Every statement below selects `book`, `chapter`,
    /// `sv` and `ev`, front matter's last three NULL.
    private static func place(of row: Row) -> (book: Int, chapter: Int?, start: Int?, end: Int?)? {
        // Exact, not GRDB's `Int.fromDatabaseValue`, which truncates a REAL:
        // 43002025.5 is no verse, and is nil here, not 43002025.
        func number(_ column: String) -> Int? {
            switch (row[column] as DatabaseValue).storage {
            case .int64(let value): return Int(exactly: value)
            case .double(let value): return Int(exactly: value)
            default: return nil
            }
        }
        guard let book = number("book") else { return nil }
        return (book, number("chapter"), number("sv"), number("ev"))
    }

    private static func linkedUnit(
        in db: Database, moduleID: String, reference: Int, endReference: Int?, suffix: String?, declaredID: String?
    ) throws -> Found? {
        guard try LampModuleText.tableNames(in: db).contains("commentary_units") else { return nil }
        let columns = try LampModuleText.columnNames(in: db, table: "commentary_units")
        var conditions = ["sv = ?"]
        var arguments: StatementArguments = [reference]
        let order: String
        if let declaredID {
            guard columns.contains("declared_id") else { return nil }
            conditions.append("declared_id = ? COLLATE BINARY")
            arguments += [declaredID]
            if let endReference {
                conditions.append("COALESCE(ev, sv) = ?")
                arguments += [endReference]
            }
            order = "order_index"
        } else {
            conditions.append("COALESCE(ev, sv) = ?")
            arguments += [endReference ?? reference]
            // A file without the column holds no suffix, so a link naming
            // one matches nothing there.
            if columns.contains("suffix") {
                conditions.append("COALESCE(suffix, '') = ? COLLATE BINARY")
                arguments += [suffix ?? ""]
            } else if suffix != nil {
                return nil
            }
            order = """
                level = 0,
                CASE unit_type WHEN 'verse' THEN 0 WHEN 'pericope' THEN 1 WHEN 'section' THEN 2 ELSE 3 END,
                order_index
                """
        }
        // Filtered by module, never found by it, so the passage's index is
        // the one read.
        if columns.contains("module_id") {
            conditions.append(binaryModuleFilter)
            arguments += [moduleID]
        }
        conditions.append(addressable(book: "book"))
        guard let row = try Row.fetchOne(db, sql: """
            SELECT id, book, chapter, sv, ev, \(Table.units.bodyColumns(columns)) FROM commentary_units
            WHERE \(conditions.joined(separator: " AND "))
            ORDER BY \(order)
            LIMIT 1
            """, arguments: arguments), let id = storedID(of: row), let place = place(of: row) else { return nil }
        return Found(
            row: LinkedRow(
                id: id, bookNumber: place.book, chapterNumber: place.chapter,
                startReference: place.start, endReference: place.end
            ),
            body: Body(row: row, table: .units)
        )
    }

    /// The section, read under the guard the front-matter reader reads by
    /// (`frontMatterScope`), a file whose table lacks a column those reads
    /// name holding no front matter a link can open, and found by the one
    /// lookup that reader opens a section by (`sectionCondition`).
    private static func linkedFrontMatter(in db: Database, moduleID: String, book: Int, sectionID: String) throws -> Found? {
        guard let scoped = try frontMatterScope(in: db) else { return nil }
        let found = sectionCondition(alias: "", scoped: scoped, moduleID: moduleID, bookNumber: book, sectionID: sectionID)
        guard let row = try Row.fetchOne(db, sql: """
            SELECT id, book_number AS book, NULL AS chapter, NULL AS sv, NULL AS ev, section_id, blocks_json
            FROM commentary_front_matter
            WHERE \(found.sql) AND \(addressable(book: "book_number"))
            ORDER BY order_index
            LIMIT 1
            """, arguments: found.arguments), let id = storedID(of: row), let place = place(of: row) else { return nil }
        return Found(
            row: LinkedRow(id: id, bookNumber: place.book, chapterNumber: nil, sectionID: LampCommentaryReader.text(row, "section_id")),
            body: Body(row: row, table: .frontMatter)
        )
    }

    /// The block `anchor` names in `found`, or else in the rows below it,
    /// in the module's order: a row below is read only once every row
    /// before it has been found not to hold the block.
    private static func block(
        _ anchor: String, from found: Found, in db: Database, table: Table, moduleID: String
    ) throws -> LinkedBlock? {
        if let place = LampBlockAnchor.find(anchor, in: found.body.drawnBlocks) {
            return LinkedBlock(row: found.row, anchor: place)
        }
        let columns = try LampModuleText.columnNames(in: db, table: table.name)
        let scoped = columns.contains("module_id")
        let module = scoped ? " AND \(binaryModuleFilter)" : ""
        let bodySQL = """
            SELECT \(table.bodyColumns(columns)) FROM \(table.name)
            WHERE id = ? COLLATE BINARY\(module)
            LIMIT 1
            """
        for below in try rows(below: found.row.id, in: db, table: table, columns: columns, moduleID: moduleID) {
            var arguments: StatementArguments = [below.id]
            if scoped { arguments += [moduleID] }
            guard let row = try Row.fetchOne(db, sql: bodySQL, arguments: arguments) else { continue }
            if let place = LampBlockAnchor.find(anchor, in: Body(row: row, table: table).drawnBlocks) {
                return LinkedBlock(row: below, anchor: place)
            }
        }
        return nil
    }

    /// Every row under `id` by `parent_id`, at any depth, in the module's
    /// order, without its body. A chain that loops ends where it does. Each
    /// id is kept by its bytes, so `UNION` tells apart two siblings whose
    /// ids differ only in case in a file that declares its `id` `NOCASE`.
    /// A row whose id holds a NUL, or that has no book, is passed over
    /// (`addressable`); the rows under it are still read.
    private static func rows(
        below id: String, in db: Database, table: Table, columns: Set<String>, moduleID: String
    ) throws -> [LinkedRow] {
        guard columns.contains("parent_id"), columns.contains("blocks_json") else { return [] }
        let scoped = columns.contains("module_id")
        // Found by `parent_id`, filtered by module, as a page's ancestors
        // are.
        let module = scoped ? " AND \(binaryModuleFilter)" : ""
        var arguments: StatementArguments = [id]
        if scoped { arguments += [moduleID, moduleID] }
        let units = table == .units
        return try Row.fetchAll(db, sql: """
            WITH RECURSIVE below(id, book, chapter, sv, ev, section, order_index) AS (
                SELECT id COLLATE BINARY, \(table.book), \(units ? "chapter, sv, ev" : "NULL, NULL, NULL"),
                       \(units ? "NULL" : "section_id"), order_index
                FROM \(table.name)
                WHERE parent_id = ? COLLATE BINARY\(module)
                UNION
                SELECT child.id COLLATE BINARY, child.\(table.book),
                       \(units ? "child.chapter, child.sv, child.ev" : "NULL, NULL, NULL"),
                       \(units ? "NULL" : "child.section_id"), child.order_index
                FROM \(table.name) child JOIN below ON child.parent_id = below.id COLLATE BINARY
                WHERE 1\(module)
            )
            SELECT id, book, chapter, sv, ev, section FROM below
            WHERE \(addressable(book: "book"))
            ORDER BY order_index, id
            """, arguments: arguments).compactMap { row in
            guard let id = storedID(of: row), let place = place(of: row) else { return nil }
            return LinkedRow(
                id: id, bookNumber: place.book, chapterNumber: place.chapter,
                sectionID: LampCommentaryReader.text(row, "section"),
                startReference: place.start, endReference: place.end
            )
        }
    }
}
