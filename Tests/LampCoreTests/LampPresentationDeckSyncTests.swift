import Foundation
import LampCore
import LampModuleKit
import Testing

struct LampPresentationDeckSyncTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-deck-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func library(_ name: String, in root: URL) throws -> URL {
        let library = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        return library
    }

    @discardableResult
    private func save(_ deck: LampPresentationDeck, in library: URL, at offset: TimeInterval) throws -> URL {
        let url = try LampPresentationDeckStore(rootURL: library).save(deck)
        try FileManager.default.setAttributes(
            [.modificationDate: base.addingTimeInterval(offset)],
            ofItemAtPath: url.path
        )
        return url
    }

    private func titles(in library: URL) throws -> [String] {
        try LampPresentationDeckStore(rootURL: library).decks().map(\.title)
    }

    /// Publishes one Mac's library and pulls it into another's, through a real
    /// sync archive, as a sync does.
    private func sync(from source: URL, to destination: URL, in root: URL) async throws {
        let outgoing = root.appendingPathComponent("outgoing-\(UUID().uuidString)", isDirectory: true)
        try await LampWorkspaceSync.exportPortableWorkspaces(from: source, to: outgoing, installID: "mac")
        let archive = try LampSyncArchive.decode(
            compressedData: LampSyncArchive.create(from: outgoing).compressedData()
        )
        let incoming = root.appendingPathComponent("incoming-\(UUID().uuidString)", isDirectory: true)
        try archive.extract(to: incoming)
        try await LampWorkspaceSync.importPortableWorkspaces(from: incoming, into: destination)
    }

    @Test func aDeckBuiltOnOneMacAppearsOnTheOther() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = try library("Mac A", in: root), macB = try library("Mac B", in: root)
        let deck = LampPresentationDeck.starter(title: "Psalm 23")
        try save(deck, in: macA, at: 0)

        try await sync(from: macA, to: macB, in: root)

        #expect(try LampPresentationDeckStore(rootURL: macB).deck(id: deck.id) == deck)
    }

    @Test func theMostRecentlySavedCopyWins() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = try library("Mac A", in: root), macB = try library("Mac B", in: root)
        var deck = LampPresentationDeck.starter(title: "Draft")
        try save(deck, in: macA, at: 0)
        try await sync(from: macA, to: macB, in: root)

        deck.title = "Edited on Mac B"
        try save(deck, in: macB, at: 60)
        deck.title = "Older edit on Mac A"
        try save(deck, in: macA, at: 30)

        try await sync(from: macA, to: macB, in: root)
        #expect(try titles(in: macB) == ["Edited on Mac B"])
        try await sync(from: macB, to: macA, in: root)
        #expect(try titles(in: macA) == ["Edited on Mac B"])
    }

    @Test func aDeletionReachesTheOtherMac() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = try library("Mac A", in: root), macB = try library("Mac B", in: root)
        let kept = LampPresentationDeck.starter(title: "Kept")
        let removed = LampPresentationDeck.starter(title: "Removed")
        try save(kept, in: macA, at: 0)
        try save(removed, in: macA, at: 0)
        try await sync(from: macA, to: macB, in: root)
        #expect(try titles(in: macB) == ["Kept", "Removed"])

        try LampPresentationDeckSync.recordDeletion(of: removed.id, in: macA, at: base.addingTimeInterval(10))
        try LampPresentationDeckStore(rootURL: macA).delete(id: removed.id)
        try await sync(from: macA, to: macB, in: root)

        #expect(try titles(in: macB) == ["Kept"])
    }

    @Test func anOlderCopyCannotBringADeletedDeckBack() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = try library("Mac A", in: root), macB = try library("Mac B", in: root)
        let deck = LampPresentationDeck.starter(title: "Removed")
        try save(deck, in: macA, at: 0)
        try await sync(from: macA, to: macB, in: root)

        // Deleted on Mac A, then Mac B — which still has it — publishes first.
        try LampPresentationDeckSync.recordDeletion(of: deck.id, in: macA, at: base.addingTimeInterval(10))
        try LampPresentationDeckStore(rootURL: macA).delete(id: deck.id)
        try await sync(from: macB, to: macA, in: root)

        #expect(try titles(in: macA).isEmpty)
    }

    @Test func aDeckEditedAfterItsDeletionIsKept() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = try library("Mac A", in: root), macB = try library("Mac B", in: root)
        var deck = LampPresentationDeck.starter(title: "Draft")
        try save(deck, in: macA, at: 0)
        try await sync(from: macA, to: macB, in: root)

        try LampPresentationDeckSync.recordDeletion(of: deck.id, in: macA, at: base.addingTimeInterval(10))
        try LampPresentationDeckStore(rootURL: macA).delete(id: deck.id)
        deck.title = "Still wanted"
        try save(deck, in: macB, at: 20)

        try await sync(from: macA, to: macB, in: root)
        #expect(try titles(in: macB) == ["Still wanted"])
        try await sync(from: macB, to: macA, in: root)
        #expect(try titles(in: macA) == ["Still wanted"])
    }

    @Test func deletionsAreRememberedAcrossLaterSyncs() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = try library("Mac A", in: root), macB = try library("Mac B", in: root)
        let macC = try library("Mac C", in: root)
        let deck = LampPresentationDeck.starter(title: "Removed")
        try save(deck, in: macA, at: 0)
        try await sync(from: macA, to: macC, in: root)

        try LampPresentationDeckSync.recordDeletion(of: deck.id, in: macA, at: base.addingTimeInterval(10))
        try LampPresentationDeckStore(rootURL: macA).delete(id: deck.id)
        // Mac B learns of the deletion, then passes it on to Mac C.
        try await sync(from: macA, to: macB, in: root)
        try await sync(from: macB, to: macC, in: root)

        #expect(try titles(in: macC).isEmpty)
    }

    @Test func unreadableOrMisplacedDecksAreLeftOut() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = try library("Mac A", in: root)
        let decks = LampPresentationDeckStore(rootURL: macA).decksDirectoryURL
        try FileManager.default.createDirectory(at: decks, withIntermediateDirectories: true)
        try Data("not a deck".utf8).write(to: decks.appendingPathComponent("broken.lampdeck"))
        try save(LampPresentationDeck.starter(title: "Good"), in: macA, at: 0)

        let outgoing = root.appendingPathComponent("outgoing", isDirectory: true)
        try await LampWorkspaceSync.exportPortableWorkspaces(from: macA, to: outgoing, installID: "mac")
        let paths = try LampSyncArchive.create(from: outgoing).entries.map(\.path)

        #expect(paths.filter { $0.hasSuffix(".lampdeck") }.count == 1)
        #expect(!paths.contains { $0.hasSuffix("broken.lampdeck") })
    }

    @Test func importedDecksStayInsideTheLibrary() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macB = try library("Mac B", in: root)
        let incoming = root.appendingPathComponent("incoming/Workspaces/Presentations", isDirectory: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let deck = LampPresentationDeck.starter(title: "Linked")
        let data = try LampPresentationDeckStore(rootURL: macB).encoded(deck)
        // A link standing in for a deck must not be followed out of the backup.
        let outside = root.appendingPathComponent("outside.lampdeck")
        try data.write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: incoming.appendingPathComponent("linked.lampdeck"),
            withDestinationURL: outside
        )

        try LampPresentationDeckSync.importDecks(from: root.appendingPathComponent("incoming"), into: macB)

        #expect(try titles(in: macB).isEmpty)
    }
    /// A pass applies the other device's record of deleted decks every time
    /// it runs, and an unchanged one is not written back.
    ///
    /// The write itself was harmless; its date was not. Anything that reads
    /// the library to see whether this Mac has work to publish would find
    /// this file newly written after every pass, and publish again
    /// (`LampSyncLocalWork`).
    @Test func applyingAnUnchangedRecordOfDeletedDecksWritesNothing() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try library("mac", in: root)
        try LampPresentationDeckSync.recordDeletion(of: "easter", in: library, at: base)
        let ledger = library
            .appendingPathComponent(LampPresentationDeckStore.directoryName, isDirectory: true)
            .appendingPathComponent(LampPresentationDeckSync.deletionsFilename)
        try FileManager.default.setAttributes(
            [.modificationDate: base], ofItemAtPath: ledger.path
        )

        let incoming = try LampPresentationDeckSync.deletions(in: library)
        _ = try LampPresentationDeckSync.applyDeletions(incoming, in: library)

        let written = try FileManager.default.attributesOfItem(atPath: ledger.path)[.modificationDate] as? Date
        #expect(written == base, "an unchanged ledger was rewritten")
        // And the record itself is intact, which is what the write was for.
        #expect(try LampPresentationDeckSync.deletions(in: library).deletedAt.keys.sorted() == ["easter"])
    }

    /// One that has moved is written, because from then on this is what every
    /// device reads.
    @Test func applyingAnewDeckDeletionIsWrittenDown() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try library("mac", in: root)

        var incoming = LampPresentationDeckDeletionLedger()
        incoming.record("christmas", at: base)
        _ = try LampPresentationDeckSync.applyDeletions(incoming, in: library)

        #expect(try LampPresentationDeckSync.deletions(in: library).deletedAt.keys.sorted() == ["christmas"])
    }

    /// Runs `during` once, as the first deck goes or, for a backup, as the
    /// first deck comes in.
    private final class Meanwhile: FileManager {
        var during: (() throws -> Void)?
        private func run() throws {
            guard let during else { return }
            self.during = nil
            try during()
        }
        override func removeItem(at url: URL) throws {
            try run()
            try super.removeItem(at: url)
        }
        override func setAttributes(_ attributes: [FileAttributeKey: Any], ofItemAtPath path: String) throws {
            try run()
            try super.setAttributes(attributes, ofItemAtPath: path)
        }
    }

    /// While another device's deletion is carried out, or a backup taken in.
    @Test(arguments: [false, true]) func aDeckDeletedMeanwhileStaysDeleted(byABackup: Bool) throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try library("mac", in: root)
        for id in ["christmas", "easter"] { _ = try save(starter(id: id), in: library, at: 0) }
        let files = Meanwhile(), mine = base.addingTimeInterval(20)
        files.during = {
            try LampPresentationDeckSync.recordDeletion(of: "easter", in: library, at: mine)
            try LampPresentationDeckStore(rootURL: library).delete(id: "easter")
        }
        let theirs = base.addingTimeInterval(10)
        if byABackup {
            let other = try self.library("other", in: root), backup = root.appendingPathComponent("backup")
            _ = try save(starter(id: "advent"), in: other, at: 0)
            try LampPresentationDeckSync.recordDeletion(of: "christmas", in: other, at: theirs)
            try LampPresentationDeckSync.exportDecks(from: other, to: backup)
            _ = try LampPresentationDeckSync.importDecks(from: backup, into: library, fileManager: files)
        } else {
            _ = try LampPresentationDeckSync.applyDeletions(
                .init(deletedAt: ["christmas": theirs]), in: library, fileManager: files
            )
        }
        #expect(files.during == nil)
        #expect(try LampPresentationDeckSync.deletions(in: library).deletedAt == ["christmas": theirs, "easter": mine])
        #expect(try LampPresentationDeckStore(rootURL: library).decks().map(\.id) == (byABackup ? ["advent"] : []))
    }

    /// Weighed with the rest, before any of them went. Saved after its
    /// deletion, it is the newer change.
    @Test(arguments: [false, true]) func aDeckSavedMeanwhileStays(byABackup: Bool) throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try library("mac", in: root)
        for id in ["christmas", "easter"] { _ = try save(starter(id: id), in: library, at: 0) }
        let files = Meanwhile(), theirs = base.addingTimeInterval(10)
        var mine = starter(id: "easter")
        mine.title = "Saved since"
        files.during = { _ = try self.save(mine, in: library, at: 20) }
        let gone = LampPresentationDeckDeletionLedger(deletedAt: ["christmas": theirs, "easter": theirs])
        if byABackup {
            let other = try self.library("other", in: root), backup = root.appendingPathComponent("backup")
            _ = try save(starter(id: "advent"), in: other, at: 0)
            for (id, date) in gone.deletedAt { try LampPresentationDeckSync.recordDeletion(of: id, in: other, at: date) }
            try LampPresentationDeckSync.exportDecks(from: other, to: backup)
            #expect(try LampPresentationDeckSync.importDecks(from: backup, into: library, fileManager: files).isEmpty)
        } else {
            #expect(try LampPresentationDeckSync.applyDeletions(gone, in: library, fileManager: files) == ["christmas"])
        }
        #expect(files.during == nil)
        #expect(try LampPresentationDeckStore(rootURL: library).decks().filter { $0.id != "advent" } == [mine])
        #expect(try FileManager.default.contentsOfDirectory(
            atPath: LampPresentationDeckSync.decksDirectory(in: library).path
        ).sorted() == (byABackup ? ["advent.lampdeck"] : []) + ["deleted-decks.json", "easter.lampdeck"])
    }

    enum Since: CaseIterable { case savedLater, savedEarlier, deleted, new }

    /// The backup's copy was weighed against what was here before, so it is
    /// weighed again: the later save has the file, and a deletion stands.
    @Test(arguments: Since.allCases) func aRestoredDeckIsWeighedAgainstWhatWasSavedSince(_ since: Since) throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try library("mac", in: root), other = try self.library("other", in: root)
        let backup = root.appendingPathComponent("backup")
        if since != .new { _ = try save(starter(id: "easter"), in: library, at: 0) }
        var theirs = starter(id: "easter"), mine = theirs
        (theirs.title, mine.title) = ("Restored", "Saved since")
        _ = try save(starter(id: "advent"), in: other, at: 5)
        let restored = try save(theirs, in: other, at: 10)
        try LampPresentationDeckSync.exportDecks(from: other, to: backup)
        let files = Meanwhile()
        // As the first of the two goes in.
        files.during = {
            if since == .deleted {
                try LampPresentationDeckSync.recordDeletion(of: "easter", in: library, at: self.base.addingTimeInterval(20))
                try LampPresentationDeckStore(rootURL: library).delete(id: "easter")
            } else {
                _ = try self.save(mine, in: library, at: since == .savedEarlier ? 5 : 20)
            }
        }
        #expect(try LampPresentationDeckSync.importDecks(from: backup, into: library, fileManager: files).isEmpty)
        #expect(files.during == nil)
        let expected: LampPresentationDeck? = switch since {
        case .savedLater, .new: mine
        case .savedEarlier: theirs
        case .deleted: nil
        }
        let store = LampPresentationDeckStore(rootURL: library)
        #expect(try store.deck(id: "easter") == expected && store.deck(id: "advent") != nil)
        if since == .savedEarlier {
            #expect(try LampFileModification.date(of: store.deckFileURL(for: "easter")) == LampFileModification.date(of: restored))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.decksDirectoryURL.path).allSatisfy {
            ["advent.lampdeck", "easter.lampdeck", "deleted-decks.json"].contains($0)
        })
    }

    // MARK: - Deleting a deck from a mirror

    private final class Refusing: FileManager {
        override func removeItem(at url: URL) throws { throw CocoaError(.fileWriteNoPermission) }
    }

    /// Refuses the step that comes before writing a record.
    private final class Unwritable: FileManager {
        override func createDirectory(
            at url: URL, withIntermediateDirectories createIntermediates: Bool,
            attributes: [FileAttributeKey: Any]? = nil
        ) throws { throw CocoaError(.fileWriteOutOfSpace) }
    }

    private typealias Refusal = LampPresentationDeckSync.MirrorDeletionRefusal

    private let server = "webdav:https://dav.example.com/sync"
    private var later: Date { base.addingTimeInterval(60) }

    private func starter(id: String) -> LampPresentationDeck {
        var deck = LampPresentationDeck.starter(title: "Psalm 23")
        deck.id = id
        return deck
    }

    private func place(_ contents: String, named name: String, in root: URL) throws -> URL {
        let folder = LampPresentationDeckSync.decksDirectory(in: root)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(name).lampdeck")
        try Data(contents.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: base], ofItemAtPath: url.path)
        return url
    }

    private func stored(in root: URL) throws -> [String: Data] {
        let folder = LampPresentationDeckSync.decksDirectory(in: root)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return Dictionary(uniqueKeysWithValues: try names.map {
            ($0, try Data(contentsOf: folder.appendingPathComponent($0)))
        })
    }

    private func record(in root: URL) throws -> URL {
        let name = try #require(try stored(in: root).keys.first { $0.hasSuffix(".json") })
        return LampPresentationDeckSync.decksDirectory(in: root).appendingPathComponent(name)
    }

    @Test func deletingRecordsBeforeRemoving() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try save(starter(id: "sunday"), in: root, at: 0)
        #expect(throws: CocoaError.self) {
            try LampPresentationDeckSync.deleteDeck(
                "sunday", in: root, mirroring: server, at: later, fileManager: Refusing()
            )
        }
        #expect(FileManager.default.fileExists(atPath: file.path))
        let recorded = try LampPresentationDeckSync.deletions(in: root, mirroring: server)
        #expect(recorded.deletedAt == ["sunday": later])

        #expect(try LampPresentationDeckSync.finishDeletions(in: root, mirroring: server) == ["sunday"])
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try LampPresentationDeckSync.deletions(in: root, mirroring: server) == recorded)
        #expect(try LampPresentationDeckSync.finishDeletions(in: root, mirroring: server) == [])
    }

    @Test func aDeckStaysWhenItsDeletionCannotBeRecorded() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try save(starter(id: "sunday"), in: root, at: 0)
        #expect(throws: CocoaError.self) {
            try LampPresentationDeckSync.deleteDeck(
                "sunday", in: root, mirroring: server, at: later, fileManager: Unwritable()
            )
        }
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// Damaged, and a later version's.
    @Test(arguments: [#"{"formatVersion":1,"deletedAt":{"easter":"#, #"{"formatVersion":2,"deletedAt":{"easter":1}}"#])
    func aRecordThatCannotBeReadIsNotReplaced(contents: String) throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try save(starter(id: "easter"), in: root, at: 0)
        try #require(try LampPresentationDeckSync.deleteDeck("easter", in: root, mirroring: server, at: later))
        try Data(contents.utf8).write(to: record(in: root))
        try save(starter(id: "sunday"), in: root, at: 0)
        let before = try stored(in: root)
        #expect(throws: Refusal.unreadableRecord) {
            try LampPresentationDeckSync.deleteDeck("sunday", in: root, mirroring: server, at: later)
        }
        #expect(try stored(in: root) == before)

        let file = try record(in: root), elsewhere = root.appendingPathComponent("elsewhere.json")
        try LampPresentationDeckDeletionLedger().encoded().write(to: elsewhere)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
        #expect(throws: Refusal.unreadableRecord) {
            try LampPresentationDeckSync.deleteDeck("sunday", in: root, mirroring: server, at: later)
        }
    }

    @Test(arguments: ["a/b", "a_b", "caf\u{E9}", "cafe\u{301}", String(repeating: "x", count: 96), "deck"])
    func anIDThatIsNotOrdinaryIsRefused(id: String) throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try save(starter(id: id), in: root, at: 0)
        let before = try stored(in: root)
        #expect(!LampPresentationDeckSync.mirrorCanDelete(id))
        #expect(throws: Refusal.unsupportedID) {
            try LampPresentationDeckSync.deleteDeck(id, in: root, mirroring: server, at: later)
        }
        #expect(try stored(in: root) == before)
    }

    @Test func noOtherIDIsStoredUnderAnOrdinaryName() {
        let store = LampPresentationDeckStore(rootURL: URL(fileURLWithPath: "/library"))
        let long = (94...98).map { String(repeating: "x", count: $0) }
        let ids = ["", "deck", "Deck", "a", "-", "a-b", "a_b", "a/b", "a.b", "a b", "a\u{301}b", "\u{E9}", "e", "\u{FF41}"]
            + ["0FAF4E83-1C2D-4E5F-8A9B-0C1D2E3F4A5B"] + long + long.map { $0 + "/" }
        let names = Dictionary(grouping: ids) { Data(store.deckFileURL(for: $0).lastPathComponent.utf8) }
        for (name, ids) in names where ids.contains(where: LampPresentationDeckSync.mirrorCanDelete) {
            #expect(ids.count == 1, "\(ids)")
            #expect(name == Data("\(ids[0]).lampdeck".utf8))
        }
        #expect(ids.filter(LampPresentationDeckSync.mirrorCanDelete).count == 8)
    }

    @Test func aFileHoldingAnotherDeckIsLeft() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for contents in [#"{"id":"Easter"}"#, #"{"title":"No ID"}"#, #"{"id":"east"#] {
            let file = try place(contents, named: "easter", in: root)
            #expect(throws: Refusal.unconfirmedFile) {
                try LampPresentationDeckSync.deleteDeck("easter", in: root, mirroring: server, at: later)
            }
            #expect(try stored(in: root) == [file.lastPathComponent: Data(contents.utf8)])
        }
        // A link is not the deck, whatever it leads to.
        let real = try place(#"{"id":"easter"}"#, named: "real", in: root)
        let link = real.deletingLastPathComponent().appendingPathComponent("easter.lampdeck")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(throws: Refusal.unconfirmedFile) {
            try LampPresentationDeckSync.deleteDeck("easter", in: root, mirroring: server, at: later)
        }
        try FileManager.default.removeItem(at: link)
        // Slides from a later version say nothing against its ID.
        _ = try place(#"{"id":"easter","slides":[{"layout":"later"}]}"#, named: "easter", in: root)
        #expect(try LampPresentationDeckSync.deleteDeck("easter", in: root, mirroring: server, at: later))
        let other = try place(#"{"id":"Easter"}"#, named: "easter", in: root)
        #expect(try LampPresentationDeckSync.finishDeletions(in: root, mirroring: server) == [])
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func aFolderThatIsALinkIsLeft() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try save(starter(id: "easter"), in: root, at: 0)
        let easter = try stored(in: root)
        #expect(try LampPresentationDeckSync.deleteDeck("easter", in: root, mirroring: server, at: later))
        // Back as a stop before its removal leaves it, with a deck nothing has deleted.
        try save(starter(id: "easter"), in: root, at: 0)
        try save(starter(id: "sunday"), in: root, at: 0)
        let folder = LampPresentationDeckSync.decksDirectory(in: root)
        let elsewhere = root.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
        let before = try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).sorted()
        try #require(before.count == easter.count + 2)
        #expect(try LampPresentationDeckSync.deletions(in: root, mirroring: server).isEmpty)

        #expect(throws: Refusal.unconfirmedFile) {
            try LampPresentationDeckSync.deleteDeck("sunday", in: root, mirroring: server, at: later)
        }
        #expect(try LampPresentationDeckSync.finishDeletions(in: root, mirroring: server) == [])
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).sorted() == before)
    }

    @Test func aDeckDatedAfterNowIsRefused() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try save(starter(id: "sunday"), in: root, at: 3_600)
        let before = try stored(in: root)
        #expect(throws: Refusal.datedAhead) {
            try LampPresentationDeckSync.deleteDeck("sunday", in: root, mirroring: server, at: later)
        }
        #expect(try stored(in: root) == before)
    }

    @Test func aDeckWithNoFileRecordsNothing() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try !LampPresentationDeckSync.deleteDeck("sunday", in: root, mirroring: server, at: later))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func finishingTakesOnlyTheFileNamedForTheID() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for id in ["sunday", "a_b"] { try save(starter(id: id), in: root, at: 0) }
        _ = try place(#"{"id":"sunday"}"#, named: "renamed", in: root)
        #expect(throws: CocoaError.self) {
            try LampPresentationDeckSync.deleteDeck("sunday", in: root, mirroring: server, at: later, fileManager: Refusing())
        }
        try LampPresentationDeckDeletionLedger(deletedAt: ["sunday": later, "a_b": later]).encoded().write(to: record(in: root))
        #expect(try LampPresentationDeckSync.finishDeletions(in: root, mirroring: server) == ["sunday"])
        #expect(try stored(in: root).keys.filter { $0.hasSuffix(".lampdeck") }.sorted() == ["a_b.lampdeck", "renamed.lampdeck"])
    }

    @Test func aDeckSavedAgainAfterItsDeletionStays() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try save(starter(id: "sunday"), in: root, at: 0)
        try #require(try LampPresentationDeckSync.deleteDeck("sunday", in: root, mirroring: server, at: later))
        let again = try save(starter(id: "sunday"), in: root, at: 61)
        #expect(try LampPresentationDeckSync.finishDeletions(in: root, mirroring: server) == [])
        #expect(FileManager.default.fileExists(atPath: again.path))
    }

    @Test func aMirrorsDeletionsAreKeptApartByServer() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        // Two sources that Swift strings would call one.
        let composed = "\(server)/caf\u{E9}", decomposed = "\(server)/cafe\u{301}"
        try save(starter(id: "sunday"), in: root, at: 0)
        try #require(try LampPresentationDeckSync.deleteDeck("sunday", in: root, mirroring: composed, at: later))
        #expect(try LampPresentationDeckSync.deletions(in: root, mirroring: composed).deletedAt.count == 1)
        for other in [decomposed, server] {
            #expect(try LampPresentationDeckSync.deletions(in: root, mirroring: other).isEmpty)
        }
        #expect(try LampPresentationDeckSync.deletions(in: root).isEmpty)
    }

    @Test func aBackupLeavesAMirrorsDeletionsBehind() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let mac = try library("Mac", in: root), backup = try library("Backup", in: root)
        for id in ["sunday", "easter"] { try save(starter(id: id), in: mac, at: 0) }
        try #require(try LampPresentationDeckSync.deleteDeck("easter", in: mac, mirroring: server, at: later))
        try LampPresentationDeckSync.exportDecks(from: mac, to: backup)
        let copied = try FileManager.default.contentsOfDirectory(
            atPath: backup.appendingPathComponent(LampPresentationDeckPortableLayout.directoryPath).path
        )
        #expect(copied == ["sunday.lampdeck"])
    }

}

