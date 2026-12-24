import Foundation
import LampModuleKit

/// A deck on the server that has no place in this library: the file it would
/// go in holds another deck, or the file it came in is not its own. Nothing
/// is written over and nothing is renamed. The person is told each pass,
/// since only they can say which deck gets another ID.
struct LampSyncDeckRefusal: LocalizedError, Equatable {
    enum Reason: Equatable {
        /// The download states no ID. A short one looks the same.
        case unreadable
        /// The name is not the one this deck is given.
        case misnamed(String)
        /// The deck's file holds another one here, or, where that is nil,
        /// does not say which it holds.
        case taken(String, by: String?)
    }

    let reason: Reason
    var here = LampSyncLibraryPass.defaultHere
    /// The deck that arrived, for a later pass to ask again without
    /// downloading it.
    let arriving: LampPresentationDeckStore.StatedDeck?

    /// Why this deck cannot go in under `filename`, or nil if it can: into
    /// an empty name, or over an older copy of itself.
    init?(
        _ arriving: LampPresentationDeckStore.StatedDeck?, named filename: String,
        in store: LampPresentationDeckStore, here: String
    ) throws {
        self.arriving = arriving
        self.here = here
        guard let arriving else {
            reason = .unreadable
            return
        }
        let ownName = LampPresentationDeckStore.isOwn(filename: filename, stating: arriving.id)
        let held = try store.held(for: arriving.id)
        guard LampPresentationDeckFileChange.install(ownName: ownName).action(over: held) == .refuse else { return nil }
        guard ownName, case .another(let other) = held else {
            reason = .misnamed(arriving.name)
            return
        }
        reason = .taken(arriving.name, by: other?.name)
    }

    var errorDescription: String? {
        switch reason {
        case .unreadable:
            "Lamp can\u{2019}t tell which presentation the server\u{2019}s copy holds, so it wasn\u{2019}t installed."
        case .misnamed(let name):
            "the server\u{2019}s copy holds \u{201C}\(name)\u{201D}, which Lamp keeps under another name, so it wasn\u{2019}t installed."
        case .taken(let name, let other?):
            "\u{201C}\(name)\u{201D} on the server wasn\u{2019}t installed. Lamp would keep it in the same file as "
                + "\u{201C}\(other)\u{201D} on \(here), which was left as it is and isn\u{2019}t synced."
        case .taken(let name, nil):
            "\u{201C}\(name)\u{201D} on the server wasn\u{2019}t installed. Lamp can\u{2019}t tell which presentation "
                + "its file on \(here) holds, so that was left as it is and isn\u{2019}t synced."
        }
    }
}

/// The decks refused on each server at the revision they had, so a pass asks
/// whether one still has no place without downloading it again. Losing this
/// costs one download each.
struct LampSyncDeckRefusals {
    private struct Entry: Codable, Equatable {
        let source: String
        let path: String
        let revision: String
        /// Nil for a download that stated no ID.
        var deck: String?
        var title: String?
        /// Seen on one pass only. A short download states no ID either, so
        /// it takes the same answer twice.
        var pending: Bool?

        func isAt(_ path: String, in source: String) -> Bool {
            LampExactID.same(self.source, source) && LampExactID.same(self.path, path)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.isAt(rhs.path, in: rhs.source) && LampExactID.same(lhs.revision, rhs.revision)
                && LampExactID.same(lhs.deck, rhs.deck) && lhs.title == rhs.title && lhs.pending == rhs.pending
        }
    }

    private let url: URL
    private let log: LampSyncLog
    private let previous: [Entry]
    /// What to tell the person of each path held back by an earlier refusal.
    private var standing: [(path: String, reason: String)] = []

    init(root: URL, log: @escaping LampSyncLog) {
        url = root.appendingPathComponent(".lamp-sync-deck-refusals.json")
        self.log = log
        do {
            previous = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            previous = []
        } catch {
            log(.warning, "Could not read deck refusals. Sync will retry those decks.", String(describing: error))
            previous = []
        }
    }

    /// Holds back each deck that still has no place here, at the revision it
    /// was refused at. One whose name has come free goes in on this pass,
    /// and a deletion here of the deck that had the name is not published:
    /// it would take this one from the server.
    mutating func gather(
        source: String, store: LampPresentationDeckStore, here: String, into files: inout LampSyncBundlePass.Gathered
    ) {
        for entry in previous where LampExactID.same(entry.source, source) && entry.pending != true {
            // An unreadable place is no reason to fetch the deck again.
            let refusal = Swift.Result {
                try LampSyncDeckRefusal(
                    entry.deck.map { .init(id: $0, title: entry.title) },
                    named: LampPath.splitLast(entry.path).name, in: store, here: here
                )
            }
            if case .success(nil) = refusal {
                // A deletion at this path is of the deck whose ID the path
                // spells, which this one is only where that is its own ID.
                if let deck = entry.deck, !LampPresentationDeckStore.isItsOwnFilename(deck) {
                    files.deletedLocally[entry.path] = nil
                }
                continue
            }
            files.withheldRevisions[LampExactID(entry.path), default: []].insert(entry.revision)
            // The file's own refusal here already says why nothing syncs.
            guard files.refused[entry.path] == nil else { continue }
            switch refusal {
            case .success(let refusal): standing.append((entry.path, refusal?.localizedDescription ?? ""))
            case .failure(let error): standing.append((entry.path, error.localizedDescription))
            }
        }
    }

    /// Adds what an earlier pass refused to this one's report, and remembers
    /// what this one refused. The bundle and records are already committed,
    /// so a cache that cannot be written leaves the pass as it is.
    func record(_ outcome: inout LampSyncBundlePass.Outcome, source: String) {
        for (path, reason) in standing where outcome.withheld.contains(path) {
            outcome.failures.append("\(path): \(reason)")
        }
        var replaced = Set((outcome.installed + outcome.reconciled + outcome.alreadyInStep).map(LampExactID.init))
        var added: [Entry] = []
        for (path, revision, error) in outcome.failedInstalls {
            guard let refusal = error as? LampSyncDeckRefusal else { continue }
            var entry = Entry(
                source: source, path: path, revision: revision,
                deck: refusal.arriving?.id, title: refusal.arriving?.title
            )
            if refusal.reason == .unreadable, !previous.contains(where: {
                $0.isAt(path, in: source) && $0.deck == nil
                    && LampSyncConditionalWrite.namesSameRevision($0.revision, revision)
            }) { entry.pending = true }
            replaced.insert(LampExactID(path))
            added.append(entry)
        }
        let manifest = outcome.written?.bundle.manifest
        let entries = previous.filter { entry in
            guard LampExactID.same(entry.source, source) else { return true }
            return !replaced.contains(LampExactID(entry.path)) && manifest?.entry(at: entry.path)?.isMember == true
        } + added
        guard entries != previous else { return }
        do {
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        } catch {
            log(.warning, "Could not save deck refusals. Sync may retry those decks.", String(describing: error))
        }
    }
}
