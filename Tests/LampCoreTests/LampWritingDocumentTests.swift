import Foundation
import Testing
@testable import LampCore
@testable import LampModuleKit

/// A writing's documents: which files they are, where they sit on the
/// server, the name a device's edits are kept under, and the store both apps
/// take a download in through.
struct LampWritingWorkspaceLayoutTests {
    /// The folder name is a stored format: every workspace on every device
    /// is named by it.
    @Test func aKnownIdentifierKeepsItsFolderName() {
        #expect(LampWritingWorkspaceLayout.directoryName(for: "7B4E2A10-9C3F-4D21-8A56-0E1F2C3D4B5A")
            == "7B4E2A10-9C3F-4D21-8A56-0E1F2C3D4B5A-e1288be9a6ffbc1d")
        #expect(LampWritingWorkspaceLayout.directoryName(for: "abc") == "abc-e71fa2190541574b")
        #expect(LampWritingWorkspaceLayout.directoryName(for: "///") == "devotional-eed41417e7153e64")
    }

    @Test func theWritersOwnFilesAreDocumentsAndLampsAreNot() {
        for name in ["outline.md", "Notes.markdown", "sources.txt", "a.text", "Outline (edits from iPhone, 2026-11-19 14.05).md"] {
            #expect(LampWritingWorkspaceLayout.isDocumentName(name), "\(name)")
        }
        for name in ["draft.md", "DRAFT.md", "AGENTS.md", "claude.md", "DEVOTIONAL_CONTEXT.md", "opencode.json",
                     ".\u{301}notes.md",
                     ".hidden.md", ".md", "a/b.md", "a:b.md", "a\\b.md", "line\nbreak.md", "outline", ""] {
            #expect(!LampWritingWorkspaceLayout.isDocumentName(name), "\(name)")
        }
    }

    /// A name spelled decomposed, as macOS can hand one back, is the same
    /// document at the same path as the composed spelling.
    @Test func aNameIsOnePathHoweverItIsSpelled() throws {
        let composed = "Notes \u{2013} R\u{F6}mer.md", decomposed = "Notes \u{2013} Ro\u{308}mer.md"
        let one = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: composed)
        let other = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: decomposed)
        #expect(one == other)
        #expect(one == "Workspaces/Writing/\(LampWritingWorkspaceLayout.directoryName(for: "w"))/Documents/\(composed)")
        let read = try #require(LampWritingWorkspaceLayout.document(ofPath: "Workspaces/Writing/f/Documents/\(decomposed)"))
        #expect(read.folder == "f" && read.name == composed && read.name.unicodeScalars.elementsEqual(composed.unicodeScalars))
        #expect(LampSyncFolderLayout.kind(of: one) == .writingDocument)
    }

    @Test func aLeadingMarkBelongsToTheDocumentName() throws {
        for mark in ["\u{301}", "\u{903}", "\u{20DD}", "\u{102B}"] {
            let name = mark + "outline.md"
            let folder = mark + "f"
            let path = "Workspaces/Writing/\(folder)/Documents/" + name
            #expect(LampWritingWorkspaceLayout.isDocumentName(name))
            let document = try #require(LampWritingWorkspaceLayout.document(ofPath: path))
            #expect(document.name.utf8.elementsEqual(name.utf8))
            #expect(document.folder.utf8.elementsEqual(folder.utf8))
            #expect(LampSyncFolderLayout.kind(of: path) == .writingDocument)
            #expect(try LampWritingWorkspaceLayout.documentPath(folder: folder, name: name) == path)
            #expect(LampWritingWorkspaceLayout.document(ofPath: "Workspaces/Writing/f/\(mark)g/Documents/a.md") == nil)
        }
    }

    @Test func onlyTheDocumentsOfAWritingWorkspaceAreDocuments() throws {
        #expect(throws: LampSyncFolderLayout.PathError.self) {
            try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "draft.md")
        }
        for path in ["Workspaces/Writing/f/Documents/sub/a.md", "Workspaces/Writing/f/a.md",
                     "Workspaces/Writing/f/Context/a.md", "Workspaces/Other/f/Documents/a.md",
                     "Workspaces/Writing/f/DeletedFiles.json", "Workspaces/Writing/f/Documents/draft.md"] {
            #expect(LampWritingWorkspaceLayout.document(ofPath: path) == nil, "\(path)")
            #expect(LampSyncFolderLayout.kind(of: path) == .workspaceFile, "\(path)")
        }
        #expect(LampSyncFolderLayout.kind(of: "Workspaces/Writing/.f/Documents/a.md") == nil)
    }

    /// Whatever a device is called and however long the document's name,
    /// the copy's name is a document's, fits, says it is a copy, and keeps
    /// the document's kind of file.
    @Test func aKeptCopysNameIsAlwaysADocumentsName() {
        let when = Date(timeIntervalSince1970: 1_795_000_000)
        let utc = TimeZone(identifier: "UTC")!
        let devices = ["iPhone", "Matt's iPad", "a/b:c\\d", "(Work), Mac", "  ", "", "\n\t", ".hidden",
                       String(repeating: "\u{1F1E8}\u{1F1E6}", count: 28), ".\u{301}x",
                       String(repeating: "Ü", count: 300), "Ro\u{308}mer's \u{1F4F1}"]
        let names = ["outline.md", "Notes.TXT", "a.markdown", String(repeating: "long ", count: 60) + ".md",
                     String(repeating: "\u{1F4D6}", count: 70) + ".text", "x (edits from Mac, 2026-01-01 01.01).md"]
        for device in devices {
            for name in names {
                let copy = LampWritingWorkspaceLayout.keptCopyName(of: name, device: device, at: when, timeZone: utc)
                #expect(LampWritingWorkspaceLayout.isDocumentName(copy), "\(copy)")
                #expect(LampWritingWorkspaceLayout.isKeptCopy(copy), "\(copy)")
                #expect(names.filter { LampWritingWorkspaceLayout.isKeptCopy(copy, of: $0) } == [name], "\(copy)")
                #expect(copy.utf8.count <= LampWritingWorkspaceLayout.maximumKeptCopyBytes, "\(copy)")
                #expect((copy as NSString).pathExtension == (name as NSString).pathExtension, "\(copy)")
                #expect(copy.contains("2026-11-18 11.06"), "\(copy)")
            }
        }
        #expect(LampWritingWorkspaceLayout.keptCopyName(of: "outline.md", device: "iPhone", at: when, timeZone: utc)
            == "outline (edits from iPhone, 2026-11-18 11.06).md")
        #expect(!LampWritingWorkspaceLayout.isKeptCopy("outline.md"))
        #expect(!LampWritingWorkspaceLayout.isKeptCopy("notes (edits from me).md"))
        // Only a stem that had to be cut can be longer than its copy's.
        #expect(!LampWritingWorkspaceLayout.isKeptCopy("note (edits from Mac, 2026-01-01 01.01).md", of: "notebook.md"))
    }

    /// A name already taken here gets a number, never the taken name.
    @Test func aKeptCopyNeverTakesANameInUse() {
        let when = Date(timeIntervalSince1970: 1_795_000_000)
        let utc = TimeZone(identifier: "UTC")!
        let first = LampWritingWorkspaceLayout.keptCopyName(of: "a.md", device: "iPhone", at: when, timeZone: utc)
        let second = LampWritingWorkspaceLayout.keptCopyName(
            of: "a.md", device: "iPhone", at: when, timeZone: utc, taken: { $0 == first }
        )
        #expect(second == "a (edits from iPhone, 2026-11-18 11.06 2).md")
        #expect(LampWritingWorkspaceLayout.isKeptCopy(second))
    }
}

