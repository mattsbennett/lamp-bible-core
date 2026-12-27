import Foundation
@testable import LampModuleKit
import Testing

/// Two devices that share a folder, where one's pass ended after a file went
/// up and before the settings bundle said so. A folder lists no revisions, so
/// the bundle's word is all either has of the file until one of them asks.
struct LampSyncFolderOverwriteTests {
    private static let path = "Highlights/mine.lamp"

    /// How the pass that sent the file ended: stopped, so its records were
    /// saved, or killed, so they are the ones it began with.
    enum Ending: CaseIterable { case stopped, killed }

    @Test(arguments: Ending.allCases)
    func aFileSentBeforeThePassEndedReachesTheOtherDevice(ending: Ending) async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let mac = try shared.device("Mac"), phone = try shared.device("phone")
        try await shared.agree(mac, phone, on: "one")

        try mac.edit("one two")
        await mac.passEndingBeforeTheBundle(ending)
        #expect(try shared.file() == "one two")

        let settling = try await mac.pass()
        #expect(settling.failures.isEmpty)
        #expect(settling.installed.isEmpty, "its own file is no news to it")
        #expect(try shared.namedRevision() == shared.revision())
        #expect(mac.records.record(Self.path, in: mac.source)?.pendingRevision == nil)

        let fetching = try await phone.pass()
        #expect(fetching.installed == [Self.path])
        #expect(try phone.held() == "one two")
        try await shared.expectNothingLeftToDo(mac, phone)
    }

    @Test(arguments: Ending.allCases)
    func anEditOnTheOtherDeviceIsMergedThoughTheFirstNeverComesBack(ending: Ending) async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let mac = try shared.device("Mac"), phone = try shared.device("phone")
        try await shared.agree(mac, phone, on: "one")
        try mac.edit("one two")
        await mac.passEndingBeforeTheBundle(ending)

        try phone.edit("one three")
        let merging = try await phone.pass()
        #expect(merging.failures.isEmpty)
        #expect(try shared.file() == "one three + one two")
        #expect(try shared.namedRevision() == shared.revision())

        _ = try await mac.pass()
        #expect(try mac.held() == shared.file())
        #expect(try mac.held()?.contains("one three") == true)
        try await shared.expectNothingLeftToDo(mac, phone)
    }

    /// The bundle's stamp can be from a clock that runs ahead of this one.
    @Test func aSlowClockStillNamesTheFile() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let mac = try shared.device("Mac", clock: 9_000), phone = try shared.device("phone", clock: 1_000)
        try await shared.agree(mac, phone, on: "one")
        try mac.edit("one two")
        await mac.passEndingBeforeTheBundle(.stopped)

        try phone.edit("one three")
        _ = try await phone.pass()
        #expect(try shared.namedRevision() == shared.revision())
        _ = try await mac.pass()
        #expect(try mac.held() == "one three + one two")
        try await shared.expectNothingLeftToDo(mac, phone)
    }

    /// Both edits come out the same, so nothing goes up, and the bundle would
    /// never have been put right by a write.
    @Test func theSameEditMadeOnBothIsNamedWithoutAWrite() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let mac = try shared.device("Mac"), phone = try shared.device("phone")
        try await shared.agree(mac, phone, on: "one")
        try mac.edit("one two")
        await mac.passEndingBeforeTheBundle(.stopped)

        try phone.edit("one two")
        let outcome = try await phone.pass()
        #expect(outcome.uploaded.isEmpty && outcome.failures.isEmpty)
        #expect(try shared.namedRevision() == shared.revision())
        try await shared.expectNothingLeftToDo(mac, phone)
    }

    /// The file sent may have been replaced since, by a device whose own pass
    /// ended the same way.
    @Test func aThirdDevicesOverwriteOfItIsTakenOnce() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let mac = try shared.device("Mac"), phone = try shared.device("phone")
        try await shared.agree(mac, phone, on: "one")
        try mac.edit("one two")
        await mac.passEndingBeforeTheBundle(.stopped)
        try phone.edit("one three")
        await phone.passEndingBeforeTheBundle(.stopped)
        #expect(try shared.file() == "one three + one two")

        let taking = try await mac.pass()
        #expect(taking.installed == [Self.path])
        #expect(try shared.namedRevision() == shared.revision())
        try await shared.expectNothingLeftToDo(mac, phone)
    }

    /// Behind the bundle itself, a device takes the file without asking after
    /// it, and finds one the bundle doesn't name.
    @Test(arguments: [nil, "one two three"])
    func aDeviceBehindTheBundleNamesWhatItFinds(edit: String?) async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let mac = try shared.device("Mac"), phone = try shared.device("phone")
        try await shared.agree(mac, phone, on: "one")
        try mac.edit("one two")
        _ = try await mac.pass()
        try mac.edit("one two three")
        await mac.passEndingBeforeTheBundle(.stopped)

        if let edit { try phone.edit(edit) }
        let outcome = try await phone.pass()
        #expect(outcome.uploaded.isEmpty && outcome.failures.isEmpty)
        #expect(try phone.held() == "one two three")
        #expect(try shared.namedRevision() == shared.revision())
        try await shared.expectNothingLeftToDo(mac, phone)
    }

    /// Deleted where it was sent from, the copy sent is the one that goes.
    @Test func aFileDeletedAfterThePassEndedStaysDeleted() async throws {
        let shared = try Shared()
        defer { shared.remove() }
        let mac = try shared.device("Mac"), phone = try shared.device("phone")
        try await shared.agree(mac, phone, on: "one")
        try mac.edit("one two")
        await mac.passEndingBeforeTheBundle(.stopped)

        let deleting = try await mac.pass(deletingAt: mac.now())
        #expect(deleting.failures.isEmpty)
        #expect(try shared.file() == nil)
        let following = try await phone.pass()
        #expect(following.deletedLocally == [Self.path])
        #expect(try shared.file() == nil)
    }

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

        func file() throws -> String? {
            let url = folder.appendingPathComponent(LampSyncFolderOverwriteTests.path)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try String(contentsOf: url, encoding: .utf8)
        }

        func revision() throws -> String? {
            try file().map { LampSyncDirectoryStore.revision(forDigest: LampSyncContentRevision.digest(for: Data($0.utf8))) }
        }

        func namedRevision() throws -> String? {
            let bundle = try Data(contentsOf: folder.appendingPathComponent(LampSyncFolderLayout.bundlePath))
            return try LampSyncSettingsBundle.decode(bundle).manifest
                .entry(at: LampSyncFolderOverwriteTests.path)?.revision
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

        func pass(deletingAt deleted: Int64? = nil) async throws -> LampSyncBundlePass.Outcome {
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
            let time = now()
            return try await LampSyncBundlePass(
                store: store, library: Library(file: file), source: source, now: { time }
            ).run(gathering: { gathered }, records: &records)
        }

        func passEndingBeforeTheBundle(_ ending: Ending) async {
            let before = records
            store.refusesTheBundle = true
            await #expect(throws: Ended.self) { try await pass() }
            store.refusesTheBundle = false
            if ending == .killed { records = before }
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
            if refusesTheBundle, path == LampSyncFolderLayout.bundlePath { throw Ended() }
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
