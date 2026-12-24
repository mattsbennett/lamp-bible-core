import Foundation
import GRDB
import LampModuleKit

/// Whose save a write of a file beside a writing is. Only the person's own
/// save, made through that writing's editor or Files sheet, says the writing
/// was still wanted. An agent's write, a download, a copy sync makes, a move,
/// an import and bytes put back after a failure name no saver.
public struct LampDocumentSaver: Sendable {
    let writingID: String
    let libraryRoot: URL
    public let patience: TimeInterval

    /// The person saved, beside `writingID`, in the library at `root`.
    ///
    /// `patience` is how long each of two attempts waits for someone else's
    /// write to the library. Zero never waits, for a save the main thread
    /// stands still for: a library busy at that moment gives `notRecorded`,
    /// to retry away from it.
    public static func person(
        writingID: String, inLibraryAt root: URL, waitingUpTo patience: TimeInterval = 1
    ) -> Self {
        Self(writingID: writingID, libraryRoot: root, patience: patience)
    }

    /// Records the save, writes, and records it again. This is the only way
    /// a saver reaches a file, so the order cannot be got wrong by a caller.
    /// Recorded first, a deletion from another device applied before the
    /// bytes land finds the save and leaves the writing alone. A write that
    /// then fails leaves a writing that may come back for nothing, which can
    /// be deleted again.
    ///
    /// Recorded after, the save is known to whoever looked for `file` before
    /// it was there and stopped waiting for it. Both take the library's
    /// write lock, so the look either sees the file or comes before this.
    /// The second answer is the one that holds.
    ///
    /// The bytes never wait on the record. Where it can't be made they are
    /// written, and the outcome says so.
    ///
    /// Called inside the file's own lock, once the bytes are known to differ
    /// and nothing refuses the write.
    func saving<Written>(to file: URL, _ write: () throws -> Written) rethrows -> (Written, LampDocumentSaveOutcome) {
        let savedAt = LampLibrary.nowMilliseconds()
        let database = try? LampDocumentSaveFate.connection(inLibraryAt: libraryRoot, waitingUpTo: patience)
        _ = try? database?.write { try LampDocumentSaveFate.settle($0, writingID, at: savedAt, writtenTo: nil) }
        Self.betweenRecordAndWrite?()
        let written = try write()
        return (written, record(file, at: savedAt, in: database))
    }

    /// Records a save whose bytes were written to `file`.
    func record(_ file: URL, at savedAt: Int64, in database: DatabaseQueue? = nil) -> LampDocumentSaveOutcome {
        do {
            guard let database = try database
                ?? LampDocumentSaveFate.connection(inLibraryAt: libraryRoot, waitingUpTo: patience)
            else {
                throw CocoaError(.fileReadNoSuchFile, userInfo: [
                    NSURLErrorKey: LampLibrary.userDatabaseURL(inLibraryAt: libraryRoot),
                ])
            }
            return .recorded(try database.write {
                try LampDocumentSaveFate.settle($0, writingID, at: savedAt, writtenTo: file)
            })
        } catch {
            return .notRecorded(.init(saver: self, file: file, savedAt: savedAt, reason: error.localizedDescription))
        }
    }

    @TaskLocal static var betweenRecordAndWrite: (@Sendable () -> Void)?
}

/// What came of recording a person's save of a document.
public enum LampDocumentSaveOutcome: Sendable {
    /// The file already held these bytes, or was left as it was, or the
    /// write named no saver.
    case nothingToRecord
    case recorded(LampDocumentSaveFate)
    /// The document was written, but the library couldn't be told once it
    /// was. Until it is, a deletion made earlier on another device can still
    /// take both.
    case notRecorded(LampUnrecordedDocumentSave)
}

/// A save the library couldn't take down, to try again.
public struct LampUnrecordedDocumentSave: Sendable {
    let saver: LampDocumentSaver
    let file: URL
    let savedAt: Int64
    public let reason: String

    /// Records the save at the time it was made, not now. Can wait a second
    /// for the library whatever the saver allowed, so not on the main thread.
    public func retry() -> LampDocumentSaveOutcome {
        LampDocumentSaver.person(writingID: saver.writingID, inLibraryAt: saver.libraryRoot)
            .record(file, at: savedAt)
    }
}

/// What a person's save of a document means for its writing on this device.
public enum LampDocumentSaveFate: Equatable, Sendable {
    /// The writing is stored here, and the save now stands in the ledger
    /// against any earlier deletion. Also the answer for a writing never
    /// stored and never deleted, whose first save records it, and for a save
    /// recorded only once its file had gone, as to a rescued copy of the
    /// writing.
    case kept
    /// The writing has gone, and its deletion is dated at or after the save.
    case before
    /// The writing was deleted on another device before the save, and its row
    /// has gone. Its files are kept here until the row returns, which only an
    /// editor still holding the text can bring about
    /// (`LampLibrary.putBackWriting`). Where the writing is kept under a new
    /// ID, a pass moves the document there.
    case awaitsItsWriting
    /// The writing, or the module that held it, was deleted on this device.
    /// Nothing may bring it back.
    case deletedHere

