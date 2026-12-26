import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// A document an editor takes to its writing's new ID, without waiting for
/// the move.
extension LampRescuedWorkspaceTests {
    private static let words = "The fox. ![Sun](lamp-media://original/sun.png)"

    /// A writing rescued with its editor open, and what an editor has of it.
    private struct Recovered {
        let store: LampWritingDocumentStore
        let new: String
        let root: URL
        let opened = Data(LampRescuedWorkspaceTests.words.utf8)
        var links: LampDocumentLinks {
            .init(from: LampRescuedWorkspaceTests.old, to: new, inLibraryAt: root, documents: store)
        }

        func texts(_ id: String) throws -> [String: String] {
            Dictionary(uniqueKeysWithValues: try store.documents(writingID: id).map { ($0.name, $0.text ?? "") })
        }

        var queued: [String: Int64] { LampSyncRemovedModules.load(fromLibraryAt: root).removedAt }
    }

    private static let path = try! LampWritingWorkspaceLayout.documentPath(writingID: old, name: "A.md")

    private func withRecovered(
        moving: Bool = true, synced: Bool = true, _ body: (Client, Client, Recovered) async throws -> Void
    ) async throws {
        try await withMacs(moving: moving, furnished: false) { a, b, _, _ in
            let store = LampSyncWritingFiles(libraryRoot: a.library.rootURL).documents
            func write() throws {
                try store.write(Data(Self.words.utf8), writingID: Self.old, name: "A.md", replacing: nil)
            }
            if synced { try write() }
            try await settle(a, b, rounds: 2)
            let new = try await rescue(a, b, open: { [Self.old] })
            if !synced { try write() }
            try await body(a, b, Recovered(store: store, new: new, root: a.library.rootURL))
        }
    }

    private func journal(_ client: Client) async throws -> [String] {
        try await database(client).read { try String.fetchAll($0, sql: "SELECT old_id FROM writing_file_moves") }
    }

    private func relinked(_ text: String, _ new: String) -> String { text.replacing("original", with: new) }

