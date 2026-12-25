import Foundation
import GRDB
import LampModuleKit

/// What this device took in from a server before it met it, by ledger key.
///
/// A deletion of an item can be the server's own, of a copy that came from
/// there, or it can be of something else under the same ID. Once the server is
/// met its number says which (`LampSyncServersMet`). Until then, as long as a
/// first pass is cut off or a collection stays apart, only the item's having
/// come from there can: a deletion heard there takes it here
/// (`LampSyncArrivedDeletions`), and one made here goes there
/// (`LampSyncLedgerTurn`). Anything not written down is taken for this
/// device's own, so a copy can come back once, and none is lost.
///
/// An item of this device's own that was kept from a deletion heard there is
/// written down as `kept`, only so that it is kept once. It didn't come from
/// there, and a deletion made of it here says nothing of what the server has.
///
/// A key is written in the transaction that stores the item. Nothing is
/// written of a server that is met, with no collection apart.
///
/// This device's alone. No export, backup or bundle holds it.
enum LampSyncTakenIn {
    static let schema = """
        CREATE TABLE IF NOT EXISTS sync_first_contacts (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            source TEXT NOT NULL,
            account TEXT
        );
        CREATE TABLE IF NOT EXISTS sync_taken_in (
            contact INTEGER NOT NULL,
            kind TEXT NOT NULL,
            item_key TEXT NOT NULL,
            kept INTEGER NOT NULL DEFAULT 0,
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

    /// Writes down that an item came from the server, or was kept from a
    /// deletion there. One that came from there stays so.
    static func add(
        _ db: Database, at place: LampSyncServersMet.Place, _ kind: LampPersonalItemKind, _ key: String,
        kept: Bool = false
    ) throws {
        let contact: Int64
        if let known = try open(db, at: place) {
            if let account = place.account {
                try db.execute(sql: "UPDATE sync_first_contacts SET account = ? WHERE id = ? AND account IS NULL",
                               arguments: [account, known])
            }
            contact = known
        } else {
            try db.execute(sql: "INSERT INTO sync_first_contacts (source, account) VALUES (?, ?)",
                           arguments: [place.source, place.account])
            contact = db.lastInsertedRowID
        }
        try write(db, contact, kind, key, kept: kept)
    }

    private static func write(
        _ db: Database, _ contact: Int64, _ kind: LampPersonalItemKind, _ key: String, kept: Bool
    ) throws {
        try db.execute(sql: """
            INSERT INTO sync_taken_in (contact, kind, item_key, kept) VALUES (?, ?, ?, ?)
            ON CONFLICT(contact, kind, item_key) DO UPDATE SET kept = MIN(kept, excluded.kept)
            """, arguments: [contact, kind.rawValue, key, kept])
    }

    /// Whether the item came from the server. With `orKept`, whether it did or
    /// was kept from a deletion there.
    static func has(
        _ db: Database, at place: LampSyncServersMet.Place, _ kind: LampPersonalItemKind, _ key: String,
        orKept: Bool = false
    ) throws -> Bool {
        try Bool.fetchOne(db, sql: """
            SELECT EXISTS (
                SELECT 1 FROM sync_taken_in WHERE contact = ? AND kind = ? AND item_key = ? AND (NOT kept OR ?)
            )
            """, arguments: [open(db, at: place), kind.rawValue, key, orKept]) == true
    }

    /// Call once a server has a number and no collection apart.
    static func end(_ db: Database, at place: LampSyncServersMet.Place) throws {
        while let contact = try open(db, at: place) {
            try db.execute(sql: "DELETE FROM sync_taken_in WHERE contact = ?", arguments: [contact])
            try db.execute(sql: "DELETE FROM sync_first_contacts WHERE id = ?", arguments: [contact])
        }
    }

    /// Follows a fold of one set into another. The set folded into was here
    /// already, and so was each theme in `held`: those came from nowhere.
    static func rename(
        _ db: Database, held: Set<LampExactID>,
        renaming: (LampPersonalItemKind, String) -> String
    ) throws {
        for row in try Row.fetchAll(db, sql: """
            SELECT * FROM sync_taken_in WHERE kind IN ('highlightSet', 'highlight', 'highlightTheme')
            """) {
            let contact: Int64 = row["contact"], key: String = row["item_key"]
            guard let kind = LampPersonalItemKind(rawValue: row["kind"]) else { continue }
            let moved = renaming(kind, key)
            guard !LampExactID.same(moved, key) else { continue }
            if kind != .highlightSet, !held.contains(LampExactID(moved)) {
                try write(db, contact, kind, moved, kept: row["kept"])
            }
            try db.execute(sql: "DELETE FROM sync_taken_in WHERE contact = ? AND kind = ? AND item_key = ?",
                           arguments: [contact, kind.rawValue, key])
        }
    }

    /// With the kind's items, in the transaction that erases them.
    static func erase(_ db: Database, _ kind: LampPersonalItemKind) throws {
        try db.execute(sql: "DELETE FROM sync_taken_in WHERE kind = ?", arguments: [kind.rawValue])
    }

    static func forget(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM sync_taken_in")
        try db.execute(sql: "DELETE FROM sync_first_contacts")
    }
}

/// The collections the server a pass is at has no number for: all of them
/// until it is met, and any apart there since.
struct LampSyncUnmetCollections {
    let place: LampSyncServersMet.Place
    private let server: LampSyncServersMet.Server?
    private let areAny: Bool

    /// Nil where no pass is running.
    init?(_ db: Database, at place: LampSyncServersMet.Place?) throws {
        guard let place else { return nil }
        self.place = place
        server = try LampSyncServersMet(db).server(source: place.source, account: place.account)
        areAny = server?.collections.contains { $0.number == nil } ?? true
    }

    func include(_ kind: LampPersonalItemKind, _ key: String, writingModule: String? = nil) -> Bool {
        guard areAny, let server else { return areAny }
        let path = LampSyncDeletionMarks.collection(of: kind, key, writingModule: writingModule, setPaths: place.setPaths)
        return server.number(ofDeletion: kind, inCollection: path) == nil
    }

    /// Call as an import stores the server's copy of an item, or finds the one
    /// here equal to it.
    func takeIn(_ db: Database, _ kind: LampPersonalItemKind, _ key: String, writingModule: String? = nil) throws {
        guard include(kind, key, writingModule: writingModule) else { return }
        try LampSyncTakenIn.add(db, at: place, kind, key)
    }
}
