import Foundation
import LampModuleKit

extension LampSyncLibraryPass {
    /// The items a pass removed here because another device deleted them,
    /// beyond the paths in `outcome.deletedLocally`.
    ///
    /// The personal ledger removes them before the file plan is made, so the
    /// plan never lists them. Their pictures, documents, marks and decks are
    /// not counted. Nothing here is saved or published, and no client should
    /// start a pass because of it.
    public struct Removals: Equatable, Sendable {
        /// A note, a writing, a highlight, or a highlight set or theme. What
        /// went with a set is named beside it.
        public struct Item: Hashable, Comparable, Sendable {
            public let kind: LampPersonalItemKind
            /// As the deletion ledger names it, compared byte for byte.
            public let id: LampExactID

            public init(kind: LampPersonalItemKind, id: LampExactID) {
                self.kind = kind
                self.id = id
            }

            public static func < (lhs: Item, rhs: Item) -> Bool {
                (lhs.kind.rawValue, lhs.id) < (rhs.kind.rawValue, rhs.id)
            }
        }

        /// Less those in a module whose own path is in
        /// `outcome.deletedLocally`.
        public internal(set) var items: [Item] = []

        public var isEmpty: Bool { items.isEmpty }

        public init() {}
    }
}

/// Collects the items and files a pass removes as they go, so a pass that
/// stops partway still knows what it had removed.
///
/// An item is a row the ledger's transaction deleted. An item deleted on this
/// device has lost its row already, so it never counts.
final class LampSyncPassRemovals: @unchecked Sendable {
    struct Item {
        let kind: LampPersonalItemKind
        let id: String
        let moduleID: String?
    }

    private let lock = NSLock()
    /// Each item with the sync path of the module that held it.
    private var items: [LampSyncLibraryPass.Removals.Item: String?] = [:]
    /// The sync path of each file deleted because another device deleted it.
    private var deleted: Set<LampExactID> = []

    var files: [String] { lock.withLock { deleted }.sorted().map(\.string) }

    func note(file path: String) { lock.withLock { _ = deleted.insert(LampExactID(path)) } }

    func note(_ removed: [Item]) {
        lock.withLock {
            for item in removed {
                let kind: LampSyncContentKind? = switch item.kind {
                case .note: .notes
                case .devotional: .devotionals
                default: nil
                }
                let path = kind.flatMap { kind in
                    item.moduleID.flatMap { try? LampSyncFolderLayout.modulePath(kind: kind, moduleID: $0) }
                }
                items[.init(kind: item.kind, id: LampExactID(item.id))] = .some(path)
            }
        }
    }

    /// Takes in what a pass that is ending now had removed.
    func absorb(_ other: LampSyncPassRemovals) {
        let (items, deleted) = other.lock.withLock { (other.items, other.deleted) }
        lock.withLock {
            self.items.merge(items) { _, new in new }
            self.deleted.formUnion(deleted)
        }
    }

    /// What to report beside `deletedLocally` and what `counted` already
    /// holds.
    func report(
        besides deletedLocally: [String] = [], counted: LampSyncLibraryPass.Removals = .init()
    ) -> LampSyncLibraryPass.Removals {
        let items = lock.withLock { self.items }
        let named = Set(deletedLocally.map(LampExactID.init)), counted = Set(counted.items)
        var result = LampSyncLibraryPass.Removals()
        result.items = items.filter { item, module in
            !counted.contains(item) && (module.map { !named.contains(LampExactID($0)) } ?? true)
        }.keys.sorted()
        return result
    }
}
