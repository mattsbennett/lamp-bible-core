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

    /// An imported rename must leave room for a later one here.
    public static func renameTime(_ stored: Int64?) -> Int64? {
        guard let stored, (0..<Int64.max).contains(stored) else { return nil }
        return stored
    }

    public static func moduleFileReadOnly(isEditable: Int64?) -> Bool {
        isEditable.map { $0 != 1 } ?? false
    }

    /// Only an installed file the client can take in whole becomes editable.
    public static func adoptsInstalled(
        adopts: Bool, readOnly: Bool, repeatedVerse: Bool, itemHeldElsewhere: Bool, idRefused: Bool
    ) -> Bool {
        adopts && !readOnly && !repeatedVerse && !itemHeldElsewhere && !idRefused
    }

    /// Only a first adoption can carry the choice into the ledger.
    package static func adoptionKeeps(
        held: ModuleRecord?, pickedAt: Int64?
    ) -> (keepDeleted: Bool, presentAt: Int64?) {
        let picked = held == nil ? pickedAt : nil
        return (picked != nil, picked)
    }

    public enum ArrivalRoute: Equatable, Sendable {
        case mergeCollection, mergeModule, install
    }

    /// The library decides by what it holds. The file's flag has no say
    /// (`anEditableModuleIsNeverMadeReadOnly`).
    public static func arrivalRoute(collection: Bool, heldEditable: Bool) -> ArrivalRoute {
        if collection { return .mergeCollection }
        return heldEditable ? .mergeModule : .install
    }

    public enum ModuleRemoval: Equatable, Sendable {
        case absent, changed, remove
    }

    /// A direct removal has no gather. During a pass the decision must
    /// still describe the copy that was gathered.
    public static func removal<Revision: Equatable>(
        held: Bool, gathered: Revision?, current: Revision?
    ) -> ModuleRemoval {
        guard held else { return .absent }
        return gathered == nil || gathered == current ? .remove : .changed
    }

    package enum RemovalFate: Equatable, Sendable {
        case goesWithModule, rescued
    }

    /// A matching export digest covers every row except a pending conflict.
    /// Otherwise the last agreed list must cover this key at this save second.
    package static func removalFate(
        pendingConflict: Bool, exportAgreed: Bool, agreedSecond: Int?, second: Int, authored: Bool
    ) -> RemovalFate {
        guard authored else { return .goesWithModule }
        if pendingConflict || (!exportAgreed && agreedSecond != second) { return .rescued }
        return .goesWithModule
    }

    /// Recording a rename the file lacks as agreed would leave other
    /// devices with the older name (`aRecordTheFileLacksGoesBackUp`).
    public static func answersOwnExport(unchanged: Bool, held: ModuleRecord, arrived: ModuleRecord) -> Bool {
        unchanged && joinRecord(held, arrived) == arrived
    }
}
