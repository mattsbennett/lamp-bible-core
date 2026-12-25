import Foundation
import GRDB
import LampModuleKit

extension LampSyncServersMet {
    /// A server as a pass over it judges deletions.
    public struct Place: Equatable, Sendable {
        /// As the file records name it.
        public let source: String
        /// Who it is reached as, or nil where the client can't say.
        public let account: String?
        /// The file this server keeps each highlight set in.
        let setPaths: [LampExactID: String]

        /// `highlightModuleIDs` are the set IDs' module IDs at this source
        /// (`LampSyncFileRecords.highlightModuleIDs(in:)`).
        public init(source: String, account: String? = nil, highlightModuleIDs: [LampExactID: String] = [:]) {
            self.source = source
            self.account = account
            setPaths = highlightModuleIDs.compactMapValues {
                try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: $0)
            }
        }
    }
}

/// Turns the deletion ledger to the server a pass is at, so that everything
/// that reads or publishes it there has only the deletions that are that
/// server's.
///
/// This device's own deletions of what the server never had from it are set
/// aside, and come back at one that did (`LampSyncServersMet.belongs`). What
/// was only heard from another server goes aside too, and comes back only
/// there. An item held here as its deletion comes back was picked up
/// meanwhile, elsewhere, and is recorded present past it.
///
/// With one server and nothing apart there, turning reads three short tables
/// and writes nothing. A server not listed, or with a collection apart, is
/// judged on every pass, since a deletion made between two isn't its either.
///
/// Every function runs in the caller's transaction. Stopped anywhere, a pass
/// leaves a ledger wholly turned to one server, and the next turns it on.
/// (`Verification/SyncMerge.lean`: the servers' world.)
enum LampSyncLedgerTurn {
    /// The server last turned to, and the highest number given by then.
    static let schema = """
        CREATE TABLE IF NOT EXISTS sync_ledger_turned (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            source TEXT NOT NULL,
            account TEXT,
            highest INTEGER NOT NULL
        );
        """

    typealias Place = LampSyncServersMet.Place

    /// The ledger keys of what is held here of one kind.
    typealias Holdings = (LampPersonalItemKind) throws -> Set<LampExactID>

    /// Has the next pass judge every deletion again.
    static func forget(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM sync_ledger_turned")
    }

    private static func isStillAt(_ place: Place, _ last: Row?) -> Bool {
        guard let last, LampExactID.same(last["source"], place.source) else { return false }
        let account: String? = last["account"]
        return account == nil || place.account == nil || LampExactID.same(account, place.account)
    }

    /// Never where nothing has started the list: then nobody can say which
    /// servers this device has met, and every deletion is everyone's.
    static func isNeeded(_ db: Database, at place: Place) throws -> Bool {
        guard try LampSyncServersMet.isStarted(db) else { return false }
        let last = try Row.fetchOne(db, sql: "SELECT * FROM sync_ledger_turned")
        guard let last, isStillAt(place, last), try last["highest"] == LampSyncDeletionMarks.highestNumber(db),
              let server = try LampSyncServersMet(db).server(source: place.source, account: place.account)
        else { return true }
        return server.collections.contains { $0.number == nil }
    }