    /// `deletedHere` is nil where no row is known to have gone. One that went
    /// with a module deleted elsewhere can be in no ledger, if the other
    /// device never had it. (`Verification/SyncMerge.lean`: `documentSaveFate`.)
    static func of(held: Bool, deletedHere: Bool?, savedAt: Int64, deletedAt: Int64?) -> Self {
        if held { return .kept }
        if deletedHere == true { return .deletedHere }
        guard let deletedAt else { return deletedHere == nil ? .kept : .awaitsItsWriting }
        return deletedAt < savedAt ? .awaitsItsWriting : .before
    }

    /// For work done inside a file's lock, which an editor can be waiting on,
    /// while the library may be busy with something longer than a save. Nil
    /// where there is no library: opening one would create it. A sweep waits
    /// for nobody: the Mac's main thread waits for the actor it runs on.
    static func connection(inLibraryAt root: URL, waitingUpTo patience: TimeInterval = 0) throws -> DatabaseQueue? {
        let url = LampLibrary.userDatabaseURL(inLibraryAt: root)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var configuration = Configuration()
        configuration.busyMode = .timeout(patience)
        configuration.defaultTransactionKind = .immediate
        return try DatabaseQueue(path: url.path, configuration: configuration)
    }

    /// Reads the row, where its last deletion was made and the ledger, and
    /// records the save, in one transaction. A deletion here is therefore
    /// wholly before the save, which finds it, or wholly after, and dated
    /// later.
    ///
    /// `file` is nil until the bytes are there. A file that has gone since
    /// went with its writing or was removed, and nothing waits for it. One
    /// that can't be asked about counts as there.
    static func settle(
        _ db: Database, _ writingID: String, at savedAt: Int64, writtenTo file: URL?
    ) throws -> Self {
        let held = try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM personal_devotionals WHERE id = ?)", arguments: [writingID]
        ) == true
        try LampAbsentWritings.prepare(db)
        let deletedHere = try Bool.fetchOne(
            db, sql: "SELECT deleted_here FROM absent_writings WHERE id = ?", arguments: [writingID]
        )
        if !held, deletedHere != true, let file,
           (try? LampWritingDocumentStore.regularFileIsPresent(at: file)) == false { return .kept }
        let fate = of(held: held, deletedHere: deletedHere, savedAt: savedAt,
                      deletedAt: try LampPersonalLedgerStore.entry(db, .devotional, writingID)?.deletedAt)
        switch fate {
        case .kept where held:
            try LampPersonalLedgerStore.joinDocumentSave(db, beside: writingID, at: savedAt)
        case .awaitsItsWriting:
            try LampAbsentWritings.keepWaiting(db, writingID, savedAt: savedAt)
        case .kept, .before, .deletedHere:
            break
        }
        return fate
    }
}

/// Writings whose row has gone from this device: where the last deletion was
/// made, and any later save of a document beside one.
///
/// The ledger can't answer the first. It keeps one time for a deletion,
/// whichever device made it, so the two look alike once merged. This is the
/// device's own record. It never syncs, holds no words, and is written in the
/// transaction that removes the row. A row stored again ends it.
enum LampAbsentWritings {
    /// `saved_at` joins the ledger as the row returns. It isn't published
    /// before then: this device has no writing to offer with it. It says
    /// when, never whether anything is left to wait for. That is read from
    /// the writing's folder, inside a write transaction (`endWait`).
    ///
    /// The trigger answers for every way a row can be stored, by any process
    /// and any build. A save that records its own time does so before its
    /// row, or the join takes the row to last to the end of its second.
    static let schema = """
        CREATE TABLE IF NOT EXISTS absent_writings (
            id TEXT PRIMARY KEY NOT NULL,
            module_id TEXT,
            deleted_here INTEGER NOT NULL,
            saved_at INTEGER
        );
        CREATE TRIGGER IF NOT EXISTS absent_writing_stored AFTER INSERT ON personal_devotionals
        WHEN EXISTS (SELECT 1 FROM absent_writings WHERE id = NEW.id) BEGIN
            \(LampPersonalLedgerStore.documentSaveJoin(
                id: "NEW.id", savedAt: "(SELECT saved_at FROM absent_writings WHERE id = NEW.id)"
            ));
            DELETE FROM absent_writings WHERE id = NEW.id;
        END;
        """

