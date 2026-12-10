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
    public var enableKeyboardHUD: Bool
    public var enableScreenshotTray: Bool
    public var enableDownloadsWatcher: Bool
    public var enableLiveLyrics: Bool
    public var enableTimerModule: Bool
    public var enableFileShelf: Bool
    public var enableClipboardHistory: Bool
    public var enableQuickNotes: Bool
    public var enableCalendarModule: Bool
    public var enableCameraMirror: Bool
    public var enableSystemMonitorTab: Bool
    public var pinNetworkOnNotch: Bool
    public var pinThermalOnNotch: Bool
    public var enableOverheatAlert: Bool
    public var linkFocusWithTimer: Bool
    public var launchAtLogin: Bool
    public var enableBuiltInTelex: Bool
    public var telexVietnameseActive: Bool
    public var telexModernTone: Bool
    public var telexAutoRestoreEnglish: Bool
    public var telexSmartPerApp: Bool
    public var telexFixBrowserAutocomplete: Bool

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
        enableKeyboardHUD: Bool = true,
        enableScreenshotTray: Bool = true,
        enableDownloadsWatcher: Bool = true,
        enableLiveLyrics: Bool = true,
        enableTimerModule: Bool = true,
        enableFileShelf: Bool = true,
        enableClipboardHistory: Bool = true,
        enableQuickNotes: Bool = true,
        enableCalendarModule: Bool = true,
        enableCameraMirror: Bool = true,
        enableSystemMonitorTab: Bool = true,
        pinNetworkOnNotch: Bool = false,
        pinThermalOnNotch: Bool = false,
        enableOverheatAlert: Bool = true,
        linkFocusWithTimer: Bool = false,
        launchAtLogin: Bool = false,
        enableBuiltInTelex: Bool = true,
        telexVietnameseActive: Bool = true,
        telexModernTone: Bool = true,
        telexAutoRestoreEnglish: Bool = true,
        telexSmartPerApp: Bool = true,
        telexFixBrowserAutocomplete: Bool = true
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
        self.enableKeyboardHUD = enableKeyboardHUD
        self.enableScreenshotTray = enableScreenshotTray
        self.enableDownloadsWatcher = enableDownloadsWatcher
        self.enableLiveLyrics = enableLiveLyrics
        self.enableTimerModule = enableTimerModule
        self.enableFileShelf = enableFileShelf
        self.enableClipboardHistory = enableClipboardHistory
        self.enableQuickNotes = enableQuickNotes
        self.enableCalendarModule = enableCalendarModule
        self.enableCameraMirror = enableCameraMirror
        self.enableSystemMonitorTab = enableSystemMonitorTab
        self.pinNetworkOnNotch = pinNetworkOnNotch
        self.pinThermalOnNotch = pinThermalOnNotch
        self.enableOverheatAlert = enableOverheatAlert
        self.linkFocusWithTimer = linkFocusWithTimer
        self.launchAtLogin = launchAtLogin
        self.enableBuiltInTelex = enableBuiltInTelex
        self.telexVietnameseActive = telexVietnameseActive
        self.telexModernTone = telexModernTone
        self.telexAutoRestoreEnglish = telexAutoRestoreEnglish
        self.telexSmartPerApp = telexSmartPerApp
        self.telexFixBrowserAutocomplete = telexFixBrowserAutocomplete
    }

    // Backward-compatible decoding when loading preferences saved by v1.0
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        appearanceMode = try c.decodeIfPresent(IslandAppearanceMode.self, forKey: .appearanceMode) ?? .automatic
        displayMode = try c.decodeIfPresent(DisplaySelectionMode.self, forKey: .displayMode) ?? .activeScreen
        hideInFullscreen = try c.decodeIfPresent(Bool.self, forKey: .hideInFullscreen) ?? true
        hoverToExpand = try c.decodeIfPresent(Bool.self, forKey: .hoverToExpand) ?? true
        hoverDwellMs = min(max(try c.decodeIfPresent(Int.self, forKey: .hoverDwellMs) ?? 180, 40), 1000)
        enableMediaModule = try c.decodeIfPresent(Bool.self, forKey: .enableMediaModule) ?? true
        enableSystemHUD = try c.decodeIfPresent(Bool.self, forKey: .enableSystemHUD) ?? true
        enableMicIndicator = try c.decodeIfPresent(Bool.self, forKey: .enableMicIndicator) ?? true
        enableKeyboardHUD = try c.decodeIfPresent(Bool.self, forKey: .enableKeyboardHUD) ?? true
        enableScreenshotTray = try c.decodeIfPresent(Bool.self, forKey: .enableScreenshotTray) ?? true
        enableDownloadsWatcher = try c.decodeIfPresent(Bool.self, forKey: .enableDownloadsWatcher) ?? true
        enableLiveLyrics = try c.decodeIfPresent(Bool.self, forKey: .enableLiveLyrics) ?? true
        enableTimerModule = try c.decodeIfPresent(Bool.self, forKey: .enableTimerModule) ?? true
        enableFileShelf = try c.decodeIfPresent(Bool.self, forKey: .enableFileShelf) ?? true
        enableClipboardHistory = try c.decodeIfPresent(Bool.self, forKey: .enableClipboardHistory) ?? true
        enableQuickNotes = try c.decodeIfPresent(Bool.self, forKey: .enableQuickNotes) ?? true
        enableCalendarModule = try c.decodeIfPresent(Bool.self, forKey: .enableCalendarModule) ?? true
        enableCameraMirror = try c.decodeIfPresent(Bool.self, forKey: .enableCameraMirror) ?? true
        enableSystemMonitorTab = try c.decodeIfPresent(Bool.self, forKey: .enableSystemMonitorTab) ?? true
        pinNetworkOnNotch = try c.decodeIfPresent(Bool.self, forKey: .pinNetworkOnNotch) ?? false
        pinThermalOnNotch = try c.decodeIfPresent(Bool.self, forKey: .pinThermalOnNotch) ?? false
        enableOverheatAlert = try c.decodeIfPresent(Bool.self, forKey: .enableOverheatAlert) ?? true
        linkFocusWithTimer = try c.decodeIfPresent(Bool.self, forKey: .linkFocusWithTimer) ?? false
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        enableBuiltInTelex = try c.decodeIfPresent(Bool.self, forKey: .enableBuiltInTelex) ?? true
        telexVietnameseActive = try c.decodeIfPresent(Bool.self, forKey: .telexVietnameseActive) ?? true
        telexModernTone = try c.decodeIfPresent(Bool.self, forKey: .telexModernTone) ?? true
        telexAutoRestoreEnglish = try c.decodeIfPresent(Bool.self, forKey: .telexAutoRestoreEnglish) ?? true
        telexSmartPerApp = try c.decodeIfPresent(Bool.self, forKey: .telexSmartPerApp) ?? true
        telexFixBrowserAutocomplete = try c.decodeIfPresent(Bool.self, forKey: .telexFixBrowserAutocomplete) ?? true
    }

    public var enabledTabs: [IslandTab] {
        var tabs: [IslandTab] = []
        if enableMediaModule { tabs.append(.media) }
        if enableTimerModule { tabs.append(.timer) }
        if enableFileShelf { tabs.append(.shelf) }
        if enableClipboardHistory { tabs.append(.clipboard) }
        if enableQuickNotes { tabs.append(.notes) }
        if enableCalendarModule { tabs.append(.calendar) }
        if enableCameraMirror { tabs.append(.mirror) }
        if enableSystemMonitorTab { tabs.append(.system) }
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
