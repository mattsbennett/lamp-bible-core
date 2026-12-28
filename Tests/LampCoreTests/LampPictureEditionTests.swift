import Foundation
import GRDB
@testable import LampCore
import LampModuleKit
import Testing

/// A bundled dictionary's edition with pictures: which files are offered,
/// when, and that one never goes in over an installed copy.
struct LampPictureEditionTests {
    private typealias Media = LampModuleMediaImportTests

    /// The made-up edition these tests install. Its address is never asked.
    private func edition(_ id: String) -> LampPictureEdition {
        LampPictureEdition(
            download: LampOfferedModule(
                id: id, name: "Words", abbreviation: id, version: "1",
                url: URL(string: "https://lamp.example/words.lamp")!, size: 1, sha256: "", refusedStorefronts: []
            ),
            pictureCount: 1
        )
    }

    /// `fixture`'s library, over a bundle holding these dictionaries.
    private func library(_ fixture: Media.Fixture, bundling dictionaries: [String]) throws -> LampLibrary {
        let bundle = fixture.root.appendingPathComponent("bundle.sqlite")
        let queue = try DatabaseQueue(path: bundle.path)
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE lexicons(id TEXT, name TEXT, language TEXT);
                """)
            for id in dictionaries {
                try db.execute(sql: "INSERT INTO lexicons VALUES (?, 'Bundled', 'en')", arguments: [id])
            }
        }
        try queue.close()
        return LampLibrary(rootURL: fixture.libraryRoot, bundledModulesArchiveURL: bundle)
    }

    /// The edition's file: the dictionary `id`, carrying the picture it names.
    private func download(_ id: String, _ fixture: Media.Fixture) throws -> URL {
        try fixture.carrying(DictionaryMediaFixture.lamp(id: id, in: fixture.root), files: [("one.png", Media.one)])
    }

    /// Every file an install writes, by its path in the library.
    private func installed(_ fixture: Media.Fixture) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for folder in ["Databases", "Media", "Modules"] {
            let url = fixture.libraryRoot.appendingPathComponent(folder)
            for path in (try? FileManager.default.subpathsOfDirectory(atPath: url.path)) ?? [] {
                files["\(folder)/\(path)"] = try? Data(contentsOf: url.appendingPathComponent(path))
            }
        }
        return files
    }

    // MARK: What is offered

    @Test func theEditionsArePinnedAndOfferedEverywhere() {
        let pins: [(id: String, pictures: Int, size: Int64, sha256: String)] = [
            ("ubs_fauna", 153, 64_074_375, "1841587c9bd4edf3580e5077e31087fd188fd6004a088fdf94a0ca913c8fd194"),
            ("ubs_flora", 198, 104_316_480, "105bcd8ee5b59f0e386e5f2ee551b4efe21ad7ed22600b38e24c9608c6416719"),
            ("ubs_realia", 282, 109_271_542, "bae20122e579be2ed06ed605ce945ef4ac04fe7982f5112a04c89d83312d3535"),
        ]
        #expect(LampPictureEdition.all.map(\.moduleID) == pins.map(\.id))
        for (edition, pin) in zip(LampPictureEdition.all, pins) {
            #expect(edition.download.url.absoluteString
                == "https://github.com/mattsbennett/lamp-bible-web/releases/download/ubs-handbook-pictures-1/\(pin.id)-with-pictures.lamp")
            #expect(edition.pictureCount == pin.pictures)
            #expect(edition.download.size == pin.size)
            #expect(edition.download.sha256 == pin.sha256)
            #expect(edition.download.refusedStorefronts.isEmpty)
            #expect(LampPictureEdition.named(pin.id) == edition)
            #expect(LampPictureEdition.named(pin.id.uppercased()) == nil)
        }
    }

    /// `all` is what Bibles lists, and it asks each one's storefront.
    @Test func thePictureEditionsAreNotAmongTheOfferedTranslations() {
        #expect(LampOfferedModule.all == [.kjv])
    }

    @Test(arguments: [
        (id: "words", bundled: ["Others", "words"], installed: ["Others"], offered: true),
        (id: "words", bundled: ["words"], installed: ["words"], offered: false),
        (id: "words", bundled: [], installed: ["words"], offered: false),
        (id: "words", bundled: [], installed: [], offered: false),
        // An ID is its exact bytes: another case, or another Unicode
        // spelling of the same letters, is another dictionary.
        (id: "words", bundled: ["Words"], installed: [], offered: false),
        (id: "words", bundled: ["words"], installed: ["Words"], offered: true),
        (id: "caf\u{E9}", bundled: ["cafe\u{301}"], installed: [], offered: false),
        (id: "caf\u{E9}", bundled: ["caf\u{E9}"], installed: ["cafe\u{301}"], offered: true),
    ])
    func anEditionIsOfferedOnlyOverTheBundledCopyAlone(
        id: String, bundled: [String], installed: [String], offered: Bool
    ) {
        #expect(edition(id).isOffered(bundledDictionaryIDs: bundled, installedDictionaryIDs: installed) == offered)
        let modules = bundled.map { LampInstalledModule(id: $0, kind: .dictionary, name: $0, isBundled: true) }
            + installed.map { LampInstalledModule(id: $0, kind: .dictionary, name: $0) }
        #expect(edition(id).isOffered(among: modules) == offered)
    }

    @Test func aModuleOfAnotherKindIsNotTheDictionary() {
        let dictionary = LampInstalledModule(id: "words", kind: .dictionary, name: "Words", isBundled: true)
        let bundledBook = LampInstalledModule(id: "words", kind: .book, name: "Words", isBundled: true)
        let installedBook = LampInstalledModule(id: "words", kind: .book, name: "Words")
        #expect(!edition("words").isOffered(among: [bundledBook]))
        #expect(edition("words").isOffered(among: [dictionary, installedBook]))
    }

    // MARK: Installing

    @Test func anEditionTakesTheBundledCopysPlaceAndPlacesItsPictures() async throws {
        let fixture = try Media.Fixture()
        defer { fixture.remove() }
        let library = try library(fixture, bundling: ["words"])
        #expect(try await edition("words").isOffered(among: library.installedModules()))

        let installation = try #require(
            try await library.installReporting(pictureEdition: edition("words"), from: download("words", fixture)))

        #expect(installation.media.files.map(\.outcome) == [.placed])
        let picture = fixture.libraryRoot.appendingPathComponent("Media/Dictionaries/words/one.png")
        #expect(try Data(contentsOf: picture) == Media.one)
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "map")?.media.map(\.filename) == ["one.png"])
        let modules = try await library.installedModules()
        #expect(modules.filter { $0.kind == .dictionary && $0.id == "words" }.map(\.isBundled) == [false])
        #expect(!edition("words").isOffered(among: modules))
    }

    /// The reader's own copy has other text and no pictures, so anything the
    /// edition put over it or beside it would show.
    @Test func anInstalledCopyIsLeftAsItIs() async throws {
        let fixture = try Media.Fixture()
        defer { fixture.remove() }
        let library = try library(fixture, bundling: ["words"])
        let own = try fixture.compiled(Data(#"""
            {"meta":{"schemaVersion":"3.1","id":"words","name":"My Words","type":"dictionary","keyType":"headword","language":"english"},
             "entries":[{"key":"own","lemma":"Own","blocks":[{"type":"paragraph","content":{"text":"The reader's own"}}]}]}
            """#.utf8), id: "words", in: "own")
        _ = try await library.install(from: own)
        let before = try installed(fixture)
        #expect(before.keys.contains { $0.hasSuffix(".lamp") } && before.keys.contains { $0.hasSuffix(".sqlite") })

        #expect(try await library.installReporting(
            pictureEdition: edition("words"), from: download("words", fixture)) == nil)
        #expect(try installed(fixture) == before)
    }

    /// Without its database it isn't listed, so the edition is offered, but
    /// the file is still the reader's.
    @Test func aCopyWhoseDatabaseIsLostIsLeftAsItIs() async throws {
        let fixture = try Media.Fixture()
        defer { fixture.remove() }
        let library = try library(fixture, bundling: ["words"])
        let own = try fixture.compiled(Data(#"""
            {"meta":{"schemaVersion":"3.1","id":"words","name":"My Words","type":"dictionary","keyType":"headword","language":"english"},
             "entries":[{"key":"own","lemma":"Own","blocks":[{"type":"paragraph","content":{"text":"The reader's own"}}]}]}
            """#.utf8), id: "words", in: "own")
        _ = try await library.install(from: own)
        let databases = fixture.libraryRoot.appendingPathComponent("Databases")
        for file in try FileManager.default.contentsOfDirectory(at: databases, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: file)
        }
        let before = try installed(fixture)
        #expect(before.keys.contains { $0.hasSuffix(".lamp") } && !before.keys.contains { $0.hasSuffix(".sqlite") })
        #expect(try await edition("words").isOffered(among: library.installedModules()))

        #expect(try await library.installReporting(
            pictureEdition: edition("words"), from: download("words", fixture)) == nil)
        #expect(try installed(fixture) == before)
    }

    /// Another library on the same folder, as another process has, installs
    /// one while the edition is being unpacked.
    @Test func aCopyInstalledMeanwhileFromElsewhereIsLeftAsItIs() async throws {
        let fixture = try Media.Fixture(), other = try Media.Fixture()
        defer { fixture.remove(); other.remove() }
        let own = try other.compiled(Data(#"""
            {"meta":{"schemaVersion":"3.1","id":"words","name":"My Words","type":"dictionary","keyType":"headword","language":"english"},
             "entries":[{"key":"own","lemma":"Own","blocks":[{"type":"paragraph","content":{"text":"The reader's own"}}]}]}
            """#.utf8), id: "words", in: "own")
        _ = try await other.library.install(from: own)
        let files = try installed(other), root = fixture.libraryRoot
        let edition = edition("words"), download = try download("words", fixture)
        let result = try await LampLibrary.$beforeInstallLock.withValue({
            for (path, data) in files {
                let url = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
            }
        }) {
            try await fixture.library.installReporting(pictureEdition: edition, from: download)
        }
        #expect(result == nil)
        #expect(try installed(fixture) == files)
        #expect(try await fixture.library.installedModules().map(\.name) == ["My Words"])
    }

    /// The phone reads its bundle elsewhere, so its library lists no bundled
    /// copy.
    @Test func anEditionInstallsInALibraryOpenedWithoutABundle() async throws {
        let fixture = try Media.Fixture()
        defer { fixture.remove() }
        #expect(try await fixture.library.installedModules().isEmpty)
        let installation = try #require(try await fixture.library.installReporting(
            pictureEdition: edition("words"), from: download("words", fixture)))
        #expect(installation.media.files.map(\.outcome) == [.placed])
        #expect(try await fixture.library.installedModules().map(\.id) == ["words"])

        let before = try installed(fixture)
        #expect(try await fixture.library.installReporting(
            pictureEdition: edition("words"), from: download("words", fixture)) == nil)
        #expect(try installed(fixture) == before)
    }

    /// Another Unicode spelling of the ID is another dictionary: it doesn't
    /// stop the install, and once both are here neither hides the other.
    @Test func onlyACopyWithExactlyThisIDStopsTheInstall() async throws {
        let fixture = try Media.Fixture()
        defer { fixture.remove() }
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        _ = try await fixture.library.install(from: download(decomposed, fixture))
        #expect(try await fixture.library.installReporting(
            pictureEdition: edition(composed), from: download(composed, fixture)) != nil)
        for id in [composed, decomposed] {
            #expect(try await fixture.library.installReporting(
                pictureEdition: edition(id), from: download(id, fixture)) == nil)
        }
    }

    /// Each file has the edition's name, so only what it holds refuses it.
    @Test(arguments: ["Others", "Words"])
    func aFileHoldingAnotherDictionaryInstallsNothing(id: String) async throws {
        let fixture = try Media.Fixture()
        defer { fixture.remove() }
        let library = try library(fixture, bundling: ["words"])
        let file = fixture.root.appendingPathComponent("renamed/words.lamp")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: download(id, fixture), to: file)
        await #expect(throws: LampLibraryError.moduleIdentifierMismatch(expected: "words", actual: id)) {
            try await library.installReporting(pictureEdition: edition("words"), from: file)
        }
        #expect(try installed(fixture).isEmpty)
    }

    @Test func aFileHoldingAnotherKindInstallsNothing() async throws {
        let fixture = try Media.Fixture()
        defer { fixture.remove() }
        let library = try library(fixture, bundling: ["words"])
        let json = Media.translation.replacingOccurrences(of: #""id":"T""#, with: #""id":"words""#)
        let file = try fixture.compiled(Data(json.utf8), id: "words", in: "translation")
        await #expect(throws: LampPortableModuleInspector.InspectionError.wrongKind(
            expected: .dictionary, actual: .translation)) {
            try await library.installReporting(pictureEdition: edition("words"), from: file)
        }
        #expect(try installed(fixture).isEmpty)
    }
}
