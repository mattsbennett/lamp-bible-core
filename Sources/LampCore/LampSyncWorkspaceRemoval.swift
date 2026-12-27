import Foundation
import GRDB
import LampModuleKit

/// Moves the folders a day's check named `ready` to the Trash, and nothing
/// else: the server's copies stay, and a folder of which there is only that
/// copy is passed over.
///
/// It runs in the check itself, under the module lock the check was made
/// under. What can have changed since is asked once more, and where anything
/// can't be told the folder stays until the next day's check.
extension LampSyncWorkspaceGate {
    /// Puts a folder in the Trash with one move, or throws with it still in
    /// its place. Never deletes, and never copies.
    public typealias Trash = @Sendable (URL) throws -> Void

    enum Removal: String { case nothing, move }

    /// What becomes of one folder. `unused` and `unpresented` are false where
    /// that can't be told, and `here` where the folder isn't the one counted.
    /// (`Verification/SyncMerge.lean`: `workspaceRemoval`.)
    static func removal(ready: Bool, unused: Bool, deleted: Bool, unpresented: Bool, here: Bool) -> Removal {
        ready && unused && deleted && unpresented && here ? .move : .nothing
    }

    /// A folder that could go: all that is read of it before the main actor is
    /// asked for, so that little is left to do there.
    private struct Candidate {
        let wait: Wait
        let folder: URL
        let ledger: Ledger
    }

    /// Which file a folder's list of what sync did there was in, if any.
    struct Ledger: Equatable {
        let file: LampFileIdentity?
    }

    /// None is tried twice on one `day`, whichever server's check it was.
    /// `presentations` are those the count went by, and without them no folder
    /// that is here was named.
    ///
    /// `asking` is what the client is using. It is asked on the main actor,
    /// where whatever would use a writing says so first, and the move is made
    /// before that actor is let go.
    func remove(
        _ result: inout Result, on day: Int64, in queue: DatabaseQueue, asking: @MainActor @Sendable () -> Set<String>?,
        presentations: Presentations?, log: LampSyncLog, to trash: @escaping Trash
    ) async {
        var kept = 0
        defer {
            if !result.moved.isEmpty || !result.unmoved.isEmpty || kept > 0 {
                log(result.unmoved.isEmpty ? .notice : .warning, """
                    Deleted writings' folders moved to the Trash \(result.moved.count), \
                    not movable \(result.unmoved.count), kept \(kept)
                    """, nil)
            }
        }
        let ready = result.ready
        guard !ready.isEmpty, let presentations else { return }
        var candidates: [Candidate] = []
        let device: Int64
        do {
            let folders = try localFolderURLs()
            for wait in try overWaits(queue) where ready.contains(wait.folder) {
                guard let folder = folders[Self.folderKey(LampWritingWorkspaceLayout.directoryName(for: wait.id))]
                else { continue }
                if !wait.isLeftAlone(on: day), let ledger = ledgerAwaitingNothing(in: folder) {
                    candidates.append(.init(wait: wait, folder: folder, ledger: ledger))
                } else {
                    kept += 1
                }
            }
            guard !candidates.isEmpty else { return }
            guard let trusted = try workspacesDirectory().flatMap(Self.trustedDevice) else {
                throw CocoaError(.featureUnsupported)
            }
            device = trusted
        } catch {
            kept = ready.count
            log(.warning, "Deleted writings' folders stay, because what they need couldn't be read", "\(error)")
            return
        }
        for candidate in candidates {
            // The pass itself says that it was stopped.
            guard !Task.isCancelled else { return }
            Self.beforeMove?()
            let (outcome, trouble) = await MainActor.run {
                move(candidate, on: device, day: day, in: queue, unused: asking(), presentations: presentations, to: trash)
            }
            if let trouble {
                log(.warning, "What became of a deleted writing's folder couldn't be written down", "\(trouble)")
            }
            let folder = candidate.wait.folder
            switch outcome {
            case .kept: kept += 1
            case .moved: result.moved.insert(folder)
            case .unseen(let error):
                log(.warning, "Whether a deleted writing's folder went to the Trash couldn't be seen", "\(error)")
            case .failed(let error):
                let reason = error.map { ($0 as NSError).localizedFailureReason ?? $0.localizedDescription }
                result.unmoved[folder] = Unmoved(
                    title: try? Self.title(ofWorkspace: candidate.folder),
                    reason: reason ?? "The folder is still in its place.")
                log(.warning, "A deleted writing's folder couldn't be moved to the Trash",
                    error.map { "\($0)" } ?? folder)
            }
        }
    }

