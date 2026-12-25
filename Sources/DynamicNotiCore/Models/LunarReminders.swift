import Foundation

/// A yearly family date kept by the Vietnamese lunar calendar, such as a death anniversary (ngày giỗ).
public struct LunarAnniversary: Sendable, Equatable, Codable, Identifiable {
    public var id: UUID
    public var title: String
    public var day: Int
    public var month: Int

    public init(id: UUID = UUID(), title: String, day: Int, month: Int) {
        self.id = id
        self.title = title
        self.day = min(max(day, 1), 30)
        self.month = min(max(month, 1), 12)
    }

    public var lunarDateText: String { "\(day)/\(month) âm lịch" }
}

public struct LunarReminder: Sendable, Equatable, Identifiable {
    /// Unique per event and per day it is shown, so each reminder appears once.
    public let id: String
    public let title: String
    public let subtitle: String
}

public enum LunarReminderPlanner {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = VietnameseLunarCalendar.vietnamTimeZone
        return calendar
    }

    /// Whether `anniversary` is observed on `date`. Leap months never count, and a date on the 30th
    /// moves to the 29th in months that have only 29 days.
    public static func isObserved(_ anniversary: LunarAnniversary, on date: Date) -> Bool {
        let lunar = VietnameseLunarCalendar.convert(date: date)
        guard !lunar.isLeapMonth, lunar.month == anniversary.month else { return false }
        if lunar.day == anniversary.day { return true }
        guard anniversary.day == 30, lunar.day == 29,
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) else { return false }
        return VietnameseLunarCalendar.convert(date: tomorrow).day == 1
    }

    public static func nextDate(of anniversary: LunarAnniversary, from reference: Date = Date()) -> Date? {
        let calendar = calendar
        let today = calendar.startOfDay(for: reference)
        // Two occurrences can be 13 lunar months (about 384 days) apart
        for offset in 0...390 {
            if let date = calendar.date(byAdding: .day, value: offset, to: today), isObserved(anniversary, on: date) {
                return date
            }
        }
        return nil
    }

    /// Reminders to show on the day of `now`: today's events, plus those `leadDays` ahead.
    public static func reminders(
        on now: Date,
        includeFirstAndFifteenth: Bool,
        anniversaries: [LunarAnniversary],
        leadDays: Int
    ) -> [LunarReminder] {
        let calendar = calendar
        let today = calendar.startOfDay(for: now)
        let parts = calendar.dateComponents([.year, .month, .day], from: today)
        let dayKey = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"

        return Set([0, max(0, leadDays)]).sorted().flatMap { offset -> [LunarReminder] in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return [] }
            let when = offset == 0 ? "Hôm nay" : (offset == 1 ? "Ngày mai" : "Còn \(offset) ngày")
            var found: [LunarReminder] = []

            for anniversary in anniversaries where isObserved(anniversary, on: date) {
                found.append(LunarReminder(
                    id: "\(dayKey)|\(anniversary.id.uuidString)|\(offset)",
                    title: anniversary.title,
                    subtitle: "\(when) • \(anniversary.lunarDateText)"
                ))
            }

            let lunar = VietnameseLunarCalendar.convert(date: date)
            if includeFirstAndFifteenth, lunar.day == 1 || lunar.day == 15 {
                let leap = lunar.isLeapMonth ? " nhuận" : ""
                let plainName = "\(lunar.day == 1 ? "Mùng 1" : "Rằm") tháng \(lunar.month)\(leap)"
                let isGeneric = lunar.specialDayName == nil
                    || lunar.specialDayName == "Ngày Mùng 1" || lunar.specialDayName == "Ngày Rằm"
                found.append(LunarReminder(
                    id: "\(dayKey)|monthly|\(offset)",
                    title: isGeneric ? plainName : (lunar.specialDayName ?? plainName),
                    subtitle: isGeneric ? "\(when) • âm lịch" : "\(when) • \(plainName) âm lịch"
                ))
            }
            return found
        }
    }

    public static func countdowns(for anniversaries: [LunarAnniversary], from reference: Date) -> [EventCountdownItem] {
        anniversaries.compactMap { anniversary in
            nextDate(of: anniversary, from: reference).map {
                EventCountdownItem(
                    id: "lunar:\(anniversary.id.uuidString)",
                    title: anniversary.title,
                    targetDate: $0,
                    isSystemMilestone: true,
                    accentColor: IslandColor(red: 1.0, green: 0.82, blue: 0.2),
                    symbolName: "moon.stars.fill"
                )
            }
        }
    }
}
