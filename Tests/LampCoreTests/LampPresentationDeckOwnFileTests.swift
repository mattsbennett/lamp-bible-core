import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// A deck is the ID written inside its file. Its file's name is made from
/// that ID with some characters replaced and the rest cut off, so two decks
/// can be given one name, and a file can be renamed by hand: a name never
/// says whose file it is.
struct LampPresentationDeckOwnFileTests {
    private func library() throws -> (store: LampPresentationDeckStore, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-deck-own-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (vouched(root), root)
    }

    /// Answers from the cache whatever volume the tests run on.
    private func vouched(_ root: URL) -> LampPresentationDeckStore {
        LampPresentationDeckStore(rootURL: root) { try? LampDatabaseFileRevision.identity(of: $0).device }
    }

    private func deck(_ id: String, title: String) -> LampPresentationDeck {
        LampPresentationDeck(
            id: id, title: title, slides: [.init(layout: .title, blocks: [.init(kind: .title, text: title)])]
        )
    }

    private func files(in store: LampPresentationDeckStore) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: store.decksDirectoryURL.path).sorted()
    }

    private static let long = String(repeating: "x", count: 96)

    /// Pairs of IDs the store gives one name.
    static let sharingAName = [["a_b", "a/b"], ["a/b", "a_b"], [long, long + "x"], [long + "x", long]]

    // MARK: - Saving

    @Test(arguments: sharingAName)
    func savingNeverWritesOverAnotherDecksFile(ids: [String]) throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try store.save(deck(ids[0], title: "Good Friday"))
        let before = try Data(contentsOf: url)
        // From the file, then again with the listing's copy of it held.
        for _ in 0..<2 {
            let refusal = #expect(throws: LampPresentationDeckStoreError.self) {
                try store.save(deck(ids[1], title: "Easter Talk"))
            }
            #expect(refusal?.localizedDescription == "“Easter Talk” wasn’t saved. Lamp would keep it in the same file as "
                + "“Good Friday”, which was left as it is.")
            #expect(try Data(contentsOf: url) == before)
            #expect(try store.decks().map(\.id) == [ids[0]])
        }
        #expect(try files(in: store) == [url.lastPathComponent])
    }

    @Test(arguments: ["sunday", "a/b", "caf\u{E9}", String(repeating: "x", count: 97)])
    func savingADeckAgainReplacesIt(id: String) throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        for title in ["First", "Second", "Third"] {
            let url = try store.save(deck(id, title: title))
            #expect(try store.deck(id: id)?.title == title)
            #expect(try files(in: store) == [url.lastPathComponent])
        }
    }

    /// Studio saves an open deck every few seconds. Whose file it is comes
    /// from the listing's copy while the file has not moved, not a read.
    @Test func whoseFileItIsComesFromTheListingWhileItHasNotMoved() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try store.save(deck("a_b", title: "Good Friday"))
        #expect(try store.held(for: "a_b") == .own)
        // What only the cache says.
        let revision = try LampDatabaseFileRevision(url: url)
        LampPresentationDeckCache.shared.remember(
            deck("a/b", title: "Easter Talk"), at: url, revision: revision, on: revision.device
        )
        #expect(try store.held(for: "a/b") == .own)
        // Rewritten, it is read.
        try LampPresentationDeckStore.encodedUnvalidated(deck("a_b", title: "Good Friday 2")).write(to: url)
        #expect(try store.held(for: "a/b") == .another(.init(id: "a_b", title: "Good Friday 2")))
    }

    /// A sync asks whose file each is on every pass, and one from a later
    /// Lamp is never held decoded.
    @Test func whoseFileItIsIsReadOnceWhileTheFileHasNotMoved() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: store.decksDirectoryURL, withIntermediateDirectories: true)
        let url = store.deckFileURL(for: "later")
        try Data(#"{"id":"later","slides":[{"layout":"later"}]}"#.utf8).write(to: url)
        #expect(try store.held(for: "later") == .own)
        let revision = try LampDatabaseFileRevision(url: url)
        #expect(LampPresentationDeckCache.shared.stated(at: url, revision: revision, on: revision.device)?.id == "later")
        try Data(#"{"id":"other","slides":[{"layout":"later"}]}"#.utf8).write(to: url)
        #expect(try store.held(for: "later") == .another(.init(id: "other", title: nil)))
    }

    /// As a full disk stops it, with part of the deck written.
    @Test func aSaveThatFailsLeavesNothingBehind() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: CocoaError.self) {
            try store.save(deck("sunday", title: "Sunday"), beforePlacing: nil) { data, url in
                try data.prefix(data.count / 2).write(to: url)
                throw CocoaError(.fileWriteOutOfSpace)
            }
        }
        #expect(try files(in: store) == [])
    }

    /// Another writer puts its deck in the name once it was seen empty.
    @Test func aDeckThatArrivesDuringASaveIsKept() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let theirs = try LampPresentationDeckStore.encodedUnvalidated(deck("a_b", title: "Good Friday"))
        #expect(throws: LampPresentationDeckStoreError.fileHoldsAnotherDeck(saving: "Easter Talk", holding: "Good Friday")) {
            try store.save(deck("a/b", title: "Easter Talk"), beforePlacing: { try? theirs.write(to: $0) })
        }
        #expect(try Data(contentsOf: store.deckFileURL(for: "a_b")) == theirs)
        // Its own, saved by the other process a moment sooner, is replaced.
        let url = try store.save(deck("a_b", title: "Good Friday 2"), beforePlacing: { _ in })
        try FileManager.default.removeItem(at: url)
        try store.save(deck("a_b", title: "Good Friday 3"), beforePlacing: { try? theirs.write(to: $0) })
        #expect(try store.deck(id: "a_b")?.title == "Good Friday 3")
        #expect(try files(in: store) == ["a_b.lampdeck"])
    }

    /// Nothing can be read from it, so nothing is lost with it, and a deck
    /// whose file was damaged could otherwise never be saved again. A
    /// deletion has no deck in hand to put in its place, and leaves it.
    @Test func aFileThatStatesNoIDIsSavedOverAndNeverDeleted() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try store.save(deck("sunday", title: "Sunday"))
        try Data(#"{"id":"sun"#.utf8).write(to: url)
        let refusal = #expect(throws: LampPresentationDeckStoreError.self) { try store.delete(id: "sunday") }
        #expect(refusal?.localizedDescription
            == "“sunday” wasn’t deleted: Lamp can’t tell which presentation its file holds.")
        #expect(FileManager.default.fileExists(atPath: url.path))
        try store.save(deck("sunday", title: "Sunday"))
        #expect(try store.deck(id: "sunday")?.title == "Sunday")
    }

    // MARK: - Reading and deleting

    @Test(arguments: sharingAName)
    func deletingLeavesAFileThatHoldsAnotherDeck(ids: [String]) throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try store.save(deck(ids[0], title: "Good Friday"))
        let before = try Data(contentsOf: url)
        let refusal = #expect(throws: LampPresentationDeckStoreError.self) { try store.delete(id: ids[1]) }
        #expect(refusal?.localizedDescription
            == "“\(ids[1])” wasn’t deleted: its file holds another presentation, “Good Friday”.")
        #expect((try? Data(contentsOf: url)) == before)
        try store.delete(id: ids[0])
        #expect(try files(in: store) == [])
        // Already gone is what the deletion wanted.
        try store.delete(id: ids[0])
    }

    @Test(arguments: sharingAName)
    func aDeckReadByIDIsThatDeckOrNothing(ids: [String]) throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        try store.save(deck(ids[0], title: "Good Friday"))
        // The first asks the file and the second the cache.
        for _ in 0..<2 {
            #expect(try store.deck(id: ids[1]) == nil)
            #expect(try store.deck(id: ids[0])?.title == "Good Friday")
        }
        let untrusted = LampPresentationDeckStore(rootURL: root) { _ in nil }
        #expect(try untrusted.deck(id: ids[1]) == nil)
    }

    /// A rescued writing's copy of a deck shares its file with no other.
    @Test func aCopiedDecksIDIsItsOwnFilename() {
        let store = LampPresentationDeckStore(rootURL: URL(fileURLWithPath: "/library"))
        let ids = ["a/b", "a_b", "", "deck", "caf\u{E9}", Self.long, Self.long + "x"]
        let copies = ids.map { LampWorkspaceCopies.copiedDeckID($0, to: "writing/1") }
        #expect(Set(copies).count == ids.count)
        for copy in copies {
            #expect(store.deckFileURL(for: copy).lastPathComponent == "\(copy).lampdeck")
        }
    }

    /// One file is kept by a name before the deck's own, and one after.
    @Test func aDeckAndItsCopiesAreListedOnceFromItsOwnFile() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let own = try store.save(deck("easter", title: "Easter"))
        for copy in ["advent.lampdeck", "easter2.lampdeck"] {
            try FileManager.default.copyItem(at: own, to: store.decksDirectoryURL.appendingPathComponent(copy))
        }
        try store.save(deck("easter", title: "Easter, edited"))
        for _ in 0..<2 { #expect(try store.decks().map(\.title) == ["Easter, edited"]) }
        // A deck only in a copy is still shown, or nothing would show it.
        try FileManager.default.removeItem(at: own)
        #expect(try Set(store.decks().map(\.title)) == ["Easter"])
    }

    @Test func aDeckOnlyInAFileNamedByHandIsNotDeletedAndThatIsSaid() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let own = try store.save(deck("a/b", title: "Easter Talk"))
        let renamed = store.decksDirectoryURL.appendingPathComponent("Easter.lampdeck")
        try FileManager.default.moveItem(at: own, to: renamed)
        var refusal = #expect(throws: LampPresentationDeckStoreError.self) { try store.delete(id: "a/b") }
        #expect(refusal?.localizedDescription == "“Easter Talk” wasn’t deleted: it’s in “Easter.lampdeck”, "
            + "a file that was copied or renamed by hand. Delete that file to remove it.")
        // Its own name taken by another deck, both called the same.
        try store.save(deck("a_b", title: "Easter Talk"))
        refusal = #expect(throws: LampPresentationDeckStoreError.self) { try store.delete(id: "a/b") }
        #expect(refusal?.localizedDescription
            == "“Easter Talk (a/b)” wasn’t deleted: its file holds another presentation, “Easter Talk (a_b)”.")
        refusal = #expect(throws: LampPresentationDeckStoreError.self) { try store.save(deck("a/b", title: "Easter Talk")) }
        #expect(refusal?.localizedDescription == "“Easter Talk (a/b)” wasn’t saved. Lamp would keep it in the same file as "
            + "“Easter Talk (a_b)”, which was left as it is.")
        #expect(try files(in: store) == ["Easter.lampdeck", "a_b.lampdeck"])
    }

    /// The record goes to every device, so a deck this one keeps is never in
    /// it: not one another deck's file stands for, nor one in a file named by
    /// hand, nor one whose file couldn't be removed.
    @Test func aDeckThatIsNotDeletedIsNotRecordedAsDeleted() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        func recorded() throws -> [String: Date] { try LampPresentationDeckSync.deletions(in: root).deletedAt }
        let earlier = Date(timeIntervalSince1970: 1_000), now = Date(timeIntervalSince1970: 2_000)
        let own = try store.save(deck("a/b", title: "Easter Talk"))
        try FileManager.default.moveItem(at: own, to: store.decksDirectoryURL.appendingPathComponent("Easter.lampdeck"))
        #expect(throws: LampPresentationDeckStoreError.inAnotherFile("Easter Talk", filename: "Easter.lampdeck")) {
            try store.deleteEverywhere(id: "a/b", at: now)
        }
        try store.save(deck("a_b", title: "Good Friday"))
        #expect(throws: LampPresentationDeckStoreError.notDeleted("Easter Talk", holding: "Good Friday")) {
            try store.deleteEverywhere(id: "a/b", at: now)
        }
        #expect(try recorded() == [:])
        for before in [nil, earlier] {
            if let before { try LampPresentationDeckSync.recordDeletion(of: "a_b", in: root, at: before) }
            #expect(throws: CocoaError.self) {
                try store.deleteEverywhere(id: "a_b", at: now) { _ in throw CocoaError(.fileWriteNoPermission) }
            }
            #expect(try recorded() == (before.map { ["a_b": $0] } ?? [:]))
        }
        #expect(try store.deck(id: "a_b")?.title == "Good Friday")
    }

    /// A stop between the record and the removal leaves a file the next pass
    /// removes. The other way about, another device's copy would come back.
    @Test func aDeletionIsRecordedBeforeTheFileGoes() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try store.save(deck("sunday", title: "Sunday")), now = Date().addingTimeInterval(60)
        // Stopped here.
        var recorded: [String: Date]?, removed: String?
        try store.deleteEverywhere(id: "sunday", at: now) { file in
            recorded = try LampPresentationDeckSync.deletions(in: root).deletedAt
            removed = file.lastPathComponent
        }
        #expect(recorded == ["sunday": now] && removed == url.lastPathComponent)
        #expect(try LampPresentationDeckSync.applyDeletions(.init(), in: root) == ["sunday"])
        #expect(!FileManager.default.fileExists(atPath: url.path))
        // Gone already, it's recorded for the copies elsewhere.
        try store.deleteEverywhere(id: "monday", at: now)
        #expect(try LampPresentationDeckSync.deletions(in: root).deletedAt == ["sunday": now, "monday": now])
        let real = try store.save(deck("friday", title: "Friday"))
        try store.deleteEverywhere(id: "friday")
        #expect(!FileManager.default.fileExists(atPath: real.path))
    }

    // MARK: - Deletions from elsewhere

    /// Its deck deleted on another device, a version kept beside it stays,
    /// and so do the pictures it shows.
    @Test func aKeptVersionOutlivesItsDecksDeletion() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        func showing(_ picture: String) -> LampPresentationDeck {
            var shown = deck("sunday", title: picture)
            shown.slides[0].blocks.append(.init(kind: .image, assetPath: "Assets/\(picture)", altText: "A picture"))
            return shown
        }
        try FileManager.default.createDirectory(at: store.assetsDirectoryURL, withIntermediateDirectories: true)
        for name in ["theirs.png", "mine.png"] {
            try Data(name.utf8).write(to: store.assetsDirectoryURL.appendingPathComponent(name))
        }
        try store.save(showing("theirs.png"))
        try #require(try store.save(showing("mine.png"), madeFrom: nil) == ["sunday.lampdeck.kept"])
        let kept = store.decksDirectoryURL.appendingPathComponent("sunday.lampdeck.kept"), words = try Data(contentsOf: kept)

        var elsewhere = LampPresentationDeckDeletionLedger()
        elsewhere.record("sunday", at: Date().addingTimeInterval(60))
        #expect(try LampPresentationDeckSync.applyDeletions(elsewhere, in: root) == ["sunday"])
        try store.pruneUnreferencedAssets()
        #expect(try store.decks() == [])
        #expect(try Data(contentsOf: kept) == words)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.assetsDirectoryURL.path) == ["theirs.png"])
    }

    /// The copy still names a writing its deck has since left.
    @Test func aCopyMadeByHandDoesNotTakeItsDeckWithADeletedWriting() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        var easter = deck("easter", title: "Easter")
        easter.source = .init(kind: .writing, id: "talk")
        let own = try store.save(easter)
        try FileManager.default.copyItem(at: own, to: store.decksDirectoryURL.appendingPathComponent("easter2.lampdeck"))
        easter.source = nil
        try store.save(easter)
        for file in try files(in: store) {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_000)],
                ofItemAtPath: store.decksDirectoryURL.appendingPathComponent(file).path
            )
        }
        var writings = LampPersonalDeletionLedger()
        writings.recordDeletion(.devotional, "talk", at: 2_000_000)
        let swept = try LampPresentationDeckSync.removeDecksOfDeletedWritings(
            sweep: .init(rows: ([], [], []), inUse: []), deletedWritings: writings, in: root, fileManager: .default,
            keeps: .init(held: [], ledger: writings), log: { _, _, _ in }, afterRemovingDecks: {}
        )
        #expect(swept.removed == [])
        #expect(try LampPresentationDeckSync.deletions(in: root).isEmpty)
        #expect(try files(in: store) == ["easter.lampdeck", "easter2.lampdeck"])
    }

    /// A deck kept with its writing is dated past the write the manifest
    /// holds, which is at the path of the deck's file. Its ID gives another.
    @Test(arguments: ["a b", "a/b", "sunday"])
    func aKeptDecksDateIsReadWhereItIsPublished(id: String) throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        var kept = deck(id, title: "Easter Talk")
        kept.source = .init(kind: .writing, id: "talk")
        let url = try store.save(kept)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: url.path
        )
        var writings = LampPersonalDeletionLedger()
        writings.recordDeletion(.devotional, "talk", at: 2_000_000)
        // Published after its writing was deleted, then swept elsewhere at
        // the first moment that covers that write.
        let manifest = try LampSyncLibraryManifest().recordingWrite(
            "Workspaces/Presentations/\(url.lastPathComponent)", revision: "r", replacing: nil, at: 3_000_000
        )
        let removed = try LampPresentationDeckSync.applyDeletions(
            .init(deletedAt: [id: Date(timeIntervalSince1970: 3_000.001)]), in: root, fileManager: .default,
            keeping: nil, keeps: .init(held: ["talk"], ledger: writings), manifest: manifest
        )
        #expect(removed == [])
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - A backup

    private func backup(_ decks: [(name: String, deck: LampPresentationDeck)], at seconds: TimeInterval, in root: URL) throws -> URL {
        let backup = root.appendingPathComponent("backup-\(UUID().uuidString)", isDirectory: true)
        let folder = backup.appendingPathComponent(LampPresentationDeckPortableLayout.directoryPath, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, deck) in decks {
            let url = folder.appendingPathComponent(name)
            try LampPresentationDeckStore.encodedUnvalidated(deck).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path
            )
        }
        return backup
    }

    @Test func aRestoredDeckNeverReplacesAnotherDecksFile() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let mine = try store.save(deck("a_b", title: "Good Friday"))
        let before = try Data(contentsOf: mine)
        // Under its own name here, and under one made up for it by hand.
        for name in ["a_b.lampdeck", "easter.lampdeck"] {
            let backup = try backup([(name, deck("a/b", title: "Easter Talk"))], at: 4_000_000_000, in: root)
            let leftOut = try LampPresentationDeckSync.importDecks(from: backup, into: root)
            #expect(leftOut == [.fileHoldsAnotherDeck(saving: "Easter Talk", holding: "Good Friday")])
            #expect(try Data(contentsOf: mine) == before)
            #expect(try files(in: store) == ["a_b.lampdeck"])
        }
    }

    @Test func aRestoredDeckGoesToItsOwnName() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        try store.save(deck("advent", title: "Advent"))
        let backup = try backup([("advent.lampdeck", deck("easter", title: "Easter"))], at: 4_000_000_000, in: root)
        #expect(try LampPresentationDeckSync.importDecks(from: backup, into: root) == [])
        #expect(try files(in: store) == ["advent.lampdeck", "easter.lampdeck"])
        #expect(try store.deck(id: "easter")?.title == "Easter")
        #expect(try store.deck(id: "advent")?.title == "Advent")
    }

    /// A deletion that names a deck takes its own file only, by either road.
    @Test func aDeletionLeavesACopyMadeByHand() throws {
        let (store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try store.save(deck("sunday", title: "Sunday"))
        // One listed before it and one after.
        let copies = ["sunday copy.lampdeck", "sunday2.lampdeck"]
        for copy in copies {
            try FileManager.default.copyItem(at: file, to: store.decksDirectoryURL.appendingPathComponent(copy))
        }
        let gone = LampPresentationDeckDeletionLedger(deletedAt: ["sunday": Date(timeIntervalSince1970: 4_000_000_000)])
        #expect(try LampPresentationDeckSync.applyDeletions(gone, in: root) == ["sunday"])
        #expect(try Set(files(in: store)).isSuperset(of: copies))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let backup = try backup([], at: 0, in: root)
        #expect(try LampPresentationDeckSync.importDecks(from: backup, into: root) == [])
        #expect(try Set(files(in: store)).isSuperset(of: copies))
    }
}
