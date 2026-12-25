import Foundation
import GRDB
import LampModuleKit

/// What is kept beside the deletion ledger to say which servers each of its
/// deletions belongs to (`LampSyncServersMet`).
///
/// The ledger, which every device publishes, says only when an item went. Most
/// of its deletions need nothing more: one with no mark is this device's own,
/// made since the last number was given, and belongs to every server listed. A
/// mark says otherwise. Either it has the highest number given when the copy
/// went, written when the next is given, or it says the deletion was heard
/// from the server the ledger is turned to, and is that server's alone.
///
/// A mark names the time of the deletion it was put on, and counts only while
/// the ledger has the same. An item can come back and be deleted again, by a
/// build that knows nothing of marks, and that deletion is a new one.
///
/// `sync_deletions_set_aside` holds the deletions that aren't in force at the
/// server the ledger is turned to, and `LampSyncLedgerTurn` moves them out of
/// the ledger and back. This device's own have server 0, and a number, or none
/// where none has been given since. One heard has the number of the server it
/// was heard from.
///
/// This device's alone. No export, backup or bundle holds either.
enum LampSyncDeletionMarks {
    static let schema = """
        CREATE TABLE IF NOT EXISTS sync_deletion_marks (
            kind TEXT NOT NULL,
            item_key TEXT NOT NULL,
            deleted_at INTEGER NOT NULL,
            last_met INTEGER,
            PRIMARY KEY (kind, item_key)
        );
        CREATE TABLE IF NOT EXISTS sync_deletions_set_aside (
            kind TEXT NOT NULL,
            item_key TEXT NOT NULL,
            server INTEGER NOT NULL DEFAULT 0,
            present_since INTEGER,
            deleted_at INTEGER NOT NULL,
            last_met INTEGER,
            PRIMARY KEY (kind, item_key, server)
        );
        """

    /// Where a deletion in the ledger came from.
    enum Origin: Equatable {
        /// This device, with the highest number given when its copy went, or
        /// nil where none has been given since
        /// (`LampSyncServersMet.belongs(lastMet:to:)`).
        case own(lastMet: Int64?)
        /// The server the ledger is turned to. Kept as a mark with no number.
        case heard
    }