struct LampWritingDocumentStoreTests {
    private func temporaryStore() throws -> LampWritingDocumentStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return LampWritingDocumentStore(rootURL: root)
    }

    private let path = try! LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")

    private func digest(_ text: String) -> String { LampSyncContentRevision.digest(for: Data(text.utf8)) }

    @Test(arguments: [0, 1, 2])
    func aPhoneEditRetainsEveryLeadingMark(count: Int) throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let original = String(repeating: "\u{FEFF}", count: count) + "Cafe\u{301}"
        #expect(try store.write(Data(original.utf8), writingID: "w", name: "notes.md", replacing: nil))
        let document = try #require(try store.documents(writingID: "w").first)
        let opened = try #require(document.opened)
        let text = try #require(document.text)
        let expected = String(original.unicodeScalars.dropFirst(min(count, 1)))
        #expect(text.utf8.elementsEqual(expected.utf8))
        #expect(opened.bytes == document.data)
        let snapshot = try LampWorkspaceTextFileStore.openableSnapshot(
            at: store.url(writingID: "w", name: document.name), in: store.folderURL(writingID: "w")
        )
        #expect(snapshot.contents.utf8.elementsEqual(text.utf8))
        #expect(LampWritingReview.digest(of: text) == LampWritingReview.digest(of: snapshot.contents))

        let submitted = text + " edited"
        #expect(try store.write(
            opened.encode(submitted), writingID: "w", name: document.name, replacing: document.data
        ))
        let reopened = try #require(try store.documents(writingID: "w").first)
        #expect(reopened.data == Data((original + " edited").utf8))
        #expect(reopened.text?.utf8.elementsEqual(submitted.utf8) == true)
    }

    @Test(arguments: [Data([0xFF, 0x41]), Data("a\0b".utf8)])
    func aNonTextDocumentKeepsItsBytesWithoutOfferingText(bytes: Data) throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        try store.write(bytes, writingID: "w", name: "notes.md", replacing: nil)
        let document = try #require(try store.documents(writingID: "w").first)
        #expect(document.data == bytes)
        #expect(document.opened == nil)
        #expect(document.text == nil)
    }

    @Test func gatheringAndSweepingDocumentNamesSkipDecoding() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let bytes = Data([0xFF])
        let notesPath = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        try store.write(Data("notes".utf8), writingID: "w", name: "notes.md", replacing: nil)
        try store.write(bytes, writingID: "w", name: "outline.md", replacing: nil)
        let decodes = LockedValue<Int>(0)
        try LampWritingDocumentStore.$decodeDocument.withValue({ data in
            decodes.withLock { $0 += 1 }
            return LampWritingDocumentText(opening: data)
        }) {
            #expect(try store.held().keys.sorted() == [notesPath, path])
            try #require(decodes.withLock { $0 } == 0)

            let documents = try store.documents(writingID: "w")
            try #require(documents.map(\.name) == ["notes.md", "outline.md"])
            #expect(documents[1].data == bytes)
            try #require(decodes.withLock { $0 } == 0)

            #expect(documents[0].opened?.text == "notes")
            #expect(decodes.withLock { $0 } == 1)
            #expect(documents[1].text == nil)
            #expect(decodes.withLock { $0 } == 2)

            let deletions = try store.removeFiles(of: ["w": 42], members: [:])
            #expect(deletions == [notesPath: 42, path: 42])
            #expect(decodes.withLock { $0 } == 2)
        }
    }

    /// A new name that differs from one already there only in case is
    /// refused: one file here, two on the server.
    @Test func aNameDifferingOnlyInCaseIsRefused() throws {
        let store = try temporaryStore()
        #expect(try store.write(Data("a".utf8), writingID: "w", name: "Notes.md", replacing: nil))
        #expect(try !store.write(Data("b".utf8), writingID: "w", name: "notes.md", replacing: nil))
        #expect(try store.documents(writingID: "w").map(\.text) == ["a"])
    }

    @Test func subscribingAfterSeeingARemovalOnlyDeliversLaterChanges() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let url = try store.url(writingID: "w", name: "outline.md")
        let watch = LampDocumentPublication.watch(url)
        let events = LockedValue<[UInt64]>([])
        var listener: LampDocumentPublication.Subscription?
        LampWritingDocumentStore.locks.holding(url) {
            let before = LampDocumentPublication.Observation(at: url, data: Data("old".utf8))
            LampDocumentPublication.record(at: url, from: before, to: nil, source: .remoteRemoval, beforeDelivery: {
                #expect(watch.latest?.generation == before.generation + 1)
                listener = LampDocumentPublication.Subscription { change in
                    if change.url == url { events.withLock { $0.append(change.generation) } }
                    return nil
                }
            })
            let next = LampDocumentPublication.record(
                at: url, from: .init(at: url, data: nil), to: Data("new".utf8), source: .download
            )
            withExtendedLifetime(listener) { #expect(events.withLock { $0 } == [next.generation]) }
        }
    }

    @Test func unsubscribingBetweenCommitAndDeliveryWaitsForTheReservation() async throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let url = try store.url(writingID: "w", name: "outline.md")
        let events = LockedValue<[UInt64]>([])
        let listener = LampDocumentPublication.Subscription { change in
            if change.url == url { events.withLock { $0.append(change.generation) } }
            return nil
        }
        let change = LampWritingDocumentStore.locks.holding(url) {
            LampDocumentPublication.record(
                at: url, from: .init(at: url, data: Data("old".utf8)), to: nil, source: .remoteRemoval,
                beforeDelivery: {
                    #expect(events.withLock { $0.isEmpty })
                    #expect(listener.unsubscribe().wait(timeout: .now()) == .timedOut)
                }
            )
        }
        await listener.finish()
        _ = try store.takeIn(downloaded: Data("later".utf8), path: path, agreedDigest: nil, localDevice: "Mac")
        #expect(events.withLock { $0 } == [change.generation])
    }

    @Test func deliveryReservesUnderLockAndDrainsOutsideTheOutermostLock() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let url = try store.url(writingID: "w", name: "outline.md")
        let route = LampDocumentPublication.route(url)
        let events = LockedValue<[String]>([])
        var listener: LampDocumentPublication.Subscription? = LampDocumentPublication.Subscription { change in
            guard change.route == route else { return nil }
            events.withLock { $0.append("reserved") }
            return { events.withLock { $0.append("delivered") } }
        }
        try withExtendedLifetime(listener) {
            try LampWritingDocumentStore.locks.holding(url) {
                _ = try store.takeIn(downloaded: Data("one".utf8), path: path, agreedDigest: nil, localDevice: "Mac")
                #expect(events.withLock { $0 } == ["reserved"])
            }
            #expect(events.withLock { $0 } == ["reserved", "delivered"])
        }
        listener = nil
        _ = try store.takeIn(downloaded: Data("two".utf8), path: path, agreedDigest: digest("one"), localDevice: "Mac")
        #expect(events.withLock { $0.count } == 2)
    }

    @Test func aDownloadOfANewDocumentIsTaken() throws {
        let store = try temporaryStore()
        let decision = try store.takeIn(downloaded: Data("one".utf8), path: path, agreedDigest: nil, localDevice: "Mac")
        #expect(decision == .take)
        #expect(try store.documents(writingID: "w").map(\.text) == ["one"])
        #expect(try store.held().mapValues { $0.resolvingSymlinksInPath().path }
            == [path: store.url(writingID: "w", name: "outline.md").resolvingSymlinksInPath().path])
    }

    /// Edited here since last agreed, however the pass found it: the
    /// server's copy under the name, this device's edits beside it.
    @Test func anEditHeldHereIsKeptAsACopy() throws {
        let store = try temporaryStore()
        #expect(try store.write(Data("mine".utf8), writingID: "w", name: "outline.md", replacing: nil))
        let when = Date(timeIntervalSince1970: 1_795_000_000)
        let decision = try store.takeIn(
            downloaded: Data("theirs".utf8), path: path, agreedDigest: digest("agreed"), localDevice: "iPhone", at: when
        )
        guard case .takeKeepingHeldAs(let copy) = decision else { Issue.record("\(decision)"); return }
        let documents = try store.documents(writingID: "w")
        #expect(Set(documents.map(\.text)) == ["mine", "theirs"])
        #expect(documents.first { $0.name == "outline.md" }?.text == "theirs")
        #expect(documents.first { $0.name == copy }?.isKeptCopy == true)
        #expect(try store.held().count == 2)

        // The same again keeps the copy already made and makes no other.
        #expect(try store.takeIn(downloaded: Data("theirs".utf8), path: path, agreedDigest: nil, localDevice: "iPhone") == .keep)
        #expect(try store.documents(writingID: "w").count == 2)
    }

    @Test func onlyTheServerMovedReplacesTheCopyHere() throws {
        let store = try temporaryStore()
        try store.write(Data("old".utf8), writingID: "w", name: "outline.md", replacing: nil)
        #expect(try store.takeIn(downloaded: Data("new".utf8), path: path, agreedDigest: digest("old"), localDevice: "Mac") == .take)
        #expect(try store.documents(writingID: "w").map(\.text) == ["new"])
    }

    @LampWritingWorkspaceFiles
    @Test func returningToTheSameBodyIsANewPublicationButKeepingItIsNot() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        let file = folder.appendingPathComponent("outline.md")
        let watch = LampDocumentPublication.watch(file)
        var previous: String?
        for (index, body) in ["A", "B", "A"].enumerated() {
            let intake = try store.takeInDocument(
                downloaded: Data(body.utf8), path: path, agreedDigest: previous.map(digest), localDevice: "Mac"
            )
            let change = try #require(intake.publication)
            #expect(change.before.data == previous.map { Data($0.utf8) })
            #expect(change.before.generation == UInt64(index))
            #expect(change.installed == Data(body.utf8) && change.generation == UInt64(index + 1))
            #expect(change == watch.latest)
            previous = body
        }
        let kept = try store.takeInDocument(downloaded: Data("A".utf8), path: path, agreedDigest: nil, localDevice: "Mac")
        #expect(kept.decision == .keep && kept.publication == nil && kept.copy == nil)
        #expect(kept.observed.generation == 3 && kept.modified == watch.latest?.modified)
        let current = try LampWorkspaceTextFileStore.writeOpened("A", to: file, in: folder, expecting: .force)
        #expect(current.result == .alreadyCurrent(observed: "A") && current.publication == nil)
        #expect(current.observed == kept.observed)
        let unchanged = try LampWorkspaceTextFileStore.writeOpened("A", to: file, in: folder, expecting: .text("A"))
        #expect(unchanged.observed == kept.observed && unchanged.publication == nil)
        #expect(try LampWorkspaceTextFileStore.snapshots(in: folder).first?.generation == 3)
        let saved = try LampWorkspaceTextFileStore.writeOpened("C", to: file, in: folder, expecting: .text("A"))
        #expect(saved.observed == kept.observed && saved.publication?.generation == 4)
        #expect(watch.latest?.source == .localSave && watch.latest?.installed == Data("C".utf8))
    }

    @Test func aPublicationFollowsTheFilesystemSpellingOfAnOpenedName() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        let opened = try #require(URL(string: folder.absoluteString + "Caf%C3%A9.md"))
        let decomposed = folder.appendingPathComponent("Cafe\u{301}.md", isDirectory: false)
        let watch = LampDocumentPublication.watch(opened)
        let key = LampDocumentPublication.caseSensitiveKey
        #expect(key("A.md") != key("a.md"))
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "Café.md")
        let intake = try store.takeInDocument(
            downloaded: Data("body".utf8), path: path, agreedDigest: nil, localDevice: "Mac"
        )
        let change = try #require(intake.publication)
        let observed = try LampWorkspaceTextFileStore.observeOpened(at: opened, in: folder)
        #expect(observed.generation == change.generation)
        #expect(watch.latest == change)
        let same = FileManager.default.fileExists(atPath: decomposed.path)
        #expect((key(opened.path) == key(decomposed.path)) == same)
        #expect((watch === LampDocumentPublication.watch(decomposed)) == same)
    }

    @LampWritingWorkspaceFiles
    @Test func anUnreadableHeldDateRefusesReplacementAndDeletion() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let file = store.rootURL.appendingPathComponent("notes.md")
        let held = Data("local edit".utf8)
        let backup = Date(timeIntervalSince1970: 1_700_000_000)
        try held.write(to: file)
        let watch = LampDocumentPublication.watch(file)
        LampWritingDocumentStore.$heldModificationDate.withValue({ _ in nil }) {
            #expect(throws: CocoaError.self) {
                try LampWritingDocumentStore.mergeDownloaded(
                    Data("backup".utf8), modified: backup, at: file, fileManager: .default
                )
            }
            #expect(throws: CocoaError.self) {
                try LampWritingDocumentStore.removeDownloaded(at: file, fileManager: .default) {
                    $0 <= LampWorkspaceFileLedger.milliseconds(backup)
                }
            }
        }
        #expect(watch.latest == nil)
        #expect(try Data(contentsOf: file) == held)
    }

    @LampWritingWorkspaceFiles
    @Test func removalMapsALargeUnwatchedPreimageOnce() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let file = store.rootURL.appendingPathComponent("attachment.pdf")
        let size = 64 * 1024 * 1024
        try Data("PDF".utf8).write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()
        let reads = LockedValue<[Data.ReadingOptions]>([])
        let removal = try LampWritingDocumentStore.$readForRemoval.withValue({ url, options in
            reads.withLock { $0.append(options) }
            return try Data(contentsOf: url, options: options)
        }) {
            try LampWritingDocumentStore.removeDownloaded(at: file, fileManager: .default)
        }
        #expect(reads.withLock { $0 } == [.mappedIfSafe])
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let before = try #require(removal?.before.data)
        #expect(before.count == size && before.prefix(3) == Data("PDF".utf8) && before.last == 0)
    }

    @Test func documentLocksReleaseVanishedFilesAfterTheLastHolder() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let locks = FileLocks()
        for index in 0..<32 {
            let file = store.rootURL.appendingPathComponent("source-\(index)")
            try Data().write(to: file)
            try locks.holding(file) {
                try locks.holding(file) { try FileManager.default.removeItem(at: file) }
                try #require(locks.count == 1)
            }
        }
        #expect(locks.count == 0)
    }

    @LampWritingWorkspaceFiles
    @Test func anUnsafePreimageCannotPublishAnEditOrRemoval() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        let file = folder.appendingPathComponent("outline.md")
        let target = folder.appendingPathComponent("original")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("other".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        let watch = LampDocumentPublication.watch(file)
        #expect(throws: CocoaError.self) { try LampWorkspaceTextFileStore.writeOpened("other", to: file, in: folder, expecting: .text("other")) }
        #expect(throws: CocoaError.self) { try store.remove(writingID: "w", name: "outline.md") }
        #expect(watch.latest == nil)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: file.path) == target.path)
    }

    @LampWritingWorkspaceFiles
    @Test func placementAndTrashExcludeAReaderUntilTheyHavePublished() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("outline.md")
        let readers = DispatchGroup()
        let probe: @Sendable (UInt64) -> Void = { generation in
            let attempted = DispatchSemaphore(value: 0)
            let contended = LockedValue(false)
            DispatchQueue.global().async(group: readers) {
                defer { attempted.signal() }
                FileLocks.$onContention.withValue({ _ in
                    contended.withLock { $0 = true }
                    attempted.signal()
                }) {
                    let read = try? LampWorkspaceTextFileStore.observeOpened(at: file, in: folder)
                    #expect(read?.generation == generation)
                }
            }
            attempted.wait()
            #expect(contended.withLock { $0 })
        }
        let data = Data("placed".utf8)
        try LampWritingDocumentStore.placeExclusively(data, at: file, source: .imported) {
            try data.write(to: file, options: .withoutOverwriting)
            probe(1)
        }
        readers.wait()
        try LampWorkspaceTextFileStore.moveToTrash(file, in: folder, expectingBytes: data) { url in
            try FileManager.default.removeItem(at: url)
            probe(2)
        }
        readers.wait()
    }

    @Test func creationAndRemovalAdvanceOnlyTheirOwnRoute() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        let file = folder.appendingPathComponent("outline.md")
        let watch = LampDocumentPublication.watch(file)
        let made = try LampWorkspaceTextFileStore.createMarkdownDocument(named: "outline", in: folder, initialContents: "A")
        #expect(made.generation == 1 && watch.latest?.source == .creation)
        #expect(throws: CocoaError.self) {
            try LampWorkspaceTextFileStore.createMarkdownDocument(named: "outline", in: folder)
        }
        #expect(try store.write(Data("B".utf8), writingID: "w", name: "outline.md", replacing: Data("A".utf8)))
        #expect(watch.latest?.generation == 2 && watch.latest?.before.data == Data("A".utf8))
        try store.remove(writingID: "w", name: "outline.md")
        try store.remove(writingID: "w", name: "outline.md")
        #expect(watch.latest?.generation == 3 && watch.latest?.source == .localRemoval)
        #expect(watch.latest?.before.data == Data("B".utf8) && watch.latest?.installed == nil)
    }

    @Test func creationChecksFoldedNamesAfterTakingTheLock() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        let sibling = folder.appendingPathComponent("Outline.md")
        try store.write(Data("first".utf8), writingID: "w", name: "Outline.md", replacing: nil)
        // The name becomes free just as the creator gets the lock. A
        // premature directory check would refuse it even on a volume
        // where exclusive creation also catches case-only collisions.
        let created = try FileLocks.$onAcquisition.withValue({ url in
            #expect(url.lastPathComponent == "outline.md")
            do { try FileManager.default.removeItem(at: sibling) }
            catch { Issue.record(error) }
        }) {
            try LampWorkspaceTextFileStore.createMarkdownDocument(named: "outline", in: folder, initialContents: "next")
        }
        #expect(try Data(contentsOf: created.url) == Data("next".utf8))
    }

    @Test(arguments: [true, false])
    func creationAndIntakeRespectTheFirstHolder(createFirst: Bool) throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        let file = folder.appendingPathComponent("outline.md")
        let path = self.path
        let incoming = Data("download".utf8)
        @Sendable func create() throws {
            try LampWorkspaceTextFileStore.createMarkdownDocument(named: "outline", in: folder, initialContents: "mine")
        }
        @Sendable func install() throws {
            let intake = try store.takeInDocument(downloaded: incoming, path: path, agreedDigest: nil, localDevice: "Mac")
            #expect(intake.observed.data == (createFirst ? Data("mine".utf8) : nil))
        }

        // Start the other operation at creation's final name check or
        // after intake saw absence. A bypass also releases the first holder.
        let attempted = DispatchSemaphore(value: 0)
        let contended = LockedValue(false)
        let done = DispatchGroup()
        let compete: @Sendable (URL) -> Void = { url in
            #expect(url == file)
            DispatchQueue.global().async(group: done) {
                defer { attempted.signal() }
                do {
                    try FileLocks.$onContention.withValue({ destination in
                        contended.withLock { $0 = destination == file }
                        attempted.signal()
                    }) {
                        if createFirst {
                            try install()
                        } else {
                            do {
                                try create()
                                Issue.record("Creation took the download's name")
                            } catch let error as CocoaError where error.code == .fileWriteFileExists {}
                        }
                    }
                } catch { Issue.record(error) }
            }
            attempted.wait()
        }
        do {
            defer { done.wait() }
            if createFirst {
                try FileLocks.$onAcquisition.withValue(compete) { try create() }
            } else {
                try LampWritingDocumentStore.$beforeInstall.withValue(compete) { try install() }
            }
        }
        #expect(contended.withLock { $0 })
        #expect(try Data(contentsOf: file) == incoming)
        let copies = try store.documents(writingID: "w").filter(\.isKeptCopy)
        #expect(copies.map(\.text) == (createFirst ? ["mine"] : []))
    }

    @Test func anOpenedFileSaveDuringIntakeSurvivesTheReplacement() async throws {
        try await checkSaveDuringIntake(topLevelRestore: false)
    }

    @Test func aTopLevelRestoreWaitsForIntake() async throws {
        try await checkSaveDuringIntake(topLevelRestore: true)
    }

    @Test func aLongSSpellingContendsWithIntakeOfStudy() async throws {
        try await checkSaveDuringIntake(topLevelRestore: false, name: "study.md", openedAs: "\u{17F}tudy.md")
    }

    private func checkSaveDuringIntake(
        topLevelRestore: Bool, name: String = "outline.md", openedAs: String? = nil
    ) async throws {
        // Never block a cooperative worker while the writer needs the workspace actor.
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Result {
                    try contendWithIntake(topLevelRestore: topLevelRestore, name: name, openedAs: openedAs)
                })
            }
        }
    }

    private func contendWithIntake(topLevelRestore: Bool, name: String, openedAs: String?) throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: name)
        let file = folder.appendingPathComponent(openedAs ?? name)
        try store.write(Data("local".utf8), writingID: "w", name: name, replacing: nil)
        // The lock folds on every volume, even where the two files are distinct.
        let sameFile = FileManager.default.fileExists(atPath: file.path)
        let attempted = DispatchSemaphore(value: 0)
        let contended = LockedValue(false)
        let result = LockedValue<LampWorkspaceTextFileStore.SaveResult?>(nil)
        let saves = DispatchGroup()
        // This callback runs after the pass has read "local", under its lock.
        // Release intake only when the save has tried that lock. If it
        // bypasses the lock entirely, let intake finish and fail the test.
        let decision = try store.takeIn(
            downloaded: Data("remote".utf8), path: path, agreedDigest: digest("base"), localDevice: "Mac"
        ) { _, _ in
            saves.enter()
            Task { @LampWritingWorkspaceFiles in
                defer { attempted.signal(); saves.leave() }
                do {
                    try FileLocks.$onContention.withValue({ url in
                        contended.withLock { $0 = url == file }
                        attempted.signal()
                    }) {
                        if topLevelRestore {
                            try LampWorkspaceTextFileStore.write("editor", to: file, in: folder)
                        } else {
                            let answer = try LampWorkspaceTextFileStore.writeOpened(
                                "editor", to: file, in: folder, expecting: .text("local")
                            )
                            result.withLock { $0 = answer.result }
                        }
                    }
                } catch {
                    Issue.record(error)
                }
            }
            attempted.wait()
        }
        saves.wait()
        guard case .takeKeepingHeldAs(let copy) = decision else {
            Issue.record("Expected a kept copy")
            return
        }
        #expect(contended.withLock { $0 })
        #expect(try Data(contentsOf: folder.appendingPathComponent(copy)) == Data("local".utf8))
        if topLevelRestore {
            #expect(try Data(contentsOf: file) == Data("editor".utf8))
        } else {
            #expect(result.withLock { $0 } == (sameFile ? .changed("remote") : .removed))
            #expect(try Data(contentsOf: folder.appendingPathComponent(name)) == Data("remote".utf8))
        }
    }

    @LampWritingWorkspaceFiles
    @Test func anOpenedSaveRespectsRemovalAndAnInterveningCreation() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        let file = folder.appendingPathComponent("outline.md")
        try store.takeIn(downloaded: Data("A".utf8), path: path, agreedDigest: nil, localDevice: "Mac")
        try store.remove(path: path, agreedDigest: digest("A"), localDevice: "Mac")
        #expect(try LampWorkspaceTextFileStore.writeOpened("edit", to: file, in: folder, expecting: .text("A")).result
            == .removed)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try LampWorkspaceTextFileStore.writeOpened("B", to: file, in: folder, expecting: .absent).result
            == .saved(previous: nil))
        #expect(try LampWorkspaceTextFileStore.writeOpened("edit", to: file, in: folder, expecting: .absent).result
            == .changed("B"))
        #expect(try Data(contentsOf: file) == Data("B".utf8))
    }

    /// A save over a copy that changed since the editor opened it writes
    /// nothing, so a download taken in between is never written over.
    @Test func aSaveOverAChangedCopyIsRefused() throws {
        let store = try temporaryStore()
        try store.write(Data("opened".utf8), writingID: "w", name: "outline.md", replacing: nil)
        try store.takeIn(downloaded: Data("arrived".utf8), path: path, agreedDigest: digest("opened"), localDevice: "Mac")
        #expect(try !store.write(Data("typed".utf8), writingID: "w", name: "outline.md", replacing: Data("opened".utf8)))
        #expect(try !store.write(Data("typed".utf8), writingID: "w", name: "outline.md", replacing: nil))
        #expect(try store.documents(writingID: "w").map(\.text) == ["arrived"])
        #expect(try store.write(Data("typed".utf8), writingID: "w", name: "outline.md", replacing: Data("arrived".utf8)))
        #expect(try store.documents(writingID: "w").map(\.text) == ["typed"])
    }

    @Test func aPathRemovalIsRemoteUnlessTheWriterDeletedHere() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let watch = LampDocumentPublication.watch(try store.url(writingID: "w", name: "outline.md"))
        let agreed = digest("x")

        try store.write(Data("x".utf8), writingID: "w", name: "outline.md", replacing: nil)
        try store.remove(path: path, agreedDigest: agreed, localDevice: "iPhone")
        #expect(watch.latest?.source == .remoteRemoval)

        try store.write(Data("x".utf8), writingID: "w", name: "outline.md", replacing: nil)
        try store.remove(path: path, agreedDigest: agreed, localDevice: "iPhone", source: .localRemoval)
        #expect(watch.latest?.source == .localRemoval)
    }

    @Test func aDeletionRemovesTheFileAndIsDatedAfterTheSaveItRemoves() throws {
        let store = try temporaryStore()
        try store.write(Data("x".utf8), writingID: "w", name: "outline.md", replacing: nil)
        let agreed = LampSyncContentRevision.digest(for: Data("x".utf8))
        #expect(try store.remove(path: path, agreedDigest: agreed, localDevice: "Mac") == nil)
        #expect(try store.documents(writingID: "w").isEmpty)
        try store.remove(writingID: "w", name: "outline.md")
        #expect(LampWritingDocumentStore.deletionTime(of: path, members: [path: 5_000], now: 4_000) == 5_001)
        #expect(LampWritingDocumentStore.deletionTime(of: path, members: [path: 5_000], now: 9_000) == 9_000)
        #expect(LampWritingDocumentStore.deletionTime(of: path, members: [:], now: 9_000) == 9_000)
    }

    @Test func aDeletionReturnsTheListedSpellingOfTheKeptCopy() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let name = "Café.md"
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: name)
        try store.write(Data("edited".utf8), writingID: "w", name: name, replacing: nil)
        let copy = try #require(try store.remove(path: path, agreedDigest: nil, localDevice: "Mac"))
        let listed = try #require(try store.documents(writingID: "w").first)
        #expect(copy.utf8.elementsEqual(listed.name.utf8))
    }

    /// A deletion made elsewhere never takes an edit made here since this
    /// device last agreed with the server: the edit is kept as a copy.
    @Test func aDeletionKeepsAnEditMadeHere() throws {
        let store = try temporaryStore()
        try store.write(Data("edited".utf8), writingID: "w", name: "outline.md", replacing: nil)
        let agreed = LampSyncContentRevision.digest(for: Data("as sent".utf8))
        let copy = try #require(try store.remove(path: path, agreedDigest: agreed, localDevice: "iPhone"))
        #expect(LampWritingWorkspaceLayout.isKeptCopy(copy))
        #expect(try store.documents(writingID: "w").map(\.name) == [copy])
        #expect(try store.documents(writingID: "w").map(\.text) == ["edited"])
        // Never agreed at all, as a document made here and not yet sent.
        try store.write(Data("new".utf8), writingID: "w", name: "outline.md", replacing: nil)
        #expect(try store.remove(path: path, agreedDigest: nil, localDevice: "iPhone") != nil)
        #expect(try store.documents(writingID: "w").count == 2)
    }

    /// A deleted writing's documents go with it: removed here, and every
    /// one held here or on the server recorded as deleted. A writing still
    /// held, however its id is spelled, keeps its own.
    @Test func aDeletedWritingsDocumentsGoWithIt() throws {
        let store = try temporaryStore()
        try store.write(Data("a".utf8), writingID: "gone", name: "outline.md", replacing: nil)
        try store.write(Data("b".utf8), writingID: "kept", name: "outline.md", replacing: nil)
        let onServer = try LampWritingWorkspaceLayout.documentPath(writingID: "gone", name: "sources.md")
        let held = try LampWritingWorkspaceLayout.documentPath(writingID: "gone", name: "outline.md")
        let other = try LampWritingWorkspaceLayout.documentPath(writingID: "kept", name: "outline.md")
        let watch = LampDocumentPublication.watch(try store.url(writingID: "gone", name: "outline.md"))
        let owners = LampSyncWritingFiles.Sweep(rows: (["kept"], [], []), inUse: [])
        let deletions = try store.removeFiles(
            of: ["gone": 4_000, "KEPT": 4_000].filter { owners.sweeps($0.key) }, members: [onServer: 5_000, other: 1]
        )
        #expect(watch.latest?.source == .remoteRemoval && watch.latest?.before.data == Data("a".utf8))
        #expect(deletions == [held: 4_000, onServer: 5_001])
        #expect(try store.documents(writingID: "gone").isEmpty)
        #expect(try store.documents(writingID: "kept").map(\.text) == ["b"])
    }

    /// The workspace's other files, Lamp's own and the draft, are never
    /// listed or gathered.
    @Test func onlyDocumentsAreListed() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.rootURL) }
        let folder = store.folderURL(writingID: "w")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("context"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("folder.md"), withIntermediateDirectories: true)
        for name in ["draft.md", "AGENTS.md", "opencode.json", ".x.md", "context/a.md"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        try Data("y".utf8).write(to: folder.appendingPathComponent("Ro\u{308}mer.md"))
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("link.md"), withDestinationURL: folder.appendingPathComponent("draft.md")
        )
        let documents = try store.documents(writingID: "w")
        #expect(documents.map(\.name) == ["R\u{F6}mer.md"])
        #expect(try store.held().keys.sorted() == [try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "R\u{F6}mer.md")])
    }
}

/// A value read and written under a lock, from the race tests' threads.
final class LockedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}
