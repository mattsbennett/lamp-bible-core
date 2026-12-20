import Foundation
import GRDB
import LampModuleKit

/// A commentary's front-matter section as a list or an outline shows it:
/// its place among the book's sections, without its blocks.
///
/// A link and a search hit name a section by its book and `sectionID`, never
/// by the row's `id`, which the phone renames per module on import. So the
/// section above it is named by its `sectionID` too.
///
/// A section id is compared byte for byte, as SQLite and the compiler
/// compare it: composed `é` and `e` with a combining accent are two ids in
/// one book, which Swift's `String` equality takes for one. So `id` is
/// written from the bytes, and two sections are equal only where every
/// field's bytes are.
public struct LampCommentaryFrontMatterSection: Identifiable, Equatable, Sendable {
    /// The module, book and section id, the module's and the section's
    /// bytes percent-escaped, so two ids differing only in their bytes stay
    /// two.
    public var id: String {
        Self.id(moduleID: moduleID, bookNumber: bookNumber, sectionID: sectionID)
    }

    /// The `id` of the section with this module, book and section id, which
    /// a search hit on it is named by too.
    static func id(moduleID: String, bookNumber: Int, sectionID: String) -> String {
        "\(escaped(moduleID)):\(bookNumber):\(escaped(sectionID))"
    }

    public let moduleID: String
    /// The book it is filed under: a series holds each volume's front
    /// matter under that volume's book.
    public let bookNumber: Int
    /// The id the author gave it, unique within its book.
    public let sectionID: String
    /// The `sectionID` of the section it sits under, or nil at the top, and
    /// where the row it names is not in the module.
    public let parentSectionID: String?
    public let title: String
    /// 0 at the top, one more for each section above it.
    public let depth: Int
    /// Its place in the book's reading order, a parent before its children.
    public let orderIndex: Int

    public init(
        moduleID: String, bookNumber: Int, sectionID: String, parentSectionID: String?,
        title: String, depth: Int, orderIndex: Int
    ) {
        self.moduleID = moduleID
        self.bookNumber = bookNumber
        self.sectionID = sectionID
        self.parentSectionID = parentSectionID
        self.title = title
        self.depth = depth
        self.orderIndex = orderIndex
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.moduleID.utf8.elementsEqual(rhs.moduleID.utf8)
            && lhs.bookNumber == rhs.bookNumber
            && lhs.sectionID.utf8.elementsEqual(rhs.sectionID.utf8)
            && sameBytes(lhs.parentSectionID, rhs.parentSectionID)
            && lhs.title.utf8.elementsEqual(rhs.title.utf8)
            && lhs.depth == rhs.depth
            && lhs.orderIndex == rhs.orderIndex
    }

    private static func sameBytes(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (lhs?, rhs?): lhs.utf8.elementsEqual(rhs.utf8)
        default: false
        }
    }

    /// Every byte but an ASCII letter, digit, `-`, `.` or `_` written as
    /// `%XX`, so the result is ASCII and holds no `:`.
    static func escaped(_ text: String) -> String {
        var escaped = ""
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"):
                escaped.unicodeScalars.append(Unicode.Scalar(byte))
            default:
                escaped += String(format: "%%%02X", byte)
            }
        }
        return escaped
    }
}

/// One front-matter section with its blocks, to be drawn as a book section's
/// are.
public struct LampCommentaryFrontMatterPage: Equatable, Sendable {
    public let section: LampCommentaryFrontMatterSection
    /// The section's own blocks, not its children's, read one at a time as
    /// a book section's are, so a block a reader cannot decode is left out
    /// and the rest kept.
    public let blocks: [LampBookContentBlock]
    /// The section's `blocks_json` as stored, read as a page reads a unit's
    /// text (`LampCommentaryUnit.blocksJSON`): what a view keys its drawing
    /// by, as `blocks` is not `Hashable`. nil where the column holds no
    /// text.
    public let blocksJSON: String?

    public init(section: LampCommentaryFrontMatterSection, blocks: [LampBookContentBlock]) {
        self.init(section: section, blocks: blocks, blocksJSON: nil)
    }

    public init(section: LampCommentaryFrontMatterSection, blocks: [LampBookContentBlock], blocksJSON: String?) {
        self.section = section
        self.blocks = blocks
        self.blocksJSON = blocksJSON
    }
}

/// A 2.3 commentary's front matter and media, read from the same databases
/// as its pages: a volume's file, a series file without `module_id`, or a
/// database of several modules, each read scoped to the module asked for.
///
/// A file built before step 4 has no `commentary_front_matter` table and no
/// `commentary_books.media_json` column; a 2.2 volume has the table empty
/// and the column NULL. Each reads as none.
extension LampCommentaryReader {
    /// The columns of `commentary_front_matter` the reads below name.
    private static let frontMatterColumns: Set<String> = [
        "id", "book_number", "section_id", "parent_id", "title", "depth", "order_index", "blocks_json",
    ]

