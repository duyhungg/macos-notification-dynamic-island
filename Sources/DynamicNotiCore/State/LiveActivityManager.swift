import Foundation

public struct LiveActivityManager: Sendable, Equatable {
    private var items: [String: LiveActivityItem] = [:]

    public init() {}

    public var allItems: [LiveActivityItem] {
        items.values.sorted { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority > rhs.priority
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    public var hasActiveActivities: Bool {
        !items.isEmpty
    }

    public var primaryActivity: LiveActivityItem? {
        allItems.first
    }

    public var secondaryActivity: LiveActivityItem? {
        let sorted = allItems
        guard sorted.count > 1 else { return nil }
        return sorted[1]
    }

    public var hasDualActivities: Bool {
        items.count >= 2
    }

    public mutating func upsert(_ item: LiveActivityItem) {
        items[item.id] = item
    }

    @discardableResult
    public mutating func remove(id: String) -> LiveActivityItem? {
        items.removeValue(forKey: id)
    }

    public mutating func removeAll() {
        items.removeAll()
    }

    @discardableResult
    public mutating func pruneExpired(at now: Date = Date()) -> [String] {
        var removed: [String] = []
        for (id, item) in items where item.isExpired(at: now) {
            removed.append(id)
        }
        for id in removed {
            items.removeValue(forKey: id)
        }
        return removed
    }
}
