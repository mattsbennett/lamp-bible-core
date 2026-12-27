import Foundation
@testable import LampModuleKit
import Testing

/// Two devices that share a folder, where one's pass ended after a file went
/// up and before the settings bundle said so. A folder lists no revisions, so
/// the bundle's word is all either has of the file until one of them asks.
struct LampSyncFolderOverwriteTests {
    private static let path = "Highlights/mine.lamp"

    /// The device that sent it names it at its next pass. A settled pass asks
    /// nothing.
    @Test func aFileSentBeforeThePassEndedReachesTheOtherDevice() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let (mac, phone) = try await shared.withAnUnnamedWrite()

        #expect(try await mac.pass().failures.isEmpty)
        #expect(try shared.namedRevision() == shared.revision())
        #expect(mac.records.record(Self.path, in: mac.source)?.pendingRevision == nil)

        #expect(try await phone.pass().installed == [Self.path])
        #expect(try phone.held() == "one two")
        try await shared.expectNothingLeftToDo(mac, phone)
    }

    /// The bundle's stamp can be from a clock that runs ahead of this one.
    @Test func aSlowClockStillNamesTheFile() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let mac = try shared.device("Mac", clock: 1_000), phone = try shared.device("phone", clock: 9_000)
        try await shared.agree(phone, mac, on: "one")
        try mac.edit("one two")
        await mac.passEndingBeforeTheBundle()
        _ = try await mac.pass()
        #expect(try shared.namedRevision() == shared.revision())
    }

    /// Anything else in the folder is another device's, or an older copy that
    /// its bundle came before.
    @Test(arguments: ["one", "one three"])
    func anotherCopyThereIsNotNamed(copy: String) async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let (mac, _) = try await shared.withAnUnnamedWrite()
        let named = try shared.namedRevision()
        try shared.replace(with: copy)
        _ = try await mac.pass()
        #expect(try shared.namedRevision() == named)
    }

    /// The bundle there moved on, and its file is still to arrive.
    @Test func aWriteIsNotNamedOverANewerOne() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let (mac, _) = try await shared.withAnUnnamedWrite()
        let newer = try await shared.nameElsewhere("one two three", at: 5_000)
        _ = try await mac.pass()
        #expect(try shared.namedRevision() == newer)
    }

    /// Nor where another device names one as this pass goes.
    @Test func aWriteNamedMeanwhileStands() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let (mac, _) = try await shared.withAnUnnamedWrite()
        var newer: String?
        mac.store.beforeTheBundle = { newer = try await shared.nameElsewhere("one two three", at: 5_000) }
        _ = try await mac.pass()
        #expect(newer != nil)
        #expect(try shared.namedRevision() == newer)
    }

    /// Deleted here since, it isn't named again.
    @Test func aWriteDeletedSinceIsNotNamed() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let (mac, _) = try await shared.withAnUnnamedWrite()
        _ = try await mac.pass(deletingAt: mac.now())
        #expect(try shared.namedEntry()?.isMember == false)
    }

    /// Deleted here since, and changed by another device whose write the bundle
    /// names as newer: that file stays.
    @Test func aDeletionTakesNoNewerFile() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let (mac, _) = try await shared.withAnUnnamedWrite()
        let deleted = mac.now()
        try shared.replace(with: "one two three")
        mac.store.beforeTheBundle = { _ = try await shared.nameElsewhere("one two three", at: 5_000) }
        _ = try await mac.pass(deletingAt: deleted)
        #expect(try shared.file() == "one two three")
        #expect(try shared.namedRevision() == shared.revision())
    }

    /// A pass that isn't to sync the file asks nothing of it and names nothing.
    @Test(arguments: LeftOut.allCases) func aWriteThisPassLeavesOutIsNotAskedAfter(_ leftOut: LeftOut) async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let (mac, _) = try await shared.withAnUnnamedWrite()
        let named = try shared.namedRevision()
        mac.store.opened = []
        _ = try await mac.pass(leavingOut: leftOut)
        #expect(mac.store.opened == [])
        #expect(try shared.namedRevision() == named)
        // Once it is to be synced again, it is named.
        _ = try await mac.pass()
        #expect(try shared.namedRevision() == shared.revision() && named != shared.revision())
    }

    enum LeftOut: CaseIterable { case itsKind, withheld, refused, aDraft }

    /// Two devices, their folder, and what each has of one file.
    private struct Shared {
        let root: URL
        var folder: URL { root.appendingPathComponent("Shared", isDirectory: true) }

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-overwrite-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func device(_ name: String, clock: Int64 = 1_000) throws -> Device {
            try Device(root: root.appendingPathComponent(name, isDirectory: true), folder: folder, clock: clock)
        }

        func agree(_ first: Device, _ second: Device, on text: String) async throws {
            try first.edit(text)
            _ = try await first.pass()
            _ = try await second.pass()
            #expect(try second.held() == text)
            try await expectNothingLeftToDo(first, second)
        }

        /// Two devices that agreed on a file, one of which has since sent
        /// "one two" and named it nowhere.
        func withAnUnnamedWrite() async throws -> (mac: Device, phone: Device) {
            let mac = try device("Mac"), phone = try device("phone")
            try await agree(mac, phone, on: "one")
            try mac.edit("one two")
            await mac.passEndingBeforeTheBundle()
            try #require(try file() == "one two")
            return (mac, phone)
        }

        func replace(with text: String) throws {
            try Data(text.utf8).write(to: folder.appendingPathComponent(LampSyncFolderOverwriteTests.path))
        }

        /// A third device's bundle, naming its own copy of the file.
        func nameElsewhere(_ text: String, at time: Int64) async throws -> String {
            let revision = LampSyncDirectoryStore.revision(forDigest: LampSyncContentRevision.digest(for: Data(text.utf8)))
            _ = try await LampSyncSettingsStore.update(in: LampSyncDirectoryStore(root: folder)) { bundle in
                bundle.manifest = try bundle.manifest.recordingWrite(
                    LampSyncFolderOverwriteTests.path, revision: revision, replacing: nil, at: time
                )
            }
            return revision
        }

        func file() throws -> String? {
            let url = folder.appendingPathComponent(LampSyncFolderOverwriteTests.path)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try String(contentsOf: url, encoding: .utf8)
        }

        func revision() throws -> String? {
            try file().map { LampSyncDirectoryStore.revision(forDigest: LampSyncContentRevision.digest(for: Data($0.utf8))) }
        }

        func namedRevision() throws -> String? { try namedEntry()?.revision }

        func namedEntry() throws -> LampSyncLibraryManifest.Entry? {
            let bundle = try Data(contentsOf: folder.appendingPathComponent(LampSyncFolderLayout.bundlePath))
            return try LampSyncSettingsBundle.decode(bundle).manifest
                .entry(at: LampSyncFolderOverwriteTests.path)
        }

        /// A settled pass moves nothing, and opens no file but the bundle.
        func expectNothingLeftToDo(_ devices: Device..., sourceLocation: SourceLocation = #_sourceLocation) async throws {
            for device in devices { _ = try await device.pass() }
            let bundle = try Data(contentsOf: folder.appendingPathComponent(LampSyncFolderLayout.bundlePath))
            for device in devices {
                device.store.opened = []
                let outcome = try await device.pass()
                #expect(outcome.installed.isEmpty && outcome.uploaded.isEmpty && outcome.reconciled.isEmpty
                    && outcome.failures.isEmpty, sourceLocation: sourceLocation)
                #expect(device.store.opened.isEmpty, sourceLocation: sourceLocation)
            }
            #expect(
                try Data(contentsOf: folder.appendingPathComponent(LampSyncFolderLayout.bundlePath)) == bundle,
                sourceLocation: sourceLocation
            )
        }
    }

    private final class Device {
        let store: Store
        let file: URL
        let source: String
        let clock: Int64
        var passes: Int64 = 0
        var records = LampSyncFileRecords()

        init(root: URL, folder: URL, clock: Int64) throws {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            file = root.appendingPathComponent("mine.lamp")
            store = Store(folder: LampSyncDirectoryStore(root: folder))
            source = LampSyncFileRecords.folderSource(folder)
            self.clock = clock
        }

        func now() -> Int64 { clock + passes }

        func held() throws -> String? {
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            return try String(contentsOf: file, encoding: .utf8)
        }

        func edit(_ text: String) throws { try Data(text.utf8).write(to: file) }

        func pass(deletingAt deleted: Int64? = nil, leavingOut leftOut: LeftOut? = nil) async throws -> LampSyncBundlePass.Outcome {
            passes += 1
            if deleted != nil { try? FileManager.default.removeItem(at: file) }
            var gathered = LampSyncBundlePass.Gathered()
            if let text = try held() {
                gathered.local = [LampSyncLocalFile(
                    path: LampSyncFolderOverwriteTests.path, kind: .module(.highlights), url: file,
                    digest: LampSyncContentRevision.digest(for: Data(text.utf8))
                )]
            }
            if let deleted { gathered.deletedLocally = [LampSyncFolderOverwriteTests.path: deleted] }
            if leftOut != nil { gathered.local = [] }
            switch leftOut {
            case .withheld: gathered.withheld = [LampSyncFolderOverwriteTests.path]
            case .refused: gathered.refused = [LampSyncFolderOverwriteTests.path: "unreadable"]
            case .aDraft: gathered.isDraftPath = { $0 == LampSyncFolderOverwriteTests.path }
            case .itsKind, nil: break
            }
            let time = now()
            return try await LampSyncBundlePass(
                store: store, library: Library(file: file), source: source, now: { time }
            ).run(gathering: { gathered }, records: &records, plannedKinds: { _ in leftOut != .itsKind })
        }

        /// Stopped once the file went up.
        func passEndingBeforeTheBundle() async {
            store.refusesTheBundle = true
            await #expect(throws: Ended.self) { try await pass() }
            store.refusesTheBundle = false
        }
    }

    private struct Ended: Error {}

    /// Keeps one file, and merges by naming both copies.
    private struct Library: LampSyncPassLibrary {
        let file: URL

        func install(_ path: String, from url: URL) async throws -> String? {
            try Data(contentsOf: url).write(to: file)
            return nil
        }

        func reconcile(_ downloaded: [String: URL]) async throws -> [String: URL] {
            guard let theirs = downloaded[LampSyncFolderOverwriteTests.path] else { return [:] }
            let both = try [file, theirs].map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: " + ")
            try Data(both.utf8).write(to: file)
            return [LampSyncFolderOverwriteTests.path: file]
        }

        func deleteLocally(_ path: String) async throws { try FileManager.default.removeItem(at: file) }
    }

    /// The folder, with every file opened noted, and the pass ended at the
    /// bundle's write where a test asks.
    private final class Store: LampSyncRemoteStore {
        let folder: LampSyncDirectoryStore
        var opened: [String] = []
        var refusesTheBundle = false
        /// Runs once, as the bundle is about to be written.
        var beforeTheBundle: (() async throws -> Void)?

        init(folder: LampSyncDirectoryStore) { self.folder = folder }

        private func note(_ path: String) {
            if path != LampSyncFolderLayout.bundlePath { opened.append(path) }
        }

        func list(directory: String) async throws -> [LampSyncRemoteEntry]? { try await folder.list(directory: directory) }

        func read(path: String) async throws -> LampSyncRemoteFile? {
            note(path)
            return try await folder.read(path: path)
        }

        func read(path: String, into destination: URL) async throws -> LampSyncDownloadedFile? {
            note(path)
            return try await folder.read(path: path, into: destination)
        }

        func revision(path: String) async throws -> String? {
            note(path)
            return try await folder.revision(path: path)
        }

        func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path == LampSyncFolderLayout.bundlePath {
                if refusesTheBundle { throw Ended() }
                let before = beforeTheBundle
                beforeTheBundle = nil
                try await before?()
            }
            return try await folder.write(data, to: path, condition: condition)
        }

        func write(fileAt source: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            try await folder.write(fileAt: source, to: path, condition: condition)
        }

        func delete(path: String, condition: LampSyncWriteCondition) async throws {
            try await folder.delete(path: path, condition: condition)
        }
    }
}
