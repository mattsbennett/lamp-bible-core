import Foundation
import LampModuleKit

/// Modules removed here, written down as they go.
///
/// Sync merges as a union, so a module deleted here and not recorded is
/// simply a file this client no longer has — and a member nobody holds is
/// fetched. Delete a translation and the next pass brings it back, which is
/// not a subtle failure but it is a silent one: the deletion looks as though
/// it worked until the sync runs.
///
/// Nothing else records it. A note, a writing and a highlight set each leave
/// a trace in the personal deletion ledger as they go, and a deck in its own;
/// removing a module leaves none, because a module is not a thing the library
/// tracks the life of. So it is written down at the moment it happens, which
/// is the only moment the fact exists.
///
/// Kept in a dot-prefixed file in the library root: local state, like the
/// per-path records, and skipped by `LampSyncArchive.create(from:)` so it can
/// never travel.
///
/// A file that is there and can't be read is never taken for an empty queue.
/// The next writer would save its own entry over the rest, and everything
/// waiting to go would come back. `read` and `update` throw instead and leave
/// it alone. One that reads but isn't a queue would stop sync and every
/// deletion for good, so it is set aside under another name and the queue
/// starts empty: what it held may come back once, and nothing is deleted.
///
/// A removal is for the servers that had the file from this device, or gave
/// it: those the file records name (`LampSyncFileRecords`). Another server's
/// file at that path is another file, and stays. The records forget a removed
/// file as the first server hears of it, so the names are written here.
///
/// A server is an address and an account there, as the records say whose they
/// are. Where they can't, it isn't named, and the file can come back once.
public struct LampSyncRemovedModules: Codable, Equatable, Sendable {
    public static let filename = ".lamp-sync-removed-modules.json"

    /// Remote path to when it was removed here, in milliseconds since 1970.
    /// Every one still waiting, for whichever server.
    public private(set) var removedAt: [String: Int64] = [:]

    /// Beside `removedAt`, which older builds read and write alone. One of
    /// theirs drops these, and the next pass asks the records again.
    private var servers: [String: Servers] = [:]

    private struct Servers: Codable, Equatable, Sendable {
        /// The removal these are for. For one of any other time they are void.
        var removedAt: Int64
        /// In order.
        var names: [Server]
        /// Whether a pass has asked its records. Nothing is added after that:
        /// a file the next server sends to the same path is no reason to
        /// remove it there.
        var judged: Bool

        init(removedAt: Int64, names: [Server], judged: Bool) {
            self.removedAt = removedAt
            self.names = names.reduce(into: []) { found, name in if !found.contains(name) { found.append(name) } }
                .sorted()
            self.judged = judged
        }
    }

    /// A server as the file records name it, and who this device was there.
    struct Server: Codable, Equatable, Comparable, Sendable {
        let source: String
        /// Nil where the records couldn't say, or a client has none to give.
        var account: String?

        static func == (one: Self, other: Self) -> Bool {
            LampExactID.same(one.source, other.source) && LampExactID.same(one.account, other.account)
        }

        static func < (one: Self, other: Self) -> Bool {
            LampExactID.same(one.source, other.source)
                ? LampExactID(one.account ?? "") < LampExactID(other.account ?? "")
                : LampExactID(one.source) < LampExactID(other.source)
        }
    }

    /// The server a pass is at, with every account this device has been met
    /// as at its address (`LampSyncServersMet.accounts`).
    struct Here {
        let server: Server
        let accounts: Set<LampExactID>

        init(_ source: String, account: String? = nil, accounts: Set<LampExactID> = []) {
            server = Server(source: source, account: account)
            self.accounts = accounts.union(account.map { [LampExactID($0)] } ?? [])
        }

        /// Without an account on both sides the two are the same only where
        /// there has never been a second.
        func isNamed(by name: Server) -> Bool {
            guard LampExactID.same(name.source, server.source) else { return false }
            let known = accounts.union(name.account.map { [LampExactID($0)] } ?? [])
            return LampSyncRemovedModules.isNamed(
                bySameAccount: name.account.flatMap { theirs in server.account.map { LampExactID.same(theirs, $0) } },
                hasSeveralAccounts: known.count > 1
            )
        }
    }

    /// Whether a name at this address is of the server a pass is at.
    /// `bySameAccount` is nil where either has no account.
    /// (`Verification/SyncMerge.lean`: `removalNamesServer`.)
    static func isNamed(bySameAccount: Bool?, hasSeveralAccounts: Bool) -> Bool {
        bySameAccount ?? !hasSeveralAccounts
    }