    /// Only where `isNeeded`. `renaming` gives a key the name its set has now,
    /// which can have changed while the deletion was aside.
    static func turn(
        _ db: Database, to place: Place, now: Int64,
        renaming: (LampPersonalItemKind, String) -> String, holdings: Holdings
    ) throws {
        var known: [LampPersonalItemKind: Set<LampExactID>] = [:]
        func isHeld(_ item: Item) throws -> Bool {
            if known[item.kind] == nil { known[item.kind] = try holdings(item.kind) }
            return known[item.kind]?.contains(LampExactID(item.key)) == true
        }
        func isWaiting(_ item: Item) throws -> Bool {
            try item.kind == .devotional && LampWaitingWritings.holds(db, item.key)
        }
        // The copy's own save outlives a deletion taken from its row. With no
        // copy here the time is of no use to another server.
        func takeOut(_ item: Item) throws {
            let (kind, key) = (item.kind, item.key)
            if item.presentSince != nil, try isHeld(item) {
                try db.execute(sql: "UPDATE personal_sync_ledger SET deleted_at = NULL WHERE kind = ? AND item_key = ?",
                               arguments: [kind.rawValue, key])
            } else {
                try db.execute(sql: "DELETE FROM personal_sync_ledger WHERE kind = ? AND item_key = ?",
                               arguments: [kind.rawValue, key])
            }
            try db.execute(sql: "DELETE FROM sync_deletion_marks WHERE kind = ? AND item_key = ?",
                           arguments: [kind.rawValue, key])
        }
        func rows(_ condition: String) throws -> [Item] {
            try Row.fetchAll(db, sql: """
                SELECT l.kind, l.item_key, 0 AS server, l.present_since, l.deleted_at, m.last_met FROM personal_sync_ledger l
                LEFT JOIN sync_deletion_marks m
                    ON m.kind = l.kind AND m.item_key = l.item_key AND m.deleted_at = l.deleted_at
                WHERE l.deleted_at IS NOT NULL AND \(condition)
                """).compactMap(Item.init)
        }

        let last = try Row.fetchOne(db, sql: "SELECT * FROM sync_ledger_turned")
        let met = try LampSyncServersMet(db)
        if !isStillAt(place, last) {
            let left = last.flatMap { met.server(source: $0["source"], account: $0["account"]) }
            for heard in try rows("m.kind IS NOT NULL AND m.last_met IS NULL") {
                // One whose item is still held was never carried out. It is
                // heard again there, and must find the item as it left it.
                // Words that wait here outlive it, though another server may
                // have them by then, so it is kept to be known again.
                if let left, heard.isStanding, try !isHeld(heard) || isWaiting(heard) {
                    try LampSyncDeletionMarks.setAside(db, heard.from(left.number))
                }
                try takeOut(heard)
            }
            try db.execute(sql: "DELETE FROM sync_deletion_marks WHERE last_met IS NULL")
        }

        let server = met.server(source: place.source, account: place.account)
        let modules = try LampAbsentWritings.modules(db)
        func belongs(_ item: Item) -> Bool {
            guard item.server == 0 else { return item.server == server?.number }
            let path = LampSyncDeletionMarks.collection(
                of: item.kind, item.key, writingModule: modules[LampExactID(item.key)], setPaths: place.setPaths
            )
            return LampSyncServersMet.belongs(
                lastMet: item.lastMet, to: server?.number(ofDeletion: item.kind, inCollection: path)
            )
        }
        // One with no mark is also the server's if the item came from there.
        for own in try rows("(m.kind IS NULL OR m.last_met IS NOT NULL)") where own.isStanding && !belongs(own) {
            if own.lastMet == nil, try LampSyncTakenIn.has(db, at: place, own.kind, own.key) { continue }
            try LampSyncDeletionMarks.setAside(db, own)
            try takeOut(own)
        }

        // What the server itself said first: it stands over an own deletion
        // made before it.
        for row in try Row.fetchAll(db, sql: "SELECT * FROM sync_deletions_set_aside ORDER BY server DESC") {
            guard let kept = Item(row) else { continue }
            let item = kept.renamed(renaming(kept.kind, kept.key))
            guard belongs(item) else { continue }
            let there = try LampPersonalLedgerStore.entry(db, item.kind, item.key)
            if item.server == 0 {
                let origin = try LampSyncDeletionMarks.origin(db, item.kind, item.key)
                if origin == .heard, let time = there?.deletedAt, time >= item.deletedAt { continue }
                var lastMet = item.lastMet
                if case .own(let other) = origin { lastMet = LampSyncDeletionMarks.wider(lastMet, other) }
                let entry = there?.merged(with: item.entry) ?? item.entry
                try LampPersonalLedgerStore.write(db, item.kind, item.key, entry)
                try LampSyncDeletionMarks.mark(db, item.kind, item.key, deletedAt: entry.deletedAt, lastMet: lastMet)
            } else {
                try hear(db, item.kind, item.key, item.entry, over: there, others: true)
            }
            try LampSyncDeletionMarks.dropAside(db, kept)
            // Not by the item's own second. A set's file goes by its recorded
            // save, and an earlier one would have it removed. Words that still
            // wait can't go there, and are present once they can.
            if try isHeld(item), try !isWaiting(item), let entry = try LampPersonalLedgerStore.entry(db, item.kind, item.key),
               let deletedAt = entry.deletedAt, (entry.presentSince ?? .min) <= deletedAt {
                try LampPersonalLedgerStore.recordSave(db, item.kind, item.key, at: now)
            }
        }
        let highest = try LampSyncDeletionMarks.highestNumber(db)
        guard !isStillAt(place, last) || last?["highest"] != highest else { return }
        try db.execute(sql: "INSERT OR REPLACE INTO sync_ledger_turned (id, source, account, highest) VALUES (1, ?, ?, ?)",
                       arguments: [place.source, place.account, highest])
    }

    /// A deletion with what is kept beside it.
    struct Item {
        let kind: LampPersonalItemKind
        let key: String
        /// The server it was heard from, or 0 for this device's own.
        let server: Int64
        let presentSince: Int64?
        let deletedAt: Int64
        let lastMet: Int64?

        init(kind: LampPersonalItemKind, key: String, server: Int64 = 0,
             presentSince: Int64?, deletedAt: Int64, lastMet: Int64?) {
            (self.kind, self.key, self.server) = (kind, key, server)
            (self.presentSince, self.deletedAt, self.lastMet) = (presentSince, deletedAt, lastMet)
        }

        var entry: LampPersonalDeletionLedger.Entry { .init(presentSince: presentSince, deletedAt: deletedAt) }

        /// One a later save outranks deletes nothing anywhere, and goes with
        /// the save that says so.
        var isStanding: Bool { (presentSince ?? .min) <= deletedAt }

