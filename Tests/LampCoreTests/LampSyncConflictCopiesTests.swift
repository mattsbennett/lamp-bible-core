import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

/// Passes beside the copies of the bundle iCloud keeps when two devices wrote
/// at once, over the folder store the apps use. Each device has a folder of
/// its own, as iCloud gives it, and the test carries files between them.
@MainActor
struct LampSyncConflictCopiesTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Pass = LampSyncLibraryPass

    /// Copies staged beside a plain folder's files, resolved as iCloud does.
    private final class Staged: @unchecked Sendable {
        private let lock = NSLock()
        private var copies: [URL] = []

        func add(_ copy: URL) { lock.withLock { copies.append(copy) } }
        func withdraw() { lock.withLock { copies.removeAll() } }
        var all: [URL] { lock.withLock { copies } }

        func seam(for bundle: URL) -> LampSyncDirectoryStore.ConflictVersions {
            .init(
                unresolved: { [self] file in file.standardizedFileURL == bundle.standardizedFileURL ? all : [] },
                resolve: { [self] _, resolved in lock.withLock { copies.removeAll { resolved.contains($0) } } }
            )
        }
    }

    /// One device's copy of the sync folder.
    private struct Folder {
        static let bundlePath = LampSyncFolderLayout.bundlePath
        let root: URL
        let staged = Staged()
        /// Runs once a write of the bundle has its turn, before it looks at
        /// anything.
        var atItsTurn: (@Sendable () -> Void)?

        func url(_ path: String) -> URL { root.appendingPathComponent(path) }
        func body(_ path: String) -> Data? { try? Data(contentsOf: url(path)) }

        var store: LampSyncDirectoryStore {
            let bundle = url(Self.bundlePath).standardizedFileURL, atItsTurn = atItsTurn
            return .init(
                root: root, downloadTimeout: .zero, conflictVersions: staged.seam(for: bundle),
                coordination: .init { url, access, body in
                    if access == .replacing, url.standardizedFileURL == bundle { atItsTurn?() }
                    try body(url)
                },
                startDownloading: { _ in }
            )
        }

        func bundle() throws -> LampSyncSettingsBundle { try .decode(#require(body(Self.bundlePath))) }

        /// iCloud keeps `data` beside the bundle here.
        func keep(_ data: Data) throws {
            let copy = root.deletingLastPathComponent().appendingPathComponent("copy-\(UUID().uuidString)")
            try data.write(to: copy)
            staged.add(copy)
        }

        /// iCloud brings the other folder's file here, or takes this one away.
        func bring(_ path: String, from other: Folder) throws {
            try? FileManager.default.removeItem(at: url(path))
            guard let data = other.body(path) else { return }
            try FileManager.default.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url(path))
        }
    }

    /// A temporary place, the folder two devices have both synced with, and
    /// the clients, all removed at the end.
    @MainActor private final class World {
        let root: URL
        private(set) var clients: [Client] = []

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-conflict-copies-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func client() throws -> Client {
            let client = try Client(savesSettings: true)
            clients.append(client)
            return client
        }

        func folder() throws -> Folder {
            let folder = Folder(root: root.appendingPathComponent(UUID().uuidString, isDirectory: true))
            try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
            return folder
        }

        func copy(of folder: Folder) throws -> Folder {
            let copy = Folder(root: root.appendingPathComponent(UUID().uuidString, isDirectory: true))
            try FileManager.default.copyItem(at: folder.root, to: copy.root)
            return copy
        }

        func remove() {
            for client in clients { client.remove() }
            try? FileManager.default.removeItem(at: root)
        }
    }

    private final class Part: LampSyncLibraryPass.SettingsPart {
        var received: [LampSyncSettingsStore.Snapshot] = []
        var commits: [LampSyncSettingsStore.Snapshot] = []
        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) { received.append(snapshot) }
        func contribute(_ bundle: inout LampSyncSettingsBundle) {}
        func committed(_ written: LampSyncSettingsStore.Snapshot) { commits.append(written) }
    }

    private func at<T>(_ milliseconds: Int64, _ work: @MainActor () async throws -> T) async throws -> T {
        try await LampLibrary.$fixedMilliseconds.withValue(milliseconds) { try await work() }
    }

    @discardableResult
    private func run(
        _ client: Client, in folder: Folder, at time: Int64, _ settings: Pass.Settings = .macDefaults,
        syncsDecks: Bool = true, syncsWorkspaceFiles: Bool = false, log: @escaping LampSyncLog = { _, _, _ in }
    ) async throws -> Pass.Result {
        try await at(time) {
            try await Pass(
                library: client.library, store: folder.store, source: client.source, preferenceSource: client.source,
                workspace: client.root.appendingPathComponent("Pass"), defaults: client.defaults,
                defaultsDomain: client.suiteName, deviceName: "Test device", syncsWorkspaceFiles: syncsWorkspaceFiles,
                syncsDecks: syncsDecks, adoptsEditableModules: true, openWritings: { [] }, settings: settings, patience: .immediate,
                log: log
            ).run()
        }
    }

    /// A client's run beside the copies, which writes them together and ends.
    private func merges(_ client: Client, in folder: Folder, at time: Int64, _ part: Part) async throws {
        await #expect(throws: Pass.PassError.mergingCopies(combined: true)) {
            try await run(client, in: folder, at: time, .client(part))
        }
    }

    /// A device syncing until nothing is left to do: the copies, and two whole
    /// passes, since what the first does wrong the second can send on.
    private func settle(_ client: Client, in folder: Folder, from time: Int64, macDefaults: Bool) async throws {
        if !macDefaults { try await merges(client, in: folder, at: time, Part()) }
        for turn in 1...2 {
            try await run(client, in: folder, at: time + Int64(turn) * 1_000, macDefaults ? .macDefaults : .client(Part()))
        }
        #expect(folder.staged.all.isEmpty)
    }

    private func saveDeck(_ id: String, in client: Client, at seconds: TimeInterval, title: String? = nil) throws {
        let url = try LampPresentationDeckStore(rootURL: client.library.rootURL).save(LampPresentationDeck(
            id: id, title: title ?? id, slides: [.init(layout: .title, blocks: [.init(kind: .title, text: id)])]
        ))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path)
    }

    /// Decks "a/b" and "a_b" are published under one name, and another Mac
    /// deleted "a_b". `fileToo` is whether its copy says so in the file list
    /// as well as in the record of deleted decks.
    @Test(arguments: [false, true])
    func aDeckWhoseNameADeletedDeckSharedIsKept(fileToo: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), mac = try world.client()
        try await run(mac, in: here, at: 1_000)
        let path = "Workspaces/Presentations/a_b.lampdeck"

        let theirs = try world.copy(of: here), saver = try world.client()
        try saveDeck("a/b", in: saver, at: 10)
        try await run(saver, in: theirs, at: 10_000)
        try #require(theirs.body(path) != nil)

        let others = try world.copy(of: here), deleter = try world.client()
        try saveDeck("a_b", in: deleter, at: 8)
        try await run(deleter, in: others, at: 9_000)
        try #require(others.body(path) != nil)
        #expect(try LampPresentationDeckStore(rootURL: deleter.library.rootURL)
            .deleteEverywhere(id: "a_b", at: Date(timeIntervalSince1970: 20)))
        try await run(deleter, in: others, at: 21_000)
        try #require(others.body(path) == nil)

        try here.keep(#require(theirs.body(Folder.bundlePath)))
        var deletion = try others.bundle()
        try #require(deletion.manifest.entry(at: path)?.isMember == false)
        if !fileToo { deletion.manifest = try here.bundle().manifest }
        try here.keep(deletion.encoded())
        try here.bring(path, from: theirs)
        try await settle(mac, in: here, from: 30_000, macDefaults: true)
        func otherDeckStands() throws {
            #expect(here.body(path) == theirs.body(path))
            #expect(try here.bundle().manifest.entry(at: path)?.isMember == true)
            let held = LampPresentationDeckStore(rootURL: mac.library.rootURL).deckFileURL(for: "a/b")
            #expect(LampPresentationDeckSync.statedID(at: held) == "a/b")
        }
        if fileToo {
            withKnownIssue("The file list can't say which of two decks sharing a file name a deletion was of, so a later deletion of one takes the other's file.") {
                try otherDeckStands()
            }
        } else {
            try otherDeckStands()
        }
    }

    /// The deck deleted in another copy, by the one in the file here.
    enum Deleted: CaseIterable, Sendable {
        case sharesTheName, looksTheSame, isTheDeck

        var deck: String { self == .sharesTheName ? "a/b" : self == .looksTheSame ? "Caf\u{e9}" : "a_b" }
        var deleted: String { self == .looksTheSame ? "Cafe\u{301}" : "a_b" }
    }

    /// This Mac had agreed on the deck with the folder and then lost its own
    /// file. Another copy's record deletes an ID given the same file name,
    /// and no copy's file list says so.
    @Test(arguments: Deleted.allCases)
    func aLostDecksFileGoesOnlyByItsOwnDeletion(_ what: Deleted) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), mac = try world.client(), saver = try world.client()
        let path = try LampSyncFolderLayout.deckPath(deckID: LampPresentationDeckStore.storageKey(for: what.deck))
        try saveDeck(what.deck, in: saver, at: 10)
        try await run(saver, in: here, at: 11_000)
        try await run(mac, in: here, at: 12_000)
        let file = try #require(here.body(path)), agreed = try #require(here.bundle().manifest.entry(at: path)?.revision)
        let held = LampPresentationDeckStore(rootURL: mac.library.rootURL).deckFileURL(for: what.deck)
        let records = LampSyncFileRecords.load(fromLibraryAt: mac.library.rootURL)
        try #require(records.record(path, in: mac.source)?.effectiveRevision == agreed)
        try FileManager.default.removeItem(at: held)

        var deletion = try here.bundle()
        deletion.deckDeletions = try LampPresentationDeckDeletionLedger(
            deletedAt: [what.deleted: Date(timeIntervalSince1970: 20)]
        ).encoded()
        try here.keep(deletion.encoded())
        try await settle(mac, in: here, from: 30_000, macDefaults: true)
        let isGone = what == .isTheDeck
        #expect(here.body(path) == (isGone ? nil : file))
        #expect(try here.bundle().manifest.entry(at: path)?.isMember == !isGone)
        #expect(LampExactID.same(LampPresentationDeckSync.statedID(at: held), isGone ? nil : what.deck))
    }

    private static let notes = "Notes/notes.lamp"

    /// Another device deleted one note and edited the next. `arrived` is
    /// whether iCloud has brought its notes file, and not only its bundle.
    @Test(arguments: [true, false], [false, true])
    func newerNotesAreNotReplacedByTheOlderOnesHere(macDefaults: Bool, arrived: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), other = try world.client(), device = try world.client()
        try await at(10_000) {
            try await other.library.setPersonalVerseNote(reference: 1_001_001, content: "Deleted")
            try await other.library.setPersonalVerseNote(reference: 1_001_002, content: "Older")
        }
        try await run(other, in: here, at: 11_000)
        for time in [12_000, 13_000] as [Int64] { try await run(device, in: here, at: time) }
        let theirs = try world.copy(of: here)
        try await at(20_000) {
            try await other.library.deleteVerseNote(id: LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: 1_001_001))
            try await other.library.setPersonalVerseNote(reference: 1_001_002, content: "Newer")
        }
        try await run(other, in: theirs, at: 21_000)
        let newer = try #require(theirs.bundle().manifest.entry(at: Self.notes)?.revision)
        try here.keep(#require(theirs.body(Folder.bundlePath)))
        let older = here.body(Self.notes)
        if arrived { try here.bring(Self.notes, from: theirs) }

        if !macDefaults { try await merges(device, in: here, at: 30_000, Part()) }
        for time in [31_000, 32_000] as [Int64] {
            let result = try await run(device, in: here, at: time, macDefaults ? .macDefaults : .client(Part()))
            #expect(result.outcome.failures.isEmpty && result.lateCopies == nil)
            // Something here to send: nothing is, until the file it goes over
            // is the one named.
            #expect(result.needsAnotherPass == !arrived)
            #expect(try here.bundle().manifest.entry(at: Self.notes)?.revision == newer)
            if !arrived { #expect(here.body(Self.notes) == older) }
        }
        #expect(here.staged.all.isEmpty)
        if !arrived {
            try here.bring(Self.notes, from: theirs)
            for time in [33_000, 34_000] as [Int64] {
                let result = try await run(device, in: here, at: time, macDefaults ? .macDefaults : .client(Part()))
                #expect(!result.needsAnotherPass && result.outcome.failures.isEmpty)
            }
        }
        #expect(try await device.library.verseNotes().map(\.content) == ["Newer"])
        #expect(here.body(Self.notes) == theirs.body(Self.notes))
        #expect(try here.bundle().manifest.entry(at: Self.notes)?.revision == newer)
    }

    /// Nothing is edited here, and iCloud gives the older files of those a new
    /// bundle names. A pass is owed for as long as it does, and none of them
    /// writes anything, here or in the folder, or refreshes a screen.
    @Test(arguments: [true, false], [false, true])
    func olderFilesAreReadAgainWithoutATrace(macDefaults: Bool, joining: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), other = try world.client(), device = try world.client()
        func pass(_ client: Client, in folder: Folder, at time: Int64) async throws -> Pass.Result {
            try await run(client, in: folder, at: time, macDefaults ? .macDefaults : .client(Part()), syncsDecks: macDefaults)
        }
        try await at(10_000) { try await other.library.setPersonalVerseNote(reference: 1_001_001, content: "Older") }
        try saveDeck("sunday", in: other, at: 10)
        _ = try await pass(other, in: here, at: 11_000)
        if !joining { for time in [12_000, 13_000] as [Int64] { _ = try await pass(device, in: here, at: time) } }
        let theirs = try world.copy(of: here)
        try await at(20_000) { try await other.library.setPersonalVerseNote(reference: 1_001_001, content: "Newer") }
        try saveDeck("sunday", in: other, at: 20, title: "Newer")
        _ = try await pass(other, in: theirs, at: 21_000)
        try here.bring(Folder.bundlePath, from: theirs)

        let deck = "Workspaces/Presentations/sunday.lampdeck"
        let late = [Self.notes] + (macDefaults ? [deck] : []), root = device.library.rootURL
        let deckURL = LampPresentationDeckStore(rootURL: root).decksDirectoryURL.appendingPathComponent("sunday.lampdeck")
        func state() async throws -> [String] {
            let note = try #require(try await device.library.verseNotes().first)
            let dated = try? FileManager.default.attributesOfItem(atPath: deckURL.path)[.modificationDate] as? Date
            return try [
                String(describing: note), String(describing: dated), revision(of: #require(here.body(Folder.bundlePath))),
                String(describing: #require(try LampSyncFileRecords.readIfPresent(fromLibraryAt: root)).sources[device.source]?.files
                    .sorted { $0.key < $1.key }),
            ]
        }
        // One that joins takes them in, and at its next pass has agreed on them.
        if joining { for time in [29_000, 30_000] as [Int64] { _ = try await pass(device, in: here, at: time) } }
        let before = try await state()
        for time in [31_000, 32_000, 90_000_000] as [Int64] {
            let result = try await pass(device, in: here, at: time), outcome = result.outcome
            #expect(result.needsAnotherPass && outcome.otherThanNamed.sorted() == late)
            #expect(result.broughtDown + outcome.deletedLocally + outcome.changedDuringPass + outcome.uploaded == [])
            #expect(outcome.failures.isEmpty && result.lateCopies == nil)
            for (now, then) in zip(try await state(), before) { #expect(now == then) }
        }

        for path in late { try here.bring(path, from: theirs) }
        let result = try await pass(device, in: here, at: 90_001_000)
        #expect(!result.needsAnotherPass && result.broughtDown.sorted() == late)
        #expect(try await device.library.verseNotes().map(\.content) == ["Newer"])
    }

    /// Both devices edited, and only the other's bundle has come. What was
    /// written here is kept and sent once the file comes, and the person is
    /// told only of a wait that has lasted.
    @Test(arguments: [true, false])
    func editsHereWaitForTheOtherDevicesNotes(joining: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), other = try world.client(), device = try world.client()
        try await at(10_000) { try await other.library.setPersonalVerseNote(reference: 1_001_001, content: "Agreed") }
        if !joining {
            try await run(other, in: here, at: 11_000)
            for time in [12_000, 13_000] as [Int64] { try await run(device, in: here, at: time) }
        }
        let theirs = try world.copy(of: here)
        try await at(20_000) { try await other.library.setPersonalVerseNote(reference: 1_001_002, content: "Theirs") }
        try await run(other, in: theirs, at: 21_000)
        let newer = try #require(theirs.bundle().manifest.entry(at: Self.notes)?.revision)
        try await at(22_000) { try await device.library.setPersonalVerseNote(reference: 1_001_003, content: "Mine") }
        for path in [Folder.bundlePath, "Writing/writing.lamp"] { try here.bring(path, from: theirs) }
        let older = here.body(Self.notes), hour: Int64 = 3_600_000
        for (time, isSaid) in [(30_000, false), (40_000, false), (30_000 + hour - 1, false), (30_000 + hour, true)] as [(Int64, Bool)] {
            let result = try await run(device, in: here, at: time)
            #expect(result.needsAnotherPass && result.outcome.failures.isEmpty)
            #expect(result.lateCopies == (isSaid ? "A newer copy of your notes is still coming from another device. "
                + "Your changes here are kept, and will be sent once it arrives. Opening Lamp on the other device can help." : nil))
            #expect(here.body(Self.notes) == older)
            #expect(try here.bundle().manifest.entry(at: Self.notes)?.revision == newer)
            #expect(try await device.library.verseNotes().map(\.content).contains("Mine"))
        }
        try here.bring(Self.notes, from: theirs)
        for time in [1, 2] as [Int64] {
            let result = try await run(device, in: here, at: 40_000 + hour + time)
            #expect(!result.needsAnotherPass && result.lateCopies == nil && result.outcome.failures.isEmpty)
        }
        try await run(other, in: here, at: 50_000 + hour)
        for client in [device, other] {
            #expect(try await Set(client.library.verseNotes().map(\.content)) == ["Agreed", "Theirs", "Mine"])
        }
    }

    /// The same of a document beside a writing.
    @Test func aDocumentHereWaitsForTheOtherDevices() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), other = try world.client(), device = try world.client()
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        func write(_ text: String, over old: String?, in client: Client, at time: Int64) async throws {
            try await at(time) {
                try #require(try LampWritingDocumentStore(rootURL: client.documentsRoot).write(
                    Data(text.utf8), writingID: "w", name: "outline.md", replacing: old.map { Data($0.utf8) }
                ))
            }
        }
        let agreed = "One\n\nTwo\n\nThree\n", hers = "One, hers\n\nTwo\n\nThree\n", mine = "One\n\nTwo\n\nThree, mine\n"
        try await at(10_000) {
            try await other.library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dawn", content: "Dawn"
            ))
        }
        try await write(agreed, over: nil, in: other, at: 10_000)
        try await run(other, in: here, at: 11_000)
        for time in [12_000, 13_000] as [Int64] { try await run(device, in: here, at: time) }
        let theirs = try world.copy(of: here)
        try await write(hers, over: agreed, in: other, at: 20_000)
        try await run(other, in: theirs, at: 21_000)
        let newer = try #require(theirs.bundle().manifest.entry(at: path)?.revision)
        try await write(mine, over: agreed, in: device, at: 22_000)
        try here.bring(Folder.bundlePath, from: theirs)
        for time in [30_000, 40_000] as [Int64] {
            let result = try await run(device, in: here, at: time)
            #expect(result.needsAnotherPass && result.outcome.failures.isEmpty)
            #expect(here.body(path) == Data(agreed.utf8))
            #expect(try here.bundle().manifest.entry(at: path)?.revision == newer)
        }
        let documents = LampWritingDocumentStore(rootURL: device.documentsRoot)
        #expect(try documents.documents(writingID: "w").map(\.data) == [Data(mine.utf8)])

        try here.bring(path, from: theirs)
        for time in [50_000, 51_000] as [Int64] { try await run(device, in: here, at: time) }
        let held = try documents.documents(writingID: "w").map { String(decoding: $0.data, as: UTF8.self) }.joined()
        #expect(held.contains("One, hers") && held.contains("Three, mine"))
        #expect(try here.bundle().manifest.entry(at: path)?.revision == here.body(path).map(revision))
    }

    /// An older copy of a writing's marks is merged at every retry while the
    /// one named is late. Dated anew each time, the marks here would look like
    /// work, and start a pass at every poll.
    @Test func marksThatWaitDontLookLikeNewWork() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), other = try world.client(), device = try world.client()
        let path = try LampSyncFolderLayout.writingReviewPath(writingID: "w")
        let marks = (0..<4).map { LampWritingReview.Mark(
            pieces: [.init(text: "word\($0)", before: "", after: "", hint: $0)], markedAt: Date(timeIntervalSince1970: 1), turnID: nil
        ) }
        func store(_ client: Client) -> LampWritingReviewStore { LampWritingReviewStore(rootURL: client.library.rootURL) }
        func save(_ which: [Int], in client: Client) throws {
            try store(client).save(LampWritingReview(writingID: "w", marks: which.map { marks[$0] }))
        }
        try await at(10_000) {
            try await other.library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dawn", content: "Dawn"
            ))
        }
        try save([0], in: other)
        try await run(other, in: here, at: 11_000)
        for time in [12_000, 13_000] as [Int64] { try await run(device, in: here, at: time) }
        try #require(try store(device).review(writingID: "w").marks.count == 1)

        let theirs = try world.copy(of: here)
        try save([0, 1], in: other)
        try await run(other, in: theirs, at: 21_000)
        try here.bring(path, from: theirs)
        try save([0, 1, 2], in: other)
        try await run(other, in: theirs, at: 22_000)
        try here.bring(Folder.bundlePath, from: theirs)
        try save([0, 3], in: device)
        try await run(device, in: here, at: 30_000)
        #expect(try Set(store(device).review(writingID: "w").marks.map(\.id)) == Set([0, 1, 3].map { marks[$0].id }))

        let file = try store(device).url(writingID: "w")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: file.path)
        let work = LampSyncLocalWork.marks(inLibraryAt: device.library.rootURL)
        for time in [31_000, 32_000] as [Int64] {
            let result = try await run(device, in: here, at: time)
            #expect(result.needsAnotherPass && result.outcome.awaitingNamedCopy == [path: 30_000])
            #expect(LampSyncLocalWork.marks(inLibraryAt: device.library.rootURL) == work)
        }

        try here.bring(path, from: theirs)
        let result = try await run(device, in: here, at: 40_000)
        #expect(!result.needsAnotherPass && result.outcome.uploaded.contains(path))
        #expect(try LampWritingReview.decoded(from: #require(here.body(path))).marks.count == 4)
    }

    /// With one of each thing a person makes here, nothing is left over at the
    /// end of a pass. Work that never goes would be tried for ever.
    @Test(arguments: [true, false]) func aSettledLibraryOwesNoPass(macDefaults: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), one = try world.client(), two = try world.client()
        let workspace = LampWritingWorkspace.url(libraryRootURL: one.library.rootURL, writingID: "w")
        func pass(_ client: Client, at time: Int64) async throws -> Pass.Result {
            try await run(client, in: here, at: time, macDefaults ? .macDefaults : .client(Part()),
                          syncsDecks: macDefaults, syncsWorkspaceFiles: macDefaults)
        }
        try await at(10_000) {
            try await one.library.setPersonalVerseNote(reference: 1_001_001, content: "Light")
            try await one.library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dawn", content: "Dawn breaks"
            ))
            for name in ["Notes.txt", "Maps.txt"] {
                try await LampRescuedWorkspaceTests.attach(
                    "The words of \(name)", as: name, to: workspace,
                    library: one.library.rootURL, scratch: one.root.appendingPathComponent("scratch"))
            }
        }
        try saveDeck("sunday", in: one, at: 10)
        try LampWritingReviewStore(rootURL: one.library.rootURL).save(LampWritingReview(writingID: "w", marks: [.init(
            pieces: [.init(text: "Dawn", before: "", after: "", hint: 0)], markedAt: Date(timeIntervalSince1970: 1), turnID: nil
        )]))
        for time in 1...2 as ClosedRange<Int64> {
            for client in [one, two] { _ = try await pass(client, at: 20_000 * time) }
        }
        let members = try here.bundle().manifest.members.compactMap { LampSyncFolderLayout.kind(of: $0.path) }
        for kind in [.writingReview, .module(.notes), .module(.devotionals)] + (macDefaults ? [.deck, .workspaceFile] : [])
            as [LampSyncFileKind] {
            try #require(members.contains(kind), "\(kind)")
        }
        #expect(try await two.library.verseNotes().map(\.content) == ["Light"])
        // A day later as well, when what the first ones put off has ended.
        for time in [50_000, 60_000, 90_000_000, 180_000_000] as [Int64] {
            for client in [one, two] {
                let result = try await pass(client, at: time), outcome = result.outcome
                #expect(!result.needsAnotherPass, "\(time)")
                #expect(outcome.uploaded + outcome.installed + outcome.reconciled == [], "\(time)")
                #expect(outcome.failures + outcome.deferred + outcome.changedDuringPass + outcome.otherThanNamed == [], "\(time)")
            }
        }
    }

    /// What the person is told of several.
    @Test func theNoticeNamesAFewOfThem() {
        #expect(LampSyncLateCopies.notice([]) == nil)
        #expect(LampSyncLateCopies.late(["a": 0, "b": 1, "c": 9_000_000], now: 3_600_000) == ["a"])
        let review = "a writing’s review marks"
        #expect(LampSyncLateCopies.notice([
            "Writing/writing.lamp", "Highlights/x.lamp", "Highlights/y.lamp", "Workspaces/Presentations/sunday.lampdeck",
        ], names: ["Workspaces/Presentations/sunday.lampdeck": "Sunday"])
            == "Newer copies of your writing, your highlights, and “Sunday” are still coming from another device. "
            + "Your changes here are kept, and will be sent once they arrive. Opening Lamp on the other device can help.")
        #expect(LampSyncLateCopies.notice([
            "Notes/notes.lamp", "Notes/study.lamp", "Writing/writing.lamp", "Books/b.lamp", "Books/c.lamp",
        ])?.hasPrefix("Newer copies of your notes, “study”, your writing, and 2 more are still") == true)
        #expect((try? LampSyncFolderLayout.writingReviewPath(writingID: "w", document: nil)).flatMap { LampSyncLateCopies.notice([$0]) }?
            .hasPrefix("A newer copy of \(review) is") == true)
    }

    private func holdsStudy(_ client: Client) async throws -> Bool {
        try await client.library.editableModules().contains { $0.id == "study" }
    }

    /// The device that deleted it took its file away too. `gone` is whether
    /// iCloud has carried that here.
    @Test(arguments: [true, false], [false, true])
    func aModuleDeletedElsewhereDoesNotComeBack(macDefaults: Bool, gone: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), other = try world.client(), device = try world.client()
        let path = SyncModuleFixture.study.path
        try await at(10_000) {
            try await other.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 10_000)
            try await other.library.setPersonalVerseNote(reference: 1_001_001, moduleID: "study", content: "Theirs")
        }
        try await run(other, in: here, at: 11_000)
        for time in [12_000, 13_000] as [Int64] { try await run(device, in: here, at: time) }
        try #require(try await holdsStudy(device))
        let theirs = try world.copy(of: here)
        _ = try await at(20_000) { try await other.library.deleteEditableModule(id: "study") }
        try await run(other, in: theirs, at: 21_000)
        try #require(theirs.body(path) == nil)
        try here.keep(#require(theirs.body(Folder.bundlePath)))
        if gone { try here.bring(path, from: theirs) }

        let agreed = try await LampSyncSettingsStore.read(from: here.store)?.revision
        #expect(try await LampSyncSettingsStore.hasChanged(since: agreed, in: here.store))
        if !macDefaults {
            // The poll asks for the run that takes the module away.
            try await merges(device, in: here, at: 29_000, Part())
            #expect(try await holdsStudy(device))
            #expect(try await LampSyncSettingsStore.hasChanged(since: agreed, in: here.store))
        }
        for time in [30_000, 31_000] as [Int64] {
            try await run(device, in: here, at: time, macDefaults ? .macDefaults : .client(Part()))
            #expect(try await !holdsStudy(device))
        }
        #expect(here.staged.all.isEmpty)
        #expect(here.body(path) == nil)
        #expect(try here.bundle().manifest.entry(at: path)?.isMember == false)
        #expect(try await !holdsStudy(device))
        #expect(try await device.library.verseNotes(moduleID: "study").isEmpty)
    }

    /// One copy deletes the set's file, and another puts the same bytes back
    /// later. `ledgerToo` is whether the personal ledgers say so as well as
    /// the file lists.
    @Test(arguments: [true, false], [false, true])
    func aHighlightSetPutBackElsewhereIsKept(macDefaults: Bool, ledgerToo: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), other = try world.client(), device = try world.client()
        try await at(10_000) {
            _ = try await other.library.saveHighlightSet(LampHighlightSet(id: "set-1", name: "Psalms", translationID: "KJVs"))
            try await other.library.saveVerseHighlight(
                translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 7, setID: "set-1"
            )
        }
        try await run(other, in: here, at: 11_000)
        for time in [12_000, 13_000] as [Int64] { try await run(device, in: here, at: time) }
        try #require(try await device.library.highlightSets().map(\.id) == ["set-1"])
        let base = try here.bundle()
        let path = try #require(base.manifest.members.first { $0.kind == .module(.highlights) }?.path)
        let file = try #require(here.body(path)), revision = try #require(base.manifest.entry(at: path)?.revision)
        let theirs = try world.copy(of: here)
        _ = try await at(20_000) { try await other.library.deleteHighlightSet(id: "set-1") }
        try await run(other, in: theirs, at: 21_000)
        let deleted = try theirs.bundle()
        try #require(deleted.manifest.entry(at: path)?.isMember == false)

        var current = base, putBack = base
        current.manifest = deleted.manifest
        if ledgerToo {
            current.personalDeletions = deleted.personalDeletions
            var ledger = try #require(LampSyncBundleLedgers.personalDeletions(in: deleted))
            for kind in LampPersonalItemKind.allCases {
                for (key, entry) in ledger.entries(of: kind) where entry.deletedAt != nil { ledger.recordPresence(kind, key, at: 25_000) }
            }
            putBack.personalDeletions = try ledger.encoded()
        }
        putBack.manifest = try base.manifest.recordingWrite(path, revision: revision, replacing: nil, at: 25_000)
        try here.keep(putBack.encoded())
        try current.encoded().write(to: here.url(Folder.bundlePath))

        try await settle(device, in: here, from: 30_000, macDefaults: macDefaults)
        #expect(try await device.library.highlightSets().map(\.id) == ["set-1"])
        #expect(try await device.library.verseHighlights(translationID: "KJVs", reference: 19_001_001).count == 1)
        #expect(here.body(path) == file)
        let after = try here.bundle()
        #expect(after.manifest.entry(at: path)?.isMember == true)
        let now = try #require(LampSyncBundleLedgers.personalDeletions(in: after))
        for kind in LampPersonalItemKind.allCases {
            #expect(now.entries(of: kind).filter { ($0.value.deletedAt ?? 0) >= 25_000 }.isEmpty)
        }
    }

    enum Ledger: CaseIterable, Sendable { case personal, decks, plans, reading }
    /// Which copy can't be read, and whether the current one has any.
    enum Unread: CaseIterable, Sendable { case current, other, otherAlone }

    private func put(_ ledger: Ledger, _ data: Data?, in bundle: inout LampSyncSettingsBundle) {
        switch ledger {
        case .personal: bundle.personalDeletions = data
        case .decks: bundle.deckDeletions = data
        case .plans: bundle.planProgress = data
        case .reading: bundle.bookReading = data
        }
    }

    private func readable(_ ledger: Ledger) throws -> Data {
        switch ledger {
        case .personal: try LampPersonalDeletionLedger().encoded()
        case .decks: try LampPresentationDeckDeletionLedger(deletedAt: ["sunday": Date(timeIntervalSince1970: 1)]).encoded()
        case .plans: try LampSyncPlanProgress().encoded()
        case .reading: try LampSyncBookReading().encoded()
        }
    }

    /// Nothing is written, resolved, applied or handed to a part.
    private func stops(
        _ client: Client, in folder: Folder, syncsDecks: Bool = true, macDefaults: Bool, with error: some Error & Equatable
    ) async throws {
        let bundle = folder.body(Folder.bundlePath), copies = folder.staged.all
        let bodies = try copies.map { try Data(contentsOf: $0) }
        let defaults = client.defaults.persistentDomain(forName: client.suiteName).map { $0 as NSDictionary }
        let ledger = try await client.library.personalDeletionLedger()
        let part = Part()
        await #expect(throws: error) {
            try await run(client, in: folder, at: 50_000, macDefaults ? .macDefaults : .client(part), syncsDecks: syncsDecks)
        }
        #expect(part.received.isEmpty && part.commits.isEmpty)
        #expect(folder.body(Folder.bundlePath) == bundle)
        #expect(folder.staged.all == copies)
        #expect(try copies.map { try Data(contentsOf: $0) } == bodies)
        #expect(client.defaults.persistentDomain(forName: client.suiteName).map { $0 as NSDictionary } == defaults)
        #expect(try await client.library.personalDeletionLedger() == ledger)
    }

    /// A revision the store gives a copy, from its bytes.
    private func revision(of data: Data) -> String {
        LampSyncDirectoryStore.revision(forDigest: LampSyncContentRevision.digest(for: data))
    }

    /// Taking the readable one would bring back what the other says was
    /// deleted, and a client writes its own over one it can't read, so a copy
    /// with the only one stops the run too.
    @Test(arguments: [true, false], Ledger.allCases)
    func aLedgerOneCopyCannotReadStopsTheRun(macDefaults: Bool, ledger: Ledger) async throws {
        for (unread, syncsDecks) in Unread.allCases.flatMap({ [($0, true), ($0, false)] }) {
            let world = try World()
            defer { world.remove() }
            let here = try world.folder(), device = try world.client()
            try await run(device, in: here, at: 1_000)
            var current = try here.bundle(), copy = current
            let damaged = Data("from a newer Lamp".utf8)
            put(ledger, try [.current: damaged, .other: readable(ledger)][unread], in: &current)
            put(ledger, unread == .current ? try readable(ledger) : damaged, in: &copy)
            try current.encoded().write(to: here.url(Folder.bundlePath))
            try here.keep(copy.encoded())
            try await stops(
                device, in: here, syncsDecks: syncsDecks, macDefaults: macDefaults,
                with: LampSyncSettingsStore.StoreError.unreadableVersion(
                    revision(of: (unread == .current ? current : copy).encoded())
                )
            )
        }
    }

    /// The same bytes in both leave nothing to lose.
    @Test(arguments: [true, false], Ledger.allCases)
    func aLedgerBothCopiesHoldAlikeIsKept(syncsDecks: Bool, ledger: Ledger) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), device = try world.client()
        try await run(device, in: here, at: 1_000)
        var current = try here.bundle()
        let damaged = Data("from a newer Lamp".utf8)
        put(ledger, damaged, in: &current)
        var copy = current
        copy.preferences = .init(fields: [Self.font: .init(value: .number(24), modifiedAt: 20_000)])
        try current.encoded().write(to: here.url(Folder.bundlePath))
        try here.keep(copy.encoded())
        await #expect(throws: Pass.PassError.mergingCopies(combined: true)) {
            try await run(device, in: here, at: 50_000, .client(Part()), syncsDecks: syncsDecks)
        }
        #expect(here.staged.all.isEmpty)
        let now = try here.bundle()
        let held = switch ledger {
        case .personal: now.personalDeletions
        case .decks: now.deckDeletions
        case .plans: now.planProgress
        case .reading: now.bookReading
        }
        #expect(held == damaged)
    }

    private static let composed = "Caf\u{e9}", decomposed = "Cafe\u{301}"

    /// What the two spellings name, each in a copy that is right alone.
    enum Spelled: CaseIterable, Sendable {
        case book, unsafePath, note, deck, plan, planReading, readingPlace, bookmark, bookmarkedSection
    }

    /// The current copy holds the item under one spelling, and the other copy
    /// deletes, later, the item under the other.
    private func spell(
        _ what: Spelled, _ name: String, deletedAt deleted: Int64?, in bundle: inout LampSyncSettingsBundle
    ) throws {
        switch what {
        case .book:
            let path = "Books/\(name).lamp"
            bundle.manifest = try bundle.manifest.recordingWrite(
                path, revision: revision(of: Data(name.utf8)), replacing: nil, at: deleted == nil ? 10_000 : 5_000
            )
            if let deleted {
                bundle.manifest = try bundle.manifest.removing(path, at: deleted, revision: revision(of: Data(name.utf8)))
            }
        case .unsafePath:
            var entry = LampSyncLibraryManifest.Entry(path: "BookMedia/\(name)/../\u{301}photo.jpg")
            (entry.presentSince, entry.deletedAt) = (5_000, deleted)
            let old = try JSONDecoder().decode(
                LampSyncLibraryManifest.self, from: JSONEncoder().encode(["entries": [entry]])
            )
            bundle.manifest = bundle.manifest.merged(with: old)
        case .note:
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(presentSince: 5_000, deletedAt: deleted), kind: .note, key: name)
            bundle.personalDeletions = try ledger.encoded()
        case .deck:
            bundle.deckDeletions = try LampPresentationDeckDeletionLedger(
                deletedAt: [name: Date(timeIntervalSince1970: deleted == nil ? 5 : 20)]
            ).encoded()
        case .plan, .planReading:
            var progress = LampSyncPlanProgress()
            let id = what == .plan ? name : "\(name)_1_0_2026"
            switch (what, deleted) {
            case (.plan, nil): progress.recordSelection(id, at: 5_000)
            case (.plan, let deleted?): progress.recordDeselection(id, at: deleted)
            case (_, nil): progress.recordCompletion(id, at: 5_000)
            case (_, let deleted?): progress.recordUncompletion(id, at: deleted)
            }
            bundle.planProgress = try progress.encoded()
        case .readingPlace, .bookmark, .bookmarkedSection:
            var reading = LampSyncBookReading()
            if what == .readingPlace {
                reading.record(.init(sectionID: "one", blockIndex: 0, at: deleted ?? 5_000), for: name)
            } else {
                let book = what == .bookmark ? name : "book", section = what == .bookmark ? "one" : name
                if let deleted {
                    reading.recordUnbookmark(section, in: book, at: deleted)
                } else {
                    reading.recordBookmark(section, in: book, at: 5_000)
                }
            }
            bundle.bookReading = try reading.encoded()
        }
    }

    /// Two spellings that look alike are one key to a dictionary and two
    /// items to Lamp. Joined, the book deleted under one would take the file
    /// of the book saved under the other.
    @Test(arguments: [true, false], Spelled.allCases)
    func namesSpelledTwoWaysAreNotJoined(macDefaults: Bool, what: Spelled) async throws {
        for syncsDecks in what == .deck ? [true, false] : [true] {
            let world = try World()
            defer { world.remove() }
            let here = try world.folder(), device = try world.client()
            try await run(device, in: here, at: 1_000)
            var current = try here.bundle(), copy = current
            try spell(what, Self.composed, deletedAt: nil, in: &current)
            try spell(what, Self.decomposed, deletedAt: 20_000, in: &copy)
            let book = "Books/\(Self.composed).lamp", body = Data(Self.composed.utf8)
            if what == .book {
                try FileManager.default.createDirectory(at: here.url("Books"), withIntermediateDirectories: true)
                try body.write(to: here.url(book))
            }
            try current.encoded().write(to: here.url(Folder.bundlePath))
            try here.keep(copy.encoded())
            try await stops(
                device, in: here, syncsDecks: syncsDecks, macDefaults: macDefaults,
                with: Pass.PassError.copiesSpellANameTwoWays
            )
            if what == .book {
                _ = try? await run(device, in: here, at: 60_000, macDefaults ? .macDefaults : .client(Part()))
                #expect(here.body(book) == body)
            }
        }
    }

    typealias Entry = LampSyncLibraryManifest.Entry

    private func add(_ entry: Entry, to bundle: inout LampSyncSettingsBundle) throws {
        bundle.manifest = try bundle.manifest.merged(with: JSONDecoder().decode(
            LampSyncLibraryManifest.self, from: JSONEncoder().encode(["entries": [entry]])
        ))
    }

    private func entries(_ bundle: LampSyncSettingsBundle, like path: String) throws -> [Entry] {
        struct Listed: Decodable { var entries: [Entry] }
        return try JSONDecoder().decode(Listed.self, from: JSONEncoder().encode(bundle.manifest))
            .entries.filter { $0.path == path }
    }

    /// One deletion, in the two spellings. A path that isn't safe to walk is
    /// kept apart from the others.
    private func deletion(_ name: String, safe: Bool) -> Entry {
        var entry = Entry(path: safe ? "Books/\(name).lamp" : "BookMedia/\(name)/../\u{301}photo.jpg")
        (entry.presentSince, entry.revision) = (5_000, "\"1\"")
        (entry.deletedAt, entry.deletedRevision) = (20_000, "\"2\"")
        return entry
    }

    /// Joined, it is the current copy's entry, so nothing is lost by it.
    @Test(arguments: [true, false], [true, false])
    func oneDeletionSpelledTwoWaysIsMerged(macDefaults: Bool, safe: Bool) async throws {
        for names in [[Self.composed, Self.decomposed], [Self.decomposed, Self.composed]] {
            let world = try World()
            defer { world.remove() }
            let here = try world.folder(), device = try world.client()
            try await run(device, in: here, at: 1_000)
            var current = try here.bundle(), copy = current
            let kept = deletion(names[0], safe: safe)
            try add(kept, to: &current)
            try add(deletion(names[1], safe: safe), to: &copy)
            copy.preferences = .init(fields: [Self.font: .init(value: .number(24), modifiedAt: 20_000)])
            try current.encoded().write(to: here.url(Folder.bundlePath))
            try here.keep(copy.encoded())
            if !macDefaults {
                try await merges(device, in: here, at: 50_000, Part())
                #expect(here.staged.all.isEmpty)
            }
            for time in [60_000, 70_000] as [Int64] {
                try await run(device, in: here, at: time, macDefaults ? .macDefaults : .client(Part()))
                #expect(here.staged.all.isEmpty)
                let merged = try entries(here.bundle(), like: kept.path)
                #expect(merged == [kept])
                #expect(merged.allSatisfy { LampExactID.same($0.path, kept.path) })
                // A client joins the preferences in its own part.
                if macDefaults { #expect(try here.bundle().preferences.fields[Self.font]?.value == .number(24)) }
            }
        }
    }

    /// What keeps two entries from being the same deletion.
    enum Apart: CaseIterable, Sendable {
        case presentSince, revision, deletedAt, deletedRevision, oneIsAMember, bothAreMembers
    }

    @Test(arguments: [true, false], Apart.allCases)
    func anythingButOneDeletionSpelledTwoWaysStops(macDefaults: Bool, apart: Apart) async throws {
        for safe in [true, false] {
            let world = try World()
            defer { world.remove() }
            let here = try world.folder(), device = try world.client()
            try await run(device, in: here, at: 1_000)
            var ours = deletion(Self.composed, safe: safe), theirs = deletion(Self.decomposed, safe: safe)
            switch apart {
            case .presentSince: theirs.presentSince = 5_001
            case .revision: theirs.revision = "\"3\""
            case .deletedAt: theirs.deletedAt = 20_001
            case .deletedRevision: theirs.deletedRevision = nil
            case .oneIsAMember: (theirs.deletedAt, theirs.deletedRevision) = (nil, nil)
            case .bothAreMembers:
                (theirs.deletedAt, theirs.deletedRevision) = (nil, nil)
                (ours.deletedAt, ours.deletedRevision) = (nil, nil)
            }
            var current = try here.bundle(), copy = current
            try add(ours, to: &current)
            try add(theirs, to: &copy)
            try current.encoded().write(to: here.url(Folder.bundlePath))
            try here.keep(copy.encoded())
            try await stops(device, in: here, macDefaults: macDefaults, with: Pass.PassError.copiesSpellANameTwoWays)
        }
    }

    /// A ledger's two IDs are two items, so dropping one spelling would
    /// drop the other item's deletion.
    @Test(arguments: [true, false], Spelled.allCases.filter { ![.book, .unsafePath].contains($0) })
    func oneDeletionOfALedgersNameSpelledTwoWaysStops(macDefaults: Bool, what: Spelled) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), device = try world.client()
        try await run(device, in: here, at: 1_000)
        var current = try here.bundle(), copy = current
        try spell(what, Self.composed, deletedAt: 20_000, in: &current)
        try spell(what, Self.decomposed, deletedAt: 20_000, in: &copy)
        try current.encoded().write(to: here.url(Folder.bundlePath))
        try here.keep(copy.encoded())
        try await stops(device, in: here, macDefaults: macDefaults, with: Pass.PassError.copiesSpellANameTwoWays)
    }

    /// With decks off the copies' deleted decks wait outside the bundle, and
    /// two copies can spell one between them.
    @Test func deletedDecksTwoCopiesSpellTwoWaysAreNotJoinedWithDecksOff() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), device = try world.client()
        try await run(device, in: here, at: 1_000, syncsDecks: false)
        for name in [Self.composed, Self.decomposed] {
            var copy = try here.bundle()
            try spell(.deck, name, deletedAt: 20_000, in: &copy)
            try here.keep(copy.encoded())
        }
        try await stops(
            device, in: here, syncsDecks: false, macDefaults: true, with: Pass.PassError.copiesSpellANameTwoWays
        )
    }

    /// Another device discards the copy with the deletion, once this one has
    /// read it for the last time and before its write has its turn. What the
    /// copy said was deleted goes nowhere.
    @Test(arguments: [true, false])
    func aCopyDiscardedAsItsWriteBeginsDeletesNothing(macDefaults: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        var here = try world.folder()
        let device = try world.client()
        try await at(10_000) { try await device.library.setPersonalVerseNote(reference: 1_001_001, content: "Kept") }
        for time in [11_000, 12_000] as [Int64] { try await run(device, in: here, at: time) }
        var copy = try here.bundle()
        var ledger = try #require(LampSyncBundleLedgers.personalDeletions(in: copy))
        let note = LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: 1_001_001)
        try #require(ledger.entry(.note, note) != nil)
        ledger.recordDeletion(.note, note, at: 20_000)
        copy.personalDeletions = try ledger.encoded()
        try here.keep(copy.encoded())
        let before = here.body(Folder.bundlePath), staged = here.staged
        here.atItsTurn = { staged.withdraw() }

        let part = Part()
        if macDefaults {
            let saidCombined = LockedValue(false)
            try await run(device, in: here, at: 30_000) { _, message, _ in
                if message.hasPrefix("Combined the copies") { saidCombined.withLock { $0 = true } }
            }
            #expect(!saidCombined.withLock { $0 })
        } else {
            await #expect(throws: Pass.PassError.mergingCopies(combined: false)) {
                try await run(device, in: here, at: 30_000, .client(part))
            }
            #expect(part.received.count == 1 && part.commits.isEmpty)
            #expect(here.body(Folder.bundlePath) == before)
            try await run(device, in: here, at: 31_000, .client(Part()))
        }
        #expect(try await device.library.verseNotes().map(\.content) == ["Kept"])
        let now = try #require(LampSyncBundleLedgers.personalDeletions(in: here.bundle()))
        #expect(now.entry(.note, note)?.deletedAt == nil)
    }

    private static let font = "reader.fontSize"

    /// The Mac leaves copies it can't combine for a phone, and syncs once one
    /// has. Its defaults stay as they were until then.
    @Test(arguments: [nil, "this phone"])
    func aMacLeavesAPhonesSettingsForThePhone(current settings: String?) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), mac = try world.client(), phone = try world.client()
        mac.defaults.set(18.0, forKey: Self.font)
        try await run(mac, in: here, at: 1_000)
        var current = try here.bundle()
        current.userSettings = settings.map { Data($0.utf8) }
        current.preferences = .init(fields: [Self.font: .init(value: .number(24), modifiedAt: 20_000)])
        var copy = current
        copy.userSettings = Data("another phone".utf8)
        try current.encoded().write(to: here.url(Folder.bundlePath))
        try here.keep(copy.encoded())

        for _ in 0..<2 { try await stops(mac, in: here, macDefaults: true, with: Pass.PassError.copiesNeedThePhone) }
        #expect(mac.defaults.double(forKey: Self.font) == 18)

        let part = Part()
        try await merges(phone, in: here, at: 60_000, part)
        #expect(part.received.map { $0.versions.map(\.bundle.userSettings) } == [[copy.userSettings]])
        #expect(here.staged.all.isEmpty)
        try await run(mac, in: here, at: 70_000)
        #expect(mac.defaults.double(forKey: Self.font) == 24)
    }

    /// The same settings in both, or none in the copy, are nothing to lose.
    @Test(arguments: [nil, "this phone"])
    func aMacCombinesCopiesWhosePhoneSettingsAgree(copied: String?) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.folder(), mac = try world.client()
        try await run(mac, in: here, at: 1_000)
        var current = try here.bundle()
        current.userSettings = Data("this phone".utf8)
        var copy = current
        copy.userSettings = copied.map { Data($0.utf8) }
        copy.preferences = .init(fields: [Self.font: .init(value: .number(24), modifiedAt: 20_000)])
        try current.encoded().write(to: here.url(Folder.bundlePath))
        try here.keep(copy.encoded())
        try await run(mac, in: here, at: 30_000)
        #expect(here.staged.all.isEmpty)
        #expect(try here.bundle().userSettings == current.userSettings)
        #expect(mac.defaults.double(forKey: Self.font) == 24)
    }

    @Test func whatThePersonIsToldNamesTheSyncFileAndItsCopies() {
        #expect(Pass.PassError.mergingCopies(combined: true).errorDescription
            == "iCloud kept more than one copy of Lamp's sync file. Lamp has combined them and will sync again.")
        #expect(Pass.PassError.mergingCopies(combined: false).errorDescription
            == "iCloud kept more than one copy of Lamp's sync file. Lamp will combine them at the next sync.")
        #expect(Pass.PassError.copiesNeedThePhone.errorDescription
            == "iCloud kept more than one copy of Lamp's sync file, and one has settings from your iPhone or iPad. Open Lamp there to combine them.")
        #expect(Pass.PassError.copiesSpellANameTwoWays.errorDescription
            == "iCloud kept more than one copy of Lamp's sync file, and they write one name in two ways that look the same. Lamp can't tell which item was deleted, so it left the copies as they are.")
    }
}
