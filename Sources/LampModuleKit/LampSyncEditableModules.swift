/// The record two files for the same module ID and kind can disagree about.
/// Creation time belongs to the local library and never breaks a tie.
public enum LampSyncEditableModules {
    public struct ModuleRecord: Sendable, Equatable {
        public let name: String
        public let description: String?
        public let author: String?
        public let version: String?
        public let renamedAt: Int64?

        public init(
            name: String, description: String? = nil, author: String? = nil,
            version: String? = nil, renamedAt: Int64?
        ) {
            self.name = name
            self.description = description
            self.author = author
            self.version = version
            self.renamedAt = renamedAt
        }

        fileprivate var fields: [String?] { [name, description, author, version] }

        public static func == (a: Self, b: Self) -> Bool {
            a.renamedAt == b.renamedAt && a.fields.elementsEqual(b.fields, by: LampExactID.same)
        }
    }

    /// The later rename wins. On a tie compare fields in file order, absent
    /// before present, by the bytes SQLite stores, including Unicode spelling.
    public static func recordAfter(_ a: ModuleRecord, _ b: ModuleRecord) -> Bool {
        if a.renamedAt != b.renamedAt {
            guard let t = a.renamedAt else { return false }
            return b.renamedAt.map { t > $0 } ?? true
        }
        for (x, y) in zip(a.fields, b.fields) where !LampExactID.same(x, y) {
            guard let x else { return false }
            return y.map { $0.utf8.lexicographicallyPrecedes(x.utf8) } ?? true
        }
        return false
    }

    /// Take the whole record, so the order of imports cannot change it
    /// (`joinRecord_comm`, `joinRecord_assoc`, `joinRecord_idem`).
    public static func joinRecord(_ a: ModuleRecord, _ b: ModuleRecord) -> ModuleRecord {
        recordAfter(a, b) ? a : b
    }

    /// A slow clock must not undo a rename here (`aRenameHoldsWhereItWasMade`).
    /// Nil means no later millisecond can be represented.
    public static func stampRecord(now: Int64, held: Int64?) -> Int64? {
        guard let held else { return now }
        guard held < Int64.max else { return nil }
        return max(now, held + 1)
    }
}
