import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// An agent writing a deck cannot put files in the library, so it leaves them
/// beside the deck and Lamp brings them in. These cover what it will and will
/// not accept from that folder.
struct LampPresentationAssetDeliveryTests {
    private struct Fixture {
        let root: URL
        let library: URL
        let delivery: URL
        let store: LampPresentationDeckStore

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            library = root.appendingPathComponent("Library", isDirectory: true)
            delivery = root.appendingPathComponent("Workspace", isDirectory: true)
            store = LampPresentationDeckStore(rootURL: library)
            try FileManager.default.createDirectory(
                at: delivery.appendingPathComponent("Assets", isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        func write(_ name: String, _ contents: String) throws {
            try Data(contents.utf8).write(
                to: delivery.appendingPathComponent("Assets/\(name)")
            )
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        /// What an import does with the files, the deck saved in between.
        @discardableResult
        func bringIn(
            from folder: URL, referencedBy deck: LampPresentationDeck
        ) throws -> (imported: [String], missing: [String], deck: LampPresentationDeck) {
            var delivery = try store.stageAssets(from: folder, referencedBy: deck)
            defer { delivery.discard() }
            let named = try delivery.naming(deck)
            try delivery.place()
            return (delivery.imported, delivery.missing, named)
        }

        func stored() throws -> [String: String] {
            try FileManager.default.contentsOfDirectory(atPath: store.assetsDirectoryURL.path).reduce(into: [:]) {
                $0[$1] = String(decoding: try Data(contentsOf: store.assetsDirectoryURL.appendingPathComponent($1)), as: UTF8.self)
            }
        }
    }

    private func deck(referencing paths: [String]) -> LampPresentationDeck {
        LampPresentationDeck(title: "Assets", slides: paths.enumerated().map { index, path in
            LampPresentationSlide(layout: .image, blocks: [
                .init(kind: .image, assetPath: path, altText: "Picture \(index)"),
            ])
        })
    }

    @Test func bringsInTheImagesADeckNames() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("cover.png", "cover bytes")
        try fixture.write("unused.png", "not referenced")

        let result = try fixture.bringIn(
            from: fixture.delivery,
            referencedBy: deck(referencing: ["Assets/cover.png"])
        )

        #expect(result.imported == ["Assets/cover.png"])
        #expect(result.missing.isEmpty)
        let landed = fixture.library
            .appendingPathComponent("Presentations/Assets/cover.png")
        #expect(try Data(contentsOf: landed) == Data("cover bytes".utf8))
        // A file the deck never mentions is not swept into the library.
        #expect(!FileManager.default.fileExists(
            atPath: fixture.library.appendingPathComponent("Presentations/Assets/unused.png").path
        ))
    }

    @Test func bringsInAPicturesVideoAndKeepsItWhilePruning() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("still.jpg", "still bytes")
        try fixture.write("loop.mp4", "video bytes")
        var subject = deck(referencing: ["Assets/still.jpg"])
        subject.slides[0].blocks[0].video = "Assets/loop.mp4"