        func renamed(_ key: String) -> Item {
            .init(kind: kind, key: key, server: server, presentSince: presentSince, deletedAt: deletedAt, lastMet: lastMet)
        }

        func from(_ server: Int64) -> Item {
            .init(kind: kind, key: key, server: server, presentSince: presentSince, deletedAt: deletedAt, lastMet: nil)
        }

        init?(_ row: Row) {
            guard let kind = LampPersonalItemKind(rawValue: row["kind"]) else { return nil }
            self.init(kind: kind, key: row["item_key"], server: row["server"], presentSince: row["present_since"],
                      deletedAt: row["deleted_at"], lastMet: row["last_met"])
        }
    }

    // MARK: - The server's own ledger

    /// Joins what the server turned to says of an item. A deletion it adds, or
    /// makes later, is marked as heard.
    ///
    /// One of this device's own that it stands over is set aside first where
    /// another server is listed, which could be owed it. With no other there
    /// is nobody it could go to: a server met later is owed neither.
    private static func hear(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String, _ said: LampPersonalDeletionLedger.Entry,
        over ours: LampPersonalDeletionLedger.Entry?, others: Bool
    ) throws {
        let joined = ours?.merged(with: said) ?? said
        if let deletedAt = joined.deletedAt, deletedAt != ours?.deletedAt {
            if others, let time = ours?.deletedAt, case .own(let lastMet) = try LampSyncDeletionMarks.origin(db, kind, key) {
                let own = Item(kind: kind, key: key, presentSince: ours?.presentSince, deletedAt: time, lastMet: lastMet)
                if own.isStanding { try LampSyncDeletionMarks.setAside(db, own) }
            }
            try LampSyncDeletionMarks.markHeard(db, kind, key, deletedAt: deletedAt)
        }
        try LampPersonalLedgerStore.write(db, kind, key, joined)
    }

    /// Takes in the ledger of the server turned to.
    ///
    /// Only what changes is written. A pass that brings nothing new writes
    /// nothing, however long the ledger is.
    static func take(
        _ incoming: LampPersonalDeletionLedger, from place: Place, _ db: Database,
        renaming: (LampPersonalItemKind, String) -> String
    ) throws {
        let started = try LampSyncServersMet.isStarted(db)
        let met = try LampSyncServersMet(db)
        let server = met.server(source: place.source, account: place.account)
        let others = met.servers.contains { $0.number != server?.number }
        var here: [LampPersonalItemKind: [LampExactID: LampPersonalDeletionLedger.Entry]] = [:]
        let rows = try Row.fetchCursor(db, sql: "SELECT kind, item_key, present_since, deleted_at FROM personal_sync_ledger")
        while let row = try rows.next() {
            guard let kind = LampPersonalItemKind(rawValue: row["kind"]) else { continue }
            here[kind, default: [:]][LampExactID(row["item_key"])] =
                .init(presentSince: row["present_since"], deletedAt: row["deleted_at"])
        }
        for (kind, entries) in incoming.entries {
            for (name, entry) in entries {
                let key = renaming(kind, name)
                let ours = here[kind]?[LampExactID(key)]
                let joined = ours?.merged(with: entry) ?? entry
                guard joined != ours else { continue }
                if started {
                    try hear(db, kind, key, entry, over: ours, others: others)
                } else {
                    try LampPersonalLedgerStore.write(db, kind, key, joined)
                }
                here[kind, default: [:]][LampExactID(key)] = joined
            }
        }
    }
}

/// Judges what the ledger would remove here.
struct LampSyncArrivedDeletions {
    private let unmet: LampSyncUnmetCollections?

    /// `place` is nil where no pass is running.
    init(_ db: Database, at place: LampSyncServersMet.Place?) throws {
        unmet = try LampSyncUnmetCollections(db, at: place)
    }

    /// Whether the item held here stays: the deletion is the server's own,
    /// the server has never had this device's copy of its collection, and the
    /// item didn't come from there. The deletion was made of something else
    /// under the same ID. A copy taken in from the server goes as it does
    /// anywhere (`LampSyncTakenIn`).
    ///
    /// The item is recorded present past it, or the next device at that
    /// server would be told to remove it. It is kept once: the server is told
    /// of this copy, and another deletion heard there is taken to be of it,
    /// though a pass that was cut off may never have sent it.
    ///
    /// With no pass running, everything only heard is left for the next one,
    /// which knows whose it is.
    func keeps(_ db: Database, _ kind: LampPersonalItemKind, _ key: String, writingModule: String? = nil) throws -> Bool {
        guard let unmet else { return try LampSyncDeletionMarks.origin(db, kind, key) == .heard }
        guard unmet.include(kind, key, writingModule: writingModule),
              try LampSyncDeletionMarks.origin(db, kind, key) == .heard,
              try !LampSyncTakenIn.has(db, at: unmet.place, kind, key, orKept: true) else { return false }
        try LampPersonalLedgerStore.recordSave(db, kind, key, at: LampLibrary.nowMilliseconds())
        try LampSyncTakenIn.add(db, at: unmet.place, kind, key, kept: true)
        return true
    }
}
