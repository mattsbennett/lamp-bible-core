import Foundation
import LampModuleKit

public extension LampPresentationDeckStore {
    /// Deletes a deck here and, by the record sync passes on, everywhere.
    /// With `expected`, only while its own file still holds that version.
    /// False where the file holds another version, or came to hold one as it
    /// was being removed: that one stays, and nothing is recorded.
    ///
    /// Looked at first: one that `delete(id:)` refuses is recorded nowhere,
    /// or the other devices would lose a deck this one said it kept. Then
    /// recorded, and only then removed. A stop between those two leaves a
    /// file the next pass removes by the record. The other way about, it
    /// would leave no file and no record, and another device's copy would
    /// bring the deck back. A deck whose file has gone already is recorded,
    /// since the copies elsewhere are still to go. A deck that stays after
    /// all has its record put back as it was, and nobody who takes the
    /// record's lock sees it before then.
    ///
    /// The deck's pictures are the caller's to prune afterwards.
    @discardableResult
    func deleteEverywhere(id: String, expecting expected: LampPresentationDeck? = nil, at now: Date = Date()) throws -> Bool {
        try deleteEverywhere(id: id, expecting: expected, at: now, moves: .system)
    }

    /// `beforeMoving` runs between the look and the move, once the deletion
    /// is recorded, for a test to act there.
    internal func deleteEverywhere(
        id: String, expecting expected: LampPresentationDeck?, at now: Date,
        moves: LampExclusivePlacement.Moves, beforeMoving: () throws -> Void = {}
    ) throws -> Bool {
        try LampPresentationDeckDeletionRecord.withLock {
            try recordAndRemove(id: id, expecting: expected, at: now, moves: moves, beforeMoving: beforeMoving)
        }
    }

    private func recordAndRemove(
        id: String, expecting expected: LampPresentationDeck?, at now: Date,
        moves: LampExclusivePlacement.Moves, beforeMoving: () throws -> Void
    ) throws -> Bool {
        let home = deckFileURL(for: id)
        // The file and what it says, read before it is asked whose it is. A
        // link to a deck has no identity here, and is known by its words.
        let found = try? LampFileIdentity(regularFileAt: home), words = try? Data(contentsOf: home)
        if let expected {
            guard let words, let held = try? decode(words), LampExactID.same(held.id, id), held == expected else { return false }
        }
        guard try refusingDeletion(of: id) else {
            // No file here: only the copies elsewhere are to go.
            try LampPresentationDeckDeletionRecord.update(in: decksDirectoryURL) { $0.record(id, at: now) }
            return true
        }
        let (before, written) = try LampPresentationDeckDeletionRecord.update(in: decksDirectoryURL) { record in
            let before = record.deletedAt[id]
            record.record(id, at: now)
            return (before, record.deletedAt[id])
        }
        /// The deck stays, so its record goes, unless someone has dated it
        /// since. `reason` is why it stays, said too where the record can't
        /// be put back.
        func putBack(because reason: String) throws {
            do {
                try LampPresentationDeckDeletionRecord.update(in: decksDirectoryURL) {
                    if $0.deletedAt[id] == written { $0.deletedAt[id] = before }
                }
            } catch {
                let title = words.flatMap(Self.stated(in:))?.title
                throw LampPresentationDeckStoreError.stillRecordedAsDeleted(
                    StatedDeck(id: id, title: title).name, reason: reason, recordReason: error.localizedDescription
                )
            }
        }
        let outcome: Removal
        do {
            try beforeMoving()
            outcome = try remove(home, found: found, saying: words, moves: moves)
        } catch {
            try putBack(because: error.localizedDescription)
            throw error
        }
        LampPresentationDeckCache.shared.forget(at: home)
        guard outcome == .anotherVersion else { return true }
        try putBack(because: "Another version of it was saved as it was being deleted.")
        return false
    }

    private enum Removal { case removed, anotherVersion }

    /// Removes the deck's file if it is still the one looked at. It is moved
    /// out of its place first and looked at there, where nobody writes, so
    /// a version put there since the look is found and goes back.
    private func remove(
        _ home: URL, found: LampFileIdentity?, saying words: Data?, moves: LampExclusivePlacement.Moves
    ) throws -> Removal {
        // Hidden, and not named as a deck. Nothing else has the name, so a
        // plain rename replaces nothing on a volume without the other.
        let aside = decksDirectoryURL.appendingPathComponent(".deleting-\(UUID().uuidString)")
        var failure = moves.rename(home.path, aside.path)
        if failure != 0, failure != ENOENT { failure = moves.plainRename(home.path, aside.path) }
        if failure == ENOENT { return .removed }
        guard failure == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
        let said = try? Data(contentsOf: aside)
        let isTheOneLookedAt = found.map { (try? LampFileIdentity(regularFileAt: aside))?.isTheSameFile(as: $0) == true } ?? false
        if isTheOneLookedAt || (words != nil && said == words) {
            try? FileManager.default.removeItem(at: aside)
            return .removed
        }
        // A volume can have neither way of moving a file only to where
        // nothing is. The place is looked at instead.
        var back = moves.moveExclusively(aside, to: home)
        if back != 0, LampExclusivePlacement.FileIdentity(of: home) == nil { back = moves.plainRename(aside.path, home.path) }
        // A link leaves both names, so the hidden one still goes.
        if back == 0 {
            try? FileManager.default.removeItem(at: aside)
            return .anotherVersion
        }
        // Yet another is in the place by now.
        let kept = said.flatMap { said in (try? keep(aside, saying: said, besideDeckAt: home, moves: moves)) ?? nil }
        guard kept != nil else {
            throw LampPresentationDeckStoreError.otherVersionHidden(
                (said.flatMap(Self.stated(in:)) ?? StatedDeck(id: home.lastPathComponent, title: nil)).name,
                filename: aside.lastPathComponent, folder: decksDirectoryURL.path
            )
        }
        try? FileManager.default.removeItem(at: aside)
        return .anotherVersion
    }
}