    /// The books `module` holds front matter for, in book order.
    public static func frontMatterBooks(in db: Database, module: Module) throws -> [Int] {
        guard readable(module), let scoped = try frontMatterScope(in: db) else { return [] }
        // The module is the leading column of the section index the
        // compiler and the phone create, so the books are read from it.
        return try Int.fetchAll(db, sql: """
            SELECT DISTINCT book_number FROM commentary_front_matter
            WHERE \(scoped ? "module_id = ? COLLATE BINARY AND" : "")
                  \(isWhole("book_number")) AND book_number BETWEEN 1 AND 66
            ORDER BY book_number
            """, arguments: scoped ? [module.id] : [])
    }

    /// A book's front-matter sections, nested ones included, in their stored
    /// reading order, without their blocks.
    public static func frontMatterSections(
        in db: Database, module: Module, bookNumber: Int
    ) throws -> [LampCommentaryFrontMatterSection] {
        guard readable(module), let scoped = try frontMatterScope(in: db) else { return [] }
        return try frontMatterRows(in: db, module: module, scoped: scoped, bookNumber: bookNumber, sectionID: nil)
            .map { section(from: $0, module: module) }
    }

    /// One front-matter section, by its book and the id its author gave it,
    /// with its blocks; nil where the module holds no such section.
    public static func frontMatterSection(
        in db: Database, module: Module, bookNumber: Int, sectionID: String
    ) throws -> LampCommentaryFrontMatterPage? {
        // No section id holds a NUL, as the compiler refuses one; bound, the
        // id would end at it, and `intro` followed by a NUL opened `intro`.
        guard !sectionID.utf8.contains(0), readable(module),
              let scoped = try frontMatterScope(in: db),
              let row = try frontMatterRows(in: db, module: module, scoped: scoped, bookNumber: bookNumber, sectionID: sectionID).first
        else { return nil }
        return LampCommentaryFrontMatterPage(
            section: section(from: row, module: module),
            // The decoding the book reader and `LampCommentaryStoredBody`
            // give blocks.
            blocks: frontMatterBlocks(row),
            blocksJSON: text(row, "blocks_json")
        )
    }

    /// The media `module` lists, from each volume's `media_json`: one
    /// volume's whole with `bookNumber`, and otherwise every volume's in
    /// book order, each id once. Each entry is decoded on its own, so one a
    /// reader cannot read is left out and the rest kept.
    public static func media(in db: Database, module: Module, bookNumber: Int? = nil) throws -> [LampBookMedia] {
        guard let bookNumber else {
            return try seriesMedia(in: db, module: module) { json in
                try? JSONDecoder().decode(LampBookMedia.self, from: Data(json.utf8))
            }
        }
        guard let scope = try mediaScope(in: db, module: module) else { return [] }
        // A volume's own row: a series holds one a book. Ordered by its
        // book alone, as an imported table may have no `rowid`.
        // Each value read as a page reads a unit's text, one that is not
        // text in UTF-8 as none, by the one helper that does so.
        return try Row.fetchAll(db, sql: """
            SELECT media_json FROM commentary_books
            WHERE \(scope.condition) AND book_number = ?
            ORDER BY book_number
            """, arguments: scope.arguments + [bookNumber])
            .flatMap { LampPortableBookJSON.decodeArray(text($0, "media_json"), as: LampBookMedia.self).items }
    }

    /// Every volume's media in book order, each id once, `decode` reading an
    /// entry's JSON. A series' volumes share one media folder, and the
    /// compiler refuses an id two volumes give differently but keeps one
    /// they give alike in both: the first entry of an id that decodes is
    /// kept, ids compared byte for byte as the compiler compares them. Each
    /// entry's id is read by SQLite before it is decoded, and an entry whose
    /// id is kept is not decoded, so a waveform many volumes share is held
    /// once. A volume whose `media_json` is not a JSON list gives none, as
    /// the book reader's decoding reads it.
    static func seriesMedia(
        in db: Database, module: Module, decode: (String) -> LampBookMedia?
    ) throws -> [LampBookMedia] {
        guard let scope = try mediaScope(in: db, module: module, table: "b.") else { return [] }
        let rows = try Row.fetchCursor(db, sql: """
            SELECT json_extract(e.value, '$.id') AS media_id, e.value AS entry
            FROM commentary_books b, json_each(b.media_json) e
            WHERE \(scope.condition)
              AND (CASE WHEN json_valid(b.media_json) THEN json_type(b.media_json) END) = 'array'
              AND e.type = 'object' AND json_type(e.value, '$.id') = 'text'
            ORDER BY b.book_number, e.key
            """, arguments: scope.arguments)
        var kept = Set<[UInt8]>()
        var media: [LampBookMedia] = []
        while let row = try rows.next() {
            let id: String = row["media_id"]
            guard !kept.contains(Array(id.utf8)), let entry = decode(row["entry"]) else { continue }
            kept.insert(Array(id.utf8))
            media.append(entry)
        }
        return media
    }

