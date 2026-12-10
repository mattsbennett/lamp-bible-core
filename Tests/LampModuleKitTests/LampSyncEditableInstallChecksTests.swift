import Foundation
@testable import LampModuleKit
import Testing

/// The checks the apps run against their real passes, run here against
/// `LampSyncBundlePass` over a library of three kinds: one that keeps both
/// promises, and one that breaks each. Each check must pass the first and
/// fail the library that breaks its promise, or it checks nothing.
struct LampSyncEditableInstallChecksTests {
    private static let path = "Notes/notes.lamp"

    /// How the library answers an install.
    enum Answer: CaseIterable, Sendable {
        /// Its own export, unless the collection changed here during the
        /// pass or a change is waiting to go up: then the bytes that
        /// arrived, so the next pass publishes. As the iPhone's does.
        case keepsBothPromises
        /// Always the bytes that arrived.
        case theBytesThatArrived
        /// Always its own export.
        case itsOwnExport
        /// Never: its install fails, and the pass carries on.
        case fails
    }

    @Test(arguments: Answer.allCases)
    func anUnchangedInstallSendsNothing(_ answer: Answer) async throws {
        let device = Client(answer)
        defer { device.remove() }
        let checked = await outcome { try await LampSyncEditableInstallChecks.anUnchangedInstallSendsNothing(device.device) }
        #expect(checked == [.theBytesThatArrived: .sentAgain(Self.path), .fails: .notTakenIn(Self.path)][answer])
    }

    @Test(arguments: Answer.allCases)
    func anEditDuringAPassIsSent(_ answer: Answer) async throws {
        let device = Client(answer)
        defer { device.remove() }
        let checked = await outcome {
            try await LampSyncEditableInstallChecks.anEditDuringAPassIsSent(device.device) {
                device.store.beforeDownload[Self.path] = { device.library.items.insert("added here during the pass") }
            }
        }
        // A failed install is no failure here: the edit made during its
        // download has both sides changed on the next pass, which merges.
        #expect(checked == [.itsOwnExport: .notSent(Self.path)][answer])
        #expect(device.store.beforeDownload.isEmpty, "the edit was made, during a download")
    }

    @Test(arguments: Answer.allCases)
    func aPendingPublicationIsSent(_ answer: Answer) async throws {
        let device = Client(answer)
        defer { device.remove() }
        let checked = await outcome {
            try await LampSyncEditableInstallChecks.aPendingPublicationIsSent(device.device) {
                device.library.pending = true
            }
        }
        #expect(checked == [.itsOwnExport: .notSent(Self.path), .fails: .notTakenIn(Self.path)][answer])
    }

    /// Another device publishing over another device's copy spells it
    /// differently again, so even a store whose revisions come from the
    /// bytes sees a new file each time.
    @Test func aSecondPublicationIsOtherBytesAgain() async throws {
        let device = Client(.keepsBothPromises, contentAddressed: true)
        defer { device.remove() }
        try await LampSyncEditableInstallChecks.anUnchangedInstallSendsNothing(device.device)
        try await LampSyncEditableInstallChecks.anUnchangedInstallSendsNothing(device.device)
        let packed = try Library.packed(["a"])
        let once = try LampSyncEditableInstallChecks.respelled(packed, at: Self.path)
        #expect(try LampSyncEditableInstallChecks.respelled(once, at: Self.path) != once)
    }

