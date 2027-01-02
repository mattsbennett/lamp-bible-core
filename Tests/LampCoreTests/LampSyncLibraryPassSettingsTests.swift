import Foundation
import LampModuleKit
import Testing
@testable import LampCore

@MainActor
struct LampSyncLibraryPassSettingsTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore

    @Test func theDefaultPublishesAndRemembersMacSettings() async throws {
        let client = try Client(savesSettings: true)
        defer { client.remove() }
        client.defaults.set("Charter", forKey: "reader.typeface")
        let result = try await LampSyncLibraryPass(
            library: client.library, store: client.store, source: client.source, preferenceSource: client.source,
            workspace: client.root, defaults: client.defaults, defaultsDomain: client.suiteName,
            deviceName: "Test Mac", syncsWorkspaceFiles: false, openWritings: { [] }
        ).run()
        let data = try #require(result.outcome.written?.bundle.macSettings)
        #expect(try LampPortableSettingsCodec.decode(data)["reader.typeface"] as? String == "Charter")
        #expect(client.defaults.dictionary(forKey: "sync.macSettings.bases")?[client.source] != nil)
        #expect(result.preferences != nil)
    }

    private final class StaleStore: MemoryStore, @unchecked Sendable {
        let path = "Notes/notes.lamp"

        override func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            let revision = try await super.write(fileAt: url, to: path, condition: condition)
            return path == self.path ? nil : revision
        }

        override func read(path: String) async throws -> LampSyncRemoteFile? {
            let file = try await super.read(path: path)
            guard path == self.path, let file else { return file }
            return LampSyncRemoteFile(data: Data("stale".utf8), revision: file.revision)
        }
    }

    @Test func aStaleReadBackLeavesTheUploadUnrecorded() async throws {
        let store = StaleStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(10_000) {
            try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "New")
            let result = try await LampSyncLibraryPass(
                library: client.library, store: store, source: client.source, preferenceSource: client.source,
                workspace: client.root, defaults: client.defaults, defaultsDomain: client.suiteName,
                deviceName: "Test phone", syncsWorkspaceFiles: false, openWritings: { [] },
                confirmByReading: { $0 == .module(.notes) }, patience: .immediate
            ).run()
            #expect(store.body(at: store.path) != nil)
            #expect(store.downloads(of: store.path) == 1)
            #expect(result.outcome.failures.contains { $0.hasPrefix(store.path) })
            #expect(!result.outcome.uploaded.contains(store.path))
            #expect(client.record(store.path) == nil)
        }
    }

    private struct CommitFailed: Error {}

    private final class Part: LampSyncLibraryPass.SettingsPart {
        var received: [LampSyncSettingsStore.Snapshot] = []
        var commits: [LampSyncSettingsStore.Snapshot] = []
        var failCommit = false
        var planProgress: Data?
        var onReceive: () -> Void = {}

        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) {
            received.append(snapshot)
            onReceive()
        }

        func contribute(_ bundle: inout LampSyncSettingsBundle) {
            bundle.userSettings = received.last?.versions.first?.bundle.userSettings ?? Data("phone".utf8)
            if let planProgress { bundle.planProgress = planProgress }
        }

        func committed(_ written: LampSyncSettingsStore.Snapshot) throws {
            if failCommit { throw CommitFailed() }
            commits.append(written)
        }
    }

    @Test func theClientAloneAppliesAndContributesPlanProgress() async throws {
        let client = try Client(savesSettings: true)
        defer { client.remove() }
        let library = client.library
        let draft = try LampReadingPlanRequest(
            name: "Luke", tracks: [.init(passages: [try LampPlanPassage("Luke")])],
            readingDays: 4, start: Date(timeIntervalSince1970: 1_800_000_000)
        ).draft(id: "daily")
        try await LampLibrary.$fixedMilliseconds.withValue(30_000) {
            let plan = try await library.installReadingPlan(draft)
            try await library.remove(moduleID: plan.id)
        }
        let before = try await library.planProgressLedger()
        try #require(before.selections["daily"]?.deletedAt == 30_000)

        var incoming = LampSyncPlanProgress()
        incoming.recordSelection("daily", at: 10_000)
        incoming.recordCompletion("daily_1_0_2026", at: 20_000)
        try await client.store.seed(.init(planProgress: incoming.encoded()))
        let part = Part()
        var joined = incoming
        joined.recordSelection("phone", at: 40_000)
        // A join with even an empty library ledger would strip this whitespace.
        let contribution = try joined.encoded() + Data([0x20])
        part.planProgress = contribution
        _ = try await client.pass(settings: .client(part))

        #expect(LampSyncBundleLedgers.planProgress(in: try #require(part.received.first).bundle) == incoming)
        #expect(try await library.planProgressLedger() == before)
        #expect(try await library.completedReadings().isEmpty)
        let written = try #require(try await LampSyncSettingsStore.read(from: client.store))
        #expect(written.bundle.planProgress == contribution)
        #expect(LampSyncBundleLedgers.planProgress(in: written.bundle) == joined)
    }

    @Test func macDefaultsStillWritesTheLibraryPlanJoinByteForByte() async throws {
        let client = try Client(savesSettings: true)
        defer { client.remove() }
        _ = try await client.pass()
        let path = LampSyncFolderLayout.bundlePath
        var expected = try LampSyncSettingsBundle.decode(#require(client.store.body(at: path)))
        var remote = LampSyncPlanProgress()
        remote.recordCompletion("daily_1_0_2026", at: 10_000)
        expected.planProgress = try remote.encoded()
        _ = try await client.store.write(expected.encoded(), to: path, condition: .unconditional)
        var local = LampSyncPlanProgress()
        local.recordDeselection("another", at: 20_000)
        try await client.library.mergePlanProgressLedger(local)
        local.merge(remote)
        expected.planProgress = try local.encoded()

        _ = try await client.pass()

        #expect(try await client.library.completedReadings().map(\.id) == ["daily_1_0_2026"])
        #expect(try await client.library.planProgressLedger() == local)
        #expect(try client.store.body(at: path) == expected.encoded())
    }

    @Test func theClientPublishesOnlyItsOwnSettings() async throws {
        let client = try Client(savesSettings: true)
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
        let client = try Client(savesSettings: true)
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
        let client = try Client(sharing: FailingStore(), savesSettings: true)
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
        let client = try Client(savesSettings: true)
        defer { client.remove() }
        try await client.store.seed(.init())
        let path = SyncModuleFixture.study.path
        let file = try SyncModuleFixture.study.file(in: client.root, content: "Adopted")
        _ = try await client.store.write(fileAt: file, to: path, condition: .ifAbsent)
        let removed = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) {
            $0.record(removed, at: 4_000_000_000_000, for: client.source)
        }
        let part = Part()
        part.failCommit = true
        var observations: [LampSyncLibraryPass.Observation] = []
        let pass = LampSyncLibraryPass(
            library: client.library, store: client.store, source: client.source, preferenceSource: client.source,
            workspace: client.root, defaults: client.defaults, defaultsDomain: client.suiteName,
            deviceName: "Test device", syncsWorkspaceFiles: false, openWritings: { [] }, settings: .client(part),
            observe: { observations.append($0) }
        )
        await #expect(throws: CommitFailed.self) { _ = try await pass.run() }
        let written = try #require(try await LampSyncSettingsStore.read(from: client.store))
        #expect(written.bundle.manifest.entry(at: path)?.isMember == true)
        let opened = try #require(observations.first)
        #expect(!opened.members.contains(path))
        let members = Set(written.bundle.manifest.members.map(\.path))
        let deleted = Set(written.bundle.manifest.tombstones.map(\.path))
        #expect(deleted.contains(removed))
        #expect(LampSyncRemovedModules.load(fromLibraryAt: client.library.rootURL).removedAt[removed] == nil)
        #expect(observations == [opened, opened.with(members: members, deleted: deleted)])
    }

    @Test func thePartReceivesTheVersionsPresentAtPreparation() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        let version = LampSyncSettingsBundle(
            userSettings: Data("other phone".utf8), macSettings: Data("other Mac".utf8),
            preferences: .init(fields: ["reader.fontSize": .init(value: .number(24))])
        )
        let part = Part()
        store.arrive(try version.encoded())
        try await merges(client, part)
        #expect(part.received.map(\.versions) == [[.init(bundle: version, revision: "late")]])
        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(part.commits == [written])
        #expect(written.versions.isEmpty)
        #expect(written.bundle.userSettings == version.userSettings)
        // A known gap, not the goal: a version's macSettings are dropped when
        // the phone resolves it, as on the phone's current pass and between two
        // Macs (recorded with the conflict-version gaps beside the stage-3 plan).
        #expect(written.bundle.macSettings == nil)
        #expect(written.bundle.preferences.fields.isEmpty)
    }

    /// The core merge leaves user settings alone, so the bundle compares equal
    /// whichever other phone's versions are in it.
    @Test func thePartReceivesLateUserSettingsBeforeResolvingTheVersion() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        let first = LampSyncSettingsBundle(userSettings: Data("other phone".utf8))
        let second = LampSyncSettingsBundle(userSettings: Data("third phone".utf8))
        store.arrive(try first.encoded(), revision: "a")
        let bytes = try second.encoded()
        // Between the read the part prepares from and the update's own.
        store.onRead = { if $0 == 2 { store.arrive(bytes, revision: "b") } }
        let part = Part()
        try await merges(client, part)
        let versions = [LampSyncSettingsStore.Version(bundle: first, revision: "a"), .init(bundle: second, revision: "b")]
        #expect(part.received.map(\.versions) == [[versions[0]], versions])
        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(written.versions.isEmpty)
        #expect(written.bundle.userSettings == first.userSettings)
        #expect(part.commits == [written])
    }

    /// Another device replaced the current copy, and left the versions.
    @Test func aCurrentCopyThatMovesPreparesThePartAgain() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        store.arrive(try LampSyncSettingsBundle(userSettings: Data("other phone".utf8)).encoded())
        let moved = LampSyncSettingsBundle(userSettings: Data("this phone, later".utf8))
        store.onRead = { if $0 == 2 { _ = try await store.write(moved.encoded(), to: LampSyncFolderLayout.bundlePath, condition: .unconditional) } }
        let part = Part()
        try await merges(client, part)
        #expect(part.received.map(\.bundle) == [.init(), moved])
        #expect(part.commits.count == 1 && store.versionRevisions.isEmpty)
    }

    @Test func aClientToldToStopAsItPreparesWritesNothing() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        store.arrive(try LampSyncSettingsBundle(userSettings: Data("other phone".utf8)).encoded())
        let before = store.body(at: LampSyncFolderLayout.bundlePath)
        let part = Part()
        part.onReceive = { withUnsafeCurrentTask { $0?.cancel() } }
        let run = Task { _ = try await client.pass(settings: .client(part)) }
        await #expect(throws: CancellationError.self) { try await run.value }
        #expect(part.received.count == 1 && part.commits.isEmpty)
        #expect(store.body(at: LampSyncFolderLayout.bundlePath) == before)
        #expect(store.versionRevisions == ["late"])
    }

    @Test func versionsThatKeepComingStopTheRunWithNothingWritten() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        let before = store.body(at: LampSyncFolderLayout.bundlePath)
        let bytes = try LampSyncSettingsBundle(userSettings: Data("other phone".utf8)).encoded()
        store.arrive(bytes, revision: "0")
        store.onRead = { store.arrive(bytes, revision: "\($0)") }
        let part = Part()
        await #expect(throws: LampSyncSettingsStore.StoreError.tooManyAttempts) {
            _ = try await client.pass(settings: .client(part))
        }
        #expect(part.received.count == 3 && part.commits.isEmpty)
        #expect(store.body(at: LampSyncFolderLayout.bundlePath) == before)
        #expect(store.versionRevisions.count == 7)
    }

    /// What another device's copy of the bundle can record that this one doesn't.
    enum Addition: CaseIterable, Sendable { case plan, deck, preference, personal, reading, member, tombstone, nothing }

    private static let fontSize = LampSharedPreferenceLedger.Field(
        value: .number(24), revision: "11111111-1111-4111-8111-111111111111", modifiedAt: 2_000
    )
    private static let position = LampBookReadingPosition(sectionID: "one", blockIndex: 3, at: 1_000)

    private func add(_ additions: [Addition], to version: inout LampSyncSettingsBundle) throws {
        for addition in additions {
            switch addition {
            case .plan:
                var progress = LampSyncPlanProgress()
                progress.recordCompletion("daily_1_0_2026", at: 1_000)
                version.planProgress = try progress.encoded()
            case .deck:
                version.deckDeletions = try LampPresentationDeckDeletionLedger(
                    deletedAt: ["sunday": Date(timeIntervalSince1970: 1_000)]
                ).encoded()
            case .preference:
                version.preferences = .init(fields: ["reader.fontSize": Self.fontSize])
            case .personal:
                var personal = LampPersonalDeletionLedger()
                personal.recordDeletion(.note, "elsewhere", at: 1_000)
                version.personalDeletions = try personal.encoded()
            case .reading:
                var reading = LampSyncBookReading()
                reading.record(Self.position, for: "rome")
                version.bookReading = try reading.encoded()
            case .member:
                version.manifest = try version.manifest.recordingWrite(
                    "Notes/theirs.lamp", revision: "theirs", replacing: nil, at: 1_000
                )
            case .tombstone:
                version.manifest = try version.manifest.removing("Notes/gone.lamp", at: 1_000, revision: nil)
            case .nothing: break
            }
        }
    }

    private func expect(_ additions: [Addition], in bundle: LampSyncSettingsBundle, macDefaults: Bool) {
        for addition in additions {
            switch addition {
            case .plan:
                #expect(LampSyncBundleLedgers.planProgress(in: bundle)?.completedReadings == ["daily_1_0_2026": 1_000])
            case .deck:
                #expect(LampSyncBundleLedgers.deckDeletions(in: bundle)?.deletedAt
                    == ["sunday": Date(timeIntervalSince1970: 1_000)])
            case .preference:
                // A client part joins these itself, and `Part` doesn't.
                #expect(bundle.preferences.fields["reader.fontSize"] == (macDefaults ? Self.fontSize : nil))
            case .personal:
                #expect(LampSyncBundleLedgers.personalDeletions(in: bundle)?.entry(.note, "elsewhere")?.deletedAt == 1_000)
            case .reading:
                #expect(LampSyncBundleLedgers.bookReading(in: bundle)?.positions == ["rome": Self.position])
            case .member:
                #expect(bundle.manifest.entry(at: "Notes/theirs.lamp")?.isMember == true)
            case .tombstone:
                #expect(bundle.manifest.entry(at: "Notes/gone.lamp")?.deletedAt == 1_000)
            case .nothing:
                #expect(bundle.manifest.tombstones.isEmpty && bundle.personalDeletions == nil)
            }
        }
    }

    @discardableResult
    private func at<T>(_ milliseconds: Int64, _ work: @MainActor () async throws -> T) async throws -> T {
        try await LampLibrary.$fixedMilliseconds.withValue(milliseconds) { try await work() }
    }

    private func settings(_ macDefaults: Bool) -> LampSyncLibraryPass.Settings {
        macDefaults ? .macDefaults : .client(Part())
    }

    /// A client's run beside versions, which writes them together and ends.
    private func merges(_ client: Client, _ part: Part = Part(), syncsDecks: Bool = true) async throws {
        await #expect(throws: LampSyncLibraryPass.PassError.mergingCopies(combined: true)) {
            _ = try await client.pass(syncsDecks: syncsDecks, settings: .client(part))
        }
    }

    /// A whole pass beside versions: one run of the Mac's, and a client's two.
    private func passBesideVersions(_ client: Client, macDefaults: Bool, syncsDecks: Bool = true) async throws {
        if !macDefaults { try await merges(client, syncsDecks: syncsDecks) }
        _ = try await client.pass(syncsDecks: syncsDecks, settings: settings(macDefaults))
    }

    private func bundle(in store: VersionedStore) async throws -> LampSyncSettingsStore.Snapshot {
        try #require(try await LampSyncSettingsStore.read(from: store))
    }

    /// iCloud kept another device's copy, which records what this one doesn't.
    @Test(arguments: [false, true], Addition.allCases)
    func aVersionThatAddsSomethingIsResolved(macDefaults: Bool, addition: Addition) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        var version = LampSyncSettingsBundle()
        try add([addition], to: &version)
        store.arrive(try version.encoded())

        try await at(10_000) { try await passBesideVersions(client, macDefaults: macDefaults) }
        let written = try await bundle(in: store)
        #expect(written.versions.isEmpty)
        expect([addition], in: written.bundle, macDefaults: macDefaults)
    }

    /// Two other devices, each with something of its own. The part is handed
    /// the copies as they were read, and joins what core leaves to it.
    @Test(arguments: [false, true])
    func twoVersionsAreResolvedFromOnePreparation(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        let first: [Addition] = [.plan, .personal, .member], second: [Addition] = [.deck, .preference, .reading, .tombstone]
        for (revision, additions) in [("a", first), ("b", second)] {
            var version = LampSyncSettingsBundle()
            try add(additions, to: &version)
            store.arrive(try version.encoded(), revision: revision)
        }
        let opened = try await bundle(in: store)
        try #require(opened.versions.count == 2)
        let downloads = store.downloads(of: LampSyncFolderLayout.bundlePath)

        let part = Part()
        try await at(10_000) {
            if macDefaults { _ = try await client.pass() } else { try await merges(client, part) }
        }
        // Once to prepare and once to write, and as many for the Mac's pass,
        // which goes on.
        #expect(store.downloads(of: LampSyncFolderLayout.bundlePath) == downloads + (macDefaults ? 4 : 2))
        #expect(part.received == (macDefaults ? [] : [opened]))
        let written = try await bundle(in: store)
        #expect(written.versions.isEmpty)
        expect(first + second, in: written.bundle, macDefaults: macDefaults)
    }

    @Test func aVersionsLaterPreferenceReachesTheMacAndStaysInTheBundle() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        let earlier = LampSharedPreferenceLedger.Field(value: .number(18), modifiedAt: 1_000)
        try await store.seed(.init(preferences: .init(fields: ["reader.fontSize": earlier])))
        _ = try await client.pass()
        try #require(client.defaults.double(forKey: "reader.fontSize") == 18)
        var version = LampSyncSettingsBundle()
        try add([.preference], to: &version)
        store.arrive(try version.encoded())

        _ = try await client.pass()
        #expect(client.defaults.double(forKey: "reader.fontSize") == 24)
        #expect(client.lastResult?.preferences?.disputed == [])
        let written = try await bundle(in: store)
        #expect(written.versions.isEmpty)
        #expect(written.bundle.preferences.fields["reader.fontSize"] == Self.fontSize)

        _ = try await client.pass()
        #expect(try await bundle(in: store) == written)
    }

    /// iCloud kept another device's copy as the current one, from before this
    /// Mac's last write, and this Mac's as the version.
    @Test func aMacWhoseOwnWriteIsTheVersionKeepsItsPreference() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        let path = LampSyncFolderLayout.bundlePath
        client.defaults.set(18.0, forKey: "reader.fontSize")
        _ = try await client.pass()
        let older = try #require(store.body(at: path))
        client.defaults.set(24.0, forKey: "reader.fontSize")
        _ = try await client.pass()
        let own = try await bundle(in: store)
        try #require(own.bundle.preferences.fields["reader.fontSize"]?.value == .number(24))
        store.arrive(try #require(store.body(at: path)))
        _ = try await store.write(older, to: path, condition: .unconditional)

        for _ in 0..<2 {
            _ = try await client.pass()
            #expect(client.defaults.double(forKey: "reader.fontSize") == 24)
            let written = try await bundle(in: store)
            #expect(written.versions.isEmpty)
            #expect(written.bundle.preferences == own.bundle.preferences)
        }
    }

    private static let notes = "Notes/notes.lamp"

    private func note(_ reference: Int, in library: LampLibrary, moduleID: String = LampPersonalModule.notes.id) async throws -> String? {
        try await library.verseNotes(reference: reference, moduleID: moduleID).first?.content
    }

    private func deletingNote(_ reference: Int, at time: Int64) throws -> LampSyncSettingsBundle {
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(
            .note, LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: reference), at: time
        )
        return LampSyncSettingsBundle(personalDeletions: try ledger.encoded())
    }

    @Test(arguments: [false, true])
    func aNoteAVersionDeletesGoesBeforeTheGather(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        let library = client.library
        try await at(10_000) {
            try await library.setPersonalVerseNote(reference: 1_001_001, content: "Deleted elsewhere")
            try await library.setPersonalVerseNote(reference: 1_001_002, content: "Kept")
            _ = try await client.pass(settings: settings(macDefaults))
        }
        try #require(store.body(at: Self.notes) != nil)
        try await at(20_000) { try await library.setPersonalVerseNote(reference: 1_001_002, content: "Edited") }
        store.arrive(try deletingNote(1_001_001, at: 30_000).encoded())

        try await at(40_000) {
            if !macDefaults { try await merges(client) }
            _ = try await client.pass(settings: settings(macDefaults), whileGathering: {
                let held = try? await library.verseNotes().map(\.content)
                #expect(held == ["Edited"])
            })
        }
        #expect(client.lastOutcome?.uploaded == [Self.notes])
        #expect(try await client.reading(Self.notes).verseNotes().map(\.content) == ["Edited"])
        let written = try await bundle(in: store)
        #expect(written.versions.isEmpty)
        let key = LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: 1_001_001)
        #expect(LampSyncBundleLedgers.personalDeletions(in: written.bundle)?.entry(.note, key)?.deletedAt == 30_000)
    }

    @Test(arguments: [false, true])
    func aWritingAVersionSaysIsBackStays(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        let path = try await at(10_000) { try await client.holding(.writing).path }
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, "advent", at: 20_000)
        let deletions = try ledger.encoded()
        _ = try await LampSyncSettingsStore.update(in: store) { $0.personalDeletions = deletions }
        ledger.recordPresence(.devotional, "advent", at: 30_000)
        store.arrive(try LampSyncSettingsBundle(personalDeletions: ledger.encoded()).encoded())

        for time in [40_000, 50_000] as [Int64] {
            try await at(time) {
                if time == 40_000, !macDefaults { try await merges(client) }
                _ = try await client.pass(settings: settings(macDefaults))
            }
            #expect(try await client.library.personalDevotionals().map(\.content) == ["A new writing."])
            #expect(try await client.reading(path).personalDevotionals().map(\.content) == ["A new writing."])
            let written = try await bundle(in: store)
            #expect(written.versions.isEmpty)
            let entry = LampSyncBundleLedgers.personalDeletions(in: written.bundle)?.entry(.devotional, "advent")
            #expect(entry?.presentSince == 30_000 && entry?.deletedAt == 20_000)
        }
    }

    private func saveDeck(_ id: String, in client: Client, at seconds: TimeInterval) throws {
        let url = try LampPresentationDeckStore(rootURL: client.library.rootURL).save(LampPresentationDeck(
            id: id, title: id, slides: [.init(layout: .title, blocks: [.init(kind: .title, text: id)])]
        ))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path)
    }

    private func decks(in client: Client) -> [String] {
        let store = LampPresentationDeckStore(rootURL: client.library.rootURL)
        return ["advent", "sunday"].filter { FileManager.default.fileExists(atPath: store.deckFileURL(for: $0).path) }
    }

    /// By a Mac that agreed on the deck, and by one that never had it, which
    /// has only the bundle's word for the deletion.
    @Test(arguments: [false, true])
    func aDeckAVersionDeletesGoesAndOneSavedLaterStays(hadTheDecks: Bool) async throws {
        let store = VersionedStore()
        let first = try Client(sharing: store, savesSettings: true)
        defer { first.remove() }
        let other = try Client(sharing: store, savesSettings: true)
        defer { other.remove() }
        for deck in ["advent", "sunday"] { try saveDeck(deck, in: first, at: 1_000) }
        try await at(1_500_000) { _ = try await first.pass() }
        let deleted = Date(timeIntervalSince1970: 2_000)
        try saveDeck("advent", in: first, at: 3_000)
        if !hadTheDecks { try await at(3_500_000) { _ = try await first.pass() } }
        store.arrive(try LampSyncSettingsBundle(deckDeletions: LampPresentationDeckDeletionLedger(
            deletedAt: ["advent": deleted, "sunday": deleted]
        ).encoded()).encoded())

        let mac = hadTheDecks ? first : other
        let sunday = try LampSyncFolderLayout.deckPath(deckID: "sunday")
        for time in [4_000_000, 5_000_000] as [Int64] {
            let broughtDown = try await at(time) { try await mac.pass() }
            #expect(!broughtDown.contains(sunday))
            #expect(decks(in: mac) == ["advent"])
            #expect(store.body(at: sunday) == nil)
            #expect(store.body(at: try LampSyncFolderLayout.deckPath(deckID: "advent")) != nil)
            let written = try await bundle(in: store)
            #expect(written.versions.isEmpty)
            #expect(LampSyncBundleLedgers.deckDeletions(in: written.bundle)?.deletedAt["sunday"] == deleted)
        }
    }

    /// The pass planned without it, so it writes no bundle and ends. The next
    /// merges it, and only then follows what it says.
    @Test(arguments: [false, true])
    func aVersionThatArrivesDuringThePassStopsIt(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        let library = client.library
        try await at(10_000) {
            try await library.setPersonalVerseNote(reference: 1_001_001, content: "Deleted elsewhere")
            try await library.setPersonalVerseNote(reference: 1_001_002, content: "Kept")
            _ = try await client.pass(settings: settings(macDefaults))
        }
        try await at(15_000) { try await library.setPersonalVerseNote(reference: 1_001_002, content: "Edited") }
        var version = try deletingNote(1_001_001, at: 20_000)
        try add([.plan], to: &version)
        let bytes = try version.encoded()
        let before = try #require(store.body(at: LampSyncFolderLayout.bundlePath))
        let part = Part()
        await #expect(throws: LampSyncLibraryPass.PassError.mergingCopies(combined: false)) {
            try await at(30_000) {
                _ = try await client.pass(
                    settings: macDefaults ? .macDefaults : .client(part), whileGathering: { store.arrive(bytes) }
                )
            }
        }
        #expect(part.received.map(\.versions) == (macDefaults ? [] : [[]]) && part.commits.isEmpty)
        #expect(store.body(at: LampSyncFolderLayout.bundlePath) == before)
        #expect(store.versionRevisions == ["late"])
        #expect(Set(try await library.verseNotes().map(\.content)) == ["Deleted elsewhere", "Edited"])

        try await at(40_000) { try await passBesideVersions(client, macDefaults: macDefaults) }
        let written = try await bundle(in: store)
        #expect(written.versions.isEmpty)
        expect([.plan], in: written.bundle, macDefaults: macDefaults)
        #expect(try await client.reading(Self.notes).verseNotes().map(\.content) == ["Edited"])
        #expect(try await library.verseNotes().map(\.content) == ["Edited"])
        #expect(try await library.completedReadings().map(\.id) == (macDefaults ? ["daily_1_0_2026"] : []))
    }

    /// The pass asks for versions before it opens the bundle, so one can come
    /// in between. It stops before it takes anything in.
    @Test(arguments: [false, true])
    func aVersionThatComesAsThePassOpensStopsItBeforeAnythingIsApplied(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await at(10_000) {
            try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Mine")
            _ = try await client.pass(settings: settings(macDefaults))
        }
        // The current copy deletes the note, which an opened pass takes in.
        let current = try deletingNote(1_001_001, at: 20_000)
        _ = try await store.write(current.encoded(), to: LampSyncFolderLayout.bundlePath, condition: .unconditional)
        let bytes = try LampSyncSettingsBundle().encoded()
        let opening = store.reads + 1
        store.onRead = { if $0 == opening { store.arrive(bytes) } }
        let part = Part()
        await #expect(throws: LampSyncLibraryPass.PassError.mergingCopies(combined: false)) {
            try await at(30_000) { _ = try await client.pass(settings: macDefaults ? .macDefaults : .client(part)) }
        }
        #expect(part.received.isEmpty && part.commits.isEmpty)
        #expect(try await note(1_001_001, in: client.library) == "Mine")
        #expect(try store.body(at: LampSyncFolderLayout.bundlePath) == current.encoded())
        #expect(store.versionRevisions == ["late"])
    }

    /// The merge leaves these settings alone, so the bundle would compare
    /// equal, and resolving the version would lose them.
    @Test(arguments: [false, true])
    func aVersionWithOnlyPhoneSettingsThatArrivesDuringThePassStays(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        let bytes = try LampSyncSettingsBundle(userSettings: Data("other phone".utf8)).encoded()
        let before = store.body(at: LampSyncFolderLayout.bundlePath)
        await #expect(throws: LampSyncLibraryPass.PassError.mergingCopies(combined: false)) {
            _ = try await client.pass(settings: settings(macDefaults), whileGathering: { store.arrive(bytes) })
        }
        #expect(store.body(at: LampSyncFolderLayout.bundlePath) == before)
        #expect(store.versionRevisions == ["late"])
    }

    /// Something else merged it between the read and the write. The Mac goes
    /// on from the one bundle. A client's part has prepared for a write that
    /// never comes, so its run ends.
    @Test(arguments: [false, true])
    func aVersionThatGoesBeforeItIsMergedIsNotWritten(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        var version = LampSyncSettingsBundle()
        try add([.plan, .personal, .member], to: &version)
        store.arrive(try version.encoded())
        let before = store.body(at: LampSyncFolderLayout.bundlePath)
        store.onRead = { if $0 == 2 { store.disappear() } }
        let part = Part()
        try await at(10_000) {
            if macDefaults {
                _ = try await client.pass()
            } else {
                await #expect(throws: LampSyncLibraryPass.PassError.mergingCopies(combined: false)) {
                    _ = try await client.pass(settings: .client(part))
                }
                #expect(store.body(at: LampSyncFolderLayout.bundlePath) == before)
                _ = try await client.pass(settings: .client(Part()))
            }
        }
        #expect(part.received.map(\.versions) == (macDefaults ? [] : [[.init(bundle: version, revision: "late")]]))
        #expect(part.commits.isEmpty)
        let written = try await bundle(in: store)
        #expect(LampSyncBundleLedgers.personalDeletions(in: written.bundle)?.entry(.note, "elsewhere") == nil)
        #expect(LampSyncBundleLedgers.planProgress(in: written.bundle)?.completedReadings.isEmpty != false)
        #expect(written.bundle.manifest.entry(at: "Notes/theirs.lamp") == nil)
    }

    /// The current copy is replaced, after the first read, by one whose ledger
    /// can't be read: what the person is told names that one.
    @Test(arguments: [false, true])
    func aCopyThatCannotBeReadIsNamedThoughItCameLate(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await store.seed(.init())
        store.arrive(try deletingNote(1_001_001, at: 20_000).encoded())
        let moved = try LampSyncSettingsBundle(personalDeletions: Data("from a newer Lamp".utf8)).encoded()
        store.onRead = { if $0 == 2 { _ = try await store.write(moved, to: LampSyncFolderLayout.bundlePath, condition: .unconditional) } }
        var thrown: (any Error)?
        do { _ = try await client.pass(settings: settings(macDefaults)) } catch { thrown = error }
        let revision = try #require(try await store.revision(path: LampSyncFolderLayout.bundlePath))
        #expect(thrown as? LampSyncSettingsStore.StoreError == .unreadableVersion(revision))
        #expect(store.versionRevisions == ["late"])
    }

    @Test(arguments: [false, true], ["not a bundle", #"{"formatVersion":5,"bundle":{}}"#])
    func aVersionThatCannotBeReadStopsThePassBeforeAnythingChanges(macDefaults: Bool, body: String) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        try await at(10_000) {
            try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Mine")
            _ = try await client.pass(settings: settings(macDefaults))
        }
        let before = try #require(store.body(at: LampSyncFolderLayout.bundlePath))
        let ledger = try await client.library.personalDeletionLedger()
        store.arrive(try deletingNote(1_001_001, at: 20_000).encoded(), revision: "a")
        store.arrive(try LampZlib.compress(Data(body.utf8)), revision: "b")
        let part = Part()
        await #expect(throws: LampSyncSettingsStore.StoreError.unreadableVersion("b")) {
            try await at(30_000) { _ = try await client.pass(settings: macDefaults ? .macDefaults : .client(part)) }
        }
        #expect(part.received.isEmpty && part.commits.isEmpty)
        #expect(store.body(at: LampSyncFolderLayout.bundlePath) == before)
        #expect(store.versionRevisions == ["a", "b"])
        #expect(try await client.library.personalDeletionLedger() == ledger)
        #expect(try await note(1_001_001, in: client.library) == "Mine")
    }

    @Test(arguments: [false, true], [nil, 900, 1_000] as [Int?])
    func decksOffPreservesTheCurrentLedgerThroughResolution(macDefaults: Bool, seconds: Int?) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        var decks = LampPresentationDeckDeletionLedger()
        decks.record("sunday", at: Date(timeIntervalSince1970: 1_000))
        // Whitespace makes even a lossless re-encoding visible. An empty
        // incoming ledger must not create one where there was none.
        let original = seconds == nil ? nil : try decks.encoded() + Data("  ".utf8)
        try await store.seed(.init(deckDeletions: original))
        var incoming = LampPresentationDeckDeletionLedger()
        if let seconds { incoming.record("sunday", at: Date(timeIntervalSince1970: Double(seconds))) }
        store.arrive(try LampSyncSettingsBundle(deckDeletions: incoming.encoded()).encoded())

        try await passBesideVersions(client, macDefaults: macDefaults, syncsDecks: false)

        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(written.versions.isEmpty)
        #expect(written.bundle.deckDeletions == original)
    }

    @Test(arguments: [false, true])
    func decksOffJoinsNewAndLaterDeletionsBeforeResolving(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        let earlier = Date(timeIntervalSince1970: 1_000)
        let later = Date(timeIntervalSince1970: 2_000)
        let current = LampPresentationDeckDeletionLedger(deletedAt: ["sunday": earlier, "easter": earlier])
        try await store.seed(.init(deckDeletions: current.encoded()))
        for deck in ["advent", "sunday"] {
            let incoming = LampPresentationDeckDeletionLedger(deletedAt: [deck: later])
            store.arrive(try LampSyncSettingsBundle(deckDeletions: incoming.encoded()).encoded(), revision: deck)
        }

        let part = Part()
        if macDefaults {
            _ = try await client.pass(syncsDecks: false)
        } else {
            try await merges(client, part, syncsDecks: false)
        }

        let written = try #require(try await LampSyncSettingsStore.read(from: store))
        let joined = try #require(LampSyncBundleLedgers.deckDeletions(in: written.bundle))
        #expect(joined.deletedAt == ["advent": later, "sunday": later, "easter": earlier])
        #expect(written.versions.isEmpty)
        #expect(try await !LampSyncSettingsStore.hasChanged(since: written.revision, in: store))
        if !macDefaults { #expect(part.commits == [written]) }
    }

    private func mirror(_ client: Client) -> URL { client.root.appendingPathComponent("Mirror", isDirectory: true) }

    /// Deletes a deck the mirror holds, as a person does.
    private func deleteFromMirror(of client: Client, source: String? = nil, at seconds: TimeInterval) throws {
        let deck = try LampPresentationDeckStore(rootURL: mirror(client)).save(LampPresentationDeck(
            id: "sunday", title: "Sunday",
            slides: [.init(layout: .title, blocks: [.init(kind: .title, text: "Sunday")])]
        ))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: deck.path)
        try #require(try LampPresentationDeckSync.deleteDeck(
            "sunday", in: mirror(client), mirroring: source ?? client.source, at: Date(timeIntervalSince1970: seconds)
        ))
    }

    @Test(arguments: [false, true])
    func decksOffContributesTheMirrorsOwnDeletions(macDefaults: Bool) async throws {
        let client = try Client(savesSettings: true)
        defer { client.remove() }
        let held = LampPresentationDeckDeletionLedger(deletedAt: ["easter": Date(timeIntervalSince1970: 1_000)])
        try await client.store.seed(LampSyncSettingsBundle(deckDeletions: try held.encoded()))
        let date = Date(timeIntervalSince1970: 2_000)
        try deleteFromMirror(of: client, at: 2_000)
        _ = try await client.pass(
            syncsDecks: false, mirroredDecksRoot: mirror(client), settings: macDefaults ? .macDefaults : .client(Part())
        )
        let written = try #require(try await LampSyncSettingsStore.read(from: client.store))
        let ledger = try #require(LampSyncBundleLedgers.deckDeletions(in: written.bundle))
        #expect(ledger.deletedAt == ["easter": Date(timeIntervalSince1970: 1_000), "sunday": date])
        #expect(try LampPresentationDeckSync.deletions(in: client.library.rootURL).isEmpty)
    }

    @Test(arguments: [false, true])
    func decksOffLeavesTheLedgersBytesWhenTheMirrorsDeletionsAreCovered(macDefaults: Bool) async throws {
        let client = try Client(savesSettings: true)
        defer { client.remove() }
        let held = LampPresentationDeckDeletionLedger(deletedAt: ["sunday": Date(timeIntervalSince1970: 3_000)])
        // Extra whitespace shows even a lossless re-encoding.
        let original = try held.encoded() + Data("  ".utf8)
        try await client.store.seed(LampSyncSettingsBundle(deckDeletions: original))
        try deleteFromMirror(of: client, at: 2_000)
        _ = try await client.pass(
            syncsDecks: false, mirroredDecksRoot: mirror(client), settings: macDefaults ? .macDefaults : .client(Part())
        )
        let written = try #require(try await LampSyncSettingsStore.read(from: client.store))
        #expect(written.bundle.deckDeletions == original)
    }

    @Test(arguments: [false, true])
    func aMirrorsDeletionsForAnotherServerStayHome(macDefaults: Bool) async throws {
        let client = try Client(savesSettings: true)
        defer { client.remove() }
        try deleteFromMirror(of: client, source: "another server", at: 2_000)
        _ = try await client.pass(
            syncsDecks: false, mirroredDecksRoot: mirror(client), settings: macDefaults ? .macDefaults : .client(Part())
        )
        let written = try #require(try await LampSyncSettingsStore.read(from: client.store))
        #expect(written.bundle.deckDeletions == nil)
    }

    @Test(arguments: [false, true])
    func aMacTakingAMirrorsDeletionRemovesTheDeckAndReapsItsFile(macDefaults: Bool) async throws {
        let mac = try Client(savesSettings: true)
        defer { mac.remove() }
        let phone = try Client(sharing: mac.store, savesSettings: true)
        defer { phone.remove() }
        let decks = LampPresentationDeckStore(rootURL: mac.library.rootURL)
        let deck = try decks.save(LampPresentationDeck(
            id: "sunday", title: "Sunday",
            slides: [.init(layout: .title, blocks: [.init(kind: .title, text: "Sunday")])]
        ))
        try FileManager.default.createDirectory(at: decks.assetsDirectoryURL, withIntermediateDirectories: true)
        try Data("image".utf8).write(to: decks.assetsDirectoryURL.appendingPathComponent("sun.jpg"))
        let saved = Date(timeIntervalSince1970: 1_000)
        try FileManager.default.setAttributes([.modificationDate: saved], ofItemAtPath: deck.path)
        _ = try await mac.pass()
        let path = try LampSyncFolderLayout.deckPath(deckID: "sunday")
        let asset = try LampSyncFolderLayout.deckAssetPath(filename: "sun.jpg")
        let presentations = mac.store.paths.filter { $0.hasPrefix(LampSyncFolderLayout.decksDirectory) }
        try #require(presentations.sorted() == [asset, path].sorted())

        // After the Mac published the deck, as a person's deletion is.
        try deleteFromMirror(of: phone, at: TimeInterval(LampPinnedClock.secondsAfterAnyRealDate))
        _ = try await phone.pass(
            syncsDecks: false, mirroredDecksRoot: mirror(phone), settings: macDefaults ? .macDefaults : .client(Part())
        )
        try #require(mac.store.body(at: path) != nil)
        _ = try await mac.pass()
        #expect(!FileManager.default.fileExists(atPath: deck.path))
        #expect(mac.store.body(at: path) == nil)
        let written = try #require(try await LampSyncSettingsStore.read(from: mac.store))
        #expect(written.bundle.manifest.entry(at: path)?.isMember != true)
        #expect(written.bundle.manifest.entry(at: asset)?.isMember == true)
    }

    /// Files renamed by hand: the deleted deck's name is on another deck.
    @Test func aDeletionLeavesAnotherDeckStoredUnderItsName() async throws {
        let mac = try Client(savesSettings: true)
        defer { mac.remove() }
        let phone = try Client(sharing: mac.store, savesSettings: true)
        defer { phone.remove() }
        let decks = LampPresentationDeckStore(rootURL: mac.library.rootURL)
        let other = try decks.save(LampPresentationDeck(
            id: "advent", title: "Advent",
            slides: [.init(layout: .title, blocks: [.init(kind: .title, text: "Advent")])]
        ))
        let named = decks.deckFileURL(for: "sunday")
        try FileManager.default.moveItem(at: other, to: named)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: named.path)
        // As an older Lamp published it.
        let path = try LampSyncFolderLayout.deckPath(deckID: "sunday")
        let body = try Data(contentsOf: named)
        let revision = try await mac.store.write(body, to: path, condition: .ifAbsent)
        try await mac.store.seed(.init(manifest: LampSyncLibraryManifest().recordingWrite(
            path, revision: revision, replacing: nil, at: 1_000_000
        )))
        _ = try await mac.pass()

        try deleteFromMirror(of: phone, at: TimeInterval(LampPinnedClock.secondsAfterAnyRealDate))
        _ = try await phone.pass(syncsDecks: false, mirroredDecksRoot: mirror(phone), settings: .client(Part()))
        for _ in 0..<2 { _ = try await mac.pass() }
        #expect(LampPresentationDeckSync.statedID(at: named) == "advent")
        #expect(mac.store.body(at: path) == body)
        let written = try #require(try await LampSyncSettingsStore.read(from: mac.store))
        #expect(written.bundle.manifest.entry(at: path)?.isMember == true)
    }

    /// Nothing writes one there, but the server must not hear of it.
    @Test(arguments: [false, true])
    func aRecordedIDThatIsNotOrdinaryIsNotPublished(macDefaults: Bool) async throws {
        let client = try Client(savesSettings: true)
        defer { client.remove() }
        try deleteFromMirror(of: client, at: 2_000)
        let date = Date(timeIntervalSince1970: 2_000)
        let record = LampPresentationDeckSync.decksDirectory(in: mirror(client))
            .appendingPathComponent(LampPresentationDeckSync.deletionsFilename(mirroring: client.source))
        try LampPresentationDeckDeletionLedger(deletedAt: ["a_b": date, "sunday": date]).encoded().write(to: record)
        _ = try await client.pass(
            syncsDecks: false, mirroredDecksRoot: mirror(client), settings: macDefaults ? .macDefaults : .client(Part())
        )
        let written = try #require(try await LampSyncSettingsStore.read(from: client.store))
        let ledger = try #require(LampSyncBundleLedgers.deckDeletions(in: written.bundle))
        #expect(ledger.deletedAt == ["sunday": date])
    }

    @Test(arguments: [false, true])
    func decksOffPrunesASharedExpiredTombstoneAndFinishesTheNextPass(macDefaults: Bool) async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
        defer { client.remove() }
        let path = SyncModuleFixture.study.path
        let manifest = try LampSyncLibraryManifest().removing(path, at: 1, revision: nil)
        try await store.seed(.init(manifest: manifest))
        let decks = LampPresentationDeckDeletionLedger(deletedAt: ["sunday": Date(timeIntervalSince1970: 1_000)])
        store.arrive(try LampSyncSettingsBundle(deckDeletions: decks.encoded(), manifest: manifest).encoded())

        // The first pass prunes the tombstone. A version left behind would
        // restore it on every attempt to contribute during the second pass.
        for turn in 0..<2 {
            if turn == 0, !macDefaults { try await merges(client, syncsDecks: false) }
            _ = try await client.pass(syncsDecks: false, settings: macDefaults ? .macDefaults : .client(Part()))
            let written = try #require(try await LampSyncSettingsStore.read(from: store))
            #expect(written.bundle.manifest.entry(at: path) == nil)
            #expect(written.versions.isEmpty)
            #expect(LampSyncBundleLedgers.deckDeletions(in: written.bundle) == decks)
        }
    }

    final class VersionedStore: LampSyncLibraryPassInstallChecksTests.MemoryStore, LampSyncVersionedStore, @unchecked Sendable {
        private let versionLock = NSLock()
        private var conflicts: [String: Data] = [:]
        private var count = 0
        var reads: Int { versionLock.withLock { count } }
        /// Runs as each read of the bundle begins, with its number.
        var onRead: ((Int) async throws -> Void)?

        func arrive(_ data: Data, revision: String = "late") {
            versionLock.withLock { conflicts[revision] = data }
        }
        func disappear() { versionLock.withLock { conflicts.removeAll() } }
        var versionRevisions: [String] { versionLock.withLock { conflicts.keys.sorted() } }

        func hasVersions(path: String) async throws -> Bool {
            versionLock.withLock { !conflicts.isEmpty }
        }

        func readWithVersions(
            path: String, into destination: URL
        ) async throws -> (current: LampSyncDownloadedFile?, versions: [LampSyncDownloadedFile]) {
            let number = versionLock.withLock { count += 1; return count }
            try await onRead?(number)
            let current = try await read(path: path, into: destination)
            let versions = versionLock.withLock { conflicts.sorted { $0.key < $1.key } }
            return (current, try versions.map { revision, bytes in
                let copy = destination.appendingPathExtension(revision)
                try bytes.write(to: copy)
                return LampSyncDownloadedFile(url: copy, revision: revision)
            })
        }

        func resolveVersions(
            of path: String, writing data: Data, ifRevision revision: String, resolving versions: Set<String>
        ) async throws -> String {
            guard versions.isSubset(of: versionRevisions) else { throw LampSyncConditionalWrite.WriteError.conflict }
            let written = try await write(data, to: path, condition: .ifRevision(revision))
            versionLock.withLock {
                for version in versions { conflicts[version] = nil }
            }
            return try #require(written)
        }

        func resolveVersions(of path: String, keeping revision: String, resolving versions: Set<String>) async throws {
            guard versions.isSubset(of: versionRevisions), try await self.revision(path: path) == revision else {
                throw LampSyncConditionalWrite.WriteError.conflict
            }
            versionLock.withLock { conflicts = conflicts.filter { !versions.contains($0.key) } }
        }
    }

    @Test func aClientLeavesTheMacJournalForTheMac() async throws {
        let client = try Client(savesSettings: true)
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
        let client = try Client(savesSettings: true)
        defer { client.remove() }
        _ = try await client.pass(defaultsDomain: .some(nil), settings: .client(Part()))
        let stored = client.defaults.persistentDomain(forName: client.suiteName)
        #expect(stored?["sync.macSettings.bases"] == nil)
        #expect(stored?["sync.sharedPreferences.bases"] == nil)
    }
}
