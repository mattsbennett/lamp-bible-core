import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// The folder provider's store, against a real folder. iCloud's eviction is
/// played by a `.name.icloud` placeholder, and its download by the
/// `startDownloading` seam putting the file back.
struct LampSyncDirectoryStoreTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-directory-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func put(_ text: String, at path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func contents(_ path: String) -> String? {
        (try? Data(contentsOf: root.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
    }

    private func revision(of text: String) -> String {
        LampSyncDirectoryStore.revision(forDigest: LampSyncContentRevision.digest(for: Data(text.utf8)))
    }

    /// Evicts a file: iCloud leaves `.name.icloud` in its place.
    private func evict(_ path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.moveItem(at: url, to: LampSyncDirectoryStore.placeholder(for: url))
    }

    /// A store whose download request brings an evicted file back.
    private func store(
        timeout: Duration = .seconds(5), versions: StagedVersions? = nil
    ) -> LampSyncDirectoryStore {
        LampSyncDirectoryStore(
            root: root, downloadTimeout: timeout, conflictVersions: versions?.seam ?? .empty
        ) { url in
            let placeholder = LampSyncDirectoryStore.placeholder(for: url)
            if FileManager.default.fileExists(atPath: placeholder.path) {
                try FileManager.default.moveItem(at: placeholder, to: url)
            }
        }
    }

    private func pathStore() -> LampSyncDirectoryStore {
        // These temporary files have one writer. Exercise the real provider
        // without requiring the OS file coordination service.
        LampSyncDirectoryStore(
            root: root, downloadTimeout: .seconds(5), conflictVersions: .empty,
            coordination: .uncoordinated, startDownloading: { _ in }
        )
    }

    /// Every call, since a pass that took one "nothing there" for an answer
    /// would act on it, and one write would make the folder again.
    @Test func aRequiredFolderThatIsMissingStopsEveryCall() async throws {
        let store = store().requiringRoot()
        let file = root.appendingPathExtension("file"), scratch = root.appendingPathExtension("scratch")
        try Data("New".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try await store.list(directory: "Notes") == nil)
        #expect(try await store.read(path: "Notes/a.lamp") == nil)

        try FileManager.default.removeItem(at: root)
        let calls: [(String, () async throws -> Void)] = [
            ("list the root", { _ = try await store.list(directory: "") }),
            ("list", { _ = try await store.list(directory: "Notes/") }),
            ("read", { _ = try await store.read(path: "Notes/a.lamp") }),
            ("read to a file", { _ = try await store.read(path: "Notes/a.lamp", into: scratch) }),
            ("read the start", { _ = try await store.readPrefix(path: "Notes/a.lamp", count: 4) }),
            ("revision", { _ = try await store.revision(path: "Notes/a.lamp") }),
            ("read with versions", { _ = try await store.readWithVersions(path: "Notes/a.lamp", into: scratch) }),
            ("has versions", { _ = try await store.hasVersions(path: "Notes/a.lamp") }),
            ("resolve", { try await store.resolveVersions(of: "Notes/a.lamp", keeping: "r", resolving: []) }),
            ("write", { _ = try await store.write(Data("New".utf8), to: "Notes/a.lamp", condition: .ifAbsent) }),
            ("write a file", { _ = try await store.write(fileAt: file, to: "Notes/a.lamp", condition: .unconditional) }),
            ("delete", { try await store.delete(path: "Notes/a.lamp", condition: .unconditional) }),
        ]
        for (name, call) in calls {
            await #expect(throws: LampSyncDirectoryStore.StoreError.missingRoot, "\(name)") { try await call() }
            #expect(!FileManager.default.fileExists(atPath: root.path), "\(name)")
        }
    }

    /// What stops a pass whose folder sync no longer points at.
    @Test func aCancelledTaskTouchesNothing() async throws {
        try put("Old", at: "Notes/a.lamp")
        let store = store(), revision = revision(of: "Old")
        let scratch = root.appendingPathExtension("scratch")
        defer { try? FileManager.default.removeItem(at: root) }
        let calls: [(String, @Sendable () async throws -> Void)] = [
            ("list", { _ = try await store.list(directory: "Notes/") }),
            ("read", { _ = try await store.read(path: "Notes/a.lamp", into: scratch) }),
            ("revision", { _ = try await store.revision(path: "Notes/a.lamp") }),
            ("write a new file", { _ = try await store.write(Data("New".utf8), to: "Notes/b.lamp", condition: .ifAbsent) }),
            ("write over one", { _ = try await store.write(Data("New".utf8), to: "Notes/a.lamp", condition: .ifRevision(revision)) }),
            ("delete", { try await store.delete(path: "Notes/a.lamp", condition: .unconditional) }),
        ]
        for (name, call) in calls {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await call()
            }
            await #expect(throws: CancellationError.self, "\(name)") { try await task.value }
        }
        #expect(contents("Notes/a.lamp") == "Old")
        #expect(contents("Notes/b.lamp") == nil)
    }

    /// A first sync makes its folder, once, and no write makes it after that.
    @Test func onlyAFirstSyncMakesTheFolder() async throws {
        try FileManager.default.removeItem(at: root)
        #expect(try await store().list(directory: "") == nil)
        #expect(try await store().read(path: "Notes/a.lamp") == nil)
        await #expect(throws: LampSyncDirectoryStore.StoreError.missingRoot) {
            try await store().write(Data("New".utf8), to: "Notes/a.lamp", condition: .ifAbsent)
        }
        #expect(!FileManager.default.fileExists(atPath: root.path))

        let made = try store().makingRoot()
        _ = try await made.write(Data("New".utf8), to: "Notes/a.lamp", condition: .ifAbsent)
        #expect(contents("Notes/a.lamp") == "New")
        #expect(try await store().makingRoot().read(path: "Notes/a.lamp") != nil, "one that is there is left alone")
        try FileManager.default.removeItem(at: root)
        await #expect(throws: LampSyncDirectoryStore.StoreError.missingRoot) { try await made.list(directory: "") }
        _ = try made.makingRoot()
        #expect(!FileManager.default.fileExists(atPath: root.path), "nor is a required one made for a first sync")
    }

    /// A disk that isn't mounted takes the folder's own parent with it.
    @Test func aFirstSyncDoesNotMakeWhatHoldsTheFolder() throws {
        let store = LampSyncDirectoryStore(
            root: root.appendingPathComponent("Disk/Sync"), downloadTimeout: .seconds(5), conflictVersions: .empty,
            coordination: .uncoordinated, startDownloading: { _ in }
        )
        #expect(throws: LampSyncDirectoryStore.StoreError.missingRoot) { try store.makingRoot() }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Disk").path))
    }

    /// Between the look for the folder and the write itself, which another
    /// writer can hold back.
    @Test(arguments: [LampSyncWriteCondition.ifAbsent, .unconditional, .ifRevision("\"other\"")])
    func aFolderThatGoesAsAWriteWaitsIsNotMadeAgain(condition: LampSyncWriteCondition) async throws {
        try put("Old", at: "Notes/a.lamp")
        let root = root
        let store = waiting { try FileManager.default.removeItem(at: root) }
        await #expect(throws: LampSyncDirectoryStore.StoreError.missingRoot) {
            try await store.write(Data("New".utf8), to: "Notes/b.lamp", condition: condition)
        }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    /// Between the look for the folder and making the one its file goes in.
    @Test func aFolderThatGoesBeforeItsOwnAreMadeIsNotMadeAgain() throws {
        let store = store().requiringRoot()
        try FileManager.default.removeItem(at: root)
        #expect(throws: LampSyncDirectoryStore.StoreError.missingRoot) { try store.makeFolders(for: "Notes/Deep/b.lamp") }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    /// A store whose turn at a file comes after `meanwhile`.
    private func waiting(_ meanwhile: @escaping @Sendable () throws -> Void) -> LampSyncDirectoryStore {
        LampSyncDirectoryStore(
            root: root, downloadTimeout: .seconds(5), conflictVersions: .empty,
            coordination: .init { url, _, body in
                try meanwhile()
                try body(url)
            },
            startDownloading: { _ in }
        )
    }

    @Test func aTaskCancelledAsItWaitsItsTurnChangesNothing() async throws {
        try put("Old", at: "Notes/a.lamp")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = waiting { withUnsafeCurrentTask { $0?.cancel() } }
        let revision = revision(of: "Old"), scratch = root.appendingPathExtension("scratch")
        let calls: [(String, @Sendable () async throws -> Void)] = [
            ("write a new file", { _ = try await store.write(Data("New".utf8), to: "Notes/b.lamp", condition: .ifAbsent) }),
            ("write over one", { _ = try await store.write(Data("New".utf8), to: "Notes/a.lamp", condition: .ifRevision(revision)) }),
            ("delete", { try await store.delete(path: "Notes/a.lamp", condition: .unconditional) }),
            ("read", { _ = try await store.read(path: "Notes/a.lamp", into: scratch) }),
        ]
        for (name, call) in calls {
            await #expect(throws: CancellationError.self, "\(name)") { try await Task { try await call() }.value }
        }
        #expect(contents("Notes/a.lamp") == "Old")
        #expect(contents("Notes/b.lamp") == nil)
        #expect(!FileManager.default.fileExists(atPath: scratch.path))
    }

    @Test(arguments: WorkspacePathExamples.names)
    func workspaceNamesSurviveWriteListingAndRead(_ name: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let provider = pathStore()
        let context = "Workspaces/Writing/w/Context"
        let filename = name + ".pdf"
        let data = Data(name.utf8)
        for directory in [context, context + "/" + name] {
            let path = directory + "/" + filename
            _ = try await provider.write(data, to: path, condition: .ifAbsent)
            let listed = try #require(try await provider.list(directory: directory))
            let entry = try #require(listed.first { !$0.isDirectory })
            #expect(entry.name.utf8.elementsEqual(filename.utf8))
            #expect(entry.path.utf8.elementsEqual(path.utf8))
            #expect(try await provider.read(path: entry.path)?.data == data)
            try evict(path)
            let evicted = try #require(try await provider.list(directory: directory))
            #expect(evicted.contains { $0.name.utf8.elementsEqual(filename.utf8) })
        }
    }

    @Test func aLinkImmediatelyBeforeAMarkedNameCannotRedirectAWrite() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked"), withDestinationURL: target)
        let provider = pathStore()
        for name in WorkspacePathExamples.names {
            let path = "linked/" + name + ".pdf"
            await #expect(throws: LampSyncDirectoryStore.StoreError.unsafePath(path)) {
                try await provider.write(Data(), to: path, condition: .ifAbsent)
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
        for bad in WorkspacePathExamples.unsafe + ["w/"] {
            await #expect(throws: LampSyncDirectoryStore.StoreError.unsafePath(bad)) {
                try await provider.read(path: bad)
            }
        }
    }

    @Test func aListingNamesEvictedFilesAndCarriesNoRevisions() async throws {
        try put("kjv", at: "Translations/kjv.lamp")
        try put("web", at: "Translations/web.lamp")
        try evict("Translations/web.lamp")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Translations/nested"), withIntermediateDirectories: true
        )
        for invalid in ["/Translations", "Translations//"] {
            await #expect(throws: LampSyncDirectoryStore.StoreError.self) {
                try await store().list(directory: invalid)
            }
        }
        let listed = try #require(try await store().list(directory: "Translations/"))
        #expect(listed.map(\.name) == ["kjv.lamp", "nested", "web.lamp"])
        #expect(listed.map(\.path) == ["Translations/kjv.lamp", "Translations/nested", "Translations/web.lamp"])
        #expect(listed.map(\.isDirectory) == [false, true, false])
        #expect(listed.allSatisfy { $0.revision == nil })
        #expect(try await store().list(directory: "Notes/") == nil)
    }

    @Test func aReadNamesTheRevisionOfTheBytesItCopied() async throws {
        try put("notes", at: "Notes/notes.lamp")
        let file = try #require(try await store().read(path: "Notes/notes.lamp"))
        #expect(file.data == Data("notes".utf8))
        #expect(file.revision == revision(of: "notes"))
        #expect(try await store().revision(path: "Notes/notes.lamp") == revision(of: "notes"))
        #expect(try await store().read(path: "Notes/missing.lamp") == nil)
        #expect(try await store().revision(path: "Notes/missing.lamp") == nil)
    }

    /// The copy keeps the file's date, downloaded or not: iOS merges an
    /// iCloud deck by it, since the listing has none, and a copy dated when
    /// it was read would look newer than anything this device changed since.
    @Test func aReadKeepsTheFilesModificationDate() async throws {
        let dated = Date(timeIntervalSince1970: 1_234)
        try put("notes", at: "Notes/notes.lamp")
        try put("web", at: "Translations/web.lamp")
        for path in ["Notes/notes.lamp", "Translations/web.lamp"] {
            try FileManager.default.setAttributes(
                [.modificationDate: dated], ofItemAtPath: root.appendingPathComponent(path).path
            )
        }
        try evict("Translations/web.lamp")
        for path in ["Notes/notes.lamp", "Translations/web.lamp"] {
            let destination = LampSyncScratchFile.url()
            defer { try? FileManager.default.removeItem(at: destination) }
            let file = try #require(try await store().read(path: path, into: destination))
            let date = try file.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            #expect(date == dated, "\(path)")
        }
    }

    @Test func anEvictedFileIsDownloadedBeforeItIsRead() async throws {
        try put("web", at: "Translations/web.lamp")
        try evict("Translations/web.lamp")
        let file = try #require(try await store().read(path: "Translations/web.lamp"))
        #expect(file.data == Data("web".utf8))
    }

    /// A file that never arrives is an error, never "absent", or the plan
    /// would upload over it.
    @Test func anEvictedFileThatNeverArrivesIsAnError() async throws {
        try put("web", at: "Translations/web.lamp")
        try evict("Translations/web.lamp")
        let stalled = LampSyncDirectoryStore(root: root, downloadTimeout: .milliseconds(10)) { _ in }
        await #expect(throws: LampSyncDirectoryStore.StoreError.unreadable("Translations/web.lamp")) {
            try await stalled.read(path: "Translations/web.lamp")
        }
    }

    @Test func writesHoldTheirConditions() async throws {
        let store = store()
        let first = try await store.write(Data("one".utf8), to: "Notes/notes.lamp", condition: .ifAbsent)
        #expect(first == revision(of: "one"))
        await #expect(throws: LampSyncConditionalWrite.WriteError.conflict) {
            try await store.write(Data("again".utf8), to: "Notes/notes.lamp", condition: .ifAbsent)
        }
        await #expect(throws: LampSyncConditionalWrite.WriteError.conflict) {
            try await store.write(Data("two".utf8), to: "Notes/notes.lamp", condition: .ifRevision(revision(of: "other")))
        }
        #expect(contents("Notes/notes.lamp") == "one")
        let second = try await store.write(Data("two".utf8), to: "Notes/notes.lamp", condition: .ifRevision(first!))
        #expect(second == revision(of: "two") && contents("Notes/notes.lamp") == "two")
    }

    @Test func aFileIsWrittenFromDisk() async throws {
        let source = LampSyncScratchFile.url()
        defer { try? FileManager.default.removeItem(at: source) }
        try Data("from disk".utf8).write(to: source)
        let written = try await store().write(fileAt: source, to: "BookMedia/b/images/a.png", condition: .ifAbsent)
        #expect(written == revision(of: "from disk") && contents("BookMedia/b/images/a.png") == "from disk")
    }

    /// An evicted file is still there: creating one where it stands is
    /// refused, and replacing it is checked against the downloaded bytes.
    @Test func anEvictedFileIsNeverWrittenOverBlindly() async throws {
        try put("web", at: "Translations/web.lamp")
        try evict("Translations/web.lamp")
        await #expect(throws: LampSyncConditionalWrite.WriteError.conflict) {
            try await store().write(Data("mine".utf8), to: "Translations/web.lamp", condition: .ifAbsent)
        }
        let replaced = try await store().write(
            Data("mine".utf8), to: "Translations/web.lamp", condition: .ifRevision(revision(of: "web"))
        )
        #expect(replaced == revision(of: "mine") && contents("Translations/web.lamp") == "mine")
    }

    @Test func aDeleteRemovesOnlyTheCopyItWasAskedTo() async throws {
        try put("one", at: "Notes/notes.lamp")
        let store = store()
        await #expect(throws: LampSyncConditionalWrite.WriteError.conflict) {
            try await store.delete(path: "Notes/notes.lamp", condition: .ifRevision(revision(of: "other")))
        }
        #expect(contents("Notes/notes.lamp") == "one")
        try await store.delete(path: "Notes/notes.lamp", condition: .ifRevision(revision(of: "one")))
        #expect(contents("Notes/notes.lamp") == nil)
        // Already gone counts as done.
        try await store.delete(path: "Notes/notes.lamp", condition: .ifRevision(revision(of: "one")))
    }

    @Test func linksAndEscapesAreRefused() async throws {
        let outside = root.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Notes"), withDestinationURL: outside)
        await #expect(throws: LampSyncDirectoryStore.StoreError.unsafePath("Notes/notes.lamp")) {
            try await store().write(Data("x".utf8), to: "Notes/notes.lamp", condition: .ifAbsent)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        await #expect(throws: LampSyncDirectoryStore.StoreError.unsafePath("../x.lamp")) {
            try await store().read(path: "../x.lamp")
        }
    }

    /// The whole pass's first step on the folder provider: an unchanged
    /// library is listed without reading one file.
    @Test func aPlanOverTheFolderReadsNothingForRecordedMembers() async throws {
        try put("kjv", at: "Translations/kjv.lamp")
        try evict("Translations/kjv.lamp")
        let manifest = try LampSyncLibraryManifest()
            .recordingWrite("Translations/kjv.lamp", revision: revision(of: "kjv"), replacing: nil, at: 1)
        let untouched = LampSyncDirectoryStore(root: root) { _ in
            Issue.record("A recorded member was downloaded just to be compared")
        }
        let listing = try await LampSyncFilePlan.listing(in: untouched, manifest: manifest)
        #expect(listing == ["Translations/kjv.lamp": revision(of: "kjv")])
    }

    // MARK: - Conflict versions

    /// Two copies another device wrote, staged as iCloud would keep them.
    private func stageVersions(_ texts: [String], of path: String) throws -> StagedVersions {
        let staged = StagedVersions()
        let side = root.deletingLastPathComponent().appendingPathComponent("versions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: side, withIntermediateDirectories: true)
        for (index, text) in texts.enumerated() {
            let url = side.appendingPathComponent("\(index)")
            try Data(text.utf8).write(to: url)
            staged.add(url, to: root.appendingPathComponent(path))
        }
        return staged
    }

    @Test func aReadWithVersionsCopiesOutEachOne() async throws {
        try put("current", at: "lamp-bible.lampsync")
        let staged = try stageVersions(["mine", "theirs"], of: "lamp-bible.lampsync")
        let store = store(versions: staged)
        #expect(try await store.hasVersions(path: "lamp-bible.lampsync"))
        await #expect(throws: LampSyncDirectoryStore.StoreError.unresolvedVersions("lamp-bible.lampsync")) {
            try await store.read(path: "lamp-bible.lampsync")
        }
        let destination = LampSyncScratchFile.url()
        defer { try? FileManager.default.removeItem(at: destination) }
        let (current, versions) = try await store.readWithVersions(path: "lamp-bible.lampsync", into: destination)
        defer { for version in versions { try? FileManager.default.removeItem(at: version.url) } }
        #expect(current?.revision == revision(of: "current"))
        #expect(versions.compactMap(\.revision).sorted() == [revision(of: "mine"), revision(of: "theirs")].sorted())
        #expect(try versions.map { String(decoding: try Data(contentsOf: $0.url), as: UTF8.self) }.sorted()
            == ["mine", "theirs"])
        #expect(try await store.readWithVersions(path: "missing", into: destination).current == nil)
    }

    /// A version's copy outlives the read, so it is a scratch file of its own,
    /// and a copy keeps the other device's date. Out at a scratch name with
    /// that date, the phone's launch sweep would take it before the settings
    /// store had read it.
    @Test func aVersionsCopyIsNotSweptAndLeavesNothingBehind() async throws {
        try put("current", at: "lamp-bible.lampsync")
        let staged = try stageVersions(["mine", "theirs"], of: "lamp-bible.lampsync")
        for version in staged.seam.unresolved(root.appendingPathComponent("lamp-bible.lampsync")) {
            try LaunchSweep.backdate(version)
        }
        let launch = LaunchSweep.launch()
        let destination = LampSyncScratchFile.url()
        defer { try? FileManager.default.removeItem(at: destination) }
        let (_, versions) = try await store(versions: staged)
            .readWithVersions(path: "lamp-bible.lampsync", into: destination)
        defer { for version in versions { try? FileManager.default.removeItem(at: version.url) } }
        #expect(versions.count == 2)
        for version in versions {
            // One file, directly in the temporary directory, as the caller
            // was promised: removing it is removing all of it.
            #expect(LaunchSweep.entry(holding: version.url) == version.url)
            #expect(try !LaunchSweep.takes(entryHolding: version.url, launchedAt: launch))
            #expect(try Data(contentsOf: version.url).isEmpty == false)
            try FileManager.default.removeItem(at: version.url)
            #expect(!FileManager.default.fileExists(atPath: version.url.path))
        }
    }

    /// A version the provider names as a symbolic link is refused, and the
    /// file it points to, outside the scratch, is neither read nor re-dated.
    @Test func aVersionThatIsALinkIsRefusedAndItsTargetLeftAlone() async throws {
        try put("current", at: "lamp-bible.lampsync")
        let side = root.deletingLastPathComponent().appendingPathComponent("versions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: side, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: side) }
        let target = side.appendingPathComponent("elsewhere")
        try Data("someone else's file".utf8).write(to: target)
        try LaunchSweep.backdate(target)
        let link = side.appendingPathComponent("0")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let staged = StagedVersions()
        staged.add(link, to: root.appendingPathComponent("lamp-bible.lampsync"))
        let destination = LampSyncScratchFile.url()
        defer { try? FileManager.default.removeItem(at: destination) }

        await #expect(throws: LampSyncDirectoryStore.StoreError.unsafePath("lamp-bible.lampsync")) {
            let (_, versions) = try await store(versions: staged)
                .readWithVersions(path: "lamp-bible.lampsync", into: destination)
            for version in versions { try? FileManager.default.removeItem(at: version.url) }
        }
        #expect(try LaunchSweep.modified(target) == LaunchSweep.oldDate, "its target is not re-dated")
        #expect(try Data(contentsOf: target) == Data("someone else's file".utf8))
    }

    @Test func aResolvingWriteResolvesOnlyTheVersionsNamed() async throws {
        try put("current", at: "lamp-bible.lampsync")
        let staged = try stageVersions(["mine", "theirs"], of: "lamp-bible.lampsync")
        let store = store(versions: staged)
        await #expect(throws: LampSyncConditionalWrite.WriteError.conflict) {
            try await store.resolveVersions(
                of: "lamp-bible.lampsync", writing: Data("merged".utf8),
                ifRevision: revision(of: "other"), resolving: [revision(of: "mine")]
            )
        }
        // One merged that has gone since: the bytes may say what it said.
        await #expect(throws: LampSyncConditionalWrite.WriteError.conflict) {
            try await store.resolveVersions(
                of: "lamp-bible.lampsync", writing: Data("merged".utf8),
                ifRevision: revision(of: "current"), resolving: [revision(of: "mine"), revision(of: "gone")]
            )
        }
        #expect(contents("lamp-bible.lampsync") == "current" && staged.count == 2)
        let written = try await store.resolveVersions(
            of: "lamp-bible.lampsync", writing: Data("merged".utf8),
            ifRevision: revision(of: "current"), resolving: [revision(of: "mine")]
        )
        #expect(written == revision(of: "merged") && contents("lamp-bible.lampsync") == "merged")
        // One that arrived after the read, or wasn't merged, stays.
        #expect(staged.count == 1)
        #expect(try await store.hasVersions(path: "lamp-bible.lampsync"))
    }

    @Test func versionsAreResolvedWithNothingWritten() async throws {
        let path = "Notes/notes.lamp", file = root.appendingPathComponent(path)
        try put("current", at: path)
        let staged = try stageVersions(["mine", "theirs"], of: path)
        let store = store(versions: staged)
        let written = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        func refuses(_ why: Comment, keeping kept: String, resolving: [String]) async {
            await #expect(throws: LampSyncConditionalWrite.WriteError.conflict, why) {
                try await store.resolveVersions(of: path, keeping: kept, resolving: Set(resolving.map(revision(of:))))
            }
            #expect(staged.count == 2, why)
        }
        await refuses("the file moved", keeping: revision(of: "other"), resolving: ["mine"])
        await refuses("one of them has gone", keeping: revision(of: "current"), resolving: ["mine", "gone"])
        await #expect(throws: LampSyncConditionalWrite.WriteError.conflict, "the file is gone") {
            try await store.resolveVersions(of: "Notes/gone.lamp", keeping: revision(of: "current"), resolving: [])
        }

        try await store.resolveVersions(of: path, keeping: revision(of: "current"), resolving: [revision(of: "mine")])
        #expect(staged.count == 1, "one that wasn't named stays")
        #expect(contents(path) == "current")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int == written)
    }

    @Test func aListingSaysWhichFilesHaveVersionsAndReadsNone() async throws {
        for name in ["a", "b", "c"] { try put(name, at: "Notes/\(name).lamp") }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Notes/Folder"), withIntermediateDirectories: true
        )
        try evict("Notes/c.lamp")
        // Out of reach, so that a listing that read a version would throw.
        let staged = StagedVersions(), asked = StagedVersions()
        for name in ["b", "c"] {
            staged.add(root.appendingPathComponent("nowhere"), to: root.appendingPathComponent("Notes/\(name).lamp"))
        }
        let store = LampSyncDirectoryStore(root: root, conflictVersions: .init(
            unresolved: { asked.add($0, to: $0); return staged.seam.unresolved($0) }, resolve: { _, _ in }
        )) { _ in }
        let entries = try #require(try await store.list(directory: "Notes/"))
        #expect(entries.filter(\.hasVersions).map(\.name) == ["b.lamp", "c.lamp"])
        #expect(asked.count == 3, "each file is asked once, and no folder")
    }

    @Test func anUpdateFoldsInVersionsAndResolvesThem() async throws {
        let path = LampSyncSettingsStore.path
        func bundle(_ module: String) throws -> Data {
            try LampSyncSettingsBundle(
                manifest: try LampSyncLibraryManifest().recordingWrite(
                    "Notes/\(module).lamp", revision: "\"\(module)\"", replacing: nil, at: 1
                )
            ).encoded()
        }
        try bundle("current").write(to: root.appendingPathComponent(path))
        let staged = StagedVersions()
        let side = root.deletingLastPathComponent().appendingPathComponent("versions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: side, withIntermediateDirectories: true)
        try bundle("lost").write(to: side.appendingPathComponent("lost"))
        staged.add(side.appendingPathComponent("lost"), to: root.appendingPathComponent(path))
        let store = store(versions: staged)

        let read = try #require(try await LampSyncSettingsStore.read(from: store))
        #expect(read.versions.map { $0.bundle.manifest.paths } == [["Notes/lost.lamp"]])
        #expect(try await LampSyncSettingsStore.hasChanged(since: read.revision, in: store))

        // With nothing to merge them, versions stop the update untouched.
        await #expect(throws: LampSyncSettingsStore.StoreError.versionsNeedAMerge) {
            try await LampSyncSettingsStore.update(in: store, patience: .immediate) { _ in }
        }
        #expect(staged.count == 1)

        // An update that changes nothing still writes, to resolve them.
        let written = try await LampSyncSettingsStore.update(
            in: store, patience: .immediate, mergingVersion: { $0.manifest = $0.manifest.merged(with: $1.bundle.manifest) }
        ) { _ in }
        #expect(written.bundle.manifest.paths == ["Notes/current.lamp", "Notes/lost.lamp"])
        #expect(staged.count == 0 && written.versions.isEmpty)
        #expect(try await LampSyncSettingsStore.hasChanged(since: written.revision, in: store) == false)
    }

    /// An archive or damage beside the bundle is another device's write that
    /// can't be merged, so it stops the update rather than being dropped.
    @Test func aVersionThatIsNotABundleStopsTheUpdate() async throws {
        let path = LampSyncSettingsStore.path
        try LampSyncSettingsBundle().encoded().write(to: root.appendingPathComponent(path))
        let staged = try stageVersions(["not a bundle"], of: path)
        let store = store(versions: staged)
        await #expect(throws: LampSyncSettingsStore.StoreError.unreadableVersion(revision(of: "not a bundle"))) {
            try await LampSyncSettingsStore.update(in: store, patience: .immediate, mergingVersion: { _, _ in }) { _ in }
        }
        #expect(staged.count == 1)
    }

    /// The pass a new library's first device runs: claim the path, then
    /// write files, then record them. Writing files first would make the
    /// closing update find them and call the library an earlier one.
    @Test func aFreshLibraryIsClaimedBeforeItsFiles() async throws {
        let store = store()
        let claimed = try await LampSyncSettingsStore.readOrClaim(from: store, patience: .immediate)
        #expect(claimed.bundle == LampSyncSettingsBundle())
        let revision = try #require(
            try await store.write(Data("notes".utf8), to: "Notes/notes.lamp", condition: .ifAbsent)
        )
        let recorded = try await LampSyncSettingsStore.update(in: store, patience: .immediate) {
            $0.manifest = try $0.manifest.recordingWrite("Notes/notes.lamp", revision: revision, replacing: nil, at: 1)
        }
        #expect(recorded.bundle.manifest.members.map(\.path) == ["Notes/notes.lamp"])
        #expect(try await LampSyncSettingsStore.readOrClaim(from: store, patience: .immediate) == recorded)
    }

    /// A library only the phone kept: an ordinary pass leaves it alone, the
    /// migration claims it, and the next pass adopts its files as they are.
    @Test func aPhoneLibraryIsMigratedByClaimingItsPath() async throws {
        try put("notes", at: "Notes/notes.lamp")
        try put("settings", at: LampSyncLayout.userSettingsPath)
        let store = store()
        await #expect(throws: LampSyncSettingsStore.StoreError.notMigrated(revision: nil)) {
            try await LampSyncSettingsStore.readOrClaim(from: store, patience: .immediate)
        }
        #expect(try await LampSyncSettingsStore.earlierLibrary(in: store) == .phone)

        let claimed = try await LampSyncSettingsStore.migratePhoneLibrary(in: store, patience: .immediate)
        #expect(claimed.bundle == LampSyncSettingsBundle())
        #expect(try await LampSyncSettingsStore.migratePhoneLibrary(in: store, patience: .immediate) == claimed)
        #expect(try await LampSyncSettingsStore.readOrClaim(from: store, patience: .immediate) == claimed)

        let listing = try await LampSyncFilePlan.listing(in: store, manifest: claimed.bundle.manifest)
        let plan = LampSyncFilePlan.plan(
            manifest: claimed.bundle.manifest, local: [], deletedLocally: [:], listing: listing
        )
        #expect(plan.adopt == ["Notes/notes.lamp": revision(of: "notes")])
        #expect(plan.downloads == ["Notes/notes.lamp"])
    }

    /// A TestFlight tester's library, kept by the phone alone, whose writing
    /// the phone wrote before 1.2.0: `module_meta` and its entries, with no
    /// `module_format`. Its move failed as unreadable every time; it moves,
    /// the writing renamed and every entry kept.
    @Test func aPhoneLibraryWhoseWritingHasNoModuleFormatIsMoved() async throws {
        let packed = try oldPhoneWriting()
        let collection = root.appendingPathComponent("Devotionals/devotionals.lamp")
        try FileManager.default.createDirectory(at: collection.deletingLastPathComponent(), withIntermediateDirectories: true)
        try packed.write(to: collection)
        try put("settings", at: LampSyncLayout.userSettingsPath)

        _ = try await LampSyncSettingsStore.migratePhoneLibrary(in: store(), patience: .immediate)

        let moved = try movedWriting()
        #expect(moved.ids == ["writing"])
        #expect(moved.entries == ["writing:Morning", "writing:Evening"])
        // The old file stays where it was.
        #expect(try Data(contentsOf: collection) == packed)
    }

    /// A writing collection as the phone packed one before 1.2.0.
    private func oldPhoneWriting() throws -> Data {
        let sqlite = root.appendingPathComponent("old-writing.sqlite")
        defer { try? FileManager.default.removeItem(at: sqlite) }
        let queue = try DatabaseQueue(path: sqlite.path)
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE module_meta (id TEXT PRIMARY KEY, name TEXT NOT NULL);
                CREATE TABLE devotional_entries (id TEXT PRIMARY KEY, module_id TEXT NOT NULL, title TEXT NOT NULL);
                INSERT INTO module_meta VALUES ('devotionals', 'My Writing');
                INSERT INTO devotional_entries VALUES ('w1', 'devotionals', 'Morning'), ('w2', 'devotionals', 'Evening');
                """)
        }
        try queue.close()
        let packed = root.appendingPathComponent("old-writing.lamp")
        defer { try? FileManager.default.removeItem(at: packed) }
        try LampZlib.compress(fileAt: sqlite, to: packed)
        return try Data(contentsOf: packed)
    }

    /// The moved collection's module ID and its entries, each `id:title`.
    private func movedWriting() throws -> (ids: [String], entries: [String]) {
        let url = root.appendingPathComponent("moved.sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        try LampZlib.decompress(fileAt: root.appendingPathComponent("Writing/writing.lamp"), to: url)
        let queue = try DatabaseQueue(path: url.path)
        defer { try? queue.close() }
        return try queue.read { db in
            (
                try String.fetchAll(db, sql: "SELECT id FROM module_meta"),
                try Row.fetchAll(db, sql: "SELECT module_id, title FROM devotional_entries ORDER BY id")
                    .map { "\($0["module_id"] as String):\($0["title"] as String)" }
            )
        }
    }

    /// The Mac's folder is the Mac's to migrate, whatever else is in it.
    @Test func aMacLibraryIsNeverClaimedByThePhone() async throws {
        try put("{}", at: LampSyncFolderPublisher.snapshotPath)
        try put("settings", at: LampSyncLayout.userSettingsPath)
        try put("notes", at: "Notes/notes.lamp")
        #expect(try await LampSyncSettingsStore.earlierLibrary(in: store()) == .mac)
        await #expect(throws: LampSyncSettingsStore.StoreError.notMigrated(revision: nil)) {
            try await LampSyncSettingsStore.migratePhoneLibrary(in: store(), patience: .immediate)
        }
        #expect(contents(LampSyncSettingsStore.path) == nil)
    }

    /// A pass never lists the old notes alias, so it is never adopted.
    @Test func theRetiredNotesAliasIsNeverListed() async throws {
        try put("old notes", at: "Notes/bible-notes.lamp")
        try put("notes", at: "Notes/notes.lamp")
        let listing = try await LampSyncFilePlan.listing(in: store(), manifest: LampSyncLibraryManifest())
        #expect(listing == ["Notes/notes.lamp": revision(of: "notes")])
    }

    @Test func nothingAtTheBundlePathIsNewOnlyInAnEmptyLibrary() async throws {
        #expect(try await LampSyncSettingsStore.read(from: store()) == nil)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Translations"), withIntermediateDirectories: true
        )
        try put("", at: "Translations/.DS_Store")
        #expect(try await LampSyncSettingsStore.read(from: store()) == nil)
        try put("web", at: "Translations/web.lamp")
        try evict("Translations/web.lamp")
        await #expect(throws: LampSyncSettingsStore.StoreError.notMigrated(revision: nil)) {
            try await LampSyncSettingsStore.update(in: store(), patience: .immediate) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(LampSyncSettingsStore.path).path))
    }
}

/// Conflict versions staged for a plain folder, resolved as iCloud would
/// resolve them.
final class StagedVersions: @unchecked Sendable {
    private let lock = NSLock()
    private var versions: [URL: [URL]] = [:]

    func add(_ version: URL, to file: URL) {
        lock.withLock { versions[file.standardizedFileURL, default: []].append(version) }
    }

    var count: Int { lock.withLock { versions.values.map(\.count).reduce(0, +) } }

    var seam: LampSyncDirectoryStore.ConflictVersions {
        .init(
            unresolved: { [self] file in lock.withLock { versions[file.standardizedFileURL] ?? [] } },
            resolve: { [self] file, resolved in
                lock.withLock { versions[file.standardizedFileURL]?.removeAll { resolved.contains($0) } }
            }
        )
    }
}
