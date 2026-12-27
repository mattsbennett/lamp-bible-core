import Foundation
import GRDB
import LampModuleKit

/// Moves the folders a day's check named `ready` to the Trash, and nothing
/// else: the server's copies stay, and a folder of which there is only that
/// copy is passed over.
///
/// It runs in the check itself, under the module lock the check was made
/// under. Everything that can have changed since is asked once more, and where
/// anything can't be told the folder stays until the next day's check.
extension LampSyncWorkspaceGate {
    /// Puts a folder in the Trash with one move, or throws with it still in
    /// its place. Never deletes, and never copies.
    public typealias Trash = @Sendable (URL) throws -> Void

    enum Removal: String { case nothing, move }

    /// What becomes of one folder. `unused` and `unpresented` are false where
    /// that can't be told.
    /// (`Verification/SyncMerge.lean`: `workspaceRemoval`.)
    static func removal(ready: Bool, unused: Bool, deleted: Bool, unpresented: Bool, here: Bool) -> Removal {
        ready && unused && deleted && unpresented && here ? .move : .nothing
    }

    /// `asking` is what the client is using. It is asked on the main actor,
    /// where whatever would use a writing says so first, and the move is made
    /// before that actor is let go.
    func remove(
        _ result: inout Result, in queue: DatabaseQueue, asking: @MainActor @Sendable () -> Set<String>?,
        log: LampSyncLog, to trash: @escaping Trash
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
        guard !ready.isEmpty else { return }
        let waits: [Wait]
        let presentations: Presentations
        do {
            waits = try overWaits(queue).filter { try ready.contains($0.folder) && workspace(of: $0.id) != nil }
            guard !waits.isEmpty else { return }
            presentations = try Presentations(of: self)
        } catch {
            kept = ready.count
            log(.warning, "Deleted writings' folders stay, because what they need couldn't be read", "\(error)")
            return
        }
        for wait in waits {
            // The pass itself says that it was stopped.
            guard !Task.isCancelled else { return }
            Self.beforeMove?()
            let outcome = await MainActor.run {
                move(wait, in: queue, unused: asking(), presentations: presentations, to: trash)
            }
            switch outcome {
            case .kept: kept += 1
            case .moved: result.moved.insert(wait.folder)
            case .failed(let error):
                let reason = error.map { ($0 as NSError).localizedFailureReason ?? $0.localizedDescription }
                result.unmoved[wait.folder] = reason ?? "The folder is still in its place."
                log(.warning, "A deleted writing's folder couldn't be moved to the Trash",
                    error.map { "\($0)" } ?? wait.folder)
            }
        }
    }

    private enum Outcome { case kept, moved, failed(Error?) }

    /// One transaction holds off a save for this writing made by another
    /// process: it is recorded first and keeps the folder, or finds it gone.
    @MainActor
    private func move(
        _ wait: Wait, in queue: DatabaseQueue, unused inUse: Set<String>?,
        presentations: Presentations, to trash: Trash
    ) -> Outcome {
        var outcome = Outcome.kept
        // Whatever can't be read here leaves the folder kept.
        try? queue.write { db in
            let folder = try workspace(of: wait.id)
            let removal = Self.removal(
                ready: true, unused: inUse.map { !Self.holds($0, wait) } == true,
                deleted: try isStillDeleted(wait, in: db),
                unpresented: try presentations.stillAsRead(by: self) && !presentations.hold(wait),
                here: folder != nil)
            guard removal == .move, let folder else { return }
            var failure: Error?
            do { try trash(folder) } catch { failure = error }
            // Told by the folder, whatever the move said of itself.
            let isGone = try? type(of: folder) == nil
            outcome = isGone == true ? .moved : .failed(failure)
        }
        return outcome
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

    /// The folder a writing's ID names, where it is a folder of its own
    /// directly among the workspaces. Nil for none. Throws for a link, a file,
    /// or a way there that is one.
    private func workspace(of id: String) throws -> URL? {
        guard let directory = try workspacesDirectory() else { return nil }
        let name = Self.folderKey(LampWritingWorkspaceLayout.directoryName(for: id))
        // By the listing, since a volume can find a folder by another's name.
        guard let listed = try files.contentsOfDirectory(atPath: directory.path)
            .first(where: { Self.folderKey($0) == name }) else { return nil }
        let url = directory.appendingPathComponent(listed, isDirectory: true)
        guard try type(of: url) == .typeDirectory else { throw CocoaError(.fileReadUnknown) }
        return url
    }

    /// The writings that presentations here were made from. Their pages can be
    /// drawn from files in the writing's folder.
    private struct Presentations {
        private let read: [LampExactID: LampFileIdentity]
        private var writings: [String] = []

        /// Throws where any can't be read, or is still only on the server: it
        /// could be of any writing.
        init(of gate: LampSyncWorkspaceGate) throws {
            read = try Self.list(gate)
            for member in gate.manifest.members where member.kind == .deck {
                guard let name = LampPath.components(member.path).last,
                      read[LampSyncWorkspaceGate.folderKey(name)] != nil else { throw CocoaError(.fileReadNoSuchFile) }
            }
            let directory = LampPresentationDeckSync.decksDirectory(in: gate.root)
            for name in read.keys {
                let data = try Data(contentsOf: directory.appendingPathComponent(name.string))
                if let id = try LampPresentationDeckSync.statedWriting(in: data) { writings.append(id) }
            }
        }

        func hold(_ wait: Wait) -> Bool { LampSyncWorkspaceGate.holds(writings, wait) }

        func stillAsRead(by gate: LampSyncWorkspaceGate) throws -> Bool { try Self.list(gate) == read }

        private static func list(_ gate: LampSyncWorkspaceGate) throws -> [LampExactID: LampFileIdentity] {
            let directory = LampPresentationDeckSync.decksDirectory(in: gate.root)
            guard let type = try gate.type(of: directory) else { return [:] }
            guard type == .typeDirectory else { throw CocoaError(.fileReadUnknown) }
            var found: [LampExactID: LampFileIdentity] = [:]
            for name in try gate.files.contentsOfDirectory(atPath: directory.path)
            where !name.hasPrefix(".") && LampPath.hasSuffix(".\(LampPresentationDeckSync.deckExtension)", in: name.lowercased()) {
                found[LampSyncWorkspaceGate.folderKey(name)]
                    = try LampFileIdentity(regularFileAt: directory.appendingPathComponent(name))
            }
            return found
        }
    }
}
