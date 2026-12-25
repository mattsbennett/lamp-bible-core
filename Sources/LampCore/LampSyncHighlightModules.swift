import Foundation
import LampModuleKit

/// Which module each highlight set is published under.
///
/// A set may already have a different name on this server. Discover it
/// before reusing a name from another source or minting a new one, even
/// when the client already has the file and will never install it.
public enum LampSyncHighlightModules {
    static func exactModuleIDs(_ recorded: [String: String]) -> [LampExactID: String] {
        Dictionary(uniqueKeysWithValues: recorded.map { (LampExactID($0.key), $0.value) })
    }

    /// The records, deletion queue and save times have one slot per String.
    /// Neither spelling can speak for both sets in that slot.
    static func unambiguousModuleIDs(_ names: [LampExactID: String]) -> [String: String] {
        Dictionary(grouping: names.keys, by: \.string).compactMapValues { keys in
            keys.count == 1 ? names[keys[0]] : nil
        }
    }

    /// The default ID is used directly by the reader. Otherwise follow
    /// the file and, before the first publication, the byte order of IDs.
    static func foldSurvivor(_ a: String, _ b: String, fileSet: String?) -> String? {
        if a == b { return LampExactID.same(a, b) ? a : nil }
        let prefix = "personal-highlights:".utf8
        let first = a.utf8.starts(with: prefix), second = b.utf8.starts(with: prefix)
        if first != second { return first ? a : b }
        if LampExactID.same(a, fileSet) { return a }
        if LampExactID.same(b, fileSet) { return b }
        return min(LampExactID(a), LampExactID(b)).string
    }

    /// Whether a mark or theme held under its own set's name stays as the sets
    /// fold, though a deletion heard under the other's name now reaches it
    /// (`foldKeeps`). Both entries are as they were before the fold.
    ///
    /// One recorded save under both names is one save: the other set had taken
    /// this copy in, and the deletion was of it. Two saves, or none recorded,
    /// don't say so, and then a copy is kept that may have to be deleted again.
    static func staysAsSetsFold(
        _ mine: LampPersonalDeletionLedger.Entry, other: LampPersonalDeletionLedger.Entry
    ) -> Bool {
        let joinedBefore = mine.presentSince != nil && mine.presentSince == other.presentSince
        return !mine.isDeleted(itemModified: nil) && !(joinedBefore && other.isDeleted(itemModified: nil))
    }

    /// A stored phone publication name and the matching automatic title
    /// are both required. A UUID mint belongs to a pair already split.
    static func foldsIntoDefault(_ set: LampHighlightSet, default survivor: LampHighlightSet) -> Bool {
        let prefix = "personal-highlights:"
        let suffix = "-highlights"
        guard LampExactID.same(survivor.id, prefix + LampTranslationID.original(survivor.translationID)),
              LampTranslationID.sameTranslation(set.translationID, survivor.translationID),
              !set.id.utf8.starts(with: prefix.utf8),
              let module = set.moduleID, module.hasSuffix(suffix)
        else { return false }
        let stem = String(module.dropLast(suffix.count))
        return !stem.isEmpty && LampExactID.same(stem, stem.lowercased()) &&
            UUID(uuidString: stem) == nil && LampExactID.same(set.name, "My \(stem.uppercased()) Highlights")
    }

    enum PathDeletion: Equatable {
        case done
        case remove(String)
        case ambiguous
    }

    static func pathDeletion(owner: String?, ambiguous: Bool) -> PathDeletion {
        if ambiguous { return .ambiguous }
        return owner.map(PathDeletion.remove) ?? .done
    }

    /// The file deletions a pass queues for highlight sets the ledger
    /// records as deleted, by path, each at its deletion's time.
    ///
    /// The held paths include gathered files and members held without
    /// an export, including folded phone files. Skip a held path when
    /// its set outlived the deletion by the ledger's rule. The sweep
    /// checks the set's stored second because the reader may have edited
    /// the set or made it again under the same ID.
    /// A deletion queued for its path would win over the copy held, which
    /// the plan never sends while one is queued, and the ledger keeps the
    /// entry for good, so the set would never go up again. A set deleted
    /// after its copy was gathered is still deleted by that rule, so its
    /// stale copy doesn't hide the deletion.
    ///
    /// Nor for a path another set here now publishes (`lastModified` holds
    /// every set that exists): the mapping outlives a deleted set, and the
    /// phone names a new set on a translation by the module ID the old one
    /// had, so the deletion asked of that path for good would tombstone the
    /// new set's file and reap it.
    public static func queuedDeletions(
        in ledger: LampPersonalDeletionLedger,
        moduleIDs: [String: String],
        held: Set<String>,
        lastModified: [String: Int]
    ) -> [String: Int64] {
        let names = exactModuleIDs(moduleIDs)
        let owners = setIDsByModule(names, existingSetIDs: lastModified.keys)
        // The outgoing queue still shares a path between module spellings.
        let occupied = Set(owners.keys.map(\.string))
        var deletions: [String: Int64] = [:]
        for (setID, entry) in ledger.entries[.highlightSet] ?? [:] {
            guard let deletedAt = entry.deletedAt,
                  let moduleID = names[LampExactID(setID)],
                  !occupied.contains(moduleID) || LampExactID.same(owners[LampExactID(moduleID)], setID),
                  let path = try? LampSyncFolderLayout.modulePath(
                      kind: .highlights, moduleID: moduleID
                  ),
                  !held.contains(path) || entry.isDeleted(itemModified: lastModified[setID])
            else { continue }
            // Sets deleted one after another can have shared the path. The
            // last deletion is of the file there now.
            deletions[path] = max(deletions[path] ?? .min, deletedAt)
        }
        return deletions
    }

