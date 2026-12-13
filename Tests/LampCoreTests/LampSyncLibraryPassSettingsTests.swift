import Foundation
import LampModuleKit
import Testing
@testable import LampCore

@MainActor
struct LampSyncLibraryPassSettingsTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore

    @Test func theDefaultPublishesAndRemembersMacSettings() async throws {
        let client = try Client()
        defer { client.remove() }
        client.defaults.set("Charter", forKey: "reader.typeface")
        let result = try await LampSyncLibraryPass(
            library: client.library, store: client.store, source: client.source, preferenceSource: client.source,
            workspace: client.root, defaults: client.defaults, defaultsDomain: client.suiteName,
            deviceName: "Test Mac", syncsWorkspaceFiles: false
        ).run()
        let data = try #require(result.outcome.written?.bundle.macSettings)
        #expect(try LampPortableSettingsCodec.decode(data)["reader.typeface"] as? String == "Charter")
        #expect(client.defaults.dictionary(forKey: "sync.macSettings.bases")?[client.source] != nil)
        #expect(result.preferences != nil)
    }

    private final class Part: LampSyncLibraryPass.SettingsPart {
        var received: [LampSyncSettingsStore.Snapshot] = []
        var commits: [LampSyncSettingsStore.Snapshot] = []

        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) {
            received.append(snapshot)
        }

        func contribute(_ bundle: inout LampSyncSettingsBundle) {
            bundle.userSettings = received.last?.versions.first?.bundle.userSettings ?? Data("phone".utf8)
        }

        func committed(_ written: LampSyncSettingsStore.Snapshot) {
            commits.append(written)
        }
    }

    @Test func theClientPublishesOnlyItsOwnSettings() async throws {
        let client = try Client()
        defer { client.remove() }
        let original = LampSyncSettingsBundle(
            macSettings: Data("opaque to the phone".utf8),
            preferences: .init(fields: ["reader.fontSize": .init(value: .number(18), modifiedAt: 10)])
        )
        try await client.store.seed(original)
        let part = Part()
        _ = try await client.pass(settings: .client(part))
        let data = try #require(client.store.body(at: LampSyncFolderLayout.bundlePath))
        let written = try LampSyncSettingsBundle.decode(data)
        #expect(written.userSettings == Data("phone".utf8))
        #expect(written.macSettings == original.macSettings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(written.preferences) == encoder.encode(original.preferences))
        #expect(client.defaults.persistentDomain(forName: client.suiteName)?["reader.fontSize"] == nil)
    }

    @Test func receivePrecedesTheGatherAndOnlyTheWrittenRevisionIsCommitted() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.store.seed(.init())
        let part = Part()
        let opened = try #require(try await LampSyncSettingsStore.read(from: client.store))
        _ = try await client.pass(settings: .client(part), whileGathering: {
            #expect(part.received == [opened])
            #expect(part.commits.isEmpty)
        })
        let written = try #require(try await LampSyncSettingsStore.read(from: client.store))
        #expect(written.revision != opened.revision)
        #expect(part.received == [opened])
        #expect(part.commits == [written])
    }

    private struct WriteFailed: Error {}
    private final class FailingStore: MemoryStore, @unchecked Sendable {
        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path == LampSyncFolderLayout.bundlePath, case .ifRevision = condition { throw WriteFailed() }
            return try await super.write(data, to: path, condition: condition)
        }
    }

    @Test func aFailedBundleWriteDoesNotCommitThePart() async throws {
        let client = try Client(sharing: FailingStore())
        defer { client.remove() }
        try await client.store.seed(.init())
        let part = Part()
        await #expect(throws: WriteFailed.self) {
            _ = try await client.pass(settings: .client(part))
        }
        #expect(part.received.count == 1)
        #expect(part.commits.isEmpty)
    }

    /// With only opaque settings, joining the version leaves the current
    /// bundle equal. With a deletion, joining it must also survive the retry.
    @Test(arguments: [false, true])
    func aLateVersionReachesThePartBeforeResolution(withDeletion: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        try await store.seed(.init())
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.note, "a", at: 5)
        let version = LampSyncSettingsBundle(
            userSettings: Data("late".utf8), macSettings: Data("other Mac".utf8),
            preferences: .init(fields: ["reader.fontSize": .init(value: .number(24))]),
            personalDeletions: withDeletion ? try ledger.encoded() : nil
        )
        let part = Part()
        let bytes = try version.encoded()
        _ = try await client.pass(settings: .client(part), whileGathering: { store.arrive(bytes) })
        #expect(part.received.map(\.versions) == [[], [.init(bundle: version, revision: "late")]])
        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(part.commits == [written])
        #expect(written.versions.isEmpty)
        #expect(written.bundle.userSettings == version.userSettings)
        #expect(written.bundle.macSettings == nil)
        #expect(written.bundle.preferences.fields.isEmpty)
        #expect(written.bundle.personalDeletions == version.personalDeletions)
    }

    @Test func aVersionRestoringTheDeletedRevisionKeepsItsFile() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        let path = SyncModuleFixture.study.path
        let file = try SyncModuleFixture.study.file(in: client.root, content: "Restored")
        let revision = try #require(try await store.write(fileAt: file, to: path, condition: .ifAbsent))
        let deleted = try LampSyncLibraryManifest().removing(path, at: 10, revision: revision)
        let restored = try deleted.recordingWrite(path, revision: revision, replacing: nil, at: 11)
        try await store.seed(.init(manifest: deleted))
        store.arrive(try LampSyncSettingsBundle(manifest: restored).encoded())

        let installed = try await client.pass(settings: .client(Part()))

        #expect(installed.contains(path))
        #expect(client.lastOutcome?.reaped == [])
        #expect(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
        #expect(try store.body(at: path) == Data(contentsOf: file))
    }

    /// The retry takes the restoration into the bundle after the pass has
    /// planned a reap. The file still matches the revision it would delete.
    @Test(arguments: [false, true])
    func aRestorationDuringGatherKeepsTheFileAndRecord(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        let path = SyncModuleFixture.study.path
        let file = try SyncModuleFixture.study.file(in: client.root, content: "Restored")
        let revision = try #require(try await store.write(fileAt: file, to: path, condition: .ifAbsent))
        let deleted = try LampSyncLibraryManifest().removing(path, at: 10, revision: revision)
        let restored = try deleted.recordingWrite(path, revision: revision, replacing: nil, at: 11)
        try await store.seed(.init(manifest: deleted))
        let bytes = try LampSyncSettingsBundle(manifest: restored).encoded()
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: client.source, revision: revision)
        try records.save(toLibraryAt: client.library.rootURL)

        _ = try await client.pass(settings: macDefaults ? .macDefaults : .client(Part()), whileGathering: {
            // The Mac prepares from the current copy alone. Another device
            // resolves the conflict before the Mac prepares again.
            store.arrive(bytes, resolveAfterRead: macDefaults)
        })

        let outcome = try #require(client.lastOutcome)
        #expect(outcome.written?.bundle.manifest.entry(at: path)?.isMember == true)
        #expect(outcome.reaped.isEmpty)
        #expect(try store.body(at: path) == Data(contentsOf: file))
        #expect(client.record(path) == records.record(path, in: client.source))
    }

    @Test func aVersionOnlyDeletionRemovesTheNoteBeforePublication() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        let note = try #require(try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Deleted"))
        try await client.library.setPersonalVerseNote(reference: 1_001_002, content: "Kept")
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.note, note.id, at: 4_000_000_000_000)
        try await store.seed(.init())
        store.arrive(try LampSyncSettingsBundle(personalDeletions: ledger.encoded()).encoded())

        _ = try await client.pass(settings: .client(Part()))

        #expect(try await client.library.verseNotes(reference: 1_001_001).isEmpty)
        let published = try await client.reading("Notes/notes.lamp")
        #expect(try await published.verseNotes(reference: 1_001_001).isEmpty)
        #expect(try await published.verseNotes(reference: 1_001_002).first?.content == "Kept")
    }

    @Test func aRemovedVersionPreparesThePartAgain() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        try await store.seed(.init())
        let version = LampSyncSettingsBundle(userSettings: Data("gone".utf8))
        store.arrive(try version.encoded())
        let part = Part()

        _ = try await client.pass(settings: .client(part), whileGathering: { store.disappear() })

        #expect(part.received.map(\.versions) == [[.init(bundle: version, revision: "late")], []])
        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(written.bundle.userSettings == Data("phone".utf8))
        #expect(part.commits == [written])
    }

    @Test(arguments: [false, true], [false, true])
    func decksOffPreservesTheCurrentLedgerThroughResolution(macDefaults: Bool, hasLedger: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        var decks = LampPresentationDeckDeletionLedger()
        decks.record("sunday", at: Date(timeIntervalSince1970: 1_000))
        // Whitespace makes even a lossless re-encoding visible.
        let original = hasLedger ? try decks.encoded() + Data("  ".utf8) : nil
        try await store.seed(.init(deckDeletions: original))
        decks.record("advent", at: Date(timeIntervalSince1970: 2_000))
        store.arrive(try LampSyncSettingsBundle(deckDeletions: decks.encoded()).encoded())

        _ = try await client.pass(syncsDecks: false, settings: macDefaults ? .macDefaults : .client(Part()))

        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(written.versions.isEmpty)
        #expect(written.bundle.deckDeletions == original)
    }

    private final class VersionedStore: MemoryStore, LampSyncVersionedStore, @unchecked Sendable {
        private let versionLock = NSLock()
        private var late: (bytes: Data, resolveAfterRead: Bool)?

        func arrive(_ data: Data, resolveAfterRead: Bool = false) {
            versionLock.withLock { late = (data, resolveAfterRead) }
        }
        func disappear() { versionLock.withLock { late = nil } }

        func hasVersions(path: String) async throws -> Bool {
            versionLock.withLock { late != nil }
        }

        func readWithVersions(
            path: String, into destination: URL
        ) async throws -> (current: LampSyncDownloadedFile?, versions: [LampSyncDownloadedFile]) {
            let current = try await read(path: path, into: destination)
            guard let (bytes, resolveAfterRead) = versionLock.withLock({ late }) else { return (current, []) }
            let copy = destination.appendingPathExtension("late")
            try bytes.write(to: copy)
            if resolveAfterRead {
                let revision = try #require(current?.revision)
                _ = try await resolveVersions(of: path, writing: bytes, ifRevision: revision, resolving: ["late"])
            }
            return (current, [.init(url: copy, revision: "late")])
        }

        func resolveVersions(
            of path: String, writing data: Data, ifRevision revision: String, resolving versions: Set<String>
        ) async throws -> String {
            let written = try await write(data, to: path, condition: .ifRevision(revision))
            if versions.contains("late") { disappear() }
            return try #require(written)
        }
    }

    @Test func aClientLeavesTheMacJournalForTheMac() async throws {
        let client = try Client()
        defer { client.remove() }
        let root = client.library.rootURL
        try LampSyncSettingsCommit.stage(
            baseline: [:], planned: ["reader.typeface": "Charter"],
            highlightMappingBaseline: nil, plannedHighlightMapping: nil, in: root
        )
        let journal = root.appendingPathComponent(LampSyncSettingsCommit.pendingFilename)
        let before = try Data(contentsOf: journal)
        _ = try await client.pass(settings: .client(Part()))
        #expect(try Data(contentsOf: journal) == before)
        #expect(client.defaults.persistentDomain(forName: client.suiteName)?["reader.typeface"] == nil)
    }

    @Test func aClientNeedsNoDomainAndRecordsNoMacBase() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.pass(defaultsDomain: .some(nil), settings: .client(Part()))
        let stored = client.defaults.persistentDomain(forName: client.suiteName)
        #expect(stored?["sync.macSettings.bases"] == nil)
        #expect(stored?["sync.sharedPreferences.bases"] == nil)
    }
}
