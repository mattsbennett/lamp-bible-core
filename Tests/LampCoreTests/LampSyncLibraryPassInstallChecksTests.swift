import Foundation
import GRDB
@testable import LampModuleKit
import LampTestSupport
import Testing
@testable import LampCore

/// Core's checks of what a pass promises about an editable collection
/// (`LampSyncEditableInstallChecks`), run against `LampSyncLibraryPass` over
/// a real `LampLibrary`: taking
/// another device's unchanged copy sends nothing back, a change made here
/// while the pass downloads is sent, and so is one waiting to go up when the
/// other device's copy arrives. The Mac runs the first two through its
/// controller; these run anywhere core does, Linux included.
@MainActor
struct LampSyncLibraryPassInstallChecksTests {
    @Test func highlightNamesSkipTombstonesOnASecondServer() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.saveVerseHighlight(
            translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 7, setID: "study"
        )
        try await client.library.recordHighlightSetModuleID("kjv-highlights", forSet: "study")
        _ = try await client.pass()
        let original = "Highlights/kjv-highlights.lamp"
        try #require(client.store.paths.contains(original))

        // Both the stored name and the first name minting would try belonged
        // to other sets here. Date their deletions after this set's save.
        let second = MemoryStore()
        let deletion: Int64 = 4_000_000_000_000
        let manifest = try LampSyncLibraryManifest()
            .removing(original, at: deletion, revision: nil)
            .removing("Highlights/study-highlights.lamp", at: deletion, revision: nil)
        try await second.seed(.init(manifest: manifest))
        let minted = "Highlights/study-highlights-2.lamp"
        for _ in 1...2 {
            _ = try await client.pass(secondStore: second)
            #expect(second.paths.filter { LampSyncFolderLayout.kind(of: $0) == .module(.highlights) } == [minted])
            #expect(try await client.library.highlightSets().map(\.id) == ["study"])
            #expect(client.lastOutcome?.deletedLocally.isEmpty == true)
        }
    }

    @Test func highlightNamesAvoidCaseAliasesOfDiscoveredModules() async throws {
        let publisher = try Client()
        defer { publisher.remove() }
        var records = LampSyncFileRecords()
        records.setHighlightModuleID("kjv-highlights", forSet: "set-1", in: publisher.source)
        try records.save(toLibraryAt: publisher.library.rootURL)
        let path = try await publisher.holding(.highlights).path
        try #require(path == "Highlights/kjv-highlights.lamp")

        let reader = try Client(sharing: publisher.store)
        defer { reader.remove() }
        try await reader.library.saveVerseHighlight(
            translationID: "KJVs", reference: 19_001_002, startOffset: 0, endOffset: 7, setID: "other"
        )
        try await reader.library.recordHighlightSetModuleID("KJV-highlights", forSet: "other")
        _ = try await reader.pass()
        let names = LampSyncFileRecords.load(fromLibraryAt: reader.library.rootURL).highlightModuleIDs(in: reader.source)
        #expect(names["set-1"] == "kjv-highlights")
        #expect(names["other"] == "other-highlights")
        #expect(reader.store.paths.contains("Highlights/other-highlights.lamp"))
    }

    @Test func highlightNamesSkipUnlistedManifestMembers() async throws {
        final class LaggingStore: MemoryStore, @unchecked Sendable {
            override func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
                try await super.list(directory: directory)?.filter { $0.path != "Highlights/kjv-highlights.lamp" }
            }
        }
        let publisher = try Client(sharing: LaggingStore())
        defer { publisher.remove() }
        var records = LampSyncFileRecords()
        records.setHighlightModuleID("kjv-highlights", forSet: "set-1", in: publisher.source)
        try records.save(toLibraryAt: publisher.library.rootURL)
        let path = try await publisher.holding(.highlights).path
        try #require(path == "Highlights/kjv-highlights.lamp")

        let reader = try Client(sharing: publisher.store)
        defer { reader.remove() }
        try await reader.library.saveVerseHighlight(
            translationID: "KJVs", reference: 19_001_002, startOffset: 0, endOffset: 7, setID: "other"
        )
        try await reader.library.recordHighlightSetModuleID("kjv-highlights", forSet: "other")
        _ = try await reader.pass()
        let names = LampSyncFileRecords.load(fromLibraryAt: reader.library.rootURL).highlightModuleIDs(in: reader.source)
        #expect(names["other"] == "other-highlights")
        #expect(reader.store.paths.contains("Highlights/other-highlights.lamp"))
    }

    @Test func highlightMintingReservesALaterSetsStoredNameFirst() async throws {
        let client = try Client()
        defer { client.remove() }
        for (id, name) in [("x", "First"), ("other", "Second")] {
            try await client.library.saveHighlightSet(.init(id: id, name: name, translationID: "KJVs"))
            try await client.library.saveVerseHighlight(
                translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 7, setID: id
            )
        }
        try await client.library.recordHighlightSetModuleID("x-highlights", forSet: "other")
        try #require(try await client.library.highlightSets().map(\.id) == ["x", "other"])
        _ = try await client.pass()
        let names = LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL).highlightModuleIDs(in: client.source)
        #expect(names["other"] == "x-highlights")
        #expect(names["x"] == "x-highlights-2")
    }

    @Test func highlightBackfillKeepsTheRecordedCopyAgreed() async throws {
        let client = try Client()
        defer { client.remove() }
        var records = LampSyncFileRecords()
        records.setHighlightModuleID("psalms-study", forSet: "set-1", in: client.source)
        try records.save(toLibraryAt: client.library.rootURL)
        let path = try await client.holding(.highlights).path
        let record = try #require(client.record(path))
        // An older library has the source's mapping but no name on the set.
        try await client.library.recordHighlightSetModuleID(nil, forSet: "set-1")
        let before = try #require(try await client.library.highlightSets().first)
        try #require(before.moduleID == nil)
        let ledger = try await client.library.personalDeletionLedger()
        let revision = try await client.store.revision(path: path)

        try await client.expectQuietPass()
        let after = try #require(try await client.library.highlightSets().first)
        #expect(after.moduleID == "psalms-study")
        #expect(after.lastModified == before.lastModified)
        #expect(try await client.library.personalDeletionLedger() == ledger)
        #expect(client.record(path) == record)
        #expect(try await client.store.revision(path: path) == revision)
    }

    @Test func highlightDiscoveryOutranksStoredNamesAndReservesTheServerPath() async throws {
        let publisher = try Client()
        defer { publisher.remove() }
        let path = try await publisher.holding(.highlights).path
        let serverID = try #require(LampSyncFolderLayout.remoteModuleID(of: path))
        let reader = try Client(sharing: publisher.store)
        defer { reader.remove() }
        for id in ["set-1", "other", "recorded"] {
            try await reader.library.saveVerseHighlight(
                translationID: "KJVs", reference: 19_001_002, startOffset: 0, endOffset: 7, setID: id
            )
        }
        try await reader.library.recordHighlightSetModuleID("elsewhere", forSet: "set-1")
        try await reader.library.recordHighlightSetModuleID(serverID, forSet: "other")
        try await reader.library.recordHighlightSetModuleID("old-name", forSet: "recorded")
        var prior = LampSyncFileRecords()
        prior.setHighlightModuleID("source-name", forSet: "recorded", in: reader.source)
        try prior.save(toLibraryAt: reader.library.rootURL)
        _ = try await reader.pass()
        let records = LampSyncFileRecords.load(fromLibraryAt: reader.library.rootURL)
        let names = records.highlightModuleIDs(in: reader.source)
        #expect(names["recorded"] == "source-name")
        #expect(names["set-1"] == serverID)
        #expect(names["other"] == nil)
        #expect(reader.lastResult?.foldedHighlightSets.map(\.from) == ["other"])
        #expect(reader.lastResult?.foldedHighlightSets.map(\.into) == ["set-1"])
        #expect(try await reader.library.highlightSets().allSatisfy { $0.id != "other" })
        #expect(try await reader.library.highlightSets().first { $0.id == "set-1" }?.moduleID == "elsewhere")
        #expect(try await reader.library.highlightSets().first { $0.id == "recorded" }?.moduleID == "old-name")
    }

    @Test func syncedHighlightSetKeepsItsPublishedNameOnASecondServer() async throws {
        let publisher = try Client()
        defer { publisher.remove() }
        var records = LampSyncFileRecords()
        records.setHighlightModuleID("psalms-study", forSet: "set-1", in: publisher.source)
        try records.save(toLibraryAt: publisher.library.rootURL)
        let path = try await publisher.holding(.highlights).path
        #expect(LampSyncFolderLayout.remoteModuleID(of: path) == "psalms-study")

        let reader = try Client(sharing: publisher.store)
        defer { reader.remove() }
        #expect(try await reader.pass().contains(path))
        #expect(try await reader.library.highlightSets().map(\.moduleID) == ["psalms-study"])

        let second = MemoryStore()
        _ = try await reader.pass(secondStore: second)
        #expect(second.paths.filter { LampSyncFolderLayout.kind(of: $0) == .module(.highlights) } == [path])
    }

    @Test func aMissingPictureHoldsBackOnlyItsWriting() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        let path = "Writing/writing.lamp"
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try await a.pass()
        let server = try #require(a.store.body(at: path))
        try await b.library.savePersonalDevotional(LampDevotional(
            id: "mine", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
            title: "Mine", content: "Draft", mediaJSON: #"[{"id":"pic","type":"image","filename":"sun.png"}]"#,
            created: date, lastModified: date
        ), preserveLastModified: true)
        try await b.library.setPersonalVerseNote(reference: 1_001_001, content: "Still published")
        try await b.library.createEditableModule(kind: .notes, name: "Study", renamedAt: 1)
        try await b.library.createEditableModule(kind: .devotional, name: "Daily", renamedAt: 1)
        _ = try await b.pass()
        let result = try #require(b.lastResult)
        #expect(result.outcome.failures == [])
        #expect(result.heldWritings.map(\.waitingToSync) == [
            "“Mine” is waiting to sync. Its file “sun.png” can’t be found here or on the server. "
                + "Copy its words into a new writing and add the pictures there. The writing is only on this device."
        ])
        #expect(result.gaps.isEmpty)
        #expect(a.store.body(at: path) == server)
        #expect(a.store.body(at: "Notes/study.lamp") != nil)
        #expect(a.store.body(at: "Writing/daily.lamp") != nil)
        let notes = try await a.reading("Notes/notes.lamp")
        #expect(try await notes.verseNotes(reference: 1_001_001).first?.content == "Still published")
    }

    @Test func eachWritingWithMissingPicturesIsNamedOnce() async throws {
        let client = try Client()
        defer { client.remove() }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try await LampLibrary.$fixedMilliseconds.withValue(1_800_000_000_000) {
            for id in ["a", "b"] {
                try await client.library.savePersonalDevotional(LampDevotional(
                    id: id, moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                    title: id, content: "Draft",
                    mediaJSON: #"[{"id":"x","type":"image","filename":"x.png"},{"id":"y","type":"image","filename":"y.png"}]"#,
                    created: date, lastModified: date
                ), preserveLastModified: true)
            }
            _ = try await client.pass()
            let result = try #require(client.lastResult)
            #expect(result.outcome.failures == [])
            #expect(result.heldWritings.map(\.title) == ["a", "b"])
            #expect(result.heldWritings.map(\.missingFiles) == [["x.png", "y.png"], ["x.png", "y.png"]])
            #expect(result.gaps.isEmpty)
        }
    }

    @Test func olderDeletionLeavesModuleWritingFilesAlone() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await library.createEditableModule(kind: .devotional, name: "Study")
        try await library.savePersonalDevotional(LampDevotional(
            id: "one", moduleID: "study", moduleName: "Study", title: "One", content: "Body",
            lastModified: Date(timeIntervalSince1970: 1_700_000_000)
        ), preserveLastModified: true)
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, "one", at: 1_600_000_000_000)
        try await library.mergePersonalDeletionLedger(ledger)
        try await client.store.seed(.init(personalDeletions: ledger.encoded()))
        let documents = LampWritingDocumentStore(rootURL: client.documentsRoot)
        #expect(try documents.write(Data([1]), writingID: "one", name: "Outline.md", replacing: nil))
        let reviews = LampWritingReviewStore(rootURL: library.rootURL)
        try reviews.save(LampWritingReview(writingID: "one"))
        var deck = LampPresentationDeck(title: "Talk", slides: [
            .init(layout: .scripture, blocks: [.init(kind: .title, text: "Talk")])
        ])
        deck.source = LampPresentationSource(kind: .devotional, id: "one")
        let file = try LampPresentationDeckStore(rootURL: library.rootURL).save(deck)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: file.path
        )
        _ = try await client.pass(syncsWorkspaceFiles: true)
        #expect(try await library.devotional(moduleID: "study", id: "one") != nil)
        #expect(try await library.heldWritingIDs() == ["one"])
        #expect(try await library.heldWritingModificationDates().first?.modified == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(try FileManager.default.fileExists(atPath: documents.url(writingID: "one", name: "Outline.md").path))
        #expect(try reviews.writingIDs() == ["one"])
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func decksOffLeavesDecksAndAssetsOnTheirOwnSide() async throws {
        let client = try Client(sharing: MemoryStore(listsRevisions: false))
        let other = try Client(sharing: client.store)
        defer { client.remove(); other.remove() }
        for (device, id) in [(client, "local"), (other, "remote")] {
            let decks = LampPresentationDeckStore(rootURL: device.library.rootURL)
            try FileManager.default.createDirectory(at: decks.assetsDirectoryURL, withIntermediateDirectories: true)
            try Data(id.utf8).write(to: decks.assetsDirectoryURL.appendingPathComponent("\(id).jpg"))
            _ = try decks.save(LampPresentationDeck(id: id, title: id, slides: [
                .init(layout: .image, blocks: [.init(kind: .image, assetPath: "Assets/\(id).jpg", altText: id)])
            ]))
        }
        _ = try await other.pass()
        let remote = try LampSyncFolderLayout.deckPath(deckID: "remote")
        let asset = try LampSyncFolderLayout.deckAssetPath(filename: "remote.jpg")
        let local = try LampSyncFolderLayout.deckPath(deckID: "local")
        let localAsset = try LampSyncFolderLayout.deckAssetPath(filename: "local.jpg")
        let before = try #require(other.lastOutcome?.written?.bundle.manifest)
        for path in [remote, asset] { try #require(before.entry(at: path)?.isMember == true) }

        client.store.forgetAsked()
        let installed = try await client.pass(syncsDecks: false)
        let outcome = try #require(client.lastOutcome)
        #expect(installed.isEmpty)
        #expect(outcome.uploaded.isEmpty)
        #expect(outcome.failures.isEmpty)
        let after = try #require(outcome.written?.bundle.manifest)
        for path in [remote, asset] {
            #expect(client.store.downloads(of: path) == 0)
            #expect(after.entry(at: path) == before.entry(at: path))
        }
        // This store omits revisions. Listing the asset folder would
        // trigger a separate revision request for each member.
        #expect(!client.store.asked.contains { $0.hasPrefix(LampSyncFolderLayout.deckAssetsDirectory) })
        for path in [local, localAsset] {
            #expect(client.store.body(at: path) == nil)
            #expect(after.entry(at: path) == nil)
        }
        for path in [remote, asset, local, localAsset] {
            #expect(!client.store.asked.contains(path))
            #expect(client.record(path) == nil)
        }
    }

    @Test func decksOffKeepsAListedTombstoneWithoutAskingForItsRevision() async throws {
        let client = try Client(sharing: MemoryStore(listsRevisions: false))
        defer { client.remove() }
        let path = try LampSyncFolderLayout.deckPath(deckID: "deleted")
        // No revision in the listing or on a live member. The file still
        // awaits reaping, long past the tombstone's lifetime.
        let manifest = try LampSyncLibraryManifest().removing(path, at: 1_000, revision: nil)
        try await client.store.seed(LampSyncSettingsBundle(manifest: manifest))
        _ = try await client.store.write(Data("unreaped".utf8), to: path, condition: .ifAbsent)

        _ = try await client.pass(syncsDecks: false)
        #expect(!client.store.asked.contains(path))
        #expect(client.store.body(at: path) != nil)
        let after = try #require(client.lastOutcome?.written?.bundle.manifest)
        #expect(after.entry(at: path) == manifest.entry(at: path))
    }

    private func saveOlderDeck(in client: Client, source: LampPresentationSource? = nil) throws -> URL {
        let decks = LampPresentationDeckStore(rootURL: client.library.rootURL)
        let url = try decks.save(LampPresentationDeck(
            id: "sunday", title: "Sunday", source: source,
            slides: [.init(layout: .title, blocks: [.init(kind: .title, text: "Sunday")])]
        ))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: url.path
        )
        return url
    }

    @Test func decksOffIgnoresANewerDeckDeletion() async throws {
        let client = try Client()
        defer { client.remove() }
        let deck = try saveOlderDeck(in: client)
        var incoming = LampPresentationDeckDeletionLedger()
        incoming.record("sunday", at: Date(timeIntervalSince1970: 2_000))
        try await client.store.seed(LampSyncSettingsBundle(deckDeletions: try incoming.encoded()))

        _ = try await client.pass(syncsDecks: false)
        #expect(FileManager.default.fileExists(atPath: deck.path))
        #expect(try LampPresentationDeckSync.deletions(in: client.library.rootURL).isEmpty)
    }

    @Test func decksOffKeepsADeletedWritingsDeck() async throws {
        let client = try Client()
        defer { client.remove() }
        let deck = try saveOlderDeck(in: client, source: .init(kind: .writing, id: "advent"))
        var incoming = LampPersonalDeletionLedger()
        incoming.recordDeletion(.devotional, "advent", at: 2_000_000)
        try await client.store.seed(LampSyncSettingsBundle(personalDeletions: try incoming.encoded()))

        _ = try await client.pass(syncsDecks: false)
        let personal = try await client.library.personalDeletionLedger()
        #expect(personal.entry(.devotional, "advent")?.deletedAt == 2_000_000)
        #expect(FileManager.default.fileExists(atPath: deck.path))
        #expect(try LampPresentationDeckSync.deletions(in: client.library.rootURL).isEmpty)
    }

    @Test func decksOffLeavesTheServersDeckLedgerByteForByte() async throws {
        let client = try Client()
        defer { client.remove() }
        try LampPresentationDeckSync.recordDeletion(
            of: "local", in: client.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        var incoming = LampPresentationDeckDeletionLedger()
        incoming.record("easter", at: Date(timeIntervalSince1970: 1_000))
        incoming.record("advent", at: Date(timeIntervalSince1970: 2_000))
        // Valid JSON with extra whitespace detects even a lossless re-encoding.
        let original = try incoming.encoded() + Data("  ".utf8)
        try await client.store.seed(LampSyncSettingsBundle(deckDeletions: original))
        try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Publish this")

        _ = try await client.pass(syncsDecks: false)
        let written = try #require(client.lastOutcome?.written?.bundle)
        #expect(written.manifest.entry(at: "Notes/notes.lamp")?.isMember == true)
        let local = try LampSyncFolderLayout.deckPath(deckID: "local")
        #expect(written.manifest.entry(at: local) == nil)
        let bytes = try #require(written.deckDeletions)
        #expect(LampPresentationDeckDeletionLedger.decoded(from: bytes) == incoming)
        #expect(bytes == original)
    }

    @Test func decksOffReportsNoRefusalForABlockedDeckOrAsset() async throws {
        let client = try Client()
        defer { client.remove() }
        let deck = try saveOlderDeck(in: client)
        let assets = LampPresentationDeckStore(rootURL: client.library.rootURL).assetsDirectoryURL
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let asset = assets.appendingPathComponent("blocked.jpg")
        try Data("image".utf8).write(to: asset)
        // Block both files after enumeration, just before hashing. This
        // works even where the test runner can read a mode-000 file.
        _ = try await client.pass(syncsDecks: false, whileGathering: {
            for url in [deck, asset] {
                do {
                    try FileManager.default.removeItem(at: url)
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                } catch { Issue.record(error) }
            }
        })
        #expect(client.lastOutcome?.failures == [])
    }

    @Test func theGatherAndTheInstallUseTheClientsWording() async throws {
        let client = try Client()
        let other = try Client(sharing: client.store)
        defer { client.remove(); other.remove() }
        let names = ["blocked.png", "occupied.png", "different.png"]
        _ = try await other.library.install(from: CommentaryFixture.lamp(id: "study", pictures: names, in: other.root))
        let origin = other.library.rootURL.appendingPathComponent("Media/Commentaries/study")
        try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
        for name in names { try Data("theirs".utf8).write(to: origin.appendingPathComponent(name)) }
        _ = try await other.pass()

        // One refusal at gather time, two more as the downloads land.
        let folder = client.library.rootURL.appendingPathComponent("Media/Commentaries/study")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("blocked.png"), withIntermediateDirectories: true)
        client.store.beforeDownload("CommentaryMedia/study/occupied.png") {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("occupied.png"), withIntermediateDirectories: true)
        }
        client.store.beforeDownload("CommentaryMedia/study/different.png") {
            try Data("mine".utf8).write(to: folder.appendingPathComponent("different.png"))
        }
        _ = try await client.pass(here: "this iPhone")
        let failures = try #require(client.lastOutcome?.failures)
        #expect(failures.count == names.count)
        for name in names {
            let reason = try #require(failures.first { $0.contains(name) })
            #expect(reason.contains("this iPhone"))
            #expect(!reason.contains("Mac"))
        }
    }

    @Test func aNewDictionaryHoldsBackOnlyItsKindsFirstCopies() async throws {
        let publisher = try Client()
        let other = try Client(sharing: publisher.store)
        defer { publisher.remove(); other.remove() }
        let server = publisher.store
        _ = try await other.library.install(from: DictionaryMediaFixture.lamp(id: "new", in: other.root))
        _ = try await other.pass()
        _ = try await publisher.library.install(from: DictionaryMediaFixture.lamp(id: "words", in: publisher.root))
        _ = try await publisher.library.install(from: CommentaryFixture.lamp(id: "study", pictures: ["one.png"], in: publisher.root))
        let bytes = Data("picture".utf8)
        for folder in ["Dictionaries/words", "Commentaries/study"] {
            let url = publisher.library.rootURL.appendingPathComponent("Media/\(folder)/one.png")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url)
        }
        let picture = "DictionaryMedia/words/one.png"
        let installed = try await publisher.pass()
        #expect(installed.contains("Dictionaries/new.lamp"))
        #expect(server.body(at: picture) == nil)
        #expect(server.body(at: "CommentaryMedia/study/one.png") == bytes)
        _ = try await publisher.pass()
        #expect(server.body(at: picture) == bytes)
        let received = try await other.pass()
        #expect(received.contains(picture))
        let local = other.library.rootURL.appendingPathComponent("Media/Dictionaries/words/one.png")
        #expect(try Data(contentsOf: local) == bytes)
        server.forgetAsked()
        _ = try await other.pass()
        #expect(!server.asked.contains { $0.hasPrefix("DictionaryMedia/") })
    }

    enum Collection: String, CaseIterable, Sendable {
        case notes, highlights, writing, notesModule, writingModule

        /// The kind its file is published as.
        var kind: LampSyncFileKind {
            switch self {
            case .notes, .notesModule: .module(.notes)
            case .highlights: .module(.highlights)
            case .writing, .writingModule: .module(.devotionals)
            }
        }
    }

    @Test(arguments: Collection.allCases)
    func anUnchangedInstallSendsNothing(_ collection: Collection) async throws {
        let client = try Client()
        defer { client.remove() }
        let device = try await client.holding(collection)
        try await LampSyncEditableInstallChecks.anUnchangedInstallSendsNothing(device)
    }

    @Test(arguments: Collection.allCases)
    func aChangeMadeWhileThePassDownloadsIsSent(_ collection: Collection) async throws {
        let client = try Client()
        defer { client.remove() }
        let device = try await client.holding(collection)
        let library = client.library
        try await LampSyncEditableInstallChecks.anEditDuringAPassIsSent(device) {
            client.store.beforeDownload(device.path) { try await Self.addSomething(to: collection, in: library) }
        }
        #expect(!client.store.isArmed(device.path), "the change was made, during a download")
        #expect(try await Self.holdsTheAddition(collection, in: library), "and is still here")
        #expect(try await Self.holdsTheAddition(collection, in: client.reading(device.path)), "and is in what went up")
    }

    /// A change made here after the other device published, before the
    /// pass: what the gather exports is it, and the pass sends it.
    @Test(arguments: Collection.allCases)
    func aChangeWaitingToGoUpIsSent(_ collection: Collection) async throws {
        let client = try Client()
        defer { client.remove() }
        let device = try await client.holding(collection)
        let library = client.library
        try await LampSyncEditableInstallChecks.aPendingPublicationIsSent(device) {
            try await Self.addSomething(to: collection, in: library)
        }
        #expect(try await Self.holdsTheAddition(collection, in: client.reading(device.path)), "it is in what went up")
    }

    // Preserve the Linux test inventory identifiers for the old pass configurations.
    @Test("A documents-only pass takes in a writing's documents and leaves other workspace files alone")
    func aClientWithoutWorkspacesLeavesAWritingsDocumentsAlone() async throws {
        let client = try Client()
        defer { client.remove() }
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let origin = LampWritingWorkspace.url(libraryRootURL: other.library.rootURL, writingID: "w")
        let destination = LampWritingWorkspace.url(libraryRootURL: client.library.rootURL, writingID: "w")
        let body = Data("An outline.".utf8)
        try FileManager.default.createDirectory(at: origin.appendingPathComponent("context"), withIntermediateDirectories: true)
        try body.write(to: origin.appendingPathComponent("outline.md"))
        try body.write(to: origin.appendingPathComponent("context/map.pdf"))
        _ = try await other.pass(syncsWorkspaceFiles: true)
        let published = try #require(try await client.store.revision(path: path))
        client.store.forgetAsked()
        #expect(try await client.pass().contains(path))
        #expect(try Data(contentsOf: destination.appendingPathComponent("outline.md")) == body)
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("context/map.pdf").path))
        #expect(!client.store.asked.contains { $0.contains("/Context/") })
        #expect(try await client.pass().isEmpty)
        #expect(try await client.store.revision(path: path) == published)
    }

    @Test func aPassPublishesTheKeptCopyWithTheClientsName() async throws {
        let client = try Client()
        defer { client.remove() }
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        let origin = LampWritingWorkspace.url(libraryRootURL: other.library.rootURL, writingID: "w")
        let destination = LampWritingWorkspace.url(libraryRootURL: client.library.rootURL, writingID: "w")
        try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
        try Data("agreed".utf8).write(to: origin.appendingPathComponent("outline.md"))
        _ = try await other.pass()
        _ = try await client.pass()
        try Data("mine".utf8).write(to: destination.appendingPathComponent("outline.md"))
        try Data("theirs".utf8).write(to: origin.appendingPathComponent("outline.md"))
        _ = try await other.pass()

        let receiver = PublicationRecorder()
        let editor = LampWorkspaceDocumentsTakenIn(in: destination)
        _ = try await client.pass(receiver: receiver)

        let changes = receiver.changes
        try #require(changes.map(\.source) == [.keptCopy, .download])
        #expect(changes[0].url.lastPathComponent.contains("Test device"))
        #expect(changes[0].installed == Data("mine".utf8))
        #expect(changes[1].installed == Data("theirs".utf8))
        for change in changes {
            let observed = editor.changes(at: change.url, after: 0, through: change.generation)
            #expect(observed.map(\.id) == [change.id])
        }
    }

    @Test("A pass reads workspace records at the same root as its exporter")
    func aPassReadsWorkspaceRecordsWhereTheParticipantKeepsThem() async throws {
        let client = try Client()
        defer { client.remove() }
        let workspace = client.documentsRoot.appendingPathComponent("W1", isDirectory: true)
        let away = "Workspaces/Writing/W1/Context/away.pdf"
        let retired = "Workspaces/Writing/W1/Revisions/1-A.json"
        let replaced = "Workspaces/Writing/W1/Context/replaced.pdf"
        let source = workspace.appendingPathComponent("context/away.pdf")
        let revision = workspace.appendingPathComponent(".lamp/revisions/1-A.json")
        for file in [source, revision] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("original".utf8).write(to: file)
        }
        // Keep the tombstone inside the retention window without reading the clock.
        let deletion: Int64 = 4_000_000_000_000
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) {
            $0.record(replaced, at: deletion, for: client.source)
        }
        _ = try await client.pass(syncsWorkspaceFiles: true)
        let manifest = try #require(client.lastOutcome?.written?.bundle.manifest)
        try #require(manifest.entry(at: away)?.isMember == true)
        try #require(manifest.entry(at: retired)?.isMember == true)
        try #require(manifest.entry(at: replaced)?.deletedAt == deletion)

        // Retire the uploaded revision, offload one source and attach a
        // replacement after the other source's deletion.
        try FileManager.default.removeItem(at: source)
        try FileManager.default.removeItem(at: revision)
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B", in: workspace,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        try Data("\(UUID().uuidString) 1-A.json;\n".utf8)
            .write(to: workspace.appendingPathComponent(".lamp/retired-revisions.json"))
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded("Context/away.pdf")
        ledger.presentSince["Context/replaced.pdf"] = deletion + 1
        try await ledger.save(in: workspace)
        let replacement = workspace.appendingPathComponent("context/replaced.pdf")
        try FileManager.default.createDirectory(
            at: replacement.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("replacement".utf8).write(to: replacement)
        client.store.forgetAsked()
        let taken = try await client.pass(syncsWorkspaceFiles: true)
        #expect(client.lastOutcome?.failures.isEmpty == true)
        #expect(!client.store.asked.contains(away))
        #expect(!taken.contains(retired))
        #expect(client.store.body(at: replaced) == Data("replacement".utf8))
    }

    @Test func restoringASourceCancelsOnlyTheInspectedRemoval() async throws {
        let client = try Client()
        defer { client.remove() }
        let folder = client.documentsRoot.appendingPathComponent("W1/context")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["map.pdf", "other.pdf"] {
            try Data("map".utf8).write(to: folder.appendingPathComponent(name))
        }
        let paths = ["map.pdf", "other.pdf"].map { "Workspaces/Writing/W1/Context/" + $0 }
        let library = client.library.rootURL
        try LampSyncRemovedModules.update(inLibraryAt: library) { queue in
            for path in paths { queue.record(path, at: 100, for: client.source) }
        }
        _ = try await client.pass(syncsWorkspaceFiles: true, whileGathering: {
            do {
                try LampSyncRemovedModules.update(inLibraryAt: library) { $0.record(paths[0], at: 200) }
            } catch { Issue.record(error) }
        })
        #expect(client.lastOutcome?.tombstoned.isEmpty == true)
        #expect(LampSyncRemovedModules.load(fromLibraryAt: library).removedAt == [paths[0]: 200])
    }

    @Test func aManifestRemovalCarriesTheGatheredDigest() async throws {
        let client = try Client()
        defer { client.remove() }
        let root = client.documentsRoot
        // A tombstone takes a source only from a writing held here.
        try await client.library.savePersonalDevotional(LampDevotional(
            id: "W1", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "W1", content: "Words"
        ))
        let writing = LampWritingWorkspaceLayout.directoryName(for: "W1")
        let path = "Workspaces/Writing/\(writing)/Context/map.pdf"
        let deletion: Int64 = 4_000_000_000_000
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) {
            $0.record(path, at: deletion, for: client.source)
        }
        _ = try await client.pass(syncsWorkspaceFiles: true)
        try #require(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion)

        // The record of this file says nothing of its bytes. Only the gather knows them.
        try client.noteShared(path)
        let folder = root.appendingPathComponent(writing, isDirectory: true)
        let file = folder.appendingPathComponent("context/map.pdf")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("map".utf8).write(to: file)
        var ledger = LampWorkspaceFileLedger()
        try ledger.noteChanges(in: folder)
        try await ledger.save(in: folder)
        try #require(ledger.synced?["Context/map.pdf"] != nil)
        _ = try await client.pass(syncsWorkspaceFiles: true)
        #expect(client.lastOutcome?.deletedLocally == [path])
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(LampWorkspaceFileLedger.load(in: folder).synced?["Context/map.pdf"] == nil)
    }

    @Test func aDocumentsOnlyPassSkipsRevisionInventory() async throws {
        let client = try Client()
        defer { client.remove() }
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        let path = "Workspaces/Writing/W1/Revisions/1-A.json"
        let file = other.documentsRoot.appendingPathComponent("W1/.lamp/revisions/1-A.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: file)
        _ = try await other.pass(syncsWorkspaceFiles: true)
        try #require(other.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)

        client.store.forgetAsked()
        _ = try await client.pass()
        #expect(!client.store.asked.contains { $0.contains("/Revisions") })
        #expect(!FileManager.default.fileExists(atPath: client.documentsRoot.appendingPathComponent("W1/.lamp/revisions").path))
    }

    #if !canImport(Darwin)
    /// Off Apple, a pass told no domain for its settings, with no bundle
    /// identifier to take for one, stops with a reason before it reads the
    /// server, rather than at its first settings read.
    @Test func withoutASettingsDomainThePassStopsBeforeItBegins() async throws {
        let client = try Client()
        defer { client.remove() }
        #expect(Bundle.main.bundleIdentifier == nil, "a test process names none here")
        await #expect(throws: LampSyncLibraryPass.PassError.noSettingsDomain) {
            _ = try await client.pass(defaultsDomain: .some(nil))
        }
        #expect(client.store.paths.isEmpty && client.store.asked.isEmpty)
    }
    #endif

    /// A second pass over a library while one runs stops before it begins,
    /// through a link to it too: both would load the same records, and the
    /// last to save would erase what the other recorded. Another library's
    /// pass goes ahead.
    @Test func asecondPassOverOneLibraryWaitsItsTurn() async throws {
        let client = try Client()
        defer { client.remove() }
        let second = Outcome()
        _ = try await client.pass(whileGathering: { @MainActor in
            do {
                _ = try await client.pass()
                second.set("ran")
            } catch {
                second.set(String(describing: error))
            }
        })
        #expect(second.value == String(describing: LampSyncLibraryPass.PassError.alreadyRunning))
        // Through a link to the library too.
        let link = client.root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: client.library.rootURL)
        _ = try await client.pass(whileGathering: { @MainActor in
            do {
                _ = try await client.pass(through: link)
                second.set("ran")
            } catch {
                second.set(String(describing: error))
            }
        })
        #expect(second.value == String(describing: LampSyncLibraryPass.PassError.alreadyRunning), "through a link")
        let another = try Client()
        defer { another.remove() }
        _ = try await client.pass(whileGathering: { @MainActor in
            do {
                _ = try await another.pass()
                second.set("ran")
            } catch {
                second.set(String(describing: error))
            }
        })
        #expect(second.value == "ran", "another library")
        _ = try await client.pass()
    }

    @Test("A documents-only pass weighs a review record against the document's deletion")
    func withoutWorkspacesADocumentsMarksAreNotWeighedAgainstIt() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Advent", content: "A writing with an outline.", isEditable: true
        ))
        let store = LampWritingReviewStore(rootURL: client.library.rootURL)
        try store.save(LampWritingReview(writingID: "w", document: "outline.md"))
        let document = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let key = try #require(try store.reviewed().first?.documentKey)
        let record = try LampSyncFolderLayout.writingReviewPath(writingID: "w", documentKey: key)
        _ = try await client.pass()
        try #require(client.store.body(at: record) != nil)
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) {
            $0.record(document, at: 4_000_000_000_000, for: client.source)
        }

        _ = try await client.pass()

        #expect(try store.review(writingID: "w", documentKey: key) == nil)
        #expect(client.lastOutcome?.tombstoned.contains(record) == true)
    }

    /// Something added, never a change to what both sides hold, so taking
    /// the other device's copy in is a merge with no conflict.
    private static func addSomething(to collection: Collection, in library: LampLibrary) async throws {
        switch collection {
        case .notes, .notesModule:
            let module = collection == .notes ? LampPersonalModule.notes.id : "study"
            try await library.setPersonalVerseNote(
                reference: 1_001_002, moduleID: module, content: "Added while the pass downloaded."
            )
        case .highlights:
            try await library.saveVerseHighlight(
                translationID: "KJVs", reference: 19_001_002, startOffset: 0, endOffset: 5, setID: "set-1"
            )
        case .writing, .writingModule:
            let module = collection == .writing ? LampPersonalModule.writing.id : "study"
            _ = try await library.savePersonalDevotional(LampDevotional(
                id: "epiphany", moduleID: module, moduleName: "My Writing",
                title: "Epiphany", content: "Added while the pass downloaded.", isEditable: true
            ))
        }
    }

    private static func holdsTheAddition(_ collection: Collection, in library: LampLibrary) async throws -> Bool {
        switch collection {
        case .notes: try await !library.verseNotes(reference: 1_001_002).isEmpty
        case .notesModule: try await !library.verseNotes(reference: 1_001_002, moduleID: "study").isEmpty
        case .writingModule: try await library.devotional(moduleID: "study", id: "epiphany") != nil
        case .highlights: try await !library.verseHighlights(translationID: "KJVs", reference: 19_001_002).isEmpty
        case .writing: try await library.personalDevotionals().contains { $0.id == "epiphany" }
        }
    }

    private func archive(_ fixture: SyncModuleFixture, in root: URL, changing sql: String) throws -> URL {
        let file = try fixture.file(in: root, content: "Daybreak")
        let database = root.appendingPathComponent("older.sqlite")
        try LampZlib.decompress(fileAt: file, to: database)
        let queue = try DatabaseQueue(path: database.path)
        try queue.write { try $0.execute(sql: sql) }
        try queue.close()
        try LampZlib.compress(Data(contentsOf: database)).write(to: file)
        return file
    }

    // Each case opens a direct library and runs a whole pass on another.
    @Test(.serialized, arguments: [
        (SyncModuleFixture.study, "identity", "DROP TABLE module_format; DROP TABLE module_meta"),
        // With no entry owners to contradict it, a scratch filename used to pass as the ID.
        (.daily, "identity", "DELETE FROM module_format; DELETE FROM module_meta; DELETE FROM devotional_entries"),
        (.study, "note_entries.module_id", "DROP INDEX idx_note_module; ALTER TABLE note_entries DROP COLUMN module_id"),
        (.study, "note_entries.search_text", "ALTER TABLE note_entries DROP COLUMN search_text"),
        (.study, "note_entries.rowid", "ALTER TABLE note_entries ADD COLUMN rowid TEXT"),
        (.daily, "devotional_entries.rowid", "ALTER TABLE devotional_entries ADD COLUMN OiD TEXT"),
        (.daily, "devotional_entries.rowid", "ALTER TABLE devotional_entries ADD COLUMN _ROWID_ TEXT AS (title)"),
        (.study, "note_entries.rowid", """
            ALTER TABLE note_entries RENAME TO stored_notes;
            CREATE VIEW note_entries AS SELECT * FROM stored_notes
            """),
        (.daily, "devotional_entries.rowid", """
            ALTER TABLE devotional_entries RENAME TO stored_writings;
            CREATE VIEW devotional_entries AS SELECT * FROM stored_writings
            """),
        (.study, "note_entries.rowid", """
            DROP TABLE note_entries;
            CREATE TABLE note_entries (
                id TEXT PRIMARY KEY, module_id, verse_id, book, chapter, verse, title, content,
                verse_refs_json, footnotes_json, last_modified, search_text
            ) WITHOUT ROWID
            """),
        (.daily, "devotional_entries.series_name", "ALTER TABLE devotional_entries DROP COLUMN series_name"),
        (.daily, "devotional_entries.series_order", "DROP INDEX idx_dev_series; ALTER TABLE devotional_entries DROP COLUMN series_order"),
        (.daily, "devotional_entries.date", "DROP INDEX idx_dev_date; ALTER TABLE devotional_entries DROP COLUMN date"),
        (.daily, "devotional_entries.search_text", "ALTER TABLE devotional_entries DROP COLUMN search_text"),
        (.daily, "devotional_entries.subtitle", "ALTER TABLE devotional_entries DROP COLUMN subtitle"),
    ])
    func anIncompleteModuleIsNeitherInstalledNorFolded(_ fixture: SyncModuleFixture, missing: String, sql: String) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try archive(fixture, in: client.root, changing: sql)
        let error: LampPortableModuleInspector.InspectionError = missing == "identity"
            ? .missingIdentity : .missingImportSchema(missing)
        let direct = LampLibrary(rootURL: client.root.appendingPathComponent("Direct"))
        await #expect(throws: error) { try await direct.install(from: file) }
        try await expectNoInstalledFiles(in: direct)

        _ = try await LampSyncSettingsStore.readOrClaim(from: client.store)
        _ = try await client.store.write(fileAt: file, to: fixture.path, condition: .ifAbsent)
        _ = try await client.pass()

        let outcome = try #require(client.lastOutcome)
        #expect(outcome.failures == ["\(fixture.path): \(error.localizedDescription)"])
        #expect(!outcome.installed.contains(fixture.path))
        #expect(client.record(fixture.path) == nil)
        try await expectNoInstalledFiles(in: client.library)
        #expect(try await client.library.verseNotes(reference: 1_001_001).isEmpty)
        #expect(try await client.library.personalDevotionals().isEmpty)
    }

    // An archive installed under a scratch name can be invisible to the inventory.
    private func expectNoInstalledFiles(in library: LampLibrary) async throws {
        #expect(try await library.installedModules().isEmpty)
        for folder in ["Modules", "Databases"] {
            let files = try FileManager.default.contentsOfDirectory(atPath: library.rootURL.appendingPathComponent(folder).path)
            #expect(files.isEmpty)
        }
    }

    @Test(.serialized, arguments: SyncModuleFixture.allCases, ["module_format", "module_meta"])
    func eitherIdentitySufficesForASearchableModule(_ fixture: SyncModuleFixture, dropping table: String) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try archive(fixture, in: client.root, changing: "DROP TABLE \(table)")
        _ = try await LampSyncSettingsStore.readOrClaim(from: client.store)
        _ = try await client.store.write(fileAt: file, to: fixture.path, condition: .ifAbsent)
        _ = try await client.pass()

        #expect(client.lastOutcome?.failures.isEmpty == true)
        #expect(client.lastOutcome?.installed.contains(fixture.path) == true)
        let results = try await client.library.searchModules(query: "Daybreak", kinds: [.notes, .devotional])
        #expect(results.map(\.moduleID) == [fixture.rawValue])
    }

    @Test(arguments: SyncModuleFixture.allCases)
    func aFormatIDAloneCanBecomeEditable(_ fixture: SyncModuleFixture) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try archive(fixture, in: client.root, changing: "DROP TABLE module_meta")
        try await client.library.install(from: file)
        _ = try await client.pass(adoptsEditableModules: true)
        #expect(client.lastResult?.adoption.map(\.verdict) == [.adopted])
        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastOutcome?.uploaded.contains(fixture.path) == true)
        let module = try #require(try await client.library.editableModule(id: fixture.rawValue))
        #expect(module.name == fixture.rawValue)
        #expect(module.renamedAt == nil)
        #expect(try await client.library.installedModuleFiles().isEmpty)
        // The installed file can supply its identity alone. A subsequent
        // sync merge still needs the portable record in module_meta.
        await #expect(throws: LampLibraryError.unsupportedModuleSchema) {
            try await client.library.mergeEditableModuleForSync(
                from: file, expectedID: fixture.rawValue, expectedKind: module.kind
            )
        }
    }

    @Test(arguments: [
        (SyncModuleFixture.study, "UPDATE note_entries SET verse_id = 0"),
        (.daily, "UPDATE devotional_entries SET id = ''"),
        (.study, "UPDATE note_entries SET id = NULL")
    ])
    func anUnrepresentableEntryKeepsItsArchive(_ fixture: SyncModuleFixture, sql: String) async throws {
        let client = try Client()
        defer { client.remove() }
        let archive = try Data(contentsOf: archive(fixture, in: client.root, changing: sql))
        // An install refuses some of these now. One made before it did is
        // still in the library.
        try await client.library.install(from: fixture.file(in: client.root, content: "Daybreak"))
        for (folder, contents) in [("Modules", archive), ("Databases", try LampZlib.decompress(archive))] {
            let url = client.library.rootURL.appendingPathComponent(folder)
            let name = try #require(try FileManager.default.contentsOfDirectory(atPath: url.path).first)
            try contents.write(to: url.appendingPathComponent(name))
        }
        let result = try await client.library.makeInstalledModulesEditable()
        guard case .leftInstalled(.unreadable) = result.first?.verdict else {
            Issue.record("An entry would be lost or given a new ID")
            return
        }
        #expect(try await client.library.editableModules().isEmpty)
        #expect(try await client.library.installedModuleFiles().count == 1)
    }

    @Test func aNullWritingIDDoesNotBlockSyncOfOtherWritings() async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try archive(.daily, in: client.root, changing: """
            INSERT INTO devotional_entries(id, module_id, title, content_json, created)
            VALUES (NULL, 'daily', 'Unreadable', '[]', 1700000000)
            """)
        try await client.library.createEditableModule(kind: .devotional, name: "Daily", id: "daily", renamedAt: nil)
        let span = try await client.library.mergeEditableModuleForSync(
            from: file, expectedID: "daily", expectedKind: .devotional
        )
        #expect(span.result.importedCount == 1)
        #expect(span.result.skippedCount == 1)
        #expect(try await client.library.devotionals(moduleID: "daily").map(\.id) == ["morning"])
    }

    @Test func notesListedAsABookCannotReplaceSyncedNotes() async throws {
        let client = try Client()
        defer { client.remove() }
        let study = SyncModuleFixture.study
        try await client.library.install(from: study.file(in: client.root, content: "Current"))
        _ = try await client.pass()
        let installed = try #require(try await client.library.installedModuleFiles().first)
        let current = try Data(contentsOf: installed.fileURL)
        let previous = try #require(client.record(study.path))
        let path = "Books/study.lamp"
        let replacement = try study.file(in: client.root, content: "Misfiled")
        _ = try await client.store.write(fileAt: replacement, to: path, condition: .ifAbsent)

        _ = try await client.pass()

        let error = LampPortableModuleInspector.InspectionError.wrongKind(expected: .book, actual: .notes)
        #expect(client.lastOutcome?.failures == ["\(path): \(error.localizedDescription)"])
        #expect(client.record(path) == nil)
        #expect(client.record(study.path) == previous)
        #expect(try Data(contentsOf: installed.fileURL) == current)
        let notes = try await client.library.moduleVerseNotes(moduleID: "study", reference: 1_001_001)
        #expect(notes.map(\.content) == ["Current"])
    }

    @Test(arguments: [LampModuleKind.notes, .devotional, .commentary, .dictionary, .plan, .quiz, .translation])
    func aMisfiledBookCannotChangeAnUnpublishedBookOrItsUpload(_ expected: LampModuleKind) async throws {
        let path = try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(expected), moduleID: "study")
        let client = try Client()
        defer { client.remove() }
        let source = try SyncModuleFixture.studyBook(in: client.root)
        let book = try await client.library.install(from: source)
        let installed = try #require(try await client.library.installedModuleFiles().first)
        let database = try #require(FileManager.default.contentsOfDirectory(
            at: client.library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        ).first { $0.pathExtension == "sqlite" })
        let bookBytes = try Data(contentsOf: installed.fileURL)
        let databaseBytes = try Data(contentsOf: database)
        let other = try SyncModuleFixture.studyBook(in: client.root.appendingPathComponent("Other"), title: "Replacement")
        _ = try await LampSyncSettingsStore.readOrClaim(from: client.store)
        _ = try await client.store.write(fileAt: other, to: path, condition: .ifAbsent)

        _ = try await client.pass()

        let outcome = try #require(client.lastOutcome)
        let error = LampPortableModuleInspector.InspectionError.wrongKind(expected: expected, actual: .book)
        #expect(outcome.failures == ["\(path): \(error.localizedDescription)"])
        #expect(!outcome.installed.contains(path))
        #expect(client.record(path) == nil)
        #expect(try await client.library.installedModules() == [book])
        #expect(try Data(contentsOf: installed.fileURL) == bookBytes)
        #expect(try Data(contentsOf: database) == databaseBytes)
        #expect(outcome.uploaded.contains("Books/study.lamp"))
        #expect(client.store.body(at: "Books/study.lamp") == bookBytes)
        #expect(try client.store.body(at: path) == Data(contentsOf: other))
    }

    @Test func theListedAndEmbeddedIDsMustUseTheSameUTF8() async throws {
        let client = try Client()
        defer { client.remove() }
        let listed = "Caf\u{e9}"
        let embedded = "Cafe\u{301}"
        let path = "Notes/\(listed).lamp"
        let bytes = try LampPersonalNotesFile.archive(rows: [], moduleID: embedded, name: "Notes")
        _ = try await LampSyncSettingsStore.readOrClaim(from: client.store)
        _ = try await client.store.write(bytes, to: path, condition: .ifAbsent)

        _ = try await client.pass()

        let error = LampLibraryError.moduleIdentifierMismatch(expected: listed, actual: embedded)
        #expect(client.lastOutcome?.failures == ["\(path): \(error.localizedDescription)"])
        #expect(client.record(path) == nil)
        try await expectNoInstalledFiles(in: client.library)
    }

    @Test func aDifferentRemoteIDCannotReplaceUnpublishedNotesOrTheirUpload() async throws {
        let client = try Client()
        defer { client.remove() }
        let study = SyncModuleFixture.study
        try await client.library.install(from: study.file(in: client.root, content: "Unpublished"))
        let installed = try #require(try await client.library.installedModuleFiles().first)
        let database = try #require(FileManager.default.contentsOfDirectory(
            at: client.library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        ).first { $0.pathExtension == "sqlite" })
        let archiveBytes = try Data(contentsOf: installed.fileURL)
        let databaseBytes = try Data(contentsOf: database)
        let path = "Notes/other.lamp"
        let incoming = try study.file(in: client.root, content: "Replacement")
        _ = try await LampSyncSettingsStore.readOrClaim(from: client.store)
        _ = try await client.store.write(fileAt: incoming, to: path, condition: .ifAbsent)

        _ = try await client.pass()

        let outcome = try #require(client.lastOutcome)
        let error = LampLibraryError.moduleIdentifierMismatch(expected: "other", actual: "study")
        #expect(outcome.failures == ["\(path): \(error.localizedDescription)"])
        #expect(!outcome.installed.contains(path))
        #expect(client.record(path) == nil)
        #expect(try Data(contentsOf: installed.fileURL) == archiveBytes)
        #expect(try Data(contentsOf: database) == databaseBytes)
        #expect(outcome.uploaded.contains(study.path))
        #expect(client.store.body(at: study.path) == archiveBytes)
        #expect(try client.store.body(at: path) == Data(contentsOf: incoming))
    }

    @Test func aWithheldFolderMemberStaysEvicted() async throws {
        let client = try Client()
        defer { client.remove() }
        let root = client.root.appendingPathComponent("Server")
        let path = "Books/study.lamp"
        let file = root.appendingPathComponent(path)
        let placeholder = LampSyncDirectoryStore.placeholder(for: file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: placeholder)
        let manifest = try LampSyncLibraryManifest().adopting(path, revision: "old", at: 100)
        try LampSyncSettingsBundle(manifest: manifest).encoded().write(
            to: root.appendingPathComponent(LampSyncFolderLayout.bundlePath)
        )
        let store = LampSyncDirectoryStore(
            root: root, downloadTimeout: .zero, conflictVersions: .empty, coordination: .uncoordinated,
            startDownloading: { _ in throw LampSyncDirectoryStore.StoreError.unreadable(path) }
        )
        let result = try await LampSyncLibraryPass(
            library: client.library, store: store, source: client.source, preferenceSource: client.source,
            workspace: client.root.appendingPathComponent("Pass"), defaults: client.defaults,
            defaultsDomain: client.suiteName, deviceName: "Test device", syncsWorkspaceFiles: false, openWritings: { [] },
            setAside: [.init(source: client.source, path: path, revision: "old")]
        ).run()
        #expect(result.outcome.failures.isEmpty)
        #expect(result.outcome.withheld.contains(path))
        #expect(FileManager.default.fileExists(atPath: placeholder.path))
    }

    @Test func aMissingDownloadTagUsesTheListingForRefusals() async throws {
        final class Untagged: MemoryStore, @unchecked Sendable {
            override func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
                guard let file = try await super.read(path: path, into: url) else { return nil }
                guard case .module = LampSyncFolderLayout.kind(of: path) else { return file }
                return LampSyncDownloadedFile(url: file.url, revision: nil)
            }
        }
        let client = try Client(sharing: Untagged())
        defer { client.remove() }
        let path = "Books/study.lamp"
        let wrong = try SyncModuleFixture.study.file(in: client.root, content: "Notes")
        try await client.store.seed(.init())
        let revision = try #require(try await client.store.write(fileAt: wrong, to: path, condition: .ifAbsent))
        let choice = LampSyncLibraryPass.SetAside(source: client.source, path: path, revision: "earlier")
        _ = try await client.pass(setAside: [choice])
        #expect(client.lastResult?.refusals.map(\.revision) == [revision])
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.store.downloads(of: path) == 1)
        let book = try SyncModuleFixture.studyBook(in: client.root)
        _ = try await client.store.write(fileAt: book, to: path, condition: .unconditional)
        #expect(try await client.pass() == [path])
    }

    @Test func oneShortDownloadCannotWithholdAValidBook() async throws {
        final class Short: MemoryStore, @unchecked Sendable {
            override func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
                let file = try await super.read(path: path, into: url)
                if path == "Books/study.lamp", downloads(of: path) == 1 {
                    try Data(contentsOf: url).prefix(8).write(to: url)
                }
                return file
            }
        }
        let client = try Client(sharing: Short())
        defer { client.remove() }
        let path = "Books/study.lamp"
        let book = try SyncModuleFixture.studyBook(in: client.root)
        try await client.store.seed(.init())
        _ = try await client.store.write(fileAt: book, to: path, condition: .ifAbsent)
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == ["\(path): \(LampLibraryError.decompressionFailed.localizedDescription)"])
        #expect(client.lastResult?.refusals == [])
        #expect(try await client.pass() == [path])
        #expect(client.store.downloads(of: path) == 2)
    }

    @Test func editableNotesRefuseABookWithTheSameIDOnlyOnce() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = "Books/study.lamp"
        try await client.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: nil)
        let book = try SyncModuleFixture.studyBook(in: client.root)
        try await client.store.seed(.init())
        _ = try await client.store.write(fileAt: book, to: path, condition: .ifAbsent)
        _ = try await client.pass()
        let error = LampLibraryError.reservedModuleIdentifier("study")
        #expect(client.lastOutcome?.failures == ["\(path): \(error.localizedDescription)"])
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        #expect(client.lastOutcome?.uploaded.contains("Notes/study.lamp") == true)

        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastResult?.refusals == [])
        #expect(client.lastOutcome?.withheld.contains(path) == true)
        #expect(client.store.downloads(of: path) == 1)
    }

    @Test func anEditableOwnerAtTheRefusedPathReleasesIt() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = SyncModuleFixture.study.path
        let wrong = try SyncModuleFixture.studyBook(in: client.root)
        try await client.store.seed(.init())
        _ = try await client.store.write(fileAt: wrong, to: path, condition: .ifAbsent)
        _ = try await client.pass()
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        // Even before export, the editable owner holds every spelling of its path.
        var cache = LampSyncModuleRefusals(root: client.library.rootURL, fileManager: .default, log: { _, _, _ in })
        var files = LampSyncBundlePass.Gathered()
        cache.gather([], source: client.source, editablePaths: ["Notes/Study.lamp"], into: &files)
        #expect(files.withheldRevisions.isEmpty)

        try await client.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: nil)
        for _ in 0..<2 {
            _ = try await client.pass()
            #expect(client.lastOutcome?.failures.count == 1)
            #expect(client.lastResult?.refusals == [])
            #expect(client.lastOutcome?.withheld.contains(path) == false)
        }
        #expect(client.store.downloads(of: path) == 3)
    }

    @Test func anEditableOwnerCreatedDuringDownloadHoldsTheFoldedPath() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = SyncModuleFixture.study.path
        let wrong = try SyncModuleFixture.studyBook(in: client.root)
        try await client.store.seed(.init())
        _ = try await client.store.write(fileAt: wrong, to: path, condition: .ifAbsent)
        let library = client.library
        client.store.beforeDownload(path) {
            try await library.createEditableModule(kind: .notes, name: "Study", id: "Study", renamedAt: nil)
        }
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures.count == 1)
        #expect(client.lastResult?.refusals == [])
    }

    @Test func anUnreadableEditableOwnerLeavesTheInstallRetryable() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = "Books/study.lamp"
        var outcome = LampSyncBundlePass.Outcome()
        outcome.failedInstalls = [(path, "revision", LampLibraryError.reservedModuleIdentifier("study"))]
        try Data().write(to: client.library.rootURL)
        await confirmation { warning in
            let cache = LampSyncModuleRefusals(root: client.root, fileManager: .default) { level, message, _ in
                if level == .warning, message.contains("check editable modules") { warning() }
            }
            let notices = await cache.record(outcome, source: client.source, library: client.library)
            #expect(notices.isEmpty)
        }
    }

    @Test func aFailedRefusalWritePreservesTheCommittedResult() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = "Books/study.lamp"
        let wrong = try SyncModuleFixture.study.file(in: client.root, content: "Notes")
        try await client.store.seed(.init())
        _ = try await client.store.write(fileAt: wrong, to: path, condition: .ifAbsent)
        let url = client.library.rootURL.appendingPathComponent(".lamp-sync-module-refusals.json")
        client.store.beforeDownload(path) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try await confirmation { warning in
            _ = try await client.pass(log: { level, message, _ in
                if level == .warning, message.contains("save module refusals") { warning() }
            })
        }
        let result = try #require(client.lastResult)
        #expect(result.outcome.written?.bundle.manifest.entry(at: path)?.isMember == true)
        #expect(result.outcome.failures.count == 1)
        #expect(result.refusals.map(\.path) == [path])
    }

    @Test func aRefusedDownloadOverAnAgreedBookKeepsFailing() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = "Books/study.lamp"
        let book = try SyncModuleFixture.studyBook(in: client.root)
        try await client.library.install(from: book)
        _ = try await client.pass()
        let previous = try #require(client.record(path))
        let wrong = try SyncModuleFixture.study.file(in: client.root, content: "Notes")
        _ = try await client.store.write(fileAt: wrong, to: path, condition: .unconditional)
        for _ in 0..<2 {
            _ = try await client.pass()
            #expect(client.lastOutcome?.failures.count == 1)
            #expect(client.lastResult?.refusals == [])
            #expect(client.record(path) == previous)
        }
    }

    @Test func onlyIncomingBlobCorruptionIdentifiesADamagedArchive() {
        let corrupt = LampModuleMedia.blobError(ResultCode.SQLITE_CORRUPT.rawValue)
        #expect(corrupt as? LampPortableModuleInspector.InspectionError == .invalidArchive)
        #expect(LampSyncModuleRefusals.isRefusal(corrupt))
        #expect(!LampSyncModuleRefusals.isRefusal(DatabaseError(resultCode: .SQLITE_CORRUPT)))
        #expect(!LampSyncModuleRefusals.isRefusal(LampModuleMedia.blobError(ResultCode.SQLITE_IOERR.rawValue)))
        #expect(!LampSyncModuleRefusals.isRefusal(LampLibraryError.invalidPersonalContent("Local edit")))
    }

    @Test func onlyModulesCanBeSetAside() throws {
        let client = try Client()
        defer { client.remove() }
        var cache = LampSyncModuleRefusals(root: client.library.rootURL, fileManager: .default, log: { _, _, _ in })
        var files = LampSyncBundlePass.Gathered()
        let path = try LampSyncFolderLayout.deckPath(deckID: "example")
        #expect(LampSyncFolderLayout.kind(of: path) == .deck)
        cache.gather([
            .init(source: client.source, path: path),
            .init(source: client.source, path: path, revision: "old")
        ], source: client.source, editablePaths: [], into: &files)
        #expect(files.withheld.isEmpty)
        #expect(files.withheldRevisions.isEmpty)
    }

    @Test func refusalsExpireWithInstallRulesOrAnExplicitReset() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = "Books/study.lamp"
        let wrong = try SyncModuleFixture.study.file(in: client.root, content: "Notes")
        try await client.store.seed(.init())
        _ = try await client.store.write(fileAt: wrong, to: path, condition: .ifAbsent)
        _ = try await client.pass()
        let root = client.library.rootURL
        let url = root.appendingPathComponent(".lamp-sync-module-refusals.json")
        var cache = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        cache["rules"] = LampSyncModuleRefusals.rules - 1
        try JSONSerialization.data(withJSONObject: cache).write(to: url)
        _ = try await client.pass()
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        try LampSyncLibraryPass.clearModuleRefusals(inLibraryAt: root)
        _ = try await client.pass()
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        #expect(client.store.downloads(of: path) == 3)
    }

    @Test func anUnreadableRefusalCacheIsLoggedAndIgnored() async throws {
        let client = try Client()
        defer { client.remove() }
        let url = client.library.rootURL.appendingPathComponent(".lamp-sync-module-refusals.json")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try await confirmation { warning in
            _ = try await client.pass(log: { level, message, _ in
                if level == .warning, message.contains("module refusals") { warning() }
            })
        }
        #expect(client.lastOutcome?.failures == [])
    }

    @Test func aClosingTombstoneDropsTheRefusal() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = "Books/study.lamp"
        let wrong = try SyncModuleFixture.study.file(in: client.root, content: "Notes")
        try await client.store.seed(.init())
        let revision = try #require(try await client.store.write(fileAt: wrong, to: path, condition: .ifAbsent))
        _ = try await client.pass()
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        let live = try #require(client.lastOutcome?.written?.bundle.manifest)
        let removed = try live.removing(path, at: 4_000_000_000_000, revision: revision)
        let bundle = LampSyncFolderLayout.bundlePath
        _ = try await client.store.write(LampSyncSettingsBundle(manifest: removed).encoded(), to: bundle, condition: .unconditional)
        _ = try await client.pass()
        #expect(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == false)
        _ = try await client.store.write(LampSyncSettingsBundle(manifest: live).encoded(), to: bundle, condition: .unconditional)
        _ = try await client.pass()
        #expect(client.lastResult?.refusals.map(\.path) == [path])
    }

    @Test func aRefusalBelongsToTheDownloadedRevisionOnOneServer() async throws {
        let client = try Client()
        defer { client.remove() }
        let store = client.store
        let path = "Books/study.lamp"
        let wrong = try SyncModuleFixture.study.file(in: client.root, content: "Notes")
        let book = try SyncModuleFixture.studyBook(in: client.root)
        try await store.seed(.init())
        _ = try await store.write(fileAt: book, to: path, condition: .ifAbsent)
        store.beforeDownload(path) {
            _ = try await store.write(fileAt: wrong, to: path, condition: .unconditional)
        }
        try await confirmation { mismatch in
            _ = try await client.pass(log: { level, message, detail in
                if level == .warning, detail?.contains(path) == true, detail?.contains("GET") == true {
                    #expect(message.contains("changed since the listing"))
                    mismatch()
                }
            })
        }
        let first = try #require(client.lastResult)
        let revision = try #require(try await store.revision(path: path))
        let reason = LampPortableModuleInspector.InspectionError.wrongKind(expected: .book, actual: .notes)
        #expect(first.outcome.failures == ["\(path): \(reason.localizedDescription)"])
        #expect(first.refusals == [
            .init(source: client.source, path: path, revision: revision, reason: reason.localizedDescription)
        ])
        #expect(client.record(path) == nil)

        _ = try await client.pass(through: client.library.rootURL)
        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastResult?.refusals.isEmpty == true)
        #expect(store.downloads(of: path) == 1)
        #expect(try await store.revision(path: path) == revision)

        // A second source can use exactly the same ETag.
        _ = try await client.pass(secondStore: store)
        #expect(client.lastResult?.refusals.map(\.revision) == [revision])
        _ = try await store.write(fileAt: wrong, to: path, condition: .unconditional)
        _ = try await client.pass()
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        #expect(client.lastOutcome?.failures.count == 1)
        _ = try await store.write(fileAt: book, to: path, condition: .unconditional)
        #expect(try await client.pass() == [path])
        #expect(client.lastOutcome?.failures == [])
        var saved = LampSyncModuleRefusals(root: client.library.rootURL, fileManager: .default, log: { _, _, _ in })
        var files = LampSyncBundlePass.Gathered()
        saved.gather([], source: client.source, editablePaths: [], into: &files)
        #expect(files.withheldRevisions.isEmpty)
    }

    @Test(arguments: [true, false])
    func aSetAsideBookWaitsForAnotherRevision(listsRevisions: Bool) async throws {
        let store = MemoryStore(listsRevisions: listsRevisions)
        let client = try Client(sharing: store)
        defer { client.remove() }
        let path = "Books/study.lamp"
        let book = try SyncModuleFixture.studyBook(in: client.root)
        let revision = try #require(try await store.write(fileAt: book, to: path, condition: .ifAbsent))
        let manifest = try LampSyncLibraryManifest().adopting(path, revision: revision, at: 100)
        try await store.seed(.init(manifest: manifest))
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: client.source, revision: revision)
        try records.save(toLibraryAt: client.library.rootURL)
        let choice = LampSyncLibraryPass.SetAside(source: client.source, path: path, revision: "W/" + revision)
        _ = try await client.pass(setAside: [choice])
        let result = try #require(client.lastResult)
        #expect(result.outcome.failures.isEmpty && result.refusals.isEmpty)
        #expect(result.outcome.fetchedAgain.isEmpty && result.outcome.missing.isEmpty)
        #expect(result.outcome.tombstoned.isEmpty && result.outcome.reaped.isEmpty)
        #expect(result.outcome.written?.bundle.manifest.entry(at: path) == manifest.entry(at: path))
        #expect(store.downloads(of: path) == 0)
        #expect(try await client.library.installedModules().isEmpty)
        #expect(try await store.revision(path: path) == revision)

        let revised = try SyncModuleFixture.studyBook(in: client.root, title: "Revised")
        let next = try #require(try await store.write(fileAt: revised, to: path, condition: .unconditional))
        if !listsRevisions {
            store.forgetAsked()
            _ = try await client.pass(setAside: [choice])
            #expect(!store.asked.contains(path))
            let changed = try manifest.recordingWrite(path, revision: next, replacing: revision, at: 200)
            _ = try await store.write(
                LampSyncSettingsBundle(manifest: changed).encoded(),
                to: LampSyncFolderLayout.bundlePath, condition: .unconditional
            )
        }
        _ = try await client.pass(setAside: [.init(source: client.source, path: path)])
        #expect(store.downloads(of: path) == 0)
        #expect(try await client.pass(setAside: [choice, .init(source: "other", path: path)]) == [path])
        #expect(try await client.library.installedModules().first?.name == "Revised")

        // Even an agreed local copy absent from the listing gets
        // no missing report while this device declines the path.
        try await store.delete(path: path, condition: .unconditional)
        _ = try await client.pass(setAside: [.init(source: client.source, path: path)])
        #expect(client.lastOutcome?.missing[path] == nil)
        #expect(store.body(at: path) == nil)
        #expect(try await client.library.installedModules().first?.name == "Revised")
        _ = try await client.pass()
        #expect(client.lastOutcome?.missing[path] != nil)
    }

    @Test func withholdingLeavesTombstonesAndQueuedRemovalsAlone() async throws {
        let client = try Client()
        defer { client.remove() }
        let store = client.store
        let gone = "Books/gone.lamp"
        let queued = "Books/queued.lamp"
        var manifest = LampSyncLibraryManifest()
        var records = LampSyncFileRecords()
        for path in [gone, queued] {
            let revision = try #require(try await store.write(Data([1]), to: path, condition: .ifAbsent))
            manifest = try manifest.adopting(path, revision: revision, at: 100)
            records.recordInstall(path, in: client.source, revision: revision)
            if path == gone { manifest = try manifest.removing(path, at: 200, revision: revision) }
        }
        try await store.seed(.init(manifest: manifest))
        let root = client.library.rootURL
        try records.save(toLibraryAt: root)
        try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record(queued, at: 300) }
        _ = try await client.pass(setAside: [
            .init(source: client.source, path: gone), .init(source: client.source, path: queued)
        ])
        let outcome = try #require(client.lastOutcome)
        #expect(outcome.failures.isEmpty && outcome.deletionsNotCarriedOut.isEmpty)
        #expect(outcome.tombstoned.isEmpty && outcome.reaped.isEmpty && outcome.deletedLocally.isEmpty)
        for path in [gone, queued] {
            #expect(outcome.written?.bundle.manifest.entry(at: path) == manifest.entry(at: path))
        }
        #expect(store.body(at: gone) != nil && store.body(at: queued) != nil)
        #expect(client.record(gone) != nil)
        #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt[queued] == 300)
    }

    @Test func aStaleListingCannotReinstallTheCopySetAside() async throws {
        let client = try Client()
        defer { client.remove() }
        let store = client.store
        let path = "Books/study.lamp"
        let book = try SyncModuleFixture.studyBook(in: client.root)
        try await store.seed(.init())
        _ = try await store.write(fileAt: book, to: path, condition: .ifAbsent)
        // The body will carry the next revision when it arrives.
        store.beforeDownload(path) {
            _ = try await store.write(fileAt: book, to: path, condition: .unconditional)
        }
        _ = try await client.pass(setAside: [.init(source: client.source, path: path, revision: "\"3\"")])
        #expect(store.downloads(of: path) == 1)
        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastOutcome?.written?.bundle.manifest.entry(at: path) == nil)
        #expect(client.record(path) == nil)
        #expect(try await client.library.installedModules().isEmpty)
    }

    @Test func aDamagedDatabaseNeedsTwoMatchingFailures() async throws {
        final class DifferentDamage: MemoryStore, @unchecked Sendable {
            override func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
                let file = try await super.read(path: path, into: url)
                if path == "Notes/study.lamp", downloads(of: path) == 3 {
                    try Data([0]).write(to: url)
                }
                return file
            }
        }
        let client = try Client(sharing: DifferentDamage())
        defer { client.remove() }
        let path = SyncModuleFixture.study.path
        try await client.store.seed(.init())
        let bad = try LampZlib.compress(Data(repeating: 0x61, count: 512))
        // A new revision resets the count, as does a short third
        // response followed by a complete but corrupt database.
        for attempt in 1...4 {
            if attempt <= 2 {
                _ = try await client.store.write(bad, to: path, condition: .unconditional)
            }
            _ = try await client.pass()
            #expect(client.lastOutcome?.failures.count == 1)
            #expect(client.lastResult?.refusals == [])
        }
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures.count == 1)
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastResult?.refusals == [])
        #expect(client.store.downloads(of: path) == 5)
    }

    @Test(arguments: [
        ("study+one", "UPDATE module_format SET module_id = 'study+one'"),
        ("study", "UPDATE note_entries SET module_id = 'other'"),
        ("study", "ALTER TABLE module_format RENAME COLUMN module_type TO other"),
        ("study", "CREATE TABLE module_media(path TEXT PRIMARY KEY, size INTEGER, sha256 TEXT, bytes BLOB) WITHOUT ROWID")
    ])
    func anInvalidModuleIsRefusedOnce(id: String, sql: String) async throws {
        let client = try Client()
        defer { client.remove() }
        let path = "Notes/\(id).lamp"
        let file = try archive(.study, in: client.root, changing: sql)
        try await client.store.seed(.init())
        _ = try await client.store.write(fileAt: file, to: path, condition: .ifAbsent)
        _ = try await client.pass()
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.store.downloads(of: path) == 1)
    }

    @Test func aTransientInstallFailureRetriesTheSameRevision() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = "Books/study.lamp"
        try await client.store.seed(.init())
        let book = try SyncModuleFixture.studyBook(in: client.root)
        _ = try await client.store.write(fileAt: book, to: path, condition: .ifAbsent)
        _ = try await LampLibrary.$beforeModuleReplacements.withValue({
            throw CocoaError(.fileWriteOutOfSpace)
        }) {
            try await client.pass()
        }
        #expect(client.lastOutcome?.failures.count == 1)
        #expect(client.lastResult?.refusals.isEmpty == true)
        #expect(client.record(path) == nil)
        #expect(try await client.pass() == [path])
        #expect(client.store.downloads(of: path) == 2)
        #expect(client.lastOutcome?.failures == [])
        for error: Error in [
            URLError(.timedOut), CancellationError(), CocoaError(.fileWriteOutOfSpace),
            LampLibraryError.insufficientSpace, DatabaseError(resultCode: .SQLITE_IOERR), DatabaseError(resultCode: .SQLITE_BUSY)
        ] {
            #expect(!LampSyncModuleRefusals.isRefusal(error))
        }
    }

    @Test func incomingNotesCannotChangeAnUnpublishedBookOrItsUpload() async throws {
        let client = try Client()
        defer { client.remove() }
        let source = try SyncModuleFixture.studyBook(in: client.root)
        let book = try await client.library.install(from: source)
        let bookBytes = try Data(contentsOf: source)
        let notes = try SyncModuleFixture.study.file(in: client.root, content: "Study notes")
        let path = SyncModuleFixture.study.path
        _ = try await LampSyncSettingsStore.readOrClaim(from: client.store)
        _ = try await client.store.write(fileAt: notes, to: path, condition: .ifAbsent)

        _ = try await client.pass()

        let outcome = try #require(client.lastOutcome)
        let conflict = LampLibraryError.moduleKindConflict(id: "study", installed: .book, incoming: .notes)
        #expect(outcome.failures == ["\(path): \(conflict.localizedDescription)"])
        #expect(client.lastResult?.refusals.map(\.path) == [path])
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastResult?.refusals.isEmpty == true)
        #expect(client.store.downloads(of: path) == 1)
        #expect(!outcome.installed.contains(path))
        #expect(client.record(path) == nil)
        #expect(try await client.library.installedModules() == [book])
        #expect(outcome.uploaded.contains("Books/study.lamp"))
        #expect(client.store.body(at: "Books/study.lamp") == bookBytes)
        #expect(try client.store.body(at: path) == Data(contentsOf: notes))
    }

    @Test func aRemoteModuleCannotClaimMyWritingID() async throws {
        let client = try Client()
        defer { client.remove() }
        try await Self.addSomething(to: .writing, in: client.library)
        let mine = try await client.library.personalDevotionals()
        let original = try #require(mine.first)
        let id = LampPersonalModule.writing.id
        let path = "Writing/\(id).lamp"
        let incoming = try LampPersonalWritingFile.archive([
            LampDevotional(id: original.id, moduleID: id, moduleName: "Other", title: "Other", content: "Theirs")
        ], moduleID: id, name: "Other")
        _ = try await LampSyncSettingsStore.readOrClaim(from: client.store)
        _ = try await client.store.write(incoming, to: path, condition: .ifAbsent)

        _ = try await client.pass()

        let outcome = try #require(client.lastOutcome)
        #expect(outcome.failures == ["\(path): \(LampLibraryError.reservedModuleIdentifier(id).localizedDescription)"])
        #expect(!outcome.installed.contains(path))
        #expect(client.record(path) == nil)
        #expect(try await client.library.installedModules().isEmpty)
        #expect(try await client.library.personalDevotionals() == mine)
        #expect(try await client.library.devotionals() == mine)
        #expect(try await client.library.devotional(moduleID: id, id: original.id) == original)
    }

    @Test func aRecordedFoldWithoutAFileDownloadsOnce() async throws {
        let client = try Client()
        defer { client.remove() }
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Edited after folding")
        _ = try await client.pass()
        let folded = try await client.library.verseNotes(reference: 1_001_001)
        let extra = SyncModuleFixture.study
        let file = try extra.file(in: other.root, content: "Original")
        try await other.library.install(from: file)
        _ = try await other.pass()
        let revision = try #require(try await client.store.revision(path: extra.path))
        let bytes = try #require(client.store.body(at: extra.path))
        var records = LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL)
        let personal = try #require(client.record("Notes/notes.lamp")?.uploadedDigest)
        records.recordInstall(extra.path, in: client.source, revision: revision, digest: personal)
        try records.save(toLibraryAt: client.library.rootURL)

        _ = try await client.pass()

        #expect(client.lastOutcome?.installed.contains(extra.path) == true)
        #expect(client.lastOutcome?.failures == [])
        #expect(client.store.downloads(of: extra.path) == 1)
        let installed = try #require(try await client.library.installedModuleFiles().first)
        #expect(try installed.syncPath() == extra.path)
        #expect(try Data(contentsOf: installed.fileURL) == bytes)
        #expect(client.record(extra.path)?.installedRevision == revision)
        #expect(client.record(extra.path)?.uploadedDigest == LampSyncContentRevision.digest(for: bytes))
        try await client.expectQuietPass()
        #expect(client.store.downloads(of: extra.path) == 1)
        #expect(try await client.library.verseNotes(reference: 1_001_001) == folded)
    }

    @Test(arguments: SyncModuleFixture.allCases)
    func aTombstoneRemovesOnlyTheInstalledModule(_ extra: SyncModuleFixture) async throws {
        let other = try Client()
        defer { other.remove() }
        let client = try Client(sharing: other.store)
        defer { client.remove() }
        try await Self.addSomething(to: .notes, in: client.library)
        try await Self.addSomething(to: .writing, in: client.library)
        _ = try await client.pass()
        let notes = try await client.library.verseNotes(bookNumber: 1, chapterNumber: 1)
        let writings = try await client.library.personalDevotionals()
        let file = try extra.file(in: other.root, content: "Separate")
        let module = try await other.library.install(from: file)
        _ = try await other.pass()
        _ = try await client.pass()
        try #require(client.lastOutcome?.installed.contains(extra.path) == true)
        try #require(client.record(extra.path)?.installedRevision != nil)
        try #require(try await client.library.installedModules().contains { $0.id == extra.rawValue })
        let installed = try #require(try await client.library.installedModuleFiles().first)

        try LampSyncRemovedModules.record(module, inLibraryAt: other.library.rootURL)
        try await other.library.remove(moduleID: module.id)
        _ = try await other.pass()
        try #require(other.lastOutcome?.tombstoned == [extra.path])
        _ = try await client.pass()

        #expect(client.lastOutcome?.deletedLocally == [extra.path])
        #expect(client.record(extra.path) == nil)
        #expect(try await client.library.installedModules().isEmpty)
        #expect(try await client.library.installedModuleFiles().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: installed.fileURL.path))
        try await client.expectQuietPass()
        #expect(client.store.body(at: extra.path) == nil)
        #expect(try await client.library.installedModules().isEmpty)
        #expect(try await client.library.verseNotes(bookNumber: 1, chapterNumber: 1) == notes)
        #expect(try await client.library.personalDevotionals() == writings)
    }

    @Test(arguments: SyncModuleFixture.allCases)
    func aChangedModuleReconcilesWithoutRepublishingPersonalData(_ extra: SyncModuleFixture) async throws {
        let client = try Client()
        defer { client.remove() }
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        try await Self.addSomething(to: .notes, in: client.library)
        try await Self.addSomething(to: .writing, in: client.library)
        // Agree on one archive before changing it independently on both sides.
        let original = try extra.file(in: client.root, content: "Original")
        try await client.library.install(from: original)
        try await other.library.install(from: original)
        _ = try await client.pass()
        _ = try await other.pass()
        try #require(other.lastOutcome?.failures == [])
        // The later upload still wins for installed notes and writings.
        _ = try await LampLibrary.$fixedMilliseconds.withValue(10_000) {
            try await client.library.install(from: extra.file(in: client.root, content: "Local"))
        }
        let remote = try extra.file(in: other.root, content: "Remote")
        try await LampLibrary.$fixedMilliseconds.withValue(20_000) {
            try await other.library.install(from: remote)
            _ = try await other.pass()
        }
        let bytes = try Data(contentsOf: remote)
        try #require(client.store.body(at: extra.path) == bytes)

        _ = try await client.pass()

        #expect(client.lastOutcome?.reconciled.contains(extra.path) == true)
        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastOutcome?.uploaded.contains(extra.path) == false)
        #expect(client.store.body(at: extra.path) == bytes)
        let installed = try #require(try await client.library.installedModuleFiles().first)
        #expect(try Data(contentsOf: installed.fileURL) == bytes)
        let side = LampSyncLibrarySide(library: client.library, workspace: client.root) { _ in Data() }
        let republish = try await side.reconcile([extra.path: remote])
        #expect(republish.isEmpty)
    }

    @Test(arguments: [(0, false), (9_000, false), (10_000, false), (11_000, false), (11_000, true)])
    func onlyALaterUnagreedPickReplacesTheServerCopy(picked: Int, agreedElsewhere: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        let study = SyncModuleFixture.study
        let path = study.path
        let file = try study.file(in: client.root, content: "Local")
        let local = try Data(contentsOf: file)
        let digest = LampSyncContentRevision.digest(for: local)
        _ = try await LampLibrary.$fixedMilliseconds.withValue(Int64(picked)) {
            try await client.library.install(from: file)
        }
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: client.source, revision: "old", digest: "original")
        if agreedElsewhere {
            records.recordInstall(path, in: "other", revision: "another", digest: digest)
        }
        try records.save(toLibraryAt: client.library.rootURL)
        let remote = try Data(contentsOf: study.file(in: client.root, content: "Remote"))
        let revision = try await client.store.write(remote, to: path, condition: .ifAbsent)
        let manifest = try LampSyncLibraryManifest().recordingWrite(
            path, revision: revision, replacing: nil, at: 10_000
        )
        try await client.store.seed(.init(manifest: manifest))

        _ = try await LampLibrary.$fixedMilliseconds.withValue(12_000) { try await client.pass() }

        let outcome = try #require(client.lastOutcome)
        let wins = picked > 10_000 && !agreedElsewhere
        let expected = wins ? local : remote
        #expect(outcome.failures.isEmpty)
        #expect(outcome.reconciled.contains(path))
        #expect(client.lastResult?.keptLocal == (wins ? [path] : []))
        #expect(client.lastResult?.broughtDown.contains(path) == !wins)
        #expect(outcome.uploaded.contains(path) == wins)
        #expect(client.store.body(at: path) == expected)
        let installed = try #require(try await client.library.installedModuleFiles().first)
        #expect(try Data(contentsOf: installed.fileURL) == expected)
        #expect(client.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: expected))
        try await LampLibrary.$fixedMilliseconds.withValue(13_000) { try await client.expectQuietPass() }
    }

    @Test func aPickCannotReplaceANewerWriteBetweenGatherAndFetch() async throws {
        let client = try Client()
        defer { client.remove() }
        let study = SyncModuleFixture.study
        let path = study.path
        let store = client.store
        _ = try await LampLibrary.$fixedMilliseconds.withValue(11_000) {
            try await client.library.install(from: study.file(in: client.root, content: "Local"))
        }
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: client.source, revision: "old", digest: "original")
        try records.save(toLibraryAt: client.library.rootURL)
        let remote = try Data(contentsOf: study.file(in: client.root, content: "Remote"))
        let revision = try await store.write(remote, to: path, condition: .ifAbsent)
        let manifest = try LampSyncLibraryManifest().recordingWrite(
            path, revision: revision, replacing: nil, at: 10_000
        )
        try await store.seed(.init(manifest: manifest))
        let newer = try Data(contentsOf: study.file(in: client.root, content: "Newer"))
        store.beforeDownload(path) {
            let next = try await store.write(newer, to: path, condition: .unconditional)
            let updated = try manifest.recordingWrite(path, revision: next, replacing: revision, at: 12_000)
            _ = try await store.write(
                LampSyncSettingsBundle(manifest: updated).encoded(),
                to: LampSyncFolderLayout.bundlePath, condition: .unconditional
            )
        }

        _ = try await LampLibrary.$fixedMilliseconds.withValue(13_000) { try await client.pass() }

        let outcome = try #require(client.lastOutcome)
        #expect(!store.isArmed(path))
        #expect(client.lastResult?.keptLocal == [])
        #expect(client.lastResult?.broughtDown.contains(path) == true)
        #expect(outcome.failures.isEmpty)
        #expect(!outcome.uploaded.contains(path))
        #expect(store.body(at: path) == newer)
        let installed = try #require(try await client.library.installedModuleFiles().first)
        #expect(try Data(contentsOf: installed.fileURL) == newer)
        #expect(client.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: newer))
    }

    @Test func aModuleChangedDuringTheMergeDownloadIsLeftAlone() async throws {
        let client = try Client()
        defer { client.remove() }
        let study = SyncModuleFixture.study
        let library = client.library
        try await library.install(from: study.file(in: client.root, content: "Original"))
        _ = try await client.pass()
        let previous = try #require(client.record(study.path))
        try await library.install(from: study.file(in: client.root, content: "Gathered"))
        let remote = try study.file(in: client.root, content: "Remote")
        _ = try await client.store.write(fileAt: remote, to: study.path, condition: .unconditional)
        let latest = try study.file(in: client.root, content: "Edited during download")
        client.store.beforeDownload(study.path) { try await library.install(from: latest) }

        _ = try await client.pass()

        let outcome = try #require(client.lastOutcome)
        #expect(!client.store.isArmed(study.path))
        #expect(outcome.changedDuringPass == [study.path])
        #expect(outcome.failures.isEmpty)
        #expect(!outcome.reconciled.contains(study.path))
        #expect(!outcome.uploaded.contains(study.path))
        #expect(client.record(study.path) == previous)
        let installed = try #require(try await library.installedModuleFiles().first)
        #expect(try Data(contentsOf: installed.fileURL) == Data(contentsOf: latest))
    }

    // The new remote revision can also turn out to hold the gathered
    // archive or the previous upload. Neither settles a removed module.
    @Test(arguments: [("Original", "Remote"), ("Local", "Remote"), ("Local", "Local"), ("Local", "Original")])
    func aModuleRemovedDuringDownloadStaysRemoved(local: String, remote: String) async throws {
        let client = try Client()
        defer { client.remove() }
        let study = SyncModuleFixture.study
        let library = client.library
        try await library.install(from: study.file(in: client.root, content: "Original"))
        _ = try await client.pass()
        let previous = try #require(client.record(study.path))
        if local != "Original" {
            try await library.install(from: study.file(in: client.root, content: local))
        }
        let file = try study.file(in: client.root, content: remote)
        _ = try await client.store.write(fileAt: file, to: study.path, condition: .unconditional)
        client.store.beforeDownload(study.path) { try await library.remove(moduleID: study.rawValue) }

        _ = try await client.pass()

        let outcome = try #require(client.lastOutcome)
        #expect(!client.store.isArmed(study.path))
        #expect(outcome.changedDuringPass == [study.path])
        #expect(outcome.failures.isEmpty)
        #expect(!outcome.installed.contains(study.path))
        #expect(!outcome.reconciled.contains(study.path))
        #expect(!outcome.uploaded.contains(study.path))
        #expect(!outcome.alreadyInStep.contains(study.path))
        #expect(client.record(study.path) == previous)
        #expect(try await library.installedModules().isEmpty)
        #expect(try await library.installedModuleFiles().isEmpty)
    }

    @Test func aRefusedStudyModuleDoesNotBlockMyNotesReconciliation() async throws {
        let client = try Client()
        defer { client.remove() }
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        let study = SyncModuleFixture.study
        let notes = "Notes/notes.lamp"
        try await client.library.install(from: study.file(in: client.root, content: "Original"))
        try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Shared")
        _ = try await client.pass()
        _ = try await other.pass()
        let previous = try #require(client.record(study.path))

        // Both paths changed on both devices since the same agreement.
        // An undated copy must reach the server archive's schema check.
        _ = try await LampLibrary.$fixedMilliseconds.withValue(0) {
            try await client.library.install(from: study.file(in: client.root, content: "Local"))
        }
        try await client.library.setPersonalVerseNote(reference: 1_001_002, content: "Mine")
        try await other.library.setPersonalVerseNote(reference: 1_001_003, content: "Theirs")
        _ = try await other.pass()
        let older = try archive(study, in: other.root, changing: "ALTER TABLE note_entries DROP COLUMN search_text")
        _ = try await client.store.write(fileAt: older, to: study.path, condition: .unconditional)

        _ = try await client.pass()

        let outcome = try #require(client.lastOutcome)
        let error = LampPortableModuleInspector.InspectionError.missingImportSchema("note_entries.search_text")
        #expect(outcome.failures == ["\(study.path): \(error.localizedDescription)"])
        #expect(client.lastResult?.refusals == [])
        #expect(outcome.reconciled == [notes])
        #expect(outcome.uploaded.contains(notes))
        #expect(client.record(study.path) == previous)
        let merged = try await client.reading(notes)
        #expect(try await merged.verseNotes(reference: 1_001_002).first?.content == "Mine")
        #expect(try await merged.verseNotes(reference: 1_001_003).first?.content == "Theirs")
        #expect(try await client.library.verseNotes(reference: 1_001_003).first?.content == "Theirs")
        let revision = try #require(try await client.store.revision(path: notes))
        #expect(client.record(notes)?.installedRevision == revision)
        let downloads = client.store.downloads(of: notes)

        _ = try await client.pass()

        let next = try #require(client.lastOutcome)
        #expect(next.failures == ["\(study.path): \(error.localizedDescription)"])
        #expect(client.lastResult?.refusals.isEmpty == true)
        #expect(!next.reconciled.contains(notes) && !next.uploaded.contains(notes))
        #expect(client.store.downloads(of: notes) == downloads)
        #expect(try await client.store.revision(path: notes) == revision)
    }

    @Test func aMacEditDoesNotSendThePhoneASecondCopyOfAStudyNote() async throws {
        let phone = try Client()
        defer { phone.remove() }
        let mac = try Client(sharing: phone.store)
        defer { mac.remove() }
        let study = try SyncModuleFixture.study.file(in: phone.root, content: "Study only")
        try await phone.library.install(from: study)
        try await phone.library.setPersonalVerseNote(reference: 1_001_002, content: "Phone")
        _ = try await phone.pass()
        _ = try await mac.pass()
        try await mac.library.setPersonalVerseNote(reference: 1_001_003, content: "Mac")
        _ = try await mac.pass()
        let path = "Notes/notes.lamp"
        try #require(mac.lastOutcome?.uploaded.contains(path) == true)
        let sent = try await phone.reading(path)
        #expect(try await sent.verseNotes(reference: 1_001_001).isEmpty)
        #expect(try await sent.verseNotes(reference: 1_001_002).first?.content == "Phone")
        #expect(try await sent.verseNotes(reference: 1_001_003).first?.content == "Mac")
        #expect(try await phone.pass().contains(path))
        #expect(try await phone.library.verseNotes(reference: 1_001_003).first?.content == "Mac")

        for device in [mac, phone] {
            try await device.expectQuietPass()
            #expect(try await device.library.verseNotes(reference: 1_001_001).isEmpty)
            let notes = try await device.library.moduleVerseNotes(moduleID: "study", reference: 1_001_001)
            #expect(notes.map(\.id) == ["study:1001001"])
            #expect(notes.map(\.content) == ["Study only"])
        }
    }

    // MARK: - A client

    /// A library with no modules and no workspaces, its own defaults, and a
    /// server another device also writes to.
    @MainActor
    final class Client {
        let root: URL
        let library: LampLibrary
        let store: MemoryStore
        private let temporary: TemporaryDefaults
        var suiteName: String { temporary.name }
        var seedHighlightModuleIDs: [String: String] = [:]
        var defaults: UserDefaults { temporary.defaults }
        /// What the last pass did.
        private(set) var lastResult: LampSyncLibraryPass.Result?
        var lastOutcome: LampSyncBundlePass.Outcome? { lastResult?.outcome }
        /// What the last pass says of the decks it kept a file beside.
        var keptDecks: [String] {
            (lastResult?.keptDecks ?? []).map { "\($0.name), \($0.path), \($0.reason.rawValue), \($0.keptAs)" }
        }
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/sync/")!)

        /// `savesSettings` is for a test of the settings a pass saves: too
        /// many at once are refused (`TemporaryDefaults`). `root` is
        /// another's, to open its library again.
        init(
            sharing store: MemoryStore = MemoryStore(), movesWritingFiles: Bool = true, savesSettings: Bool = false,
            at root: URL? = nil
        ) throws {
            self.store = store
            temporary = TemporaryDefaults("LampSyncLibraryPassInstallChecksTests.", inMemory: !savesSettings)
            self.root = root ?? FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-library-pass-checks-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
            library = LampLibrary(rootURL: self.root.appendingPathComponent("Library", isDirectory: true),
                                  movesWritingFiles: movesWritingFiles)
        }

        /// As one that finished a pass here before: a deletion made from now
        /// on is the server's to be told.
        func hasSyncedBefore() async throws {
            try await library.meetServer(source: source, account: nil)
        }

        func remove() {
            temporary.remove()
            try? FileManager.default.removeItem(at: root)
        }

        var documentsRoot: URL { LampWritingWorkspace.root(libraryRootURL: library.rootURL) }

        /// One whole pass, answering the paths it took in. `itsStore` is what
        /// the server at the client's own address holds for `account`.
        func pass(
            syncsWorkspaceFiles: Bool = false, defaultsDomain: String?? = .none,
            syncsDecks: Bool = true, mirroredDecksRoot: URL? = nil, adoptsEditableModules: Bool = false,
            log: @escaping LampSyncLog = { _, _, _ in },
            here: String = LampSyncLibraryPass.defaultHere,
            settings: LampSyncLibraryPass.Settings = .macDefaults,
            through link: URL? = nil, receiver: (any LampDocumentPublicationReceiver)? = nil,
            secondStore: MemoryStore? = nil, account: String? = nil, itsStore: MemoryStore? = nil,
            setAside: Set<LampSyncLibraryPass.SetAside> = [], trash: LampSyncWorkspaceGate.Trash? = nil,
            openWritings: @escaping LampSyncWritingFiles.InUse = { [] }, knownOpen: Set<String> = [],
            checkedWorkspaces: @escaping (LampSyncWorkspaceGate.Result) -> Void = { _ in },
            openNotes: (@MainActor @Sendable () -> LampSyncOpenNotes)? = nil,
            fileManager: FileManager = .default, patience: LampSyncConditionalWrite.Patience = .standard,
            whileGathering: (@MainActor @Sendable () async -> Void)? = nil
        ) async throws -> Set<String> {
            let workspace = root.appendingPathComponent("pass-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: workspace) }
            let source = secondStore == nil ? self.source
                : LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!)
            let store = secondStore ?? itsStore ?? self.store
            let result = try await LampSyncLibraryPass.$beforeWorkspaceGather.withValue(whileGathering) {
                try await LampSyncLibraryPass(
                    library: link.map { LampLibrary(rootURL: $0) } ?? library, store: store, source: source, preferenceSource: source,
                    workspace: workspace, defaults: defaults, defaultsDomain: defaultsDomain ?? suiteName,
                    fileManager: fileManager, deviceName: "Test device", syncsWorkspaceFiles: syncsWorkspaceFiles,
                    syncsDecks: syncsDecks, mirroredDecksRoot: mirroredDecksRoot,
                    adoptsEditableModules: adoptsEditableModules,
                    openWritings: openWritings, knownOpenWritings: { knownOpen }, openNotes: openNotes, workspaceAccount: account, trash: trash,
                    here: here, settings: settings, patience: patience, receiver: receiver,
                    seedHighlightModuleIDs: seedHighlightModuleIDs, setAside: setAside, log: log,
                    checkedWorkspaces: checkedWorkspaces
                ).run()
            }
            lastResult = result
            return Set(result.broughtDown)
        }

        func record(_ path: String) -> LampSyncFileRecords.Record? {
            LampSyncFileRecords.load(fromLibraryAt: library.rootURL).record(path, in: source)
        }

        /// As a pass leaves a file it sent or took: the server and this
        /// device have shared it, so a deletion there is of the one here.
        func noteShared(_ path: String) throws {
            var records = LampSyncFileRecords.load(fromLibraryAt: library.rootURL)
            records.recordInstall(path, in: source, revision: "r", digest: nil)
            try records.save(toLibraryAt: library.rootURL)
        }

        func expectQuietPass() async throws {
            #expect(try await pass().isEmpty)
            #expect(lastOutcome?.uploaded.isEmpty == true)
            #expect(lastOutcome?.deletedLocally.isEmpty == true)
            #expect(lastOutcome?.failures == [])
            #expect(lastResult?.needsAnotherPass == false)
            #expect(keptDecks == [])
        }

        /// The client holding one collection of `collection`'s kind,
        /// published by one pass, and the device core's checks drive.
        func holding(_ collection: Collection) async throws -> LampSyncEditableInstallChecks.Device {
            let module = collection == .notesModule || collection == .writingModule
            if module {
                try await library.createEditableModule(
                    kind: collection == .notesModule ? .notes : .devotional, name: "Study", id: "study", renamedAt: 1_000
                )
            }
            switch collection {
            case .notes, .notesModule:
                try await library.setPersonalVerseNote(
                    reference: 1_001_001, moduleID: module ? "study" : LampPersonalModule.notes.id, content: "In the beginning."
                )
            case .highlights:
                _ = try await library.saveHighlightSet(LampHighlightSet(id: "set-1", name: "Psalms", translationID: "KJVs"))
                try await library.saveVerseHighlight(
                    translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 7, setID: "set-1"
                )
                // A theme too, which the set's own row doesn't carry.
                try await library.saveHighlightTheme(LampHighlightTheme(
                    setID: "set-1", color: "FFCC00", style: .highlight, name: "Promises"
                ))
            case .writing, .writingModule:
                _ = try await library.savePersonalDevotional(LampDevotional(
                    id: "advent", moduleID: module ? "study" : LampPersonalModule.writing.id, moduleName: "My Writing",
                    title: "Advent", content: "A new writing.", isEditable: true
                ))
            }
            _ = try await pass()
            let paths = store.paths.filter {
                LampSyncFolderLayout.kind(of: $0) == collection.kind
                    && (!module || LampSyncFolderLayout.remoteModuleID(of: $0) == "study")
            }
            let path = try #require(paths.count == 1 ? paths.first : nil, "one \(collection) file: \(paths)")
            return LampSyncEditableInstallChecks.Device(path: path, store: store) { [self] in
                try await pass()
            }
        }

        /// The file on the server at `path`, taken into a library of its own.
        func reading(_ path: String) async throws -> LampLibrary {
            let folder = root.appendingPathComponent("sent-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("sent.lamp")
            try #require(store.body(at: path)).write(to: file)
            let library = LampLibrary(rootURL: folder.appendingPathComponent("Library", isDirectory: true))
            if !LampSyncLibrarySide.mergedIntoTheLibrary(path) {
                try await library.importEditableModule(from: file)
                return library
            }
            do {
                _ = try await library.importPersonalStudyData(from: file)
            } catch {
                _ = try await library.importPersonalDevotional(from: file)
            }
            return library
        }
    }

    /// A WebDAV server with strong revisions, conditional writes and folder
    /// listings of what is directly in a folder.
    class MemoryStore: LampSyncRemoteStore, @unchecked Sendable {
        private let lock = NSLock()
        private let listsRevisions: Bool
        /// As in a folder, where a revision is a digest of the bytes.
        private let revisionsAreDigests: Bool

        init(listsRevisions: Bool = true, revisionsAreDigests: Bool = false) {
            self.listsRevisions = listsRevisions
            self.revisionsAreDigests = revisionsAreDigests
        }

        func seed(_ bundle: LampSyncSettingsBundle) async throws {
            _ = try await write(bundle.encoded(), to: LampSyncFolderLayout.bundlePath, condition: .ifAbsent)
        }

        private var bodies: [String: Data] = [:]
        private var revisions: [String: String] = [:]
        private var counter = 0
        private var hooks: [String: @Sendable () async throws -> Void] = [:]
        private var readHooks: [String: @Sendable () async throws -> Void] = [:]
        private var downloadCounts: [String: Int] = [:]
        private var bodyReads: [String: Int] = [:]
        func reads(of path: String) -> Int { lock.withLock { bodyReads[path, default: 0] } }
        func downloads(of path: String) -> Int { lock.withLock { downloadCounts[path, default: 0] } }
        private var _asked: [String] = []

        /// Every folder listed and file asked after or read, since the last
        /// `forgetAsked`.
        var asked: [String] { lock.withLock { _asked } }
        func forgetAsked() { lock.withLock { _asked = [] } }

        var paths: [String] { lock.withLock { bodies.keys.sorted() } }

        func body(at path: String) -> Data? { lock.withLock { bodies[path] } }

        /// Another server holding the same files at the same revisions.
        func copy() -> MemoryStore {
            let copy = MemoryStore(listsRevisions: listsRevisions, revisionsAreDigests: revisionsAreDigests)
            lock.withLock { (copy.bodies, copy.revisions, copy.counter) = (bodies, revisions, counter) }
            return copy
        }

        /// Runs `hook` once, before the next download of `path`, which only
        /// a pass's own download makes.
        func beforeDownload(_ path: String, _ hook: @escaping @Sendable () async throws -> Void) {
            lock.withLock { hooks[path] = hook }
        }

        /// Runs `hook` once, before the next read of `path`, a download's too.
        func beforeRead(_ path: String, _ hook: @escaping @Sendable () async throws -> Void) {
            lock.withLock { readHooks[path] = hook }
        }

        func isArmed(_ path: String) -> Bool { lock.withLock { hooks[path] != nil } }

        func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
            let prefix = directory.isEmpty ? "" : (directory.hasSuffix("/") ? directory : directory + "/")
            return lock.withLock {
                _asked.append(directory)
                var files: [LampSyncRemoteEntry] = []
                var folders: Set<String> = []
                for path in bodies.keys.sorted() where path.hasPrefix(prefix) {
                    let rest = path.dropFirst(prefix.count)
                    if let slash = rest.firstIndex(of: "/") {
                        folders.insert(String(rest[..<slash]))
                    } else {
                        files.append(LampSyncRemoteEntry(
                            path: path, name: String(rest), isDirectory: false,
                            revision: listsRevisions ? revisions[path] : nil,
                            modifiedAt: nil, size: Int64(bodies[path]?.count ?? 0)
                        ))
                    }
                }
                let entries = files + folders.sorted().map {
                    LampSyncRemoteEntry(
                        path: prefix + $0, name: $0, isDirectory: true, revision: nil, modifiedAt: nil, size: nil
                    )
                }
                return entries.isEmpty ? nil : entries
            }
        }

        func read(path: String) async throws -> LampSyncRemoteFile? {
            if let hook = lock.withLock({ readHooks.removeValue(forKey: path) }) { try await hook() }
            return lock.withLock {
                _asked.append(path)
                bodyReads[path, default: 0] += 1
                return bodies[path].map { LampSyncRemoteFile(data: $0, revision: revisions[path]) }
            }
        }

        func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
            lock.withLock { downloadCounts[path, default: 0] += 1 }
            if let hook = lock.withLock({ hooks.removeValue(forKey: path) }) { try await hook() }
            guard let file = try await read(path: path) else { return nil }
            try file.data.write(to: url, options: .atomic)
            return LampSyncDownloadedFile(url: url, revision: file.revision)
        }

        func revision(path: String) async throws -> String? {
            lock.withLock {
                _asked.append(path)
                return revisions[path]
            }
        }

        func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            try await write(Data(contentsOf: url), to: path, condition: condition)
        }

        func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            try lock.withLock {
                switch condition {
                case .ifAbsent where bodies[path] != nil:
                    throw LampSyncConditionalWrite.WriteError.conflict
                case .ifRevision(let expected) where revisions[path] != expected:
                    throw LampSyncConditionalWrite.WriteError.conflict
                default: break
                }
                counter += 1
                bodies[path] = data
                revisions[path] = "\"\(revisionsAreDigests ? LampSyncContentRevision.digest(for: data) : "\(counter)")\""
                return revisions[path]
            }
        }

        func delete(path: String, condition: LampSyncWriteCondition) async throws {
            try lock.withLock {
                // One already gone counts as deleted.
                if case .ifRevision(let expected) = condition, let held = revisions[path], held != expected {
                    throw LampSyncConditionalWrite.WriteError.conflict
                }
                bodies[path] = nil
                revisions[path] = nil
            }
        }
    }
}
