import Foundation
import LampModuleKit

/// What a library has to publish that no ledger records.
///
/// `LampLibrary.personalChangeStamp()` answers for everything written through
/// the personal and plan ledgers: a note, a writing, a highlight, a plan
/// followed, a reading ticked. Nothing records a module arriving or going, a
/// deck being saved, or a review mark being cleared. Those are files, and the
/// library's record of them *is* the files. So they are read off the
/// filesystem, and a pass follows when the answer differs from the one taken
/// when the last pass started. Without this a plan deleted on the Mac, or a
/// module installed there, sat on it until somebody pressed Sync.
///
/// The marks are compared as a whole and for difference, never ordered
/// against each other. A sync installs another device's files with their
/// modification dates intact, so a file written by a device whose clock ran
/// fast is dated in the future, and "the newest date in the library" would
/// then sit above everything that happened after it — every later change
/// invisible. A set keyed by path has no such horizon: a date going
/// backwards is a difference like any other.
///
/// Cheap on purpose, because a client asks it every few seconds: two
/// directory stats, one file stat, a stat of the commentary and dictionary picture folders
/// and of each folder in it, and a listing of the decks and of the review
/// marks. Nothing is opened, read or hashed.
///
/// The overload taking the workspace setting adds documents and, when
/// enabled, the other workspace files and custom skills.
public enum LampSyncLocalWork {
    /// Directories whose *membership* is the change. A module is installed
    /// and removed as whole files, so the directory's own date moves and the
    /// files inside it need not be listed: a library of two hundred modules
    /// is two stats here.
    ///
    /// The media folders are not among them. A book's pictures arrive with
    /// the book and a writing's attachments with the writing, so a change to
    /// either is already answered for — by this list, or by the personal
    /// ledger. Commentaries and lexicons are checked below.
    private static let membershipDirectories = ["Modules", "Databases"]

    /// Marks for everything the library publishes outside the ledgers, keyed
    /// by where it is. Each value is a modification time in milliseconds,
    /// and means nothing on its own: only the set, against the set taken when
    /// the last pass started.
    ///
    /// A client that mirrors a server's decks names the mirror and its source
    /// in `mirroredDecks`, to publish the deletions recorded there
    /// (`LampPresentationDeckSync.deleteDeck`). No pass writes that record, so
    /// counting it leaves no work behind.
    public static func marks(
        inLibraryAt libraryRoot: URL,
        mirroredDecks: (root: URL, source: String)? = nil,
        fileManager: FileManager = .default
    ) -> [String: Int64] {
        let root = libraryRoot.standardizedFileURL
        var marks: [String: Int64] = [:]

        for name in membershipDirectories {
            if let time = mark(of: root.appendingPathComponent(name, isDirectory: true)) {
                marks[name] = time
            }
        }

        // A first copy placed by hand changes only its folder's date.
        // Count the parent too, for module folders added or removed.
        for kind in LampBookMediaFiles.Kind.allCases where kind.usesPlainNames {
            let path = "Media/\(kind.folder)"
            let directory = root.appendingPathComponent(path, isDirectory: true)
            if let time = mark(of: directory) { marks[path] = time }
            marks.merge(folders(in: directory, from: root, fileManager: fileManager)) { first, _ in first }
        }

        // Modules removed here. Nothing else records them — a note, a writing
        // and a highlight set each leave a trace in the personal ledger as
        // they go, and a deck in its own, but removing a module leaves none —
        // so this file is the only sign a removal happened, and the pass that
        // carries it reads the very same file.
        if let time = mark(of: LampSyncRemovedModules.url(inLibraryAt: root)) {
            marks[LampSyncRemovedModules.filename] = time
        }

        // The decks themselves, listed rather than walked: a deck is edited
        // in place, while the images it shows are in a folder of their own
        // and are immutable at a path — an image is written where it is
        // absent and never again, so a changed one is nothing a library
        // could publish, and the folder's own date is all that could matter.
        //
        // Not the record of the decks deleted. It is a ledger: it travels in
        // the settings bundle, and a pass applying another device's copy
        // writes it here. Counted, every pass would leave work behind for the
        // next one to find, and a client would sync every few seconds for as
        // long as it was open — the same trap as a workspace's bookkeeping,
        // and this one needed only one deck deleted anywhere to spring. There
        // is nothing to lose by leaving it out: deleting a deck removes the
        // deck's own file, which is read.
        //
        // Nor a version kept beside a deck, which a pass writes and none sends.
        let decks = LampPresentationDeckStore(rootURL: root).decksDirectoryURL
        for (path, time) in list(decks, from: root, fileManager: fileManager)
        where !LampPath.hasSuffix(LampPresentationDeckSync.deletionsFilename, in: path)
            && !LampPresentationDeckStore.isKeptVersion(decks.appendingPathComponent(LampPath.splitLast(path).name)) {
            marks[path] = time
        }
        if let mirroredDecks, let time = mark(
            of: LampPresentationDeckSync.decksDirectory(in: mirroredDecks.root).appendingPathComponent(
                LampPresentationDeckSync.deletionsFilename(mirroring: mirroredDecks.source)
            )
        ) {
            marks["Mirrored deck deletions"] = time
        }
        if let time = mark(of: decks.appendingPathComponent(
            LampPresentationDeckStore.assetsDirectoryName, isDirectory: true
        )) {
            marks[key(for: decks, from: root).map { "\($0)/\(LampPresentationDeckStore.assetsDirectoryName)" }
                ?? LampPresentationDeckStore.assetsDirectoryName] = time
        }

        // Each writing's review marks: a clear or a marked turn writes its
        // file, and nothing else records either.
        marks.merge(
            list(LampWritingReviewStore(rootURL: root).directoryURL, from: root, fileManager: fileManager)
        ) { first, _ in first }

        return marks
    }

