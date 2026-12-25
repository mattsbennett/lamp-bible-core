import Foundation
import LampModuleKit

/// Where a library keeps the things it publishes.
///
/// The generic half — the `LampSyncLocalFile` value, `describe` and `locals` —
/// lives in `LampModuleKit` beside the pass engine. This is the half that
/// knows a `LampLibrary`: its installed modules, its editable collections,
/// the files a writing or a note embeds, the pictures a book, a commentary or a lexicon
/// shows, its decks, review marks and writing workspaces.
extension LampSyncLocalFiles {
    public static func installedModules(
        _ modules: [LampInstalledModuleFile], here: String = LampSyncLibraryPass.defaultHere
    ) -> (candidates: [Candidate], unplaceable: [Unreadable]) {
        var candidates: [Candidate] = []
        var unplaceable: [Unreadable] = []
        for module in modules {
            do {
                let path = try module.syncPath()
                // An installed module whose ID is a collection's, `notes` or
                // `writing`, would be published at the path every note or
                // every writing is published at, in their place. It stays in
                // this library, and is said so, rather than hide the collection.
                guard LampSyncLocalDeletion.target(of: path) != .collection else {
                    unplaceable.append(Unreadable(
                        path: path,
                        reason: "Its ID, “\(module.module.id)”, is the one Lamp Bible publishes every note or writing under, so it is kept on \(here) rather than published."
                    ))
                    continue
                }
                candidates.append(Candidate(
                    path: path,
                    kind: .module(LampSyncContentKind(module.module.kind)),
                    url: module.fileURL
                ))
            } catch {
                // A module ID that cannot be spelled as a path — one holding a
                // slash, say — is reported rather than published somewhere
                // else or silently dropped.
                unplaceable.append(Unreadable(
                    path: "\(module.module.kind.rawValue)/\(module.module.id)",
                    reason: error.localizedDescription
                ))
            }
        }
        return (candidates, unplaceable)
    }

    /// The three editable collections, which a client exports fresh each pass
    /// and publishes under the IDs the phone uses.
    ///
    /// Notes and writings are exported under the published ID
    /// (`LampSyncLocalDeletion.notesCollectionID`, `writingCollectionID`),
    /// and the digest is taken over those bytes. Highlights are compiled per set,
    /// each under the module ID this source has recorded for that set.
    public static func personalModuleCandidate(
        remoteModuleID: String,
        kind: LampSyncContentKind,
        at url: URL
    ) throws -> Candidate {
        Candidate(
            path: try LampSyncFolderLayout.modulePath(kind: kind, moduleID: remoteModuleID),
            kind: .module(kind),
            url: url
        )
    }

