import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// Core's checks of what a pass promises about an editable collection
/// (`LampSyncEditableInstallChecks`), run against `LampSyncLibraryPass` over
/// a real `LampLibrary`, as a client with no workspaces runs it: taking
/// another device's unchanged copy sends nothing back, a change made here
/// while the pass downloads is sent, and so is one waiting to go up when the
/// other device's copy arrives. The Mac runs the first two through its
/// controller; these run anywhere core does, Linux included.
@MainActor
struct LampSyncLibraryPassInstallChecksTests {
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

    private func advent(_ content: String = "A new writing.", modified: Date? = nil) -> LampDevotional {
        LampDevotional(
            id: "advent", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Advent", content: content, lastModified: modified, isEditable: true
        )
    }

    private func withOutline(_ client: Client) throws -> RecordingParticipant {
        let participant = RecordingParticipant(documentsRoot: client.root.appendingPathComponent("Documents"))
        let documents = LampWritingDocumentStore(rootURL: participant.documentsRoot)
        try #require(try documents.write(Data("Outline".utf8), writingID: "advent", name: "outline.md", replacing: nil))
        participant.whileGathering = { [weak participant] in
            do {
                participant?.candidates = try documents.held().map {
                    .init(path: $0.key, kind: .writingDocument, url: $0.value)
                }
            } catch { Issue.record(error) }
        }
        return participant
    }

