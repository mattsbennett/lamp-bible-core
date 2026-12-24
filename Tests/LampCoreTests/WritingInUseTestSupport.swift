import Foundation
import GRDB
@testable import LampCore
import LampModuleKit

// What most tests mean by saying nothing: a client with no writing in use.
// The library itself has no such default, so that no client can forget to say.

extension LampLibrary {
    /// Recovers a draft for a client whose only editor is the draft's.
    func recoverWriting(_ draft: LampDevotional, savedAt: Date?) async throws -> LampWritingRecovery? {
        try await recoverWriting(draft, savedAt: savedAt, reserving: { _ in true }, inUse: { [] })
    }

    func moveRescuedWritingFiles(
        in files: LampSyncWritingFiles? = nil, device: String?, queuedRemovals: Set<String>? = nil,
        queueRemovals: (@Sendable ([String: Int64]) throws -> Void)? = nil
    ) throws {
        try moveRescuedWritingFiles(in: files, device: device, inUse: [], queuedRemovals: queuedRemovals,
                                    queueRemovals: queueRemovals)
    }

    func removeEditableModuleDeletedElsewhere(
        id: String, kind: LampModuleKind, ifUnchangedSince gathered: PersonalRevision?,
        moduleExportAgreed: Bool = false, writingsRemovedByLedger: [String] = [],
        beforeMoving: (@Sendable (URL) -> Void)? = nil,
        onRescue: @Sendable (LampRescueNotice) -> Void = { _ in }
    ) async throws -> Bool {
        try await removeEditableModuleDeletedElsewhere(
            id: id, kind: kind, ifUnchangedSince: gathered, moduleExportAgreed: moduleExportAgreed,
            writingsRemovedByLedger: writingsRemovedByLedger, inUse: [], asking: { [] },
            beforeMoving: beforeMoving, onRescue: onRescue)
    }

    /// The rows a sweep would read now.
    nonisolated func sweepRows() throws -> LampSyncWritingFiles.Rows {
        try Self.writingSweepRows(in: DatabaseQueue(path: Self.userDatabaseURL(inLibraryAt: rootURL).path))
    }
}

extension LampSyncBundleLedgers {
    @discardableResult
    static func apply(
        _ bundle: LampSyncSettingsBundle, from place: LampSyncServersMet.Place? = nil, to library: LampLibrary,
        afterRemovingDecks: () throws -> Void
    ) async throws -> Applied {
        try await apply(bundle, from: place, to: library, inUse: { [] }, afterRemovingDecks: afterRemovingDecks)
    }
}

extension LampPresentationDeckSync {
    /// The deck sweep alone, over the rows a test says are held besides any in
    /// the library.
    @discardableResult
    static func removeDecksOfDeletedWritings(
        heldWritingIDs: Set<String>, openWritingIDs: Set<String>? = [],
        deletedWritings: LampPersonalDeletionLedger, in libraryRoot: URL,
        now: Date = Date(), afterRemovingDecks: () throws -> Void
    ) throws -> [String] {
        let database = LampLibrary.userDatabaseURL(inLibraryAt: libraryRoot)
        var rows: LampSyncWritingFiles.Rows = FileManager.default.fileExists(atPath: database.path)
            ? try LampLibrary.writingSweepRows(in: DatabaseQueue(path: database.path)) : ([], [], [])
        rows.held += heldWritingIDs
        return try removeDecksOfDeletedWritings(
            sweep: .init(rows: rows, inUse: openWritingIDs), deletedWritings: deletedWritings, in: libraryRoot,
            fileManager: .default, now: now, keeps: .init(held: rows.held, ledger: deletedWritings),
            log: { _, _, _ in }, afterRemovingDecks: afterRemovingDecks
        ).removed
    }
}
