import Foundation
import Testing
@testable import LampCore
@testable import LampModuleKit

/// Saving a deck over a file that may have changed since its writer read it.
struct LampPresentationDeckKeptTests {
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-kept-\(UUID().uuidString)")
        var store: LampPresentationDeckStore { .init(rootURL: root) }
        var home: URL { store.deckFileURL(for: "sunday") }
        func remove() { try? FileManager.default.removeItem(at: root) }
        /// What each file in the decks folder says its title is.
        func titles() throws -> [String: String?] {
            try FileManager.default.contentsOfDirectory(atPath: store.decksDirectoryURL.path).reduce(into: [:]) {
                $0[$1] = LampPresentationDeckStore.stated(
                    in: try Data(contentsOf: store.decksDirectoryURL.appendingPathComponent($1)))?.title
            }
        }
    }

    private func deck(_ title: String, notes: String = "", follows: Bool = false) -> LampPresentationDeck {
        LampPresentationDeck(
            id: "sunday", title: title,
            slides: [.init(
                id: "slide", layout: .title, blocks: [.init(id: "block", kind: .title, text: title)], speakerNotes: notes
            )],
            speakerNotesSource: follows ? .manuscript : nil
        )
    }

    @Test func aFileNobodyElseChangedIsJustSaved() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        #expect(try fixture.store.save(deck("One"), madeFrom: nil) == [])
        #expect(try fixture.store.save(deck("Two"), madeFrom: deck("One")) == [])
        #expect(try fixture.titles() == ["sunday.lampdeck": "Two"])
        #expect(try Data(contentsOf: fixture.home) == fixture.store.encoded(deck("Two")))
        #expect(try fixture.store.deck(id: "sunday")?.title == "Two")
    }

    /// By `base`, or by no knowledge of any version there.
    @Test(arguments: [true, false])
    func aVersionPutThereSinceIsKept(knew: Bool) throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Theirs"))
        let date = Date(timeIntervalSince1970: 1_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: fixture.home.path)
        #expect(try fixture.store.save(deck("Mine"), madeFrom: knew ? deck("Agreed") : nil) == ["sunday.lampdeck.kept"])
        #expect(try fixture.titles() == ["sunday.lampdeck": "Mine", "sunday.lampdeck.kept": "Theirs"])
        // It says when those words were saved.
        #expect(LampFileModification.date(of: fixture.home.appendingPathExtension("kept")) == date)
        // Said once: the next save knows what is there.
        #expect(try fixture.store.save(deck("Mine again"), madeFrom: deck("Mine")) == [])
        #expect(try fixture.store.deck(id: "sunday")?.title == "Mine again")
    }

    /// The same words need no second copy, and nor do notes Lamp works out
    /// from the writing. The author's own notes do.
    @Test func onlyWordsOfItsOwnMakeAnotherVersion() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Mine"))
        #expect(try fixture.store.save(deck("Mine"), madeFrom: deck("Agreed")) == [])
        try fixture.store.save(deck("Agreed", notes: "Worked out again", follows: true))
        #expect(try fixture.store.save(deck("Mine", follows: true), madeFrom: deck("Agreed", notes: "First", follows: true)) == [])
        try fixture.store.save(deck("Agreed", notes: "Typed"))
        #expect(try fixture.store.save(deck("Mine"), madeFrom: deck("Agreed")) == ["sunday.lampdeck.kept"])
        #expect(try fixture.store.save(deck("Mine", follows: true), madeFrom: deck("Mine", follows: true)) == ["sunday.lampdeck.kept-2"])
    }

    /// Of a later Lamp, say. A file that states no ID is replaced, and
    /// another deck's is refused, as by any save.
    @Test func aVersionThisLampCannotReadIsKept() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Agreed"))
        try Data(#"{"id":"sunday","title":"Later","slides":[{"layout":"unheardOf"}]}"#.utf8).write(to: fixture.home)
        #expect(try fixture.store.save(deck("Mine"), madeFrom: deck("Agreed")) == ["sunday.lampdeck.kept"])
        try Data(#"{"id":"sun"#.utf8).write(to: fixture.home)
        #expect(try fixture.store.save(deck("Mine"), madeFrom: deck("Agreed")) == [])
        #expect(try fixture.titles() == ["sunday.lampdeck": "Mine", "sunday.lampdeck.kept": "Later"])
        let other = Data(#"{"id":"SUNDAY?","title":"Another"}"#.utf8)
        try other.write(to: fixture.home)
        #expect(throws: LampPresentationDeckStoreError.fileHoldsAnotherDeck(saving: "Mine", holding: "Another")) {
            try fixture.store.save(deck("Mine"), madeFrom: deck("Agreed"))
        }
        #expect(try Data(contentsOf: fixture.home) == other)
    }

    @Test func aVersionThatCannotBeKeptIsNotSavedOver() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Theirs"))
        let theirs = try Data(contentsOf: fixture.home)
        // No permission.
        var refusing = LampExclusivePlacement.Moves.system
        refusing.rename = { _, _ in EACCES }
        let error = #expect(throws: LampPresentationDeckStoreError.self) {
            try fixture.store.save(deck("Mine"), madeFrom: deck("Agreed"), moves: refusing)
        }
        #expect(error?.localizedDescription.hasPrefix(
            "“Mine” wasn’t saved. Your library has another version of it, which Lamp couldn’t keep beside it and so left as it was. "
        ) == true)
        #expect(try fixture.titles() == ["sunday.lampdeck": "Theirs"])
        // No room.
        for number in 1...LampPresentationDeckStore.mostKept {
            try Data("\(number)".utf8).write(to: LampPresentationDeckStore.keptVersion(number, besideDeckAt: fixture.home))
        }
        #expect(throws: LampPresentationDeckStoreError.otherVersionNotKept("Mine", reason: "Lamp has kept so many versions "
            + "beside it that there is no room for one more. Move the files whose names start with “sunday.lampdeck.kept” "
            + "to another folder.")) {
            try fixture.store.save(deck("Mine"), madeFrom: deck("Agreed"))
        }
        #expect(try Data(contentsOf: fixture.home) == theirs)
        let hidden = try FileManager.default.contentsOfDirectory(atPath: fixture.store.decksDirectoryURL.path)
            .filter { $0.hasPrefix(".") }
        #expect(hidden == [])
    }

    /// Another writer saves in the instant between the look and the move,
    /// where nothing was or over what was.
    @Test(arguments: [true, false])
    func aVersionPutThereAsItIsSavedIsKept(wasThere: Bool) throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        if wasThere { try fixture.store.save(deck("Agreed")) } else {
            try FileManager.default.createDirectory(at: fixture.store.decksDirectoryURL, withIntermediateDirectories: true)
        }
        let theirs = try fixture.store.encoded(deck("Theirs")), home = fixture.home
        let system = LampExclusivePlacement.Moves.system, first = Once()
        var moves = system
        moves.swap = { one, other in
            if first.take() { try? theirs.write(to: home, options: .atomic) }
            return system.swap(one, other)
        }
        moves.rename = { one, other in
            if !wasThere, first.take() { try? theirs.write(to: home, options: .atomic) }
            return system.rename(one, other)
        }
        #expect(try fixture.store.save(deck("Mine"), madeFrom: wasThere ? deck("Agreed") : nil, moves: moves) == ["sunday.lampdeck.kept"])
        #expect(try fixture.titles() == ["sunday.lampdeck": "Mine", "sunday.lampdeck.kept": "Theirs"])
    }

    /// Worked out from a version that is no longer there, or that goes as
    /// this one is put in its place.
    @Test(arguments: [true, false])
    func aDeckWorkedOutFromAnOlderVersionGivesWay(changedEarlier: Bool) throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let read = deck("Agreed", notes: "Before", follows: true), home = fixture.home
        var made = read
        made.slides[0].speakerNotes = "Worked out again"
        #expect(try fixture.store.save(made, onlyOver: read) == false)
        #expect(!FileManager.default.fileExists(atPath: home.path))
        #expect(try fixture.store.save(read, onlyOver: nil))
        #expect(try fixture.store.save(made, onlyOver: read))
        #expect(try fixture.store.deck(id: "sunday") == made)
        #expect(try fixture.store.save(deck("New"), onlyOver: nil) == false)

        // By its notes alone, too: the file isn't what was read.
        let theirs = try fixture.store.encoded(deck("Agreed", notes: "Newer", follows: true))
        let system = LampExclusivePlacement.Moves.system, first = Once()
        var moves = system
        moves.swap = { one, other in
            if !changedEarlier, first.take() { try? theirs.write(to: home, options: .atomic) }
            return system.swap(one, other)
        }
        if changedEarlier { try theirs.write(to: home) }
        #expect(try fixture.store.save(read, onlyOver: made, moves: moves) == false)
        #expect(try Data(contentsOf: home) == theirs)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.store.decksDirectoryURL.path) == ["sunday.lampdeck"])
    }

    /// A value this Lamp can't read is noted on the deck it opens and isn't
    /// written, so the file never says it again.
    @Test func aDeckIsKnownByWhatItsFileSays() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        var object = try #require(try JSONSerialization.jsonObject(with: fixture.store.encoded(deck("Agreed"))) as? [String: Any])
        var slides = try #require(object["slides"] as? [[String: Any]])
        slides[0]["theme"] = ["typeface": 5]
        object["slides"] = slides
        var opened = try LampPresentationDeckStore.decode(JSONSerialization.data(withJSONObject: object))
        #expect(try fixture.store.save(opened, madeFrom: nil) == [])
        try #require(try fixture.store.deck(id: "sunday") != opened)
        let base = opened
        opened.title = "Mine"
        #expect(try fixture.store.save(opened, madeFrom: base) == [])
        #expect(try fixture.titles() == ["sunday.lampdeck": "Mine"])
    }

    /// The volume swaps once, taking a version saved in that instant out, and
    /// won't put it back. So for a deck that gives way to a newer one, which
    /// can only log what was kept.
    @Test(arguments: [true, false], [true, false])
    func aVersionThatCannotGoBackIsKeptOrNamed(hasRoom: Bool, givesWay: Bool) throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Agreed"))
        let theirs = try fixture.store.encoded(deck("Theirs")), home = fixture.home
        let system = LampExclusivePlacement.Moves.system, first = Once()
        var moves = system
        moves.swap = { one, other in
            guard first.take() else { return EIO }
            try? theirs.write(to: home, options: .atomic)
            return system.swap(one, other)
        }
        let logged = Lines()
        func save() throws -> [String]? {
            guard givesWay else { return try fixture.store.save(deck("Mine"), madeFrom: deck("Agreed"), moves: moves) }
            return try LampPresentationDeckStore.$logKeptVersion.withValue({ logged.add($0) }) {
                try fixture.store.save(deck("Mine"), onlyOver: deck("Agreed"), moves: moves) ? nil : []
            }
        }
        if hasRoom {
            #expect(try save() == (givesWay ? nil : ["sunday.lampdeck.kept"]))
            #expect(logged.all == (givesWay ? ["Kept a deck saved twice at the same moment as sunday.lampdeck.kept"] : []))
            #expect(try fixture.titles() == ["sunday.lampdeck": "Mine", "sunday.lampdeck.kept": "Theirs"])
            return
        }
        moves.rename = { _, _ in EACCES }
        let error = #expect(throws: LampPresentationDeckStoreError.self) { try save() }
        #expect(logged.all == [])
        let folder = fixture.store.decksDirectoryURL
        let hidden = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }
        #expect(hidden.count == 1)
        let name = try #require(hidden.first)
        #expect(try Data(contentsOf: folder.appendingPathComponent(name)) == theirs)
        #expect(error == .otherVersionHidden("Mine", filename: name, folder: folder.path))
        #expect(error?.localizedDescription == "Another version of “Mine” was saved at the same moment, and Lamp couldn’t "
            + "keep it beside the deck. It’s in the hidden file “\(name)” in “\(folder.path)”.")
    }

    /// As on a server's volume, where the look is all there is.
    @Test func aVolumeThatCannotSwapKeepsAVersionItSees() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Theirs"))
        var moves = LampExclusivePlacement.Moves.system
        moves.swap = { _, _ in ENOTSUP }
        #expect(try fixture.store.save(deck("Mine"), madeFrom: deck("Agreed"), moves: moves) == ["sunday.lampdeck.kept"])
        #expect(try fixture.titles() == ["sunday.lampdeck": "Mine", "sunday.lampdeck.kept": "Theirs"])
    }

    // MARK: - Removing a deck that was looked at

    private enum Meanwhile: CaseIterable { case nothing, saved, savedAlike, gone }

    /// Something happens to the file between the last look and the move, on a
    /// volume that keeps a file's number when it is renamed, and one like
    /// exFAT that doesn't.
    @Test(arguments: Meanwhile.allCases, [true, false])
    private func aDeckIsRemovedOnlyAsItWasLookedAt(meanwhile: Meanwhile, keepsNumbers: Bool) throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Agreed"))
        let home = fixture.home, words = try Data(contentsOf: home), found = try LampFileIdentity(regularFileAt: home)
        let system = LampExclusivePlacement.Moves.system, first = Once()
        let theirs = try fixture.store.encoded(deck("Theirs")), later = Date(timeIntervalSince1970: 4_000_000_000)
        var moves = system
        moves.plainRename = { from, to in
            if first.take() {
                switch meanwhile {
                case .nothing: break
                case .saved: try? theirs.write(to: home, options: .atomic)
                case .savedAlike:
                    try? words.write(to: home, options: .atomic)
                    try? FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: home.path)
                case .gone: try? FileManager.default.removeItem(at: home)
                }
            }
            guard !keepsNumbers else { return system.plainRename(from, to) }
            let from = URL(fileURLWithPath: from), to = URL(fileURLWithPath: to)
            guard let data = try? Data(contentsOf: from) else { return ENOENT }
            try? data.write(to: to)
            _ = LampPlatformFile.copyModificationTime(from: from.path, to: to.path)
            try? FileManager.default.removeItem(at: from)
            return 0
        }
        let stays = meanwhile == .saved || meanwhile == .savedAlike
        #expect(try fixture.store.remove(found, saying: words, at: home, moves: moves) == !stays)
        #expect(try fixture.titles() == (stays ? ["sunday.lampdeck": meanwhile == .saved ? "Theirs" : "Agreed"] : [:]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.store.decksDirectoryURL.path).count == (stays ? 1 : 0))
    }

    /// Already another version at the last look, so nothing is moved at all.
    @Test func aDeckSavedSinceItWasLookedAtIsNotMoved() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Agreed"))
        let words = try Data(contentsOf: fixture.home), found = try LampFileIdentity(regularFileAt: fixture.home)
        try fixture.store.save(deck("Theirs"))
        var moves = LampExclusivePlacement.Moves.system
        moves.plainRename = { _, _ in EIO }
        #expect(try !fixture.store.remove(found, saying: words, at: fixture.home, moves: moves))
        #expect(try fixture.titles() == ["sunday.lampdeck": "Theirs"])
    }

    /// One version comes out in the move, and a second is in the place before
    /// it can go back.
    @Test(arguments: [true, false]) func aVersionMovedOutIsKeptOrNamed(hasRoom: Bool) throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Agreed"))
        let home = fixture.home, words = try Data(contentsOf: home), found = try LampFileIdentity(regularFileAt: home)
        let theirs = try fixture.store.encoded(deck("Theirs")), last = try fixture.store.encoded(deck("Last"))
        let system = LampExclusivePlacement.Moves.system, first = Once()
        var moves = system
        moves.plainRename = { from, to in
            try? theirs.write(to: home, options: .atomic)
            return system.plainRename(from, to)
        }
        moves.rename = { from, to in
            if first.take() { try? last.write(to: home, options: .atomic) } else if !hasRoom { return EACCES }
            return system.rename(from, to)
        }
        func remove() throws -> Bool { try fixture.store.remove(found, saying: words, at: home, moves: moves) }
        if hasRoom {
            #expect(try !remove())
            #expect(try fixture.titles() == ["sunday.lampdeck": "Last", "sunday.lampdeck.kept": "Theirs"])
            return
        }
        let error = #expect(throws: LampPresentationDeckStoreError.self) { try remove() }
        let folder = fixture.store.decksDirectoryURL
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.hasPrefix(".") })
        #expect(try Data(contentsOf: folder.appendingPathComponent(name)) == theirs)
        #expect(error == .otherVersionHidden("Agreed", filename: name, folder: folder.path))
        #expect(try fixture.titles()["sunday.lampdeck"] == "Last")
    }

    /// A volume with neither an exclusive rename nor links, and a removal
    /// that fails: the deck goes back to its place either way.
    @Test(arguments: [true, false]) func aDeckThatCannotGoIsPutBack(hasExclusiveMoves: Bool) throws {
        final class Refusing: FileManager {
            override func removeItem(at url: URL) throws { throw CocoaError(.fileWriteNoPermission) }
        }
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Agreed"))
        let words = try Data(contentsOf: fixture.home), found = try LampFileIdentity(regularFileAt: fixture.home)
        var moves = LampExclusivePlacement.Moves.system
        if !hasExclusiveMoves {
            moves.rename = { _, _ in ENOTSUP }
            moves.link = { _, _ in ENOTSUP }
        }
        #expect(throws: CocoaError.self) {
            try fixture.store.remove(found, saying: words, at: fixture.home, moves: moves, fileManager: Refusing())
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.store.decksDirectoryURL.path) == ["sunday.lampdeck"])
        #expect(try Data(contentsOf: fixture.home) == words)
    }

    enum InPlace: CaseIterable { case weighed, nothing, unreadable }

    /// In the instant a backup's deck goes in, over the deck it was weighed
    /// against, over a file nothing can be read from, or where nothing was.
    @Test(arguments: InPlace.allCases, [false, true])
    func aDeckSavedAsABackupsGoesInStays(over place: InPlace, saved: Bool) throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let home = fixture.home
        try fixture.store.save(deck("Agreed"))
        let found = try LampFileIdentity(regularFileAt: home)
        if place == .nothing { try FileManager.default.removeItem(at: home) }
        if place == .unreadable { try Data("torn".utf8).write(to: home) }
        let theirs = try fixture.store.encoded(deck("Theirs")), system = LampExclusivePlacement.Moves.system, first = Once()
        var moves = system
        moves.swap = { one, other in
            if saved, first.take() { try? theirs.write(to: home, options: .atomic) }
            return system.swap(one, other)
        }
        moves.rename = { from, to in
            if saved, first.take() { try? theirs.write(to: home, options: .atomic) }
            return system.rename(from, to)
        }
        let restored = deck("Restored"), date = Date(timeIntervalSince1970: 1_000)
        #expect(try fixture.store.put(
            fixture.store.encoded(restored), of: restored, dated: date,
            over: place == .weighed ? (home, found) : nil, moves: moves
        ) == !saved)
        #expect(try fixture.titles() == ["sunday.lampdeck": saved ? "Theirs" : "Restored"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.store.decksDirectoryURL.path) == ["sunday.lampdeck"])
        if !saved { #expect(LampFileModification.date(of: home) == date) }
    }

    @Test func whatIsSaidNamesTheFile() {
        #expect(LampPresentationDeckStore.keptNotice(of: deck("Easter"), was: "changed elsewhere.", keptAs: []) == nil)
        #expect(LampPresentationDeckStore.keptNotice(of: deck("Easter"), was: "changed elsewhere.", keptAs: ["sunday.lampdeck.kept"])
            == "“Easter” changed elsewhere. The other version was kept beside it, as “sunday.lampdeck.kept”.")
    }

    /// The reason pictures are no longer cleared names the file to move.
    @Test func anUnreadableKeptVersionIsNamedWhenPicturesAreCleared() throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        try fixture.store.save(deck("Sunday"))
        let assets = fixture.store.assetsDirectoryURL
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: assets.appendingPathComponent("loose.jpg"))
        try Data(#"{"id":"sunday"}"#.utf8).write(to: fixture.home.appendingPathExtension("kept"))
        let error = #expect(throws: LampPresentationAssetFiles.UnreadableDeck.self) {
            try fixture.store.pruneUnreferencedAssets()
        }
        #expect(error?.filename == "sunday.lampdeck.kept")
        #expect(error?.localizedDescription.hasPrefix(
            "“sunday.lampdeck.kept” can’t be read, so no unused pictures were removed. ") == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path) == ["loose.jpg"])
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        var all: [String] { lock.withLock { lines } }
        func add(_ line: String) { lock.withLock { lines.append(line) } }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var taken = false
        func take() -> Bool { lock.withLock { defer { taken = true }; return !taken } }
    }
}
