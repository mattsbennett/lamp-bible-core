import Foundation
import GRDB
import LampModuleKit

/// The deletion ledger as a table, `personal_sync_ledger`: reading an item's
/// entry, recording a save or a deletion of it, and the whole of a save of an
/// item a device holds, inside the caller's transaction. Public because the
/// phone keeps the same table, and its writings in a table of the same shape,
/// in its own database, and saves into them the same way.
public enum LampPersonalLedgerStore {
    /// The item's entry, if the ledger has one.
    public static func entry(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String
    ) throws -> LampPersonalDeletionLedger.Entry? {
        try Row.fetchOne(db, sql: """
            SELECT present_since, deleted_at FROM personal_sync_ledger
            WHERE kind = ? AND item_key = ?
            """, arguments: [kind.rawValue, key])
            .map { LampPersonalDeletionLedger.Entry(presentSince: $0["present_since"], deletedAt: $0["deleted_at"]) }
    }

    /// Every deletion, by its exact key: two spellings of one set's ID are two
    /// sets here, and only one of them was deleted.
    static func deletions(_ db: Database) throws -> [LampPersonalItemKind: [LampExactID: LampPersonalDeletionLedger.Entry]] {
        var deletions: [LampPersonalItemKind: [LampExactID: LampPersonalDeletionLedger.Entry]] = [:]
        let rows = try Row.fetchCursor(db, sql: "SELECT * FROM personal_sync_ledger WHERE deleted_at IS NOT NULL")
        while let row = try rows.next() {
            guard let kind = LampPersonalItemKind(rawValue: row["kind"]) else { continue }
            deletions[kind, default: [:]][LampExactID(row["item_key"])] =
                .init(presentSince: row["present_since"], deletedAt: row["deleted_at"])
        }
        return deletions
    }

    /// Puts the entry in place of any there is. For a caller that has joined
    /// them itself.
    static func write(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String, _ entry: LampPersonalDeletionLedger.Entry
    ) throws {
        try db.execute(sql: """
            INSERT INTO personal_sync_ledger (kind, item_key, present_since, deleted_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(kind, item_key) DO UPDATE SET
                present_since = excluded.present_since, deleted_at = excluded.deleted_at
            """, arguments: [kind.rawValue, key, entry.presentSince, entry.deletedAt])
    }

    /// Records a save of the item at `time`, keeping the later of it and any
    /// save already recorded, and never at or before the deletion it undoes:
    /// a device whose clock is behind the one that recorded the deletion
    /// would otherwise write the item again and see it taken away at the next
    /// pass, everywhere. `stampSet` in the model.
    public static func recordSave(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String, at time: Int64
    ) throws {
        try db.execute(sql: """
            INSERT INTO personal_sync_ledger (kind, item_key, present_since) VALUES (?, ?, ?)
            ON CONFLICT(kind, item_key) DO UPDATE SET
                present_since = MAX(
                    COALESCE(present_since, 0), excluded.present_since,
                    COALESCE(deleted_at, 0) + 1
                )
            """, arguments: [kind.rawValue, key, time])
    }

    /// Takes in a person's save of a document beside a writing held here,
    /// keeping the later of it and any save already recorded. Unlike
    /// `recordSave` it is never moved past a deletion: a save that only says
    /// the writing was still wanted must not undo one made after it.
    ///
    /// A row with no record of its own save is taken to be present until the
    /// second it is stored as has passed (`Entry.isDeleted`). An earlier time
    /// recorded in its place would be read as exact, and could delete a
    /// writing that was kept. So that second's end is recorded instead.
    /// `joinDocumentSave` in the model.
    static func joinDocumentSave(_ db: Database, beside writingID: String, at time: Int64) throws {
        try db.execute(sql: documentSaveJoin(id: "?1", savedAt: "?2"), arguments: [writingID, time])
    }

    /// One statement for a save made beside the row and, in a trigger, for one
    /// that waited for it.
    static func documentSaveJoin(id: String, savedAt: String) -> String {
        """
        INSERT INTO personal_sync_ledger (kind, item_key, present_since)
        SELECT 'devotional', w.id, MAX(\(savedAt), CASE
            WHEN l.present_since >= w.last_modified * 1000 THEN l.present_since
            ELSE (w.last_modified + 1) * 1000 END)
        FROM personal_devotionals w
        LEFT JOIN personal_sync_ledger l ON l.kind = 'devotional' AND l.item_key = w.id
        WHERE w.id = \(id) AND \(savedAt) IS NOT NULL
        ON CONFLICT(kind, item_key) DO UPDATE SET present_since = excluded.present_since
        """
    }

