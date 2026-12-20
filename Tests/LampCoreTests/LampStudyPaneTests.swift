import Foundation
import LampCore
import LampTestSupport
import Testing

struct LampStudyPaneTests {
    private let villages = LampPinnedItem(
        kind: .bibleDictionaryEntry, moduleID: "ISBE", key: "villages", title: "Villages of Judea"
    )
    private let bethany = LampPinnedItem(
        kind: .lexiconEntry, moduleID: "Strong", key: "G963", title: "Bethany"
    )
    private let section = LampPinnedItem(kind: .bookSection, moduleID: "atlas", key: "2", title: "Judea")
    private let writing = LampPinnedItem(kind: .writing, moduleID: "mine", key: "42", title: "Sunday")

    @Test func pinNamesTheReplacementAndLinksAndPinsBothLeaveBackSteps() {
        let first = LampStudyPane().applying(.pin(villages))
        #expect(first.replaced == nil)
        #expect(first.pane.showing == .pinned(villages))
        #expect(first.pane.applying(.back).pane == first.pane)

        let second = first.pane.applying(.showTool(.notes)).pane.applying(.pin(bethany))
        #expect(second.replaced?.title == "Villages of Judea")
        #expect(second.toRecord == [bethany, villages])
        #expect(second.pane.backSteps == [villages])
        let link = second.pane.applying(.follow(section))
        let third = link.pane
        #expect(third.showing == .pinned(section))
        #expect(third.backSteps == [bethany, villages])
        #expect(link.toRecord == [section, bethany])

        let back = third.applying(.back).pane
        #expect(back.showing == .pinned(bethany))
        #expect(back.backSteps == [villages])
        #expect(third.applying(.back).toRecord == [bethany, section])
        #expect(back.applying(.back).pane.showing == .pinned(villages))
    }

    @Test func unpinReturnsToTheToolAndRecentChoosesByIdentity() {
        let pane = LampStudyPane(tool: .verse).applying(.pin(section)).pane.applying(.pin(writing)).pane
        let chosen = pane.applying(.chooseRecent(section.id, from: [writing, section]))
        #expect(chosen.replaced == writing)
        #expect(chosen.pane.showing == .pinned(section))
        #expect(chosen.toRecord == [section, writing])
        #expect(chosen.pane.applying(.chooseRecent(writing.id, from: [section])).pane == chosen.pane)

        let empty = chosen.pane.applying(.unpin).pane
        #expect(empty.pinned == nil)
        #expect(empty.showing == .tool(.verse))
        #expect(empty.backSteps.isEmpty)
        #expect(chosen.pane.applying(.unpin).toRecord == [section])
        #expect(empty.applying(.showPinned).pane == empty)
        #expect(empty.applying(.chooseRecent(writing.id, from: [writing])).pane.pinned == writing)
    }

    @Test func chatGivesBackThePinOrTheToolAndHiddenLinksDoNothing() {
        let pin = LampStudyPane().applying(.pin(villages)).pane.applying(.follow(bethany)).pane
        let tool = pin.applying(.showTool(.lexicon)).pane
        #expect(tool.showing == .tool(.lexicon))
        #expect(tool.applying(.follow(section)).pane == tool)
        #expect(tool.applying(.back).pane == tool)
        #expect(tool.applying(.showPinned).pane.showing == .pinned(bethany))
        for before in [pin, tool] {
            let chat = before.applying(.openChat).pane
            #expect(chat.isChatOpen)
            #expect(chat.showing == before.showing)
            #expect(chat.applying(.openChat).pane == chat)
            #expect(chat.applying(.follow(writing)).pane == chat)
            #expect(chat.applying(.back).pane == chat)
            #expect(chat.applying(.unpin).pane == chat)
            #expect(chat.applying(.closeChat).pane == before)
        }
    }

    @Test func aTitleCanChangeButKindAndBothIDsDistinguishPinsByBytes() throws {
        func item(_ module: String, _ key: String, _ kind: LampPinnedItem.Kind = .writing,
                  title: String = "Title") -> LampPinnedItem {
            LampPinnedItem(kind: kind, moduleID: module, key: key, title: title)
        }
        let a = item("é", "é")
        let b = item("e\u{301}", "é")
        let c = item("é", "e\u{301}")
        let d = item("é", "é", .bookSection)
        let pane = [a, b, c, d].reduce(LampStudyPane()) { $0.applying(.pin($1)).pane }
        let suite = TemporaryDefaults("LampRecentPinsIdentity")
        defer { suite.remove() }
        let recent = LampRecentPins(defaults: suite.defaults)
        for item in [a, b, c, d] { recent.record([item]) }
        #expect(recent.entries == [d, c, b, a])
        let renamed = pane.applying(.pin(item("é", "é", .bookSection, title: "New")))
        #expect(renamed.replaced == nil)
        #expect(renamed.pane.pinned?.title == "New")
        #expect(renamed.pane.backSteps == [c, b, a])
        recent.record(renamed.toRecord)
        #expect(recent.entries.first?.title == "New")
        recent.record([a])
        let updated = try #require(renamed.pane.pinned)
        #expect(recent.entries == [a, updated, c, b])
    }

