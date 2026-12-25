import Foundation
import Testing
@testable import LampCore

/// A slide's files asked in one place (record 0125): its blocks' and its
/// design's still, never its design's page, which stays in its writing's
/// workspace and doesn't sync; kept by the prune,
/// copied by an import, renamed by a writing's import, and held by a phone
/// with large files off.
struct LampPresentationSlideAssetPathsTests {
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-asset-paths-\(UUID().uuidString)")
        var library: URL { root.appendingPathComponent("Library") }
        var delivery: URL { root.appendingPathComponent("Workspace") }
        var store: LampPresentationDeckStore { .init(rootURL: library) }

        init() throws {
            try FileManager.default.createDirectory(at: store.assetsDirectoryURL, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: delivery.appendingPathComponent("Assets"), withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    /// A slide whose still only its design names, a picture block beside.
    private static func deck(still: String = "Assets/steps-3f9a.png") -> LampPresentationDeck {
        LampPresentationDeck(id: "d", title: "D", slides: [
            LampPresentationSlide(
                layout: .titleAndBody,
                blocks: [
                    .init(kind: .title, text: "Steps"),
                    .init(kind: .image, assetPath: "Assets/side.png", altText: "Side", video: "Assets/side.mp4"),
                ],
                design: .init(page: "Assets/steps.html", still: still, drawn: .init(with: "w"))
            ),
        ])
    }

    @Test func aSlidesFilesAreItsBlocksAndItsDesignsStillNotItsPage() {
        let slide = Self.deck().slides[0]
        #expect(slide.assetPaths == ["Assets/side.png", "Assets/side.mp4", "Assets/steps-3f9a.png"])
        #expect(Self.deck().referencedAssetNames == ["side.png", "side.mp4", "steps-3f9a.png"])
        // A still that isn't safe isn't drawn, so isn't named.
        #expect(!Self.deck(still: "../x.png").slides[0].assetPaths.contains("../x.png"))
        // Each follows a new name.
        let names = Dictionary(uniqueKeysWithValues: slide.assetPaths.map { ($0, "\($0)-new") })
        #expect(Self.deck().renamingAssets(names).slides[0].assetPaths == slide.assetPaths.map { "\($0)-new" })
    }

    @Test func thePruneKeepsAStillOnlyADesignNames() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for name in ["steps-3f9a.png", "side.png", "steps.html", "orphan.png"] {
            try Data(name.utf8).write(to: fixture.store.assetsDirectoryURL.appendingPathComponent(name))
        }
        try fixture.store.save(Self.deck())
        try fixture.store.pruneUnreferencedAssets()
        let kept = try FileManager.default.contentsOfDirectory(atPath: fixture.store.assetsDirectoryURL.path)
        #expect(Set(kept) == ["steps-3f9a.png", "side.png"])
    }

    @Test func anImportCopiesADesignsStillAndNotItsPage() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for name in ["steps-3f9a.png", "side.png", "side.mp4", "steps.html"] {
            try Data(name.utf8).write(to: fixture.delivery.appendingPathComponent("Assets/\(name)"))
        }
        let deck = Self.deck()
        var result = try fixture.store.stageAssets(from: fixture.delivery, referencedBy: deck)
        defer { result.discard() }
        #expect(try result.naming(deck) == deck)
        try result.place()
        #expect(result.imported == ["Assets/side.mp4", "Assets/side.png", "Assets/steps-3f9a.png"])
        #expect(result.missing.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.store.assetsDirectoryURL.appendingPathComponent("steps.html").path))
    }

    @Test func aPhoneWithLargeFilesOffHoldsADesignsStill() {
        let wanted = LampPresentationLargeAssets.wanted(decks: [Self.deck()], downloadsLarge: false, decksDownloadingLarge: [])
        #expect(wanted == ["side.png", "steps-3f9a.png"])
        #expect(LampPresentationLargeAssets.shouldFetch("steps-3f9a.png", decks: [Self.deck()], downloadsLarge: false, decksDownloadingLarge: []))
        #expect(!LampPresentationLargeAssets.largeNames(in: [Self.deck()]).contains("steps-3f9a.png"))
    }

    /// A writing's import stores a design's still under a name of the
    /// deck's own, as it stores a block's picture, and the slide names it.
    @Test func aWritingsImportRenamesADesignsStill() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-asset-paths-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Assets"), withIntermediateDirectories: true)
        try Data("# Steps\n\nWords.".utf8).write(to: folder.appendingPathComponent("steps.md"))
        var deck = Self.deck()
        deck.id = "talks/deck:steps"
        deck.slides[0].blocks.removeLast()
        try JSONEncoder().encode(deck).write(to: folder.appendingPathComponent("steps.lampdeck"))
        try Data("still bytes".utf8).write(to: folder.appendingPathComponent("Assets/steps-3f9a.png"))

        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items.flatMap(\.errors).isEmpty, "\(plan.items.flatMap(\.errors))")
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        let store = LampPresentationDeckStore(rootURL: library.rootURL)
        let still = try #require(try store.deck(id: "talks/deck:steps")?.slides.first?.design?.still)
        #expect(still.hasPrefix("Assets/") && still.hasSuffix("-steps-3f9a.png") && still != "Assets/steps-3f9a.png")
        #expect(try Data(contentsOf: store.decksDirectoryURL.appendingPathComponent(still)) == Data("still bytes".utf8))
    }
}
