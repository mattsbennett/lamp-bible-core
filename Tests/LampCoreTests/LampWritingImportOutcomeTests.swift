import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// What became of each row of an import, and the deck facts a review shows.
///
/// On 2026-12-07 an agent imported fifteen talks and every deck failed, but
/// what it read back said the writings were in the library, and the Mac said
/// one sentence. Each row now says what became of it, in its own words: a
/// deck left out because its writing was left unticked is not "changed in
/// Lamp".
struct LampWritingImportOutcomeTests {
    private let onePixelPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-import-outcomes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func write(_ text: String, to path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func picture(_ path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try onePixelPNG.write(to: url)
    }

    private func deckJSON(_ deck: LampPresentationDeck) throws -> String {
        String(decoding: try JSONEncoder().encode(deck), as: UTF8.self)
    }

    private func titleDeck(id: String, title: String) throws -> String {
        try deckJSON(LampPresentationDeck(id: id, title: title, slides: [
            LampPresentationSlide(layout: .title, blocks: [.init(kind: .title, text: title)]),
        ]))
    }

    @Test func eachRowOfThePlanSaysWhatBecameOfItAndWhy() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))

        // In Lamp already, as the file has it.
        try write("# The Flood\n\nForty days.", to: "flood.md", in: folder)
        let earlier = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try await library.applyWritingImport(earlier, selecting: Set(earlier.items.map(\.id)))

        // Chosen with its deck and a picture: both arrive.
        try write("# The Days of Noah\n\n![The ark](ark.png)", to: "noah.md", in: folder)
        try picture("ark.png", in: folder)
        try write(try titleDeck(id: "noah-deck", title: "Noah"), to: "noah.lampdeck", in: folder)
        // Its deck chosen, the writing left unticked.
        try write("# The Days of Lot\n\nRemember.", to: "lot.md", in: folder)
        try write(try titleDeck(id: "lot-deck", title: "Lot"), to: "lot.lampdeck", in: folder)
        // Chosen, and its picture changes after the plan: it fails, and its
        // deck with it.
        try write("# Journeys\n\n![The journeys](map.png)", to: "map.md", in: folder)
        try picture("map.png", in: folder)
        try write(try titleDeck(id: "map-deck", title: "Journeys"), to: "map.lampdeck", in: folder)
        // Written in Lamp after the plan: refused.
        try write("# Watch\n\nBe ready.", to: "watch.md", in: folder)
        // No text: rejected.
        try write("---\ntitle: \"Empty\"\n---\n", to: "empty.md", in: folder)

        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let row = Dictionary(plan.items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        try Data("not the picture planned".utf8).write(to: folder.appendingPathComponent("map.png"))
        let watch = try #require(row["talks/watch.md"])
        try await library.savePersonalDevotional(LampDevotional(
            id: watch.writingID, moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Watch", content: "Written in Lamp meanwhile."
        ))
        let unticked = try #require(row["talks/lot.md"]).id
        let result = try await library.applyWritingImport(
            plan, selecting: Set(plan.items.filter(\.canImport).map(\.id)).subtracting([unticked])
        )

        #expect(result.outcomes.map(\.item.id) == plan.items.map(\.id), "one per row, in the plan's order")
        let outcome = Dictionary(result.outcomes.map { ($0.item.path, $0) }, uniquingKeysWith: { first, _ in first })
        func said(_ path: String) -> (LampWritingImportOutcome.State?, String) {
            (outcome[path]?.state, outcome[path]?.reason ?? "")
        }

        #expect(said("talks/noah.md") == (.imported, "New in Lamp."))
        #expect(outcome["talks/noah.md"]?.counts == .init(media: 1))
        #expect(said("talks/noah.lampdeck") == (.imported, "New in Lamp."))
        #expect(outcome["talks/noah.lampdeck"]?.writingItemID == row["talks/noah.md"]?.id)
        #expect(outcome["talks/noah.lampdeck"]?.counts == .init(slides: 1, hiddenSlides: 0, pictures: 0))

        #expect(said("talks/flood.md") == (.unchanged, "Lamp already has it as the file has it."))

        #expect(said("talks/lot.md") == (.notChosen, "Left unticked in the review."))
        // Refused for what happened, not as a change made in Lamp.
        #expect(said("talks/lot.lampdeck").0 == .refused)
        #expect(said("talks/lot.lampdeck").1.hasPrefix("Its writing was left unticked and is not in Lamp"))

        #expect(said("talks/map.md").0 == .failed)
        #expect(said("talks/map.md").1.contains("changed after the plan"))
        #expect(said("talks/map.lampdeck").0 == .refused)
        #expect(said("talks/map.lampdeck").1.hasPrefix("Its writing was not imported"))

        #expect(said("talks/watch.md").0 == .refused)
        #expect(said("talks/watch.md").1.hasPrefix("Changed in Lamp after this import was planned"))

        #expect(said("talks/empty.md").0 == .rejected)
        #expect(said("talks/empty.md").1 == row["talks/empty.md"]?.errors.joined(separator: " "))

        // The lists older readers take stay as they were.
        #expect(result.imported.map(\.path).sorted() == ["talks/noah.lampdeck", "talks/noah.md"])
        #expect(result.refused.map(\.path).sorted() == ["talks/lot.lampdeck", "talks/map.lampdeck", "talks/watch.md"])
        #expect(result.failed.map(\.item.path) == ["talks/map.md"])
    }

    @Test func aDeckRowCountsItsSlidesAndWarnsOfSlidesThatAreOnlyAPicture() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Parables\n\nThe sower.", to: "parables.md", in: folder)
        for name in ["sower", "seed", "harvest"] {
            try picture("Assets/\(name).png", in: folder)
        }
        // A heading, then three slides that are a picture each, the last
        // hidden; no picture is described.
        let deck = LampPresentationDeck(id: "parables-deck", title: "Parables", slides: [
            LampPresentationSlide(layout: .title, blocks: [.init(kind: .title, text: "Parables")]),
            LampPresentationSlide(layout: .image, blocks: [.init(kind: .image, assetPath: "Assets/sower.png")]),
            LampPresentationSlide(layout: .image, blocks: [.init(kind: .image, assetPath: "Assets/seed.png")]),
            LampPresentationSlide(
                layout: .image, blocks: [.init(kind: .image, assetPath: "Assets/harvest.png")], isHidden: true
            ),
        ])
        try write(try deckJSON(deck), to: "parables.lampdeck", in: folder)

        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let row = try #require(plan.items.first { $0.kind == .deck })
        #expect(row.action == .create, "\(row.errors)")
        #expect(row.deck == LampWritingImportDeckSummary(
            id: "parables-deck", slides: 4, hiddenSlides: 1, pictures: 3, pictureOnlySlides: [2, 3, 4]
        ))
        #expect(row.warnings.contains(
            "3 of 4 slides show a picture and no words, so this deck may be pictures of its slides, whose words cannot be edited, re-themed or read aloud in Lamp."
        ), "\(row.warnings)")
        // The validator's warnings, not only its errors.
        #expect(row.warnings.contains { $0.hasPrefix("slides[1].blocks[0].altText: Describe the picture.") }, "\(row.warnings)")
        #expect(plan.report.items.contains { $0.deck?.pictureOnlySlides == [2, 3, 4] }, "an agent reads them too")

        // The general validator stays quiet about it: a photograph on a
        // slide of its own is a fine slide in Slide Studio.
        #expect(!LampPresentationDeckValidator.validate(deck).contains { $0.message.contains("no words") })

        let result = try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        let outcome = try #require(result.outcomes.first { $0.item.kind == .deck })
        #expect(outcome.counts == .init(slides: 4, hiddenSlides: 1, pictures: 3))
    }

    @Test func aSlideIsOnlyAPictureWhenNothingOnItIsWords() {
        let picture = LampPresentationBlock(kind: .image, assetPath: "Assets/a.png", altText: "A field")
        #expect(LampWritingImport.showsPictureOnly(LampPresentationSlide(layout: .image, blocks: [picture])))
        #expect(!LampWritingImport.showsPictureOnly(LampPresentationSlide(
            layout: .image, blocks: [picture, .init(kind: .caption, text: "The field")]
        )))
        var behind = picture
        behind.placement = .background
        #expect(!LampWritingImport.showsPictureOnly(LampPresentationSlide(
            layout: .image, blocks: [behind, .init(kind: .chart, text: "")]
        )), "a chart drawn over a picture")
        #expect(!LampWritingImport.showsPictureOnly(LampPresentationSlide(
            layout: .title, blocks: [.init(kind: .title, text: "   ")]
        )), "no picture, no words: an empty slide, not a picture")
        #expect(LampWritingImport.showsPictureOnly(LampPresentationSlide(
            layout: .image, blocks: [picture, .init(kind: .body, text: " \n ")]
        )))
        // Words the layout does not draw are not words on the slide: a
        // picture layout draws its heading, never a body.
        #expect(LampWritingImport.showsPictureOnly(LampPresentationSlide(
            layout: .image, blocks: [picture, .init(kind: .body, text: "The words of the slide")]
        )))
        #expect(!LampWritingImport.showsPictureOnly(LampPresentationSlide(
            layout: .image, blocks: [.init(kind: .title, text: "The field"), picture]
        )))
    }

    /// A writing the plan found as the file has it, changed or deleted in
    /// Lamp before Import is pressed, is not reported as unchanged.
    @Test func anUnchangedRowChangedBeforeImportIsNotReportedUnchanged() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        try write("# The Flood\n\nForty days.", to: "flood.md", in: folder)
        try write("# The Ark\n\nGopher wood.", to: "ark.md", in: folder)
        let earlier = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try await library.applyWritingImport(earlier, selecting: Set(earlier.items.map(\.id)))

        try write("# Rain\n\nIt began.", to: "rain.md", in: folder)
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let row = Dictionary(plan.items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(row["talks/flood.md"]?.action == .unchanged)
        let floodID = try #require(row["talks/flood.md"]).writingID
        let rainRow = try #require(row["talks/rain.md"]).id
        let flood = try #require(try await library.personalDevotional(id: floodID))
        try await library.savePersonalDevotional(flood.withContent("Edited in Lamp meanwhile."))
        let result = try await library.applyWritingImport(plan, selecting: [rainRow])

        let outcome = Dictionary(result.outcomes.map { ($0.item.path, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(outcome["talks/flood.md"]?.state == .refused)
        #expect(outcome["talks/flood.md"]?.reason.hasPrefix("Changed in Lamp after this import was planned, when it matched the file") == true)
        #expect(outcome["talks/ark.md"]?.state == .unchanged)
        #expect(outcome["talks/rain.md"]?.state == .imported)
    }

    /// A deck beside a writing that cannot be imported is rejected with it,
    /// and its row still counts its slides.
    @Test func aDeckBesideARejectedWritingStillCountsItsSlides() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        // A link to a verse that does not exist rejects the writing.
        try write("# Broken\n\nSee [the verse](lampbible://verse/1001099).", to: "broken.md", in: folder)
        try write(try titleDeck(id: "broken-deck", title: "Broken"), to: "broken.lampdeck", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items.map(\.action) == [.rejected, .rejected], "\(plan.items.map(\.errors))")
        #expect(plan.items.last?.deck?.slides == 1)
    }

    /// `a/b` and `a_b` are kept in one file. The one in Lamp stays, and
    /// nothing of the other goes in, its pictures included.
    @Test func aDeckWhoseFileHoldsAnotherDeckFailsAndSaysSo() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Easter Talk\n\nHe is risen.", to: "easter.md", in: folder)
        try picture("Assets/tomb.png", in: folder)
        try write(try deckJSON(LampPresentationDeck(id: "a/b", title: "Easter Talk", slides: [
            LampPresentationSlide(layout: .image, blocks: [.init(kind: .image, assetPath: "Assets/tomb.png", altText: "A tomb")]),
        ])), to: "easter.lampdeck", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let store = LampPresentationDeckStore(rootURL: library.rootURL)
        let mine = try store.save(LampPresentationDeck(id: "a_b", title: "Good Friday", slides: [
            LampPresentationSlide(layout: .title, blocks: [.init(kind: .title, text: "Good Friday")]),
        ]))
        let before = try Data(contentsOf: mine)

        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items.first { $0.kind == .deck }?.action == .create)
        let result = try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        let outcome = try #require(result.outcomes.first { $0.item.kind == .deck })
        #expect(outcome.state == .failed)
        #expect(outcome.reason
            == "“Easter Talk” wasn’t saved. Lamp would keep it in the same file as “Good Friday”, which was left as it is.")
        #expect(try Data(contentsOf: mine) == before)
        #expect(!FileManager.default.fileExists(atPath: store.assetsDirectoryURL.path))
    }

    @Test func thePictureOnlyWarningNamesTheSlidesAndIsStrongerForMostOfADeck() {
        func warning(_ slides: Int, _ numbers: [Int]) -> String? {
            LampWritingImport.pictureOnlyWarning(.init(
                id: "d", slides: slides, hiddenSlides: 0, pictures: numbers.count, pictureOnlySlides: numbers
            ))
        }
        #expect(warning(5, []) == nil)
        #expect(warning(5, [3]) == "Slide 3 shows a picture and no words. If the picture holds the slide\u{2019}s words, they cannot be edited, re-themed or read aloud in Lamp.")
        #expect(warning(5, [2, 4]) == "Slides 2 and 4 show a picture and no words. If the pictures hold the slides\u{2019} words, those words cannot be edited, re-themed or read aloud in Lamp.")
        #expect(warning(30, Array(1...10))?.hasPrefix("Slides 1, 2, 3, 4, 5, 6, 7, 8 and 2 more show") == true)
        #expect(warning(5, [1, 2, 3])?.hasPrefix("3 of 5 slides show a picture and no words, so this deck may be pictures of its slides") == true)
        #expect(warning(2, [1, 2])?.hasPrefix("Every slide shows a picture and no words") == true)
    }
}
