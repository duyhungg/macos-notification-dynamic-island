import DynamicNotiCore
import Foundation

/// Combines automatic Vietnamese Lunar/Solar milestones with custom user event countdowns.
@MainActor
public final class EventCountdownStore {
    public var onItemsChanged: (([EventCountdownItem]) -> Void)?

    public private(set) var customItems: [EventCountdownItem] = []

    private let defaults: UserDefaults
    private let storageKey = "com.duyhung.dynamicnoti.countdowns.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([EventCountdownItem].self, from: data) {
            self.customItems = decoded
        }
    }

    public func allCountdowns(from reference: Date = Date()) -> [EventCountdownItem] {
        let milestones = VietnameseMilestoneGenerator.upcomingMilestones(from: reference)
        return (customItems + milestones).sorted { lhs, rhs in
            lhs.daysRemaining(from: reference) < rhs.daysRemaining(from: reference)
        }
    }

    public func addCustom(title: String, targetDate: Date) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item = EventCountdownItem(
            title: trimmed,
            targetDate: targetDate,
            isSystemMilestone: false,
            accentColor: .accentPurple,
            symbolName: "flag.fill"
        )
        customItems.append(item)
        save()
        onItemsChanged?(allCountdowns())
    }

    public func removeCustom(id: String) {
        customItems.removeAll { $0.id == id }
        save()
        onItemsChanged?(allCountdowns())
    }

    private func save() {
        if let data = try? JSONEncoder().encode(customItems) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
