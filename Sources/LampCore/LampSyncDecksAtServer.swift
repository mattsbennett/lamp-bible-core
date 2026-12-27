import Foundation
import LampModuleKit

/// What the file records say a server has had of this device's decks, or
/// given it, which decides whether a deletion passes between the two. Until
/// they agree on a deck, the copy here and any there are each other's only
/// in name.
struct LampSyncDecksAtServer: Sendable {
    enum Standing: Equatable, Sendable {
        /// The server had it from here, or gave it.
        case agreed
        /// It was only sent, with no answer, as one of these digests.
        case sent(path: String, digests: [String])
        /// Nothing is known to have passed between the two.
        case apart

        /// Whether a deletion on the server's record is carried out here.
        /// (`Verification/SyncMerge.lean`: `takesDeckDeletion`.)
        var takesDeletion: Bool { self == .agreed }
    }

    /// By the path's file as a disk that ignores case knows it, since a
    /// server can hold a deck under another case than the one here.
    private var standings: [String: Standing] = [:]

    init(records: LampSyncFileRecords, here: LampSyncRemovedModules.Here) {
        for (path, record) in records.sources[here.server.source]?.files ?? [:]
        where LampSyncFolderLayout.kind(of: path) == .deck && records.speak(for: path, at: here) {
            let key = LampBookMediaFiles.fileSystemKey(path)
            if record.uploadedDigest != nil || record.effectiveRevision != nil {
                standings[key] = .agreed
            } else if let digests = record.unanswered, standings[key] != .agreed {
                standings[key] = .sent(path: path, digests: digests)
            }
        }
    }

    /// A deck is known by the name of its file, which is all its path says.
    func standing(ofDeck id: String) -> Standing {
        guard let path = try? LampSyncFolderLayout.deckPath(deckID: LampPresentationDeckStore.storageKey(for: id)) else { return .apart }
        return standings[LampBookMediaFiles.fileSystemKey(path)] ?? .apart
    }

    /// The server's deletions that are of decks the two agreed on, and those
    /// that aren't, which leave the decks here.
    func divided(
        _ theirs: LampPresentationDeckDeletionLedger
    ) -> (taken: LampPresentationDeckDeletionLedger, left: LampPresentationDeckDeletionLedger) {
        var taken = theirs, left = theirs
        for id in theirs.deletedAt.keys {
            if standing(ofDeck: id).takesDeletion { left.deletedAt[id] = nil } else { taken.deletedAt[id] = nil }
        }
        return (taken, left)
    }

    /// What the server's copy of a deck that was only sent turned out to be.
    enum Copy: Equatable, Sendable {
        /// The server couldn't be asked.
        case unknown
        /// It has none, or one this device never sent.
        case anothers
        case sentFromHere
    }

    enum Sending: Equatable, Sendable { case goes, stays, waits }

    /// Whether this library's deletion of a deck goes to the server.
    /// `copy` is asked only of one that was sent with no answer.
    /// (`Verification/SyncMerge.lean`: `sendsDeckDeletion`.)
    static func sending(_ standing: Standing, copy: () async throws -> Copy) async rethrows -> Sending {
        switch standing {
        case .agreed: return .goes
        case .apart: return .stays
        case .sent:
            switch try await copy() {
            case .unknown: return .waits
            case .anothers: return .stays
            case .sentFromHere: return .goes
            }
        }
    }
}

extension LampSyncFileRecords {
    /// Whether what is recorded of `path` is the server's a pass is at, and
    /// not another account's at the same address.
    func speak(for path: String, at here: LampSyncRemovedModules.Here) -> Bool {
        servers(holding: path).contains { here.isNamed(by: .init(source: $0.source, account: $0.account)) }
    }

    /// The `files` here at paths this server deleted something from, that
    /// never passed between the two, by the records as they were when the
    /// pass began (`hasShared`).
    ///
    /// Decks aren't among them, since their deletions are in a record of
    /// their own (`LampSyncDecksAtServer`), and nor are the pictures of notes
    /// and writings, which stay while something names them. The deletion of
    /// what Lamp keeps of its own beside a writing takes nothing here at all.
    ///
    /// `contested` are the paths two files here claim: highlight sets given
    /// one name, or names that differ only in how a letter is written, which
    /// share the server's one entry. No record says whose it was.
    func apart(
        _ files: [LampSyncLocalFile], deletedBy manifest: LampSyncLibraryManifest, at here: LampSyncRemovedModules.Here
    ) -> (apart: Set<String>, contested: Set<String>) {
        let named = files.lazy.map(\.path).filter { path in
            guard let entry = manifest.entry(at: path), !entry.isMember, entry.deletedAt != nil else { return false }
            switch LampSyncLocalDeletion.target(of: path) {
            case .module, .deckAsset, .writingReview, .writingDocument, .contextFile, .skillFile: break
            case .deck, .writingMedia, .noteMedia, .workspaceRecord, .collection, .unsupported: return false
            }
            return true
        }
        let contested = Set(Dictionary(grouping: named) { $0 }.filter { $0.value.count > 1 }.values.joined())
        return (Set(named.filter { !contested.contains($0) && !hasShared($0, at: here) }), contested)
    }

    /// `hasShared`, and with the account a pass is for.
    func hasShared(_ path: String, at here: LampSyncRemovedModules.Here) -> Bool {
        hasShared(path, in: here.server.source) && speak(for: path, at: here)
    }
}

extension LampLibrary {
    /// Whom the decks here have passed between, by `records` as they were
    /// when the pass at `source` began.
    nonisolated func decks(
        at source: String, account: String?, records: LampSyncFileRecords
    ) async throws -> LampSyncDecksAtServer {
        try await LampSyncDecksAtServer(records: records, here: .init(
            source, account: account, accounts: syncServersMet().accounts(at: source)
        ))
    }
}
