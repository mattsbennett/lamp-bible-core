import Foundation
import GRDB
import LampModuleKit
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A writing kept under a new ID is given a copy of its old workspace: its
/// sources, chats, versions, skill choice, decks and loose files. Its
/// documents, marks and pictures go by the move journal in
/// `LampSyncWritingFiles`.
///
/// While the link between the two IDs stands, each pass copies whatever the
/// old folder holds that wasn't copied before. So the copy never asks who is
/// using that folder. What they write later goes with a later pass. Each
/// thing is copied once, whatever becomes of the copy: one removed from the
/// new writing doesn't come back.
///
/// Nothing under the old ID is renamed or removed, here or on the server.
/// Until the first complete copy, the old ID counts as a move under way
/// (`LampLibrary.writingSweepRows`), so no sweep takes what is still to be
/// copied.
public enum LampWorkspaceCopies {
    // Kept for this device alone. No export or bundle names these tables,
    // and a library that moves no files never makes them.
    //
    // Stored again, the old writing keeps its files, and its link ends then.
    // One the person deletes before the next pass must not be copied. The
    // record of what was copied stays, so a later link brings back nothing
    // that has been removed since.
    static let schema = """
        CREATE TABLE IF NOT EXISTS writing_workspace_copies (
            old_id TEXT NOT NULL, new_id TEXT NOT NULL, complete INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (old_id, new_id)
        );
        CREATE TABLE IF NOT EXISTS copied_workspace_files (
            old_id TEXT NOT NULL, new_id TEXT NOT NULL, path TEXT NOT NULL, digest TEXT NOT NULL,
            PRIMARY KEY (old_id, new_id, path)
        );
        CREATE TRIGGER IF NOT EXISTS copied_writing_stored AFTER INSERT ON personal_devotionals BEGIN
            DELETE FROM writing_workspace_copies WHERE old_id = NEW.id;
        END;
        """

    struct Link: Equatable, Sendable {
        let old: String
        let new: String
        let complete: Bool
    }

    // MARK: The links

    /// A library from before these tables can still name the writings it
    /// rescued. Their workspaces are under the old IDs. One with the tables
    /// and no trigger can have links whose old writing was stored since.
    static func prepare(_ db: Database) throws {
        func isReady() throws -> Bool {
            try db.tableExists("writing_workspace_copies") && db.triggerExists("copied_writing_stored")
        }
        guard try !isReady() else { return }
        try db.inTransaction(.immediate) {
            db.clearSchemaCache()
            guard try !isReady() else { return .commit }
            let isNew = try !db.tableExists("writing_workspace_copies")
            try db.execute(sql: schema)
            try db.execute(sql: """
                DELETE FROM writing_workspace_copies WHERE old_id IN (SELECT id FROM personal_devotionals)
                """)
            if isNew {
                try db.execute(sql: """
                    INSERT OR IGNORE INTO writing_workspace_copies (old_id, new_id)
                        SELECT item_key, new_key FROM rescued_items WHERE kind = 'devotional'
                            AND item_key NOT IN (SELECT id FROM personal_devotionals)
                    """)
            }
            return .commit
        }
    }

    /// A second recovery adds a link beside the first. A writing that was
    /// itself a rescue passes on what it was still to be given, with the
    /// record of what it had been given, so nothing removed from it returns.
    static func record(_ db: Database, from old: String, to new: String) throws {
        guard try !isHeld(old, db) else { return }
        try db.execute(sql: """
            INSERT OR IGNORE INTO writing_workspace_copies (old_id, new_id) VALUES (:old, :new);
            INSERT OR IGNORE INTO writing_workspace_copies
                SELECT old_id, :new, complete FROM writing_workspace_copies WHERE new_id = :old;
            INSERT OR IGNORE INTO copied_workspace_files
                SELECT old_id, :new, path, digest FROM copied_workspace_files WHERE new_id = :old
            """, arguments: ["old": old, "new": new])
    }

    private static func isHeld(_ id: String, _ db: Database) throws -> Bool {
        try String.fetchOne(db, sql: "SELECT id FROM personal_devotionals WHERE id = ?", arguments: [id]) != nil
    }

