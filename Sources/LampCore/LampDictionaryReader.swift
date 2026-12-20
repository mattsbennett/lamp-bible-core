import Foundation
import GRDB
import LampModuleKit

/// An article's place in print, without reading its body.
public struct LampDictionaryArticleSummary: Identifiable, Equatable, Sendable {
    public struct ID: Hashable, Sendable {
        public let moduleID: LampExactID
        public let key: LampExactID
    }

    public var id: ID { ID(moduleID: LampExactID(moduleID), key: LampExactID(key)) }
    public let moduleID: String
    public let key: String
    public let title: String
    public let division: String?
    public let orderIndex: Int

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.orderIndex == rhs.orderIndex
            && lhs.division.map(LampExactID.init) == rhs.division.map(LampExactID.init)
    }

    fileprivate init(_ row: Row) {
        moduleID = row["module_id"]
        key = row["key"]
        title = row["title"]
        division = row["division"]
        orderIndex = row["order_index"]
    }
}

public struct LampDictionaryArticle: Sendable {
    public let summary: LampDictionaryArticleSummary
    public let blocks: [LampBookContentBlock]
    public let blocksJSON: String?
    public let media: [LampBookMedia]
}

/// Reads a dictionary in its own file or in a database shared by several modules.
public enum LampDictionaryReader {
    public struct Module: Sendable {
        public let id: String
        public let name: String
        public let isHeadword: Bool

        public init(id: String, name: String, isHeadword: Bool) {
            self.id = id
            self.name = name
            self.isHeadword = isHeadword
        }

        func accepts(_ key: String) -> Bool {
            !isHeadword || LampStrongsKey.typedKey(key) == nil
        }
    }

    static let metadataBytes = 16 * 1024
    static let jsonBytes = 4 * 1024 * 1024

    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= metadataBytes && !id.utf8.contains(0)
    }

    // GRDB reads a string up to its first NUL. A key or division cut short
    // would open another entry or put the next page back before this row.
    // Byte limits use the file's encoding. Compiled files use UTF-8.
    // Conversion from a hand-made UTF-16 file still uses bounded memory.
    static func text(_ column: String, bytes: Int = metadataBytes) -> String {
        "(typeof(\(column)) = 'text' AND octet_length(\(column)) <= \(bytes) AND instr(\(column), char(0)) = 0)"
    }

    static let address = """
        module_id COLLATE BINARY = ? AND \(text("module_id"))
        AND \(text("key")) AND octet_length(key) > 0
        """
    private static let summaryColumns = "module_id, key, title, division, order_index"
    private static let summaryFilter = """
        \(text("title")) AND (division IS NULL OR \(text("division"))) AND typeof(order_index) = 'integer'
        """

    static let articleFilter = "\(summaryFilter) AND \(text("blocks_json", bytes: jsonBytes))"

    private static let articleColumns = ["module_id", "key", "title", "division", "order_index", "blocks_json"]

    static func hasArticles(in db: Database) throws -> Bool {
        let columns = try LampModuleText.columnNames(in: db, table: "dictionary_articles")
        return columns.isSuperset(of: articleColumns)
    }

    // The index holds the stored spelling. Only a miss needs the ASCII
    // case fold, with a stable choice where several spellings match.
    static func storedKey(
        in db: Database, module: Module, key: String, table: String
    ) throws -> String? {
        for collation in ["BINARY", "NOCASE"] {
            if let storedKey = try String.fetchOne(db, sql: """
                SELECT key FROM \(table)
                WHERE \(address) AND key COLLATE \(collation) = ?
                ORDER BY key COLLATE BINARY LIMIT 1
                """, arguments: [module.id, key]) {
                return storedKey
            }
        }
        return nil
    }

    // A damaged list leaves the article readable. Ask SQLite for the
    // stored length before touching the text, even to look for a NUL.
    private static let boundedMedia = """
        CASE WHEN typeof(media_json) = 'text' AND octet_length(media_json) <= \(LampModuleCompiledSchema.articleMediaBytes)
             THEN CASE WHEN instr(media_json, char(0)) = 0 THEN media_json END END
        """

    public static func article(
        in db: Database, module: Module, key: String
    ) throws -> LampDictionaryArticle? {
        try article(in: db, module: module, key: key, exact: false)
    }

    static func article(
        in db: Database, module: Module, key: String, exact: Bool
    ) throws -> LampDictionaryArticle? {
        try Task.checkCancellation()
        guard validID(module.id), validID(key), module.accepts(key), try hasArticles(in: db) else { return nil }
        let columns = try LampModuleText.columnNames(in: db, table: "dictionary_articles")
        let media = columns.contains("media_json") ? boundedMedia : "NULL"
        // A damaged row still owns its spelling. A resolved entry already chose it.
        let spelling = exact ? key : try storedKey(in: db, module: module, key: key, table: "dictionary_articles")
        guard let spelling, let row = try Row.fetchOne(db, sql: """
            SELECT \(summaryColumns), blocks_json, \(media) AS pictures FROM dictionary_articles
            WHERE \(address) AND key COLLATE BINARY = ? AND \(articleFilter) LIMIT 1
            """, arguments: [module.id, spelling]) else {
            try Task.checkCancellation()
            return nil
        }
        let json: String = row["blocks_json"]
        let article = LampDictionaryArticle(
            summary: LampDictionaryArticleSummary(row),
            blocks: LampPortableBookJSON.decodeArray(json, as: LampBookContentBlock.self).items,
            blocksJSON: json, media: LampPortableBookJSON.decodeArray(row["pictures"], as: LampBookMedia.self).items
        )
        try Task.checkCancellation()
        return article
    }

    /// Files to fetch by name at install. Stop at 20,000 names or 32 MiB
    /// of lists across the module. Sync can still deliver later members.
    public static func media(in db: Database, module: Module) throws -> [LampBookMedia] {
        try Task.checkCancellation()
        guard validID(module.id),
              try LampModuleText.columnNames(in: db, table: "dictionary_articles")
                .isSuperset(of: ["module_id", "media_json"]) else {
            try Task.checkCancellation()
            return []
        }
        let rows = try Row.fetchCursor(db, sql: """
            SELECT \(boundedMedia) AS pictures FROM dictionary_articles
            WHERE module_id COLLATE BINARY = ? AND \(text("module_id")) AND media_json IS NOT NULL
            """, arguments: [module.id])
        var result: [LampBookMedia] = []
        var seen = Set<LampExactID>()
        var remaining = 32 * 1024 * 1024
        scan: while let row = try rows.next() {
            try Task.checkCancellation()
            guard let json: String = row["pictures"] else { continue }
            remaining -= json.utf8.count
            guard remaining >= 0 else { break }
            for entry in LampPortableBookJSON.decodeArray(json, as: LampBookMedia.self).items {
                try Task.checkCancellation()
                if seen.insert(LampExactID(entry.filename)).inserted {
                    result.append(entry)
                    if result.count == 20_000 { break scan }
                }
            }
        }
        try Task.checkCancellation()
        return result
    }
}

