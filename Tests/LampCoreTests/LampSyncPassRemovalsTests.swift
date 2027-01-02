import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// The items a pass says another device deleted
/// (`LampSyncLibraryPass.Removals`).
@MainActor
struct LampSyncPassRemovalsTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Removals = LampSyncLibraryPass.Removals

    private struct BundleFailure: Error {}

    private final class Store: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        @MainActor var rejectBundle = false

        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path == LampSyncFolderLayout.bundlePath, await rejectBundle { throw BundleFailure() }
            return try await super.write(data, to: path, condition: condition)
        }
    }

    private let deletion = LampPinnedClock.afterAnyRealDate
    private let verse = 1_001_001

    private func withClients(_ test: (Client, Client, Store) async throws -> Void) async throws {
        let store = Store()
        let a = try Client(sharing: store)
        defer { a.remove() }
        let b = try Client(sharing: store)
        defer { b.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            try await test(a, b, store)
        }
    }

    private func pass(
        _ client: Client, adopting: Bool = false, log: @escaping LampSyncLog = { _, _, _ in }
    ) async throws {
        _ = try await client.pass(adoptsEditableModules: adopting, log: log, openWritings: { [] }, openNotes: { .init() })
    }

    private func saveWriting(in client: Client, module: String = LampPersonalModule.writing.id) async throws {
        try await client.library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: module, moduleName: "Writing", title: "Dawn", content: "Dawn"
        ))
    }

    private func deleteWriting(in client: Client) async throws {
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            try #require(try await client.library.deletePersonalDevotional(id: "w") != nil)
        }
    }

    private func item(_ kind: LampPersonalItemKind, _ id: String) -> Removals.Item {
        .init(kind: kind, id: LampExactID(id))
    }

    @Test func aWritingDeletedElsewhereIsCountedOnce() async throws {
        try await withClients { a, b, _ in
            try await saveWriting(in: a)
            try await pass(a)
            try await pass(b)
            #expect(b.lastResult?.removed == .init())
            try await deleteWriting(in: a)
            try await pass(a)
            #expect(a.lastResult?.removed == .init())

            try await pass(b)
            let result = try #require(b.lastResult)
            #expect(result.removed.items == [item(.devotional, "w")])
            #expect(result.removedByFailedPasses.isEmpty)

            try await pass(b)
            #expect(b.lastResult?.removed == .init())
            #expect(b.lastResult?.removedByFailedPasses == .init())
        }
    }

    @Test func notesAndHighlightsDeletedElsewhereAreCountedOneByOne() async throws {
        try await withClients { a, b, _ in
            try await a.library.setPersonalVerseNote(reference: verse, content: "Dawn")
            for (set, translation, verses) in [("kept", "KJVs", 1...2), ("gone", "BSB", 3...4)] {
                _ = try await a.library.saveHighlightSet(.init(id: set, name: set, translationID: translation))
                for verse in verses {
                    try await a.library.saveVerseHighlight(
                        translationID: translation, reference: 19_001_000 + verse, startOffset: 0, endOffset: 7, setID: set
                    )
                }
            }
            try await a.library.saveHighlightTheme(.init(setID: "gone", color: "FFCC00", style: .highlight, name: "Promises"))
            try await pass(a)
            try await pass(b)
            let held = try await b.library.highlightSets().map(\.id).sorted()
            try #require(held == ["gone", "kept"])

            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.applyVerseNoteOperations([.delete(reference: verse)])
                try await a.library.deleteVerseHighlights(setID: "kept", reference: 19_001_001)
                _ = try await a.library.deleteHighlightSet(id: "gone")
            }
            try await pass(a)
            #expect(a.lastResult?.removed == .init())
            try await pass(b)

            let result = try #require(b.lastResult)
            #expect(result.removed.items.map(\.kind) == [
                .highlight, .highlight, .highlight, .highlightSet, .highlightTheme, .note,
            ])
            #expect(result.removed.items.last?.id.string == "personal-notes:\(verse)")
            let sets = result.removed.items.prefix(3).map { $0.id.string.prefix(4) }
            #expect(sets == ["gone", "gone", "kept"])
            #expect(result.outcome.deletedLocally.isEmpty)
            try await pass(b)
            #expect(b.lastResult?.removed == .init())
        }
    }

    @Test func aFailedPassesRemovalsAreToldOnceByTheNextResult() async throws {
        try await withClients { a, b, store in
            try await saveWriting(in: a)
            try await pass(a)
            try await pass(b)
            try await deleteWriting(in: a)
            try await pass(a)

            // Something to publish, so this pass has a bundle to write.
            try await b.library.setPersonalVerseNote(reference: verse, content: "Dawn")
            store.rejectBundle = true
            try await confirmation { logged in
                await #expect(throws: BundleFailure.self) {
                    try await pass(b) { _, message, detail in
                        guard message == "Sync stopped after removing 1 item(s) deleted on another device" else { return }
                        #expect(detail == "w")
                        logged()
                    }
                }
            }
            store.rejectBundle = false
            try await pass(b)
            let result = try #require(b.lastResult)
            #expect(result.removed == .init())
            #expect(result.removedByFailedPasses.items == [item(.devotional, "w")])
            try await pass(b)
            #expect(b.lastResult?.removedByFailedPasses == .init())
        }
    }

    /// The module's path is in `deletedLocally`, which covers its writings.
    @Test func aModulesWritingsAreNotCountedBesideTheModule() async throws {
        try await withClients { a, b, _ in
            try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1)
            try await saveWriting(in: a, module: "study")
            try await pass(a)
            for _ in 0..<2 { try await pass(b, adopting: true) }
            try #require(try await b.library.editableModules(kind: .devotional).map(\.id) == ["study"])
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                _ = try await a.library.deleteEditableModule(id: "study")
            }
            try await pass(a)
            try await pass(b, adopting: true)
            let result = try #require(b.lastResult)
            #expect(result.outcome.deletedLocally == ["Writing/study.lamp"])
            #expect(result.removed.items.isEmpty)
        }
    }

    @Test func nothingIsReportedTwice() {
        let removals = LampSyncPassRemovals()
        removals.note([.init(kind: .note, id: "study:1", moduleID: "study"), .init(kind: .note, id: "personal-notes:1", moduleID: "personal-notes")])
        let left = removals.report(besides: ["Notes/study.lamp"])
        #expect(left.items == [item(.note, "personal-notes:1")])
        #expect(removals.report(besides: ["Notes/study.lamp"], counted: left).isEmpty)
    }

    @Test func aWritingDeletedAgainHereIsNotAnotherDevices() async throws {
        try await withClients { a, b, _ in
            try await saveWriting(in: a)
            try await pass(a)
            try await pass(b)
            try await deleteWriting(in: a)
            try await pass(a)
            try await pass(b)
            try #require(b.lastResult?.removed.items == [item(.devotional, "w")])

            // Put back and deleted again before the next pass, which still
            // reads the first deletion.
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) { try await saveWriting(in: b) }
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 2_000) {
                try #require(try await b.library.deletePersonalDevotional(id: "w") != nil)
            }
            try await pass(b)
            #expect(b.lastResult?.removed == .init())
        }
    }

    @Test func aNoteDeletedAgainHereIsNotAnotherDevices() async throws {
        try await withClients { a, b, _ in
            func delete(in client: Client, at time: Int64) async throws {
                try await LampLibrary.$fixedMilliseconds.withValue(time) {
                    try await client.library.applyVerseNoteOperations([.delete(reference: verse)])
                }
            }
            try await a.library.setPersonalVerseNote(reference: verse, content: "Dawn")
            try await pass(a)
            try await pass(b)
            try await delete(in: a, at: deletion)
            try await pass(a)
            try await pass(b)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) {
                try await b.library.setPersonalVerseNote(reference: verse, content: "Again")
            }
            try await delete(in: b, at: deletion + 2_000)
            try await pass(b)
            #expect(b.lastResult?.removed == .init())
        }
    }
}
