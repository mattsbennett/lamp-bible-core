import Foundation
import LampModuleKit

public struct LampReaderLocation: Codable, Equatable, Hashable, Sendable {
    public let translationID: String
    public let bookNumber: Int
    public let chapterNumber: Int
    public let verseReference: Int?

    public init(
        translationID: String,
        bookNumber: Int,
        chapterNumber: Int,
        verseReference: Int? = nil
    ) {
        self.translationID = translationID
        self.bookNumber = bookNumber
        self.chapterNumber = chapterNumber
        self.verseReference = verseReference
    }

    /// Where a typed reference goes.
    ///
    /// One that names a verse — "John 3:16", "Ps 23:1-4" — carries it, so the
    /// reader lands on the verse rather than at the top of the chapter; one
    /// that names a chapter — "John 3", "1 Cor 13" — opens at the top. The two
    /// are told apart by the end of the range: a chapter named without verses
    /// is parsed as running to verse 999, which nobody types.
    public static func typed(
        reference startReference: Int,
        through endReference: Int,
        in translationID: String
    ) -> LampReaderLocation {
        let start = LampBibleReferenceFormatter.components(of: startReference)
        let namesAVerse = LampBibleReferenceFormatter.components(of: endReference).verse != 999
        return LampReaderLocation(
            translationID: translationID,
            bookNumber: start.book,
            chapterNumber: max(1, start.chapter),
            verseReference: namesAVerse ? startReference : nil
        )
    }
}

/// The column beside a tab's reader: whether it is open, on what, and where
/// the study pane was left.
///
/// Kept with the tab, so one tab can be read plainly while another keeps its
/// commentary open, and moving between them does not drag the column along.
///
/// Every field is read leniently. These are saved with the tabs, and a column
/// that could not be read must cost the column, never the tabs: a pane this
/// build does not know reads as closed, and anything else missing or
/// malformed reads as unset.
public struct LampReaderTabSidebar: Codable, Equatable, Sendable {
    public enum Pane: String, Codable, Sendable { case study, chat }

    /// The pane open beside the reader, or nil when the column is closed.
    public var pane: Pane?
    /// The study pane's tool, or nil for whatever a new tab starts on.
    public var studyTool: String?
    /// What was typed into the dictionary's search field.
    public var dictionaryQuery: String
    /// The dictionary entry being read: the Strong's keys it was looked up
    /// by, and the word that led there. Empty when nothing has been looked up.
    public var dictionaryKeys: [String]
    public var dictionaryWord: String?
    /// The Strong's analyses opened over the dictionary entry, the one shown
    /// last: each companion followed from an analysis goes on the end, and
    /// Back takes it off. Empty when the entry itself is showing.
    public var analysisKeys: [String]
    private var pins: LampStudyPane.Pins?

    /// Only a tab without a choice inherits the window's last tool. A
    /// retired tool ID falls back to Commentary, as on a new installation.
    public func studyPane(defaultTool: String = "commentary", aiEnabled: Bool = true) -> LampStudyPane {
        var study = LampStudyPane(
            tool: LampStudyPane.Tool(rawValue: studyTool ?? defaultTool) ?? .commentary,
            isChatOpen: pane == .chat
        )
        if let pins { study.pins = pins }
        return study.gated(aiEnabled: aiEnabled)
    }

    /// Closing the column keeps its selection and the word being studied.
    public mutating func setStudyPane(_ study: LampStudyPane, isOpen: Bool) {
        pane = isOpen ? (study.isChatOpen ? .chat : .study) : nil
        studyTool = study.tool.rawValue
        setPins(from: study)
    }

    /// Carry the pin and Back into a rebuilt sidebar, leaving its column
    /// and tool choices alone.
    public mutating func setPins(from study: LampStudyPane) {
        pins = study.pinned == nil && study.backSteps.isEmpty ? nil : study.pins
    }

    public init(
        pane: Pane? = nil,
        studyTool: String? = nil,
        dictionaryQuery: String = "",
        dictionaryKeys: [String] = [],
        dictionaryWord: String? = nil,
        analysisKeys: [String] = []
    ) {
        self.pane = pane
        self.studyTool = studyTool
        self.dictionaryQuery = dictionaryQuery
        self.dictionaryKeys = dictionaryKeys
        self.dictionaryWord = dictionaryWord
        self.analysisKeys = analysisKeys
    }

