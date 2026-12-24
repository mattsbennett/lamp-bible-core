import Foundation
import LampModuleKit
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Where a device keeps its writings' documents, the outline, notes and
/// sources beside each writing's prose: `<root>/<folder>/<name>`, one folder
/// per writing named by `LampWritingWorkspaceLayout.directoryName(for:)`.
/// The Mac's root is its writing workspaces, so these are the files its
/// editor shows as tabs; the phone's is a folder of its own.
///
/// Both apps use this, so a document arriving from a pass is taken in the
/// same way wherever it lands (`LampWritingDocumentMerge`), and names are
/// read and written in NFC on both.
public struct LampWritingDocumentStore: Sendable {
    public let rootURL: URL

    public init(rootURL: URL) {
        self.rootURL = rootURL
    }

    public struct Document: Equatable, Sendable, Identifiable {
        /// In NFC.
        public let name: String
        public let data: Data
        /// Read from the file system, never from a URL's cached values.
        public let modified: Date?

        public var id: String { name }
        /// Decode on each access so a listing keeps only the original bytes.
        /// A non-text file stays listed and returns nil.
        public var opened: LampWritingDocumentText? { LampWritingDocumentStore.decodeDocument(data) }
        public var text: String? { opened?.text }
        public var isKeptCopy: Bool { LampWritingWorkspaceLayout.isKeptCopy(name) }
    }

    public func folderURL(writingID: String) -> URL {
        rootURL.appendingPathComponent(LampWritingWorkspaceLayout.directoryName(for: writingID), isDirectory: true)
    }

    /// Throws for a name that is not a document's.
    public func url(writingID: String, name: String) throws -> URL {
        try url(folder: LampWritingWorkspaceLayout.directoryName(for: writingID), name: name)
    }

    func url(folder: String, name: String) throws -> URL {
        // Checked by building its server path, which refuses what the
        // layout does not hold.
        let path = try LampWritingWorkspaceLayout.documentPath(folder: folder, name: name)
        guard let document = LampWritingWorkspaceLayout.document(ofPath: path) else {
            throw LampSyncFolderLayout.PathError.unsafe(path)
        }
        return rootURL
            .appendingPathComponent(document.folder, isDirectory: true)
            .appendingPathComponent(document.name)
    }

    /// The writing's documents, by name. A file that cannot be read is left
    /// out rather than shown empty: shown empty, a save would replace it.
    public func documents(writingID: String) throws -> [Document] {
        try documents(inFolder: folderURL(writingID: writingID))
    }

    @TaskLocal static var decodeDocument: @Sendable (Data) -> LampWritingDocumentText? = {
        LampWritingDocumentText(opening: $0)
    }

    private func documents(inFolder folder: URL) throws -> [Document] {
        try listDocuments(inFolder: folder) { name, url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return Document(name: name, data: data, modified: Self.modified(url))
        }
    }

    /// A pass needs the names of readable files without loading their contents.
    private func documentNames(inFolder folder: URL) throws -> [String] {
        try listDocuments(inFolder: folder) { name, url in
            FileManager.default.isReadableFile(atPath: url.path) ? name : nil
        }
    }