    @Test func macToolIDsAndWindowDefault() {
        for (id, tool) in [("commentary", LampStudyPane.Tool.commentary), ("verse", .verse),
                           ("notes", .notes), ("dictionary", .lexicon)] {
            let sidebar = LampReaderTabSidebar(studyTool: id)
            #expect(sidebar.studyPane(defaultTool: "notes").showing == .tool(tool))
            #expect(LampReaderTabSidebar().studyPane(defaultTool: id).tool == tool)
        }
        let retired = LampReaderTabSidebar(studyTool: "translation")
        #expect(retired.studyPane(defaultTool: "notes").tool == .commentary)
    }

    @Test func phoneStoredModesIncludeDevotionalsAndChat() {
        #expect(LampStudyPane(phoneMode: "Notes") == LampStudyPane(tool: .notes))
        for mode in ["Commentary", "Devotionals", "unrecognised", nil] {
            #expect(LampStudyPane(phoneMode: mode) == LampStudyPane())
        }
        #expect(LampStudyPane(phoneMode: "Chat") == LampStudyPane(tool: .commentary, isChatOpen: true))
        #expect(LampStudyPane(phoneMode: "Chat", aiEnabled: false) == LampStudyPane())
    }

    @Test func aTabSavedBeforePinsKeepsItsEncodingAndLookup() throws {
        let data = Data("""
        {"id":"6B80098C-8DA4-4365-BB03-53C9EBA3E003","name":"John","isBlank":false,
         "location":{"translationID":"WEB","bookNumber":43,"chapterNumber":11,"verseReference":43011001},
         "chatID":"34BC53A5-1348-46C4-B11D-D537A5693392",
         "sidebar":{"pane":"chat","studyTool":"dictionary","dictionaryQuery":"Bethany",
                    "dictionaryKeys":["G963"],"dictionaryWord":"Bethany","analysisKeys":["G963","G964"]}}
        """.utf8)
        let tab = try JSONDecoder().decode(LampReaderTab.self, from: data)
        let before = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        let after = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(tab)) as? NSDictionary)
        #expect(before == after)
        #expect(tab.sidebar.studyPane() == LampStudyPane(tool: .lexicon, isChatOpen: true))
        #expect(tab.sidebar.studyPane(aiEnabled: false) == LampStudyPane(tool: .lexicon))
    }

    @Test func paneAndTabsRoundTripIndependentlyWithChatOverAPin() throws {
        let pane = [villages, bethany, section, writing].reduce(LampStudyPane(tool: .notes)) {
            $0.applying(.pin($1)).pane
        }.applying(.openChat).pane
        let phone = try JSONDecoder().decode(LampStudyPane.self, from: JSONEncoder().encode(pane))
        #expect(phone == pane)
        #expect(phone.gated(aiEnabled: true) == pane)
        #expect(phone.gated(aiEnabled: false) == pane.applying(.closeChat).pane)

        var tabs = LampReaderTabCollection()
        let first = tabs.selectedID
        var sidebar = LampReaderTabSidebar(dictionaryKeys: ["G963"])
        sidebar.setStudyPane(pane, isOpen: true)
        tabs.updateSelected(sidebar: sidebar)
        tabs.addBlank()
        var saved = try JSONDecoder().decode(LampReaderTabCollection.self, from: JSONEncoder().encode(tabs))
        #expect(saved.selectedTab?.sidebar.studyPane() == LampStudyPane())
        saved.select(first)
        #expect(saved.selectedTab?.sidebar.studyPane() == pane)
        #expect(saved.selectedTab?.sidebar.dictionaryKeys == ["G963"])
        #expect(saved.selectedTab?.sidebar.studyPane(aiEnabled: false).showing == .pinned(writing))
        sidebar.setStudyPane(pane.applying(.closeChat).pane, isOpen: false)
        #expect(sidebar.pane == nil)
        #expect(sidebar.studyPane().showing == .pinned(writing))
    }

    @Test func anUnknownKindCostsOnlyThePin() throws {
        var tab = LampReaderTab(location: .init(translationID: "WEB", bookNumber: 1, chapterNumber: 2),
                                name: "Genesis", chatID: UUID())
        tab.sidebar.setStudyPane(LampStudyPane(tool: .verse).applying(.pin(villages)).pane
            .applying(.pin(writing)).pane.applying(.openChat).pane, isOpen: true)
        let json = String(decoding: try JSONEncoder().encode(tab), as: UTF8.self)
        let future = json.replacingOccurrences(of: "\"writing\"", with: "\"map\"")
        let restored = try JSONDecoder().decode(LampReaderTab.self, from: Data(future.utf8))
        let study = restored.sidebar.studyPane()
        #expect(restored.id == tab.id && restored.location == tab.location)
        #expect(restored.name == tab.name && restored.chatID == tab.chatID)
        #expect(study.pinned == nil)
        #expect(study.isChatOpen)
        let uncovered = study.applying(.closeChat).pane
        #expect(uncovered.showing == .tool(.verse))
        #expect(uncovered.applying(.follow(section)).pane == uncovered)
        #expect(uncovered.applying(.back).pane == uncovered)
        #expect(study.backSteps == [villages])
        let recovered = study.applying(.chooseRecent(villages.id, from: [villages])).pane
        #expect(recovered.showing == .pinned(villages))
        #expect(!recovered.isChatOpen && recovered.backSteps.isEmpty)
    }

    @Test func backSkipsAnUnknownLinkBetweenVisitsToTheSamePlace() throws {
        let pane = [section, villages, writing, villages, bethany].reduce(LampStudyPane()) {
            $0.applying(.pin($1)).pane
        }
        let json = String(decoding: try JSONEncoder().encode(pane), as: UTF8.self)
        let future = json.replacingOccurrences(of: "\"writing\"", with: "\"map\"")
        let restored = try JSONDecoder().decode(LampStudyPane.self, from: Data(future.utf8))
        #expect(restored.showing == .pinned(bethany))
        #expect(restored.backSteps == [villages, section])
        #expect(restored.applying(.back).pane.applying(.back).pane.showing == .pinned(section))
    }

    @Test func bothHistoriesKeepTheNewestPlacesOnVisitAndOnDecode() throws {
        let items = (0...40).map { LampPinnedItem(kind: .bookSection, moduleID: "book", key: String($0), title: "A") }
        let pane = items.reduce(LampStudyPane()) { $0.applying(.pin($1)).pane }
        let newest = Array(items.dropLast().reversed())
        #expect(pane.backSteps == Array(newest.prefix(32)))
        let suite = TemporaryDefaults("LampRecentPinsBounds")
        defer { suite.remove() }
        let recent = LampRecentPins(defaults: suite.defaults)
        for item in items { recent.record([item]) }
        let stored = try #require(suite.defaults.data(forKey: LampRecentPins.key))
        let written = try JSONDecoder().decode([LampPinnedItem].self, from: stored)
        #expect(written == Array(items.reversed().prefix(12)))

        let unknown = LampPinnedItem(kind: .unknown, moduleID: "map", key: "0", title: "Map")
        let rows = String(decoding: try JSONEncoder().encode([unknown] + newest), as: UTF8.self)
        let data = Data("""
        {"studyTool":"notes","pins":{"item":{"kind":"writing","moduleID":"mine","key":"42","title":"Sunday"},
         "isShowing":true,"backSteps":\(rows)}}
        """.utf8)
        let loaded = try JSONDecoder().decode(LampReaderTabSidebar.self, from: data).studyPane()
        #expect(loaded.backSteps == Array(newest.prefix(32)))
        let oversized = try JSONEncoder().encode([unknown, writing, writing] + newest)
        let future = String(decoding: oversized, as: UTF8.self)
            .replacingOccurrences(of: "\"unknown\"", with: "\"futureKind\"")
        suite.defaults.set(Data(future.utf8), forKey: LampRecentPins.key)
        #expect(recent.entries == [writing] + newest.prefix(11))
    }

    @Test func twoTabsShareRecentButKeepTheirOwnPinAndBackSteps() throws {
        let suite = TemporaryDefaults("LampRecentPinsTabs")
        defer { suite.remove() }
        let first = LampRecentPins(defaults: suite.defaults)
        let second = LampRecentPins(defaults: try #require(suite.reopen()))
        var one = LampReaderTabSidebar()
        var two = LampReaderTabSidebar()
        let pin = one.studyPane().applying(.pin(villages))
        #expect(second.entries.isEmpty)
        one.setStudyPane(pin.pane, isOpen: true)
        #expect(one.pane == .study)
        first.record(pin.toRecord)
        #expect(second.entries == [villages])

        let other = two.studyPane().applying(.pin(writing))
        second.record(other.toRecord)
        let choice = other.pane.applying(.chooseRecent(villages.id, from: second.entries))
        two.setStudyPane(choice.pane, isOpen: true)
        second.record(choice.toRecord)
        #expect(first.entries == [villages, writing])
        #expect(two.studyPane().backSteps == [writing])
        #expect(one.studyPane() == pin.pane)
        let json = String(decoding: try JSONEncoder().encode(two), as: UTF8.self)
        #expect(!json.contains("\"recent\""))
    }

    @Test func savedPaneRecoversFieldsIndependently() throws {
        func decode(_ json: String) throws -> LampStudyPane {
            try JSONDecoder().decode(LampStudyPane.self, from: Data(json.utf8))
        }
        let entry = #"{"kind":"bibleDictionaryEntry","moduleID":"ISBE","key":"villages","title":"Villages of Judea"}"#
        let previous = String(decoding: try JSONEncoder().encode(writing), as: UTF8.self)
        let pin = #"{"item":\#(entry),"isShowing":true,"backSteps":[42,\#(previous)]}"#
        let expected = LampStudyPane().applying(.pin(writing)).pane.applying(.pin(villages)).pane
        #expect(try decode(#"{"tool":"map","pins":\#(pin)}"#) == expected)
        #expect(try decode(#"{"pins":\#(pin)}"#) == expected)
        #expect(try decode(#"{"tool":"verse","isChatOpen":true,"pins":42}"#)
                == LampStudyPane(tool: .verse, isChatOpen: true))
        let broken = try decode(#"{"pins":{"item":false,"isShowing":true,"backSteps":[42,\#(entry)]}}"#)
        #expect(broken.pinned == nil)
        #expect(broken.backSteps == [villages])
        var sidebar = LampReaderTabSidebar()
        sidebar.setStudyPane(broken, isOpen: false)
        #expect(sidebar.studyPane() == broken)
    }

    @Test func rebuildingSidebarPreservesPinsAndLookupAndOmitsEmptyPins() throws {
        let pane = LampStudyPane(tool: .verse).applying(.pin(section)).pane.applying(.follow(writing)).pane
        var sidebar = LampReaderTabSidebar(pane: .chat, studyTool: "dictionary", dictionaryQuery: "Beth",
                                           dictionaryKeys: ["G963"], dictionaryWord: "Bethany", analysisKeys: ["G964"])
        sidebar.setPins(from: pane)
        let data = try JSONEncoder().encode(sidebar)
        var decoded = try JSONDecoder().decode(LampReaderTabSidebar.self, from: data)
        let study = decoded.studyPane()
        #expect(study.isChatOpen && study.tool == .lexicon)
        #expect(study.showing == .pinned(writing))
        #expect(study.backSteps == [section])
        decoded.setStudyPane(study, isOpen: true)
        let encoded = try JSONEncoder().encode(decoded)
        #expect(try JSONDecoder().decode(LampReaderTabSidebar.self, from: encoded) == sidebar)
        decoded.setStudyPane(LampStudyPane(), isOpen: true)
        let empty = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any]
        #expect(try #require(empty)["pins"] == nil)
    }

    @Test func closingReturnsOnlyTheClosedTabsPinForRecent() {
        var tabs = LampReaderTabCollection()
        let first = tabs.selectedID
        var sidebar = LampReaderTabSidebar()
        sidebar.setStudyPane(LampStudyPane().applying(.pin(section)).pane, isOpen: false)
        tabs.updateSelected(sidebar: sidebar)
        #expect(tabs.closeWithRecent(first).toRecord.isEmpty)
        tabs.addBlank()
        #expect(tabs.closeWithRecent(first).toRecord == [section])
        #expect(tabs.closeWithRecent(first).toRecord.isEmpty)
    }

    @Test func choosingTheCurrentPinMovesItToTheTopOfRecent() {
        let pane = LampStudyPane().applying(.pin(section)).pane
        let items = [writing, section]
        for action in [LampStudyPane.Action.pin(section), .chooseRecent(section.id, from: items)] {
            let result = pane.applying(action)
            #expect(result.toRecord == [section])
            #expect(result.pane == pane)
        }
    }

    @Test func recentWritesAndNotifiesOnlyWhenEntriesChange() async throws {
        let suite = TemporaryDefaults("LampRecentPinsChanges")
        defer { suite.remove() }
        let recent = LampRecentPins(defaults: suite.defaults)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        let original = try encoder.encode([writing])
        suite.defaults.set(original, forKey: LampRecentPins.key)
        await confirmation(expectedCount: 1) { changed in
            let center = NotificationCenter.default
            let observer = center.addObserver(forName: LampRecentPins.didChange, object: suite.defaults,
                                              queue: nil) { _ in changed() }
            defer { center.removeObserver(observer) }
            recent.record([writing])
            #expect(suite.defaults.data(forKey: LampRecentPins.key) == original)
            recent.record([section])
            #expect(recent.entries == [section, writing])
        }
    }
}
