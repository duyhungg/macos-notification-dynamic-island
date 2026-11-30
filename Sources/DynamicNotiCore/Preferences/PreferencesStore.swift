import Foundation

public struct PreferencesSnapshot: Sendable, Equatable, Codable {
    public var isEnabled: Bool
    public var appearanceMode: IslandAppearanceMode
    public var displayMode: DisplaySelectionMode
    public var hideInFullscreen: Bool
    public var hoverToExpand: Bool
    public var hoverDwellMs: Int
    public var enableMediaModule: Bool
    public var enableSystemHUD: Bool
    public var enableMicIndicator: Bool
    public var enableTimerModule: Bool
    public var enableFileShelf: Bool
    public var enableCalendarModule: Bool
    public var enableCameraMirror: Bool
    public var launchAtLogin: Bool

    public init(
        isEnabled: Bool = true,
        appearanceMode: IslandAppearanceMode = .automatic,
        displayMode: DisplaySelectionMode = .activeScreen,
        hideInFullscreen: Bool = true,
        hoverToExpand: Bool = true,
        hoverDwellMs: Int = 180,
        enableMediaModule: Bool = true,
        enableSystemHUD: Bool = true,
        enableMicIndicator: Bool = true,
        enableTimerModule: Bool = true,
        enableFileShelf: Bool = true,
        enableCalendarModule: Bool = true,
        enableCameraMirror: Bool = true,
        launchAtLogin: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.appearanceMode = appearanceMode
        self.displayMode = displayMode
        self.hideInFullscreen = hideInFullscreen
        self.hoverToExpand = hoverToExpand
        self.hoverDwellMs = min(max(hoverDwellMs, 40), 1000)
        self.enableMediaModule = enableMediaModule
        self.enableSystemHUD = enableSystemHUD
        self.enableMicIndicator = enableMicIndicator
        self.enableTimerModule = enableTimerModule
        self.enableFileShelf = enableFileShelf
        self.enableCalendarModule = enableCalendarModule
        self.enableCameraMirror = enableCameraMirror
        self.launchAtLogin = launchAtLogin
    }

    public var enabledTabs: [IslandTab] {
        var tabs: [IslandTab] = []
        if enableMediaModule { tabs.append(.media) }
        if enableTimerModule { tabs.append(.timer) }
        if enableFileShelf { tabs.append(.shelf) }
        if enableCalendarModule { tabs.append(.calendar) }
        if enableCameraMirror { tabs.append(.mirror) }
        return tabs.isEmpty ? [.media] : tabs
    }
}

public final class PreferencesRepository: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey = "com.duyhung.dynamicnoti.preferences.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> PreferencesSnapshot {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(PreferencesSnapshot.self, from: data) else {
            return PreferencesSnapshot()
        }
        return decoded
    }

    public func save(_ snapshot: PreferencesSnapshot) {
        if let encoded = try? JSONEncoder().encode(snapshot) {
            defaults.set(encoded, forKey: storageKey)
        }
    }
}