        let result = try fixture.bringIn(from: fixture.delivery, referencedBy: subject)
        #expect(result.imported == ["Assets/loop.mp4", "Assets/still.jpg"])
        #expect(subject.referencedAssetNames == ["still.jpg", "loop.mp4"])
        try fixture.store.save(subject)
        try fixture.store.pruneUnreferencedAssets()
        #expect(FileManager.default.fileExists(
            atPath: fixture.library.appendingPathComponent("Presentations/Assets/loop.mp4").path
        ))
    }

    @Test func reportsAnImageThatWasNeverDelivered() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try fixture.bringIn(
            from: fixture.delivery,
            referencedBy: deck(referencing: ["Assets/absent.png"])
        )
        #expect(result.imported.isEmpty)
        #expect(result.missing == ["Assets/absent.png"])
    }

    @Test func replacesAnImageWhoseBytesChanged() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let subject = deck(referencing: ["Assets/cover.png"])
        try fixture.write("cover.png", "first")
        try fixture.bringIn(from: fixture.delivery, referencedBy: subject)
        try fixture.write("cover.png", "second")
        try fixture.bringIn(from: fixture.delivery, referencedBy: subject)

        let landed = fixture.library.appendingPathComponent("Presentations/Assets/cover.png")
        #expect(try Data(contentsOf: landed) == Data("second".utf8))
    }

    @Test func refusesAPathThatClimbsOutOfTheDeliveredFolder() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let secret = fixture.root.appendingPathComponent("secret.txt")
        try Data("private".utf8).write(to: secret)

        // The validator refuses these too, but the copier must not depend on
        // having been validated.
        let result = try fixture.bringIn(
            from: fixture.delivery,
            referencedBy: deck(referencing: ["Assets/../../secret.txt"])
        )
        #expect(result.imported.isEmpty)
        #expect(!FileManager.default.fileExists(
            atPath: fixture.library.appendingPathComponent("Presentations/secret.txt").path
        ))
    }

    @Test func doesNotFollowASymbolicLinkOutOfTheFolder() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let secret = fixture.root.appendingPathComponent("secret.txt")
        try Data("private".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(
            at: fixture.delivery.appendingPathComponent("Assets/link.txt"),
            withDestinationURL: secret
        )

        let result = try fixture.bringIn(
            from: fixture.delivery,
            referencedBy: deck(referencing: ["Assets/link.txt"])
        )
        #expect(result.imported.isEmpty)
        #expect(result.missing == ["Assets/link.txt"])
    }

    @Test func doesNotReadThroughASymbolicLinkInAnAssetParent() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let outside = fixture.root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("private".utf8).write(to: outside.appendingPathComponent("photo.jpg"))
        let assets = fixture.delivery.appendingPathComponent("Assets")
        try FileManager.default.removeItem(at: assets)
        try FileManager.default.createSymbolicLink(at: assets, withDestinationURL: outside)
        let result = try fixture.bringIn(
            from: fixture.delivery, referencedBy: deck(referencing: ["Assets/photo.jpg"])
        )
        #expect(result.imported.isEmpty)
        #expect(result.missing == ["Assets/photo.jpg"])
    }

    /// By another deck, by one this Lamp can't read, or by a version kept
    /// beside a deck, this one's own too.
    @Test(arguments: ["other.lampdeck", "later.lampdeck", "mine.lampdeck.kept", "mine.lampdeck.kept-2"])
    func aPictureShownElsewhereKeepsItsNameAndTheNewOneTakesItsOwn(shownBy file: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var mine = deck(referencing: ["Assets/cover.png", "Assets/map.png"])
        mine.id = "mine"
        try fixture.write("cover.png", "theirs")
        try fixture.write("map.png", "map")
        try fixture.bringIn(from: fixture.delivery, referencedBy: mine)
        try fixture.store.save(mine)
        var other = deck(referencing: ["Assets/cover.png"])
        other.id = "other"
        let bytes = file == "later.lampdeck"
            ? Data(#"{"id":"later","slides":[{"layout":"unheardOf","picture":"Assets\/cover.png"}]}"#.utf8)
            : try fixture.store.encoded(other)
        try bytes.write(to: fixture.store.decksDirectoryURL.appendingPathComponent(file))

        try fixture.write("cover.png", "mine")
        try fixture.write("map.png", "new map")
        let named = try fixture.bringIn(from: fixture.delivery, referencedBy: mine).deck
        let own = "cover-\(LampSyncContentRevision.digest(for: Data("mine".utf8)).prefix(12)).png"
        #expect(named.slides.flatMap(\.assetPaths) == ["Assets/\(own)", "Assets/map.png"])
        #expect(try fixture.stored() == ["cover.png": "theirs", own: "mine", "map.png": "new map"])
        // Delivered again, it changes nothing.
        #expect(try fixture.bringIn(from: fixture.delivery, referencedBy: mine).deck == named)
        #expect(try fixture.stored().count == 3)
    }

    /// Every kind of file a slide names follows a new name.
    @Test func eachFileASlideNamesIsRenamed() {
        var subject = deck(referencing: ["Assets/still.jpg"])
        subject.slides[0].blocks[0].video = "Assets/loop.mp4"
        subject.slides[0].blocks.append(.init(kind: .image, clip: .init(source: "Assets/talk.mp4")))
        let names = Dictionary(uniqueKeysWithValues: subject.slides[0].assetPaths.map { ($0, "Assets/new-\($0.dropFirst(7))") })
        #expect(Set(names.values) == ["Assets/new-still.jpg", "Assets/new-loop.mp4", "Assets/new-talk.mp4"])
        #expect(subject.renamingAssets(names).slides[0].assetPaths == subject.slides[0].assetPaths.map { names[$0] })
    }

    /// A deck that is then refused leaves the library's pictures alone, and
    /// nothing behind.
    @Test func nothingInTheLibraryChangesBeforeTheFilesArePlaced() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let subject = deck(referencing: ["Assets/cover.png", "Assets/new.png"])
        try fixture.write("cover.png", "first")
        try fixture.bringIn(from: fixture.delivery, referencedBy: subject)
        try fixture.write("cover.png", "second")
        try fixture.write("new.png", "new")
        var delivery = try fixture.store.stageAssets(from: fixture.delivery, referencedBy: subject)
        #expect(try delivery.naming(subject) == subject)
        // What is checked before the save is what was delivered.
        #expect(try delivery.url(forAssetPath: "Assets/cover.png").map { try Data(contentsOf: $0) } == Data("second".utf8))
        #expect(try fixture.stored() == ["cover.png": "first"])
        delivery.discard()
        #expect(try fixture.stored() == ["cover.png": "first"])
        let staging = fixture.library.appendingPathComponent(LampSyncLibrarySide.stagingFolderName)
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }
}