    private enum CodingKeys: String, CodingKey {
        case pane, studyTool, dictionaryQuery, dictionaryKeys, dictionaryWord, analysisKeys, pins
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func lenient<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? values.decodeIfPresent(type, forKey: key)) ?? nil
        }
        // By name, so a pane added later is unknown here rather than a
        // failure: a tab saved with it open opens here with the column shut.
        pane = lenient(String.self, .pane).flatMap(Pane.init(rawValue:))
        studyTool = lenient(String.self, .studyTool)
        dictionaryQuery = lenient(String.self, .dictionaryQuery) ?? ""
        dictionaryKeys = lenient([String].self, .dictionaryKeys) ?? []
        dictionaryWord = lenient(String.self, .dictionaryWord)
        analysisKeys = lenient([String].self, .analysisKeys) ?? []
        pins = lenient(LampStudyPane.Pins.self, .pins)
    }
}

public struct LampReaderTab: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var location: LampReaderLocation?
    /// What the reader called this tab, or nil to be named after wherever it
    /// is. A named tab keeps its name as it is read on through the book,
    /// which is the point of naming one: it is the place you are keeping,
    /// not the chapter you are at.
    public var name: String?
    public var sidebar: LampReaderTabSidebar
    /// The chat this tab is on, or nil until one is opened in it.
    ///
    /// Held rather than claimed on sight: a tab nobody chats in should leave
    /// nothing behind in the library, so the chat is taken up the first time
    /// its pane is opened and not when the tab is made. A copy of a tab does
    /// not copy this — a copy is a new tab, and the conversation stays with
    /// the tab it was had in.
    public var chatID: UUID?
    /// A new tab nothing has been chosen in yet: it shows the passage
    /// chooser, not a chapter, until a passage is chosen in it. Kept apart
    /// from having no place, which a tab still opening also has, and which a
    /// tab restored without one is dropped for.
    public var isBlank: Bool

    public init(
        id: UUID = UUID(),
        location: LampReaderLocation? = nil,
        name: String? = nil,
        sidebar: LampReaderTabSidebar = LampReaderTabSidebar(),
        chatID: UUID? = nil,
        isBlank: Bool = false
    ) {
        self.id = id
        self.location = location
        self.name = name
        self.sidebar = sidebar
        self.chatID = chatID
        self.isBlank = isBlank
    }

    private enum CodingKeys: String, CodingKey { case id, location, name, sidebar, chatID, isBlank }

    /// Tabs saved before they kept a column decode with it closed. A column
    /// that cannot be read is closed too, rather than failing the tab, which
    /// would fail the whole session: the store falls back to a fresh one.
    /// A place that cannot be read is no place, for the same reason; the
    /// collection then drops that tab as it does one whose translation went.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        location = (try? values.decodeIfPresent(LampReaderLocation.self, forKey: .location)) ?? nil
        name = try values.decodeIfPresent(String.self, forKey: .name)
        sidebar = ((try? values.decodeIfPresent(LampReaderTabSidebar.self, forKey: .sidebar)) ?? nil)
            ?? LampReaderTabSidebar()
        // A chat that cannot be read is no chat: the tab opens its pane on a
        // new conversation, and the old one is still in the list to go back to.
        chatID = (try? values.decodeIfPresent(UUID.self, forKey: .chatID)) ?? nil
        isBlank = (try? values.decodeIfPresent(Bool.self, forKey: .isBlank)) ?? false
    }

    /// A name worth keeping, or nil. Blank is not a name, and a tab given one
    /// by accident goes back to being named after its chapter.
    public static func trimmedName(_ name: String?) -> String? {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Lightweight tab state independent from the loaded chapter. The active reader
/// model can load one location at a time while each tab retains its own place.
public struct LampReaderTabCollection: Codable, Equatable, Sendable {
    public private(set) var tabs: [LampReaderTab]
    public private(set) var selectedID: UUID
    /// Tabs on an offered module this library doesn't hold: out of the tab
    /// bar, saved with the others, and put back once it is installed.
    private var waitingTabs: [LampReaderTab] = []

    public init(initialLocation: LampReaderLocation? = nil) {
        let tab = LampReaderTab(location: initialLocation)
        tabs = [tab]
        selectedID = tab.id
    }

    private enum CodingKeys: String, CodingKey { case tabs, selectedID, waitingTabs }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTabs = try values.decode([LampReaderTab].self, forKey: .tabs)
        let decodedSelection = try values.decodeIfPresent(UUID.self, forKey: .selectedID)
        var seenIDs = Set<UUID>()
        var restoredTabs = decodedTabs.filter { seenIDs.insert($0.id).inserted }
        if restoredTabs.isEmpty { restoredTabs = [LampReaderTab()] }
        tabs = restoredTabs
        selectedID = decodedSelection.flatMap { id in restoredTabs.contains { $0.id == id } ? id : nil }
            ?? restoredTabs[0].id
        // Unreadable, they cost themselves and never the open tabs.
        waitingTabs = ((try? values.decodeIfPresent([LampReaderTab].self, forKey: .waitingTabs)) ?? [])
            .filter { seenIDs.insert($0.id).inserted }
    }

    /// Module removal must not prevent the remaining tabs from reopening.
    /// Called again once an offered module is installed, this puts its tabs
    /// back after the others. A fallback in a translation that isn't held is
    /// no place: its tab is left for the reader to be given one.
    public mutating func restoreAvailableLocations(
        translationIDs: Set<String>,
        fallbackLocation: LampReaderLocation?
    ) {
        func resolved(_ location: LampReaderLocation) -> LampReaderLocation? {
            LampTranslationID.held(location.translationID, among: translationIDs).map {
                LampReaderLocation(
                    translationID: $0,
                    bookNumber: location.bookNumber,
                    chapterNumber: location.chapterNumber,
                    verseReference: location.verseReference
                )
            }
        }
        func isPlace(_ location: LampReaderLocation) -> Bool {
            location.bookNumber >= 1 && location.chapterNumber >= 1
        }
        tabs += waitingTabs
        // A renamed translation is resolved before a tab is judged by it.
        // Judged exactly, a window of tabs saved in "ESVs" was deleted on the
        // first launch after the rename — the tabs, their places, and what
        // was attached to them — because the id they named was no longer
        // installed under that spelling.
        for index in tabs.indices {
            if let held = tabs[index].location.flatMap(resolved) { tabs[index].location = held }
        }
        waitingTabs = tabs.filter { tab in
            guard let location = tab.location, isPlace(location),
                  !translationIDs.contains(location.translationID) else { return false }
            return LampOfferedModule.all.contains { $0.isHeld(among: [location.translationID]) }
        }
        tabs.removeAll { tab in
            // A new tab has no place and is kept: it reopens as it was left.
            guard let location = tab.location else { return !tab.isBlank }
            return !translationIDs.contains(location.translationID) || !isPlace(location)
        }
        if tabs.isEmpty {
            tabs = [LampReaderTab(location: fallbackLocation.flatMap(resolved).flatMap { isPlace($0) ? $0 : nil })]
        }
        if !tabs.contains(where: { $0.id == selectedID }) { selectedID = tabs[0].id }
    }

    public var selectedTab: LampReaderTab? {
        tabs.first { $0.id == selectedID }
    }

    /// Records where the open tab is.
    ///
    /// Nothing is not a place, and does not replace one. The reader has no
    /// place while it is still opening, or between a translation going and
    /// another being chosen, and every caller hands this whatever the reader
    /// has at that moment — so taking nil literally let a tab with a chapter
    /// in it be emptied by a passing moment, and the tab came back on
    /// whatever the app was last reading instead of its own chapter.
    public mutating func updateSelected(location: LampReaderLocation?) {
        guard let location, let index = tabs.firstIndex(where: { $0.id == selectedID })
        else { return }
        tabs[index].location = location
        // A passage chosen in a new tab makes it an ordinary one.
        tabs[index].isBlank = false
    }

    /// Puts the open tab on a chat, or on none.
    public mutating func updateSelected(chatID: UUID?) {
        guard let index = tabs.firstIndex(where: { $0.id == selectedID }),
              tabs[index].chatID != chatID else { return }
        tabs[index].chatID = chatID
    }

    /// Every chat the tabs are on, for a window to hold and to release.
    public var chatIDs: [UUID] { tabs.compactMap(\.chatID) }

    /// Forgets a chat wherever the tabs are on it.
    ///
    /// For the chats a scrub took: the tab stays where it is and opens its
    /// pane on a new conversation rather than on a workspace that has gone.
    public mutating func forgetChats(_ gone: Set<UUID>) {
        guard !gone.isEmpty else { return }
        for index in tabs.indices where tabs[index].chatID.map(gone.contains) == true {
            tabs[index].chatID = nil
        }
        for index in waitingTabs.indices where waitingTabs[index].chatID.map(gone.contains) == true {
            waitingTabs[index].chatID = nil
        }
    }

    /// Records the open tab's column. Unlike its place, which the reader
    /// holds until it is written back, the column is written as it changes.
    public mutating func updateSelected(sidebar: LampReaderTabSidebar) {
        guard let index = tabs.firstIndex(where: { $0.id == selectedID }),
              tabs[index].sidebar != sidebar else { return }
        tabs[index].sidebar = sidebar
    }

    @discardableResult
    public mutating func add(location: LampReaderLocation?) -> UUID {
        let tab = LampReaderTab(location: location)
        tabs.append(tab)
        selectedID = tab.id
        return tab.id
    }

    /// Opens a new tab with nothing in it yet, at the end, and selects it:
    /// it shows the passage chooser until a passage is chosen in it.
    @discardableResult
    public mutating func addBlank() -> UUID {
        let tab = LampReaderTab(isBlank: true)
        tabs.append(tab)
        selectedID = tab.id
        return tab.id
    }

    @discardableResult
    public mutating func select(_ id: UUID) -> LampReaderLocation? {
        guard let tab = tabs.first(where: { $0.id == id }) else {
            return selectedTab?.location
        }
        selectedID = tab.id
        return tab.location
    }

    /// Names a tab, or takes its name away when `name` is blank.
    public mutating func rename(_ id: UUID, to name: String?) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].name = LampReaderTab.trimmedName(name)
    }

    /// Opens a copy of `id` beside it, at the same place, under the same name
    /// and with the same column, and selects it.
    ///
    /// The copy goes next to the tab it came from rather than at the end,
    /// since "duplicate this one" means the one you right-clicked, and a copy
    /// that appears somewhere else has to be found again.
    @discardableResult
    public mutating func duplicate(_ id: UUID) -> LampReaderLocation? {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        // Without the chat: a copy is a new tab, and the conversation stays
        // with the tab it was had in.
        let copy = LampReaderTab(
            location: tabs[index].location, name: tabs[index].name, sidebar: tabs[index].sidebar,
            isBlank: tabs[index].isBlank
        )
        tabs.insert(copy, at: index + 1)
        selectedID = copy.id
        return copy.location
    }

    /// Moves a tab to `index` among the tabs, as a dragged tab lands where it
    /// is dropped. The open tab stays open: moving one is not choosing it.
    public mutating func move(_ id: UUID, to index: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: min(max(index, 0), tabs.count))
    }

    /// A reader always keeps one tab. Closing the selected tab chooses the tab to
    /// its right, or the previous tab when the closed tab was last.
    /// Use closeWithRecent when keeping the closed pin in Recent.
    @discardableResult
    public mutating func close(_ id: UUID) -> LampReaderLocation? {
        closeWithRecent(id).location
    }

    /// Pass toRecord to LampRecentPins after closing, just as for a pane
    /// action. A long-held pin may have fallen out of Recent.
    public mutating func closeWithRecent(_ id: UUID) -> (location: LampReaderLocation?, toRecord: [LampPinnedItem]) {
        guard tabs.count > 1,
              let index = tabs.firstIndex(where: { $0.id == id }) else {
            return (selectedTab?.location, [])
        }
        let wasSelected = selectedID == id
        let closed = tabs.remove(at: index)
        if wasSelected {
            selectedID = tabs[min(index, tabs.count - 1)].id
        }
        return (selectedTab?.location, closed.sidebar.studyPane().pinned.map { [$0] } ?? [])
    }
}

