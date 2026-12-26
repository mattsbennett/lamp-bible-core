import Foundation
import GRDB
import LampModuleKit

/// The links of a recovered writing's documents, as they are to be under its
/// new ID. A move gives them the same ones, so it knows by its bytes a
/// document an editor took there first.
///
/// They hold for the pictures as they were found. After a `takeAlong` that
/// gives nil or throws `fileReadNoSuchFile`, make them anew: a move may have
/// copied a picture since, under another name than these give it.
public final class LampDocumentLinks: @unchecked Sendable {
    public let old: String, new: String, libraryRoot: URL
    private let lock = NSLock()
    private let media: LampMovedWritingMedia

    /// Copies the old writing's pictures and recordings beside the new one, as
    /// a move does, and reads each copy that only looks like its original. So
    /// not on the main thread. `documents` is where the writings' documents
    /// are kept.
    public init(
        from old: String, to new: String, inLibraryAt root: URL, documents: LampWritingDocumentStore
    ) {
        (self.old, self.new, libraryRoot) = (old, new, root)
        media = LampMovedWritingMedia(from: old, to: new, using: LampRescueFiles(
            root: root, staging: root.appendingPathComponent(LampLibrary.importStagingFolderName, isDirectory: true)
        )) { (try? documents.documents(writingID: new).map(\.data)) ?? [] }
        media.settle()
    }

    public func relinked(_ data: Data) -> Data { lock.withLock { media.document(data).data } }

    /// For the main thread too: it opens no file, and only looks whether one
    /// has a name.
    public func relinked(_ text: String) -> String { lock.withLock { media.relinked(text) } }
}

extension LampWritingDocumentStore {
    /// A document now beside its writing's new ID.
    public struct TakenAlong: Sendable {
        /// What stands there under its name.
        public let data: Data
        public let outcome: LampDocumentSaveOutcome
        /// Whether the old file is still there, or could be. The move sees to
        /// it. Also false where there was none.
        public let leftOld: Bool
    }