    /// Another device's spelling differs from this one's only in the header
    /// field that names the SQLite that wrote it.
    @Test func anotherDevicesSpellingIsTheSameContentInOtherBytes() throws {
        let packed = try Library.packed(["a", "b"])
        let respelled = try LampSyncEditableInstallChecks.respelled(packed, at: Self.path)
        #expect(respelled != packed)
        let (mine, theirs) = (try LampZlib.decompress(packed), try LampZlib.decompress(respelled))
        #expect(mine.count == theirs.count)
        #expect((0..<mine.count).filter { mine[$0] != theirs[$0] }.allSatisfy { (96..<100).contains($0) })
        #expect(try Library.items(in: respelled) == ["a", "b"])
        #expect(throws: LampSyncEditableInstallChecks.Failure.notPacked(Self.path)) {
            try LampSyncEditableInstallChecks.respelled(try LampZlib.compress(Data("not SQLite".utf8)), at: Self.path)
        }
    }

    private func outcome(_ check: () async throws -> Void) async -> LampSyncEditableInstallChecks.Failure? {
        do {
            try await check()
            return nil
        } catch let failure as LampSyncEditableInstallChecks.Failure {
            return failure
        } catch {
            Issue.record("the check failed for another reason: \(error)")
            return nil
        }
    }

    // MARK: - A client

    /// A client holding one notes collection, with its server and records.
    private final class Client: @unchecked Sendable {
        let store = MemoryStore()
        let library: Library
        private var records = LampSyncFileRecords()
        private let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/sync/")!)

        init(_ answer: Answer, contentAddressed: Bool = false) {
            library = Library(answer)
            store.contentAddressed = contentAddressed
        }

        var device: LampSyncEditableInstallChecks.Device {
            .init(path: LampSyncEditableInstallChecksTests.path, store: store) { [self] in
                let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
                    .run(gathering: { [library] in try library.gather() }, records: &records)
                if outcome.uploaded.contains(LampSyncEditableInstallChecksTests.path) { library.pending = false }
                return Set(outcome.installed + outcome.reconciled)
            }
        }

        func remove() { library.remove() }
    }

    /// A notes collection merged on install and published as its own export.
    private final class Library: LampSyncPassLibrary, @unchecked Sendable {
        let answer: Answer
        var items: Set<String> = ["a note made here"]
        /// A change made here waiting to go up.
        var pending = false
        private var gathered: String?
        private let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-install-checks-\(UUID().uuidString)", isDirectory: true)

        init(_ answer: Answer) {
            self.answer = answer
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: folder) }

        /// A SQLite file's first 100 bytes, saying the writer every
        /// published file says, then the items: enough of a `.lamp` for the
        /// checks to respell.
        static func packed(_ items: Set<String>) throws -> Data {
            var database = Data("SQLite format 3\u{0}".utf8)
            database.append(Data(count: 100 - database.count))
            withUnsafeBytes(of: LampPublishedSQLite.writerVersion.bigEndian) {
                database.replaceSubrange(96..<100, with: $0)
            }
            database.append(Data(items.sorted().joined(separator: "\n").utf8))
            return try LampZlib.compress(database)
        }

        static func items(in packed: Data) throws -> Set<String> {
            let text = String(decoding: try LampZlib.decompress(packed).dropFirst(100), as: UTF8.self)
            return Set(text.split(separator: "\n").map(String.init))
        }

        private func export() throws -> URL {
            let url = folder.appendingPathComponent("\(UUID().uuidString).lamp")
            try Self.packed(items).write(to: url)
            return url
        }

        func gather() throws -> LampSyncBundlePass.Gathered {
            let url = try export()
            let digest = try LampSyncContentRevision.digest(forFileAt: url)
            gathered = digest
            var held = LampSyncBundlePass.Gathered()
            held.local = [LampSyncLocalFile(path: LampSyncEditableInstallChecksTests.path, kind: .module(.notes), url: url, digest: digest)]
            return held
        }

        struct InstallFailed: Error {}

        func install(_ path: String, from url: URL) async throws -> String? {
            if answer == .fails { throw InstallFailed() }
            let editedDuringPass = try LampSyncContentRevision.digest(forFileAt: try export()) != gathered
            items.formUnion(try Self.items(in: Data(contentsOf: url)))
            let own = try LampSyncContentRevision.digest(forFileAt: try export())
            switch answer {
            case .keepsBothPromises: return editedDuringPass || pending ? nil : own
            case .theBytesThatArrived: return nil
            case .itsOwnExport: return own
            case .fails: return nil
            }
        }

        func reconcile(_ downloaded: [String: URL]) async throws -> [String: URL] {
            for url in downloaded.values { items.formUnion(try Self.items(in: Data(contentsOf: url))) }
            let url = try export()
            return downloaded.mapValues { _ in url }
        }

        func deleteLocally(_ path: String) async throws {}
    }

    /// A WebDAV server with strong revisions and conditional writes.
    private final class MemoryStore: LampSyncRemoteStore, @unchecked Sendable {
        private var bodies: [String: Data] = [:]
        private var revisions: [String: String] = [:]
        private var counter = 0
        /// Run once, before the next download of a path.
        var beforeDownload: [String: () -> Void] = [:]
        /// Revisions named by the bytes, as `LampSyncDirectoryStore`'s are.
        var contentAddressed = false

        func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
            let prefix = directory.hasSuffix("/") ? directory : directory + "/"
            let entries = bodies.keys.filter { $0.hasPrefix(prefix) }.sorted().map { path in
                LampSyncRemoteEntry(
                    path: path, name: String(path.dropFirst(prefix.count)), isDirectory: false,
                    revision: revisions[path], modifiedAt: nil, size: Int64(bodies[path]?.count ?? 0)
                )
            }
            return entries.isEmpty ? nil : entries
        }

        func read(path: String) async throws -> LampSyncRemoteFile? {
            bodies[path].map { LampSyncRemoteFile(data: $0, revision: revisions[path]) }
        }

        func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
            beforeDownload.removeValue(forKey: path)?()
            guard let file = try await read(path: path) else { return nil }
            try file.data.write(to: url, options: .atomic)
            return LampSyncDownloadedFile(url: url, revision: file.revision)
        }

        func revision(path: String) async throws -> String? { revisions[path] }

        func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            try await write(Data(contentsOf: url), to: path, condition: condition)
        }

        func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            switch condition {
            case .ifAbsent where bodies[path] != nil:
                throw LampSyncConditionalWrite.WriteError.conflict
            case .ifRevision(let expected) where revisions[path] != expected:
                throw LampSyncConditionalWrite.WriteError.conflict
            default: break
            }
            counter += 1
            bodies[path] = data
            revisions[path] = contentAddressed ? "\"\(LampSyncContentRevision.digest(for: data))\"" : "\"\(counter)\""
            return revisions[path]
        }

        func delete(path: String, condition: LampSyncWriteCondition) async throws {
            if case .ifRevision(let expected) = condition, revisions[path] != expected {
                throw LampSyncConditionalWrite.WriteError.conflict
            }
            bodies[path] = nil
            revisions[path] = nil
        }
    }
}
