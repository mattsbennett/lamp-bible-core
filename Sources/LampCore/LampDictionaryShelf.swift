import Foundation
import LampModuleKit

public struct LampDictionarySource: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case dictionary, lexicon }

    public let moduleID: String
    public var id: LampExactID { LampExactID(moduleID) }
    public let name: String
    public let abbreviation: String?
    public let kind: Kind
    public let language: String?
    public let isBundled: Bool
    /// Lexicons and dictionaries without articles browse by entry key.
    public let listsEntries: Bool

    public init(
        moduleID: String, name: String, isHeadword: Bool, language: String? = nil, isBundled: Bool = false,
        hasArticles: Bool = true, abbreviation: String? = nil
    ) {
        self.moduleID = moduleID
        self.name = name
        let short = abbreviation?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.abbreviation = short?.isEmpty == false ? short : nil
        kind = isHeadword ? .dictionary : .lexicon
        self.language = language
        self.isBundled = isBundled
        listsEntries = !isHeadword || !hasArticles
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.abbreviation == rhs.abbreviation
            && lhs.kind == rhs.kind
            && lhs.language == rhs.language && lhs.isBundled == rhs.isBundled && lhs.listsEntries == rhs.listsEntries
    }
}

public struct LampDictionaryShelf: Equatable, Sendable {
    public enum Scope: Hashable, Sendable {
        case allDictionaries
        case source(LampExactID)

        public init(stored: String) {
            self = stored.isEmpty ? .allDictionaries : .source(LampExactID(stored))
        }

        public var stored: String {
            switch self {
            case .allDictionaries: ""
            case .source(let id): id.string
            }
        }
    }

    public struct SearchPlan: Equatable, Sendable {
        public let entries: Set<LampExactID>
        public let articles: Set<LampExactID>
    }

    public let dictionaries: [LampDictionarySource]
    public let lexicons: [LampDictionarySource]

    public init(_ sources: [LampDictionarySource], hidden: Set<LampExactID> = []) {
        var seen = hidden
        let ordered = sources.filter { seen.insert($0.id).inserted }.map {
            (source: $0, name: $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
        }.sorted { a, b in
            if a.name != b.name { return a.name < b.name }
            let left = LampExactID(a.source.name), right = LampExactID(b.source.name)
            return left == right ? a.source.id < b.source.id : left < right
        }.map(\.source)
        dictionaries = ordered.filter { $0.kind == .dictionary }
        lexicons = ordered.filter { $0.kind == .lexicon }
    }

    public func resolved(_ scope: Scope) -> Scope? {
        if case .source(let id) = scope,
           dictionaries.contains(where: { $0.id == id }) || lexicons.contains(where: { $0.id == id }) {
            return scope
        }
        if !dictionaries.isEmpty { return .allDictionaries }
        return lexicons.first.map { .source($0.id) }
    }

    public func searchPlan(for query: String, in scope: Scope) -> SearchPlan {
        if case .source(let id) = scope, lexicons.contains(where: { $0.id == id }) {
            return SearchPlan(entries: [id], articles: [])
        }
        guard LampStrongsKey.typedKey(query) == nil else { return SearchPlan(entries: [], articles: []) }
        let sources = dictionaries.filter { scope == .allDictionaries || scope == .source($0.id) }
        return SearchPlan(entries: Set(sources.map(\.id)), articles: Set(sources.filter { !$0.listsEntries }.map(\.id)))
    }
}
