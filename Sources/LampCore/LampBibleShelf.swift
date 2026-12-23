import Foundation
import LampModuleKit

/// The Reader's visible translations, including bundled ones, in picker order.
public struct LampBibleShelf: Equatable, Sendable {
    public enum Coverage: Equatable, Sendable {
        case wholeBible, oldTestament, newTestament, books(Int)

        /// Classify a translation by book number and chapter count.
        public init(_ counts: [Int: Int]) {
            // In Septuagint numbering, Ezra (2 Esdras) 11–23 holds Nehemiah.
            // A translation simply missing Nehemiah is still a partial text.
            let joined = counts[16] == nil && counts[15] == 23
            // Translation rows report books beyond Revelation separately.
            self.init(books: Set(counts.keys).intersection(1...66), joined: joined)
        }

        init(books: Set<Int>, joined: Bool = false) {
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

        func label(includesApocrypha: Bool, markTestamentOnly: Bool = true) -> String? {
            let text: String
            switch self {
            case .wholeBible: text = "Whole Bible"
            case .oldTestament: text = includesApocrypha || !markTestamentOnly ? "Old Testament" : "Old Testament only"
            case .newTestament: text = includesApocrypha || !markTestamentOnly ? "New Testament" : "New Testament only"
            case .books(0): return includesApocrypha ? "Apocrypha" : nil
            case .books(1): text = "1 book"
            case .books(let count): text = "\(count) books"
            }
            return includesApocrypha ? "\(text) with Apocrypha" : text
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

        public var coverageLine: String? {
            coverage.label(includesApocrypha: includesApocrypha)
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
    /// The offered modules this library doesn't hold, to list as downloads.
    public let offers: [LampOfferedModule]

    public init(_ modules: [LampInstalledModule], locale: Locale = .current) {
        self.init(modules, offering: [], heldIDs: [], locale: locale)
    }

    /// `offering`: what may be offered here, which on the phone depends on
    /// the storefront. `heldIDs`: every translation held, installed or
    /// bundled, hidden ones too: `modules` leaves those out, and one the
    /// reader has hidden isn't offered again.
    public init(
        _ modules: [LampInstalledModule], offering: [LampOfferedModule], heldIDs: [String],
        locale: Locale = .current
    ) {
        offers = offering.filter { !$0.isHeld(among: heldIDs) }
        let rows = modules.filter { $0.kind == .translation }.map(Row.init)
        sections = LampTranslationLanguages.grouped(
            rows, language: \.language, holdsWholeBible: { $0.coverage == .wholeBible }, locale: locale
        ).map { group in
            let rows = group.id == "biblical"
                ? group.items.sorted { $0.originalTextOrder < $1.originalTextOrder }
                : group.items
            return Section(id: group.id, title: group.title, rows: rows)
        }
    }
}