    static func links(_ db: Database) throws -> [Link] {
        guard try db.tableExists("writing_workspace_copies") else { return [] }
        // As they were made, so a writing's own files go before the ones
        // it was still to be given.
        return try Row.fetchAll(db, sql: "SELECT old_id, new_id, complete FROM writing_workspace_copies ORDER BY rowid").map {
            Link(old: $0["old_id"], new: $0["new_id"], complete: $0["complete"])
        }
    }

    /// The links whose old files are still needed for a first copy.
    static func incomplete(_ db: Database) throws -> [Link] {
        try links(db).filter { try !$0.complete && isHeld($0.new, db) }
    }

    /// The old IDs a document was saved beside once its move had finished, as
    /// from a window still open on one, each with the last writing kept from
    /// it. The document belongs there. Not where another case of the old ID is
    /// held, which has the shared files.
    static func lateSaves(_ db: Database) throws -> [Link] {
        let links = try links(db)
        guard !links.isEmpty else { return [] }
        let waiting = Set(try LampAbsentWritings.awaiting(db).map(LampExactID.init))
        guard !waiting.isEmpty else { return [] }
        let held = try String.fetchAll(db, sql: "SELECT id FROM personal_devotionals")
        let ids = Set(held.map(LampExactID.init)), keys = Set(held.map(LampBookMediaFiles.fileSystemKey))
        var late: [LampExactID: Link] = [:]
        for link in links where waiting.contains(LampExactID(link.old)) && ids.contains(LampExactID(link.new))
            && !keys.contains(LampBookMediaFiles.fileSystemKey(link.old)) {
            late[LampExactID(link.old)] = link
        }
        return Array(late.values)
    }

    static func erase(_ db: Database) throws {
        guard try db.tableExists("writing_workspace_copies") else { return }
        try db.execute(sql: "DELETE FROM writing_workspace_copies; DELETE FROM copied_workspace_files")
    }

    // MARK: Copying

    struct Work: Sendable {
        let root: URL
        let queue: DatabaseQueue
        let fileManager: FileManager
        /// Nil outside a pass. Then only what no other device can have put
        /// in the new folder meanwhile is copied: chats, versions and the
        /// skill choice, which merge or keep the new writing's own.
        var manifest: LampSyncLibraryManifest?
        var syncsFiles = true
        var syncsDecks = true
        let log: LampSyncLog

        func workspace(_ id: String) -> URL {
            LampWritingWorkspace.root(libraryRootURL: root, fileManager: fileManager)
                .appendingPathComponent(LampWritingWorkspaceLayout.directoryName(for: id), isDirectory: true)
        }
    }

    /// Runs between placing a copy and recording it, with the path recorded.
    /// A test cancels here, as a quit would.
    @TaskLocal static var afterPlacing: (@Sendable (String) throws -> Void)?

    /// Copies what is new under every old ID. What fails is tried again by
    /// the next pass, and one thing that can't be copied never stops the rest.
    @LampWritingWorkspaceFiles
    static func run(_ work: Work, only: LampExactID? = nil) throws {
        let (ids, links) = try work.queue.read {
            (try String.fetchAll($0, sql: "SELECT id FROM personal_devotionals"), try Self.links($0))
        }
        let held = Set(ids.map(LampExactID.init)), heldKeys = Set(ids.map(LampBookMediaFiles.fileSystemKey))
        let decks = Decks(work)
        for link in links where only == nil || only == LampExactID(link.old) {
            // One that has gone can still be recovered under another ID, which
            // then takes over its links (`record`).
            guard held.contains(LampExactID(link.new)) else { continue }
            // Each exact ID has a workspace of its own. Decks are matched to
            // a writing by its folded ID, so they belong to one held under it.
            let ownsDecks = !heldKeys.contains(LampBookMediaFiles.fileSystemKey(link.old))
            let done = try Copier(link, work, decks: ownsDecks ? decks : nil).copyEverything()
            if work.manifest != nil, done, !link.complete {
                try work.queue.write { db in
                    try db.execute(sql: "UPDATE writing_workspace_copies SET complete = 1 WHERE old_id = ? AND new_id = ?",
                                   arguments: [link.old, link.new])
                }
            }
        }
    }