    private func listDocuments<Value>(
        inFolder folder: URL, _ value: (String, URL) -> Value?
    ) throws -> [Value] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [], options: [.skipsHiddenFiles]
        ).compactMap { url -> (name: String, value: Value)? in
            let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
            guard LampWritingWorkspaceLayout.isDocumentName(name) else { return nil }
            return Self.locks.holding(url) {
                guard (try? Self.regularFileIsPresent(at: url)) == true,
                      let result = value(name, url) else { return nil }
                return (name, result)
            }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.value)
    }

    /// Every document held here, by its server path, for a pass to gather.
    public func held() throws -> [String: URL] {
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return [:] }
        var held: [String: URL] = [:]
        for folder in try FileManager.default.contentsOfDirectory(
            at: rootURL, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            for name in try documentNames(inFolder: folder) {
                guard let path = try? LampWritingWorkspaceLayout.documentPath(
                    folder: folder.lastPathComponent, name: name
                ) else { continue }
                held[path] = folder.appendingPathComponent(name)
            }
        }
        return held
    }

    /// Writes a document, only if the file still holds `expected`: the bytes
    /// the writer's editor opened, or nil for a document that must not exist
    /// yet. Returns false, writing nothing, where it changed meanwhile, as a
    /// pass taking a download in would change it; the caller keeps the
    /// writer's text and asks again rather than writing over the other.
    ///
    /// A new document whose name differs from one already there only in
    /// case is refused too: the file systems Lamp runs on hold the two as
    /// one file, and the server as two.
    @discardableResult
    public func write(_ data: Data, writingID: String, name: String, replacing expected: Data?) throws -> Bool {
        try write(data, writingID: writingID, name: name, replacing: expected, saver: nil) != nil
    }

    /// `write`, as the person's own save: recorded against a deletion of the
    /// writing made earlier on another device (`LampDocumentSaver`). Nil,
    /// writing and recording nothing, where the file changed meanwhile.
    public func write(
        _ data: Data, writingID: String, name: String, replacing expected: Data?, savedBy saver: LampDocumentSaver
    ) throws -> LampDocumentSaveOutcome? {
        try write(data, writingID: writingID, name: name, replacing: expected, saver: saver)
    }

    private func write(
        _ data: Data, writingID: String, name: String, replacing expected: Data?, saver: LampDocumentSaver?
    ) throws -> LampDocumentSaveOutcome? {
        let url = try url(writingID: writingID, name: name)
        let folded = name.precomposedStringWithCanonicalMapping.lowercased()
        let exact = name.precomposedStringWithCanonicalMapping
        return try Self.locks.holding(url) {
            if expected == nil, FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path),
               try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
                .contains(where: { $0.lowercased() == folded && $0 != exact }) {
                return nil
            }
            guard try Self.contents(of: url) == expected else { return nil }
            if expected == data {
                LampSyncWritingFiles.Writes.record(url)
                return .nothingToRecord
            }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let before = LampDocumentPublication.Observation(at: url, data: expected)
            let outcome = try Self.saving(to: url, by: saver) { try data.write(to: url, options: .atomic) }
            LampDocumentPublication.record(at: url, from: before, to: data, source: .localSave)
            return outcome
        }
    }

    /// The one place a document's bytes and its saver's record meet.
    static func saving(
        to file: URL, by saver: LampDocumentSaver?, _ write: () throws -> Void
    ) rethrows -> LampDocumentSaveOutcome {
        guard let saver else {
            try write()
            return .nothingToRecord
        }
        return try saver.saving(to: file, write).1
    }

    /// Removes a document the writer deleted. The caller records the removal
    /// as a deletion (`deletionTime`), so other devices remove theirs.
    public func remove(writingID: String, name: String) throws {
        try remove(at: url(writingID: writingID, name: name))
    }

    public struct Intake: Sendable {
        public let decision: LampWritingDocumentMerge.Decision
        public let observed: LampDocumentPublication.Observation
        public let publication: LampDocumentPublication?
        public let copy: LampDocumentPublication?
        public let modified: Date?
    }

    public struct Removal: Sendable {
        public let observed: LampDocumentPublication.Observation
        public let publication: LampDocumentPublication?
        public let copy: LampDocumentPublication?
    }

    /// Keep an unagreed edit at its own name. The source labels only the removal.
    @discardableResult
    public func remove(
        path: String, agreedDigest: String?, localDevice: String, at date: Date = Date(),
        source: LampDocumentPublication.Source = .remoteRemoval,
        beforeKeeping: ((_ copyName: String, _ body: Data) -> Void)? = nil
    ) throws -> String? {
        try removeDocument(
            path: path, agreedDigest: agreedDigest, localDevice: localDevice, at: date,
            source: source, beforeKeeping: beforeKeeping
        ).copy?.url.lastPathComponent.precomposedStringWithCanonicalMapping
    }

    public func removeDocument(
        path: String, agreedDigest: String?, localDevice: String, at date: Date = Date(),
        source: LampDocumentPublication.Source = .remoteRemoval,
        beforeKeeping: ((String, Data) -> Void)? = nil, notify: ((LampDocumentPublication) -> Void)? = nil
    ) throws -> Removal {
        guard let document = LampWritingWorkspaceLayout.document(ofPath: path) else {
            throw LampSyncFolderLayout.PathError.unsafe(path)
        }
        let url = try url(folder: document.folder, name: document.name)
        let folder = url.deletingLastPathComponent()
        return try Self.locks.holding(url) {
            let observed = try LampDocumentPublication.Observation(at: url, data: Self.contents(of: url))
            guard let held = observed.data else { return Removal(observed: observed, publication: nil, copy: nil) }
            var kept: LampDocumentPublication?
            if LampWritingDocumentMerge.keepsOnDeletion(held: held, agreedDigest: agreedDigest) {
                let name = LampWritingWorkspaceLayout.keptCopyName(
                    of: document.name, device: localDevice, at: date,
                    taken: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
                )
                let copy = try self.url(folder: document.folder, name: name)
                beforeKeeping?(name, held)
                kept = try Self.placeExclusively(held, at: copy, source: .keptCopy, notify: notify) {
                    try FileManager.default.moveItem(at: url, to: copy)
                }
            } else {
                try FileManager.default.removeItem(at: url)
            }
            let removal = LampDocumentPublication.record(
                at: url, from: observed, to: nil, source: source, notify: notify
            )
            return Removal(observed: observed, publication: removal, copy: kept)
        }
    }

    private func remove(
        at url: URL, source: LampDocumentPublication.Source = .localRemoval,
        removing: (@escaping () throws -> Void) throws -> Void = { try $0() }
    ) throws {
        try Self.locks.holding(url) {
            guard let data = try Self.contents(of: url) else { return }
            let before = LampDocumentPublication.Observation(at: url, data: data)
            var removed = false
            try removing {
                try FileManager.default.removeItem(at: url)
                removed = true
            }
            guard removed else { return }
            LampDocumentPublication.record(at: url, from: before, to: nil, source: source)
        }
    }

    /// The placement itself must refuse an occupied destination. Its success
    /// proves absence, including for imports placed relative to an open folder.
    @discardableResult
    public static func placeExclusively(
        _ data: Data, at url: URL, source: LampDocumentPublication.Source,
        notify: ((LampDocumentPublication) -> Void)? = nil, place: () throws -> Void
    ) rethrows -> LampDocumentPublication {
        try locks.holding(url) {
            let before = LampDocumentPublication.Observation(at: url, data: nil)
            try place()
            return LampDocumentPublication.record(at: url, from: before, to: data, source: source, notify: notify)
        }
    }

    @TaskLocal static var heldModificationDate: @Sendable (URL) -> Date? = { LampFileModification.date(of: $0) }

    /// A missing date on a file we found must never rank it behind a backup or deletion.
    private static func requiredDate(of url: URL) throws -> Date {
        guard let date = heldModificationDate(url) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        return date
    }

    /// Portable workspace trees merge by file date and bytes. Keep the
    /// final comparison and installation together, including the date
    /// adjustment. If only that adjustment fails the body still landed.
    @discardableResult
    @LampWritingWorkspaceFiles
    public static func mergeDownloaded(
        _ data: Data, modified: Date?, at url: URL, fileManager: FileManager,
        notify: ((LampDocumentPublication) -> Void)? = nil
    ) throws -> LampDocumentPublication? {
        try locks.holding(url) {
            let before = try LampDocumentPublication.Observation(at: url, data: contents(of: url))
            if let held = before.data, !LampSyncMerge.shouldReplaceFile(
                currentData: held, currentDate: try requiredDate(of: url),
                incomingData: data, incomingDate: modified
            ) { return nil }
            try data.write(to: url, options: .atomic)
            let attributes = Result {
                if let modified {
                    try fileManager.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
                }
            }
            let change = LampDocumentPublication.record(
                at: url, from: before, to: data, source: .download, notify: notify
            )
            try attributes.get()
            return change
        }
    }

    @TaskLocal static var readForRemoval: @Sendable (URL, Data.ReadingOptions) throws -> Data = {
        try Data(contentsOf: $0, options: $1)
    }

    @discardableResult
    @LampWritingWorkspaceFiles
    public static func removeDownloaded(
        at url: URL, fileManager: FileManager, ifDeleted: (Int64) -> Bool = { _ in true }
    ) throws -> LampDocumentPublication? {
        try removeDownloaded(at: url, unlinkSource: { _ in
            try fileManager.removeItem(at: url)
        }, ifDeleted: ifDeleted)
    }

    /// The source store checks identity immediately before its verified
    /// unlink. Publish the transition only once the unlink succeeds.
    @discardableResult
    @LampWritingWorkspaceFiles
    public static func removeDownloaded(
        at url: URL, unlinkSource: (Data) throws -> Void,
        ifDeleted: (Int64) -> Bool
    ) throws -> LampDocumentPublication? {
        try locks.holding(url) {
            guard try regularFileIsPresent(at: url),
                  ifDeleted(LampWorkspaceFileLedger.milliseconds(try requiredDate(of: url))) else { return nil }
            // Pruning hashes this same preimage, which can be a large context attachment.
            let held = try readForRemoval(url, .mappedIfSafe)
            let before = LampDocumentPublication.Observation(at: url, data: held)
            try unlinkSource(held)
            return LampDocumentPublication.record(at: url, from: before, to: nil, source: .remoteRemoval)
        }
    }

    /// Consolidation substitutes a hard link for identical bytes. Keep a
    /// save from changing them between hashing and the link replacement.
    @LampWritingWorkspaceFiles
    public static func consolidate(at url: URL, using operation: () throws -> Void) rethrows {
        try locks.holding(url, operation)
    }

    /// The legacy entry point reports the merge decision alone.
    @discardableResult
    public func takeIn(
        downloaded data: Data, path: String, agreedDigest: String?, localDevice: String, at date: Date = Date(),
        beforeKeeping: ((_ copyName: String, _ body: Data) -> Void)? = nil
    ) throws -> LampWritingDocumentMerge.Decision {
        try takeInDocument(
            downloaded: data, path: path, agreedDigest: agreedDigest, localDevice: localDevice, at: date,
            beforeKeeping: beforeKeeping
        ).decision
    }

    /// A test can stop immediately on either side of the primary write.
    @TaskLocal static var beforeInstall: (@Sendable (URL) throws -> Void)?
    @TaskLocal static var afterInstall: (@Sendable (URL) -> Void)?

    /// Decide from the live preimage. Publish a kept copy independently so
    /// it survives even when the following replacement fails.
    public func takeInDocument(
        downloaded data: Data, path: String, agreedDigest: String?, localDevice: String, at date: Date = Date(),
        beforeKeeping: ((String, Data) -> Void)? = nil, notify: ((LampDocumentPublication) -> Void)? = nil
    ) throws -> Intake {
        guard let document = LampWritingWorkspaceLayout.document(ofPath: path) else {
            throw LampSyncFolderLayout.PathError.unsafe(path)
        }
        let url = try url(folder: document.folder, name: document.name)
        let folder = url.deletingLastPathComponent()
        return try Self.locks.holding(url) {
            let observed = try LampDocumentPublication.Observation(at: url, data: Self.contents(of: url))
            let decision = LampWritingDocumentMerge.decide(
                name: document.name, held: observed.data, incoming: data,
                agreedDigest: agreedDigest, localDevice: localDevice, at: date,
                taken: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
            )
            var kept: LampDocumentPublication?
            switch decision {
            case .keep:
                return Intake(
                    decision: decision, observed: observed, publication: nil, copy: nil,
                    modified: LampFileModification.date(of: url)
                )
            case .take:
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            case .takeKeepingHeldAs(let copyName):
                let copy = try self.url(folder: document.folder, name: copyName)
                guard let held = observed.data else { throw CocoaError(.fileReadNoSuchFile) }
                beforeKeeping?(copyName, held)
                kept = try Self.placeExclusively(held, at: copy, source: .keptCopy, notify: notify) {
                    try held.write(to: copy, options: .withoutOverwriting)
                }
            }
            try Self.beforeInstall?(url)
            try data.write(to: url, options: .atomic)
            Self.afterInstall?(url)
            let change = LampDocumentPublication.record(
                at: url, from: observed, to: data, source: .download, notify: notify
            )
            return Intake(
                decision: decision, observed: observed, publication: change, copy: kept, modified: change.modified
            )
        }
    }

    /// The writing's deletion must beat even a later upload. Using this
    /// device's clock would let a second sweep overtake a writing put back.
    public func deletions(
        deletedAt: [String: Int64], held: Set<String>, members: [String: Int64]
    ) throws -> [String: Int64] {
        let sweep = LampSyncWritingFiles.Sweep(rows: (Array(held), [], []), inUse: [])
        return try removeFiles(of: deletedAt.filter { sweep.sweeps($0.key) }, members: members)
    }

    @available(*, deprecated, message: "Pass each writing’s deletion time in deletedAt.")
    public func deletions(
        deleted: Set<String>, held: Set<String>, members: [String: Int64], now: Int64
    ) throws -> [String: Int64] {
        try deletions(deletedAt: Dictionary(uniqueKeysWithValues: deleted.map { ($0, now) }),
                      held: held, members: members)
    }

    @TaskLocal static var memberFolder: @Sendable (String) -> String? = {
        LampWritingWorkspaceLayout.document(ofPath: $0)?.folder
    }

    static func membersByFolder(_ members: [String: Int64]) -> [String: [String]] {
        var folders: [String: [String]] = [:]
        for path in members.keys {
            if let folder = memberFolder(path) { folders[folder, default: []].append(path) }
        }
        return folders
    }

    func removeFiles(
        of times: [String: Int64], members: [String: Int64], byFolder: [String: [String]]? = nil,
        removing: (URL, String, @escaping () throws -> Void) throws -> Void = { _, _, remove in try remove() }
    ) throws -> [String: Int64] {
        guard !times.isEmpty else { return [:] }
        let folders = byFolder ?? Self.membersByFolder(members)
        var result: [String: Int64] = [:]
        for (id, deletion) in times {
            let folder = LampWritingWorkspaceLayout.directoryName(for: id)
            for name in try documentNames(inFolder: folderURL(writingID: id)) {
                let path = try LampWritingWorkspaceLayout.documentPath(folder: folder, name: name)
                let file = try url(folder: folder, name: name)
                try remove(at: file, source: .remoteRemoval) { try removing(file, id, $0) }
                result[path] = Self.deletionTime(of: path, members: members, now: deletion)
            }
            for path in folders[folder] ?? [] {
                result[path] = Self.deletionTime(of: path, members: members, now: deletion)
            }
        }
        return result
    }

    /// When to record a document's deletion, in milliseconds: now, but never
    /// before the write the manifest holds for it (`members`, the latest
    /// time a device wrote each path). A device whose clock runs behind
    /// would otherwise date its deletion before the save it removes, and
    /// the save would win and bring the document back.
    /// (`Verification/SyncMerge.lean`: `documentDeletionStamp`.)
    public static func deletionTime(of path: String, members: [String: Int64], now: Int64) -> Int64 {
        deletionStamp(written: members[path], deletion: now)
    }

    static func deletionStamp(written: Int64?, deletion: Int64) -> Int64 {
        guard let written else { return deletion }
        return max(deletion, written == .max ? written : written + 1)
    }

    /// The file's bytes, nil where there is no file. A file that is there
    /// and cannot be read is an error, never nil: read as absent, a write
    /// would replace a document the writer still has.
    private static func contents(of url: URL) throws -> Data? {
        guard try regularFileIsPresent(at: url) else { return nil }
        return try Data(contentsOf: url)
    }

    static func regularFileIsPresent(at url: URL) throws -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return false }
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSURLErrorKey: url])
        }
        return true
    }

    private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// The Mac reads and writes Main Prose (draft.md) as raw UTF-8 elsewhere.
    /// The document codec would refuse a prose restore containing NUL.
    static func writeOpened(_ contents: String, to url: URL) throws {
        try locks.holding(url) {
            let before = try LampDocumentPublication.Observation(at: url, data: Self.contents(of: url))
            let data = Data(contents.utf8)
            guard before.data != data else {
                LampSyncWritingFiles.Writes.record(url)
                return
            }
            try data.write(to: url, options: .atomic)
            LampDocumentPublication.record(at: url, from: before, to: data, source: .localSave)
        }
    }

    /// A hand-opened file can be nested and need not have a document name.
    /// Hold the intake lock from the first observation through publication.
    @LampWritingWorkspaceFiles
    static func writeOpened(
        _ contents: String, to url: URL, in workspace: URL,
        expecting expectation: LampWorkspaceTextFileStore.Expectation,
        savedBy saver: LampDocumentSaver? = nil,
        beforePublishing: ((URL) throws -> Void)? = nil
    ) throws -> LampWorkspaceTextFileStore.Save {
        try locks.holding(url) {
            let observed = try LampWorkspaceTextFileStore.readOpened(at: url, in: workspace)
            let current = try observed.data.map { try LampWorkspaceTextFileStore.editableFile($0, at: url) }
            var publication: LampDocumentPublication?
            var outcome = LampDocumentSaveOutcome.nothingToRecord
            let result = openedDocumentSave(contents, current: current?.text, expecting: expectation)
            if case .alreadyCurrent = result {
                LampSyncWritingFiles.Writes.record(url)
            } else if case .saved = result {
                let data = try LampWritingDocumentText.encode(
                    contents, keepingSignature: current?.hasSignature == true
                )
                if current == nil {
                    // Readers outside the lock must see the whole file on first sight.
                    // Another process may claim the name while we stage it.
                    let staged = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
                    try data.write(to: staged, options: .withoutOverwriting)
                    defer { try? FileManager.default.removeItem(at: staged) }
                    try beforePublishing?(staged)
                    if let name = LampPath.relativePath(of: url, under: workspace),
                       LampWritingWorkspaceLayout.isDocumentName(name) {
                        try LampWorkspaceTextFileStore.requireAvailableName(name, in: workspace)
                    }
                    outcome = try saving(to: url, by: saver) {
                        let failure = LampExclusivePlacement.Moves.system.moveExclusively(staged, to: url)
                        guard failure == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
                    }
                } else {
                    outcome = try saving(to: url, by: saver) { try data.write(to: url, options: .atomic) }
                }
                publication = LampDocumentPublication.record(at: url, from: observed, to: data, source: .localSave)
            }
            return .init(result: result, observed: observed, publication: publication, outcome: outcome)
        }
    }

    private static func openedDocumentSave(
        _ submitted: String, current: String?, expecting expectation: LampWorkspaceTextFileStore.Expectation
    ) -> LampWorkspaceTextFileStore.SaveResult {
        if let current, current == submitted { return .alreadyCurrent(observed: current) }
        switch expectation {
        case .text(let expected):
            guard let current else { return .removed }
            if current != expected { return .changed(current) }
        case .absent:
            if let current { return .changed(current) }
        case .force:
            break
        }
        return .saved(previous: current)
    }

    /// Check the original route on open and again on save, even for a missing
    /// leaf. A link within the workspace would bypass the target's lock.
    /// Only a missing component returns false. An unsafe or unreadable
    /// route is not evidence that the document was removed.
    public static func openedFileIsPresent(at url: URL, in workspace: URL) throws -> Bool {
        guard url.isFileURL, workspace.isFileURL,
              !url.path.utf8.contains(0), !url.pathComponents.contains(".."),
              !workspace.path.utf8.contains(0), !workspace.pathComponents.contains(".."),
              let path = LampPath.relativePath(of: url, under: workspace) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSLocalizedDescriptionKey: "Only files inside this writing's workspace can be saved here.",
            ])
        }
        func present(_ item: URL, directory: Bool) throws -> Bool {
            var info = stat()
            guard lstat(item.path, &info) == 0 else {
                if errno == ENOENT { return false }
                throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: item])
            }
            guard info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else {
                throw CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: item])
            }
            return true
        }
        var parent = workspace
        guard try present(parent, directory: true) else { return false }
        for part in LampPath.components(path).dropLast() {
            parent = parent.appendingPathComponent(part, isDirectory: true)
            guard try present(parent, directory: true) else { return false }
        }
        return try present(url, directory: false)
    }

    static let locks = LampDocumentPublication.DocumentLocks()
}