    /// What a save of an item already on this device holds of it.
    public enum Held: Equatable, Sendable {
        /// The copy stored at this second, or, given nil, whatever copy is
        /// stored. Refused as `.newer` when the copy stored was saved in a
        /// later second, and as `.notStored` when none is: the item was
        /// deleted, here or by sync, while it was held, and saving it would
        /// bring it back on every device.
        case copy(savedAt: Int?)
        /// The copy stored at this second, or none: an item deleted on
        /// another device while it was held is saved back.
        case copyOrNone(savedAt: Int)
        /// Nothing: saved over whatever is stored.
        case nothing
    }

    /// How a held save came out.
    public enum HeldSave: Equatable, Sendable {
        /// Written, stamped `stamp` (milliseconds): stored as its second,
        /// and recorded present at it.
        case saved(stamp: Int64)
        /// A copy saved in a later second is stored; nothing was written.
        case newer
        /// No copy is stored, and `held` needed one; nothing was written.
        case notStored
    }

    /// A save of item `key` made on this device, checked against what is
    /// held, stamped, written and recorded, all in the caller's transaction.
    ///
    /// `storedSecondStatement` reads the item's stored second, taking its key
    /// as the one argument: a statement of the caller's own, for its own table
    /// and index. `write` writes the item with the stamp it is given, stored
    /// as that stamp's second. The stamp is after the stored copy and any
    /// deletion of the item (`saveStamp`); the save is refused, writing and
    /// recording nothing, by the same order sync merges by (`decide`).
    ///
    /// `datedAfter` is another copy's second the save must also come after:
    /// the other side of a conflict the person is choosing between, so no
    /// device raises the same disagreement again. A copy dated so late that
    /// no stamp comes after it is refused by throwing, as nothing could
    /// settle it.
    public static func saveHeld(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String,
        storedSecondStatement: String, held: Held, datedAfter: Int? = nil, now: Int64,
        write: (_ stamp: Int64) throws -> Void
    ) throws -> HeldSave {
        let row = try Row.fetchOne(db, sql: storedSecondStatement, arguments: [key])
        let storedSecond: Int? = row?[0]
        switch held {
        case .copy(let savedAt):
            guard row != nil else { return .notStored }
            if let savedAt, let storedSecond, storedSecond > savedAt { return .newer }
        case .copyOrNone(let savedAt):
            if let storedSecond, storedSecond > savedAt { return .newer }
        case .nothing:
            break
        }
        // As one copy: the stamp's floor is the later of the two seconds.
        let after: Int? = switch (storedSecond, datedAfter) {
        case let (stored?, other?): max(stored, other)
        case let (stored, other): stored ?? other
        }
        let stamp = LampPersonalSaveStamp.save(
            now: now, storedSecond: after, deletedAt: try entry(db, kind, key)?.deletedAt
        )
        if let datedAfter, stamp / 1_000 <= Int64(datedAfter) {
            throw LampLibraryError.invalidPersonalContent(
                "One copy has a change time Lamp can\u{2019}t date a choice after, so nothing was changed."
            )
        }
        // Before the row, which a trigger reads this beside: a document's save
        // that waited for the row is joined to the time the row was saved at
        // (`LampAbsentWritings.schema`). A write that throws ends the caller's
        // transaction, and this with it.
        try recordSave(db, kind, key, at: stamp)
        try write(stamp)
        return .saved(stamp: stamp)
    }

    /// A deletion of item `key` made on this device, recorded after the save
    /// it removes (`deletionStamp`). Called before the item's row is deleted,
    /// in the same transaction: its stored second is read through
    /// `storedSecondStatement`, as for `saveHeld`.
    public static func recordDeletion(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String,
        storedSecondStatement: String, now: Int64
    ) throws {
        let storedSecond: Int? = try Row.fetchOne(db, sql: storedSecondStatement, arguments: [key])?[0]
        let stamp = LampPersonalSaveStamp.deletion(
            now: now, presentSince: try entry(db, kind, key)?.presentSince, storedSecond: storedSecond
        )
        try recordDeletion(db, kind, key, at: stamp)
    }

    /// Records a deletion of the item at `time`, keeping the later of it and
    /// any deletion already recorded, and never at or before the save it
    /// undoes, for the same reason. `stampCleared` in the model.
    public static func recordDeletion(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String, at time: Int64
    ) throws {
        try db.execute(sql: """
            INSERT INTO personal_sync_ledger (kind, item_key, deleted_at) VALUES (?, ?, ?)
            ON CONFLICT(kind, item_key) DO UPDATE SET
                deleted_at = MAX(
                    COALESCE(deleted_at, 0), excluded.deleted_at,
                    COALESCE(present_since, 0) + 1
                )
            """, arguments: [kind.rawValue, key, time])
    }
}
