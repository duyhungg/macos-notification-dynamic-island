import Foundation

public enum URLCommand: Sendable, Equatable {
    case notify(title: String, subtitle: String?, symbolName: String, accentColor: IslandColor, duration: TimeInterval, appBundleID: String? = nil)
    case liveActivity(id: String, title: String, subtitle: String?, progress: Double?, symbolName: String, accentColor: IslandColor, ttl: TimeInterval?)
    case dismissActivity(id: String)
    case expand(tab: IslandTab?)
    case collapse
    case startTimer(seconds: TimeInterval, label: String)
}

public enum URLCommandParser {
    public static func parse(_ url: URL) -> URLCommand? {
        let scheme = url.scheme?.lowercased()
        guard scheme == "notchspace" || scheme == "dynamicnoti" else { return nil }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let host = (components.host ?? "").lowercased()
        // URLs come from untrusted callers: repeated keys must not trap, so the first occurrence wins.
        let query = Dictionary(
            (components.queryItems ?? []).compactMap { item -> (String, String)? in
                guard let value = item.value else { return nil }
                return (item.name.lowercased(), value)
            },
            uniquingKeysWith: { first, _ in first }
        )

        switch host {
        case "notify":
            let title = query["title"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { return nil }
            let subtitle = query["subtitle"]
            let icon = query["icon"] ?? "sparkles"
            let color = query["color"].flatMap(IslandColor.init(hex:)) ?? .accentBlue
            let duration = query["duration"].flatMap(Double.init).map { min(max($0, 0.8), 15.0) } ?? 3.0
            return .notify(
                title: title,
                subtitle: subtitle,
                symbolName: icon,
                accentColor: color,
                duration: duration,
                appBundleID: query["app"].flatMap(bundleID)
            )

        case "activity":
            let id = query["id"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = query["title"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !id.isEmpty, !title.isEmpty else { return nil }
            let subtitle = query["subtitle"]
            let progress = query["progress"].flatMap(Double.init).map { min(max($0, 0), 1) }
            let icon = query["icon"] ?? "bolt.fill"
            let color = query["color"].flatMap(IslandColor.init(hex:)) ?? .accentPurple
            let ttl = query["ttl"].flatMap(Double.init).map { max(1.0, $0) }
            return .liveActivity(
                id: id,
                title: title,
                subtitle: subtitle,
                progress: progress,
                symbolName: icon,
                accentColor: color,
                ttl: ttl
            )

        case "dismiss":
            guard let id = query["id"], !id.isEmpty else { return nil }
            return .dismissActivity(id: id)

        case "expand":
            let tab = query["tab"].flatMap { IslandTab(rawValue: $0.lowercased()) }
            return .expand(tab: tab)

        case "collapse":
            return .collapse

        case "timer":
            let seconds: TimeInterval
            if let sec = query["seconds"].flatMap(Double.init), sec > 0 {
                seconds = sec
            } else if let mins = query["minutes"].flatMap(Double.init), mins > 0 {
                seconds = mins * 60.0
            } else {
                return nil
            }
            let label = query["label"] ?? "Timer"
            return .startTimer(seconds: seconds, label: label)

        default:
            return nil
        }
    }

    private static func bundleID(_ text: String) -> String? {
        let isPlain = text.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (scalar.properties.isAlphabetic || scalar.properties.numericType != nil || scalar == "." || scalar == "-")
        }
        return isPlain && text.contains(".") ? text : nil
    }
}
