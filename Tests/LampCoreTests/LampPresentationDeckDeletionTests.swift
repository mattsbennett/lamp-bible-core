import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// A deck deleted here and, by the record, everywhere. The record goes to
/// every device, so a deck this one keeps must never be left in it.
struct LampPresentationDeckDeletionTests {
    private struct Fixture {
        let root: URL, store: LampPresentationDeckStore

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-deck-deletion-\(UUID().uuidString)")
            store = LampPresentationDeckStore(rootURL: root)
            try FileManager.default.createDirectory(at: store.decksDirectoryURL, withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func recorded() throws -> [String: Date] { try LampPresentationDeckSync.deletions(in: root).deletedAt }

        /// Every file but the record, hidden ones too.
        func files() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: store.decksDirectoryURL.path)
                .filter { $0 != LampPresentationDeckSync.deletionsFilename }.sorted()
        }

        var record: URL { store.decksDirectoryURL.appendingPathComponent(LampPresentationDeckSync.deletionsFilename) }
    }

    private func deck(_ id: String, title: String) -> LampPresentationDeck {
        LampPresentationDeck(id: id, title: title, slides: [.init(id: "s", layout: .title, blocks: [.init(id: "b", kind: .title, text: title)])])
    }

    private let earlier = Date(timeIntervalSince1970: 1_000), now = Date(timeIntervalSince1970: 2_000)
    private let later = Date(timeIntervalSince1970: 3_000)

    /// A volume where nothing can be moved.
    private var stuck: LampExclusivePlacement.Moves {
        .init(rename: { _, _ in EACCES }, link: { _, _ in EACCES }, plainRename: { _, _ in EACCES })
    }

    @Test func aDeletionIsRecordedBeforeTheFileGoes() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sunday = deck("sunday", title: "Sunday")
        try fixture.store.save(sunday)
        var recorded: [String: Date]?, files: [String]?
        #expect(try fixture.store.deleteEverywhere(id: "sunday", expecting: sunday, at: now, moves: .system) {
            (recorded, files) = (try fixture.recorded(), try fixture.files())
        })
        #expect(recorded == ["sunday": now] && files == ["sunday.lampdeck"])
        #expect(try fixture.files() == [])
        // With no file here, it's recorded for the copies elsewhere.
        #expect(try fixture.store.deleteEverywhere(id: "monday", at: now))
        #expect(try fixture.recorded() == ["sunday": now, "monday": now])
        // Gone by itself after the look is gone all the same.
        let url = try fixture.store.save(deck("friday", title: "Friday"))
        #expect(try fixture.store.deleteEverywhere(id: "friday", expecting: nil, at: now, moves: .system) {
            try FileManager.default.removeItem(at: url)
        })
        #expect(try fixture.recorded()["friday"] == now)
    }

    @Test func aRefusedDeletionIsNotRecorded() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let own = try fixture.store.save(deck("a/b", title: "Easter Talk"))
        try FileManager.default.moveItem(at: own, to: fixture.store.decksDirectoryURL.appendingPathComponent("Easter.lampdeck"))
        #expect(throws: LampPresentationDeckStoreError.inAnotherFile("Easter Talk", filename: "Easter.lampdeck")) {
            try fixture.store.deleteEverywhere(id: "a/b", at: now)
        }
        let friday = deck("a_b", title: "Good Friday")
        try fixture.store.save(friday)
        #expect(throws: LampPresentationDeckStoreError.notDeleted("Easter Talk", holding: "Good Friday")) {
            try fixture.store.deleteEverywhere(id: "a/b", at: now)
        }
        // Another version than the one meant, or none.
        #expect(try !fixture.store.deleteEverywhere(id: "a_b", expecting: deck("a_b", title: "Older"), at: now))
        #expect(try !fixture.store.deleteEverywhere(id: "gone", expecting: deck("gone", title: "Gone"), at: now))
        #expect(try fixture.recorded() == [:] && fixture.store.deck(id: "a_b") == friday)
    }

    /// Read as empty, it would be written over, and its deletions lost.
    @Test(arguments: ["{", #"{"formatVersion":99,"deletedAt":{}}"#])
    func aRecordThatCannotBeReadStopsTheDeletion(record: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("sunday", title: "Sunday"))
        try Data(record.utf8).write(to: fixture.record)
        for id in ["sunday", "elsewhere"] {
            let refusal = #expect(throws: LampPresentationDeckSync.MirrorDeletionRefusal.self) {
                try fixture.store.deleteEverywhere(id: id, at: now)
            }
            #expect(refusal == .unreadableRecord)
        }
        #expect(try Data(contentsOf: fixture.record) == Data(record.utf8))
        #expect(try fixture.files() == ["sunday.lampdeck"])
    }

    /// The record is put back as it was, unless it has been dated since.
    @Test func aDeckThatCannotBeRemovedIsNotLeftRecorded() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("sunday", title: "Sunday"))
        for before in [nil, earlier] {
            if let before { try LampPresentationDeckSync.recordDeletion(of: "sunday", in: fixture.root, at: before) }
            #expect(throws: POSIXError.self) {
                try fixture.store.deleteEverywhere(id: "sunday", expecting: nil, at: now, moves: stuck)
            }
            #expect(try fixture.recorded() == (before.map { ["sunday": $0] } ?? [:]))
        }
        #expect(throws: POSIXError.self) {
            try fixture.store.deleteEverywhere(id: "sunday", expecting: nil, at: now, moves: stuck) {
                try LampPresentationDeckSync.recordDeletion(of: "sunday", in: fixture.root, at: later)
            }
        }
        #expect(try fixture.recorded() == ["sunday": later])
        // Where it can't be put back, both are said.
        let error = #expect(throws: LampPresentationDeckStoreError.self) {
            try fixture.store.deleteEverywhere(id: "sunday", expecting: nil, at: now, moves: stuck) {
                try Data("{".utf8).write(to: fixture.record)
            }
        }
        let reasons = [POSIXError(.EACCES).localizedDescription.trimmingCharacters(in: ["."]), LampPresentationDeckSync.MirrorDeletionRefusal.unreadableRecord.localizedDescription]
        #expect(error?.localizedDescription == "“Sunday” wasn’t deleted, but it’s still on Lamp’s list of deleted presentations, "
            + "so it may go from all your devices at the next sync. Save it again to keep it. \(reasons[0]). \(reasons[1])")
        #expect(try fixture.files() == ["sunday.lampdeck"])
    }

    /// Saved by a sync or another window between the look and the removal.
    @Test func aVersionSavedMeanwhileStays() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sunday = deck("sunday", title: "Sunday"), newer = deck("sunday", title: "Newer")
        for expected in [sunday, nil] {
            try fixture.store.save(sunday)
            #expect(try !fixture.store.deleteEverywhere(id: "sunday", expecting: expected, at: now, moves: .system) {
                try fixture.store.save(newer)
            })
            #expect(try fixture.recorded() == [:])
            #expect(try fixture.store.deck(id: "sunday") == newer)
            #expect(try fixture.files() == ["sunday.lampdeck"])
        }
        // Saved between the last look and the move, and another yet put in
        // the place before that one is back.
        let newest = try fixture.store.encoded(deck("sunday", title: "Newest")), theirs = try fixture.store.encoded(newer)
        var moves = LampExclusivePlacement.Moves.system
        let (rename, plainRename) = (moves.rename, moves.plainRename)
        moves.plainRename = { from, to in
            if from.hasSuffix("/sunday.lampdeck") { try? theirs.write(to: URL(fileURLWithPath: from), options: .atomic) }
            return plainRename(from, to)
        }
        moves.rename = { from, to in
            if to.hasSuffix("/sunday.lampdeck") { try? newest.write(to: URL(fileURLWithPath: to)) }
            return rename(from, to)
        }
        try fixture.store.save(sunday)
        #expect(try !fixture.store.deleteEverywhere(id: "sunday", expecting: nil, at: now, moves: moves))
        #expect(try fixture.recorded() == [:])
        #expect(try fixture.files() == ["sunday.lampdeck", "sunday.lampdeck.kept"])
        #expect(try fixture.store.deck(id: "sunday")?.title == "Newest")
        let kept = try Data(contentsOf: fixture.store.decksDirectoryURL.appendingPathComponent("sunday.lampdeck.kept"))
        #expect(try LampPresentationDeckStore.decode(kept) == newer)
    }

    /// As ExFAT is, where a move fails whether or not the place is empty.
    @Test func aVersionGoesBackOnAVolumeWithNoExclusiveMove() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let newer = deck("sunday", title: "Newer")
        try fixture.store.save(deck("sunday", title: "Sunday"))
        let theirs = try fixture.store.encoded(newer), system = LampExclusivePlacement.Moves.system
        let moves = LampExclusivePlacement.Moves(rename: { _, _ in ENOTSUP }, link: { _, _ in ENOTSUP }, plainRename: { from, to in
            if from.hasSuffix("/sunday.lampdeck") { try? theirs.write(to: URL(fileURLWithPath: from), options: .atomic) }
            return system.plainRename(from, to)
        })
        #expect(try !fixture.store.deleteEverywhere(id: "sunday", expecting: nil, at: now, moves: moves))
        #expect(try fixture.recorded() == [:])
        #expect(try fixture.files() == ["sunday.lampdeck"])
        #expect(try fixture.store.deck(id: "sunday") == newer)
    }

    /// The person deletes what it says, which is no other version.
    @Test func aDeckSavedAgainAlikeStillGoes() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sunday = deck("sunday", title: "Sunday")
        try fixture.store.save(sunday)
        #expect(try fixture.store.deleteEverywhere(id: "sunday", expecting: sunday, at: now, moves: .system) {
            let url = try fixture.store.save(sunday)
            try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: url.path)
        })
        #expect(try fixture.recorded() == ["sunday": now] && fixture.files() == [])
    }

    /// The link goes, and the file it leads to is somebody's own.
    @Test func aDeckThatIsALinkCanBeDeleted() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sunday = deck("sunday", title: "Sunday"), url = try fixture.store.save(sunday)
        let elsewhere = fixture.root.appendingPathComponent("elsewhere.lampdeck")
        try FileManager.default.moveItem(at: url, to: elsewhere)
        for expected in [nil, sunday] {
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: elsewhere)
            #expect(try fixture.store.deleteEverywhere(id: "sunday", expecting: expected, at: now))
            #expect(try fixture.recorded() == ["sunday": now] && fixture.files() == [])
        }
        #expect(FileManager.default.fileExists(atPath: elsewhere.path))
    }

    /// Or a sync could send the record on just before it is put back.
    @Test func nobodyReadsTheRecordInTheMiddleOfADeletion() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("sunday", title: "Sunday"))
        var isHeld: Bool?
        #expect(throws: POSIXError.self) {
            try fixture.store.deleteEverywhere(id: "sunday", expecting: nil, at: now, moves: stuck) {
                isHeld = LampPresentationDeckDeletionRecord.isHeldHere
            }
        }
        #expect(isHeld == true && !LampPresentationDeckDeletionRecord.isHeldHere)
        #expect(try fixture.recorded() == [:])
    }

    /// What sync and a backup do with the record of deleted decks.
    enum Use: CaseIterable { case reads, records, joins, restores, backsUp }

    /// Or one could read a deletion that is then taken back, or write over
    /// one made since it read the record.
    @Test(arguments: Use.allCases) func whateverUsesTheRecordHoldsItsLock(use: Use) throws {
        final class Watching: FileManager {
            var folder = "", isHeld: [Bool] = []
            private func note(_ path: String) {
                if path == folder || path == folder + "/" + LampPresentationDeckSync.deletionsFilename {
                    isHeld.append(LampPresentationDeckDeletionRecord.isHeldHere)
                }
            }
            override func fileExists(atPath path: String) -> Bool {
                if path != folder { note(path) }
                return super.fileExists(atPath: path)
            }
            override func createDirectory(
                at url: URL, withIntermediateDirectories: Bool, attributes: [FileAttributeKey: Any]? = nil
            ) throws {
                note(url.path)
                try super.createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories, attributes: attributes)
            }
        }
        let fixture = try Fixture(), other = try Fixture()
        defer { fixture.remove(); other.remove() }
        let files = Watching(), backup = fixture.root.appendingPathComponent("backup")
        try LampPresentationDeckSync.recordDeletion(of: "sunday", in: fixture.root, at: now)
        try LampPresentationDeckSync.recordDeletion(of: "monday", in: other.root, at: now)
        try LampPresentationDeckSync.exportDecks(from: other.root, to: backup)
        files.folder = fixture.store.decksDirectoryURL.path
        switch use {
        case .reads: _ = try LampPresentationDeckSync.deletions(in: fixture.root, fileManager: files)
        case .records: try LampPresentationDeckSync.recordDeletion(of: "monday", in: fixture.root, at: now, fileManager: files)
        case .joins:
            try LampPresentationDeckSync.applyDeletions(.init(deletedAt: ["monday": now]), in: fixture.root, fileManager: files)
        case .restores: _ = try LampPresentationDeckSync.importDecks(from: backup, into: fixture.root, fileManager: files)
        case .backsUp: try LampPresentationDeckSync.exportDecks(from: fixture.root, to: backup, fileManager: files)
        }
        #expect(!files.isHeld.isEmpty && !files.isHeld.contains(false))
        #expect(try fixture.recorded().count == (use == .reads || use == .backsUp ? 1 : 2))
    }

    /// Each reads the whole record and writes it back.
    @Test func deletionsMadeAtOnceAreAllRecorded() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        DispatchQueue.concurrentPerform(iterations: 100) { number in
            _ = try? fixture.store.deleteEverywhere(id: "deck-\(number)", at: now)
        }
        #expect(try fixture.recorded().count == 100)
    }
}
