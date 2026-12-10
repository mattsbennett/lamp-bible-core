import Foundation
import GRDB

/// The deletion ledger as a table, `personal_sync_ledger`: reading an item's
/// entry and recording a save or a deletion of it, inside the caller's
/// transaction. Public because the phone keeps the same table in its own
/// database and records into it the same way.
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
