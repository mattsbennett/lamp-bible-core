import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

@MainActor
struct LampSyncErasureTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let verse = 1_001_001
    private let notes = "Notes/notes.lamp"
    private let study = "Notes/study.lamp"

    @Test func erasedNotesMergeBack() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.holding(.notes)
        try await a.library.erasePersonalData(kinds: [.notes])
        _ = try await a.pass()
        #expect(a.lastOutcome?.reconciled == [notes])
        #expect(a.lastOutcome?.uploaded == [notes])
        #expect(try await a.library.verseNotes(reference: verse).first?.content == "In the beginning.")
        #expect(try await a.reading(notes).verseNotes(reference: verse).first?.content == "In the beginning.")
        #expect(try await a.library.pendingErasure().paths.isEmpty)
    }

    @Test func erasedHighlightsAreFetchedAgain() async throws {
        let a = try Client()
        defer { a.remove() }
        let path = try await a.holding(.highlights).path
        let downloads = a.store.downloads(of: path)
        let result = try await a.library.erasePersonalData(kinds: [.highlights])
        #expect(result.pathsToForget == ["Highlights/"])
        _ = try await a.pass()
        #expect(a.store.downloads(of: path) == downloads + 1)
        #expect(try await a.library.verseHighlights(translationID: "KJVs", reference: 19_001_001).count == 1)
    }

    @Test func aRemovedModuleReturnsUndatedUnderTheKeptLedger() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.holding(.notesModule)
        let ledger = try await a.library.personalDeletionLedger()
        let result = try await a.library.erasePersonalData(kinds: [.notes])
        #expect(Set(result.pathsToForget) == [notes, study])
        _ = try await a.pass(adoptsEditableModules: true)
        #expect(a.lastOutcome?.installed.contains(study) == true)
        #expect(a.lastOutcome?.fetchedAgain == [])
        #expect(a.lastOutcome?.uploaded.contains(study) == false)
        let file = try #require(try await a.library.installedModuleFiles().first)
        #expect(try LampFileModification.date(of: LampFileIdentity(regularFileAt: file.fileURL)).timeIntervalSince1970 == 0)
        _ = try await a.pass(adoptsEditableModules: true)
        #expect(a.lastResult?.adoption.map(\.verdict) == [.adopted])
        #expect(a.lastOutcome?.uploaded == [])
        #expect(try await a.library.personalDeletionLedger() == ledger)
        #expect(try await a.library.verseNotes(reference: verse, moduleID: "study").count == 1)
    }

    @Test func anAbortedEraseRollsBackItsPaths() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.holding(.notesModule)
        let db = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
        try await db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER abort_erase BEFORE DELETE ON personal_notes
                WHEN EXISTS (SELECT 1 FROM pending_erasure WHERE path = 'Notes/study.lamp')
                BEGIN SELECT RAISE(ABORT, 'stop after queuing'); END
                """)
        }
        await #expect(throws: DatabaseError.self) { try await a.library.erasePersonalData(kinds: [.notes]) }
        #expect(try await a.library.pendingErasure().paths.isEmpty)
        #expect(try await a.library.verseNotes(reference: verse, moduleID: "study").count == 1)
    }

    @Test func aFailedRecordsSaveLeavesTheEraseQueued() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.holding(.notes)
        try await a.library.erasePersonalData(kinds: [.notes])
        let url = LampSyncFileRecords.url(inLibraryAt: a.library.rootURL)
        await #expect(throws: (any Error).self) {
            _ = try await a.pass(whileGathering: {
                do {
                    try FileManager.default.removeItem(at: url)
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                } catch { Issue.record(error) }
            })
        }
        #expect(try await a.library.pendingErasure().paths == [notes])
    }

    @Test func aFailedEraseClearStillRetiresDeletionsAndReportsTheManifest() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.holding(.notes)
        try await a.library.erasePersonalData(kinds: [.notes])
        let root = a.library.rootURL
        let removed = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        try LampSyncRemovedModules.update(inLibraryAt: root) {
            $0.record(removed, at: 4_000_000_000_000, for: a.source)
        }
        let db = try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
        try await db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER abort_clear BEFORE DELETE ON pending_erasure
                BEGIN SELECT RAISE(ABORT, 'cannot clear'); END
                """)
        }
        var observations: [LampSyncLibraryPass.Observation] = []
        let pass = LampSyncLibraryPass(
            library: a.library, store: a.store, source: a.source, preferenceSource: a.source,
            workspace: a.root, defaults: a.defaults, defaultsDomain: a.suiteName,
            deviceName: "Test device", syncsWorkspaceFiles: false, openWritings: { [] }, observe: { observations.append($0) }
        )
        await #expect(throws: DatabaseError.self) { _ = try await pass.run() }
        #expect(try await a.library.pendingErasure().paths == [notes])
        #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt[removed] == nil)
        #expect(observations.last?.deleted.contains(removed) == true)
    }

    private struct Interrupted: Error {}
    private struct StopBeforeGather: LampSyncLibraryPass.SettingsPart {
        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) throws { throw Interrupted() }
        func contribute(_ bundle: inout LampSyncSettingsBundle) {}
        func committed(_ written: LampSyncSettingsStore.Snapshot) {}
    }

    @Test func savingAfterAThrowForgetsOffersAtEverySource() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.holding(.notesModule)
        let root = a.library.rootURL
        var records = LampSyncFileRecords.load(fromLibraryAt: root)
        let paths = [notes, study, "Highlights/one.lamp", "Highlights/two.lamp"]
        for source in [a.source, "other"] {
            records.setHighlightModuleID("one", forSet: "set", in: source)
            for path in paths + ["Writing/held.lamp"] {
                records.recordInstall(path, in: source, revision: "old", digest: "agreed")
                records.rememberOffers(["row": "offered"], at: path, in: source)
            }
        }
        try records.save(toLibraryAt: root)
        try await a.library.erasePersonalData(kinds: [.notes, .highlights])
        await #expect(throws: Interrupted.self) { _ = try await a.pass(settings: .client(StopBeforeGather())) }
        let saved = try #require(try LampSyncFileRecords.readIfPresent(fromLibraryAt: root))
        for source in [a.source, "other"] {
            for path in paths { #expect(saved.record(path, in: source) == nil) }
            #expect(saved.highlightModuleID(forSet: "set", in: source) == "one")
            #expect(saved.record("Writing/held.lamp", in: source)?.offered == ["row": "offered"])
        }
        #expect(try await a.library.pendingErasure().paths.isEmpty)
    }

    @Test func aKeptModuleMergesOnceAndBothLibrariesSettle() async throws {
        let a = try Client()
        defer { a.remove() }
        let b = try Client(sharing: a.store)
        defer { b.remove() }
        let path = try await a.holding(.writingModule).path
        _ = try await b.pass(adoptsEditableModules: true)
        _ = try await b.pass(adoptsEditableModules: true)
        try #require(try await a.library.agreedItems(moduleID: "study") != nil)
        let result = try await a.library.erasePersonalData(kinds: [.writing], keepingModules: true)
        #expect(Set(result.pathsToForget) == ["Writing/writing.lamp", path])
        #expect(try await a.library.agreedItems(moduleID: "study") == nil)
        _ = try await a.pass()
        #expect(a.lastOutcome?.reconciled.contains(path) == true)
        #expect(a.lastOutcome?.uploaded.contains(path) == true)
        _ = try await b.pass()
        #expect(b.lastOutcome?.uploaded == [])
        for client in [a, b] {
            try await client.expectQuietPass()
            #expect(try await client.library.storedWriting(moduleID: "study", id: "advent") != nil)
        }
    }

    @Test(arguments: [false, true])
    func anEraseAfterMergeImportCannotPublishEmptyNotes(module: Bool) async throws {
        let a = try Client()
        defer { a.remove() }
        let path = try await a.holding(module ? .notesModule : .notes).path
        let server = try #require(a.store.body(at: path))
        let revision = try await a.store.revision(path: path)
        let id = module ? "study" : LampPersonalModule.notes.id
        let library = a.library
        let reference = verse
        // Forget the agreement to force a merge. Erase the very same path
        // again once the server's row is back, before the merge exports it.
        try await library.erasePersonalData(kinds: [.notes], keepingModules: true)
        _ = try await LampSyncLibrarySide.$beforeMergeExport.withValue({ imported in
            guard imported == path else { return }
            try #require(try await library.verseNotes(reference: reference, moduleID: id).count == 1)
            try await library.erasePersonalData(kinds: [.notes], keepingModules: true)
        }) {
            try await a.pass()
        }
        #expect(a.lastOutcome?.failures == [])
        #expect(a.lastOutcome?.changedDuringPass.contains(path) == true)
        #expect(a.lastOutcome?.uploaded.contains(path) == false)
        #expect(a.store.body(at: path) == server)
        #expect(try await a.store.revision(path: path) == revision)
        #expect(try await library.pendingErasure().paths.contains(path))
        #expect(try await library.verseNotes(reference: verse, moduleID: id).isEmpty)

        _ = try await a.pass()
        #expect(a.lastOutcome?.reconciled.contains(path) == true)
        #expect(try await library.verseNotes(reference: verse, moduleID: id).first?.content == "In the beginning.")
        #expect(try await library.pendingErasure().paths.isEmpty)
    }

    @Test func anEditAfterMergeImportWaitsForTheNextPass() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.holding(.notes)
        let server = try #require(a.store.body(at: notes))
        let library = a.library
        let other = verse + 1
        try await library.erasePersonalData(kinds: [.notes])
        _ = try await LampSyncLibrarySide.$beforeMergeExport.withValue({ _ in
            try await library.setPersonalVerseNote(reference: other, content: "During the merge")
        }) {
            try await a.pass()
        }
        #expect(a.lastOutcome?.changedDuringPass == [notes])
        #expect(a.lastOutcome?.uploaded == [])
        #expect(a.store.body(at: notes) == server)
        _ = try await a.pass()
        #expect(a.lastOutcome?.uploaded == [notes])
        #expect(try await a.reading(notes).verseNotes(reference: other).first?.content == "During the merge")
    }

    @Test func anotherEraseDuringThePassWaits() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.pass()
        try await a.library.erasePersonalData(kinds: [.notes, .writing])
        _ = try await a.pass(whileGathering: {
            do { try await a.library.erasePersonalData(kinds: [.notes]) }
            catch { Issue.record(error) }
        })
        #expect(try await a.library.pendingErasure().paths == [notes])
        _ = try await a.pass()
        #expect(try await a.library.pendingErasure().paths.isEmpty)
    }

    @Test(arguments: [false, true])
    func anEraseRemovesAnInterruptedInstall(keepingModules: Bool) async throws {
        let a = try Client()
        defer { a.remove() }
        let maker = try Client()
        defer { maker.remove() }
        _ = try await maker.holding(.notesModule)
        let file = a.root.appendingPathComponent("study.lamp")
        try #require(maker.store.body(at: study)).write(to: file)
        try await a.library.install(from: file)
        let adopted = try await LampLibrary.$beforeRemovingAdoptedInstall.withValue({ _ in
            throw CocoaError(.fileWriteNoPermission)
        }) {
            try await a.library.makeInstalledModulesEditable()
        }
        try #require(adopted.map(\.verdict) == [.adoptedInstallPending])
        let archive = try #require(try await a.library.installedModuleFiles().first).fileURL
        try await a.library.erasePersonalData(kinds: [.notes], keepingModules: keepingModules)
        #expect(!FileManager.default.fileExists(atPath: archive.path))
        #expect(try await a.library.makeInstalledModulesEditable().isEmpty)
        #expect(try await a.library.editableModules().count == (keepingModules ? 1 : 0))
    }

    @Test func aHandInstallAfterEraseIsAPickOutsideThePass() async throws {
        let a = try Client()
        defer { a.remove() }
        let pick: Int64 = 1_800_000_000_000
        let path = try await LampLibrary.$fixedMilliseconds.withValue(pick - 10_000) {
            try await a.holding(.writingModule).path
        }
        let file = a.root.appendingPathComponent("study.lamp")
        try #require(a.store.body(at: path)).write(to: file)
        try await a.library.erasePersonalData(kinds: [.writing])
        try await LampLibrary.$fixedMilliseconds.withValue(pick) {
            try await a.library.install(from: file)
        }
        let result = try await a.library.makeInstalledModulesEditable()
        #expect(result.map(\.verdict) == [.adopted])
        #expect(try await a.library.personalDeletionLedger().entry(.devotional, "advent")?.presentSince == pick)
    }
}

