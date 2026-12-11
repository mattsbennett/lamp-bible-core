import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// A reader window's tabs: each keeps its own place, name, column and chat,
/// and a window's tabs are kept under the session it took up, apart from any
/// other window's.
struct LampReaderTabsTests {
    @Test func readerTabsRetainIndependentLocationsAndAlwaysKeepOneTab() throws {
        let genesis = LampReaderLocation(
            translationID: "WEB",
            bookNumber: 1,
            chapterNumber: 1,
            verseReference: 1_001_001
        )
        let john = LampReaderLocation(
            translationID: "WEB",
            bookNumber: 43,
            chapterNumber: 1,
            verseReference: 43_001_001
        )
        var tabs = LampReaderTabCollection(initialLocation: genesis)
        let genesisID = try #require(tabs.selectedTab?.id)

        let johnID = tabs.add(location: john)
        #expect(tabs.tabs.count == 2)
        #expect(tabs.selectedID == johnID)
        #expect(tabs.selectedTab?.location == john)

        #expect(tabs.select(genesisID) == genesis)
        tabs.updateSelected(location: LampReaderLocation(
            translationID: "WEB",
            bookNumber: 1,
            chapterNumber: 2
        ))
        #expect(tabs.selectedTab?.location?.chapterNumber == 2)

        #expect(tabs.close(genesisID) == john)
        #expect(tabs.tabs.count == 1)
        #expect(tabs.selectedID == johnID)
        _ = tabs.close(johnID)
        #expect(tabs.tabs.count == 1)
    }

    /// A dragged tab lands where it is dropped, and the open tab stays the
    /// open one: moving a tab is not choosing it.
    @Test func aDraggedTabLandsWhereDroppedAndTheOpenTabStaysOpen() {
        func at(_ book: Int) -> LampReaderLocation {
            LampReaderLocation(translationID: "WEB", bookNumber: book, chapterNumber: 1)
        }
        var tabs = LampReaderTabCollection(initialLocation: at(1))
        let first = tabs.tabs[0].id
        let second = tabs.add(location: at(2))
        let third = tabs.add(location: at(3))
        tabs.move(first, to: 2)
        #expect(tabs.tabs.map(\.id) == [second, third, first])
        #expect(tabs.selectedID == third)
        tabs.move(first, to: 0)
        #expect(tabs.tabs.map(\.id) == [first, second, third])
        // Past either end is the end, not a lost tab.
        tabs.move(second, to: 99)
        #expect(tabs.tabs.map(\.id) == [first, third, second])
        tabs.move(second, to: -4)
        #expect(tabs.tabs.map(\.id) == [second, first, third])
        tabs.move(UUID(), to: 0)
        #expect(tabs.tabs.count == 3)
    }

    /// A tab is named for where it is until someone names it themselves, and
    /// then it keeps that name wherever it is read on to — which is the point
    /// of naming one.
    @Test func anamedTabKeepsItsNameAsItIsReadOn() {
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        var tabs = LampReaderTabCollection(initialLocation: genesis)
        let id = tabs.selectedID

        tabs.rename(id, to: "Sunday Class")
        #expect(tabs.selectedTab?.name == "Sunday Class")

        tabs.updateSelected(location: LampReaderLocation(
            translationID: "WEB", bookNumber: 43, chapterNumber: 3
        ))
        #expect(tabs.selectedTab?.name == "Sunday Class", "reading on does not rename it")
    }

    /// Blank is not a name: a tab given one by accident goes back to being
    /// named after its chapter, which is also how the menu clears a name.
    @Test func ablankNameTakesTheNameAway() {
        var tabs = LampReaderTabCollection(
            initialLocation: LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        )
        let id = tabs.selectedID
        tabs.rename(id, to: "  Sunday Class  ")
        #expect(tabs.selectedTab?.name == "Sunday Class", "and the spaces around it are not part of it")

        tabs.rename(id, to: "   ")
        #expect(tabs.selectedTab?.name == nil)
        tabs.rename(id, to: "Named again")
        tabs.rename(id, to: nil)
        #expect(tabs.selectedTab?.name == nil)
    }