struct LampPresentationAssetSyncTests {
    @Test func tiedImageEditsConvergeAcrossBackups() throws {
        let first = try makeLibrary(), second = try makeLibrary(), backup = try makeLibrary()
        defer {
            for root in [first, second, backup] { try? FileManager.default.removeItem(at: root) }
        }
        let subject = deck(named: "Pictures", usingAsset: "photo.jpg")
        try LampPresentationDeckStore(rootURL: first).save(subject)
        try LampPresentationDeckStore(rootURL: second).save(subject)
        try writeAsset("photo.jpg", "alpha", in: first)
        try writeAsset("photo.jpg", "zeta", in: second)
        try LampPresentationDeckSync.exportDecks(from: second, to: backup)
        try LampPresentationDeckSync.importDecks(from: backup, into: first)
        #expect(assetContents("photo.jpg", in: first) == "zeta")
        try LampPresentationDeckSync.exportDecks(from: first, to: backup)
        try LampPresentationDeckSync.importDecks(from: backup, into: second)
        #expect(assetContents("photo.jpg", in: second) == "zeta")
    }

    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeLibrary() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-asset-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func deck(named title: String, usingAsset name: String?) -> LampPresentationDeck {
        var deck = LampPresentationDeck.starter(title: title)
        if let name {
            deck.slides.append(
                LampPresentationSlide(
                    layout: .image,
                    blocks: [
                        LampPresentationBlock(
                            kind: .image,
                            assetPath: "\(LampPresentationDeckStore.assetsDirectoryName)/\(name)",
                            altText: "A picture"
                        ),
                    ]
                )
            )
        }
        return deck
    }