/// Each reader window's tabs, kept under the session that window took up.
///
/// There was one snapshot for the whole app, written by whichever window
/// changed its tabs last. One window never noticed. Two did: they overwrote
/// each other as they were read in, and at the next launch both opened on the
/// same tabs, because the same snapshot was all there was to open on. Scene
/// storage was meant to keep them apart, and cannot: macOS throws it away on a
/// clean quit, which is the very moment it was there for.
///
/// Kept in the `UserDefaults` the app names: the Mac keeps them in a suite of
/// their own (`ReaderTabSessionStore.store` there).
public enum LampReaderTabSessionStore {
    private static let lastSessionKey = "reader.tabs.lastSession"
    private static let sessionsKey = "reader.tabs.sessions"
    /// How many windows' tabs are kept, most recently saved first. Far more
    /// than are ever open at once; the cap is only so that sessions cannot
    /// pile up unread for as long as the app is installed.
    static let keptSessions = 24

    static func key(for session: UUID) -> String {
        "reader.tabs.session.\(session.uuidString)"
    }

    /// Copies the tabs kept in `old` into `new` where `new` has none yet:
    /// for an app that moves where it keeps them.
    public static func adoptEarlierSessions(from old: UserDefaults, into new: UserDefaults) {
        guard new.stringArray(forKey: sessionsKey) == nil, new.data(forKey: lastSessionKey) == nil else { return }
        if let last = old.data(forKey: lastSessionKey) { new.set(last, forKey: lastSessionKey) }
        guard let sessions = old.stringArray(forKey: sessionsKey) else { return }
        for session in sessions {
            let key = "reader.tabs.session.\(session)"
            if let data = old.data(forKey: key) { new.set(data, forKey: key) }
        }
        new.set(sessions, forKey: sessionsKey)
    }

