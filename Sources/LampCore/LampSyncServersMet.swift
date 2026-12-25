import Foundation
import GRDB
import LampModuleKit

/// The servers this device has met, and the collections it hasn't yet
/// exchanged with one of them.
///
/// The deletion ledger says when an item went, not which servers knew it. Two
/// libraries can hold different items under one ID without having met: a note
/// is named by its verse, and a translation's default highlight set by its
/// translation. A deletion says something about a server's item only where
/// that server had this device's copy, which is where it was met before the
/// copy went (`belongs`).
///
/// A server is met by the first pass to finish there. A collection that pass
/// couldn't agree on is listed as apart at that server, and none of its
/// deletions are the server's until it agrees, or until neither has the
/// collection any more, however long that takes. It holds up nothing but itself: a file the server never takes, or one its
/// manifest names and it has lost, must not keep back the deletions of
/// everything else.
///
/// This device's alone. No export, backup or bundle names it.
public struct LampSyncServersMet: Equatable, Sendable {
    public struct Server: Equatable, Sendable {
        /// Higher than any given before it, and never given twice.
        public let number: Int64
        /// As the file records name it. Nil for one entry only, in a library
        /// that has plainly synced where nothing left here says with whom.
        public let source: String?
        /// Who it was reached as. Nil where nobody could say: the file
        /// records keep no account, and a client may have none to give.
        public let account: String?
        /// A client said its own earlier store synced here
        /// (`LampLibrary.mergePersonalDeletionLedger(_:lastSyncedAt:account:)`).
        /// No pass over this library has finished here yet.
        public let isNamedOnly: Bool
        /// Those the server's first pass couldn't agree on, by path.
        public let collections: [Collection]

        public init(
            number: Int64, source: String?, account: String? = nil, isNamedOnly: Bool = false,
            collections: [Collection] = []
        ) {
            self.number = number
            self.source = source
            self.account = account
            self.isNamedOnly = isNamedOnly
            self.collections = collections
        }

        /// The number to judge a deletion in this collection by, or nil while
        /// the server hasn't had this device's copy of it. Every collection
        /// the first pass agreed on has the server's own, and so has one made
        /// since: this device and the server have shared a library from then.
        public func number(ofCollection path: String) -> Int64? {
            guard let late = collections.first(where: { $0.path == path }) else { return number }
            return late.number
        }

        public static func == (one: Self, other: Self) -> Bool {
            one.number == other.number && one.isNamedOnly == other.isNamedOnly
                && LampExactID.same(one.source, other.source) && LampExactID.same(one.account, other.account)
                && one.collections == other.collections
        }
    }

    /// A collection that wasn't agreed on when its server was met.
    public struct Collection: Equatable, Sendable {
        public let path: String
        /// Given once it was, or once neither had it any more, from the same
        /// count as the servers' numbers. Nil until then.
        public let number: Int64?

        public init(path: String, number: Int64? = nil) {
            self.path = path
            self.number = number
        }
    }

    /// In the order they were met.
    public let servers: [Server]

    public init(servers: [Server] = []) {
        self.servers = servers.sorted { $0.number < $1.number }
    }

    /// The entry for a server, or nil where this device has not met it.
    ///
    /// An account nobody gave can't be told from the one given, so it is
    /// taken for the same. Of two accounts at one address, a caller with none
    /// to give gets the later, which fewer deletions belong to. Where the
    /// library synced with somebody it can't name, the server asked about is
    /// taken for that one: held for a stranger, everything deleted elsewhere
    /// since its last pass would be kept here and sent back.
    public func server(source: String, account: String?) -> Server? {
        let here = servers.filter { LampExactID.same($0.source, source) }
        let found = account == nil
            ? here.last
            : here.first { LampExactID.same($0.account, account) } ?? here.first { $0.account == nil }
        return found ?? servers.first { $0.source == nil }
    }

