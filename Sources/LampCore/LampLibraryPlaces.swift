/// A destination in the Library. Declaration order is display order.
public enum LampLibraryPlace: String, CaseIterable, Identifiable, Sendable {
    case today, reader, search
    case bibles, books, dictionaries, commentaries, plans, quizzes
    case writing, decks, notesAndHighlights, chats
    case modules

    public var id: Self { self }
    public var order: Int { Self.allCases.firstIndex(of: self)! }

    public enum GroupID: CaseIterable, Sendable {
        case top, readingAndStudy, myWork, modules

        public var title: String? {
            switch self {
            case .top, .modules: nil
            case .readingAndStudy: "Reading & Study"
            case .myWork: "My Work"
            }
        }
    }

    public var group: GroupID {
        switch self {
        case .today, .reader, .search: .top
        case .bibles, .books, .dictionaries, .commentaries, .plans, .quizzes: .readingAndStudy
        case .writing, .decks, .notesAndHighlights, .chats: .myWork
        case .modules: .modules
        }
    }

    private var label: (name: String, symbol: String) {
        switch self {
        case .today: ("Today", "calendar")
        case .reader: ("Reader", "book")
        case .search: ("Search", "magnifyingglass")
        case .bibles: ("Bibles", "text.book.closed")
        case .books: ("Books", "book.closed")
        case .dictionaries: ("Dictionaries & Lexicons", "character.book.closed")
        case .commentaries: ("Commentaries", "text.bubble")
        case .plans: ("Reading Plans", "checklist")
        case .quizzes: ("Quizzes", "questionmark.bubble")
        case .writing: ("Writing", "pencil.line")
        case .decks: ("Decks", "rectangle.stack")
        case .notesAndHighlights: ("Notes & Highlights", "highlighter")
        case .chats: ("Chats", "bubble.left.and.bubble.right")
        case .modules: ("Modules", "square.stack.3d.up")
        }
    }

    public var displayName: String { label.name }
    public var systemImage: String { label.symbol }

    /// A line under the name, for the iPhone's Library; the Mac's sidebar shows names only.
    public var subtitle: String? {
        switch self {
        case .bibles: "Translations & original texts"
        case .plans, .quizzes: "Installed and your own"
        case .chats: "Reader and writing chats"
        default: nil
        }
    }

    public var needsAI: Bool { self == .chats }

    public var section: LampApplicationSection? {
        LampApplicationSection.allCases.first { $0.libraryPlace == self }
    }
}

extension LampApplicationSection {
    public var libraryPlace: LampLibraryPlace {
        switch self {
        case .today: .today
        case .reader: .reader
        case .search: .search
        case .books: .books
        case .dictionaries: .dictionaries
        case .plans: .plans
        case .quizzes: .quizzes
        case .devotionals: .writing
        case .decks: .decks
        case .modules: .modules
        }
    }
}

public enum LampLibraryPlaces {
    public static let title = "Library"
    public static let systemImage = "books.vertical"

    public struct Group: Identifiable, Equatable, Sendable {
        public let id: LampLibraryPlace.GroupID
        public let places: [LampLibraryPlace]
        public var title: String? { id.title }
    }

    /// Only places the app can open, grouped in Library order.
    public static func groups(available: Set<LampLibraryPlace>, aiEnabled: Bool) -> [Group] {
        let visible = LampLibraryPlace.allCases.filter {
            available.contains($0) && (aiEnabled || !$0.needsAI)
        }
        return LampLibraryPlace.GroupID.allCases.compactMap { group in
            let places = visible.filter { $0.group == group }
            return places.isEmpty ? nil : Group(id: group, places: places)
        }
    }
}
