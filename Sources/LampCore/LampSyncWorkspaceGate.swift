import Foundation
import GRDB
import LampModuleKit

/// Counts days of independent evidence that nobody has a deleted writing, and
/// moves the folders whose days are over to the Trash (`remove`). Nothing in
/// the result authorizes a later action, because an owner can return as soon
/// as the lock is released.
///
/// The days are one server's, and the folder here is the same for all of them.
/// It goes only once its days are over at this server and at every other
/// this device still uses and exchanged a file of the folder with. A server
/// counts as used until 30 days have been counted elsewhere since a pass last
/// began there, finished or not. One left behind gets no more passes, so its
/// days would never be over. Its own copy stays there.
///
/// The days are one folder's too. Another in its place, or one put back where
/// there was none, starts from 0.
public struct LampSyncWorkspaceGate {
    public enum Gap: Equatable, Sendable {
        case account, lock, userDatabase, deletions, holds, clock, records
        /// A first pass can publish the missing evidence. It cannot earn a day.
        case noDeletionsYet, noRecordsYet
        case workspaces, databases, archives, writings, moves, localLedger
        case database(String), archive(String), revision(String), missingModule(String)
        case ambiguous(String), unrecorded(String), folder(String)
    }

    /// `days` and `due` describe the waits as of that day's check. A same-day
    /// repeat can still show a folder as due after its owner returns.
    /// Nothing may act on either value.
    ///
    /// `ready` are the folders that could go as of this check. Only the one
    /// check of a day that reads everything afresh and marks the day done can
    /// name any. Of those, `moved` went to the Trash, and `unmoved` are still
    /// here because the move failed.
    public struct Result: Sendable {
        public internal(set) var gaps: [Gap] = []
        public internal(set) var alreadyChecked = false
        public internal(set) var owned: Set<String> = []
        public internal(set) var days: [String: Int64] = [:]
        public internal(set) var due: Set<String> = []
        public internal(set) var ready: Set<String> = []
        public internal(set) var moved: Set<String> = []
        public internal(set) var unmoved: [String: Unmoved] = [:]
        /// Whether a folder could end its days today, once the server has been
        /// asked for its files (`isAsListed`). Nothing was counted.
        var asksTheServer = false

        /// Whether this was the check that finished the day, the only one that
        /// tries to move anything.
        public var finishedTheDay: Bool { !alreadyChecked && !incomplete }

        fileprivate var incomplete: Bool {
            asksTheServer || gaps.contains { gap in
                if case .unrecorded = gap { return false }
                return true
            }
        }

        func logTotals(_ log: LampSyncLog) {
            guard !alreadyChecked else { return }
            log(incomplete ? .warning : .notice,
                "Writing workspace waits \(days.count), due \(due.count), ready \(ready.count), gaps \(gaps.count)", nil)
        }
    }

    /// A folder that couldn't be moved to the Trash, as a person is told of it.
    public struct Unmoved: Equatable, Sendable {
        /// The writing's, where its folder still says.
        public let title: String?
        public let reason: String

        public init(title: String?, reason: String) {
            (self.title, self.reason) = (title, reason)
        }
    }

    /// A server as the file records name it, and who it was reached as.
    struct Server: Hashable, Comparable {
        let source, account: String

        private var exact: [LampExactID] { [LampExactID(source), LampExactID(account)] }
        static func == (one: Self, other: Self) -> Bool { one.exact == other.exact }
        static func < (one: Self, other: Self) -> Bool { one.exact.lexicographicallyPrecedes(other.exact) }
        func hash(into hasher: inout Hasher) { hasher.combine(exact) }
    }

    let source: String
    let account: String
    let ledgerMerged: Bool
    let manifest: LampSyncLibraryManifest
    let records: LampSyncFileRecords?
    let root: URL
    /// Which folder the library was in as its database was opened.
    let opened: Library?
    let files: FileManager
    let storageKey: @Sendable (String) -> String
    /// Turns the deletion ledger to another server (`LampSyncLedgerTurn`).
    let turnLedger: @Sendable (Database, LampSyncServersMet.Place) throws -> Void

    static let version: Int64 = 3
    @TaskLocal static var beforeCommit: (@Sendable () -> Void)?
    @TaskLocal static var beforeReading: (@Sendable () -> Void)?
    @TaskLocal static var didLock: (@Sendable (LampFileLock) -> Void)?
    @TaskLocal static var afterModules: (@Sendable () -> Void)?
    @TaskLocal static var beforeMove: (@Sendable () -> Void)?
    @TaskLocal static var openingModule: (@Sendable (URL) -> Void)?
    /// The volume's device where its files' numbers can be trusted. A test
    /// answers for the volume it happens to run on.
    @TaskLocal static var trustedDevice: @Sendable (URL) -> Int64? = {
        LampSyncIdentityTrust.trustedDevice(ofVolumeAt: $0)
    }

    struct Counter: Equatable {
        let last: Int64
        let days: Int64

        /// A skipped week proves only one new day. Never lower the high
        /// water mark unless the clock is so far ahead we discard the wait.
        static func step(
            _ old: Counter?, day: Int64, proved: Bool, owner: Bool, samePair: Bool, sameRule: Bool
        ) -> Counter? {
            let start = proved ? Counter(last: day, days: 0) : nil
            guard !owner else { return nil }
            guard let old, samePair, sameRule, (0...31).contains(old.days), old.last >= 0 else { return start }
            guard proved else { return old }
            // The day is a nonnegative millisecond reading divided by 86,400,000.
            guard old.last <= day + 31 else { return start }
            guard day > old.last else { return old }
            return Counter(last: day, days: min(31, old.days + 1))
        }

