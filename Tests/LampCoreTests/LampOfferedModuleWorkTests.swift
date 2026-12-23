import Foundation
import GRDB
import LampCore
import LampModuleKit
import LampTestSupport
import Testing

/// The reader's work on a translation that has left the bundle: kept as it
/// was while none is held, and attached again once the download is installed.
struct LampOfferedModuleWorkTests {
    private let john = 43_003_016
    private let place = LampReaderLocation(translationID: "KJV", bookNumber: 43, chapterNumber: 3, verseReference: 43_003_016)
    private let fallback = LampReaderLocation(translationID: "BSB", bookNumber: 1, chapterNumber: 1)

    /// A bundle listing these translations, as the app's does. Padded by
    /// their number: a library knows a new bundle by its size.
    private func bundle(_ ids: [String], at url: URL) throws {
        try DatabaseQueue(path: url.path).write { db in
            try db.execute(sql: "CREATE TABLE translations(id TEXT, name TEXT, abbreviation TEXT, language TEXT)")
            for id in ids {
                try db.execute(sql: "INSERT INTO translations VALUES(?, ?, ?, 'en')", arguments: [id, id, id])
            }
            try db.execute(sql: "CREATE TABLE padding AS SELECT zeroblob(?) AS bytes", arguments: [ids.count * 20_000])
        }
    }