    /// Whether a deletion belongs to a server.
    ///
    /// `server` is its number for the collection the item was in
    /// (`Server.number(ofCollection:)`), nil where it hasn't had this device's
    /// copy of that. `lastMet` is the
    /// highest number given when this device's copy went: 0 for a deletion
    /// made before any server was met, and nil for one made since the last
    /// number was given. A device with one server and nothing apart there
    /// never has to write it down (`LampSyncDeletionMarks`).
    ///
    /// Numbers, not times: a clock that runs ahead on the device that deleted
    /// would make an old deletion look newer than a meeting.
    /// (`Verification/SyncMerge.lean`: `belongsToServer`.)
    public static func belongs(lastMet: Int64?, to server: Int64?) -> Bool {
        guard let server else { return false }
        return lastMet.map { server <= $0 } ?? true
    }
}

// MARK: - What a pass agreed on

extension LampSyncServersMet {
    /// What a pass had of the personal kinds when it planned.
    struct Gathered {
        /// The collections this device holds, exported or not. My Notes and
        /// My Writing always are.
        var held = alwaysHeld
        /// Those with a file to offer.
        var exported: Set<String> = []
        /// The manifest the pass planned from.
        var manifest = LampSyncLibraryManifest()

        init() {}

        init(exported: [String], kept: some Sequence<String>, manifest: LampSyncLibraryManifest) {
            self.exported = Set(exported.filter(isPersonal))
            held.formUnion(self.exported.union(kept))
            self.manifest = manifest
        }
    }

    /// The personal collections a finished pass left agreed with its server,
    /// installed notes, writing and highlight modules included, and those it
    /// didn't: refused by either side, set aside, failed, missing there or
    /// changed while it ran.
    ///
    /// Nothing else is asked about. Decks and writing workspaces have ledgers
    /// of their own, and pictures and Bibles have none.
    static func collections(
        _ personal: Gathered, outcome: LampSyncBundlePass.Outcome,
        manifest: LampSyncLibraryManifest, records: LampSyncFileRecords, source: String
    ) -> (agreed: Set<String>, apart: Set<String>) {
        let changed = Set(outcome.changedDuringPass)
        let unasked = outcome.withheld.union(outcome.deferred)
        func isAgreed(_ path: String) -> Bool {
            // A merge can record the download and then fail to send its result.
            guard !changed.contains(path), !outcome.failures.contains(where: { $0.hasPrefix("\(path): ") })
            else { return false }
            guard let entry = manifest.entry(at: path) else {
                // Empty here and unknown there.
                return !personal.exported.contains(path) && !outcome.withheld.contains(path)
            }
            guard let record = records.record(path, in: source) else { return false }
            // A download that came without a revision can't be answered in
            // the same pass. What this device has to add to it, remembered as
            // offered, goes up in the next, and is given a revision then.
            if record.effectiveRevision == nil, record.offered?.isEmpty == false { return false }
            if entry.revision == nil || LampSyncConditionalWrite.namesSameRevision(record.effectiveRevision, entry.revision) {
                return true
            }
            // A device that stopped before its bundle update leaves a file
            // newer than the manifest says, and a server can give a download
            // no revision. The pass went by the file, so it is settled unless
            // another device's write came in while this one ran.
            return record.uploadedDigest != nil && !unasked.contains(path)
                && personal.manifest.entry(at: path)?.revision == entry.revision
        }
        // One the server records as deleted has no copy there to agree with.
        let paths = personal.held.union(manifest.members.lazy.map(\.path).filter(isPersonal))
            .filter { manifest.entry(at: $0)?.isMember != false }
        let agreed = paths.filter(isAgreed)
        return (agreed, paths.subtracting(agreed))
    }

    /// Every library holds these two, with or without anything in them.
    static let alwaysHeld = Set([
        (LampSyncContentKind.notes, LampSyncLocalDeletion.notesCollectionID),
        (.devotionals, LampSyncLocalDeletion.writingCollectionID),
    ].compactMap { try? LampSyncFolderLayout.modulePath(kind: $0, moduleID: $1) })

    static func isPersonal(_ path: String) -> Bool {
        switch LampSyncFolderLayout.kind(of: path) {
        case .module(.notes), .module(.devotionals), .module(.highlights): true
        default: false
        }
    }
}

