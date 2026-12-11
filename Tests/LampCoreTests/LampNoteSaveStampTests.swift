import Foundation
import LampCore
import LampModuleKit
import Testing

/// A note saved or deleted here is dated by one stamp, as a writing is:
/// after the copy and the deletion it follows, and recorded in the deletion
/// ledger as itself. A note kept with its own time ten minutes ahead of the
/// clock stands in for one synced from a device whose clock is fast.
struct LampNoteSaveStampTests {
    private let ahead = Int(Date().timeIntervalSince1970) + 600
    private let id = "personal-notes:43011035"

    private func library() -> (LampLibrary, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (LampLibrary(rootURL: root), root)
    }

    private func note(_ content: String, modified: Int? = nil) -> LampVerseNote {
        LampVerseNote(
            id: id, reference: 43_011_035, content: content,
            lastModified: modified.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? Date()
        )
    }

    /// The note dated ahead, as sync carries it in from another device:
    /// stored with its own second, and recorded present nowhere here, so a
    /// deletion must come after its second to outrank it.
    private func carryIn(_ content: String, to library: LampLibrary) async throws {
        let (source, root) = self.library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await source.saveVerseNote(note(content, modified: ahead), preserveLastModified: true)
        let document = try await source.personalNotesDocument(bookNumber: 43)
        let url = root.appendingPathComponent(document.suggestedJSONFilename)
        try document.jsonData.write(to: url)
        _ = try await library.importPersonalStudyData(from: url, forSync: true)
        #expect(try await library.personalDeletionLedger().entry(.note, id) == nil, "carried in, not recorded")
    }

    private func storedSecond(_ library: LampLibrary) async throws -> Int? {
        try await library.verseNotes(reference: 43_011_035).first { $0.id == id }
            .map { Int($0.lastModified.timeIntervalSince1970) }
    }

    /// Dated by the clock alone, an edit of a note dated ahead went in older
    /// than it, and a device still holding that note kept it at the merge.
    @Test func anEditOfANoteDatedAheadIsStoredAfterIt() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveVerseNote(note("theirs", modified: ahead), preserveLastModified: true)

        let saved = try await library.saveVerseNote(note("mine"))
        #expect(try await storedSecond(library) == ahead + 1)
        #expect(Int(saved.lastModified.timeIntervalSince1970) == ahead + 1, "handed back as stored")
        try await library.saveVerseNote(note("mine, again"))
        #expect(try await storedSecond(library) == ahead + 2)
        #expect(LampSyncMerge.decide(localModified: ahead + 2, incomingModified: ahead, sameContent: false) == .local)
    }

    /// The save is recorded at or after the start of the second it's stored
    /// as, so the ledger compares it exactly: a deletion made after it, even
    /// by the clock alone as an older app makes one, deletes it.
    @Test func aNoteSaveIsRecordedAsTheSecondItIsStoredAs() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveVerseNote(note("theirs", modified: ahead), preserveLastModified: true)
        try await library.saveVerseNote(note("mine"))
        let second = try #require(try await storedSecond(library))

        var ledger = try await library.personalDeletionLedger()
        // The stamp itself: the first millisecond past the start of the
        // second after the copy's.
        #expect(second == ahead + 1)
        #expect(ledger.entry(.note, id)?.presentSince == Int64(ahead + 1) * 1_000 + 1)
        #expect(ledger.isDeleted(.note, id, itemModified: second) == false)
        // A deletion by the clock just after the save, elsewhere, deletes it.
        var elsewhere = ledger
        elsewhere.recordDeletion(.note, id, at: Int64(ahead + 1) * 1_000 + 2)
        ledger.merge(elsewhere)
        #expect(ledger.isDeleted(.note, id, itemModified: second))
    }

    /// Deleting a note dated ahead deletes it everywhere: at the clock alone,
    /// the deletion fell inside that note's second, which the ledger reads as
    /// before the save.
    @Test func deletingANoteDatedAheadDeletesItEverywhere() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let (other, otherRoot) = self.library()
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        try await carryIn("theirs", to: library)
        try await carryIn("theirs", to: other)

        try await library.deleteVerseNote(id: id)
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.isDeleted(.note, id, itemModified: ahead))

        try await other.mergePersonalDeletionLedger(ledger)
        try await other.applyPersonalDeletionLedger()
        #expect(try await storedSecond(other) == nil)
    }

    /// Emptying a note through the editor's save deletes it the same way.
    @Test func emptyingANoteDatedAheadDeletesItEverywhere() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await carryIn("theirs", to: library)

        #expect(try await library.setPersonalVerseNote(reference: 43_011_035, content: "  ") == nil)
        #expect(try await storedSecond(library) == nil)
        #expect(try await library.personalDeletionLedger().isDeleted(.note, id, itemModified: ahead))
    }

    /// A note the person imports from a file keeps the file's time, and is
    /// recorded present at it where it's ahead of the clock: at the clock, a
    /// presence behind the second it's stored as isn't read as its record,
    /// and a deletion made in that second lost to it.
    @Test func aHandImportedNoteDatedAheadIsRecordedAsItself() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let (source, sourceRoot) = self.library()
        defer { try? FileManager.default.removeItem(at: sourceRoot) }
        try await source.saveVerseNote(note("theirs", modified: ahead), preserveLastModified: true)
        let document = try await source.personalNotesDocument(bookNumber: 43)
        let url = sourceRoot.appendingPathComponent(document.suggestedJSONFilename)
        try document.jsonData.write(to: url)

        _ = try await library.importPersonalStudyData(from: url)
        #expect(try await storedSecond(library) == ahead)
        let presence = try #require(try await library.personalDeletionLedger().entry(.note, id)?.presentSince)
        #expect(presence >= Int64(ahead) * 1_000)
    }

    /// A note written again after a deletion is dated after it, so the save
    /// survives the deletion and beats the copy that was deleted.
    @Test func aNoteSavedAfterADeletionIsDatedAfterIt() async throws {
        let (library, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveVerseNote(note("theirs", modified: ahead), preserveLastModified: true)
        try await library.deleteVerseNote(id: id)

        let saved = try #require(try await library.setPersonalVerseNote(reference: 43_011_035, content: "written again"))
        let second = Int(saved.lastModified.timeIntervalSince1970)
        #expect(try await storedSecond(library) == second)
        #expect(second > ahead)
        #expect(LampSyncMerge.decide(localModified: second, incomingModified: ahead, sameContent: false) == .local)
        #expect(try await library.personalDeletionLedger().isDeleted(.note, id, itemModified: second) == false)
    }
}