    /// The sessions tabs have been saved under, the most recently saved first.
    public static func sessions(defaults: UserDefaults) -> [UUID] {
        (defaults.stringArray(forKey: sessionsKey) ?? []).compactMap(UUID.init(uuidString:))
    }

    /// Which session a window opening now should take up, and nil for none —
    /// which means start one.
    ///
    /// With no other window holding a session, the most recent: a relaunch
    /// should hand a window back the tabs it was interrupted in, and so
    /// should closing a window and opening another. Beside a window that
    /// already holds one, a session of its own, because a second window was
    /// opened to read something else and not to mirror the first.
    ///
    /// The same shape as the rule the chats used to need. Chats no longer
    /// guess — a tab remembers the one it is on, and any other is chosen from
    /// the list — but a window's tabs have nowhere else to be remembered, so
    /// here the guess stands.
    public static func claimingSession(from sessions: [UUID], heldBy held: Set<UUID>) -> UUID? {
        guard held.isEmpty else { return nil }
        return sessions.first { !held.contains($0) }
    }

    /// The tabs for `session`.
    ///
    /// A session with none of its own falls back to the last tabs any window
    /// saved, but only when this window is picking up where the app left off.
    /// A second window opened beside one starts at the chapter being read
    /// instead: it was opened to read something else, and handing it a copy of
    /// the other window's tabs — which it would then save over — is how the
    /// two came to share one set in the first place.
    public static func load(
        session: UUID,
        resumingLastSession: Bool,
        defaults: UserDefaults,
        translationIDs: Set<String>,
        fallbackLocation: LampReaderLocation?
    ) -> LampReaderTabCollection {
        var collection = [
            defaults.data(forKey: key(for: session)),
            resumingLastSession ? defaults.data(forKey: lastSessionKey) : nil,
        ]
            .compactMap { $0 }
            .lazy
            .compactMap { try? JSONDecoder().decode(LampReaderTabCollection.self, from: $0) }
            // Without the fallback, which would be taken for a tab the
            // reader had open; it is used below, where it can be opened.
            .first ?? LampReaderTabCollection()
        collection.restoreAvailableLocations(
            translationIDs: translationIDs, fallbackLocation: fallbackLocation
        )
        return collection
    }

    public static func save(
        _ collection: LampReaderTabCollection,
        session: UUID,
        defaults: UserDefaults
    ) {
        guard let data = try? JSONEncoder().encode(collection) else { return }
        defaults.set(data, forKey: key(for: session))
        // Kept as well, so that a session with no tabs of its own — the first
        // window after this app learned to keep them apart, or after a chat
        // was deleted — still opens on what was last being read.
        defaults.set(data, forKey: lastSessionKey)
        var sessions = [session.uuidString]
            + (defaults.stringArray(forKey: sessionsKey) ?? [])
                .filter { $0 != session.uuidString }
        for forgotten in sessions.dropFirst(keptSessions) {
            defaults.removeObject(forKey: "reader.tabs.session.\(forgotten)")
        }
        sessions = Array(sessions.prefix(keptSessions))
        defaults.set(sessions, forKey: sessionsKey)
    }
}