extension LampSyncErasureTests {
    private struct EraseOnReceive: LampSyncLibraryPass.SettingsPart {
        let library: LampLibrary

        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) async throws {
            try await library.erasePersonalData(kinds: [.notes], keepingModules: true)
        }

        func contribute(_ bundle: inout LampSyncSettingsBundle) {}
        func committed(_ written: LampSyncSettingsStore.Snapshot) {}
    }

    @Test func anEraseBeforeExportCannotPublishEmptyNotes() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.holding(.notesModule)
        try await a.library.setPersonalVerseNote(reference: verse, content: "Mine")
        _ = try await a.pass()
        let collection = try #require(a.store.body(at: notes))
        let module = try #require(a.store.body(at: study))

        _ = try await a.pass(settings: .client(EraseOnReceive(library: a.library)))
        #expect(a.lastOutcome?.changedDuringPass == [notes, study])
        #expect(a.lastOutcome?.uploaded == [])
        #expect(a.store.body(at: notes) == collection)
        #expect(a.store.body(at: study) == module)
        #expect(try await Set(a.library.pendingErasure().paths) == [notes, study])
        _ = try await a.pass()
        #expect(try await a.library.verseNotes(reference: verse).first?.content == "Mine")
        #expect(try await a.library.verseNotes(reference: verse, moduleID: "study").count == 1)
    }

    @Test func anEraseOnReceiveHoldsBackTheMergeWithARemoteChange() async throws {
        let a = try Client()
        defer { a.remove() }
        let b = try Client(sharing: a.store)
        defer { b.remove() }
        _ = try await a.holding(.notes)
        _ = try await b.pass()
        try await b.library.setPersonalVerseNote(reference: verse + 1, content: "From B")
        _ = try await b.pass()
        let before = try #require(a.record(notes))
        let revision = try #require(try await a.store.revision(path: notes))
        try #require(revision != before.effectiveRevision)
        let downloads = a.store.downloads(of: notes)

        _ = try await a.pass(settings: .client(EraseOnReceive(library: a.library)))
        #expect(a.store.downloads(of: notes) == downloads + 1)
        #expect(try await a.library.verseNotes(reference: verse + 1).first?.content == "From B")
        #expect(a.lastOutcome?.failures == [])
        #expect(a.lastOutcome?.changedDuringPass == [notes])
        #expect(a.lastOutcome?.reconciled == [])
        #expect(a.lastOutcome?.uploaded == [])
        #expect(try await a.store.revision(path: notes) == revision)
        #expect(a.record(notes) == before)
        #expect(try await a.library.pendingErasure().paths == [notes])
        _ = try await a.pass()
        #expect(try await a.library.pendingErasure().paths.isEmpty)
        #expect(try await a.library.verseNotes(reference: verse + 1).first?.content == "From B")
    }

    @Test func anEraseWhileGatheringHoldsBackAnAlreadyExportedEdit() async throws {
        let a = try Client()
        defer { a.remove() }
        _ = try await a.holding(.notes)
        let before = try #require(a.record(notes))
        let server = try #require(a.store.body(at: notes))
        try await a.library.setPersonalVerseNote(reference: verse + 1, content: "Only here")
        _ = try await a.pass(whileGathering: {
            do { try await a.library.erasePersonalData(kinds: [.notes]) }
            catch { Issue.record(error) }
        })
        #expect(a.lastOutcome?.failures == [])
        #expect(a.lastOutcome?.changedDuringPass == [notes])
        #expect(a.lastOutcome?.uploaded == [])
        #expect(a.store.body(at: notes) == server)
        #expect(a.record(notes) == before)
        #expect(try await a.library.pendingErasure().paths == [notes])
        _ = try await a.pass()
        #expect(try await a.library.verseNotes(reference: verse).first?.content == "In the beginning.")
        #expect(try await a.library.verseNotes(reference: verse + 1).isEmpty)
        #expect(try await a.library.pendingErasure().paths.isEmpty)
    }
}
