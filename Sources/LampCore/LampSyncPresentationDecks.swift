import Foundation
import LampModuleKit

/// The record of decks deleted in a library, and its carrying out: what
/// sync needs of the decks a library holds.
///
/// Sync merges decks as a union, so without this the next pass would bring
/// a deleted deck back from a copy that predates its deletion. A deck saved
/// after it was deleted elsewhere is kept, as the newer change. The merge
/// decision is `LampPresentationDeckPortablePull`'s; this reads and writes
/// the library's ledger and its deck files. Moving decks between libraries
/// and backups is each app's.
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
        let directory = decksDirectory(in: libraryRoot)
        var deletions = try loadDeletions(in: directory, fileManager: fileManager)
        deletions.record(deckID, at: date)
        try saveDeletions(deletions, in: directory, fileManager: fileManager)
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
    /// planner only ever sees decks it could read.
    @discardableResult
    public static func applyDeletions(
        _ incoming: LampPresentationDeckDeletionLedger,
        in libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws -> [String] {
        let directory = decksDirectory(in: libraryRoot)
        let before = try loadDeletions(in: directory, fileManager: fileManager)
        var deletions = before
        deletions.merge(incoming)

        var localFiles: [String: URL] = [:]
        var local: [LampPresentationDeckRevision] = []
        for file in try deckFiles(in: directory, fileManager: fileManager) {
            guard let data = try? Data(contentsOf: file.url),
                  let deck = try? LampPresentationDeckStore.decode(data)
            else { continue }
            localFiles[deck.id] = file.url
            local.append(.init(deck: deck, data: data, modifiedAt: file.modified))
        }

        let plan = LampPresentationDeckPortablePull.plan(
            incoming: [], deletions: deletions, local: local
        )
        var removed: [String] = []
        for id in plan.deckIDsToDelete {
            guard let url = localFiles[id] else { continue }
            try fileManager.removeItem(at: url)
            removed.append(id)
        }
        // Only when the join moved it. Rewriting an unchanged ledger on
        // every pass is a write for nothing, and it dates a file that other
        // things read: it is how this library came to look as though it had
        // work to publish each time it published (`LampSyncLocalWork`).
        if deletions != before {
            try saveDeletions(deletions, in: directory, fileManager: fileManager)
        }
        return removed.sorted()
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
    @discardableResult
    public static func removeDecksOfDeletedWritings(
        heldWritingIDs: Set<String>,
        deletedWritings: LampPersonalDeletionLedger,
        in libraryRoot: URL,
        fileManager: FileManager = .default,
        now: Date = Date(),
        afterRemovingDecks: () throws -> Void
    ) throws -> [String] {
        // Folded, because a writing's identifier is not spelled the same on
        // every platform and both the ledger and a deck's source are matched
        // exactly everywhere else.
        var deletedAt: [String: Int64] = [:]
        for (key, entry) in deletedWritings.entries(of: .devotional) {
            guard let when = entry.deletedAt else { continue }
            let folded = key.lowercased()
            deletedAt[folded] = max(deletedAt[folded] ?? Int64.min, when)
        }
        guard !deletedAt.isEmpty else { return [] }
        let held = Set(heldWritingIDs.map { $0.lowercased() })

        var incoming = LampPresentationDeckDeletionLedger()
        for file in try deckFiles(in: decksDirectory(in: libraryRoot), fileManager: fileManager) {
            guard let data = try? Data(contentsOf: file.url),
                  let deck = try? LampPresentationDeckStore.decode(data),
                  // Either of the format's names for a writing: a deck that
                  // came in with an imported writing is named `writing`.
                  let writing = deck.writingID?.lowercased(),
                  !held.contains(writing),
                  let when = deletedAt[writing]
            else { continue }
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
        }
        guard !incoming.isEmpty else { return [] }

        let removed = try applyDeletions(incoming, in: libraryRoot, fileManager: fileManager)
        if !removed.isEmpty {
            try afterRemovingDecks()
        }
        return removed
    }

    // MARK: - Files


    public struct DeckFile {
        public let url: URL
        public let modified: Date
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
        .compactMap { url in
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return DeckFile(url: url, modified: values.contentModificationDate ?? .distantPast)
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
        let url = directory.appendingPathComponent(deletionsFilename)
        guard fileManager.fileExists(atPath: url.path),
              (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
              let data = try? Data(contentsOf: url)
        else { return LampPresentationDeckDeletionLedger() }
        return LampPresentationDeckDeletionLedger.decoded(from: data)
    }

    public static func saveDeletions(
        _ deletions: LampPresentationDeckDeletionLedger,
        in directory: URL,
        fileManager: FileManager
    ) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try deletions.encoded()
            .write(to: directory.appendingPathComponent(deletionsFilename), options: .atomic)
    }
}
