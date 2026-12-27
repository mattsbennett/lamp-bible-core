import Foundation
import GRDB
@testable import LampModuleKit
import LampTestSupport
import Testing
@_spi(Testing) @testable import LampCore

/// A sync folder that goes missing once this device has synced with it, as a
/// disk that isn't mounted does or iCloud Drive signed out of, and comes
/// back. Whole passes over a real library and a real folder.
@MainActor
struct LampSyncMissingFolderTests {
    private static let kept = "outline.md", removed = "notes.md"

    private final class Device {
        let root: URL
        let folder: URL
        let library: LampLibrary
        private let temporary = TemporaryDefaults("LampSyncMissingFolderTests.")
        var source: String { LampSyncFileRecords.folderSource(folder) }
        private var elsewhere: URL { root.appendingPathComponent("Elsewhere", isDirectory: true) }

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-missing-folder-\(UUID().uuidString)", isDirectory: true)
            folder = root.appendingPathComponent("Sync", isDirectory: true)
            library = LampLibrary(rootURL: root.appendingPathComponent("Library", isDirectory: true))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        func tearDown() {
            temporary.remove()
            try? FileManager.default.removeItem(at: root)
        }

        /// Runs once, as the next pass gathers what is here.
        var duringThePass: (() throws -> Void)?

        private func gathering() throws {
            let action = duringThePass
            duringThePass = nil
            try action?()
        }

        func pass() async throws -> LampSyncLibraryPass.Result {
            try await LampSyncLibraryPass(
                library: library, store: LampSyncDirectoryStore(root: folder), source: source, preferenceSource: source,
                workspace: root.appendingPathComponent("pass-\(UUID().uuidString)", isDirectory: true),
                defaults: temporary.defaults, defaultsDomain: temporary.name, deviceName: "Test device",
                syncsWorkspaceFiles: false, openWritings: { [self] in try? gathering(); return [] }
            ).run()
        }

        func folderGoes() throws { try FileManager.default.moveItem(at: folder, to: elsewhere) }

        var folderIsThere: Bool { FileManager.default.fileExists(atPath: folder.path) }

        func folderComesBack() throws {
            try FileManager.default.moveItem(at: elsewhere, to: folder)
        }

        private var documents: LampWritingDocumentStore {
            LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: library.rootURL))
        }

        func text(_ name: String) throws -> String? {
            try documents.documents(writingID: "w").first { $0.name == name }.map { String(decoding: $0.data, as: UTF8.self) }
        }

        func write(_ text: String, to name: String, replacing old: String? = nil) throws {
            try #require(try documents.write(
                Data(text.utf8), writingID: "w", name: name, replacing: old.map { Data($0.utf8) }
            ))
        }

        func remove(_ name: String) throws {
            try documents.remove(writingID: "w", name: name)
            let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: name)
            try LampSyncRemovedModules.update(inLibraryAt: library.rootURL) { $0.record(path, at: LampLibrary.nowMilliseconds()) }
        }

        func published(_ name: String) throws -> String? {
            let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: name)
            return (try? Data(contentsOf: folder.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
        }

        var records: LampSyncFileRecords.Source? {
            LampSyncFileRecords.load(fromLibraryAt: library.rootURL).sources[source]
        }
    }

    /// An edit and a deletion made while the folder was gone, or going, with a
    /// pass then: both reach the folder once it is back, and neither is undone.
    @Test(arguments: [false, true])
    func workDoneWhileTheFolderWasGoneReachesItOnceItIsBack(goesDuringThePass: Bool) async throws {
        let device = try Device()
        defer { device.tearDown() }
        try device.write("First", to: Self.kept)
        try device.write("Second", to: Self.removed)
        _ = try await device.pass()
        try #require(try device.published(Self.kept) == "First")
        try #require(try device.published(Self.removed) == "Second")

        if goesDuringThePass { device.duringThePass = device.folderGoes } else { try device.folderGoes() }
        try device.write("First, edited", to: Self.kept, replacing: "First")
        try device.remove(Self.removed)
        let agreed = device.records?.files
        await #expect(throws: LampSyncDirectoryStore.StoreError.missingRoot) { try await device.pass() }
        try #require(device.duringThePass == nil)
        #expect(!device.folderIsThere, "a folder made in its place would be taken for the library")
        #expect(device.records?.files == agreed)

        try device.folderComesBack()
        _ = try await device.pass()
        #expect(try device.text(Self.kept) == "First, edited")
        #expect(try device.published(Self.kept) == "First, edited")
        #expect(try device.text(Self.removed) == nil)
        #expect(try device.published(Self.removed) == nil)
    }

    /// What says this device has synced here, each alone.
    enum Witness: CaseIterable {
        /// A file agreed, with no pass finished: the first one stopped.
        case fileAgreed
        /// A pass finished, whose records have gone since.
        case passFinished
        /// A client's word for where its earlier store last finished a sync.
        case namedByTheClient
    }

    @Test(arguments: Witness.allCases)
    func anyWitnessKeepsAMissingFolderFromBeingMade(_ witness: Witness) async throws {
        let device = try Device()
        defer { device.tearDown() }
        try device.write("First", to: Self.kept)
        if witness == .namedByTheClient {
            try await device.library.mergePersonalDeletionLedger(.init(), lastSyncedAt: device.source)
        } else {
            _ = try await device.pass()
        }
        switch witness {
        case .fileAgreed:
            try await DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: device.library.rootURL).path).write { try LampSyncServersMet.forget($0) }
        case .passFinished:
            try LampSyncFileRecords().save(toLibraryAt: device.library.rootURL)
        case .namedByTheClient:
            break
        }
        #expect((device.records?.files.isEmpty == false) == (witness == .fileAgreed))
        let met = try await device.library.syncServersMet().servers
        #expect(met.contains { $0.source == device.source } == (witness != .fileAgreed))

        try device.folderGoes()
        await #expect(throws: LampSyncDirectoryStore.StoreError.missingRoot) { try await device.pass() }
        #expect(!device.folderIsThere)
    }

    /// A folder nobody has synced with is a new library, there or not.
    @Test(arguments: [false, true])
    func aFirstSyncIntoANewFolderStillWorks(isMade: Bool) async throws {
        let device = try Device()
        defer { device.tearDown() }
        if !isMade { try device.folderGoes() }
        try device.write("First", to: Self.kept)
        _ = try await device.pass()
        #expect(try device.published(Self.kept) == "First")
        #expect(try await device.pass().outcome.uploaded.isEmpty)
    }

    /// A folder emptied but there is not a missing one: it's sent everything
    /// again, as a server started over is.
    @Test func anEmptiedFolderIsSentEverythingAgain() async throws {
        let device = try Device()
        defer { device.tearDown() }
        try device.write("First", to: Self.kept)
        _ = try await device.pass()
        try device.folderGoes()
        try FileManager.default.createDirectory(at: device.folder, withIntermediateDirectories: false)
        _ = try await device.pass()
        #expect(try device.text(Self.kept) == "First")
        #expect(try device.published(Self.kept) == "First")
    }
}
