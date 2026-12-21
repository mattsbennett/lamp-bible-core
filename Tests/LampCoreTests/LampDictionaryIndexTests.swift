import LampCore
import LampModuleKit
import Testing

struct LampDictionaryIndexTests {
    private typealias Index = LampDictionaryIndex
    private let words = LampDictionarySource(moduleID: "words", name: "Words", isHeadword: true)
    private let other = LampDictionarySource(moduleID: "other", name: "Other", isHeadword: true)

    @Test func entryLabelsNumberOnlyRepeatedModulesInRowOrder() {
        let smith = LampDictionarySource(moduleID: "é", name: "Smith", isHeadword: true, abbreviation: " SM ")
        let easton = LampDictionarySource(moduleID: "e\u{301}", name: "Easton", isHeadword: true, abbreviation: " ")
        let row = [
            Index.Headword(moduleID: smith.moduleID, key: "z", title: "Ark"),
            Index.Headword(moduleID: easton.moduleID, key: "z", title: "ARK"),
            Index.Headword(moduleID: smith.moduleID, key: "a", title: "ark"),
            Index.Headword(moduleID: "missing", key: "a", title: "Ark")
        ]
        let entryLabels = Index.entryLabels(for: row, sources: [easton, smith])
        #expect(entryLabels.map(\.word) == row)
        #expect(entryLabels.map(\.label) == ["Smith 1", "Easton", "Smith 2", "missing"])
        #expect(entryLabels.map(\.compactLabel) == ["SM 1", "Easton", "SM 2", "missing"])
    }

    private static func unexpectedEntries(
        _ source: LampDictionarySource, _ cursor: LampDictionaryReader.EntryCursor?
    ) -> LampDictionaryReader.EntryPage? {
        Issue.record("Expected only article pages")
        return nil
    }

    @Test func foldedHeadwordsKeepEveryKeyInShelfOrder() throws {
        let first = Index.Headword(moduleID: "z", key: "one", title: "Bethany")
        let second = Index.Headword(moduleID: "a", key: "two", title: "BETHANY")
        let third = Index.Headword(moduleID: "a", key: "three", title: "Béthany")
        let index = Index([[first], [second, third]])
        let entry = try #require(index.entry(named: "  ＢÉTHANY "))
        #expect(entry.title == "Bethany")
        #expect(entry.headwords == [first, second, third])
        #expect(index.sections.flatMap(\.entries) == [entry])
        #expect(index.entry(named: "Bethan") == nil)
    }

    @Test func sectionsKeepDigitsAndFilterFoldedWordsInOrder() {
        let index = Index([["Beth Zur", "2 Kings", "Beth El", " "].map {
            Index.Headword(moduleID: "a", key: "Zion", title: $0)
        }])
        #expect(index.sections.map(\.id) == ["B", "Z", "#"])
        #expect(index.sections.last?.entries.first?.title == "2 Kings")
        #expect(index.entry(named: "zion")?.title == "Zion")
        #expect(index.entry(named: "zion")?.headwords.first?.key == "Zion")
        #expect(index.sections(matching: "  ÉTH\n  Z ").flatMap(\.entries).map(\.title) == ["Beth Zur"])
        #expect(index.sections(matching: "beth").flatMap(\.entries).map(\.title) == ["Beth El", "Beth Zur"])
    }

    @Test func readerWordUsesFilingOrderWithoutMergingSpellings() {
        let marked = Index.Headword(moduleID: "words", key: "one", title: "ʾĀDÔN")
        let plain = Index.Headword(moduleID: "words", key: "two", title: "Adon")
        let index = Index([[marked, .init(moduleID: "words", key: "three", title: "Adam")]])
        #expect(index.entry(named: "adon") == nil)
        #expect(index.entry(forReaderWord: "adon")?.headwords == [marked])
        #expect(index.entry(forReaderWord: "  ‘Ａdon  ")?.headwords == [marked])
        #expect(index.entry(forReaderWord: "ado") == nil)
        #expect(Index([[marked, plain]]).entry(forReaderWord: "ʾadon")?.headwords == [marked])
    }