    @Test(arguments: [false, true])
    func aDocumentTakenAlongLeavesNoOldFile(edited: Bool) async throws {
        try await withRecovered { a, b, it in
            let typed = "Typed. " + Self.words
            let taken = try #require(edited
                ? try it.store.takeAlong("A.md", it.links, saving: Data(typed.utf8), over: it.opened)
                : try it.store.takeAlong("A.md", it.links))
            let there = relinked(edited ? typed : Self.words, it.new)
            #expect(taken.data == Data(there.utf8))
            #expect(!taken.leftOld)
            guard case .recorded(.kept) = taken.outcome else { Issue.record("\(taken.outcome)"); return }
            #expect(try it.texts(Self.old).isEmpty)
            #expect(try it.texts(it.new) == ["A.md": there])
            #expect(it.queued[Self.path] != nil)
            // Another view of the old one can neither save over anything nor
            // bring it back unasked.
            #expect(try !it.store.write(Data("Other".utf8), writingID: Self.old, name: "A.md", replacing: it.opened))
            // Edited there before the pass, it is still the only one.
            try #require(try it.store.write(Data("Later".utf8), writingID: it.new, name: "A.md", replacing: taken.data))
            try await settle(a, b, rounds: 3)
            #expect(try await journal(a).isEmpty)
            #expect(it.queued.isEmpty)
            #expect(try it.texts(Self.old).isEmpty)
            #expect(try it.texts(it.new) == ["A.md": "Later"])
            #expect(try manifest(a).entry(at: Self.path)?.isMember == false)
            let others = LampSyncWritingFiles(libraryRoot: b.library.rootURL).documents
            #expect(try others.documents(writingID: it.new).map(\.text) == ["Later"])
        }
    }

    @Test func anOldDocumentSavedSinceIsKept() async throws {
        try await withRecovered { a, _, it in
            try #require(try it.store.write(
                Data("Another view's".utf8), writingID: Self.old, name: "A.md", replacing: it.opened))
            let taken = try it.store.takeAlong("A.md", it.links, saving: Data("Typed".utf8), over: it.opened)
            #expect(taken?.leftOld == true)
            #expect(it.queued.isEmpty)
            try await pass(a)
            #expect(try it.texts(it.new).values.sorted() == ["Another view's", "Typed"])
        }
    }

    @Test func aDocumentGoesOverNoOther() async throws {
        try await withRecovered { _, _, it in
            try it.store.write(Data("Another".utf8), writingID: it.new, name: "A.md", replacing: nil)
            #expect(try it.store.takeAlong("A.md", it.links) == nil)
            #expect(try it.store.takeAlong("A.md", it.links, saving: Data("Typed".utf8), over: it.opened) == nil)
            #expect(try it.texts(it.new) == ["A.md": "Another"])
            #expect(try it.texts(Self.old) == ["A.md": Self.words])
            #expect(it.queued.isEmpty)
        }
    }

    /// One already there is replaced only by what was typed over it.
    @Test func wordsReplaceTheDocumentTheyWereTypedOver() async throws {
        try await withRecovered { _, _, it in
            _ = try it.store.takeAlong("A.md", it.links, takingOld: false)
            let again = try #require(try it.store.takeAlong("A.md", it.links))
            guard case .recorded(.kept) = again.outcome else { Issue.record("\(again.outcome)"); return }
            #expect(!again.leftOld)
            let taken = try it.store.takeAlong("A.md", it.links, saving: Data("Typed".utf8), over: it.opened)
            // There was no old file by then, and none is left.
            #expect(taken?.leftOld == false)
            #expect(try it.texts(it.new) == ["A.md": "Typed"])
        }
    }

    @Test func aMissingOldDocumentIsSaidApart() async throws {
        try await withRecovered { _, _, it in
            try it.store.remove(writingID: Self.old, name: "A.md")
            #expect { try it.store.takeAlong("A.md", it.links) } throws: {
                ($0 as? CocoaError)?.code == .fileReadNoSuchFile
            }
            #expect(try it.texts(it.new).isEmpty)
            let taken = try it.store.takeAlong("A.md", it.links, saving: Data("Typed".utf8), over: it.opened)
            #expect(taken?.leftOld == false)
            #expect(it.queued.isEmpty)
            #expect(try it.texts(it.new) == ["A.md": "Typed"])
        }
    }

    enum Kept: CaseIterable { case asked, elsewhere, moved, oldBack, newGone, importing }

    /// The document goes to the new ID in each, and the old one is left to
    /// the move, or to the writing that has the old ID.
    @Test(arguments: Kept.allCases)
    func theOldDocumentStays(_ kept: Kept) async throws {
        try await withRecovered { a, _, it in
            var store = it.store
            let token = UUID()
            defer { LampWritingImportHolds.release(token) }
            switch kept {
            case .asked: break
            case .elsewhere:
                store = LampWritingDocumentStore(rootURL: a.root.appendingPathComponent("Documents"))
                try store.write(it.opened, writingID: Self.old, name: "A.md", replacing: nil)
            case .moved:
                try await database(a).write { try $0.execute(sql: "DELETE FROM writing_file_moves") }
            case .oldBack:
                let mine = LampPersonalModule.writing
                try await a.library.savePersonalDevotional(LampDevotional(
                    id: Self.old, moduleID: mine.id, moduleName: mine.name, title: "Dawn", content: "Back"))
            case .newGone:
                try await database(a).write {
                    try $0.execute(sql: "DELETE FROM personal_devotionals WHERE id = ?", arguments: [it.new])
                }
            case .importing:
                LampWritingImportHolds.$item.withValue(token) { LampWritingImportHolds.hold(Self.old, in: it.root) }
            }
            let links = LampDocumentLinks(from: Self.old, to: it.new, inLibraryAt: it.root, documents: store)
            let taken = try store.takeAlong("A.md", links, takingOld: kept != .asked)
            #expect(taken?.leftOld == true)
            #expect(it.queued.isEmpty)
            #expect(try store.documents(writingID: Self.old).map(\.data) == [it.opened])
            #expect(try store.documents(writingID: it.new).map(\.data) == [taken?.data])
        }
    }

    /// One file with both names, or another text there, is no second copy.
    @Test func onlyACopyOfItsOwnIsPlaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent("old.md"), new = folder.appendingPathComponent("new.md")
        let words = Data("Words".utf8)
        func placed() throws -> Bool {
            try LampWritingDocumentStore.placed(old, holding: words, as: words, at: new).placed
        }
        try words.write(to: old)
        #expect(try !placed())
        try FileManager.default.linkItem(at: old, to: new)
        #expect(try !placed())
        try FileManager.default.removeItem(at: new)
        try Data("Others".utf8).write(to: new)
        #expect(try !placed())
        try words.write(to: new)
        #expect(try placed())
    }

    /// Nothing is thrown once the document stands, and no removal is left
    /// queued for a file that stayed, but one queued again meanwhile is.
    @Test(arguments: [false, true], [false, true])
    func aRemovalThatFailsLeavesTheQueueAsItWas(queuedBefore: Bool, queuedSince: Bool) async throws {
        try await withRecovered { a, _, it in
            if queuedBefore {
                try LampSyncRemovedModules.update(inLibraryAt: it.root) { $0.record(Self.path, at: 1_000) }
            }
            let queue = LampSyncRemovedModules.load(fromLibraryAt: it.root)
            let since = LampLibrary.nowMilliseconds() + 60_000
            struct Refused: Error {}
            let during = LockedValue(false)
            let taken = try LampWritingDocumentStore.$beforeRemovingOld.withValue({ _ in
                during.withLock { $0 = LampSyncRemovedModules.load(fromLibraryAt: it.root) != queue }
                if queuedSince {
                    try LampSyncRemovedModules.update(inLibraryAt: it.root) { $0.record(Self.path, at: since) }
                }
                throw Refused()
            }) { try it.store.takeAlong("A.md", it.links) }
            #expect(taken?.leftOld == true)
            // Queued first: a quit after the file went would forget it.
            #expect(during.withLock { $0 })
            if queuedSince {
                #expect(it.queued == [Self.path: since])
            } else {
                #expect(LampSyncRemovedModules.load(fromLibraryAt: it.root) == queue)
            }
            try await pass(a)
            #expect(try it.texts(it.new) == ["A.md": relinked(Self.words, it.new)])
            #expect(try it.texts(Self.old).isEmpty)
        }
    }

    /// The library is busy as the save is recorded and free as the old file
    /// would go, and the recovered writing was deleted on the other Mac. Until
    /// the save is recorded, that deletion can take the new file.
    @Test(arguments: [true, false])
    func anUnrecordedSaveLeavesTheOldDocument(isRecorded: Bool) async throws {
        try await withRecovered { a, b, it in
            try await pass(a, open: { [Self.old] })
            try await pass(b)
            // By a view still open on the old one.
            _ = try it.store.write(
                Data("Written since".utf8), writingID: Self.old, name: "A.md", replacing: it.opened,
                savedBy: .person(writingID: Self.old, inLibraryAt: it.root))
            try #require(try await b.library.deletePersonalDevotional(id: it.new) != nil)
            try await pass(b)
            var configuration = Configuration()
            configuration.allowsUnsafeTransactions = true
            let holder = try DatabaseQueue(
                path: LampLibrary.userDatabaseURL(inLibraryAt: it.root).path, configuration: configuration)
            if !isRecorded { try await holder.writeWithoutTransaction { try $0.execute(sql: "BEGIN IMMEDIATE") } }
            let links = it.links
            let release = LampDocumentPublication.Subscription { change in
                if change.source == .localSave, change.url.path.contains(it.new) {
                    try? holder.writeWithoutTransaction { if $0.isInsideTransaction { try $0.execute(sql: "COMMIT") } }
                }
                return nil
            }
            // After the deletion, whatever the clock says.
            let later = LampLibrary.nowMilliseconds() + 60_000
            let taken = try LampLibrary.$fixedMilliseconds.withValue(later) {
                try it.store.takeAlong("A.md", links, waitingUpTo: isRecorded ? 1 : 0)
            }
            await release.finish()
            #expect(taken?.leftOld == !isRecorded)
            #expect(it.queued.isEmpty == !isRecorded)
            try await settle(a, b)
            let left = try [Self.old, it.new].flatMap { try it.texts($0).values }
            #expect(left.contains("Written since"))
        }
    }

    @Test func aBusyLibraryLeavesTheOldDocument() async throws {
        try await withRecovered { a, _, it in
            let links = it.links
            let taken = try await database(a).write { db in
                try db.execute(sql: "UPDATE writing_file_moves SET new_id = new_id")
                return try it.store.takeAlong("A.md", links, waitingUpTo: 0)
            }
            #expect(taken?.leftOld == true)
            guard case .notRecorded? = taken?.outcome else { Issue.record("\(String(describing: taken))"); return }
            #expect(try it.texts(it.new).count == 1)
        }
    }

    enum Beside: CaseIterable { case anotherCall, itsWords, aMove }

    /// Another call or a move that comes as the old file is about to go waits
    /// for it, and then finds it gone.
    @Test(arguments: Beside.allCases)
    func callsForOneDocumentTakeTurns(_ beside: Beside) async throws {
        try await withRecovered { a, _, it in
            let waits = DispatchSemaphore(value: 0)
            let other = LockedValue<Task<Bool, Error>?>(nil)
            let links = it.links, library = a.library
            let first = try await Task.detached {
                try LampWritingDocumentStore.$beforeRemovingOld.withValue({ _ in
                    let task = Task.detached {
                        try await FileLocks.$onContention.withValue({ _ in waits.signal() }) {
                            switch beside {
                            case .anotherCall:
                                do { return try it.store.takeAlong("A.md", links) != nil } catch CocoaError.fileReadNoSuchFile {
                                    return false
                                }
                            case .itsWords:
                                return try it.store.takeAlong(
                                    "A.md", links, saving: Data("Typed".utf8), over: it.opened) != nil
                            case .aMove:
                                try await library.moveRescuedWritingFiles(device: "Mac")
                                return true
                            }
                        }
                    }
                    other.withLock { $0 = task }
                    waits.wait()
                }) { try it.store.takeAlong("A.md", links) }
            }.value
            #expect(first?.leftOld == false)
            #expect(try await other.withLock { $0 }?.value == (beside != .anotherCall))
            #expect(try it.texts(Self.old).isEmpty)
            #expect(try it.texts(it.new) == ["A.md": beside == .itsWords ? "Typed" : relinked(Self.words, it.new)])
        }
    }

    /// A picture whose name another has at the new ID is given a spare one.
    @Test func theLinksAreThoseAMoveGives() async throws {
        try await withRecovered { a, _, it in
            for (id, byte) in [(Self.old, UInt8(1)), (it.new, 2)] {
                let folder = it.root.appendingPathComponent("Media/Devotionals/\(id)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data([byte]).write(to: folder.appendingPathComponent("sun.png"))
            }
            let links = it.links
            let spare = LampMovedWritingMedia.spareName(for: "sun.png", from: Self.old)
            let there = "The fox. ![Sun](lamp-media://\(it.new)/\(spare))"
            #expect(links.relinked(Self.words) == there)
            #expect(links.relinked(it.opened) == Data(there.utf8))
            #expect(try it.store.takeAlong("A.md", links, takingOld: false)?.leftOld == true)
            try await pass(a)
            // The move knew it, so there is no second one.
            #expect(try it.texts(it.new) == ["A.md": there])
            #expect(try it.texts(Self.old).isEmpty)
        }
    }

    /// The main thread asks for a page's links, so what they rest on is read
    /// as they are made.
    @Test func askingForLinksReadsNothing() async throws {
        try await withRecovered { _, _, it in
            let files = try [Self.old, it.new].map { id in
                let file = it.root.appendingPathComponent("Media/Devotionals/\(id)/sun.png")
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([1]).write(to: file)
                try FileManager.default.setAttributes(
                    [.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: file.path)
                return file
            }
            let links = it.links
            // A look at these now would say they aren't the same picture.
            try Data([2]).write(to: files[0])
            #expect(links.relinked(Self.words) == relinked(Self.words, it.new))
        }
    }

    /// Marks stay with their words, though the library is opened afresh and
    /// nothing has the old text.
    @Test func marksFindADocumentTakenAlong() async throws {
        try await withRecovered { a, _, it in
            let review = LampWritingReview(writingID: Self.old, document: "A.md").markingAssistantChange(
                from: Self.words.replacing("fox", with: "dog"), to: Self.words)
            let reviews = LampWritingReviewStore(rootURL: it.root)
            try reviews.save(review)
            let typed = "A line above.\n\n" + Self.words
            #expect(try it.store.takeAlong("A.md", it.links, saving: Data(typed.utf8), over: it.opened)?.leftOld == false)
            try await LampLibrary(rootURL: it.root, movesWritingFiles: true).moveRescuedWritingFiles(device: "Mac")
            let there = relinked(typed, it.new)
            let marks = try reviews.review(writingID: it.new, document: "A.md").located(in: there)
            #expect(marks.flatMap(\.ranges).map { (there as NSString).substring(with: $0) } == ["fox"])
            #expect(try reviews.reviewed().map(\.writingID) == [it.new])
            #expect(try await journal(a).isEmpty)
        }
    }

    /// A client that moves nothing yet keeps the old path from sync by the
    /// waiting move alone.
    @Test func theOldPathWaitsWhereNothingMovesYet() async throws {
        try await withRecovered(moving: false) { a, _, it in
            #expect(try it.store.takeAlong("A.md", it.links)?.leftOld == false)
            for _ in 0..<2 {
                try await pass(a)
                #expect(try it.texts(Self.old).isEmpty)
                #expect(it.queued[Self.path] != nil)
                #expect(try manifest(a).entry(at: Self.path)?.isMember == true)
            }
            let later = try Client(sharing: a.store, at: a.root)
            for _ in 0..<2 { try await pass(later) }
            #expect(try await journal(a).isEmpty)
            #expect(it.queued.isEmpty)
            #expect(try manifest(a).entry(at: Self.path)?.isMember == false)
            #expect(try it.texts(it.new) == ["A.md": relinked(Self.words, it.new)])
        }
    }

    /// The old path's removal goes to each server that had the file, and to
    /// none that didn't.
    @Test(arguments: [0, 1, 2])
    func theRemovalGoesToTheServersThatHadTheFile(servers: Int) async throws {
        try await withRecovered(synced: servers > 0) { a, _, it in
            if servers == 2 {
                // As one the file was agreed with before.
                try LampSyncRemovedModules.update(inLibraryAt: it.root) {
                    $0.record(Self.path, at: 1_000, for: "https://second.example.com/sync/")
                }
            }
            #expect(try it.store.takeAlong("A.md", it.links)?.leftOld == false)
            let outcome = try await pass(a)
            #expect(outcome.tombstoned.contains(Self.path) == (servers > 0))
            #expect(it.queued.keys.contains(Self.path) == (servers == 2))
            #expect(try it.texts(Self.old).isEmpty)
        }
    }
}