    public init() {}

    init(removedAt: [String: Int64]) {
        self.removedAt = removedAt
    }

    private enum CodingKeys: String, CodingKey { case removedAt, servers }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        removedAt = try values.decode([String: Int64].self, forKey: .removedAt)
        // Without them the removals are asked about again, not lost.
        servers = (try? values.decodeIfPresent([String: Servers].self, forKey: .servers)) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(removedAt, forKey: .removedAt)
        if !servers.isEmpty { try values.encode(servers, forKey: .servers) }
    }

    /// Nil where none are written down for the removal as it stands.
    private func servers(of path: String) -> Servers? {
        guard let removal = removedAt.index(forKey: path), let index = servers.index(forKey: path) else { return nil }
        let (key, found) = servers[index]
        return found.removedAt == removedAt[removal].value && LampExactID.same(key, removedAt[removal].key) ? found : nil
    }

    private mutating func setServers(_ found: Servers?, of path: String) {
        // Taken out first, or an equivalent spelling would keep its key.
        servers[path] = nil
        guard let found, let removal = removedAt.index(forKey: path) else { return }
        servers[removedAt[removal].key] = found
    }

    public static func url(inLibraryAt libraryRoot: URL) -> URL {
        libraryRoot.appendingPathComponent(filename)
    }

    /// The queue for showing or counting, empty where it can't be read. It
    /// can't tell that from a queue with nothing in it, so nothing that
    /// deletes, sends or keeps a file on the strength of the answer uses it:
    /// that is `read`.
    public static func load(
        fromLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> LampSyncRemovedModules {
        guard case .queue(let records) = try? contents(
            of: url(inLibraryAt: libraryRoot), fileManager: fileManager
        ) else { return LampSyncRemovedModules() }
        return records
    }

    /// The queue as it stands: empty where there is no file, and an error,
    /// with the file left as it is, where one is there and can't be read. A
    /// damaged one is set aside, as `update` does, and the queue is empty.
    ///
    /// Takes the queue's lock, so never call it from inside `update`.
    public static func read(
        fromLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws -> LampSyncRemovedModules {
        try read(fromLibraryAt: libraryRoot, settingAside: true, fileManager: fileManager)
    }

    /// Without `settingAside`, for a question that may change nothing on
    /// disk, a damaged queue is empty and stays where it is.
    static func read(
        fromLibraryAt libraryRoot: URL, settingAside: Bool, fileManager: FileManager
    ) throws -> LampSyncRemovedModules {
        queueLock.lock()
        defer { queueLock.unlock() }
        if settingAside { return try readHoldingLock(fromLibraryAt: libraryRoot, fileManager: fileManager) }
        guard case .queue(let records) = try contents(of: url(inLibraryAt: libraryRoot), fileManager: fileManager)
        else { return LampSyncRemovedModules() }
        return records
    }

    private enum Contents {
        case absent, damaged
        case queue(LampSyncRemovedModules)
    }

    /// Throws where something is at `url` and its bytes can't be had. A link
    /// or a folder is no queue of this library's, and is not looked through.
    private static func contents(of url: URL, fileManager: FileManager) throws -> Contents {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fileManager.attributesOfItem(atPath: url.path)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return .absent
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        let data = try Data(contentsOf: url)
        guard let records = try? JSONDecoder().decode(Self.self, from: data) else { return .damaged }
        return .queue(records.atFormatFourPaths())
    }

    private static func readHoldingLock(
        fromLibraryAt libraryRoot: URL, fileManager: FileManager
    ) throws -> LampSyncRemovedModules {
        let url = url(inLibraryAt: libraryRoot)
        switch try contents(of: url, fileManager: fileManager) {
        case .absent: return LampSyncRemovedModules()
        case .queue(let records): return records
        case .damaged:
            // A name of its own each time, and a move that replaces nothing,
            // so an earlier one is still there to look at. Dot-prefixed, as
            // the queue is, so it doesn't travel either.
            let aside = libraryRoot.appendingPathComponent("\(damagedPrefix)\(UUID().uuidString).json")
            try fileManager.moveItem(at: url, to: aside)
            logDamagedQueue(
                "The list of removals waiting to sync was damaged, so it was kept as "
                    + "\(aside.lastPathComponent) and a new one started. Something removed here may come back once."
            )
            return LampSyncRemovedModules()
        }
    }

    /// Moves a link or folder standing where the queue belongs out of its
    /// way, never following it, so that an erase can go on. Everywhere else
    /// one stops a sync, since what the queue held may be behind it.
    public static func setAsideWhatIsNoQueue(
        inLibraryAt libraryRoot: URL, fileManager: FileManager = .default
    ) throws {
        queueLock.lock()
        defer { queueLock.unlock() }
        let url = url(inLibraryAt: libraryRoot)
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fileManager.attributesOfItem(atPath: url.path)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return
        }
        guard attributes[.type] as? FileAttributeType != .typeRegular else { return }
        try fileManager.moveItem(
            at: url, to: libraryRoot.appendingPathComponent("\(damagedPrefix)\(UUID().uuidString).json")
        )
    }

    static let damagedPrefix = ".lamp-sync-removed-modules-damaged-"

    @TaskLocal static var logDamagedQueue: @Sendable (String) -> Void = { NSLog("%@", $0) }

    /// These removals with any recorded at bundle format 3's writing paths,
    /// `Devotionals/<id>.lamp`, carried to format 4's, `Writing/<id>.lamp`:
    /// the server's move takes the module there, and a removal still to be
    /// told must follow it, or the moved copy comes back.
    func atFormatFourPaths() -> Self {
        var moved = Self()
        for (path, time) in removedAt {
            let renamed = LampSyncFolderLayout.formatFourPath(ofFormatThree: path)
            let target = renamed.flatMap { $0 == path ? nil : $0 } ?? path
            // Removed at both paths: for the servers of either, and asked
            // about again unless both have been.
            let other = moved.removedAt[target].map { _ in moved.servers(of: target) }
            let mine = servers(of: path)
            moved.removedAt[target] = max(moved.removedAt[target] ?? .min, time)
            guard let latest = moved.removedAt[target], mine != nil || other != nil else { continue }
            moved.setServers(.init(
                removedAt: latest, names: (mine?.names ?? []) + (other??.names ?? []),
                judged: mine?.judged == true && (other.map { $0?.judged == true } ?? true)
            ), of: target)
        }
        return moved
    }

    /// Reads, changes and writes the library's queue under one lock, writing
    /// only if the change moved it.
    ///
    /// Every writer goes through here. They run on different actors — a
    /// module removed on the main actor, a source removed and tool output
    /// queued on `WritingWorkspaceFiles`, the pass's bookkeeping on the main
    /// actor — and two reading the same copy and each saving its own would
    /// lose the other's entry: a removed module or source would come back.
    /// The lock spans the read to the write, which an atomic write alone
    /// does not.
    ///
    /// Throws, changing nothing, where the queue is there and can't be read,
    /// and sets a damaged one aside (`read`).
    ///
    /// Each removal added, or made again later, is written down with the
    /// servers the saved file records name for it. The next pass adds any it
    /// knows of besides (`judge`): these can't be read, or the pass that will
    /// save one is still running.
    @discardableResult
    public static func update<Result>(
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default,
        _ change: (inout LampSyncRemovedModules) throws -> Result
    ) throws -> Result {
        // Before the queue's lock, never under it: the library reads the
        // queue inside its own transactions.
        let erased = LampLibrary.PendingErasure.read(fromLibraryAt: libraryRoot)
        return try updateNamingNone(inLibraryAt: libraryRoot, fileManager: fileManager) { records in
            let before = records
            let result = try change(&records)
            records.nameServers(since: before) {
                // Read under the lock, and only for a new removal. The file
                // has no lock of its own: a pass replaces it whole.
                guard let erased, var files = LampSyncFileRecords.readIfAvailable(
                    fromLibraryAt: libraryRoot, fileManager: fileManager
                ) else { return nil }
                erased.apply(to: &files)
                return files
            }
            return result
        }
    }

    private mutating func nameServers(since before: Self, files: () -> LampSyncFileRecords?) {
        let made = removedAt.filter { path, time in before.removedAt[path].map { time > $0 } ?? true }
        guard !made.isEmpty, let files = files() else { return }
        for (path, time) in made {
            let names = (servers(of: path)?.names ?? []) + Self.servers(holding: path, in: files)
            if !names.isEmpty { setServers(.init(removedAt: time, names: names, judged: false), of: path) }
        }
    }

    private static func servers(holding path: String, in files: LampSyncFileRecords) -> [Server] {
        files.servers(holding: path).map { Server(source: $0.source, account: $0.account) }
    }

    /// For a change that adds no removal, or says itself which server one is for.
    ///
    /// `isTheirPass` is for what the pass at a server writes down of the
    /// removals it is carrying out. Where the same ones still wait, the file
    /// keeps its date: a new one tells the client there is more to publish.
    @discardableResult
    static func updateNamingNone<Result>(
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default,
        isTheirPass: Bool = false,
        _ change: (inout LampSyncRemovedModules) throws -> Result
    ) throws -> Result {
        queueLock.lock()
        defer { queueLock.unlock() }
        let before = try readHoldingLock(fromLibraryAt: libraryRoot, fileManager: fileManager)
        var records = before
        let result = try change(&records)
        if records != before {
            let url = url(inLibraryAt: libraryRoot)
            let date = isTheirPass && records.removedAt == before.removedAt ? LampFileModification.date(of: url) : nil
            try records.save(toLibraryAt: libraryRoot, fileManager: fileManager)
            // Refused, it costs one more pass.
            if let date { try? fileManager.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        }
        return result
    }

    private static let queueLock = NSLock()

    public func save(
        toLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: Self.url(inLibraryAt: libraryRoot), options: .atomic)
    }

    /// Made again later, it is for the same servers and any the records name now.
    public mutating func record(_ path: String, at time: Int64) {
        guard let earlier = removedAt[path] else {
            removedAt[path] = time
            return
        }
        guard time > earlier else { return }
        let known = servers(of: path)
        removedAt[path] = time
        setServers(known.map { .init(removedAt: time, names: $0.names, judged: false) }, of: path)
    }

    /// A removal for the server at `source`, as `account` there. Name one
    /// only where the file is known to have passed between it and this
    /// device: named wrongly, another library's file goes. The pass does so
    /// for what it finds there, and a client for what an older store of its
    /// own had agreed with that server.
    ///
    /// One already waiting for another server then waits for both, at the
    /// later of the two times.
    public mutating func record(_ path: String, at time: Int64, for source: String, account: String? = nil) {
        let known = servers(of: path)
        let isNew = removedAt[path] == nil
        let latest = max(removedAt[path] ?? .min, time)
        removedAt[path] = latest
        setServers(.init(
            removedAt: latest, names: (known?.names ?? []) + [Server(source: source, account: account)],
            judged: known?.judged ?? isNew
        ), of: path)
    }

    /// The removals `here` may still hear of (`LampLibrary.removalsWaiting`).
    func waiting(at here: Here) -> [String: Int64] {
        removedAt.filter { path, _ in
            guard let known = servers(of: path), known.judged else { return true }
            return known.names.contains { name in
                here.isNamed(by: name) || here.server.account == nil && name.account != nil
                    && LampExactID.same(name.source, here.server.source)
            }
        }
    }

    /// Whether it is written down as just this server's.
    func isNamed(_ path: String, for source: String, account: String? = nil) -> Bool {
        servers(of: path)?.names.contains(Server(source: source, account: account)) == true
    }

    /// What a pass does with a removal (`Verification/SyncMerge.lean`:
    /// `queuedRemoval`).
    enum Fate: String { case acts, waits, dropped }

    static func fate(namedHere: Bool, namedElsewhere: Bool, judged: Bool) -> Fate {
        if namedHere { return .acts }
        return namedElsewhere || !judged ? .waits : .dropped
    }

    private func fate(of path: String, at here: Here) -> Fate {
        let known = servers(of: path)
        return Self.fate(
            namedHere: known?.names.contains(where: here.isNamed) == true,
            namedElsewhere: known?.names.contains { !here.isNamed(by: $0) } == true,
            judged: known?.judged == true
        )
    }

    /// Call at the first pass to see a removal, before it sends or fetches
    /// anything: adds the servers the pass's records name, once, and drops
    /// what is for none. An upload under way when the file was removed is
    /// recorded only as its pass ends, too late for `update`.
    ///
    /// Answers with the removals the server `here` is to hear of. Those
    /// a writing's unfinished move still needs are `kept` for a later pass:
    /// dropped, the move would queue them again at every try.
    mutating func judge(
        by files: LampSyncFileRecords, at here: Here, kept: (String) -> Bool = { _ in false }
    ) -> [String: Int64] {
        for (path, time) in removedAt where !kept(path) {
            let known = servers(of: path)
            if known?.judged != true {
                setServers(.init(
                    removedAt: time, names: (known?.names ?? []) + Self.servers(holding: path, in: files), judged: true
                ), of: path)
            }
            if fate(of: path, at: here) == .dropped { forget([path]) }
        }
        return removedAt.filter { fate(of: $0.key, at: here) == .acts }
    }

    /// The server `here` has heard of these, so they no longer wait for
    /// it: from then on its tombstone is what every device there reads. They
    /// wait for any others named. `carried` as for `forget`.
    mutating func settle(_ paths: some Sequence<String>, carried: [String: Int64], at here: Here) {
        for path in paths {
            guard let at = carried[path], let removed = removedAt[path], removed <= at,
                  let known = servers(of: path), known.names.contains(where: here.isNamed) else { continue }
            let left = known.names.filter { !here.isNamed(by: $0) }
            if left.isEmpty {
                forget([path])
            } else {
                setServers(.init(removedAt: removed, names: left, judged: known.judged), of: path)
            }
        }
    }

    /// Forgotten for every server, because the file is here again: made,
    /// picked or fetched since. A server that has heard is `settle`'s.
    ///
    /// `carried`, where given, is when each deletion the pass carried was
    /// made: a path is forgotten only if it was removed then or before, and
    /// a removal made again while the pass ran waits for the next one.
    /// Forgotten by path alone, that later removal went unrecorded, and the
    /// module came back.
    public mutating func forget(_ paths: some Sequence<String>, carried: [String: Int64]? = nil) {
        for path in paths {
            if let carried {
                guard let at = carried[path], let removed = removedAt[path], removed <= at else { continue }
            }
            removedAt[path] = nil
            servers[path] = nil
        }
    }

    /// Forgets `paths` in the library's record, writing only if that moved
    /// it. Says whether it wrote.
    ///
    /// The write has to be conditional, and the reason is not tidiness.
    /// `LampSyncLocalWork` reads this file's date — it has to, since a module
    /// removed here leaves no other trace — so rewriting it with the bytes it
    /// already held tells the client it has work to publish. The next check
    /// starts a pass, which rewrites it again: a pass every six seconds for
    /// as long as the app is open, as the Mac once did.
    ///
    /// Core now hands over only the deletions the manifest actually took
    /// (`LampSyncLibraryManifest.recordsAdeletion`), so there is usually
    /// nothing here to forget and this usually writes nothing. That is the
    /// first line and this is the second: a file the local-work reading
    /// watches is written when its content moved, and never because something
    /// asked.
    ///
    /// With no path it could forget, the queue isn't opened, so one that
    /// can't be read fails nothing.
    @discardableResult
    public static func forget(
        _ paths: some Sequence<String>,
        carried: [String: Int64]? = nil,
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws -> Bool {
        let paths = paths.filter { carried == nil || carried?[$0] != nil }
        guard !paths.isEmpty else { return false }
        return try updateNamingNone(inLibraryAt: libraryRoot, fileManager: fileManager) { records in
            let before = records
            records.forget(paths, carried: carried)
            return records != before
        }
    }

    /// As `forget` does, opens the queue only for a path it could settle and
    /// writes only if something moved.
    static func settle(
        _ paths: some Sequence<String>, carried: [String: Int64], at here: Here,
        inLibraryAt libraryRoot: URL, fileManager: FileManager = .default
    ) throws {
        let paths = paths.filter { carried[$0] != nil }
        guard !paths.isEmpty else { return }
        try updateNamingNone(inLibraryAt: libraryRoot, fileManager: fileManager, isTheirPass: true) {
            $0.settle(paths, carried: carried, at: here)
        }
    }

    /// Records a module's removal, at the path it is published under.
    @discardableResult
    public static func record(
        _ module: LampInstalledModule,
        inLibraryAt libraryRoot: URL,
        at date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> String? {
        try record(id: module.id, kind: module.kind, inLibraryAt: libraryRoot,
                   at: LampSyncSavedAt.milliseconds(date), fileManager: fileManager)
    }

    @discardableResult
    public static func record(
        _ module: LampEditableModule, inLibraryAt libraryRoot: URL,
        at time: Int64, fileManager: FileManager = .default
    ) throws -> String? {
        let stamp = removalStamp(for: module, now: time)
        return try record(id: module.id, kind: module.kind, inLibraryAt: libraryRoot, at: stamp, fileManager: fileManager)
    }

    static func removalStamp(for module: LampEditableModule, now: Int64) -> Int64 {
        // A peer holding the same record must see a deletion later than
        // its save time even if this device's clock runs behind.
        LampSyncEditableModules.stampRecord(now: now, held: module.renamedAt) ?? .max
    }

    /// Records a removal, and answers with what puts the queue back as it
    /// was, for a module that then couldn't be removed.
    static func recordForRemoval(
        of module: LampInstalledModule, inLibraryAt libraryRoot: URL, at date: Date, fileManager: FileManager
    ) throws -> () throws -> Void {
        guard let path = queuedPath(id: module.id, kind: module.kind) else { return {} }
        let (earlier, servers, recorded) = try update(inLibraryAt: libraryRoot, fileManager: fileManager) { records in
            let earlier = records.removedAt[path], servers = records.servers(of: path)
            records.record(path, at: LampSyncSavedAt.milliseconds(date))
            return (earlier, servers, records.removedAt[path])
        }
        return {
            try updateNamingNone(inLibraryAt: libraryRoot, fileManager: fileManager) { records in
                // Another removal recorded since stays.
                guard records.removedAt[path] == recorded else { return }
                records.removedAt[path] = earlier
                records.setServers(servers, of: path)
            }
        }
    }

    private static func queuedPath(id: String, kind: LampModuleKind) -> String? {
        guard let path = try? LampSyncFolderLayout.modulePath(
            kind: LampSyncContentKind(kind), moduleID: id
        ), LampSyncLocalDeletion.target(of: path).isAllowed else { return nil }
        return path
    }

    static func record(
        id: String, kind: LampModuleKind, inLibraryAt libraryRoot: URL, at time: Int64, fileManager: FileManager
    ) throws -> String? {
        guard let path = queuedPath(id: id, kind: kind) else { return nil }
        // Refused by core's rule, which is the same rule every client's
        // `deleteLocally` answers to. Recording a deletion no client carries
        // out is how an imported module whose ID is `notes` would tombstone
        // the file every note lives in.
        try update(inLibraryAt: libraryRoot, fileManager: fileManager) { records in
            records.record(path, at: time)
        }
        return path
    }
}

/// Removing tool output from a writing's sources, on the workspaces' owner.
public extension LampSyncRemovedModules {
    /// Queues for removal every member that is a tool's output under a
    /// writing's sources (`LampWritingWorkspaceLayout.isToolOutput`) and is
    /// not queued for the server at `source` yet, as a reader's removal of it
    /// would be. Such files are
    /// no longer gathered (`decisions/0023`), and a member left on the server
    /// with nothing here would be planned as a download on every pass.
    ///
    /// Written only when something was added: this file's date is what tells
    /// a client it has work to publish, and rewriting it on every pass is how
    /// the Mac once synced every six seconds. Returns what was added.
    ///
    /// Dated past the member's own write, however this device's clock reads: a
    /// deletion dated before the write it means to remove loses to it, and
    /// the file would be fetched instead of removed.
    ///
    /// On `LampWritingWorkspaceFiles`, as the reader's own removals are queued,
    /// so neither overwrites the other's entry.
    @discardableResult
    @LampWritingWorkspaceFiles
    static func queueToolOutput(
        amongMembers members: [(path: String, presentSince: Int64?)],
        from source: String,
        account: String? = nil,
        inLibraryAt libraryRoot: URL,
        at date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> [String] {
        // Offloaded or not: tool output is not a source, and nothing under
        // it is kept for an act. None is gathered or offloaded any more, and
        // keeping one an older build had offloaded cost two review rounds a
        // check that could delete the wrong copy (`decisions/0023`).
        let toolOutput = members.filter { member in
            LampWritingWorkspaceLayout.contextFile(ofPath: member.path).map {
                LampWritingWorkspaceLayout.isToolOutput(relativePath: $0.relativePath)
            } ?? false
        }
        guard !toolOutput.isEmpty else { return [] }
        let now = Int64(date.timeIntervalSince1970 * 1_000)
        return try updateNamingNone(inLibraryAt: libraryRoot, fileManager: fileManager) { records in
            let fresh = toolOutput.filter { !records.isNamed($0.path, for: source, account: account) }.sorted { $0.path < $1.path }
            for member in fresh {
                records.record(
                    member.path, at: max(now, (member.presentSince ?? .min) &+ 1), for: source, account: account
                )
            }
            return fresh.map(\.path)
        }
    }
}
