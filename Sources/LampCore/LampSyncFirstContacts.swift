import Foundation
import GRDB
import LampModuleKit

/// What this device held before it met a server, by ledger key.
///
/// A server's own deletion can be of an item this device made elsewhere under
/// the same ID, or of a copy it took from that very server a moment ago, in a
/// pass that then stopped. Only the first must stay
/// (`LampSyncArrivedDeletions`), so the items are written down the first time
/// the ledger is turned to the server, before anything of its own can be here.
/// They are added to whenever the device comes back from another server with
/// this one still not met: what it took in there is its own to this one.
///
/// Nothing is kept of a server that is listed with no collection apart, and a
/// device that brings nothing to a server has no items to write down.
///
/// This device's alone. No export, backup or bundle holds it.
enum LampSyncFirstContacts {
    static let schema = """
        CREATE TABLE IF NOT EXISTS sync_first_contacts (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            source TEXT NOT NULL,
            account TEXT
        );
        CREATE TABLE IF NOT EXISTS sync_held_before (
            contact INTEGER NOT NULL,
            kind TEXT NOT NULL,
            item_key TEXT NOT NULL,
            PRIMARY KEY (contact, kind, item_key)
        ) WITHOUT ROWID;
        """

    /// The contact still open with a server. An account nobody gave can't be
    /// told from the one given.
    static func open(_ db: Database, at place: LampSyncServersMet.Place) throws -> Int64? {
        let here = try Row.fetchAll(db, sql: "SELECT * FROM sync_first_contacts ORDER BY id DESC")
            .filter { LampExactID.same($0["source"], place.source) }
        let found = place.account == nil
            ? here.first
            : here.first { LampExactID.same($0["account"], place.account) } ?? here.first { ($0["account"] as String?) == nil }
        return found?["id"]
    }

    /// Writes down what is held as the ledger is turned to a server. `isMet`
    /// is that it is listed, and `arriving` is coming from another.
    static func note(
        _ db: Database, at place: LampSyncServersMet.Place, isMet: Bool, arriving: Bool,
        holdings: LampSyncLedgerTurn.Holdings
    ) throws {
        let contact: Int64
        if let known = try open(db, at: place) {
            if let account = place.account {
                try db.execute(sql: "UPDATE sync_first_contacts SET account = ? WHERE id = ? AND account IS NULL",
                               arguments: [account, known])
            }
            guard arriving else { return }
            contact = known
        } else {
            guard !isMet else { return }
            try db.execute(sql: "INSERT INTO sync_first_contacts (source, account) VALUES (?, ?)",
                           arguments: [place.source, place.account])
            contact = db.lastInsertedRowID
        }
        for kind in LampPersonalItemKind.allCases {
            for key in try holdings(kind).keys {
                try db.execute(sql: "INSERT OR IGNORE INTO sync_held_before (contact, kind, item_key) VALUES (?, ?, ?)",
                               arguments: [contact, kind.rawValue, key.string])
            }
        }
    }

    /// Whether the item was held before, which it is told once: whatever is
    /// here after this has been settled with the server.
    static func take(
        _ db: Database, at place: LampSyncServersMet.Place, _ kind: LampPersonalItemKind, _ key: String
    ) throws -> Bool {
        guard let contact = try open(db, at: place) else { return false }
        try db.execute(sql: "DELETE FROM sync_held_before WHERE contact = ? AND kind = ? AND item_key = ?",
                       arguments: [contact, kind.rawValue, key])
        return db.changesCount > 0
    }

    /// Call once a server has a number and no collection apart.
    static func end(_ db: Database, at place: LampSyncServersMet.Place) throws {
        while let contact = try open(db, at: place) {
            try db.execute(sql: "DELETE FROM sync_held_before WHERE contact = ?", arguments: [contact])
            try db.execute(sql: "DELETE FROM sync_first_contacts WHERE id = ?", arguments: [contact])
        }
    }

    /// Moves what is written down of one set to another's name, as a fold of
    /// the two moves the items.
    static func rename(_ db: Database, renaming: (LampPersonalItemKind, String) -> String) throws {
        for row in try Row.fetchAll(db, sql: """
            SELECT * FROM sync_held_before WHERE kind IN ('highlightSet', 'highlight', 'highlightTheme')
            """) {
            let contact: Int64 = row["contact"], key: String = row["item_key"]
            guard let kind = LampPersonalItemKind(rawValue: row["kind"]) else { continue }
            let moved = renaming(kind, key)
            guard !LampExactID.same(moved, key) else { continue }
            try db.execute(sql: "INSERT OR IGNORE INTO sync_held_before (contact, kind, item_key) VALUES (?, ?, ?)",
                           arguments: [contact, kind.rawValue, moved])
            try db.execute(sql: "DELETE FROM sync_held_before WHERE contact = ? AND kind = ? AND item_key = ?",
                           arguments: [contact, kind.rawValue, key])
        }
    }

    /// With the kind's items, in the transaction that erases them.
    static func erase(_ db: Database, _ kind: LampPersonalItemKind) throws {
        try db.execute(sql: "DELETE FROM sync_held_before WHERE kind = ?", arguments: [kind.rawValue])
    }

    static func forget(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM sync_held_before")
        try db.execute(sql: "DELETE FROM sync_first_contacts")
    }
}
