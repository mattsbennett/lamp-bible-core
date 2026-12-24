import Foundation
import GRDB
@testable import LampCore
import LampModuleKit
import Testing

/// Two devices that changed the same record at the same second, which is the
/// one case sync cannot decide for itself.
struct LampSyncConflictTests {
    private struct Devices {
        let root: URL
        let a: LampLibrary
        let b: LampLibrary

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-sync-conflict-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            a = LampLibrary(rootURL: root.appendingPathComponent("A"))
            b = LampLibrary(rootURL: root.appendingPathComponent("B"))
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private func writing(
        _ id: String,
        title: String,
        body: String,
        modified: Date
    ) -> LampDevotional {
        LampDevotional(
            id: id, moduleID: "personal-devotionals", moduleName: "My Writing",
            title: title, content: body, created: modified, lastModified: modified
        )
    }

    /// Saves both versions at one timestamp and hands device A the file device
    /// B would have published, which is what a sync run does.
    private func collide(
        _ devices: Devices,
        here: String,
        there: String,
        at moment: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) async throws -> URL {
        try await devices.a.savePersonalDevotional(
            writing("w", title: "Shared", body: here, modified: moment),
            preserveLastModified: true
        )
        try await devices.b.savePersonalDevotional(
            writing("w", title: "Shared", body: there, modified: moment),
            preserveLastModified: true
        )
        let file = devices.root.appendingPathComponent("w-\(UUID().uuidString).json")
        try await devices.b.personalDevotionalDocument(id: "w").jsonData.write(to: file)
        return file
    }

    /// The other client spells the same footnote with its keys in a
    /// different order — it encodes in declaration order where this package
    /// sorts them. Compared as text that reads as both devices having
    /// edited the entry, so the person is shown a conflict over something
    /// neither of them touched. Five of the user's notes were reported this
    /// way on 2026-10-18.
    ///
    /// It also invites a loop: each client adopts or republishes its own
    /// spelling of an entry the other just published, every pass, forever.
    @Test func theOtherClientsSpellingOfTheSameFootnoteIsNoDisagreement() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        func entry(footnotes: String) -> LampDevotional {
            LampDevotional(
                id: "w", moduleID: "personal-devotionals", moduleName: "My Writing",
                title: "Shared", content: "Body",
                footnotes: footnotes, created: moment, lastModified: moment
            )
        }
        try await devices.a.savePersonalDevotional(
            entry(footnotes: #"[{"id":"a","text":"A note"}]"#), preserveLastModified: true
        )
        try await devices.b.savePersonalDevotional(
            entry(footnotes: #"[{"text":"A note","id":"a"}]"#), preserveLastModified: true
        )
        let file = devices.root.appendingPathComponent("w-\(UUID().uuidString).json")
        try await devices.b.personalDevotionalDocument(id: "w").jsonData.write(to: file)

        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)

        #expect(try await devices.a.pendingSyncConflicts().isEmpty)
        #expect(try await devices.a.personalDevotionals().map(\.content) == ["Body"])
    }

    @Test func anEqualTimeDisagreementIsSetAsideRatherThanStoppingTheRun() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collide(devices, here: "Written here", there: "Written there")

        // The run finishes. Before, this threw and took the whole sync with it.
        let imported = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        #expect(imported.isEmpty)
        #expect(try await devices.a.personalDevotionals().map(\.content) == ["Written here"])

        let conflicts = try await devices.a.pendingSyncConflicts()
        #expect(conflicts.count == 1)
        let conflict = try #require(conflicts.first)
        #expect(conflict.kind == .devotional)
        #expect(conflict.itemKey == "w")
        #expect(conflict.thisDevicePreview == "Written here")
        #expect(conflict.otherDevicePreview == "Written there")
        #expect(conflict.thisDeviceModified == conflict.otherDeviceModified)
    }

    @Test func keepingTheOtherDeviceAdoptsItsVersionAndDatesItLater() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collide(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)

