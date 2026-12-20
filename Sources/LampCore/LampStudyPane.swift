import LampModuleKit

/// A place in a module, with the title to show even before the module opens.
public struct LampPinnedItem: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case bibleDictionaryEntry, lexiconEntry, bookSection, writing, unknown

        public init(from decoder: Decoder) throws {
            let name = try decoder.singleValueContainer().decode(String.self)
            self = Self(rawValue: name) ?? .unknown
        }
    }

    public struct ID: Hashable, Sendable {
        public let kind: Kind
        public let moduleID: LampExactID
        public let key: LampExactID
    }

    public let kind: Kind
    public let moduleID: String
    /// The entry key, book section ID or writing ID within the module.
    public let key: String
    public let title: String

    public init(kind: Kind, moduleID: String, key: String, title: String) {
        self.kind = kind
        self.moduleID = moduleID
        self.key = key
        self.title = title
    }

    public var id: ID {
        ID(kind: kind, moduleID: LampExactID(moduleID), key: LampExactID(key))
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title
    }
}

/// One study pane per Mac reader tab or phone reader.
public struct LampStudyPane: Codable, Equatable, Sendable {
    /// Raw values are the Mac's saved tool IDs.
    public enum Tool: String, Codable, CaseIterable, Sendable {
        case commentary, verse, notes
        case lexicon = "dictionary"
    }

    public enum Showing: Equatable, Sendable {
        case tool(Tool)
        case pinned(LampPinnedItem)
    }

    public enum Action: Sendable {
        case showTool(Tool), showPinned
        case pin(LampPinnedItem), chooseRecent(LampPinnedItem.ID, from: [LampPinnedItem]), unpin
        case follow(LampPinnedItem), back
        case openChat, closeChat
    }

    public static let backLimit = 32

    public private(set) var tool: Tool
    public private(set) var isChatOpen: Bool
    var pins = Pins()

    public var pinned: LampPinnedItem? { pins.item }
    public var backSteps: [LampPinnedItem] { pins.backSteps }

    /// What the pane shows, also the destination of Chat's close control.
    /// Opening Chat leaves this selection in place underneath it.
    public var showing: Showing {
        if pins.isShowing, let pinned { return .pinned(pinned) }
        return .tool(tool)
    }

    public init(tool: Tool = .commentary, isChatOpen: Bool = false) {
        self.tool = tool
        self.isChatOpen = isChatOpen
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tool = (try? values.decode(Tool.self, forKey: .tool)) ?? .commentary
        isChatOpen = (try? values.decode(Bool.self, forKey: .isChatOpen)) ?? false
        pins = (try? values.decode(Pins.self, forKey: .pins)) ?? Pins()
    }

    /// Apply the current AI setting after restoring a saved pane.
    public func gated(aiEnabled: Bool) -> Self {
        var pane = self
        if !aiEnabled { pane.isChatOpen = false }
        return pane
    }

    /// The phone kept a writing collection but no selected writing to pin.
    public init(phoneMode: String?, aiEnabled: Bool = true) {
        switch phoneMode {
        case "Notes": self.init(tool: .notes)
        case "Chat": self = Self(isChatOpen: true).gated(aiEnabled: aiEnabled)
        case "Commentary", "Devotionals": self.init()
        default: self.init()
        }
    }

    /// The caller can name the displaced item before accepting a pin.
    /// Only after accepting the change, pass toRecord to LampRecentPins.
    public func applying(_ action: Action) -> (pane: Self, replaced: LampPinnedItem?, toRecord: [LampPinnedItem]) {
        var next = self
        var explicitPin = false
        var replaced: LampPinnedItem?
        switch action {
        case .openChat:
            next.isChatOpen = true
        case .closeChat:
            next.isChatOpen = false
        case .showTool(let choice):
            next.isChatOpen = false
            next.tool = choice
            next.pins.isShowing = false
        case .showPinned:
            guard pinned != nil else { break }
            next.isChatOpen = false
            next.pins.isShowing = true
        case .pin(let item):
            guard item.kind != .unknown else { break }
            next.isChatOpen = false
            explicitPin = true
            replaced = next.pins.visit(item)
        case .chooseRecent(let id, let recent):
            guard let item = recent.first(where: { $0.id == id }) else { break }
            return applying(.pin(item))
        case .unpin:
            guard !isChatOpen, pinned != nil else { break }
            next.pins = Pins()
        case .follow(let item):
            guard !isChatOpen, pins.isShowing, item.kind != .unknown else { break }
            _ = next.pins.visit(item)
        case .back:
            guard !isChatOpen, pins.isShowing, let previous = backSteps.first else { break }
            next.pins.backSteps.removeFirst()
            next.pins.item = previous
        }
        // Keep the new pin available to other tabs and the displaced
        // place available even if it had fallen out of Recent.
        var toRecord: [LampPinnedItem] = []
        if let current = next.pinned, explicitPin || current != pinned { toRecord.append(current) }
        if let pinned, pinned.id != next.pinned?.id { toRecord.append(pinned) }
        return (next, replaced, toRecord)
    }

    /// The Mac already stores the tool and the open column with the tab.
    /// Only the pin and its history need a new key there.
    struct Pins: Codable, Equatable, Sendable {
        var item: LampPinnedItem?
        var isShowing = false
        var backSteps: [LampPinnedItem] = []

        init() {}

        mutating func visit(_ destination: LampPinnedItem) -> LampPinnedItem? {
            isShowing = true
            guard item?.id != destination.id else {
                item = destination
                return nil
            }
            let previous = item
            if let previous {
                backSteps.insert(previous, at: 0)
                if backSteps.count > backLimit { backSteps.removeLast() }
            } else if backSteps.first?.id == destination.id {
                // After losing the saved pin, revisiting the first surviving
                // step consumes it so Back still goes somewhere.
                backSteps.removeFirst()
            }
            item = destination
            return previous
        }

        private enum CodingKeys: CodingKey {
            case item, isShowing, backSteps
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let saved = try? values.decode(LampPinnedItem.self, forKey: .item)
            item = saved?.kind == .unknown ? nil : saved
            isShowing = item != nil && (try? values.decode(Bool.self, forKey: .isShowing)) == true

            guard var list = try? values.nestedUnkeyedContainer(forKey: .backSteps) else { return }
            while !list.isAtEnd, backSteps.count < backLimit {
                guard let decoder = try? list.superDecoder() else { break }
                guard let place = try? LampPinnedItem(from: decoder), place.kind != .unknown else { continue }
                // Skipping a link can bring two visits to the same place
                // together. Back should still go somewhere.
                if place.id != (backSteps.last ?? item)?.id { backSteps.append(place) }
            }
        }
    }
}