extension LampDictionaryReader {
    public struct BrowseCursor: Hashable, Sendable {
        fileprivate let moduleID: LampExactID
        fileprivate let division: Data?
        fileprivate let orderIndex: Int
        fileprivate let key: Data

        // Keep the cursor in UTF-8 regardless of the file's byte order.
        // GRDB converts text to UTF-8 Data. For UTF-8 files take the bytes
        // directly so decoding malformed text can't move the cursor back.
        fileprivate init(_ row: Row, utf8: Bool) {
            moduleID = LampExactID(row["module_id"])
            division = row[utf8 ? "division_bytes" : "division"]
            orderIndex = row["order_index"]
            key = row[utf8 ? "key_bytes" : "key"]
        }

        fileprivate func continuation(_ arguments: inout StatementArguments, utf8: Bool) -> String {
            func argument(_ bytes: Data) -> DatabaseValue {
                utf8 ? bytes.databaseValue : String(decoding: bytes, as: UTF8.self).databaseValue
            }
            let text = utf8 ? "CAST(? AS TEXT)" : "?"
            if let division {
                arguments += [argument(division), orderIndex, argument(key)]
                return """
                    AND (division COLLATE BINARY, order_index, key COLLATE BINARY)
                        > (\(text), ?, \(text))
                    """
            }
            // A tuple comparison with NULL would lose the rest of the
            // unnamed division and every named division after it.
            arguments += [orderIndex, argument(key)]
            return "AND (division IS NOT NULL OR (order_index, key COLLATE BINARY) > (?, \(text)))"
        }
    }

    public struct Division: Sendable {
        public let name: String?
        public fileprivate(set) var articles: [LampDictionaryArticleSummary]
    }

