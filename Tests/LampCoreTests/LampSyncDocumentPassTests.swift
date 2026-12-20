import Foundation
@testable import LampCore
import LampModuleKit
import Testing

@MainActor
struct LampSyncDocumentPassTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let deletion: Int64 = 2_000_000_000_000
    private let draft = Data("Draft".utf8)
    private let edit = Data("Their edit".utf8)
    private let path = try! LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")

    private final class Store: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        @MainActor var onUpload: (() throws -> Void)?

        struct BundleFailure: Error {}
        @MainActor var rejectBundle = false

        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path == LampSyncFolderLayout.bundlePath, await rejectBundle { throw BundleFailure() }
            return try await super.write(data, to: path, condition: condition)
        }

        override func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if LampSyncFolderLayout.kind(of: path) == .writingDocument {
                try await MainActor.run {
                    let action = onUpload
                    onUpload = nil
                    try action?()
                }
            }
            return try await super.write(fileAt: url, to: path, condition: condition)
        }
    }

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

    private func documents(_ client: Client) -> LampWritingDocumentStore {
        LampWritingDocumentStore(rootURL: client.documentsRoot)
    }

    private func date(_ client: Client, at time: Int64) throws {
        let url = try documents(client).url(writingID: "w", name: "outline.md")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: Double(time) / 1_000)], ofItemAtPath: url.path
        )
    }

    private func write(_ client: Client, _ body: Data, replacing old: Data? = nil, at time: Int64) throws {
        try #require(try documents(client).write(body, writingID: "w", name: "outline.md", replacing: old))
        try date(client, at: time)
    }

    private func remove(_ client: Client, at time: Int64) throws {
        try documents(client).remove(writingID: "w", name: "outline.md")
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(path, at: time) }
    }

    private func publish(_ client: Client) async throws {
        try write(client, draft, at: deletion - 20_000)
        _ = try await client.pass()
        try #require(client.store.body(at: path) == draft)
        try #require(client.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: draft))
    }

    private func deleteFromServer(_ client: Client) async throws {
        try remove(client, at: deletion)
        _ = try await client.pass()
        try #require(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion)
        try #require(client.store.body(at: path) == nil)
    }

    private func makeAgain(_ client: Client, at time: Int64) throws {
        try remove(client, at: deletion - 5_000)
        try write(client, draft, at: time)
    }

    private func expectRestored(_ client: Client, _ body: Data) throws {
        #expect(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
        #expect(client.store.body(at: path) == body)
        #expect(try documents(client).documents(writingID: "w").map(\.name) == ["outline.md"])
        #expect(try documents(client).documents(writingID: "w").map(\.data) == [body])
    }

    @Test func aDocumentMadeAgainWithTheSameBytesIsKeptBesideAnEditElsewhere() async throws {
        try await withClients { a, b, store in
            store.onUpload = { try remove(a, at: deletion - 5_000) }
            try await publish(a)
            try write(a, draft, at: deletion + 1_000)
            _ = try await b.pass()
            try write(b, edit, replacing: draft, at: deletion + 2_000)
            _ = try await b.pass()
            try #require(store.body(at: path) == edit)

            _ = try await a.pass()
            let held = try documents(a).documents(writingID: "w")
            #expect(held.first { $0.name == "outline.md" }?.data == edit)
            #expect(held.filter { $0.name != "outline.md" }.map(\.data) == [draft])
            _ = try await a.pass()
            let members = try #require(a.lastOutcome?.written?.bundle.manifest.members)
            let paths = members.map(\.path).filter { LampSyncFolderLayout.kind(of: $0) == .writingDocument }
            #expect(paths.contains(path))
            #expect(Set(paths.compactMap { store.body(at: $0) }) == [draft, edit])
        }
    }

    @Test func aDocumentWrittenAfterItsDeletionTakesItsNameBack() async throws {
        try await withClients { a, _, _ in
            try await publish(a)
            try await deleteFromServer(a)
            try write(a, edit, at: deletion + 1_000)
            _ = try await a.pass()
            try expectRestored(a, edit)
        }
    }

    @Test func aDownloadedCopyIsNotDatedByItsArrival() async throws {
        try await withClients { a, b, store in
            try await publish(b)
            _ = try await a.pass()
            try #require(a.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: draft))
            try await deleteFromServer(b)
            try date(a, at: deletion + 1_000)
            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally.contains(path) == true)
            #expect(try documents(a).documents(writingID: "w").isEmpty)
            #expect(store.body(at: path) == nil)
        }
    }

    @Test(arguments: [false, true])
    func unreadableRecordsDateOnlyADocumentMadeAgainAndItsMarks(madeAgain: Bool) async throws {
        try await withClients { a, b, store in
            let marks = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try LampWritingReviewStore(rootURL: b.library.rootURL).save(
                LampWritingReview(writingID: "w", document: "outline.md")
            )
            try await publish(b)
            _ = try await a.pass()
            try #require(a.record(marks)?.uploadedDigest != nil)
            try await deleteFromServer(b)
            try #require(store.body(at: marks) == nil)
            if madeAgain {
                try makeAgain(a, at: deletion + 1_000)
            } else {
                try date(a, at: deletion + 1_000)
            }
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: Double(deletion) / 1_000 + 2)],
                ofItemAtPath: a.library.rootURL.appendingPathComponent(marks).path
            )
            try Data("broken".utf8).write(to: LampSyncFileRecords.url(inLibraryAt: a.library.rootURL))

            _ = try await a.pass()
            #expect(a.lastOutcome?.deletedLocally.contains(path) == !madeAgain)
            #expect(a.lastOutcome?.deletedLocally.contains(marks) == !madeAgain)
            #expect((store.body(at: path) != nil) == madeAgain)
            #expect((store.body(at: marks) != nil) == madeAgain)
        }
    }

    @Test func aDocumentMadeAgainOutlivesAnEarlierDeletionElsewhere() async throws {
        try await withClients { a, b, _ in
            try await publish(a)
            _ = try await b.pass()
            try await deleteFromServer(b)
            try makeAgain(a, at: deletion + 1_000)
            _ = try await a.pass()
            try expectRestored(a, draft)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
            try await a.expectQuietPass()
        }
    }

    @Test func aDocumentMadeAgainBeforeALaterDeletionIsKeptAsACopy() async throws {
        try await withClients { a, b, store in
            try await publish(a)
            _ = try await b.pass()
            try makeAgain(a, at: deletion - 1_000)
            try await deleteFromServer(b)
            _ = try await a.pass()
            let held = try documents(a).documents(writingID: "w")
            #expect(held.map(\.data) == [draft])
            #expect(!held.contains { $0.name == "outline.md" })
            #expect(store.body(at: path) == nil)
            #expect(a.lastOutcome?.deletedLocally.contains(path) == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
        }
    }

    @Test func aFailedPassStillKnowsTheDocumentWasMadeAgain() async throws {
        try await withClients { a, _, store in
            try await publish(a)
            try makeAgain(a, at: deletion + 1_000)
            store.onUpload = { throw CocoaError(.fileWriteUnknown) }
            _ = try await a.pass()
            try #require(a.lastOutcome?.failures.contains { $0.hasPrefix("\(path): ") } == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == deletion - 5_000)
            _ = try await a.pass()
            #expect(a.lastOutcome?.uploaded.contains(path) == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
            try await a.expectQuietPass()
        }
    }

    @Test func aFailedMergeKeepsTheRemovalUntilBothBodiesAreSafe() async throws {
        try await withClients { a, b, store in
            try await publish(a)
            _ = try await b.pass()
            try makeAgain(a, at: deletion + 1_000)
            try write(b, edit, replacing: draft, at: deletion + 2_000)
            _ = try await b.pass()
            store.beforeDownload(path) { throw CocoaError(.fileReadUnknown) }
            _ = try await a.pass()
            try #require(a.lastOutcome?.failures.isEmpty == false)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == deletion - 5_000)
            _ = try await a.pass()
            #expect(Set(try documents(a).documents(writingID: "w").map(\.data)) == [draft, edit])
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == nil)
        }
    }

    @Test func aDocumentDeletedAgainDuringThePassStillGoes() async throws {
        try await withClients { a, _, store in
            try await publish(a)
            try makeAgain(a, at: deletion + 1_000)
            store.onUpload = { try remove(a, at: deletion + 2_000) }
            _ = try await a.pass()
            try #require(a.lastOutcome?.uploaded.contains(path) == true)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] == deletion + 2_000)
            _ = try await a.pass()
            #expect(a.lastOutcome?.tombstoned.contains(path) == true)
            #expect(store.body(at: path) == nil)
            #expect(try documents(a).documents(writingID: "w").isEmpty)
        }
    }

    @Test func marksComeBackWithTheirDocument() async throws {
        try await withClients { a, b, store in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            try reviews.save(marks)
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try await publish(a)
            let bytes = try #require(store.body(at: reviewPath))
            _ = try await b.pass()
            try await deleteFromServer(b)
            try #require(store.body(at: reviewPath) == nil)
            try write(a, edit, replacing: draft, at: deletion + 1_000)
            _ = try await a.pass()
            try expectRestored(a, edit)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: reviewPath)?.isMember == true)
            #expect(store.body(at: reviewPath) == bytes)
            #expect(try reviews.review(writingID: "w", document: "outline.md").marks == marks.marks)
        }
    }

    @Test(arguments: [false, true])
    func aDocumentMadeAgainKeepsOnlyMarksStillHere(marksHeld: Bool) async throws {
        try await withClients { a, _, store in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try reviews.save(marks)
            try await publish(a)
            let bytes = try #require(store.body(at: reviewPath))
            try makeAgain(a, at: deletion + 1_000)
            if !marksHeld { try reviews.remove(writingID: "w", document: "outline.md") }
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) {
                $0.record(reviewPath, at: deletion - 5_000)
            }

            _ = try await a.pass()
            #expect(a.lastOutcome?.tombstoned.contains(reviewPath) == !marksHeld)
            #expect(store.body(at: reviewPath) == (marksHeld ? bytes : nil))
            #expect(try reviews.review(writingID: "w", document: "outline.md").marks == (marksHeld ? marks.marks : []))
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[reviewPath] == nil)
        }
    }

    @Test(arguments: [false, true])
    func anUploadFinishingAfterDeletionDoesNotRestoreOldMarks(pending: Bool) async throws {
        try await withClients { a, _, store in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try reviews.save(marks)
            try await publish(a)
            var records = LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL)
            try write(a, edit, replacing: draft, at: deletion - 1_000)
            store.onUpload = {
                try remove(a, at: deletion)
                try reviews.remove(writingID: "w", document: "outline.md")
                try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) {
                    $0.record(reviewPath, at: deletion)
                }
            }
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1_000) { try await a.pass() }
            let entry = try #require(a.lastOutcome?.written?.bundle.manifest.entry(at: path))
            let revision = try #require(entry.revision)
            if pending {
                // The server can take the bundle before this device saves its confirmation.
                records.recordUpload(
                    path, in: a.source, digest: LampSyncContentRevision.digest(for: edit), revision: revision
                )
                try records.save(toLibraryAt: a.library.rootURL)
            }
            try #require(a.record(path)?.effectiveRevision == revision)
            let written = try #require(entry.presentSince)
            try #require(written > deletion)
            try #require(store.body(at: reviewPath) != nil)
            try write(a, draft, at: deletion + 2_000)

            _ = try await a.pass()
            #expect(store.body(at: path) == draft)
            #expect(a.lastOutcome?.tombstoned.contains(reviewPath) == true)
            #expect(store.body(at: reviewPath) == nil)
            #expect(try reviews.review(writingID: "w", document: "outline.md").marks.isEmpty)
        }
    }

    @Test func anUploadMissingFromTheManifestDoesNotRestoreOldMarks() async throws {
        try await withClients { a, _, store in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try reviews.save(marks)
            try await publish(a)
            let installed = try #require(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.revision)
            try write(a, edit, replacing: draft, at: deletion - 1_000)
            store.rejectBundle = true
            await #expect(throws: Store.BundleFailure.self) { try await a.pass() }
            store.rejectBundle = false
            let pending = try #require(a.record(path)?.pendingRevision)
            try #require(a.record(path)?.installedRevision == installed)
            try #require(!LampSyncConditionalWrite.namesSameRevision(installed, pending))
            try #require(store.body(at: path) == edit)

            try remove(a, at: deletion)
            try reviews.remove(writingID: "w", document: "outline.md")
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) {
                $0.record(reviewPath, at: deletion)
            }
            try write(a, draft, at: deletion + 2_000)

            _ = try await a.pass()
            #expect(store.body(at: path) == draft)
            #expect(a.lastOutcome?.tombstoned.contains(reviewPath) == true)
            #expect(store.body(at: reviewPath) == nil)
            #expect(try reviews.review(writingID: "w", document: "outline.md").marks.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func aLaterEditKeepingTheNameKeepsItsMarks(clockBehind: Bool) async throws {
        try await withClients { a, b, store in
            let reviewsA = LampWritingReviewStore(rootURL: a.library.rootURL)
            let reviewsB = LampWritingReviewStore(rootURL: b.library.rootURL)
            let marks = LampWritingReview(writingID: "w", document: "outline.md").markingAssistantChange(
                from: "Plan", to: "Draft", at: Date(timeIntervalSince1970: 1_000)
            )
            let reviewPath = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            try #require(!marks.marks.isEmpty)
            try reviewsA.save(marks)
            try await publish(a)
            let bytes = try #require(store.body(at: reviewPath))
            _ = try await b.pass()
            try #require(try reviewsB.review(writingID: "w", document: "outline.md").marks == marks.marks)

            try remove(a, at: deletion)
            try reviewsA.remove(writingID: "w", document: "outline.md")
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) {
                $0.record(reviewPath, at: deletion)
            }
            let now = clockBehind ? deletion - 2_000 : deletion + 2_000
            try write(b, edit, replacing: draft, at: now - 1_000)
            _ = try await LampLibrary.$fixedMilliseconds.withValue(now) { try await b.pass() }
            let entry = try #require(b.lastOutcome?.written?.bundle.manifest.entry(at: path))
            let written = try #require(entry.presentSince)
            let revision = try #require(a.record(path)?.effectiveRevision)
            let remote = try #require(entry.revision)
            try #require(!LampSyncConditionalWrite.namesSameRevision(remote, revision))
            try #require(clockBehind ? written < deletion : written > deletion)
            try write(a, draft, at: deletion + 3_000)

            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 4_000) { try await a.pass() }
            let held = try documents(a).documents(writingID: "w")
            #expect(held.first { $0.name == "outline.md" }?.data == edit)
            #expect(held.filter { $0.name != "outline.md" }.map(\.data) == [draft])
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: reviewPath)?.isMember == true)
            #expect(store.body(at: reviewPath) == bytes)
            _ = try await b.pass()
            #expect(try reviewsB.review(writingID: "w", document: "outline.md").marks == marks.marks)
        }
    }

    @Test func onlyUnsentMarksOfAHeldDocumentGetTheirOwnDate() async throws {
        try await withClients { a, _, _ in
            let files = LampSyncWritingFiles(libraryRoot: a.library.rootURL)
            try write(a, draft, at: deletion)
            let held = try files.documents.held()
            let document = try #require(held[path])
            let marks = try LampSyncFolderLayout.writingReviewPath(writingID: "w", document: "outline.md")
            let reviews = LampWritingReviewStore(rootURL: a.root)
            try reviews.save(LampWritingReview(writingID: "w", document: "outline.md"))
            try reviews.save(LampWritingReview(writingID: "w"))
            let url = try reviews.url(writingID: "w", document: "outline.md")
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_250)], ofItemAtPath: url.path
            )
            var gathered = LampSyncBundlePass.Gathered()
            gathered.local = LampSyncLocalFiles.describe(
                LampSyncLocalFiles.writingReviews(inLibraryAt: reviews.rootURL)
            ).files
            try #require(gathered.local.count == 2)
            let staged = a.root.appendingPathComponent("staged")
            try draft.write(to: staged)
            gathered.local.append(.init(path: path, kind: .writingDocument, url: staged,
                                        digest: LampSyncContentRevision.digest(for: draft)))
            var agreed = LampSyncFileRecords()
            agreed.recordInstall(path, in: a.source, revision: "1", digest: LampSyncContentRevision.digest(for: draft))
            // A later edit belongs to the next pass. Only the staged bytes
            // can tell this pass whether it has an edit to send.
            try edit.write(to: document)
            func dates() -> [String: Int64] {
                files.savedAt(for: gathered, heldDocuments: held, agreed: agreed, source: a.source)
            }
            #expect(dates() == [marks: 1_250_000])
            agreed.recordInstall(marks, in: a.source, revision: "2",
                                 digest: try LampSyncContentRevision.digest(forFileAt: url))
            #expect(dates().isEmpty)
            agreed = LampSyncFileRecords()
            gathered.deletedLocally[path] = deletion
            #expect(dates().isEmpty)
        }
    }

    @Test func aDeletedWritingsEditedDocumentIsStillSwept() async throws {
        try await withClients { a, _, store in
            let mine = LampPersonalModule.writing
            _ = try await a.library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: mine.id, moduleName: mine.name, title: "Dawn", content: "Words"))
            try await publish(a)
            _ = try await a.library.deletePersonalDevotional(id: "w")
            try write(a, edit, replacing: draft, at: deletion + 1_000)
            let url = try documents(a).url(writingID: "w", name: "outline.md")
            _ = try await a.pass(whileGathering: {
                #expect(!FileManager.default.fileExists(atPath: url.path))
            })
            #expect(a.lastOutcome?.tombstoned.contains(path) == true)
            #expect(store.body(at: path) == nil)
            #expect(try documents(a).documents(writingID: "w").isEmpty)
        }
    }
}
