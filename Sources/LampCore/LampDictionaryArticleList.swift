import LampModuleKit

public struct LampDictionaryArticleList: Sendable {
    public struct Division: Identifiable, Sendable {
        public let id: LampExactID?
        public fileprivate(set) var articles: [LampDictionaryArticleSummary]
    }

    public private(set) var divisions: [Division] = []
    public private(set) var next: LampDictionaryReader.BrowseCursor?
    public private(set) var hasMore = true

    public init() {}

    public mutating func append(_ page: LampDictionaryReader.BrowsePage?) {
        for division in page?.divisions ?? [] {
            let id = division.name.map(LampExactID.init)
            if let last = divisions.indices.last, divisions[last].id == id {
                divisions[last].articles.append(contentsOf: division.articles)
            } else {
                divisions.append(Division(id: id, articles: division.articles))
            }
        }
        next = page?.next
        hasMore = next != nil
    }

    public static func nextPage(
        after cursor: LampDictionaryReader.BrowseCursor?,
        read: @Sendable (LampDictionaryReader.BrowseCursor?) async throws -> LampDictionaryReader.BrowsePage?
    ) async throws -> LampDictionaryReader.BrowsePage? {
        var after = cursor
        while true {
            try Task.checkCancellation()
            let page = try await read(after)
            try Task.checkCancellation()
            guard page?.divisions.isEmpty == true, let next = page?.next else { return page }
            after = next
        }
    }
}

public struct LampDictionaryEntryList: Sendable {
    public private(set) var sections: [LampDictionaryReader.EntrySection] = []
    public private(set) var next: LampDictionaryReader.EntryCursor?
    public private(set) var hasMore = true

    public init() {}

    public mutating func append(_ page: LampDictionaryReader.EntryPage?) {
        for section in page?.sections ?? [] {
            if let last = sections.indices.last, sections[last].letter == section.letter,
               sections[last].block == section.block {
                sections[last].entries.append(contentsOf: section.entries)
            } else {
                sections.append(section)
            }
        }
        next = page?.next
        hasMore = next != nil
    }

    public static func nextPage(
        after cursor: LampDictionaryReader.EntryCursor?,
        read: @Sendable (LampDictionaryReader.EntryCursor?) async throws -> LampDictionaryReader.EntryPage?
    ) async throws -> LampDictionaryReader.EntryPage? {
        var after = cursor
        while true {
            try Task.checkCancellation()
            let page = try await read(after)
            try Task.checkCancellation()
            guard page?.sections.isEmpty == true, let next = page?.next else { return page }
            after = next
        }
    }
}
