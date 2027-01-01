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
        /// The deck's file holds another one here.
        case taken(String, by: String)
    }

    let reason: Reason
    var here = LampSyncLibraryPass.defaultHere
    /// The deck that arrived, for a later pass to ask again without
    /// downloading it.
    let arriving: LampPresentationDeckStore.StatedDeck?

    /// How this deck goes in under `filename`: into an empty name, over an
    /// older copy of itself, or in place of a file that states no ID. Throws
    /// a refusal where it has no place.
    static func action(
        installing arriving: LampPresentationDeckStore.StatedDeck?, named filename: String,
        in store: LampPresentationDeckStore, here: String
    ) throws -> LampPresentationDeckFileChange.Action {
        guard let arriving else { throw Self(reason: .unreadable, here: here, arriving: nil) }
        let ownName = store.isOwn(arriving: filename, stating: arriving.id)
        let held = try store.held(for: arriving.id)
        let action = LampPresentationDeckFileChange.install(ownName: ownName).action(over: held)
        guard action == .refuse else { return action }
        guard ownName, case .another(let other?) = held else {
            throw Self(reason: .misnamed(arriving.name), here: here, arriving: arriving)
        }
        let names = LampPresentationDeckStore.names(of: arriving, and: other)
        throw Self(reason: .taken(names.0, by: names.1), here: here, arriving: arriving)
    }

    var errorDescription: String? {
        switch reason {
        case .unreadable:
            "Lamp can\u{2019}t tell which presentation the server\u{2019}s copy holds, so it wasn\u{2019}t installed."
        case .misnamed(let name):
            "the server\u{2019}s copy holds \u{201C}\(name)\u{201D}, which Lamp keeps under another name, so it wasn\u{2019}t installed."
        case .taken(let name, let other):
            "\u{201C}\(name)\u{201D} on the server wasn\u{2019}t installed. Lamp would keep it in the same file as "
                + "\u{201C}\(other)\u{201D} on \(here), which was left as it is and isn\u{2019}t synced."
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
    private var previous: [Entry]
    /// What a gather read adds to those saved, until the pass records it.
    private var saved: [Entry]
    /// What to tell the person of each path held back by an earlier refusal.
    private var standing: [(path: String, reason: String)] = []

    init(root: URL, log: @escaping LampSyncLog) {
        url = root.appendingPathComponent(".lamp-sync-deck-refusals.json")
        self.log = log
        do {
            saved = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            saved = []
        } catch {
            log(.warning, "Could not read deck refusals. Sync will retry those decks.", String(describing: error))
            saved = []
        }
        previous = saved
    }

    /// Holds back each deck that still has no place here, at the revision it
    /// was refused at. One whose name has come free goes in on this pass.
    /// `read` is each deck the gather had to read to see whose it is, and
    /// found to be another than the one kept under its name here.
    mutating func gather(
        source: String, store: LampPresentationDeckStore, here: String,
        read: [(path: String, revision: String, deck: LampPresentationDeckStore.StatedDeck?)] = [],
        into files: inout LampSyncBundlePass.Gathered
    ) {
        for copy in read { note(copy.path, at: copy.revision, stating: copy.deck, in: source) }
        for entry in previous where LampExactID.same(entry.source, source) && entry.pending != true {
            do {
                _ = try LampSyncDeckRefusal.action(
                    installing: entry.deck.map { .init(id: $0, title: entry.title) },
                    named: LampPath.splitLast(entry.path).name, in: store, here: here
                )
            } catch {
                // An unreadable place too is no reason to fetch the deck again.
                files.withheldRevisions[LampExactID(entry.path), default: []].insert(entry.revision)
                // The file's own refusal here already says why nothing syncs.
                if files.refused[entry.path] == nil { standing.append((entry.path, error.localizedDescription)) }
            }
        }
    }

    /// Remembers which deck the server's copy at this path stated, or that it
    /// stated none.
    mutating func note(
        _ path: String, at revision: String, stating deck: LampPresentationDeckStore.StatedDeck?, in source: String
    ) {
        let entry = Entry(
            source: source, path: path, revision: revision, deck: deck?.id, title: deck?.title,
            pending: deck == nil && !cameUnreadable(path, at: revision, in: source) ? true : nil
        )
        previous.removeAll { $0.isAt(path, in: source) }
        previous.append(entry)
    }

    /// Whether the server's copy at this path was looked at, at this
    /// revision, and which deck it stated.
    func remembered(_ path: String, at revision: String?, in source: String) -> (seen: Bool, id: String?) {
        let entry = previous.first {
            $0.isAt(path, in: source) && $0.pending != true
                && LampSyncConditionalWrite.namesSameRevision($0.revision, revision)
        }
        return (entry != nil, entry?.deck)
    }

    /// Whether an earlier pass was given this very revision and found no ID
    /// in it, so that another such answer is no short read.
    func cameUnreadable(_ path: String, at revision: String, in source: String) -> Bool {
        previous.contains {
            $0.isAt(path, in: source) && $0.deck == nil && LampSyncConditionalWrite.namesSameRevision($0.revision, revision)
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
            if refusal.reason == .unreadable, !cameUnreadable(path, at: revision, in: source) { entry.pending = true }
            replaced.insert(LampExactID(path))
            added.append(entry)
        }
        let manifest = outcome.written?.bundle.manifest
        let entries = previous.filter { entry in
            guard LampExactID.same(entry.source, source) else { return true }
            return !replaced.contains(LampExactID(entry.path)) && manifest?.entry(at: entry.path)?.isMember == true
        } + added
        guard entries != saved else { return }
        do {
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        } catch {
            log(.warning, "Could not save deck refusals. Sync may retry those decks.", String(describing: error))
        }
    }
}