    public struct BrowsePage: Sendable {
        public let divisions: [Division]
        public let next: BrowseCursor?

        static let empty = BrowsePage(divisions: [], next: nil)
    }

    /// Up to 200 rows in print order within each division. Follow the
    /// cursor even on an empty page. A headword dictionary may have
    /// skipped every key on it, and a division can span several pages.
    /// The compiler rejects duplicate keys. In a hand-made file, two rows
    /// sharing (division, order_index, key) both appear on one page, but
    /// only the first appears if the page ends between them.
    /// Browse skips bodies, so a row with damaged or oversized blocks_json
    /// can appear here even when opening it with article returns nil.
    public static func articles(
        in db: Database, module: Module, after: BrowseCursor? = nil, limit: Int = 100
    ) throws -> BrowsePage {
        guard limit > 0, validID(module.id), after == nil || after?.moduleID == LampExactID(module.id),
              try hasArticles(in: db) else { return .empty }
        let count = min(limit, 200)
        let utf8 = try String.fetchOne(db, sql: "PRAGMA encoding") == "UTF-8"
        let cursorColumns = utf8 ? ", CAST(division AS BLOB) AS division_bytes, CAST(key AS BLOB) AS key_bytes" : ""
        var arguments: StatementArguments = [module.id]
        let continuation = after?.continuation(&arguments, utf8: utf8) ?? ""
        arguments += [count + 1]
        let rows = try Row.fetchAll(db, sql: """
            SELECT \(summaryColumns)\(cursorColumns)
            FROM dictionary_articles
            WHERE \(address) \(continuation) AND \(summaryFilter)
            ORDER BY division COLLATE BINARY, order_index, key COLLATE BINARY LIMIT ?
            """, arguments: arguments)

        var divisions: [Division] = []
        for row in rows.prefix(count) {
            let summary = LampDictionaryArticleSummary(row)
            guard module.accepts(summary.key) else { continue }
            if divisions.isEmpty || divisions.last?.name.map(LampExactID.init) != summary.division.map(LampExactID.init) {
                divisions.append(Division(name: summary.division, articles: []))
            }
            divisions[divisions.count - 1].articles.append(summary)
        }
        let next = rows.count > count ? BrowseCursor(rows[count - 1], utf8: utf8) : nil
        return BrowsePage(divisions: divisions, next: next)
    }
}

extension LampDictionaryReader {
    // File revisions work across connections. An in-memory database belongs
    // to one connection, which a cursor must not keep open.
    fileprivate final class MemoryDatabase: @unchecked Sendable {
        private weak var database: Database?
        private let changes: Int

        init(_ db: Database) {
            database = db
            changes = db.totalChangesCount
        }

        func matches(_ db: Database) -> Bool {
            database === db && changes == db.totalChangesCount
        }
    }

    /// Compare the first ASCII digit run without converting it to a fixed-width integer.
    /// A bare prefix precedes its numbered keys, including zero. Suffixes are literal.
    fileprivate struct EntryRow: Sendable {
        let key: String
        let lemma: String
        let bytes: [UInt8]
        let start: Int
        let significant: Int
        let end: Int

        init(_ row: Row, utf8: Bool, headword: Bool) {
            key = row["key"]
            lemma = row["lemma"]
            let raw = utf8 ? Array(row["key_bytes"] as Data) : Array(key.utf8)
            bytes = raw
            // Headword dictionaries keep their binary key order.
            var i = 0
            while i < raw.count && (headword || !(48...57).contains(raw[i])) { i += 1 }
            start = i
            while i < raw.count && raw[i] == 48 { i += 1 }
            significant = i
            while i < raw.count && (48...57).contains(raw[i]) { i += 1 }
            end = i
        }

        func precedes(_ other: Self) -> Bool {
            let prefix = bytes[..<start], rhsPrefix = other.bytes[..<other.start]
            if prefix != rhsPrefix { return prefix.lexicographicallyPrecedes(rhsPrefix) }
            if (start == end) != (other.start == other.end) { return start == end }
            let digits = bytes[significant..<end], rhsDigits = other.bytes[other.significant..<other.end]
            if digits.count != rhsDigits.count { return digits.count < rhsDigits.count }
            if digits != rhsDigits { return digits.lexicographicallyPrecedes(rhsDigits) }
            let suffix = bytes[end...], rhsSuffix = other.bytes[other.end...]
            if suffix != rhsSuffix { return suffix.lexicographicallyPrecedes(rhsSuffix) }
            return bytes.lexicographicallyPrecedes(other.bytes)
        }
    }

