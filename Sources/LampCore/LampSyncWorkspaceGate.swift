import Foundation
import GRDB
import LampModuleKit

/// Counts days of independent evidence. Nothing in this result authorizes
/// a later action because an owner can return as soon as the lock is released.
public struct LampSyncWorkspaceGate {
    public enum Gap: Equatable, Sendable {
        case account, lock, userDatabase, deletions, holds, clock, records
        case workspaces, databases, archives, writings, moves, localLedger
        case database(String), archive(String), revision(String)
        case ambiguous(String), unrecorded(String), folder(String)
    }

    public struct Result: Sendable {
        public internal(set) var gaps: [Gap] = []
        public internal(set) var alreadyChecked = false
        public internal(set) var owned: Set<String> = []
        public internal(set) var days: [String: Int64] = [:]
        public internal(set) var due: Set<String> = []

        func logTotals(_ log: LampSyncLog) {
            guard !alreadyChecked else { return }
            log(gaps.isEmpty ? .notice : .warning,
                "Writing workspace waits \(days.count), due \(due.count), gaps \(gaps.count)", nil)
        }
    }

    let source: String
    let account: String
    let holds: Set<String>?
    let open: Set<String>
    let ledgerMerged: Bool
    let manifest: LampSyncLibraryManifest
    let records: LampSyncFileRecords?
    let root: URL
    let files: FileManager

    static let version: Int64 = 1
    @TaskLocal static var beforeReading: (@Sendable () -> Void)?
    @TaskLocal static var afterRows: (@Sendable () -> Void)?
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
        let merged, supplied, databases, archives, agreed, clock: Bool
        let unique, deleted, free, readable: Bool

        var complete: Bool {
            merged && supplied && databases && archives && agreed && clock && unique && deleted && free && readable
        }

