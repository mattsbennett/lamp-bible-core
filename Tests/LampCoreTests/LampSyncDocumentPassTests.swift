import Foundation
import GRDB
@_spi(Testing) @testable import LampCore
import LampModuleKit
import Testing

@MainActor
struct LampSyncDocumentPassTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let deletion = LampPinnedClock.afterAnyRealDate
    private let draft = Data("Draft".utf8)
    private let edit = Data("Their edit".utf8)
    private let path = try! LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")

    private final class Store: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        @MainActor var onUpload: (() throws -> Void)?

        @MainActor var onDiscovery: (() async throws -> Void)?

        override func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
            if directory == LampSyncContentKind.highlights.rawValue {
                try await discover()
            }
            return try await super.list(directory: directory)
        }

        @MainActor private func discover() async throws {
            let action = onDiscovery
            onDiscovery = nil
            try await action?()
        }

        struct BundleFailure: Error {}
        @MainActor var rejectBundle = false
        @MainActor var beforeBundle: (() async throws -> Void)?

        @MainActor private func raceBundle() async throws {
            let action = beforeBundle
            beforeBundle = nil
            try await action?()
        }

        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path == LampSyncFolderLayout.bundlePath {
                if await rejectBundle { throw BundleFailure() }
                try await raceBundle()
            }
            return try await super.write(data, to: path, condition: condition)
        }

        override func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if LampSyncFolderLayout.kind(of: path) == .writingDocument {
                try await MainActor.run {
                    let action = onUpload
                    onUpload = nil
                    try action?()
                }
            }
            return try await super.write(fileAt: url, to: path, condition: condition)
        }
    }

    private func withClients(_ test: (Client, Client, Store) async throws -> Void) async throws {
        let store = Store()
        let a = try Client(sharing: store)
        defer { a.remove() }
        let b = try Client(sharing: store)
        defer { b.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            try await test(a, b, store)
        }
    }

    private let picture = "WritingMedia/writing/w/sun.png"
    private let secondPicture = "WritingMedia/writing/w/moon.png"

    private func pictureFolder(_ client: Client) -> URL {
        client.library.rootURL.appendingPathComponent("Media/Devotionals/w", isDirectory: true)
    }

    private func illustrated(module: String = LampPersonalModule.writing.id, text: String = "Dawn") -> LampDevotional {
        LampDevotional(
            id: "w", moduleID: module, moduleName: "Writing", title: "Dawn", content: text,
            mediaJSON: #"[{"id":"s","type":"image","filename":"sun.png"},{"id":"m","type":"image","filename":"moon.png"}]"#
        )
    }

    private func publishPictures(_ client: Client, module: String = LampPersonalModule.writing.id) async throws {
        let folder = pictureFolder(client)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try draft.write(to: folder.appendingPathComponent("sun.png"))
        try edit.write(to: folder.appendingPathComponent("moon.png"))
        try await client.library.savePersonalDevotional(illustrated(module: module))
        _ = try await client.pass(openWritings: { [] })
    }

    // Never block the main actor to ask whether a sweep has the lock.
    private nonisolated static func locked(_ root: URL) throws -> Bool {
        let url = root.appendingPathComponent(".module-ids.lock")
        let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            // Closing alone leaves it with a process another test is starting
            // at this moment, which has a copy of the descriptor until it runs.
            flock(fd, LOCK_UN)
            return false
        }
        guard errno == EWOULDBLOCK else { throw POSIXError(.EIO) }
        return true
    }

    private func deletedFiles(_ a: Client) async throws -> [String: Data] {
        let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
        let marks = try LampSyncFolderLayout.writingReviewPath(writingID: "w")
        try reviews.save(.init(writingID: "w"))
        try write(a, draft, at: deletion - 20_000)
        try await publishPictures(a)
        try #require(try await a.library.deletePersonalDevotional(id: "w") != nil)
        return try Dictionary(uniqueKeysWithValues: [picture, secondPicture, path, marks].map {
            ($0, try #require(a.store.body(at: $0)))
        })
    }

    @Test func anImportBetweenPicturesAndItsRowSurvivesTheSweep() async throws {
        try await withClients { a, _, store in
            let server = try await deletedFiles(a)
            let source = a.root.appendingPathComponent("new.png")
            let png = Data(base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
            try png.write(to: source)
            let plan = try await a.library.planWritingImport([.init(
                path: "w.md", markdown: "---\nid: w\ntitle: Dawn\n---\n\n![Sun](new.png)",
                attachments: ["new.png": source]
            )])
            let item = try #require(plan.items.first)
            try #require(item.canImport && item.writingID == "w")
            let start = AsyncStream<Void>.makeStream()
            let copied = AsyncStream<Void>.makeStream()
            let finish = AsyncStream<Void>.makeStream()
            let saving = AsyncStream<Void>.makeStream()
            let importing = Task {
                defer { copied.continuation.finish(); saving.continuation.finish() }
                for await _ in start.stream { break }
                return try await LampWritingImportHolds.$afterCopy.withValue({
                    copied.continuation.yield(())
                    for await _ in finish.stream { break }
                }) {
                    try await LampFileLock.$onContention.withValue({ _ in
                        saving.continuation.yield(())
                    }) {
                        try await a.library.applyWritingImport(plan, selecting: [item.id])
                    }
                }
            }
            defer { start.continuation.finish(); finish.continuation.finish() }
            try await LampLibrary.$beforeWritingSweep.withValue({
                start.continuation.yield(())
                for await _ in copied.stream { break }
            }) {
                _ = try await a.pass(openWritings: { [] })
            }
            start.continuation.finish()
            // Stop the insert itself, after the attachment loop has ended.
            let lock = try LampFileLock(url: a.library.rootURL.appendingPathComponent(".module-ids.lock"))
            finish.continuation.finish()
            for await _ in saving.stream { break }
            #expect(LampWritingImportHolds.open(in: a.library.rootURL) == ["w"])
            lock.unlock()
            let result = try await importing.value
            try #require(result.imported.count == 1)
            let saved = try #require(try await a.library.heldWriting(id: "w"))
            try #require(saved.mediaReferences.count == 1)
            for media in saved.mediaReferences {
                #expect((try? Data(contentsOf: pictureFolder(a).appendingPathComponent(media.filename))) == png)
            }
            for (path, bytes) in server { #expect(store.body(at: path) == bytes) }
            #expect(LampWritingImportHolds.open(in: a.library.rootURL).isEmpty)
        }
    }

    @Test(arguments: [true, false])
    func aHoldFollowsTheLibraryPath(throughLink: Bool) async throws {
        try await withClients { a, _, _ in
            _ = try await deletedFiles(a)
            let root = a.library.rootURL
            let link = a.root.appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
            let alias = URL(fileURLWithPath: (throughLink ? link : root).path, isDirectory: false)
            let token = UUID()
            defer { LampWritingImportHolds.release(token) }
            LampWritingImportHolds.$item.withValue(token) { LampWritingImportHolds.hold("w", in: root) }
            _ = try await a.pass(through: alias, openWritings: { [] })
            #expect(FileManager.default.fileExists(atPath: pictureFolder(a).path))
        }
    }

    @Test func aRowArrivingAsTheEditorClosesKeepsItsFiles() async throws {
        try await withClients { a, _, _ in
            _ = try await deletedFiles(a)
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            let token = UUID()
            defer { LampWritingImportHolds.release(token) }
            LampWritingImportHolds.$item.withValue(token) { LampWritingImportHolds.hold("w", in: a.library.rootURL) }
            let result = try await a.library.sweepWritingFiles(
                .init(libraryRoot: a.library.rootURL), deletedAt: ["w": deletion], held: [], inUse: [],
                asking: {
                    do {
                        try db.write { db in
                            try db.execute(sql: """
                                INSERT INTO personal_devotionals (id,title,tags_json,key_scriptures_json,content,created,last_modified)
                                VALUES ('w','Dawn','[]','[]','Back',1,2)
                                """)
                        }
                        LampWritingImportHolds.release(token)
                    } catch { Issue.record(error) }
                    return []
                }, members: [picture: 1], sweepPictures: true, recordedPictures: [], log: { _, _, _ in }
            )
            #expect(result.deletions.isEmpty)
            #expect(FileManager.default.fileExists(atPath: pictureFolder(a).path))
        }
    }

    @Test func closingAfterTheMoveDoesNotReleaseFilesToThisSweep() async throws {
        try await withClients { a, _, _ in
            _ = try await deletedFiles(a)
            let editor = Editor()
            editor.open = true
            try await LampLibrary.$beforeWritingSweep.withValue({ editor.open = false }) {
                _ = try await a.pass(openWritings: { editor.open ? ["w"] : [] })
            }
            #expect(FileManager.default.fileExists(atPath: pictureFolder(a).path))
            #expect(try documents(a).documents(writingID: "w").map(\.data) == [draft])
        }
    }

    @Test func noteRecoveryWaitsForThePictureLock() async throws {
        try await withClients { a, _, _ in
            try attach(noteFolder(a))
            let draft = LampVerseNote(moduleID: "study", reference: verse, content: "![Sun](media/p)",
                                      mediaJSON: #"[{"id":"p","filename":"sun.png"}]"#)
            let lock = try LampFileLock(url: a.library.rootURL.appendingPathComponent(".module-ids.lock"))
            let reached = AsyncStream<Bool>.makeStream()
            let recovery = Task {
                defer { reached.continuation.yield(false) }
                return try await LampFileLock.$onContention.withValue({ url in
                    reached.continuation.yield(url.lastPathComponent == ".module-ids.lock")
                }) { try await a.library.recoverNote(draft) }
            }
            for await blocked in reached.stream { #expect(blocked); break }
            lock.unlock()
            let saved = try #require(try await recovery.value)
            #expect(!saved.droppedPictures)
        }
    }

    @Test(arguments: [true, false])
    func aSweepIndexesEachMemberOnceBeforeLocking(hasWork: Bool) async throws {
        try await withClients { a, _, _ in
            let root = a.library.rootURL
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let times = Dictionary(uniqueKeysWithValues: (0..<100).map { ("gone-\($0)", deletion) })
            var members = [String: Int64]()
            for n in 0..<500 {
                members[try LampWritingWorkspaceLayout.documentPath(writingID: "live-\(n / 10)", name: "\(n).md")] = 1
            }
            for id in times.keys where hasWork {
                members[try LampWritingWorkspaceLayout.documentPath(writingID: id, name: "server.md")] = deletion
            }
            try await confirmation(expectedCount: members.count) { visit in
                try await LampWritingDocumentStore.$memberFolder.withValue({ path in
                    visit()
                    do { #expect(try !Self.locked(root)) } catch { Issue.record(error) }
                    return LampWritingWorkspaceLayout.document(ofPath: path)?.folder
                }) {
                    let result = try await a.library.sweepWritingFiles(
                        .init(libraryRoot: root), deletedAt: times, held: [], inUse: [],
                        asking: { [] }, members: members, sweepPictures: true, recordedPictures: [], log: { _, _, _ in }
                    )
                    #expect(result.deletions.count == (hasWork ? times.count : 0))
                    #expect(result.deletions.values.allSatisfy { $0 == deletion + 1 })
                }
            }
        }
    }

    enum Save: CaseIterable { case document, review, opened, alreadyCurrent }

    @Test(arguments: Save.allCases)
    func unchangedSavesAreHeldThroughRemoval(_ save: Save) async throws {
        try await withClients { a, _, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            let marks = LampWritingReview(writingID: "w")
            try files.reviews.save(marks)
            try files.documents.write(draft, writingID: "w", name: "outline.md", replacing: nil)
            let url = try files.documents.url(writingID: "w", name: "outline.md")
            let workspace = url.deletingLastPathComponent()
            let work = files.workspaceSweep(deletedAt: ["w": deletion], members: [:])
            let writes = LampSyncWritingFiles.Writes()
            defer { writes.finish() }
            switch save {
            case .document:
                #expect(try files.documents.write(draft, writingID: "w", name: "outline.md", replacing: draft))
            case .review:
                #expect(try !files.reviews.save(marks))
            case .opened:
                try LampWorkspaceTextFileStore.write("Draft", to: url, in: workspace)
            case .alreadyCurrent:
                let result = try await LampWorkspaceTextFileStore.writeOpened("Draft", to: url, in: workspace, expecting: .force)
                #expect(result.result == .alreadyCurrent(observed: "Draft"))
                #expect(result.publication == nil)
            }
            let sweep = try await files.sweepWorkspaces(work, owners: .init(rows: ([], [], []), inUse: []), writes: writes) { _, _, _ in }
            let kept = try save == .review ? files.reviews.url(writingID: "w") : url
            #expect(FileManager.default.fileExists(atPath: kept.path))
            #expect(sweep.deletions.isEmpty)
        }
    }

    private final class Editor {
        var open = false
        var asked = false
        var stored: URL?
    }

    @Test func aHoldTakenDuringGatherProtectsPicturesDocumentsAndMarks() async throws {
        try await withClients { a, _, store in
            let server = try await deletedFiles(a)
            let editor = Editor()
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let marks = try reviews.url(writingID: "w")
            let source = a.root.appendingPathComponent("new.png")
            try edit.write(to: source)
            try await LampLibrary.$beforeWritingSweep.withValue({ @MainActor in
                try #require(editor.asked)
                editor.open = true
                editor.stored = try await a.library.storePersonalDevotionalMedia(from: source, devotionalID: "w")
                try write(a, edit, replacing: draft, at: deletion + 1)
                try reviews.save(LampWritingReview(writingID: "w").markingAssistantChange(from: "old", to: "new"))
            }) {
                _ = try await a.pass(openWritings: {
                    editor.asked = true
                    guard editor.open else { return [] }
                    do { #expect(try Self.locked(a.library.rootURL)) } catch { Issue.record(error) }
                    return ["w"]
                })
            }
            let stored = try #require(editor.stored)
            #expect((try? Data(contentsOf: stored)) == edit)
            #expect(try documents(a).documents(writingID: "w").map(\.data) == [edit])
            #expect(FileManager.default.fileExists(atPath: marks.path))
            for (path, bytes) in server { #expect(store.body(at: path) == bytes) }
        }
    }

    @Test func synchronousSavesAfterTheEditorAnswerSurviveTheSweep() async throws {
        try await withClients { a, _, store in
            let server = try await deletedFiles(a)
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let editor = Editor()
            _ = try await a.pass(openWritings: {
                let answer: Set<String> = editor.open ? ["w"] : []
                do {
                    if !editor.open, try Self.locked(a.library.rootURL) {
                        editor.open = true
                        try write(a, edit, replacing: draft, at: deletion + 1)
                        try reviews.save(LampWritingReview(writingID: "w").markingAssistantChange(from: "a", to: "b"))
                    }
                } catch { Issue.record(error) }
                return answer
            })
            try #require(editor.open)
            #expect(try documents(a).documents(writingID: "w").map(\.data) == [edit])
            #expect(try FileManager.default.fileExists(atPath: reviews.url(writingID: "w").path))
            for (path, bytes) in server { #expect(store.body(at: path) == bytes) }
        }
    }

    @Test func anUnheldDeletionStillSweepsAllWritingFiles() async throws {
        try await withClients { a, _, store in
            let server = try await deletedFiles(a)
            _ = try await a.pass(openWritings: { [] })
            #expect(!FileManager.default.fileExists(atPath: pictureFolder(a).path))
            #expect(try documents(a).documents(writingID: "w").isEmpty)
            #expect(try LampWritingReviewStore(rootURL: a.library.rootURL).reviewed().isEmpty)
            for path in server.keys { #expect(store.body(at: path) == nil) }
        }
    }

    enum NoteWriter: CaseIterable { case editor, individual, referenced }

    @Test(arguments: NoteWriter.allCases)
    func aStoreAfterThePaneAnswerWaitsForTheSweep(_ writer: NoteWriter) async throws {
        try await withClients { a, _, _ in
            try await deleteNote(a)
            try attach(noteFolder(a))
            let source = a.root.appendingPathComponent("new.png")
            try edit.write(to: source)
            let editor = Editor()
            let start = AsyncStream<Void>.makeStream()
            let reached = AsyncStream<Bool>.makeStream()
            let storing = Task {
                for await _ in start.stream { break }
                editor.open = true
                defer { reached.continuation.yield(false) }
                return try await LampFileLock.$onContention.withValue({ lock in
                    reached.continuation.yield(lock.lastPathComponent == ".module-ids.lock")
                }) {
                    switch writer {
                    case .editor:
                        return try await a.library.storePersonalMedia(from: source, scope: .note, ownerID: String(verse))
                    case .individual:
                        let side = LampSyncLibrarySide(library: a.library, workspace: a.root) { _ in edit }
                        _ = try await side.install("NoteMedia/notes/1001001/new.png", from: source)
                    case .referenced:
                        let json = #"[{"id":"n","type":"image","filename":"new.png"}]"#
                        try await LampSyncDevotionalMedia.downloadToLibrary(
                            scope: .note, owners: [.init(id: String(verse), mediaJSON: json)],
                            from: "notes", into: a.library.rootURL
                        ) { _ in edit }
                    }
                    return noteFolder(a).appendingPathComponent("new.png")
                }
            }
            defer { start.continuation.finish() }
            try await LampLibrary.$afterNotePanes.withValue({
                start.continuation.yield(())
                for await blocked in reached.stream { #expect(blocked); break }
            }) {
                _ = try await a.pass(openNotes: {
                    editor.asked = true
                    return .init(verses: editor.open ? [verse] : [])
                })
            }
            start.continuation.finish()
            try #require(editor.asked)
            let url = try await storing.value
            #expect((try? Data(contentsOf: url)) == edit)
            #expect(!FileManager.default.fileExists(atPath: noteFolder(a).appendingPathComponent("sun.png").path))
        }
    }

    #if canImport(Darwin)
    @Test func writingPicturesStayLockedUntilRemoval() async throws {
        final class CheckingRemoval: FileManager {
            let root: URL
            init(_ root: URL) { self.root = root }

            override func removeItem(at url: URL) throws {
                if url.lastPathComponent == "w" {
                    #expect(try LampSyncDocumentPassTests.locked(root))
                }
                try super.removeItem(at: url)
            }
        }
        try await withClients { a, _, _ in
            _ = try await deletedFiles(a)
            let root = a.library.rootURL
            let library = LampLibrary(rootURL: root, fileManager: CheckingRemoval(root))
            let result = try await library.sweepWritingFiles(
                .init(libraryRoot: root), deletedAt: ["w": deletion], held: [], inUse: [],
                asking: { [] }, members: [:], sweepPictures: true, recordedPictures: [], log: { _, _, _ in }
            )
            #expect(result.sweptPictureFolders == 1)
            #expect(try !Self.locked(root))
        }
    }

    @Test(arguments: LampMediaScope.allCases)
    func aFinderLockedPictureCanBeAttached(_ scope: LampMediaScope) async throws {
        try await withClients { a, _, _ in
            let fm = FileManager.default
            let source = a.root.appendingPathComponent("locked.png")
            let parent = a.library.rootURL.appendingPathComponent("Media/\(scope.folder)")
            let owner = scope == .note ? String(verse) : "w"
            try draft.write(to: source)
            try fm.setAttributes([.immutable: true], ofItemAtPath: source.path)
            defer {
                try? fm.setAttributes([.immutable: false], ofItemAtPath: source.path)
                // A broken copy can leave an immutable file even on failure.
                if let files = fm.enumerator(at: parent, includingPropertiesForKeys: nil)?.allObjects {
                    for case let file as URL in files {
                        try? fm.setAttributes([.immutable: false], ofItemAtPath: file.path)
                    }
                }
            }
            let stored = try await a.library.storePersonalMedia(from: source, scope: scope, ownerID: owner)
            #expect(try Data(contentsOf: stored) == draft)
            #expect(try fm.attributesOfItem(atPath: source.path)[.immutable] as? Bool == true)
            #expect(try fm.attributesOfItem(atPath: stored.path)[.immutable] as? Bool != true)
            #expect(try fm.contentsOfDirectory(atPath: parent.path) == [owner])
        }
    }

    #if os(macOS)
    @Test(arguments: [false, true])
    func aPictureWhoseAccessListDeniesDeletionCanBeAttached(locked: Bool) async throws {
        func chmod(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/chmod")
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
        try await withClients { a, _, _ in
            let fm = FileManager.default
            let source = a.root.appendingPathComponent("kept.png")
            let parent = a.library.rootURL.appendingPathComponent("Media/\(LampMediaScope.note.folder)")
            try draft.write(to: source)
            defer {
                // A broken copy can leave its lock and access list behind too.
                let left = fm.enumerator(at: parent, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
                for file in [source] + left {
                    try? fm.setAttributes([.immutable: false], ofItemAtPath: file.path)
                    try? chmod(["-N", file.path])
                }
            }
            // Only its access list lets this file be read.
            try chmod(["000", source.path])
            try chmod(["+a", "everyone allow read,readattr,readextattr,readsecurity", source.path])
            try chmod(["+a", "everyone deny delete", source.path])
            if locked { try fm.setAttributes([.immutable: true], ofItemAtPath: source.path) }
            let stored = try await a.library.storePersonalMedia(from: source, scope: .note, ownerID: String(verse))
            #expect(try Data(contentsOf: stored) == draft)
            #expect(try fm.contentsOfDirectory(atPath: parent.path) == [String(verse)])
            try fm.removeItem(at: stored)
        }
    }
    #endif

    @Test(arguments: [true, false])
    func aFailedPersonalStoreLeavesNoFileOrLock(duringCopy: Bool) async throws {
        final class Interrupted: FileManager {
            let copying: Bool
            let root: URL
            init(_ copying: Bool, _ root: URL) { self.copying = copying; self.root = root }

            override func copyItem(at source: URL, to destination: URL) throws {
                #expect(try !LampSyncDocumentPassTests.locked(root))
                if copying {
                    try Data("part".utf8).write(to: destination)
                    throw POSIXError(.ENOSPC)
                }
                try super.copyItem(at: source, to: destination)
            }

            override func moveItem(at source: URL, to destination: URL) throws {
                #expect(try LampSyncDocumentPassTests.locked(root))
                throw POSIXError(.ENOSPC)
            }
        }
        try await withClients { a, _, _ in
            let root = a.library.rootURL
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let library = LampLibrary(rootURL: root, fileManager: Interrupted(duringCopy, root))
            let source = a.root.appendingPathComponent("new.png")
            try edit.write(to: source)
            await #expect(throws: POSIXError(.ENOSPC)) {
                try await library.storePersonalMedia(from: source, scope: .note, ownerID: String(verse))
            }
            #expect(try !Self.locked(root))
            let files = FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []
            let leftovers = files.filter {
                $0 != ".module-ids.lock" && !LampWorkspaceSources.isSafeDirectory(root.appendingPathComponent($0))
            }
            #expect(leftovers.isEmpty)
        }
    }
    #endif

    @Test func deletingAWritingRemovesItsPicturesEverywhere() async throws {
        try await withClients { a, b, store in
            let c = try Client(sharing: store)
            defer { c.remove() }
            try await publishPictures(a)
            for client in [b, c] {
                _ = try await client.pass(openWritings: { [] })
                try #require(try Data(contentsOf: pictureFolder(client).appendingPathComponent("sun.png")) == draft)
            }
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try #require(try await b.library.deletePersonalDevotional(id: "w") != nil)
            }
            try await confirmation { logged in
                _ = try await b.pass(log: { _, message, _ in
                    if message.contains("Writing picture folders swept 1") { logged() }
                }, openWritings: { [] })
            }
            let outcome = try #require(b.lastOutcome)
            for path in [picture, secondPicture] {
                #expect(outcome.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion)
                #expect(outcome.reaped.contains(path))
                #expect(store.body(at: path) == nil)
            }
            for client in [a, c] {
                _ = try await client.pass(openWritings: { [] })
                #expect(client.lastOutcome?.deletionsNotCarriedOut.isEmpty == true)
                #expect(client.record(picture) == nil)
            }
            for client in [a, b, c] {
                #expect(!FileManager.default.fileExists(atPath: pictureFolder(client).path))
                #expect(try await client.pass(openWritings: { [] }).isEmpty)
                let quiet = try #require(client.lastOutcome)
                #expect(quiet.deletionsNotCarriedOut.isEmpty)
                #expect(quiet.uploaded.isEmpty && quiet.installed.isEmpty && quiet.reconciled.isEmpty)
                #expect(quiet.tombstoned.isEmpty && quiet.reaped.isEmpty && quiet.failures.isEmpty)
            }
        }
    }

    @Test(arguments: [true, false])
    func aClosingMemberOrPresenceKeepsThePictureRecord(member: Bool) async throws {
        try await withClients { a, b, store in
            try await publishPictures(a)
            _ = try await b.pass(openWritings: { [] })
            try await b.library.deletePersonalDevotional(id: "w")
            _ = try await b.pass(openWritings: { [] })
            try await a.library.setPersonalVerseNote(reference: 1_001_001, content: "New")
            store.beforeBundle = {
                _ = try await LampSyncSettingsStore.update(in: store) { bundle in
                    if member {
                        bundle.manifest = try bundle.manifest.recordingWrite(
                            picture, revision: "new", replacing: nil, at: deletion + 5_000
                        )
                    } else {
                        var ledger = LampSyncBundleLedgers.personalDeletions(in: bundle) ?? .init()
                        ledger.recordPresence(.devotional, "w", at: deletion + 5_000)
                        bundle.personalDeletions = try ledger.encoded()
                    }
                }
            }
            _ = try await a.pass(openWritings: { [] })
            try #require(store.beforeBundle == nil)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: picture)?.isMember == member)
            #expect(a.record(picture) != nil)
        }
    }

    @Test func aRetriedPictureSweepForgetsOnlyThisSourcesRecord() async throws {
        try await withClients { a, b, store in
            try await publishPictures(a)
            _ = try await b.pass(openWritings: { [] })
            try await b.library.deletePersonalDevotional(id: "w")
            _ = try await b.pass(openWritings: { [] })
            let other = "other"
            var records = LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL)
            records.recordInstall(picture, in: other, revision: "still here", digest: "other")
            try records.save(toLibraryAt: a.library.rootURL)
            // The incoming deletion alone can leave the bundle unchanged.
            try await a.library.setPersonalVerseNote(reference: 1_001_001, content: "New")
            store.rejectBundle = true
            await #expect(throws: Store.BundleFailure.self) { try await a.pass(openWritings: { [] }) }
            store.rejectBundle = false
            try #require(!FileManager.default.fileExists(atPath: pictureFolder(a).path))
            try #require(a.record(picture) != nil)
            _ = try await a.pass(openWritings: { [] })
            #expect(a.record(picture) == nil)
            #expect(a.lastOutcome?.deletionsNotCarriedOut.isEmpty == true)
            let after = LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL)
            #expect(after.record(picture, in: other) == records.record(picture, in: other))
        }
    }

    @Test func aKeptPicturesRecordExpiresWithoutTouchingItsFolder() async throws {
        try await withClients { a, b, store in
            try await publishPictures(a)
            _ = try await b.pass(openWritings: { [] })
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await b.library.deletePersonalDevotional(id: "w")
            }
            _ = try await b.pass(openWritings: { [] })
            let downloads = store.downloads(of: picture)
            let expiry = deletion + LampSyncBundlePass.reapRetryWindow
            try await LampLibrary.$fixedMilliseconds.withValue(expiry - 1) {
                _ = try await a.pass(openWritings: { nil })
                #expect(a.lastOutcome?.deletionsNotCarriedOut.contains(picture) == true)
                #expect(a.record(picture) != nil)
            }
            try await LampLibrary.$fixedMilliseconds.withValue(expiry) {
                store.forgetAsked()
                _ = try await a.pass(openWritings: { ["W"] })
                #expect(a.record(picture) == nil)
                #expect(!store.asked.contains(picture))
                #expect(a.lastOutcome?.deletedLocally.isEmpty == true)
                #expect(a.lastOutcome?.reaped.isEmpty == true)
                _ = try await a.pass(openWritings: { nil })
                #expect(a.lastOutcome?.deletionsNotCarriedOut.isEmpty == true)
                #expect(store.downloads(of: picture) == downloads)
                #expect(try Data(contentsOf: pictureFolder(a).appendingPathComponent("sun.png")) == draft)
            }
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + LampSyncLibraryManifest.tombstoneLifetime + 1) {
                // Even after the manifest prunes the tombstone, the ledger still owns cleanup.
                _ = try await a.pass(openWritings: { nil })
                #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: picture) == nil)
                _ = try await a.pass(openWritings: { [] })
                #expect(!FileManager.default.fileExists(atPath: pictureFolder(a).path))
            }
        }
    }

    @Test(arguments: [true, false])
    func anUnsafePictureRootKeepsTheRecord(linked: Bool) async throws {
        try await withClients { a, b, _ in
            try await publishPictures(a)
            _ = try await b.pass(openWritings: { [] })
            try await b.library.deletePersonalDevotional(id: "w")
            _ = try await b.pass(openWritings: { [] })
            let root = pictureFolder(a).deletingLastPathComponent()
            let saved = root.deletingLastPathComponent().appendingPathComponent("saved")
            try FileManager.default.moveItem(at: root, to: saved)
            if linked {
                try FileManager.default.createSymbolicLink(at: root, withDestinationURL: saved)
            } else {
                // A regular file at the root makes enumeration fail even with full permissions.
                try draft.write(to: URL(fileURLWithPath: root.path))
            }
            _ = try await a.pass(openWritings: { [] })
            #expect(a.record(picture) != nil)
            #expect(a.lastOutcome?.deletionsNotCarriedOut.contains(picture) == true)
        }
    }

    @Test func anEditableWritingSweepsOnlyItsModulesMembers() async throws {
        try await withClients { a, _, store in
            try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            let here = "WritingMedia/study/w/sun.png"
            let away = "WritingMedia/away/w/sun.png"
            let manifest = try LampSyncLibraryManifest().recordingWrite(away, revision: "other", replacing: nil, at: 1)
            try await store.seed(.init(manifest: manifest))
            try await publishPictures(a, module: "study")
            try #require(store.body(at: here) == draft)
            try await a.library.deleteEditableModuleWriting(moduleID: "study", id: "w")
            _ = try await a.pass(openWritings: { [] })
            #expect(store.body(at: here) == nil)
            #expect(a.lastOutcome?.reaped.contains(here) == true)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: away)?.isMember == true)
        }
    }

    @Test func aPictureAHeldWritingNamesOutlivesTheTombstone() async throws {
        try await withClients { a, _, store in
            let stray = "WritingMedia/writing/w/stray.png"
            let manifest = try LampSyncLibraryManifest().removing(picture, at: deletion, revision: nil)
                .removing(stray, at: deletion, revision: nil)
            try await store.seed(.init(manifest: manifest))
            try FileManager.default.createDirectory(at: pictureFolder(a), withIntermediateDirectories: true)
            try edit.write(to: pictureFolder(a).appendingPathComponent("stray.png"))
            try await publishPictures(a)
            #expect(store.body(at: picture) == draft)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: picture)?.isMember == true)
            #expect(a.lastOutcome?.uploaded.contains(picture) == true)
            #expect(store.body(at: stray) == nil && store.downloads(of: stray) == 0)
        }
    }

    @Test func removingAWholeEditableModuleLeavesItsPicturesOnTheServer() async throws {
        try await withClients { a, b, store in
            for client in [a, b] {
                try await client.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            }
            try await publishPictures(a, module: "study")
            _ = try await b.pass(openWritings: { [] })
            try #require(try await b.library.heldWriting(id: "w") != nil)
            let path = "WritingMedia/study/w/sun.png"
            let before = store.downloads(of: path)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModule(id: "study")
                _ = try await a.pass(openWritings: { [] })
                _ = try await b.pass(openWritings: { [] })
            }
            #expect(try await b.library.editableModule(id: "study") == nil)
            #expect(store.body(at: path) == draft)
            #expect(b.lastResult?.manifest.entry(at: path)?.isMember == true)
            #expect(store.downloads(of: path) == before)
        }
    }

    @Test func anInstalledWritingHoldsTheSharedPictureFolder() async throws {
        try await withClients { a, b, store in
            try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await publishPictures(a, module: "study")
            _ = try await b.pass(openWritings: { [] })
            let sun = pictureFolder(b).appendingPathComponent("sun.png")
            try #require(try Data(contentsOf: sun) == draft)
            try #require(try await b.library.heldWritingIDs().isEmpty)
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "W", at: deletion)
            let before = store.downloads(of: "WritingMedia/study/w/sun.png")
            try await b.library.mergePersonalDeletionLedger(ledger)
            _ = try await b.pass(openWritings: { [] })
            #expect(FileManager.default.fileExists(atPath: sun.path))
            #expect(store.downloads(of: "WritingMedia/study/w/sun.png") == before)
            #expect(store.body(at: "WritingMedia/study/w/sun.png") == draft)
        }
    }

    @Test func aStaleInstalledWritingCannotRestoreDeletedPictures() async throws {
        try await withClients { a, b, store in
            try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await publishPictures(a, module: "study")
            _ = try await b.pass(openWritings: { [] })
            try #require(try await b.library.heldWritingIDs().isEmpty)
            let names = ["sun.png", "moon.png"]
            for name in names {
                try #require(FileManager.default.fileExists(atPath: pictureFolder(b).appendingPathComponent(name).path))
            }
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModuleWriting(moduleID: "study", id: "w")
            }
            for client in [a, b, a] {
                _ = try await client.pass(openWritings: { [] })
                for name in names {
                    #expect(store.body(at: "WritingMedia/study/w/\(name)") == nil)
                }
                if client === b { #expect(b.lastOutcome?.uploaded.isEmpty == true) }
            }
            for client in [b, a] {
                #expect(try await client.pass(openWritings: { [] }).isEmpty)
                let quiet = try #require(client.lastOutcome)
                #expect(quiet.uploaded.isEmpty && quiet.installed.isEmpty && quiet.reconciled.isEmpty)
                #expect(quiet.deletedLocally.isEmpty && quiet.fetchedAgain.isEmpty)
                #expect(quiet.tombstoned.isEmpty && quiet.reaped.isEmpty && quiet.failures.isEmpty)
            }
        }
    }

    @Test func anUnreadableIncomingLedgerDefersNamedPictures() async throws {
        try await withClients { a, _, store in
            let manifest = try LampSyncLibraryManifest().removing(picture, at: deletion, revision: nil)
            try await store.seed(.init(personalDeletions: Data([0xff]), manifest: manifest))
            try await publishPictures(a)
            #expect(a.lastOutcome?.withheld.contains(picture) == true)
            #expect(store.body(at: picture) == nil)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: picture)?.isMember == false)
            #expect(store.body(at: secondPicture) == edit)
        }
    }

    @Test func anInstalledEntryKeepsOnlyTheLocalFolder() async throws {
        try await withClients { a, b, store in
            try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await publishPictures(a, module: "study")
            _ = try await b.pass(openWritings: { [] })
            try await confirmation { logged in
                _ = try await b.pass(log: { _, message, _ in
                    if message.hasSuffix("unrecorded but still claimed 0") { logged() }
                }, openWritings: { [] })
            }
            let sun = pictureFolder(b).appendingPathComponent("sun.png")
            let revision = try await store.write(fileAt: sun, to: picture, condition: .ifAbsent)
            _ = try await LampSyncSettingsStore.update(in: store) { bundle in
                bundle.manifest = try bundle.manifest.recordingWrite(picture, revision: revision, replacing: nil, at: 1)
            }
            var records = LampSyncFileRecords.load(fromLibraryAt: b.library.rootURL)
            records.recordInstall(picture, in: b.source, revision: revision)
            try records.save(toLibraryAt: b.library.rootURL)
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "W", at: deletion)
            try await b.library.mergePersonalDeletionLedger(ledger)
            _ = try await b.pass(openWritings: { [] })
            #expect(b.record(picture) != nil)
            #expect(try Data(contentsOf: sun) == draft)
            #expect(store.body(at: "WritingMedia/study/w/sun.png") == draft)
            #expect(store.body(at: picture) == nil)
            #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: picture)?.deletedAt == deletion)
            _ = try await b.pass(openWritings: { [] })
            #expect(b.lastOutcome?.deletionsNotCarriedOut.contains(picture) == true)
        }
    }

    @Test func anUnreadableInstalledWritingKeepsThePictureRecord() async throws {
        try await withClients { a, b, store in
            try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await publishPictures(a, module: "study")
            _ = try await b.pass(openWritings: { [] })
            let database = try #require(b.library.installedDatabaseURL(moduleID: "study"))
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "w", at: deletion)
            try await b.library.mergePersonalDeletionLedger(ledger)
            var records = LampSyncFileRecords.load(fromLibraryAt: b.library.rootURL)
            records.recordInstall(picture, in: b.source, revision: "old")
            try records.save(toLibraryAt: b.library.rootURL)
            _ = try await LampSyncSettingsStore.update(in: store) { bundle in
                bundle.manifest = try bundle.manifest.removing(picture, at: deletion, revision: "old")
            }
            try await confirmation { logged in
                try await LampLibrary.$logWritingCleanupFailure.withValue({ _ in logged() }) {
                    // The database can disappear after the inventory found the archive.
                    try await LampLibrary.$beforeScanningInstalledWritingIDs.withValue({
                        do { try FileManager.default.moveItem(at: database, to: database.appendingPathExtension("away")) }
                        catch { Issue.record(error) }
                    }) {
                        _ = try await b.pass(openWritings: { [] })
                    }
                }
            }
            #expect(FileManager.default.fileExists(atPath: pictureFolder(b).path))
            #expect(b.record(picture) != nil)
            #expect(b.lastOutcome?.deletionsNotCarriedOut.contains(picture) == true)
        }
    }

    @Test func anOldDeletionWithoutPicturesSkipsTheInstalledScan() async throws {
        try await withClients { a, b, _ in
            try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await a.library.savePersonalDevotional(.init(
                id: "other", moduleID: "study", moduleName: "Study", title: "Other", content: "Text"
            ))
            _ = try await a.pass(openWritings: { [] })
            _ = try await b.pass(openWritings: { [] })
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "w", at: deletion)
            try await b.library.mergePersonalDeletionLedger(ledger)
            try await confirmation(expectedCount: 0) { scanned in
                try await LampLibrary.$beforeScanningInstalledWritingIDs.withValue({ scanned() }) {
                    _ = try await b.pass(openWritings: { [] })
                }
            }
            // A matching local folder alone still needs the ownership check.
            try FileManager.default.createDirectory(at: pictureFolder(b), withIntermediateDirectories: true)
            try await confirmation { scanned in
                try await LampLibrary.$beforeScanningInstalledWritingIDs.withValue({ scanned() }) {
                    _ = try await b.pass(openWritings: { [] })
                }
            }
            #expect(!FileManager.default.fileExists(atPath: pictureFolder(b).path))
        }
    }

    @Test func aNewHeldRowProtectsPicturesAcrossCaseVariants() async throws {
        try await withClients { a, _, _ in
            let folder = pictureFolder(a)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let sun = folder.appendingPathComponent("sun.png")
            try draft.write(to: sun)
            // The row can arrive after the gather has already read its owners.
            try await a.library.savePersonalDevotional(.init(
                id: "W", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Dawn", content: "Text"
            ))
            let result = try await a.library.sweepWritingFiles(
                .init(libraryRoot: a.library.rootURL), deletedAt: ["w": deletion], held: [], inUse: [],
                asking: { [] }, members: [picture: 1], sweepPictures: true, recordedPictures: [], log: { _, _, _ in }
            )
            #expect(result.deletions.isEmpty)
            #expect(FileManager.default.fileExists(atPath: sun.path))
        }
    }

    @Test func aPendingChoiceKeepsTheOtherWritingsPicture() async throws {
        try await withClients { a, _, store in
            try await a.library.savePersonalDevotional(writing)
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            let payload = try LampSyncConflictPayload.encode(illustrated(text: "Other"))
            try await db.write { db in
                try db.execute(sql: """
                    INSERT INTO sync_conflicts (kind, id, detected, payload_json)
                    VALUES ('devotional', 'w', 1700000000, ?)
                    """, arguments: [payload])
            }
            try FileManager.default.createDirectory(at: pictureFolder(a), withIntermediateDirectories: true)
            try draft.write(to: pictureFolder(a).appendingPathComponent("sun.png"))
            let manifest = try LampSyncLibraryManifest().removing(picture, at: deletion, revision: nil)
            try await store.seed(.init(manifest: manifest))
            _ = try await a.pass(openWritings: { [] })
            #expect(store.body(at: picture) == draft)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: picture)?.isMember == true)
        }
    }

    @Test func noPicturesAreSweptWhenTheClientCannotSay() async throws {
        try await withClients { a, _, store in
            try await publishPictures(a)
            try await a.library.deletePersonalDevotional(id: "w")
            let result = try await LampSyncLibraryPass(
                library: a.library, store: store, source: a.source, preferenceSource: a.source,
                workspace: a.root.appendingPathComponent("pass"), defaults: a.defaults, defaultsDomain: a.suiteName,
                deviceName: "Test device", syncsWorkspaceFiles: false, openWritings: { nil }
            ).run()
            #expect(FileManager.default.fileExists(atPath: pictureFolder(a).path))
            #expect(store.body(at: picture) == draft)
            #expect(result.manifest.entry(at: picture)?.isMember == true)
        }
    }

    @Test func anOpenWritingKeepsItsPicturesUntilDiscarded() async throws {
        try await withClients { a, b, store in
            try await publishPictures(a)
            _ = try await b.pass(openWritings: { [] })
            try await b.library.deletePersonalDevotional(id: "w")
            _ = try await b.pass(openWritings: { [] })
            try #require(store.body(at: picture) == nil)
            _ = try await a.pass(openWritings: { ["W"] })
            try #require(try await a.library.heldWriting(id: "w") == nil)
            #expect(FileManager.default.fileExists(atPath: pictureFolder(a).appendingPathComponent("sun.png").path))
            #expect(store.body(at: picture) == nil)
            _ = try await a.pass(openWritings: { [] })
            #expect(!FileManager.default.fileExists(atPath: pictureFolder(a).path))
        }
    }

    @Test func aCancelledSweepKeepsAPicturesOwnQueuedDeletion() async throws {
        try await withClients { a, b, store in
            try await publishPictures(a)
            _ = try await b.pass(openWritings: { [] })
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await b.library.deletePersonalDevotional(id: "w")
                _ = try await b.pass(openWritings: { ["w"] })
            }
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
                try await a.library.savePersonalDevotional(illustrated(text: "Edited"))
            }
            try LampSyncRemovedModules.update(inLibraryAt: b.library.rootURL) {
                $0.record(secondPicture, at: deletion + 5_000)
            }
            store.beforeBundle = { _ = try await a.pass(openWritings: { [] }) }
            _ = try await b.pass(openWritings: { [] })
            try #require(store.beforeBundle == nil)
            #expect(store.body(at: picture) == draft)
            #expect(b.record(picture) != nil)
            #expect(store.body(at: secondPicture) == nil)
            #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: secondPicture)?.deletedAt == deletion + 5_000)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: b.library.rootURL).removedAt[secondPicture] == nil)
        }
    }

    private let verse = 1_001_001
    private let notePath = "NoteMedia/notes/1001001/sun.png"
    private let noteMedia = #"[{"id":"s","type":"image","filename":"sun.png"}]"#

    private func noteFolder(_ client: Client, _ reference: Int = 1_001_001) -> URL {
        client.library.rootURL.appendingPathComponent("Media/Notes/\(reference)", isDirectory: true)
    }

    private func attach(_ folder: URL, name: String = "sun.png") throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try draft.write(to: folder.appendingPathComponent(name))
    }

    private func publishNote(_ client: Client) async throws {
        try attach(noteFolder(client))
        try await client.library.setPersonalVerseNote(reference: verse, content: "Dawn", mediaJSON: noteMedia)
        _ = try await client.pass(openNotes: { .init() })
    }

    private func deleteNote(_ client: Client) async throws {
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            try await client.library.applyVerseNoteOperations([.delete(reference: verse)])
        }
    }

    @Test func deletingANoteRemovesItsPicturesEverywhere() async throws {
        try await withClients { a, b, store in
            let c = try Client(sharing: store)
            defer { c.remove() }
            try await publishNote(a)
            for client in [b, c] {
                _ = try await client.pass(openNotes: { .init() })
                try #require(try Data(contentsOf: noteFolder(client).appendingPathComponent("sun.png")) == draft)
            }
            try await deleteNote(b)
            try #require(!FileManager.default.fileExists(atPath: noteFolder(b).path))
            let downloads = store.downloads(of: notePath)
            _ = try await b.pass(openNotes: { .init() })
            #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.deletedAt == deletion)
            #expect(b.lastOutcome?.reaped.contains(notePath) == true)
            #expect(store.body(at: notePath) == nil)
            #expect(store.downloads(of: notePath) == downloads)
            for client in [a, c] {
                _ = try await client.pass(openNotes: { .init() })
                #expect(client.lastOutcome?.deletionsNotCarriedOut.isEmpty == true)
            }
            for client in [a, b, c] {
                #expect(!FileManager.default.fileExists(atPath: noteFolder(client).path))
                #expect(client.record(notePath) == nil)
                #expect(try await client.pass(openNotes: { .init() }).isEmpty)
                let quiet = try #require(client.lastOutcome)
                #expect(quiet.deletionsNotCarriedOut.isEmpty && quiet.fetchedAgain.isEmpty)
                #expect(quiet.uploaded.isEmpty && quiet.installed.isEmpty && quiet.reconciled.isEmpty)
                #expect(quiet.tombstoned.isEmpty && quiet.reaped.isEmpty && quiet.failures.isEmpty)
            }
        }
    }

    @Test func aPictureAHeldNoteNamesOutlivesTheTombstone() async throws {
        try await withClients { a, _, store in
            let stray = "NoteMedia/notes/1001001/stray.png"
            let manifest = try LampSyncLibraryManifest().removing(notePath, at: deletion, revision: nil)
                .removing(stray, at: deletion, revision: nil)
            try await store.seed(.init(manifest: manifest))
            try attach(noteFolder(a))
            try attach(noteFolder(a), name: "stray.png")
            let media = #"[{"id":"x","type":"image","filename":"lost.png"},{"id":"s","type":"image","filename":"sun.png"}]"#
            try await a.library.setPersonalVerseNote(reference: verse, content: "Held", mediaJSON: media)
            _ = try await a.pass(openNotes: { .init() })
            #expect(store.body(at: notePath) == draft)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.isMember == true)
            #expect(store.body(at: stray) == nil && store.downloads(of: stray) == 0)
        }
    }

    @Test func noNotePicturesAreSweptWithoutAnOpenSet() async throws {
        try await withClients { a, _, store in
            try await publishNote(a)
            try await deleteNote(a)
            try attach(noteFolder(a))
            // Omit openNotes so a change to the public default reaches this pass.
            let result = try await LampSyncLibraryPass(
                library: a.library, store: store, source: a.source, preferenceSource: a.source,
                workspace: a.root.appendingPathComponent("pass"), defaults: a.defaults, defaultsDomain: a.suiteName,
                deviceName: "Test device", syncsWorkspaceFiles: false, openWritings: { [] }
            ).run()
            #expect(FileManager.default.fileExists(atPath: noteFolder(a).path))
            #expect(result.manifest.entry(at: notePath)?.isMember == true)
            #expect(store.body(at: notePath) == draft)
        }
    }

    @Test func aPictureAttachedBeforeTheFirstSaveSurvivesAPass() async throws {
        try await withClients { a, _, store in
            try await deleteNote(a)
            try attach(noteFolder(a))
            _ = try await a.pass(openNotes: { .init(verses: [1_001_001]) })
            #expect(FileManager.default.fileExists(atPath: noteFolder(a).path))
            try await a.library.setPersonalVerseNote(reference: verse, content: "First", mediaJSON: noteMedia)
            _ = try await a.pass(openNotes: { .init() })
            #expect(store.body(at: notePath) == draft)
        }
    }

    @Test func aNotePutBackFromAnOpenPaneRestoresItsPictures() async throws {
        try await withClients { a, b, store in
            try await publishNote(a)
            _ = try await b.pass(openNotes: { .init() })
            try await deleteNote(b)
            _ = try await b.pass(openNotes: { .init() })
            try #require(store.body(at: notePath) == nil)
            _ = try await a.pass(openNotes: { .init(verses: [1_001_001]) })
            try #require(try await a.library.verseNotes(reference: verse).isEmpty)
            #expect(a.lastOutcome?.deletionsNotCarriedOut.contains(notePath) == true)
            #expect(a.record(notePath) != nil)
            try await a.library.setPersonalVerseNote(reference: verse, content: "Restored", mediaJSON: noteMedia)
            _ = try await a.pass(openNotes: { .init() })
            #expect(store.body(at: notePath) == draft)
            _ = try await b.pass(openNotes: { .init() })
            #expect(try Data(contentsOf: noteFolder(b).appendingPathComponent("sun.png")) == draft)
        }
    }

    @Test func aSaveAsThePaneClosesKeepsItsPictures() async throws {
        try await withClients { a, _, _ in
            try await deleteNote(a)
            try attach(noteFolder(a))
            let database = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            let result = try await a.library.sweepNotePictures(
                deletedAt: [verse: deletion], open: {
                    // A save can commit without the module lock as the pane closes.
                    do {
                        try database.write { db in
                            try db.execute(sql: """
                                INSERT INTO personal_notes
                                    (id, module_id, verse_id, book, chapter, verse, content, last_modified)
                                VALUES ('personal-notes:1001001', 'personal-notes', 1001001, 1, 1, 1, 'New', \(deletion / 1_000 + 1))
                                """)
                        }
                    } catch { Issue.record(error) }
                    return .init()
                }, members: [notePath: 1], recordedPictures: []
            )
            #expect(result.deletions.isEmpty)
            #expect(FileManager.default.fileExists(atPath: noteFolder(a).path))
        }
    }

    @Test func aClosedPaneIsSweptOnTheNextPass() async throws {
        try await withClients { a, _, store in
            try await publishNote(a)
            try await deleteNote(a)
            try attach(noteFolder(a))
            _ = try await a.pass(openNotes: { .init(verses: [1_001_001]) })
            try #require(FileManager.default.fileExists(atPath: noteFolder(a).path))
            try #require(store.body(at: notePath) == draft)
            try await confirmation { logged in
                _ = try await a.pass(log: { _, message, _ in
                    if message == "Note picture folders swept 1, unrecorded but still claimed 0" { logged() }
                }, openNotes: { .init() })
            }
            #expect(!FileManager.default.fileExists(atPath: noteFolder(a).path))
            #expect(store.body(at: notePath) == nil)
        }
    }

    @Test func aChapterHoldCoversEveryVerseInIt() async throws {
        try await withClients { a, _, _ in
            let verses = [1_001_000, verse, 1_001_002, 1_002_001]
            try await a.library.applyVerseNoteOperations(verses.map { .delete(reference: $0) })
            for ref in verses { try attach(noteFolder(a, ref)) }
            _ = try await a.pass(openNotes: { .init(chapters: [1_001]) })
            for ref in verses {
                #expect(FileManager.default.fileExists(atPath: noteFolder(a, ref).path) == (ref != 1_002_001))
            }
        }
    }

    @Test func anUnreadableLedgerSkipsBothPictureSweeps() async throws {
        try await withClients { a, b, store in
            try await publishNote(a)
            try await publishPictures(a)
            var stale = LampPersonalDeletionLedger()
            stale.recordDeletion(.devotional, "w", at: deletion - 20_000)
            stale.recordDeletion(.note, "personal-notes:1001001", at: deletion - 20_000)
            try await b.library.mergePersonalDeletionLedger(stale)
            try attach(pictureFolder(b), name: "local.png")
            try attach(noteFolder(b), name: "local.png")
            _ = try await LampSyncSettingsStore.update(in: store) { $0.personalDeletions = Data([0xff]) }
            _ = try await b.pass(openWritings: { [] }, openNotes: { .init() })
            for path in [picture, notePath] {
                #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
                #expect(store.body(at: path) == draft)
            }
            for folder in [pictureFolder(b), noteFolder(b)] {
                #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("local.png").path))
            }
        }
    }

    @Test func aNewNoteOnTheVerseKeepsTheFolder() async throws {
        try await withClients { a, b, store in
            try await publishNote(a)
            _ = try await b.pass(openNotes: { .init() })
            try await deleteNote(a)
            try await a.library.setPersonalVerseNote(reference: verse, content: "New")
            _ = try await a.pass(openNotes: { .init() })
            _ = try await b.pass(openNotes: { .init() })
            // A third device receives the presence before downloading the new row.
            let c = try Client(sharing: store)
            defer { c.remove() }
            try attach(noteFolder(c))
            try attach(noteFolder(c), name: "local.png")
            _ = try await c.pass(openNotes: { .init() })
            #expect(FileManager.default.fileExists(atPath: noteFolder(c).appendingPathComponent("local.png").path))
            // The new note need not name the picture to stop a whole-folder sweep.
            #expect(try await b.library.verseNotes(reference: verse).first?.content == "New")
            #expect(FileManager.default.fileExists(atPath: noteFolder(b).path))
            #expect(store.body(at: notePath) == draft)
            #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.isMember == true)
        }
    }

    @Test func aNoteWrittenAfterTheSweepKeepsItsNewPicture() async throws {
        try await withClients { a, b, store in
            try await publishNote(a)
            try await deleteNote(a)
            _ = try await a.pass(openNotes: { .init() })
            try #require(store.body(at: notePath) == nil)
            try attach(noteFolder(a), name: "new.png")
            try await a.library.setPersonalVerseNote(
                reference: verse, content: "New", mediaJSON: #"[{"id":"n","type":"image","filename":"new.png"}]"#
            )
            _ = try await a.pass(openNotes: { .init() })
            _ = try await b.pass(openNotes: { .init() })
            let new = "NoteMedia/notes/1001001/new.png"
            #expect(store.body(at: new) == draft)
            #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: new)?.isMember == true)
            #expect(try Data(contentsOf: noteFolder(b).appendingPathComponent("new.png")) == draft)
        }
    }

    @Test func aMovedNotesOldVerseIsSwept() async throws {
        try await withClients { a, b, store in
            try await publishNote(a)
            _ = try await b.pass(openNotes: { .init() })
            try attach(noteFolder(a, verse + 1))
            try await a.library.applyVerseNoteOperations([
                .save(reference: verse + 1, edit: .init(content: "Moved", mediaJSON: noteMedia)),
                .delete(reference: verse)
            ])
            _ = try await a.pass(openNotes: { .init() })
            // Check the mover before a receiver can repair a missed deletion.
            #expect(store.body(at: notePath) == nil)
            #expect(a.lastOutcome?.tombstoned.contains(notePath) == true)
            _ = try await b.pass(openNotes: { .init() })
            #expect(!FileManager.default.fileExists(atPath: noteFolder(b).path))
            #expect(store.body(at: "NoteMedia/notes/1001002/sun.png") == draft)
            #expect(try Data(contentsOf: noteFolder(b, verse + 1).appendingPathComponent("sun.png")) == draft)
        }
    }

    @Test func aStrayRowHoldsItsVersesFolder() async throws {
        try await withClients { a, _, _ in
            try await deleteNote(a)
            try attach(noteFolder(a))
            let stray = LampVerseNote(id: "stray", reference: verse, content: "Kept",
                                      lastModified: Date(timeIntervalSince1970: 1_000))
            try await a.library.plantVerseNote(stray, preserveLastModified: true)
            _ = try await a.pass(openNotes: { .init() })
            #expect(FileManager.default.fileExists(atPath: noteFolder(a).path))
        }
    }

    @Test func aSweptNotePictureIsDatedByItsNotesDeletion() async throws {
        try await withClients { a, b, store in
            try await publishNote(a)
            _ = try await b.pass(openNotes: { .init() })
            try await deleteNote(b)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 50_000) {
                _ = try await b.pass(openNotes: { .init() })
                #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.deletedAt == deletion)
                _ = try await a.pass(openNotes: { .init() })
                #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.deletedAt == deletion)
                #expect(a.lastOutcome?.tombstoned.contains(notePath) == false)
                // A later upload under the same deleted owner sets a higher floor.
                try attach(noteFolder(b))
                let url = noteFolder(b).appendingPathComponent("sun.png")
                let revision = try await store.write(fileAt: url, to: notePath, condition: .ifAbsent)
                _ = try await LampSyncSettingsStore.update(in: store) { bundle in
                    bundle.manifest = try bundle.manifest.recordingWrite(
                        notePath, revision: revision, replacing: nil, at: deletion + 100
                    )
                }
                _ = try await a.pass(openNotes: { .init() })
                #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.deletedAt == deletion + 101)
            }
        }
    }

    @Test(arguments: [true, false])
    func aNoteSweepRacingANewPresenceIsCancelled(presenceFirst: Bool) async throws {
        try await withClients { a, b, store in
            try await publishNote(a)
            _ = try await b.pass(openNotes: { .init() })
            try await deleteNote(b)
            _ = try await b.pass(openNotes: { .init(verses: [1_001_001]) })
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
                try await a.library.setPersonalVerseNote(reference: verse, content: "Edited", mediaJSON: noteMedia)
            }
            let first = presenceFirst ? a : b
            let retrying = presenceFirst ? b : a
            store.beforeBundle = { _ = try await first.pass(openNotes: { .init() }) }
            _ = try await retrying.pass(openNotes: { .init() })
            try #require(store.beforeBundle == nil)
            if presenceFirst {
                #expect(b.record(notePath) != nil)
                #expect(b.lastOutcome?.tombstoned.contains(notePath) == false)
                #expect(b.lastOutcome?.reaped.contains(notePath) == false)
            } else {
                #expect(b.lastOutcome?.reaped.contains(notePath) == true)
                _ = try await a.pass(openNotes: { .init() })
            }
            #expect(store.body(at: notePath) == draft)
            _ = try await b.pass(openNotes: { .init() })
            #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.isMember == true)
            #expect(try Data(contentsOf: noteFolder(b).appendingPathComponent("sun.png")) == draft)
        }
    }

    @Test func anUnreadableIncomingLedgerDefersNamedNotePictures() async throws {
        try await withClients { a, _, store in
            let manifest = try LampSyncLibraryManifest().removing(notePath, at: deletion, revision: nil)
            try await store.seed(.init(personalDeletions: Data([0xff]), manifest: manifest))
            try await publishNote(a)
            #expect(a.lastOutcome?.withheld.contains(notePath) == true)
            #expect(store.body(at: notePath) == nil)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.isMember == false)
        }
    }

    @Test func aPendingChoiceKeepsTheOtherNotesPicture() async throws {
        try await withClients { a, _, store in
            try await a.library.setPersonalVerseNote(reference: verse, content: "Here")
            let id = LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: verse)
            let payload = try LampSyncConflictPayload.encode(LampVerseNote(
                id: id, reference: verse, content: "Other", mediaJSON: noteMedia,
                lastModified: Date(timeIntervalSince1970: TimeInterval(deletion / 1_000 - 10))
            ))
            let database = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await database.write { db in
                try db.execute(sql: """
                    INSERT INTO sync_conflicts (kind, id, detected, payload_json)
                    VALUES ('note', ?, 1700000000, ?)
                    """, arguments: [id, payload])
            }
            try attach(noteFolder(a))
            let manifest = try LampSyncLibraryManifest().removing(notePath, at: deletion, revision: nil)
            try await store.seed(.init(manifest: manifest))
            _ = try await a.pass(openNotes: { .init() })
            #expect(store.body(at: notePath) == draft)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.isMember == true)
        }
    }

    private func publishModuleNote(_ a: Client, module: String) async throws -> URL {
        try await a.library.createEditableModule(kind: .notes, name: "Study", id: module, renamedAt: 1)
        let folder = a.library.rootURL.appendingPathComponent("Media/Notes/module-\(module)", isDirectory: true)
        try attach(folder)
        try await a.library.setPersonalVerseNote(
            reference: verse, moduleID: module, content: "Study", mediaJSON: noteMedia
        )
        _ = try await a.pass(openNotes: { .init() })
        return folder
    }

    @Test func aNotesModulesPicturesAreNeverSweptByAVerse() async throws {
        try await withClients { a, _, store in
            let module = String(verse)
            let path = "NoteMedia/\(module)/sun.png"
            let folder = try await publishModuleNote(a, module: module)
            try #require(store.body(at: path) == draft)
            let other = "NoteMedia/study/\(verse)/sun.png"
            _ = try await LampSyncSettingsStore.update(in: store) { bundle in
                bundle.manifest = try bundle.manifest.recordingWrite(other, revision: "other", replacing: nil, at: 1)
            }
            try await deleteNote(a)
            try attach(noteFolder(a))
            _ = try await a.pass(openNotes: { .init() })
            #expect(!FileManager.default.fileExists(atPath: noteFolder(a).path))
            #expect(try Data(contentsOf: folder.appendingPathComponent("sun.png")) == draft)
            #expect(store.body(at: path) == draft)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: other)?.isMember == true)
            #expect(LampSyncLocalDeletion.target(of: other) == .unsupported)
        }
    }

    @Test func notePicturesTheLedgerDoesNotRecordAreStillClaimed() async throws {
        try await withClients { a, _, store in
            try attach(noteFolder(a))
            let file = noteFolder(a).appendingPathComponent("sun.png")
            let revision = try await store.write(fileAt: file, to: notePath, condition: .ifAbsent)
            let manifest = try LampSyncLibraryManifest().recordingWrite(notePath, revision: revision, replacing: nil, at: 1)
            try await store.seed(.init(manifest: manifest))
            var records = LampSyncFileRecords()
            records.recordInstall(notePath, in: a.source, revision: revision, digest: try LampSyncContentRevision.digest(forFileAt: file))
            try records.save(toLibraryAt: a.library.rootURL)
            var ledger = LampPersonalDeletionLedger()
            for key in ["study:1001001", "personal-notes:01001001", "personal-notes:+1001001",
                        "Personal-notes:1001001", "personal-notes:1001002"] {
                ledger.recordDeletion(.note, key, at: deletion)
            }
            try await a.library.mergePersonalDeletionLedger(ledger)
            try await confirmation { logged in
                _ = try await a.pass(log: { _, message, _ in
                    if message == "Note picture folders swept 0, unrecorded but still claimed 1" { logged() }
                }, openNotes: { .init() })
            }
            #expect(FileManager.default.fileExists(atPath: file.path))
            #expect(store.downloads(of: notePath) == 0)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notePath)?.isMember == true)
        }
    }

    @Test func deletingAnEditableModulesLastNoteDownloadsNothing() async throws {
        try await withClients { a, _, store in
            let folder = try await publishModuleNote(a, module: "study")
            let path = "NoteMedia/study/sun.png"
            try #require(store.body(at: path) == draft)
            let before = store.downloads(of: path)
            try await a.library.setPersonalVerseNote(reference: verse, moduleID: "study", content: "")
            #expect(FileManager.default.fileExists(atPath: folder.path))
            _ = try await a.pass(openNotes: { .init() })
            #expect(store.downloads(of: path) == before)
            #expect(a.lastOutcome?.fetchedAgain.isEmpty == true)
            #expect(try Data(contentsOf: folder.appendingPathComponent("sun.png")) == draft)
            try await a.library.deleteEditableModule(id: "study")
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }
    }

    @Test func aPictureFolderThatReturnsBeforeCommitKeepsItsRecord() async throws {
        try await withClients { a, b, store in
            try await publishNote(a)
            _ = try await b.pass(openNotes: { .init() })
            try await deleteNote(b)
            _ = try await b.pass(openNotes: { .init() })
            try await a.library.setPersonalVerseNote(reference: verse + 1, content: "New")
            store.beforeBundle = { try attach(noteFolder(a)) }
            _ = try await a.pass(openNotes: { .init() })
            try #require(store.beforeBundle == nil)
            #expect(a.record(notePath) != nil)
            #expect(a.lastOutcome?.deletionsNotCarriedOut.contains(notePath) == true)
        }
    }

    @Test func aDeletedOwnerLosesPicturesWithNoSyncRecord() async throws {
        try await withClients { a, _, _ in
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "w", at: deletion)
            ledger.recordDeletion(.note, "personal-notes:1001001", at: deletion)
            try await a.library.mergePersonalDeletionLedger(ledger)
            // An attachment can arrive before its manifest entry, without a file record.
            try attach(pictureFolder(a))
            try attach(noteFolder(a))
            try #require(a.record(picture) == nil && a.record(notePath) == nil)
            _ = try await a.pass(openWritings: { [] }, openNotes: { .init() })
            #expect(!FileManager.default.fileExists(atPath: pictureFolder(a).path))
            #expect(!FileManager.default.fileExists(atPath: noteFolder(a).path))
        }
    }

    private func documents(_ client: Client) -> LampWritingDocumentStore {
        LampWritingDocumentStore(rootURL: client.documentsRoot)
    }

    private func date(_ client: Client, at time: Int64) throws {
        let url = try documents(client).url(writingID: "w", name: "outline.md")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: Double(time) / 1_000)], ofItemAtPath: url.path
        )
    }

    private func write(_ client: Client, _ body: Data, replacing old: Data? = nil, at time: Int64) throws {
        try #require(try documents(client).write(body, writingID: "w", name: "outline.md", replacing: old))
        try date(client, at: time)
    }

    private func remove(_ client: Client, at time: Int64) throws {
        try documents(client).remove(writingID: "w", name: "outline.md")
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(path, at: time) }
    }

    private func publish(_ client: Client) async throws {
        try write(client, draft, at: deletion - 20_000)
        _ = try await client.pass()
        try #require(client.store.body(at: path) == draft)
        try #require(client.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: draft))
    }

    private func deleteFromServer(_ client: Client) async throws {
        try remove(client, at: deletion)
        _ = try await client.pass()
        try #require(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion)
        try #require(client.store.body(at: path) == nil)
    }

    private func makeAgain(_ client: Client, at time: Int64) throws {
        try remove(client, at: deletion - 5_000)
        try write(client, draft, at: time)
    }

    private func expectRestored(_ client: Client, _ body: Data) throws {
        #expect(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
        #expect(client.store.body(at: path) == body)
        #expect(try documents(client).documents(writingID: "w").map(\.name) == ["outline.md"])
        #expect(try documents(client).documents(writingID: "w").map(\.data) == [body])
    }

    @Test func aDocumentMadeAgainWithTheSameBytesIsKeptBesideAnEditElsewhere() async throws {
        try await withClients { a, b, store in
            store.onUpload = { try remove(a, at: deletion - 5_000) }
            try await publish(a)
            try write(a, draft, at: deletion + 1_000)
            _ = try await b.pass()
            try write(b, edit, replacing: draft, at: deletion + 2_000)
            _ = try await b.pass()
            try #require(store.body(at: path) == edit)

            _ = try await a.pass()
            let held = try documents(a).documents(writingID: "w")
            #expect(held.first { $0.name == "outline.md" }?.data == edit)
            #expect(held.filter { $0.name != "outline.md" }.map(\.data) == [draft])
            _ = try await a.pass()
            let members = try #require(a.lastOutcome?.written?.bundle.manifest.members)
            let paths = members.map(\.path).filter { LampSyncFolderLayout.kind(of: $0) == .writingDocument }
            #expect(paths.contains(path))
            #expect(Set(paths.compactMap { store.body(at: $0) }) == [draft, edit])
        }
    }

    @Test func aDocumentWrittenAfterItsDeletionTakesItsNameBack() async throws {
        try await withClients { a, _, _ in
            try await publish(a)
            try await deleteFromServer(a)
            try write(a, edit, at: deletion + 1_000)
            _ = try await a.pass()
            try expectRestored(a, edit)
        }
    }

    @Test func aDownloadedCopyIsNotDatedByItsArrival() async throws {
        try await withClients { a, b, store in
            try await publish(b)
            _ = try await a.pass()
            try #require(a.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: draft))
            try await deleteFromServer(b)
            try date(a, at: deletion + 1_000)
            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally.contains(path) == true)
            #expect(try documents(a).documents(writingID: "w").isEmpty)
            #expect(store.body(at: path) == nil)
        }
    }

    /// Nothing says that they were ever shared, so both come back, once.
    @Test(arguments: [false, true])
    func withRecordsUnreadableADocumentAndItsMarksComeBackOnce(madeAgain: Bool) async throws {
        try await withClients { a, b, store in
            let marks = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try LampWritingReviewStore(rootURL: b.library.rootURL).save(
                LampWritingReview(writingID: "w", document: "outline.md")
            )
            try await publish(b)
            _ = try await a.pass()
            try #require(a.record(marks)?.uploadedDigest != nil)
            try await deleteFromServer(b)
            try #require(store.body(at: marks) == nil)
            if madeAgain {
                try makeAgain(a, at: deletion + 1_000)
            } else {
                try date(a, at: deletion + 1_000)
            }
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: Double(deletion) / 1_000 + 2)],
                ofItemAtPath: a.library.rootURL.appendingPathComponent(marks).path
            )
            try Data("broken".utf8).write(to: LampSyncFileRecords.url(inLibraryAt: a.library.rootURL))

            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally == [])
            for kept in [path, marks] { #expect(store.body(at: kept) != nil) }
            _ = try await a.pass()
            #expect(a.lastOutcome?.uploaded == [] && a.lastOutcome?.deletedLocally == [])

            _ = try await b.pass()
            try remove(b, at: deletion + 10_000)
            for client in [b, a] { _ = try await client.pass() }
            let taken = a.lastOutcome?.deletedLocally ?? []
            #expect(taken.contains(path) && taken.contains(marks))
            for gone in [path, marks] { #expect(store.body(at: gone) == nil) }
        }
    }

    @Test func aDocumentMadeAgainOutlivesAnEarlierDeletionElsewhere() async throws {
        try await withClients { a, b, _ in
            try await publish(a)
            _ = try await b.pass()
            try await deleteFromServer(b)
            try makeAgain(a, at: deletion + 1_000)
            _ = try await a.pass()
            try expectRestored(a, draft)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
            try await a.expectQuietPass()
        }
    }

    @Test func aDocumentMadeAgainBeforeALaterDeletionIsKeptAsACopy() async throws {
        try await withClients { a, b, store in
            try await publish(a)
            _ = try await b.pass()
            try makeAgain(a, at: deletion - 1_000)
            try await deleteFromServer(b)
            _ = try await a.pass()
            let held = try documents(a).documents(writingID: "w")
            #expect(held.map(\.data) == [draft])
            #expect(!held.contains { $0.name == "outline.md" })
            #expect(store.body(at: path) == nil)
            #expect(a.lastOutcome?.deletedLocally.contains(path) == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
        }
    }

    @Test func aFailedPassStillKnowsTheDocumentWasMadeAgain() async throws {
        try await withClients { a, _, store in
            try await publish(a)
            try makeAgain(a, at: deletion + 1_000)
            store.onUpload = { throw CocoaError(.fileWriteUnknown) }
            _ = try await a.pass()
            try #require(a.lastOutcome?.failures.contains { $0.hasPrefix("\(path): ") } == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == deletion - 5_000)
            _ = try await a.pass()
            #expect(a.lastOutcome?.uploaded.contains(path) == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
            try await a.expectQuietPass()
        }
    }

    @Test func aFailedMergeKeepsTheRemovalUntilBothBodiesAreSafe() async throws {
        try await withClients { a, b, store in
            try await publish(a)
            _ = try await b.pass()
            try makeAgain(a, at: deletion + 1_000)
            try write(b, edit, replacing: draft, at: deletion + 2_000)
            _ = try await b.pass()
            store.beforeDownload(path) { throw CocoaError(.fileReadUnknown) }
            _ = try await a.pass()
            try #require(a.lastOutcome?.failures.isEmpty == false)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == deletion - 5_000)
            _ = try await a.pass()
            #expect(Set(try documents(a).documents(writingID: "w").map(\.data)) == [draft, edit])
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
        }
    }

    @Test func aDocumentDeletedAgainDuringThePassStillGoes() async throws {
        try await withClients { a, _, store in
            try await publish(a)
            try makeAgain(a, at: deletion + 1_000)
            store.onUpload = { try remove(a, at: deletion + 2_000) }
            _ = try await a.pass()
            try #require(a.lastOutcome?.uploaded.contains(path) == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == deletion + 2_000)
            _ = try await a.pass()
            #expect(a.lastOutcome?.tombstoned.contains(path) == true)
            #expect(store.body(at: path) == nil)
            #expect(try documents(a).documents(writingID: "w").isEmpty)
        }
    }

    @Test func marksComeBackWithTheirDocument() async throws {
        try await withClients { a, b, store in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            try reviews.save(marks)
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try await publish(a)
            let bytes = try #require(store.body(at: reviewPath))
            _ = try await b.pass()
            try await deleteFromServer(b)
            try #require(store.body(at: reviewPath) == nil)
            try write(a, edit, replacing: draft, at: deletion + 1_000)
            _ = try await a.pass()
            try expectRestored(a, edit)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: reviewPath)?.isMember == true)
            #expect(store.body(at: reviewPath) == bytes)
            #expect(try reviews.review(writingID: "w", document: "outline.md").marks == marks.marks)
        }
    }

    @Test(arguments: [false, true])
    func aDocumentMadeAgainKeepsOnlyMarksStillHere(marksHeld: Bool) async throws {
        try await withClients { a, _, store in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try reviews.save(marks)
            try await publish(a)
            let bytes = try #require(store.body(at: reviewPath))
            try makeAgain(a, at: deletion + 1_000)
            if !marksHeld { try reviews.remove(writingID: "w", document: "outline.md") }
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) {
                $0.record(reviewPath, at: deletion - 5_000)
            }

            _ = try await a.pass()
            #expect(a.lastOutcome?.tombstoned.contains(reviewPath) == !marksHeld)
            #expect(store.body(at: reviewPath) == (marksHeld ? bytes : nil))
            #expect(try reviews.review(writingID: "w", document: "outline.md").marks == (marksHeld ? marks.marks : []))
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[reviewPath] == nil)
        }
    }

    @Test(arguments: [false, true])
    func anUploadFinishingAfterDeletionDoesNotRestoreOldMarks(pending: Bool) async throws {
        try await withClients { a, _, store in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try reviews.save(marks)
            try await publish(a)
            var records = LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL)
            try write(a, edit, replacing: draft, at: deletion - 1_000)
            store.onUpload = {
                try remove(a, at: deletion)
                try reviews.remove(writingID: "w", document: "outline.md")
                try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) {
                    $0.record(reviewPath, at: deletion)
                }
            }
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) { try await a.pass() }
            let entry = try #require(a.lastOutcome?.written?.bundle.manifest.entry(at: path))
            let revision = try #require(entry.revision)
            if pending {
                // The server can take the bundle before this device saves its confirmation.
                records.recordUpload(
                    path, in: a.source, digest: LampSyncContentRevision.digest(for: edit), revision: revision
                )
                try records.save(toLibraryAt: a.library.rootURL)
            }
            try #require(a.record(path)?.effectiveRevision == revision)
            let written = try #require(entry.presentSince)
            try #require(written > deletion)
            try #require(store.body(at: reviewPath) != nil)
            try write(a, draft, at: deletion + 2_000)

            _ = try await a.pass()
            #expect(store.body(at: path) == draft)
            #expect(a.lastOutcome?.tombstoned.contains(reviewPath) == true)
            #expect(store.body(at: reviewPath) == nil)
            #expect(try reviews.review(writingID: "w", document: "outline.md").marks.isEmpty)
        }
    }

    @Test func anUploadMissingFromTheManifestDoesNotRestoreOldMarks() async throws {
        try await withClients { a, _, store in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try reviews.save(marks)
            try await publish(a)
            let installed = try #require(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.revision)
            try write(a, edit, replacing: draft, at: deletion - 1_000)
            store.rejectBundle = true
            await #expect(throws: Store.BundleFailure.self) { try await a.pass() }
            store.rejectBundle = false
            let pending = try #require(a.record(path)?.pendingRevision)
            try #require(a.record(path)?.installedRevision == installed)
            try #require(!LampSyncConditionalWrite.namesSameRevision(installed, pending))
            try #require(store.body(at: path) == edit)

            try remove(a, at: deletion)
            try reviews.remove(writingID: "w", document: "outline.md")
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) {
                $0.record(reviewPath, at: deletion)
            }
            try write(a, draft, at: deletion + 2_000)

            _ = try await a.pass()
            #expect(store.body(at: path) == draft)
            #expect(a.lastOutcome?.tombstoned.contains(reviewPath) == true)
            #expect(store.body(at: reviewPath) == nil)
            #expect(try reviews.review(writingID: "w", document: "outline.md").marks.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func aLaterEditKeepingTheNameKeepsItsMarks(clockBehind: Bool) async throws {
        try await withClients { a, b, store in
            let reviewsA = LampWritingReviewStore(rootURL: a.library.rootURL)
            let reviewsB = LampWritingReviewStore(rootURL: b.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try #require(!marks.marks.isEmpty)
            try reviewsA.save(marks)
            try await publish(a)
            let bytes = try #require(store.body(at: reviewPath))
            _ = try await b.pass()
            try #require(try reviewsB.review(writingID: "w", document: "outline.md").marks == marks.marks)

            try remove(a, at: deletion)
            try reviewsA.remove(writingID: "w", document: "outline.md")
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) {
                $0.record(reviewPath, at: deletion)
            }
            let now = clockBehind ? deletion - 2_000 : deletion + 2_000
            try write(b, edit, replacing: draft, at: now - 1_000)
            _ = try await LampLibrary.$fixedMilliseconds.withValue(now) { try await b.pass() }
            let entry = try #require(b.lastOutcome?.written?.bundle.manifest.entry(at: path))
            let written = try #require(entry.presentSince)
            let revision = try #require(a.record(path)?.effectiveRevision)
            let remote = try #require(entry.revision)
            try #require(!LampSyncConditionalWrite.namesSameRevision(remote, revision))
            try #require(clockBehind ? written < deletion : written > deletion)
            try write(a, draft, at: deletion + 3_000)

            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 4_000) { try await a.pass() }
            let held = try documents(a).documents(writingID: "w")
            #expect(held.first { $0.name == "outline.md" }?.data == edit)
            #expect(held.filter { $0.name != "outline.md" }.map(\.data) == [draft])
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: reviewPath)?.isMember == true)
            #expect(store.body(at: reviewPath) == bytes)
            _ = try await b.pass()
            #expect(try reviewsB.review(writingID: "w", document: "outline.md").marks == marks.marks)
        }
    }

    @Test func onlyUnsentMarksOfAHeldDocumentGetTheirOwnDate() async throws {
        try await withClients { a, _, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            try write(a, draft, at: deletion)
            let held = try files.documents.held()
            let document = try #require(held[path])
            let marks = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            let reviews = LampWritingReviewStore(rootURL: a.root)
            try reviews.save(LampWritingReview(writingID: "w", document: "outline.md"))
            try reviews.save(LampWritingReview(writingID: "w"))
            let url = try reviews.url(writingID: "w", document: "outline.md")
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_250)], ofItemAtPath: url.path
            )
            var gathered = LampSyncBundlePass.Gathered()
            gathered.local = LampSyncLocalFiles.describe(
                LampSyncLocalFiles.writingReviews(inLibraryAt: reviews.rootURL)
            ).files
            try #require(gathered.local.count == 2)
            let staged = a.root.appendingPathComponent("staged")
            try draft.write(to: staged)
            gathered.local.append(.init(path: path, kind: .writingDocument, url: staged,
                                        digest: LampSyncContentRevision.digest(for: draft)))
            var agreed = LampSyncFileRecords()
            agreed.recordInstall(path, in: a.source, revision: "1", digest: LampSyncContentRevision.digest(for: draft))
            // A later edit belongs to the next pass. Only the staged bytes
            // can tell this pass whether it has an edit to send.
            try edit.write(to: document)
            func dates() -> [String: Int64] {
                files.savedAt(for: gathered, heldDocuments: held, agreed: agreed, source: a.source)
            }
            #expect(dates() == [marks: 1_250_000])
            agreed.recordInstall(marks, in: a.source, revision: "2",
                                 digest: try LampSyncContentRevision.digest(forFileAt: url))
            #expect(dates().isEmpty)
            agreed = LampSyncFileRecords()
            gathered.deletedLocally[path] = deletion
            #expect(dates().isEmpty)
        }
    }

    private func failedSweep(_ c: Client, in store: Store, at time: Int64) async throws {
        _ = try await LampSyncSettingsStore.update(in: store) { bundle in
            var ledger = LampSyncBundleLedgers.personalDeletions(in: bundle) ?? .init()
            ledger.recordDeletion(.devotional, "w", at: time)
            bundle.personalDeletions = try ledger.encoded()
        }
        store.rejectBundle = true
        defer { store.rejectBundle = false }
        await #expect(throws: Store.BundleFailure.self) { try await c.pass(syncsWorkspaceFiles: true) }
        try #require(try await c.library.heldWriting(id: "w") == nil)
    }

    private var writing: LampDevotional {
        let mine = LampPersonalModule.writing
        return .init(id: "w", moduleID: mine.id, moduleName: mine.name, title: "Dawn", content: "Words")
    }

    @Test func aDeckDeletionPublishedLateIsOutlived() async throws {
        try await withClients { b, c, store in
            let time: Int64 = 1_700_000_000_000
            try await LampLibrary.$fixedMilliseconds.withValue(time - 10_000) {
                try await b.library.savePersonalDevotional(writing)
                var deck = LampPresentationDeck(title: "Dawn", slides: [
                    .init(layout: .scripture, blocks: [.init(kind: .title, text: "Dawn")])
                ])
                deck.source = .init(kind: .writing, id: "w")
                let path = try LampSyncFolderLayout.deckPath(deckID: deck.id)
                let decks = LampPresentationDeckStore(rootURL: b.library.rootURL)
                let url = try decks.save(deck)
                let old = Date(timeIntervalSince1970: 1_600_000_000)
                try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
                _ = try await b.pass()
                _ = try await c.pass()
                let other = LampPresentationDeckStore(rootURL: c.library.rootURL)
                try #require(try other.decks().map(\.id) == [deck.id])
                let copy = try other.save(deck)
                try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: copy.path)
                try await failedSweep(c, in: store, at: time)
                try #require(try other.decks().isEmpty)
                try #require(try LampPresentationDeckSync.deletions(in: c.library.rootURL).deletedAt[deck.id] != nil)
                try await restoreWriting(b, at: time + 2_000)
                try #require(b.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
                _ = try await c.pass()
                try #require(c.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == false)
                _ = try await b.pass()
                #expect(try decks.decks().map(\.id) == [deck.id])
                #expect(store.body(at: path) != nil)
            }
        }
    }

    private func restoreWriting(_ b: Client, at time: Int64) async throws {
        try await LampLibrary.$fixedMilliseconds.withValue(time) {
            try await b.library.deletePersonalDevotional(id: "w")
            try await b.library.savePersonalDevotional(writing)
            _ = try await b.pass()
        }
    }

    @Test func deletingAModuleWritingDuringGatherDoesNotRedateItsDocuments() async throws {
        try await withClients { a, b, store in
            // Inventory reads the wall clock even when the library clock is fixed.
            let time = Int64(Date().timeIntervalSince1970 * 1_000) - 60_000
            try await LampLibrary.$fixedMilliseconds.withValue(time - 10_000) {
                for client in [a, b] {
                    try await client.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
                }
                try await a.library.savePersonalDevotional(.init(
                    id: "w", moduleID: "study", moduleName: "Study", title: "Dawn", content: "Words"
                ))
                try write(a, draft, at: time - 20_000)
                _ = try await a.pass(syncsWorkspaceFiles: true)
                _ = try await b.pass(syncsWorkspaceFiles: true)
            }
            try #require(try documents(b).documents(writingID: "w").map(\.data) == [draft])
            try await LampLibrary.$fixedMilliseconds.withValue(time + 2_000) {
                try await b.library.savePersonalDevotional(.init(
                    id: "w", moduleID: "study", moduleName: "Study", title: "Dawn", content: "Edited"
                ))
            }
            // Force a bundle write even if this pass defers the sweep.
            try documents(a).write(edit, writingID: "other", name: "notes.md", replacing: nil)
            // Inspect before the successful bundle write can clear the queue.
            store.beforeBundle = {
                let queue = LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL)
                #expect((queue.removedAt[path] ?? .min) <= time)
            }
            try await LampLibrary.$fixedMilliseconds.withValue(time) {
                _ = try await a.pass(syncsWorkspaceFiles: true, whileGathering: {
                    do { try await a.library.deleteEditableModuleWriting(moduleID: "study", id: "w") }
                    catch { Issue.record(error) }
                })
            }
            try #require(store.beforeBundle == nil)
            let ledger = try await a.library.personalDeletionLedger()
            try #require(ledger.entry(.devotional, "w")?.deletedAt == time)
            let first = try #require(a.lastOutcome?.written?.bundle)
            if let stamp = first.manifest.entry(at: path)?.deletedAt {
                #expect(stamp <= time)
                #expect(LampSyncBundleLedgers.personalDeletions(in: first)?.entry(.devotional, "w")?.deletedAt == time)
            }
            _ = try await b.pass(syncsWorkspaceFiles: true)
            #expect(try documents(b).documents(writingID: "w").map(\.data) == [draft])
            _ = try await a.pass(syncsWorkspaceFiles: true)
            _ = try await b.pass(syncsWorkspaceFiles: true)
            try expectRestored(b, draft)
        }
    }

    @Test func deletingAModuleLeavesTrackedDocumentsForTheNextSweep() async throws {
        try await withClients { a, _, store in
            try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await a.library.savePersonalDevotional(.init(
                id: "w", moduleID: "study", moduleName: "Study", title: "Dawn", content: "Words"
            ))
            try await publish(a)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModule(id: "study")
            }
            #expect(try documents(a).documents(writingID: "w").map(\.data) == [draft])
            _ = try await a.pass(syncsWorkspaceFiles: true)
            #expect(try documents(a).documents(writingID: "w").isEmpty)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion)
            #expect(store.body(at: path) == nil)
        }
    }

    @Test func carryingADocumentRemovalRefreshesTheWritingLedger() async throws {
        try await withClients { a, _, _ in
            try await a.library.savePersonalDevotional(writing)
            try await publish(a)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                _ = try await a.pass(whileGathering: {
                    do {
                        try await a.library.deletePersonalDevotional(id: "w")
                        try remove(a, at: deletion)
                    } catch { Issue.record(error) }
                })
            }
            let bundle = try #require(a.lastOutcome?.written?.bundle)
            try #require(bundle.manifest.entry(at: path)?.isMember == false)
            #expect(LampSyncBundleLedgers.personalDeletions(in: bundle)?.entry(.devotional, "w")?.deletedAt == deletion)
        }
    }

    @Test func aHeldWritingUsesTheLatestDeletionOfAnyMatchingSpelling() throws {
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, "W", at: deletion)
        ledger.recordDeletion(.devotional, "w", at: deletion - 1)
        ledger.recordDeletion(.devotional, "other", at: deletion + 1)
        let keeps = LampSyncWritingFiles.Keeps(held: ["w"], ledger: ledger)
        #expect(keeps.deletion(of: "w") == deletion)
        #expect(keeps.deletion(of: "other") == nil)
        let manifest = try LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)
        var files = LampSyncBundlePass.Gathered()
        files.local = [.init(path: path, kind: .writingDocument, url: FileManager.default.temporaryDirectory,
                             digest: LampSyncContentRevision.digest(for: draft))]
        keeps.raise(in: &files, manifest: manifest)
        #expect(files.savedAt[path] == deletion + 1)
    }

    @available(*, deprecated)
    @Test func theCompatibilitySweepsUseTheSuppliedClock() async throws {
        @available(*, deprecated)
        func check(_ a: Client) throws {
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let now: Int64 = 100
            var members: [String: Int64] = [:]
            var marks: [String: Int64] = [:]
            for (id, written) in [("w", now - 50), ("x", now + 50)] {
                let review = try LampSyncFolderLayout.writingReviewPath(writingID: id)
                members[review] = written
                marks[review] = max(now, written + 1)
            }
            #expect(try reviews.deletions(deleted: ["w", "x"], held: [], members: members, now: now) == marks)
        }
        try await withClients { a, _, _ in try check(a) }
    }

    @Test func aSweepLeavesNoRemovalQueuedForItsDocuments() async throws {
        try await withClients { b, c, store in
            let time: Int64 = 1_700_000_000_000
            try await LampLibrary.$fixedMilliseconds.withValue(time - 10_000) {
                try await b.library.savePersonalDevotional(writing)
                try await publish(b)
                _ = try await c.pass(syncsWorkspaceFiles: true)
                try #require(try documents(c).documents(writingID: "w").map(\.data) == [draft])
                try await failedSweep(c, in: store, at: time)
                try #require(try documents(c).documents(writingID: "w").isEmpty)
                #expect(LampSyncRemovedModules.load(fromLibraryAt: c.library.rootURL).removedAt[path] == nil)
                try await restoreWriting(b, at: time + 2_000)
                _ = try await c.pass(syncsWorkspaceFiles: true)
                #expect(store.body(at: path) == draft)
                _ = try await b.pass()
                #expect(try documents(b).documents(writingID: "w").map(\.data) == [draft])
            }
        }
    }

    @Test func anUnreadableBaselineDefersTheSweep() async throws {
        try await withClients { a, _, _ in
            try await publish(a)
            let folder = documents(a).folderURL(writingID: "w")
            let ledger = LampAgentChatTranscriptStore.directory(in: folder).appendingPathComponent("sync-files.json")
            try Data([0xff]).write(to: ledger)
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            try await confirmation { warning in
                let sweep = try await files.sweepWorkspaces(
                    files.workspaceSweep(deletedAt: ["w": deletion], members: [:]), owners: .init(rows: ([], [], []), inUse: []), writes: nil
                ) { level, _, id in
                    if level == .warning, id == "w" { warning() }
                }
                #expect(sweep.withholds(path))
            }
            #expect(try Data(contentsOf: ledger) == Data([0xff]))
            #expect(try documents(a).documents(writingID: "w").map(\.data) == [draft])
        }
    }

    @Test func aSweptFileIsDatedByItsWritingsDeletion() async throws {
        try await withClients { a, _, _ in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            var ledger = LampPersonalDeletionLedger()
            var members: [String: Int64] = [:]
            var docs: [String: Int64] = [:]
            var marks: [String: Int64] = [:]
            for (id, time, written) in [("w", deletion, deletion - 1), ("x", deletion + 20, deletion + 50)] {
                ledger.recordDeletion(.devotional, id, at: time)
                try #require(try documents(a).write(draft, writingID: id, name: "outline.md", replacing: nil))
                try reviews.save(.init(writingID: id))
                let doc = try LampWritingWorkspaceLayout.documentPath(writingID: id, name: "outline.md")
                let review = try LampSyncFolderLayout.writingReviewPath(writingID: id)
                members[doc] = written
                members[review] = written
                docs[doc] = max(time, written + 1)
                marks[review] = max(time, written + 1)
            }
            let times = LampWritingReviewStore.deletedWritingTimes(in: ledger)
            #expect(try documents(a).removeFiles(of: times, members: members) == docs)
            #expect(try reviews.deletions(deletedAt: times, held: [], members: members) == marks)
        }
    }

    @Test func aSecondSweeperDoesNotRedateTheTombstone() async throws {
        try await withClients { a, b, _ in
            try await a.library.savePersonalDevotional(writing)
            try await publish(a)
            _ = try await b.pass()
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deletePersonalDevotional(id: "w")
                _ = try await a.pass()
            }
            try #require(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion)
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 30_000) { try await b.pass() }
            #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion)
        }
    }

    @Test func keptDocumentMarksInheritTheDocumentsLaterDate() async throws {
        try await withClients { a, _, _ in
            let marks = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "w", at: deletion)
            let manifest = try LampSyncLibraryManifest()
                .recordingWrite(path, revision: "doc", replacing: nil, at: deletion + 100)
                .removing(path, at: deletion + 101, revision: "doc")
                .removing(marks, at: deletion + 50, revision: nil)
            var gathered = LampSyncBundlePass.Gathered()
            let digest = LampSyncContentRevision.digest(for: draft)
            gathered.local = [
                .init(path: marks, kind: .writingReview, url: a.root.appendingPathComponent("marks"), digest: digest),
                .init(path: path, kind: .writingDocument, url: a.root.appendingPathComponent("doc"), digest: digest)
            ]
            let keeps = LampSyncWritingFiles.Keeps(held: ["w"], ledger: ledger)
            keeps.raise(in: &gathered, manifest: manifest)
            #expect(gathered.savedAt[marks] == deletion + 102)
        }
    }

    private func putBack(_ a: Client, afterDeletionBy b: Client) async throws {
        try await a.library.savePersonalDevotional(writing)
        try await publish(a)
        _ = try await b.pass()
        try await deleteFromServer(b)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
            try await a.library.deletePersonalDevotional(id: "w")
            try await a.library.savePersonalDevotional(writing)
        }
    }

    @Test func aRefusedUploadRetriesTheKeptDocument() async throws {
        try await withClients { a, b, store in
            try await putBack(a, afterDeletionBy: b)
            store.onUpload = { throw LampSyncConditionalWrite.WriteError.conflict }
            _ = try await a.pass()
            try #require(a.lastOutcome?.failures.contains { $0.hasPrefix("\(path): ") } == true)
            try #require(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == false)
            _ = try await a.pass()
            #expect(a.lastOutcome?.uploaded.contains(path) == true)
            try expectRestored(a, draft)
        }
    }

    @Test func aSweepPublishesTheDeletionItSawDuringGather() async throws {
        try await withClients { a, _, store in
            let mine = LampPersonalModule.writing
            try await a.library.savePersonalDevotional(.init(
                id: "w", moduleID: mine.id, moduleName: mine.name, title: "Dawn", content: "Words"
            ))
            try await publish(a)
            // A new set makes gather list the server's sets before sweeping.
            try await a.library.saveHighlightSet(.init(id: "study", name: "Study", translationID: "KJVs"))
            store.onDiscovery = {
                try #require(try await a.library.deletePersonalDevotional(id: "w") != nil)
            }
            _ = try await a.pass()
            let bundle = try #require(a.lastOutcome?.written?.bundle)
            try #require(bundle.manifest.entry(at: path)?.isMember == false)
            let ledger = LampSyncBundleLedgers.personalDeletions(in: bundle)
            #expect(ledger?.entry(.devotional, "w")?.deletedAt != nil)
        }
    }

    private func editedOffline(_ a: Client, deletedBy b: Client) async throws -> String {
        try await a.library.savePersonalDevotional(writing)
        let review = LampWritingReviewStore(rootURL: a.library.rootURL)
        try review.save(LampWritingReview(writingID: "w"))
        try await publish(a)
        _ = try await b.pass()
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            try #require(try await b.library.deletePersonalDevotional(id: "w") != nil)
        }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
            try await a.library.savePersonalDevotional(.init(
                id: "w", moduleID: writing.moduleID, moduleName: writing.moduleName, title: "Dawn", content: "Edited"
            ))
        }
        return try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: nil)
    }

    @Test func aFastClocksSweepIsOutlived() async throws {
        try await withClients { a, b, store in
            let marks = try await editedOffline(a, deletedBy: b)
            let fast = deletion + 180_000
            _ = try await LampLibrary.$fixedMilliseconds.withValue(fast) { try await b.pass() }
            for file in [path, marks] {
                try #require(b.lastOutcome?.written?.bundle.manifest.entry(at: file)?.deletedAt == deletion)
            }
            store.onUpload = { throw LampSyncConditionalWrite.WriteError.conflict }
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 60_000) {
                _ = try await a.pass()
                #expect(store.body(at: marks) != nil)
                _ = try await a.pass()
            }
            try expectRestored(a, draft)
        }
    }

    @Test(arguments: [true, false])
    func aSweepRacingTheSurvivorsPresence(survivorWritesFirst: Bool) async throws {
        try await withClients { a, b, store in
            let marks = try await editedOffline(a, deletedBy: b)
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await b.pass(openWritings: { ["w"] })
            }
            try #require(store.body(at: path) == draft)
            try #require(store.body(at: marks) != nil)
            let first = survivorWritesFirst ? a : b
            let retrying = survivorWritesFirst ? b : a
            store.beforeBundle = {
                _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 5_000) { try await first.pass() }
            }
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 4_000) { try await retrying.pass() }
            try #require(store.beforeBundle == nil)
            if survivorWritesFirst {
                #expect(LampSyncRemovedModules.load(fromLibraryAt: b.library.rootURL).removedAt[path] == nil)
                #expect(store.body(at: path) == draft)
                #expect(store.body(at: marks) != nil)
            }
            _ = try await a.pass()
            _ = try await b.pass()
            try expectRestored(a, draft)
            #expect(store.body(at: marks) != nil)
        }
    }

    @Test func aDeletionAfterTheKeepWinsBeforeTheNextPass() async throws {
        try await withClients { a, b, store in
            try await a.library.savePersonalDevotional(writing)
            try await publish(a)
            _ = try await b.pass()
            try await a.library.deletePersonalDevotional(id: "w")
            try await a.library.savePersonalDevotional(writing)
            try await deleteFromServer(b)
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) { try await a.pass() }
            #expect(try documents(a).documents(writingID: "w").isEmpty)
            #expect(store.body(at: path) == nil)
        }
    }

    @Test func aKeptRaiseNeverLowersALaterSave() {
        let later = deletion + 10_000
        #expect(LampSyncSavedAt.keptSavedAt(
            deletion: deletion + 2_000, written: nil, deletedAt: deletion, saved: later
        ) == later)
    }

    @Test func aDocumentDeletedLaterStillGoes() async throws {
        try await withClients { a, b, store in
            try await a.library.savePersonalDevotional(writing)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion - 2_000) {
                try await a.library.deletePersonalDevotional(id: "w")
                try await a.library.savePersonalDevotional(writing)
            }
            let manifest = try LampSyncLibraryManifest().removing(path, at: deletion - 5_000, revision: nil)
            try await store.seed(.init(manifest: manifest))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion - 1_000) { try await publish(a) }
            _ = try await b.pass()
            try #require(try documents(b).documents(writingID: "w").map(\.data) == [draft])
            try await deleteFromServer(b)
            _ = try await a.pass()
            #expect(try documents(a).documents(writingID: "w").isEmpty)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == false)
            #expect(store.body(at: path) == nil)
        }
    }

    @Test func aCancelledSweepKeepsADocumentsOwnQueuedDeletion() async throws {
        try await withClients { a, b, store in
            let marks = try await editedOffline(a, deletedBy: b)
            _ = try await b.pass(openWritings: { ["w"] })
            try remove(b, at: deletion + 5_000)
            store.beforeBundle = { _ = try await a.pass() }
            _ = try await b.pass()
            try #require(store.beforeBundle == nil)
            #expect(store.body(at: marks) != nil)
            #expect(store.body(at: path) == nil)
            #expect(b.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion + 5_000)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: b.library.rootURL).removedAt[path] == nil)
        }
    }

    /// The survivor's text arrived with no ledger entry to say so. This pass
    /// brings it in after its sweep and before its removals are published.
    @Test func aSweepTakesNothingTheSurvivorsFailedPassBroughtBack() async throws {
        try await withClients { a, b, store in
            let marks = try await editedOffline(a, deletedBy: b)
            _ = try await b.pass(openWritings: { ["w"] })
            store.rejectBundle = true
            await #expect(throws: Store.BundleFailure.self) { try await a.pass() }
            store.rejectBundle = false
            _ = try await b.pass()
            #expect(try await b.library.heldWriting(id: "w")?.content == "Edited")
            #expect(store.body(at: path) == draft && store.body(at: marks) != nil)
            for client in [a, b] { _ = try await client.pass() }
            for client in [a, b] { try expectRestored(client, draft) }
            #expect(store.body(at: marks) != nil)
        }
    }

    // The writing was deleted offline before the document was published.
    private func lateDocument(_ a: Client, sweptBy b: Client) async throws {
        try await a.library.savePersonalDevotional(writing)
        _ = try await a.pass()
        _ = try await b.pass()
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            try await b.library.deletePersonalDevotional(id: "w")
        }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) { try await publish(a) }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
            try await a.library.savePersonalDevotional(writing)
        }
        _ = try await b.pass()
        try #require(b.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion + 1_001)
    }

    @Test func aDocumentSentAfterTheDeletionTimeIsKept() async throws {
        try await withClients { a, b, _ in
            try await lateDocument(a, sweptBy: b)
            _ = try await a.pass()
            try expectRestored(a, draft)
        }
    }

    @Test func threeLibrariesSettleAfterAPutBack() async throws {
        try await withClients { a, b, store in
            let c = try Client(sharing: store)
            defer { c.remove() }
            try await lateDocument(a, sweptBy: b)
            var quiet = false
            for _ in 0..<5 {
                quiet = true
                for client in [a, b, c] {
                    _ = try await client.pass()
                    try #require(client.lastOutcome?.failures.isEmpty == true)
                    if client.lastOutcome?.uploaded.isEmpty != true { quiet = false }
                }
                if quiet { break }
            }
            #expect(quiet)
            for client in [a, b, c] { try expectRestored(client, draft) }
        }
    }

    @Test func aDeletedWritingsEditedDocumentIsStillSwept() async throws {
        try await withClients { a, _, store in
            let mine = LampPersonalModule.writing
            _ = try await a.library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: mine.id, moduleName: mine.name, title: "Dawn", content: "Words"))
            try await publish(a)
            _ = try await a.library.deletePersonalDevotional(id: "w")
            try write(a, edit, replacing: draft, at: deletion + 1_000)
            let url = try documents(a).url(writingID: "w", name: "outline.md")
            _ = try await a.pass(whileGathering: {
                #expect(!FileManager.default.fileExists(atPath: url.path))
            })
            #expect(a.lastOutcome?.tombstoned.contains(path) == true)
            #expect(store.body(at: path) == nil)
            #expect(try documents(a).documents(writingID: "w").isEmpty)
        }
    }
}
