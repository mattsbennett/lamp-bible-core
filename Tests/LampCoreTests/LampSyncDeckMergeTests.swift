import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// Whole passes over a deck both this Mac and the server changed: the later
/// save wins, and the other version is kept beside it.
@MainActor
struct LampSyncDeckMergeTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore

    private let sunday = "Workspaces/Presentations/sunday.lampdeck"
    /// Before and after any pass this test makes.
    private let earlier: TimeInterval = 2_000, later: TimeInterval = 3_000_000_000

    private func store(_ client: Client) -> LampPresentationDeckStore {
        LampPresentationDeckStore(rootURL: client.library.rootURL)
    }

    @discardableResult
    private func save(_ title: String, in client: Client, at seconds: TimeInterval) throws -> Data {
        let url = try store(client).save(LampPresentationDeck(
            id: "sunday", title: title,
            slides: [.init(id: "slide", layout: .title, blocks: [.init(id: "block", kind: .title, text: title)])]
        ))
        try date(url, at: seconds)
        return try Data(contentsOf: url)
    }

    private func date(_ url: URL, at seconds: TimeInterval) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path
        )
    }

    private func file(_ client: Client) -> URL { store(client).deckFileURL(for: "sunday") }

    /// Everything in the decks folder but the deck itself, by what follows
    /// the deck's own filename.
    private func kept(_ client: Client) throws -> [String: Data] {
        let folder = store(client).decksDirectoryURL
        return try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("sunday.lampdeck.") }
            .reduce(into: [:]) { $0[String($1.dropFirst("sunday.lampdeck".count))] = try Data(contentsOf: folder.appendingPathComponent($1)) }
    }

    private func forgetAgreements(_ client: Client) throws {
        try FileManager.default.removeItem(at: client.library.rootURL.appendingPathComponent(LampSyncFileRecords.filename))
    }

    private func savedHere(_ name: String) -> String {
        "\(sunday): it was changed on this Mac and on another device. The version on this Mac was saved later, "
            + "so it stays. The other one was kept beside it, as “\(name)”."
    }

    private func savedThere(_ name: String) -> String {
        "\(sunday): it was changed on this Mac and on another device. The other device’s version was sent after "
            + "the one here was saved, so Lamp brought it down. The one from this Mac was kept beside it, as “\(name)”."
    }

    /// Two Macs that agreed on one deck, whose other Mac has since changed it.
    private func twoMacs(theirs: String = "Theirs") async throws -> (mac: Client, other: Client, theirs: Data) {
        let mac = try Client()
        let other = try Client(sharing: mac.store)
        try save("Agreed", in: mac, at: 1_000)
        for client in [mac, other] { _ = try await client.pass() }
        let body = try save(theirs, in: other, at: earlier)
        _ = try await other.pass()
        try #require(mac.store.body(at: sunday) == body)
        return (mac, other, body)
    }

    /// With no record too: they were lost, or this Mac never had any and the
    /// deck is an old export brought in with a fresh date.
    @Test(arguments: [true, false])
    func aLaterSaveHereWinsAndTheServersVersionIsKept(recorded: Bool) async throws {
        let (mac, other, theirs) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        let mine = try save("Mine", in: mac, at: later)
        if !recorded { try forgetAgreements(mac) }

        _ = try await mac.pass()
        #expect(try Data(contentsOf: file(mac)) == mine)
        #expect(mac.store.body(at: sunday) == mine)
        #expect(try kept(mac) == [".kept": theirs])
        #expect(mac.lastOutcome?.failures == [savedHere("sunday.lampdeck.kept")])

        // The other Mac takes it and sends nothing back.
        _ = try await other.pass()
        #expect(try Data(contentsOf: file(other)) == mine)
        for client in [mac, other, mac] {
            try await client.expectQuietPass()
            #expect(mac.store.body(at: sunday) == mine)
        }
        #expect(try kept(mac) == [".kept": theirs] && kept(other).isEmpty)
    }

    @Test(arguments: [true, false])
    func anEarlierSaveHereGivesWayAndIsKept(recorded: Bool) async throws {
        let (mac, other, theirs) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        let mine = try save("Mine", in: mac, at: earlier)
        if !recorded { try forgetAgreements(mac) }

        _ = try await mac.pass()
        #expect(try Data(contentsOf: file(mac)) == theirs)
        #expect(mac.store.body(at: sunday) == theirs)
        #expect(try kept(mac) == [".kept": mine])
        #expect(mac.lastOutcome?.failures == [savedThere("sunday.lampdeck.kept")])
        // It says when those words were saved.
        #expect(LampFileModification.date(of: file(mac).appendingPathExtension("kept")) == Date(timeIntervalSince1970: earlier))
        for client in [mac, other, mac] {
            try await client.expectQuietPass()
            #expect(mac.store.body(at: sunday) == theirs)
        }
        #expect(try kept(mac) == [".kept": mine] && kept(other).isEmpty)
    }

    /// Each Mac loses once, and keeps what it had.
    @Test func twoMacsThatEachKeepACopySettle() async throws {
        let (mac, other, _) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        let mine = try save("Mine", in: mac, at: earlier)
        _ = try await mac.pass()
        // Now the other Mac is the one behind.
        let second = try save("Second", in: mac, at: later)
        _ = try await mac.pass()
        let behind = try save("Behind", in: other, at: earlier + 1)
        _ = try await other.pass()
        #expect(try kept(mac) == [".kept": mine] && kept(other) == [".kept": behind])
        let writes = try await mac.store.revision(path: sunday)
        for client in [mac, other, mac, other] {
            try await client.expectQuietPass()
            #expect(try Data(contentsOf: file(client)) == second)
        }
        #expect(try await mac.store.revision(path: sunday) == writes)
        #expect(try kept(mac) == [".kept": mine] && kept(other) == [".kept": behind])
    }

    /// A kept copy is no deck: nothing lists it, sends it or takes one from
    /// the server.
    @Test func aKeptCopyIsNeitherADeckNorSent() async throws {
        let (mac, other, theirs) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        try save("Mine", in: mac, at: earlier)
        _ = try await mac.pass()
        try #require(try kept(mac).count == 1)

        #expect(try store(mac).decks().map(\.title) == ["Theirs"])
        let gathered = LampSyncLocalFiles.decks(inLibraryAt: mac.library.rootURL)
        #expect(gathered.candidates.map(\.path) == [sunday])
        #expect(gathered.refused.isEmpty && gathered.damaged.isEmpty && gathered.unplaceable.isEmpty)
        #expect(mac.store.paths.filter { $0.contains("kept") } == [])
        let backup = mac.root.appendingPathComponent("backup", isDirectory: true)
        try LampPresentationDeckSync.exportDecks(from: mac.library.rootURL, to: backup)
        let exported = backup.appendingPathComponent(LampPresentationDeckPortableLayout.directoryPath)
        #expect(try FileManager.default.contentsOfDirectory(atPath: exported.path) == ["sunday.lampdeck"])

        // Put on the server by hand, it is no deck there either.
        _ = try await mac.store.write(theirs, to: sunday + ".kept", condition: .ifAbsent)
        #expect(LampSyncFolderLayout.kind(of: sunday + ".kept") == nil)
        try await other.expectQuietPass()
        #expect(try kept(other).isEmpty)

        // Deleting the deck leaves it: its words are nowhere else.
        try LampPresentationDeckSync.recordDeletion(
            of: "sunday", in: mac.library.rootURL, at: Date(timeIntervalSince1970: 4_000_000_000)
        )
        try store(mac).delete(id: "sunday")
        _ = try await mac.pass()
        #expect(mac.store.body(at: sunday) == nil)
        #expect(try kept(mac).count == 1)
    }

    /// One for each version that lost, and none twice.
    @Test func aVersionIsKeptOnce() async throws {
        let (mac, other, _) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        var lost: [Data] = []
        for (there, here) in [("There 1", "Here 1"), ("There 2", "Here 2"), ("There 3", "Here 1")] {
            if there == "There 3" {
                // The same words, written another way.
                lost[0] = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: lost[0]))
                try lost[0].write(to: file(mac).appendingPathExtension("kept"))
            }
            _ = try await other.pass()
            try save(there, in: other, at: earlier)
            _ = try await other.pass()
            lost.append(try save(here, in: mac, at: earlier))
            _ = try await mac.pass()
        }
        #expect(try kept(mac) == [".kept": lost[0], ".kept-2": lost[1]])
        #expect(mac.lastOutcome?.failures == [savedThere("sunday.lampdeck.kept")])
        #expect(try store(mac).decks().map(\.title) == ["There 3"])
    }

    /// The same deck, written with its fields in another order.
    @Test(arguments: [true, false])
    func aDeckWrittenAnotherWayIsNoConflict(savedLaterHere: Bool) async throws {
        let (mac, other, theirs) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        let object = try JSONSerialization.jsonObject(with: theirs)
        let respelled = try JSONSerialization.data(withJSONObject: object)
        try #require(respelled != theirs)
        try respelled.write(to: file(mac))
        try date(file(mac), at: savedLaterHere ? later : earlier)
        _ = try await mac.pass()
        #expect(mac.lastOutcome?.failures == [])
        #expect(try kept(mac).isEmpty)
        #expect(mac.store.body(at: sunday) == theirs)
        for client in [other, mac] {
            try await client.expectQuietPass()
            #expect(try kept(client).isEmpty)
        }
    }

    /// What only a later Lamp's format says counts as a difference.
    @Test func aFieldThisLampDoesNotKnowIsKept() async throws {
        let (mac, other, theirs) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        var object = try #require(try JSONSerialization.jsonObject(with: theirs) as? [String: Any])
        object["ofALaterLamp"] = "words"
        let mine = try JSONSerialization.data(withJSONObject: object)
        try mine.write(to: file(mac))
        try date(file(mac), at: earlier)
        _ = try await mac.pass()
        #expect(try kept(mac) == [".kept": mine])
    }

    /// Saved again while the server's copy comes down.
    @Test(arguments: [2_000, 3_000_000_000] as [TimeInterval])
    func aSaveDuringThePassIsKeptAndWins(planned: TimeInterval) async throws {
        let (mac, other, theirs) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        try save("Mine", in: mac, at: planned)
        mac.store.beforeDownload(sunday) { @MainActor in try self.save("Saved now", in: mac, at: self.later) }
        _ = try await mac.pass()
        #expect(mac.lastOutcome?.changedDuringPass == [sunday])
        #expect(try store(mac).deck(id: "sunday")?.title == "Saved now")
        #expect(mac.store.body(at: sunday) == theirs)
        #expect(try kept(mac).isEmpty)

        _ = try await mac.pass()
        #expect(try store(mac).deck(id: "sunday")?.title == "Saved now")
        #expect(try kept(mac) == [".kept": theirs])
        _ = try await other.pass()
        #expect(try store(other).deck(id: "sunday")?.title == "Saved now")
    }

    /// Only the file's date moved, so nothing here will ask for another pass.
    @Test func aDeckOnlyTouchedDuringThePassOwesAnother() async throws {
        let (mac, other, theirs) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        mac.store.beforeDownload(sunday) { @MainActor in try self.date(self.file(mac), at: 1_500) }
        _ = try await mac.pass()
        #expect(mac.lastOutcome?.changedDuringPass == [sunday])
        #expect(mac.lastOutcome?.deferred == [sunday])
        #expect(mac.lastOutcome?.failures == [])
        _ = try await mac.pass()
        #expect(try Data(contentsOf: file(mac)) == theirs)
        #expect(mac.lastOutcome?.deferred == [])

        // And where both changed.
        try save("Theirs again", in: other, at: earlier)
        _ = try await other.pass()
        try save("Mine", in: mac, at: earlier)
        mac.store.beforeDownload(sunday) { @MainActor in try self.date(self.file(mac), at: 2_500) }
        _ = try await mac.pass()
        #expect(mac.lastOutcome?.changedDuringPass == [sunday])
        #expect(mac.lastOutcome?.deferred == [sunday])
        #expect(mac.lastOutcome?.failures == [])
        #expect(try store(mac).deck(id: "sunday")?.title == "Mine")
        #expect(try kept(mac).isEmpty)
    }

    /// With nowhere to keep the version that lost, neither goes.
    @Test(arguments: [true, false])
    func aVersionThatCannotBeKeptIsNotReplaced(savedLaterHere: Bool) async throws {
        let (mac, other, theirs) = try await twoMacs()
        defer { mac.remove(); other.remove() }
        let mine = try save("Mine", in: mac, at: savedLaterHere ? later : earlier)
        let folder = store(mac).decksDirectoryURL
        for number in 1...LampPresentationDeckStore.mostKept {
            let name = "sunday.lampdeck.kept" + (number == 1 ? "" : "-\(number)")
            try Data("\(number)".utf8).write(to: folder.appendingPathComponent(name))
        }
        _ = try await mac.pass()
        #expect(try Data(contentsOf: file(mac)) == mine)
        #expect(mac.store.body(at: sunday) == theirs)
        #expect(mac.lastOutcome?.failures == [
            "\(sunday): it was changed on this Mac and on another device, and Lamp has kept so many versions beside it "
                + "that there is no room for one more. Neither was changed. Move the files whose names start with "
                + "“sunday.lampdeck.kept” to another folder.",
        ])
        #expect(try kept(mac).count == LampPresentationDeckStore.mostKept)
        try FileManager.default.removeItem(at: file(mac).appendingPathExtension("kept"))
        _ = try await mac.pass()
        #expect(try kept(mac)[".kept"] == (savedLaterHere ? theirs : mine))
    }

    /// The pictures only a kept copy shows go with no deck.
    @Test func aKeptCopysPicturesAreNotPruned() async throws {
        let mac = try Client()
        defer { mac.remove() }
        try save("Sunday", in: mac, at: 1_000)
        let assets = store(mac).assetsDirectoryURL
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        for name in ["kept.jpg", "loose.jpg"] { try Data(name.utf8).write(to: assets.appendingPathComponent(name)) }
        let shown = LampPresentationDeck(id: "sunday", title: "Lost", slides: [
            .init(layout: .title, blocks: [.init(kind: .image, text: "", assetPath: "Assets/kept.jpg")]),
        ])
        try LampPresentationDeckStore.encodedUnvalidated(shown).write(to: file(mac).appendingPathExtension("kept-2"))
        try store(mac).pruneUnreferencedAssets()
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path) == ["kept.jpg"])
    }
}