    /// Every file under `tree`, keyed by its path within the library at
    /// `root`, for a client's own folders beside the library's. Only files:
    /// a file deleted takes its key with it, and one added brings its own, so
    /// the folders' own dates would say nothing these do not.
    ///
    /// Hidden files are included. A workspace keeps some of what it syncs
    /// inside `.lamp`, and a tree that skipped them would call a library
    /// unchanged when it was not.
    ///
    /// A tree reached through a link, at `tree` or on the way to it from
    /// `root`, has no marks: what it points at is not this library's.
    public static func fileMarks(
        under tree: URL,
        from root: URL,
        fileManager: FileManager = .default
    ) -> [String: Int64] {
        let root = root.standardizedFileURL
        var marks: [String: Int64] = [:]
        guard isReachedWithoutALink(tree, from: root, fileManager: fileManager),
              let walker = fileManager.enumerator(
            at: tree,
            includingPropertiesForKeys: [
                .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
            ],
            options: []
        ) else { return marks }
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: [
                .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
            ]) else { continue }
            // A link is skipped here as it is everywhere else: what it points
            // at is not this library's to publish, and following one could
            // walk out of the library altogether.
            if values.isSymbolicLink == true {
                walker.skipDescendants()
                continue
            }
            guard values.isRegularFile == true,
                  let date = values.contentModificationDate,
                  let key = key(for: url, from: root) else { continue }
            marks[key] = milliseconds(date)
        }
        return marks
    }

    /// One file's or folder's mark, as `stat` dates it now
    /// (`LampFileModification`), or nil where nothing is there.
    public static func mark(of url: URL) -> Int64? {
        LampFileModification.date(of: url).map(milliseconds)
    }

    /// The files directly in a folder, keyed by their path within the
    /// library. No descent: a caller that wants the whole tree walks it.
    private static func list(
        _ directory: URL,
        from root: URL,
        fileManager: FileManager
    ) -> [String: Int64] {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [
                .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
            ],
            options: []
        ) else { return [:] }
        var marks: [String: Int64] = [:]
        for url in contents {
            guard let values = try? url.resourceValues(forKeys: [
                .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
            ]), values.isRegularFile == true, values.isSymbolicLink != true,
                  let date = values.contentModificationDate,
                  let key = key(for: url, from: root) else { continue }
            marks[key] = milliseconds(date)
        }
        return marks
    }

    /// The folders directly in a folder, each by its own date, keyed by its
    /// path within the library. A link is skipped, as everywhere: nothing a
    /// gather publishes is reached through one.
    private static func folders(
        in directory: URL,
        from root: URL,
        fileManager: FileManager
    ) -> [String: Int64] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: []
        ) else { return [:] }
        var marks: [String: Int64] = [:]
        for url in contents {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let date = values.contentModificationDate,
                  let key = key(for: url, from: root) else { continue }
            marks[key] = milliseconds(date)
        }
        return marks
    }

    /// Whether nothing from below `root` down to `tree` is a link, and
    /// `tree` is inside `root` at all. Apple's enumerator names what it finds
    /// through a link by the link's target, which falls outside `root`
    /// anyway; this does not lean on that.
    static func isReachedWithoutALink(_ tree: URL, from root: URL, fileManager: FileManager) -> Bool {
        var url = tree.standardizedFileURL
        guard relativePath(of: url.path, inside: root.path) != nil else { return false }
        while relativePath(of: url.path, inside: root.path) != nil {
            if (try? fileManager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeSymbolicLink {
                return false
            }
            url = url.deletingLastPathComponent()
        }
        return true
    }

    /// Where something is, as the library would say it: the path inside the
    /// library root, or nil for anything that is not inside it.
    private static func key(for url: URL, from root: URL) -> String? {
        key(ofPath: url.standardizedFileURL.path, inside: root.path)
    }

    /// `key(for:from:)` over the paths themselves. Exact to the byte. A Swift
    /// string compares by canonical equivalence, so `café` composed and
    /// decomposed are one string, though a volume that tells them apart, as
    /// Linux's usually do, holds both: as one key, one file's mark would hide
    /// the other's, and two such files swapping names would move nothing. So
    /// a path that either normalization would change carries its bytes after
    /// it, and two spellings are two keys. Any other path, which is every
    /// name in ASCII, is its own key. Apple hands back a file URL's path
    /// decomposed, so there a name is spelled one way only.
    static func key(ofPath path: String, inside root: String) -> String? {
        guard let relative = relativePath(of: path, inside: root) else { return nil }
        let path = String(decoding: relative, as: UTF8.self)
        guard !path.utf8.elementsEqual(path.precomposedStringWithCanonicalMapping.utf8)
                || !path.utf8.elementsEqual(path.decomposedStringWithCanonicalMapping.utf8)
        else { return path }
        // After a NUL, which no path holds, so no file's own name is the key.
        return path + "\u{0}" + path.utf8.map { String($0, radix: 16) }.joined(separator: ".")
    }

    /// `path` below `root`, compared byte for byte, so a sibling folder
    /// spelled another way is never taken for the library's own.
    private static func relativePath(of path: String, inside root: String) -> String.UTF8View.SubSequence? {
        let prefix = Array((root + "/").utf8)
        let bytes = path.utf8
        guard bytes.starts(with: prefix) else { return nil }
        return bytes.dropFirst(prefix.count)
    }

    private static func milliseconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970 * 1_000)
    }
}