    @Test(arguments: ["KJV", "KJVs"])
    func highlightsOutliveTheBundledCopyAndAttachToTheInstalledOne(bundledID: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-offered-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let libraryURL = root.appendingPathComponent("Library")
        let old = root.appendingPathComponent("old.sqlite"), new = root.appendingPathComponent("new.sqlite")
        try bundle([bundledID, "BSB"], at: old)
        try bundle(["BSB"], at: new)

        let before = LampLibrary(rootURL: libraryURL, bundledModulesArchiveURL: old)
        #expect(Set(try await before.installedModules().map(\.id)) == [bundledID, "BSB"])
        try await before.saveVerseHighlight(
            translationID: bundledID, reference: john, startOffset: 0, endOffset: 3, color: "#34C759")
        try await before.saveHighlightSet(.init(id: "sermon", name: "Sermon", translationID: bundledID))
        try await before.saveVerseHighlight(
            translationID: bundledID, reference: john, startOffset: 4, endOffset: 7, setID: "sermon")
        let sets = try await before.highlightSets()
        let marks = try await before.verseHighlights(translationID: bundledID, reference: john)
        #expect(sets.count == 2 && marks.count == 2)

        // The update: a bundle without it, over the same library.
        let after = LampLibrary(rootURL: libraryURL, bundledModulesArchiveURL: new)
        #expect(try await after.installedModules().map(\.id) == ["BSB"])
        #expect(try await after.highlightSets() == sets)
        #expect(try await after.verseHighlights(translationID: "KJV", reference: john) == marks)

        let file = root.appendingPathComponent("KJV.lamp")
        _ = try LampModuleCompiler().compile(data: Data(#"""
            {"meta":{"schemaVersion":"1.0","id":"KJV","type":"translation","name":"King James Version","abbreviation":"KJV","language":"en","versification":"eng"},
             "books":[{"id":"John","name":"John","number":43,"testament":"NT","chapters":[{"chapter":3,"verses":[
               {"v":16,"content":{"text":"For God so loved the world"}}]}]}]}
            """#.utf8), sourceFilename: "KJV.json", destinationURL: file)
        #expect(try await after.install(from: file).id == "KJV")
        #expect(try await after.chapter(moduleID: bundledID, bookNumber: 43, chapterNumber: 3).verses.map(\.id) == [john])
        #expect(try await after.highlightSets(translationID: "KJV") == sets)
        #expect(try await after.verseHighlights(translationID: "KJV", reference: john) == marks)
    }

    @Test(arguments: ["KJV", "KJVs"])
    func tabsWaitForTheModuleAndComeBackAsTheyWere(savedID: String) throws {
        let temporary = TemporaryDefaults("lamp-offered-tabs-")
        defer { temporary.remove() }
        let session = UUID(), chat = UUID()
        func load(_ held: Set<String>) -> LampReaderTabCollection {
            LampReaderTabSessionStore.load(
                session: session, resumingLastSession: true, defaults: temporary.defaults,
                translationIDs: held, fallbackLocation: fallback)
        }
        var tabs = LampReaderTabCollection(initialLocation: .init(
            translationID: savedID, bookNumber: 43, chapterNumber: 3, verseReference: john))
        tabs.rename(tabs.selectedID, to: "Sunday Class")
        tabs.updateSelected(sidebar: .init(pane: .study, studyTool: "verse"))
        tabs.updateSelected(chatID: chat)
        var kept = try #require(tabs.selectedTab)
        kept.location = place
        LampReaderTabSessionStore.save(tabs, session: session, defaults: temporary.defaults)

        // Two launches without it, each saving what it loaded.
        for _ in 0..<2 {
            let without = load(["BSB"])
            #expect(without.tabs.map(\.location) == [fallback])
            #expect(without.selectedTab?.location == fallback)
            LampReaderTabSessionStore.save(without, session: session, defaults: temporary.defaults)
        }

        // At the next launch once it is installed, or in the open window.
        #expect(load(["BSB", "KJV"]).tabs.last == kept)
        var open = load(["BSB"])
        let reading = open.selectedID
        open.restoreAvailableLocations(translationIDs: ["BSB", "KJV"], fallbackLocation: fallback)
        #expect(open.tabs.map(\.location) == [fallback, place])
        #expect(open.tabs.last == kept)
        #expect(open.selectedID == reading)

        // A chat deleted meanwhile isn't brought back with its tab.
        var scrubbed = load(["BSB"])
        scrubbed.forgetChats([chat])
        scrubbed.restoreAvailableLocations(translationIDs: ["KJV"], fallbackLocation: nil)
        #expect(scrubbed.tabs.map(\.location) == [place])
        #expect(scrubbed.selectedTab?.chatID == nil)
    }

    /// The reader's last place and default can name the module that is gone.
    @Test(arguments: [true, false])
    func aFallbackInAModuleNotHeldNeverBecomesATab(hadTabs: Bool) throws {
        let temporary = TemporaryDefaults("lamp-offered-tabs-")
        defer { temporary.remove() }
        let session = UUID()
        func load(_ held: Set<String>) -> LampReaderTabCollection {
            LampReaderTabSessionStore.load(
                session: session, resumingLastSession: true, defaults: temporary.defaults,
                translationIDs: held, fallbackLocation: place)
        }
        let saved = LampReaderTabCollection(initialLocation: place)
        if hadTabs { LampReaderTabSessionStore.save(saved, session: session, defaults: temporary.defaults) }
        for _ in 0..<4 {
            let without = load(["BSB"])
            #expect(without.tabs.map(\.location) == [nil], "one tab, for the reader to be given a place")
            LampReaderTabSessionStore.save(without, session: session, defaults: temporary.defaults)
        }
        // Reading on elsewhere, only a tab the reader had open comes back.
        var moved = load(["BSB"])
        moved.updateSelected(location: fallback)
        moved.restoreAvailableLocations(translationIDs: ["BSB", "KJV"], fallbackLocation: nil)
        #expect(moved.tabs.map(\.location) == (hadTabs ? [fallback, place] : [fallback]))
        let after = load(["BSB", "KJV"])
        #expect(after.tabs.map(\.location) == [place])
        if hadTabs { #expect(after == saved) }
    }

    @Test func aWaitingTabHasAPlaceAndAnIDOfItsOwn() throws {
        let open = LampReaderTabCollection(initialLocation: fallback)
        let waiting = LampReaderTab(location: place)
        let nowhere = [(0, 3), (43, 0)].map {
            LampReaderTab(location: .init(translationID: "KJV", bookNumber: $0.0, chapterNumber: $0.1))
        }
        func encoded(_ value: some Encodable) throws -> Any {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        }
        var saved = try #require(encoded(open) as? [String: Any])
        saved["waitingTabs"] = try encoded([waiting, waiting, LampReaderTab(id: open.selectedID, location: place)] + nowhere)
        var read = try JSONDecoder().decode(
            LampReaderTabCollection.self, from: JSONSerialization.data(withJSONObject: saved))
        read.restoreAvailableLocations(translationIDs: ["BSB"], fallbackLocation: fallback)
        #expect(read.tabs == open.tabs)
        let resaved = try #require(encoded(read) as? [String: Any])
        #expect((resaved["waitingTabs"] as? [Any])?.count == 1, "one that can never open isn't kept")
        read.restoreAvailableLocations(translationIDs: ["BSB", "KJV"], fallbackLocation: fallback)
        #expect(read.tabs == open.tabs + [waiting])
    }

    @Test func waitingTabsThatCannotBeReadCostOnlyThemselves() throws {
        let tabs = LampReaderTabCollection(initialLocation: fallback)
        var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(tabs)) as? [String: Any])
        for waiting in [nil, "unreadable"] as [String?] {
            saved["waitingTabs"] = waiting
            let read = try JSONDecoder().decode(
                LampReaderTabCollection.self, from: JSONSerialization.data(withJSONObject: saved))
            #expect(read == tabs)
        }
    }

    @Test func aStoredDefaultIsKeptAndReadsAsTheModuleOnceHeld() throws {
        let key = "reader.defaultTranslationID"
        let here = TemporaryDefaults("lamp-offered-default-"), elsewhere = TemporaryDefaults("lamp-offered-default-")
        defer { here.remove(); elsewhere.remove() }
        elsewhere.defaults.set("KJV", forKey: key)
        // As it arrives from another device, in a library without the KJV.
        try LampPortableSettingsCodec.apply(LampPortableSettingsCodec.encode(from: elsewhere.defaults), to: here.defaults)
        let stored = try #require(here.defaults.string(forKey: key))
        #expect(stored == "KJV")
        #expect(LampTranslationID.held(stored, among: ["BSB"]) == nil)
        #expect(LampTranslationID.held(stored, among: ["BSB", "KJV"]) == "KJV")
    }
}