        /// The last day is only over where today's check found the server's
        /// files as its list has them, and no presentation that needs the
        /// folder. Until then no other server's check can go by it either.
        /// (`Verification/SyncMerge.lean`: `workspaceDaysBorneOut`.)
        func borneOut(_ isBorneOut: Bool) -> Counter {
            isBorneOut ? self : Counter(last: last, days: min(30, days))
        }
    }

    struct Proof {
        let merged, supplied, databases, archives, archiveIDs, agreed, localCopy, clock: Bool
        let unique, deleted, free, readable: Bool

        var complete: Bool {
            merged && supplied && databases && archives && archiveIDs && agreed && localCopy && clock
                && unique && deleted && free && readable
        }

        func due(days: Int64, matches: Bool) -> Bool {
            complete && matches && days == 31
        }
    }

    /// The days counted at other servers since a pass last began at this one,
    /// and the last of them, or none yet. A day two servers count is one day,
    /// and one the clock comes back to was counted already.
    ///
    /// A day more than 31 past the last can be a clock that is wrong. It is
    /// kept `ahead`, and only a later day near it bears it out. So one reading
    /// far ahead adds nothing, and holds nothing up once it is put right.
    /// (`Verification/SyncMerge.lean`: `workspaceIdleAfter`.)
    struct Idle: Equatable {
        var days: Int64 = 0
        var last: Int64?
        var ahead: Int64?

        func counting(_ day: Int64) -> Idle {
            guard let last else { return Idle(days: days + 1, last: day) }
            guard last <= day + 31 else { return Idle(days: 0, last: day) }
            guard day > last else { return Idle(days: days, last: last) }
            if day > last + 31 {
                guard let ahead, ahead < day, day <= ahead + 31 else { return Idle(days: days, last: last, ahead: day) }
            }
            return Idle(days: days + 1, last: day)
        }

        /// The first day can be the one the pass itself ran on, so 31 of them
        /// make 30 whole days.
        /// (`Verification/SyncMerge.lean`: `workspaceServerInUse`.)
        var isInUse: Bool { days <= 31 }
    }

    /// Whether a folder could go. `others` are the days shown at the servers it
    /// waits for, 0 where it has none there. `fresh` is the check of a day that
    /// read everything and marks the day done.
    /// (`Verification/SyncMerge.lean`: `workspaceMayGo`.)
    static func mayGo(due: Bool, fresh: Bool, others: [Int64]) -> Bool {
        due && fresh && others.allSatisfy { $0 == 31 }
    }

    // A day with every folder owned has no wait row to mark its completion.
    // Keep that mark separately so a second process also skips the walk.
    static let schema = """
        CREATE TABLE IF NOT EXISTS workspace_gate_runs (
            source TEXT NOT NULL, account TEXT NOT NULL, day INTEGER NOT NULL, rule INTEGER NOT NULL,
            asked_day INTEGER,
            PRIMARY KEY (source, account)
        );
        CREATE TABLE IF NOT EXISTS workspace_waits (
            source TEXT NOT NULL, account TEXT NOT NULL, folder TEXT NOT NULL, id TEXT NOT NULL,
            present_since INTEGER, deleted_at INTEGER NOT NULL,
            last_day INTEGER NOT NULL, days INTEGER NOT NULL, rule INTEGER NOT NULL,
            folder_inode INTEGER, trash_day INTEGER,
            PRIMARY KEY (source, account, folder)
        );
        CREATE TABLE IF NOT EXISTS workspace_servers (
            source TEXT NOT NULL, account TEXT NOT NULL,
            idle_days INTEGER NOT NULL, last_day INTEGER NOT NULL, ahead_day INTEGER,
            PRIMARY KEY (source, account)
        );
        """

    /// A table from an older build gets the columns it lacks. That build goes
    /// on using it, and leaves them empty in what it writes: a wait whose
    /// folder is here then starts over.
    static func prepare(_ db: Database) throws {
        try db.execute(sql: schema)
        for (table, column) in [
            ("workspace_gate_runs", "asked_day"), ("workspace_waits", "folder_inode"), ("workspace_waits", "trash_day"),
            ("workspace_servers", "ahead_day")
        ]
        where try !db.columns(in: table).contains(where: { $0.name == column }) {
            try db.execute(sql: "ALTER TABLE \(table) ADD COLUMN \(column) INTEGER")
        }
    }

    private static func note(_ idle: Idle, at server: Server, in db: Database) throws {
        try db.execute(sql: """
            INSERT OR REPLACE INTO workspace_servers (source, account, idle_days, last_day, ahead_day)
            VALUES (?, ?, ?, ?, ?)
            """, arguments: [server.source, server.account, idle.days, idle.last ?? -1, idle.ahead])
    }