    /// The library's decks that belong to a writing, read once for all links.
    @LampWritingWorkspaceFiles
    private final class Decks {
        struct Deck {
            let file: LampPresentationDeckSync.DeckFile, id: String, writing: String
        }

        private let work: Work
        private var read: [Result<Deck, any Error>]?

        init(_ work: Work) { self.work = work }

        func all() throws -> [Result<Deck, any Error>] {
            if let read { return read }
            let store = LampPresentationDeckStore(rootURL: work.root)
            let found = try LampPresentationDeckSync.deckFiles(in: store.decksDirectoryURL, fileManager: work.fileManager)
                .compactMap { file -> Result<Deck, any Error>? in
                    do {
                        // A copy made by hand is not a deck of the writing's.
                        guard let deck = try LampPresentationDeckSync.stated(in: Data(contentsOf: file.url)),
                              store.isOwn(file.url, stating: deck.id) else { return nil }
                        return .success(Deck(
                            file: file, id: deck.id, writing: LampBookMediaFiles.fileSystemKey(deck.writingID)
                        ))
                    } catch { return .failure(error) }
                }
            read = found
            return found
        }
    }

    /// The ID a deck takes with its new writing. Another device sweeps the
    /// decks of a deleted writing by their IDs, so a copy needs its own. It
    /// is the same for every attempt.
    public static func copiedDeckID(_ id: String, to writingID: String) -> String {
        var bytes = Array(LampSyncContentRevision.digest(for: Data("\(id)\n\(writingID)".utf8)).utf8.prefix(32))
        for dash in [20, 16, 12, 8] { bytes.insert(UInt8(ascii: "-"), at: dash) }
        return String(decoding: bytes, as: UTF8.self).lowercased()
    }

    /// One link's copy. Each step answers whether it is done.
    @LampWritingWorkspaceFiles
    private final class Copier {
        let link: Link, work: Work
        let old: URL, new: URL, fm: FileManager
        let placement: LampExclusivePlacement
        /// Nil when the old decks belong to a writing held here.
        let library: Decks?
        /// Digests by path under the old folder.
        var copied: [String: String]

        init(_ link: Link, _ work: Work, decks: Decks?) throws {
            (self.link, self.work, fm, library) = (link, work, work.fileManager, decks)
            (old, new) = (work.workspace(link.old), work.workspace(link.new))
            placement = .init(stagingFolder: work.root.appendingPathComponent(
                LampLibrary.importStagingFolderName, isDirectory: true))
            copied = try work.queue.read { db in
                let rows = try Row.fetchAll(db, sql: "SELECT path, digest FROM copied_workspace_files WHERE old_id = ? AND new_id = ?",
                                            arguments: [link.old, link.new])
                return Dictionary(rows.map { ($0["path"], $0["digest"]) }, uniquingKeysWith: { $1 })
            }
        }

        func copyEverything() throws -> Bool {
            var done = true
            if work.manifest != nil {
                done = try decks()
                done = try trying { try agentDeck(libraryIsCopied: done) } && done
            }
            done = try trying {
                guard entryExists(old) else { return }
                guard isInPlace(old), LampWorkspaceSources.isSafeDirectory(old) else { throw CocoaError(.fileReadNoPermission) }
                var steps = [chats, versions, skillChoice]
                if work.manifest != nil { steps += [looseFiles, sources] }
                try each(steps) { try $0() }
            } && done
            return done
        }

        func trying(_ step: () throws -> Void) throws -> Bool {
            try Task.checkCancellation()
            do {
                try step()
                return true
            } catch let error as CancellationError {
                throw error
            } catch is Unfinished {
                return false
            } catch {
                work.log(.warning, "Could not copy everything in a rescued writing’s workspace. Sync will retry.",
                         String(describing: error))
                return false
            }
        }

        /// Some of a step failed, and has been logged.
        struct Unfinished: Error {}

        func each<T>(_ items: some Sequence<T>, _ body: (T) throws -> Void) throws {
            var done = true
            for item in items { done = try trying { try body(item) } && done }
            if !done { throw Unfinished() }
        }

