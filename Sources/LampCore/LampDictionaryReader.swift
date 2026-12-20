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

    public static func hasUsableArticle(in db: Database, module: Module) throws -> Bool {
        guard try hasArticles(in: db) else { return false }
        let keys = try String.fetchCursor(db, sql: """
            SELECT key FROM dictionary_articles WHERE \(address) AND \(articleFilter)
            """, arguments: [module.id])
        while let key = try keys.next() {
            try Task.checkCancellation()
            if module.accepts(key) { return true }
        }
        return false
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

    fileprivate struct EntryRow: Sendable {
        let bytes: [UInt8]
        let title: String
        var letter: String
        var block: EntryBlock?

        var key: String { String(decoding: bytes, as: UTF8.self) }
    }

    // Only the sort and the cursor boundary need folded titles or digit offsets.
    fileprivate struct EntryPosition: Hashable, Sendable {
        let bytes: [UInt8]
        let foldedTitle: String?
        let filingKey: String?
        let filesLast: Bool
        let start: Int
        let significant: Int
        let end: Int

        init(bytes raw: [UInt8], foldedTitle: String?) {
            bytes = raw
            self.foldedTitle = foldedTitle
            filingKey = foldedTitle.map(LampDictionaryIndex.filingKey)
            filesLast = filingKey.map { LampDictionaryIndex.sectionLetter($0) == "#" } ?? false
            if foldedTitle != nil {
                start = 0
                significant = 0
                end = 0
                return
            }
            // Compare the first ASCII digit run without a fixed-width integer.
            var i = 0
            while i < raw.count && !(48...57).contains(raw[i]) { i += 1 }
            start = i
            while i < raw.count && raw[i] == 48 { i += 1 }
            significant = i
            while i < raw.count && (48...57).contains(raw[i]) { i += 1 }
            end = i
        }

        func precedes(_ other: Self) -> Bool {
            if filesLast != other.filesLast { return other.filesLast }
            if let lhs = filingKey, let rhs = other.filingKey, lhs != rhs { return lhs < rhs }
            if let lhs = foldedTitle, let rhs = other.foldedTitle {
                return lhs == rhs ? bytes.lexicographicallyPrecedes(other.bytes) : lhs < rhs
            }
            let prefix = bytes[..<start], rhsPrefix = other.bytes[..<other.start]
            if prefix != rhsPrefix { return prefix.lexicographicallyPrecedes(rhsPrefix) }
            let digits = bytes[significant..<end], rhsDigits = other.bytes[other.significant..<other.end]
            if digits.count != rhsDigits.count { return digits.count < rhsDigits.count }
            if digits != rhsDigits { return digits.lexicographicallyPrecedes(rhsDigits) }
            let suffix = bytes[end...], rhsSuffix = other.bytes[other.end...]
            if suffix != rhsSuffix { return suffix.lexicographicallyPrecedes(rhsSuffix) }
            return bytes.lexicographicallyPrecedes(other.bytes)
        }
    }

    public struct EntryCursor: Hashable, Sendable {
        fileprivate let moduleID: LampExactID
        fileprivate let position: EntryPosition
        fileprivate let revision: LampDatabaseFileRevision?
        fileprivate let memory: MemoryDatabase?
        fileprivate let remaining: ArraySlice<EntryRow>

        // Like BrowseCursor, identity is a place in the module, independent of the cache.
        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.moduleID == rhs.moduleID && lhs.position == rhs.position
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(moduleID)
            hasher.combine(position)
        }

        fileprivate func isCurrent(db: Database, revision: LampDatabaseFileRevision?) -> Bool {
            self.revision == revision && (memory?.matches(db) ?? true)
        }
    }

    public struct EntryBlock: Hashable, Sendable {
        public let first: LampExactID
        public let last: LampExactID
        public var title: String { "\(first)–\(last)" }
    }

    public struct EntrySection: Sendable {
        /// Present on every section of a multi-pass lexicon, even across pages.
        public let block: EntryBlock?
        public let letter: String
        public internal(set) var entries: [LampDictionaryIndex.Headword]
    }

    public struct EntryPage: Sendable {
        public let sections: [EntrySection]
        public let next: EntryCursor?

        static let empty = EntryPage(sections: [], next: nil)
    }

    private static func sortedEntries(
        in db: Database, module: Module, after: EntryPosition?, limits: LampDictionaryIndex.Limits,
        onComparison: () -> Void
    ) throws -> ArraySlice<EntryRow> {
        guard try LampModuleText.columnNames(in: db, table: "dictionary_entries")
            .isSuperset(of: ["module_id", "key", "lemma"]) else { return [] }
        let utf8 = try String.fetchOne(db, sql: "PRAGMA encoding") == "UTF-8"
        let keyColumn = utf8 ? "CAST(key AS BLOB)" : "key"
        let cursor = try Row.fetchCursor(db, sql: """
            SELECT \(keyColumn) AS entry_key, lemma FROM dictionary_entries
            WHERE \(address) AND (\(text("lemma")) OR lemma IS NULL)
            """, arguments: [module.id])
        var rows: [(position: EntryPosition, title: String, letter: String)] = []
        var skip = 0
        var budget = limits
        while let row = try cursor.next() {
            try Task.checkCancellation()
            let bytes = utf8 ? Array(row["entry_key"] as Data) : Array((row["entry_key"] as String).utf8)
            var title: String = row["lemma"] ?? ""
            let size = bytes.count + title.utf8.count
            guard budget.headwords > 0, size <= budget.titleBytes else {
                throw DatabaseError(resultCode: .SQLITE_TOOBIG, message: "Dictionary entry list exceeds browse limits")
            }
            budget.headwords -= 1
            budget.titleBytes -= size
            var folded = LampDictionaryIndex.folded(title)
            if folded.isEmpty {
                title = String(decoding: bytes, as: UTF8.self)
                folded = LampDictionaryIndex.folded(title)
            }
            let position = EntryPosition(bytes: bytes, foldedTitle: module.isHeadword ? folded : nil)
            if let after, !after.precedes(position) {
                // A lexicon needs the whole edition to place even the first resumed row.
                if module.isHeadword { continue }
                skip += 1
            }
            rows.append((position, title, LampDictionaryIndex.sectionLetter(position.filingKey ?? folded)))
        }
        try rows.sort {
            onComparison()
            try Task.checkCancellation()
            return $0.position.precedes($1.position)
        }
        var snapshot = try rows.map { row in
            try Task.checkCancellation()
            return EntryRow(bytes: row.position.bytes, title: row.title, letter: row.letter)
        }
        if !module.isHeadword { try assignLexiconSections(&snapshot) { rows[$0].position } }
        return snapshot.dropFirst(skip)
    }

    private enum Alphabet {
        case hebrew, greek, other

        init(_ letter: String) {
            switch letter.unicodeScalars.first!.value {
            case 0x0590...0x05FF: self = .hebrew
            case 0x0370...0x03FF, 0x1F00...0x1FFF: self = .greek
            default: self = .other
            }
        }

        func wraps(from previous: String, to next: String) -> Bool {
            switch self {
            case .hebrew: ("פ"..."ת").contains(previous) && ("א"..."ח").contains(next)
            case .greek: ("Ρ"..."Ω").contains(previous) && ("Α"..."Θ").contains(next)
            case .other: ("R"..."Z").contains(previous) && ("A"..."I").contains(next)
            }
        }
    }

    // Only numbered keys can start a new prefix. Within a prefix require both
    // at least 100 missing numbers and a wrap from the last third to the
    // first. Strong's G3202 → G3303 stays in Μ. A stray prefixed lemma
    // without a numbering gap cannot restart BDB either.
    private static func startsBlock(_ previous: EntryPosition, _ next: EntryPosition,
                                    from: String, to: String) -> Bool {
        guard previous.start < previous.end, next.start < next.end else { return false }
        if previous.bytes[..<previous.start] != next.bytes[..<next.start] { return true }
        guard Alphabet(from).wraps(from: from, to: to),
              let a = Int(String(decoding: previous.bytes[previous.start..<previous.end], as: UTF8.self)),
              let b = Int(String(decoding: next.bytes[next.start..<next.end], as: UTF8.self))
        else { return false }
        return b - a > 100
    }

    private static func assignLexiconSections(_ rows: inout [EntryRow], position: (Int) -> EntryPosition) throws {
        var start = 0
        var firstNumber: Int?
        var lastNumber: Int?
        for i in rows.indices {
            try Task.checkCancellation()
            let current = position(i)
            guard current.start < current.end else { continue }
            if let previous = lastNumber, let first = firstNumber,
               startsBlock(position(previous), current, from: rows[previous].letter, to: rows[i].letter) {
                let block = EntryBlock(first: LampExactID(rows[first].key), last: LampExactID(rows[previous].key))
                try assignBackbone(&rows, in: start..<i, block: block)
                start = i
                firstNumber = i
            }
            if firstNumber == nil { firstNumber = i }
            lastNumber = i
        }
        var block: EntryBlock?
        if start > 0, let first = firstNumber, let last = lastNumber {
            block = EntryBlock(first: LampExactID(rows[first].key), last: LampExactID(rows[last].key))
        }
        try assignBackbone(&rows, in: start..<rows.count, block: block)
    }

    // Patience sorting from the end, O(n log n) time and O(n) space.
    // starts[k] is the greatest possible first scalar of a non-decreasing
    // subsequence of length k + 1. Equal letters extend it. Replacing each
    // start as we scan backwards picks the earliest possible row at every
    // step of a longest subsequence. Links preserve those choices.
    private static func assignBackbone(_ rows: inout [EntryRow], in run: Range<Int>, block: EntryBlock?) throws {
        // Each numbering pass has a principal alphabet. A foreign gloss
        // or a Latin key substituted for a missing lemma follows the current
        // heading without interrupting that alphabet's subsequence.
        var counts: [Alphabet: Int] = [:]
        var alphabet = Alphabet.other
        var leading = true
        for i in run {
            try Task.checkCancellation()
            rows[i].block = block
            guard rows[i].letter != "#" else { continue }
            let script = Alphabet(rows[i].letter)
            counts[script, default: 0] += 1
            if counts[script]! > counts[alphabet, default: 0] { alphabet = script }
        }
        var starts: [(letter: Unicode.Scalar, index: Int)] = []
        var successor = Array(repeating: run.upperBound, count: run.count)
        for i in run.reversed() {
            try Task.checkCancellation()
            guard rows[i].letter != "#", Alphabet(rows[i].letter) == alphabet else { continue }
            let letter = rows[i].letter.unicodeScalars.first!
            var low = 0, high = starts.count
            while low < high {
                let mid = (low + high) / 2
                if starts[mid].letter >= letter { low = mid + 1 } else { high = mid }
            }
            if low > 0 { successor[i - run.lowerBound] = starts[low - 1].index }
            if low == starts.count { starts.append((letter, i)) }
            else { starts[low] = (letter, i) }
        }

        guard var next = starts.last?.index else { return }
        var heading = rows[next].letter
        for i in run {
            try Task.checkCancellation()
            if leading && rows[i].letter == "#" { continue }
            leading = false
            if i == next {
                heading = rows[i].letter
                next = successor[i - run.lowerBound]
            } else {
                rows[i].letter = heading
            }
        }
    }

    /// Up to 200 rows in natural lexicon order or by filing key, folded title
    /// then key bytes for headwords. Follow next even if every key on a page
    /// was rejected.
    /// A cursor from another module is refused. Switching between lexicon and
    /// headword order restarts at the top because the positions are incomparable.
    /// Otherwise a changed revision rebuilds the snapshot and resumes after the
    /// last returned sort position, even if that row disappeared. Across editions
    /// a headword whose title changed can therefore be skipped or repeated.
    /// An all-rejected page advances past its last scanned row.
    /// Lexicon headings only advance within each numbering block in a snapshot.
    /// After replacement the next page uses the new edition's full backbone.
    /// Already displayed rows keep their headings, so the join can step back
    /// or repeat a heading. Adjacent equal headings within one block still merge.
    ///
    /// Each snapshot allows 250,000 rows and 16 MiB of UTF-8 keys and lemmas
    /// combined. Either excess throws SQLITE_TOOBIG without a partial page,
    /// unlike the merged index, which truncates. In addition to that payload
    /// a cursor can retain 250,000 row records (about 18 MB on 64-bit platforms)
    /// plus allocation overhead. Building a snapshot takes linear sort and
    /// backbone space and up to 250,000 temporary folded titles and filing keys.
    /// Both snapshots can coexist during replacement. Holding older cursors
    /// retains their storage.
    public static func entries(
        in db: Database, module: Module, after: EntryCursor? = nil, limit: Int = 100
    ) throws -> EntryPage {
        try entries(in: db, module: module, after: after, limit: limit, limits: .init())
    }

    static func entries(
        in db: Database, module: Module, after: EntryCursor? = nil, limit: Int = 100,
        limits: LampDictionaryIndex.Limits, onComparison: () -> Void = {}
    ) throws -> EntryPage {
        try Task.checkCancellation()
        guard limit > 0, validID(module.id) else { return .empty }
        if let after, after.moduleID != LampExactID(module.id) { return .empty }
        let cursor = after.flatMap { ($0.position.foldedTitle != nil) == module.isHeadword ? $0 : nil }
        let path = try String.fetchOne(db, sql: "SELECT file FROM pragma_database_list WHERE name = 'main'") ?? ""
        let revision = path.isEmpty ? nil : try LampDatabaseFileRevision(url: URL(fileURLWithPath: path))
        let rows: ArraySlice<EntryRow>
        if let cursor, cursor.isCurrent(db: db, revision: revision) {
            rows = cursor.remaining
        } else {
            rows = try sortedEntries(in: db, module: module, after: cursor?.position, limits: limits,
                                     onComparison: onComparison)
        }
        let page = rows.prefix(min(limit, 200))
        var sections: [EntrySection] = []
        var lastReturned: EntryRow?
        for row in page {
            try Task.checkCancellation()
            let key = row.key
            guard module.accepts(key) else { continue }
            lastReturned = row
            if sections.last?.letter != row.letter || sections.last?.block != row.block {
                sections.append(EntrySection(block: row.block, letter: row.letter, entries: []))
            }
            sections[sections.count - 1].entries.append(.init(moduleID: module.id, key: key, title: row.title))
        }
        var next: EntryCursor?
        if page.count < rows.count, let last = lastReturned ?? page.last {
            var remaining = rows.dropFirst(page.count)
            // Release consumed rows at each halving, for linear total copying.
            if remaining.count <= rows.endIndex / 2 { remaining = Array(remaining)[...] }
            let folded = module.isHeadword ? LampDictionaryIndex.folded(last.title) : nil
            next = EntryCursor(
                moduleID: LampExactID(module.id), position: EntryPosition(bytes: last.bytes, foldedTitle: folded),
                revision: revision, memory: revision == nil ? MemoryDatabase(db) : nil,
                remaining: remaining
            )
        }
        try Task.checkCancellation()
        return EntryPage(sections: sections, next: next)
    }
}
