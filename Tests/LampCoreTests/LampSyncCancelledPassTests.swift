import Foundation
import GRDB
@_spi(Testing) @testable import LampCore
import LampModuleKit
import Testing

/// A pass told to stop, as when sync is turned off or pointed elsewhere, with
/// deletions made on the other device still to carry out here.
@MainActor
struct LampSyncCancelledPassTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let deletion = LampPinnedClock.afterAnyRealDate
    private let deleted = ["one.md", "two.md"]

    private func path(_ name: String) throws -> String {
        try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: name)
    }

    /// Calls off a pass at a moment a test chooses.
    private final class Stop: LampDocumentPublicationReceiver, @unchecked Sendable {
        private let lock = NSLock()
        private var pass: Task<Void, any Error>?
        private var stopsAtChange = false
        func hold(_ pass: Task<Void, any Error>, stopsAtChange: Bool) {
            lock.withLock { (self.pass, self.stopsAtChange) = (pass, stopsAtChange) }
        }
        func call() { lock.withLock { pass }?.cancel() }
        func didPublish(_ change: LampDocumentPublication) { if lock.withLock({ stopsAtChange }) { call() } }
    }

    private final class Store: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        @MainActor var onUpload: (() -> Void)?
        @MainActor var uploads = 0

        override func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            await MainActor.run {
                onUpload?()
                uploads += 1
            }
            return try await super.write(fileAt: url, to: path, condition: condition)
        }
    }

    /// `b` holds two documents that `a` has deleted, and has two of its own
    /// to send.
    private func withDeletionsWaiting(_ test: (Client, Store) async throws -> Void) async throws {
        let store = Store()
        let a = try Client(sharing: store)
        defer { a.remove() }
        let b = try Client(sharing: store)
        defer { b.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            let sent = LampWritingDocumentStore(rootURL: a.documentsRoot)
            for name in deleted { try #require(try sent.write(Data(name.utf8), writingID: "w", name: name, replacing: nil)) }
            _ = try await a.pass()
            _ = try await b.pass()
            try #require(try held(b) == deleted)
            for name in deleted {
                try sent.remove(writingID: "w", name: name)
                let path = try path(name)
                try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) { $0.record(path, at: deletion) }
            }
            _ = try await a.pass()
            for name in ["three.md", "four.md"] {
                try #require(try LampWritingDocumentStore(rootURL: b.documentsRoot)
                    .write(Data(name.utf8), writingID: "w", name: name, replacing: nil))
            }
            store.uploads = 0
            try await test(b, store)
        }
    }

    private func held(_ client: Client) throws -> [String] {
        let store = LampWritingDocumentStore(rootURL: client.documentsRoot)
        return try deleted.filter { try FileManager.default.fileExists(atPath: store.url(writingID: "w", name: $0).path) }
    }

    @Test func aPassStoppedWhileSendingDeletesNothingHere() async throws {
        try await withDeletionsWaiting { b, store in
            let stop = Stop()
            store.onUpload = { stop.call() }
            let pass = Task { _ = try await b.pass() }
            stop.hold(pass, stopsAtChange: false)
            await #expect(throws: CancellationError.self) { try await pass.value }
            #expect(store.uploads == 1, "nor sends another file")
            #expect(try held(b) == deleted)

            store.onUpload = nil
            _ = try await b.pass()
            #expect(try held(b) == [])
            #expect(try b.lastOutcome?.deletedLocally.sorted() == deleted.map(path))
        }
    }

    /// Stopped as it deletes, a pass leaves the rest, and the next to finish
    /// says what both deleted.
    @Test func whatAStoppedPassDeletedIsToldByTheNext() async throws {
        try await withDeletionsWaiting { b, _ in
            let stop = Stop()
            let pass = Task { _ = try await b.pass(receiver: stop) }
            stop.hold(pass, stopsAtChange: true)
            await #expect(throws: CancellationError.self) { try await pass.value }
            #expect(try held(b).count == 1)

            _ = try await b.pass()
            #expect(try held(b) == [])
            #expect(try b.lastOutcome?.deletedLocally.sorted() == deleted.map(path))
            _ = try await b.pass()
            #expect(b.lastOutcome?.deletedLocally == [])
        }
    }

    private struct OnReceive: LampSyncLibraryPass.SettingsPart {
        let act: @MainActor () -> Void
        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) async throws { act() }
        func contribute(_ bundle: inout LampSyncSettingsBundle) {}
        func committed(_ written: LampSyncSettingsStore.Snapshot) {}
    }

    /// The bundle's own list of what other devices deleted is taken in before
    /// any file is looked at, and after a phone's settings are.
    @Test(arguments: [false, true])
    func aPassStoppedAsItReadsTheBundleTakesInNoDeletion(asItTakesSettings: Bool) async throws {
        let store = Store()
        let a = try Client(sharing: store)
        defer { a.remove() }
        let b = try Client(sharing: store)
        defer { b.remove() }
        let verse = 43_003_016
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            try await a.library.setPersonalVerseNote(reference: verse, content: "So loved")
            _ = try await a.pass()
            _ = try await b.pass()
        }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            try await a.library.applyVerseNoteOperations([.delete(reference: verse)])
        }
        _ = try await a.pass()

        let stop = Stop()
        if !asItTakesSettings { store.beforeRead(LampSyncFolderLayout.bundlePath) { stop.call() } }
        let part = OnReceive { if asItTakesSettings { stop.call() } }
        let pass = Task { _ = try await b.pass(settings: .client(part)) }
        stop.hold(pass, stopsAtChange: false)
        await #expect(throws: CancellationError.self) { try await pass.value }
        #expect(try await b.library.verseNotes().map(\.content) == ["So loved"])
        _ = try await b.pass()
        #expect(try await b.library.verseNotes().isEmpty)
    }
}
