import Foundation
import GRDB
import LampModuleKit

/// The books a commentary holds and those the Study pane can open from the top.
public struct LampCommentaryMetadata: Equatable, Sendable, Codable {
    public let books: Set<Int>
    public let series: String?
    public let frontMatterBooks: Set<Int>

    public init(books: Set<Int> = [], series: String? = nil, frontMatterBooks: Set<Int> = []) {
        self.books = books.intersection(1...66)
        let title = series?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.series = title == "" ? nil : title
        self.frontMatterBooks = frontMatterBooks.intersection(1...66)
    }

    /// A series file has one name for all its volumes. Standalone volumes
    /// and the shared databases carry the series on each book instead.
    public static func read(in db: Database, moduleID: String) throws -> Self {
        guard !moduleID.utf8.contains(0) else { return .init() }
        let tables = try LampModuleText.tableNames(in: db)
        var books = Set<Int>()
        var series: String?
        if tables.contains("series_meta") {
            series = try String.fetchOne(db, sql: "SELECT name FROM series_meta LIMIT 1")
        }
        if tables.contains("commentary_books") {
            let columns = try LampModuleText.columnNames(in: db, table: "commentary_books")
            let scoped = columns.contains("module_id")
            let names = ["series_full", "series_abbrev"].filter(columns.contains)
            if columns.contains("book_number") {
                let rows = try Row.fetchCursor(db, sql: """
                    SELECT \((["book_number"] + names).joined(separator: ", ")) FROM commentary_books
                    WHERE book_number BETWEEN 1 AND 66
                    \(scoped ? "AND module_id = ? COLLATE BINARY" : "")
                    ORDER BY book_number
                    """, arguments: scoped ? [moduleID] : [])
                while let row = try rows.next() {
                    guard let book = LampCommentaryReader.wholeNumber(row, "book_number") else { continue }
                    books.insert(book)
                    if series == nil {
                        series = names.compactMap { LampCommentaryReader.text(row, $0) }
                            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    }
                }
            }
        }
        let frontMatter = try LampCommentaryReader.frontMatterBooks(
            in: db, module: .init(id: moduleID, name: "")
        )
        return Self(books: books, series: series, frontMatterBooks: Set(frontMatter))
    }
}
