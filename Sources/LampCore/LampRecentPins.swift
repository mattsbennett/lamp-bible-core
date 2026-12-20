import Foundation

/// All reader tabs on this device share one list. Read it afresh so a
/// second window sees changes made since it opened.
public struct LampRecentPins {
    public static let key = "study.recentPins"
    public static let capacity = 12

    /// Posted with the writing UserDefaults as its object. Observe with a nil
    /// object to refresh across windows using separate handles to one suite.
    public static let didChange = Notification.Name("LampRecentPins.didChange")

    private static let lock = NSLock()
    private let defaults: UserDefaults

    /// Apps should pass their own defaults suite, shared by their windows.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var entries: [LampPinnedItem] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode(History.self, from: data))?.items ?? []
    }

    /// Record a pane transition's places in newest-first order.
    public func record(_ items: [LampPinnedItem]) {
        guard !items.isEmpty else { return }
        let changed = Self.lock.withLock {
            let previous = entries
            var history = History()
            for item in items + previous { history.append(item) }
            guard history.items != previous,
                  let data = try? JSONEncoder().encode(history.items) else { return false }
            defaults.set(data, forKey: Self.key)
            return true
        }
        if changed {
            NotificationCenter.default.post(name: Self.didChange, object: defaults)
        }
    }

    private struct History: Decodable {
        var items: [LampPinnedItem] = []

        init() {}

        init(from decoder: Decoder) throws {
            var list = try decoder.unkeyedContainer()
            while !list.isAtEnd, items.count < capacity {
                let row = try list.superDecoder()
                if let item = try? LampPinnedItem(from: row) { append(item) }
            }
        }

        mutating func append(_ item: LampPinnedItem) {
            guard items.count < capacity, item.kind != .unknown,
                  !items.contains(where: { $0.id == item.id }) else { return }
            items.append(item)
        }
    }
}