        func record(_ path: String, digest: String = "") throws {
            try afterPlacing?(path)
            try work.queue.write { db in
                try db.execute(sql: "INSERT OR REPLACE INTO copied_workspace_files VALUES (?, ?, ?, ?)",
                               arguments: [link.old, link.new, path, digest])
            }
            copied[path] = digest
        }

        func isInPlace(_ url: URL) -> Bool {
            LampSyncLocalWork.isReachedWithoutALink(url, from: work.root.standardizedFileURL, fileManager: fm)
        }

        func entryExists(_ url: URL) -> Bool {
            var info = stat()
            return lstat(url.path, &info) == 0
        }

        /// A copy of a file, never over anything. The same bytes already
        /// there are an earlier attempt's.
        @discardableResult
        func place(_ source: URL, at target: URL) throws -> LampExclusivePlacement.Outcome {
            guard isInPlace(target.deletingLastPathComponent()) else { throw CocoaError(.fileWriteNoPermission) }
            return try placement.place(copyOf: source, at: target)
        }

        func place(_ data: Data, dated date: Date? = nil, at target: URL) throws {
            try fm.createDirectory(at: placement.stagingFolder, withIntermediateDirectories: true)
            let staged = placement.stagingFolder.appendingPathComponent(UUID().uuidString)
            defer { try? fm.removeItem(at: staged) }
            try data.write(to: staged)
            if let date { try fm.setAttributes([.modificationDate: date], ofItemAtPath: staged.path) }
            guard isInPlace(target.deletingLastPathComponent()) else { throw CocoaError(.fileWriteNoPermission) }
            _ = try placement.place(staged: staged, at: target)
        }

        // MARK: Decks

        func decks() throws -> Bool {
            guard let library else { return true }
            let store = LampPresentationDeckStore(rootURL: work.root), key = LampBookMediaFiles.fileSystemKey(link.old)
            return try trying {
                let deleted = try LampPresentationDeckSync.deletions(in: work.root, fileManager: fm).deletedAt
                try each(library.all()) { result in
                    let deck = try result.get(), path = "decks/\(deck.id)", id = copiedDeckID(deck.id, to: link.new)
                    guard deck.writing == key, copied[path] == nil else { return }
                    guard work.syncsDecks else { throw Unfinished() }
                    // Known to the server and not here, it was removed here.
                    if deleted[id] == nil, work.manifest?.entry(at: try LampSyncFolderLayout.deckPath(deckID: id)) == nil {
                        let data = try Data(contentsOf: deck.file.url)
                        // Another build of Lamp may read this one. It keeps
                        // its place until then. A rewrite that fails gives
                        // back what it was given.
                        let copy = LampAgentDeckFiles.Rewrite(to: link.new).deck(data)
                        guard (try? LampPresentationDeckStore.decode(data)) != nil,
                              let says = LampPresentationDeckSync.stated(in: copy),
                              says.id == id, LampExactID.same(says.writingID, link.new) else { throw Unfinished() }
                        try place(copy, dated: deck.file.modified, at: store.deckFileURL(for: id))
                    }
                    try record(path)
                }
            }
        }

        /// The deck an agent wrote names the library's deck, whose copy has
        /// another ID. So do the records that tell whether it has been
        /// imported and what was edited since. Rewritten together, they still
        /// say what they said: an imported deck isn't imported again.
        ///
        /// A pane imports the deck by its ID, over the library's copy if
        /// there is one. So that copy goes first. A library deck that can't be
        /// opened may be the one it names, unless that one has been copied.
        ///
        /// The deck goes last, because it is what an import looks for.
        func agentDeck(libraryIsCopied: Bool) throws {
            let from = old.appendingPathComponent(LampAgentDeckFiles.deck), to = new.appendingPathComponent(LampAgentDeckFiles.deck)
            guard copied[LampAgentDeckFiles.deck] == nil, isInPlace(from),
                  try LampWritingDocumentStore.regularFileIsPresent(at: from) else { return }
            if !entryExists(to) {
                let rewrite = LampAgentDeckFiles.Rewrite(to: link.new), data = try Data(contentsOf: from)
                let id = LampPresentationDeckSync.statedID(in: data), deck = rewrite.deck(data)
                guard libraryIsCopied || id.map({ copied["decks/\($0)"] != nil }) == true,
                      id.map({ copiedDeckID($0, to: link.new) }) == LampPresentationDeckSync.statedID(in: deck)
                else { throw Unfinished() }
                for (name, change) in LampAgentDeckFiles.records(rewrite) {
                    let record = old.appendingPathComponent(name), copy = new.appendingPathComponent(name)
                    guard isInPlace(record), try LampWritingDocumentStore.regularFileIsPresent(at: record) else { continue }
                    guard isInPlace(copy) else { throw CocoaError(.fileWriteNoPermission) }
                    try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try change(Data(contentsOf: record)).write(to: copy, options: .atomic)
                }
                try place(deck, at: to)
            }
            try record(LampAgentDeckFiles.deck)
        }