        let resolved = try #require(
            try await devices.a.resolveSyncConflict(id: conflict.id, keeping: .otherDevice)
        )
        #expect(resolved.content == "Written there")
        #expect(try await devices.a.personalDevotionals().map(\.content) == ["Written there"])
        #expect(try await devices.a.pendingSyncConflicts().isEmpty)

        // Later than both, so the choice wins on the next device rather than
        // meeting the same equal-time disagreement again.
        let kept = try #require(resolved.lastModified)
        let here = try #require(conflict.thisDeviceModified)
        let there = try #require(conflict.otherDeviceModified)
        #expect(kept > here)
        #expect(kept > there)
    }

    @Test func keepingThisDeviceRepublishesItRatherThanLeavingItEqual() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collide(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)

        let resolved = try #require(
            try await devices.a.resolveSyncConflict(id: conflict.id, keeping: .thisDevice)
        )
        #expect(resolved.content == "Written here")
        #expect(try await devices.a.pendingSyncConflicts().isEmpty)
        // Keeping what is already here still has to advance the clock, or the
        // other device offers its version again on the next run.
        let kept = try #require(resolved.lastModified)
        let there = try #require(conflict.otherDeviceModified)
        #expect(kept > there)
    }

    /// A choice is saved as an edit made here is: dated now, after both
    /// copies, and recorded present at that time. Dated a second ahead with
    /// no presence, as before, it outranked a deletion made just after it on
    /// the other device, which still held the copy it chose against.
    @Test func aDeletionElsewhereJustAfterAChoiceDeletesIt() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collide(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)

        let before = Int(Date().timeIntervalSince1970)
        let resolved = try #require(
            try await devices.a.resolveSyncConflict(id: conflict.id, keeping: .otherDevice)
        )
        let after = Int(Date().timeIntervalSince1970)
        let second = Int(try #require(resolved.lastModified).timeIntervalSince1970)
        // In the second it was made, not the one after: exactly, unless the
        // clock turned a second meanwhile.
        #expect(before == after ? second == before : second <= after, "dated now, not ahead of the clock")
        let presence = try #require(
            try await devices.a.personalDeletionLedger().entry(.devotional, "w")?.presentSince
        )
        #expect(presence >= Int64(second) * 1_000, "recorded as the second it is stored as")

        try await devices.b.deletePersonalDevotional(id: "w")
        try await devices.a.mergePersonalDeletionLedger(try await devices.b.personalDeletionLedger())
        try await devices.a.applyPersonalDeletionLedger()
        #expect(try await devices.a.personalDevotional(id: "w") == nil)
    }

    @Test func theSameDisagreementArrivingTwiceIsStillOneConflict() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collide(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        #expect(try await devices.a.pendingSyncConflicts().count == 1)
    }

    @Test func aConflictWhoseWritingWasDeletedHereStopsBeingOne() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collide(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        #expect(try await devices.a.pendingSyncConflicts().count == 1)

        try await devices.a.deletePersonalDevotional(id: "w")
        #expect(try await devices.a.pendingSyncConflicts().isEmpty)
    }

    @Test func dismissingAConflictLeavesThisDevicesVersionAlone() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collide(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)

        try await devices.a.discardSyncConflict(id: conflict.id)
        #expect(try await devices.a.pendingSyncConflicts().isEmpty)
        #expect(try await devices.a.personalDevotionals().map(\.content) == ["Written here"])
    }

    @Test func versionsThatAgreeNeverBecomeAConflict() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collide(devices, here: "The same", there: "The same")
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        #expect(try await devices.a.pendingSyncConflicts().isEmpty)
    }

    // MARK: - Notes

    /// Saves a note on both devices at one timestamp and hands device A the
    /// book document device B would have published.
    private func collideNotes(
        _ devices: Devices,
        here: String,
        there: String,
        title: String? = nil,
        reference: Int = 43_003_016,
        at moment: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) async throws -> URL {
        func note(_ body: String) -> LampVerseNote {
            LampVerseNote(
                id: "personal-notes:\(reference)",
                reference: reference,
                title: title,
                content: body,
                lastModified: moment
            )
        }
        try await devices.a.saveVerseNote(note(here), preserveLastModified: true)
        try await devices.b.saveVerseNote(note(there), preserveLastModified: true)
        let document = try await devices.b.personalNotesDocument(bookNumber: reference / 1_000_000)
        let file = devices.root.appendingPathComponent(document.suggestedJSONFilename)
        try document.jsonData.write(to: file)
        return file
    }

    @Test func anEqualTimeNoteDisagreementIsSetAsideRatherThanStoppingTheRun() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collideNotes(devices, here: "Written here", there: "Written there")

        // The run finishes, and the rest of the book's notes would come with it.
        let result = try await devices.a.importPersonalStudyData(from: file, forSync: true)
        #expect(result.importedCount == 0)
        #expect(try await devices.a.verseNotes(reference: 43_003_016).map(\.content) == ["Written here"])

        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)
        #expect(conflict.kind == .note)
        #expect(conflict.itemKey == "personal-notes:43003016")
        #expect(conflict.thisDevicePreview == "Written here")
        #expect(conflict.otherDevicePreview == "Written there")
    }

    /// An import someone chose from a file still stops and says so: there is a
    /// person right there to tell, and no sync run to protect.
    @Test func anImportSomeoneAskedForStillStopsOnANoteDisagreement() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collideNotes(devices, here: "Written here", there: "Written there")

        await #expect(throws: LampLibraryError.self) {
            _ = try await devices.a.importPersonalStudyData(from: file)
        }
        #expect(try await devices.a.pendingSyncConflicts().isEmpty)
        #expect(try await devices.a.verseNotes(reference: 43_003_016).map(\.content) == ["Written here"])
    }

    /// A note's choice is saved as an edit made here is: dated now, after
    /// both copies, and recorded present at that time. Dated a second ahead
    /// with its presence at the clock, as before, it outranked a deletion
    /// made just after it on the other device.
    @Test func aDeletionElsewhereJustAfterANoteChoiceDeletesIt() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collideNotes(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)
        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)

        let before = Int(Date().timeIntervalSince1970)
        _ = try await devices.a.resolveSyncConflict(id: conflict.id, keeping: .otherDevice)
        let after = Int(Date().timeIntervalSince1970)
        let kept = try #require(try await devices.a.verseNotes(reference: 43_003_016).first)
        #expect(kept.content == "Written there")
        let second = Int(kept.lastModified.timeIntervalSince1970)
        // In the second it was made, not the one after: exactly, unless the
        // clock turned a second meanwhile.
        #expect(before == after ? second == before : second <= after, "dated now, not ahead of the clock")
        let presence = try #require(
            try await devices.a.personalDeletionLedger().entry(.note, kept.id)?.presentSince
        )
        #expect(presence >= Int64(second) * 1_000, "recorded as the second it is stored as")

        try await devices.b.deleteVerseNote(id: kept.id)
        try await devices.a.mergePersonalDeletionLedger(try await devices.b.personalDeletionLedger())
        try await devices.a.applyPersonalDeletionLedger()
        #expect(try await devices.a.verseNotes(reference: 43_003_016).isEmpty)
    }

    @Test func keepingTheOtherDevicesNoteAdoptsItAndDatesItLater() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collideNotes(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)
        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)

        let resolved = try #require(
            try await devices.a.resolveSyncConflict(id: conflict.id, keeping: .otherDevice)
        )
        #expect(resolved.content == "Written there")
        #expect(try await devices.a.pendingSyncConflicts().isEmpty)

        // Saved under the key this library files notes by, not whatever id the
        // document carried, so it replaces the note rather than joining it.
        let stored = try await devices.a.verseNotes(reference: 43_003_016)
        #expect(stored.map(\.content) == ["Written there"])
        #expect(stored.map(\.id) == ["personal-notes:43003016"])

        let kept = try #require(resolved.lastModified)
        #expect(kept > (try #require(conflict.thisDeviceModified)))
        #expect(kept > (try #require(conflict.otherDeviceModified)))
    }

    @Test func keepingThisDevicesNoteRepublishesItRatherThanLeavingItEqual() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collideNotes(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)
        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)

        let resolved = try #require(
            try await devices.a.resolveSyncConflict(id: conflict.id, keeping: .thisDevice)
        )
        #expect(resolved.content == "Written here")
        #expect(try await devices.a.verseNotes(reference: 43_003_016).map(\.content) == ["Written here"])
        let kept = try #require(resolved.lastModified)
        #expect(kept > (try #require(conflict.otherDeviceModified)))
    }

    /// A note usually has no title, so the verse it is attached to has to name
    /// it; one that does keeps the verse as a second line.
    @Test func aNoteIsNamedByItsVerseUnlessItHasATitle() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let untitled = try await collideNotes(devices, here: "Here", there: "There")
        _ = try await devices.a.importPersonalStudyData(from: untitled, forSync: true)
        let plain = try #require(try await devices.a.pendingSyncConflicts().first)
        #expect(plain.title == "John 3:16")
        #expect(plain.subtitle == nil)

        let titled = try Devices()
        defer { titled.remove() }
        let file = try await collideNotes(titled, here: "Here", there: "There", title: "On being born again")
        _ = try await titled.a.importPersonalStudyData(from: file, forSync: true)
        let named = try #require(try await titled.a.pendingSyncConflicts().first)
        #expect(named.title == "On being born again")
        #expect(named.subtitle == "John 3:16")
    }

    /// A chapter introduction is filed at verse zero. Named by the same rule as
    /// any other note it would come out as "Numbers 31:0".
    @Test func aChapterIntroductionIsNamedByItsChapter() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collideNotes(
            devices, here: "Here", there: "There", reference: 4_031_000
        )
        _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)

        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)
        // The document names every introduction, so the chapter is the subtitle.
        #expect(conflict.subtitle == "Numbers 31")
        #expect(!conflict.title.contains(":0"))
    }

    @Test func aConflictWhoseNoteWasDeletedHereStopsBeingOne() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collideNotes(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)
        #expect(try await devices.a.pendingSyncConflicts().count == 1)

        try await devices.a.deleteVerseNote(id: "personal-notes:43003016")
        #expect(try await devices.a.pendingSyncConflicts().isEmpty)
    }

    /// A note's own key carries a colon, so the two kinds have to stay apart in
    /// one table without one being mistaken for the other.
    @Test func aNoteAndAWritingCanBothBeWaitingAtOnce() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let writing = try await collide(devices, here: "Writing here", there: "Writing there")
        let note = try await collideNotes(devices, here: "Note here", there: "Note there")
        _ = try await devices.a.importPersonalDevotional(from: writing, forSync: true)
        _ = try await devices.a.importPersonalStudyData(from: note, forSync: true)

        let conflicts = try await devices.a.pendingSyncConflicts()
        #expect(conflicts.count == 2)
        #expect(Set(conflicts.map(\.kind)) == [.devotional, .note])

        // Deciding one leaves the other exactly where it was.
        let noteConflict = try #require(conflicts.first { $0.kind == .note })
        _ = try await devices.a.resolveSyncConflict(id: noteConflict.id, keeping: .otherDevice)
        let left = try await devices.a.pendingSyncConflicts()
        #expect(left.map(\.kind) == [.devotional])
        #expect(try await devices.a.personalDevotionals().map(\.content) == ["Writing here"])
    }

    // MARK: - Why it could not be reconciled

    /// The reason a conflict was raised has to name the field that raised it,
    /// or it sends someone looking in the wrong place.
    @Test func aWritingConflictNamesWhatActuallyDiffers() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        try await devices.a.savePersonalDevotional(
            writing("w", title: "Shared", body: "Same words", modified: moment),
            preserveLastModified: true
        )
        try await devices.b.savePersonalDevotional(
            LampDevotional(
                id: "w", moduleID: "personal-devotionals", moduleName: "My Writing",
                title: "A different title", subtitle: "Added later",
                content: "Same words", created: moment, lastModified: moment
            ),
            preserveLastModified: true
        )
        let file = devices.root.appendingPathComponent("w.json")
        try await devices.b.personalDevotionalDocument(id: "w").jsonData.write(to: file)
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)

        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)
        #expect(conflict.differences == [.title, .subtitle])
        #expect(conflict.differenceSummary == "title and subtitle")
        // The words are the same, so say so rather than show two equal panes.
        #expect(conflict.differsBeyondBody)
    }

    @Test(arguments: [false, true])
    func aWritingChoiceNamesFormattingOnlyWhenItWouldReplaceBlocks(wrapper: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        var local = writing("w", title: "Here", body: "Body", modified: moment)
        local.contentJSON = #"[{"content":{"text":"Body"},"type":"heading"}]"#
        var incoming = writing("w", title: "There", body: "Body", modified: moment)
        if wrapper { incoming.contentJSON = try LampPersonalWritingFile.contentJSON(for: incoming) }
        try await devices.a.savePersonalDevotional(local, preserveLastModified: true)
        try await stashWriting(incoming, in: devices.a)
        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)
        #expect(conflict.differences == (wrapper ? [.title, .formatting] : [.title]))
        _ = try await devices.a.resolveSyncConflict(id: conflict.id, keeping: .otherDevice)
        let kept = try #require(try await devices.a.personalDevotional(id: "w"))
        #expect(kept.title == incoming.title)
        #expect(LampExactID.same(kept.contentJSON, wrapper ? incoming.contentJSON : local.contentJSON))
    }

    @Test func aNoteConflictNamesItsText() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let file = try await collideNotes(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)

        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)
        #expect(conflict.differences == [.body])
        #expect(conflict.differenceSummary == "the text")
        #expect(!conflict.differsBeyondBody)
    }

    /// Two long writings that agree for the first few hundred characters and
    /// part company after them are not the same writing. The old test for this
    /// compared the previews, which stop at the cut.
    @Test func aDifferenceBeyondThePreviewIsStillADifference() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let shared = String(repeating: "The same opening. ", count: 40)
        let file = try await collide(
            devices, here: shared + "ends here", there: shared + "ends there"
        )
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)

        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)
        #expect(conflict.thisDevicePreview == conflict.otherDevicePreview)
        #expect(conflict.differences == [.body])
        #expect(!conflict.differsBeyondBody)
    }

    // MARK: - The stash itself

    /// The stash was devotional-shaped before notes could land in it. It only
    /// ever holds a copy the other device still has, so the old layout is
    /// dropped rather than migrated, and the next run raises the same
    /// disagreement again.
    @Test func aStashFromBeforeNotesIsReplacedRatherThanBrokenOpen() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        // Touch the library so its directories and database exist.
        _ = try await devices.a.pendingSyncConflicts()

        let databaseURL = devices.root.appendingPathComponent("A/UserData.sqlite")
        let database = try DatabaseQueue(path: databaseURL.path)
        try await database.write { db in
            try db.execute(sql: "DROP TABLE IF EXISTS sync_conflicts")
            try db.execute(sql: """
                CREATE TABLE sync_conflicts (
                    kind TEXT NOT NULL, id TEXT NOT NULL, detected INTEGER NOT NULL,
                    title TEXT NOT NULL, tags_json TEXT NOT NULL,
                    key_scriptures_json TEXT NOT NULL, content TEXT NOT NULL,
                    created INTEGER NOT NULL, last_modified INTEGER NOT NULL,
                    PRIMARY KEY (kind, id)
                )
                """)
            try db.execute(sql: """
                INSERT INTO sync_conflicts VALUES
                ('devotional', 'w', 1, 'Shared', '[]', '[]', 'Written there', 1, 1)
                """)
        }

        // A run against the old table finishes and stashes into the new one.
        let file = try await collide(devices, here: "Written here", there: "Written there")
        _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        let conflict = try #require(try await devices.a.pendingSyncConflicts().first)
        #expect(conflict.otherDevicePreview == "Written there")

        let columns = try await database.read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(sync_conflicts)")
                .compactMap { $0["name"] as String? }
        }
        #expect(columns.sorted() == ["detected", "id", "kind", "payload_json"])
    }
}

extension LampSyncConflictTests {
    private func handInFiles(_ devices: Devices, offset: TimeInterval = 0) async throws -> (notes: URL, writings: URL) {
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        let other = moment.addingTimeInterval(offset)
        let picture = #"[{"id":"8A1F","type":"image","filename":"tomb.png","alt":"Tomb"}]"#
        try await devices.a.saveVerseNote(
            LampVerseNote(id: "personal-notes:43003000", reference: 43_003_000,
                          title: "At night", content: "Here", lastModified: moment),
            preserveLastModified: true
        )
        try await devices.a.savePersonalDevotional(
            writing("w", title: "Here", body: "Local writing", modified: moment), preserveLastModified: true
        )
        let note = LampVerseNote(
            id: "phone-id", reference: 43_003_000, title: "Introduction", content: "There",
            verseReferences: [43_003_016], footnotes: [.init(id: "a", kind: "note", content: "See also")],
            mediaJSON: picture, lastModified: other
        )
        var cloud = writing("w", title: "There", body: "Cloud writing", modified: other)
        cloud.mediaJSON = picture
        let notes = devices.root.appendingPathComponent("notes.lamp")
        let writings = devices.root.appendingPathComponent("writing.lamp")
        try LampPersonalNotesFile.archive(
            rows: [LampPersonalNotesFile.row(for: note, moduleID: "notes")], moduleID: "notes"
        ).write(to: notes)
        try LampPersonalWritingFile.archive(rows: [LampPersonalWritingFile.row(for: cloud)]).write(to: writings)
        return (notes, writings)
    }

