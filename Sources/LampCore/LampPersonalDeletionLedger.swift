import Foundation

/// Kinds of personal content whose deletions sync between devices.
public enum LampPersonalItemKind: String, CaseIterable, Sendable {
    case devotional
    case note
    case highlightSet
    case highlight
    case highlightTheme
}

/// When each personal item was last saved on a device and when it was deleted.
///
/// Sync merges content as a union, so on its own a deletion is undone by the
/// next device that still has a copy. Kept beside the content, this record lets
/// each device tell a copy that predates a deletion — dropped — from a change
/// made after it — kept. Times are milliseconds since 1970.
public struct LampPersonalDeletionLedger: Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var presentSince: Int64?
        public var deletedAt: Int64?

        public init(presentSince: Int64? = nil, deletedAt: Int64? = nil) {
            self.presentSince = presentSince
            self.deletedAt = deletedAt
        }

        /// Whether the item was deleted after the copy at hand: the later of
        /// its last recorded save and `itemModified` (in seconds, as content
        /// records it), when known.
        public func isDeleted(itemModified: Int?) -> Bool {
            guard let deletedAt else { return false }
            // These times are milliseconds; `itemModified` comes from the
            // file in **seconds**, so the two are not comparable as they
            // stand.
            //
            // A `presentSince` at or after the start of that second **is**
            // the record of that save, so it is compared exactly — there is
            // no ambiguity left to resolve, and resolving it anyway made a
            // note deleted moments after it was written come back on every
            // device, for good.
            //
            // Without one, nothing says where in the second the save
            // happened, so the end of it is assumed: a deletion counts only
            // once the second has passed. That errs towards keeping the
            // copy, which is the side to err on — one kept that should have
            // gone can be deleted again; one deleted that should have been
            // kept is gone.
            //
            // Modelled as `tombstoneDeletesSecondsCopy`.
            let presence: Int64
            switch (presentSince, itemModified) {
            case let (saved?, modified?) where saved >= Int64(modified) * 1_000:
                presence = saved
            case let (saved, modified?):
                presence = max(saved ?? .min, (Int64(modified) + 1) * 1_000)
            case let (saved, nil):
                presence = saved ?? .min
            }
            return deletedAt >= presence
        }

        func merged(with other: Entry) -> Entry {
            Entry(
                presentSince: Self.later(presentSince, other.presentSince),
                deletedAt: Self.later(deletedAt, other.deletedAt)
            )
        }

        fileprivate static func later(_ a: Int64?, _ b: Int64?) -> Int64? {
            switch (a, b) {
            case let (a?, b?): max(a, b)
            case let (a?, nil): a
            case let (nil, b): b
            }
        }
    }

    public private(set) var entries: [LampPersonalItemKind: [String: Entry]] = [:]

    public init() {}

    public var isEmpty: Bool { entries.values.allSatisfy(\.isEmpty) }

    public var hasDeletions: Bool {
        entries.values.contains { $0.values.contains { $0.deletedAt != nil } }
    }

    public func entry(_ kind: LampPersonalItemKind, _ key: String) -> Entry? {
        entries[kind]?[key]
    }

    public func isDeleted(_ kind: LampPersonalItemKind, _ key: String, itemModified: Int?) -> Bool {
        entry(kind, key)?.isDeleted(itemModified: itemModified) ?? false
    }

    public func entries(of kind: LampPersonalItemKind) -> [String: Entry] {
        entries[kind] ?? [:]
    }

    /// A synced writing can arrive before the ledger recording its save.
    /// If the row alone defeats a deletion, carry that fact to peers that
    /// don't hold the row yet. Use its second and the smallest adjustment
    /// past the deletion, so repeated passes never advance the clock.
    mutating func accountForStoredWriting(_ id: String, modified: Int) {
        guard let entry = entry(.devotional, id), entry.isDeleted(itemModified: nil),
              !entry.isDeleted(itemModified: modified) else { return }
        recordPresence(.devotional, id, at: LampPersonalSaveStamp.startOfSecond(Int64(modified)))
    }

    public mutating func set(_ entry: Entry, kind: LampPersonalItemKind, key: String) {
        entries[kind, default: [:]][key] = entry
    }

    /// Records a save of the item at `time`, keeping the later of it and any
    /// save already recorded — and never at or before the deletion it
    /// undoes.
    ///
    /// A device that receives a deletion and then writes the item again
    /// must have its writing win. Stamped with the wall clock alone it does
    /// not, if that clock is behind the one that recorded the deletion: the
    /// item is taken away again on the next pass, on every device, and the
    /// person's second attempt is lost as quietly as the first.
    ///
    /// `stampSet` in the model, which plan progress already followed and
    /// this did not. Found by a Codex review.
    public mutating func recordPresence(_ kind: LampPersonalItemKind, _ key: String, at time: Int64) {
        var entry = entry(kind, key) ?? Entry()
        entry.presentSince = Entry.later(
            entry.presentSince, max(time, entry.deletedAt.map { $0 + 1 } ?? time)
        )
        set(entry, kind: kind, key: key)
    }

    /// Records a deletion of the item at `time`, keeping the later of it and
    /// any deletion already recorded — and never at or before the save it
    /// undoes, for the same reason. `stampCleared` in the model.
    public mutating func recordDeletion(_ kind: LampPersonalItemKind, _ key: String, at time: Int64) {
        var entry = entry(kind, key) ?? Entry()
        entry.deletedAt = Entry.later(
            entry.deletedAt, max(time, entry.presentSince.map { $0 + 1 } ?? time)
        )
        set(entry, kind: kind, key: key)
    }

    // MARK: - Keys

    /// Highlights have no lasting identity of their own, so one is known by
    /// where it is and how it looks. Every client keys them this way, or a
    /// deletion recorded on one never matches the copy on another.
    public static func highlightKey(
        setID: String,
        reference: Int,
        start: Int,
        end: Int,
        style: Int,
        color: String?
    ) -> String {
        [setID, String(reference), String(start), String(end), String(style), color ?? ""]
            .joined(separator: "\u{1F}")
    }

    public static func highlightThemeKey(setID: String, color: String, style: Int) -> String {
        [setID, color, String(style)].joined(separator: "\u{1F}")
    }

    public mutating func merge(_ other: LampPersonalDeletionLedger) {
        for (kind, items) in other.entries {
            for (key, entry) in items {
                set(self.entry(kind, key)?.merged(with: entry) ?? entry, kind: kind, key: key)
            }
        }
    }

    // MARK: - File format

    private struct File: Codable {
        var formatVersion: Int
        var items: [String: [String: Entry]]
    }

    public static let formatVersion = 1

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(File(
            formatVersion: Self.formatVersion,
            items: Dictionary(uniqueKeysWithValues: entries.map { ($0.key.rawValue, $0.value) })
        ))
    }

    /// Kinds this version doesn't know are passed over, so a later version's
    /// additions don't stop the rest being read.
    public static func decode(_ data: Data) throws -> LampPersonalDeletionLedger {
        let file = try JSONDecoder().decode(File.self, from: data)
        var ledger = LampPersonalDeletionLedger()
        for (rawKind, items) in file.items {
            guard let kind = LampPersonalItemKind(rawValue: rawKind) else { continue }
            for (key, entry) in items { ledger.set(entry, kind: kind, key: key) }
        }
        return ledger
    }
}