    /// A clock set back comes to days that were checked already. Set back
    /// further than a wait lasts, it had been wrong.
    static func isChecked(on day: Int64, at source: String, account: String, in db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: """
            SELECT 1 FROM workspace_gate_runs
            WHERE source = ? AND account = ? AND day BETWEEN ? AND ? AND rule = ?
            """, arguments: [source, account, day, day + 31, version]) == true
    }

    /// A pass is about to begin at this server. Trying counts as using it: a
    /// pass can fail or be stopped every day and leave neither a day nor a
    /// wait, while the server still has the writing. Nothing is written where
    /// no day has been counted since the last pass here.
    static func began(at source: String, account: String?, in queue: DatabaseQueue) throws {
        // Who it was reached as can be unknown. No day is ever counted there,
        // so a folder waits until it is no longer used.
        let server = Server(source: source, account: account ?? "")
        guard try queue.read(used)[server]?.days != 0 else { return }
        try queue.write { db in
            try note(Idle(last: used(db)[server]?.last), at: server, in: db)
        }
    }

    // Darwin may list a decomposed prefix. Normalize only the folder
    // comparison, after hashing the original ID, and probe the generated path.
    static func folderKey(_ name: String) -> LampExactID {
        #if canImport(Darwin)
        LampExactID(name.precomposedStringWithCanonicalMapping)
        #else
        LampExactID(name)
        #endif
    }

    struct Wait: FetchableRecord, Decodable {
        let source, account, folder, id: String
        let present_since: Int64?
        let deleted_at, last_day, days, rule: Int64
        /// The folder counted (`Seen`), or nil where there was none here.
        let folder_inode: Int64?
        /// The day it was last tried to be moved to the Trash, by the check at
        /// any server.
        let trash_day: Int64?
        var counter: Counter { Counter(last: last_day, days: days) }

        /// Whether it was tried today already.
        /// (`Verification/SyncMerge.lean`: `workspaceActsOn`.)
        func isLeftAlone(on day: Int64) -> Bool { trash_day.map { day <= $0 } ?? false }

        /// The day it was tried, as a count made `today` keeps it. One from a
        /// clock that was far ahead would hold the folder until that day came.
        /// Any other is over by the time that a count begun today is.
        /// (`Verification/SyncMerge.lean`: `workspaceTryKept`.)
        func trashDay(countedOn today: Int64) -> Int64? {
            trash_day.flatMap { $0 <= today + 31 ? $0 : nil }
        }
    }

    /// What was found where a folder should be. `here` is its inode, or 0 on a
    /// volume whose numbers can't be trusted to tell two folders apart.
    enum Seen: Equatable {
        case unknown, nothing, here(Int64)

        /// Whether a wait for the folder numbered `inode`, nil for none, can
        /// be this one's. One that has gone keeps its days. One that came back
        /// is a person's own doing, and starts over.
        /// (`Verification/SyncMerge.lean`: `workspaceSameFolder`.)
        func continues(_ inode: Int64?) -> Bool {
            switch self {
            case .unknown, .nothing: true
            case .here(let now): now == inode
            }
        }

        /// What to keep with a wait that was for `inode` until now.
        func noted(after inode: Int64?) -> Int64? {
            switch self {
            case .unknown: inode
            case .nothing: nil
            case .here(let now): now
            }
        }
    }

    /// Which folder a library is in, so that another put in its place isn't
    /// taken for the one whose database is open.
    struct Library: Equatable {
        private let device: Int64, inode: UInt64

        init(at root: URL) throws { (device, inode) = try LampFileIdentity(url: root).place }
    }

    struct Entry: FetchableRecord, Decodable {
        let item_key: String
        let present_since, deleted_at: Int64?
        var deleted: Bool {
            LampPersonalDeletionLedger.Entry(presentSince: present_since, deletedAt: deleted_at)
                .isDeleted(itemModified: nil)
        }
        func matches(_ wait: Wait) -> Bool {
            LampExactID.same(item_key, wait.id) && present_since == wait.present_since && deleted_at == wait.deleted_at
        }
    }

    struct Owners {
        var keys = Set<String>()
        var folders = Set<LampExactID>()

        mutating func protect(_ id: String) {
            keys.insert(LampBookMediaFiles.fileSystemKey(id))
            // An installed writing may never have had a local ledger row.
            folders.insert(LampSyncWorkspaceGate.folderKey(LampWritingWorkspaceLayout.directoryName(for: id)))
        }

        func holds(_ id: String) -> Bool {
            keys.contains(LampBookMediaFiles.fileSystemKey(id))
        }

        func holds(_ folder: LampExactID, of id: String?) -> Bool {
            folders.contains(folder) || id.map(holds) == true
        }
    }

    /// What the ledger says of the folders asked about, turned to one server.
    private struct Deletions {
        var entries: [LampExactID: Entry] = [:]
        var ambiguous = Set<LampExactID>()
        /// Those of IDs that differ only in how their letters are composed.
        /// Sync's own ledger can hold one of them, so the folder of the other
        /// would be fetched back.
        var twins = Set<LampExactID>()
        /// Writings deleted before a document of theirs was last saved.
        var awaiting: Owners?

        init(_ db: Database, of targets: Set<LampExactID>) throws {
            let ledger = try Entry.fetchCursor(db, sql: """
                SELECT item_key, present_since, deleted_at FROM personal_sync_ledger WHERE kind = ?
                """, arguments: [LampPersonalItemKind.devotional.rawValue])
            // A String is equal to its other spellings, which is what is asked.
            var spelled: [String: LampExactID] = [:]
            while let row = try ledger.next() {
                try Task.checkCancellation()
                let name = LampSyncWorkspaceGate.folderKey(LampWritingWorkspaceLayout.directoryName(for: row.item_key))
                if let twin = spelled.updateValue(name, forKey: row.item_key) { twins.formUnion([twin, name]) }
                guard targets.contains(name) else { continue }
                if entries.updateValue(row, forKey: name) != nil { ambiguous.insert(name) }
            }
            // Judged against the ledger, whose own failure is a gap already.
            guard let ids = try? LampAbsentWritings.awaiting(db) else { return }
            awaiting = Owners()
            for id in ids { awaiting?.protect(id) }
        }

        func isOnlyOne(_ name: LampExactID) -> Bool {
            entries[name] != nil && !ambiguous.contains(name) && !twins.contains(name)
        }

        func keeps(_ wait: Wait, of name: LampExactID) -> Bool {
            guard let entry = entries[name], awaiting?.holds(name, of: wait.id) != true else { return false }
            return entry.deleted && entry.matches(wait) && isOnlyOne(name)
        }
    }

    /// The deletions as the next pass at another server will have them. Many
    /// are set aside while the ledger is turned to this one, and its own are
    /// no reason to wait there. Nil where that can't be read.
    private func deletions(_ db: Database, at place: LampSyncServersMet.Place, of targets: Set<LampExactID>) throws -> Deletions? {
        var found: Deletions?
        do {
            try db.inSavepoint {
                try turnLedger(db, place)
                found = try Deletions(db, of: targets)
                return .rollback
            }
        } catch {
            try Task.checkCancellation()
            return nil
        }
        return found
    }

    fileprivate struct Installs {
        var gaps: [Gap] = []
        var writingDatabases = Set<LampExactID>()
        var owners = Owners()
        var databases = true
        var archives = true
        var archiveIDs = true
    }

    /// Retain only the last unsuccessful walk. Recheck all non-module
    /// evidence on every attempt, including owners that can cancel a wait.
    /// Cached reads can never earn a day.
    struct Attempt {
        fileprivate let day: Int64
        fileprivate let source, account: LampExactID
        fileprivate let state: [LampExactID: LampFileIdentity]
        fileprivate let installs: Installs
        fileprivate let gaps: [Gap]
    }

    private struct Retry: Error {}
    /// What could end its days today, once the server is asked.
    private struct Unasked: Error { let ending: [Wait] }

    /// Every server with a pass here since the table was made.
    private static func used(_ db: Database) throws -> [Server: Idle] {
        var used: [Server: Idle] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT * FROM workspace_servers") {
            let last: Int64 = row["last_day"]
            used[Server(source: row["source"], account: row["account"])]
                = Idle(days: row["idle_days"], last: last < 0 ? nil : last, ahead: row["ahead_day"])
        }
        return used
    }

    /// Every server known here but this one. One from before a pass there was
    /// noted has only days, waits or the records of its files to show for it,
    /// and begins as though just used.
    private func elsewhere(_ db: Database) throws -> [Server: Idle] {
        var known = try Self.used(db)
        for row in try Row.fetchAll(db, sql: """
            SELECT source, account FROM workspace_gate_runs UNION SELECT source, account FROM workspace_waits
            """) {
            let server = Server(source: row["source"], account: row["account"])
            if known[server] == nil { known[server] = Idle() }
        }
        // Records that don't say whose they are add nobody to an address where
        // somebody is known.
        let sources = Set((known.keys.map(\.source) + [source]).map(LampExactID.init))
        for (source, kept) in records?.sources ?? [:]
        where !kept.files.isEmpty && (kept.account != nil || !sources.contains(LampExactID(source))) {
            let server = Server(source: source, account: kept.account ?? "")
            if known[server] == nil { known[server] = Idle() }
        }
        return known.filter { !isHere($0.key) }
    }

    /// Those a folder here can wait for, with the folders each had files of.
    private func othersInUse(_ db: Database) throws -> [(server: Server, folders: Set<LampExactID>?)] {
        try elsewhere(db).filter(\.value.isInUse).keys.sorted().map { ($0, exchanged(with: $0)) }
    }

    private func isHere(_ server: Server) -> Bool {
        server == Server(source: source, account: account)
    }

    /// The folders each server is known to have had files of. Nil where that
    /// can't be told, which is as good as every folder: records that are lost,
    /// or any at its address that aren't this account's alone.
    private func exchanged(with server: Server) -> Set<LampExactID>? {
        guard let sources = records?.sources, let index = sources.index(forKey: server.source),
              LampExactID.same(sources[index].key, server.source),
              sources[index].value.areOnly(of: server.account) else { return nil }
        return Set(sources[index].value.files.keys.lazy.compactMap(Self.folder(of:)))
    }

    private static let prefix = LampSyncFolderLayout.writingWorkspacesDirectory + "/"

    private static func folder(of path: String) -> LampExactID? {
        guard path.utf8.starts(with: prefix.utf8) else { return nil }
        let parts = LampPath.components(path)
        return parts.count > 3 ? folderKey(parts[2]) : nil
    }

    /// `asking` is what the client is using, asked after the modules are read
    /// and right before the rows are. The caller holds the module lock.
    ///
    /// `presentations` are given once the server was asked and is as listed.
    /// Without them no folder's last day is over. Where `mayAsk`, a check that
    /// lacks nothing else says so instead, once a day.
    func count(
        _ queue: DatabaseQueue, now: Int64, attempt: inout Attempt?, presentations: Presentations?, mayAsk: Bool,
        log: LampSyncLog, asking: () async -> Set<String>?
    ) async throws -> Result {
        let day = now / 86_400_000
        var start: Start
        switch try begin(queue, now: now, day: day) {
        case .finished(let result): return result
        case .started(let found): start = found
        }
        let state = installState()
        if let last = attempt, last.day == day, last.source == LampExactID(source),
           last.account == LampExactID(account), last.state == state {
            start.ask(await asking())
            do {
                return try record(start, installs: last.installs, previous: last.gaps, presentations: presentations, in: queue)
            } catch is Retry {
                // The tentative resets rolled back. Read every module before
                // starting the transaction that can advance a wait.
            }
        }
        let installs = try readInstalls()
        Self.afterModules?()
        start.ask(await asking())
        attempt = nil
        var counted: Result
        do {
            counted = try record(
                start, installs: installs, previous: nil, presentations: presentations, mayAsk: mayAsk, in: queue)
        } catch let unasked as Unasked {
            // Nothing was counted. Written down first, so that a pass stopped
            // while it asks doesn't have the next one ask again today. And
            // a wait here that was over isn't until the server has answered,
            // or another server's check could go by it meanwhile.
            try await queue.write {
                try $0.execute(sql: """
                    INSERT INTO workspace_gate_runs (source, account, day, rule, asked_day) VALUES (?, ?, -1, ?, ?)
                    ON CONFLICT (source, account) DO UPDATE SET asked_day = excluded.asked_day
                    """, arguments: [source, account, Self.version, day])
                try $0.execute(sql: "UPDATE workspace_waits SET days = 30 WHERE source = ? AND account = ? AND days = 31",
                               arguments: [source, account])
            }
            let known = readPresentations(log)
            if unasked.ending.contains(where: { known?.hold($0) == false }) { return Result(asksTheServer: true) }
            counted = try record(start, installs: installs, previous: nil, presentations: nil, in: queue)
        }
        if let state, counted.incomplete {
            attempt = Attempt(day: day, source: LampExactID(source), account: LampExactID(account),
                              state: state, installs: installs, gaps: counted.gaps)
        }
        return counted
    }

    /// What a check knows before it reads the modules.
    private struct Start {
        let day: Int64
        let clock: Bool
        let local: Set<LampExactID>?
        /// The device the folders are on, where their numbers can be trusted.
        let device: Int64?
        let names: Set<LampExactID>
        let modules: [String]
        let agreed: Bool
        let result: Result
        var inUse: Set<String>?

        mutating func ask(_ answer: Set<String>?) { inUse = answer }
    }

    private enum Beginning { case finished(Result), started(Start) }

    private func begin(_ queue: DatabaseQueue, now: Int64, day: Int64) throws -> Beginning {
        var result = Result()
        if now < 0 { result.gaps.append(.clock) }
        if !ledgerMerged { result.gaps.append(.deletions) }
        if records == nil { result.gaps.append(.records) }

        let hasWaits = try queue.read { db in
            if now >= 0, try Self.isChecked(on: day, at: source, account: account, in: db) {
                result.alreadyChecked = true
                for wait in try Wait.fetchAll(db, sql: """
                    SELECT * FROM workspace_waits WHERE source = ? AND account = ? AND rule = ?
                    """, arguments: [source, account, Self.version]) {
                    result.days[wait.folder] = wait.days
                    if wait.days == 31 { result.due.insert(wait.folder) }
                }
                return false
            }
            return try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM workspace_waits)") == true
        }
        if result.alreadyChecked { return .finished(result) }
        let local = try? localFolders()
        if local == nil { result.gaps.append(.workspaces) }
        var names = local ?? []
        var modules: [String] = []
        var agreed = records != nil
        for member in manifest.members {
            if let folder = Self.folder(of: member.path) { names.insert(folder) }
            guard member.kind == .module(.devotionals) else { continue }
            modules.append(member.path)
            if !agrees(with: member) {
                agreed = false
                result.gaps.append(.revision(member.path))
            }
        }
        // A ledger can retain thousands of deletions with no workspace anywhere.
        guard !names.isEmpty || hasWaits else { return .finished(result) }
        let device = (try? workspacesDirectory()).flatMap { $0 }.flatMap(Self.trustedDevice)
        return .started(Start(day: day, clock: now >= 0, local: local, device: device, names: names,
                              modules: modules, agreed: agreed, result: result))
    }

    private func record(
        _ start: Start, installs: Installs, previous: [Gap]?, presentations: Presentations?, mayAsk: Bool = false,
        in queue: DatabaseQueue
    ) throws -> Result {
        try queue.write {
            try update($0, from: start, installs: installs, previous: previous, presentations: presentations, mayAsk: mayAsk)
        }
    }

    private func update(
        _ db: Database, from start: Start, installs: Installs, previous: [Gap]?, presentations: Presentations?, mayAsk: Bool
    ) throws -> Result {
        let (day, clock, local, names) = (start.day, start.clock, start.local, start.names)
        let (modules, agreed, inUse) = (start.modules, start.agreed, start.inUse)
        var result = start.result
        if inUse == nil { result.gaps.append(.holds) }
        result.gaps += installs.gaps
        var localCopy = true
        for path in modules where !hasCopy(path, installs: installs, in: db) {
            localCopy = false
            result.gaps.append(.missingModule(path))
        }
        // An owner seen under any account ends the wait for this local
        // folder everywhere. Only the active account earns a day. Another
        // server's wait goes by the deletion that is in force there.
        let saved = try Wait.fetchAll(db, sql: "SELECT * FROM workspace_waits")
        let waits = Dictionary(grouping: saved, by: { Self.folderKey($0.folder) })
        let targets = names.union(waits.keys)
        var owners = installs.owners
        for id in inUse ?? [] { owners.protect(id) }
        var rowsReadable = true
        for (sql, gap) in [
            ("SELECT id FROM personal_devotionals", Gap.writings),
            ("SELECT old_id FROM writing_file_moves UNION ALL SELECT new_id FROM writing_file_moves", .moves)
        ] {
            do {
                let rows = try String.fetchCursor(db, sql: sql)
                while let id = try rows.next() { owners.protect(id) }
            } catch {
                rowsReadable = false
                result.gaps.append(gap)
            }
        }
        // A copy can wait for a download after its documents have moved.
        do {
            for link in try LampWorkspaceCopies.incomplete(db) {
                owners.protect(link.old)
                owners.protect(link.new)
            }
        } catch {
            rowsReadable = false
            result.gaps.append(.moves)
        }
        var here: Deletions?
        do {
            here = try Deletions(db, of: targets)
        } catch {
            try Task.checkCancellation()
            result.gaps.append(.localLedger)
        }
        let ledgerReadable = here != nil
        if ledgerReadable, here?.awaiting == nil {
            rowsReadable = false
            result.gaps.append(.writings)
        }
        var deletedElsewhere: [Server: Deletions?] = [:]
        /// Nil where the deletions there can't be read.
        func isKept(_ wait: Wait, of name: LampExactID) throws -> Bool? {
            guard ledgerReadable else { return nil }
            let server = Server(source: wait.source, account: wait.account)
            if deletedElsewhere[server] == nil {
                deletedElsewhere[server] = .some(try deletions(db, at: .init(source: wait.source, account: wait.account), of: targets))
            }
            return deletedElsewhere[server]??.keeps(wait, of: name)
        }
        var daysElsewhere: [LampExactID: [Server: Int64]] = [:]
        func daysWaitedFor(_ name: LampExactID, at others: [(server: Server, folders: Set<LampExactID>?)]) -> [Int64] {
            others.filter { $0.folders?.contains(name) != false }.map { daysElsewhere[name]?[$0.server] ?? 0 }
        }
        let othersBefore = try othersInUse(db)
        var ending: [Wait] = []
        var absent: [Wait] = []
        for name in targets.sorted() {
            try Task.checkCancellation()
            let entry = here?.entries[name]
            let folder = entry.map { LampWritingWorkspaceLayout.directoryName(for: $0.item_key) } ?? name.string
            let unique = here?.isOnlyOne(name) == true
            let isTwin = here?.twins.contains(name) == true
            let seen = local == nil ? .unknown : look(at: folder, listed: local?.contains(name) == true, on: start.device)
            var old: Wait?
            for wait in waits[name] ?? [] {
                let server = Server(source: wait.source, account: wait.account)
                if isHere(server) {
                    old = wait
                } else if owners.holds(name, of: wait.id) || wait.rule != Self.version || !seen.continues(wait.folder_inode) {
                    try clear(wait, in: db)
                } else {
                    try note(seen, for: wait, in: db)
                    guard let kept = try isKept(wait, of: name) else { continue }
                    if kept { daysElsewhere[name, default: [:]][server] = wait.days } else { try clear(wait, in: db) }
                }
            }
            // Only this account's manifest can establish remote absence.
            if let old, local != nil, !names.contains(name) { absent.append(old) }
            let owned = [owners, here?.awaiting].contains { holder in
                holder?.holds(name, of: old?.id) == true || holder?.holds(name, of: entry?.item_key) == true
            }
            if owned { result.owned.insert(folder) }
            if names.contains(name) && ledgerReadable && !unique && !isTwin {
                if entry != nil { result.gaps.append(.ambiguous(folder)) }
                else if !owned { result.gaps.append(.unrecorded(folder)) }
            }
            let readable = names.contains(name) && local != nil && unique
                && (seen == .nothing || seen != .unknown && hasReadableLedger(folder))
            if local != nil && unique && !readable && names.contains(name) { result.gaps.append(.folder(folder)) }
            let proof = Proof(merged: ledgerMerged, supplied: inUse != nil,
                              databases: installs.databases, archives: installs.archives,
                              archiveIDs: installs.archiveIDs, agreed: agreed,
                              localCopy: localCopy, clock: clock, unique: unique, deleted: entry?.deleted == true,
                              free: rowsReadable && !owned, readable: readable)
            // A ledger that can't be read says nothing against the wait.
            let samePair = old.map { wait in
                guard seen.continues(wait.folder_inode) else { return false }
                guard let entry else { return !ledgerReadable }
                return unique && entry.deleted && entry.matches(wait)
            } ?? false
            let sameRule = old?.rule == Self.version
            var next = Counter.step(old?.counter, day: day, proved: proof.complete, owner: owned,
                                    samePair: samePair, sameRule: sameRule)
            // Without a folder here nothing goes, and one put back starts over.
            if let counted = next, counted.days == 31, seen != .nothing {
                next = counted.borneOut(proof.complete && old.map { presentations?.hold($0) == false } ?? false)
                // The server is asked last, where nothing else is in the way.
                if let old, case .here(let inode) = seen, inode != 0, ledgerAwaitingNothing(in: place(of: folder)) != nil,
                   daysWaitedFor(name, at: othersBefore).allSatisfy({ $0 >= 30 }) { ending.append(old) }
            }
            if let next, let entry, let deletion = entry.deleted_at {
                let matches = samePair && sameRule
                if !matches || next != old?.counter {
                    if previous != nil { throw Retry() }
                    try db.execute(sql: """
                        INSERT OR REPLACE INTO workspace_waits
                            (source, account, folder, id, present_since, deleted_at, last_day, days, rule, folder_inode, trash_day)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, arguments: [source, account, folder, entry.item_key, entry.present_since,
                                         deletion, next.last, next.days, Self.version,
                                         seen.noted(after: old?.folder_inode),
                                         old?.trashDay(countedOn: day)])
                } else if let old {
                    try note(seen, for: old, in: db)
                }
                result.days[folder] = next.days
                if proof.due(days: next.days, matches: matches) { result.due.insert(folder) }
            } else if let old, next == nil {
                try clear(old, in: db)
            }
        }
        if let previous, result.gaps != previous { throw Retry() }
        if !result.incomplete {
            if mayAsk, !ending.isEmpty, try Int64.fetchOne(db, sql: """
                SELECT asked_day FROM workspace_gate_runs WHERE source = ? AND account = ?
                """, arguments: [source, account]) != day { throw Unasked(ending: ending) }
            for wait in absent {
                try clear(wait, in: db)
                result.days[wait.folder] = nil
                result.due.remove(wait.folder)
            }
            try db.execute(sql: """
                INSERT OR REPLACE INTO workspace_gate_runs (source, account, day, rule) VALUES (?, ?, ?, ?)
                """, arguments: [source, account, day, Self.version])
            for (server, idle) in try elsewhere(db) {
                try Self.note(idle.counting(day), at: server, in: db)
            }
        }
        let fresh = previous == nil && !result.incomplete
        let others = try othersInUse(db)
        for folder in result.days.keys {
            let name = Self.folderKey(folder)
            if Self.mayGo(due: result.due.contains(folder), fresh: fresh, others: daysWaitedFor(name, at: others)) {
                result.ready.insert(folder)
            }
        }
        Self.beforeCommit?()
        try Task.checkCancellation()
        return result
    }

    /// A folder that has gone is written down, so that one put back is known
    /// for another. Nothing else about a wait changes with it.
    private func note(_ seen: Seen, for wait: Wait, in db: Database) throws {
        let inode = seen.noted(after: wait.folder_inode)
        guard inode != wait.folder_inode else { return }
        try note(inode, triedOn: wait.trash_day, for: wait, in: db)
    }

    func note(_ inode: Int64?, triedOn day: Int64?, for wait: Wait, in db: Database) throws {
        try db.execute(sql: """
            UPDATE workspace_waits SET folder_inode = ?, trash_day = ? WHERE source = ? AND account = ? AND folder = ?
            """, arguments: [inode, day, wait.source, wait.account, wait.folder])
    }

    private func clear(_ wait: Wait, in db: Database) throws {
        try db.execute(sql: "DELETE FROM workspace_waits WHERE source = ? AND account = ? AND folder = ?",
                       arguments: [wait.source, wait.account, wait.folder])
    }

    /// File records survive loss of both installed files. Require the
    /// exact server path and a current source of writing rows as well.
    private func hasCopy(_ path: String, installs: Installs, in db: Database) -> Bool {
        guard let id = LampSyncFolderLayout.remoteModuleID(of: path),
              let canonical = try? LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: id),
              LampExactID.same(path, canonical) else { return false }
        if LampExactID.same(id, LampSyncLibrarySide.remoteWritingModuleID)
            || installs.writingDatabases.contains(LampExactID(storageKey(id) + ".sqlite")) { return true }
        return (try? Bool.fetchOne(db, sql: """
            SELECT 1 FROM editable_modules WHERE id = ? COLLATE BINARY AND kind = 'devotional'
            """, arguments: [id])) == true
    }

    /// An install or a write acknowledged by the provider covers a revision.
    /// A digest alone cannot establish which revision the server named, nor
    /// can a record that may be of another account at its address.
    func agrees(with member: LampSyncLibraryManifest.Entry) -> Bool {
        guard let sources = records?.sources, let index = sources.index(forKey: source),
              LampExactID.same(sources[index].key, source),
              sources[index].value.speaks(for: member.path, of: account) else { return false }
        let files = sources[index].value.files
        guard let file = files.index(forKey: member.path), LampExactID.same(files[file].key, member.path),
              let revision = member.revision, !LampSyncConditionalWrite.token(for: revision).isEmpty,
              let recorded = files[file].value.effectiveRevision else { return false }
        return LampSyncConditionalWrite.namesSameRevision(recorded, revision)
    }

    /// The folder the writings' workspaces are in, or nil for none. Throws
    /// where a part of the way there is a link or no folder.
    func workspacesDirectory() throws -> URL? {
        var directory = root
        for part in [LampWritingWorkspace.workspacesFolder, LampWritingWorkspace.writingFolder] {
            directory.appendPathComponent(part, isDirectory: true)
            guard let type = try type(of: directory) else { return nil }
            guard type == .typeDirectory else { throw CocoaError(.fileReadUnknown) }
        }
        return directory
    }

    /// What is at the path itself, a link not followed, or nil for nothing.
    func type(of url: URL) throws -> FileAttributeType? {
        do {
            return try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType ?? .typeUnknown
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return nil }
    }

    private func localFolders() throws -> Set<LampExactID> {
        guard let directory = try workspacesDirectory() else { return [] }
        var names = Set<LampExactID>()
        for name in try files.contentsOfDirectory(atPath: directory.path) where !name.hasPrefix(".") {
            let url = directory.appendingPathComponent(name)
            let type = try? files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
            if type != .typeRegular { names.insert(Self.folderKey(name)) }
        }
        return names
    }

    private func place(of name: String) -> URL {
        root.appendingPathComponent(LampWritingWorkspace.workspacesFolder, isDirectory: true)
            .appendingPathComponent(LampWritingWorkspace.writingFolder, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    /// The volume can resolve another spelling to this folder even when its
    /// exact name was absent from the listing. Only ENOENT establishes absence.
    private func look(at name: String, listed: Bool, on device: Int64?) -> Seen {
        do {
            return try look(at: place(of: name), on: device) ?? .unknown
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return listed ? .unknown : .nothing
        } catch { return .unknown }
    }

    /// The folder itself at `url`, or nil for a link or a file. Throws where
    /// there is nothing, or nothing can be told.
    func look(at url: URL, on device: Int64?) throws -> Seen? {
        let found = try files.attributesOfItem(atPath: url.path)
        guard found[.type] as? FileAttributeType == .typeDirectory else { return nil }
        guard let device, (found[.systemNumber] as? NSNumber)?.int64Value == device,
              let inode = found[.systemFileNumber] as? NSNumber else { return .here(0) }
        return .here(inode.int64Value)
    }

    private func hasReadableLedger(_ name: String) -> Bool {
        let folder = place(of: name)
        let metadata = folder.appendingPathComponent(".lamp", isDirectory: true)
        do {
            guard try files.attributesOfItem(atPath: metadata.path)[.type] as? FileAttributeType == .typeDirectory
            else { return false }
            let file = metadata.appendingPathComponent("sync-files.json")
            guard try files.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular
            else { return false }
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return true
        } catch { return false }
        return LampWorkspaceFileLedger.loadIfUnderstood(in: folder) != nil
    }

    /// Directory times alone miss in-place repairs and SQLite sidecars.
    /// If the volume cannot distinguish replacements, always walk again.
    private func installState() -> [LampExactID: LampFileIdentity]? {
        var state: [LampExactID: LampFileIdentity] = [:]
        for part in ["Databases", "Modules"] {
            let directory = root.appendingPathComponent(part, isDirectory: true)
            guard LampWorkspaceSources.isSafeDirectory(directory),
                  LampSyncIdentityTrust.trustsIdentity(ofVolumeAt: directory),
                  let identity = try? LampFileIdentity(url: directory),
                  let names = try? files.contentsOfDirectory(atPath: directory.path) else { return nil }
            state[LampExactID(part)] = identity
            for name in names where part == "Databases" || name.hasSuffix(".lamp") {
                let file = directory.appendingPathComponent(name)
                guard let token = try? LampFileIdentity(url: file), token.device == identity.device else { return nil }
                state[LampExactID(part + "/" + name)] = token
            }
        }
        return state
    }

    private func protectWritings(in db: Database, owners: inout Owners) throws {
        let rows = try String.fetchCursor(db, sql: "SELECT id FROM devotional_entries")
        while let id = try rows.next() {
            try Task.checkCancellation()
            owners.protect(id)
        }
    }

    /// Read each file by its actual path. Even a stray database or one whose
    /// metadata names another ID can contain the only copy of a writing.
    private func readInstalls() throws -> Installs {
        var installs = Installs()
        let directory = root.appendingPathComponent("Databases", isDirectory: true)
        let modules = root.appendingPathComponent("Modules", isDirectory: true)
        func list(_ directory: URL) -> [String]? {
            guard LampWorkspaceSources.isSafeDirectory(directory) else { return nil }
            return try? files.contentsOfDirectory(atPath: directory.path)
        }
        let databases = list(directory)
        let archives = list(modules)
        installs.databases = databases != nil
        installs.archives = archives != nil
        if !installs.databases { installs.gaps.append(.databases) }
        if !installs.archives { installs.gaps.append(.archives) }
        let names = Set(databases ?? [])
        var paired: [String: String] = [:]
        for name in (archives ?? []).sorted() where name.hasSuffix(".lamp") {
            let key = name.dropLast(5)
            guard LampLibrary.isStorageKey(key) else { continue }
            if names.contains(key + ".sqlite") {
                paired[key + ".sqlite"] = name
            } else {
                installs.archives = false
                installs.gaps.append(.archive(name))
            }
        }
        for name in (databases ?? []).sorted() where name.hasSuffix(".sqlite") {
            try Task.checkCancellation()
            var writing = false
            do {
                let url = directory.appendingPathComponent(name)
                _ = try LampFileIdentity(regularFileAt: url)
                Self.openingModule?(url)
                var config = Configuration()
                config.readonly = true
                let queue = try DatabaseQueue(path: url.path, configuration: config)
                try queue.read { db in
                    let tables = try LampModuleText.tableNames(in: db)
                    if tables.contains("devotional_entries") {
                        writing = true
                        try protectWritings(in: db, owners: &installs.owners)
                    } else if tables.contains("module_format") {
                        guard let type = try String.fetchOne(db, sql: "SELECT module_type FROM module_format LIMIT 1"),
                              let kind = LampModuleKind(rawValue: type), kind != .devotional
                        else { throw LampLibraryError.unsupportedModuleSchema }
                    } else if tables.isDisjoint(with: ["translation_meta", "translations", "module_metadata",
                        "series_meta", "commentary_books", "book_modules", "plans", "quiz_modules",
                        "note_entries", "highlight_meta", "highlight_sets"]) {
                        throw LampLibraryError.unsupportedModuleSchema
                    }
                }
            } catch {
                try Task.checkCancellation()
                installs.databases = false
                installs.gaps.append(.database(name))
            }
            // An install replaces the database first. If the second rename
            // fails, the archive sync still sees can hold different writings.
            guard writing, let archive = paired[name] else { continue }
            try Task.checkCancellation()
            do {
                let url = modules.appendingPathComponent(archive)
                _ = try LampFileIdentity(regularFileAt: url)
                Self.openingModule?(url)
                try LampLibrary.readStudyDatabase(at: url, fileManager: files) { db, _ in
                    try protectWritings(in: db, owners: &installs.owners)
                }
                // Alone, the database can be from an install that failed
                // after the archive the server's records describe was lost.
                installs.writingDatabases.insert(LampExactID(name))
            } catch {
                try Task.checkCancellation()
                installs.archiveIDs = false
                installs.gaps.append(.archive(archive))
            }
        }
        return installs
    }
}