    @discardableResult
    private func writeAsset(
        _ name: String,
        _ contents: String,
        in library: URL,
        at offset: TimeInterval = 0
    ) throws -> URL {
        let directory = LampPresentationDeckStore(rootURL: library).assetsDirectoryURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: base.addingTimeInterval(offset)],
            ofItemAtPath: url.path
        )
        return url
    }

    private func assetContents(_ name: String, in library: URL) -> String? {
        let url = LampPresentationDeckStore(rootURL: library).assetsDirectoryURL
            .appendingPathComponent(name)
        return (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test("An image reaches the other Mac with its deck")
    func assetsTravelWithDecks() throws {
        let macA = try makeLibrary()
        let macB = try makeLibrary()
        let backup = try makeLibrary()

        let deck = deck(named: "Pictures", usingAsset: "photo.jpg")
        try LampPresentationDeckStore(rootURL: macA).save(deck)
        try writeAsset("photo.jpg", "first", in: macA)

        try LampPresentationDeckSync.exportDecks(from: macA, to: backup)
        try LampPresentationDeckSync.importDecks(from: backup, into: macB)

        #expect(assetContents("photo.jpg", in: macB) == "first")
    }

    @Test("The most recently saved copy of an image wins")
    func newestImageWins() throws {
        let macA = try makeLibrary()
        let macB = try makeLibrary()
        let backup = try makeLibrary()

        let deck = deck(named: "Pictures", usingAsset: "photo.jpg")
        try LampPresentationDeckStore(rootURL: macA).save(deck)
        try LampPresentationDeckStore(rootURL: macB).save(deck)
        try writeAsset("photo.jpg", "newer", in: macA, at: 500)
        try writeAsset("photo.jpg", "older", in: macB, at: 100)

        try LampPresentationDeckSync.exportDecks(from: macA, to: backup)
        try LampPresentationDeckSync.importDecks(from: backup, into: macB)

        #expect(assetContents("photo.jpg", in: macB) == "newer")
    }

    @Test("An older incoming image does not overwrite a newer local one")
    func olderImageIsRefused() throws {
        let macA = try makeLibrary()
        let macB = try makeLibrary()
        let backup = try makeLibrary()

        let deck = deck(named: "Pictures", usingAsset: "photo.jpg")
        try LampPresentationDeckStore(rootURL: macA).save(deck)
        try LampPresentationDeckStore(rootURL: macB).save(deck)
        try writeAsset("photo.jpg", "older", in: macA, at: 100)
        try writeAsset("photo.jpg", "newer", in: macB, at: 500)

        try LampPresentationDeckSync.exportDecks(from: macA, to: backup)
        try LampPresentationDeckSync.importDecks(from: backup, into: macB)

        #expect(assetContents("photo.jpg", in: macB) == "newer")
    }

    @Test("Sync never deletes an image, so a deck in flight cannot lose its picture")
    func syncDoesNotDeleteAssets() throws {
        let macA = try makeLibrary()
        let macB = try makeLibrary()
        let backup = try makeLibrary()

        try LampPresentationDeckStore(rootURL: macA).save(deck(named: "Empty", usingAsset: nil))
        try writeAsset("kept.jpg", "still here", in: macB)

        try LampPresentationDeckSync.exportDecks(from: macA, to: backup)
        try LampPresentationDeckSync.importDecks(from: backup, into: macB)

        #expect(assetContents("kept.jpg", in: macB) == "still here")
    }
}