extension LampSyncLocalWork {
    /// Add workspaces to the library marks. When the other files are
    /// disabled, only a document change should start a workspace sync.
    public static func marks(
        inLibraryAt libraryRoot: URL,
        includingWorkspaceFiles: Bool,
        mirroredDecks: (root: URL, source: String)? = nil,
        fileManager: FileManager = .default
    ) -> [String: Int64] {
        marks(inLibraryAt: libraryRoot, mirroredDecks: mirroredDecks, fileManager: fileManager).merging(
            workspaceMarks(
                inLibraryAt: libraryRoot, includingWorkspaceFiles: includingWorkspaceFiles,
                fileManager: fileManager
            )
        ) { first, _ in first }
    }

    /// The workspaces' half: the custom skills, and each workspace's own
    /// files and skill selection.
    public static func workspaceMarks(
        inLibraryAt libraryRoot: URL,
        includingWorkspaceFiles: Bool,
        fileManager: FileManager = .default
    ) -> [String: Int64] {
        let root = libraryRoot.standardizedFileURL
        var marks: [String: Int64] = [:]

        // The custom skills, which sync as one catalog for every workspace.
        // Walked, since a skill is a small folder of files somebody edits.
        if includingWorkspaceFiles {
            marks.merge(
                fileMarks(under: LampWorkspaceSkillStore.catalogDirectory(in: root), from: root, fileManager: fileManager)
            ) { first, _ in first }
        }

        // Each workspace's own files, by the same reading the export takes:
        // the documents a person wrote and the context they gathered. Not the
        // bookkeeping a pass writes beside them — the file ledger, the
        // compacted revisions — because a pass writing those would leave work
        // behind for the next pass to find, and the two would chase each
        // other for as long as the app was open.
        for workspace in (try? LampWorkspaceSources.workspaces(in: root, fileManager: fileManager)) ?? [] {
            let files = (try? LampWorkspaceSources.workspaceFiles(
                in: workspace, fileManager: fileManager
            )) ?? [:]
            for (key, file) in files
            where includingWorkspaceFiles || LampWorkspaceFileLedger.isDocumentKey(key) {
                marks["\(LampWorkspaceSync.portableDirectoryName)/\(workspace.lastPathComponent)/\(key)"] =
                    file.modified
            }
            // Which skills the writing has, its own and Lamp's: ticking one
            // writes only this file, and nothing else recorded it, so a tick
            // waited for some other change to be published.
            if includingWorkspaceFiles,
               let time = mark(of: LampWorkspaceSkillStore.selectionURL(in: workspace)) {
                marks["\(LampWorkspaceSync.portableDirectoryName)/\(workspace.lastPathComponent)/\(LampWorkspaceSkillStore.selectionFilename)"] = time
            }
        }

        return marks
    }
}
