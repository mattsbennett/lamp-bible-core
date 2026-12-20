import Foundation
import LampModuleKit

/// The Reader's visible translations, including bundled ones, in picker order.
public struct LampBibleShelf: Equatable, Sendable {
    public enum Coverage: Equatable, Sendable {
        case wholeBible, oldTestament, newTestament, books(Int)

        fileprivate init(_ counts: [Int: Int]) {
            let books = Set(counts.keys)
            // In Septuagint numbering, Ezra (2 Esdras) 11–23 holds Nehemiah.
            // A translation simply missing Nehemiah is still a partial text.
            let joined = counts[16] == nil && counts[15] == 23
            let old = (1...39).allSatisfy { books.contains($0) || ($0 == 16 && joined) }
            let new = books.isSuperset(of: 40...66)
            if old && new {
                self = .wholeBible
            } else if old && books.isDisjoint(with: 40...66) {
                self = .oldTestament
            } else if new && books.isDisjoint(with: 1...39) {
                self = .newTestament
            } else {
                self = .books(books.count)
            }
        }

        fileprivate var label: String {
            switch self {
            case .wholeBible: "Whole Bible"
            case .oldTestament: "Old Testament only"
            case .newTestament: "New Testament only"
            case .books(1): "1 book"
            case .books(let count): "\(count) books"
            }
        }
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public let id: LampExactID
        public var moduleID: String { id.string }
        public let abbreviation: String?
        public let name: String
        public let language: String?
        public let coverage: Coverage
        public let includesApocrypha: Bool
        public let tagsStrongs: Bool

        public var coverageLine: String {
            includesApocrypha ? "\(coverage.label) with Apocrypha" : coverage.label
        }

        fileprivate init(_ module: LampInstalledModule) {
            id = LampExactID(module.id)
            abbreviation = module.abbreviation
            name = module.name
            language = module.language
            coverage = Coverage(module.coveredBooks)
            // Count separately listed books beyond Revelation, never extra
            // chapters within a canonical book (such as Psalm 151).
            includesApocrypha = module.coveredBooks.keys.contains { $0 > LampCanonicalBooks.all.count }
            tagsStrongs = module.tagsStrongs
        }

        fileprivate var originalTextOrder: Int {
            if LampTranslationLanguages.strongsSide(of: language) == .hebrew { return 0 }
            return coverage == .oldTestament ? 2 : 1
        }
    }

    public struct Section: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let rows: [Row]
    }

    public let sections: [Section]

    public init(_ modules: [LampInstalledModule], locale: Locale = .current) {
        let rows = modules.filter { $0.kind == .translation }.map(Row.init)
        sections = LampTranslationLanguages.grouped(
            rows, language: \.language, holdsWholeBible: { $0.coverage == .wholeBible }, locale: locale
        ).map { group in
            if group.id == "biblical" {
                let originals = group.items.sorted { $0.originalTextOrder < $1.originalTextOrder }
                return Section(id: group.id, title: "Original Texts", rows: originals)
            }
            return Section(id: group.id, title: group.title, rows: group.items)
        }
    }
}
