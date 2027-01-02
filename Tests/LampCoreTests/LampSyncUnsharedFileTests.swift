import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

/// A server's deletion is of the copies it gave out or was given. A file here
/// that never passed between it and this device only has the same name: it
/// stays and goes up. One that did goes, whatever kind it is.
@MainActor
struct LampSyncUnsharedFileTests {
    typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore
    typealias Refusing = LampSyncServersMetTests.Refusing
    typealias Queue = LampSyncRemovedModules
    typealias Skills = LampWorkspaceSkillStore

    nonisolated static let deletion = LampPinnedClock.afterAnyRealDate
    let book = "Books/study.lamp"

    func at<T>(_ offset: Int64, _ work: () async throws -> T) async rethrows -> T {
        try await LampLibrary.$fixedMilliseconds.withValue(Self.deletion + offset, operation: work)
    }

    /// Every kind of file that a deletion elsewhere takes from here as a
    /// file, but for presentations, whose deletions have a record of their
    /// own, and the pictures that go when nothing names them. A skill's file
    /// that never synced is dated past any deletion besides, and stays by that
    /// alone (`LampWorkspaceSkillStore.skillFileSavedAt`).
    enum Kind: String, CaseIterable, Sendable {
        case book, installedNotes, notes, writing, highlights, deckAsset, marks, documentMarks, document, source, skill
        case skillReference