    /// A save can come before `LampLibrary` has opened a library no build with
    /// this table has.
    static func prepare(_ db: Database) throws {
        if try !db.tableExists("absent_writings") { try db.execute(sql: schema) }
    }

    /// Called before the row goes, in the same transaction.
    static func note(_ db: Database, removing writingID: String, deletedHere: Bool) throws {
        try db.execute(sql: """
            INSERT INTO absent_writings (id, module_id, deleted_here, saved_at)
            SELECT id, module_id, ?, NULL FROM personal_devotionals WHERE id = ?
            ON CONFLICT(id) DO UPDATE SET
                module_id = excluded.module_id, deleted_here = excluded.deleted_here,
                saved_at = NULL
            """, arguments: [deletedHere, writingID])
    }

    /// The person deleted a writing here whose row had already gone, by
    /// another device's deletion. Theirs is the last word, so no save made
    /// since waits any longer, and none after can bring it back. Its files go
    /// in the next sweep.
    ///
    /// The ledger is left alone: only a row removed here may delete one
    /// elsewhere. Writes nothing for a writing this library never knew, nor
    /// for one known to have been in another module.
    static func noteDeletedHere(_ db: Database, absent writingID: String, from moduleID: String) throws {
        guard !writingID.utf8.contains(0) else { return }
        try db.execute(sql: """
            INSERT INTO absent_writings (id, module_id, deleted_here, saved_at)
            SELECT :id, NULL, 1, NULL
            WHERE NOT EXISTS (SELECT 1 FROM personal_devotionals WHERE id = :id)
                AND (EXISTS (SELECT 1 FROM absent_writings WHERE id = :id)
                    OR EXISTS (SELECT 1 FROM personal_sync_ledger
                               WHERE kind = 'devotional' AND item_key = :id AND deleted_at IS NOT NULL))
            ON CONFLICT(id) DO UPDATE SET deleted_here = 1, saved_at = NULL
                WHERE module_id IS NULL OR module_id = :module
            """, arguments: ["id": writingID, "module": moduleID])
    }

    /// A module deleted here takes every writing it held, including those
    /// another device had already deleted. A module made again under its ID
    /// is a different one, and must not be given their text.
    static func noteModuleDeletedHere(_ db: Database, _ moduleID: String) throws {
        try db.execute(sql: "UPDATE absent_writings SET deleted_here = 1, saved_at = NULL WHERE module_id = ?",
                       arguments: [moduleID])
    }

    /// The module is unknown where the row went before this was recorded.
    static func keepWaiting(_ db: Database, _ writingID: String, savedAt: Int64) throws {
        try db.execute(sql: """
            INSERT INTO absent_writings (id, module_id, deleted_here, saved_at) VALUES (?, NULL, 0, ?)
            ON CONFLICT(id) DO UPDATE SET saved_at = MAX(COALESCE(saved_at, excluded.saved_at), excluded.saved_at)
            """, arguments: [writingID, savedAt])
    }

    /// Call only where the writing's folder was found to hold no document in
    /// this same transaction. A save whose bytes come later records itself
    /// after them, and waits again.
    ///
    /// `keptAs` is the writing the documents were moved to. The save says it
    /// was wanted at that time, so a deletion made elsewhere before then
    /// doesn't take it.
    static func endWait(_ db: Database, _ writingID: String, keptAs new: String? = nil) throws {
        if let new, let savedAt = try Int64.fetchOne(
            db, sql: "SELECT saved_at FROM absent_writings WHERE id = ?", arguments: [writingID]
        ) {
            try LampPersonalLedgerStore.joinDocumentSave(db, beside: new, at: savedAt)
        }
        try db.execute(sql: "UPDATE absent_writings SET saved_at = NULL WHERE id = ?", arguments: [writingID])
    }

    /// Ends the waits no document is left to need: a write that failed after
    /// its record, or a document since removed or moved. Marks don't count,
    /// since it is the wait that keeps them. With the library busy the waits
    /// stay, and the next pass asks again.
    ///
    /// Not where the documents' move is still in the journal: it ends the wait
    /// itself, once the writing they went to has the save's time.
    static func endWaitsForNothing(inLibraryAt root: URL, files: LampSyncWritingFiles) {
        guard let database = try? LampDocumentSaveFate.connection(inLibraryAt: root) else { return }
        try? database.write { db in
            let moving = Set(try String.fetchAll(db, sql: "SELECT old_id FROM writing_file_moves").map(LampExactID.init))
            for id in try awaiting(db) where !moving.contains(LampExactID(id)) && !files.holdsDocuments(of: id) {
                try endWait(db, id)
            }
        }
    }

