import Foundation
import Testing
@testable import LampCore

struct LampPresentationAssetFilesTests {
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var store: LampPresentationDeckStore { .init(rootURL: root) }
        var assets: URL { store.assetsDirectoryURL }

        init() throws {
            try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        }

        func contents(_ name: String = "photo.jpg") throws -> String {
            String(decoding: try Data(contentsOf: assets.appendingPathComponent(name)), as: UTF8.self)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private func revision(_ content: String, at time: TimeInterval = 100) -> LampPresentationAssetRevision {
        .init(name: "photo.jpg", data: Data(content.utf8), modifiedAt: Date(timeIntervalSince1970: time))
    }

    @Test func tiedImageEditsConvergeRegardlessOfArrivalOrder() throws {
        let first = try Fixture(), second = try Fixture()
        defer { first.remove(); second.remove() }
        try LampPresentationAssetFiles.merge([revision("alpha"), revision("zeta")], into: first.assets)
        try LampPresentationAssetFiles.merge([revision("zeta"), revision("alpha")], into: second.assets)
        #expect(try first.contents() == "zeta")
        #expect(try second.contents() == "zeta")
        #expect(try !LampPresentationAssetFiles.merge([revision("zeta")], into: first.assets))
    }

    @Test func aNewerImageWinsEvenWhenItsBytesSortEarlier() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try LampPresentationAssetFiles.merge([revision("zeta")], into: fixture.assets)
        try LampPresentationAssetFiles.merge([revision("old", at: 90)], into: fixture.assets)
        #expect(try fixture.contents() == "zeta")
        try LampPresentationAssetFiles.merge([revision("alpha", at: 110)], into: fixture.assets)
        #expect(try fixture.contents() == "alpha")
        #expect(try fixture.assets.appendingPathComponent("photo.jpg")
            .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            == Date(timeIntervalSince1970: 110))
    }

    @Test func invalidNamesAndLinkedFilesCannotWriteOutsideTheAssetFolder() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let outside = fixture.root.appendingPathComponent("private.txt")
        try Data("keep".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: fixture.assets.appendingPathComponent("linked.jpg"), withDestinationURL: outside
        )
        let incoming = ["../private.txt", "/private.txt", "folder/photo.jpg", "linked.jpg"].map {
            LampPresentationAssetRevision(name: $0, data: Data("overwrite".utf8), modifiedAt: Date())
        }
        #expect(try !LampPresentationAssetFiles.merge(incoming, into: fixture.assets))
        #expect(try Data(contentsOf: outside) == Data("keep".utf8))
        try LampPresentationAssetFiles.prune(in: fixture.assets, referencedNames: [])
        #expect(try FileManager.default.destinationOfSymbolicLink(
            atPath: fixture.assets.appendingPathComponent("linked.jpg").path
        ) == outside.path)
    }

    @Test func pruningKeepsAllImagesWhenAStoredDeckCannotBeRead() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try LampPresentationAssetFiles.merge([revision("keep")], into: fixture.assets)
        try Data("damaged deck".utf8).write(
            to: fixture.store.decksDirectoryURL.appendingPathComponent("damaged.lampdeck")
        )
        #expect(throws: (any Error).self) { try fixture.store.pruneUnreferencedAssets() }
        #expect(try fixture.contents() == "keep")
    }

    /// The folder is listed before what to keep is read: a file made
    /// after the listing, as a holder makes one after recording its hold,
    /// isn't removed though nothing names it, and one listed that nothing
    /// names or keeps goes (record 0137).
    @Test func aPruneRemovesOnlyWhatItListedBeforeReadingWhatToKeep() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try LampPresentationAssetFiles.merge([revision("old")], into: fixture.assets)
        let late = fixture.assets.appendingPathComponent("late.jpg")
        var asked = 0
        try fixture.store.pruneUnreferencedAssets(keeping: {
            asked += 1
            try Data("late".utf8).write(to: late)
            return []
        })
        #expect(asked == 1)
        #expect(FileManager.default.fileExists(atPath: late.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.assets.appendingPathComponent("photo.jpg").path))
    }

    /// A path a slide draws by is kept on the main thread, not resolved
    /// again at each look; a link put in its way after it was resolved is
    /// still refused, once it is resolved again off the main thread a
    /// second on. What writes or checks a file resolves it afresh.
    @MainActor
    @Test func aLinkPutInAResolvedPathsWayIsRefusedAMomentLater() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Data("photo".utf8).write(to: fixture.assets.appendingPathComponent("photo.jpg"))
        let block = LampPresentationBlock(kind: .image, assetPath: "Assets/photo.jpg", altText: "P", placement: .background)
        #expect(fixture.store.drawnAssetURL(for: block) != nil)

        let outside = fixture.root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("private".utf8).write(to: outside.appendingPathComponent("photo.jpg"))
        try FileManager.default.removeItem(at: fixture.assets)
        try FileManager.default.createSymbolicLink(at: fixture.assets, withDestinationURL: outside)

        // What decides a file is there, or writes one, resolves afresh.
        #expect(fixture.store.assetURL(forAssetPath: "Assets/photo.jpg") == nil)

        try await Task.sleep(for: .seconds(1.2))
        var resolved = fixture.store.drawnAssetURL(for: block)
        for _ in 0..<200 where resolved != nil {
            try await Task.sleep(for: .milliseconds(50))
            resolved = fixture.store.drawnAssetURL(for: block)
        }
        #expect(resolved == nil, "still resolved through the link")
    }

    /// Two paths a `String` holds equal, a composed accent and a
    /// decomposed one, are kept apart: on a disk that keeps them apart
    /// they are two files.
    @MainActor
    @Test func pathsAreKeptByTheirBytes() {
        let resolutions = LampPresentationAssetPathResolutions()
        let composed = "Assets/caf\u{E9}.jpg", decomposed = "Assets/cafe\u{301}.jpg"
        #expect(composed == decomposed)
        let first = resolutions.url(of: composed, in: "/decks") { URL(fileURLWithPath: "/decks/composed.jpg") }
        let second = resolutions.url(of: decomposed, in: "/decks") { URL(fileURLWithPath: "/decks/decomposed.jpg") }
        #expect(first?.lastPathComponent == "composed.jpg")
        #expect(second?.lastPathComponent == "decomposed.jpg")
    }

    @Test func anAssetDirectoryLinkCannotBeReadMergedOrPruned() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let outside = fixture.root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let photo = outside.appendingPathComponent("photo.jpg")
        try Data("private".utf8).write(to: photo)
        try FileManager.default.removeItem(at: fixture.assets)
        try FileManager.default.createSymbolicLink(at: fixture.assets, withDestinationURL: outside)
        #expect(fixture.store.assetURL(forAssetPath: "Assets/photo.jpg") == nil)
        #expect(throws: (any Error).self) {
            try LampPresentationAssetFiles.merge([revision("overwrite")], into: fixture.assets)
        }
        #expect(throws: (any Error).self) {
            try fixture.store.pruneUnreferencedAssets()
        }
        #expect(try Data(contentsOf: photo) == Data("private".utf8))
    }
}