        var path: String {
            get throws {
                let folder = LampWritingWorkspaceLayout.directoryName(for: "w")
                return switch self {
                case .book: "Books/study.lamp"
                case .installedNotes: "Notes/study.lamp"
                case .notes: "Notes/sermons.lamp"
                case .writing: "Writing/essays.lamp"
                case .highlights: "Highlights/psalms.lamp"
                case .deckAsset: try LampSyncFolderLayout.deckAssetPath(filename: "sun.png")
                case .marks: try LampSyncFolderLayout.writingReviewPath(writingID: "w")
                case .documentMarks: try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
                case .document: try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
                case .source: try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "map.txt")
                case .skill: try LampWritingWorkspaceLayout.skillPath(name: "word-study", relativePath: "SKILL.md")
                case .skillReference:
                    try LampWritingWorkspaceLayout.skillPath(name: "word-study", relativePath: "references/roots.md")
                }
            }
        }
    }

    private func workspace(_ client: Client) -> URL {
        client.documentsRoot.appendingPathComponent(LampWritingWorkspaceLayout.directoryName(for: "w"))
    }

    private func file(_ kind: Kind, _ client: Client) throws -> URL {
        let root = client.library.rootURL
        return switch kind {
        case .document: workspace(client).appendingPathComponent("outline.md")
        case .source: workspace(client).appendingPathComponent("context/map.txt")
        case .skill: Skills.catalogDirectory(in: root).appendingPathComponent("word-study/SKILL.md")
        case .skillReference: Skills.catalogDirectory(in: root).appendingPathComponent("word-study/references/roots.md")
        case .deckAsset: LampPresentationDeckStore(rootURL: root).assetsDirectoryURL.appendingPathComponent("sun.png")
        case .marks, .documentMarks: root.appendingPathComponent(try kind.path)
        case .book, .installedNotes, .notes, .writing, .highlights: root
        }
    }

    private func saveWriting(_ id: String, in module: String, on client: Client) async throws {
        _ = try await client.library.savePersonalDevotional(LampDevotional(
            id: id, moduleID: module, moduleName: module, title: id, content: "Words", isEditable: true
        ))
    }

    /// Puts one here as a person would, and what it belongs to.
    private func put(_ kind: Kind, _ client: Client) async throws {
        let library = client.library
        switch kind {
        case .book:
            _ = try await library.install(from: SyncModuleFixture.studyBook(in: client.root))
        case .installedNotes:
            _ = try await library.install(from: SyncModuleFixture.study.file(in: client.root, content: "Study"))
        case .notes:
            try await library.createEditableModule(kind: .notes, name: "Sermons", id: "sermons", renamedAt: 1)
            _ = try await library.setPersonalVerseNote(reference: 1_001_001, moduleID: "sermons", content: "Words")
        case .writing:
            try await library.createEditableModule(kind: .devotional, name: "Essays", id: "essays", renamedAt: 1)
            try await saveWriting("essay", in: "essays", on: client)
        case .highlights:
            _ = try await library.saveHighlightSet(.init(id: "set-1", name: "Psalms", translationID: "KJVs"))
            try await library.saveVerseHighlight(
                translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 7, setID: "set-1"
            )
            // The name it had here before. A new one keeps clear of the
            // server's deletions.
            var records = LampSyncFileRecords.load(fromLibraryAt: library.rootURL)
            records.setHighlightModuleID("psalms", forSet: "set-1", in: client.source)
            try records.save(toLibraryAt: library.rootURL)
        case .marks, .documentMarks:
            try await saveWriting("w", in: LampPersonalModule.writing.id, on: client)
            if kind == .documentMarks { try write("An outline", to: file(.document, client)) }
            try LampWritingReviewStore(rootURL: library.rootURL).save(
                LampWritingReview(writingID: "w", document: kind == .marks ? nil : "outline.md")
            )
        case .document, .source:
            try await saveWriting("w", in: LampPersonalModule.writing.id, on: client)
            try write("Words of the \(kind)", to: file(kind, client))
        case .skill, .skillReference:
            try write("---\nname: word-study\ndescription: Words\n---\nWords", to: file(.skill, client))
            if kind == .skillReference { try write("Roots", to: file(kind, client)) }
        case .deckAsset:
            try write("A sun", to: file(kind, client))
        }
    }

    private func write(_ words: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(words.utf8).write(to: url)
        try dateByTheTest(url)
    }

    /// Saved when the test says, not when it runs.
    private func dateByTheTest(_ url: URL) throws {
        let now = try #require(LampLibrary.fixedMilliseconds)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: Double(now) / 1_000)], ofItemAtPath: url.path)
    }

    private func isHere(_ kind: Kind, _ client: Client) async throws -> Bool {
        switch kind {
        case .book, .installedNotes, .notes, .writing:
            let id = try (kind.path as NSString).lastPathComponent.replacingOccurrences(of: ".lamp", with: "")
            let installed = try await client.library.installedModules().map(\.id)
            let editable = try await client.library.editableModules().map(\.id)
            return (installed + editable).contains(id)
        case .highlights: return try await client.library.highlightSets().contains { $0.name == "Psalms" }
        default: return FileManager.default.fileExists(atPath: try file(kind, client).path)
        }
    }

    /// Deletes it as a person would, and tells the servers that had it.
    private func delete(_ kind: Kind, _ client: Client) async throws {
        let root = client.library.rootURL, path = try kind.path
        let now = try #require(LampLibrary.fixedMilliseconds), date = Date(timeIntervalSince1970: Double(now) / 1_000)
        func removeFile() throws {
            try FileManager.default.removeItem(at: file(kind, client))
            try Queue.update(inLibraryAt: root) { $0.record(path, at: now) }
        }
        switch kind {
        case .book, .installedNotes, .notes, .writing:
            let id = (path as NSString).lastPathComponent.replacingOccurrences(of: ".lamp", with: "")
            if let found = try await client.library.installedModules().first(where: { $0.id == id }) {
                try await client.library.removeQueuingForSync(found, at: date)
            } else {
                _ = try await client.library.deleteEditableModule(id: id)
            }
        case .highlights:
            let set = try #require(try await client.library.highlightSets().first { $0.name == "Psalms" })
            _ = try await client.library.deleteHighlightSet(id: set.id)
        case .source:
            let place = workspace(client), item = try file(kind, client)
            try await Task { @LampWritingWorkspaceFiles in
                try LampWorkspaceContextFileStore.removeContextItem(at: item, from: place, libraryRootURL: root)
            }.value
        case .skill: try await Skills.deleteSkill(named: "word-study", in: root, now: date)
        case .skillReference, .deckAsset, .marks, .document: try removeFile()
        // A document's marks go with it.
        case .documentMarks: try await delete(.document, client)
        }
    }

    private func pass(_ client: Client, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        _ = try await client.pass(syncsWorkspaceFiles: true)
        #expect(client.lastOutcome?.failures == [], sourceLocation: sourceLocation)
    }

    /// Every path the last pass did something about.
    private func touched(_ client: Client) throws -> [String] {
        let outcome = try #require(client.lastOutcome)
        return [
            "installed": outcome.installed, "reconciled": outcome.reconciled, "uploaded": outcome.uploaded,
            "deleted": outcome.deletedLocally, "tombstoned": outcome.tombstoned, "reaped": outcome.reaped,
            "deferred": outcome.deferred, "fetched again": outcome.fetchedAgain, "changed": outcome.changedDuringPass,
            "compared": outcome.alreadyInStep,
        ].flatMap { list, paths in paths.map { "\(list): \($0)" } }.sorted()
    }

    /// Nothing is sent or taken once each has heard of the last change. A
    /// writing's folder of its own records is behind by a pass or two.
    private func expectQuiet(_ clients: [Client], sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for client in clients + clients { try await pass(client, sourceLocation: sourceLocation) }
        for client in clients {
            try await pass(client, sourceLocation: sourceLocation)
            let moved = try touched(client)
            #expect(moved == [], sourceLocation: sourceLocation)
        }
    }

    private func manifest(_ store: MemoryStore) throws -> LampSyncLibraryManifest {
        try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath))).manifest
    }

    private func isMember(_ path: String, _ store: MemoryStore) throws -> Bool {
        try manifest(store).entry(at: path)?.isMember == true
    }

    // MARK: - Never shared

    /// The reproduced loss, and the same of every kind: put here by hand in a
    /// library that never synced, and later deleted elsewhere.
    @Test(arguments: Kind.allCases)
    func aFileNeverSharedOutlivesADeletionOfItsName(_ kind: Kind) async throws {
        let store = MemoryStore(), path = try kind.path
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(-1_000) { try await put(kind, a) }
        try #require(a.record(path) == nil)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: "\"theirs\"")))
        try await at(1_000) {
            try await pass(a)
            #expect(a.lastOutcome?.deletedLocally == [])
            let sent = a.lastOutcome?.uploaded ?? []
            #expect(sent.contains(path), "\(sent)")
            #expect(try await isHere(kind, a))
            #expect(store.body(at: path) != nil)
            #expect(try isMember(path, store))
            // It goes to the others, nobody sends it back and forth, and the
            // passes go quiet.
            try await pass(b)
            #expect(try await isHere(kind, b))
            try await pass(a)
            try await pass(b)
            try await expectQuiet([a, b])
        }
        // It is shared now, so a deletion of it goes everywhere.
        try await at(100_000) {
            try await delete(kind, b)
            for client in [b, a, b, a] { try await pass(client) }
            for client in [a, b] { #expect(try await !isHere(kind, client)) }
            #expect(store.body(at: path) == nil)
            try await expectQuiet([a, b])
        }
    }

    // MARK: - Shared

    /// What a person deletes on one device goes from another that shared it.
    @Test(arguments: Kind.allCases, [true, false])
    func aDeletionReachesADeviceThatSharedTheFile(_ kind: Kind, sentFromHere: Bool) async throws {
        let store = MemoryStore(), path = try kind.path
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(-100_000) {
            try await put(kind, sentFromHere ? a : b)
            for client in sentFromHere ? [a, b, a] : [b, a, b] { try await pass(client) }
            for client in [a, b] { try #require(try await isHere(kind, client)) }
            if kind == .deckAsset { for client in [a, b] { try dateByTheTest(file(kind, client)) } }
        }
        try await at(0) {
            try await delete(kind, b)
            try await pass(b)
            #expect(try !isMember(path, store))
            try await pass(a)
            #expect(try await !isHere(kind, a))
            for client in [b, a] { try await pass(client) }
            for client in [a, b] { #expect(try await !isHere(kind, client)) }
            #expect(store.body(at: path) == nil)
            try await expectQuiet([a, b])
            // Nor does a new device fetch it.
            let c = try Client(sharing: store)
            defer { c.remove() }
            try await pass(c)
            #expect(try await !isHere(kind, c))
        }
    }

    /// Put back from a copy of the whole library folder, records and all, it
    /// is still the one the server deleted.
    @Test func aFilePutBackWithItsRecordsIsStillShared() async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store), b = try Client(sharing: store), restored = try Client(sharing: store)
        defer { for client in [a, b, restored] { client.remove() } }
        try await at(-100_000) {
            try await put(.book, a)
            for client in [a, b, a] { try await pass(client) }
            let folder = restored.library.rootURL
            if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
            try FileManager.default.copyItem(at: a.library.rootURL, to: folder)
        }
        try await at(0) {
            try await delete(.book, b)
            for client in [b, a] { try await pass(client) }
            try #require(try await isHere(.book, restored))
            try await pass(restored)
            #expect(restored.lastOutcome?.deletedLocally == [book])
            #expect(try await !isHere(.book, restored))
            try await expectQuiet([restored, b])
        }
    }

    /// Its record can lack the revision, where the server answered with none,
    /// or the digest, or name other bytes than those here: a file built anew
    /// has them without anybody having changed it.
    @Test(arguments: [
        .init(uploadedDigest: "its own"), .init(installedRevision: "\"r\""),
        .init(uploadedDigest: "its own", installedRevision: "\"r\""),
        .init(uploadedDigest: "another build's", installedRevision: "\"r\""),
        .init(uploadedDigest: "another build's", installedRevision: "\"r\"", pendingRevision: "\"s\""),
    ] as [LampSyncFileRecords.Record])
    func aDeletionTakesAFileWithAnyRecordOfHavingBeenShared(_ kept: LampSyncFileRecords.Record) async throws {
        let client = try Client()
        defer { client.remove() }
        try await at(-1_000) { try await put(.book, client) }
        let archive = try #require(try await client.library.installedModuleFiles().first).fileURL
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: archive.path)
        var record = kept, records = LampSyncFileRecords()
        if record.uploadedDigest == "its own" {
            record.uploadedDigest = LampSyncContentRevision.digest(for: try Data(contentsOf: archive))
        }
        // As an older build left them, saying of no account whose they are.
        records.sources[client.source, default: .init()].files[book] = record
        try records.save(toLibraryAt: client.library.rootURL)
        try await client.store.seed(.init(manifest: LampSyncLibraryManifest().removing(book, at: Self.deletion, revision: "\"r\"")))
        try await at(1_000) {
            _ = try await client.pass(account: "user:x")
            #expect(client.lastOutcome?.failures == [])
            #expect(client.lastOutcome?.deletedLocally == [book])
            #expect(client.store.body(at: book) == nil)
            #expect(try await !isHere(.book, client))
            try await expectQuiet([client])
        }
    }

    /// A name spelled with other code points than the one deleted is another
    /// module's, and was never shared, whatever is recorded of the other. The
    /// server's entry keeps the spelling it had.
    @Test(arguments: [false, true])
    func aBookUnderAnotherSpellingOfADeletedNameStays(theOtherIsRecorded: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        let here = "Caf\u{e9}", deleted = "Books/Cafe\u{301}.lamp"
        try await at(-1_000) {
            _ = try await client.library.install(from: SyncModuleFixture.studyBook(in: client.root, id: here))
        }
        try await client.store.seed(.init(manifest: LampSyncLibraryManifest().removing(
            deleted, at: Self.deletion, revision: "\"theirs\"")))
        if theOtherIsRecorded { try client.noteShared(deleted) }
        try await at(1_000) {
            for _ in 1...2 {
                try await pass(client)
                #expect(client.lastOutcome?.deletedLocally == [])
                #expect(try await client.library.installedModules().contains { LampExactID.same($0.id, here) })
            }
            #expect(try isMember("Books/\(here).lamp", client.store))
            try await expectQuiet([client])
        }
    }

    // MARK: - What the server still has

    private nonisolated static let plain: [Kind] = [.book, .document, .source, .skill]

    /// A deletion's own copy can still be on the server. The file here goes
    /// over it, though it is the same bytes at the same revision.
    @Test(arguments: plain, [true, false])
    func aKeptFileGoesOverTheDeletedCopy(_ kind: Kind, revisionsAreDigests: Bool) async throws {
        for sameBytes in [true, false] {
            let store = MemoryStore(revisionsAreDigests: revisionsAreDigests), path = try kind.path
            let a = try Client(sharing: store), b = try Client(sharing: store)
            defer { a.remove(); b.remove() }
            try await at(-1_000) { try await put(kind, a) }
            let ours = try await Data(contentsOf: kind == .book
                ? #require(a.library.installedModuleFiles().first).fileURL : file(kind, a))
            let revision = try await store.write(sameBytes ? ours : Data("Theirs".utf8), to: path, condition: .ifAbsent)
            try await store.seed(.init(manifest: LampSyncLibraryManifest()
                .recordingWrite(path, revision: revision, replacing: nil, at: Self.deletion - 1_000)
                .removing(path, at: Self.deletion, revision: revision)))
            try await at(1_000) {
                for client in [a, a, b, a, b] { try await pass(client) }
                #expect(store.body(at: path) == ours, "same bytes: \(sameBytes)")
                #expect(try isMember(path, store))
                for client in [a, b] { #expect(try await isHere(kind, client)) }
                try await expectQuiet([a, b])
            }
        }
    }

    /// A presentation's picture is never written over. One that is the same is
    /// named, and one that isn't is said to be there, as at any other name.
    @Test(arguments: [true, false], [true, false])
    func aKeptPictureLeavesTheDeletedCopyAlone(sameBytes: Bool, revisionsAreDigests: Bool) async throws {
        let store = MemoryStore(revisionsAreDigests: revisionsAreDigests), path = try Kind.deckAsset.path
        let client = try Client(sharing: store)
        defer { client.remove() }
        try await at(-1_000) { try await put(.deckAsset, client) }
        let theirs = try sameBytes ? Data(contentsOf: file(.deckAsset, client)) : Data("Theirs".utf8)
        let revision = try await store.write(theirs, to: path, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest()
            .recordingWrite(path, revision: revision, replacing: nil, at: Self.deletion - 1_000)
            .removing(path, at: Self.deletion, revision: revision)))
        try await at(1_000) {
            for _ in 1...3 {
                _ = try await client.pass(syncsWorkspaceFiles: true)
                #expect(client.lastOutcome?.deletedLocally == [])
                #expect(client.lastOutcome?.failures.isEmpty == sameBytes)
                #expect(try await isHere(.deckAsset, client))
                #expect(store.body(at: path) == theirs)
                #expect(try isMember(path, store) == sameBytes)
            }
        }
    }

    /// Sent over a deletion of the same bytes, where the revision is their
    /// digest, by a pass cut off before it said so. What is on the server
    /// looks like the copy that was deleted.
    @Test func aSendCutOffBeforeItWasNamedIsMadeAgain() async throws {
        let store = Refusing(revisionsAreDigests: true), client = try Client(sharing: store)
        defer { client.remove() }
        try await at(-1_000) { try await put(.book, client) }
        let bytes = try Data(contentsOf: #require(try await client.library.installedModuleFiles().first).fileURL)
        let revision = "\"\(LampSyncContentRevision.digest(for: bytes))\""
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(book, at: Self.deletion, revision: revision)))
        try await at(1_000) {
            store.stopPasses(true)
            await #expect(throws: Refusing.Refused.self) { try await client.pass() }
            store.stopPasses(false)
            try #require(store.body(at: book) == bytes)
            try #require(client.record(book)?.pendingRevision != nil && client.record(book)?.installedRevision == nil)
            try await pass(client)
            #expect(client.lastOutcome?.deletedLocally == [])
            #expect(store.body(at: book) == bytes)
            #expect(try isMember(book, store))
            #expect(client.record(book)?.installedRevision == revision && client.record(book)?.pendingRevision == nil)
            try await expectQuiet([client])
        }
    }

    /// The same cut off with no deletion about. The file is found there and
    /// named by a later pass, this device's or another's, and then it is
    /// shared: what is deleted elsewhere goes from here too.
    @Test(arguments: [false, true])
    func aFileFoundOnTheServerAfterACutOffSendIsShared(byAnotherDevice: Bool) async throws {
        let store = Refusing()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await store.seed(.init())
        try await at(-100_000) {
            try await put(.book, a)
            store.stopPasses(true)
            await #expect(throws: Refusing.Refused.self) { try await a.pass() }
            store.stopPasses(false)
            try #require(a.record(book)?.pendingRevision != nil)
            for client in byAnotherDevice ? [b, a] : [a, b] { try await pass(client) }
            #expect(a.record(book)?.pendingRevision == nil && a.record(book)?.installedRevision != nil)
            #expect(LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL).hasShared(book, in: a.source))
        }
        try await at(0) {
            try await delete(.book, b)
            for client in [b, a] { try await pass(client) }
            #expect(try await !isHere(.book, a))
            #expect(store.body(at: book) == nil)
        }
    }

    /// The same, found there and not sent: the bundle that would name it
    /// didn't go up, so the deletion stands and the picture is still not the
    /// server's.
    @Test(arguments: [false, true])
    func aPictureFoundThereIsNotSharedUntilItIsNamed(withoutARevision: Bool) async throws {
        let store = Unsaid(readRevisions: withoutARevision), path = try Kind.deckAsset.path
        let client = try Client(sharing: store)
        defer { client.remove() }
        try await at(-1_000) { try await put(.deckAsset, client) }
        let revision = try await store.write(Data(contentsOf: file(.deckAsset, client)), to: path, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest()
            .recordingWrite(path, revision: revision, replacing: nil, at: Self.deletion - 1_000)
            .removing(path, at: Self.deletion, revision: revision)))
        try await at(1_000) {
            store.stopPasses(true)
            await #expect(throws: Refusing.Refused.self) { try await client.pass(syncsWorkspaceFiles: true) }
            store.stopPasses(false)
            #expect(!LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL).hasShared(path, in: client.source))
            try await pass(client)
            #expect(client.lastOutcome?.deletedLocally == [])
            #expect(try await isHere(.deckAsset, client))
            #expect(try isMember(path, store))
            #expect(LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL).hasShared(path, in: client.source))
        }
    }

    /// A server that can name no revision for a file it is asked to read, and
    /// can refuse a pass its bundle.
    final class Unsaid: MemoryStore, @unchecked Sendable {
        private let withholds: Bool
        private let stopping = NSLock()
        private var isStopping = false

        init(readRevisions withholds: Bool) {
            self.withholds = withholds
            super.init(revisionsAreDigests: true)
        }

        func stopPasses(_ stop: Bool) { stopping.withLock { isStopping = stop } }

        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path == LampSyncFolderLayout.bundlePath, case .ifRevision = condition, stopping.withLock({ isStopping }) {
                throw Refusing.Refused()
            }
            return try await super.write(data, to: path, condition: condition)
        }

        override func read(path: String) async throws -> LampSyncRemoteFile? {
            guard withholds, path != LampSyncFolderLayout.bundlePath else { return try await super.read(path: path) }
            return try await super.read(path: path).map { LampSyncRemoteFile(data: $0.data, revision: nil) }
        }
    }

    /// Sent over the deleted copy while another device, with a clock further
    /// ahead, deletes it there again. The bundle never counts what was sent,
    /// so it is still not the server's, and goes up over that deletion too.
    @Test(arguments: [false, true])
    func aSendThatLosesToALaterDeletionIsNotShared(revisionsAreDigests: Bool) async throws {
        let store = Refusing(listsRevisions: !revisionsAreDigests, revisionsAreDigests: revisionsAreDigests)
        let client = try Client(sharing: store), book = book
        defer { client.remove() }
        try await at(-1_000) { try await put(.book, client) }
        let ours = try Data(contentsOf: #require(try await client.library.installedModuleFiles().first).fileURL)
        let revision = try await store.write(ours, to: book, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(book, at: Self.deletion, revision: revision)))
        try await at(1_000) {
            store.beforeTheBundleGoes {
                var bundle = try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath)))
                bundle.manifest = try bundle.manifest.removing(
                    book, at: Self.deletion + 3_600_000, revision: await store.revision(path: book))
                _ = try await store.write(bundle.encoded(), to: LampSyncFolderLayout.bundlePath, condition: .unconditional)
                try await store.delete(path: book, condition: .unconditional)
            }
            _ = try await client.pass()
            try #require(!store.isBeforeTheBundleGoes)
            try #require(try !isMember(book, store))
            #expect(client.record(book)?.pendingRevision != nil && client.record(book)?.installedRevision == nil)
            try await pass(client)
            #expect(client.lastOutcome?.deletedLocally == [])
            #expect(client.lastOutcome?.uploaded == [book])
            #expect(store.body(at: book) == ours)
            #expect(try isMember(book, store))
            #expect(LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL).hasShared(book, in: client.source))
            try await expectQuiet([client])
        }
    }

    /// Sent, and by the time the bundle goes the server counts another
    /// device's copy in its place. That is not this one's to call shared.
    @Test func aSendReplacedMeanwhileIsNotShared() async throws {
        let store = Refusing(), book = book
        let client = try Client(sharing: store), other = try Client()
        defer { client.remove(); other.remove() }
        try await at(-1_000) {
            try await put(.book, client)
            try await change(.book, other)
        }
        let theirs = try Data(contentsOf: #require(try await other.library.installedModuleFiles().first).fileURL)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(book, at: Self.deletion, revision: nil)))
        try await at(1_000) {
            store.beforeTheBundleGoes {
                let sent = try await store.revision(path: book)
                let revision = try await store.write(theirs, to: book, condition: .unconditional)
                var bundle = try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath)))
                bundle.manifest = try bundle.manifest.recordingWrite(
                    book, revision: revision, replacing: sent, at: Self.deletion + 3_600_000)
                _ = try await store.write(bundle.encoded(), to: LampSyncFolderLayout.bundlePath, condition: .unconditional)
            }
            _ = try await client.pass()
            try #require(!store.isBeforeTheBundleGoes)
            try #require(try isMember(book, store))
            #expect(client.record(book)?.pendingRevision != nil && client.record(book)?.installedRevision == nil)
            #expect(!LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL).hasShared(book, in: client.source))
            #expect(store.body(at: book) == theirs)
        }
    }

    /// One device's pass has said the copy on the server is deleted, and is
    /// about to clear it away, when another sends the same bytes there. Where
    /// a write gets a revision of its own, the file stays.
    @Test(arguments: [false, true])
    func aCopySentBeforeTheReapIsNotClearedAway(theDeletionNamesIt: Bool) async throws {
        let store = Reaping()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(-1_000) {
            try await put(.book, a)
            try await put(.skill, b)
        }
        let ours = try Data(contentsOf: #require(try await a.library.installedModuleFiles().first).fileURL)
        let revision = try await store.write(ours, to: book, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest()
            .removing(book, at: Self.deletion, revision: theDeletionNamesIt ? revision : nil)))
        try await at(1_000) {
            store.beforeDeleting { @MainActor in _ = try await a.pass(syncsWorkspaceFiles: true) }
            _ = try await b.pass(syncsWorkspaceFiles: true)
            try #require(!store.isArmed)
            #expect(b.lastOutcome?.reaped == [])
            #expect(try isMember(book, store))
            #expect(store.body(at: book) == ours)
            try await expectQuiet([a, b])
            for client in [a, b] { #expect(try await isHere(.book, client)) }
        }
    }

    /// Lets another device in between a pass's bundle and its next delete.
    final class Reaping: MemoryStore, @unchecked Sendable {
        private let armed = NSLock()
        private var hook: (@Sendable () async throws -> Void)?

        func beforeDeleting(_ hook: @escaping @Sendable () async throws -> Void) { armed.withLock { self.hook = hook } }
        var isArmed: Bool { armed.withLock { hook != nil } }

        override func delete(path: String, condition: LampSyncWriteCondition) async throws {
            let hook = armed.withLock { defer { self.hook = nil }; return self.hook }
            try await hook?()
            try await super.delete(path: path, condition: condition)
        }
    }

    // MARK: - A deletion that names no copy

    /// How the pass meets the deletion: at once, or after one that ended
    /// before its bundle, on a server or in a folder, which lists no revisions.
    struct Meeting: Sendable, CustomTestStringConvertible {
        let cutOff: Bool, inAFolder: Bool
        var store: Refusing { Refusing(listsRevisions: !inAFolder, revisionsAreDigests: inAFolder) }
        var testDescription: String { "\(cutOff ? "cut off" : "whole"), \(inAFolder ? "folder" : "server")" }
        static let all = [false, true].flatMap { cutOff in [false, true].map { Meeting(cutOff: cutOff, inAFolder: $0) } }
    }

    /// Such a deletion can't say whether the copy on the server is the one
    /// deleted or one written since, so a different one is never replaced by
    /// what is here. Two of a kind that merges are merged, and of any other
    /// each stays where it is, and the pass says so.
    @Test(arguments: [Kind.book, .skill, .notes, .document, .source, .marks], Meeting.all)
    func aDeletionThatNamesNoCopyHasThemCompared(_ kind: Kind, _ meeting: Meeting) async throws {
        for same in [true, false] {
            let store = meeting.store, path = try kind.path
            let a = try Client(sharing: store), b = try Client()
            defer { a.remove(); b.remove() }
            try await at(-1_000) {
                try await put(kind, a)
                if kind == .marks { try mark("Ours", on: a) }
                try await put(kind, b)
                if !same { try await change(kind, b) }
                try await pass(b)
            }
            // Of the same kind made apart, two are not always the same bytes.
            let theirs = try #require(same && kind == .marks ? Data(contentsOf: file(kind, a)) : b.store.body(at: path))
            _ = try await store.write(theirs, to: path, condition: .ifAbsent)
            try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: nil)))
            let clashes = !same && ([.book, .skill, .source].contains(kind))
            try await at(1_000) {
                if meeting.cutOff {
                    store.stopPasses(true)
                    await #expect(throws: Refusing.Refused.self) { try await a.pass(syncsWorkspaceFiles: true) }
                    store.stopPasses(false)
                    #expect(try await holds(kind, a, ours: true))
                }
                for _ in 1...2 {
                    _ = try await a.pass(syncsWorkspaceFiles: true)
                    #expect(a.lastOutcome?.deletedLocally == [])
                    #expect(a.lastOutcome?.failures == (clashes ? ["\(path): a different file is already there, so this one was not sent"] : []))
                    #expect(try await isHere(kind, a))
                }
                #expect(try isMember(path, store) == !clashes)
                #expect(try await holds(kind, a, ours: true), "same: \(same)")
                if clashes {
                    #expect(store.body(at: path) == theirs)
                } else {
                    if !same { #expect(try await holds(kind, a, ours: false)) }
                    let c = try Client(sharing: store)
                    defer { c.remove() }
                    try await expectQuiet([a, c])
                    #expect(try await isHere(kind, c))
                    #expect(try await holds(kind, c, ours: true), "same: \(same)")
                    if !same { #expect(try await holds(kind, c, ours: false)) }
                }
            }
        }
    }

    /// Found to be the same as the copy there, but not sent: the server
    /// refused it, and the pass got no further. Changed here since, it is
    /// compared again, and not taken for a change to what this device sent.
    @Test(arguments: [Kind.book, .skill, .source], [false, true])
    func aCopyOnlyComparedIsComparedAgainOnceEdited(_ kind: Kind, inAFolder: Bool) async throws {
        let store = Meeting(cutOff: true, inAFolder: inAFolder).store, path = try kind.path
        let a = try Client(sharing: store), b = try Client()
        defer { a.remove(); b.remove() }
        try await at(-1_000) {
            for client in [a, b] { try await put(kind, client) }
            try await pass(b)
        }
        let theirs = try #require(b.store.body(at: path))
        _ = try await store.write(theirs, to: path, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: nil)))
        try await at(1_000) {
            store.refuse([try #require(LampSyncFolderLayout.kind(of: path))], readsToo: false)
            store.stopPasses(true)
            await #expect(throws: Refusing.Refused.self) { try await a.pass(syncsWorkspaceFiles: true) }
            store.stopPasses(false)
            store.refuse([])
            try await change(kind, a)
            _ = try await a.pass(syncsWorkspaceFiles: true)
            #expect(a.lastOutcome?.failures == ["\(path): a different file is already there, so this one was not sent"])
            #expect(store.body(at: path) == theirs)
            #expect(try await isHere(kind, a))
            #expect(try await holds(kind, a, ours: false))
        }
    }

    /// Merged with the copy there, and what came of it was refused. The copy
    /// fetched is not named in its place, and the next pass sends the merge.
    @Test(arguments: [Kind.notes, .document, .marks], [false, true])
    func aMergeThatWasNotSentNamesNothing(_ kind: Kind, inAFolder: Bool) async throws {
        let store = Meeting(cutOff: false, inAFolder: inAFolder).store, path = try kind.path
        let a = try Client(sharing: store), b = try Client()
        defer { a.remove(); b.remove() }
        try await at(-1_000) {
            try await put(kind, a)
            if kind == .marks { try mark("Ours", on: a) }
            try await put(kind, b)
            try await change(kind, b)
            try await pass(b)
        }
        _ = try await store.write(#require(b.store.body(at: path)), to: path, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: nil)))
        try await at(1_000) {
            store.refuse([try #require(LampSyncFolderLayout.kind(of: path))], readsToo: false)
            _ = try await a.pass(syncsWorkspaceFiles: true)
            #expect(try !isMember(path, store))
            #expect(!LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL).hasShared(path, in: a.source))
            store.refuse([])
            _ = try await a.pass(syncsWorkspaceFiles: true)
            #expect(a.lastOutcome?.deletedLocally == [])
            let c = try Client(sharing: store)
            defer { c.remove() }
            try await expectQuiet([a, c])
            for client in [a, c] { for ours in [true, false] { #expect(try await holds(kind, client, ours: ours)) } }
            #expect(try isMember(path, store))
        }
    }

    /// The copy there already has all that is here. It is sent back as it
    /// is, in the pass that merged it, and counts from then on.
    @Test(arguments: [false, true])
    func aMergeWithNothingToAddIsSentBack(inAFolder: Bool) async throws {
        let kind = Kind.marks, store = Meeting(cutOff: false, inAFolder: inAFolder).store, path = try kind.path
        let a = try Client(sharing: store), b = try Client()
        defer { a.remove(); b.remove() }
        try await at(-1_000) {
            for client in [a, b] { try await put(kind, client) }
            try await change(kind, b)
            try await pass(b)
        }
        let theirs = try #require(b.store.body(at: path))
        _ = try await store.write(theirs, to: path, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: nil)))
        try await at(1_000) {
            _ = try await a.pass(syncsWorkspaceFiles: true)
            #expect(a.lastOutcome?.uploaded.contains(path) == true)
            #expect(store.body(at: path) == theirs)
            #expect(try isMember(path, store))
            #expect(LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL).hasShared(path, in: a.source))
            #expect(try await holds(kind, a, ours: false))
            try await expectQuiet([a])
        }
    }

    /// Found to be the same as the copy there, and replaced here before it
    /// went. What is here now was never compared with that copy, so it waits
    /// for the next pass, and nothing is lost there or here. These two are
    /// sent from where they are kept, and others from a copy made for the
    /// pass.
    @Test(arguments: [Kind.source, .book], [false, true])
    func aFileReplacedAfterItWasComparedIsNotSent(_ kind: Kind, inAFolder: Bool) async throws {
        let store = Meanwhile(inAFolder: inAFolder), path = try kind.path
        let a = try Client(sharing: store)
        defer { a.remove() }
        try await at(-1_000) {
            // It goes up first, so the pass is past comparing.
            try await put(.deckAsset, a)
            try await put(kind, a)
        }
        let live = try await kind == .book
            ? #require(a.library.installedModuleFiles().first).fileURL : file(kind, a)
        let theirs = try Data(contentsOf: live)
        _ = try await store.write(theirs, to: path, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: nil)))
        try await at(1_000) {
            store.beforeSending(try Kind.deckAsset.path) { @MainActor in
                if kind == .source { try FileManager.default.removeItem(at: live) }
                try await change(kind, a)
            }
            _ = try await a.pass(syncsWorkspaceFiles: true)
            try #require(!store.isArmed)
            #expect(store.body(at: path) == theirs)
            #expect(a.lastOutcome?.changedDuringPass == [path])
            #expect(try !isMember(path, store))
            #expect(try await holds(kind, a, ours: false))
            _ = try await a.pass(syncsWorkspaceFiles: true)
            #expect(try await holds(kind, a, ours: false))
            #expect(store.body(at: path) == theirs)
            #expect(a.lastOutcome?.failures == ["\(path): a different file is already there, so this one was not sent"])
        }
    }

    /// The copy there is the one this device sent before, cut off before the
    /// bundle said so. The file here is ahead of it, and is replaced again
    /// before it goes. Only what the pass read goes over that copy, so the
    /// new one waits for the next pass.
    @Test(arguments: [Kind.source, .book], [false, true])
    func aFileReplacedBeforeItGoesOverItsOwnLastCopyWaits(_ kind: Kind, inAFolder: Bool) async throws {
        let store = Meanwhile(inAFolder: inAFolder), path = try kind.path, sent = Data("Sent before".utf8)
        let a = try Client(sharing: store)
        defer { a.remove() }
        try await at(-1_000) {
            try await put(.deckAsset, a)
            try await put(kind, a)
        }
        let revision = try await store.write(sent, to: path, condition: .ifAbsent)
        var records = LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL)
        records.recordUpload(path, in: a.source, digest: LampSyncContentRevision.digest(for: sent), revision: revision)
        try records.save(toLibraryAt: a.library.rootURL)
        try #require(!records.hasShared(path, in: a.source))
        let live = try await kind == .book
            ? #require(a.library.installedModuleFiles().first).fileURL : file(kind, a)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: nil)))
        try await at(1_000) {
            store.beforeSending(try Kind.deckAsset.path) { @MainActor in
                if kind == .source { try FileManager.default.removeItem(at: live) }
                try await change(kind, a)
            }
            _ = try await a.pass(syncsWorkspaceFiles: true)
            try #require(!store.isArmed)
            #expect(store.body(at: path) == sent)
            #expect(a.lastOutcome?.changedDuringPass == [path])
            #expect(try !isMember(path, store))
            #expect(try await holds(kind, a, ours: false))
            _ = try await a.pass(syncsWorkspaceFiles: true)
            #expect(a.lastOutcome?.uploaded == [path] && a.lastOutcome?.failures == [])
            #expect(try isMember(path, store))
            #expect(try await holds(kind, a, ours: false))
            try await expectQuiet([a])
        }
    }

    /// Sent over a copy both had, and cut off before the bundle said so.
    /// Folders of writings were then left out of sync: nothing is asked of the
    /// file, and the server's list stays as it is, until they are back in.
    @Test func aCutOffSendIsNotNamedWhileItsKindIsLeftOut() async throws {
        let store = Refusing(listsRevisions: false, revisionsAreDigests: true), path = try Kind.source.path
        let a = try Client(sharing: store)
        defer { a.remove() }
        try await at(-1_000) { try await put(.source, a) }
        try await at(1_000) {
            for _ in 1...2 { _ = try await a.pass(syncsWorkspaceFiles: true) }
            let named = try #require(manifest(store).entry(at: path)?.revision)
            try await change(.source, a)
            store.stopPasses(true)
            await #expect(throws: Refusing.Refused.self) { try await a.pass(syncsWorkspaceFiles: true) }
            store.stopPasses(false)
            let sent = try #require(a.record(path)?.pendingRevision)
            try #require(sent != named)
            store.forgetAsked()
            _ = try await a.pass(syncsWorkspaceFiles: false)
            #expect(!store.asked.contains(path))
            #expect(try manifest(store).entry(at: path)?.revision == named)
            _ = try await a.pass(syncsWorkspaceFiles: true)
            #expect(try manifest(store).entry(at: path)?.revision == sent)
        }
    }

    /// Another device had put its own there and the first back, all while
    /// this one was fetching, from a server that names no revision for a
    /// file it hands over. Nothing says that what was fetched is what is
    /// there now, so it isn't sent back over it.
    @Test func aCopyFetchedWithoutARevisionIsNotSentBack() async throws {
        let store = Meanwhile(inAFolder: true), path = try Kind.document.path
        let a = try Client(sharing: store)
        defer { a.remove() }
        try await at(-1_000) { try await put(.document, a) }
        let first = try Data(contentsOf: file(.document, a))
        _ = try await store.write(first, to: path, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: nil)))
        try await at(1_000) {
            store.handOver(Data("Theirs".utf8), at: path)
            _ = try await a.pass(syncsWorkspaceFiles: true)
            try #require(!store.isArmed)
            #expect(store.body(at: path) == first)
            #expect(try !isMember(path, store))
            for ours in [true, false] { #expect(try await holds(.document, a, ours: ours)) }
            for _ in 1...2 { _ = try await a.pass(syncsWorkspaceFiles: true) }
            #expect(try isMember(path, store))
            for ours in [true, false] { #expect(try await holds(.document, a, ours: ours)) }
        }
    }

    /// Where something happens on another device, or here, between two of a
    /// pass's requests.
    final class Meanwhile: MemoryStore, @unchecked Sendable {
        private let waiting = NSLock()
        private var sending: (path: String, hook: @Sendable () async throws -> Void)?
        private var handing: (path: String, data: Data)?

        init(inAFolder: Bool) { super.init(listsRevisions: !inAFolder, revisionsAreDigests: inAFolder) }

        /// Runs `hook` once, as a pass sends the file at `path`.
        func beforeSending(_ path: String, _ hook: @escaping @Sendable () async throws -> Void) {
            waiting.withLock { sending = (path, hook) }
        }

        /// Answers the next download of `path` with `data`, and no revision.
        func handOver(_ data: Data, at path: String) { waiting.withLock { handing = (path, data) } }
        var isArmed: Bool { waiting.withLock { sending != nil || handing != nil } }

        override func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            let hook = waiting.withLock { () -> (@Sendable () async throws -> Void)? in
                guard sending?.path == path else { return nil }
                defer { sending = nil }
                return sending?.hook
            }
            try await hook?()
            return try await super.write(fileAt: url, to: path, condition: condition)
        }

        override func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
            let data = waiting.withLock { () -> Data? in
                guard handing?.path == path else { return nil }
                defer { handing = nil }
                return handing?.data
            }
            guard let data else { return try await super.read(path: path, into: url) }
            try data.write(to: url)
            return LampSyncDownloadedFile(url: url, revision: nil)
        }
    }

    /// Makes it say something else, as another person's of the same name.
    private func change(_ kind: Kind, _ client: Client) async throws {
        switch kind {
        case .book: _ = try await client.library.install(from: SyncModuleFixture.studyBook(in: client.root, title: "Theirs"))
        case .notes: _ = try await client.library.setPersonalVerseNote(reference: 1_001_002, moduleID: "sermons", content: "Theirs")
        case .marks: try mark("Theirs", on: client)
        case .skill: try write("---\nname: word-study\ndescription: Theirs\n---\nTheirs", to: file(kind, client))
        default: try write("Theirs", to: file(kind, client))
        }
    }

    private func mark(_ words: String, on client: Client) throws {
        try LampWritingReviewStore(rootURL: client.library.rootURL).save(
            LampWritingReview(writingID: "w", document: nil).markingAssistantChange(from: "Words", to: words))
    }

    /// Whether what `put` made is still here, or what `change` did.
    private func holds(_ kind: Kind, _ client: Client, ours: Bool) async throws -> Bool {
        switch kind {
        case .book: return try await client.library.installedModules().contains { $0.name == (ours ? "Study" : "Theirs") }
        case .notes:
            let reference = ours ? 1_001_001 : 1_001_002
            let asInstalled = (try? await client.library.moduleVerseNotes(moduleID: "sermons", reference: reference)) ?? []
            return try await !(client.library.verseNotes(reference: reference, moduleID: "sermons") + asInstalled).isEmpty
        case .marks:
            let kept = try LampWritingReviewStore(rootURL: client.library.rootURL).review(writingID: "w", document: nil)
            return kept.marks.flatMap(\.pieces).contains { $0.text == (ours ? "Ours" : "Theirs") }
        default:
            let folder = try file(kind, client).deletingLastPathComponent()
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).contains {
                (try? String(contentsOf: $0, encoding: .utf8))?.contains("Theirs") == !ours
            }
        }
    }

    /// One device is to clear a deleted copy away while another puts the same
    /// bytes back. What the bundle counts again is left on the server.
    @Test func aCopyPutBackMeanwhileIsNotClearedAway() async throws {
        let store = Refusing(revisionsAreDigests: true)
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(-1_000) {
            try await put(.book, a)
            try await put(.skill, b)
        }
        let ours = try Data(contentsOf: #require(try await a.library.installedModuleFiles().first).fileURL)
        let revision = try await store.write(ours, to: book, condition: .ifAbsent)
        try await store.seed(.init(manifest: LampSyncLibraryManifest().removing(book, at: Self.deletion, revision: revision)))
        try await at(1_000) {
            store.beforeTheBundleGoes { @MainActor in _ = try await a.pass(syncsWorkspaceFiles: true) }
            try await pass(b)
            try #require(!store.isBeforeTheBundleGoes)
            #expect(b.lastOutcome?.reaped == [])
            #expect(try isMember(book, store))
            #expect(store.body(at: book) == ours)
            try await expectQuiet([a, b])
            for client in [a, b] { #expect(try await isHere(.book, client)) }
        }
    }

    // MARK: - Two under one name

    /// Two highlight sets can have been given one file name. Nothing says
    /// which of them a deletion of it was of, so it takes neither, and the
    /// pass says so.
    @Test(arguments: [false, true])
    func aDeletionTakesNeitherOfTwoSetsUnderItsName(isRecorded: Bool) async throws {
        let client = try Client(), path = "Highlights/study.lamp"
        defer { client.remove() }
        try await at(-1_000) {
            for (id, translation) in [("a", "KJVs"), ("b", "ESVs")] {
                _ = try await client.library.saveHighlightSet(.init(id: id, name: id, translationID: translation))
                try await client.library.saveVerseHighlight(
                    translationID: translation, reference: 19_001_001, startOffset: 0, endOffset: 7, setID: id)
            }
        }
        if isRecorded { try client.noteShared(path) }
        var records = LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL)
        for id in ["a", "b"] { records.setHighlightModuleID("study", forSet: id, in: client.source) }
        try records.save(toLibraryAt: client.library.rootURL)
        try await client.store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: nil)))
        try await at(1_000) {
            for _ in 1...2 {
                _ = try await client.pass()
                #expect(client.lastOutcome?.deletedLocally == [])
                #expect(client.lastOutcome?.uploaded.contains(path) == false)
                #expect(client.lastOutcome?.failures.filter { $0.hasPrefix(path) }.count == 1)
                #expect(try await client.library.highlightSets().map(\.id).sorted() == ["a", "b"])
            }
        }
    }

    // MARK: - Whose records

    private nonisolated static let second = LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!)

    /// Shared with the second server, or with another account at the first's
    /// address, and never with the one that deleted its own.
    @Test(arguments: [false, true])
    func aFileSharedWithAnotherStays(anotherAccount: Bool) async throws {
        let devices = try LampSyncTwoServers()
        defer { devices.remove() }
        let mac = devices.traveller
        try await put(.book, devices.native)
        try await devices.atFirst(devices.native)
        try await devices.later { try await delete(.book, devices.native) }
        try await devices.atFirst(devices.native)
        try #require(try !isMember(book, devices.second))
        try await put(.book, mac)
        func visit(second: Bool) async throws {
            try await devices.later {
                if anotherAccount {
                    _ = try await mac.pass(account: second ? "user:y" : "user:x", itsStore: second ? devices.second : devices.first)
                } else {
                    _ = try await mac.pass(secondStore: second ? devices.second : nil)
                }
            }
            #expect(mac.lastOutcome?.failures == [])
            #expect(mac.lastOutcome?.deletedLocally == [])
        }
        for second in [false, true, true] { try await visit(second: second) }
        #expect(mac.lastOutcome?.uploaded == [])
        #expect(try isMember(book, devices.first) && isMember(book, devices.second))
        #expect(try await isHere(.book, mac))
    }

    /// A send cut off before it was named, and then another account at the
    /// same address, whose server has another book there at the same revision.
    /// That one's manifest names its own.
    @Test func anotherAccountsManifestNamesNothingSentFromHere() async throws {
        let x = Refusing(), y = MemoryStore(), client = try Client()
        defer { client.remove() }
        try await x.seed(.init())
        try await at(-100_000) {
            try await put(.book, client)
            x.stopPasses(true)
            await #expect(throws: Refusing.Refused.self) { try await client.pass(account: "user:x", itsStore: x) }
        }
        let sent = try #require(client.record(book)?.pendingRevision)
        var revision: String?
        while revision != sent { revision = try await y.write(Data("Another".utf8), to: book, condition: .unconditional) }
        try await y.seed(.init(manifest: LampSyncLibraryManifest().recordingWrite(
            book, revision: revision, replacing: nil, at: Self.deletion - 50_000)))
        try await at(-40_000) {
            _ = try await client.pass(account: "user:y", itsStore: y)
            #expect(!LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL).hasShared(book, in: client.source))
        }
    }

    /// Two servers in use by turns, both with the book. Deleted at one, it
    /// comes back there from the other, until this device deletes it.
    @Test func aBookDeletedAtOneServerComesBackFromTheOther() async throws {
        let devices = try LampSyncTwoServers()
        defer { devices.remove() }
        let mac = devices.traveller, home = devices.home
        try await put(.book, mac)
        try await devices.settle()
        for _ in 1...2 {
            try await devices.later { try await delete(.book, home) }
            for client in [home, mac] { try await devices.atFirst(client) }
            #expect(try await !isHere(.book, mac))
            try await devices.settle()
            for client in [mac, home, devices.native] { #expect(try await isHere(.book, client)) }
        }
        try await devices.later { try await delete(.book, mac) }
        try await devices.settle()
        for client in [mac, home, devices.native] { #expect(try await !isHere(.book, client)) }
        for store in [devices.first, devices.second] { #expect(store.body(at: book) == nil) }
    }

    enum Lost: Sendable { case missing, unreadable }

    /// With nothing to say it was shared, what another device deletes stays
    /// here, and comes back there once: the same pass writes a record of it.
    @Test(arguments: Kind.allCases.map { ($0, .missing) } + [(.book, .unreadable)] as [(Kind, Lost)])
    func aFileWhoseRecordIsLostComesBackOnce(_ kind: Kind, _ lost: Lost) async throws {
        let store = MemoryStore(revisionsAreDigests: lost == .missing), path = try kind.path
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(-100_000) {
            try await put(kind, a)
            for client in [a, b, a] { try await pass(client) }
        }
        let records = LampSyncFileRecords.url(inLibraryAt: a.library.rootURL)
        if lost == .missing { try FileManager.default.removeItem(at: records) } else { try Data("broken".utf8).write(to: records) }
        try await at(0) {
            try await delete(kind, b)
            for client in [b, a] { try await pass(client) }
            // But a highlight set is known by its own ID wherever it is, so
            // a person's deletion of it is of this one.
            guard kind != .highlights else {
                for client in [a, b] { #expect(try await !isHere(kind, client)) }
                return try await expectQuiet([a, b])
            }
            #expect(try await isHere(kind, a))
            #expect(LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL).hasShared(path, in: a.source))
            for client in [b, a] { try await pass(client) }
            #expect(try await isHere(kind, b))
            try await expectQuiet([a, b])
        }
        guard kind != .highlights else { return }
        try await at(100_000) {
            try await delete(kind, b)
            for client in [b, a, b, a] { try await pass(client) }
            for client in [a, b] { #expect(try await !isHere(kind, client)) }
            #expect(store.body(at: path) == nil)
            try await expectQuiet([a, b])
        }
    }

    // MARK: - What was added since

    /// With the record of it gone, what this device added and never sent
    /// outlives a deletion of the file elsewhere.
    @Test(arguments: [Kind.highlights, .marks, .documentMarks])
    func additionsNobodyWasSentOutliveADeletion(_ kind: Kind) async throws {
        let client = try Client(), path = try kind.path, root = client.library.rootURL
        defer { client.remove() }
        try await at(-100_000) {
            try await put(kind, client)
            for _ in 1...2 { try await pass(client) }
            try #require(try isMember(path, client.store))
        }
        let review = LampWritingReview(writingID: "w", document: kind == .marks ? nil : "outline.md")
            .markingAssistantChange(from: "Words", to: "Other words")
        try await at(-50_000) {
            if kind == .highlights {
                try await client.library.saveVerseHighlight(
                    translationID: "KJVs", reference: 19_001_002, startOffset: 0, endOffset: 3, setID: "set-1"
                )
            } else {
                try LampWritingReviewStore(rootURL: root).save(review)
            }
        }
        var records = LampSyncFileRecords.load(fromLibraryAt: root)
        records.forget(path, in: client.source)
        try records.save(toLibraryAt: root)
        let bundle = try LampSyncSettingsBundle.decode(#require(client.store.body(at: LampSyncFolderLayout.bundlePath)))
        _ = try await client.store.write(LampSyncSettingsBundle(
            manifest: bundle.manifest.removing(path, at: Self.deletion, revision: bundle.manifest.entry(at: path)?.revision)
        ).encoded(), to: LampSyncFolderLayout.bundlePath, condition: .unconditional)
        try await at(1_000) {
            try await pass(client)
            #expect(client.lastOutcome?.deletedLocally == [])
            #expect(try isMember(path, client.store))
            if kind == .highlights {
                let kept = try await client.library.verseHighlights(translationID: "KJVs", bookNumber: 19, chapterNumber: 1)
                #expect(kept.map(\.reference).sorted() == [19_001_001, 19_001_002])
            } else {
                let kept = try LampWritingReviewStore(rootURL: root).review(writingID: "w", document: review.document)
                #expect(!review.marks.isEmpty && kept.marks.map(\.id) == review.marks.map(\.id))
            }
            try await expectQuiet([client])
        }
    }

    /// Marks made apart on each of two devices, for a document they share,
    /// and the document deleted on one.
    @Test func marksOfADocumentDeletedElsewhereSettle() async throws {
        let store = MemoryStore(), marks = try Kind.documentMarks.path
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(-100_000) {
            try await put(.document, a)
            for client in [a, b, a] { try await pass(client) }
        }
        try await at(-50_000) {
            for (client, words) in [(a, "Here"), (b, "There")] {
                try LampWritingReviewStore(rootURL: client.library.rootURL).save(
                    LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(from: "Words", to: words))
            }
            try await pass(b)
            try #require(try isMember(marks, store))
        }
        try await at(0) {
            try await delete(.document, b)
            for client in [b, a, b, a] { try await pass(client) }
            for client in [a, b] { #expect(try await !isHere(.document, client)) }
            try await expectQuiet([a, b])
        }
    }

    // MARK: - Clocks that disagree

    /// Deleted on a device whose clock is an hour ahead, and made again here
    /// under the same name before this one's gets there.
    @Test(arguments: [Kind.highlights, .source, .book])
    func aNewFileUnderADeletedNameOutlivesAClockRunningAhead(_ kind: Kind) async throws {
        let store = MemoryStore(), path = try kind.path
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(-100_000) {
            try await put(kind, a)
            for client in [a, b, a] { try await pass(client) }
        }
        try await at(3_600_000) {
            try await delete(kind, b)
            try await pass(b)
        }
        try await at(0) {
            for _ in 1...2 { try await pass(a) }
            try #require(try await !isHere(kind, a))
        }
        try await at(1_000) {
            if kind == .source {
                try await LampRescuedWorkspaceTests.attach(
                    "Another map", as: "map.txt", to: workspace(a), library: a.library.rootURL,
                    scratch: a.root.appendingPathComponent("scratch"))
            } else if kind == .highlights {
                // A set of its own, given the file name the deleted one had.
                _ = try await a.library.saveHighlightSet(.init(id: "set-2", name: "Psalms", translationID: "KJVs"))
                var records = LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL)
                records.setHighlightModuleID("psalms", forSet: "set-2", in: a.source)
                try records.save(toLibraryAt: a.library.rootURL)
            } else {
                try await put(kind, a)
            }
            for _ in 1...2 {
                try await pass(a)
                #expect(try await isHere(kind, a))
            }
            #expect(try isMember(path, store))
        }
        try await at(3_700_000) {
            for client in [b, a] { try await pass(client) }
            for client in [a, b] { #expect(try await isHere(kind, client)) }
            try await expectQuiet([a, b])
        }
    }

    /// Attached here under the name of a source this device never had, which
    /// a person has removed elsewhere, by a clock an hour ahead. The folder's
    /// list names it, and takes it no more than the server's deletion does.
    @Test func aSourceAttachedUnderANameRemovedElsewhereStays() async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(-100_000) {
            try await put(.source, b)
            try await pass(b)
            try await saveWriting("w", in: LampPersonalModule.writing.id, on: a)
        }
        try await at(3_600_000) {
            try await delete(.source, b)
            try await pass(b)
        }
        try await at(1_000) {
            try await LampRescuedWorkspaceTests.attach(
                "Another map", as: "map.txt", to: workspace(a), library: a.library.rootURL,
                scratch: a.root.appendingPathComponent("scratch"))
            for _ in 1...3 { try await pass(a) }
            #expect(try await isHere(.source, a))
            #expect(try isMember(Kind.source.path, store))
        }
        try await at(3_700_000) {
            for client in [b, a] { try await pass(client) }
            for client in [a, b] {
                #expect(try Data(contentsOf: file(.source, client)) == Data("Another map".utf8))
            }
            try await expectQuiet([a, b])
        }
    }

    /// Attached while a pass was already fetching the folder's list, after it
    /// had looked at what is here.
    @Test func aSourceAttachedDuringThePassStays() async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(-100_000) {
            try await put(.source, b)
            try await pass(b)
            try await saveWriting("w", in: LampPersonalModule.writing.id, on: a)
        }
        try await at(3_600_000) {
            try await delete(.source, b)
            for _ in 1...2 { try await pass(b) }
        }
        let list = LampWritingWorkspaceLayout.removedFilesPath(folder: LampWritingWorkspaceLayout.directoryName(for: "w"))
        try #require(store.body(at: list) != nil)
        try await at(1_000) {
            store.beforeDownload(list) { @MainActor in
                try await LampRescuedWorkspaceTests.attach(
                    "Another map", as: "map.txt", to: workspace(a), library: a.library.rootURL,
                    scratch: a.root.appendingPathComponent("scratch"))
            }
            try await pass(a)
            try #require(!store.isArmed(list))
            #expect(try await isHere(.source, a))
            for _ in 1...2 { try await pass(a) }
            #expect(try await isHere(.source, a))
            #expect(try isMember(Kind.source.path, store))
        }
    }

    /// The server deleted a source of this name spelled with its accent as
    /// one letter, and this one has it as two. No record is of it, so the
    /// folder's list, which finds a file by either spelling, leaves it.
    @Test func aSourceUnderAnotherSpellingOutlivesTheFoldersList() async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        func source(_ name: String, on client: Client) -> URL { workspace(client).appendingPathComponent("context/\(name).txt") }
        let folder = LampWritingWorkspaceLayout.directoryName(for: "w")
        let path = try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "Caf\u{e9}.txt")
        try await at(-100_000) {
            for client in [a, b] { try await saveWriting("w", in: LampPersonalModule.writing.id, on: client) }
            try write("Theirs", to: source("Caf\u{e9}", on: b))
            try await pass(b)
            try write("Ours", to: source("Cafe\u{301}", on: a))
        }
        try a.noteShared(path)
        try await at(3_600_000) {
            let place = workspace(b), item = source("Caf\u{e9}", on: b), root = b.library.rootURL
            try await Task { @LampWritingWorkspaceFiles in
                try LampWorkspaceContextFileStore.removeContextItem(at: item, from: place, libraryRootURL: root)
            }.value
            for _ in 1...2 { try await pass(b) }
        }
        try #require(try !isMember(path, store))
        try await at(1_000) {
            for _ in 1...2 {
                _ = try await a.pass(syncsWorkspaceFiles: true)
                #expect(try String(contentsOf: source("Cafe\u{301}", on: a), encoding: .utf8) == "Ours")
            }
        }
    }

    /// Kept past a deletion from a faster clock, and then deleted here
    /// before this one gets there. (Any other kind comes back, as it does
    /// where the later clock was the one that sent it.)
    @Test(arguments: [Kind.installedNotes, .notes, .writing, .marks, .documentMarks, .document])
    func aKeptFileDeletedHereStaysDeletedOnASlowClock(_ kind: Kind) async throws {
        let client = try Client(), path = try kind.path
        defer { client.remove() }
        try await at(-3_600_000) { try await put(kind, client) }
        try await client.store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: Self.deletion, revision: "\"theirs\"")))
        try await at(-3_500_000) { try await pass(client) }
        try #require(try isMember(path, client.store))
        try await at(-3_400_000) {
            try await delete(kind, client)
            for _ in 1...3 { try await pass(client) }
            #expect(try await !isHere(kind, client))
            #expect(client.store.body(at: path) == nil)
        }
    }
}
