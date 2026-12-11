import Foundation
import LampCore
import LampModuleKit
import Testing

/// A writing saved or deleted here is dated by one stamp: after the copy and
/// the deletion it follows, and recorded in the deletion ledger as itself.
/// A copy stored as sync carries it, ten minutes ahead of the clock, stands
/// in for another device whose clock is fast.
struct LampWritingSaveStampTests {
    private let ahead = Int(Date().timeIntervalSince1970) + 600

    private func library() -> (LampLibrary, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (LampLibrary(rootURL: root), root)
    }

    private func writing(_ content: String, modified: Int? = nil) -> LampDevotional {
        LampDevotional(
            id: "W1", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Grace", content: content,
            created: Date(timeIntervalSince1970: 1_800_000_000),
            lastModified: modified.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }

    private func storedSecond(_ library: LampLibrary) async throws -> Int? {
        try await library.personalDevotional(id: "W1")?.lastModified.map { Int($0.timeIntervalSince1970) }
    }

    /// Dated by the clock alone, an edit of a copy dated ahead went in older
    /// than it, and a device still holding that copy kept it at the merge.
    @Test func anEditOfACopyDatedAheadIsStoredAfterIt() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)

        try await library.savePersonalDevotional(writing("mine"))
        #expect(try await storedSecond(library) == ahead + 1)
        try await library.savePersonalDevotional(writing("mine, again"))
        #expect(try await storedSecond(library) == ahead + 2)
        #expect(LampSyncMerge.decide(localModified: ahead + 2, incomingModified: ahead, sameContent: false) == .local)
    }

    /// The save is recorded at or after the start of the second it's stored
    /// as, so the ledger compares it exactly: a deletion made after it, even
    /// by the clock alone as an older app makes one, deletes it.
    @Test func aSaveIsRecordedAsTheSecondItIsStoredAs() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)
        try await library.savePersonalDevotional(writing("mine"))
        let second = try #require(try await storedSecond(library))

        var ledger = try await library.personalDeletionLedger()
        let presence = try #require(ledger.entry(.devotional, "W1")?.presentSince)
        #expect(presence >= Int64(second) * 1_000)
        #expect(ledger.isDeleted(.devotional, "W1", itemModified: second) == false)

        ledger.recordDeletion(.devotional, "W1", at: LampPersonalSaveStamp.milliseconds(Date()))
        #expect(ledger.isDeleted(.devotional, "W1", itemModified: second))
    }

    /// Deleting a copy sync carried in, dated ahead, deletes it everywhere:
    /// at the clock alone, the deletion fell inside that copy's second, which
    /// the ledger reads as before the save.
    @Test func deletingACopyDatedAheadDeletesItEverywhere() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let (other, otherRoot) = self.library()
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        try await library.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)
        try await other.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)

        try await library.deletePersonalDevotional(id: "W1")
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.isDeleted(.devotional, "W1", itemModified: ahead))

        try await other.mergePersonalDeletionLedger(ledger)
        try await other.applyPersonalDeletionLedger()
        #expect(try await other.personalDevotional(id: "W1") == nil)
    }

    /// Two writers saving in one second (an editor and a chat turn) were
    /// stored as the same second, so the first one's held save went in over
    /// the second's. Each save now takes its own second.
    @Test func aHeldSaveAfterAnotherWritersSaveIsRefused() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)
        let editor = try #require(try await library.savePersonalDevotional(writing("editor")).lastModified)
        try await library.savePersonalDevotional(writing("chat turn"))

        #expect(try await library.savePersonalDevotional(writing("editor, again"), overCopySavedAt: editor) == .newer)
        #expect(try await library.personalDevotional(id: "W1")?.content == "chat turn")
    }

    /// A writing saved again after a deletion is dated after it, so the save
    /// survives the deletion and beats the copy that was deleted.
    @Test func aSaveAfterADeletionIsDatedAfterIt() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)
        try await library.deletePersonalDevotional(id: "W1")

        try await library.savePersonalDevotional(writing("written again"))
        let second = try #require(try await storedSecond(library))
        #expect(second > ahead)
        #expect(LampSyncMerge.decide(localModified: second, incomingModified: ahead, sameContent: false) == .local)
        #expect(try await library.personalDeletionLedger().isDeleted(.devotional, "W1", itemModified: second) == false)
    }

    /// A deletion after a save the ledger recorded exactly is dated after
    /// that save, not pushed to the end of the copy's second: pushed there,
    /// it tied with an edit made after it on a device still holding the copy,
    /// and a tie deletes.
    @Test func anEditElsewhereAfterADeletionSurvivesIt() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let (other, otherRoot) = self.library()
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        // Saved here, a second after a copy dated ahead, and recorded exactly.
        try await library.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)
        try await library.savePersonalDevotional(writing("mine"))
        let second = try #require(try await storedSecond(library))
        // The other device has that copy, and edits it after the deletion here.
        try await other.savePersonalDevotional(writing("mine", modified: second), preserveLastModified: true)
        try await library.deletePersonalDevotional(id: "W1")
        try await other.savePersonalDevotional(writing("mine, edited there"))

        try await other.mergePersonalDeletionLedger(try await library.personalDeletionLedger())
        try await other.applyPersonalDeletionLedger()
        #expect(try await other.personalDevotional(id: "W1")?.content == "mine, edited there")
    }

    /// Deleting a copy the ledger has no exact record of (one sync carried
    /// in, dated ahead) takes the first millisecond after its second; an edit
    /// of that copy made after the deletion on another device takes the one
    /// after it, so it survives the deletion rather than tying with it.
    @Test func anEditElsewhereAfterADeletionOfACopyDatedAheadSurvivesIt() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let (other, otherRoot) = self.library()
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        try await library.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)
        try await other.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)
        try await library.deletePersonalDevotional(id: "W1")
        try await other.savePersonalDevotional(writing("edited there"))

        try await other.mergePersonalDeletionLedger(try await library.personalDeletionLedger())
        try await other.applyPersonalDeletionLedger()
        #expect(try await other.personalDevotional(id: "W1")?.content == "edited there")
    }

    /// A writing the person imports from a file keeps the file's time, and
    /// is recorded present at it, in the same write, where it's ahead of the
    /// clock: at the clock, a presence behind the second it's stored as isn't
    /// read as its record.
    @Test func aHandImportedWritingDatedAheadIsRecordedAsItself() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let (source, sourceRoot) = self.library()
        defer { try? FileManager.default.removeItem(at: sourceRoot) }
        try await source.savePersonalDevotional(writing("theirs", modified: ahead), preserveLastModified: true)
        let url = sourceRoot.appendingPathComponent("W1.json")
        try await source.personalDevotionalDocument(id: "W1").jsonData.write(to: url)

        _ = try await library.importPersonalDevotional(from: url)
        #expect(try await storedSecond(library) == ahead)
        let presence = try #require(try await library.personalDeletionLedger().entry(.devotional, "W1")?.presentSince)
        #expect(presence >= Int64(ahead) * 1_000)
    }

    /// The rule itself, at its edges: a malformed second at either end of the
    /// range saturates rather than traps, one far in the past never outranks
    /// the clock, and none past the latest stamp is followed.
    @Test func theStampSaturatesAtEitherEndOfTheRange() {
        let latest: Int64 = 9_000_000_000_000_000_000
        #expect(LampPersonalSaveStamp.save(now: 5, storedSecond: .max, deletedAt: nil) == latest)
        #expect(LampPersonalSaveStamp.save(now: 5, storedSecond: .min, deletedAt: nil) == 5)
        #expect(LampPersonalSaveStamp.save(now: 5, storedSecond: nil, deletedAt: -1) == 5)
        #expect(LampPersonalSaveStamp.deletion(now: 5, presentSince: .max, storedSecond: nil) == latest)
        #expect(LampPersonalSaveStamp.deletion(now: 5, presentSince: nil, storedSecond: .max) == latest)
        #expect(LampPersonalSaveStamp.deletion(now: 5, presentSince: nil, storedSecond: .min) == 5)
        #expect(LampPersonalSaveStamp.deletion(now: 5, presentSince: 2_500, storedSecond: 2) == 2_501)
        #expect(LampPersonalSaveStamp.deletion(now: 5, presentSince: 1_500, storedSecond: 2) == 3_000)
    }
}
