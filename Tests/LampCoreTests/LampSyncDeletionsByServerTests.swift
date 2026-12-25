import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

/// A deletion belongs to the servers that had this device's copy. Two
/// libraries can hold different items under one ID without ever having met:
/// a note is named by its verse, and a translation's default highlight set by
/// its translation. A deletion of one must not reach the other.
///
/// Each is run through the real pass, over two servers that only `traveller`
/// visits.
@MainActor
struct LampSyncDeletionsByServerTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Store = LampSyncLibraryPassInstallChecksTests.MemoryStore

    private let verse = 43_003_016
    private let notes = "Notes/notes.lamp"
    private let defaultSet = "personal-highlights:KJVs"
    /// Later than any save here, whatever the clock says, so that a deletion
    /// always finds the other library's item older than itself.
    private let deletion: Int64 = 4_000_000_000_000

    /// `traveller` syncs with its own server, then with `native`'s.
    /// `home` is another device of the traveller's own server.
    private struct Devices {
        let traveller: Client
        let home: Client
        let native: Client

        @MainActor init() throws {
            traveller = try Client()
            home = try Client(sharing: traveller.store)
            native = try Client()
        }

        @MainActor func remove() {
            for client in [traveller, home, native] { client.remove() }
        }
    }

    private func highlight(_ client: Client, verse: Int) async throws {
        try await client.library.saveVerseHighlight(
            translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 7
        )
    }

    private func highlights(_ client: Client, verse: Int) async throws -> Int {
        try await client.library.verseHighlights(translationID: "KJVs", reference: verse).count
    }

    private func note(_ client: Client) async throws -> String? {
        try await client.library.verseNotes(reference: verse).first?.content
    }

    private func deleteDefaultSet(_ client: Client) async throws {
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            _ = try await client.library.deleteHighlightSet(id: defaultSet)
        }
    }

    private func deleteNote(_ client: Client) async throws {
        let id = LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: verse)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            try await client.library.deleteVerseNote(id: id)
        }
        try #require(try await note(client) == nil)
    }

    private func setFiles(_ store: Store) -> [String] {
        store.paths.filter { LampSyncFolderLayout.kind(of: $0) == .module(.highlights) }
    }

    /// Whether the server's own record of deletions has the item as deleted.
    private func records(
        _ kind: LampPersonalItemKind, _ key: String, deletedAt store: Store
    ) throws -> Bool {
        let bundle = try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncFolderLayout.bundlePath)))
        return LampSyncBundleLedgers.personalDeletions(in: bundle)?.isDeleted(kind, key, itemModified: nil) == true
    }

    // MARK: - A deletion made here, carried to a server that never had this copy

    /// Both libraries highlight in the KJV's default set, on different verses.
    /// The traveller deletes its own and then meets the other server.
    private func deletedDefaultSetMeetsAnother(_ devices: Devices) async throws {
        try await highlight(devices.native, verse: 19_001_002)
        _ = try await devices.native.pass()
        try #require(setFiles(devices.native.store).count == 1)
        try await highlight(devices.traveller, verse: 19_001_001)
        _ = try await devices.traveller.pass()
        try #require(setFiles(devices.traveller.store).count == 1)
        try await deleteDefaultSet(devices.traveller)
        _ = try await devices.traveller.pass()
        try #require(setFiles(devices.traveller.store).isEmpty)
        _ = try await devices.traveller.pass(secondStore: devices.native.store)
    }

    @Test func aDeletedDefaultSetLeavesAnotherLibrarysSetAlone() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await deletedDefaultSetMeetsAnother(devices)
        let sent = try records(.highlightSet, defaultSet, deletedAt: devices.native.store)
        let arrived = try await highlights(devices.traveller, verse: 19_001_002)
        #expect(!sent)
        #expect(arrived == 1)

        _ = try await devices.native.pass()
        let kept = try await highlights(devices.native, verse: 19_001_002)
        #expect(kept == 1)
    }

    @Test func aDeletedDefaultSetLeavesAnotherLibrarysFileOnItsServer() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        try await deletedDefaultSetMeetsAnother(devices)
        // Meeting the file is what teaches this device its name, so the
        // deletion of the file itself comes a pass later.
        #expect(setFiles(devices.native.store).count == 1)
        _ = try await devices.traveller.pass(secondStore: devices.native.store)
        let files = setFiles(devices.native.store)
        #expect(files.count == 1)
    }

    @Test func aDeletedNoteLeavesAnotherLibrarysNoteOnTheVerseAlone() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, native) = (devices.traveller, devices.native)
        _ = try await native.library.setPersonalVerseNote(reference: verse, content: "Theirs")
        _ = try await native.pass()
        _ = try await traveller.library.setPersonalVerseNote(reference: verse, content: "Mine")
        _ = try await traveller.pass()
        try await deleteNote(traveller)
        _ = try await traveller.pass()
        _ = try await traveller.pass(secondStore: native.store)

        let arrived = try await note(traveller)
        #expect(arrived == "Theirs")
        // Nobody else syncs there yet: this is the only copy of the note that
        // server has.
        let onServer = try await native.reading(notes).verseNotes(reference: verse).first?.content
        #expect(onServer == "Theirs")

        _ = try await native.pass()
        let kept = try await note(native)
        #expect(kept == "Theirs")
    }

    // MARK: - A new server's old deletions, met by what is held here

    @Test func anotherServersOldDeletionLeavesTheNoteHeldHere() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        _ = try await traveller.library.setPersonalVerseNote(reference: verse, content: "Mine")
        _ = try await traveller.pass()
        _ = try await home.pass()
        try #require(try await note(home) == "Mine")
        _ = try await native.library.setPersonalVerseNote(reference: verse, content: "Theirs")
        _ = try await native.pass()
        try await deleteNote(native)
        _ = try await native.pass()

        _ = try await traveller.pass(secondStore: native.store)
        let kept = try await note(traveller)
        #expect(kept == "Mine")

        // And from there the loss goes home, as though it were made here.
        _ = try await traveller.pass()
        let sent = try records(
            .note, LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: verse), deletedAt: traveller.store
        )
        #expect(!sent)
        _ = try await home.pass()
        let atHome = try await note(home)
        #expect(atHome == "Mine")
    }

    @Test func anotherServersOldDeletionLeavesTheDefaultSetHeldHere() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        try await highlight(traveller, verse: 19_001_001)
        _ = try await traveller.pass()
        _ = try await home.pass()
        try #require(try await highlights(home, verse: 19_001_001) == 1)
        try await highlight(native, verse: 19_001_002)
        _ = try await native.pass()
        try await deleteDefaultSet(native)
        _ = try await native.pass()

        _ = try await traveller.pass(secondStore: native.store)
        let kept = try await highlights(traveller, verse: 19_001_001)
        #expect(kept == 1)

        _ = try await traveller.pass()
        let files = setFiles(traveller.store)
        #expect(files.count == 1)
        _ = try await home.pass()
        let atHome = try await highlights(home, verse: 19_001_001)
        #expect(atHome == 1)
    }

    /// Two spellings of one name are two sets, as they are two files.
    @Test func aDeletedSetLeavesOneSpeltAnotherWay() async throws {
        let devices = try Devices()
        defer { devices.remove() }
        let (traveller, home, native) = (devices.traveller, devices.home, devices.native)
        let mine = "caf\u{E9}", theirs = "cafe\u{301}", verse = 19_001_001
        func save(_ id: String, _ name: String, _ client: Client) async throws {
            _ = try await client.library.saveHighlightSet(LampHighlightSet(id: id, name: name, translationID: "KJVs"))
            try await client.library.saveVerseHighlight(
                translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 7, setID: id
            )
            try await client.library.saveHighlightTheme(.init(
                setID: id, color: "112233", style: .highlight, name: "Hope", description: ""
            ))
        }
        try await save(mine, "Mine", traveller)
        for client in [traveller, home] { _ = try await client.pass() }
        for (id, name) in [(theirs, "Theirs"), ("other", "Other")] { try await save(id, name, native) }
        _ = try await native.pass()
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            _ = try await native.library.deleteHighlightSet(id: theirs)
        }
        _ = try await native.pass()

        _ = try await traveller.pass(secondStore: native.store)
        for client in [traveller, home] {
            _ = try await client.pass()
            #expect(try await client.library.highlightSets().contains { LampExactID.same($0.id, mine) })
            #expect(try await client.library.verseHighlights(translationID: "KJVs", reference: verse)
                .contains { LampExactID.same($0.setID, mine) })
            #expect(try await client.library.highlightThemes(setID: mine).count == 1)
        }
    }
}