    /// Whether a `NoteMedia/...` path belongs to a notes **module** rather
    /// than to one of the reader's own notes. Three segments to the module's
    /// own folder. Only My Notes can use four segments for a verse.
    public static func isNoteModuleMedia(_ path: String) -> Bool {
        path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).count == 3
    }

    /// The pictures installed notes modules hold, to publish.
    ///
    /// A module's pictures are not inside its `.lamp`, so this library's
    /// copy is the only one, and a library without them shows the notes
    /// with their pictures missing. One module at a time, so a module whose
    /// files have gone cannot hide another's.
    public static func noteModuleMedia(
        for modules: [(moduleID: String, filenames: [String])],
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> (candidates: [Candidate], missing: [Unreadable]) {
        var candidates: [Candidate] = []
        var missing: [Unreadable] = []
        for module in modules {
            for filename in module.filenames {
                guard let localURL = LampPortableDevotionalMedia.folderURL(
                    rootURL: libraryRoot, scope: .note,
                    ownerID: LampLibrary.noteModuleMediaOwnerID(module.moduleID)
                )?.appendingPathComponent(filename),
                    let path = try? LampSyncFolderLayout.noteModuleMediaPath(
                        moduleID: module.moduleID, filename: filename
                    )
                else { continue }
                guard fileManager.fileExists(atPath: localURL.path),
                      let values = try? localURL.resourceValues(
                          forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
                      ),
                      values.isRegularFile == true,
                      values.isSymbolicLink != true
                else {
                    missing.append(Unreadable(
                        path: path,
                        reason: "A note in \(module.moduleID) refers to a picture "
                            + "the library does not hold"
                    ))
                    continue
                }
                candidates.append(Candidate(path: path, kind: .noteMedia, url: localURL))
            }
        }
        return (candidates, missing)
    }

    /// The pictures the reader's notes hold, to publish.
    ///
    /// One note at a time, as writings are, so a single note referring to a
    /// file the library has lost cannot hide every other note's pictures.
    /// - Parameter members: as `devotionalMedia`.
    public static func noteMedia(
        for notes: [LampVerseNote],
        remoteModuleID: String,
        inLibraryAt libraryRoot: URL,
        members: Set<String> = [],
        fileManager: FileManager = .default
    ) -> (candidates: [Candidate], missing: [Unreadable]) {
        var candidates: [Candidate] = []
        var missing: [Unreadable] = []
        for note in notes {
            let owner = LampSyncDevotionalMedia.Owner(
                id: LampLibrary.noteMediaOwnerID(note.reference), mediaJSON: note.mediaJSON
            )
            do {
                // A missing attachment cannot hide a named sibling under a tombstone.
                let files = try LampSyncDevotionalMedia.outgoingFileURLs(
                    scope: .note, owners: [owner], to: remoteModuleID,
                    from: libraryRoot, fileManager: fileManager
                ) { path in
                    missing.append(Unreadable(
                        path: path,
                        reason: "A note on "
                            + LampPersonalMarkdownWriter.noteHeading(reference: note.reference)
                            + " refers to a file the library does not hold"
                    ))
                }
                candidates += files.map { Candidate(path: $0.remotePath, kind: .noteMedia, url: $0.localURL) }
            } catch {
                missing.append(Unreadable(
                    path: LampSyncFolderLayout.noteMediaDirectory + "/" + owner.id,
                    reason: error.localizedDescription
                ))
            }
        }
        candidates += mediaOnDisk(
            scope: .note, kind: .noteMedia, remoteModuleID: remoteModuleID,
            inLibraryAt: libraryRoot, members: members,
            alreadyProduced: Set(candidates.map(\.path)), fileManager: fileManager
        )
        return (candidates, missing)
    }

    /// The media files this library has on disk for one scope, as candidates.
    ///
    /// Unioned into what the owners refer to, because the two answer
    /// different questions: the owners say what *should* be published, and
    /// this says what is *here*. A picture whose writing or note the library
    /// no longer has is still a file at the member's path — and since nothing
    /// lists media, a media member with no local copy is fetched on every
    /// pass, unconditionally, and written where it already was. Five were
    /// doing exactly that (`../ScalabilityPlan.md`, the audible-detector
    /// faults).
    ///
    /// Already-produced paths win, so a file an owner refers to keeps the
    /// candidate the owner produced and nothing is claimed twice.
    private static func mediaOnDisk(
        scope: LampMediaScope,
        kind: LampSyncFileKind,
        remoteModuleID: String,
        inLibraryAt libraryRoot: URL,
        members: Set<String>,
        alreadyProduced: Set<String>,
        fileManager: FileManager
    ) -> [Candidate] {
        LampSyncDevotionalMedia.filesOnDisk(
            scope: scope, moduleID: remoteModuleID, satisfying: members,
            in: libraryRoot, fileManager: fileManager
        )
        .filter { !alreadyProduced.contains($0.remotePath) }
        .map { Candidate(path: $0.remotePath, kind: kind, url: $0.localURL) }
    }

    /// The images and files the writings embed.
    ///
    /// Immutable at a path: a different body gets a different name, so these
    /// are never merged and are written only where absent. Published before
    /// the module that names them, so a writing arriving on another device
    /// finds its attachments already there.
    ///
    /// Report every missing attachment, but gather the other writings
    /// even when a missing file prevents exporting the collection.
    ///
    /// - Parameter members: the media paths the manifest already names.
    ///   Disk discovery may only say "that member is here"; a file at a path
    ///   nobody names would be *uploaded*, and a writing deleted before its
    ///   first sync leaves its pictures on disk.
    public static func devotionalMedia(
        for devotionals: [LampDevotional],
        remoteModuleID: String,
        inLibraryAt libraryRoot: URL,
        members: Set<String> = [],
        fileManager: FileManager = .default
    ) -> (candidates: [Candidate], missing: [Unreadable]) {
        var candidates: [Candidate] = []
        var missing: [Unreadable] = []
        for devotional in devotionals {
            do {
                let files = try LampSyncDevotionalMedia.outgoingFileURLs(
                    scope: .devotional,
                    owners: [.init(id: devotional.id, mediaJSON: devotional.mediaJSON, content: devotional.content)],
                    to: remoteModuleID, from: libraryRoot, fileManager: fileManager
                ) { path in
                    missing.append(Unreadable(
                        path: path, reason: "“\(name(of: devotional))” refers to a file the library does not hold"
                    ))
                }
                // Every named picture can answer its own tombstone even
                // when another attachment is missing from this writing.
                candidates.append(contentsOf: files.map {
                    Candidate(path: $0.remotePath, kind: .devotionalMedia, url: $0.localURL)
                })
            } catch {
                // An attachment whose name cannot be a path, say. No remote
                // path to ask the manifest about, so it is always reported.
                missing.append(Unreadable(
                    path: name(of: devotional), reason: error.localizedDescription
                ))
            }
        }
        candidates += mediaOnDisk(
            scope: .devotional, kind: .devotionalMedia, remoteModuleID: remoteModuleID,
            inLibraryAt: libraryRoot, members: members,
            alreadyProduced: Set(candidates.map(\.path)), fileManager: fileManager
        )
        return (candidates, missing)
    }

    private static func name(of devotional: LampDevotional) -> String {
        devotional.title.isEmpty ? devotional.id : devotional.title
    }

    /// The reported gaps worth telling someone about: the ones the manifest
    /// does not already name as members.
    ///
    /// A file absent here but present on the server needs nothing from this
    /// device and resolves everywhere, so saying so would be noise. One in
    /// neither place is a reference nothing will supply until the file comes
    /// back, which is worth knowing. Read from the manifest, never probed.
    public static func unresolved(
        _ missing: [Unreadable],
        candidates: [Candidate],
        manifest: LampSyncLibraryManifest
    ) -> [Unreadable] {
        let onServer = Set(manifest.members.map(\.path))
        let gathered = Set(candidates.map(\.path))
        return missing.filter { gap in
            !onServer.contains(gap.path) && !gathered.contains(gap.path)
        }
    }

    /// The pictures a pass publishes for this library's books and any the
    /// server already holds pictures for, by core's rules: an ID this library
    /// also holds as another kind of module gives up only the pictures in
    /// `Media/Books/<id>`, which no other kind of module writes to.
    public static func bookMedia(
        books: Set<String>,
        otherModules: Set<String>,
        remotePaths: [String],
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> (candidates: [Candidate], unplaceable: [Unreadable]) {
        let found = LampBookMediaFiles.outgoing(
            books: books, otherModules: otherModules, remotePaths: remotePaths,
            folders: { LampBookMediaFiles.libraryFolders(libraryRootURL: libraryRoot, moduleID: $0) },
            fileManager: fileManager
        )
        return (
            found.files.map { Candidate(path: $0.remotePath, kind: .bookMedia, url: $0.url) },
            found.unplaceable.map { Unreadable(path: $0.path, reason: $0.reason) }
        )
    }

    /// Compatibility spelling for gathering a module's files.
    public static func commentaryMedia(
        commentaries: Set<String>,
        remotePaths: [String],
        placement: LampCommentaryMediaPlacement,
        fileManager: FileManager = .default
    ) -> (candidates: [Candidate], unplaceable: [Unreadable], refused: [Unreadable]) {
        plainMedia(modules: Array(commentaries), remotePaths: remotePaths, placement: placement, fileManager: fileManager)
    }

    /// Gather only modules with files or pictures already named by the server.
    /// The placement also counts installed modules whose files are missing.
    static func plainMedia(
        modules: [String], remotePaths: [String], placement: LampPlainMediaPlacement,
        fileManager: FileManager = .default
    ) -> (candidates: [Candidate], unplaceable: [Unreadable], refused: [Unreadable]) {
        let found = LampBookMediaFiles.outgoing(
            ids: .init(kind: placement.kind, modules: modules, remotePaths: remotePaths),
            folders: placement.folders(for:among:), fileManager: fileManager
        )
        let refused = remotePaths.sorted().compactMap { path in
            placement.refusal(forRemotePath: path).map { Unreadable(path: path, reason: $0) }
        }
        return (
            found.files.map { Candidate(path: $0.remotePath, kind: placement.kind.mediaKind, url: $0.url) },
            found.unplaceable.map { Unreadable(path: $0.path, reason: $0.reason) }
                + placement.unsyncable(modules: modules),
            refused
        )
    }

    /// The pictures a book shows, as this library keeps them.
    ///
    /// The rules are core's (`LampBookMediaFiles`): which files are a book's,
    /// in the reader's order of folders, and only for the books named — the
    /// books in the library, or ones the manifest already names. These are
    /// a library's only copy, since a book's module holds only their
    /// metadata. Immutable at a path, like the files a writing embeds.
    public static func bookMedia(
        forBookModuleIDs moduleIDs: Set<String>,
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> (candidates: [Candidate], unplaceable: [Unreadable]) {
        let found = LampBookMediaFiles.outgoing(forBookModuleIDs: moduleIDs, fileManager: fileManager) {
            LampBookMediaFiles.libraryFolders(libraryRootURL: libraryRoot, moduleID: $0)
        }
        return (
            found.files.map { Candidate(path: $0.remotePath, kind: .bookMedia, url: $0.url) },
            found.unplaceable.map { Unreadable(path: $0.path, reason: $0.reason) }
        )
    }

    /// The decks and the images they show, from a library root.
    ///
    /// Decks are the `.lampdeck` files directly in the presentations folder,
    /// each published under its own ID. The deletion ledger lives in that
    /// same folder and is deliberately not among them: it is a ledger, which
    /// travels in the settings bundle under read-merge-retry, and published
    /// as a file it would be *won* rather than merged — two Macs deleting
    /// different decks would overwrite each other's record and a deleted deck
    /// would come back. `LampSyncFolderLayout.kind(of:)` returns nil for it
    /// for the same reason.
    ///
    /// Images are the regular files directly in the assets folder, under the
    /// generated names decks refer to them by, so they are immutable at a
    /// path: never merged, written only where absent.
    ///
    /// A symbolic link is skipped in both: what it points at is not this
    /// library's to publish.
    ///
    /// Only a deck's own file is a candidate. One that states another ID
    /// than its name is made from is `refused`, and one that states none is
    /// `damaged`: published, either would stand on the server for a deck it
    /// is not.
    public static func decks(
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default,
        here: String = LampSyncLibraryPass.defaultHere
    ) -> Decks {
        let store = LampPresentationDeckStore(rootURL: libraryRoot)
        let trusted = store.trustedDevice(store.decksDirectoryURL)
        var found = Decks()
        var strays: [(path: String, deck: LampPresentationDeckStore.StatedDeck)] = []

        for url in plainFiles(in: store.decksDirectoryURL, fileManager: fileManager)
        where url.pathExtension.lowercased() == LampSyncFolderLayout.deckExtension {
            let name = url.deletingPathExtension().lastPathComponent
            let path: String
            do {
                path = try LampSyncFolderLayout.deckPath(deckID: name)
            } catch {
                found.unplaceable.append(Unreadable(path: name, reason: error.localizedDescription))
                continue
            }
            let stated: LampPresentationDeckStore.StatedDeck?
            do {
                stated = try store.statedDeck(at: url, on: trusted)
            } catch {
                found.refused.append(Unreadable(path: path, reason: "its file could not be read"))
                continue
            }
            guard let stated else {
                found.damaged.append(Unreadable(
                    path: path,
                    reason: "Lamp can\u{2019}t tell which presentation it holds, so it stays on \(here) and isn\u{2019}t synced."
                ))
                continue
            }
            guard store.isOwn(url, stating: stated.id) else {
                strays.append((path, stated))
                continue
            }
            found.candidates.append(Candidate(path: path, kind: .deck, url: url))
            found.ids[path] = stated.id
        }
        for (path, deck) in strays {
            // Said of the file, where the deck itself is here and syncs.
            let syncs = found.ids.values.contains { LampExactID.same($0, deck.id) }
            found.refused.append(Unreadable(path: path, reason: syncs
                ? "it\u{2019}s a copy of \u{201C}\(deck.name)\u{201D}, so it stays on \(here). "
                    + "\u{201C}\(deck.name)\u{201D} itself is synced from its own file."
                : "it holds \u{201C}\(deck.name)\u{201D}, so it stays on \(here) and isn\u{2019}t synced."))
        }

        for url in plainFiles(in: store.assetsDirectoryURL, fileManager: fileManager) {
            do {
                found.candidates.append(Candidate(
                    path: try LampSyncFolderLayout.deckAssetPath(filename: url.lastPathComponent),
                    kind: .deckAsset,
                    url: url
                ))
            } catch {
                found.unplaceable.append(Unreadable(
                    path: url.lastPathComponent, reason: error.localizedDescription
                ))
            }
        }
        return found
    }

    /// The decks and pictures a library holds.
    public struct Decks: Sendable {
        public var candidates: [Candidate] = []
        public var unplaceable: [Unreadable] = []
        /// Files at a deck's path that are not that deck's own, and why.
        public var refused: [Unreadable] = []
        /// Files that were read and state no ID, and what to say of each.
        /// Never sent. A copy on the server can take the place of one.
        public var damaged: [Unreadable] = []
        /// The deck each candidate states, by its path: the path is made
        /// from the file's name, which can stand for more than one ID.
        var ids: [String: String] = [:]
    }

    /// Each writing's review marks, one file each, kept at the path the
    /// server keeps them at under the library. A file whose name is not a
    /// review's is left out, as the server would leave it out of a listing.
    public static func writingReviews(
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> [Candidate] {
        // The paths are core's (`LampWritingReviewStore.paths`), which
        // the phone sends from too: a record is sent under the path the
        // layout makes for it, never under the name a file happens to
        // have in the folder.
        let store = LampWritingReviewStore(rootURL: libraryRoot)
        return ((try? store.paths()) ?? []).compactMap { path in
            let url = libraryRoot.appendingPathComponent(path)
            guard fileManager.fileExists(atPath: url.path) else { return nil }
            return Candidate(path: path, kind: .writingReview, url: url)
        }
    }

    /// The server's revision for each file the manifest names but no folder
    /// listing reaches — media, workspace files, writing documents — by
    /// listing their folders rather than asking after each file.
    ///
    /// These used to be asked for one at a time, which is one request per
    /// revision file, context file, transcript and picture, sequentially, on
    /// every pass: some fourteen thousand of them at two hundred and fifty
    /// workspaces. A folder's listing answers for everything in it at once,
    /// and on WebDAV it carries the same ETag a request for the file would
    /// have returned, so what the plan is given does not change.
    ///
    /// Where a listing carries no revision — the folder provider's does not
    /// — the file is asked after as before, but only when the listing shows
    /// it is there at all. A member that is absent used to cost a request
    /// that came back with nothing; now it costs none.
    ///
    /// A folder that cannot be listed falls back to asking after each of its
    /// members, so a server that refuses a listing behaves as it did.
    ///
    /// The manifest has no lengths. The ones the same listings already give
    /// are kept when asked for, so a report never has to request a file. The
    /// folders of `sizing` are listed for their lengths alone.
    static func unlistedMembers(
        _ paths: [String], sizing: some Sequence<String> = [], from store: any LampSyncRemoteStore,
        reportingWorkspaceSizes: Bool = false
    ) async -> (revisions: [String: String], sizes: [String: (bytes: Int64, revision: String?)]) {
        var sizes: [String: (bytes: Int64, revision: String?)] = [:]
        var byDirectory: [String: [String]] = [:]
        func directory(of path: String) -> String {
            let scalars = path.unicodeScalars
            return scalars.lastIndex(of: "/").map { String(String.UnicodeScalarView(scalars[..<$0])) } ?? ""
        }
        for path in paths { byDirectory[directory(of: path), default: []].append(path) }
        if reportingWorkspaceSizes { for path in sizing { byDirectory[directory(of: path), default: []] += [] } }
        var revisions: [String: String] = [:]
        for (directory, members) in byDirectory.sorted(by: { $0.key < $1.key }) {
            let listing = try? await store.list(directory: directory)
            guard let listing else {
                for path in members {
                    if let revision = try? await store.revision(path: path) {
                        revisions[path] = revision
                    }
                }
                continue
            }
            // Keyed by **name**, not by the entry's path. A WebDAV listing's
            // path is the href the server returned, which carries the share
            // prefix (`/home/LampBible/Workspaces/…`) while a member path is
            // store-relative — so keying on it matched nothing, for every
            // member of every folder, and every unlisted kind went silently
            // unsynced: no revision, so `change` saw `listed == nil` and
            // answered `.none` for files that were plainly there. The folder
            // is fixed for this group, so the last component is identity
            // enough, and it cannot be wrong about a prefix or an escape.
            let entries = Dictionary(
                listing.map { ($0.name.isEmpty ? lastComponent(of: $0.path) : $0.name, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for path in members {
                guard let entry = entries[lastComponent(of: path)], !entry.isDirectory
                else { continue }
                if let revision = entry.revision {
                    revisions[path] = revision
                } else if let revision = try? await store.revision(path: path) {
                    revisions[path] = revision
                }
            }
            // A sibling can be offloaded. Keep its size without adding it
            // to the revisions the plan uses or asking the server about it.
            if reportingWorkspaceSizes, directory.hasPrefix(LampSyncFolderLayout.writingWorkspacesDirectory + "/") {
                for (name, entry) in entries where !entry.isDirectory && LampPath.isComponent(name) {
                    guard let size = entry.size, size >= 0 else { continue }
                    let path = directory + "/" + name
                    sizes[path] = (size, entry.revision ?? revisions[path])
                }
            }
        }
        return (revisions, sizes)
    }

    /// Regular files directly inside a directory, links and subdirectories
    /// left out. A missing directory is simply empty.
    private static func plainFiles(in directory: URL, fileManager: FileManager) -> [URL] {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else { return [] }
        return contents.filter { url in
            guard let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            ) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

public typealias LampCommentaryMediaPlacement = LampPlainMediaPlacement

/// One placement per kind per pass. Count installed modules, manifest
/// modules and pictures, and folders left on disk. A module discovered by
/// listing also counts as soon as it installs, before its pictures arrive.
/// Two different IDs naming the same folder on this volume get no folder.
public final class LampPlainMediaPlacement: @unchecked Sendable {
    let kind: LampBookMediaFiles.Kind
    public let libraryRoot: URL
    /// Every module ID this pass knows of, each spelling once.
    private var known: LampBookMediaFiles.PlainIDs
    /// The folders for this kind, as one listing gave them, by the
    /// folder each names, and that folder's date when it was listed.
    private var heldByKey: [String: [String]]
    private var listedDate: Date?
    /// The parent folder exists and could not be listed: whose a folder
    /// in it is cannot be told, which is not the same as its being empty.
    private let unreadable: Bool
    private let here: String
    private let fileManager: FileManager
    private let lock = NSLock()
    private var cached: [String: LampBookMediaFiles.Folders] = [:]
    private var indexed: [String: [String: [String]]] = [:]
    private var clearFolders: [String: Bool] = [:]
    private var namedAsItself: [String: Bool] = [:]
    private let countLock = NSLock()
    private var _folds = 0

    public convenience init(
        libraryRoot: URL,
        commentariesHere: [String],
        remotePaths: some Sequence<String>,
        fileManager: FileManager = .default,
        here: String = LampSyncLibraryPass.defaultHere
    ) {
        self.init(libraryRoot: libraryRoot, kind: .commentary, modulesHere: commentariesHere,
                  remotePaths: remotePaths, fileManager: fileManager, here: here)
    }

    init(
        libraryRoot: URL, kind: LampBookMediaFiles.Kind, modulesHere: [String],
        remotePaths: some Sequence<String>, fileManager: FileManager = .default,
        here: String = LampSyncLibraryPass.defaultHere
    ) {
        self.here = here
        self.kind = kind
        self.libraryRoot = libraryRoot
        self.fileManager = fileManager
        var named: [String] = []
        var pictures: [String] = []
        for path in remotePaths {
            let file = LampSyncFolderLayout.kind(of: path)
            if file == kind.mediaKind {
                pictures.append(path)
            } else if file == .module(LampSyncContentKind(kind.moduleKind)),
                      let id = LampSyncFolderLayout.remoteModuleID(of: path) {
                named.append(id)
            }
        }
        let directory = Self.directory(in: libraryRoot, kind: kind).path
        let held: [String]
        do {
            held = try fileManager.contentsOfDirectory(atPath: directory)
            unreadable = false
        } catch {
            held = []
            unreadable = fileManager.fileExists(atPath: directory)
        }
        listedDate = (try? fileManager.attributesOfItem(atPath: directory))?[.modificationDate] as? Date
        // Core's index takes the manifest's pictures from the paths itself.
        known = LampBookMediaFiles.PlainIDs(kind: kind, modules: modulesHere + named + held, remotePaths: pictures)
        var heldByKey: [String: [String]] = [:]
        for name in held { heldByKey[Self.volumeKey(name), default: []].append(name) }
        self.heldByKey = heldByKey
        _folds = held.count
    }

    /// Every module ID this pass knows of, as core's index.
    public var ids: LampBookMediaFiles.PlainIDs { lock.withLock { known } }

    /// A module this pass has installed, which counts from now on: an ID
    /// whose folder it would share has none from here (`folders(for:)`).
    /// Whether it was new to the placement.
    @discardableResult
    public func add(commentary moduleID: String) -> Bool { add(moduleID) }

    @discardableResult
    func add(_ moduleID: String) -> Bool {
        lock.withLock {
            guard !known.ids.contains(where: { $0.utf8.elementsEqual(moduleID.utf8) }) else { return false }
            known = LampBookMediaFiles.PlainIDs(kind: kind, modules: known.ids + [moduleID], remotePaths: [String]())
            cached = [:]
            return true
        }
    }

    /// How many names this placement has folded, for a test to count its
    /// work by.
    public var folds: Int { countLock.withLock { _folds } }

    private func fold(_ name: String) -> String {
        countLock.withLock { _folds += 1 }
        return Self.volumeKey(name)
    }

    /// `Media/Commentaries`, where each commentary's folder is.
    public static func directory(in libraryRoot: URL) -> URL {
        directory(in: libraryRoot, kind: .commentary)
    }

    private static func directory(in libraryRoot: URL, kind: LampBookMediaFiles.Kind) -> URL {
        libraryRoot.appendingPathComponent("Media/\(kind.folder)", isDirectory: true)
    }

    /// A module's folders here, or folders that read nowhere.
    public func folders(for moduleID: String) -> LampBookMediaFiles.Folders {
        if let folders = lock.withLock({ cached[moduleID] }) { return folders }
        let others = ids.ids
        let folders = LampBookMediaFiles.unsynced(moduleID, kind: kind) == nil
            ? LampBookMediaFiles.libraryFolders(
                libraryRootURL: libraryRoot, moduleID: moduleID, kind: kind, otherModulesOfKind: others
            )
            : LampBookMediaFiles.Folders(
                read: [], install: Self.directory(in: libraryRoot, kind: kind), anchor: libraryRoot, kind: kind
            )
        lock.withLock { cached[moduleID] = folders }
        return folders
    }

    /// `folders(for:)`, as core's calls take a module's folders: the
    /// IDs core hands in are among those this placement already counts.
    public func folders(for moduleID: String, among _: [String]) -> LampBookMediaFiles.Folders {
        folders(for: moduleID)
    }

    /// Where a picture that arrives at `remotePath` goes, by core's rules
    /// (`installURL(forPlainRemotePath:folders:)`), or nil. Nil too
    /// where something other than a folder is on the way from `Media` down:
    /// core refuses a link there, and a file where a folder goes would fail
    /// every install.
    public func destination(forRemotePath remotePath: String) -> URL? {
        guard let url = LampBookMediaFiles.installURL(
            forPlainRemotePath: remotePath, ids: ids, folders: folders(for:among:), fileManager: fileManager
        ), isClearOnTheWay(to: url) else { return nil }
        return url
    }

    /// Why the pass leaves a picture the manifest names alone here,
    /// or nil to take it:
    /// - its module has no folder here (`folders(for:)`);
    /// - a link, or anything but a folder, is on the way to it;
    /// - something other than a file is in its place, whose contents an
    ///   install would lose;
    /// - its folder holds something of another spelling of its name that
    ///   the volume takes for it (`volumeKey`). The pass then refuses both,
    ///   so the one here is not published either.
    public func refusal(forRemotePath remotePath: String) -> String? {
        guard LampSyncFolderLayout.kind(of: remotePath) == kind.mediaKind else { return nil }
        guard !unreadable else {
            return "Media/\(kind.folder) on \(here) could not be read, so whose a folder in it is cannot be told, and the picture was left on the server."
        }
        let parts = LampPath.components(remotePath)
        let moduleID = parts[1], name = parts[2]
        guard !folders(for: moduleID).read.isEmpty else { return noFolder(moduleID) }
        guard let destination = plannedDestination(moduleID: moduleID, name: name) else {
            return "A link, or something other than a folder, is on the way to where this picture goes on \(here), so it was left alone."
        }
        if let type = type(of: destination), type != .typeRegular {
            return "A folder or a link is where this picture goes on \(here), so it was left alone."
        }
        let spellings = index(of: destination.deletingLastPathComponent())[fold(name)] ?? []
        if spellings.contains(where: { !$0.utf8.elementsEqual(name.utf8) }) {
            return "Something named \(name) in another spelling is where this picture goes on \(here), so both were left alone."
        }
        return nil
    }

    /// Where a picture of `moduleID` called `name` would go, for the
    /// gather's question, judged from what this placement read once: core's
    /// rules for an install (`installURL(forPlainRemotePath:ids:folders:)`),
    /// with the one that lists the parent folder (`isNamedAsItself`, a
    /// folder used only under its own spelling) asked of this placement's
    /// own listing rather than a fresh one for each picture. An install
    /// still asks core, live (`destination(forRemotePath:)`).
    private func plannedDestination(moduleID: String, name: String) -> URL? {
        let folders = folders(for: moduleID)
        guard !folders.read.isEmpty, folders.kindOnly.contains(folders.install),
              isNamedAsItselfHere(moduleID) else { return nil }
        let url = folders.install.appendingPathComponent(name)
        return isClearOnTheWay(to: url) ? url : nil
    }

    /// Whether a module's folder is still there under its own spelling,
    /// for an install, which core's `installURL` may answer from what it
    /// checked earlier in the pass. Cheap where nothing moved: one look at
    /// the parent folder's date. Where it has moved, since a folder was
    /// made, removed or renamed in it, it is listed again and core's rule
    /// (`names(_:itselfAmong:)`) asked afresh: a folder `R` swapped for a
    /// leftover `r` mid-pass is then no longer `R`'s, and nothing is written
    /// into it.
    public func isStillNamedAsItself(_ moduleID: String) -> Bool {
        let directory = Self.directory(in: libraryRoot, kind: kind).path
        let date = (try? fileManager.attributesOfItem(atPath: directory))?[.modificationDate] as? Date
        if lock.withLock({ date == listedDate }) { return true }
        guard let held = try? fileManager.contentsOfDirectory(atPath: directory) else {
            return !fileManager.fileExists(atPath: directory)
        }
        var fresh: [String: [String]] = [:]
        for name in held { fresh[Self.volumeKey(name), default: []].append(name) }
        lock.withLock {
            heldByKey = fresh
            listedDate = date
            namedAsItself = [:]
        }
        return LampBookMediaFiles.names(moduleID, itselfAmong: fresh[Self.volumeKey(moduleID)] ?? [])
    }

    /// Core's rule for a folder used only under its own spelling
    /// (`LampBookMediaFiles.names(_:itselfAmong:)`), asked of this
    /// placement's one listing of the parent folder.
    ///
    /// Asked once an ID a pass, and of the names that fold as the ID does
    /// alone (`heldByKey`): core's rule looks at no other name, so its
    /// answer is the same, and the folder isn't folded again for each
    /// picture.
    private func isNamedAsItselfHere(_ moduleID: String) -> Bool {
        if let named = lock.withLock({ namedAsItself[moduleID] }) { return named }
        let key = fold(moduleID)
        let alike = lock.withLock { heldByKey[key] ?? [] }
        countLock.withLock { _folds += alike.count + 1 }
        let named = LampBookMediaFiles.names(moduleID, itselfAmong: alike)
        lock.withLock { namedAsItself[moduleID] = named }
        return named
    }

    /// The modules here whose pictures this library holds but cannot sync,
    /// because the module has no folder (`folders(for:)`), once each,
    /// with why. Their pictures are neither published nor refused, so
    /// without this a pass would say nothing of them.
    public func unsyncable(commentaries: Set<String>) -> [LampSyncLocalFiles.Unreadable] {
        unsyncable(modules: Array(commentaries))
    }

    func unsyncable(modules: [String]) -> [LampSyncLocalFiles.Unreadable] {
        modules.sorted().compactMap { moduleID in
            guard folders(for: moduleID).read.isEmpty,
                  let folder = lock.withLock({ [key = fold(moduleID)] in heldByKey[key] ?? [] }).first(where: holdsAFile)
            else { return nil }
            let reason = LampBookMediaFiles.unsynced(moduleID, kind: kind)?.errorDescription
                ?? "Its pictures, in Media/\(kind.folder)/\(folder), share that folder with another \(kind.moduleKind.rawValue)'s as \(here) compares names, so they stay on \(here)."
            return LampSyncLocalFiles.Unreadable(path: "\(kind.mediaDirectory)/\(moduleID)", reason: reason)
        }
    }

    private func holdsAFile(_ folder: String) -> Bool {
        let url = Self.directory(in: libraryRoot, kind: kind).appendingPathComponent(folder, isDirectory: true)
        return ((try? fileManager.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        )) ?? []).contains { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
    }

    private func type(of url: URL) -> FileAttributeType? {
        (try? fileManager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    /// Whether every part from `Media` down to `url`'s folder that is there
    /// is a folder, not a link or a file. Asked once a folder a pass.
    private func isClearOnTheWay(to url: URL) -> Bool {
        let start = url.deletingLastPathComponent().standardizedFileURL
        if let clear = lock.withLock({ clearFolders[start.path] }) { return clear }
        let media = libraryRoot.appendingPathComponent("Media", isDirectory: true).standardizedFileURL.path
        var folder = start
        var clear = true
        while folder.path.utf8.count >= media.utf8.count {
            if let type = type(of: folder), type != .typeDirectory { clear = false; break }
            if folder.path == media { break }
            folder = folder.deletingLastPathComponent()
        }
        lock.withLock { clearFolders[start.path] = clear }
        return clear
    }

    /// A folder's names by the name each is on this volume, read and folded
    /// once a pass: each member then looks at its own group alone.
    private func index(of folder: URL) -> [String: [String]] {
        if let index = lock.withLock({ indexed[folder.path] }) { return index }
        var index: [String: [String]] = [:]
        for name in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [] {
            index[fold(name), default: []].append(name)
        }
        lock.withLock { indexed[folder.path] = index }
        return index
    }

    /// The reason a picture of a module with no folder here is left on
    /// the server.
    private func noFolder(_ moduleID: String) -> String {
        "Its folder on \(here), Media/\(kind.folder)/\(moduleID), would be another \(kind.moduleKind.rawValue)'s too, or its name is not one a folder of pictures can have, so the picture was left on the server."
    }

    /// A name as the Mac's volume tells names apart: case folded and
    /// normalization ignored, as core's `fileSystemKey` folds, so `ſtudy`,
    /// `STUDY` and `study` are one name and `straße` is `strasse`. A probe
    /// on the library's APFS volume agreed on every pair it made, and
    /// `lowercased()` missed four of them. On a volume that tells more names
    /// apart, as Linux's usually do, it only makes placement more careful:
    /// two names it takes for one are refused together, never mixed up. The one fold for both questions
    /// placement asks, which folder an ID names and which picture a name
    /// is, so the two cannot drift.
    public static func volumeKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: nil)
    }
}

extension LampSyncLocalFiles {
    /// The exporter maps workspace files to their published paths. It
    /// snapshots documents, custom skills and selections, encodes ledgers
    /// and transcripts, and records revisions and context files in place.
    /// The owner keeps this reading together with the ledger update.
    /// Documents are gathered even when the other files are disabled.
    @LampWritingWorkspaceFiles
    public static func workspaceFiles(
        inLibraryAt libraryRoot: URL,
        stagingIn scratch: URL,
        includingWorkspaceFiles: Bool = true,
        fileManager: FileManager = .default
    ) throws -> [Candidate] {
        try fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
        let record = LampWorkspaceSync.WorkspaceExportRecord()
        try LampWorkspaceSync.exportPortableWorkspaces(
            from: libraryRoot, to: scratch, writingFolder: .perFile,
            recording: record, includingWorkspaceFiles: includingWorkspaceFiles, fileManager: fileManager
        )
        return record.placed.compactMap { path, url, isFixedAtItsPath in
            switch LampSyncFolderLayout.kind(of: path) {
            case .workspaceFile where includingWorkspaceFiles:
                return Candidate(
                    path: path, kind: .workspaceFile, url: url,
                    isFixedAtItsPath: isFixedAtItsPath
                )
            case .writingDocument:
                // Published under its name in NFC, as the phone names it: a
                // name macOS hands back decomposed is the same document.
                guard let document = LampWritingWorkspaceLayout.document(ofPath: path),
                      let published = try? LampWritingWorkspaceLayout.documentPath(
                          folder: document.folder, name: document.name
                      ) else { return nil }
                return Candidate(
                    path: published, kind: .writingDocument, url: url,
                    isFixedAtItsPath: isFixedAtItsPath
                )
            default:
                return nil
            }
        }
    }
}