    public struct EntryCursor: Sendable {
        fileprivate let moduleID: LampExactID
        fileprivate let name: LampExactID
        fileprivate let isHeadword: Bool
        fileprivate let revision: LampDatabaseFileRevision?
        fileprivate let memory: MemoryDatabase?
        fileprivate let remaining: ArraySlice<EntryRow>

        fileprivate func matches(_ module: Module, db: Database, revision: LampDatabaseFileRevision?) -> Bool {
            moduleID == LampExactID(module.id) && name == LampExactID(module.name)
                && isHeadword == module.isHeadword && self.revision == revision
                && (memory?.matches(db) ?? true)
        }
    }

    public struct EntrySection: Sendable {
        public let letter: String
        public fileprivate(set) var entries: [LampDictionaryIndex.Headword]
    }

    public struct EntryPage: Sendable {
        public let sections: [EntrySection]
        public let next: EntryCursor?

        static let empty = EntryPage(sections: [], next: nil)
    }

    private static func sortedEntries(in db: Database, module: Module) throws -> ArraySlice<EntryRow> {
        guard try LampModuleText.columnNames(in: db, table: "dictionary_entries")
            .isSuperset(of: ["module_id", "key", "lemma"]) else { return [] }
        let utf8 = try String.fetchOne(db, sql: "PRAGMA encoding") == "UTF-8"
        let bytes = utf8 ? ", CAST(key AS BLOB) AS key_bytes" : ""
        let cursor = try Row.fetchCursor(db, sql: """
            SELECT key, lemma\(bytes) FROM dictionary_entries
            WHERE \(address) AND \(text("lemma"))
            """, arguments: [module.id])
        var rows: [EntryRow] = []
        let limits = LampDictionaryIndex.Limits()
        var budget = limits.titleBytes
        while let row = try cursor.next() {
            try Task.checkCancellation()
            let entry = EntryRow(row, utf8: utf8, headword: module.isHeadword)
            budget -= entry.bytes.count + entry.key.utf8.count + entry.lemma.utf8.count
            guard rows.count < limits.headwords, budget >= 0 else {
                throw DatabaseError(resultCode: .SQLITE_TOOBIG, message: "Dictionary entry list exceeds browse limits")
            }
            rows.append(entry)
        }
        try rows.sort {
            try Task.checkCancellation()
            return $0.precedes($1)
        }
        return rows[...]
    }

    /// Up to 200 keys in natural lexicon order or binary headword order.
    /// The first page snapshots at most 250,000 rows and 16 MiB of text and key bytes.
    /// Follow next even when all keys on a page were rejected.
    public static func entries(
        in db: Database, module: Module, after: EntryCursor? = nil, limit: Int = 100
    ) throws -> EntryPage {
        try Task.checkCancellation()
        guard limit > 0, validID(module.id) else { return .empty }
        let path = try String.fetchOne(db, sql: "SELECT file FROM pragma_database_list WHERE name = 'main'") ?? ""
        let revision = path.isEmpty ? nil : try LampDatabaseFileRevision(url: URL(fileURLWithPath: path))
        guard after?.matches(module, db: db, revision: revision) ?? true else { return .empty }
        let rows = try after?.remaining ?? sortedEntries(in: db, module: module)
        let count = min(limit, 200)
        var sections: [EntrySection] = []
        for row in rows.prefix(count) {
            try Task.checkCancellation()
            let key = row.key
            guard module.accepts(key) else { continue }
            let lemma = row.lemma
            let folded = LampDictionaryIndex.folded(lemma)
            let title = folded.isEmpty ? key : lemma
            let letter = LampDictionaryIndex.sectionLetter(folded.isEmpty ? LampDictionaryIndex.folded(key) : folded)
            if sections.last?.letter != letter {
                sections.append(EntrySection(letter: letter, entries: []))
            }
            sections[sections.count - 1].entries.append(.init(moduleID: module.id, key: key, title: title))
        }
        try Task.checkCancellation()
        let next = rows.count > count ? EntryCursor(
            moduleID: LampExactID(module.id), name: LampExactID(module.name), isHeadword: module.isHeadword,
            revision: revision, memory: revision == nil ? MemoryDatabase(db) : nil,
            remaining: rows.dropFirst(count)
        ) : nil
        return EntryPage(sections: sections, next: next)
    }
}
