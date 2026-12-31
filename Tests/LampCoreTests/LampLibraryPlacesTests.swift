import LampCore
import Testing

struct LampLibraryPlacesTests {
    private let all = Set(LampLibraryPlace.allCases)

    @Test func libraryOrderAndGroups() {
        let groups = LampLibraryPlaces.groups(available: all, aiEnabled: true)
        #expect(groups.map(\.id) == [.top, .readingAndStudy, .myWork, .modules])
        #expect(groups.map(\.title) == [nil, "Reading & Study", "My Work", nil])
        #expect(groups.map(\.places) == [
            [.today, .reader, .search],
            [.bibles, .books, .dictionaries, .commentaries, .plans, .quizzes],
            [.writing, .decks, .notesAndHighlights, .chats],
            [.modules],
        ])
        #expect(groups.flatMap(\.places).map(\.order) == Array(0..<14))
    }

    @Test func omitsUnavailablePlaces() {
        let groups = LampLibraryPlaces.groups(available: [.today, .search, .books], aiEnabled: true)
        #expect(groups.flatMap(\.places) == [.today, .search, .books])
    }

    @Test func onlyChatsNeedsAI() {
        #expect(all.filter(\.needsAI) == [.chats])
        let groups = LampLibraryPlaces.groups(available: all, aiEnabled: false)
        #expect(groups.flatMap(\.places) == LampLibraryPlace.allCases.filter { $0 != .chats })
    }

    @Test func omitsEmptyGroups() {
        let groups = LampLibraryPlaces.groups(available: [.reader, .chats, .modules], aiEnabled: false)
        #expect(groups.map(\.id) == [.top, .modules])
    }

    @Test func libraryNamesAndSubtitles() {
        #expect(LampLibraryPlaces.title == "Library")
        let names = LampLibraryPlace.allCases.map(\.displayName)
        #expect(names == [
            "Today", "Reader", "Search", "Bibles", "Books", "Dictionaries & Lexicons",
            "Commentaries", "Reading Plans", "Quizzes", "Writing", "Decks", "Notes & Highlights",
            "Chats", "Modules",
        ])
        for name in names {
            #expect(!name.lowercased().contains("presentation"))
            #expect(!name.lowercased().contains("devotional"))
        }
        let subtitles = Dictionary(uniqueKeysWithValues: all.compactMap { place in
            place.subtitle.map { (place, $0) }
        })
        #expect(subtitles == [
            .bibles: "Translations & original texts", .plans: "Installed and your own",
            .quizzes: "Installed and your own", .chats: "Reader and writing chats",
        ])
    }

    @Test func distinctLibrarySymbols() {
        let symbols = all.map(\.systemImage) + [LampLibraryPlaces.systemImage]
        #expect(Set(symbols).count == symbols.count)
    }

    @Test func librarySectionsRoundTrip() {
        let sections = Dictionary(uniqueKeysWithValues: all.compactMap { place in
            place.section.map { (place, $0) }
        })
        #expect(sections == [
            .today: .today, .reader: .reader, .search: .search, .books: .books,
            .dictionaries: .dictionaries, .plans: .plans, .quizzes: .quizzes,
            .writing: .devotionals, .decks: .decks, .modules: .modules,
        ])
        for section in LampApplicationSection.allCases {
            #expect(section.libraryPlace.section == section)
        }
        for place in all {
            if let section = place.section {
                #expect(section.libraryPlace == place)
            }
        }
    }
}
