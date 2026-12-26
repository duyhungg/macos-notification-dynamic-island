import Foundation

public struct IslandColor: Sendable, Equatable, Hashable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    public init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        let r = Double((value & 0xFF0000) >> 16) / 255.0
        let g = Double((value & 0x00FF00) >> 8) / 255.0
        let b = Double(value & 0x0000FF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    public static let accentBlue = IslandColor(red: 0.28, green: 0.62, blue: 1.0)
    public static let accentGreen = IslandColor(red: 0.22, green: 0.85, blue: 0.48)
    public static let accentOrange = IslandColor(red: 1.0, green: 0.58, blue: 0.14)
    public static let accentRed = IslandColor(red: 1.0, green: 0.30, blue: 0.30)
    public static let accentPurple = IslandColor(red: 0.68, green: 0.44, blue: 1.0)
    public static let white = IslandColor(red: 1.0, green: 1.0, blue: 1.0)
}

public enum IslandTab: String, Sendable, CaseIterable, Identifiable, Codable {
    case media
    case timer
    case shelf
    case clipboard
    case codes
    case notes
    case calendar
    case mirror
    case system

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .media: return "Media"
        case .timer: return "Timer"
        case .shelf: return "Shelf"
        case .clipboard: return "Clipboard"
        case .codes: return "Codes"
        case .notes: return "Notes"
        case .calendar: return "Calendar"
        case .mirror: return "Mirror"
        case .system: return "System"
        }
    }

    public var symbolName: String {
        switch self {
        case .media: return "music.note"
        case .timer: return "timer"
        case .shelf: return "tray.and.arrow.down.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .codes: return "key.fill"
        case .notes: return "note.text"
        case .calendar: return "calendar"
        case .mirror: return "camera.fill"
        case .system: return "cpu"
        }
    }
}

public enum MediaSource: String, Sendable, Equatable, Codable {
    case appleMusic = "Music"
    case spotify = "Spotify"
    case youtube = "YouTube"
    case youtubeMusic = "YouTube Music"
    case system = "System"
    case unknown = "Unknown"

    public var symbolName: String {
        switch self {
        case .appleMusic: return "music.note"
        case .spotify: return "dot.radiowaves.left.and.right"
        case .youtube: return "play.rectangle.fill"
        case .youtubeMusic: return "play.circle.fill"
        case .system: return "waveform"
        case .unknown: return "music.note"
        }
    }
}

public struct MediaTrack: Sendable, Equatable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval
    public var elapsed: TimeInterval
    public var isPlaying: Bool
    public var source: MediaSource
    public var artworkData: Data?
    public var accentColor: IslandColor
    public var updatedAt: Date

    public init(
        title: String,
        artist: String,
        album: String = "",
        duration: TimeInterval = 0,
        elapsed: TimeInterval = 0,
        isPlaying: Bool = false,
        source: MediaSource = .unknown,
        artworkData: Data? = nil,
        accentColor: IslandColor = .accentBlue,
        updatedAt: Date = Date()
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = max(0, duration)
        self.elapsed = max(0, elapsed)
        self.isPlaying = isPlaying
        self.source = source
        self.artworkData = artworkData
        self.accentColor = accentColor
        self.updatedAt = updatedAt
    }

    public func estimatedElapsed(at now: Date = Date()) -> TimeInterval {
        guard isPlaying else { return elapsed }
        let delta = max(0, now.timeIntervalSince(updatedAt))
        let total = elapsed + delta
        return duration > 0 ? min(duration, total) : total
    }

    public func progress(at now: Date = Date()) -> Double {
        guard duration > 0 else { return 0 }
        return min(max(estimatedElapsed(at: now) / duration, 0), 1)
    }

    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        let hrs = clamped / 3600
        let mins = (clamped % 3600) / 60
        let secs = clamped % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}

public struct AudioOutputDevice: Sendable, Equatable, Identifiable {
    public let id: UInt32
    public let name: String
    public let isDefault: Bool
    public let symbolName: String

    public init(id: UInt32, name: String, isDefault: Bool, symbolName: String) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.symbolName = symbolName
    }
}

public enum SystemHUDKind: Sendable, Equatable {
    case volume(level: Double, isMuted: Bool)
    case brightness(level: Double)
    case battery(percentage: Int, isCharging: Bool, isLowPower: Bool)
    case bluetooth(deviceName: String, symbolName: String, batteryLevel: Int?, leftBattery: Int? = nil, rightBattery: Int? = nil, caseBattery: Int? = nil)
    case capsLock(isOn: Bool)
    case inputSource(name: String, shortCode: String, isVietnamese: Bool)
    case screenshot(fileName: String, isVideo: Bool)
    case downloadComplete(fileName: String)
    /// `appBundleID` is the app to bring forward when the banner is clicked.
    case customToast(title: String, subtitle: String?, symbolName: String, accentColor: IslandColor, appBundleID: String? = nil)