    // Detection is dated at each hand-in. Compare every other column, before
    // listing can prune a conflict that should never have been stored.
    private func storedConflicts(_ devices: Devices) async throws -> [[String]] {
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        return try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT kind, id, payload_json FROM sync_conflicts ORDER BY kind, id")
                .map { [$0["kind"], $0["id"], $0["payload_json"]] }
        }
    }

    @Test func handInMatchesSyncForBothArchives() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let files = try await handInFiles(devices)
        _ = try await devices.a.importNotesForSync(from: files.notes)
        _ = try await devices.a.importWritingsForSync(from: files.writings)
        let expected = try await storedConflicts(devices)
        let listed = try await devices.a.pendingSyncConflicts()
        #expect(listed.count == 2)
        for conflict in listed { try await devices.a.discardSyncConflict(id: conflict.id) }

        let notes = try await devices.a.setAsideSyncConflicts(from: files.notes)
        let writings = try await devices.a.setAsideSyncConflicts(from: files.writings)
        #expect(notes.setAside == ["personal-notes:43003000"] && notes.notHeld.isEmpty)
        #expect(writings.setAside == ["w"] && writings.notHeld.isEmpty)
        #expect(try await storedConflicts(devices) == expected)
        #expect(try await devices.a.pendingSyncConflicts().map(\.id).sorted() == listed.map(\.id).sorted())
    }

    @Test func handInRestoresTheOtherNoteWhole() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let files = try await handInFiles(devices)
        _ = try await devices.a.setAsideSyncConflicts(from: files.notes)
        let id = "note:personal-notes:43003000"
        let live = try #require(try await devices.a.verseNotes(reference: 43_003_000).first)
        func expected(at date: Date) -> LampVerseNote {
            LampVerseNote(
                id: "personal-notes:43003000", reference: 43_003_000, title: "At night", content: "There",
                verseReferences: [43_003_016], footnotes: [.init(id: "a", kind: "note", content: "See also")],
                mediaJSON: #"[{"id":"8A1F","type":"image","filename":"tomb.png","alt":"Tomb"}]"#,
                lastModified: date
            )
        }
        let pair = try await devices.a.syncConflictCopies(id: id)
        #expect(pair == .note(thisDevice: live, otherDevice: expected(at: live.lastModified)))
        _ = try await devices.a.resolveSyncConflict(id: id, keeping: .otherDevice)
        let kept = try #require(try await devices.a.verseNotes(reference: 43_003_000).first)
        #expect(kept == expected(at: kept.lastModified))
        #expect(try await devices.a.syncConflictCopies(id: id) == nil)
    }

    @Test func handInReportsMissingItemsWithoutStashingThem() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let files = try await handInFiles(devices)
        try await devices.a.deleteVerseNote(id: "personal-notes:43003000")
        let notes = try await devices.a.setAsideSyncConflicts(from: files.notes)
        #expect(notes.notHeld == ["personal-notes:43003000"] && notes.setAside.isEmpty)
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        try LampPersonalWritingFile.archive([
            writing("w", title: "Here", body: "Cloud", modified: moment),
            writing("missing", title: "Absent", body: "Other", modified: moment)
        ]).write(to: files.writings)
        let writings = try await devices.a.setAsideSyncConflicts(from: files.writings)
        #expect(writings.notHeld == ["missing"] && writings.setAside == ["w"])
        #expect(try await storedConflicts(devices).map { $0[1] } == ["w"])
    }

    @Test func handInLeavesRowsLedgerAndRevisionsAloneEvenForNewerCopies() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let files = try await handInFiles(devices, offset: 100)
        let library = devices.a
        let notes = try await library.verseNotes(reference: 43_003_000)
        let writings = try await library.personalDevotionals()
        let ledger = try await library.personalDeletionLedger()
        let noteRevision = try await library.personalRevision(of: .note)
        let writingRevision = try await library.personalRevision(of: .devotional)
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        _ = try await library.setAsideSyncConflicts(from: files.writings)
        #expect(try await library.pendingSyncConflicts().count == 2)
        #expect(try await library.verseNotes(reference: 43_003_000) == notes)
        #expect(try await library.personalDevotionals() == writings)
        #expect(try await library.personalDeletionLedger() == ledger)
        #expect(try await library.personalRevision(of: .note) == noteRevision)
        #expect(try await library.personalRevision(of: .devotional) == writingRevision)
    }

    @Test func handInCopiesPairTheLatestEditWithTheStoredWriting() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let files = try await handInFiles(devices, offset: -100)
        let cloud = try #require(try await devices.a.personalDevotionalCandidates(from: files.writings).first)
        _ = try await devices.a.setAsideSyncConflicts(from: files.writings)
        try await devices.a.savePersonalDevotional(
            writing("w", title: "Edited", body: "After hand-in", modified: Date(timeIntervalSince1970: 1_700_000_100))
        )
        let live = try #require(try await devices.a.personalDevotional(id: "w"))
        let pair = try await devices.a.syncConflictCopies(id: "devotional:w")
        #expect(pair == .devotional(thisDevice: live, otherDevice: cloud))
    }
}

extension LampSyncConflictTests {
    // Publishing reads allPersonalNotes. Import the actual bytes on a fresh device
    // so a row visible only through verseNotes cannot pass this check.
    private func checkPublishedNote(_ library: LampLibrary, devices: Devices, content: String) async throws {
        let rows = try await library.verseNotes(reference: 43_003_000)
        #expect(rows.map(\.moduleID) == ["personal-notes"])
        #expect(rows.map(\.content) == [content])
        let file = devices.root.appendingPathComponent("published.lamp")
        try await library.personalArchive(.notes, moduleID: "notes").write(to: file)
        _ = try await devices.b.importNotesForSync(from: file)
        #expect(try await devices.b.verseNotes(reference: 43_003_000).map(\.content) == [content])
    }

    @Test func legacyNotePayloadBelongsToMyNotesBeforeAndAfterChoosingIt() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        _ = try await handInFiles(devices)
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        let payload = #"{"id":"personal-notes:43003000","moduleID":"notes","reference":43003000,"content":"There","lastModified":1700000000}"#
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO sync_conflicts (kind, id, payload_json, detected)
                VALUES ('note', 'personal-notes:43003000', ?, 1700000000)
                """, arguments: [payload])
        }
        let id = "note:personal-notes:43003000"
        guard case .note(_, let other) = try await devices.a.syncConflictCopies(id: id) else {
            Issue.record("Missing note pair"); return
        }
        #expect(other.moduleID == "personal-notes")
        _ = try await devices.a.resolveSyncConflict(id: id, keeping: .otherDevice)
        try await checkPublishedNote(devices.a, devices: devices, content: "There")
    }

    /// Only the collection's published "notes" ID (or none) maps to My Notes:
    /// a copy stored from another notes module keeps its own.
    @Test(arguments: [
        (#"{"id":"personal-notes:43003000","moduleID":"study","reference":43003000,"content":"There","lastModified":1700000000}"#, "study"),
        (#"{"id":"personal-notes:43003000","moduleID":"notes","reference":43003000,"content":"There","lastModified":1700000000}"#, "personal-notes"),
        (#"{"id":"personal-notes:43003000","reference":43003000,"content":"There","lastModified":1700000000}"#, "personal-notes"),
    ])
    func aStoredNoteKeepsAnyModuleButTheCollectionsPublishedOne(payload: String, expected: String) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        _ = try await handInFiles(devices)
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO sync_conflicts (kind, id, payload_json, detected)
                VALUES ('note', 'personal-notes:43003000', ?, 1700000000)
                """, arguments: [payload])
        }
        guard case .note(_, let other) = try await devices.a.syncConflictCopies(id: "note:personal-notes:43003000") else {
            Issue.record("Missing note pair"); return
        }
        #expect(other.moduleID == expected)
    }

    @Test func openingRepairsAnAlreadyChosenNoteOnce() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        _ = try await handInFiles(devices)
        let root = devices.root.appendingPathComponent("A")
        let database = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: "UPDATE personal_notes SET module_id = 'notes' WHERE id = 'personal-notes:43003000'")
        }
        let reopened = LampLibrary(rootURL: root)
        try await checkPublishedNote(reopened, devices: devices, content: "Here")
        let revision = try await reopened.personalRevision(of: .note)
        #expect(try await LampLibrary(rootURL: root).personalRevision(of: .note) == revision)
    }

    @Test func ordinarySyncStashesAndRestoresThePersonalModuleID() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let files = try await handInFiles(devices)
        _ = try await devices.a.importNotesForSync(from: files.notes)
        // Inspect the wire value before the legacy decoder can repair it.
        let payload = try #require(try await storedConflicts(devices).first?[2])
        let object = try #require(try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
        #expect(object["moduleID"] as? String == "personal-notes")
        guard case .note(let chosen) = try await devices.a.resolveSyncConflict(
            id: "note:personal-notes:43003000", keeping: .otherDevice
        ) else { Issue.record("Missing sync conflict"); return }
        #expect(chosen.moduleID == "personal-notes")
        try await checkPublishedNote(devices.a, devices: devices, content: "There")
    }

    @Test func handInSkipsMatchingNotesAndWritingsDespiteDifferentDates() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let files = try await handInFiles(devices)
        let later = Date(timeIntervalSince1970: 1_700_000_100)
        let note = LampVerseNote(id: "phone", reference: 43_003_000, title: "Introduction",
                                 content: "Here", lastModified: later)
        try LampPersonalNotesFile.archive([note], moduleID: "notes").write(to: files.notes)
        // Export wraps plain text in paragraph blocks. Hold those same
        // blocks locally so the two copies agree on formatting too.
        var matching = writing("w", title: "Here", body: "Local writing", modified: later)
        matching.contentJSON = try LampPersonalWritingFile.contentJSON(for: matching)
        try await devices.a.savePersonalDevotional(matching)
        try LampPersonalWritingFile.archive([matching]).write(to: files.writings)
        let notes = try await devices.a.setAsideSyncConflicts(from: files.notes)
        let writings = try await devices.a.setAsideSyncConflicts(from: files.writings)
        #expect(notes.alreadyMatching == ["personal-notes:43003000"])
        #expect(writings.alreadyMatching == ["w"])
        #expect(notes.setAside.isEmpty && notes.notHeld.isEmpty)
        #expect(writings.setAside.isEmpty && writings.notHeld.isEmpty)
        #expect(try await storedConflicts(devices).isEmpty)
    }

    @Test func handInReportsARepeatedVerseOnceAndKeepsTheLastCopy() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let files = try await handInFiles(devices)
        let copies = ["a", "b"].map { LampVerseNote(id: $0, reference: 43_003_000, content: $0) }
        try LampPersonalNotesFile.archive(copies, moduleID: "notes").write(to: files.notes)
        let result = try await devices.a.setAsideSyncConflicts(from: files.notes)
        #expect(result.setAside == ["personal-notes:43003000"])
        let pair = try await devices.a.syncConflictCopies(id: "note:personal-notes:43003000")
        guard case .note(_, let other) = pair else { Issue.record("Missing repeated verse"); return }
        #expect(other.content == "b")
    }
}

