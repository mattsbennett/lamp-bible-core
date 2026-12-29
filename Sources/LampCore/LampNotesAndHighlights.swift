import Foundation
import GRDB
import LampModuleKit

/// One query across My Notes, editable notes, highlight sets and installed modules.
/// A text search selects notes, a colour selects highlights. Start a fresh cursor
/// when the query changes. Use the same cursor and limit for all participating stores.
public struct LampNotesAndHighlights: Equatable, Sendable {
    public enum Kind: Sendable { case note, highlight }
    public enum Order: Sendable { case canonical, dateChanged }

    public var kind: Kind?
    public var color: String?
    public var text: String
    public var order: Order

    public init(kind: Kind? = nil, color: String? = nil, text: String = "", order: Order = .canonical) {
        self.kind = kind
        self.color = color
        self.text = text
        self.order = order
    }

    private var needle: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var readsNotes: Bool { kind != .highlight && color == nil }
    var readsHighlights: Bool { kind != .note && needle.isEmpty }

    // An installed archive and a personal set can share both an owner and a row ID.
    fileprivate enum Source: Int, Sendable {
        case notes, installedNotes, highlights, installedHighlights
    }

    public struct ID: Hashable, Sendable {
        fileprivate let source: Source
        fileprivate let owner: LampExactID
        fileprivate let row: LampExactID
    }

    public struct Cursor: Equatable, Sendable {
        fileprivate let rank: Int64
        fileprivate let reference: Int
        fileprivate let id: ID

        // This is the SQL keyset order, including BINARY text comparison.
        fileprivate func precedes(_ other: Self) -> Bool {
            (rank, reference, id.source.rawValue, id.owner, id.row) <
                (other.rank, other.reference, other.id.source.rawValue, other.id.owner, other.id.row)
        }
    }

    public struct Item: Identifiable, Sendable {
        fileprivate let cursor: Cursor
        public var id: ID { cursor.id }
        public var kind: Kind {
            switch id.source {
            case .notes, .installedNotes: .note
            case .highlights, .installedHighlights: .highlight
            }
        }
        public var isInstalled: Bool { id.source == .installedNotes || id.source == .installedHighlights }
        public var reference: Int { cursor.reference }
        public let endReference: Int
        public let moduleID: String
        public let moduleName: String
        public let setID: String?
        public let translationID: String?
        public let color: String?
        public let lastModified: Date?
        public fileprivate(set) var excerpt: String
        fileprivate let start: Int
        fileprivate let end: Int
    }

    public struct Page: Sendable {
        public private(set) var items: [Item]
        public let next: Cursor?
        private let limit: Int

        fileprivate init(_ candidates: [Item], limit: Int, more: Bool = false) {
            self.limit = limit
            items = Array(candidates.prefix(limit))
            next = more || candidates.count > limit ? items.last?.cursor : nil
        }

        /// Combine disjoint stores read with the same order and cursor. Resume
        /// every store after the last item kept, including one that contributed none.
        public func merging(_ other: Page) -> Page {
            let sorted = (items + other.items).sorted { $0.cursor.precedes($1.cursor) }
            return Page(sorted, limit: min(limit, other.limit), more: next != nil || other.next != nil)
        }

        /// Marks store character offsets. Resolve only the surviving page, once
        /// per translation. A missing verse leaves the mark navigable.
        public func resolvingHighlights(
            verseTexts: (String, Set<Int>) throws -> [Int: String]
        ) rethrows -> Page {
            var result = self
            let marks = items.indices.filter { items[$0].translationID != nil }
            for (translation, indices) in Dictionary(grouping: marks, by: { LampExactID(items[$0].translationID!) }) {
                let texts = try verseTexts(translation.string, Set(indices.map { items[$0].reference }))
                for index in indices {
                    let item = items[index]
                    guard let text = texts[item.reference] else { continue }
                    let words = LampHighlightSearch.words(text: text, startOffset: item.start, endOffset: item.end)
                    result.items[index].excerpt = String(words.prefix(320))
                }
            }
            return result
        }
    }

    /// Reads a user database (personal_notes), the phone's shared database
    /// (note_entries), or one installed file. Supply the archive's identity
    /// separately because a highlight set's ID need not be its module's ID.
    /// A page holds at most 500 items. Call resolvingHighlights on the merged
    /// page with the app's verse reader.
    public func page(
        in db: Database, installedModule: LampInstalledModule? = nil, after: Cursor? = nil, limit: Int = 50
    ) throws -> Page {
        try Task.checkCancellation()
        let size = min(max(limit, 0), 500)
        var result = Page([], limit: size)
        guard size > 0 else { return result }
        let tables = try LampModuleText.tableNames(in: db)
        if readsNotes, installedModule == nil || installedModule?.kind == .notes,
           tables.contains("personal_notes") || tables.contains("note_entries") {
            result = try notes(db, tables: tables, module: installedModule, after: after, limit: size)
        }
        if readsHighlights, installedModule == nil || installedModule?.kind == .highlights, tables.contains("highlights") {
            let marks = try highlights(db, tables: tables, module: installedModule, after: after, limit: size)
            result = result.merging(marks)
        }
        return result
    }

