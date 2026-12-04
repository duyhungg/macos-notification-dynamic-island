import Foundation

public struct EventCountdownItem: Sendable, Equatable, Identifiable, Codable {
    public let id: String
    public let title: String
    public let targetDate: Date
    public let isSystemMilestone: Bool
    public let accentColor: IslandColor
    public let symbolName: String

    public init(
        id: String = UUID().uuidString,
        title: String,
        targetDate: Date,
        isSystemMilestone: Bool = false,
        accentColor: IslandColor = .accentOrange,
        symbolName: String = "sparkles"
    ) {
        self.id = id
        self.title = title
        self.targetDate = targetDate
        self.isSystemMilestone = isSystemMilestone
        self.accentColor = accentColor
        self.symbolName = symbolName
    }

    public func daysRemaining(from reference: Date = Date(), timeZone: TimeZone = VietnameseLunarCalendar.vietnamTimeZone) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let startDay = cal.startOfDay(for: reference)
        let targetDay = cal.startOfDay(for: targetDate)
        return cal.dateComponents([.day], from: startDay, to: targetDay).day ?? 0
    }

    public func badgeText(from reference: Date = Date()) -> String {
        let days = daysRemaining(from: reference)
        if days == 0 { return "Today" }
        if days == 1 { return "1d" }
        if days < 0 { return "\(-days)d ago" }
        return "\(days)d"
    }
}

public struct WorldClockCity: Sendable, Equatable, Identifiable, Codable {
    public let id: String
    public let cityName: String
    public let timeZoneIdentifier: String
    public let flagEmoji: String

    public init(id: String, cityName: String, timeZoneIdentifier: String, flagEmoji: String) {
        self.id = id
        self.cityName = cityName
        self.timeZoneIdentifier = timeZoneIdentifier
        self.flagEmoji = flagEmoji
    }

    public static let defaults: [WorldClockCity] = [
        WorldClockCity(id: "vn", cityName: "Hanoi / HCM", timeZoneIdentifier: "Asia/Ho_Chi_Minh", flagEmoji: "🇻🇳"),
        WorldClockCity(id: "jp", cityName: "Tokyo", timeZoneIdentifier: "Asia/Tokyo", flagEmoji: "🇯🇵"),
        WorldClockCity(id: "uk", cityName: "London", timeZoneIdentifier: "Europe/London", flagEmoji: "🇬🇧"),
        WorldClockCity(id: "us-ny", cityName: "New York", timeZoneIdentifier: "America/New_York", flagEmoji: "🇺🇸"),
        WorldClockCity(id: "us-sf", cityName: "San Francisco", timeZoneIdentifier: "America/Los_Angeles", flagEmoji: "🇺🇸")
    ]

    public func formattedTime(at date: Date = Date()) -> String {
        let tz = TimeZone(identifier: timeZoneIdentifier) ?? .current
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = tz
        df.dateFormat = "HH:mm"
        return df.string(from: date)
    }

    public func isDaytime(at date: Date = Date()) -> Bool {
        let tz = TimeZone(identifier: timeZoneIdentifier) ?? .current
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let hour = cal.component(.hour, from: date)
        return hour >= 6 && hour < 18
    }

    public func offsetLabel(relativeTo localTZ: TimeZone = .current, at date: Date = Date()) -> String {
        let tz = TimeZone(identifier: timeZoneIdentifier) ?? .current
        let diffHours = (tz.secondsFromGMT(for: date) - localTZ.secondsFromGMT(for: date)) / 3600
        if diffHours == 0 { return "Local" }
        return diffHours > 0 ? "+\(diffHours)h" : "\(diffHours)h"
    }
}

public enum VietnameseMilestoneGenerator {
    /// Computes the next upcoming major Vietnamese Lunar & Solar milestones relative to `from`.
    public static func upcomingMilestones(from reference: Date = Date()) -> [EventCountdownItem] {
        let vnTZ = VietnameseLunarCalendar.vietnamTimeZone
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = vnTZ
        let today = cal.startOfDay(for: reference)

        var candidates: [EventCountdownItem] = []

        // Scan the next 380 days once (~0.3ms) to pinpoint exact upcoming Lunar & Solar milestones
        var nextTet: Date?
        var nextHungKings: Date?
        var nextMidAutumn: Date?
        var nextSolarNewYear: Date?

        for offset in 0...380 {
            guard let d = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let comps = cal.dateComponents([.day, .month], from: d)
            if nextSolarNewYear == nil, comps.month == 1, comps.day == 1 {
                nextSolarNewYear = d
            }
            let lunar = VietnameseLunarCalendar.convert(date: d, timeZone: vnTZ)
            if !lunar.isLeapMonth {
                if nextTet == nil, lunar.month == 1, lunar.day == 1 {
                    nextTet = d
                } else if nextHungKings == nil, lunar.month == 3, lunar.day == 10 {
                    nextHungKings = d
                } else if nextMidAutumn == nil, lunar.month == 8, lunar.day == 15 {
                    nextMidAutumn = d
                }
            }
            if nextTet != nil && nextHungKings != nil && nextMidAutumn != nil && nextSolarNewYear != nil {
                break
            }
        }

        if let tet = nextTet {
            let lunar = VietnameseLunarCalendar.convert(date: tet, timeZone: vnTZ)
            candidates.append(EventCountdownItem(
                id: "milestone:tet",
                title: "Tết \(lunar.yearCanChi)",
                targetDate: tet,
                isSystemMilestone: true,
                accentColor: .accentRed,
                symbolName: "fireworks"
            ))
        }
        if let hk = nextHungKings {
            candidates.append(EventCountdownItem(
                id: "milestone:hungkings",
                title: "Giỗ Tổ Hùng Vương",
                targetDate: hk,
                isSystemMilestone: true,
                accentColor: .accentOrange,
                symbolName: "flame.fill"
            ))
        }
        if let mt = nextMidAutumn {
            candidates.append(EventCountdownItem(
                id: "milestone:midautumn",
                title: "Tết Trung Thu",
                targetDate: mt,
                isSystemMilestone: true,
                accentColor: IslandColor(red: 1.0, green: 0.82, blue: 0.2),
                symbolName: "moon.stars.fill"
            ))
        }
        if let ny = nextSolarNewYear {
            let year = cal.component(.year, from: ny)
            candidates.append(EventCountdownItem(
                id: "milestone:newyear",
                title: "New Year \(year)",
                targetDate: ny,
                isSystemMilestone: true,
                accentColor: .accentBlue,
                symbolName: "sparkles"
            ))
        }

        return candidates.sorted { $0.targetDate < $1.targetDate }
    }
}

public enum DownloadFileClassifier {
    private static let tempExtensions: Set<String> = ["crdownload", "download", "part", "tmp", "opdownload"]

    public static func isActiveTempDownload(fileName: String) -> Bool {
        let lower = fileName.lowercased()
        if lower.hasPrefix(".") { return false }
        let ext = (lower as NSString).pathExtension
        return tempExtensions.contains(ext)
    }

    public static func cleanDisplayName(fromTempName fileName: String) -> String {
        let ns = fileName as NSString
        let ext = ns.pathExtension.lowercased()
        if tempExtensions.contains(ext) {
            return ns.deletingPathExtension
        }
        return fileName
    }
}
