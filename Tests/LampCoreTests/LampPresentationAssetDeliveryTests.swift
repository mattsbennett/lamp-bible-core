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

        /// What an import does with the files before it saves the deck.
        @discardableResult
        func bringIn(
            from folder: URL, referencedBy deck: LampPresentationDeck
        ) throws -> (imported: [String], missing: [String], deck: LampPresentationDeck) {
            let delivery = try store.stageAssets(from: folder, referencedBy: deck)
            defer { delivery.discard() }
            return (delivery.imported, delivery.missing, try delivery.place(for: deck, holding: { _ in }))
        }

        func staging() throws -> [String] {
            try FileManager.default.contentsOfDirectory(
                atPath: library.appendingPathComponent(LampSyncLibrarySide.stagingFolderName).path)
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

    /// Sync takes a picture as never changing under its name, and an undo or
    /// a draft can still show the old one.
    @Test func aPictureThatChangedHasANameOfItsOwn() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let subject = deck(referencing: ["Assets/cover.png", "Assets/map"])
        try fixture.write("cover.png", "first")
        try fixture.write("map", "map")
        #expect(try fixture.bringIn(from: fixture.delivery, referencedBy: subject).deck == subject)
        try fixture.store.save(subject)
        try fixture.write("cover.png", "second")
        try fixture.write("map", "new map")
        let named = try fixture.bringIn(from: fixture.delivery, referencedBy: subject).deck
        func own(_ bytes: String) -> String { String(LampSyncContentRevision.digest(for: Data(bytes.utf8)).prefix(12)) }
        let cover = "cover-\(own("second")).png", map = "map-\(own("new map"))"
        #expect(named.slides.flatMap(\.assetPaths) == ["Assets/\(cover)", "Assets/\(map)"])
        let stored = ["cover.png": "first", "map": "map", cover: "second", map: "new map"]
        #expect(try fixture.stored() == stored)
        // Delivered again, it changes nothing.
        #expect(try fixture.bringIn(from: fixture.delivery, referencedBy: subject).deck == named)
        #expect(try fixture.stored() == stored)
    }

    @Test func refusesAPathThatClimbsOutOfTheDeliveredFolder() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let secret = fixture.root.appendingPathComponent("secret.txt")
        try Data("private".utf8).write(to: secret)

        // The validator refuses these too, but the copier must not depend on
        // having been validated.
        let result = try fixture.store.stageAssets(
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

    /// A prune before the deck is saved would take them, so each name is
    /// given before a file has it.
    @Test func eachNameIsHeldBeforeItsFileGoesIn() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let subject = deck(referencing: ["Assets/cover.png", "Assets/map.png"])
        try fixture.write("cover.png", "first")
        try fixture.bringIn(from: fixture.delivery, referencedBy: deck(referencing: ["Assets/cover.png"]))
        try fixture.write("cover.png", "second")
        try fixture.write("map.png", "map")
        let delivery = try fixture.store.stageAssets(from: fixture.delivery, referencedBy: subject)
        defer { delivery.discard() }
        let own = "cover-\(LampSyncContentRevision.digest(for: Data("second".utf8)).prefix(12)).png"
        var held: [Set<String>] = [], stored: [Set<String>?] = []
        _ = try delivery.place(for: subject) {
            held.append($0)
            stored.append((try? fixture.stored()).map { Set($0.keys) })
        }
        #expect(held == [["cover.png", "map.png"], ["cover.png", "map.png", own]])
        #expect(stored == [["cover.png"], ["cover.png"]])
        #expect(try Set(fixture.stored().keys) == ["cover.png", "map.png", own])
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

    /// A deck the save would refuse brings nothing in, and leaves nothing
    /// behind.
    @Test func aDeckThatIsRefusedBringsNoPicturesIn() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var held = deck(referencing: ["Assets/cover.png"]), refused = held, invalid = held
        (held.id, refused.id, invalid.title) = ("a_b", "a/b", "")
        try fixture.write("cover.png", "first")
        try fixture.bringIn(from: fixture.delivery, referencedBy: held)
        try fixture.store.save(held)
        try fixture.write("cover.png", "second")
        for subject in [refused, invalid] {
            let delivery = try fixture.store.stageAssets(from: fixture.delivery, referencedBy: subject)
            // What is checked before the save is what was delivered.
            #expect(try delivery.url(forAssetPath: "Assets/cover.png").map { try Data(contentsOf: $0) } == Data("second".utf8))
            #expect(throws: LampPresentationDeckStoreError.self) { try delivery.place(for: subject, holding: { _ in }) }
            delivery.discard()
            #expect(try fixture.stored() == ["cover.png": "first"])
            #expect(try fixture.staging() == [])
        }
    }

    #if canImport(Darwin)
    /// Finder's Locked flag comes with a copy, which could then be neither
    /// moved into the library nor cleared away.
    @Test func aLockedPictureComesInUnlocked() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("cover.png", "cover")
        let source = fixture.delivery.appendingPathComponent("Assets/cover.png").path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: source)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: source) }
        try fixture.bringIn(from: fixture.delivery, referencedBy: deck(referencing: ["Assets/cover.png"]))
        #expect(try fixture.stored() == ["cover.png": "cover"])
        let landed = fixture.store.assetsDirectoryURL.appendingPathComponent("cover.png").path
        #expect(try FileManager.default.attributesOfItem(atPath: landed)[.immutable] as? Bool == false)
        #expect(try fixture.staging() == [])
    }
    #endif

    /// A stop in the middle of an import leaves its copies. The next launch
    /// takes them away, and none this process is using.
    @Test func whatAStopLeftGoesAtTheNextLaunch() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("cover.png", "cover")
        let subject = deck(referencing: ["Assets/cover.png"])
        let delivery = try fixture.store.stageAssets(from: fixture.delivery, referencedBy: subject)
        let mine = try fixture.staging()
        try #require(mine.count == 1)
        let folder = fixture.library.appendingPathComponent(LampSyncLibrarySide.stagingFolderName)
        let left = folder.appendingPathComponent("delivery-left")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try Data("left".utf8).write(to: left.appendingPathComponent("0-cover.png"))
        try Data("sync's".utf8).write(to: folder.appendingPathComponent("another"))
        #if canImport(Darwin)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: left.appendingPathComponent("0-cover.png").path)
        #endif
        fixture.store.removeLeftDeliveries()
        #expect(try Set(fixture.staging()) == Set(mine + ["another"]))
        // Nor is a copy on its way in left where nothing would look for it.
        nonisolated(unsafe) var staging: [[String]?] = []
        _ = try delivery.place(for: subject, holding: { _ in }, beforeMoving: { _ in staging.append(try? fixture.staging().sorted()) })
        #expect(staging == [(mine + ["another"]).sorted()])
        #expect(try fixture.stored() == ["cover.png": "cover"])
        delivery.discard()
        #expect(try fixture.staging() == ["another"])
    }
}