        // MARK: Chats, versions and the skill choice

        /// A chat still going on in the old folder grows after its copy. What
        /// is new joins the copy, unless that conversation has been cleared
        /// from the new writing.
        func chats() throws {
            let files = try LampWorkspaceSources.childFilesIfPresent(
                of: LampAgentChatTranscriptStore.directory(in: old), fileManager: fm)
            let folder = LampAgentChatTranscriptStore.directory(in: new)
            try each(files.filter { LampAgentChatTranscriptStore.isTranscriptFilename($0.lastPathComponent) }) { file in
                let data = try Data(contentsOf: file), digest = LampSyncContentRevision.digest(for: data)
                // One this build can't read stays where it is.
                guard var chat = try? LampAgentChatTranscriptStore.decode(data), !chat.messages.isEmpty else { return }
                let path = ".lamp/\(file.lastPathComponent) \(chat.conversationID?.uuidString ?? "")"
                guard copied[path] != digest else { return }
                // A provider finds a session by the folder it ran in. The
                // next message carries on from a recap instead.
                chat.sessionID = nil
                chat.sessionInstallID = nil
                let target = folder.appendingPathComponent(file.lastPathComponent)
                guard isInPlace(target) else { throw CocoaError(.fileWriteNoPermission) }
                if entryExists(target) {
                    guard let held = try? LampAgentChatTranscriptStore.decode(Data(contentsOf: target)) else {
                        // Unreadable now may be readable by the next pass.
                        _ = try Data(contentsOf: target)
                        return
                    }
                    let ids = Set(chat.messages.map(\.id)), same = held.conversationID == chat.conversationID
                    if same || copied[path] == nil || held.messages.contains(where: { ids.contains($0.id) }) {
                        let merged = same ? LampAgentChatTranscriptMerge.merge(local: held, incoming: chat)
                            : LampAgentChatTranscriptMerge.joining(chat, before: held)
                        if merged != held { try LampAgentChatTranscriptStore.encode(merged).write(to: target, options: .atomic) }
                    }
                } else if copied[path] == nil {
                    try place(LampAgentChatTranscriptStore.encode(chat), at: target)
                }
                try record(path, digest: digest)
            }
        }

        func versions() throws {
            func folder(_ workspace: URL) -> URL {
                LampAgentChatTranscriptStore.directory(in: workspace).appendingPathComponent("revisions", isDirectory: true)
            }
            guard isInPlace(folder(old)) else { return }
            try each(LampWorkspaceSources.childFilesIfPresent(of: folder(old), fileManager: fm)) { file in
                let path = ".lamp/revisions/\(file.lastPathComponent)"
                guard file.pathExtension.lowercased() == "json", copied[path] == nil else { return }
                try place(file, at: folder(new).appendingPathComponent(file.lastPathComponent))
                try record(path)
            }
        }

        /// The new writing's own choice stands. One this build can't read
        /// stays where it is.
        func skillChoice() throws {
            let path = "skill choice", choice = LampWorkspaceSkillStore.selectionURL(in: old)
            var isFolder: ObjCBool = false
            guard copied[path] == nil, isInPlace(choice),
                  fm.fileExists(atPath: choice.path, isDirectory: &isFolder), !isFolder.boolValue else { return }
            if !entryExists(LampWorkspaceSkillStore.selectionURL(in: new)) {
                let data = try Data(contentsOf: choice)
                guard LampWorkspaceSkillStore.canApplySelectionData(data) else { return }
                try LampWorkspaceSkillStore.applySelectionData(data, to: new, libraryRootURL: work.root, fileManager: fm)
            }
            try record(path)
        }

