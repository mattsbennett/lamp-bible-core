import Foundation
import GRDB
import LampModuleKit

/// Counts days of independent evidence that nobody has a deleted writing, and
/// says which folders could go. It removes nothing, and nothing in this result
/// authorizes a later action, because an owner can return as soon as the lock
/// is released.
///
/// The days are one server's, and the folder here is the same for all of them.
/// It could go only once its days are over at this server and at every other
/// this device still uses and exchanged a file of the folder with. A server
/// counts as used until 30 days have been counted elsewhere since a pass last
/// began there, finished or not. One left behind gets no more passes, so its
/// days would never be over. Its own copy stays there.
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
    /// name any. `waitingElsewhere` are the servers a folder here still waits
    /// for, whatever this one says, and `earliest` the day its count here can
    /// be over, given a check every day. Both are for showing.
    public struct Result: Sendable {
        public internal(set) var gaps: [Gap] = []
        public internal(set) var alreadyChecked = false
        public internal(set) var owned: Set<String> = []
        public internal(set) var days: [String: Int64] = [:]
        public internal(set) var due: Set<String> = []
        public internal(set) var ready: Set<String> = []
        public internal(set) var waitingElsewhere: [String: [Server]] = [:]
        public internal(set) var earliest: [String: Date] = [:]

        fileprivate mutating func show(_ counter: Counter, of folder: String, day: Int64) {
            days[folder] = counter.days
            // Today's check can still count where the last one that did was earlier.
            let next = max(day, counter.last + 1)
            earliest[folder] = counter.days >= 31 ? nil
                : Date(timeIntervalSince1970: Double(next + 30 - counter.days) * 86_400)
        }

        fileprivate mutating func forget(_ folder: String) {
            days[folder] = nil
            earliest[folder] = nil
            waitingElsewhere[folder] = nil
            due.remove(folder)
        }

        fileprivate var incomplete: Bool {
            gaps.contains { gap in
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

    /// A server as the file records name it, and who it was reached as.
    public struct Server: Hashable, Comparable, Sendable {
        public let source, account: String

        private var exact: [LampExactID] { [LampExactID(source), LampExactID(account)] }
        public static func == (one: Self, other: Self) -> Bool { one.exact == other.exact }
        public static func < (one: Self, other: Self) -> Bool { one.exact.lexicographicallyPrecedes(other.exact) }
        public func hash(into hasher: inout Hasher) { hasher.combine(exact) }
    }

    let source: String
    let account: String
    let ledgerMerged: Bool
    let manifest: LampSyncLibraryManifest
    let records: LampSyncFileRecords?
    let root: URL
    let files: FileManager
    let storageKey: @Sendable (String) -> String
    /// Turns the deletion ledger to another server (`LampSyncLedgerTurn`).
    let turnLedger: @Sendable (Database, LampSyncServersMet.Place) throws -> Void

    static let version: Int64 = 3
    @TaskLocal static var beforeCommit: (@Sendable () -> Void)?
    @TaskLocal static var beforeReading: (@Sendable () -> Void)?
    @TaskLocal static var didLock: (@Sendable (LampFileLock) -> Void)?
    @TaskLocal static var afterModules: (@Sendable () -> Void)?
    @TaskLocal static var openingModule: (@Sendable (URL) -> Void)?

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
    /// and the last of them. A day two servers count is one day. Of the clock
    /// it asks only whether a day is later than the last, so one reading far
    /// ahead adds a single day, and holds nothing up once it is put right.
    /// (`Verification/SyncMerge.lean`: `workspaceIdleAfter`.)
    struct Idle: Equatable {
        var days: Int64 = 0
        var last: Int64 = -1

        func counting(_ day: Int64) -> Idle {
            Idle(days: day > last ? days + 1 : days, last: day)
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
            PRIMARY KEY (source, account)
        );
        CREATE TABLE IF NOT EXISTS workspace_waits (
            source TEXT NOT NULL, account TEXT NOT NULL, folder TEXT NOT NULL, id TEXT NOT NULL,
            present_since INTEGER, deleted_at INTEGER NOT NULL,
            last_day INTEGER NOT NULL, days INTEGER NOT NULL, rule INTEGER NOT NULL,
            PRIMARY KEY (source, account, folder)
        );
        CREATE TABLE IF NOT EXISTS workspace_servers (
            source TEXT NOT NULL, account TEXT NOT NULL,
            idle_days INTEGER NOT NULL, last_day INTEGER NOT NULL,
            PRIMARY KEY (source, account)
        );
        """

    private static let useOfServer = """
        INSERT INTO workspace_servers (source, account, idle_days, last_day) VALUES (?, ?, ?, ?)
        ON CONFLICT (source, account) DO UPDATE SET idle_days = excluded.idle_days, last_day = excluded.last_day
        """

    /// A pass is about to begin at this server. Trying counts as using it: a
    /// pass can fail or be stopped every day and leave neither a day nor a
    /// wait, while the server still has the writing. Nothing is written where
    /// no day has been counted since the last pass here.
    static func began(at source: String, account: String?, in queue: DatabaseQueue) throws {
        // Who it was reached as can be unknown. No day is ever counted there,
        // so a folder waits until it is no longer used.
        let account = account ?? ""
        func idle(_ db: Database) throws -> Idle? { try used(db)[Server(source: source, account: account)] }
        guard try queue.read(idle)?.days != 0 else { return }
        try queue.write { db in
            let last = try idle(db)?.last ?? Idle().last
            try db.execute(sql: useOfServer, arguments: [source, account, 0, last])
        }
    }

    // Darwin may list a decomposed prefix. Normalize only the folder
    // comparison, after hashing the original ID, and probe the generated path.
    private static func folderKey(_ name: String) -> LampExactID {
        #if canImport(Darwin)
        LampExactID(name.precomposedStringWithCanonicalMapping)
        #else
        LampExactID(name)
        #endif
    }

    private struct Wait: FetchableRecord, Decodable {
        let source, account, folder, id: String
        let present_since: Int64?
        let deleted_at, last_day, days, rule: Int64
        var counter: Counter { Counter(last: last_day, days: days) }
    }

    private struct Entry: FetchableRecord, Decodable {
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

    fileprivate struct Owners {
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
        /// Writings deleted before a document of theirs was last saved.
        var awaiting: Owners?

        init(_ db: Database, of targets: Set<LampExactID>) throws {
            let ledger = try Entry.fetchCursor(db, sql: """
                SELECT item_key, present_since, deleted_at FROM personal_sync_ledger WHERE kind = ?
                """, arguments: [LampPersonalItemKind.devotional.rawValue])
            while let row = try ledger.next() {
                try Task.checkCancellation()
                let name = LampSyncWorkspaceGate.folderKey(LampWritingWorkspaceLayout.directoryName(for: row.item_key))
                guard targets.contains(name) else { continue }
                if entries.updateValue(row, forKey: name) != nil { ambiguous.insert(name) }
            }
            // Judged against the ledger, whose own failure is a gap already.
            guard let ids = try? LampAbsentWritings.awaiting(db) else { return }
            awaiting = Owners()
            for id in ids { awaiting?.protect(id) }
        }

        func keeps(_ wait: Wait, of name: LampExactID) -> Bool {
            guard let entry = entries[name], awaiting?.holds(name, of: wait.id) != true else { return false }
            return entry.deleted && entry.matches(wait) && !ambiguous.contains(name)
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

    /// Every server with a pass here since the table was made.
    private static func used(_ db: Database) throws -> [Server: Idle] {
        var used: [Server: Idle] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT * FROM workspace_servers") {
            used[Server(source: row["source"], account: row["account"])]
                = Idle(days: row["idle_days"], last: row["last_day"])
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
        let sources = Set((known.keys.map(\.source) + [source]).map(LampExactID.init))
        for (source, kept) in records?.sources ?? [:]
        where !kept.files.isEmpty && !sources.contains(LampExactID(source)) {
            known[Server(source: source, account: kept.account ?? "")] = Idle()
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
    /// or those of another account at this address, kept under one name.
    private func exchanged(with server: Server) -> Set<LampExactID>? {
        guard let files = records?.sources[server.source]?.files, !files.isEmpty,
              !LampExactID.same(server.source, source) else { return nil }
        return Set(files.keys.lazy.compactMap(Self.folder(of:)))
    }

    private static let prefix = LampSyncFolderLayout.writingWorkspacesDirectory + "/"

    private static func folder(of path: String) -> LampExactID? {
        guard path.utf8.starts(with: prefix.utf8) else { return nil }
        let parts = LampPath.components(path)
        return parts.count > 3 ? folderKey(parts[2]) : nil
    }

    /// `asking` is what the client is using, asked after the modules are read
    /// and right before the rows are. The caller holds the module lock.
    func count(
        _ queue: DatabaseQueue, now: Int64, attempt: inout Attempt?, asking: () async -> Set<String>?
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
                return try record(start, installs: last.installs, previous: last.gaps, in: queue)
            } catch is Retry {
                // The tentative resets rolled back. Read every module before
                // starting the transaction that can advance a wait.
            }
        }
        let installs = try readInstalls()
        Self.afterModules?()
        start.ask(await asking())
        let counted = try record(start, installs: installs, previous: nil, in: queue)
        attempt = nil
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
            if now >= 0, try Bool.fetchOne(db, sql: """
                SELECT 1 FROM workspace_gate_runs WHERE source = ? AND account = ? AND day = ? AND rule = ?
                """, arguments: [source, account, day, Self.version]) == true {
                result.alreadyChecked = true
                for wait in try Wait.fetchAll(db, sql: """
                    SELECT * FROM workspace_waits WHERE source = ? AND account = ? AND rule = ?
                    """, arguments: [source, account, Self.version]) {
                    result.show(wait.counter, of: wait.folder, day: day)
                    if wait.days == 31 { result.due.insert(wait.folder) }
                }
                for other in try othersInUse(db) {
                    let done = try String.fetchAll(db, sql: """
                        SELECT folder FROM workspace_waits WHERE source = ? AND account = ? AND rule = ? AND days = 31
                        """, arguments: [other.server.source, other.server.account, Self.version]).map(Self.folderKey)
                    for folder in result.days.keys {
                        let name = Self.folderKey(folder)
                        if other.folders?.contains(name) != false, !done.contains(name) {
                            result.waitingElsewhere[folder, default: []].append(other.server)
                        }
                    }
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
        return .started(Start(day: day, clock: now >= 0, local: local, names: names, modules: modules,
                              agreed: agreed, result: result))
    }

    private func record(
        _ start: Start, installs: Installs, previous: [Gap]?, in queue: DatabaseQueue
    ) throws -> Result {
        try queue.write { try update($0, from: start, installs: installs, previous: previous) }
    }

    private func update(_ db: Database, from start: Start, installs: Installs, previous: [Gap]?) throws -> Result {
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
        var absent: [Wait] = []
        for name in targets.sorted() {
            try Task.checkCancellation()
            let entry = here?.entries[name]
            let folder = entry.map { LampWritingWorkspaceLayout.directoryName(for: $0.item_key) } ?? name.string
            let unique = entry != nil && here?.ambiguous.contains(name) == false
            var old: Wait?
            for wait in waits[name] ?? [] {
                let server = Server(source: wait.source, account: wait.account)
                if isHere(server) {
                    old = wait
                } else if owners.holds(name, of: wait.id) || wait.rule != Self.version {
                    try clear(wait, in: db)
                } else if let kept = try isKept(wait, of: name) {
                    if kept { daysElsewhere[name, default: [:]][server] = wait.days } else { try clear(wait, in: db) }
                }
            }
            // Only this account's manifest can establish remote absence.
            if let old, local != nil, !names.contains(name) { absent.append(old) }
            let owned = [owners, here?.awaiting].contains { holder in
                holder?.holds(name, of: old?.id) == true || holder?.holds(name, of: entry?.item_key) == true
            }
            if owned { result.owned.insert(folder) }
            if names.contains(name) && ledgerReadable && !unique {
                if entry != nil { result.gaps.append(.ambiguous(folder)) }
                else if !owned { result.gaps.append(.unrecorded(folder)) }
            }
            let readable = names.contains(name) && local != nil && unique
                && readableFolder(folder, listed: local?.contains(name) == true)
            if local != nil && unique && !readable && names.contains(name) { result.gaps.append(.folder(folder)) }
            let proof = Proof(merged: ledgerMerged, supplied: inUse != nil,
                              databases: installs.databases, archives: installs.archives,
                              archiveIDs: installs.archiveIDs, agreed: agreed,
                              localCopy: localCopy, clock: clock, unique: unique, deleted: entry?.deleted == true,
                              free: rowsReadable && !owned, readable: readable)
            // A ledger that can't be read says nothing against the wait.
            let samePair = old.map { wait in
                guard let entry else { return !ledgerReadable }
                return unique && entry.deleted && entry.matches(wait)
            } ?? false
            let sameRule = old?.rule == Self.version
            let next = Counter.step(old?.counter, day: day, proved: proof.complete, owner: owned,
                                    samePair: samePair, sameRule: sameRule)
            if let next, let entry, let deletion = entry.deleted_at {
                let matches = samePair && sameRule
                if !matches || next != old?.counter {
                    if previous != nil { throw Retry() }
                    try db.execute(sql: """
                        INSERT OR REPLACE INTO workspace_waits
                            (source, account, folder, id, present_since, deleted_at, last_day, days, rule)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, arguments: [source, account, folder, entry.item_key, entry.present_since,
                                         deletion, next.last, next.days, Self.version])
                }
                result.show(next, of: folder, day: day)
                if proof.due(days: next.days, matches: matches) { result.due.insert(folder) }
            } else if let old, next == nil {
                try clear(old, in: db)
            }
        }
        if let previous, result.gaps != previous { throw Retry() }
        if !result.incomplete {
            for wait in absent {
                try clear(wait, in: db)
                result.forget(wait.folder)
            }
            try db.execute(sql: """
                INSERT OR REPLACE INTO workspace_gate_runs (source, account, day, rule) VALUES (?, ?, ?, ?)
                """, arguments: [source, account, day, Self.version])
            for (server, idle) in try elsewhere(db) {
                let next = idle.counting(day)
                try db.execute(sql: Self.useOfServer, arguments: [server.source, server.account, next.days, next.last])
            }
        }
        let fresh = previous == nil && !result.incomplete
        let others = try othersInUse(db)
        for folder in result.days.keys {
            let name = Self.folderKey(folder)
            let waited = others.filter { $0.folders?.contains(name) != false }
                .map { (server: $0.server, days: daysElsewhere[name]?[$0.server] ?? 0) }
            let left = waited.filter { $0.days != 31 }.map(\.server)
            if !left.isEmpty { result.waitingElsewhere[folder] = left }
            if Self.mayGo(due: result.due.contains(folder), fresh: fresh, others: waited.map(\.days)) {
                result.ready.insert(folder)
            }
        }
        Self.beforeCommit?()
        try Task.checkCancellation()
        return result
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
    /// A digest alone cannot establish which revision the server named.
    private func agrees(with member: LampSyncLibraryManifest.Entry) -> Bool {
        guard let sources = records?.sources, let index = sources.index(forKey: source),
              LampExactID.same(sources[index].key, source) else { return false }
        let files = sources[index].value.files
        guard let file = files.index(forKey: member.path), LampExactID.same(files[file].key, member.path),
              let revision = member.revision, !LampSyncConditionalWrite.token(for: revision).isEmpty,
              let recorded = files[file].value.effectiveRevision else { return false }
        return LampSyncConditionalWrite.namesSameRevision(recorded, revision)
    }

    private func localFolders() throws -> Set<LampExactID> {
        var directory = root
        for part in [LampWritingWorkspace.workspacesFolder, LampWritingWorkspace.writingFolder] {
            directory.appendPathComponent(part, isDirectory: true)
            do {
                guard try files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory
                else { throw CocoaError(.fileReadUnknown) }
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return [] }
        }
        var names = Set<LampExactID>()
        for name in try files.contentsOfDirectory(atPath: directory.path) where !name.hasPrefix(".") {
            let url = directory.appendingPathComponent(name)
            let type = try? files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
            if type != .typeRegular { names.insert(Self.folderKey(name)) }
        }
        return names
    }

    /// The volume can resolve another spelling to this folder even when its
    /// exact name was absent from the listing. Only ENOENT establishes absence.
    private func readableFolder(_ name: String, listed: Bool) -> Bool {
        let folder = root.appendingPathComponent(LampWritingWorkspace.workspacesFolder, isDirectory: true)
            .appendingPathComponent(LampWritingWorkspace.writingFolder, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        do {
            guard try files.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory
            else { return false }
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return !listed
        } catch { return false }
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
        return LampWorkspaceFileLedger.loadIfReadable(in: folder)?.formatVersion == 1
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