extension LampSyncServersMet {
    /// Whether someone else is all this device has been at that address.
    func isMetOnlyAsAnother(than account: String?, at source: String) -> Bool {
        servers.contains { LampExactID.same($0.source, source) } && server(source: source, account: account) == nil
    }
}

// MARK: - The table

/// Every function runs in the caller's transaction, which claims the file
/// before it reads (`LampLibrary.sharedFileConfiguration`): two processes over
/// one library can't both give a number, or both start the list.
///
/// A build from before the table neither reads nor clears it. A server only
/// that build has met isn't listed, though the file records name it, because
/// they name one whose first pass failed just the same. It is then met anew:
/// at worst a copy comes back once, and nothing is lost.
extension LampSyncServersMet {
    // Row 0 is nobody. It is there once the list has been started, so that
    // "met nobody" can be told from "never asked". A row with a server is a
    // collection apart there, and takes a new number when it no longer is.
    // Settled says a pass has finished with it, or the records say one did.
    static let schema = """
        CREATE TABLE IF NOT EXISTS sync_servers_met (
            number INTEGER PRIMARY KEY AUTOINCREMENT,
            source TEXT, account TEXT,
            server INTEGER, collection TEXT,
            settled INTEGER NOT NULL DEFAULT 1
        );
        """

    init(_ db: Database) throws {
        let rows = try Row.fetchAll(db, sql: "SELECT * FROM sync_servers_met WHERE number > 0 ORDER BY number")
        let collections = Dictionary(grouping: rows.filter { $0["server"] != nil }) { $0["server"] as Int64 }
        self.init(servers: rows.filter { $0["server"] == nil }.map { row in
            Server(
                number: row["number"], source: row["source"], account: row["account"], isNamedOnly: !row["settled"],
                collections: (collections[row["number"]] ?? []).map {
                    Collection(path: $0["collection"], number: $0["settled"] ? $0["number"] : nil)
                }
            )
        })
    }

