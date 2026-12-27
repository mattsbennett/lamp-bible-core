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

        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) {
            received.append(snapshot)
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
        _ = try await client.pass(settings: .client(part))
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

    /// The core merge leaves user settings alone, so the current bundle
    /// still compares equal even after the other phone's version arrives.
    @Test func thePartReceivesLateUserSettingsBeforeResolvingTheVersion() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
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

    @Test func aRemovedVersionPreparesThePartAgain() async throws {
        let store = VersionedStore()
        let client = try Client(sharing: store, savesSettings: true)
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

        _ = try await client.pass(syncsDecks: false, settings: macDefaults ? .macDefaults : .client(Part()))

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
        _ = try await client.pass(syncsDecks: false, settings: macDefaults ? .macDefaults : .client(part))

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
        try deleteFromMirror(of: phone, at: 2_000_000_000)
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

        try deleteFromMirror(of: phone, at: 2_000_000_000)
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
        for _ in 0..<2 {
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

        func arrive(_ data: Data, revision: String = "late") {
            versionLock.withLock { conflicts[revision] = data }
        }
        func disappear() { versionLock.withLock { conflicts.removeAll() } }

        func hasVersions(path: String) async throws -> Bool {
            versionLock.withLock { !conflicts.isEmpty }
        }

        func readWithVersions(
            path: String, into destination: URL
        ) async throws -> (current: LampSyncDownloadedFile?, versions: [LampSyncDownloadedFile]) {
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
            let written = try await write(data, to: path, condition: .ifRevision(revision))
            versionLock.withLock {
                for version in versions { conflicts[version] = nil }
            }
            return try #require(written)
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
