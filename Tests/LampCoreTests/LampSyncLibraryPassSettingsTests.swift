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

    private struct CommitFailed: Error {}

    private final class Part: LampSyncLibraryPass.SettingsPart {
        var received: [LampSyncSettingsStore.Snapshot] = []
        var commits: [LampSyncSettingsStore.Snapshot] = []
        var failCommit = false

        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) {
            received.append(snapshot)
        }

        func contribute(_ bundle: inout LampSyncSettingsBundle) {
            bundle.userSettings = received.last?.versions.first?.bundle.userSettings ?? Data("phone".utf8)
        }

        func committed(_ written: LampSyncSettingsStore.Snapshot) throws {
            if failCommit { throw CommitFailed() }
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

    @Test func aFailedClientCommitStillReportsTheWrittenManifest() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.store.seed(.init())
        let path = SyncModuleFixture.study.path
        let file = try SyncModuleFixture.study.file(in: client.root, content: "Adopted")
        _ = try await client.store.write(fileAt: file, to: path, condition: .ifAbsent)
        let part = Part()
        part.failCommit = true
        var observations: [LampSyncLibraryPass.Observation] = []
        let pass = LampSyncLibraryPass(
            library: client.library, store: client.store, source: client.source, preferenceSource: client.source,
            workspace: client.root, defaults: client.defaults, defaultsDomain: client.suiteName,
            deviceName: "Test device", syncsWorkspaceFiles: false, settings: .client(part),
            observe: { observations.append($0) }
        )
        await #expect(throws: CommitFailed.self) { _ = try await pass.run() }
        let written = try #require(try await LampSyncSettingsStore.read(from: client.store))
        #expect(written.bundle.manifest.entry(at: path)?.isMember == true)
        let opened = try #require(observations.first)
        #expect(!opened.members.contains(path))
        let members = Set(written.bundle.manifest.members.map(\.path))
        let deleted = Set(written.bundle.manifest.tombstones.map(\.path))
        #expect(observations == [opened, opened.with(members: members, deleted: deleted)])
    }

    @Test func thePartReceivesTheVersionsPresentAtPreparation() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        try await store.seed(.init())
        let version = LampSyncSettingsBundle(
            userSettings: Data("other phone".utf8), macSettings: Data("other Mac".utf8),
            preferences: .init(fields: ["reader.fontSize": .init(value: .number(24))])
        )
        let part = Part()
        store.arrive(try version.encoded())
        _ = try await client.pass(settings: .client(part))
        #expect(part.received.map(\.versions) == [[.init(bundle: version, revision: "late")]])
        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(part.commits == [written])
        #expect(written.versions.isEmpty)
        #expect(written.bundle.userSettings == version.userSettings)
        #expect(written.bundle.macSettings == nil)
        #expect(written.bundle.preferences.fields.isEmpty)
    }

    /// The core merge leaves user settings alone, so the current bundle
    /// still compares equal even after the other phone's version arrives.
    @Test func thePartReceivesLateUserSettingsBeforeResolvingTheVersion() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        try await store.seed(.init())
        let version = LampSyncSettingsBundle(userSettings: Data("other phone".utf8))
        let bytes = try version.encoded()
        let part = Part()
        _ = try await client.pass(settings: .client(part), whileGathering: {
            #expect(part.received.map(\.versions) == [[]])
            store.arrive(bytes)
        })
        #expect(part.received.map(\.versions) == [[], [.init(bundle: version, revision: "late")]])
        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(written.versions.isEmpty)
        #expect(written.bundle.userSettings == version.userSettings)
        #expect(part.commits == [written])
    }

    /// Only one of the two copies tombstones the listed file. The other
    /// wins during the gather. When the tombstone was current the pass has
    /// planned a reap. Otherwise it should adopt the file from the listing.
    @Test(arguments: [false, true], [false, true])
    func aDisappearingTombstoneKeepsTheListedFile(macDefaults: Bool, tombstoneCurrent: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        let path = SyncModuleFixture.study.path
        let file = try SyncModuleFixture.study.file(in: client.root, content: "Kept")
        let revision = try #require(try await store.write(fileAt: file, to: path, condition: .ifAbsent))
        let deleted = try LampSyncLibraryManifest().removing(path, at: 10, revision: revision)
        let tombstone = LampSyncSettingsBundle(manifest: deleted)
        let empty = LampSyncSettingsBundle()
        try await store.seed(tombstoneCurrent ? tombstone : empty)
        store.arrive(try (tombstoneCurrent ? empty : tombstone).encoded())
        let part = Part()

        let installed = try await client.pass(settings: macDefaults ? .macDefaults : .client(part), whileGathering: {
            if tombstoneCurrent {
                do {
                    let bundle = LampSyncFolderLayout.bundlePath
                    let current = try #require(try await store.revision(path: bundle))
                    _ = try await store.resolveVersions(
                        of: bundle, writing: empty.encoded(), ifRevision: current, resolving: ["late"]
                    )
                } catch { Issue.record(error) }
            } else {
                store.disappear()
            }
        })

        let outcome = try #require(client.lastOutcome)
        let written = try #require(outcome.written)
        #expect(written.bundle.manifest.entry(at: path)?.isMember == (tombstoneCurrent ? nil : true))
        #expect(installed.contains(path) == !tombstoneCurrent)
        #expect(outcome.reaped.isEmpty)
        #expect(try store.body(at: path) == Data(contentsOf: file))
        if !macDefaults { #expect(part.received.map { $0.versions.map(\.revision) } == [["late"], []]) }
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
            // Another device resolves the conflict before the pass prepares again.
            store.arrive(bytes, resolveAfterRead: true)
        })

        let outcome = try #require(client.lastOutcome)
        #expect(outcome.written?.bundle.manifest.entry(at: path)?.isMember == true)
        #expect(outcome.reaped.isEmpty)
        #expect(try store.body(at: path) == Data(contentsOf: file))
        #expect(client.record(path) == records.record(path, in: client.source))
    }

    enum RestorationCase: CaseIterable { case macDefaults, client, failedCommit }

    /// The restored revision is also the one this client deleted. A deletion
    /// left queued would be dated past the restoration on the next pass.
    @Test(arguments: RestorationCase.allCases)
    func aDocumentRestoredDuringGatherSurvivesTheNextPass(_ scenario: RestorationCase) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let body = Data("Restored outline".utf8)
        let revision = try #require(try await store.write(body, to: path, condition: .ifAbsent))
        let deletion: Int64 = 4_000_000_000_000
        let original = try LampSyncLibraryManifest().recordingWrite(
            path, revision: revision, replacing: nil, at: deletion - 1
        )
        try await store.seed(.init(manifest: original))
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: client.source, revision: revision)
        try records.save(toLibraryAt: client.library.rootURL)
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(path, at: deletion) }
        let restored = try original.recordingWrite(path, revision: revision, replacing: nil, at: deletion + 1)
        let bytes = try LampSyncSettingsBundle(manifest: restored).encoded()
        let part = Part()
        let settings: LampSyncLibraryPass.Settings = scenario == .macDefaults ? .macDefaults : .client(part)

        func firstPass() async throws {
            _ = try await client.pass(settings: settings, whileGathering: {
                store.arrive(bytes, resolveAfterRead: true)
            })
        }
        if scenario == .failedCommit {
            part.failCommit = true
            await #expect(throws: CommitFailed.self) { try await firstPass() }
            part.failCommit = false
            let written = try #require(try await LampSyncSettingsStore.read(from: store))
            #expect(written.bundle.manifest.entry(at: path)?.isMember == true)
        } else {
            try await firstPass()
            let first = try #require(client.lastOutcome)
            #expect(first.written?.bundle.manifest.entry(at: path)?.isMember == true)
            #expect(first.reaped.isEmpty)
            #expect(first.tombstoned.isEmpty)
            #expect(first.settled.contains(path))
        }
        #expect(LampSyncRemovedModules.load(fromLibraryAt: client.library.rootURL).removedAt[path] == nil)

        let installed = try await client.pass(settings: settings)
        let second = try #require(client.lastOutcome)
        #expect(second.tombstoned.isEmpty)
        #expect(second.reaped.isEmpty)
        #expect(second.written?.bundle.manifest.entry(at: path)?.isMember == true)
        #expect(store.body(at: path) == body)
        #expect(installed.contains(path))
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
        let version = try LampSyncSettingsBundle(deckDeletions: decks.encoded())
        store.arrive(try version.encoded())

        let part = Part()
        _ = try await client.pass(syncsDecks: false, settings: macDefaults ? .macDefaults : .client(part))

        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(written.versions == [.init(bundle: version, revision: "late")])
        #expect(written.bundle.deckDeletions == original)
        if !macDefaults { #expect(part.commits == [written]) }
    }

    @Test(arguments: [900, 1_000, 1_100])
    func decksOffOnlyResolvesDeletionsTheCurrentLedgerCovers(_ seconds: Int) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store)
        defer { client.remove() }
        var decks = LampPresentationDeckDeletionLedger()
        decks.record("sunday", at: Date(timeIntervalSince1970: 1_000))
        let original = try decks.encoded() + Data("  ".utf8)
        try await store.seed(.init(deckDeletions: original))
        let incoming = LampPresentationDeckDeletionLedger(
            deletedAt: ["sunday": Date(timeIntervalSince1970: Double(seconds))]
        )
        store.arrive(try LampSyncSettingsBundle(deckDeletions: incoming.encoded()).encoded())

        _ = try await client.pass(syncsDecks: false)

        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(written.versions.isEmpty == (seconds <= 1_000))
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