extension LampSyncConflictTests {
    @Test func aMergedNoteSettlesBothCopiesAtALaterSecond() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let files = try await handInFiles(devices, offset: 2_300_000_000)
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        let id = "note:personal-notes:43003000"
        let pair = try #require(try await library.syncConflictCopies(id: id))
        guard case .note(let local, let incoming) = pair else {
            Issue.record("Expected a pair of notes")
            return
        }
        let edit = LampLibrary.VerseNoteEdit(
            title: "Both", content: "Here and there", verseReferences: [43_003_016, 43_003_017],
            footnotes: [.init(id: "b", kind: "note", content: "Read on")],
            mediaJSON: #"[{"id":"picture","filename":"night.png"}]"#
        )
        let saved = try #require(try await library.resolveNoteConflict(id: id, matching: pair, saving: edit))
        #expect(saved.lastModified > local.lastModified)
        #expect(saved.lastModified > incoming.lastModified)
        #expect(saved == LampVerseNote(
            id: local.id, moduleID: local.moduleID, reference: local.reference,
            title: edit.title, content: edit.content, verseReferences: edit.verseReferences ?? [],
            footnotes: edit.footnotes ?? [], mediaJSON: edit.mediaJSON, lastModified: saved.lastModified
        ))
        #expect(try await library.verseNotes(reference: local.reference) == [saved])
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.entry(.note, local.id)?.presentSince == 4_000_000_001_001)
        #expect(try await storedConflicts(devices).isEmpty)
    }

    private func noteConflict(_ devices: Devices, local: String = "Here") async throws -> LampSyncConflictCopies {
        let file = try await collideNotes(
            devices, here: local, there: "There", at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)
        return try #require(try await devices.a.syncConflictCopies(id: "note:personal-notes:43003016"))
    }

    @Test func keepingNeitherNoteRecordsDeletionAndClearsTheConflict() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let pair = try await noteConflict(devices)
        let id = "note:personal-notes:43003016"
        let revision = try await library.personalRevision(of: .note)
        #expect(try await library.resolveNoteConflictByDeleting(id: id, matching: pair))
        #expect(try await library.verseNotes(reference: 43_003_016).isEmpty)
        #expect(try await library.personalRevision(of: .note).changes == revision.changes + 1)
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.entry(.note, "personal-notes:43003016")?.deletedAt == 4_000_000_001_000)
        #expect(try await storedConflicts(devices).isEmpty)
    }

    @Test func keepingNeitherNoteSurvivesReimportOfAFutureCopy() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let files = try await handInFiles(devices, offset: 2_300_000_000)
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        let id = "note:personal-notes:43003000"
        let pair = try #require(try await library.syncConflictCopies(id: id))
        guard case .note(let here, let there) = pair else { Issue.record("Expected notes"); return }
        #expect(here.lastModified.timeIntervalSince1970 == 1_700_000_000)
        #expect(there.lastModified.timeIntervalSince1970 == 4_000_000_000)
        #expect(try await library.resolveNoteConflictByDeleting(id: id, matching: pair))
        let ledger = try await library.personalDeletionLedger()
        let deleted = try #require(ledger.entry(.note, here.id)?.deletedAt)
        #expect(deleted / 1_000 > 4_000_000_000)
        _ = try await library.importNotesForSync(from: files.notes)
        #expect(try await library.verseNotes(reference: here.reference).isEmpty)
        #expect(try await storedConflicts(devices).isEmpty)
    }

    @Test func keepingNeitherNoteRefusesACopyAtTheStampLimit() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        _ = try await noteConflict(devices)
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                UPDATE sync_conflicts SET payload_json = json_set(payload_json, '$.lastModified', ?)
                WHERE kind = 'note'
                """, arguments: [LampPersonalSaveStamp.latest / 1_000])
        }
        let id = "note:personal-notes:43003016"
        let pair = try #require(try await library.syncConflictCopies(id: id))
        let ledger = try await library.personalDeletionLedger()
        await #expect(throws: LampLibraryError.invalidPersonalContent(
            "One copy has a change time Lamp can’t date a choice after, so nothing was changed."
        )) {
            try await library.resolveNoteConflictByDeleting(id: id, matching: pair)
        }
        #expect(try await library.syncConflictCopies(id: id) == pair)
        #expect(try await library.personalDeletionLedger() == ledger)
    }

    @Test func keepingNeitherNoteRemovesItsMediaFolder() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await noteConflict(devices)
        let folder = try #require(LampPortableDevotionalMedia.folderURL(
            rootURL: devices.a.rootURL, scope: .note,
            ownerID: LampLibrary.noteMediaOwnerID(43_003_016)
        ))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("picture.png"))
        #expect(try await devices.a.resolveNoteConflictByDeleting(
            id: "note:personal-notes:43003016", matching: pair
        ))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aBlankLocalNoteCanBeResolvedByDeleting() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await noteConflict(devices, local: "")
        guard case .note(let local, _) = pair else { Issue.record("Expected notes"); return }
        #expect(local.title == nil && local.content.isEmpty && local.footnotes.isEmpty)
        #expect(try await devices.a.resolveNoteConflictByDeleting(
            id: "note:personal-notes:43003016", matching: pair
        ))
        #expect(try await devices.a.verseNotes(reference: 43_003_016).isEmpty)
        #expect(try await storedConflicts(devices).isEmpty)
    }

    @Test(arguments: ["incoming", "local", "missing"])
    func aNoteDeletionRequiresBothCurrentCopies(change: String) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let pair = try await noteConflict(devices)
        let id = "note:personal-notes:43003016"
        switch change {
        case "incoming":
            let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
            try await database.write { db in
                try db.execute(sql: "UPDATE sync_conflicts SET payload_json = replace(payload_json, 'There', 'New')")
            }
        case "local":
            try await library.setPersonalVerseNote(reference: 43_003_016, content: "New")
        case "missing":
            // Leave no prior deletion that could mask an extra ledger write.
            let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
            try await database.write { db in
                try db.execute(sql: "DELETE FROM personal_notes WHERE id = 'personal-notes:43003016'")
            }
        default: Issue.record("Unknown change")
        }
        let notes = try await library.verseNotes(reference: 43_003_016)
        let rows = try await storedConflicts(devices)
        let ledger = try await library.personalDeletionLedger()
        let revision = try await library.personalRevision(of: .note)
        #expect(rows.count == 1)
        #expect(try await library.resolveNoteConflictByDeleting(id: id, matching: pair) == false)
        #expect(try await library.verseNotes(reference: 43_003_016) == notes)
        #expect(try await storedConflicts(devices) == (change == "missing" ? [] : rows))
        #expect(try await library.personalDeletionLedger() == ledger)
        #expect(try await library.personalRevision(of: .note) == revision)
    }

    @Test func aFailedDiscardRollsBackTheNoteDeletion() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let pair = try await noteConflict(devices)
        let id = "note:personal-notes:43003016"
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse_discard BEFORE DELETE ON sync_conflicts
                WHEN NOT EXISTS (SELECT 1 FROM personal_notes WHERE id = OLD.id)
                BEGIN SELECT RAISE(ABORT, 'keep the conflict'); END
                """)
        }
        let ledger = try await library.personalDeletionLedger()
        let revision = try await library.personalRevision(of: .note)
        await #expect(throws: DatabaseError.self) {
            try await library.resolveNoteConflictByDeleting(id: id, matching: pair)
        }
        #expect(try await library.syncConflictCopies(id: id) == pair)
        #expect(try await library.personalDeletionLedger() == ledger)
        #expect(try await library.personalRevision(of: .note) == revision)
    }

    @Test func deletingANoteLeavesAWritingConflictWithTheSameKey() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let key = "personal-notes:43003000"
        let files = try await handInFiles(devices)
        _ = try await library.setAsideSyncConflicts(from: files.writings)
        // A notes key contains a colon, which the writing archive refuses in filenames.
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: "UPDATE personal_devotionals SET id = ? WHERE id = 'w'", arguments: [key])
            try db.execute(sql: """
                UPDATE sync_conflicts SET id = ?, payload_json = json_set(payload_json, '$.id', ?)
                WHERE kind = 'devotional' AND id = 'w'
                """, arguments: [key, key])
        }
        let writingRows = try await storedConflicts(devices)
        #expect(writingRows.map { $0[1] } == [key])
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        let id = "note:" + key
        let pair = try #require(try await library.syncConflictCopies(id: id))
        #expect(try await library.resolveNoteConflictByDeleting(id: id, matching: pair))
        #expect(try await storedConflicts(devices) == writingRows)
    }

    @Test func aBlankMergeLeavesTheNoteAndConflictUntouched() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let files = try await handInFiles(devices)
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        let id = "note:personal-notes:43003000"
        let pair = try #require(try await library.syncConflictCopies(id: id))
        let notes = try await library.verseNotes(reference: 43_003_000)
        let edit = LampLibrary.VerseNoteEdit(
            title: " ", content: "\n", footnotes: [.init(id: "a", content: " \t")]
        )
        #expect(edit.isEmpty)
        #expect(!LampLibrary.VerseNoteEdit(title: "Title", content: "").isEmpty)
        #expect(!LampLibrary.VerseNoteEdit(content: "Text").isEmpty)
        #expect(!LampLibrary.VerseNoteEdit(content: "", footnotes: [.init(id: "a", content: "Text")]).isEmpty)
        await #expect(throws: LampLibraryError.invalidPersonalContent(
            "A merged note cannot be blank. Delete the note to keep neither copy."
        )) {
            try await library.resolveNoteConflict(id: id, matching: pair, saving: edit)
        }
        #expect(try await library.syncConflictCopies(id: id) == pair)
        #expect(try await library.verseNotes(reference: 43_003_000) == notes)
    }

    /// The database keeps text only up to a NUL, so settling on such a note would lose the rest of it.
    @Test(arguments: ["title", "text", "pictures", "the other copy"])
    func aChoiceTheDatabaseWouldCutShortLeavesBothCopies(cut part: String) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a, id = "note:personal-notes:43003016"
        let file = try await collideNotes(devices, here: "Here", there: "There")
        _ = try await library.importPersonalStudyData(from: file, forSync: true)
        if part == "the other copy" {
            let db = try DatabaseQueue(path: library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await db.write { db in
                try db.execute(sql: "UPDATE sync_conflicts SET payload_json = replace(payload_json, 'There', ?)",
                               arguments: ["The\\u0000re"])
            }
        }
        let pair = try #require(try await library.syncConflictCopies(id: id))
        guard case .note(_, let other) = pair else { Issue.record("Expected a pair of notes"); return }
        try #require(other.content.utf8.contains(0) == (part == "the other copy"))
        let notes = try await library.verseNotes(reference: 43_003_016)
        let ledger = try await library.personalDeletionLedger()
        await #expect(throws: LampNoteOperationsTests.hiddenCharacter) {
            if part == "the other copy" {
                _ = try await library.resolveSyncConflict(id: id, keeping: .otherDevice)
            } else {
                _ = try await library.resolveNoteConflict(id: id, matching: pair, saving: .init(
                    title: part == "title" ? "Bo\0th" : "Both", content: part == "text" ? "Here\0and there" : "Here and there",
                    mediaJSON: part == "pictures" ? "[]\0" : nil))
            }
        }
        #expect(try await library.syncConflictCopies(id: id) == pair)
        #expect(try await library.verseNotes(reference: 43_003_016) == notes && !notes.isEmpty)
        #expect(try await library.personalDeletionLedger() == ledger)
    }

    @Test(arguments: [("study", 43_003_000), ("personal-notes", 43_003_016)])
    func aMergeUsesTheLiveModuleAndVerse(moduleID: String, reference: Int) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        _ = try await handInFiles(devices)
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO sync_conflicts (kind, id, payload_json, detected)
                VALUES ('note', 'personal-notes:43003000', json_object(
                    'id', 'personal-notes:43003000', 'moduleID', ?, 'reference', ?,
                    'content', 'There', 'lastModified', 1700000000), 1700000000)
                """, arguments: [moduleID, reference])
        }
        let id = "note:personal-notes:43003000"
        let pair = try #require(try await library.syncConflictCopies(id: id))
        let saved = try #require(try await library.resolveNoteConflict(
            id: id, matching: pair, saving: .init(content: "Together")
        ))
        #expect(saved.moduleID == "personal-notes")
        #expect(saved.reference == 43_003_000)
        #expect(saved.content == "Together")
        #expect(try await library.verseNotes(reference: 43_003_000) == [saved])
        #expect(try await library.syncConflictCopies(id: id) == nil)
    }

    @Test func aFailedDiscardRollsBackTheMergedNote() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let files = try await handInFiles(devices)
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        let id = "note:personal-notes:43003000"
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse_discard BEFORE DELETE ON sync_conflicts
                BEGIN SELECT RAISE(ABORT, 'keep the conflict'); END
                """)
        }
        let pair = try #require(try await library.syncConflictCopies(id: id))
        let ledger = try await library.personalDeletionLedger()
        let revision = try await library.personalRevision(of: .note)
        await #expect(throws: DatabaseError.self) {
            try await library.resolveNoteConflict(id: id, matching: pair, saving: .init(content: "Together"))
        }
        #expect(try await library.syncConflictCopies(id: id) == pair)
        #expect(try await library.personalDeletionLedger() == ledger)
        #expect(try await library.personalRevision(of: .note) == revision)
    }

    @Test func aSettledOrReplacedNoteConflictCannotBeMergedAgain() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let files = try await handInFiles(devices)
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        let id = "note:personal-notes:43003000"
        let pair = try #require(try await library.syncConflictCopies(id: id))
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: "UPDATE sync_conflicts SET payload_json = replace(payload_json, 'There', 'Elsewhere')")
        }
        let replacement = try #require(try await library.syncConflictCopies(id: id))
        #expect(replacement != pair)
        let edit = LampLibrary.VerseNoteEdit(content: "Stale choice")
        #expect(try await library.resolveNoteConflict(id: id, matching: pair, saving: edit) == nil)
        #expect(try await library.syncConflictCopies(id: id) == replacement)
        try await library.setPersonalVerseNote(reference: 43_003_000, content: "New edit")
        #expect(try await library.resolveNoteConflict(id: id, matching: replacement, saving: edit) == nil)
        let current = try #require(try await library.syncConflictCopies(id: id))
        try await library.discardSyncConflict(id: id)
        let revision = try await library.personalRevision(of: .note)
        #expect(try await library.resolveNoteConflict(id: id, matching: current, saving: edit) == nil)
        #expect(try await library.personalRevision(of: .note) == revision)
        #expect(try await library.verseNotes(reference: 43_003_000).first?.content == "New edit")
    }

    @Test(arguments: [false, true], [false, true])
    func sweepingNotesMatchesTheAllKindsSweepForIdenticalCopies(sameSecond: Bool, byKind: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let writing = try await collide(devices, here: "One", there: "Two")
        _ = try await library.importPersonalDevotional(from: writing, forSync: true)
        let other = try await storedConflicts(devices)
        try #require(other.count == 1)
        let file = try await collideNotes(devices, here: "Here", there: "There")
        _ = try await library.importPersonalStudyData(from: file, forSync: true)
        let id = "note:personal-notes:43003016"
        guard case .note(_, let incoming) = try await library.syncConflictCopies(id: id) else {
            Issue.record("Expected a note conflict")
            return
        }
        let saved = try await library.saveVerseNote(incoming, preserveLastModified: sameSecond)
        #expect((saved.lastModified == incoming.lastModified) == sameSecond)
        let both = try await storedConflicts(devices)
        try #require(both.count == 2)
        #expect(try await library.pendingSyncConflicts(kind: .note).isEmpty)
        #expect(try await library.syncConflictCopies(id: id) == nil)
        #expect(try await storedConflicts(devices) == both)

        if byKind {
            #expect(try await library.sweepStaleSyncConflicts(kind: .note).isEmpty)
        } else {
            #expect(try await library.pendingSyncConflicts().map(\.id) == ["devotional:w"])
        }
        #expect(try await storedConflicts(devices) == other)
    }

    @Test(arguments: [LampSyncConflict.Difference.title, .body, .verses, .footnotes, .attachments])
    func aSingleNoteDifferenceSurvivesTheSweep(field: LampSyncConflict.Difference) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        // The default title was correct at import. Reapplying the fallback
        // now would erase a title-only disagreement with the new live title.
        let file = try await collideNotes(
            devices, here: "Before", there: "After", title: "Introduction", reference: 43_003_000
        )
        _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)
        let id = "note:personal-notes:43003000"
        guard case .note(_, let incoming) = try await devices.a.syncConflictCopies(id: id) else {
            Issue.record("Expected a chapter introduction conflict")
            return
        }
        try #require(incoming.title == "Introduction")
        try await devices.a.saveVerseNote(LampVerseNote(
            id: incoming.id, reference: incoming.reference,
            title: field == .title ? " Introduction " : incoming.title,
            content: field == .body ? "Edited" : incoming.content,
            verseReferences: field == .verses ? [43_003_016] : [],
            footnotes: field == .footnotes ? [.init(id: "a", kind: "note", content: "See also")] : [],
            mediaJSON: field == .attachments ? #"[{"id":"p","filename":"night.png"}]"# : nil
        ))
        let pairs = try await devices.a.sweepStaleSyncConflicts(kind: .note)
        #expect(pairs.map(\.differences) == [[field]])
        #expect(try await devices.a.syncConflictCopies(id: id) != nil)
    }

    private func writingPair(
        _ library: LampLibrary, id: String = "w", pictures: Bool = false,
        second: Int64 = 1_700_000_001
    ) async throws -> LampSyncConflictCopies {
        let module = pictures ? "study" : LampPersonalModule.writing.id
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        if pictures {
            try await library.createEditableModule(kind: .devotional, name: "Study", id: module, renamedAt: 1000)
        }
        try await library.savePersonalDevotional(LampDevotional(
            id: id, moduleID: module, moduleName: "Here", title: "Here", content: "Local",
            created: date, lastModified: date
        ), preserveLastModified: true)
        try await stashWriting(LampDevotional(
            id: id, moduleID: module, moduleName: "There", title: "There", tags: ["é"],
            content: pictures ? "Other ![Sun](lamp-media://w/sun.png)" : "Other",
            mediaJSON: pictures ? #"[{"id":"lamp-media://w/sun.png","filename":"sun.png"}]"# : nil,
            created: date, lastModified: Date(timeIntervalSince1970: Double(second))
        ), in: library)
        return try #require(try await library.syncConflictCopies(id: "devotional:\(id)"))
    }

    @Test(arguments: [LampSyncConflict.Side.thisDevice, .otherDevice])
    func aMatchedWritingChoiceReturnsTheLaterStoredCopy(side: LampSyncConflict.Side) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await writingPair(devices.a)
        let saved = try await LampLibrary.$fixedMilliseconds.withValue(1_700_000_000_500) {
            try await devices.a.resolveWritingConflict(id: "devotional:w", matching: pair, keeping: side)
        }
        #expect(saved?.lastModified == Date(timeIntervalSince1970: 1_700_000_002))
        #expect(saved?.content == (side == .thisDevice ? "Local" : "Other"))
        #expect(try await devices.a.heldWriting(id: "w") == saved)
        #expect(try await storedConflicts(devices).isEmpty)
    }

    @Test(arguments: [false, true])
    func aWritingChoiceRequiresBothCurrentCopies(incoming: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await writingPair(devices.a)
        let db = try DatabaseQueue(path: devices.a.rootURL.appendingPathComponent("UserData.sqlite").path)
        try await db.write { db in
            if incoming {
                try db.execute(sql: "UPDATE sync_conflicts SET payload_json = json_set(payload_json, '$.tags[0]', ?)",
                               arguments: ["e\u{301}"])
            } else {
                try db.execute(sql: "UPDATE personal_devotionals SET content = 'Edited'")
            }
        }
        let rows = try await storedConflicts(devices)
        let held = try await devices.a.heldWriting(id: "w")
        let ledger = try await devices.a.personalDeletionLedger()
        #expect(try await devices.a.resolveWritingConflict(id: "devotional:w", matching: pair, keeping: .otherDevice) == nil)
        #expect(try await storedConflicts(devices) == rows)
        #expect(try await devices.a.heldWriting(id: "w") == held)
        #expect(try await devices.a.personalDeletionLedger() == ledger)
    }

    @Test func writingChoicesDistinguishUnicodeTwins() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await writingPair(devices.a, id: "é")
        _ = try await writingPair(devices.a, id: "e\u{301}")
        let id = "devotional:e\u{301}"
        #expect(try await devices.a.resolveWritingConflict(id: id, matching: pair, keeping: .otherDevice) == nil)
        #expect(try await devices.a.resolveWritingConflict(id: "devotional:é", matching: pair, keeping: .otherDevice) != nil)
        let remaining = try await devices.a.pendingSyncConflictPairs(kind: .devotional)
        #expect(remaining.map { LampExactID($0.conflict.id) } == [LampExactID(id)])
        #expect(try await devices.a.heldWriting(id: "e\u{301}")?.content == "Local")
    }

    @Test func choosingAfterDeletionOnlyClearsTheWritingPair() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await writingPair(devices.a)
        try await devices.a.deletePersonalDevotional(id: "w")
        let ledger = try await devices.a.personalDeletionLedger()
        try #require(try await storedConflicts(devices).count == 1)
        #expect(try await devices.a.resolveWritingConflict(id: "devotional:w", matching: pair, keeping: .otherDevice) == nil)
        #expect(try await devices.a.heldWriting(id: "w") == nil)
        #expect(try await storedConflicts(devices).isEmpty)
        #expect(try await devices.a.personalDeletionLedger() == ledger)
    }

    private func pictureFolder(_ library: LampLibrary) throws -> URL {
        let media = library.rootURL.appendingPathComponent("Media/Devotionals")
        let folder = media.appendingPathComponent("w")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2]).write(to: folder.appendingPathComponent("sun.png"))
        return media
    }

    @Test(arguments: [false, true])
    func anUndatableWritingChoiceRollsBackRowsAndPictures(both: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await writingPair(devices.a, pictures: true, second: LampPersonalSaveStamp.latest / 1_000)
        let media = try pictureFolder(devices.a)
        let ledger = try await devices.a.personalDeletionLedger()
        await #expect(throws: LampLibraryError.invalidPersonalContent(
            "One copy has a change time Lamp can’t date a choice after, so nothing was changed."
        )) {
            if both {
                _ = try await devices.a.resolveWritingConflictKeepingBoth(id: "devotional:w", matching: pair, otherTitled: "New")
            } else {
                try await devices.a.resolveWritingConflict(id: "devotional:w", matching: pair, keeping: .thisDevice)
            }
        }
        #expect(try await devices.a.syncConflictCopies(id: "devotional:w") == pair)
        #expect(try await devices.a.heldWritingIDs() == ["w"])
        #expect(try await devices.a.personalDeletionLedger() == ledger)
        #expect(try FileManager.default.contentsOfDirectory(atPath: media.path) == ["w"])
    }

    @Test func failedPairRemovalRollsBackBothWritingsAndPictures() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await writingPair(devices.a, pictures: true)
        let media = try pictureFolder(devices.a)
        let ledger = try await devices.a.personalDeletionLedger()
        let db = try DatabaseQueue(path: devices.a.rootURL.appendingPathComponent("UserData.sqlite").path)
        try await db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse_discard BEFORE DELETE ON sync_conflicts
                BEGIN SELECT RAISE(ABORT, 'keep the conflict'); END
                """)
        }
        await #expect(throws: DatabaseError.self) {
            _ = try await devices.a.resolveWritingConflictKeepingBoth(id: "devotional:w", matching: pair, otherTitled: "New")
        }
        #expect(try await devices.a.syncConflictCopies(id: "devotional:w") == pair)
        #expect(try await devices.a.heldWritingIDs() == ["w"])
        #expect(try await devices.a.personalDeletionLedger() == ledger)
        #expect(try FileManager.default.contentsOfDirectory(atPath: media.path) == ["w"])
    }

    @Test func keepingBothCopiesPicturesOnceInTheSameModule() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await writingPair(devices.a, pictures: true)
        let media = try pictureFolder(devices.a)
        let result = try #require(try await devices.a.resolveWritingConflictKeepingBoth(
            id: "devotional:w", matching: pair, otherTitled: "Second"
        ))
        let id = result.copy.id
        #expect(UUID(uuidString: id) != nil)
        #expect(result.kept.content == "Local")
        #expect(result.copy.title == "Second")
        #expect(result.copy.content == "Other ![Sun](lamp-media://\(id)/sun.png)")
        #expect(result.copy.mediaJSON?.contains("lamp-media://\(id)/sun.png") == true)
        #expect(try await devices.a.heldWriting(id: id) == result.copy)
        #expect(try await devices.a.heldWriting(id: "w") == result.kept)
        #expect(try await storedConflicts(devices).isEmpty)
        #expect(try await devices.a.resolveWritingConflictKeepingBoth(
            id: "devotional:w", matching: pair, otherTitled: "Third"
        ) == nil)
        #expect(try await devices.a.storedWritings(moduleID: "study").count == 2)
        #expect(try await devices.a.heldWritingIDs().count == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: media.path).count == 2)
        for owner in ["w", id] {
            #expect(try Data(contentsOf: media.appendingPathComponent("\(owner)/sun.png")) == Data([1, 2]))
        }
    }

    @Test func keepingBothRequiresEveryPictureButChoosingOneDoesNot() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await writingPair(devices.a, pictures: true)
        let ledger = try await devices.a.personalDeletionLedger()
        await #expect(throws: LampLibraryError.invalidPersonalContent(
            "A picture in the other copy hasn't arrived on this device yet. Sync, then try again."
        )) {
            _ = try await devices.a.resolveWritingConflictKeepingBoth(id: "devotional:w", matching: pair, otherTitled: "New")
        }
        #expect(try await devices.a.syncConflictCopies(id: "devotional:w") == pair)
        #expect(try await devices.a.heldWritingIDs() == ["w"])
        #expect(try await devices.a.personalDeletionLedger() == ledger)
        #expect(try await devices.a.resolveWritingConflict(id: "devotional:w", matching: pair, keeping: .otherDevice)?
            .content.contains("lamp-media://w/sun.png") == true)
    }

    @Test(arguments: [LampSyncConflict.Kind.note, .devotional], [false, true])
    func discardRequiresBothCurrentCopies(kind: LampSyncConflict.Kind, incoming: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let files = try await handInFiles(devices)
        _ = try await library.setAsideSyncConflicts(from: kind == .note ? files.notes : files.writings)
        let pair = try #require(try await library.pendingSyncConflictPairs(kind: kind).first)
        let id = pair.conflict.id
        let db = try DatabaseQueue(path: library.rootURL.appendingPathComponent("UserData.sqlite").path)
        try await db.write { db in
            if incoming {
                try db.execute(sql: "UPDATE sync_conflicts SET payload_json = json_set(payload_json, '$.content', 'Replacement')")
            } else {
                let table = kind == .note ? "personal_notes" : "personal_devotionals"
                try db.execute(sql: "UPDATE \(table) SET content = 'Edited'")
            }
        }
        let current = try #require(try await library.syncConflictCopies(id: id))
        let ledger = try await library.personalDeletionLedger()
        let rows = try await storedConflicts(devices)
        #expect(try await !library.discardSyncConflict(id: id, matching: pair.copies))
        #expect(try await storedConflicts(devices) == rows)
        #expect(try await library.discardSyncConflict(id: id, matching: current))
        #expect(try await storedConflicts(devices).isEmpty)
        #expect(try await library.personalDeletionLedger() == ledger)
    }

    // Seed the exact wire spelling independently of the archive writer,
    // which can re-encode blocks and fill in absent fields.
    private func stashWriting(_ incoming: LampDevotional, in library: LampLibrary) async throws {
        let db = try DatabaseQueue(path: library.rootURL.appendingPathComponent("UserData.sqlite").path)
        let payload = try LampSyncConflictPayload.encode(incoming)
        try await db.write { db in
            try db.execute(sql: """
                INSERT INTO sync_conflicts (kind, id, detected, payload_json)
                VALUES ('devotional', ?, 1700000000, ?)
                """, arguments: [incoming.id, payload])
        }
    }

    @Test(arguments: [
        "title", "subtitle", "author", "date", "tags", "category", "series", "series order",
        "key scriptures", "summary", "body", "footnotes", "blocks", "pictures"
    ])
    func aSingleWritingDifferenceSurvivesTheSweep(field: String) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        let local = writing("w", title: "Title", body: "Body", modified: moment)
        try await devices.a.savePersonalDevotional(local, preserveLastModified: true)
        let incoming = LampDevotional(
            id: local.id, moduleID: local.moduleID, moduleName: local.moduleName,
            title: field == "title" ? "Other" : local.title,
            subtitle: field == "subtitle" ? "Part one" : nil,
            author: field == "author" ? "Paul" : nil,
            date: field == "date" ? "2026-01-01" : nil,
            tags: field == "tags" ? ["Light"] : [],
            category: field == "category" ? "Notes" : nil,
            seriesName: field == "series" ? "Advent" : nil,
            seriesOrder: field == "series order" ? 2 : nil,
            keyScriptures: field == "key scriptures" ? [.init(startReference: 43_003_016)] : [],
            summary: field == "summary" ? "Overview" : nil,
            content: field == "body" ? "Other" : local.content,
            contentJSON: field == "blocks" ? #"[{"type":"paragraph","content":"Body"}]"# : nil,
            footnotes: field == "footnotes" ? #"[{"id":"a","text":"See also"}]"# : nil,
            mediaJSON: field == "pictures" ? #"[{"id":"p","filename":"day.png"}]"# : nil,
            created: moment, lastModified: moment
        )
        try await stashWriting(incoming, in: devices.a)
        #expect(try await devices.a.pendingSyncConflicts().map(\.id) == ["devotional:w"])
        #expect(try await devices.a.syncConflictCopies(id: "devotional:w") != nil)
    }

    @Test(arguments: [false, true])
    func sweepingAWritingMatchesKeepingTheOtherCopy(silent: Bool) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        let blocks = #"[{"type":"paragraph","content":"Body"}]"#
        let picture = #"[{"id":"p","filename":"day.png"}]"#
        func entry(_ title: String, remote: Bool = false) -> LampDevotional {
            LampDevotional(
                id: "w", moduleID: "personal-devotionals", moduleName: "My Writing",
                title: title, content: "Body",
                contentJSON: remote ? (silent ? nil : #"[{"content":"Body","type":"paragraph"}]"#) : blocks,
                footnotes: remote ? #"[{"text":"See also","id":"a"}]"# : #"[{"id":"a","text":"See also"}]"#,
                mediaJSON: remote ? (silent ? nil : #"[{"filename":"day.png","id":"p"}]"#) : picture,
                created: moment, lastModified: moment
            )
        }
        for library in [devices.a, devices.b] {
            try await library.savePersonalDevotional(entry("Before"), preserveLastModified: true)
            try await stashWriting(entry("After", remote: true), in: library)
            try #require(try await library.pendingSyncConflicts(kind: .devotional).count == 1)
        }
        let id = "devotional:w"
        try await LampLibrary.$fixedMilliseconds.withValue(1_800_000_000_000) {
            try await devices.a.savePersonalDevotional(entry("After"))
            #expect(try await devices.a.syncConflictCopies(id: id) == nil)
            #expect(try await devices.a.sweepStaleSyncConflicts(kind: .devotional).isEmpty)
            #expect(try await storedConflicts(devices).isEmpty)
            _ = try #require(try await devices.b.resolveSyncConflict(id: id, keeping: .otherDevice))
        }
        let swept = try #require(try await devices.a.personalDevotional(id: "w"))
        let kept = try #require(try await devices.b.personalDevotional(id: "w"))
        #expect(swept.contentJSON == blocks && swept.mediaJSON == picture)
        #expect(swept.differingAuthoredFields(from: kept).isEmpty)
        #expect(LampSyncJSONComparison.sameValue(swept.contentJSON, kept.contentJSON))
        #expect(LampSyncJSONComparison.sameValue(swept.mediaJSON, kept.mediaJSON))
        #expect(swept.created == kept.created && swept.lastModified == kept.lastModified)
        #expect(swept.id == kept.id && swept.moduleID == kept.moduleID)
    }

    @Test func sweepingSettledCopiesLeavesRowsLedgerAndRevisionsAlone() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let files = try await handInFiles(devices)
        let library = devices.a
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        _ = try await library.setAsideSyncConflicts(from: files.writings)
        guard case .note(_, let note) = try await library.syncConflictCopies(id: "note:personal-notes:43003000"),
              case .devotional(_, let writing) = try await library.syncConflictCopies(id: "devotional:w") else {
            Issue.record("Expected both conflicts")
            return
        }
        try await library.saveVerseNote(note)
        try await library.savePersonalDevotional(writing)
        try #require(try await storedConflicts(devices).count == 2)
        let notes = try await library.verseNotes(reference: note.reference)
        let writings = try await library.personalDevotionals()
        let ledger = try await library.personalDeletionLedger()
        let noteRevision = try await library.personalRevision(of: .note)
        let writingRevision = try await library.personalRevision(of: .devotional)
        #expect(try await library.pendingSyncConflicts().isEmpty)
        #expect(try await storedConflicts(devices).isEmpty)
        #expect(try await library.verseNotes(reference: note.reference) == notes)
        #expect(try await library.personalDevotionals() == writings)
        #expect(try await library.personalDeletionLedger() == ledger)
        #expect(try await library.personalRevision(of: .note) == noteRevision)
        #expect(try await library.personalRevision(of: .devotional) == writingRevision)
    }

    // MARK: - A choice made on another device

    private func tie(_ devices: Devices, kind: LampSyncConflict.Kind) async throws {
        switch kind {
        case .note:
            let file = try await collideNotes(devices, here: "Here", there: "There")
            _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)
        case .devotional:
            let file = try await collide(devices, here: "Here", there: "There")
            _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        }
        try #require(try await devices.a.pendingSyncConflicts(kind: kind).count == 1)
    }

    private func saveCopy(
        in library: LampLibrary, kind: LampSyncConflict.Kind, body: String, at date: Date
    ) async throws {
        switch kind {
        case .note:
            try await library.saveVerseNote(LampVerseNote(
                id: "personal-notes:43003016", reference: 43_003_016, content: body, lastModified: date
            ), preserveLastModified: true)
        case .devotional:
            try await library.savePersonalDevotional(
                writing("w", title: "Shared", body: body, modified: date), preserveLastModified: true
            )
        }
    }

    private func importCopy(
        _ devices: Devices, kind: LampSyncConflict.Kind, body: String = "Here", forSync: Bool = true
    ) async throws {
        let later = Date(timeIntervalSince1970: 1_700_000_002)
        try await saveCopy(in: devices.b, kind: kind, body: body, at: later)
        let file = devices.root.appendingPathComponent("later.json")
        switch kind {
        case .note:
            try await devices.b.personalNotesDocument(bookNumber: 43).jsonData.write(to: file)
            _ = try await devices.a.importPersonalStudyData(from: file, forSync: forSync)
            let saved = try #require(try await devices.a.verseNotes(reference: 43_003_016).first)
            #expect(saved.lastModified == later)
            #expect(saved.content == body)
        case .devotional:
            try await devices.b.personalDevotionalDocument(id: "w").jsonData.write(to: file)
            _ = try await devices.a.importPersonalDevotional(from: file, forSync: forSync)
            let saved = try #require(try await devices.a.personalDevotional(id: "w"))
            #expect(saved.lastModified == later)
            #expect(saved.content == body)
        }
    }

    @Test(arguments: [LampSyncConflict.Kind.note, .devotional])
    func aLaterMatchingSyncCopyClearsTheTieWithoutChangingTheLedger(kind: LampSyncConflict.Kind) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await tie(devices, kind: kind)
        let ledger = try await devices.a.personalDeletionLedger()
        try await importCopy(devices, kind: kind)
        #expect(try await storedConflicts(devices).isEmpty)
        #expect(try await devices.a.personalDeletionLedger() == ledger)
    }

    @Test(arguments: [LampSyncConflict.Kind.note, .devotional])
    func readingBackOurOwnUploadLeavesTheTiePending(kind: LampSyncConflict.Kind) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await tie(devices, kind: kind)
        let file = devices.root.appendingPathComponent("own.json")
        switch kind {
        case .note:
            try await devices.a.personalNotesDocument(bookNumber: 43).jsonData.write(to: file)
            _ = try await devices.a.importPersonalStudyData(from: file, forSync: true)
        case .devotional:
            try await devices.a.personalDevotionalDocument(id: "w").jsonData.write(to: file)
            _ = try await devices.a.importPersonalDevotional(from: file, forSync: true)
        }
        #expect(try await devices.a.pendingSyncConflicts(kind: kind).count == 1)
        // Equal copies take keepLocal, so check the rule's strict boundary too.
        #expect(!LampSyncMerge.staleSetAside(
            sameAsLive: true, liveModified: 1, stashedModified: 1, incomingModified: 1
        ))
    }

    @Test(arguments: [LampSyncConflict.Kind.note, .devotional])
    func aLaterCopyMatchingAnEditHereLeavesTheTiePending(kind: LampSyncConflict.Kind) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await tie(devices, kind: kind)
        try await saveCopy(in: devices.a, kind: kind, body: "Edited", at: Date(timeIntervalSince1970: 1_700_000_001))
        try await importCopy(devices, kind: kind, body: "Edited")
        #expect(try await devices.a.pendingSyncConflicts(kind: kind).map(\.otherDevicePreview) == ["There"])
    }

    @Test(arguments: [LampSyncConflict.Kind.note, .devotional])
    func aDifferentLaterCopyIsTakenAndLeavesTheTiePending(kind: LampSyncConflict.Kind) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await tie(devices, kind: kind)
        try await importCopy(devices, kind: kind, body: "Merged")
        #expect(try await devices.a.pendingSyncConflicts(kind: kind).map(\.otherDevicePreview) == ["There"])
    }

    @Test(arguments: [LampSyncConflict.Kind.note, .devotional])
    func aLaterMatchingHandImportLeavesTheTiePending(kind: LampSyncConflict.Kind) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await tie(devices, kind: kind)
        try await importCopy(devices, kind: kind, forSync: false)
        #expect(try await devices.a.pendingSyncConflicts(kind: kind).count == 1)
    }

    @Test(arguments: [LampSyncConflict.Kind.note, .devotional])
    func aLaterMatchingCopyLeavesAnUnreadablePayloadForTheSweep(kind: LampSyncConflict.Kind) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        // Even a readable second alone cannot stand in for the copy.
        for payload in ["{", #"{"lastModified":1700000000}"#] {
            try await tie(devices, kind: kind)
            let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
            try await database.write { db in
                try db.execute(sql: "UPDATE sync_conflicts SET payload_json = ? WHERE kind = ?",
                               arguments: [payload, kind.rawValue])
            }
            let before = try await storedConflicts(devices)
            try #require(before.count == 1)
            try await importCopy(devices, kind: kind)
            #expect(try await storedConflicts(devices) == before)
            try await devices.a.sweepStaleSyncConflicts(kind: kind)
            #expect(try await storedConflicts(devices).isEmpty)
        }
    }

    @Test func aLaterModuleNoteClearsOnlyItsOwnTie() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await tie(devices, kind: .note)
        let personal = try await storedConflicts(devices)
        let verse = 43_003_016
        let file = devices.root.appendingPathComponent("study.lamp")
        try await LampLibrary.$fixedMilliseconds.withValue(1_800_000_000_000) {
            for (library, text) in [(devices.a, "Here"), (devices.b, "There")] {
                try await library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1_000)
                try await library.setPersonalVerseNote(reference: verse, moduleID: "study", content: text)
            }
            try await devices.b.editableModuleArchive(id: "study").write(to: file)
            _ = try await devices.a.importEditableModule(from: file, forSync: true)
            try #require(try await storedConflicts(devices).count == 2)
            try await devices.b.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Here")
            try await devices.b.editableModuleArchive(id: "study").write(to: file)
            _ = try await devices.a.importEditableModule(from: file, forSync: true)
            #expect(try await storedConflicts(devices) == personal)
        }
    }

    @MainActor
    @Test func keepingTheOtherDevicesNoteSettlesBothLibrariesForTwoQuietRounds() async throws {
        try await checkNoteChoice(keeping: .otherDevice, expected: "A")
    }

    @MainActor
    @Test func keepingTheOtherLibrarysOwnNoteSettlesHereForTwoQuietRounds() async throws {
        try await checkNoteChoice(keeping: .thisDevice, expected: "B")
    }

    @MainActor
    private func checkNoteChoice(keeping side: LampSyncConflict.Side, expected: String) async throws {
        typealias Client = LampSyncLibraryPassInstallChecksTests.Client
        let a = try Client()
        defer { a.remove() }
        let b = try Client(sharing: a.store)
        defer { b.remove() }
        let verse = 43_003_016
        let key = "personal-notes:\(verse)"
        try await LampLibrary.$fixedMilliseconds.withValue(1_800_000_000_000) {
            for (client, text) in [(a, "A"), (b, "B")] {
                try await client.library.saveVerseNote(LampVerseNote(
                    id: key, reference: verse, content: text, lastModified: Date(timeIntervalSince1970: 1_700_000_000)
                ), preserveLastModified: true)
            }
            _ = try await b.pass()
            _ = try await a.pass()
            _ = try await b.pass()
            for client in [a, b] {
                try #require(try await client.library.pendingSyncConflicts(kind: .note).map(\.itemKey) == [key])
            }
            _ = try #require(try await b.library.resolveSyncConflict(id: "note:\(key)", keeping: side))
            _ = try await b.pass()
            _ = try await a.pass()
            #expect(try await a.library.verseNotes(reference: verse).map(\.content) == [expected])
            #expect(try await a.library.pendingSyncConflicts().isEmpty)
            for _ in 0..<2 {
                for client in [a, b] {
                    try await client.expectQuietPass()
                    #expect(try await client.library.pendingSyncConflicts(kind: .note).isEmpty)
                    #expect(try await client.library.verseNotes(reference: verse).map(\.content) == [expected])
                }
            }
        }
    }

    @MainActor
    @Test(arguments: [false, true])
    func aSettledModuleNoteCountsAsPendingUntilSwept(swept: Bool) async throws {
        typealias Client = LampSyncLibraryPassInstallChecksTests.Client
        let a = try Client()
        defer { a.remove() }
        let b = try Client(sharing: a.store)
        defer { b.remove() }
        let peer = try Client()
        defer { peer.remove() }
        let path = "Notes/study.lamp"
        let verse = 43_003_016
        let deletion: Int64 = 1_800_000_000_000
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            for (device, text) in [(a, "Here"), (peer, "Other")] {
                try await device.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1_000)
                try await device.library.setPersonalVerseNote(reference: verse, moduleID: "study", content: text)
            }
            let file = a.root.appendingPathComponent("study.lamp")
            try await peer.library.editableModuleArchive(id: "study").write(to: file)
            let result = try await a.library.setAsideSyncConflicts(from: file)
            try #require(result.setAside.count == 1)
            let saved = try #require(try await a.library.setPersonalVerseNote(
                reference: verse, moduleID: "study", content: "Other"
            ))
            #expect(try await a.library.pendingSyncConflicts(kind: .note).isEmpty)
            if swept { try await a.library.sweepStaleSyncConflicts(kind: .note) }

            // Export only after the optional sweep. A cached export remembers
            // pending keys for as long as that export could be in flight.
            _ = try await a.pass()
            let agreed = try #require(try await a.library.agreedItems(moduleID: "study"))
            let bytes = try await a.library.editableModuleArchive(id: "study")
            try #require(agreed.digest == LampSyncContentRevision.digest(for: bytes))
            let version = [LampExactID(saved.id): Int(saved.lastModified.timeIntervalSince1970)]
            #expect(agreed.seconds == (swept ? version : [:]))

            // Removing an installed copy publishes just the path tombstone.
            _ = try await b.pass()
            try #require(b.lastOutcome?.installed.contains(path) == true)
            try await b.library.remove(moduleID: "study")
            try LampSyncRemovedModules.update(inLibraryAt: b.library.rootURL) { $0.record(path, at: deletion) }
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion) { try await b.pass() }
            try #require(b.lastOutcome?.tombstoned == [path])
            _ = try await a.pass()
            try #require(a.lastOutcome?.deletedLocally == [path])
            #expect(try await a.library.editableModule(id: "study") == nil)

            // Module agreement predates rescue. Where rescue is available,
            // a matching digest must still protect an unswept item.
            let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            let hasRescue = try await db.read { try $0.tableExists("rescue_notices") }
            if swept || hasRescue {
                #expect(try await a.library.verseNotes(reference: verse).map(\.content) == (swept ? [] : ["Other"]))
            }
        }
    }

    @Test(arguments: ["direct", "batch", "blank"])
    func deletingANoteFreesItsVerseWithoutASweep(path: String) async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        _ = try await noteConflict(devices)
        let verse = 43_003_016
        let key = "personal-notes:\(verse)"
        switch path {
        case "direct": try await library.deleteVerseNote(id: key)
        case "batch": try await library.applyVerseNoteOperations([.delete(reference: verse)])
        case "blank": try await library.setPersonalVerseNote(reference: verse, content: " ")
        default: Issue.record("Unknown deletion")
        }
        #expect(try await library.verseNotes(reference: verse).isEmpty)
        #expect(try await storedConflicts(devices).isEmpty)
        let replacement = try await library.setPersonalVerseNote(reference: verse, content: "New note")
        #expect(replacement?.id == key)
        #expect(try await library.syncConflictCopies(id: "note:" + key) == nil)
        #expect(try await library.pendingSyncConflicts(kind: .note).isEmpty)
    }

    @Test func aFailedConflictDeleteRollsBackAnOrdinaryNoteDeletion() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let pair = try await noteConflict(devices)
        let ledger = try await devices.a.personalDeletionLedger()
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse_discard BEFORE DELETE ON sync_conflicts
                WHEN OLD.kind = 'note' AND NOT EXISTS (SELECT 1 FROM personal_notes WHERE id = OLD.id)
                BEGIN SELECT RAISE(ABORT, 'keep the conflict'); END
                """)
        }
        await #expect(throws: DatabaseError.self) {
            try await devices.a.deleteVerseNote(id: "personal-notes:43003016")
        }
        #expect(try await devices.a.syncConflictCopies(id: "note:personal-notes:43003016") == pair)
        #expect(try await devices.a.personalDeletionLedger() == ledger)
    }

    @MainActor
    @Test func aPassDeletingANoteFreesItsVerseWithoutASweep() async throws {
        typealias Client = LampSyncLibraryPassInstallChecksTests.Client
        let client = try Client()
        defer { client.remove() }
        let peer = try Client()
        defer { peer.remove() }
        let library = client.library
        let verse = 43_003_016
        let key = "personal-notes:\(verse)"
        try await LampLibrary.$fixedMilliseconds.withValue(1_800_000_000_000) {
            try await client.hasSyncedBefore()
            try await library.setPersonalVerseNote(reference: verse, content: "Here")
            try await peer.library.setPersonalVerseNote(reference: verse, content: "There")
            let file = client.root.appendingPathComponent("notes.json")
            try await peer.library.personalNotesDocument(bookNumber: 43).jsonData.write(to: file)
            _ = try await library.importPersonalStudyData(from: file, forSync: true)
            try #require(try await library.syncConflictCopies(id: "note:" + key) != nil)
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.note, key, at: 1_800_000_001_000)
            try await client.store.seed(.init(personalDeletions: ledger.encoded()))
            _ = try await client.pass()
            #expect(try await library.verseNotes(reference: verse).isEmpty)
            let replacement = try await library.setPersonalVerseNote(reference: verse, content: "New note")
            #expect(replacement?.id == key)
            #expect(try await library.syncConflictCopies(id: "note:" + key) == nil)
            #expect(try await library.pendingSyncConflicts(kind: .note).isEmpty)
        }
    }

    @Test func removingANotesModuleClearsOnlyItsOwnConflicts() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        _ = try await noteConflict(devices)
        let personal = try await storedConflicts(devices)
        for (library, text) in [(devices.a, "Here"), (devices.b, "Other")] {
            try await library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1_000)
            try await library.setPersonalVerseNote(reference: 43_003_016, moduleID: "study", content: text)
        }
        let file = devices.root.appendingPathComponent("study.lamp")
        try await devices.b.editableModuleArchive(id: "study").write(to: file)
        _ = try await devices.a.setAsideSyncConflicts(from: file)
        try #require(try await storedConflicts(devices).count == 2)
        try await devices.a.deleteEditableModule(id: "study")
        #expect(try await storedConflicts(devices) == personal)
    }

    @Test func sweepingNotesKeepsLivePairsAfterABrokenPayload() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let file = try await collideNotes(devices, here: "Here", there: "There")
        _ = try await library.importPersonalStudyData(from: file, forSync: true)
        let live = try await library.pendingSyncConflicts(kind: .note)
        #expect(live.count == 1)
        let before = try await storedConflicts(devices)
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO sync_conflicts (kind, id, detected, payload_json) VALUES ('note', 'broken', 0, '{')
                """)
        }
        #expect(try await library.sweepStaleSyncConflicts(kind: .note) == live)
        #expect(try await storedConflicts(devices) == before)
    }

    @Test func sweepingNotesLeavesADeletedWritingsConflictInPlace() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let files = try await handInFiles(devices)
        _ = try await library.setAsideSyncConflicts(from: files.writings)
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        try await library.deletePersonalDevotional(id: "w")
        // A missing local copy left by an older client still needs a sweep.
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: "DELETE FROM personal_notes WHERE id = 'personal-notes:43003000'")
        }
        let before = try await storedConflicts(devices)
        #expect(before.map { $0[0] } == ["devotional", "note"])

        try await library.sweepStaleSyncConflicts(kind: .note)
        #expect(try await storedConflicts(devices) == before.filter { $0[0] == "devotional" })
        try await library.sweepStaleSyncConflicts(kind: .devotional)
        #expect(try await storedConflicts(devices).isEmpty)
    }

    @Test func readingOneConflictKindLeavesEvenBrokenAndStaleRowsAlone() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let files = try await handInFiles(devices)
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        _ = try await library.setAsideSyncConflicts(from: files.writings)
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        try await database.write { db in
            try db.execute(sql: """
                INSERT INTO sync_conflicts (kind, id, detected, payload_json)
                    SELECT kind, 'missing', detected, payload_json FROM sync_conflicts WHERE kind = 'devotional';
                UPDATE sync_conflicts SET payload_json = '{' WHERE kind = 'note';
                """)
        }
        func table() async throws -> [String] {
            try await database.read { db in
                try String.fetchAll(db, sql: """
                    SELECT quote(kind) || quote(id) || quote(detected) || quote(payload_json)
                    FROM sync_conflicts ORDER BY kind, id
                    """)
            }
        }
        let before = try await table()
        #expect(before.count == 3)
        #expect(try await library.pendingSyncConflicts(kind: .note).isEmpty)
        let writings = try await library.pendingSyncConflicts(kind: .devotional)
        #expect(writings.map(\.id) == ["devotional:w"])
        #expect(try await table() == before)
    }

    @Test func aFailedNoteLookupDoesNotHideWritingConflicts() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let library = devices.a
        let files = try await handInFiles(devices)
        _ = try await library.setAsideSyncConflicts(from: files.notes)
        _ = try await library.setAsideSyncConflicts(from: files.writings)
        let database = try DatabaseQueue(path: devices.root.appendingPathComponent("A/UserData.sqlite").path)
        // Bad JSON decodes to nil. Break the live lookup too, so reading all
        // kinds and filtering afterwards would throw before reaching the writing.
        try await database.write { db in
            try db.execute(sql: "ALTER TABLE personal_notes RENAME COLUMN id TO missing_id")
        }
        await #expect(throws: DatabaseError.self) {
            try await library.pendingSyncConflicts(kind: .note)
        }
        let writings = try await library.pendingSyncConflicts(kind: .devotional)
        #expect(writings.map(\.id) == ["devotional:w"])
    }
}