    /// Every set ID the server's highlight modules claim, by the module ID
    /// each is published under.
    ///
    /// One listing of the highlights folder, and one read per module. Small:
    /// a highlights module holds one set.
    public static func discover(
        in store: any LampSyncRemoteStore
    ) async throws -> [LampExactID: String] {
        try await discoverSets(in: store).mapValues(\.moduleID)
    }

    static func discoverSets(
        in store: any LampSyncRemoteStore, foldedRevisions: [LampExactID: String] = [:]
    ) async throws -> [LampExactID: (moduleID: String, translationID: String?)] {
        guard let entries = try await store.list(
            directory: LampSyncContentKind.highlights.rawValue
        ) else { return [:] }

        var found: [LampExactID: (moduleID: String, translationID: String?)] = [:]
        for entry in entries where !entry.isDirectory {
            // Discovery for an unrelated new set need not open a folded
            // file whose exact name and revision this source already knows.
            if let known = foldedRevisions[LampExactID(entry.path)], known == entry.revision { continue }
            guard let moduleID = LampSyncFolderLayout.remoteModuleID(of: entry.path),
                  let file = try? await store.read(path: entry.path),
                  let set = (try? LampWebDAVPersonalArchiveAdapter.highlightSet(
                      in: file.data
                  )) ?? nil
            else { continue }
            found[LampExactID(set.id)] = (moduleID, set.translationID)
        }
        return found
    }

    /// A module ID for a set the server has never heard of.
    ///
    /// Only after `discover` has shown that nothing there claims it —
    /// otherwise this is how a library ends up with the same highlights under
    /// two modules. Derived from the set's own ID so it is recognisable, and
    /// made safe for a path.
    ///
    /// `taken` includes recorded, discovered, tombstoned and reserved names. Without
    /// it the name is a pure function of the set ID, and two different sets
    /// can land on one module — a set here called "ESVs" mints
    /// `esvs-highlights`, which is exactly what the phone names an ESVs set
    /// of its own. The two sets would then share a file and merge into each
    /// other. A taken name takes a number, as the phone does.
    public static func mintedModuleID(
        forSet setID: String,
        avoiding taken: Set<String> = []
    ) -> String {
        var names = TakenNames()
        for id in taken { names.reserve(id) }
        return names.mint(forSet: setID)
    }

    /// Keep the published spelling, but reserve every spelling that would
    /// occupy the same file on the Mac or phone.
    struct TakenNames {
        private var keys: Set<String> = []

        @discardableResult
        mutating func reserve(_ id: String) -> Bool {
            keys.insert(LampBookMediaFiles.fileSystemKey(id)).inserted
        }

        mutating func mint(forSet setID: String) -> String {
            let safe = String(setID.map { character in
                character.isLetter || character.isNumber || character == "-" || character == "_"
                    ? Character(character.lowercased())
                    : "-"
            })
            let trimmed = safe.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let base = "\(trimmed.isEmpty ? "set" : trimmed)-highlights"
            if reserve(base) { return base }
            for suffix in 2...99 {
                let candidate = "\(base)-\(suffix)"
                if reserve(candidate) { return candidate }
            }
            while true {
                let candidate = "\(base)-\(UUID().uuidString.prefix(8).lowercased())"
                if reserve(candidate) { return candidate }
            }
        }
    }
}

public extension LampSyncHighlightModules {
    /// Which highlight set each module ID stands for, for a pass that has to
    /// act on a path rather than a set.
    ///
    /// Built from the sets that **exist**, not from the whole recorded
    /// mapping, because the mapping outlives the sets in it. A record of a
    /// file is forgotten when the file goes; a set's module ID is not, so a
    /// set deleted here leaves its entry behind. Meanwhile the phone names a
    /// new set on the same translation `<translation>-highlights` again — the
    /// `-2` suffix is only used while a module of that ID still exists there
    /// — so the same module ID comes back pointing at a different set.
    ///
    /// Inverting the whole mapping then leaves that module ID resolving to
    /// whichever entry came out of the dictionary first, which is unordered
    /// and seeded per process: the same library would act on the right set
    /// one run and on a set that no longer exists the next, reporting success
    /// either way. Restricting it to live sets makes the stale entry
    /// unreachable rather than merely unlikely.
    static func setIDsByModule(
        _ moduleIDsBySet: [LampExactID: String],
        existingSetIDs: some Sequence<String>
    ) -> [LampExactID: String] {
        Dictionary(
            existingSetIDs.compactMap { setID in
                moduleIDsBySet[LampExactID(setID)].map { (LampExactID($0), setID) }
            },
            uniquingKeysWith: { first, _ in first }
        )
    }
}