    /// The module the writing was in when its row last went from here, or nil
    /// where that isn't known.
    static func module(of writingID: String, _ db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT module_id FROM absent_writings WHERE id = ?", arguments: [writingID])
    }

    /// The same for every writing whose module is known.
    static func modules(_ db: Database) throws -> [LampExactID: String] {
        var modules: [LampExactID: String] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT id, module_id FROM absent_writings WHERE module_id IS NOT NULL") {
            modules[LampExactID(row["id"])] = row["module_id"]
        }
        return modules
    }

    static func isDeletedHere(_ db: Database, _ writingID: String) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT deleted_here FROM absent_writings WHERE id = ?", arguments: [writingID]
        ) == true
    }

    /// Writings with no row whose documents the person saved after the
    /// deletion. Their files stay, as an open editor's do. A later deletion
    /// elsewhere, after someone else put the writing back, ends the wait.
    static func awaiting(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: """
            SELECT a.id FROM absent_writings a
            LEFT JOIN personal_sync_ledger l ON l.kind = 'devotional' AND l.item_key = a.id
            WHERE a.deleted_here = 0 AND a.saved_at IS NOT NULL
                AND (l.deleted_at IS NULL OR l.deleted_at < a.saved_at)
            """)
    }

    /// Called before the rows go, in the erase's transaction. Where the
    /// ledger stays, everything the erase takes counts as deleted here:
    /// without that, an editor left open could put erased words back. Sync
    /// can still bring a writing in again, which ends its line.
    ///
    /// Where the ledger goes, nothing says the writings were ever here, and
    /// an editor left open is the app's to close.
    static func erase(_ db: Database, includingDeletions: Bool) throws {
        guard !includingDeletions else {
            try db.execute(sql: "DELETE FROM absent_writings")
            return
        }
        try db.execute(sql: """
            INSERT INTO absent_writings (id, module_id, deleted_here, saved_at)
            SELECT id, module_id, 1, NULL FROM personal_devotionals WHERE true ON CONFLICT(id) DO NOTHING
            """)
        try db.execute(sql: "UPDATE absent_writings SET deleted_here = 1, saved_at = NULL")
    }

    // MARK: - Removing the files of a writing that has gone

    /// Removes one of a gone writing's files, unless the writing is wanted by
    /// the time it would go. A sweep reads its owners once, and a save made
    /// without an editor can land after that. Asked and removed in one write
    /// transaction, so a save is either recorded first, and keeps the file,
    /// or finds it gone.
    ///
    /// Call inside the file's own lock. A save takes that lock and then the
    /// database, so taking them in the other order could hold both up.
    ///
    /// `sharingFiles` for marks, pictures and decks, which writings whose IDs
    /// the file system reads alike keep in one place.
    ///
    /// Gives the ID that wants the file, with `remove` not run. Also when the
    /// library can't be asked: a file kept too long goes in a later pass.
    static func removing(
        _ writingID: String, at url: URL, sharingFiles: Bool, in database: DatabaseQueue?, _ remove: () throws -> Void
    ) throws -> String? {
        beforeRemoving?(url)
        guard let database else {
            try remove()
            return nil
        }
        var failure: Error?
        let wanted: String?
        do {
            wanted = try database.write { db in
                if let wanted = try Self.wanted(db, writingID, sharingFiles: sharingFiles) { return wanted }
                do { try remove() } catch { failure = error }
                return nil
            }
        } catch {
            return writingID
        }
        if let failure { throw failure }
        return wanted
    }

    /// Every writing with a row, or a save waiting for one. For what is about
    /// to be published as removed, where no file here is left to ask about.
    static func wanted(inLibraryAt root: URL) throws -> [String] {
        guard let database = try LampDocumentSaveFate.connection(inLibraryAt: root, waitingUpTo: 1) else { return [] }
        return try database.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM personal_devotionals")
                + (db.tableExists("absent_writings") ? awaiting(db) : [])
        }
    }

    @TaskLocal static var beforeRemoving: (@Sendable (URL) -> Void)?

    static func wanted(_ db: Database, _ writingID: String, sharingFiles: Bool) throws -> String? {
        let awaiting = try db.tableExists("absent_writings") ? awaiting(db) : []
        guard sharingFiles else {
            if awaiting.contains(where: { LampExactID.same($0, writingID) }) { return writingID }
            return try Bool.fetchOne(
                db, sql: "SELECT EXISTS (SELECT 1 FROM personal_devotionals WHERE id = ?)", arguments: [writingID]
            ) == true ? writingID : nil
        }
        let key = LampBookMediaFiles.fileSystemKey(writingID)
        return try (awaiting + String.fetchAll(db, sql: "SELECT id FROM personal_devotionals"))
            .first { LampBookMediaFiles.fileSystemKey($0) == key }
    }
}