    /// What finds `module`'s rows of `commentary_books`, or nil where the
    /// file has no media to read: no table, no `book_number` or `media_json`
    /// column, or a module id holding a NUL. `table` names the table's
    /// alias, with its dot.
    private static func mediaScope(
        in db: Database, module: Module, table: String = ""
    ) throws -> (condition: String, arguments: StatementArguments)? {
        guard readable(module),
              try LampModuleText.tableNames(in: db).contains("commentary_books") else { return nil }
        let columns = try LampModuleText.columnNames(in: db, table: "commentary_books")
        guard columns.isSuperset(of: ["book_number", "media_json"]) else { return nil }
        return columns.contains("module_id")
            ? ("\(table)media_json IS NOT NULL AND \(table)module_id = ?", [module.id])
            : ("\(table)media_json IS NOT NULL", [])
    }

    /// Whether a module id can be bound whole: one holding a NUL would end
    /// there, and `EXR_John` followed by a NUL read `EXR_John`.
    private static func readable(_ module: Module) -> Bool {
        !module.id.utf8.contains(0)
    }

    /// Whether the front-matter table is scoped by `module_id`, or nil where
    /// the file has no table, or one without a column the reads name. A
    /// link into front matter is resolved under the same guard.
    static func frontMatterScope(in db: Database) throws -> Bool? {
        guard try LampModuleText.tableNames(in: db).contains("commentary_front_matter") else { return nil }
        let columns = try LampModuleText.columnNames(in: db, table: "commentary_front_matter")
        guard columns.isSuperset(of: frontMatterColumns) else { return nil }
        return columns.contains("module_id")
    }

    /// A book's rows, or the one with `sectionID`, each with its parent's
    /// `section_id`, in reading order, two rows of one `order_index` by
    /// `section_id`, unique in a book: an imported table may have no
    /// `rowid`. The rows are found by the section index, module first;
    /// the parent by its `id`, filtered by the module with `moduleFilter`,
    /// which no index answers: in a database of several modules, two may
    /// hold rows of one `id`.
    private static func frontMatterRows(
        in db: Database, module: Module, scoped: Bool, bookNumber: Int, sectionID: String?
    ) throws -> [Row] {
        var arguments = StatementArguments()
        var join = "p.id = f.parent_id"
        if scoped {
            join += " AND (p.module_id = ?) IS TRUE"
            arguments += [module.id]
        }
        let found = sectionCondition(alias: "f.", scoped: scoped, moduleID: module.id, bookNumber: bookNumber, sectionID: sectionID)
        arguments += found.arguments
        return try Row.fetchAll(db, sql: """
            SELECT f.book_number, f.section_id, f.title, f.depth, f.order_index,
                   p.section_id AS parent_section_id\(sectionID == nil ? "" : ", f.blocks_json")
            FROM commentary_front_matter f
            LEFT JOIN commentary_front_matter p ON \(join)
            WHERE \(found.sql)
            ORDER BY f.order_index, f.section_id
            """, arguments: arguments)
    }

    /// The one lookup of a book's front matter, or of one section by the id
    /// its author gave it, for this reader and the link resolver alike: the
    /// module and the section id compared by their bytes (`LampExactID`),
    /// whatever collation a file declares on the columns, module first so
    /// the section index answers. Declared `NOCASE`, a file holding `Intro`
    /// and `intro` opened either for a link to one. `alias` names the
    /// table, with its dot.
    static func sectionCondition(
        alias: String, scoped: Bool, moduleID: String, bookNumber: Int, sectionID: String?
    ) -> (sql: String, arguments: StatementArguments) {
        var conditions: [String] = []
        var arguments = StatementArguments()
        if scoped {
            conditions.append("\(alias)module_id = ? COLLATE BINARY")
            arguments += [moduleID]
        }
        conditions.append("\(alias)book_number = ?")
        arguments += [bookNumber]
        if let sectionID {
            conditions.append("\(alias)section_id = ? COLLATE BINARY")
            arguments += [sectionID]
        }
        return (conditions.joined(separator: " AND "), arguments)
    }

    /// A section's blocks as this reader gives them and a link's anchor is
    /// found among them: each that decodes, one at a time, as a book
    /// section's are, of the column read as a page reads a unit's text.
    static func frontMatterBlocks(_ row: Row) -> [LampBookContentBlock] {
        LampPortableBookJSON.decodeArray(text(row, "blocks_json"), as: LampBookContentBlock.self).items
    }

    private static func section(from row: Row, module: Module) -> LampCommentaryFrontMatterSection {
        LampCommentaryFrontMatterSection(
            moduleID: module.id,
            bookNumber: row["book_number"],
            sectionID: row["section_id"],
            parentSectionID: row["parent_section_id"],
            title: row["title"],
            depth: row["depth"],
            orderIndex: row["order_index"]
        )
    }
}
