import Foundation
@testable import LampCore
import LampModuleKit
import Testing

// The old store writes module_meta without a rename time.
enum ArrivalFixture {
    static func notes(id: String = "study", edited: Bool = false) throws -> Data {
        try LampPersonalNotesFile.archive(rows: [
            .init(id: "\(id):1001001", moduleID: id, reference: 1_001_001,
                  content: edited ? "Edited" : "A", lastModified: edited ? 1_700_000_003 : 1_700_000_000),
            .init(id: "\(id):1001002", moduleID: id, reference: 1_001_002,
                  content: "B", lastModified: 1_700_000_001)
        ], moduleID: id, name: "Study")
    }

    static func records(_ bytes: Data, source: String, path: String = "Notes/study.lamp") -> LampSyncFileRecords {
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "r1", digest: LampSyncContentRevision.digest(for: bytes))
        return records
    }
}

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

    private func file(_ bytes: Data, in client: Client) throws -> URL {
        let url = client.root.appendingPathComponent("study.lamp")
        try bytes.write(to: url)
        return url
    }

    private func adopt(
        _ client: Client, records: LampSyncFileRecords?, removedHere: [String: Int64] = [:]
    ) async throws {
        let result = try await client.library.makeInstalledModulesEditable(
            records: records, source: client.source, removedHere: removedHere
        )
        try #require(result.map(\.verdict) == [.adopted])
    }

    @Test func anArchiveReplacedAfterItWasHashedKeepsNoList() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try ArrivalFixture.notes()
        try await client.library.install(from: file(bytes, in: client))
        let url = try #require(try await client.library.installedModuleFiles().first?.fileURL)
        try #require(try Data(contentsOf: url) == bytes)
        let replacement = try ArrivalFixture.notes(edited: true)
        try await LampLibrary.$beforeReadingInstalledArchive.withValue({
            try replacement.write(to: url, options: .atomic)
        }) {
            try await adopt(client, records: ArrivalFixture.records(bytes, source: client.source))
        }
        let rows = try await client.library.verseNotes(reference: first, moduleID: "study")
        try #require(rows.map(\.content) == ["Edited"])
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
    }

    @Test func aRetryAfterAnEditKeepsTheFirstList() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try ArrivalFixture.notes()
        try await client.library.install(from: file(bytes, in: client))
        let records = ArrivalFixture.records(bytes, source: client.source)
        let result = try await LampLibrary.$beforeRemovingAdoptedInstall.withValue({ _ in
            throw CocoaError(.fileWriteUnknown)
        }) {
            try await client.library.makeInstalledModulesEditable(records: records, source: client.source, removedHere: [:])
        }
        try #require(result.map(\.verdict) == [.adoptedInstallPending])
        let original = try #require(try await client.library.agreedItems(moduleID: "study"))
        let taken = try await notes(client.library)
        try #require(original.seconds == taken)
        try await save(client, verse: first, second: second + 10, text: "Edited")
        try await adopt(client, records: records)
        #expect(try await client.library.agreedItems(moduleID: "study") == original)
        try #require(try await client.library.removeEditableModuleDeletedElsewhere(
            id: "study", kind: .notes, ifUnchangedSince: nil
        ))
        let rescued = try await client.library.verseNotes().map(\.content)
        #expect(rescued == ["Edited"])
    }

    @Test func aHandPickNoSourceRecordedKeepsNoList() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.install(from: file(ArrivalFixture.notes(), in: client))
        try await adopt(client, records: LampSyncFileRecords())
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
    }

    @Test func aDigestThatDiffersFromTheRecordKeepsNoList() async throws {
        let client = try Client()
        defer { client.remove() }
        try await client.library.install(from: file(ArrivalFixture.notes(edited: true), in: client))
        try await adopt(client, records: ArrivalFixture.records(ArrivalFixture.notes(), source: client.source))
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
    }

    @Test func aQueuedRemovalKeepsNoList() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try ArrivalFixture.notes()
        try await client.library.install(from: file(bytes, in: client))
        try await adopt(client, records: ArrivalFixture.records(bytes, source: client.source), removedHere: [path: 1])
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
    }

    @Test func unreadableRecordsOrChoiceTimesKeepNoList() async throws {
        for suppliesTime in [false, true] {
            let client = try Client()
            defer { client.remove() }
            try await client.library.install(from: file(ArrivalFixture.notes(), in: client))
            if suppliesTime {
                let result = try await client.library.makeInstalledModulesEditable(pickedAt: [LampExactID("study"): 1234])
                try #require(result.map(\.verdict) == [.adopted])
            } else {
                try await adopt(client, records: nil)
            }
            #expect(try await client.library.agreedItems(moduleID: "study") == nil)
        }
    }

    @Test func onlyAByteExactPathAgrees() async throws {
        let client = try Client()
        defer { client.remove() }
        let id = "caf\u{e9}"
        let bytes = try ArrivalFixture.notes(id: id)
        try await client.library.install(from: file(bytes, in: client))
        let records = ArrivalFixture.records(bytes, source: client.source, path: "Notes/cafe\u{301}.lamp")
        try await adopt(client, records: records)
        #expect(try await client.library.agreedItems(moduleID: id) == nil)
    }

    @Test func agreementAtAnotherSourceCounts() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try ArrivalFixture.notes()
        try await client.library.install(from: file(bytes, in: client))
        var records = ArrivalFixture.records(bytes, source: "other")
        records.recordInstall(path, in: client.source, revision: "r2", digest: "different")
        try await adopt(client, records: records)
        let agreed = try #require(try await client.library.agreedItems(moduleID: "study"))
        #expect(agreed.digest == LampSyncContentRevision.digest(for: bytes))
        #expect(agreed.seconds == [LampExactID("study:\(first)"): second, LampExactID("study:\(first + 1)"): second + 1])
    }

    @Test func aLaterUploadReplacesTheConversionList() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try ArrivalFixture.notes()
        try await client.library.install(from: file(bytes, in: client))
        try await adopt(client, records: ArrivalFixture.records(bytes, source: client.source))
        let original = try #require(try await client.library.agreedItems(moduleID: "study"))
        try await save(client, verse: first, second: second + 10, text: "Edited")
        _ = try await client.pass()
        try #require(client.lastOutcome?.uploaded.contains(path) == true)
        let sent = try #require(client.store.body(at: path))
        let agreed = try #require(try await client.library.agreedItems(moduleID: "study"))
        #expect(agreed.digest != original.digest)
        #expect(agreed.digest == LampSyncContentRevision.digest(for: sent))
        let live = try await notes(client.library)
        #expect(agreed.seconds == live)
    }

    private func writings(_ keys: [String]) throws -> Data {
        let date = Date(timeIntervalSince1970: TimeInterval(second))
        return try LampPersonalWritingFile.archive(keys.map { key in
            LampDevotional(id: key, moduleID: "study", moduleName: "Study", title: key, content: key,
                           created: date, lastModified: date)
        }, moduleID: "study", name: "Study")
    }

    @Test func aSkippedWritingStaysOutAndTheRestGoWithTheModule() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try writings(["taken", "held"])
        try await client.library.install(from: file(bytes, in: client))
        let mine = LampPersonalModule.writing
        try await client.library.savePersonalDevotional(LampDevotional(
            id: "held", moduleID: mine.id, moduleName: mine.name, title: "Held", content: "Mine"
        ))
        let records = ArrivalFixture.records(bytes, source: client.source, path: "Writing/study.lamp")
        try await adopt(client, records: records)
        try #require(try await client.library.itemsHeldElsewhere().map(\.key) == ["held"])
        let agreed = try #require(try await client.library.agreedItems(moduleID: "study"))
        #expect(agreed.seconds == [LampExactID("taken"): second])
        try #require(try await client.library.removeEditableModuleDeletedElsewhere(
            id: "study", kind: .devotional, ifUnchangedSince: nil
        ))
        #expect(try await client.library.personalDevotionals().map(\.content) == ["Mine"])
        #expect(try await client.library.pendingRescueNotices().isEmpty)
    }

    @Test func aModuleAlreadyHoldingAnItemKeepsNoList() async throws {
        let client = try Client()
        defer { client.remove() }
        try await create(client)
        // Same key and second, different text. Discarding the conflict leaves
        // this device's copy in place without the pending-conflict safeguard.
        try await save(client, verse: first, second: second, text: "Here")
        let bytes = try ArrivalFixture.notes()
        try await client.library.importEditableModule(
            from: file(bytes, in: client), forSync: true, firstConversion: true,
            records: ArrivalFixture.records(bytes, source: client.source), removedHere: [:]
        )
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
        let conflict = try #require(try await client.library.pendingSyncConflicts().first)
        try await client.library.discardSyncConflict(id: conflict.id)
        try #require(try await client.library.removeEditableModuleDeletedElsewhere(
            id: "study", kind: .notes, ifUnchangedSince: nil
        ))
        let rescued = try await client.library.verseNotes().map(\.content).sorted()
        #expect(rescued == ["B", "Here"])
    }

    @Test func thePlainImportKeepsNoList() async throws {
        for plain in [true, false] {
            let client = try Client()
            defer { client.remove() }
            let url = try file(ArrivalFixture.notes(), in: client)
            if plain {
                try await client.library.importEditableModule(from: url)
            } else {
                try await client.library.importEditableModule(
                    from: url, forSync: true, firstConversion: true, records: nil, removedHere: [:]
                )
            }
            try #require(try await notes(client.library).count == 2)
            #expect(try await client.library.agreedItems(moduleID: "study") == nil)
        }
    }

    @Test func aSymlinkImportTakesTheRowsWithoutAList() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try ArrivalFixture.notes()
        let link = client.root.appendingPathComponent("link.lamp")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file(bytes, in: client))
        try await client.library.importEditableModule(
            from: link, forSync: true, firstConversion: true,
            records: ArrivalFixture.records(bytes, source: client.source), removedHere: [:]
        )
        #expect(try await notes(client.library) == [
            LampExactID("study:1001001"): second, LampExactID("study:1001002"): second + 1
        ])
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
    }

    @Test func anImportReplacedAfterHashingKeepsNoList() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try ArrivalFixture.notes()
        let url = try file(bytes, in: client)
        let replacement = try ArrivalFixture.notes(edited: true)
        try await LampLibrary.$beforeReadingImportedArchive.withValue({
            try replacement.write(to: url, options: .atomic)
        }) {
            _ = try await client.library.importEditableModule(
                from: url, forSync: true, firstConversion: true,
                records: ArrivalFixture.records(bytes, source: client.source), removedHere: [:]
            )
        }
        let rows = try await client.library.verseNotes(reference: first, moduleID: "study")
        try #require(rows.map(\.content) == ["Edited"])
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
    }

    @Test(arguments: [true, false])
    func aLegacyWritingRecordKeepsTheList(install: Bool) async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try writings(["dawn"])
        let url = try file(bytes, in: client)
        let records = ArrivalFixture.records(bytes, source: client.source, path: "Devotionals/study.lamp")
        if install {
            try await client.library.install(from: url)
            try await adopt(client, records: records)
        } else {
            try await client.library.importEditableModule(
                from: url, forSync: true, firstConversion: true, records: records, removedHere: [:]
            )
        }
        let agreed = try #require(try await client.library.agreedItems(moduleID: "study"))
        #expect(agreed.digest == LampSyncContentRevision.digest(for: bytes))
        #expect(agreed.seconds == [LampExactID("dawn"): second])
    }

    @Test func aQueuedRemovalKeepsNoListOnImport() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try writings(["dawn"])
        try await client.library.importEditableModule(
            from: file(bytes, in: client), forSync: true, firstConversion: true,
            records: ArrivalFixture.records(bytes, source: client.source, path: "Writing/study.lamp"),
            removedHere: ["Devotionals/study.lamp": 1]
        )
        #expect(try await client.library.agreedItems(moduleID: "study") == nil)
    }

    @Test func onlyTheModulesOwnPathAgreesOnImport() async throws {
        let id = "caf\u{e9}"
        let bytes = try ArrivalFixture.notes(id: id)
        for path in ["Notes/other.lamp", "Notes/cafe\u{301}.lamp"] {
            let client = try Client()
            defer { client.remove() }
            try await client.library.importEditableModule(
                from: file(bytes, in: client), forSync: true, firstConversion: true,
                records: ArrivalFixture.records(bytes, source: client.source, path: path), removedHere: [:]
            )
            #expect(try await client.library.agreedItems(moduleID: id) == nil)
        }
    }

    @Test func aWritingModuleMovedUnchangedKeepsItsList() async throws {
        let client = try Client()
        defer { client.remove() }
        try await create(client, kind: .devotional)
        let bytes = try writings(["dawn"])
        try await client.library.importEditableModule(
            from: file(bytes, in: client), forSync: true, firstConversion: true,
            records: ArrivalFixture.records(bytes, source: client.source, path: "Writing/study.lamp"), removedHere: [:]
        )
        let agreed = try #require(try await client.library.agreedItems(moduleID: "study"))
        #expect(agreed.digest == LampSyncContentRevision.digest(for: bytes))
        #expect(agreed.seconds == [LampExactID("dawn"): second])
    }

    @Test func anInvalidVerseAndAnUndatedNoteStayOffTheList() async throws {
        let client = try Client()
        defer { client.remove() }
        let bytes = try LampPersonalNotesFile.archive(rows: [
            .init(id: "bad", moduleID: "study", reference: 0, content: "Skipped", lastModified: .max),
            .init(id: "old", moduleID: "study", reference: first, content: "Undated"),
            .init(id: "legacy", moduleID: "study", reference: first + 1, content: "Dated", lastModified: second)
        ], moduleID: "study", name: "Study")
        let imported = try await client.library.importEditableModule(
            from: file(bytes, in: client), forSync: true, firstConversion: true,
            records: ArrivalFixture.records(bytes, source: client.source), removedHere: [:]
        )
        try #require(imported.importedCount == 2 && imported.skippedCount == 1)
        let agreed = try #require(try await client.library.agreedItems(moduleID: "study"))
        #expect(agreed.seconds == [LampExactID("study:\(first + 1)"): second])
        try #require(try await client.library.removeEditableModuleDeletedElsewhere(
            id: "study", kind: .notes, ifUnchangedSince: nil
        ))
        let rescued = try await client.library.verseNotes().map(\.content)
        #expect(rescued == ["Undated"])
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
