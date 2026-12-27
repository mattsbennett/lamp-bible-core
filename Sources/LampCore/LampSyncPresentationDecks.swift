import Foundation
import LampModuleKit

/// The record of decks deleted in a library, and its carrying out: what
/// sync needs of the decks a library holds.
///
/// Sync merges decks as a union, so without this the next pass would bring
/// a deleted deck back from a copy that predates its deletion. A deck saved
/// after it was deleted elsewhere is kept, as the newer change. The merge
/// decision is `LampPresentationDeckPortablePull`'s; this reads and writes
/// the library's ledger and its deck files. The portable workspace backup calls the deck
/// exporter and importer here too. The phone's separate pull compares
/// the server date with the deletion, so a kept deck never uploaded
/// again can remain hidden there. A direct sweep or interrupted pass
/// leaves only a deck ID and a capped date. Without an owner to date
/// the path, a later manifest upload can bring that deck back.
/// Backup restore and the phone's deck plans use file dates without
/// checking for a surviving writing. If saving a raised date failed,
/// those plans can still remove the deck.
public enum LampPresentationDeckSync {
    /// The portable workspaces folder decks travel in, and the file their
    /// deletion record is kept in beside them.
    public static var portableDirectoryName: String { LampPresentationDeckStore.directoryName }
    public static var deletionsFilename: String { LampPresentationDeckPortableLayout.deletionsFilename }
    public static var deckExtension: String { LampPresentationDeckPortableLayout.deckExtension }

    /// Records that a deck was deleted on this Mac, for sync to pass on.
    public static func recordDeletion(
        of deckID: String,
        in libraryRoot: URL,
        at date: Date = Date(),
        fileManager: FileManager = .default
    ) throws {
        try updateDeletions(in: decksDirectory(in: libraryRoot), fileManager: fileManager) { $0.record(deckID, at: date) }
    }

