import Foundation
import GRDB
import LampModuleKit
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
        case notes, highlights, writing

        /// The kind its file is published as.
        var kind: LampSyncFileKind {
            switch self {
            case .notes: .module(.notes)
            case .highlights: .module(.highlights)
            case .writing: .module(.devotionals)
            }
        }
    }

    @Test func aSetWithoutARecordPublishesUnderItsOwnModuleID() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.addSet("study", moduleID: "phone-psalms")
        _ = try await client.pass()

        #expect(client.store.paths.filter { $0.hasPrefix("Highlights/") } == ["Highlights/phone-psalms.lamp"])
        #expect(client.recordedModules == ["study": "phone-psalms"])
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        _ = try await other.pass()
        let received = try #require(try await other.library.highlightSets().first)
        #expect(received.id == "study")
        #expect(received.moduleID == nil)
        #expect(other.recordedModules == ["study": "phone-psalms"])
    }

    @Test func theServersModuleOutranksTheSetsOwnModuleID() async throws {
        let publisher = try Client()
        let client = try Client(sharing: publisher.store)
        defer { publisher.remove(); client.remove() }
        _ = try await publisher.holding(.highlights)
        try await client.addSet("set-1", moduleID: "phone-psalms")
        _ = try await client.pass()

        #expect(client.store.paths.filter { $0.hasPrefix("Highlights/") } == ["Highlights/set-1-highlights.lamp"])
        #expect(client.recordedModules == ["set-1": "set-1-highlights"])
        #expect(try await client.library.highlightSets().first?.moduleID == "phone-psalms")
    }

    @Test func anotherSetsModuleNameIsNeverReused() async throws {
        let publisher = try Client()
        let client = try Client(sharing: publisher.store)
        defer { publisher.remove(); client.remove() }
        _ = try await publisher.holding(.highlights)
        // The first set would mint the second's name. The third asks for it explicitly.
        try await client.addSet("a", moduleID: nil)
        try await client.addSet("b", moduleID: "a-highlights")
        try await client.addSet("c", moduleID: "a-highlights")
        // A fourth asks for the name a different set already has on the server.
        try await client.addSet("d", moduleID: "set-1-highlights")
        _ = try await client.pass()
        let expected = [
            "a": "a-highlights-2", "b": "a-highlights", "c": "c-highlights",
            "d": "d-highlights", "set-1": "set-1-highlights",
        ]
        #expect(client.recordedModules == expected)
        for (setID, moduleID) in expected {
            let file = try #require(client.store.body(at: "Highlights/\(moduleID).lamp"))
            #expect(try LampWebDAVPersonalArchiveAdapter.highlightSetID(in: file) == setID)
        }
    }

    @Test func anUnrelatedServersDeletionKeepsEveryConvertedHighlight() async throws {
        let publisher = try Client()
        let client = try Client(sharing: publisher.store)
        defer { publisher.remove(); client.remove() }
        let path = "Highlights/kjv-highlights.lamp"
        try await publisher.addSet("kjv", moduleID: nil)
        _ = try await publisher.pass()
        let revision = try #require(try await publisher.store.revision(path: path))
        try await LampSyncSettingsStore.update(in: publisher.store) {
            $0.manifest = try $0.manifest.removing(path, at: 4_000_000_000_000, revision: revision)
        }
        try await publisher.store.delete(path: path, condition: .ifRevision(revision))

        // A file record alone says nothing about which set occupied the path.
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: client.source, revision: revision)
        try records.save(toLibraryAt: client.library.rootURL)
        try await client.addSet("study", moduleID: "kjv-highlights")
        try await client.library.saveVerseHighlight(
            translationID: "KJVs", reference: 19_001_002, startOffset: 1, endOffset: 5, setID: "study"
        )
        let before = try await client.library.verseHighlights(translationID: "KJVs", bookNumber: 19, chapterNumber: 1)
        try #require(before.count == 2)
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastOutcome?.deletedLocally == [])
        #expect(client.record(path) == nil)
        #expect(try await client.library.verseHighlights(translationID: "KJVs", bookNumber: 19, chapterNumber: 1) == before)
        try await client.expectQuietPass()
        #expect(try await client.library.verseHighlights(translationID: "KJVs", bookNumber: 19, chapterNumber: 1) == before)
    }

    @Test func aFirstPassCannotDeleteASetByItsPreferredName() async throws {
        let publisher = try Client()
        let client = try Client(sharing: publisher.store)
        defer { publisher.remove(); client.remove() }
        let path = "Highlights/phone-psalms.lamp"
        try LampSyncRemovedModules.update(inLibraryAt: publisher.library.rootURL) {
            $0.record(path, at: 4_000_000_000_000)
        }
        _ = try await publisher.pass()
        try #require(publisher.lastOutcome?.tombstoned == [path])
        try await client.addSet("study", moduleID: "phone-psalms")
        try #require(client.recordedModules.isEmpty && client.record(path) == nil)
        _ = try await client.pass()

        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastOutcome?.deletedLocally == [])
        #expect(try await client.library.highlightSets().map(\.id) == ["study"])
        #expect(client.recordedModules["study"] != "phone-psalms")
        try await client.expectQuietPass()
        #expect(try await client.library.highlightSets().map(\.id) == ["study"])
    }

    @Test func anEmptyRecreatedSetCannotQueueADeletionByItsPreferredName() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.addSet("study", moduleID: nil)
        try await client.library.deleteHighlightSet(id: "study")
        try await client.library.saveHighlightSet(LampHighlightSet(
            id: "study", name: "Study", translationID: "KJVs", moduleID: "phone-psalms"
        ))
        try #require(try await client.library.personalDeletionLedger().entry(.highlightSet, "study")?.deletedAt != nil)
        _ = try await client.pass()
        #expect(client.lastOutcome?.tombstoned == [])
        #expect(client.recordedModules.isEmpty)
        try await client.expectQuietPass()
        #expect(client.lastOutcome?.tombstoned == [])
    }

    @Test(arguments: ["notes", "Notes", "writing", "personal-notes", "personal-devotionals", "personal-highlights", ".study"])
    func anUnpublishableOrReservedNameMintsInstead(_ name: String) async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "My note")
        try await client.addSet("study", moduleID: name)
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.recordedModules == ["study": "study-highlights"])
        #expect(client.store.paths.filter { $0.hasPrefix("Highlights/") } == ["Highlights/study-highlights.lamp"])
        let sent = try await client.reading("Notes/notes.lamp")
        #expect(try await sent.verseNotes(reference: 1_001_001).first?.content == "My note")
    }

    @Test func anUndecodableListingStillReservesItsName() async throws {
        let client = try Client()
        defer { client.remove() }
        let path = "Highlights/kjv-highlights.lamp"
        let bytes = Data("unreadable highlights".utf8)
        _ = try await LampSyncSettingsStore.readOrClaim(from: client.store)
        _ = try await client.store.write(bytes, to: path, condition: .ifAbsent)
        try await client.addSet("study", moduleID: "kjv-highlights")
        _ = try await client.pass()
        #expect(client.recordedModules == ["study": "study-highlights"])
        #expect(client.store.body(at: path) == bytes)
        let sent = try #require(client.store.body(at: "Highlights/study-highlights.lamp"))
        #expect(try LampWebDAVPersonalArchiveAdapter.highlightSetID(in: sent) == "study")
    }

    @Test func anInstalledHighlightModuleKeepsItsPath() async throws {
        let publisher = try Client()
        let client = try Client()
        defer { publisher.remove(); client.remove() }
        try await publisher.addSet("kjv", moduleID: nil)
        _ = try await publisher.pass()
        let path = "Highlights/kjv-highlights.lamp"
        let bytes = try #require(publisher.store.body(at: path))
        let file = client.root.appendingPathComponent("kjv-highlights.lamp")
        try bytes.write(to: file)
        let installed = try await client.library.install(from: file)
        try #require(installed.id == "kjv-highlights" && installed.kind == .highlights)
        try await client.addSet("study", moduleID: "kjv-highlights")
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.recordedModules == ["study": "study-highlights"])
        #expect(client.store.body(at: path) == bytes)
        let sent = try #require(client.store.body(at: "Highlights/study-highlights.lamp"))
        #expect(try LampWebDAVPersonalArchiveAdapter.highlightSetID(in: sent) == "study")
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
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(replaced, at: deletion) }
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
            for path in paths { queue.record(path, at: 100) }
        }
        _ = try await client.pass(syncsWorkspaceFiles: true) {
            do {
                try LampSyncRemovedModules.update(inLibraryAt: library) { $0.record(paths[0], at: 200) }
            } catch { Issue.record(error) }
        }
        #expect(client.lastOutcome?.tombstoned.isEmpty == true)
        #expect(LampSyncRemovedModules.load(fromLibraryAt: library).removedAt == [paths[0]: 200])
    }

    @Test func aManifestRemovalCarriesTheGatheredDigest() async throws {
        let client = try Client()
        defer { client.remove() }
        let root = client.documentsRoot
        let path = "Workspaces/Writing/W1/Context/map.pdf"
        let deletion: Int64 = 4_000_000_000_000
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(path, at: deletion) }
        _ = try await client.pass(syncsWorkspaceFiles: true)
        try #require(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion)

        // No upload record exists for this file. Only the gather knows its bytes.
        let folder = root.appendingPathComponent("W1", isDirectory: true)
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
        _ = try await client.pass { @MainActor in
            do {
                _ = try await client.pass()
                second.set("ran")
            } catch {
                second.set(String(describing: error))
            }
        }
        #expect(second.value == String(describing: LampSyncLibraryPass.PassError.alreadyRunning))
        // Through a link to the library too.
        let link = client.root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: client.library.rootURL)
        _ = try await client.pass { @MainActor in
            do {
                _ = try await client.pass(through: link)
                second.set("ran")
            } catch {
                second.set(String(describing: error))
            }
        }
        #expect(second.value == String(describing: LampSyncLibraryPass.PassError.alreadyRunning), "through a link")
        let another = try Client()
        defer { another.remove() }
        _ = try await client.pass { @MainActor in
            do {
                _ = try await another.pass()
                second.set("ran")
            } catch {
                second.set(String(describing: error))
            }
        }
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
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(document, at: 4_000_000_000_000) }

        _ = try await client.pass()

        #expect(try store.review(writingID: "w", documentKey: key) == nil)
        #expect(client.lastOutcome?.tombstoned.contains(record) == true)
    }

    /// Something added, never a change to what both sides hold, so taking
    /// the other device's copy in is a merge with no conflict.
    private static func addSomething(to collection: Collection, in library: LampLibrary) async throws {
        switch collection {
        case .notes:
            try await library.setPersonalVerseNote(reference: 1_001_002, content: "Added while the pass downloaded.")
        case .highlights:
            try await library.saveVerseHighlight(
                translationID: "KJVs", reference: 19_001_002, startOffset: 0, endOffset: 5, setID: "set-1"
            )
        case .writing:
            _ = try await library.savePersonalDevotional(LampDevotional(
                id: "epiphany", moduleID: "personal-devotionals", moduleName: "My Writing",
                title: "Epiphany", content: "Added while the pass downloaded.", isEditable: true
            ))
        }
    }

    private static func holdsTheAddition(_ collection: Collection, in library: LampLibrary) async throws -> Bool {
        switch collection {
        case .notes: try await !library.verseNotes(reference: 1_001_002).isEmpty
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
        try await client.library.install(from: extra.file(in: client.root, content: "Local"))
        let remote = try extra.file(in: other.root, content: "Remote")
        try await other.library.install(from: remote)
        _ = try await other.pass()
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
        try await client.library.install(from: study.file(in: client.root, content: "Local"))
        try await client.library.setPersonalVerseNote(reference: 1_001_002, content: "Mine")
        try await other.library.setPersonalVerseNote(reference: 1_001_003, content: "Theirs")
        _ = try await other.pass()
        let older = try archive(study, in: other.root, changing: "ALTER TABLE note_entries DROP COLUMN search_text")
        _ = try await client.store.write(fileAt: older, to: study.path, condition: .unconditional)

        _ = try await client.pass()

        let outcome = try #require(client.lastOutcome)
        let error = LampPortableModuleInspector.InspectionError.missingImportSchema("note_entries.search_text")
        #expect(outcome.failures == ["\(study.path): \(error.localizedDescription)"])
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
        private let suiteName = "LampSyncLibraryPassInstallChecksTests.\(UUID().uuidString)"
        private let defaults: UserDefaults
        /// What the last pass did.
        private(set) var lastOutcome: LampSyncBundlePass.Outcome?
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/sync/")!)

        init(sharing store: MemoryStore = MemoryStore()) throws {
            self.store = store
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-library-pass-checks-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            library = LampLibrary(rootURL: root.appendingPathComponent("Library", isDirectory: true))
            defaults = try #require(UserDefaults(suiteName: suiteName))
        }

        func remove() {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: root)
        }

        var documentsRoot: URL { LampWritingWorkspace.root(libraryRootURL: library.rootURL) }

        /// One whole pass, answering the paths it took in.
        func pass(
            syncsWorkspaceFiles: Bool = false, defaultsDomain: String?? = .none,
            through link: URL? = nil, receiver: PublicationRecorder? = nil,
            whileGathering: (@MainActor @Sendable () async -> Void)? = nil
        ) async throws -> Set<String> {
            let workspace = root.appendingPathComponent("pass-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: workspace) }
            let outcome = try await LampSyncLibraryPass.$beforeWorkspaceGather.withValue(whileGathering) {
                try await LampSyncLibraryPass(
                    library: link.map { LampLibrary(rootURL: $0) } ?? library, store: store, source: source, preferenceSource: source,
                    workspace: workspace, defaults: defaults, defaultsDomain: defaultsDomain ?? suiteName,
                    deviceName: "Test device", syncsWorkspaceFiles: syncsWorkspaceFiles, receiver: receiver
                ).run().outcome
            }
            lastOutcome = outcome
            return Set(outcome.installed + outcome.reconciled)
        }

        var recordedModules: [String: String] {
            LampSyncFileRecords.load(fromLibraryAt: library.rootURL).highlightModuleIDs(in: source)
        }

        func addSet(_ id: String, moduleID: String?) async throws {
            try await library.saveHighlightSet(LampHighlightSet(
                id: id, name: id, translationID: "KJVs", moduleID: moduleID
            ))
            try await library.saveVerseHighlight(
                translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 7, setID: id
            )
        }

        func record(_ path: String) -> LampSyncFileRecords.Record? {
            LampSyncFileRecords.load(fromLibraryAt: library.rootURL).record(path, in: source)
        }

        func expectQuietPass() async throws {
            #expect(try await pass().isEmpty)
            #expect(lastOutcome?.uploaded.isEmpty == true)
            #expect(lastOutcome?.deletedLocally.isEmpty == true)
            #expect(lastOutcome?.failures == [])
        }

        /// The client holding one collection of `collection`'s kind,
        /// published by one pass, and the device core's checks drive.
        func holding(_ collection: Collection) async throws -> LampSyncEditableInstallChecks.Device {
            switch collection {
            case .notes:
                try await library.setPersonalVerseNote(reference: 1_001_001, content: "In the beginning.")
            case .highlights:
                _ = try await library.saveHighlightSet(LampHighlightSet(id: "set-1", name: "Psalms", translationID: "KJVs"))
                try await library.saveVerseHighlight(
                    translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 7, setID: "set-1"
                )
                // A theme too, which the set's own row doesn't carry.
                try await library.saveHighlightTheme(LampHighlightTheme(
                    setID: "set-1", color: "FFCC00", style: .highlight, name: "Promises"
                ))
            case .writing:
                _ = try await library.savePersonalDevotional(LampDevotional(
                    id: "advent", moduleID: "personal-devotionals", moduleName: "My Writing",
                    title: "Advent", content: "A new writing.", isEditable: true
                ))
            }
            _ = try await pass()
            let paths = store.paths.filter { LampSyncFolderLayout.kind(of: $0) == collection.kind }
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
    final class MemoryStore: LampSyncRemoteStore, @unchecked Sendable {
        private let lock = NSLock()
        private var bodies: [String: Data] = [:]
        private var revisions: [String: String] = [:]
        private var counter = 0
        private var hooks: [String: @Sendable () async throws -> Void] = [:]
        private var downloadCounts: [String: Int] = [:]
        func downloads(of path: String) -> Int { lock.withLock { downloadCounts[path, default: 0] } }
        private var _asked: [String] = []

        /// Every folder listed and file asked after or read, since the last
        /// `forgetAsked`.
        var asked: [String] { lock.withLock { _asked } }
        func forgetAsked() { lock.withLock { _asked = [] } }

        var paths: [String] { lock.withLock { bodies.keys.sorted() } }

        func body(at path: String) -> Data? { lock.withLock { bodies[path] } }

        /// Runs `hook` once, before the next download of `path`, which only
        /// a pass's own download makes.
        func beforeDownload(_ path: String, _ hook: @escaping @Sendable () async throws -> Void) {
            lock.withLock { hooks[path] = hook }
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
                            revision: revisions[path], modifiedAt: nil, size: Int64(bodies[path]?.count ?? 0)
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
            lock.withLock {
                _asked.append(path)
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
                revisions[path] = "\"\(counter)\""
                return revisions[path]
            }
        }

        func delete(path: String, condition: LampSyncWriteCondition) async throws {
            try lock.withLock {
                if case .ifRevision(let expected) = condition, revisions[path] != expected {
                    throw LampSyncConditionalWrite.WriteError.conflict
                }
                bodies[path] = nil
                revisions[path] = nil
            }
        }
    }
}
