import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

@MainActor
struct LampSyncModuleLifeScenarioTests {
    private typealias Store = LampSyncLibraryPassInstallChecksTests.MemoryStore
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let path = "Notes/study.lamp"
    private let deletion: Int64 = 1_800_000_000_000
    private let first = 1_001_001

    private func withLibraries(_ body: (Client, Client) async throws -> Void) async throws {
        let a = try Client()
        defer { a.remove() }
        let b = try Client(sharing: a.store)
        defer { b.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            try await body(a, b)
        }
    }

    private func notes(_ client: Client) async throws -> [Int] {
        try await client.library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: "study")
            .map(\.reference).sorted()
    }

    private func pick(_ bytes: Data, in client: Client) async throws {
        let url = client.root.appendingPathComponent("study.lamp")
        try bytes.write(to: url)
        _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
            try await client.library.install(from: url)
        }
    }

    // Match ModuleLife's four rounds to settle and two more to check quiet.
    private func settle(
        _ clients: [Client], secondStore: Store? = nil, readOnly: Bool = false, at time: Int64? = nil
    ) async throws {
        try await LampLibrary.$fixedMilliseconds.withValue(time ?? deletion + 20_000) {
            for round in 1...6 {
                for client in clients {
                    let bundle = LampSyncFolderLayout.bundlePath
                    let store = secondStore ?? client.store
                    let before = try await store.revision(path: bundle)
                    let taken = try await client.pass(adoptsEditableModules: true, secondStore: secondStore)
                    let result = try #require(client.lastResult)
                    try #require(result.outcome.failures.isEmpty)
                    try #require(result.outcome.changedDuringPass.isEmpty)
                    if readOnly {
                        #expect(result.adoption.allSatisfy { $0.verdict == .leftInstalled(.readOnly) })
                    }
                    if round > 4 {
                        #expect(taken.isEmpty)
                        #expect(result.outcome.reaped.isEmpty)
                        // The manifest is part of the bundle. Even an identical write changes its revision.
                        #expect(try await store.revision(path: bundle) == before)
                        // A read-only archive is considered again on every pass.
                        #expect(result.adoption.map(\.verdict) == (readOnly ? [.leftInstalled(.readOnly)] : []))
                        #expect(result.outcome.uploaded.isEmpty)
                        #expect(result.outcome.tombstoned.isEmpty)
                        #expect(result.outcome.deletedLocally.isEmpty)
                    }
                }
            }
        }
    }

    @Test func aFetchedCopyKeepsOnlySurvivorsAndDoesNotReviveTheDeletedModule() async throws {
        try await withLibraries { a, b in
            _ = try await a.holding(.notesModule)
            _ = try await b.pass()
            // Both sources have had what this device holds.
            try await b.library.meetServer(
                source: LampSyncFileRecords.webDAVSource(URL(string: "https://second.example.com/sync/")!), account: nil
            )
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModule(id: "study")
                _ = try await a.pass()
            }
            try #require(a.lastOutcome?.tombstoned == [path])
            // Deleted on this device as well, so its other source is owed it.
            try await b.library.mergePersonalDeletionLedger(a.library.personalDeletionLedger())
            _ = try await b.pass()

            // Another source still has the deleted note and one A never held.
            let publisher = try Client()
            defer { publisher.remove() }
            _ = try await publisher.holding(.notesModule)
            try await publisher.library.setPersonalVerseNote(reference: first + 1, moduleID: "study", content: "Other")
            _ = try await publisher.pass()
            _ = try await b.pass(secondStore: publisher.store)
            try #require(b.lastOutcome?.installed.contains(path) == true)
            let before = try await b.library.personalDeletionLedger()
            try #require(before.entry(.note, "study:\(first)")?.deletedAt == deletion)
            try #require(try await b.library.makeInstalledModulesEditable().map(\.verdict) == [.adopted])
            #expect(try await notes(b) == [first + 1])
            #expect(try await b.library.personalDeletionLedger() == before)

            try await settle([b, a])
            for client in [a, b] {
                #expect(try await client.library.editableModule(id: "study") == nil)
                #expect(try await client.library.installedModuleFiles().isEmpty)
            }
            #expect(a.store.body(at: path) == nil)
        }
    }

    @Test func pickingTheSameBytesBeforeTheRemovalPassKeepsEveryItem() async throws {
        try await withLibraries { a, b in
            _ = try await a.holding(.notesModule)
            try await a.library.setPersonalVerseNote(reference: first + 1, moduleID: "study", content: "Other")
            _ = try await a.pass()
            let bytes = try #require(a.store.body(at: path))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModule(id: "study")
            }
            try await pick(bytes, in: a)
            try #require(a.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: bytes))
            try #require(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == deletion)
            try #require(try await a.library.makeInstalledModulesEditable().map(\.verdict) == [.adopted])
            #expect(try await notes(a) == [first, first + 1])
            let ledger = try await a.library.personalDeletionLedger()
            for verse in [first, first + 1] {
                #expect(ledger.entry(.note, "study:\(verse)")?.presentSince == deletion + 10_000)
            }
            try await settle([a, b])
            for client in [a, b] {
                #expect(try await notes(client) == [first, first + 1])
            }
        }
    }

    @Test func aPickedModuleOutlivesAnEarlierPathTombstone() async throws {
        try await withLibraries { a, b in
            _ = try await a.holding(.notesModule)
            let bytes = try #require(a.store.body(at: path))
            _ = try await b.pass()
            try #require(b.lastOutcome?.installed.contains(path) == true)
            try await b.library.remove(moduleID: "study")
            try LampSyncRemovedModules.update(inLibraryAt: b.library.rootURL) { $0.record(path, at: deletion) }
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion) { try await b.pass() }
            try #require(b.lastOutcome?.tombstoned == [path])
            _ = try await a.pass()
            try #require(a.lastOutcome?.deletedLocally == [path])
            try #require(a.record(path) == nil)

            try await pick(bytes, in: a)
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 20_000) {
                try await a.pass(adoptsEditableModules: true)
            }
            #expect(a.lastResult?.adoption.map(\.verdict) == [.adopted])
            #expect(a.lastOutcome?.uploaded == [path])
            try await settle([b, a])
            for client in [a, b] {
                #expect(try await notes(client) == [first])
            }
            #expect(a.store.body(at: path) != nil)
        }
    }

    @Test func switchingSourcesRescuesOnlyTheOfflineNoteAndRemovesTheAgreedArchive() async throws {
        try await withLibraries { a, b in
            _ = try await a.holding(.notesModule)
            try await a.library.setPersonalVerseNote(reference: first + 1, moduleID: "study", content: "Offline")
            _ = try await b.pass()
            // Picking the same bytes after the deletion still matches the first source.
            let bytes = try #require(a.store.body(at: path))
            try await pick(bytes, in: b)
            try #require(b.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: bytes))

            let second = Store()
            let manifest = try LampSyncLibraryManifest().removing(path, at: deletion, revision: "r1")
            try await second.seed(.init(manifest: manifest))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 20_000) {
                for client in [a, b] {
                    _ = try await client.pass(secondStore: second)
                    #expect(client.lastOutcome?.deletedLocally == [path])
                    #expect(try await client.library.editableModule(id: "study") == nil)
                    #expect(try await client.library.installedModuleFiles().isEmpty)
                }
            }
            #expect(try await a.library.verseNotes().map(\.content) == ["Offline"])
            try await settle([a, b], secondStore: second)
            for client in [a, b] {
                #expect(try await client.library.verseNotes().map(\.content) == ["Offline"])
            }
            #expect(second.body(at: path) == nil)
        }
    }
    @Test func lostRecordsBringBackOnlyTheEmptyModuleForBothLibraries() async throws {
        try await withLibraries { a, b in
            _ = try await a.holding(.notesModule)
            try Data("broken".utf8).write(to: LampSyncFileRecords.url(inLibraryAt: a.library.rootURL))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModule(id: "study", recordingRemoval: true)
            }
            try #require(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == deletion)
            _ = try await a.pass(adoptsEditableModules: true)
            try #require(a.lastOutcome?.installed.contains(path) == true)
            #expect(a.lastOutcome?.tombstoned.isEmpty == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
            _ = try await a.pass(adoptsEditableModules: true)
            try #require(a.lastResult?.adoption.map(\.verdict) == [.adopted])
            #expect(try await notes(a).isEmpty)
            try await settle([a, b])
            for client in [a, b] {
                #expect(try await client.library.editableModule(id: "study") != nil)
                #expect(try await notes(client).isEmpty)
            }
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 20_000) {
                try await a.library.deleteEditableModule(id: "study")
                _ = try await a.pass()
            }
            #expect(a.lastOutcome?.tombstoned == [path])
            try await settle([b, a])
            #expect(a.store.body(at: path) == nil)
            #expect(try await b.library.editableModule(id: "study") == nil)
        }
    }

    @Test(arguments: [false, true])
    func erasingNotesRestoresTheSameServerBytesInBothLibraries(keepingModules: Bool) async throws {
        try await withLibraries { a, b in
            _ = try await a.holding(.notesModule)
            let bytes = try #require(a.store.body(at: path))
            try await settle([a, b])
            try await a.library.erasePersonalData(kinds: [.notes], keepingModules: keepingModules)
            #expect(try await notes(a).isEmpty)
            _ = try await a.pass(adoptsEditableModules: true)
            let outcome = try #require(a.lastOutcome)
            #expect(outcome.fetchedAgain.isEmpty)
            #expect((keepingModules ? outcome.reconciled : outcome.installed).contains(path))
            #expect(a.store.body(at: path) == bytes)
            try await settle([a, b])
            #expect(a.store.body(at: path) == bytes)
            for client in [a, b] {
                #expect(try await notes(client) == [first])
            }
        }
    }

    @Test func aReadOnlyArchiveStaysInstalledThroughDeletionAndReinstall() async throws {
        try await withLibraries { a, b in
            let file = a.root.appendingPathComponent("study.lamp")
            _ = try LampModuleCompiler().compile(data: Data(#"""
                {"meta":{"schemaVersion":"1.1","id":"study","type":"notes","name":"Study","isEditable":false},
                 "book":"Gen","bookNumber":1,"chapters":[{"chapter":1,"verses":[
                   {"sv":1001001,"commentary":{"text":"Beginning"}}]}]}
                """#.utf8), sourceFilename: "study.json", destinationURL: file)
            let bytes = try Data(contentsOf: file)
            try await a.library.install(from: file)
            try await settle([a, b], readOnly: true, at: deletion - 10_000)
            try await a.library.remove(moduleID: "study")
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) { $0.record(path, at: deletion) }
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.pass(adoptsEditableModules: true)
            }
            try #require(a.lastOutcome?.tombstoned == [path])
            try await settle([a, b], at: deletion)
            #expect(a.store.body(at: path) == nil)
            for client in [a, b] {
                #expect(try await client.library.installedModuleFiles().isEmpty)
                #expect(try await client.library.editableModules().isEmpty)
            }
            try #require(b.record(path) == nil)
            try await pick(bytes, in: b)
            try await settle([b, a], readOnly: true)
            #expect(a.store.body(at: path) == bytes)
            for client in [a, b] {
                #expect(try await client.library.installedModules().map(\.id) == ["study"])
                #expect(try await client.library.editableModules().isEmpty)
            }
        }
    }

    @Test(arguments: [false, true])
    func erasingAnInterruptedConversionCannotRepublishItsNotes(keepingModules: Bool) async throws {
        try await withLibraries { a, b in
            let maker = try Client()
            defer { maker.remove() }
            _ = try await maker.holding(.notesModule)
            try await pick(#require(maker.store.body(at: path)), in: a)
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
            try await settle([a, b])
            for client in [a, b] {
                #expect(try await client.library.installedModuleFiles().isEmpty)
                #expect((try await client.library.editableModule(id: "study") != nil) == keepingModules)
                #expect(try await notes(client).isEmpty)
            }
        }
    }
}
