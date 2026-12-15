import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

@MainActor
struct LampSyncModuleLifeScenarioTests {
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
    private func settle(_ clients: [Client]) async throws {
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 20_000) {
            for round in 1...6 {
                for client in clients {
                    let bundle = LampSyncFolderLayout.bundlePath
                    let before = try await client.store.revision(path: bundle)
                    let taken = try await client.pass(adoptsEditableModules: true)
                    let result = try #require(client.lastResult)
                    try #require(result.outcome.failures.isEmpty)
                    try #require(result.outcome.changedDuringPass.isEmpty)
                    if round > 4 {
                        #expect(taken.isEmpty)
                        #expect(result.outcome.reaped.isEmpty)
                        // The manifest is part of the bundle. Even an identical write changes its revision.
                        #expect(try await client.store.revision(path: bundle) == before)
                        #expect(result.adoption.isEmpty)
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
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModule(id: "study")
                _ = try await a.pass()
            }
            try #require(a.lastOutcome?.tombstoned == [path])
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
}
