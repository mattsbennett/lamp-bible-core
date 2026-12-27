import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// When this client last saved each thing. The plan uses it for one decision —
/// a file deleted on another device but edited here *since* survives — so
/// without it, content edited here after another device deleted it is
/// deleted rather than kept.
struct LampSyncSavedAtTests {
    private let moment = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func eachCollectionIsTimedAtThePathItIsPublishedAt() {
        let savedAt = LampSyncSavedAt.paths(
            notesLastSaved: 1_700_000_000_000,
            writingsLastSaved: moment,
            highlightSets: [("set-1", moment), ("set-2", moment)],
            highlightModuleIDs: ["set-1": "esvs-highlights"],
            decks: [("Workspaces/Presentations/sunday.lampdeck", moment)]
        )

        #expect(savedAt["Notes/notes.lamp"] == 1_700_000_000_000)
        #expect(savedAt["Writing/writing.lamp"] == 1_800_000_000_000)
        #expect(savedAt["Highlights/esvs-highlights.lamp"] == 1_800_000_000_000)
        #expect(savedAt["Workspaces/Presentations/sunday.lampdeck"] == 1_800_000_000_000)
        // A set with no module ID has no path to be timed at, and is not
        // guessed at.
        #expect(savedAt.count == 4)
    }

    /// A set is timed by the ledger's record of its last save, a time on the
    /// clock: made again in the second it was deleted, its time in seconds
    /// reads as before the deletion and its ledger save after it (set-1);
    /// dated ahead of the clock, its second read as a save outlived a
    /// deletion made after it on another device (set-2). The second only
    /// where the ledger has nothing (set-3).
    @Test func aHighlightSetIsTimedByItsLedgerSave() {
        let savedAt = LampSyncSavedAt.paths(
            notesLastSaved: nil,
            writingsLastSaved: nil,
            highlightSets: [("set-1", moment), ("set-2", moment), ("set-3", moment)],
            highlightModuleIDs: ["set-1": "one-highlights", "set-2": "two-highlights", "set-3": "three-highlights"],
            highlightSetsPresentSince: { ["set-1": 1_800_000_000_600, "set-2": 1_700_000_000_000][$0] },
            decks: []
        )

        #expect(savedAt["Highlights/one-highlights.lamp"] == 1_800_000_000_600)
        #expect(savedAt["Highlights/two-highlights.lamp"] == 1_700_000_000_000)
        #expect(savedAt["Highlights/three-highlights.lamp"] == 1_800_000_000_000)
    }

    @Test func nothingSavedMeansNothingClaimed() {
        let savedAt = LampSyncSavedAt.paths(
            notesLastSaved: nil,
            writingsLastSaved: nil,
            highlightSets: [],
            highlightModuleIDs: [:],
            decks: []
        )
        #expect(savedAt.isEmpty, "a time nobody knows must not become a time of zero")
    }

    /// Milliseconds, as the manifest records them — seconds would read as
    /// 1970 beside a deletion and lose every contest.
    @Test func timesAreInMillisecondsLikeTheManifest() {
        #expect(LampSyncSavedAt.milliseconds(moment) == 1_800_000_000_000)
    }

    @Test func aCollectionIsTimedByItsLatestItem() {
        var ledger = LampPersonalDeletionLedger()
        ledger.set(.init(presentSince: 100), kind: .note, key: "a")
        ledger.set(.init(presentSince: 900), kind: .note, key: "b")
        ledger.set(.init(presentSince: 500), kind: .note, key: "c")
        // A note deleted rather than saved says nothing about the last save.
        ledger.set(.init(presentSince: nil, deletedAt: 2_000), kind: .note, key: "d")

        #expect(LampSyncSavedAt.lastSaved(.note, in: ledger) == 900)
        #expect(LampSyncSavedAt.lastSaved(.devotional, in: ledger) == nil)
    }
}

