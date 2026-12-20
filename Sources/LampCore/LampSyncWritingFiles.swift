import Foundation
import LampModuleKit

/// The two stores can live outside the library on a client with its own pass.
public struct LampSyncWritingFiles: Sendable {
    let reviews: LampWritingReviewStore
    let documents: LampWritingDocumentStore
    private let documentRoot: URL

    public init(reviews: LampWritingReviewStore, documents: LampWritingDocumentStore) {
        self.reviews = reviews
        self.documents = documents
        documentRoot = documents.rootURL
    }

    init(libraryRoot: URL) {
        reviews = .init(rootURL: libraryRoot)
        documents = .init(rootURL: LampWritingWorkspace.root(libraryRootURL: libraryRoot))
        documentRoot = libraryRoot
    }

    /// Queue the whole list first. After a quit a missing source can no longer
    /// tell the next pass which member to remove. A collision needs the pass's
    /// device name, so leave the journal entry until every file is placed.
    func move(
        from old: String, to new: String, device: String?, at date: Date,
        queue: ([String: Int64]) throws -> Void
    ) throws -> Bool {
        let fm = FileManager.default
        let folder = documents.folderURL(writingID: old)
        for (url, root) in [(folder, documentRoot), (documents.folderURL(writingID: new), documentRoot),
                            (reviews.directoryURL, reviews.rootURL)] {
            guard LampSyncLocalWork.isReachedWithoutALink(url, from: root.standardizedFileURL, fileManager: fm)
            else { throw CocoaError(.fileReadNoPermission) }
        }
        let files = try LampWorkspaceSources.childFilesIfPresent(of: folder, fileManager: fm)
            .filter(LampWorkspaceSources.isPortableDocument)
        let marks = try reviews.paths().filter {
            LampExactID.same(LampSyncFolderLayout.reviewTarget(ofPath: $0)?.writingID, old)
        }
        var paths = marks
        for file in files {
            paths.append(try LampWritingWorkspaceLayout.documentPath(writingID: old, name: file.lastPathComponent))
        }
        if !paths.isEmpty {
            let stamp = LampSyncSavedAt.milliseconds(date)
            try queue(Dictionary(paths.map { ($0, stamp) }, uniquingKeysWith: max))
        }
        var complete = true
        for file in files {
            if try !moveDocument(file, to: new, device: device, at: date) { complete = false }
        }
        for path in marks {
            let source = reviews.rootURL.appendingPathComponent(path)
            try LampWritingReviewStore.locks.holding(source) {
                guard try LampWritingDocumentStore.regularFileIsPresent(at: source) else { return }
                var incoming = try LampWritingReview.decoded(from: Data(contentsOf: source))
                guard LampExactID.same(incoming.writingID, old),
                      try reviews.url(writingID: old, document: incoming.document) == source
                else { throw LampWritingReviewStore.StoreError.notThisDocument }
                incoming.writingID = new
                let target = try reviews.url(writingID: new, document: incoming.document)
                try LampWritingReviewStore.locks.holding(target) {
                    _ = try LampWritingDocumentStore.regularFileIsPresent(at: target)
                    let held = try reviews.review(writingID: new, document: incoming.document)
                    guard LampExactID.same(held.writingID, new), held.document == incoming.document
                    else { throw LampWritingReviewStore.StoreError.notThisDocument }
                    try reviews.save(held.merged(with: incoming))
                    try fm.removeItem(at: source)
                }
            }
        }
        return complete
    }

    // A test can force the cross-volume path and interrupt it after placement.
    @TaskLocal static var rename = LampExclusivePlacement.Moves.system.rename
    @TaskLocal static var afterCopy: (@Sendable (URL) throws -> Void)?

    private func moveDocument(_ source: URL, to new: String, device: String?, at date: Date) throws -> Bool {
        let fm = FileManager.default
        let locks = LampWritingDocumentStore.locks
        let folder = documents.folderURL(writingID: new)
        let name = source.lastPathComponent.precomposedStringWithCanonicalMapping
        return try locks.holding(source) {
            guard try LampWritingDocumentStore.regularFileIsPresent(at: source) else { return true }
            let data = try Data(contentsOf: source)
            let before = LampDocumentPublication.Observation(at: source, data: data)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)

            func place(_ candidate: String) throws -> Bool {
                let target = try documents.url(writingID: new, name: candidate)
                return try locks.holding(target) {
                    let empty = LampDocumentPublication.Observation(at: target, data: nil)
                    let failure = Self.rename(source.path, target.path)
                    var placed = failure == 0
                    if failure != 0 && failure != EEXIST {
                        // Across volumes, or when the volume lacks exclusive
                        // rename, stage beside the target. Placement can use
                        // a hard link there without exposing a partial file.
                        let staged = folder.appendingPathComponent(".move-\(UUID().uuidString)")
                        defer { try? fm.removeItem(at: staged) }
                        try fm.copyItem(at: source, to: staged)
                        let status = LampExclusivePlacement.Moves.system.moveExclusively(staged, to: target)
                        guard status == 0 || status == EEXIST else {
                            throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO)
                        }
                        placed = status == 0
                        if placed { try Self.afterCopy?(target) }
                    }
                    if failure != 0 {
                        guard try LampWritingDocumentStore.regularFileIsPresent(at: target),
                              try Data(contentsOf: target) == data else { return false }
                        guard try Data(contentsOf: source) == data else { throw CocoaError(.fileReadUnknown) }
                        try fm.removeItem(at: source)
                    }
                    if placed {
                        LampDocumentPublication.record(at: target, from: empty,
                            to: data, source: candidate == name ? .creation : .keptCopy)
                    }
                    LampDocumentPublication.record(at: source, from: before, to: nil, source: .localRemoval)
                    return true
                }
            }
            if try place(name) { return true }
            guard let device else { return false }
            // A retry after placement must find the same name even if
            // the next pass runs days later.
            let modified = LampFileModification.date(of: source) ?? date
            let copy = LampWritingWorkspaceLayout.keptCopyName(of: name, device: device, at: modified) {
                let url = folder.appendingPathComponent($0)
                guard fm.fileExists(atPath: url.path) else { return false }
                return (try? LampWritingDocumentStore.regularFileIsPresent(at: url)) != true
                    || (try? Data(contentsOf: url)) != data
            }
            guard try place(copy) else { throw CocoaError(.fileWriteFileExists) }
            return true
        }
    }
}