    /// Nil where the ledger has no deletion of the item.
    static func origin(_ db: Database, _ kind: LampPersonalItemKind, _ key: String) throws -> Origin? {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT m.kind IS NOT NULL AS marked, m.last_met FROM personal_sync_ledger l
            LEFT JOIN sync_deletion_marks m
                ON m.kind = l.kind AND m.item_key = l.item_key AND m.deleted_at = l.deleted_at
            WHERE l.kind = ? AND l.item_key = ? AND l.deleted_at IS NOT NULL
            """, arguments: [kind.rawValue, key]) else { return nil }
        guard row["marked"] else { return .own(lastMet: nil) }
        let lastMet: Int64? = row["last_met"]
        return lastMet.map { .own(lastMet: $0) } ?? .heard
    }

    /// Call where a server or a collection is about to be given a number, in
    /// the same transaction. Every deletion of this device's own without a
    /// number gets the highest given so far, so the new one can't own it.
    ///
    /// Not where the list starts: the servers an earlier library synced with
    /// are taken to have had every deletion it made. Nor for a deletion in the
    /// ledger of an item that came from the server at `place`, which is the one
    /// about to be given a number: it can come as the pass that meets it ends.
    /// One set aside was of something else, whatever has come from there since.
    /// (`Verification/SyncMerge.lean`: `markWhenNumbered`.)
    static func markBeforeANumber(_ db: Database, at place: LampSyncServersMet.Place? = nil) throws {
        let highest = try highestNumber(db)
        let contact = try place.flatMap { try LampSyncTakenIn.open(db, at: $0) }
        try db.execute(sql: """
            INSERT INTO sync_deletion_marks (kind, item_key, deleted_at, last_met)
            SELECT l.kind, l.item_key, l.deleted_at, ? FROM personal_sync_ledger l
                WHERE l.deleted_at IS NOT NULL AND NOT EXISTS (
                    SELECT 1 FROM sync_taken_in t
                    WHERE t.contact = ? AND t.kind = l.kind AND t.item_key = l.item_key AND NOT t.kept
                )
            ON CONFLICT(kind, item_key) DO UPDATE SET
                deleted_at = excluded.deleted_at, last_met = excluded.last_met
                WHERE sync_deletion_marks.deleted_at <> excluded.deleted_at
            """, arguments: [highest, contact])
        try db.execute(sql: "UPDATE sync_deletions_set_aside SET last_met = ? WHERE last_met IS NULL AND server = 0",
                       arguments: [highest])
    }

    static func highestNumber(_ db: Database) throws -> Int64 {
        try Int64.fetchOne(db, sql: "SELECT COALESCE(MAX(number), 0) FROM sync_servers_met") ?? 0
    }

    /// Takes a client's word for the number a deletion it brought was made
    /// after, in place of any said before. One the ledger already had a later
    /// deletion for isn't the one that stands, and is left alone. The highest
    /// number given needs no mark.
    static func set(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String, deletedAt: Int64, lastMet: Int64
    ) throws {
        guard try LampPersonalLedgerStore.entry(db, kind, key)?.deletedAt == deletedAt else { return }
        try mark(db, kind, key, deletedAt: deletedAt, lastMet: lastMet < highestNumber(db) ? lastMet : nil)
    }

    /// Leaves the item's deletion as this device's own, with its number, or
    /// with none given since.
    static func mark(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String, deletedAt: Int64?, lastMet: Int64?
    ) throws {
        guard let deletedAt, let lastMet else {
            return try db.execute(sql: "DELETE FROM sync_deletion_marks WHERE kind = ? AND item_key = ?",
                                  arguments: [kind.rawValue, key])
        }
        try db.execute(sql: """
            INSERT OR REPLACE INTO sync_deletion_marks (kind, item_key, deleted_at, last_met) VALUES (?, ?, ?, ?)
            """, arguments: [kind.rawValue, key, deletedAt, lastMet])
    }

    static func markHeard(_ db: Database, _ kind: LampPersonalItemKind, _ key: String, deletedAt: Int64) throws {
        try db.execute(sql: """
            INSERT OR REPLACE INTO sync_deletion_marks (kind, item_key, deleted_at, last_met) VALUES (?, ?, ?, NULL)
            """, arguments: [kind.rawValue, key, deletedAt])
    }

    /// Call as a deletion takes a copy held here, or a person makes one, in
    /// the same transaction. One that was only heard is this device's own from
    /// then on, and belongs to every server that had the copy.
    ///
    /// Not where a fold brings a mark under a deletion of the other set's:
    /// that was never of this copy.
    static func tookACopy(_ db: Database, _ kind: LampPersonalItemKind, _ key: String) throws {
        try db.execute(sql: "DELETE FROM sync_deletion_marks WHERE kind = ? AND item_key = ? AND last_met IS NULL",
                       arguments: [kind.rawValue, key])
    }

    /// Of two numbers for one item, the one more servers are owed.
    static func wider(_ one: Int64?, _ other: Int64?) -> Int64? {
        guard let one, let other else { return nil }
        return max(one, other)
    }

    /// Beside one already there, the later time stands, for every server
    /// either belongs to.
    static func setAside(_ db: Database, _ item: LampSyncLedgerTurn.Item) throws {
        try db.execute(sql: """
            INSERT INTO sync_deletions_set_aside (kind, item_key, server, present_since, deleted_at, last_met)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(kind, item_key, server) DO UPDATE SET
                present_since = MAX(COALESCE(present_since, excluded.present_since),
                                    COALESCE(excluded.present_since, present_since)),
                deleted_at = MAX(deleted_at, excluded.deleted_at),
                last_met = CASE WHEN last_met IS NULL OR excluded.last_met IS NULL THEN NULL
                                ELSE MAX(last_met, excluded.last_met) END
            """, arguments: [
                item.kind.rawValue, item.key, item.server, item.presentSince, item.deletedAt, item.lastMet,
            ])
    }

    /// This device's own that are set aside, or the one of an item.
    ///
    /// Such an item was still deleted here. Its files go, and a backup or a
    /// file opened by hand doesn't bring it back.
    static func ownAside(
        _ db: Database, _ kind: LampPersonalItemKind? = nil, _ key: String? = nil
    ) throws -> LampPersonalDeletionLedger {
        var ledger = LampPersonalDeletionLedger()
        for row in try Row.fetchAll(db, sql: """
            SELECT * FROM sync_deletions_set_aside
            WHERE server = 0 AND kind = COALESCE(?, kind) AND item_key = COALESCE(?, item_key)
            """, arguments: [kind?.rawValue, key]) {
            guard let item = LampSyncLedgerTurn.Item(row) else { continue }
            ledger.set(item.entry, kind: item.kind, key: item.key)
        }
        return ledger
    }

    static func dropAside(_ db: Database, _ item: LampSyncLedgerTurn.Item) throws {
        try db.execute(sql: "DELETE FROM sync_deletions_set_aside WHERE kind = ? AND item_key = ? AND server = ?",
                       arguments: [item.kind.rawValue, item.key, item.server])
    }

    /// Takes a mark along with the deletion it is on, once the ledger row has
    /// joined the one under its set's real name. The mark there stays if it
    /// counts. One whose deletion didn't move goes.
    static func move(_ db: Database, _ kind: LampPersonalItemKind, from old: String, to new: String) throws {
        try db.execute(sql: """
            INSERT INTO sync_deletion_marks (kind, item_key, deleted_at, last_met)
            SELECT m.kind, l.item_key, m.deleted_at, m.last_met FROM sync_deletion_marks m
            JOIN personal_sync_ledger l ON l.kind = m.kind AND l.item_key = ? AND l.deleted_at = m.deleted_at
            WHERE m.kind = ? AND m.item_key = ?
            ON CONFLICT(kind, item_key) DO UPDATE SET
                deleted_at = excluded.deleted_at, last_met = excluded.last_met
                WHERE sync_deletion_marks.deleted_at <> excluded.deleted_at
            """, arguments: [new, kind.rawValue, old])
        try db.execute(sql: "DELETE FROM sync_deletion_marks WHERE kind = ? AND item_key = ?",
                       arguments: [kind.rawValue, old])
    }

    /// Moves what is set aside of one set to another's name, as a fold of the
    /// two moves the ledger. The set's own deletion, and those it made, belong
    /// to its earlier incarnation and go.
    static func moveAside(
        _ db: Database, folding source: String, renaming: (LampPersonalItemKind, String) -> String
    ) throws {
        let rows = try Row.fetchAll(db, sql: """
            SELECT * FROM sync_deletions_set_aside WHERE kind IN ('highlightSet', 'highlight', 'highlightTheme')
            """).compactMap(LampSyncLedgerTurn.Item.init)
        let folded = rows.filter { !LampExactID.same(renaming($0.kind, $0.key), $0.key) }
        let ownSets = folded.filter { $0.kind == .highlightSet && LampExactID.same($0.key, source) }
        for item in folded {
            try dropAside(db, item)
            let setDeletion = ownSets.first { $0.server == item.server }?.deletedAt ?? .min
            guard item.kind != .highlightSet, item.deletedAt > setDeletion else { continue }
            try setAside(db, item.renamed(renaming(item.kind, item.key)))
        }
    }

    /// With the kind's ledger, in the transaction that erases it.
    static func erase(_ db: Database, _ kind: LampPersonalItemKind) throws {
        try db.execute(sql: "DELETE FROM sync_deletion_marks WHERE kind = ?", arguments: [kind.rawValue])
        try db.execute(sql: "DELETE FROM sync_deletions_set_aside WHERE kind = ?", arguments: [kind.rawValue])
    }

    // MARK: - The collection an item was in

    /// The path a server keeps the item's collection at, or nil where nothing
    /// says which it was in.
    ///
    /// A note's key begins with its module, and a highlight's and a theme's
    /// with their set. A writing's key is its ID alone, so its module is the
    /// one noted as its row went (`LampAbsentWritings.module(of:)`).
    /// `setPaths` are this server's: each names its own file for a set.
    static func collection(
        of kind: LampPersonalItemKind, _ key: String, writingModule: String?, setPaths: [LampExactID: String]
    ) -> String? {
        switch kind {
        case .note:
            guard let end = key.lastIndex(of: ":") else { return nil }
            let module = String(key[..<end])
            return try? LampSyncFolderLayout.modulePath(
                kind: .notes, moduleID: LampExactID.same(module, LampPersonalModule.notes.id)
                    ? LampSyncLocalDeletion.notesCollectionID : module
            )
        case .devotional:
            guard let writingModule else { return nil }
            return try? LampSyncFolderLayout.modulePath(
                kind: .devotionals, moduleID: LampExactID.same(writingModule, LampPersonalModule.writing.id)
                    ? LampSyncLocalDeletion.writingCollectionID : writingModule
            )
        case .highlightSet:
            return setPaths[LampExactID(key)]
        case .highlight, .highlightTheme:
            return setPaths[LampExactID(String(key.prefix { $0 != "\u{1F}" }))]
        }
    }
}

extension LampSyncServersMet.Server {
    /// The number to judge a deletion by, or nil while it can't be this
    /// server's.
    ///
    /// Where the collection isn't known, it could be any of its kind. None is
    /// apart: the latest of their numbers, which the fewest deletions belong
    /// to. One is: nil. An item coming back once is better than a deletion
    /// going where it doesn't belong.
    /// (`Verification/SyncMerge.lean`: `unknownCollectionNumber`.)
    func number(ofDeletion kind: LampPersonalItemKind, inCollection path: String?) -> Int64? {
        if let path { return number(ofCollection: path) }
        let content: LampSyncContentKind = switch kind {
        case .note: .notes
        case .devotional: .devotionals
        case .highlightSet, .highlight, .highlightTheme: .highlights
        }
        var latest = number
        for collection in collections where LampSyncFolderLayout.kind(of: collection.path) == .module(content) {
            guard let number = collection.number else { return nil }
            latest = max(latest, number)
        }
        return latest
    }
}