    /// A title the notes panel made from a note's verses.
    public static func isVerseLabel(_ title: String) -> Bool {
        title == "General Notes" || title.wholeMatch(of: #/vv?\.\d+(-\d+)?/#) != nil
    }

    private static let noteTitle = DatabaseFunction("lampNoteTitle", argumentCount: 1, pure: true) { values in
        guard let title = String.fromDatabaseValue(values[0]), !title.isEmpty, !isVerseLabel(title) else { return nil }
        return title
    }

    private func notes(
        _ db: Database, tables: Set<String>, module: LampInstalledModule?, after: Cursor?, limit: Int
    ) throws -> Page {
        let personal = tables.contains("personal_notes")
        let table = personal ? "personal_notes" : "note_entries"
        let columns = try LampModuleText.columnNames(in: db, table: table)
        let title = columns.contains("title") ? "n.title" : "NULL"
        let refs = columns.contains("verse_refs_json") ? "n.verse_refs_json" :
            (columns.contains("verse_refs") ? "n.verse_refs" : "NULL")
        let changed = columns.contains("last_modified") ? "CAST(n.last_modified * 1000 AS INTEGER)" : "NULL"
        var join = ""
        var name = "n.module_id"
        var filter = "1"
        var arguments = StatementArguments()
        if personal {
            join = "LEFT JOIN editable_modules m ON m.id = n.module_id AND m.kind = 'notes'"
            name = "COALESCE(m.name, ?)"
            filter = "(n.module_id = ? OR (m.id IS NOT NULL AND n.id = n.module_id || ':' || n.verse_id))"
            arguments += [LampPersonalModule.notes.name]
        } else if let module {
            name = "?"
            arguments += [module.name]
        } else if tables.contains("modules") {
            join = "LEFT JOIN modules m ON m.id = n.module_id"
            name = "COALESCE(m.name, n.module_id)"
        }
        let owner = module == nil ? "n.module_id" : "?"
        if let module { arguments += [module.id] }
        db.add(function: Self.noteTitle)
        let prose = "COALESCE(lampNoteTitle(\(title)) || char(10), '') || COALESCE(n.content, '')"
        let excerpt: String
        if needle.isEmpty {
            excerpt = "substr(\(prose), 1, 320)"
        } else {
            let footnotes = columns.contains("footnotes_json") ? "n.footnotes_json" : "NULL"
            db.add(function: Self.noteExcerpt)
            excerpt = "lampNoteExcerpt(\(prose), \(footnotes), ?)"
            arguments += [needle]
        }
        let sql = """
            SELECT n.verse_id AS reference, n.id AS row_key, \(name) AS name, \(owner) AS owner,
                   \(changed) AS changed, \(refs) AS refs, \(excerpt) AS excerpt
            FROM \(table) n \(join) WHERE \(filter) AND n.id IS NOT NULL
            """
        if personal { arguments += [LampPersonalModule.notes.id] }
        return try read(db, source: module == nil ? .notes : .installedNotes, sql: sql,
                        arguments: arguments, after: after, limit: limit)
    }

    // Search offsets and slicing both count Characters in the original prose.
    private static let noteExcerpt = DatabaseFunction("lampNoteExcerpt", argumentCount: 3, pure: true) { values in
        guard let prose = String.fromDatabaseValue(values[0]),
              let text = String.fromDatabaseValue(values[2]) else { return nil }
        let term = LampSearchTerm(text: text, isExact: false)
        func excerpt(in source: String) -> String? {
            guard let match = term.ranges(in: source, wordStartsOnly: false, maximumMatches: 1).first else {
                return nil
            }
            return String(source.dropFirst(max(0, match.lowerBound - 60)).prefix(320))
        }
        if let match = excerpt(in: prose) { return match }
        for note in LampLibrary.verseFootnotes(from: String.fromDatabaseValue(values[1])) {
            if let match = excerpt(in: note.content) { return match }
        }
        return nil
    }

    private func highlights(
        _ db: Database, tables: Set<String>, module: LampInstalledModule?, after: Cursor?, limit: Int
    ) throws -> Page {
        let compact = tables.contains("highlight_meta")
        let table = compact ? "highlight_meta" : "highlight_sets"
        let columns = try LampModuleText.columnNames(in: db, table: table)
        let join = compact ? "CROSS JOIN highlight_meta s" : "JOIN highlight_sets s ON s.id = h.set_id"
        var changed = columns.contains("last_modified") ? "CAST(s.last_modified * 1000 AS INTEGER)" : "NULL"
        var ledger = ""
        // The ledger dates each saved mark in milliseconds. Archives and
        // marks without a ledger entry carry only their set's date in seconds.
        if tables.contains("personal_sync_ledger") {
            let key = ["s.id", "h.ref", "h.sc", "h.ec", "h.style", "COALESCE(h.color, '')"]
                .joined(separator: " || char(31) || ")
            ledger = "LEFT JOIN personal_sync_ledger l ON l.kind = 'highlight' AND l.item_key = \(key)"
            changed = "COALESCE(l.present_since, \(changed))"
        }
        let normalized = """
            COALESCE(NULLIF(upper(trim(trim(h.color, char(9,10,13,32)), '#')), ''), '\(LampHighlightPalette.fallback.hex)')
            """
        var arguments = StatementArguments()
        // A sync can assign the set a publication name between pages. Only
        // the set ID is stable in a personal store.
        let owner = module == nil ? "s.id" : "?"
        let publication = module == nil && columns.contains("module_id") ? "s.module_id" : "NULL"
        if let module { arguments += [module.id] }
        let predicate = color == nil ? "1" : "\(normalized) = ?"
        if let color { arguments += [LampHighlightSearch.normalizedColor(color)] }
        let sql = """
            SELECT h.ref AS reference, printf('%020d', h.id) AS row_key, s.name, \(owner) AS owner,
                   \(publication) AS publication, \(changed) AS changed, s.id AS set_id, s.translation_id,
                   h.sc, h.ec, \(normalized) AS color
            FROM highlights h \(join) \(ledger) WHERE \(predicate)
            """
        return try read(db, source: module == nil ? .highlights : .installedHighlights, sql: sql,
                        arguments: arguments, after: after, limit: limit)
    }

    private func read(
        _ db: Database, source: Source, sql: String, arguments: StatementArguments,
        after: Cursor?, limit: Int
    ) throws -> Page {
        try Task.checkCancellation()
        let note = source == .notes || source == .installedNotes
        let details = note ? """
            excerpt,
            (SELECT max(value) FROM json_each(CASE WHEN json_valid(refs) THEN refs END) WHERE type = 'integer') AS last_ref
            """ : "publication, set_id, translation_id, sc, ec, color"
        // Bitwise complement reverses the entire signed timestamp order.
        let rank = order == .canonical ? "0" : "~COALESCE(changed, -9223372036854775808)"
        let keys = (order == .canonical ? "" : "date_rank, ") +
            "reference, origin, owner COLLATE BINARY, row_key COLLATE BINARY"
        // A NUL cuts a GRDB String short and would put the cursor before the row it just read.
        var predicate = "instr(owner, char(0)) = 0 AND instr(row_key, char(0)) = 0"
        if note, !needle.isEmpty { predicate += " AND excerpt IS NOT NULL" }
        var bindings = arguments
        if let after {
            let date = order == .canonical ? "" : "?, "
            predicate += " AND (\(keys)) > (\(date)?, ?, ?, ?)"
            if order == .dateChanged { bindings += [after.rank] }
            bindings += [after.reference, after.id.source.rawValue, after.id.owner.string, after.id.row.string]
        }
        bindings += [limit + 1]
        let rows = try Row.fetchCursor(db, sql: """
            SELECT reference, owner, name, row_key, changed, \(details),
                   \(source.rawValue) AS origin, \(rank) AS date_rank
            FROM (\(sql))
            WHERE \(predicate) ORDER BY \(keys) LIMIT ?
            """, arguments: bindings)
        var items: [Item] = []
        while let row = try rows.next() {
            try Task.checkCancellation()
            let owner: String = row["owner"]
            let reference: Int = row["reference"]
            let changed: Int64? = row["changed"]
            let id = ID(source: source, owner: LampExactID(owner), row: LampExactID(row["row_key"]))
            let cursor = Cursor(rank: row["date_rank"], reference: reference, id: id)
            items.append(Item(
                cursor: cursor, endReference: note ? max(reference, row["last_ref"] ?? reference) : reference,
                moduleID: note ? owner : row["publication"] ?? owner, moduleName: row["name"] ?? owner,
                setID: note ? nil : row["set_id"],
                translationID: note ? nil : row["translation_id"], color: note ? nil : row["color"],
                lastModified: changed.map { Date(timeIntervalSince1970: Double($0) / 1000) },
                excerpt: note ? row["excerpt"] : "", start: note ? 0 : row["sc"], end: note ? 0 : row["ec"]
            ))
        }
        return Page(items, limit: limit)
    }
}
