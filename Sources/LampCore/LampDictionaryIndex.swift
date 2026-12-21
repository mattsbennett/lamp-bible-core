import Foundation
import LampModuleKit

public struct LampDictionaryIndex: Sendable {
    public struct Headword: Equatable, Sendable {
        public let moduleID: String
        public let key: String
        public let title: String

        public init(moduleID: String, key: String, title: String) {
            self.moduleID = moduleID
            self.key = key
            self.title = title
        }

        public init(_ summary: LampDictionaryArticleSummary) {
            self.init(moduleID: summary.moduleID, key: summary.key, title: summary.title)
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            LampExactID.same(lhs.moduleID, rhs.moduleID) && LampExactID.same(lhs.key, rhs.key)
                && lhs.title == rhs.title
        }
    }

    public struct EntryLabel: Equatable, Sendable {
        public let word: Headword
        public let label: String
        public let compactLabel: String
    }

    /// Number each module's entries in the index's order, independent of which entry is open.
    public static func entryLabels(for words: [Headword], sources: [LampDictionarySource]) -> [EntryLabel] {
        let byID = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var counts: [LampExactID: Int] = [:]
        for word in words { counts[LampExactID(word.moduleID), default: 0] += 1 }
        var positions: [LampExactID: Int] = [:]
        return words.map { word in
            let id = LampExactID(word.moduleID)
            let source = byID[id]
            let name = source?.name ?? word.moduleID
            positions[id, default: 0] += 1
            let suffix = counts[id] == 1 ? "" : " \(positions[id, default: 0])"
            return EntryLabel(word: word, label: name + suffix, compactLabel: (source?.abbreviation ?? name) + suffix)
        }
    }

    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let headwords: [Headword]
    }

    public struct Section: Identifiable, Equatable, Sendable {
        public let id: String
        public let entries: [Entry]
    }

    public struct Limits: Sendable {
        public var headwords: Int
        public var titleBytes: Int

        public init(headwords: Int = 250_000, titleBytes: Int = 16 * 1024 * 1024) {
            self.headwords = headwords
            self.titleBytes = titleBytes
        }

        fileprivate private(set) var refused = false

        fileprivate mutating func take(_ word: Headword) -> Bool {
            let bytes = word.title.utf8.count
            guard headwords > 0, bytes <= titleBytes else {
                refused = true
                return false
            }
            titleBytes -= bytes
            headwords -= 1
            return true
        }
    }

    public let sections: [Section]
    public let isTruncated: Bool
    public let unreadable: [LampExactID]
    private let entries: [Entry]

    public init(_ headwords: [[Headword]], limits: Limits = Limits()) {
        var remaining = limits
        let words = headwords.joined().prefix { remaining.take($0) }
        self.init(Array(words), truncated: remaining.refused, unreadable: [])
    }

    private init(_ words: [Headword], truncated: Bool, unreadable: [LampExactID]) {
        var groups: [String: (title: String, words: [Headword])] = [:]
        for word in words {
            let folded = Self.folded(word.title)
            let id = folded.isEmpty ? Self.folded(word.key) : folded
            let title = folded.isEmpty ? word.key : word.title
            groups[id, default: (title, [])].words.append(word)
        }
        entries = groups.map { id, group in
            Entry(id: id, title: group.title, headwords: group.words)
        }.sorted { $0.id < $1.id }
        // Keep the binary-search array in folded-id order. Only the printed
        // index ignores opening marks, and distinct spellings keep their ids.
        var printed = entries.map { (entry: $0, key: Self.filingKey($0.id)) }
        printed.sort { lhs, rhs in
            if lhs.key != rhs.key { return lhs.key < rhs.key }
            return lhs.entry.id < rhs.entry.id
        }
        var order: [String] = []
        var byLetter: [String: [Entry]] = [:]
        for (entry, key) in printed {
            let letter = Self.sectionLetter(key)
            if byLetter[letter] == nil { order.append(letter) }
            byLetter[letter, default: []].append(entry)
        }
        if byLetter["#"] != nil {
            order.removeAll { $0 == "#" }
            order.append("#")
        }
        sections = order.map { Section(id: $0, entries: byLetter[$0]!) }
        isTruncated = truncated
        self.unreadable = unreadable
    }

    static func filingKey(_ folded: String) -> String {
        String(folded.unicodeScalars.drop { scalar in
            switch scalar.properties.generalCategory {
            case .modifierLetter, .openPunctuation, .initialPunctuation, .finalPunctuation: true
            default: scalar == "'" || scalar == "\"" || scalar.properties.isWhitespace
            }
        })
    }

    static func sectionLetter(_ folded: String) -> String {
        guard let first = folded.unicodeScalars.first, Character(first).isLetter else { return "#" }
        return Character(first).uppercased()
    }

    public static func folded(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public func entry(named word: String) -> Entry? {
        let id = Self.folded(word)
        var lower = 0, upper = entries.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            let entry = entries[middle]
            if entry.id == id { return entry }
            if entry.id < id { lower = middle + 1 } else { upper = middle }
        }
        return nil
    }

    /// A word in the reader may omit a headword’s opening marks. Prefer
    /// its own spelling, then search the printed section in filing order.
    public func entry(forReaderWord word: String) -> Entry? {
        if let exact = entry(named: word) { return exact }
        let key = Self.filingKey(Self.folded(word))
        guard !key.isEmpty,
              let section = sections.first(where: { $0.id == Self.sectionLetter(key) }) else { return nil }
        let rows = section.entries
        var lower = 0, upper = rows.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if Self.filingKey(rows[middle].id) < key { lower = middle + 1 } else { upper = middle }
        }
        guard lower < rows.count, Self.filingKey(rows[lower].id) == key else { return nil }
        return rows[lower]
    }

    public func sections(matching filter: String) -> [Section] {
        let needle = Self.folded(filter)
        guard !needle.isEmpty else { return sections }
        return sections.compactMap { section in
            let matches = section.entries.filter { $0.id.contains(needle) }
            return matches.isEmpty ? nil : Section(id: section.id, entries: matches)
        }
    }

    /// Read senses-only dictionaries through entries and article dictionaries through page.
    public static func load(
        _ sources: [LampDictionarySource], limits: Limits = Limits(),
        entries: @Sendable (LampDictionarySource, LampDictionaryReader.EntryCursor?) async throws
            -> LampDictionaryReader.EntryPage?,
        page: @Sendable (LampDictionarySource, LampDictionaryReader.BrowseCursor?) async throws
            -> LampDictionaryReader.BrowsePage?
    ) async throws -> LampDictionaryIndex {
        var remaining = limits
        var words: [Headword] = []
        var unreadable: [LampExactID] = []
        for source in sources where source.kind == .dictionary {
            if remaining.refused { break }
            // A failed page discards the source's earlier pages and restores their budget.
            var budget = remaining
            var pending: [Headword] = []
            var articleCursor: LampDictionaryReader.BrowseCursor?
            var entryCursor: LampDictionaryReader.EntryCursor?
            do {
                repeat {
                    try Task.checkCancellation()
                    let batch: [Headword]
                    if source.listsEntries {
                        guard let result = try await entries(source, entryCursor) else { throw ReadError.missingPage }
                        entryCursor = result.next
                        batch = result.sections.flatMap(\.entries)
                    } else {
                        guard let result = try await page(source, articleCursor) else { throw ReadError.missingPage }
                        articleCursor = result.next
                        batch = result.divisions.flatMap(\.articles).map(Headword.init)
                    }
                    try Task.checkCancellation()
                    for word in batch {
                        guard budget.take(word) else { break }
                        pending.append(word)
                    }
                } while (entryCursor != nil || articleCursor != nil) && !budget.refused
                words.append(contentsOf: pending)
                remaining = budget
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                unreadable.append(source.id)
            }
        }
        try Task.checkCancellation()
        let index = Self(words, truncated: remaining.refused, unreadable: unreadable)
        try Task.checkCancellation()
        return index
    }

    private enum ReadError: Error { case missingPage }
}