        func due(days: Int64, matches: Bool) -> Bool {
            complete && matches && days == 31
        }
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
        """

    // Darwin may list a decomposed prefix. Normalize only the folder
    // comparison, after hashing the original ID, and probe the generated path.
    private func folderKey(_ name: String) -> LampExactID {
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

    func count(_ db: Database, now: Int64) throws -> Result {
        var result = Result()
        let day = now / 86_400_000
        if now < 0 { result.gaps.append(.clock) }
        if !ledgerMerged { result.gaps.append(.deletions) }
        if holds == nil { result.gaps.append(.holds) }
        if records == nil { result.gaps.append(.records) }

        if now >= 0, try Bool.fetchOne(db, sql: """
            SELECT 1 FROM workspace_gate_runs WHERE source = ? AND account = ? AND day = ? AND rule = ?
            """, arguments: [source, account, day, Self.version]) == true {
            result.alreadyChecked = true
            return result
        }
        // An owner seen under any account ends the wait for this local
        // folder everywhere. Only the active account earns a day.
        let saved = try Wait.fetchAll(db, sql: "SELECT * FROM workspace_waits")
        let waits = Dictionary(grouping: saved, by: { folderKey($0.folder) })
        let local = try? localFolders()
        if local == nil { result.gaps.append(.workspaces) }
        var names = local ?? []
        var agreed = records != nil
        let prefix = LampSyncFolderLayout.writingWorkspacesDirectory + "/"
        for member in manifest.members {
            if member.path.utf8.starts(with: prefix.utf8) {
                let parts = LampPath.components(member.path)
                if parts.count > 3 { names.insert(folderKey(parts[2])) }
            }
            if member.kind == .module(.devotionals), !agrees(with: member) {
                agreed = false
                result.gaps.append(.revision(member.path))
            }
        }
        // A ledger can retain thousands of deletions with no workspace anywhere.
        let targets = names.union(waits.keys)
        guard !targets.isEmpty else { return result }

        var protected = Set(open.union(holds ?? []).map(LampBookMediaFiles.fileSystemKey))
        var rowsReadable = true
        for (sql, gap) in [
            ("SELECT id FROM personal_devotionals", Gap.writings),
            ("SELECT old_id FROM writing_file_moves UNION ALL SELECT new_id FROM writing_file_moves", .moves)
        ] {
            do {
                let rows = try String.fetchCursor(db, sql: sql)
                while let id = try rows.next() { protected.insert(LampBookMediaFiles.fileSystemKey(id)) }
            } catch {
                rowsReadable = false
                result.gaps.append(gap)
            }
        }
        var entries: [LampExactID: Entry] = [:]
        var ambiguous = Set<LampExactID>()
        var ledgerReadable = true
        do {
            let ledger = try Entry.fetchCursor(db, sql: """
                SELECT item_key, present_since, deleted_at FROM personal_sync_ledger WHERE kind = ?
                """, arguments: [LampPersonalItemKind.devotional.rawValue])
            while let row = try ledger.next() {
                try Task.checkCancellation()
                let name = folderKey(LampWritingWorkspaceLayout.directoryName(for: row.item_key))
                guard targets.contains(name) else { continue }
                if entries.updateValue(row, forKey: name) != nil { ambiguous.insert(name) }
            }
        } catch {
            try Task.checkCancellation()
            ledgerReadable = false
            result.gaps.append(.localLedger)
        }
        Self.afterRows?()
        let installs = try readInstalls(into: &protected, gaps: &result.gaps)
        let whole = result.gaps.isEmpty
        for name in targets.sorted() {
            try Task.checkCancellation()
            let entry = entries[name]
            let folder = entry.map { LampWritingWorkspaceLayout.directoryName(for: $0.item_key) } ?? name.string
            let unique = ledgerReadable && entry != nil && !ambiguous.contains(name)
            func held(_ id: String) -> Bool { protected.contains(LampBookMediaFiles.fileSystemKey(id)) }
            func unchanged(_ wait: Wait) -> Bool {
                guard let entry else { return !ledgerReadable }
                return entry.deleted && entry.matches(wait) && !ambiguous.contains(name)
            }
            var old: Wait?
            for wait in waits[name] ?? [] {
                if LampExactID.same(wait.source, source), LampExactID.same(wait.account, account) {
                    old = wait
                } else if held(wait.id) || !unchanged(wait) || wait.rule != Self.version {
                    try clear(wait, in: db)
                }
            }
            let owned = old.map { held($0.id) } == true || entry.map { held($0.item_key) } == true
            if owned { result.owned.insert(folder) }
            if ledgerReadable && !unique { result.gaps.append(entry == nil ? .unrecorded(folder) : .ambiguous(folder)) }
            let readable = names.contains(name) && local != nil && unique
                && readableFolder(folder, listed: local?.contains(name) == true)
            if unique && !readable && names.contains(name) { result.gaps.append(.folder(folder)) }
            let proof = Proof(merged: ledgerMerged, supplied: holds != nil, databases: installs.databases,
                              archives: installs.archives, agreed: agreed, clock: now >= 0,
                              unique: unique, deleted: entry?.deleted == true, free: rowsReadable && !owned, readable: readable)
            let samePair = old.map(unchanged) ?? false
            let sameRule = old?.rule == Self.version
            let next = Counter.step(old?.counter, day: day, proved: proof.complete, owner: owned,
                                    samePair: samePair, sameRule: sameRule)
            if let next, let entry, let deletion = entry.deleted_at {
                let matches = samePair && sameRule
                if !matches || next != old?.counter {
                    try db.execute(sql: """
                        INSERT OR REPLACE INTO workspace_waits
                            (source, account, folder, id, present_since, deleted_at, last_day, days, rule)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, arguments: [source, account, folder, entry.item_key, entry.present_since,
                                         deletion, next.last, next.days, Self.version])
                }
                result.days[folder] = next.days
                if proof.due(days: next.days, matches: matches) { result.due.insert(folder) }
            } else if let old, next == nil {
                try clear(old, in: db)
            }
        }
        if whole {
            try db.execute(sql: """
                INSERT OR REPLACE INTO workspace_gate_runs (source, account, day, rule) VALUES (?, ?, ?, ?)
                """, arguments: [source, account, day, Self.version])
        }
        try Task.checkCancellation()
        return result
    }

    private func clear(_ wait: Wait, in db: Database) throws {
        try db.execute(sql: "DELETE FROM workspace_waits WHERE source = ? AND account = ? AND folder = ?",
                       arguments: [wait.source, wait.account, wait.folder])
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
            if type != .typeRegular { names.insert(folderKey(name)) }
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
        guard LampWorkspaceSources.isSafeDirectory(metadata),
              (try? LampFileIdentity(regularFileAt: metadata.appendingPathComponent("sync-files.json"))) != nil,
              let ledger = LampWorkspaceFileLedger.loadIfReadable(in: folder) else { return false }
        return ledger.formatVersion == 1
    }

    /// Read each file by its actual path. Even a stray database or one whose
    /// metadata names another ID can contain the only copy of a writing.
    private func readInstalls(
        into protected: inout Set<String>, gaps: inout [Gap]
    ) throws -> (databases: Bool, archives: Bool) {
        let directory = root.appendingPathComponent("Databases", isDirectory: true)
        let modules = root.appendingPathComponent("Modules", isDirectory: true)
        func list(_ directory: URL) -> [String]? {
            guard LampWorkspaceSources.isSafeDirectory(directory) else { return nil }
            return try? files.contentsOfDirectory(atPath: directory.path)
        }
        let databases = list(directory)
        let archives = list(modules)
        var opened = databases != nil
        var paired = archives != nil
        if !opened { gaps.append(.databases) }
        if !paired { gaps.append(.archives) }
        let names = Set(databases ?? [])
        for name in (archives ?? []).sorted() where name.hasSuffix(".lamp") {
            let key = name.dropLast(5)
            if LampLibrary.isStorageKey(key), !names.contains(key + ".sqlite") {
                paired = false
                gaps.append(.archive(name))
            }
        }
        for name in (databases ?? []).sorted() where name.hasSuffix(".sqlite") {
            try Task.checkCancellation()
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
                        let rows = try String.fetchCursor(db, sql: "SELECT id FROM devotional_entries")
                        while let id = try rows.next() { protected.insert(LampBookMediaFiles.fileSystemKey(id)) }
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
                opened = false
                gaps.append(.database(name))
            }
        }
        return (opened, paired)
    }
}
