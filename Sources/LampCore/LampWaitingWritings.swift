import GRDB
import LampModuleKit

/// Writings whose words here aren't on the server: the last file sync made
/// held them back for a picture link or list (`LampLibrary.writingsForSync`),
/// or would have, had another device's save or deletion not come first.
///
/// Such words can wait for weeks, and meanwhile every other device shows an
/// earlier version, or none. A save or a deletion made there was made without
/// seeing them, so neither may take them. This is the device's own record and
/// never syncs. It ends when the server is known to have the words, or when
/// the row goes.
enum LampWaitingWritings {
    static let schema = """
        CREATE TABLE IF NOT EXISTS waiting_writings (id TEXT PRIMARY KEY NOT NULL);
        CREATE TRIGGER IF NOT EXISTS waiting_writing_deleted AFTER DELETE ON personal_devotionals BEGIN
            DELETE FROM waiting_writings WHERE id = OLD.id;
        END;
        """

    static func holds(_ db: Database, _ id: String) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM waiting_writings WHERE id = ?)", arguments: [id]) == true
    }

    static func add(_ db: Database, _ ids: some Sequence<LampExactID>) throws {
        for id in ids {
            try db.execute(sql: """
                INSERT OR IGNORE INTO waiting_writings (id) SELECT id FROM personal_devotionals WHERE id = ?
                """, arguments: [id.string])
        }
    }

    static func end(_ db: Database, _ ids: some Sequence<LampExactID>) throws {
        for id in ids { try db.execute(sql: "DELETE FROM waiting_writings WHERE id = ?", arguments: [id.string]) }
    }

    struct Held: Equatable, Sendable {
        /// All of a module's waiting writings.
        var ids: Set<LampExactID> = []
        /// Those that stay here even with nothing left to mend: another
        /// device deleted the writing, or saved it later than these words.
        /// The person's next save, or their choice of a copy, sends them.
        var apart: Set<LampExactID> = []
    }

    static func held(_ db: Database, inModule moduleID: String) throws -> Held {
        var held = Held()
        for row in try Row.fetchAll(db, sql: """
            SELECT id, last_modified FROM personal_devotionals
            WHERE module_id = ? AND id IN (SELECT id FROM waiting_writings)
            """, arguments: [moduleID]) {
            let id: String = row["id"]
            held.ids.insert(LampExactID(id))
            if try isDeleted(db, id, itemModified: row["last_modified"])
                || hasLaterCopyAside(db, id, than: row["last_modified"]) {
                held.apart.insert(LampExactID(id))
            }
        }
        return held
    }

    /// Waiting writings another device deleted. Their pictures, documents,
    /// marks and decks take no part in sync either, nor does anything else
    /// in their workspaces: that deletion was made without these words too.
    static func deletedElsewhere(_ db: Database) throws -> [String] {
        guard try db.tableExists("waiting_writings") else { return [] }
        return try Row.fetchAll(db, sql: """
            SELECT id, last_modified FROM personal_devotionals WHERE id IN (SELECT id FROM waiting_writings)
            """).compactMap { row in
                let id: String = row["id"]
                return try isDeleted(db, id, itemModified: row["last_modified"]) ? id : nil
            }
    }

    private static func isDeleted(_ db: Database, _ id: String, itemModified: Int?) throws -> Bool {
        try LampPersonalLedgerStore.entry(db, .devotional, id)?.isDeleted(itemModified: itemModified) == true
    }

    static func hasLaterCopyAside(_ db: Database, _ id: String, than second: Int?) throws -> Bool {
        guard let payload = try String.fetchOne(
            db, sql: "SELECT payload_json FROM sync_conflicts WHERE kind = ? AND id = ?",
            arguments: [LampSyncConflict.Kind.devotional.rawValue, id]
        ), let copy = LampSyncConflictPayload.devotional(from: payload)?.lastModified else { return false }
        return LampLibrary.wholeSecond(copy) > second ?? 0
    }
}