@MainActor
struct LampSyncLibraryPassInstalledModuleTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let path = "Books/study.lamp"
    private let deletion: Int64 = 1_800_000_000_000
    private let chosen = Date(timeIntervalSince1970: 1_800_000_001)

    /// A book that came from one server was never the next one's, whose
    /// deletion was of its own. The old downloader left the arrival date on
    /// disk, but no date is asked for.
    @Test(arguments: [false, true])
    func aBookFromOneServerOutlivesADeletionAtAnother(afterMigration: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try SyncModuleFixture.studyBook(in: client.root)
        let bytes = try Data(contentsOf: file), digest = LampSyncContentRevision.digest(for: bytes)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
            try await client.library.install(from: file)
            var records = LampSyncFileRecords()
            records.recordInstall(path, in: client.source, revision: "old", digest: digest)
            try records.save(toLibraryAt: client.library.rootURL)
            if afterMigration {
                try await client.store.seed(.init())
                _ = try await client.pass()
                try #require(client.record(path)?.uploadedDigest == digest)
                try await client.library.install(from: file)
            }
            let archive = try #require(try await client.library.installedModuleFiles().first)
            try #require(LampFileModification.date(of: archive.fileURL) == chosen)
            let other = LampSyncLibraryPassInstallChecksTests.MemoryStore()
            try await other.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)))
            _ = try await client.pass(secondStore: other)
            #expect(client.lastOutcome?.deletedLocally == [])
            #expect(other.body(at: path) == bytes)
            #expect(try await client.library.installedModuleFiles().count == 1)
            _ = try await client.pass(secondStore: other)
            #expect(client.lastOutcome?.uploaded == [])
        }
    }

    enum Removal: CaseIterable {
        case elsewhere, here, hereWithoutServerCopy, hereAlreadyTombstoned, notesUnknownToSecondSource
    }

    @Test(arguments: Removal.allCases)
    func aRepickAfterRemovalSupersedesDeletionAcrossSources(_ removal: Removal) async throws {
        let client = try Client()
        defer { client.remove() }
        let notes = removal == .notesUnknownToSecondSource
        let path = notes ? SyncModuleFixture.study.path : self.path
        let file = try notes
            ? SyncModuleFixture.study.file(in: client.root, content: "Study")
            : SyncModuleFixture.studyBook(in: client.root)
        let bytes = try Data(contentsOf: file)
        let second = LampSyncLibraryPassInstallChecksTests.MemoryStore()
        var manifest = LampSyncLibraryManifest()
        if removal == .elsewhere || removal == .hereAlreadyTombstoned || notes {
            manifest = try manifest.removing(path, at: deletion, revision: nil)
        }
        try await second.seed(.init(manifest: manifest))

        let module = try await LampLibrary.$fixedMilliseconds.withValue(deletion - 1_000) {
            let module = try await client.library.install(from: file)
            _ = try await client.pass()
            try #require(client.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: bytes))
            if removal == .here {
                _ = try await client.pass(secondStore: second)
                try #require(second.body(at: path) == bytes)
            }
            if removal == .elsewhere {
                // The second had it from here too, before it was deleted there.
                let root = client.library.rootURL
                var records = LampSyncFileRecords.load(fromLibraryAt: root)
                records.recordInstall(
                    path, in: LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!),
                    revision: "r", digest: LampSyncContentRevision.digest(for: bytes)
                )
                try records.save(toLibraryAt: root)
            }
            return module
        }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            if removal != .elsewhere {
                try LampSyncRemovedModules.record(
                    module, inLibraryAt: client.library.rootURL, at: Date(timeIntervalSince1970: Double(deletion) / 1_000)
                )
                try await client.library.remove(moduleID: module.id)
            }
            _ = try await client.pass(secondStore: second)
        }
        let removed = try #require(client.lastOutcome)
        try #require(removed.failures.isEmpty)
        // A server that never had it is told nothing, and the first is still to be.
        let isTold = removal == .elsewhere || removal == .here
        try #require(removed.written?.bundle.manifest.entry(at: path)?.deletedAt
            == (removal == .hereWithoutServerCopy ? nil : deletion))
        try #require(try await client.library.installedModuleFiles().isEmpty)
        if removal == .elsewhere { #expect(removed.deletedLocally == [path]) }
        if removal == .here { #expect(removed.reaped == [path]) }
        let records = LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL)
        #expect(records.sources.values.allSatisfy { $0.files[path] == nil } == isTold)
        #expect(client.store.body(at: path) == bytes)
        let isWaiting = try LampSyncRemovedModules.read(fromLibraryAt: client.library.rootURL)
            .isNamed(path, for: client.source)
        #expect(isWaiting == (removal != .elsewhere))

        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
            _ = try await client.library.install(from: file)
        }
        // Even with the pass clock behind, the new choice must restore membership.
        _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion - 1_000) {
            try await client.pass(secondStore: second)
        }
        let repicked = try #require(client.lastOutcome)
        #expect(repicked.failures.isEmpty)
        #expect(repicked.uploaded.contains(path))
        #expect(repicked.deletedLocally.isEmpty)
        #expect(repicked.written?.bundle.manifest.entry(at: path)?.isMember == true)
        #expect(second.body(at: path) == bytes)
        #expect(LampSyncRemovedModules.load(fromLibraryAt: client.library.rootURL).removedAt.isEmpty)
    }

    @Test func migrationClearsOnlyAgreedArrivalDatesOnce() async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try SyncModuleFixture.studyBook(in: client.root)
        let digest = LampSyncContentRevision.digest(for: try Data(contentsOf: file))
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
            try await client.library.install(from: file)
            let archive = try #require(try await client.library.installedModuleFiles().first)
            var records = LampSyncFileRecords()
            records.recordInstall(path, in: "other", revision: "old", digest: digest)
            records.recordInstall(path, in: client.source, revision: "new", digest: "different")
            try records.save(toLibraryAt: client.library.rootURL)
            try await client.store.seed(.init())
            _ = try await client.pass()
            #expect(LampFileModification.date(of: archive.fileURL) == Date(timeIntervalSince1970: 0))
            try await client.library.install(from: file)
            _ = try await client.pass()
            #expect(LampFileModification.date(of: archive.fileURL) == chosen)
        }
    }

    enum LostRecords: CaseIterable { case missing, corrupt, newer }

    /// With no record to say it was ever shared, a deletion costs a book
    /// nothing. It comes back once: that pass saves readable records, and the
    /// next deletion takes it.
    @Test(arguments: LostRecords.allCases)
    func aBookWithNoRecordsComesBackOnce(_ loss: LostRecords) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try SyncModuleFixture.studyBook(in: client.root)
        let root = client.library.rootURL
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
            try await client.library.install(from: file)
            switch loss {
            case .missing: break
            case .corrupt:
                try Data("broken".utf8).write(to: LampSyncFileRecords.url(inLibraryAt: root))
            case .newer:
                var records = LampSyncFileRecords()
                records.formatVersion += 1
                try records.save(toLibraryAt: root)
            }
            try await client.store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)))
            _ = try await client.pass()
            #expect(client.lastOutcome?.uploaded.contains(path) == true)
            #expect(client.lastOutcome?.deletedLocally == [])
            #expect(client.store.body(at: path) != nil)
            try await client.expectQuietPass()
        }
        try await deletedElsewhere(client)
    }

    /// Another device deletes the book this one sent.
    private func deletedElsewhere(_ client: Client) async throws {
        let other = try Client(sharing: client.store)
        defer { other.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
            _ = try await other.pass()
            let held = try #require(try await other.library.installedModules().first { $0.id == "study" })
            try await other.library.removeQueuingForSync(held, at: Date(timeIntervalSince1970: Double(deletion + 10_000) / 1_000))
            _ = try await other.pass()
            _ = try await client.pass()
            #expect(client.lastOutcome?.deletedLocally == [path])
            #expect(client.store.body(at: path) == nil)
            #expect(try await client.library.installedModuleFiles().isEmpty)
        }
    }

    /// A restored library has none of the records of what it shared.
    @Test func aBookRestoredFromABackupComesBackOnce() async throws {
        let client = try Client()
        defer { client.remove() }
        let source = LampLibrary(rootURL: client.root.appendingPathComponent("Earlier"))
        let backup = client.root.appendingPathComponent("Backup")
        let file = try SyncModuleFixture.studyBook(in: client.root)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 1_000) {
            try await source.install(from: file)
            _ = try await source.exportPortableBackup(to: backup)
        }
        try LampSyncFileRecords().save(toLibraryAt: client.library.rootURL)
        try await client.store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)))
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
            try await client.library.restorePortableBackup(from: backup)
            let archive = try #require(try await client.library.installedModuleFiles().first)
            #expect(LampFileModification.date(of: archive.fileURL) == Date(timeIntervalSince1970: 0))
            _ = try await client.pass()
            #expect(client.lastOutcome?.deletedLocally == [])
            #expect(client.store.body(at: path) != nil)
            try await client.expectQuietPass()
        }
        try await deletedElsewhere(client)
    }

    @Test func pickedNowStampsTheChoiceOverAnOlderSourceDate() async throws {
        try await checkInstallDate(.pickedNow, expected: chosen)
    }

    @Test func keepSourceDatePreservesTheEarlierChoice() async throws {
        try await checkInstallDate(.keepSourceDate, expected: oldSourceDate)
    }

    @Test func defaultInstallDatingFollowsThePlatform() async throws {
        #if os(iOS)
        try await checkInstallDate(nil, expected: oldSourceDate)
        #else
        try await checkInstallDate(nil, expected: chosen)
        #endif
    }

    private var oldSourceDate: Date { Date(timeIntervalSince1970: 1_600_000_000) }

    private func checkInstallDate(_ dating: LampInstallDating?, expected: Date) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try SyncModuleFixture.studyBook(in: client.root)
        try FileManager.default.setAttributes([.modificationDate: oldSourceDate], ofItemAtPath: file.path)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
            if let dating {
                _ = try await client.library.installReporting(from: file, dating: dating)
            } else {
                _ = try await client.library.installReporting(from: file)
            }
        }
        let archive = try #require(try await client.library.installedModuleFiles().first)
        #expect(LampFileModification.date(of: archive.fileURL) == expected)
        #expect(LampFileModification.date(of: file) == oldSourceDate)
    }

    @Test func thePhoneKeepsItsOwnChoiceAndFetchDates() async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try SyncModuleFixture.studyBook(in: client.root)
        for date in [chosen, Date(timeIntervalSince1970: 0)] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
                _ = try await client.library.installReporting(
                    from: file, dating: .forImport(onPhone: true)
                )
            }
            let archive = try #require(try await client.library.installedModuleFiles().first)
            #expect(LampFileModification.date(of: archive.fileURL) == date)
        }
    }

    /// No source has agreed these bytes. Run the pass with
    /// its clock behind the deletion so only supersede can restore membership.
    @Test(arguments: [false, true])
    func aLaterHandInstallSupersedesDeletion(changed: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try SyncModuleFixture.studyBook(in: client.root)
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        let bytes = try Data(contentsOf: file)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
            _ = try await client.library.install(from: file)
        }
        let archive = try #require(try await client.library.installedModuleFiles().first)
        #expect(LampFileModification.date(of: archive.fileURL) == chosen)
        #expect(LampFileModification.date(of: file) == old)
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: "other", revision: "r", digest: "other bytes")
        if changed {
            records.recordInstall(path, in: client.source, revision: "r", digest: "earlier")
        }
        try records.save(toLibraryAt: client.library.rootURL)
        try await client.store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: deletion, revision: "r")))

        _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion - 1_000) { try await client.pass() }
        let outcome = try #require(client.lastOutcome)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.uploaded.contains(path))
        #expect(outcome.deletedLocally.isEmpty)
        #expect(LampFileModification.date(of: archive.fileURL) == chosen)
        #expect(client.store.body(at: path) == bytes)
        #expect(outcome.written?.bundle.manifest.entry(at: path)?.isMember == true)
    }

    /// Another file picked over one this server had needs a strictly later
    /// choice. A slow clock or a tie cannot turn this pass's time into the
    /// time the file was chosen.
    @Test(arguments: [0, -1_000] as [Int64])
    func aPickNoLaterThanDeletionGoes(offset: Int64) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try SyncModuleFixture.studyBook(in: client.root)
        try FileManager.default.setAttributes([.modificationDate: chosen], ofItemAtPath: file.path)
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: client.source, revision: "r", digest: "an earlier one")
        try records.save(toLibraryAt: client.library.rootURL)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + offset) {
            _ = try await client.library.install(from: file)
        }
        try await client.store.seed(.init(manifest: LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)))
        _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) { try await client.pass() }
        #expect(client.lastOutcome?.deletedLocally == [path])
    }

    @Test(arguments: [false, true])
    func aPickDuringThePassIsJudgedOnTheNextPass(agreed: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        let file = try SyncModuleFixture.studyBook(in: client.root)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 1_000) {
            _ = try await library.install(from: file)
        }
        let bytes = try Data(contentsOf: file)
        var records = LampSyncFileRecords()
        records.recordInstall(
            path, in: client.source, revision: "r",
            digest: agreed ? LampSyncContentRevision.digest(for: bytes) : "an earlier one"
        )
        try records.save(toLibraryAt: library.rootURL)
        let other = SyncModuleFixture.daily
        let revision = try await client.store.write(
            fileAt: other.file(in: client.root, content: "Morning"), to: other.path, condition: .ifAbsent
        )
        let manifest = try LampSyncLibraryManifest()
            .removing(path, at: deletion, revision: nil)
            .recordingWrite(other.path, revision: revision, replacing: nil, at: deletion)
        try await client.store.seed(.init(manifest: manifest))
        client.store.beforeDownload(other.path) { try await library.install(from: file) }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
            _ = try await client.pass()
            #expect(!client.store.isArmed(other.path))
            #expect(client.lastOutcome?.changedDuringPass == [path])
            #expect(client.lastOutcome?.deletedLocally == [])
            _ = try await client.pass()
            if agreed {
                #expect(client.lastOutcome?.deletedLocally == [path])
                #expect(client.store.body(at: path) == nil)
            } else {
                #expect(client.lastOutcome?.uploaded.contains(path) == true)
                #expect(client.store.body(at: path) == bytes)
            }
        }
    }

    enum Copy: CaseIterable { case download, sameBytesPickedAgain, conversion }

    @Test(arguments: Copy.allCases)
    func anAgreedInstallHasNoSaveTime(_ copy: Copy) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try SyncModuleFixture.studyBook(in: client.root)
        let digest = LampSyncContentRevision.digest(for: try Data(contentsOf: file))
        let manifest = try LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
            if copy == .conversion {
                // Conversion seeds the active source with the stored archive's
                // digest and the revision it fetched, without a pass here.
                try await client.library.install(from: file)
                var records = LampSyncFileRecords()
                records.recordInstall(path, in: client.source, revision: "converted", digest: digest)
                try records.save(toLibraryAt: client.library.rootURL)
                try await client.store.seed(.init(manifest: manifest))
            } else {
                try await client.store.seed(.init())
                let revision = try #require(try await client.store.write(fileAt: file, to: path, condition: .ifAbsent))
                try #require(try await client.pass().contains(path))
                let archive = try #require(try await client.library.installedModuleFiles().first)
                #expect(LampFileModification.date(of: archive.fileURL) == Date(timeIntervalSince1970: 0))
                try await client.store.delete(path: path, condition: .ifRevision(revision))
                let bundle = LampSyncFolderLayout.bundlePath
                let current = try #require(try await client.store.revision(path: bundle))
                _ = try await client.store.write(
                    LampSyncSettingsBundle(manifest: manifest).encoded(), to: bundle, condition: .ifRevision(current)
                )
                if copy == .sameBytesPickedAgain {
                    try await client.library.install(from: file)
                } else {
                    try FileManager.default.setAttributes([.modificationDate: chosen], ofItemAtPath: archive.fileURL.path)
                }
            }
            let archive = try #require(try await client.library.installedModuleFiles().first)
            let record = try #require(client.record(path))
            try #require(record.uploadedDigest == digest)
            try #require(LampFileModification.date(of: archive.fileURL) == chosen)
            #expect(LampSyncSavedAt.installedModuleSavedAt(digest: digest, record: record, modified: chosen) == nil)
            _ = try await client.pass()
            #expect(client.lastOutcome?.deletedLocally == [path])
            #expect(client.store.body(at: path) == nil)
            #expect(try await client.library.installedModuleFiles().isEmpty)
        }
    }
}
