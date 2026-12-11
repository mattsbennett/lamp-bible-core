import Foundation
import GRDB
import LampCore
import Testing

/// The held save, over a table shaped as the phone keeps its writings
/// (`devotional_entries`, keyed by `id`, dated by `last_modified`), beside the
/// same deletion ledger: what both apps' saves of a writing come down to.
struct LampPersonalHeldSaveTests {
    private static let secondOf = "SELECT last_modified FROM devotional_entries WHERE id = ?"
    private let now: Int64 = 1_790_000_000_000

    private func database() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE devotional_entries (id TEXT PRIMARY KEY, content TEXT NOT NULL, last_modified INTEGER);
                CREATE TABLE personal_sync_ledger (
                    kind TEXT NOT NULL, item_key TEXT NOT NULL,
                    present_since INTEGER, deleted_at INTEGER,
                    PRIMARY KEY (kind, item_key)
                );
                """)
        }
        return queue
    }

    private func store(_ content: String, second: Int, in queue: DatabaseQueue) throws {
        try queue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO devotional_entries (id, content, last_modified) VALUES ('W1', ?, ?)",
                arguments: [content, second]
            )
        }
    }

    private func save(
        _ content: String, held: LampPersonalLedgerStore.Held, in queue: DatabaseQueue, at now: Int64? = nil,
        datedAfter: Int? = nil
    ) throws -> LampPersonalLedgerStore.HeldSave {
        try queue.write { db in
            try LampPersonalLedgerStore.saveHeld(
                db, .devotional, "W1", storedSecondStatement: Self.secondOf, held: held,
                datedAfter: datedAfter, now: now ?? self.now
            ) { stamp in
                try db.execute(
                    sql: "INSERT OR REPLACE INTO devotional_entries (id, content, last_modified) VALUES ('W1', ?, ?)",
                    arguments: [content, Int(stamp / 1_000)]
                )
            }
        }
    }

    private func stored(_ queue: DatabaseQueue) throws -> (content: String, second: Int)? {
        try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT content, last_modified FROM devotional_entries WHERE id = 'W1'")
                .map { ($0["content"], $0["last_modified"]) }
        }
    }

    private func entry(_ queue: DatabaseQueue) throws -> LampPersonalDeletionLedger.Entry? {
        try queue.read { try LampPersonalLedgerStore.entry($0, .devotional, "W1") }
    }

    /// A choice between two copies is dated after the other one too, the
    /// later of the two, and recorded as itself; after one dated so late that
    /// no stamp comes after it, nothing is written, so the person is told
    /// rather than shown the same disagreement again.
    @Test func aChoiceIsDatedAfterBothCopies() throws {
        let queue = try database()
        try store("here", second: 1_790_000_100, in: queue)
        guard case .saved(let stamp) = try save("chosen", held: .nothing, in: queue, datedAfter: 1_790_000_300)
        else { Issue.record("not saved"); return }
        #expect(stamp == 1_790_000_301_001)
        #expect(try stored(queue)?.second == 1_790_000_301)
        #expect(try entry(queue)?.presentSince == stamp)

        #expect(throws: LampLibraryError.self) {
            try save("too late", held: .nothing, in: queue, datedAfter: .max)
        }
        #expect(try stored(queue)?.content == "chosen")
        #expect(try entry(queue)?.presentSince == stamp)
    }

    /// A save over the copy it holds goes in, dated after it and recorded
    /// present at that very stamp; over a copy saved since, it writes nothing.
    @Test func aSaveOverANewerCopyWritesNothing() throws {
        let queue = try database()
        try store("mine", second: 1_790_000_100, in: queue)
        try store("phone", second: 1_790_000_200, in: queue)

        #expect(try save("mine, edited", held: .copy(savedAt: 1_790_000_100), in: queue) == .newer)
        #expect(try stored(queue)?.content == "phone")
        #expect(try entry(queue) == nil)

        guard case .saved(let stamp) = try save("mine, after all", held: .copy(savedAt: 1_790_000_200), in: queue)
        else { Issue.record("not saved"); return }
        #expect(try stored(queue)?.content == "mine, after all")
        #expect(try stored(queue)?.second == 1_790_000_201)
        #expect(try entry(queue)?.presentSince == stamp)
    }

    /// Held, a writing deleted meanwhile isn't saved back: nothing written,
    /// and the deletion left as it was, so it still wins.
    @Test func aSaveOverAHeldCopyThatIsGoneWritesNothing() throws {
        let queue = try database()
        try queue.write { try LampPersonalLedgerStore.recordDeletion($0, .devotional, "W1", at: now - 5_000) }
        let deletion = try entry(queue)

        #expect(try save("edited", held: .copy(savedAt: 1_790_000_100), in: queue) == .notStored)
        #expect(try save("edited", held: .copy(savedAt: nil), in: queue) == .notStored)
        #expect(try stored(queue) == nil)
        #expect(try entry(queue) == deletion)
    }

    /// Holding whatever copy is stored, any stored copy will do.
    @Test func aSaveOverWhateverIsStoredGoesIn() throws {
        let queue = try database()
        try store("phone", second: 1_790_000_200, in: queue)
        #expect(try save("edited", held: .copy(savedAt: nil), in: queue) != .newer)
        #expect(try stored(queue)?.content == "edited")
    }

    /// A copy or none: a writing deleted on another device while it was held
    /// is saved back, after the deletion, so it outlives it.
    @Test func aCopyOrNoneSavesAWritingDeletedMeanwhileBack() throws {
        let queue = try database()
        let deletedAt = now + 2_500
        try queue.write { try LampPersonalLedgerStore.recordDeletion($0, .devotional, "W1", at: deletedAt) }

        guard case .saved(let stamp) = try save("put back", held: .copyOrNone(savedAt: 1_790_000_100), in: queue)
        else { Issue.record("not saved"); return }
        #expect(stamp > deletedAt)
        let second = try #require(try stored(queue)?.second)
        #expect(try entry(queue)?.isDeleted(itemModified: second) == false)
        // But not over a copy saved since.
        try store("phone", second: second + 10, in: queue)
        #expect(try save("again", held: .copyOrNone(savedAt: second), in: queue) == .newer)
    }

    /// Holding nothing, a save goes in over whatever is stored, still dated
    /// after it.
    @Test func aSaveHoldingNothingGoesInAfterTheStoredCopy() throws {
        let queue = try database()
        try store("ahead", second: 1_790_000_600, in: queue)
        guard case .saved = try save("mine", held: .nothing, in: queue) else { Issue.record("not saved"); return }
        #expect(try stored(queue)?.second == 1_790_000_601)
    }

    /// A deletion is recorded after the save it removes, read before the row
    /// goes: here a copy dated ahead with no exact record, so after its second.
    @Test func aDeletionIsRecordedAfterTheSaveItRemoves() throws {
        let queue = try database()
        try store("ahead", second: 1_790_000_600, in: queue)
        try queue.write { db in
            try LampPersonalLedgerStore.recordDeletion(
                db, .devotional, "W1", storedSecondStatement: Self.secondOf, now: now
            )
            try db.execute(sql: "DELETE FROM devotional_entries WHERE id = 'W1'")
        }
        #expect(try entry(queue)?.deletedAt == 1_790_000_601_000)
        #expect(try entry(queue)?.isDeleted(itemModified: 1_790_000_600) == true)
    }
}