    /// This library's record of the decks it has deleted.
    ///
    /// Public because under Design B the record travels in the settings
    /// bundle rather than as a file beside the decks: a ledger published as a
    /// file would be won rather than merged, and two Macs deleting different
    /// decks would overwrite each other's record.
    public static func deletions(
        in libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws -> LampPresentationDeckDeletionLedger {
        try loadDeletions(in: decksDirectory(in: libraryRoot), fileManager: fileManager)
    }

    // MARK: - A mirror of a server's decks

    /// The deletions made from a mirror of one server's decks, for a pull
    /// from that server to respect until a pass has published them. An
    /// unreadable record reads as empty, as the library's own does, and so
    /// does one reached through a linked folder, which isn't this mirror's.
    public static func deletions(
        in root: URL,
        mirroring source: String,
        fileManager: FileManager = .default
    ) throws -> LampPresentationDeckDeletionLedger {
        guard isPlainDirectory(decksDirectory(in: root), fileManager: fileManager) else { return .init() }
        return try loadDeletions(
            in: decksDirectory(in: root), named: deletionsFilename(mirroring: source), fileManager: fileManager
        )
    }

    /// The file a mirror of `source` keeps its deletions in, beside the
    /// decks. Deletions wait there for a pass over that server, so each
    /// server has its own file, named by a digest of the source's exact
    /// bytes.
    static func deletionsFilename(mirroring source: String) -> String {
        "deleted-decks-\(LampSyncContentRevision.digest(for: Data(source.utf8))).json"
    }

    /// Why a mirror would not delete a deck. Each says so to the person, and
    /// can be read without trying the deletion.
    public enum MirrorDeletionRefusal: LocalizedError, Equatable, Sendable {
        /// The ID fails `mirrorCanDelete`.
        case unsupportedID
        /// The file kept for the ID is not known to be that deck's.
        case unconfirmedFile
        /// The copy here is dated after now, so a deletion made now would
        /// not cover it.
        case datedAhead
        /// The record is damaged, or a later version of Lamp wrote it.
        /// Replacing it would lose deletions that have yet to be published.
        case unreadableRecord

        public var errorDescription: String? {
            switch self {
            case .unsupportedID: "This presentation can\u{2019}t be deleted on this device."
            case .unconfirmedFile:
                "Lamp couldn\u{2019}t confirm which presentation is stored here, so nothing was deleted."
            case .datedAhead:
                "This presentation was saved with a date later than this device\u{2019}s clock, so it can\u{2019}t be deleted yet."
            case .unreadableRecord:
                "Lamp couldn\u{2019}t read its list of deleted presentations, so nothing was deleted."
            }
        }
    }

    /// Whether a mirror can delete the deck with this ID: 1 to 95 ASCII
    /// letters, digits and hyphens, and not `deck`.
    ///
    /// A deck is published under the filename its store gives it. An
    /// underscore, a name of 96 characters and `deck` are what the store
    /// gives other IDs, so a deletion of one of those could reach another
    /// deck's file.
    public static func mirrorCanDelete(_ deckID: String) -> Bool {
        (1...95).contains(deckID.utf8.count) && deckID != "deck" && deckID.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"): true
            default: false
            }
        }
    }

    /// Deletes a deck from a mirror of the decks on `source`: records the
    /// deletion for a pass to publish, then removes the file.
    ///
    /// False means only that there is no file here for the deck, and nothing
    /// was recorded. Anything else that stops it throws, most often a
    /// `MirrorDeletionRefusal`, with the file still in place.
    ///
    /// The record comes first, so a stop in between leaves a copy that
    /// `finishDeletions` removes, never a missing deck that the server's copy
    /// brings back. It is dated `now` and never later, or it would take a
    /// copy saved elsewhere afterwards.
    ///
    /// Callers must not run this beside a pull or another deletion in the
    /// same folder.
    @discardableResult
    public static func deleteDeck(
        _ deckID: String,
        in root: URL,
        mirroring source: String,
        at now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> Bool {
        guard mirrorCanDelete(deckID) else { throw MirrorDeletionRefusal.unsupportedID }
        // Through a link, the record and the removal would land in another folder.
        guard let folder = try attributes(of: decksDirectory(in: root), fileManager: fileManager) else { return false }
        guard folder[.type] as? FileAttributeType == .typeDirectory else { throw MirrorDeletionRefusal.unconfirmedFile }
        guard let file = try mirroredFile(of: deckID, in: root, fileManager: fileManager) else { return false }
        guard holds(deckID, file) else { throw MirrorDeletionRefusal.unconfirmedFile }
        guard file.modified <= now else { throw MirrorDeletionRefusal.datedAhead }

        let directory = decksDirectory(in: root), name = deletionsFilename(mirroring: source)
        try updateDeletions(in: directory, named: name, fileManager: fileManager, reading: {
            let record = directory.appendingPathComponent(name)
            guard let attributes = try attributes(of: record, fileManager: fileManager) else { return .init() }
            guard attributes[.type] as? FileAttributeType == .typeRegular, let data = try? Data(contentsOf: record),
                  let saved = LampPresentationDeckDeletionLedger.readable(data)
            else { throw MirrorDeletionRefusal.unreadableRecord }
            return saved
        }) { $0.record(deckID, at: now) }
        try fileManager.removeItem(at: file.url)
        return true
    }

    /// Removes the decks a mirror has recorded as deleted and still holds,
    /// after a stop between the record and the removal, and answers their
    /// IDs. A deck saved since its deletion stays. The record is only read:
    /// it still has to reach the server.
    @discardableResult
    public static func finishDeletions(
        in root: URL,
        mirroring source: String,
        fileManager: FileManager = .default
    ) throws -> [String] {
        let deletions = try deletions(in: root, mirroring: source, fileManager: fileManager)
        var removed: [String] = []
        for deckID in deletions.deletedAt.keys.sorted() where mirrorCanDelete(deckID) {
            guard let file = try mirroredFile(of: deckID, in: root, fileManager: fileManager),
                  deletions.deletes(deckID, modifiedAt: file.modified),
                  holds(deckID, file) else { continue }
            try fileManager.removeItem(at: file.url)
            removed.append(deckID)
        }
        return removed
    }

    /// The one file the store keeps this deck in, or nil if nothing is there.
    private static func mirroredFile(of deckID: String, in root: URL, fileManager: FileManager) throws -> DeckFile? {
        let url = LampPresentationDeckStore(rootURL: root).deckFileURL(for: deckID)
        return try attributes(of: url, fileManager: fileManager).map {
            DeckFile(url: url, modified: $0[.modificationDate] as? Date ?? .distantFuture)
        }
    }

    /// What is at the path itself, a link not followed, or nil for nothing.
    private static func attributes(of url: URL, fileManager: FileManager) throws -> [FileAttributeKey: Any]? {
        do {
            return try fileManager.attributesOfItem(atPath: url.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    /// Whether this is a plain file that says it is this deck.
    private static func holds(_ deckID: String, _ file: DeckFile) -> Bool {
        statedID(at: file.url).map { LampExactID.same($0, deckID) } ?? false
    }

    /// The ID a plain file gives itself. Read apart from the slides, so a
    /// later version's deck is known too.
    static func statedID(at url: URL) -> String? {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let data = try? Data(contentsOf: url) else { return nil }
        return statedID(in: data)
    }

    static func statedID(in data: Data) -> String? {
        LampPresentationDeckStore.stated(in: data)?.id
    }

    /// The ID a deck gives itself and the writing it says it was made from,
    /// known for a later version's deck too. Nil for one of no writing.
    static func stated(in data: Data) -> (id: String, writingID: String)? {
        guard let deck = try? JSONDecoder().decode(Header.self, from: data), let writing = deck.writingID else { return nil }
        return (deck.id, writing)
    }

    /// The writing a deck says it was made from, or nil for none. Throws for
    /// one that can't be read.
    static func statedWriting(in data: Data) throws -> String? {
        try JSONDecoder().decode(Header.self, from: data).writingID
    }

    private struct Header: Decodable {
        struct Source: Decodable { let kind: String, id: String }
        let id: String, source: Source?

        var writingID: String? {
            guard let source else { return nil }
            return switch LampPresentationSource.Kind(rawValue: source.kind) {
            case .scripture, .standalone: nil
            case .devotional, .writing, nil: source.id
            }
        }
    }

    /// Folds another device's record into this library's and carries out
    /// whatever it says: a deck deleted elsewhere after this copy was saved
    /// goes, and one saved here since the deletion stays.
    ///
    /// The same decision `importDecks` makes, through the same planner, with
    /// nothing incoming — under B the decks themselves arrive as their own
    /// files, so only the deletions are left to apply.
    ///
    /// A deck file that does not decode and validate is skipped, as it is
    /// everywhere else here, which means a deletion can never be applied to
    /// one. Worth knowing before concluding a deletion was ignored: the
    /// planner only ever sees decks it could read. A file that is not its
    /// deck's own is skipped too: a copy made or renamed by hand is the
    /// person's, and sync never sent it.
    @discardableResult
    public static func applyDeletions(
        _ incoming: LampPresentationDeckDeletionLedger,
        in libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws -> [String] {
        try applyDeletions(incoming, in: libraryRoot, fileManager: fileManager, keeping: nil)
    }

    static func applyDeletions(
        _ incoming: LampPresentationDeckDeletionLedger,
        in libraryRoot: URL, fileManager: FileManager, at server: LampSyncDecksAtServer? = nil,
        keeping sweep: LampSyncWritingFiles.Sweep?,
        keeps: LampSyncWritingFiles.Keeps? = nil, manifest: LampSyncLibraryManifest = .init(),
        fromSweep: Bool = false, log: LampSyncLog = { _, _, _ in }
    ) throws -> [String] {
        let directory = decksDirectory(in: libraryRoot)
        var deletions = try loadDeletions(in: directory, fileManager: fileManager)
        // A server's record takes only the decks the two agreed on.
        var (heard, notOurs) = server?.divided(incoming) ?? (incoming, .init())
        deletions.merge(heard)

        let store = LampPresentationDeckStore(rootURL: libraryRoot)
        var localFiles: [String: Weighed] = [:]
        var sweptWritings: [String: String] = [:]
        var local: [LampPresentationDeckRevision] = []
        for file in try deckFiles(in: directory, fileManager: fileManager) {
            guard let data = try? Data(contentsOf: file.url),
                  let deck = try? LampPresentationDeckStore.decode(data), store.isOwn(file.url, stating: deck.id)
            else { continue }
            // Another device may have swept the deck along with its writing.
            if let id = deck.writingID, sweep?.isDraft(id) == true { continue }
            var modified = file.modified
            // Published under its file's name, which its ID need not be.
            let path = try? LampSyncFolderLayout.deckPath(deckID: file.url.deletingPathExtension().lastPathComponent)
            if let deleted = notOurs.deletedAt[deck.id] {
                // It goes up, so it has to be newer than what the server
                // says of it, by its ID and by its path.
                let tombstone = path.flatMap { manifest.entry(at: $0)?.deletedAt } ?? .min
                modified = dating(file, past: max(LampSyncSavedAt.milliseconds(deleted), tombstone), fileManager: fileManager, log: log)
            }
            if let keeps, deletions.deletes(deck.id, modifiedAt: modified) {
                if let id = deck.writingID, keeps.withholds(id) { continue }
                modified = keptModificationDate(
                    of: file, writingID: deck.writingID, keeps: keeps,
                    written: path.flatMap { manifest.entry(at: $0)?.presentSince },
                    deletedAt: deletions.deletedAt[deck.id], fileManager: fileManager, log: log
                )
            }
            localFiles[deck.id] = file.identity.map { Weighed(url: file.url, identity: $0, data: data) }
            if let id = deck.writingID, sweep?.sweeps(id) == true { sweptWritings[deck.id] = id }
            local.append(.init(deck: deck, data: data, modifiedAt: modified))
        }

        let plan = LampPresentationDeckPortablePull.plan(
            incoming: [], deletions: deletions, local: local
        )
        var removed: [String] = []
        let database = sweptWritings.isEmpty ? nil : try LampDocumentSaveFate.connection(inLibraryAt: libraryRoot)
        for id in plan.deckIDsToDelete {
            guard let file = localFiles[id] else { continue }
            var isGone = false
            if let writing = sweptWritings[id] {
                if try LampAbsentWritings.removing(writing, at: file.url, sharingFiles: true, in: database, {
                    isGone = try file.remove(from: store, fileManager: fileManager)
                }) != nil { isGone = false }
            } else {
                isGone = try file.remove(from: store, fileManager: fileManager)
            }
            guard isGone else {
                // A deletion this sweep added isn't one anybody made. Saved,
                // it would be published and take the deck from every other
                // device. One another device published stands: the deck is
                // kept here, and dated past it once its writing is back.
                if fromSweep { heard.deletedAt[id] = nil }
                continue
            }
            removed.append(id)
        }
        // Into the record as it is now, since a deck can have been deleted
        // here while the others were read.
        try updateDeletions(in: directory, fileManager: fileManager) { $0.merge(heard) }
        return removed.sorted()
    }

    /// A deck's file as it was when a deletion was weighed against it.
    private struct Weighed {
        let url: URL, identity: LampFileIdentity, data: Data

        /// False where another version was saved there since, which stays.
        func remove(from store: LampPresentationDeckStore, fileManager: FileManager) throws -> Bool {
            try store.remove(identity, saying: data, at: url, fileManager: fileManager)
        }
    }

    // A deck's deletion ledger persists even after the upload. Record
    // the date locally too, and use it in memory if the disk refuses it.
    static func keptModificationDate(
        of file: DeckFile, writingID: String?, keeps: LampSyncWritingFiles.Keeps,
        written: Int64?, deletedAt: Date?, fileManager: FileManager, log: LampSyncLog
    ) -> Date {
        guard let deletedAt, let writingID,
              let saved = LampSyncSavedAt.keptSavedAt(
                  deletion: keeps.deletion(of: writingID), written: written,
                  deletedAt: LampSyncSavedAt.milliseconds(deletedAt), saved: nil
              ) else { return file.modified }
        return raising(file, to: saved, fileManager: fileManager, log: log)
    }

    /// Dates a deck after a deletion it is to outlive, where it isn't
    /// already, and gives the date it has.
    static func dating(_ file: DeckFile, past deletion: Int64, fileManager: FileManager, log: LampSyncLog) -> Date {
        raising(file, to: deletion == .max ? deletion : deletion + 1, fileManager: fileManager, log: log)
    }

    private static func raising(_ file: DeckFile, to saved: Int64, fileManager: FileManager, log: LampSyncLog) -> Date {
        let raised = Date(timeIntervalSince1970: Double(saved) / 1_000)
        guard raised > file.modified else { return file.modified }
        do {
            try fileManager.setAttributes([.modificationDate: raised], ofItemAtPath: file.url.path)
        } catch {
            log(.warning, "Could not save the deck date. Sync will retry.", String(describing: error))
        }
        return raised
    }

    /// Removes the decks of writings that have been deleted.
    ///
    /// Deleting a writing used to leave its decks behind for ever: nothing on
    /// either delete path touched them, so they sat in Slide Studio pointing
    /// at nothing, and the phone showed them too.
    ///
    /// Read off the deletion ledger rather than told what a pass removed,
    /// which is what makes it work in the three cases a report cannot reach.
    /// A writing's row and its deletion record commit in one transaction and
    /// its decks cannot be in it, so a crash between the two would lose the
    /// list for good. A deck that arrives *after* its writing was deleted —
    /// from another Mac, or a later pull — was never in any such list to
    /// begin with. And a deletion made on the phone reaches this library as a
    /// ledger entry and nothing else, since the phone never publishes decks.
    /// Against the ledger all three are the same case, and running it twice
    /// changes nothing the first run did not.
    ///
    /// `afterRemovingDecks` runs once decks have gone, for whatever the
    /// client keeps beside them: the Mac prunes the pictures no deck names
    /// any more. Asked for every time, so no caller drops it by leaving it
    /// out.
    ///
    /// A writing still held is not deleted whatever the ledger says, and a
    /// ledger with no record of a writing deletes none of its decks — so a
    /// library that is empty, or half way through its first sync, removes
    /// nothing. The deed itself goes through `applyDeletions`, so a deck saved
    /// since its writing went is kept by the same rule that keeps one saved
    /// since it was deleted elsewhere.
    ///
    /// `setAside` are deletions made here that aren't the server's. They take
    /// the decks of a writing it names nothing of, and no other: a deck in the
    /// manifest is a writing's there, even before its row has come down.
    static func removeDecksOfDeletedWritings(
        sweep: LampSyncWritingFiles.Sweep, deletedWritings: LampPersonalDeletionLedger,
        setAside: LampPersonalDeletionLedger = .init(), in libraryRoot: URL, fileManager: FileManager, now: Date = Date(),
        keeps: LampSyncWritingFiles.Keeps, manifest: LampSyncLibraryManifest = .init(),
        log: LampSyncLog, afterRemovingDecks: () throws -> Void
    ) throws -> (removed: [String], times: [String: Int64]) {
        // Folded, because a writing's identifier is not spelled the same on
        // every platform and both the ledger and a deck's source are matched
        // exactly everywhere else.
        var deletedAt: [String: Int64] = [:]
        for (key, entry) in deletedWritings.entries(of: .devotional) {
            // A later save undoes a deletion even where its words haven't
            // reached this device, which then has no row to hold the decks.
            guard let when = entry.deletedAt, entry.isDeleted(itemModified: nil) else { continue }
            let folded = LampBookMediaFiles.fileSystemKey(key)
            deletedAt[folded] = max(deletedAt[folded] ?? Int64.min, when)
        }
        var unsent: [String: Int64] = [:]
        if !setAside.isEmpty {
            var made = deletedWritings
            made.merge(setAside)
            for (key, when) in LampSyncWritingFiles.unknown(
                LampWritingReviewStore.deletedWritingTimes(in: made), toAServerWith: manifest.members.lazy.map(\.path)
            ) {
                let folded = LampBookMediaFiles.fileSystemKey(key)
                if deletedAt[folded] == nil { unsent[folded] = max(unsent[folded] ?? .min, when) }
            }
        }
        guard !deletedAt.isEmpty || !unsent.isEmpty else { return ([], [:]) }
        var times: [String: Int64] = [:]

        var incoming = LampPresentationDeckDeletionLedger()
        let store = LampPresentationDeckStore(rootURL: libraryRoot)
        let decks = try deckFiles(in: decksDirectory(in: libraryRoot), fileManager: fileManager).compactMap { file in
            (try? Data(contentsOf: file.url)).flatMap { try? LampPresentationDeckStore.decode($0) }
                // An old copy made by hand can name a writing its deck has
                // since left, and a deletion by its ID would take the deck.
                .flatMap { store.isOwn(file.url, stating: $0.id) ? (file: file, deck: $0) : nil }
        }
        // Either of the format's names for a writing: a deck that came in
        // with an imported writing is named `writing`.
        func writing(of deck: LampPresentationDeck) -> String? { deck.writingID.map(LampBookMediaFiles.fileSystemKey) }
        if !unsent.isEmpty {
            // The server can hold a deck's file under another case.
            let live = Set(manifest.members.lazy.map { LampBookMediaFiles.fileSystemKey($0.path) })
            for (file, deck) in decks {
                guard let writing = writing(of: deck),
                      let path = try? LampSyncFolderLayout.deckPath(deckID: file.url.deletingPathExtension().lastPathComponent),
                      live.contains(LampBookMediaFiles.fileSystemKey(path)) else { continue }
                unsent[writing] = nil
            }
        }
        for (_, deck) in decks {
            guard let writing = writing(of: deck), sweep.sweeps(writing),
                  let when = deletedAt[writing] ?? unsent[writing] else { continue }
            // The writing's own time, not now: a deck edited since is newer
            // than its writing's deletion and survives, which is the rule
            // already in force for a deck deleted on another Mac. The ledger
            // counts in milliseconds and this one in seconds. But never
            // later than now: a writing's deletion is stamped after the copy
            // it removed, which can be dated ahead of this clock, and a deck
            // tombstone that far on would take a deck saved here afterwards,
            // even one restored with its writing.
            let deleted = Date(timeIntervalSince1970: Double(when) / 1000)
            incoming.record(deck.id, at: min(deleted, now))
            times[deck.id] = when
        }
        guard !incoming.isEmpty else { return ([], [:]) }

        // This plans the entire ledger again. A kept deck's raised date
        // may only have survived in memory during the first plan.
        let removed = try applyDeletions(
            incoming, in: libraryRoot, fileManager: fileManager, keeping: sweep,
            keeps: keeps, manifest: manifest, fromSweep: true, log: log
        )
        if !removed.isEmpty {
            try afterRemovingDecks()
        }
        let gone = Set(removed)
        return (removed, times.filter { gone.contains($0.key) })
    }

    // MARK: - Files


    public struct DeckFile {
        public let url: URL
        public let modified: Date
        /// Read before the date, so a file saved in between is another one.
        var identity: LampFileIdentity?
    }

    public static func decksDirectory(in libraryRoot: URL) -> URL {
        LampPresentationDeckStore(rootURL: libraryRoot).decksDirectoryURL
    }

    /// Regular `.lampdeck` files directly in `directory`, never followed links.
    public static func deckFiles(in directory: URL, fileManager: FileManager) throws -> [DeckFile] {
        guard isPlainDirectory(directory, fileManager: fileManager) else { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        return try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension.lowercased() == deckExtension }
        .compactMap { listed in
            var url = listed
            let identity = try? LampFileIdentity(regularFileAt: url)
            // The listing's own can be older than the identity.
            url.removeAllCachedResourceValues()
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return DeckFile(url: url, modified: values.contentModificationDate ?? .distantPast, identity: identity)
        }
    }

    public static func isPlainDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
              (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true
        else { return false }
        return true
    }

    // MARK: - Deletions

    public static func loadDeletions(
        in directory: URL,
        fileManager: FileManager
    ) throws -> LampPresentationDeckDeletionLedger {
        try loadDeletions(in: directory, named: deletionsFilename, fileManager: fileManager)
    }

    private static func loadDeletions(
        in directory: URL, named name: String, fileManager: FileManager
    ) throws -> LampPresentationDeckDeletionLedger {
        let url = directory.appendingPathComponent(name)
        // A deletion that fails takes its record back, and holds the lock
        // until it has. Read before that, it could reach a server.
        return LampPresentationDeckDeletionRecord.withLock {
            guard fileManager.fileExists(atPath: url.path),
                  (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
                  let data = try? Data(contentsOf: url)
            else { return LampPresentationDeckDeletionLedger() }
            return LampPresentationDeckDeletionLedger.decoded(from: data)
        }
    }

    /// Every change to a record: read, changed and written together, never
    /// from a copy read earlier. Another deletion recorded in between would
    /// be lost, and its deck come back.
    ///
    /// Written only if the change moved it. Rewriting an unchanged ledger on
    /// every pass is a write for nothing, and it dates a file that other
    /// things read: it is how this library came to look as though it had
    /// work to publish each time it published (`LampSyncLocalWork`).
    private static func updateDeletions(
        in directory: URL, named name: String = deletionsFilename, fileManager: FileManager,
        reading read: (() throws -> LampPresentationDeckDeletionLedger)? = nil,
        _ change: (inout LampPresentationDeckDeletionLedger) -> Void
    ) throws {
        try LampPresentationDeckDeletionRecord.withLock {
            let before = try read?() ?? loadDeletions(in: directory, named: name, fileManager: fileManager)
            var deletions = before
            change(&deletions)
            guard deletions != before else { return }
            try saveDeletions(deletions, in: directory, named: name, fileManager: fileManager)
        }
    }

    public static func saveDeletions(
        _ deletions: LampPresentationDeckDeletionLedger,
        in directory: URL,
        fileManager: FileManager
    ) throws {
        try saveDeletions(deletions, in: directory, named: deletionsFilename, fileManager: fileManager)
    }

    private static func saveDeletions(
        _ deletions: LampPresentationDeckDeletionLedger,
        in directory: URL, named name: String, fileManager: FileManager
    ) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try deletions.encoded().write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}

public extension LampPresentationDeckSync {
    static func exportDecks(
        from libraryRoot: URL,
        to backupRoot: URL,
        fileManager: FileManager = .default
    ) throws {
        let source = decksDirectory(in: libraryRoot)
        let destination = portableDirectory(in: backupRoot)
        for deck in try deckFiles(in: source, fileManager: fileManager) {
            // A deck this Mac can't read stays where it is rather than spreading.
            guard (try? LampPresentationDeckStore.decode(Data(contentsOf: deck.url))) != nil
            else { continue }
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
            let copy = destination.appendingPathComponent(deck.url.lastPathComponent)
            if fileManager.fileExists(atPath: copy.path) { try fileManager.removeItem(at: copy) }
            try fileManager.copyItem(at: deck.url, to: copy)
            try fileManager.setAttributes([.modificationDate: deck.modified], ofItemAtPath: copy.path)
        }
        let deletions = try loadDeletions(in: source, fileManager: fileManager)
        if !deletions.isEmpty {
            try saveDeletions(deletions, in: destination, fileManager: fileManager)
        }
        try copyAssets(
            from: assetsDirectory(in: libraryRoot),
            to: portableAssetsDirectory(in: backupRoot),
            fileManager: fileManager
        )
    }

    /// Takes a backup's decks into the library, and answers what it left
    /// out: each deck whose file here holds another one, which stays.
    @discardableResult
    static func importDecks(
        from backupRoot: URL,
        into libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws -> [LampPresentationDeckStoreError] {
        let source = portableDirectory(in: backupRoot)
        let destination = decksDirectory(in: libraryRoot)
        guard isPlainDirectory(source, fileManager: fileManager) else { return [] }
        if fileManager.fileExists(atPath: destination.path) {
            guard isPlainDirectory(destination, fileManager: fileManager) else { return [] }
        }
        let store = LampPresentationDeckStore(rootURL: libraryRoot)

        let theirs = try loadDeletions(in: source, fileManager: fileManager)

        // Only decks in their own files: a copy made or renamed by hand is
        // the person's, and neither holds off a newer deck nor goes with one.
        var local: [String: (file: Weighed?, revision: LampPresentationDeckRevision)] = [:]
        var deletions = LampPresentationDeckDeletionLedger()
        func lookAtWhatIsHere() throws {
            deletions = try loadDeletions(in: destination, fileManager: fileManager)
            deletions.merge(theirs)
            local = [:]
            for file in try deckFiles(in: destination, fileManager: fileManager) {
                guard let data = try? Data(contentsOf: file.url),
                      let deck = try? LampPresentationDeckStore.decode(data), store.isOwn(file.url, stating: deck.id)
                else { continue }
                local[deck.id] = (
                    file.identity.map { Weighed(url: file.url, identity: $0, data: data) },
                    .init(deck: deck, data: data, modifiedAt: file.modified)
                )
            }
        }
        try lookAtWhatIsHere()

        // Read by the ID inside. A backup's filename is no more than where
        // the deck was when it was made.
        var incoming: [LampPresentationDeckRevision] = []
        for file in try deckFiles(in: source, fileManager: fileManager) {
            guard let data = try? Data(contentsOf: file.url),
                  let deck = try? LampPresentationDeckStore.decode(data)
            else { continue }
            incoming.append(.init(deck: deck, data: data, modifiedAt: file.modified))
        }

        let plan = LampPresentationDeckPortablePull.plan(
            incoming: incoming,
            deletions: deletions,
            local: local.values.map(\.revision)
        )
        let files = local.mapValues(\.file)

        var leftOut: [LampPresentationDeckStoreError] = []
        for revision in plan.decksToSave {
            do {
                try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                var weighed = files[revision.id] ?? nil
                // Saved or deleted here since it was weighed, it is weighed
                // again. What is still being saved after that is the newest.
                for _ in 0..<5 {
                    if try store.put(
                        revision.data, of: revision.deck, dated: revision.modifiedAt,
                        over: weighed.map { ($0.url, $0.identity) }, fileManager: fileManager
                    ) { break }
                    try lookAtWhatIsHere()
                    let held = local[revision.id]
                    guard LampPresentationDeckPortablePull.plan(
                        incoming: [revision], deletions: deletions, local: held.map { [$0.revision] } ?? []
                    ).decksToSave.isEmpty == false else { break }
                    weighed = held?.file
                }
            } catch let refusal as LampPresentationDeckStoreError {
                leftOut.append(refusal)
            }
        }

        // Deleted elsewhere since this copy was last saved.
        for id in plan.deckIDsToDelete {
            do {
                _ = try files[id]??.remove(from: store, fileManager: fileManager)
            } catch let refusal as LampPresentationDeckStoreError {
                leftOut.append(refusal)
            }
        }

        // As the record is now: a deck can have been deleted here since.
        try updateDeletions(in: destination, fileManager: fileManager) { $0.merge(theirs) }

        // Images have no deletion ledger of their own, so they union-merge and
        // are then kept only for as long as some deck still names them. A
        // deletion ledger for assets would race the deck that still needs the
        // file; reachability cannot.
        try copyAssets(
            from: portableAssetsDirectory(in: backupRoot),
            to: assetsDirectory(in: libraryRoot),
            fileManager: fileManager
        )
        return leftOut
    }

    // MARK: - Files

    private static func assetsDirectory(in libraryRoot: URL) -> URL {
        LampPresentationDeckStore(rootURL: libraryRoot).assetsDirectoryURL
    }

    private static func portableAssetsDirectory(in backupRoot: URL) -> URL {
        portableDirectory(in: backupRoot)
            .appendingPathComponent(
                LampPresentationDeckStore.assetsDirectoryName,
                isDirectory: true
            )
    }

    /// Newest-wins per file, the way workspace documents merge. Nothing here
    /// deletes: an image only leaves when no deck references it.
    private static func copyAssets(
        from source: URL,
        to destination: URL,
        fileManager: FileManager
    ) throws {
        guard isPlainDirectory(source, fileManager: fileManager) else { return }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey,
        ]
        for url in try fileManager.contentsOfDirectory(
            at: source, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) {
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            // Newest wins, to the millisecond as the merge counts, so a copy
            // already held that is newer would be kept anyway: don't read
            // either. One as new and the same size is taken to be the same
            // file, as the phone takes it: the bytes would only decide a tie
            // between two different files of one name, written in the same
            // millisecond at the same size, and Slide Studio names every
            // file it writes afresh. A deck's videos run to many megabytes,
            // and this runs on every sync.
            if let held = try? destination.appendingPathComponent(url.lastPathComponent)
                .resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
               held.isRegularFile == true,
               let heldDate = held.contentModificationDate,
               let incomingDate = values.contentModificationDate {
                let heldTick = (heldDate.timeIntervalSince1970 * 1_000).rounded(.down)
                let incomingTick = (incomingDate.timeIntervalSince1970 * 1_000).rounded(.down)
                if heldTick > incomingTick || (heldTick == incomingTick && held.fileSize == values.fileSize) {
                    continue
                }
            }
            let incoming = LampPresentationAssetRevision(
                name: url.lastPathComponent, data: try Data(contentsOf: url),
                modifiedAt: values.contentModificationDate ?? .distantPast
            )
            try LampPresentationAssetFiles.merge([incoming], into: destination, fileManager: fileManager)
        }
    }

    private static func portableDirectory(in backupRoot: URL) -> URL {
        backupRoot
            .appendingPathComponent(LampPortableBackupLayout.workspacesDirectory, isDirectory: true)
            .appendingPathComponent(portableDirectoryName, isDirectory: true)
    }
}
