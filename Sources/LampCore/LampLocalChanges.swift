import Foundation
import GRDB

/// Whether anything personal changed on this device: a mark in the library's
/// database that every write to it changes, in its own transaction.
///
/// It is not a time. The ledger's times come from every device's clock, so
/// while one item is dated ahead of this clock the latest of them stands
/// still, and an edit made then would wait for some other reason to sync.
///
/// It is not a count either, but a new random number each time. A library put
/// back from an earlier copy would count up again to a number a client had
/// already seen, and the edits made since would look sent. So two marks can
/// only be compared for difference.
///
/// Triggers, so that no writer has to remember, whichever process or build it
/// is in: a writer nobody thought of costs a pass that finds nothing, where
/// one left out would lose an edit's turn to go.
///
/// What a pass takes in counts too. One pass follows it, which finishes what
/// the first could only do in part: a set folded once its twin is here, a
/// merge sent that couldn't go up. Passes end because one that finds nothing
/// new writes nothing here, so whatever a pass writes must check first that
/// it changes something.
enum LampLocalChanges {
    /// A row of `personal_revisions`, whose keys are open.
    private static let key = "local_change"

    /// The plan ledger is one row, replaced whole at each change, which SQLite
    /// counts as an insert. The sync ledger counts an update that leaves its
    /// row alike: the second of two saves in one millisecond is recorded so.
    static let schema = "INSERT OR IGNORE INTO personal_revisions (kind, revision) VALUES ('\(key)', random());\n"
        + [("personal_sync_ledger", "insert", ""), ("personal_sync_ledger", "update", ""),
           ("personal_sync_ledger", "delete", ""), ("plan_progress_ledger", "insert", ""),
           ("editable_modules", "insert", ""), ("editable_modules", "delete", ""),
           ("editable_modules", "update", """
               WHEN (NEW.name, NEW.description, NEW.author, NEW.version, NEW.renamed_at)
               IS NOT (OLD.name, OLD.description, OLD.author, OLD.version, OLD.renamed_at)
               """)]
        .map { table, event, condition in
            """
            CREATE TRIGGER IF NOT EXISTS \(table)_local_\(event)
            AFTER \(event.uppercased()) ON \(table) \(condition) BEGIN
                UPDATE personal_revisions SET revision = random() WHERE kind = '\(key)';
            END;
            """
        }.joined(separator: "\n")

    static func mark(_ db: Database) throws -> Int64? {
        try Int64.fetchOne(db, sql: "SELECT revision FROM personal_revisions WHERE kind = ?", arguments: [key])
    }

    /// For rows brought in from a file made for sync, which says nothing in
    /// the ledger. A backup restored here can hold them where the ledger
    /// already has all it says, or has no ledger at all.
    static func broughtIn(_ db: Database) throws {
        try db.execute(sql: "UPDATE personal_revisions SET revision = random() WHERE kind = ?", arguments: [key])
    }
}