    static func isStarted(_ db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM sync_servers_met WHERE number = 0)") == true
    }

    private static func markStarted(_ db: Database) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO sync_servers_met (number, source) VALUES (0, '')")
    }

    @discardableResult
    private static func add(_ db: Database, source: String?, account: String?, settled: Bool = true) throws -> Int64 {
        try db.execute(sql: "INSERT INTO sync_servers_met (source, account, settled) VALUES (?, ?, ?)",
                       arguments: [source, account, settled])
        return db.lastInsertedRowID
    }

    private static func add(_ db: Database, collection: String, at server: Int64, settled: Bool) throws {
        try db.execute(sql: "INSERT INTO sync_servers_met (server, collection, settled) VALUES (?, ?, ?)",
                       arguments: [server, collection, settled])
    }

    /// Starts the list, once, from what the library kept before there was
    /// one: every server the file records hold a file of.
    ///
    /// Before the first pass touches its server, since a pass that fails
    /// leaves records of a server it never finished with. Records of a server
    /// with no file at all say nothing: a mistyped address leaves those.
    ///
    /// `records` is nil where they are absent or can't be read. Then the
    /// other marks a pass leaves are asked: `settled`, the servers settings
    /// were agreed with, and those the workspace days were counted at. Where
    /// none names a server but the library has synced, because the records
    /// are there or a module's last agreed copy is, it has met one it can't
    /// name, and the first pass to finish says which.
    static func start(
        _ db: Database, records: LampSyncFileRecords?, recordsAbsent: Bool, settled: Set<String>
    ) throws {
        guard try !isStarted(db) else { return }
        try markStarted(db)
        if let records {
            for (source, kept) in records.sources.sorted(by: { LampExactID($0.key) < LampExactID($1.key) })
            where !kept.files.isEmpty {
                try add(db, source: source, account: nil)
            }
            return
        }
        // The phone never counts workspace days, and has no such table.
        let counted = try db.tableExists("workspace_gate_runs")
            ? Row.fetchAll(db, sql: "SELECT DISTINCT source, account FROM workspace_gate_runs ORDER BY source, account")
            : []
        for row in counted { try add(db, source: row["source"], account: row["account"]) }
        let named = Set(counted.map { LampExactID($0["source"]) })
        let others = settled.map(LampExactID.init).filter { !named.contains($0) }.sorted()
        for source in others { try add(db, source: source.string, account: nil) }
        if counted.isEmpty, others.isEmpty,
           try !recordsAbsent || Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM agreed_module_exports)") == true {
            try add(db, source: nil, account: nil)
        }
    }

    /// Takes a client's word for the server its earlier store last synced
    /// with, or that there was none.
    ///
    /// Starts the list, if nothing has, without asking the file records: a
    /// client brings those over too, and they name every server it ever met.
    /// The latest word stands in place of an earlier one, since both speak
    /// for the same store, until a pass over this library has finished there.
    ///
    /// Gives the number that store's deletions were last met at: the
    /// server's, or 0 where there was none.
    static func name(_ db: Database, source: String?, account: String?) throws -> Int64 {
        try markStarted(db)
        try LampSyncLedgerTurn.forget(db)
        guard let source else { return 0 }
        if let listed = try Self(db).server(source: source, account: account), listed.source != nil {
            return listed.number
        }
        try LampSyncDeletionMarks.markBeforeANumber(db)
        try db.execute(sql: "DELETE FROM sync_servers_met WHERE server IS NULL AND NOT settled")
        return try add(db, source: source, account: account, settled: false)
    }

    /// Whether `meet` has anything to write.
    func needsMeeting(source: String, account: String?, apart: Set<String>) -> Bool {
        guard let server = server(source: source, account: account), server.source != nil else { return true }
        return server.isNamedOnly || (server.account == nil && account != nil) || servers.contains { $0.source == nil }
            || server.collections.contains { $0.number == nil && !apart.contains($0.path) }
    }

    /// Lists a server a pass has finished with, and what the two didn't agree
    /// on. One already listed keeps its number, and gains no collection that
    /// is apart: a failure there now says nothing of the copies it had before.
    ///
    /// One that was apart and no longer is takes its number, whether the two
    /// agreed on it or it is gone from both, deleted there say. Left without
    /// one, it would be apart for good. Its row stays, because without it the
    /// server's own number would claim what was deleted from it while apart.
    static func meet(_ db: Database, source: String, account: String?, apart: Set<String>) throws {
        try markStarted(db)
        let place = Place(source: source, account: account)
        guard let server = try Self(db).server(source: source, account: account) else {
            try LampSyncDeletionMarks.markBeforeANumber(db, at: place)
            let number = try add(db, source: source, account: account)
            for path in apart.sorted() { try add(db, collection: path, at: number, settled: false) }
            if apart.isEmpty { try LampSyncTakenIn.end(db, at: place) }
            return
        }
        try db.execute(sql: """
            UPDATE sync_servers_met SET source = ?, account = COALESCE(account, ?), settled = 1 WHERE number = ?
            """, arguments: [source, account, server.number])
        // Whoever that was, the next stranger isn't.
        try db.execute(sql: "DELETE FROM sync_servers_met WHERE server IS NULL AND source IS NULL")
        let joining = server.collections.filter { $0.number == nil && !apart.contains($0.path) }
        if !joining.isEmpty { try LampSyncDeletionMarks.markBeforeANumber(db, at: place) }
        for late in joining {
            try db.execute(sql: "DELETE FROM sync_servers_met WHERE server = ? AND collection = ?",
                           arguments: [server.number, late.path])
            try add(db, collection: late.path, at: server.number, settled: true)
        }
        if server.collections.allSatisfy({ $0.number != nil || !apart.contains($0.path) }) {
            try LampSyncTakenIn.end(db, at: place)
        }
    }

    /// Back to having met nobody, as a new library is. The file records can
    /// still name servers, and aren't asked again.
    static func forget(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM sync_servers_met")
        try LampSyncLedgerTurn.forget(db)
        try LampSyncTakenIn.forget(db)
        try markStarted(db)
    }
}