    public var defaultDuration: TimeInterval {
        switch self {
        case .volume, .brightness: return 1.6
        case .capsLock, .inputSource: return 1.5
        case .battery: return 2.4
        case .bluetooth: return 3.0
        case .screenshot(_, let isVideo): return isVideo ? 2.8 : 5.0 // long enough to reach "Copy Text"
        case .downloadComplete: return 2.8
        case .customToast: return 3.0
        }
    }

    /// Banners with something to click stay put under the pointer instead of opening the island.
    public var hasClickAction: Bool {
        switch self {
        case .screenshot(_, let isVideo): return !isVideo
        case .customToast(_, _, _, _, let appBundleID): return appBundleID != nil
        default: return false
        }
    }
}

public enum LiveActivityKind: Sendable, Equatable {
    case media(title: String, artist: String, isPlaying: Bool, accentColor: IslandColor)
    case timer(label: String, remaining: TimeInterval, total: TimeInterval, isRunning: Bool)
    case recording(elapsed: TimeInterval)
    case keepAwake(remaining: TimeInterval?)
    case networkMonitor(downBytesPerSec: UInt64, upBytesPerSec: UInt64)
    case thermalMonitor(tempC: Double?, fanRPM: Int?, alertLevel: ThermalAlertLevel)
    case download(fileName: String, bytesDownloaded: UInt64)
    case microphone(appHint: String?)
    case custom(id: String, title: String, subtitle: String?, progress: Double?, symbolName: String, accentColor: IslandColor)
}

public struct LiveActivityItem: Sendable, Equatable, Identifiable {
    public let id: String
    public var kind: LiveActivityKind
    public var priority: Int
    public var createdAt: Date
    public var expiresAt: Date?

    public init(
        id: String,
        kind: LiveActivityKind,
        priority: Int,
        createdAt: Date = Date(),
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.priority = priority
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }

    public func isExpired(at now: Date) -> Bool {
        if let expiresAt {
            return now >= expiresAt
        }
        return false
    }
}

public enum TimerMode: String, Sendable, CaseIterable, Codable {
    case countdown = "Timer"
    case pomodoro = "Focus"
    case stopwatch = "Stopwatch"
}

public struct TimerSnapshot: Sendable, Equatable {
    public var label: String
    public var mode: TimerMode
    public var totalDuration: TimeInterval
    public var remaining: TimeInterval
    public var elapsed: TimeInterval
    public var isRunning: Bool
    public var isCompleted: Bool

    public init(
        label: String = "Focus",
        mode: TimerMode = .countdown,
        totalDuration: TimeInterval = 25 * 60,
        remaining: TimeInterval = 25 * 60,
        elapsed: TimeInterval = 0,
        isRunning: Bool = false,
        isCompleted: Bool = false
    ) {
        self.label = label
        self.mode = mode
        self.totalDuration = max(0, totalDuration)
        self.remaining = max(0, remaining)
        self.elapsed = max(0, elapsed)
        self.isRunning = isRunning
        self.isCompleted = isCompleted
    }

    public var isActive: Bool {
        isRunning || isCompleted || (mode == .stopwatch && elapsed > 0) || (mode != .stopwatch && remaining < totalDuration && remaining > 0)
    }

    public var progress: Double {
        if mode == .stopwatch {
            return (elapsed.truncatingRemainder(dividingBy: 60.0)) / 60.0
        }
        guard totalDuration > 0 else { return 0 }
        return min(max(1.0 - (remaining / totalDuration), 0), 1)
    }

    public var displayTime: String {
        switch mode {
        case .stopwatch:
            return MediaTrack.formatDuration(elapsed)
        case .countdown, .pomodoro:
            return MediaTrack.formatDuration(remaining)
        }
    }
}

public struct ShelfItem: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let url: URL
    public let fileName: String
    public let fileSize: Int64
    public let addedAt: Date

    public init(
        id: UUID = UUID(),
        url: URL,
        fileName: String? = nil,
        fileSize: Int64 = 0,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.url = url
        self.fileName = fileName ?? url.lastPathComponent
        self.fileSize = fileSize
        self.addedAt = addedAt
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

public struct CalendarEventItem: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let meetingURL: URL?
    public let location: String?
    public let accentColor: IslandColor

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        meetingURL: URL? = nil,
        location: String? = nil,
        accentColor: IslandColor = .accentBlue
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.meetingURL = meetingURL
        self.location = location
        self.accentColor = accentColor
    }

    public func countdownLabel(from now: Date = Date()) -> String {
        let diff = startDate.timeIntervalSince(now)
        if diff <= 0 && endDate > now {
            return "Now"
        }
        let mins = max(1, Int(ceil(diff / 60.0)))
        if mins < 60 {
            return "in \(mins)m"
        }
        let hrs = mins / 60
        let remMins = mins % 60
        if remMins == 0 {
            return "in \(hrs)h"
        }
        return "in \(hrs)h \(remMins)m"
    }
}
