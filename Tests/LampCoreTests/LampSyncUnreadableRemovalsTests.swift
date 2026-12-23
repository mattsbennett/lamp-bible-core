import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

/// The queue of removals is the only record that a module, a source or a
/// document was removed here. Taken for empty when it can't be read, the
/// next writer saves its own entry over the rest and a pass fetches back
/// everything that was waiting to go.
@MainActor
struct LampSyncUnreadableRemovalsTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore
    private let book = "Books/study.lamp"
    private let notes = "Notes/notes.lamp"
    private let deletion: Int64 = 4_000_000_000_000

    /// What can stand between Lamp and a queue that is there.
    enum Obstacle: String, CaseIterable, Sendable {
        case permissions, link, danglingLink, folder

        /// Root is not refused by permission bits.
        static var applicable: [Obstacle] { allCases.filter { $0 != .permissions || geteuid() != 0 } }

        /// Puts the obstacle where the library's queue is, keeping the
        /// queue's own file for `lift`.
        func place(inLibraryAt root: URL) throws {
            let manager = FileManager.default
            let queue = LampSyncRemovedModules.url(inLibraryAt: root)
            if self == .permissions {
                return try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: queue.path)
            }
            try manager.moveItem(at: queue, to: Self.kept(root))
            switch self {
            case .permissions: break
            case .link: try manager.createSymbolicLink(at: queue, withDestinationURL: Self.kept(root))
            case .danglingLink:
                try manager.createSymbolicLink(at: queue, withDestinationURL: Self.kept(root).appendingPathExtension("gone"))
            case .folder: try manager.createDirectory(at: queue, withIntermediateDirectories: false)
            }
        }

        /// Takes the obstacle away again, having checked it is still there.
        func lift(inLibraryAt root: URL) throws {
            let manager = FileManager.default
            let queue = LampSyncRemovedModules.url(inLibraryAt: root)
            let attributes = try manager.attributesOfItem(atPath: queue.path)
            let type = try #require(attributes[.type] as? FileAttributeType)
            switch self {
            case .permissions:
                #expect(type == .typeRegular)
                #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0, "the queue was replaced")
                return try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: queue.path)
            case .link, .danglingLink: #expect(type == .typeSymbolicLink, "the link was replaced")
            case .folder: #expect(type == .typeDirectory, "the folder was replaced")
            }
            try manager.removeItem(at: queue)
            try manager.moveItem(at: Self.kept(root), to: queue)
        }

        static func kept(_ root: URL) -> URL {
            root.deletingLastPathComponent().appendingPathComponent("kept-\(root.lastPathComponent).json")
        }
    }

    /// Runs `body` over a library's own folder, inside one that goes when the
    /// test ends.
    private func withLibraryRoot(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-unreadable-removals-\(UUID().uuidString)", isDirectory: true)
        let root = folder.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(root)
    }

    private func bytes(_ root: URL) throws -> Data {
        try Data(contentsOf: LampSyncRemovedModules.url(inLibraryAt: root))
    }

    private func damage(_ root: URL, _ text: String) throws {
        try Data(text.utf8).write(to: LampSyncRemovedModules.url(inLibraryAt: root))
    }

    /// The files in the library's folder that hold a queue set aside.
    private func setAside(_ root: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("lamp-sync-removed-modules-damaged-") }
    }

    // MARK: - The file

    @Test(arguments: Obstacle.applicable)
    func aFailedUpdateLeavesTheQueueAsItIs(_ obstacle: Obstacle) throws {
        try withLibraryRoot { root in
            try LampSyncRemovedModules.update(inLibraryAt: root) {
                $0.record("Books/a.lamp", at: 100)
                $0.record("Books/b.lamp", at: 200)
            }
            let before = try bytes(root)
            try obstacle.place(inLibraryAt: root)
            #expect(throws: CocoaError.self) {
                try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record("Books/c.lamp", at: 300) }
            }
            #expect(throws: CocoaError.self) { try LampSyncRemovedModules.read(fromLibraryAt: root) }
            try obstacle.lift(inLibraryAt: root)
            #expect(try bytes(root) == before)
            #expect(try setAside(root).isEmpty)
        }
    }

    @Test(arguments: ["", "{ not json", #"{"removedAt":{"Books/a.lamp":"#, #"{"removedAt":["Books/a.lamp"]}"#])
    func aDamagedQueueIsSetAsideAndTheNextRemovalKept(_ text: String) throws {
        try withLibraryRoot { root in
            try damage(root, text)
            try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record("Books/c.lamp", at: 300) }
            #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt == ["Books/c.lamp": 300])
            #expect(try setAside(root).map { try Data(contentsOf: $0) } == [Data(text.utf8)])
        }
    }

    /// Something may have been waiting in each, so each is still there to
    /// look at.
    @Test func aSecondDamagedQueueLeavesTheFirstSetAside() async throws {
        try await confirmation(expectedCount: 2) { logged in
            try LampSyncRemovedModules.$logDamagedQueue.withValue({ _ in logged() }) {
                try withLibraryRoot { root in
                    for text in ["{ first", "{ second"] {
                        try damage(root, text)
                        #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt.isEmpty)
                        // Gone from its place, so it is set aside once.
                        #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt.isEmpty)
                    }
                    let kept = try setAside(root).map { try Data(contentsOf: $0) }
                    #expect(Set(kept) == [Data("{ first".utf8), Data("{ second".utf8)])
                }
            }
        }
    }

    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func aDamagedQueueThatCannotBeMovedStays() throws {
        try withLibraryRoot { root in
            try damage(root, "{ not json")
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
            #expect(throws: CocoaError.self) { try LampSyncRemovedModules.read(fromLibraryAt: root) }
            #expect(throws: CocoaError.self) { try LampSyncRemovedModules.update(inLibraryAt: root) { _ in } }
            #expect(try bytes(root) == Data("{ not json".utf8))
            #expect(try setAside(root).isEmpty)
        }
    }

    /// Local, as the queue is, and no sign of work: a mark for it would
    /// outlast every pass.
    @Test func aQueueSetAsideNeitherTravelsNorAsksForASync() throws {
        try withLibraryRoot { root in
            try Data("a real payload".utf8).write(to: root.appendingPathComponent("manifest.json"))
            let marks = LampSyncLocalWork.marks(inLibraryAt: root)
            try damage(root, "{ not json")
            _ = try LampSyncRemovedModules.read(fromLibraryAt: root)
            try #require(try setAside(root).count == 1)
            #expect(try LampSyncArchive.create(from: root).entries.map(\.path) == ["manifest.json"])
            #expect(LampSyncLocalWork.marks(inLibraryAt: root) == marks)
        }
    }

    @Test func noQueueReadsAsEmptyAndReadingWritesNothing() throws {
        try withLibraryRoot { root in
            let missing = root.appendingPathComponent("not made yet")
            #expect(try LampSyncRemovedModules.read(fromLibraryAt: missing).removedAt.isEmpty)
            #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt.isEmpty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

            // An old writing path is answered at its new one, and left as it
            // is on disk: the file's date tells a client it has work to send.
            try damage(root, #"{"removedAt":{"Devotionals/sermons.lamp":5}}"#)
            let before = try bytes(root), url = LampSyncRemovedModules.url(inLibraryAt: root)
            let dated = Date(timeIntervalSince1970: 1_600_000_000)
            try FileManager.default.setAttributes([.modificationDate: dated], ofItemAtPath: url.path)
            #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt == ["Writing/sermons.lamp": 5])
            try LampSyncRemovedModules.update(inLibraryAt: root) { _ in }
            #expect(try bytes(root) == before)
            #expect(LampFileModification.date(of: url) == dated)
        }
    }

    // MARK: - A pass

    /// Everything on the server, by path.
    private func contents(_ store: MemoryStore) -> [String: Data] {
        store.paths.reduce(into: [:]) { $0[$1] = store.body(at: $1) }
    }

    private func writing() -> LampDevotional {
        LampDevotional(id: "advent", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                       title: "Advent", content: "A new writing.", isEditable: true)
    }

    /// `client` has published a book, a writing and a note, then removed the
    /// book here and written another note.
    private func removingABook(_ client: Client) async throws {
        _ = try await client.library.install(from: SyncModuleFixture.studyBook(in: client.root))
        try await client.library.setPersonalVerseNote(reference: 1_001_001, content: "Sent")
        _ = try await client.library.savePersonalDevotional(writing())
        _ = try await client.pass()
        try #require(client.store.body(at: book) != nil && client.store.body(at: notes) != nil)
        try await client.library.remove(moduleID: "study")
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(book, at: deletion) }
        try await client.library.setPersonalVerseNote(reference: 1_001_002, content: "Unsent")
    }

    @Test(arguments: Obstacle.applicable)
    func aPassWithAnUnreadableQueueSendsAndDeletesNothing(_ obstacle: Obstacle) async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await removingABook(a)
        // Another device's deletion, which a pass here would carry out.
        _ = try await b.pass()
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            _ = try await b.library.deletePersonalDevotional(id: "advent")
            _ = try await b.pass()
        }
        let root = a.library.rootURL
        let queue = try bytes(root), before = contents(store)
        try obstacle.place(inLibraryAt: root)
        store.forgetAsked()

        await #expect(throws: CocoaError.self) { _ = try await a.pass() }

        #expect(store.asked.isEmpty)
        #expect(contents(store) == before)
        #expect(try await a.library.heldWriting(id: "advent") != nil)
        try obstacle.lift(inLibraryAt: root)
        #expect(try bytes(root) == queue)

        // Readable again, the pass carries out what was waiting.
        _ = try await a.pass()
        #expect(a.lastOutcome?.tombstoned == [book])
        #expect(store.body(at: book) == nil)
        #expect(store.body(at: notes) != before[notes])
        #expect(try await a.library.heldWriting(id: "advent") == nil)
        #expect(try await a.library.installedModules().isEmpty)
    }

    private struct OnReceive: LampSyncLibraryPass.SettingsPart {
        let act: @MainActor () throws -> Void
        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) throws { try act() }
        func contribute(_ bundle: inout LampSyncSettingsBundle) {}
        func committed(_ written: LampSyncSettingsStore.Snapshot) {}
    }

    /// Unreadable only while the gather notes which removals it has seen.
    @Test func aGatherThatCannotReadWhatWasQueuedStops() async throws {
        let a = try Client()
        defer { a.remove() }
        try await removingABook(a)
        let root = a.library.rootURL, before = contents(a.store)
        await #expect(throws: CocoaError.self) {
            _ = try await a.pass(settings: .client(OnReceive { try Obstacle.folder.place(inLibraryAt: root) }), whileGathering: {
                do { try Obstacle.folder.lift(inLibraryAt: root) } catch { Issue.record(error) }
            })
        }
        #expect(contents(a.store) == before)
    }

    /// Unreadable once the export is done, when the gather asks what to delete.
    @Test func aGatherThatCannotReadTheRemovalsStops() async throws {
        let a = try Client()
        defer { a.remove() }
        try await removingABook(a)
        let root = a.library.rootURL, before = contents(a.store)
        await #expect(throws: CocoaError.self) {
            _ = try await a.pass(whileGathering: {
                do { try Obstacle.folder.place(inLibraryAt: root) } catch { Issue.record(error) }
            })
        }
        #expect(contents(a.store) == before)
        #expect(try await a.library.installedModules().isEmpty)
    }

    private final class OnUpload: MemoryStore, @unchecked Sendable {
        var path = "", act: (() throws -> Void)?
        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path == self.path, let act { self.act = nil; try act() }
            return try await super.write(data, to: path, condition: condition)
        }
    }

    /// The last look at the queue, taken as the deletions are published.
    @Test func aPassThatCannotRecheckItsRemovalsPublishesNone() async throws {
        let store = OnUpload()
        let a = try Client(sharing: store)
        defer { a.remove() }
        let study = try await a.holding(.notesModule).path
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            _ = try await a.library.deleteEditableModule(id: "study")
        }
        try await a.library.setPersonalVerseNote(reference: 1_001_002, content: "Unsent")
        let root = a.library.rootURL
        let bundle = store.body(at: LampSyncFolderLayout.bundlePath), module = store.body(at: study)
        store.path = notes
        store.act = { try Obstacle.folder.place(inLibraryAt: root) }

        await #expect(throws: CocoaError.self) { _ = try await a.pass() }

        #expect(store.act == nil)
        #expect(store.body(at: LampSyncFolderLayout.bundlePath) == bundle)
        #expect(store.body(at: study) == module)
        try Obstacle.folder.lift(inLibraryAt: root)
        _ = try await a.pass()
        #expect(a.lastOutcome?.tombstoned == [study])
        #expect(store.body(at: study) == nil)
    }

    /// The bundle is written before a removal is forgotten, so a queue that
    /// can't be read by then leaves nothing else undone.
    @Test(arguments: [true, false])
    func aCommittedPassFinishesTheEraseWhateverTheQueue(removing: Bool) async throws {
        let store = OnUpload()
        let a = try Client(sharing: store)
        defer { a.remove() }
        try await removingABook(a)
        let root = a.library.rootURL
        if !removing {
            _ = try await a.pass()
            try LampSyncRemovedModules().save(toLibraryAt: root)
        }
        _ = try await a.library.erasePersonalData(kinds: [.notes])
        try await a.library.setPersonalVerseNote(reference: 1_001_003, content: "After the erase")
        try #require(try await !a.library.pendingErasure().paths.isEmpty)
        store.path = LampSyncFolderLayout.bundlePath
        store.act = { try Obstacle.folder.place(inLibraryAt: root) }

        if removing {
            await #expect(throws: CocoaError.self) { _ = try await a.pass() }
        } else {
            _ = try await a.pass()
        }

        #expect(store.act == nil)
        #expect(try await a.library.pendingErasure().paths.isEmpty)
        try Obstacle.folder.lift(inLibraryAt: root)
        _ = try await a.pass()
        #expect(store.body(at: book) == nil)
    }

    /// A damaged queue costs the removals it held and nothing more: sync goes
    /// on, the book comes back, and the pass after it has nothing to do.
    @Test func aPassWithADamagedQueueGoesOnAndDeletesNothing() async throws {
        let a = try Client()
        defer { a.remove() }
        try await removingABook(a)
        let root = a.library.rootURL
        try damage(root, "{ not json")

        _ = try await a.pass()

        #expect(a.lastOutcome?.installed == [book])
        #expect(a.lastOutcome?.uploaded == [notes])
        #expect(a.lastOutcome?.tombstoned == [] && a.lastOutcome?.reaped == [] && a.lastOutcome?.deletedLocally == [])
        #expect(try await a.library.heldWriting(id: "advent") != nil)
        #expect(try setAside(root).map { try Data(contentsOf: $0) } == [Data("{ not json".utf8)])
        let marks = LampSyncLocalWork.marks(inLibraryAt: root)
        try await a.expectQuietPass()
        #expect(LampSyncLocalWork.marks(inLibraryAt: root) == marks, "each pass left work for the next")
        #expect(try setAside(root).count == 1)
    }

    // MARK: - The library

    /// A copy picked again after its removal is no agreed copy, so an install
    /// whose removal can't be looked up waits.
    @Test(arguments: Obstacle.applicable)
    func anInstallWaitsWhenItsRemovalCannotBeRead(_ obstacle: Obstacle) async throws {
        let a = try Client()
        defer { a.remove() }
        let library = a.library, root = library.rootURL
        _ = try await library.install(from: SyncModuleFixture.study.file(in: a.root, content: "Installed"))
        try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record(SyncModuleFixture.study.path, at: 100) }
        try obstacle.place(inLibraryAt: root)
        for candidates in [try await library.editableModuleAdoptionCandidates(), try await library.makeInstalledModulesEditable()] {
            try #require(candidates.count == 1)
            guard case .leftInstalled(.unreadable) = candidates[0].verdict else {
                Issue.record("\(candidates[0].verdict)")
                continue
            }
        }
        #expect(try await library.editableModules().isEmpty)
        #expect(try await library.installedModules().map(\.id) == ["study"])
        try obstacle.lift(inLibraryAt: root)
        #expect(try await library.makeInstalledModulesEditable().map(\.verdict) == [.adopted])
    }

    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"), arguments: [nil, 100] as [Int64?])
    func aModuleThatCannotBeRemovedIsNotQueued(earlier: Int64?) async throws {
        let a = try Client()
        defer { a.remove() }
        let library = a.library, root = library.rootURL, manager = FileManager.default
        let module = try await library.install(from: SyncModuleFixture.studyBook(in: a.root))
        let queued = earlier.map { [book: $0] } ?? [:]
        try LampSyncRemovedModules(removedAt: queued).save(toLibraryAt: root)
        let folder = root.appendingPathComponent("Databases")
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        await #expect(throws: CocoaError.self) { try await library.removeQueuingForSync(module) }
        #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt == queued)
        #expect(try await library.installedModules().map(\.id) == ["study"])

        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try await library.removeQueuingForSync(module, at: Date(timeIntervalSince1970: 5))
        #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt == [book: 5_000])
        #expect(try await library.installedModules().isEmpty)
        // Gone already, so what was queued stands.
        await #expect(throws: LampLibraryError.self) { try await library.removeQueuingForSync(module, at: Date(timeIntervalSince1970: 6)) }
        #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt == [book: 6_000])
    }

    /// With its folder closed Lamp can't tell whether the module is there, and hasn't removed it.
    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func aModuleThatCannotBeLookedForIsNotQueued() async throws {
        let a = try Client()
        defer { a.remove() }
        let library = a.library, root = library.rootURL, manager = FileManager.default
        let module = try await library.install(from: SyncModuleFixture.studyBook(in: a.root))
        let folders = ["Databases", "Modules"].map(root.appendingPathComponent).filter { manager.fileExists(atPath: $0.path) }
        for folder in folders { try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path) }
        defer { for folder in folders { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) } }
        await #expect(throws: (any Error).self) { try await library.removeQueuingForSync(module) }
        #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt.isEmpty)
        for folder in folders { try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        #expect(try await library.installedModules().map(\.id) == ["study"])
    }

    /// The reader confirms the removal of an installed module that has been made editable meanwhile.
    @Test func aModuleMadeEditableSinceIsNotQueued() async throws {
        let a = try Client()
        defer { a.remove() }
        let library = a.library
        let module = try await library.install(from: SyncModuleFixture.study.file(in: a.root, content: "Installed"))
        try #require(try await library.makeInstalledModulesEditable().map(\.verdict) == [.adopted])
        await #expect(throws: LampLibraryError.self) { try await library.removeQueuingForSync(module) }
        #expect(try LampSyncRemovedModules.read(fromLibraryAt: library.rootURL).removedAt.isEmpty)
        #expect(try await library.editableModules().map(\.id) == ["study"])
    }

    /// A pass reads the queue while another process is removing a book, whose removal then fails.
    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func aRemovalUnderWayIsNotPublishedBeforeItIsDone() async throws {
        let a = try Client()
        defer { a.remove() }
        let root = a.library.rootURL
        let module = try await a.library.install(from: SyncModuleFixture.studyBook(in: a.root))
        _ = try await a.pass()
        try #require(a.store.body(at: book) != nil)
        let folder = root.appendingPathComponent("Databases"), removing = LampLibrary(rootURL: root)
        let queued = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0), reads = LockedCount()
        // The pass waiting for the removal, or over without having.
        let waiting = DispatchSemaphore(value: 0)
        try await LampLibrary.$beforeSettledRemovals.withValue({
            // The gather's last look at the queue.
            guard reads.next() == 2 else { return }
            Task.detached {
                await #expect(throws: CocoaError.self) {
                    try await LampLibrary.$whileRemovalIsQueued.withValue({
                        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
                        queued.signal()
                        waiting.wait()
                    }) { try await removing.removeQueuingForSync(module) }
                }
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
                queued.signal()
                done.signal()
            }
            queued.wait()
        }) {
            defer { waiting.signal() }
            _ = try await LampFileLock.$onContention.withValue({ _ in waiting.signal() }) { try await a.pass() }
        }
        try #require(reads.next() == 3)
        await Task.detached { done.wait() }.value
        #expect(a.store.body(at: book) != nil)
        #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt.isEmpty)
    }

    /// The database went and the archive didn't: a removal, whatever the folder says next.
    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func aModuleHalfRemovedStaysQueued() async throws {
        let a = try Client()
        defer { a.remove() }
        let root = a.library.rootURL, folder = root.appendingPathComponent("Databases")
        let module = try await a.library.install(from: SyncModuleFixture.studyBook(in: a.root))
        let archives = root.appendingPathComponent("Modules")
        let library = LampLibrary(rootURL: root, fileManager: ClosingFiles(folder: folder))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: archives.path)
        defer {
            for folder in [folder, archives] {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            }
        }
        await #expect(throws: CocoaError.self) {
            try await library.removeQueuingForSync(module, at: Date(timeIntervalSince1970: 5))
        }
        #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt == [book: 5_000])
    }

    /// Closes a folder as soon as a file in it is removed.
    private final class ClosingFiles: FileManager, @unchecked Sendable {
        let folder: URL
        init(folder: URL) { self.folder = folder; super.init() }
        override func removeItem(at url: URL) throws {
            try super.removeItem(at: url)
            if url.deletingLastPathComponent().lastPathComponent == folder.lastPathComponent {
                try setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
            }
        }
    }

    /// A book is never made editable, so the reader's own data has no say.
    @Test func aBookIsRemovedWhateverStateTheReadersDataIsIn() async throws {
        let a = try Client()
        defer { a.remove() }
        let root = a.library.rootURL
        let module = try await a.library.install(from: SyncModuleFixture.studyBook(in: a.root))
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: root.appendingPathComponent("UserData.sqlite" + suffix))
        }
        try Data("not a database".utf8).write(to: root.appendingPathComponent("UserData.sqlite"))
        try await LampLibrary(rootURL: root).removeQueuingForSync(module, at: Date(timeIntervalSince1970: 5))
        #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt == [book: 5_000])
    }

    private final class LockedCount: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
    }

    /// An erase moves what stands in the queue's place aside, and never what a link leads to.
    @Test(arguments: [Obstacle.link, .danglingLink, .folder])
    func anEraseGoesOnPastWhatIsNoQueue(_ obstacle: Obstacle) throws {
        try withLibraryRoot { root in
            try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record("Books/a.lamp", at: 100) }
            let before = try bytes(root)
            try LampSyncRemovedModules.setAsideWhatIsNoQueue(inLibraryAt: root)
            #expect(try bytes(root) == before && setAside(root).isEmpty)
            try obstacle.place(inLibraryAt: root)
            try LampSyncRemovedModules.setAsideWhatIsNoQueue(inLibraryAt: root)
            try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record("Books/b.lamp", at: 200) }
            #expect(try LampSyncRemovedModules.read(fromLibraryAt: root).removedAt == ["Books/b.lamp": 200])
            #expect(try setAside(root).count == 1)
            #expect(try Data(contentsOf: Obstacle.kept(root)) == before)
        }
    }

    @Test func aModuleWhoseRemovalCannotBeQueuedStays() async throws {
        let a = try Client()
        defer { a.remove() }
        let library = a.library
        let module = try await library.install(from: SyncModuleFixture.studyBook(in: a.root))
        try FileManager.default.createDirectory(
            at: LampSyncRemovedModules.url(inLibraryAt: library.rootURL), withIntermediateDirectories: false
        )
        await #expect(throws: CocoaError.self) { try await library.removeQueuingForSync(module) }
        #expect(try await library.installedModules().map(\.id) == ["study"])
    }

    /// Asking which installs could be made editable changes nothing on disk.
    @Test func askingAboutInstallsLeavesADamagedQueue() async throws {
        let a = try Client()
        defer { a.remove() }
        let library = a.library, root = library.rootURL
        _ = try await library.install(from: SyncModuleFixture.study.file(in: a.root, content: "Installed"))
        try damage(root, "{ not json")
        #expect(try await library.editableModuleAdoptionCandidates().map(\.verdict) == [.adopted])
        #expect(try bytes(root) == Data("{ not json".utf8))
        #expect(try setAside(root).isEmpty)
        #expect(try await library.makeInstalledModulesEditable().map(\.verdict) == [.adopted])
        #expect(try setAside(root).count == 1)
    }

    /// Making a module cancels a removal queued at its ID. Where the queue
    /// can't be read, it fails before the module is made, not after.
    @Test(arguments: Obstacle.applicable)
    func aModuleIsNotMadeWhenItsRemovalCannotBeCancelled(_ obstacle: Obstacle) async throws {
        let a = try Client()
        defer { a.remove() }
        let library = a.library, root = library.rootURL
        let file = try SyncModuleFixture.study.file(in: a.root, content: "Imported")
        try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record(SyncModuleFixture.study.path, at: 100) }
        try obstacle.place(inLibraryAt: root)
        await #expect(throws: CocoaError.self) {
            try await library.createEditableModule(kind: .notes, name: "Study", id: "study")
        }
        #expect(try await library.editableModules().isEmpty)
        await #expect(throws: CocoaError.self) { try await library.importEditableModule(from: file) }
        #expect(try await library.editableModules().isEmpty)
        try obstacle.lift(inLibraryAt: root)
        try await library.importEditableModule(from: file)
        #expect(try await library.editableModules().map(\.id) == ["study"])
        #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt.isEmpty)
    }

    /// Marks whose document is queued wait for where the document went. With
    /// the queue unreadable they can't be told from marks standing alone.
    @Test func rescuedMarksWaitWhenTheQueueCannotBeRead() async throws {
        let a = try Client()
        defer { a.remove() }
        let root = a.library.rootURL
        try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study")
        _ = try await a.library.savePersonalDevotional(LampDevotional(
            id: "original", moduleID: "study", moduleName: "Study", title: "Dawn", content: "Unsent"
        ))
        try #require(try await LampLibrary(rootURL: root, movesWritingFiles: false)
            .removeEditableModuleDeletedElsewhere(id: "study", kind: .devotional, ifUnchangedSince: nil))
        let files = LampSyncWritingFiles(libraryRoot: root)
        let review = LampWritingReview(writingID: "original", document: "A.md").markingAssistantChange(
            from: "The fox.", to: "The red fox.", at: Date(timeIntervalSince1970: 1_000)
        )
        try files.reviews.save(review)
        let document = try LampWritingWorkspaceLayout.documentPath(writingID: "original", name: "A.md")
        try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record(document, at: deletion) }
        try Obstacle.folder.place(inLibraryAt: root)

        await #expect(throws: CocoaError.self) {
            try await a.library.moveRescuedWritingFiles(device: "Mac", queueRemovals: { _ in })
        }

        #expect(try files.reviews.reviewed().map(\.writingID) == ["original"])
        #expect(try files.reviews.review(writingID: "original", document: "A.md").marks == review.marks)
    }
}