    @Test func openingMarksAffectIdentityButNotFiling() {
        let titles = ["Zion", "Aaron", "ʾĀDÔN", "Adam", "Adon", "ʿAhab", "ʼAbel", "“GREAT COMMISSION”",
                      "“I AM”", "(Isaiah)", "Grace", "Greece", "☀"]
        let index = Index([titles.map { Index.Headword(moduleID: "a", key: $0, title: $0) }])
        #expect(index.sections.map(\.id) == ["A", "G", "I", "Z", "#"])
        #expect(index.sections.flatMap(\.entries).map(\.title) == [
            "Aaron", "ʼAbel", "Adam", "Adon", "ʾĀDÔN", "ʿAhab", "Grace", "“GREAT COMMISSION”",
            "Greece", "“I AM”", "(Isaiah)", "Zion", "☀"
        ])
        #expect(index.entry(named: "ʾadon")?.title == "ʾĀDÔN")
        #expect(index.entry(named: "adon")?.title == "Adon")
    }

    @Test func hebrewPointsDoNotSplitSections() {
        let index = Index([["בְּ", "בָּ", "ב"].map {
            Index.Headword(moduleID: "words", key: $0, title: $0)
        }])
        #expect(index.sections.map(\.id) == ["ב"])
        #expect(index.sections.first?.entries.count == 3)
    }

    @Test func exactLimitsDoNotTruncate() async throws {
        let word = Index.Headword(moduleID: "words", key: "Ark", title: "Ark")
        let page = try dictionaryPages(["Ark"])[0]
        for limit in [Index.Limits(headwords: 1), .init(titleBytes: 3)] {
            #expect(!Index([[word]], limits: limit).isTruncated)
            #expect(Index([[word, word]], limits: limit).isTruncated)
            let exact = try await Index.load([words], limits: limit, entries: Self.unexpectedEntries) { _, _ in page }
            #expect(!exact.isTruncated)
            let over = try await Index.load(
                [words, other], limits: limit, entries: Self.unexpectedEntries
            ) { _, _ in page }
            #expect(over.isTruncated)
        }
    }

    @Test func eitherLimitKeepsEarlierSources() {
        let first = Index.Headword(moduleID: "z", key: "one", title: "É")
        let second = Index.Headword(moduleID: "a", key: "two", title: "Ark")
        for limit in [Index.Limits(headwords: 1), .init(titleBytes: 2), .init(titleBytes: 4)] {
            let index = Index([[first], [second]], limits: limit)
            #expect(index.isTruncated)
            #expect(index.sections.flatMap(\.entries).flatMap(\.headwords) == [first])
        }
    }

    private actor Reads {
        var count = 0
        func next() -> Int {
            defer { count += 1 }
            return count
        }
    }

    @Test func fourHundredFiftyArticlesTakeThreePages() async throws {
        let pages = try dictionaryPages((0..<450).map { "word\($0)" }, limit: 200)
        let reads = Reads()
        let lexicon = LampDictionarySource(moduleID: "n", name: "Numbers", isHeadword: false)
        let index = try await Index.load([lexicon, words], entries: Self.unexpectedEntries) { source, cursor in
            let i = await reads.next()
            #expect(source == words)
            guard i < pages.count else { return nil }
            #expect(cursor == (i == 0 ? nil : pages[i - 1].next))
            return pages[i]
        }
        #expect(await reads.count == 3)
        #expect(index.sections.flatMap(\.entries).count == 450)
        #expect(!index.isTruncated)
    }

    @Test func loadFollowsEmptyPagesAndStopsAtFirstRefusal() async throws {
        let pages = try dictionaryPages(["G26", "Ark", "Ash"])
        let reads = Reads()
        let index = try await Index.load(
            [words, other], limits: .init(headwords: 1), entries: Self.unexpectedEntries
        ) { _, cursor in
            let i = await reads.next()
            guard i < pages.count else { return nil }
            #expect(cursor == (i == 0 ? nil : pages[i - 1].next))
            return pages[i]
        }
        #expect(await reads.count == 3)
        #expect(index.entry(named: "Ark")?.title == "Ark")
        #expect(index.isTruncated)
    }

    @Test func loadMergesSensesOnlyDictionariesAcrossEntryPages() async throws {
        let legacy = LampDictionarySource(moduleID: "legacy", name: "Legacy", isHeadword: true, hasArticles: false)
        let articles = try dictionaryPages(["Ark"])
        let pages = try dictionaryEntryPages(["Árk", "G26", "Zion"])
        let reads = Reads()
        let index = try await Index.load([words, legacy], entries: { source, cursor in
            #expect(source == legacy)
            let i = await reads.next()
            guard i < pages.count else { return nil }
            #expect(cursor == (i == 0 ? nil : pages[i - 1].next))
            return pages[i]
        }) { source, _ in
            #expect(source == words)
            return articles[0]
        }
        #expect(await reads.count == 3)
        #expect(index.unreadable.isEmpty)
        #expect(index.sections.map(\.id) == ["A", "Z"])
        #expect(index.entry(named: "ark")?.headwords.map(\.moduleID) == ["words", "legacy"])
        #expect(index.entry(named: "Zion")?.title == "Zion")
    }

    @Test func cancellationStopsBeforeAnotherPage() async throws {
        let pages = try dictionaryPages(["Ark", "Ash"])
        let reads = Reads()
        let task = Task {
            try await Index.load([words], entries: Self.unexpectedEntries) { _, cursor in
                _ = await reads.next()
                withUnsafeCurrentTask { $0?.cancel() }
                return cursor == nil ? pages[0] : pages[1]
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await reads.count == 1)
        await #expect(throws: CancellationError.self) {
            try await Index.load([words], entries: Self.unexpectedEntries) { _, _ in throw CancellationError() }
        }
    }

    @Test func failedAndMissingSourcesLoseEvenTheirEarlierPages() async throws {
        enum Failure: Error { case damaged }
        let pages = try dictionaryPages(["Ark", "Ash"])
        let absent = LampDictionarySource(moduleID: "absent", name: "Absent", isHeadword: true)
        let index = try await Index.load(
            [other, absent, words], limits: .init(headwords: 2), entries: Self.unexpectedEntries
        ) { source, cursor in
            if source == absent { return nil }
            if source == words { return pages[1] }
            if cursor != nil { throw Failure.damaged }
            return pages[0]
        }
        #expect(index.unreadable == [other.id, absent.id])
        #expect(index.entry(named: "Ark") == nil)
        #expect(index.entry(named: "Ash")?.title == "Ash")
        #expect(!index.isTruncated)
    }
}
