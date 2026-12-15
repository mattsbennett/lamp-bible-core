import Foundation
import LampCore
import Testing

struct HighlightPassageTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    // Insert out of reference and offset order, with an exact tie across sets
    // whose names and IDs sort in the opposite order to the two row IDs.
    private func populate(_ library: LampLibrary) async throws -> [LampVerseHighlight] {
        func mark(_ id: String, _ ref: Int, _ start: Int, _ end: Int) async throws -> LampVerseHighlight {
            try await library.saveVerseHighlight(
                translationID: id == "other" ? "ESV" : "KJV", reference: ref,
                startOffset: start, endOffset: end, style: .underlineSolid, color: "#abcdef", setID: id
            )
        }
        let last = try await mark("a", 44_003_999, 0, 1)
        let laterStart = try await mark("z", 43_003_001, 3, 4)
        let laterEnd = try await mark("a", 43_003_001, 1, 7)
        let first = try await mark("z", 43_003_001, 1, 5)
        let tied = try await mark("a", 43_003_001, 1, 5)
        let other = try await mark("other", 43_003_001, 0, 1)
        let gap = try await mark("z", 43_004_001, 0, 1)
        return [other, first, tied, laterEnd, laterStart, gap, last]
    }

    @Test func passageReadsTranslationSetsThemesAndOrderedChapters() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let rows = try await populate(library)
        let z = try await library.saveHighlightSet(.init(id: "z", name: "Zulu", translationID: "KJV"))
        let a = try await library.saveHighlightSet(.init(id: "a", name: "alpha", translationID: "KJV"))
        let empty = try await library.saveHighlightSet(.init(id: "b", name: "Blank", translationID: "KJV"))
        let second = try await library.saveHighlightTheme(.init(
            setID: "a", color: "000000", style: .highlight, name: "Second"
        ))
        let first = try await library.saveHighlightTheme(.init(
            setID: "a", color: "ABCDEF", style: .underlineSolid, name: "first", description: "Study"
        ))
        let unused = try await library.saveHighlightTheme(.init(
            setID: "b", color: "000000", style: .highlight, name: "Unused"
        ))
        try await library.saveHighlightTheme(.init(
            setID: "other", color: "000000", style: .highlight, name: "Excluded"
        ))

        let passage = try await library.highlightPassage(translationID: "KJV", chapters: [(44, 3), (43, 3), (43, 3)])
        #expect(passage.sets.map(\.set) == [a, empty, z])
        #expect(passage.sets.map(\.themes) == [[first, second], [unused], []])
        #expect(passage.highlights == Array(rows[1...4]) + [rows[6]])
        let noChapters = try await library.highlightPassage(translationID: "KJVs", chapters: [])
        #expect(noChapters.sets == passage.sets)
        #expect(noChapters.highlights.isEmpty)
        let missing = try await library.highlightPassage(translationID: "missing", chapters: [(43, 3)])
        #expect(missing.sets.isEmpty && missing.highlights.isEmpty)
    }

    @Test func verseHighlightsIntersectFiltersAndOrderAcrossSets() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let rows = try await populate(library)
        #expect(try await library.verseHighlights(setIDs: nil, references: nil) == rows)
        #expect(try await library.verseHighlights(setIDs: ["a", "z"]) == Array(rows.dropFirst()))
        #expect(try await library.verseHighlights(references: [43_003_001]) == Array(rows.prefix(5)))
        let selected = try await library.verseHighlights(setIDs: ["z", "a"], references: [44_003_999, 43_003_001])
        #expect(selected == Array(rows[1...4]) + [rows[6]])
        #expect(try await library.verseHighlights(setIDs: ["z"], references: [44_003_999]).isEmpty)
        #expect(try await library.verseHighlights(setIDs: []).isEmpty)
        #expect(try await library.verseHighlights(references: []).isEmpty)
    }
}