    /// The copy goes beside the tab it came from, not at the end: "duplicate
    /// this one" means the one pointed at, and a copy that turns up elsewhere
    /// has to be found again.
    @Test func aduplicatedTabOpensBesideItsOriginal() throws {
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        let john = LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3)
        var tabs = LampReaderTabCollection(initialLocation: genesis)
        let genesisID = tabs.selectedID
        let johnID = tabs.add(location: john)
        tabs.rename(genesisID, to: "Sunday Class")

        let copied = tabs.duplicate(genesisID)

        #expect(copied == genesis)
        #expect(tabs.tabs.count == 3)
        #expect(tabs.tabs.map(\.id).firstIndex(of: johnID) == 2, "the copy went in between")
        let copy = try #require(tabs.tabs.first { $0.id != genesisID && $0.id != johnID })
        #expect(tabs.tabs[1].id == copy.id)
        #expect(copy.location == genesis)
        #expect(copy.name == "Sunday Class", "a copy of a named tab is named too")
        #expect(tabs.selectedID == copy.id, "and it is the one you are now in")
    }

    @Test func duplicatingATabThatIsNotThereChangesNothing() {
        var tabs = LampReaderTabCollection(
            initialLocation: LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        )
        let before = tabs

        #expect(tabs.duplicate(UUID()) == nil)
        #expect(tabs == before)
    }

    @Test func readerTabsRoundTripOrderSelectionAndVerseLocations() throws {
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 2, verseReference: 1_002_003)
        let john = LampReaderLocation(translationID: "KJV", bookNumber: 43, chapterNumber: 3, verseReference: 43_003_016)
        var tabs = LampReaderTabCollection(initialLocation: genesis)
        let firstID = tabs.selectedID
        tabs.add(location: john)
        tabs.select(firstID)

        let restored = try JSONDecoder().decode(LampReaderTabCollection.self, from: JSONEncoder().encode(tabs))
        #expect(restored == tabs)
        #expect(restored.tabs.map(\.location) == [genesis, john])
        #expect(restored.selectedID == firstID)
    }

    /// A name is part of the tab, so it comes back with it.
    @Test func anameSurvivesBeingWrittenDownAndReadBack() throws {
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 2)
        var tabs = LampReaderTabCollection(initialLocation: genesis)
        tabs.rename(tabs.selectedID, to: "Sunday Class")
        tabs.add(location: LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3))

        let restored = try JSONDecoder().decode(
            LampReaderTabCollection.self, from: JSONEncoder().encode(tabs)
        )

        #expect(restored.tabs.map(\.name) == ["Sunday Class", nil])
    }

    /// Tabs written by a Lamp that had no names decode as tabs with none,
    /// rather than failing and taking the whole session with them.
    @Test func tabsWrittenBeforeNamesExistedStillOpen() throws {
        let json = Data(#"""
            {"tabs":[{"id":"6B1E4B2E-0A5E-4F3E-9E62-9B1B2C3D4E5F",
            "location":{"translationID":"WEB","bookNumber":1,"chapterNumber":1}}],
            "selectedID":"6B1E4B2E-0A5E-4F3E-9E62-9B1B2C3D4E5F"}
            """#.utf8)

        let restored = try JSONDecoder().decode(LampReaderTabCollection.self, from: json)

        #expect(restored.tabs.count == 1)
        #expect(restored.tabs[0].name == nil)
        #expect(restored.tabs[0].location?.bookNumber == 1)
    }

    /// Each tab keeps its own column, so one can be read plainly while another
    /// keeps its commentary open, and moving between them does not drag the
    /// column along.
    @Test func eachTabKeepsItsOwnColumn() throws {
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        var tabs = LampReaderTabCollection(initialLocation: genesis)
        let studyID = tabs.selectedID
        let open = LampReaderTabSidebar(
            pane: .study, studyTool: "dictionary",
            dictionaryQuery: "logos", dictionaryKeys: ["G3056"], dictionaryWord: "Word",
            analysisKeys: ["G3056", "G2316"]
        )
        tabs.updateSelected(sidebar: open)

        let plainID = tabs.add(location: genesis)
        #expect(tabs.selectedTab?.sidebar == LampReaderTabSidebar(), "a new tab starts with its column shut")

        tabs.select(studyID)
        #expect(tabs.selectedTab?.sidebar == open)
        tabs.select(plainID)
        #expect(tabs.selectedTab?.sidebar.pane == nil)

        tabs.duplicate(studyID)
        #expect(tabs.selectedTab?.sidebar == open, "a copy keeps the column it was copied with")

        let restored = try JSONDecoder().decode(
            LampReaderTabCollection.self, from: JSONEncoder().encode(tabs)
        )
        #expect(restored == tabs, "and the column is saved with the tab")
    }

    /// Tabs written by a Lamp that kept no column per tab open with it shut,
    /// rather than failing and taking the whole session with them.
    @Test func tabsWrittenBeforeColumnsExistedStillOpen() throws {
        let json = Data(#"""
            {"tabs":[{"id":"6B1E4B2E-0A5E-4F3E-9E62-9B1B2C3D4E5F","name":"Sunday Class",
            "location":{"translationID":"WEB","bookNumber":1,"chapterNumber":1}}],
            "selectedID":"6B1E4B2E-0A5E-4F3E-9E62-9B1B2C3D4E5F"}
            """#.utf8)

        let restored = try JSONDecoder().decode(LampReaderTabCollection.self, from: json)

        #expect(restored.tabs.count == 1)
        #expect(restored.tabs[0].name == "Sunday Class")
        #expect(restored.tabs[0].sidebar == LampReaderTabSidebar())
    }

    /// A pane a later Lamp adds is unknown here: that tab opens with its column
    /// shut, keeping whatever else it can read, and its neighbours are untouched.
    /// A column that cannot be read at all costs only the column.
    @Test func acolumnThisBuildCannotReadCostsOnlyTheColumn() throws {
        let json = Data(#"""
            {"tabs":[
            {"id":"6B1E4B2E-0A5E-4F3E-9E62-9B1B2C3D4E5F",
             "location":{"translationID":"WEB","bookNumber":1,"chapterNumber":1},
             "sidebar":{"pane":"timeline","studyTool":"notes","dictionaryKeys":7}},
            {"id":"7C2F5C3F-1B6F-4A4F-8F73-AC2C3D4E5F60",
             "location":{"translationID":"WEB","bookNumber":43,"chapterNumber":1},
             "sidebar":"not a column"},
            {"id":"8D3A6D4A-2C7A-4B5A-9A84-BD3D4E5F6071",
             "location":{"translationID":"WEB","bookNumber":45,"chapterNumber":8},
             "sidebar":{"pane":"study","studyTool":"commentary","analysisKeys":"G26"}}],
            "selectedID":"6B1E4B2E-0A5E-4F3E-9E62-9B1B2C3D4E5F"}
            """#.utf8)

        let restored = try JSONDecoder().decode(LampReaderTabCollection.self, from: json)

        #expect(restored.tabs.count == 3)
        #expect(restored.tabs[0].sidebar.pane == nil)
        #expect(restored.tabs[0].sidebar.studyTool == "notes")
        #expect(restored.tabs[0].sidebar.dictionaryKeys.isEmpty)
        #expect(restored.tabs[1].sidebar == LampReaderTabSidebar())
        #expect(restored.tabs[2].sidebar.pane == .study)
        #expect(restored.tabs[2].sidebar.analysisKeys.isEmpty, "an unreadable analysis costs only the analysis")
    }

    /// A place that cannot be read costs that tab, not the window's tabs: the
    /// store would otherwise fall back to a fresh session and lose them all.
    @Test func atabWhosePlaceCannotBeReadCostsOnlyThatTab() throws {
        let suite = "reader-tabs-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = UUID()
        let json = Data(#"""
            {"tabs":[
            {"id":"6B1E4B2E-0A5E-4F3E-9E62-9B1B2C3D4E5F","location":{"translationID":"WEB","bookNumber":"one"}},
            {"id":"7C2F5C3F-1B6F-4A4F-8F73-AC2C3D4E5F60","name":"Sunday Class",
             "location":{"translationID":"WEB","bookNumber":43,"chapterNumber":3}}],
            "selectedID":"6B1E4B2E-0A5E-4F3E-9E62-9B1B2C3D4E5F"}
            """#.utf8)
        defaults.set(json, forKey: LampReaderTabSessionStore.key(for: session))

        let restored = LampReaderTabSessionStore.load(
            session: session,
            resumingLastSession: false,
            defaults: defaults,
            translationIDs: ["WEB"],
            fallbackLocation: LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        )

        #expect(restored.tabs.map(\.name) == ["Sunday Class"])
        #expect(restored.selectedTab?.location?.bookNumber == 43)
    }

    @Test func readerTabSessionSurvivesRelaunchAndSavesClosedTabs() throws {
        let suite = "reader-tabs-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        let john = LampReaderLocation(translationID: "KJV", bookNumber: 43, chapterNumber: 3)
        var tabs = LampReaderTabCollection(initialLocation: genesis)
        let firstID = tabs.selectedID
        tabs.add(location: john)
        tabs.close(firstID)
        let session = UUID()
        LampReaderTabSessionStore.save(tabs, session: session, defaults: defaults)

        let relaunchedDefaults = try #require(UserDefaults(suiteName: suite))
        let restored = LampReaderTabSessionStore.load(
            session: session, resumingLastSession: true, defaults: relaunchedDefaults,
            translationIDs: ["WEB", "KJV"], fallbackLocation: genesis
        )
        #expect(restored == tabs)
        #expect(restored.tabs.count == 1)
        #expect(restored.selectedTab?.location == john)
    }

    @Test func tabsSavedByAnEarlierLampAreTakenUpOnce() throws {
        let oldSuite = "reader-tabs-old-\(UUID().uuidString)"
        let newSuite = "reader-tabs-new-\(UUID().uuidString)"
        let old = try #require(UserDefaults(suiteName: oldSuite))
        let new = try #require(UserDefaults(suiteName: newSuite))
        defer {
            old.removePersistentDomain(forName: oldSuite)
            new.removePersistentDomain(forName: newSuite)
        }
        let john = LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3)
        let tabs = LampReaderTabCollection(initialLocation: john)
        let session = UUID()
        LampReaderTabSessionStore.save(tabs, session: session, defaults: old)

        LampReaderTabSessionStore.adoptEarlierSessions(from: old, into: new)
        let restored = LampReaderTabSessionStore.load(
            session: session, resumingLastSession: true, defaults: new,
            translationIDs: ["WEB"], fallbackLocation: john
        )
        #expect(restored == tabs)
        #expect(LampReaderTabSessionStore.sessions(defaults: new) == [session])

        // Once the new store has tabs of its own, the old ones stay where they are.
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        let later = UUID()
        LampReaderTabSessionStore.save(LampReaderTabCollection(initialLocation: genesis), session: later, defaults: old)
        LampReaderTabSessionStore.adoptEarlierSessions(from: old, into: new)
        #expect(LampReaderTabSessionStore.sessions(defaults: new) == [session])
    }

    /// ⌘T opens a tab at once, so a new tab must not take up the chat open
    /// in the tab it came from: an open chat pane starts a conversation
    /// workspace in the synced library, and holding ⌘T would make one per
    /// key repeat.
    @Test func aNewTabOpensWithItsColumnShutAndNoChat() {
        let john = LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3)
        var tabs = LampReaderTabCollection(initialLocation: john)
        tabs.updateSelected(sidebar: LampReaderTabSidebar(pane: .chat))
        tabs.updateSelected(chatID: UUID())

        let added = tabs.add(location: john)
        let tab = tabs.tabs.first { $0.id == added }
        #expect(tabs.selectedID == added)
        #expect(tab?.sidebar.pane == nil)
        #expect(tab?.chatID == nil)
    }

    /// A new tab is empty until a passage is chosen in it, and stays so
    /// through a relaunch: the place it lacks is not a place lost.
    @Test func aNewTabIsBlankUntilAPassageIsChosen() throws {
        let john = LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3)
        var tabs = LampReaderTabCollection(initialLocation: john)
        let blank = tabs.addBlank()
        #expect(tabs.selectedID == blank)
        #expect(tabs.selectedTab?.isBlank == true)
        #expect(tabs.selectedTab?.location == nil)

        // Saved and read back, and through the check that drops tabs whose
        // translation has gone, it is still there and still blank.
        let data = try JSONEncoder().encode(tabs)
        var restored = try JSONDecoder().decode(LampReaderTabCollection.self, from: data)
        restored.restoreAvailableLocations(translationIDs: ["WEB"], fallbackLocation: john)
        #expect(restored.tabs.count == 2)
        #expect(restored.selectedTab?.isBlank == true)

        // A copy of it is a new tab too.
        restored.duplicate(blank)
        #expect(restored.selectedTab?.isBlank == true)

        // Nothing is not a passage; a passage makes it an ordinary tab.
        tabs.updateSelected(location: nil)
        #expect(tabs.selectedTab?.isBlank == true)
        let romans = LampReaderLocation(translationID: "WEB", bookNumber: 45, chapterNumber: 8)
        tabs.updateSelected(location: romans)
        #expect(tabs.selectedTab?.isBlank == false)
        #expect(tabs.selectedTab?.location == romans)
    }

    /// A tab with no place that is not a new tab — one saved while still
    /// opening — is still dropped on restore, as it was.
    @Test func aTabWithNoPlaceThatIsNotNewIsStillDropped() {
        let john = LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3)
        var tabs = LampReaderTabCollection(initialLocation: john)
        tabs.add(location: nil)
        tabs.restoreAvailableLocations(translationIDs: ["WEB"], fallbackLocation: john)
        #expect(tabs.tabs.count == 1)
        #expect(tabs.selectedTab?.location == john)
    }

    @Test func aTabDoesNotLoseItsChapterToAReaderWithNoPlace() {
        let john = LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3)
        var tabs = LampReaderTabCollection(initialLocation: john)

        // What every caller hands this is whatever the reader has at that
        // moment, and while it is opening — or between translations — it has
        // nothing. That must not empty a tab that knows where it is.
        tabs.updateSelected(location: nil)
        #expect(tabs.selectedTab?.location == john)

        let psalm = LampReaderLocation(translationID: "WEB", bookNumber: 19, chapterNumber: 23)
        tabs.updateSelected(location: psalm)
        #expect(tabs.selectedTab?.location == psalm, "a real place still moves it")
    }

    @Test func aTabKeepsItsOwnConversationAndACopyDoesNot() throws {
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        var tabs = LampReaderTabCollection(initialLocation: genesis)
        let chat = UUID()
        tabs.updateSelected(chatID: chat)
        #expect(tabs.selectedTab?.chatID == chat)
        #expect(tabs.chatIDs == [chat])

        // A copy is a new tab: the conversation stays with the one it was had
        // in, rather than two tabs arriving on one transcript.
        tabs.duplicate(tabs.selectedID)
        #expect(tabs.selectedTab?.chatID == nil)
        #expect(tabs.chatIDs == [chat])

        // And it survives being saved and read back.
        let restored = try JSONDecoder().decode(
            LampReaderTabCollection.self, from: try JSONEncoder().encode(tabs)
        )
        #expect(restored == tabs)
    }

    @Test func aTabSavedBeforeChatsDecodesWithoutOne() throws {
        let saved = """
        {"selectedID":"11111111-1111-1111-1111-111111111111","tabs":[
          {"id":"11111111-1111-1111-1111-111111111111",
           "location":{"translationID":"WEB","bookNumber":1,"chapterNumber":1}}
        ]}
        """
        let restored = try JSONDecoder().decode(
            LampReaderTabCollection.self, from: Data(saved.utf8)
        )
        #expect(restored.tabs.count == 1)
        #expect(restored.tabs[0].chatID == nil)
    }

    @Test func aChatThatCannotBeReadCostsTheChatAndNotTheTab() throws {
        let saved = """
        {"selectedID":"11111111-1111-1111-1111-111111111111","tabs":[
          {"id":"11111111-1111-1111-1111-111111111111",
           "location":{"translationID":"WEB","bookNumber":1,"chapterNumber":1},
           "chatID":"not a chat"}
        ]}
        """
        let restored = try JSONDecoder().decode(
            LampReaderTabCollection.self, from: Data(saved.utf8)
        )
        #expect(restored.tabs.count == 1, "the tab is still there")
        #expect(restored.tabs[0].chatID == nil, "and opens its pane on a new conversation")
        #expect(restored.tabs[0].location?.bookNumber == 1)
    }

    @Test func aScrubbedConversationIsForgottenAndTheTabStays() throws {
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        let john = LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3)
        var tabs = LampReaderTabCollection(initialLocation: genesis)
        let kept = UUID()
        let gone = UUID()
        tabs.updateSelected(chatID: kept)
        tabs.add(location: john)
        tabs.updateSelected(chatID: gone)

        tabs.forgetChats([gone])
        #expect(tabs.selectedTab?.chatID == nil)
        #expect(tabs.selectedTab?.location == john, "the tab stays where it is")
        #expect(tabs.chatIDs == [kept])
    }

    @Test func aWindowResumingTakesTheLastSessionAndASecondStartsItsOwn() {
        let recent = UUID()
        let older = UUID()
        // Nothing held: a launch, so the window comes back to the session it
        // was interrupted in.
        #expect(
            LampReaderTabSessionStore.claimingSession(from: [recent, older], heldBy: []) == recent
        )
        // Beside a window that holds one: nil, which means a session of its
        // own. A second window was opened to read something else.
        #expect(
            LampReaderTabSessionStore.claimingSession(from: [recent, older], heldBy: [recent]) == nil
        )
        #expect(LampReaderTabSessionStore.claimingSession(from: [], heldBy: []) == nil)
    }

    @Test func twoWindowsKeepTheirOwnTabsAcrossARelaunch() throws {
        let suite = "reader-tabs-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        let john = LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3)
        let window = UUID()
        let otherWindow = UUID()
        let windowTabs = LampReaderTabCollection(initialLocation: genesis)
        let otherWindowTabs = LampReaderTabCollection(initialLocation: john)
        LampReaderTabSessionStore.save(windowTabs, session: window, defaults: defaults)
        // Saved second, so the shared snapshot is this one. Before, that is
        // all either window had to open on, and both opened on John.
        LampReaderTabSessionStore.save(otherWindowTabs, session: otherWindow, defaults: defaults)

        #expect(LampReaderTabSessionStore.load(
            session: window, resumingLastSession: true, defaults: defaults,
            translationIDs: ["WEB"], fallbackLocation: nil
        ) == windowTabs)
        #expect(LampReaderTabSessionStore.load(
            session: otherWindow, resumingLastSession: true, defaults: defaults,
            translationIDs: ["WEB"], fallbackLocation: nil
        ) == otherWindowTabs)
    }

    @Test func aWindowOpenedBesideAnotherStartsAtWhatIsBeingReadAndNotOnItsTabs() throws {
        let suite = "reader-tabs-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        let john = LampReaderLocation(translationID: "WEB", bookNumber: 43, chapterNumber: 3)
        var open = LampReaderTabCollection(initialLocation: genesis)
        open.add(location: john)
        LampReaderTabSessionStore.save(open, session: UUID(), defaults: defaults)

        let second = LampReaderTabSessionStore.load(
            session: UUID(), resumingLastSession: false, defaults: defaults,
            translationIDs: ["WEB"], fallbackLocation: genesis
        )
        #expect(second.tabs.count == 1)
        #expect(second.selectedTab?.location == genesis)

        // The first window after a launch does take them up, which is how the
        // tabs saved before this app kept them per window are not lost.
        let first = LampReaderTabSessionStore.load(
            session: UUID(), resumingLastSession: true, defaults: defaults,
            translationIDs: ["WEB"], fallbackLocation: genesis
        )
        #expect(first == open)
    }

    @Test func oldSessionsTabsAreForgottenRatherThanKeptForEver() throws {
        let suite = "reader-tabs-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let genesis = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        let oldest = UUID()
        LampReaderTabSessionStore.save(
            LampReaderTabCollection(initialLocation: genesis), session: oldest, defaults: defaults
        )
        let newest = (0..<LampReaderTabSessionStore.keptSessions).map { _ in UUID() }
        for session in newest {
            LampReaderTabSessionStore.save(
                LampReaderTabCollection(initialLocation: genesis), session: session, defaults: defaults
            )
        }
        #expect(defaults.data(forKey: LampReaderTabSessionStore.key(for: oldest)) == nil)
        #expect(defaults.data(forKey: LampReaderTabSessionStore.key(for: try #require(newest.first))) != nil)
        #expect(defaults.data(forKey: LampReaderTabSessionStore.key(for: try #require(newest.last))) != nil)

        // Saving again moves a session back to the front, so the one in daily
        // use is not forgotten because others were opened around it.
        LampReaderTabSessionStore.save(
            LampReaderTabCollection(initialLocation: genesis),
            session: try #require(newest.first), defaults: defaults
        )
        LampReaderTabSessionStore.save(
            LampReaderTabCollection(initialLocation: genesis), session: UUID(), defaults: defaults
        )
        #expect(defaults.data(forKey: LampReaderTabSessionStore.key(for: try #require(newest.first))) != nil)
    }

    @Test func removedTranslationsFallBackToAnAvailableTab() {
        let available = LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1)
        let removed = LampReaderLocation(translationID: "removed", bookNumber: 43, chapterNumber: 3)
        var tabs = LampReaderTabCollection(initialLocation: available)
        let firstID = tabs.selectedID
        tabs.add(location: removed)
        tabs.restoreAvailableLocations(translationIDs: ["WEB"], fallbackLocation: available)
        #expect(tabs.tabs.count == 1)
        #expect(tabs.selectedID == firstID)
        #expect(tabs.selectedTab?.location == available)

        tabs.restoreAvailableLocations(translationIDs: [], fallbackLocation: nil)
        #expect(tabs.tabs.count == 1)
        #expect(tabs.selectedTab != nil)
        #expect(tabs.selectedTab?.location == nil)
    }

    @Test func savedTabDecodingRepairsEmptyDuplicateAndMissingSelections() throws {
        let empty = try JSONDecoder().decode(LampReaderTabCollection.self, from: Data(#"{"tabs":[]}"#.utf8))
        #expect(empty.tabs.count == 1)
        #expect(empty.selectedTab != nil)

        let tab = LampReaderTab(location: LampReaderLocation(translationID: "WEB", bookNumber: 1, chapterNumber: 1))
        let duplicateData = try JSONSerialization.data(withJSONObject: [
            "tabs": try JSONSerialization.jsonObject(with: JSONEncoder().encode([tab, tab])),
            "selectedID": UUID().uuidString,
        ])
        let repaired = try JSONDecoder().decode(LampReaderTabCollection.self, from: duplicateData)
        #expect(repaired.tabs == [tab])
        #expect(repaired.selectedID == tab.id)
    }

    @Test func unreadableTabSessionFallsBackToThePreviousReadingLocation() throws {
        let suite = "reader-tabs-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let previousLocation = LampReaderLocation(translationID: "WEB", bookNumber: 19, chapterNumber: 23)
        let session = UUID()
        defaults.set(Data("not JSON".utf8), forKey: LampReaderTabSessionStore.key(for: session))
        let restored = LampReaderTabSessionStore.load(
            session: session, resumingLastSession: true, defaults: defaults,
            translationIDs: ["WEB"], fallbackLocation: previousLocation
        )
        #expect(restored.tabs.count == 1)
        #expect(restored.selectedTab?.location == previousLocation)
    }
}

/// Where a reference typed into the passage picker opens.
///
/// The picker parses what is typed with the search's own parser, which packs
/// a chapter named without verses as running from verse 1 to verse 999. That
/// 999 is the only thing telling "John 3" from "John 3:1".
struct LampReaderTypedLocationTests {
    private func location(_ typed: String) -> LampReaderLocation? {
        guard let reference = LampSearchQuery(typed).reference else { return nil }
        return LampReaderLocation.typed(
            reference: reference.startReference,
            through: reference.endReference,
            in: "bsb"
        )
    }

    /// A chapter opens at the top: nothing in it is singled out.
    @Test func aChapterOpensWithNoVerseInMind() {
        let john3 = location("John 3")
        #expect(john3?.bookNumber == 43)
        #expect(john3?.chapterNumber == 3)
        #expect(john3?.verseReference == nil)
    }

    /// A verse is carried, so the reader lands on it rather than at the top
    /// of a chapter the reader has to then look through.
    @Test func aVerseIsCarriedToTheReader() {
        #expect(location("John 3:16")?.verseReference == 43_003_016)
        #expect(location("John 3:16")?.chapterNumber == 3)
    }

    /// A range lands on where it starts.
    @Test func aRangeLandsOnItsFirstVerse() {
        #expect(location("Ps 23:1-4")?.verseReference == 19_023_001)
    }

    /// A range of whole chapters still has no verse in mind: its end is the
    /// 999 a chapter is parsed as running to.
    @Test func aRangeOfChaptersOpensAtTheStartOfTheFirst() {
        let johnThreeToFour = location("John 3-4")
        #expect(johnThreeToFour?.chapterNumber == 3)
        #expect(johnThreeToFour?.verseReference == nil)
    }

    @Test func theTranslationIsTheOneTheFieldWasSetTo() {
        #expect(location("John 3")?.translationID == "bsb")
    }
}
