import Foundation
@testable import LampCore
import LampModuleKit
import Testing

@MainActor
struct LampSyncModulePictureTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let bytes = Data("map".utf8)

    enum Module: CaseIterable {
        case book, commentary, dictionary

        var id: String {
            switch self {
            case .book: "study"
            case .commentary: "john"
            case .dictionary: "words"
            }
        }

        var folder: String {
            switch self {
            case .book: "Books"
            case .commentary: "Commentaries"
            case .dictionary: "Dictionaries"
            }
        }

        var archive: String { "\(folder)/\(id).lamp" }

        var picture: String {
            switch self {
            case .book: "BookMedia/study/one.png"
            case .commentary: "CommentaryMedia/john/one.png"
            case .dictionary: "DictionaryMedia/words/one.png"
            }
        }

        func file(in root: URL) throws -> URL {
            switch self {
            case .book: try SyncModuleFixture.studyBook(in: root)
            case .commentary: try CommentaryFixture.lamp(id: id, pictures: ["one.png"], in: root)
            case .dictionary: try DictionaryMediaFixture.lamp(id: id, in: root)
            }
        }

        func local(in library: LampLibrary) -> URL {
            library.rootURL.appendingPathComponent("Media/\(folder)/\(id)/one.png")
        }
    }

    @discardableResult
    private func install(_ module: Module, in client: Client) async throws -> LampInstalledModule {
        let installed = try await client.library.install(from: module.file(in: client.root))
        let picture = module.local(in: client.library)
        try FileManager.default.createDirectory(at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: picture)
        return installed
    }

    @Test(arguments: Module.allCases)
    func removingAModuleDeletesItsOwnPictures(_ module: Module) async throws {
        let client = try Client()
        defer { client.remove() }
        try await install(module, in: client)
        try await client.library.remove(moduleID: module.id)
        #expect(!FileManager.default.fileExists(atPath: module.local(in: client.library).deletingLastPathComponent().path))
    }

    @Test func aPictureFolderAnotherInstalledModuleNamesIsKept() async throws {
        let client = try Client()
        defer { client.remove() }
        try await install(.book, in: client)
        _ = try await client.library.install(from: DictionaryMediaFixture.lamp(id: "Study", in: client.root))
        try await client.library.remove(moduleID: "study")
        #expect(try Data(contentsOf: Module.book.local(in: client.library)) == bytes)
    }

    @Test func anArchiveWithoutItsDatabaseCanStillShareTheFolder() async throws {
        let client = try Client()
        defer { client.remove() }
        try await install(.book, in: client)
        _ = try await client.library.install(from: DictionaryMediaFixture.lamp(id: "Study", in: client.root))
        let database = try #require(client.library.installedDatabaseURL(moduleID: "Study"))
        try FileManager.default.removeItem(at: database)
        try await client.library.remove(moduleID: "study")
        #expect(try Data(contentsOf: Module.book.local(in: client.library)) == bytes)
    }

    @Test func removingABookDoesNotFollowALinkAboveItsFolder() async throws {
        let client = try Client()
        defer { client.remove() }
        try await install(.book, in: client)
        let books = client.library.rootURL.appendingPathComponent("Media/Books")
        let other = client.root.appendingPathComponent("other")
        try FileManager.default.moveItem(at: books, to: other)
        try FileManager.default.createSymbolicLink(at: books, withDestinationURL: other)
        try await client.library.remove(moduleID: "study")
        #expect(try Data(contentsOf: other.appendingPathComponent("study/one.png")) == bytes)
    }

    @Test(arguments: Module.allCases)
    func anAbsentModulesPicturesAreNotFetched(_ module: Module) async throws {
        let client = try Client()
        defer { client.remove() }
        let store = client.store
        let revision = try await store.write(bytes, to: module.picture, condition: .ifAbsent)
        let manifest = try LampSyncLibraryManifest().recordingWrite(
            module.picture, revision: revision, replacing: nil, at: 1
        )
        try await store.seed(.init(manifest: manifest))
        store.forgetAsked()
        _ = try await client.pass()
        #expect(!store.asked.contains(module.picture))
        #expect(client.lastOutcome?.missing.isEmpty == true)
        #expect(client.lastOutcome?.tombstoned.isEmpty == true)
        #expect(client.lastOutcome?.failures.isEmpty == true)
        #expect(client.lastResult?.gaps.isEmpty == true)
        #expect(client.record(module.picture) == nil)
        #expect(!FileManager.default.fileExists(atPath: module.local(in: client.library).path))
    }

    @Test(arguments: Module.allCases)
    func aModuleInstalledThisPassGetsItsPictures(_ module: Module) async throws {
        let publisher = try Client()
        defer { publisher.remove() }
        try await install(module, in: publisher)
        _ = try await publisher.pass()
        let reader = try Client(sharing: publisher.store)
        defer { reader.remove() }
        let received = try await reader.pass()
        #expect(received.contains(module.archive))
        #expect(received.contains(module.picture))
        #expect(try Data(contentsOf: module.local(in: reader.library)) == bytes)
    }

    @Test func aRejectedBookDoesNotBringDownItsPictures() async throws {
        let client = try Client()
        defer { client.remove() }
        let store = client.store
        let book = Module.book
        let wrong = try DictionaryMediaFixture.lamp(id: book.id, in: client.root)
        let a = try await store.write(Data(contentsOf: wrong), to: book.archive, condition: .ifAbsent)
        let p = try await store.write(bytes, to: book.picture, condition: .ifAbsent)
        let manifest = try LampSyncLibraryManifest()
            .recordingWrite(book.archive, revision: a, replacing: nil, at: 1)
            .recordingWrite(book.picture, revision: p, replacing: nil, at: 1)
        try await store.seed(.init(manifest: manifest))
        store.forgetAsked()
        _ = try await client.pass()
        try #require(client.lastOutcome?.failures.contains { $0.contains(book.archive) } == true)
        #expect(!store.asked.contains(book.picture))
    }

    @Test(arguments: Module.allCases)
    func aRemovalDuringDownloadDoesNotRecreateThePictureFolder(_ module: Module) async throws {
        let publisher = try Client()
        defer { publisher.remove() }
        try await install(module, in: publisher)
        _ = try await publisher.pass()
        let reader = try Client(sharing: publisher.store)
        defer { reader.remove() }
        let library = reader.library
        publisher.store.beforeDownload(module.picture) {
            try await library.remove(moduleID: module.id)
        }
        _ = try await reader.pass()
        try #require(!publisher.store.isArmed(module.picture))
        #expect(try await library.installedModules().isEmpty)
        #expect(reader.record(module.picture) == nil)
        #expect(!FileManager.default.fileExists(atPath: module.local(in: library).deletingLastPathComponent().path))
    }

    @Test func aBookPictureCarriedByTheArchiveIsKept() async throws {
        let client = try Client()
        defer { client.remove() }
        let fixture = try LampModuleMediaImportTests.Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain")
        let file = try fixture.carrying(plain, files: [("two.png", bytes)])
        let archive = "Books/B.lamp"
        let picture = "BookMedia/B/two.png"
        let store = client.store
        let a = try await store.write(Data(contentsOf: file), to: archive, condition: .ifAbsent)
        let p = try await store.write(Data("other".utf8), to: picture, condition: .ifAbsent)
        let manifest = try LampSyncLibraryManifest()
            .recordingWrite(archive, revision: a, replacing: nil, at: 1)
            .recordingWrite(picture, revision: p, replacing: nil, at: 1)
        try await store.seed(.init(manifest: manifest))
        let received = try await client.pass()
        try #require(received.contains(archive))
        #expect(client.record(picture) == nil)
        #expect(try Data(contentsOf: client.library.rootURL.appendingPathComponent("Media/Books/B/two.png")) == bytes)
    }

    @Test(arguments: Module.allCases)
    func removalLeavesTheServersPicturesForAReinstall(_ module: Module) async throws {
        let client = try Client()
        defer { client.remove() }
        let installed = try await install(module, in: client)
        _ = try await client.pass()
        let store = client.store
        let archive = try #require(store.body(at: module.archive))
        try #require(store.body(at: module.picture) == bytes)
        let peer = try Client(sharing: store)
        defer { peer.remove() }
        _ = try await peer.pass()
        try #require(try Data(contentsOf: module.local(in: peer.library)) == bytes)

        let removed: Int64 = 4_000_000_000_000
        try LampSyncRemovedModules.record(
            installed, inLibraryAt: client.library.rootURL, at: Date(timeIntervalSince1970: Double(removed) / 1_000)
        )
        try await client.library.remove(moduleID: module.id)
        store.forgetAsked()
        _ = try await client.pass()
        #expect(client.lastOutcome?.tombstoned == [module.archive])
        #expect(!store.asked.contains(module.picture))
        let bundle = try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath)))
        #expect(bundle.manifest.entry(at: module.picture)?.isMember == true)
        #expect(store.body(at: module.picture) == bytes)
        _ = try await peer.pass()
        #expect(peer.lastOutcome?.deletedLocally == [module.archive])
        #expect(!FileManager.default.fileExists(atPath: module.local(in: peer.library).path))

        let picked = client.root.appendingPathComponent("\(module.id).lamp")
        try archive.write(to: picked)
        _ = try await LampLibrary.$fixedMilliseconds.withValue(removed + 1_000) {
            try await client.library.install(from: picked)
        }
        let received = try await client.pass()
        #expect(received.contains(module.picture))
        #expect(try Data(contentsOf: module.local(in: client.library)) == bytes)
    }
}