    /// The writing's title, by the draft kept in its folder.
    static func title(ofWorkspace workspace: URL) throws -> String? {
        let draft = workspace.appendingPathComponent(LampWritingWorkspace.draftFilename)
        _ = try LampFileIdentity(regularFileAt: draft)
        let handle = try FileHandle(forReadingFrom: draft)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 64 * 1024) ?? Data()
        return LampWritingWorkspace.title(ofDraft: String(decoding: data, as: UTF8.self))
    }

    /// `unseen` is a move that nothing can be told of afterwards.
    private enum Outcome { case kept, moved, failed(Error?), unseen(Error) }

    /// Every server's wait is told that the folder went, in a transaction of
    /// its own, before it does. Lamp can be stopped right after the move, and
    /// a folder found there again is then known for one put back. Only a
    /// folder that is seen to be there still is put in the waits again. The
    /// day stays in them, so that no other server's check tries it that day.
    ///
    /// The transaction around the move holds off a save for this writing made
    /// by another process: it is recorded first and keeps the folder, or finds
    /// it gone.
    ///
    /// Gives any error of the database's too. It can come after the move.
    @MainActor
    private func move(
        _ candidate: Candidate, on device: Int64, day: Int64, in queue: DatabaseQueue, unused inUse: Set<String>?,
        presentations: Presentations, to trash: Trash
    ) -> (Outcome, Error?) {
        let wait = candidate.wait
        func isToMove(_ db: Database) throws -> Bool {
            try Self.removal(
                ready: true, unused: inUse.map { !Self.holds($0, wait) } == true,
                deleted: isStillDeleted(wait, in: db),
                unpresented: presentations.areAsRead(by: self) && !presentations.hold(wait),
                here: isTheOneCounted(candidate, on: device)) == .move
        }
        var outcome = Outcome.kept
        do {
            let waits = try queue.write { db in
                guard try isToMove(db) else { return [Wait]() }
                let waits = try Wait.fetchAll(db, sql: "SELECT * FROM workspace_waits")
                    .filter { Self.folderKey($0.folder) == Self.folderKey(wait.folder) }
                for each in waits { try note(nil, triedOn: day, for: each, in: db) }
                return waits
            }
            guard !waits.isEmpty else { return (.kept, nil) }
            try queue.write { db in
                func takeBack() throws {
                    for each in waits { try note(each.folder_inode, triedOn: day, for: each, in: db) }
                }
                // Written again to have the lock before anything is asked.
                try note(nil, triedOn: day, for: wait, in: db)
                guard try isToMove(db) else { return try takeBack() }
                var failure: Error?
                do { try trash(candidate.folder) } catch { failure = error }
                // Told by the folder, whatever the move said of itself. What
                // is in its place by now can be another.
                let left: Seen?
                do { left = try look(at: candidate.folder, on: device) } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
                    left = .nothing
                } catch {
                    outcome = failure.map { .failed($0) } ?? .unseen(error)
                    return
                }
                guard left == wait.folder_inode.map(Seen.here) else { outcome = .moved; return }
                outcome = .failed(failure)
                try takeBack()
            }
        } catch {
            return (outcome, error)
        }
        return (outcome, nil)
    }

    /// Whether the folder is still the one whose days were counted, in the
    /// library whose database is open, with no link on the way. Never where
    /// the volume can't tell two folders apart.
    private func isTheOneCounted(_ candidate: Candidate, on device: Int64) throws -> Bool {
        guard let opened, try Library(at: root) == opened, try workspacesDirectory() != nil,
              case .here(let inode) = try look(at: candidate.folder, on: device), inode != 0,
              inode == candidate.wait.folder_inode else { return false }
        return try ledger(in: candidate.folder) == candidate.ledger
    }

    private static func holds(_ ids: some Sequence<String>, _ wait: Wait) -> Bool {
        var owners = Owners()
        for id in ids { owners.protect(id) }
        return owners.holds(folderKey(wait.folder), of: wait.id)
    }

    /// The waits that are over at this server.
    private func overWaits(_ queue: DatabaseQueue) throws -> [Wait] {
        try queue.read { db in
            try Wait.fetchAll(db, sql: """
                SELECT * FROM workspace_waits WHERE source = ? AND account = ? AND rule = ? AND days = 31
                ORDER BY folder
                """, arguments: [source, account, Self.version])
        }
    }

    /// Whether the writing is still gone, by the deletion that was counted.
    private func isStillDeleted(_ wait: Wait, in db: Database) throws -> Bool {
        var owners = try String.fetchAll(db, sql: """
            SELECT id FROM personal_devotionals
            UNION ALL SELECT old_id FROM writing_file_moves UNION ALL SELECT new_id FROM writing_file_moves
            """)
        for link in try LampWorkspaceCopies.incomplete(db) { owners += [link.old, link.new] }
        owners += try LampAbsentWritings.awaiting(db)
        let entry = try Entry.fetchOne(db, sql: """
            SELECT item_key, present_since, deleted_at FROM personal_sync_ledger
            WHERE kind = ? AND item_key = ? COLLATE BINARY
            """, arguments: [LampPersonalItemKind.devotional.rawValue, wait.id])
        return entry?.deleted == true && entry?.matches(wait) == true && !Self.holds(owners, wait)
    }

    /// The workspaces here, by the names they are listed under: a volume can
    /// find a folder by another's name.
    private func localFolderURLs() throws -> [LampExactID: URL] {
        guard let directory = try workspacesDirectory() else { return [:] }
        return Dictionary(try files.contentsOfDirectory(atPath: directory.path).map {
            (Self.folderKey($0), directory.appendingPathComponent($0, isDirectory: true))
        }) { one, _ in one }
    }

    /// The folder's list of what sync did there. None while it says that a
    /// source was asked back and isn't here yet, or can't be read: the request
    /// is in that list alone. A source let go to the server stays there, as
    /// the person was told, and holds nothing.
    func ledgerAwaitingNothing(in folder: URL) -> Ledger? {
        guard let ledger = try? ledger(in: folder), LampWorkspaceSources.sourcesOnlyOnTheServer(
            in: [folder], acts: [.wanted], fileManager: files, load: LampWorkspaceFileLedger.loadIfUnderstood
        ).isConfirmedEmpty
        else { return nil }
        return ledger
    }

    private func ledger(in folder: URL) throws -> Ledger {
        let file = LampWorkspaceFileLedger.url(in: folder)
        return Ledger(file: try type(of: file) == nil ? nil : LampFileIdentity(regularFileAt: file))
    }

    /// Whether the presentations and writing modules on the server are those
    /// the manifest names. Another device can have sent one the manifest knows
    /// nothing of yet. The writing can be back in it, or needed by it. So it can
    /// in one listed under another spelling, or left where a deletion doesn't
    /// say of which version it was. A folder's listing has no revisions, so
    /// each file is asked for its own.
    ///
    /// Nor may there be another version of the manifest, which can have come
    /// since the pass read it. That is asked last, right before the check.
    static func isAsListed(_ store: any LampSyncRemoteStore, in manifest: LampSyncLibraryManifest) async -> Bool {
        do {
            for (folder, kind) in [(LampSyncFolderLayout.decksDirectory, LampSyncFileKind.deck),
                                   (LampSyncContentKind.devotionals.folder, .module(.devotionals))] {
                for item in try await store.list(directory: folder + "/") ?? [] where !item.isDirectory {
                    let path = folder + "/" + LampSyncLocalFiles.lastComponent(of: item.path)
                    guard LampSyncFolderLayout.kind(of: path) == kind else { continue }
                    var revision = item.revision
                    if revision == nil { revision = try await store.revision(path: path) }
                    guard let revision, let entry = manifest.entry(at: path) else { return false }
                    guard (entry.isMember ? [entry.revision] : [entry.revision, entry.deletedRevision])
                        .contains(where: { LampSyncConditionalWrite.namesSameRevision(revision, $0) }) else { return false }
                }
            }
            guard let versioned = store as? any LampSyncVersionedStore else { return true }
            return try await !versioned.hasVersions(path: LampSyncSettingsStore.path)
        } catch { return false }
    }

    func readPresentations(_ log: LampSyncLog) -> Presentations? {
        do { return try Presentations(of: self) } catch {
            log(.warning, "Deleted writings' folders stay, because the presentations couldn't be read", "\(error)")
            return nil
        }
    }

    /// The writings that presentations were made from. Their pages can be
    /// drawn from files in the writing's folder.
    struct Presentations {
        private var writings: [String] = []
        private let folder: LampFileIdentity?

        /// Throws where any can't be read whole. It could be of any writing,
        /// and so could one whose copy here isn't what the server has.
        init(of gate: LampSyncWorkspaceGate) throws {
            // Before its files are read, so that one saved since is noticed.
            folder = try Self.identity(gate)
            let directory = LampPresentationDeckSync.decksDirectory(in: gate.root)
            var digests: [LampExactID: String] = [:]
            for name in folder == nil ? [] : try gate.files.contentsOfDirectory(atPath: directory.path)
            where !name.hasPrefix(".") && LampPath.hasSuffix(".\(LampPresentationDeckSync.deckExtension)", in: name.lowercased()) {
                let file = directory.appendingPathComponent(name)
                _ = try LampFileIdentity(regularFileAt: file)
                let data = try Data(contentsOf: file)
                _ = try LampPresentationDeckStore.decodeUnvalidated(data)
                if let id = try LampPresentationDeckSync.statedWriting(in: data) { writings.append(id) }
                digests[LampSyncWorkspaceGate.folderKey(name)] = LampSyncContentRevision.digest(for: data)
            }
            for member in gate.manifest.members where member.kind == .deck {
                guard let name = LampPath.components(member.path).last,
                      let digest = digests[LampSyncWorkspaceGate.folderKey(name)], gate.agrees(with: member),
                      gate.records?.changedSinceUpload(member.path, in: gate.source, digest: digest) == false
                else { throw CocoaError(.fileReadNoSuchFile) }
            }
        }

        func hold(_ wait: Wait) -> Bool { LampSyncWorkspaceGate.holds(writings, wait) }

        /// A presentation is saved by putting a new file in the folder, which
        /// changes the folder's own dates.
        func areAsRead(by gate: LampSyncWorkspaceGate) throws -> Bool { try Self.identity(gate) == folder }

        private static func identity(_ gate: LampSyncWorkspaceGate) throws -> LampFileIdentity? {
            let directory = LampPresentationDeckSync.decksDirectory(in: gate.root)
            guard let type = try gate.type(of: directory) else { return nil }
            guard type == .typeDirectory else { throw CocoaError(.fileReadUnknown) }
            return try LampFileIdentity(url: directory)
        }
    }
}
