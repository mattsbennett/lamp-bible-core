import Foundation
import LampModuleKit

/// The Commentary tool's choices, grouped by the books and series they name.
public struct LampCommentaryShelf: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: LampExactID
        public var moduleID: String { id.string }
        public let abbreviation: String?
        public let name: String
        public let coverage: LampBibleShelf.Coverage
        public let books: [Int]
        public let series: String?
        public let frontMatterBooks: [Int]
        public var hasFrontMatter: Bool { !frontMatterBooks.isEmpty }

        public var coverageLine: String? {
            switch coverage {
            case .wholeBible: "Whole Bible"
            case .oldTestament: "Old Testament"
            case .newTestament: "New Testament"
            case .books(0): nil
            case .books: books.compactMap { LampCanonicalBooks.book($0)?.name }.joined(separator: ", ")
            }
        }

        /// Keep the reader's book where possible, otherwise start with the
        /// first volume. A series may have front matter for only some books.
        public func openingBook(current: Int?, introduction: Bool = false) -> Int? {
            let available = introduction ? frontMatterBooks : books
            if let current, available.contains(current) { return current }
            return available.first
        }

        fileprivate init(_ module: LampInstalledModule) {
            id = LampExactID(module.id)
            abbreviation = module.abbreviation
            name = module.name
            coverage = .init(books: module.commentary.books)
            books = module.commentary.books.sorted()
            series = module.commentary.series
            frontMatterBooks = module.commentary.frontMatterBooks.sorted()
        }
    }

    public struct Section: Identifiable, Equatable, Sendable {
        public enum ID: Hashable, Sendable {
            case wholeBible, series(String), singleVolumes
        }

        public let id: ID
        public let title: String
        public let rows: [Row]
    }

    public let sections: [Section]

    /// The bundle stores its two cross-reference collections in commentary
    /// tables. Their series abbreviations also identify standalone volumes.
    public static func choices(
        _ modules: [LampInstalledModule], hiddenIDs: Set<String> = []
    ) -> [LampInstalledModule] {
        var seen = Set(hiddenIDs.map(LampExactID.init))
        return modules.filter { module in
            guard module.kind == .commentary,
                  !["crossrefs", "tske", "XRef", "TSKe"].contains(module.id),
                  module.abbreviation != "XRef", module.abbreviation != "TSKe"
            else { return false }
            return seen.insert(LampExactID(module.id)).inserted
        }
    }

    public init(_ modules: [LampInstalledModule], hiddenIDs: Set<String> = []) {
        let rows = Self.choices(modules, hiddenIDs: hiddenIDs).map(Row.init)
        var sections: [Section] = []
        let whole = rows.filter { $0.coverage == .wholeBible }
        if !whole.isEmpty {
            sections.append(Section(id: .wholeBible, title: "Whole Bible", rows: whole))
        }
        let volumes = rows.filter { $0.coverage != .wholeBible }
        let series = Dictionary(grouping: volumes, by: \.series)
        for name in series.keys.compactMap({ $0 }).sorted() {
            let group = (series[name] ?? []).sorted { ($0.books.first ?? .max) < ($1.books.first ?? .max) }
            sections.append(Section(id: .series(name), title: name, rows: group))
        }
        if let singles = series[nil] {
            sections.append(Section(id: .singleVolumes, title: "Single Volumes", rows: singles))
        }
        self.sections = sections
    }
}