        // MARK: Loose files

        /// What an agent or the person left at the top of the folder, which
        /// no device but this one has, and messages waiting to be sent. What
        /// Lamp writes there itself is made again for the new writing. Links,
        /// hidden files and a tool's own folders are left.
        func looseFiles() throws {
            let names = try fm.contentsOfDirectory(atPath: old.path).filter { name in
                let folded = name.lowercased()
                return folded != "context" && folded != "devotional_id" && folded != LampAgentDeckFiles.deck
                    && folded != LampAgentDeckFiles.status && !LampWritingWorkspaceLayout.isDocumentName(name)
                    && !LampWritingWorkspaceLayout.generatedNames.contains(folded)
                    && !LampWritingWorkspaceLayout.isInstructionName(name)
            }
            try each(names) { try looseFile($0) }
            let chats = LampAgentChatTranscriptStore.directory(in: old)
            let queued = try LampWorkspaceSources.childFilesIfPresent(of: chats, fileManager: fm).map(\.lastPathComponent)
            try each(queued.filter { $0.hasPrefix(LampAgentChatFileNames.queuePrefix) }) { try copyOnce(".lamp/\($0)") }
        }

        func looseFile(_ path: String) throws {
            let url = old.appendingPathComponent(path), name = url.lastPathComponent
            var info = stat()
            guard name.unicodeScalars.first != ".", lstat(url.path, &info) == 0 else { return }
            switch info.st_mode & S_IFMT {
            case S_IFREG: try copyOnce(path)
            case S_IFDIR where !LampWritingWorkspaceLayout.toolFolders.contains(name):
                try each(fm.contentsOfDirectory(atPath: url.path)) { try looseFile("\(path)/\($0)") }
            default: return
            }
        }

        /// The new writing's own file of the same name stays.
        func copyOnce(_ path: String) throws {
            guard copied[path] == nil else { return }
            try place(old.appendingPathComponent(path), at: new.appendingPathComponent(path))
            try record(path)
        }

        // MARK: Sources

        /// A source held only on the server is asked for, and copied once a
        /// pass has brought it.
        func sources() throws {
            guard let manifest = work.manifest else { return }
            // Either ledger can be the only record of a source that is away.
            guard var leaving = LampWorkspaceFileLedger.loadIfReadable(in: old),
                  let arriving = LampWorkspaceFileLedger.loadIfReadable(in: new)
            else { throw LampWorkspaceFileLedger.UnreadableLedger() }
            let context = new.appendingPathComponent("context", isDirectory: true)
            lazy var taken = TakenNames(in: new, ledger: arriving, manifest: manifest)
            var done = true
            let files = try LampWorkspaceSources.workspaceFiles(in: old, fileManager: fm)
            for (key, file) in files.sorted(by: { $0.key < $1.key }) {
                guard let path = LampWorkspaceFileLedger.contextPath(forKey: key), copied["context/\(path)"] == nil else { continue }
                done = try trying {
                    guard isInPlace(context) else { throw CocoaError(.fileWriteNoPermission) }
                    let digest = try LampSyncContentRevision.digest(forFileAt: file.url)
                    let name = try freeName(for: path, digest: digest, taken: taken)
                    // Removed there since an attempt that stopped before it
                    // could record the copy.
                    if arriving.deletedAt[LampWorkspaceFileLedger.contextKey(name)] == nil
                        || entryExists(context.appendingPathComponent(name)) {
                        if case .leftAlone = try place(file.url, at: context.appendingPathComponent(name)) {
                            throw CocoaError(.fileWriteFileExists)
                        }
                        taken.insert(name)
                    }
                    try record("context/\(path)", digest: digest)
                } && done
            }
            for (path, act) in leaving.contextActs() where act != .leaving && copied["context/\(path)"] == nil {
                // The server may no longer have it to give.
                guard let member = try? LampWritingWorkspaceLayout.contextPath(folder: old.lastPathComponent, relativePath: path),
                      !LampWritingWorkspaceLayout.isToolOutput(relativePath: path),
                      manifest.entry(at: member)?.isMember == true else { continue }
                done = false
                if work.syncsFiles, !LampWorkspaceSources.destinationIsObstructed(path, inContextOf: old) {
                    leaving.noteWanted(LampWorkspaceFileLedger.contextKey(path))
                }
            }
            try leaving.save(in: old, onlyIfChanged: true)
            if !done { throw Unfinished() }
        }

