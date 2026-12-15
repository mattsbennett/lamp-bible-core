import Foundation
@testable import LampCore
import LampModuleKit
import Testing

@MainActor
struct LampSyncAgreedItemsTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let path = "Notes/study.lamp"
    private let first = 1_001_001
    private let second = 1_700_000_000

    private func side(_ client: Client) -> LampSyncLibrarySide {
        LampSyncLibrarySide(library: client.library, workspace: client.root,
                            readRemote: { _ in throw CocoaError(.fileReadNoSuchFile) })
    }

    private func create(_ client: Client, kind: LampModuleKind = .notes) async throws {
        try await client.library.createEditableModule(kind: kind, name: "Study", id: "study", renamedAt: 1_000)
    }

    private func save(_ client: Client, verse: Int, second: Int, text: String = "Here") async throws {
        try await client.library.saveVerseNote(LampVerseNote(
            id: "study:\(verse)", moduleID: "study", reference: verse, content: text,
            lastModified: Date(timeIntervalSince1970: TimeInterval(second))
        ), preserveLastModified: true)
    }

    private func notes(_ library: LampLibrary) async throws -> [LampExactID: Int] {
        let rows = try await library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: "study")
        return Dictionary(uniqueKeysWithValues: rows.map { (LampExactID($0.id), Int($0.lastModified.timeIntervalSince1970)) })
    }

    @Test func anUploadKeepsTheSentNotesAndSeconds() async throws {
        let client = try Client()
        defer { client.remove() }
        try await create(client)
        try await save(client, verse: first, second: second)
        try await save(client, verse: first + 1, second: second + 7)
        _ = try await client.pass()
        try #require(client.lastOutcome?.uploaded.contains(path) == true)
        let sent = try await notes(client.reading(path))
        try #require(sent == [LampExactID("study:\(first)"): second, LampExactID("study:\(first + 1)"): second + 7])
        let reopened = LampLibrary(rootURL: client.library.rootURL)
        let agreed = try #require(try await reopened.agreedItems(moduleID: "study"))
        let bytes = try #require(client.store.body(at: path))
        #expect(agreed.digest == LampSyncContentRevision.digest(for: bytes))
        #expect(agreed.seconds == sent)
    }

    @Test func editsAfterExportWaitForAnotherAgreement() async throws {
        let client = try Client()
        defer { client.remove() }
        try await create(client)
        try await save(client, verse: first, second: second)
        _ = try await client.pass(whileGathering: {
            do {
                try await save(client, verse: first, second: second + 1, text: "Edited")
                try await save(client, verse: first + 1, second: second + 2)
            } catch { Issue.record(error) }
        })
        let sent = try await notes(client.reading(path))
        try #require(sent == [LampExactID("study:\(first)"): second])
        let live = try await notes(client.library)
        try #require(live.count == 2 && live[LampExactID("study:\(first)")] == second + 1)
        #expect(try await client.library.agreedItems(moduleID: "study")?.seconds == sent)
    }

    @Test(arguments: [false, true])
    func aPendingConflictIsExcludedAtExport(cacheHit: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        let other = try Client()
        defer { other.remove() }
        for device in [client, other] { try await create(device) }
        try await save(client, verse: first, second: second)
        try await save(client, verse: first + 1, second: second + 1)
        if cacheHit { _ = try await client.library.editableModuleArchive(id: "study") }
        try await save(other, verse: first, second: second, text: "Other")
        let file = client.root.appendingPathComponent("study.lamp")
        try await other.library.editableModuleArchive(id: "study").write(to: file)
        _ = try await client.library.setAsideSyncConflicts(from: file)
        let conflict = try #require(try await client.library.pendingSyncConflicts().first)
        let bytes = try await client.library.editableModuleArchive(id: "study")
        let compiles = await client.library.personalArchiveCompiles
        try await client.library.discardSyncConflict(id: conflict.id)
        let cached = try await client.library.editableModuleArchive(id: "study")
        try #require(await client.library.personalArchiveCompiles == compiles)
        try #require(cached == bytes)
        try await side(client).noteAgreed(path: path, digest: LampSyncContentRevision.digest(for: bytes))
        let agreed = try #require(try await client.library.agreedItems(moduleID: "study"))
        #expect(agreed.seconds == [LampExactID("study:\(first + 1)"): second + 1])
    }

    @Test func anUnknownDigestLeavesThePreviousAgreement() async throws {
        let client = try Client()
        defer { client.remove() }
        try await create(client)
        try await save(client, verse: first, second: second)
        let bytes = try await client.library.editableModuleArchive(id: "study")
        try #require(try await client.library.agreedItems(moduleID: "study") == nil)
        try await side(client).noteAgreed(path: path, digest: LampSyncContentRevision.digest(for: bytes))
        let previous = try #require(try await client.library.agreedItems(moduleID: "study"))
        try await save(client, verse: first + 1, second: second + 1)
        let next = try await client.library.editableModuleArchive(id: "study")
        let digest = LampSyncContentRevision.digest(for: next)
        try #require(digest != previous.digest)
        try await side(client).noteAgreed(path: path, digest: LampSyncContentRevision.digest(for: Data()))
        #expect(try await client.library.agreedItems(moduleID: "study") == previous)
        try await side(client).noteAgreed(path: path, digest: digest)
        #expect(try await client.library.agreedItems(moduleID: "study")?.seconds.count == 2)
    }

    @Test func deletingTheModuleDropsItsAgreement() async throws {
        let client = try Client()
        defer { client.remove() }
        try await create(client)
        try await save(client, verse: first, second: second)
        let bytes = try await client.library.editableModuleArchive(id: "study")
        let digest = LampSyncContentRevision.digest(for: bytes)
        try await side(client).noteAgreed(path: path, digest: digest)
        try #require(try await client.library.agreedItems(moduleID: "study") != nil)
        try await client.library.deleteEditableModule(id: "study")
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
        try await create(client)
        try await side(client).noteAgreed(path: path, digest: digest)
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
    }

    @Test func anotherWriterRecreatingTheModuleInvalidatesTheCachedAgreement() async throws {
        let client = try Client()
        defer { client.remove() }
        try await create(client)
        try await save(client, verse: first, second: second)
        let bytes = try await client.library.editableModuleArchive(id: "study")
        let writer = LampLibrary(rootURL: client.library.rootURL)
        try await writer.deleteEditableModule(id: "study")
        try await writer.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1_000)
        try await side(client).noteAgreed(path: path, digest: LampSyncContentRevision.digest(for: bytes))
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
    }

    @Test(arguments: [false, true])
    func aRememberedOfferDoesNotProveAgreement(bundleFails: Bool) async throws {
        struct Interrupted: Error {}
        struct FailingPart: LampSyncLibraryPass.SettingsPart {
            func receive(_ snapshot: LampSyncSettingsStore.Snapshot) async throws {}
            func contribute(_ bundle: inout LampSyncSettingsBundle) throws { throw Interrupted() }
            func committed(_ written: LampSyncSettingsStore.Snapshot) throws {}
        }
        final class Store: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
            override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
                if path == "Notes/study.lamp", case .ifRevision = condition {
                    throw LampSyncConditionalWrite.WriteError.conflict
                }
                return try await super.write(data, to: path, condition: condition)
            }
        }
        let client = try Client(sharing: Store())
        defer { client.remove() }
        try await create(client)
        _ = try await client.pass()
        let empty = try #require(client.store.body(at: path))
        let previous = try #require(try await client.library.agreedItems(moduleID: "study"))
        try #require(previous.seconds.isEmpty)
        try await save(client, verse: first, second: second)
        let own = try await client.library.editableModuleArchive(id: "study")
        let digest = LampSyncContentRevision.digest(for: own)

        // Force a download each time. After a refused repair the downloaded
        // digest would ordinarily make the next pass publish or merge instead.
        func planDownload() throws {
            var records = LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL)
            records.recordInstall(path, in: client.source, revision: nil, digest: digest)
            try records.save(toLibraryAt: client.library.rootURL)
        }
        try planDownload()
        _ = try await client.pass()
        try #require(client.lastOutcome?.reconciled == [path])
        try #require(client.lastOutcome?.failures.count == 1)
        try #require(client.record(path)?.offered?.count == 1)
        try #require(client.record(path)?.uploadedDigest == previous.digest)
        try #require(try await client.library.agreedItems(moduleID: "study") == previous)

        try planDownload()
        if bundleFails {
            await #expect(throws: Interrupted.self) { _ = try await client.pass(settings: .client(FailingPart())) }
        } else {
            _ = try await client.pass()
            try #require(client.lastOutcome?.installed.contains(path) == true)
            try #require(client.lastOutcome?.failures == [])
        }
        try #require(client.store.body(at: path) == empty)
        try #require(client.record(path)?.uploadedDigest == digest)
        try #require(client.record(path)?.installedRevision != nil)
        #expect(try await client.library.agreedItems(moduleID: "study") == previous)
    }

    @Test func aSavedUploadCountsEvenWhenTheBundleWriteFails() async throws {
        struct Interrupted: Error {}
        final class Store: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
            override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
                if path == LampSyncFolderLayout.bundlePath, case .ifRevision = condition { throw Interrupted() }
                return try await super.write(data, to: path, condition: condition)
            }
        }
        let client = try Client()
        defer { client.remove() }
        try await create(client)
        _ = try await client.pass()
        try await save(client, verse: first, second: second)
        let other = Store()
        try await other.seed(.init())
        await #expect(throws: Interrupted.self) { _ = try await client.pass(secondStore: other) }
        let bytes = try #require(other.body(at: path))
        let agreed = try #require(try await client.library.agreedItems(moduleID: "study"))
        #expect(agreed.digest == LampSyncContentRevision.digest(for: bytes))
        #expect(agreed.seconds == [LampExactID("study:\(first)"): second])
    }

    @Test func anInstallRecordsItsOwnWritingExport() async throws {
        let sender = try Client()
        defer { sender.remove() }
        let reader = try Client(sharing: sender.store)
        defer { reader.remove() }
        let writing = "Writing/study.lamp"
        for client in [sender, reader] {
            try await create(client, kind: .devotional)
            _ = try await client.pass()
        }
        let empty = try #require(try await reader.library.agreedItems(moduleID: "study"))
        try #require(empty.seconds.isEmpty)
        let date = Date(timeIntervalSince1970: TimeInterval(second))
        try await sender.library.savePersonalDevotional(LampDevotional(
            id: "advent", moduleID: "study", moduleName: "Study", title: "Advent", content: "Here",
            created: date, lastModified: date
        ), preserveLastModified: true)
        _ = try await sender.pass()
        _ = try await reader.pass()
        try #require(reader.lastOutcome?.installed.contains(writing) == true)
        try #require(reader.lastOutcome?.uploaded.contains(writing) == false)
        let agreed = try #require(try await reader.library.agreedItems(moduleID: "study"))
        #expect(agreed.digest == reader.record(writing)?.uploadedDigest)
        #expect(agreed.seconds == [LampExactID("advent"): second])
    }
}