    /// Takes a document as it is to the ID its writing was recovered under,
    /// for the person. Nil, changing nothing, where a different one has its
    /// name there.
    ///
    /// Throws `CocoaError.fileReadNoSuchFile` where there is no old file: a
    /// move or another view may have taken it already. Read the one at the new
    /// ID then, as one that arrived. Once the document stands there, nothing
    /// throws.
    ///
    /// The old file goes with it, unless `takingOld` is false, as for another
    /// view that is open on it, or it is safer left (`takesOld`).
    public func takeAlong(
        _ name: String, _ links: LampDocumentLinks, takingOld: Bool = true, waitingUpTo patience: TimeInterval = 1
    ) throws -> TakenAlong? {
        let source = try url(writingID: links.old, name: name)
        return try Self.locks.holding(source) {
            guard let old = try Self.contents(of: source) else {
                throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: source])
            }
            let data = links.relinked(old)
            return try place(data, over: data, name, links, taking: takingOld ? old : nil, from: source, patience)
        }
    }

    /// The same with the person's newer `words`, typed over `opened`, both
    /// with the links they had. They also replace `opened` where that was
    /// taken along already. The old file needn't be there. One that no longer
    /// holds `opened` stays.
    public func takeAlong(
        _ name: String, _ links: LampDocumentLinks, saving words: Data, over opened: Data,
        takingOld: Bool = true, waitingUpTo patience: TimeInterval = 1
    ) throws -> TakenAlong? {
        let source = try url(writingID: links.old, name: name)
        return try Self.locks.holding(source) {
            try place(links.relinked(words), over: links.relinked(opened), name, links,
                      taking: takingOld ? opened : nil, from: source, patience)
        }
    }

    /// Called inside the old file's lock. The new one's is taken under it, as
    /// a move does, then the library's write lock and the removal queue's.
    private func place(
        _ data: Data, over earlier: Data, _ name: String, _ links: LampDocumentLinks,
        taking old: Data?, from source: URL, _ patience: TimeInterval
    ) throws -> TakenAlong? {
        let target = try url(writingID: links.new, name: name)
        let saver = LampDocumentSaver.person(writingID: links.new, inLibraryAt: links.libraryRoot, waitingUpTo: patience)
        return try Self.locks.holding(target) {
            func write(_ expected: Data?) throws -> LampDocumentSaveOutcome? {
                try self.write(data, writingID: links.new, name: name, replacing: expected, savedBy: saver)
            }
            guard var outcome = try write(nil) ?? write(data) ?? write(earlier) else { return nil }
            // The bytes were there, but not that the person wants them now.
            if case .nothingToRecord = outcome {
                outcome = saver.record(target, at: LampLibrary.nowMilliseconds())
            }
            // Left where anything fails: the move finds both and keeps what differs.
            if let old {
                let recorded = if case .recorded = outcome { true } else { false }
                try? takeOld(source, holding: old, placed: data, at: target, recorded: recorded, name, links, patience)
            }
            return TakenAlong(
                data: data, outcome: outcome, leftOld: (try? Self.regularFileIsPresent(at: source)) != false)
        }
    }

    /// Whether the old file goes. It must have been `placed`, be what was
    /// read, and be where a move would look for it. The save must be
    /// `recorded`, or a deletion made earlier on another device could still
    /// take the new file, and the words with it. And that `moveWaits`:
    /// it keeps the old path from sync until the file has gone, and wouldn't
    /// be made if a writing had the old ID again.
    /// (`Verification/SyncMerge.lean`: `takesOldDocument`.)
    static func takesOld(
        placed: Bool, recorded: Bool, oldUnchanged: Bool, rootsAreLibrary: Bool, moveWaits: Bool
    ) -> Bool {
        placed && recorded && oldUnchanged && rootsAreLibrary && moveWaits
    }

    private func takeOld(
        _ source: URL, holding old: Data, placed data: Data, at target: URL, recorded: Bool, _ name: String,
        _ links: LampDocumentLinks, _ patience: TimeInterval
    ) throws {
        guard try Self.regularFileIsPresent(at: source) else { return }
        let there = try Self.placed(source, holding: old, as: data, at: target)
        let rootsAreLibrary = isLibrary(of: links)
        let before = LampDocumentPublication.Observation(at: source, data: old)
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: links.old, name: name)
        let database = try LampDocumentSaveFate.connection(inLibraryAt: links.libraryRoot, waitingUpTo: patience)
        // A row can't come or go between the answer and the removal.
        try database?.write { db in
            guard try Self.takesOld(
                placed: there.placed, recorded: recorded, oldUnchanged: there.oldUnchanged,
                rootsAreLibrary: rootsAreLibrary,
                moveWaits: LampLibrary.moveWaits(db, from: links.old, to: links.new, inLibraryAt: links.libraryRoot)
            ) else { return }
            let withdraw = try LampSyncRemovedModules.recordForRemoval(
                of: path, inLibraryAt: links.libraryRoot, at: LampLibrary.nowMilliseconds())
            do {
                try Self.removeOld(source)
            } catch {
                // Sent once a writing has the old ID again, it would take the
                // server's copy of a file that stayed.
                try withdraw()
                throw error
            }
            LampDocumentPublication.record(at: source, from: before, to: nil, source: .localRemoval)
        }
    }

    /// Whether these are the documents a move in the links' library would see.
    private func isLibrary(of links: LampDocumentLinks) -> Bool {
        let files = LampSyncWritingFiles(libraryRoot: links.libraryRoot)
        func path(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        return path(rootURL) == path(files.documents.rootURL) && [links.old, links.new].allSatisfy {
            LampSyncLocalWork.isReachedWithoutALink(
                files.documents.folderURL(writingID: $0), from: links.libraryRoot.standardizedFileURL, fileManager: .default)
        }
    }

    // MARK: - Shared with a move

    /// What stands where a document was placed, and whether the old one is
    /// still what was read. Call inside both files' locks.
    static func placed(
        _ source: URL, holding old: Data, as new: Data, at target: URL
    ) throws -> (placed: Bool, oldUnchanged: Bool) {
        guard try regularFileIsPresent(at: target), try Data(contentsOf: target) == new else { return (false, false) }
        // One file by two names has not been placed anywhere.
        let (here, there) = (try LampFileIdentity(regularFileAt: source), try LampFileIdentity(regularFileAt: target))
        guard here.device != there.device || here.inode != there.inode else { return (false, false) }
        return (true, try Data(contentsOf: source) == old)
    }

    // Making one fail for real takes a folder nothing else can use either.
    @TaskLocal static var beforeRemovingOld: (@Sendable (URL) throws -> Void)?

    static func removeOld(_ source: URL) throws {
        try beforeRemovingOld?(source)
        LampExclusivePlacement.unlock(source)
        try FileManager.default.removeItem(at: source)
    }
}