        func holds(_ name: String, _ digest: String) throws -> Bool {
            guard LampWorkspaceSources.isReadableSource(name, in: new, fileManager: fm) else { return false }
            return try LampSyncContentRevision.digest(
                forFileAt: new.appendingPathComponent("context").appendingPathComponent(name)) == digest
        }

        /// The source's own name, or a numbered one where something else has
        /// it. Never over anything, and spelled as this disk spells it.
        func freeName(for path: String, digest: String, taken: TakenNames) throws -> String {
            var parts = LampPath.components(path)
            let leaf = parts.removeLast()
            var folder = new.appendingPathComponent("context", isDirectory: true), prefix = ""
            func onDisk(_ name: String) -> String? {
                let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
                let key = LampBookMediaFiles.fileSystemKey(name)
                return names.first { LampExactID.same($0, name) } ?? names.first { LampBookMediaFiles.fileSystemKey($0) == key }
            }
            func number(_ name: String, extension ext: String = "", _ choose: (String) throws -> String?) throws -> String {
                for number in 1..<10_000 {
                    let base = number == 1 ? name : "\(name) \(number)"
                    if let chosen = try choose(ext.isEmpty ? base : "\(base).\(ext)") { return chosen }
                }
                throw CocoaError(.fileWriteFileExists)
            }
            for part in parts {
                let name = try number(part) { name in
                    guard !taken.files.contains(LampBookMediaFiles.fileSystemKey(prefix + name)) else { return nil }
                    if let there = onDisk(name) {
                        return LampWorkspaceSources.isSafeDirectory(folder.appendingPathComponent(there)) ? there : nil
                    }
                    return taken.folders[LampBookMediaFiles.fileSystemKey(prefix + name)]
                        .flatMap { LampPath.components($0).last } ?? name
                }
                folder.appendPathComponent(name, isDirectory: true)
                prefix += name + "/"
            }
            let ext = (leaf as NSString).pathExtension, stem = (leaf as NSString).deletingPathExtension
            return prefix + (try number(ext.isEmpty ? leaf : stem, extension: ext) { name in
                // The same bytes are an earlier attempt's copy, or the same
                // source attached to both writings.
                if let there = onDisk(name) { return try holds(prefix + there, digest) ? there : nil }
                let key = LampBookMediaFiles.fileSystemKey(prefix + name)
                return taken.files.contains(key) || taken.folders[key] != nil ? nil : name
            })
        }
    }

    /// Names that belong to a source of the new writing which isn't on this
    /// disk: one that is away, or one another device has sent.
    private struct TakenNames {
        private(set) var files: Set<String> = []
        /// Each folder on the way to one, as it is spelled there.
        private(set) var folders: [String: String] = [:]

        init(in workspace: URL, ledger: LampWorkspaceFileLedger, manifest: LampSyncLibraryManifest) {
            for (path, act) in ledger.contextActs() where act != .leaving { insert(path) }
            for member in manifest.members {
                if let file = LampWritingWorkspaceLayout.contextFile(ofPath: member.path), file.folder == workspace.lastPathComponent {
                    insert(file.relativePath)
                }
            }
        }

        mutating func insert(_ path: String) {
            files.insert(LampBookMediaFiles.fileSystemKey(path))
            var parts = LampPath.components(path).dropLast()
            while !parts.isEmpty {
                let folder = parts.joined(separator: "/")
                folders[LampBookMediaFiles.fileSystemKey(folder)] = folder
                parts = parts.dropLast()
            }
        }
    }
}