    @Test func aDeletionAfterReadingWritingsStopsBeforeSweepingOrPublishing() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        let writing = advent()
        try await library.savePersonalDevotional(writing)
        let participant = try withOutline(client)
        let documents = LampWritingDocumentStore(rootURL: participant.documentsRoot)
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: writing.id, name: "outline.md")
        _ = try await client.pass(participant: participant)
        try #require(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
        let before = client.store.allRevisions

        // Even a pending edit to the collection must not go up with a
        // deletion that wasn't in this pass's contribution.
        try await library.savePersonalDevotional(advent("Changed here."))
        await #expect(throws: LampLibrary.WritingDeletionsChanged.self) {
            _ = try await LampSyncLibraryPass.$beforeDocumentSweep.withValue({
                try await library.deletePersonalDevotional(id: "advent")
            }) { try await client.pass(participant: participant) }
        }
        #expect(try await library.personalDevotionalIDs().isEmpty)
        #expect(try documents.documents(writingID: writing.id).map(\.text) == ["Outline"])
        #expect(client.store.allRevisions == before)

        _ = try await client.pass(participant: participant)
        let bundle = try #require(client.lastOutcome?.written?.bundle)
        #expect(LampSyncBundleLedgers.personalDeletions(in: bundle)?.isDeleted(.devotional, writing.id, itemModified: nil) == true)
        #expect(bundle.manifest.entry(at: path)?.deletedAt != nil)
        #expect(try documents.documents(writingID: writing.id).isEmpty)
    }

    @Test(arguments: [false, true])
    func restoringAManifestMemberStopsThePass(duringDiscovery: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        let writing = advent()
        try await library.savePersonalDevotional(writing)
        let participant = try withOutline(client)
        let documents = LampWritingDocumentStore(rootURL: participant.documentsRoot)
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: writing.id, name: "outline.md")
        _ = try await client.pass(participant: participant)
        try #require(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
        try #require(client.store.body(at: path) == Data("Outline".utf8))
        let before = client.store.allRevisions
        try await library.deletePersonalDevotional(id: writing.id)
        try documents.remove(writingID: writing.id, name: "outline.md")

        // Restore the very bytes the devices agreed. Publishing even the
        // writing deletion alone would let a peer sweep the existing member.
        @Sendable func restore() async throws {
            try await library.savePersonalDevotional(writing)
            try #require(try documents.write(Data("Outline".utf8), writingID: "advent", name: "outline.md", replacing: nil))
        }
        let discover = participant.whileGathering
        participant.whileGathering = {
            if duringDiscovery {
                do { try await restore() } catch { Issue.record(error) }
            } else {
                Issue.record("The stale sweep reached workspace discovery")
            }
            await discover?()
        }
        await #expect(throws: LampLibrary.WritingDeletionsChanged.self) {
            _ = try await LampSyncLibraryPass.$beforeDocumentSweep.withValue({
                if !duringDiscovery { try await restore() }
            }) { try await client.pass(participant: participant) }
        }
        #expect(client.store.allRevisions == before)
        #expect(try documents.documents(writingID: writing.id).map(\.text) == ["Outline"])

        participant.whileGathering = discover
        _ = try await client.pass(participant: participant)
        let bundle = try #require(client.lastOutcome?.written?.bundle)
        #expect(LampSyncBundleLedgers.personalDeletions(in: bundle)?.isDeleted(.devotional, writing.id, itemModified: nil) == false)
        #expect(bundle.manifest.entry(at: path)?.isMember == true)
        #expect(client.store.body(at: path) == Data("Outline".utf8))
    }

    @Test func aSyncedWritingNewerThanItsDeletionPublishesItsDocumentsAndSettles() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        let uploader = LampLibrary(rootURL: client.root.appendingPathComponent("Uploader"))
        let writing = advent(modified: Date(timeIntervalSince1970: 1_700_000_000))
        try await uploader.savePersonalDevotional(writing, preserveLastModified: true)
        let file = client.root.appendingPathComponent("advent.json")
        try await uploader.personalDevotionalDocument(id: writing.id).jsonData.write(to: file)
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, writing.id, at: 1_699_999_999_000)
        try await library.mergePersonalDeletionLedger(ledger)
        // The uploader sent the collection but stopped before its ledger.
        try #require(try await library.importPersonalDevotional(from: file, forSync: true).map(\.id) == [writing.id])
        try await library.applyPersonalDeletionLedger()
        try #require(try await library.personalDevotionalIDs() == [writing.id])
        try #require(try await library.writingDeletion(id: writing.id)?.presentSince == nil)

        let participant = try withOutline(client)
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: writing.id, name: "outline.md")
        var settled: LampPersonalDeletionLedger?
        for pass in 0..<4 {
            _ = try await client.pass(participant: participant)
            let outcome = try #require(client.lastOutcome)
            #expect(outcome.failures.isEmpty)
            let bundle = try #require(outcome.written?.bundle)
            let published = try #require(LampSyncBundleLedgers.personalDeletions(in: bundle))
            #expect(!published.isDeleted(.devotional, writing.id, itemModified: nil))
            #expect(bundle.manifest.entry(at: path)?.isMember == true)
            #expect(client.store.body(at: path) == Data("Outline".utf8))
            #expect(try await library.personalDevotionalIDs() == [writing.id])
            if pass == 0 {
                #expect(outcome.uploaded.contains(path))
                settled = published
            } else {
                #expect(published == settled)
                #expect(outcome.uploaded.isEmpty && outcome.tombstoned.isEmpty)
            }
        }
    }

    /// A writing's document another device published, to a client with no
    /// workspaces: not planned, so neither taken in, which would fail, nor
    /// deleted, and the pass goes on.
    @Test func aClientWithoutWorkspacesLeavesAWritingsDocumentsAlone() async throws {
        let client = try Client()
        defer { client.remove() }
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let body = other.root.appendingPathComponent("outline.md")
        try Data("An outline.".utf8).write(to: body)
        let participant = RecordingParticipant(documentsRoot: other.root.appendingPathComponent("Documents", isDirectory: true))
        participant.candidates = [LampSyncLocalFiles.Candidate(path: path, kind: .writingDocument, url: body)]
        _ = try await other.pass(participant: participant)
        let published = try #require(try await client.store.revision(path: path))
        let folder = String(path[..<path.lastIndex(of: "/")!])
        client.store.forgetAsked()

        for _ in 0..<2 {
            #expect(try await client.pass().isEmpty)
            let outcome = try #require(client.lastOutcome)
            #expect(outcome.failures.isEmpty, "\(outcome.failures)")
            #expect(!outcome.fetchedAgain.contains(path) && !outcome.deferred.contains(path))
        }
        // Nor asked after: on a folder provider that would open the file,
        // and on iCloud download it.
        #expect(!client.store.asked.contains { $0 == path || $0.hasPrefix(folder) }, "\(client.store.asked)")

        #expect(try await client.store.revision(path: path) == published)
    }

    @Test func aPassReadsWorkspaceRecordsWhereTheParticipantKeepsThem() async throws {
        let client = try Client()
        defer { client.remove() }
        let participant = RecordingParticipant(documentsRoot: client.root.appendingPathComponent("Documents"))
        let workspace = participant.documentsRoot.appendingPathComponent("W1", isDirectory: true)
        let away = "Workspaces/Writing/W1/Context/away.pdf"
        let retired = "Workspaces/Writing/W1/Revisions/1-A.json"
        let replaced = "Workspaces/Writing/W1/Context/replaced.pdf"
        let file = client.root.appendingPathComponent("body")
        try Data("original".utf8).write(to: file)
        participant.candidates = [away, retired].map {
            LampSyncLocalFiles.Candidate(path: $0, kind: .workspaceFile, url: file)
        }
        // Keep the tombstone inside the retention window without reading the clock.
        let deletion: Int64 = 4_000_000_000_000
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(replaced, at: deletion) }
        _ = try await client.pass(participant: participant)
        let manifest = try #require(client.lastOutcome?.written?.bundle.manifest)
        try #require(manifest.entry(at: away)?.isMember == true)
        try #require(manifest.entry(at: retired)?.isMember == true)
        try #require(manifest.entry(at: replaced)?.deletedAt == deletion)

        // Retire the uploaded revision, offload one source and attach a
        // replacement after the other source's deletion.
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
        participant.candidates = [LampSyncLocalFiles.Candidate(path: replaced, kind: .workspaceFile, url: replacement)]
        client.store.forgetAsked()
        let taken = try await client.pass(participant: participant)
        #expect(client.lastOutcome?.failures.isEmpty == true)
        #expect(!client.store.asked.contains(away))
        #expect(!taken.contains(retired))
        #expect(client.store.body(at: replaced) == Data("replacement".utf8))
    }

    @Test func aDocumentsOnlyPassSkipsRevisionInventory() async throws {
        let client = try Client()
        defer { client.remove() }
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        let path = "Workspaces/Writing/W1/Revisions/1-A.json"
        let file = other.root.appendingPathComponent("1-A.json")
        try Data("{}".utf8).write(to: file)
        let publisher = RecordingParticipant(documentsRoot: other.root.appendingPathComponent("Documents"))
        publisher.candidates = [LampSyncLocalFiles.Candidate(path: path, kind: .workspaceFile, url: file)]
        _ = try await other.pass(participant: publisher)
        try #require(other.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)

        // Looking up the revision inventory's root migrates this old folder.
        // The participant keeps its documents elsewhere, so it never needs that lookup.
        let old = client.library.rootURL.appendingPathComponent("AgentWorkspaces/Devotionals/W1")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let participant = RecordingParticipant(
            documentsRoot: client.root.appendingPathComponent("Documents"), syncsWorkspaceFiles: false
        )
        _ = try await client.pass(participant: participant)
        #expect(FileManager.default.fileExists(atPath: old.path))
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
        let participant = RecordingParticipant(documentsRoot: client.root.appendingPathComponent("Documents", isDirectory: true))
        let second = Outcome()
        participant.whileGathering = { @MainActor in
            do {
                _ = try await client.pass()
                second.set("ran")
            } catch {
                second.set(String(describing: error))
            }
        }
        _ = try await client.pass(participant: participant)
        #expect(second.value == String(describing: LampSyncLibraryPass.PassError.alreadyRunning))
        // Through a link to the library too.
        let link = client.root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: client.library.rootURL)
        participant.whileGathering = { @MainActor in
            do {
                _ = try await client.pass(through: link)
                second.set("ran")
            } catch {
                second.set(String(describing: error))
            }
        }
        _ = try await client.pass(participant: participant)
        #expect(second.value == String(describing: LampSyncLibraryPass.PassError.alreadyRunning), "through a link")
        let another = try Client()
        defer { another.remove() }
        participant.whileGathering = { @MainActor in
            do {
                _ = try await another.pass()
                second.set("ran")
            } catch {
                second.set(String(describing: error))
            }
        }
        _ = try await client.pass(participant: participant)
        #expect(second.value == "ran", "another library")
        _ = try await client.pass()
    }

    /// A client with no workspaces keeps a document's review record though
    /// the document's deletion is queued here: whether the record goes is
    /// weighed against the document, which this client does not sync.
    @Test func withoutWorkspacesADocumentsMarksAreNotWeighedAgainstIt() async throws {
        let client = try Client()
        defer { client.remove() }
        _ = try await client.library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Advent", content: "A writing with an outline.", isEditable: true
        ))
        let store = LampWritingReviewStore(rootURL: client.library.rootURL)
        try store.save(LampWritingReview(writingID: "w", document: "outline.md"))
        let document = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(document, at: 1_000) }
        // The key the store keeps the record under, which is not the name.
        let key = try #require(try store.reviewed().first?.documentKey)
        // And the record's own deletion, queued by an earlier pass that did
        // sync documents and stopped before publishing it.
        let record = try LampSyncFolderLayout.writingReviewPath(writingID: "w", documentKey: key)
        _ = try await client.pass()
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(record, at: 1_000) }

        _ = try await client.pass()

        #expect(try store.review(writingID: "w", documentKey: key) != nil)
        #expect(client.store.body(at: record) != nil, "still on the server")
        #expect(client.lastOutcome?.tombstoned.contains(record) == false)
        #expect(LampSyncRemovedModules.load(fromLibraryAt: client.library.rootURL).removedAt[record] != nil,
                "still queued, for a pass that syncs documents")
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
        private let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/sync/")!)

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

        /// One whole pass, answering the paths it took in.
        func pass(
            participant: (any LampSyncPassParticipant)? = nil, defaultsDomain: String?? = .none,
            through link: URL? = nil
        ) async throws -> Set<String> {
            let workspace = root.appendingPathComponent("pass-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: workspace) }
            let outcome = try await LampSyncLibraryPass(
                library: link.map { LampLibrary(rootURL: $0) } ?? library, store: store, source: source, preferenceSource: source,
                workspace: workspace, defaults: defaults, defaultsDomain: defaultsDomain ?? suiteName,
                participant: participant
            ).run().outcome
            lastOutcome = outcome
            return Set(outcome.installed + outcome.reconciled)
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
        private var _asked: [String] = []

        /// Every folder listed and file asked after or read, since the last
        /// `forgetAsked`.
        var asked: [String] { lock.withLock { _asked } }
        func forgetAsked() { lock.withLock { _asked = [] } }

        var paths: [String] { lock.withLock { bodies.keys.sorted() } }
        var allRevisions: [String: String] { lock.withLock { revisions } }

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
