import AppKit
import DynamicNotiCore
import Foundation
import Observation
import ServiceManagement
import SwiftUI

/// Central @MainActor coordinator bridging DynamicNotiCore deterministic state,
/// native macOS system services, window geometry, and SwiftUI views.
@MainActor
@Observable
public final class IslandCoordinator {
    // MARK: - Observable State
    public private(set) var machineState = IslandMachineState()
    public private(set) var liveActivities = LiveActivityManager()
    public private(set) var geometry: NotchGeometry
    public var preferences: PreferencesSnapshot {
        didSet {
            guard preferences != oldValue else { return }
            preferencesRepo.save(preferences)
            applyPreferencesChange(from: oldValue)
        }
    }

    public private(set) var currentTrack: MediaTrack?
    public private(set) var mediaControlPermissionHint: String?
    public private(set) var volumeLevel: Double = 0.5
    public private(set) var isMuted: Bool = false
    public private(set) var isMicrophoneActive: Bool = false
    public private(set) var audioOutputDevices: [AudioOutputDevice] = []
    public private(set) var batteryPercentage: Int = 100
    public private(set) var isCharging: Bool = false
    public private(set) var timerSnapshot = TimerSnapshot()
    public private(set) var shelfItems: [ShelfItem] = []
    public private(set) var shelfIcons: [URL: NSImage] = [:]
    public private(set) var calendarEvents: [CalendarEventItem] = []
    public private(set) var calendarAccessState: CalendarService.AccessState = .notDetermined
    public private(set) var cameraStatus: CameraMirrorService.CameraStatus = .idle
    public private(set) var cameraSessionID = UUID()
    public private(set) var isRecordingVideo: Bool = false
    public private(set) var recordingElapsed: TimeInterval = 0
    public private(set) var cameraRecordWithAudio: Bool = true
    public private(set) var lastCameraCaptureNotice: String?
    public private(set) var clipboardEntries: [ClipboardEntry] = []
    /// Set while the clipboard list was opened with its shortcut and picks something to paste.
    public private(set) var clipboardPicker: ClipboardPicker?
    public var clipboardQuery = "" {
        didSet {
            if clipboardQuery != oldValue { clipboardPicker?.selectFirst() }
        }
    }
    /// Set while the codes list was opened with its shortcut and picks a code to type.
    public private(set) var codesPicker: ClipboardPicker?
    public var codesQuery = "" {
        didSet {
            if codesQuery != oldValue { codesPicker?.selectFirst() }
        }
    }
    public private(set) var textCopy: TextCopy?
    public private(set) var isClipboardPaused: Bool = false
    public private(set) var quickNotesText: String = ""
    public private(set) var isCapsLockOn: Bool = false
    public private(set) var currentInputShortCode: String = "EN"
    public private(set) var isVietnameseInput: Bool = false
    public private(set) var isKeepAwakeActive: Bool = false
    public private(set) var keepAwakeDuration: KeepAwakeDuration = .indefinite
    public private(set) var keepAwakeRemaining: TimeInterval?
    public private(set) var isQuietFocusActive: Bool = false
    public private(set) var systemMetrics = SystemMetricsSnapshot()
    public private(set) var isFanHelperInstalled: Bool = false
    public private(set) var fanControlMode: FanControlMode = .auto
    public private(set) var fanThermalFailsafeActive: Bool = false
    public private(set) var fanControlStatusMessage: String?
    public private(set) var isFanControlBusy: Bool = false
    public private(set) var hasControllableFans: Bool = true
    public private(set) var bluetoothDevices: [BluetoothBatteryDetails] = []
    public private(set) var currentLyrics: ParsedLyrics?
    public private(set) var isLoadingLyrics: Bool = false
    public private(set) var countdownItems: [EventCountdownItem] = []

    // MARK: - Services
    public let audioService = AudioVolumeService()
    public let brightnessService = DisplayBrightnessService()
    public let keyboardService = KeyboardIndicatorService()
    public let vietnameseIMEService = VietnameseIMEService()
    public let keepAwakeService = KeepAwakeService()
    public let systemMonitorService = SystemMonitorService()
    public let fanControlService = FanControlService()
    public let batteryService = BatteryService()
    public let bluetoothService = BluetoothService()
    public let fullscreenMonitor = FullscreenMonitor()
    private let volumeKeyInterceptor = VolumeKeyInterceptor()
    private var adjustableVolumeKeys: Set<VolumeKeyEvent.Key> = []
    public let mediaService = MediaService()
    public let lyricsService = LyricsService()
    public let timerService = TimerService()
    public let shelfService = FileShelfService()
    public let screenshotService = ScreenshotWatcherService()
    public let downloadsService = DownloadsWatcherService()
    public let clipboardService = ClipboardService()
    public let codes = CodesService()
    public let notesService = QuickNotesService()
    public let calendarService = CalendarService()
    public let countdownStore = EventCountdownStore()
    public let cameraService = CameraMirrorService()

    public var onGeometryUpdated: ((NotchGeometry) -> Void)?
    public var onPanelVisibilityChanged: ((Bool) -> Void)?
    public var onPhaseChanged: ((IslandPhase) -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onInputModeDisplayChanged: (() -> Void)?
    public var onHotKeyChanged: (() -> Void)?
    public var onKeyFocusRequested: (() -> Void)?

    /// True while Settings waits for a new shortcut, so the current ones do not fire.
    public var isRecordingHotKey = false {
        didSet {
            guard isRecordingHotKey != oldValue else { return }
            vietnameseIMEService.setHotKeySuspended(isRecordingHotKey)
            onHotKeyChanged?()
        }
    }
    /// Set when macOS refuses the open/close shortcut because another app owns it.
    public var isOpenHotKeyUnavailable = false
    public var isClipboardHotKeyUnavailable = false
    public var isCodesHotKeyUnavailable = false

    /// True while keys go to the island instead of the app underneath.
    @ObservationIgnored var hasKeyboardFocus = false {
        didSet { syncComposing() }
    }

    private let preferencesRepo = PreferencesRepository()
    private var lastOverheatAlertAt: Date?
    private var timerFocusLink = TimerFocusLink()
    private var dailyCheckTask: Task<Void, Never>?
    private var countdownsDay: Date?
    private var hudDismissTask: Task<Void, Never>?
    private var ttlPruneTask: Task<Void, Never>?
    private var captureNoticeTask: Task<Void, Never>?
    private var textCopyTask: Task<Void, Never>?
    private var prepareTextTask: Task<Void, Never>?
    private var tabBeforePicker: IslandTab?
    private var codeEntryTask: Task<Void, Never>?
    /// The app that gets the code: whichever was in front when the list opened.
    private var codeTarget: NSRunningApplication?
    private var lastScreenshot: URL?

    public var phase: IslandPhase { machineState.phase }
    public var selectedTab: IslandTab { machineState.selectedTab }

    public var currentDimensions: IslandVisualDimensions {
        NotchGeometryCalculator.dimensions(
            for: machineState.phase,
            geometry: geometry,
            hasDualActivities: liveActivities.hasDualActivities
        )
    }

    public init() {
        let loadedPrefs = preferencesRepo.load()
        self.preferences = loadedPrefs

        let initialDescriptor = Self.resolveTargetScreenDescriptor(mode: loadedPrefs.displayMode)
        self.geometry = NotchGeometryCalculator.calculate(
            for: initialDescriptor,
            appearanceMode: loadedPrefs.appearanceMode
        )

        self.machineState = IslandMachineState(
            phase: loadedPrefs.isEnabled ? .idle : .hidden,
            selectedTab: loadedPrefs.openingTab ?? loadedPrefs.enabledTabs.first ?? .media,
            isEnabled: loadedPrefs.isEnabled
        )

        wireServices()
    }

    public func startServices() {
        audioService.start()
        brightnessService.start()
        keyboardService.start()
        batteryService.start()
        bluetoothService.start()
        fullscreenMonitor.start()
        mediaService.setAudioOutputActive(audioService.isAudioOutputActive)
        mediaService.start()
        calendarService.start()

        if preferences.enableClipboardHistory {
            clipboardService.start()
        }
        if preferences.enableScreenshotTray {
            screenshotService.start()
        }
        if preferences.enableDownloadsWatcher {
            downloadsService.start()
        }
        syncSystemMonitorLifecycle(phase: machineState.phase)
        clipboardService.setPersistence(enabled: preferences.saveClipboardHistory)
        shelfService.loadSavedItems()
        startDailyChecks()

        volumeLevel = audioService.currentVolume
        isMuted = audioService.isMuted
        audioOutputDevices = audioService.outputDevices
        batteryPercentage = batteryService.percentage
        isCharging = batteryService.isCharging
        quickNotesText = notesService.text
        isCapsLockOn = keyboardService.isCapsLockOn
        currentInputShortCode = keyboardService.currentInputShortCode
        isVietnameseInput = keyboardService.isVietnameseInput
        vietnameseIMEService.configure(from: preferences)
        syncSystemInputMenu()
        syncVolumeKeys()
        volumeKeyInterceptor.start()
        if preferences.enableBuiltInTelex {
            isVietnameseInput = vietnameseIMEService.isVietnameseMode
            currentInputShortCode = isVietnameseInput ? "TELEX" : "EN"
        }
        onInputModeDisplayChanged?()
        fanControlService.start()
        prepareTextTask = Task { @MainActor in
            // Well after login, when the Mac has settled down
            try? await Task.sleep(for: .seconds(20), tolerance: .seconds(10))
            guard !Task.isCancelled else { return }
            await TextRecognition.prepareIfNeeded()
        }
    }

    public func stopServices() {
        if timerFocusLink.ownsFocus, isQuietFocusActive {
            // Do not leave the Mac's Focus on after the timer that started it is gone
            keepAwakeService.setQuietFocus(false)
        }
        dailyCheckTask?.cancel()
        prepareTextTask?.cancel()
        textCopyTask?.cancel()
        codeEntryTask?.cancel()
        codes.stop()
        clipboardService.flush()
        shelfService.flush()
        hudDismissTask?.cancel()
        ttlPruneTask?.cancel()
        captureNoticeTask?.cancel()
        cameraService.stopPreview(force: true)
        audioService.stop()
        brightnessService.stop()
        keyboardService.stop()
        vietnameseIMEService.stop()
        volumeKeyInterceptor.stop()
        batteryService.stop()
        bluetoothService.stop()
        fullscreenMonitor.stop()
        mediaService.stop()
        clipboardService.stop()
        screenshotService.stop()
        downloadsService.stop()
        systemMonitorService.stop()
        fanControlService.stop()
        keepAwakeService.deactivateAwake()
        calendarService.stop()
    }

    // MARK: - State Dispatch

    public func dispatch(_ event: IslandEvent) {
        // Typing the password into the Touch ID window is a click elsewhere, but not a reason to close
        if codes.lockState == .unlocking, event == .clickedOutside || event == .hoverExited { return }
        let previousPhase = machineState.phase
        var nextState = IslandStateMachine.reduce(state: machineState, event: event)
        if previousPhase.isInteractive, !nextState.phase.isInteractive {
            // The clipboard and codes shortcuts should not change which tab opens next
            let returnTab = [.clipboard, .codes].contains(nextState.selectedTab) ? tabBeforePicker : nil
            nextState.selectedTab = preferences.openingTab ?? returnTab ?? nextState.selectedTab
            tabBeforePicker = nil
        }

        withAnimation(animation(from: previousPhase, to: nextState.phase)) {
            machineState = nextState
        }
        if nextState.phase != .expanded(.clipboard) {
            if clipboardPicker != nil { clipboardPicker = nil }
            if !clipboardQuery.isEmpty { clipboardQuery = "" }
        }
        if nextState.phase != .expanded(.codes) {
            if codesPicker != nil { codesPicker = nil }
            if !codesQuery.isEmpty { codesQuery = "" }
        }
        // A picture on its way to the add page passes through the drop zone
        codes.setShown(nextState.phase == .expanded(.codes) || (nextState.phase == .dragTarget && codes.isAdding))

        if previousPhase != nextState.phase {
            onPhaseChanged?(nextState.phase)
            if nextState.phase.isExpanded {
                batteryService.refreshNow()
            }
        }

        syncComposing()
        syncCameraLifecycle(phase: nextState.phase)
        syncSystemMonitorLifecycle(phase: nextState.phase)
        syncVolumeKeys()
    }

    /// `isReminder` banners were asked for on their own, so they do not depend on the pop-up alerts switch.
    public func presentHUD(_ hud: SystemHUDKind, duration: TimeInterval? = nil, isReminder: Bool = false) {
        guard preferences.isEnabled, preferences.enableSystemHUD || isReminder else { return }
        if isQuietFocusActive {
            // In Quiet Focus mode, suppress non-critical HUD interruptions except low-battery / explicit toasts
            switch hud {
            case .volume, .brightness, .capsLock, .inputSource, .screenshot, .downloadComplete:
                return
            case .battery(_, _, let isLowPower):
                if !isLowPower { return }
            case .bluetooth, .customToast:
                break
            }
        }
        dispatch(.presentHUD(hud))
        let ttl = duration ?? hud.defaultDuration
        hudDismissTask?.cancel()
        hudDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(ttl * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.dispatch(.hudExpired)
        }
    }

    public func refreshScreenGeometry() {
        let descriptor = Self.resolveTargetScreenDescriptor(mode: preferences.displayMode)
        let newGeo = NotchGeometryCalculator.calculate(
            for: descriptor,
            appearanceMode: preferences.appearanceMode
        )
        if newGeo != geometry {
            geometry = newGeo
            onGeometryUpdated?(newGeo)
            fullscreenMonitor.evaluateNow()
        }
    }

    public func toggleEnabled() {
        preferences.isEnabled.toggle()
    }

    public func selectTab(_ tab: IslandTab) {
        dispatch(.selectTab(tab))
    }

    public func collapse() {
        dispatch(.escapePressed)
    }

    // MARK: - Paste from Clipboard History

    public var visibleClipboardEntries: [ClipboardEntry] {
        ClipboardHistoryStore.filter(clipboardEntries, by: clipboardQuery)
    }

    /// Opens the clipboard list ready for the keyboard; the app being used stays in front.
    public func toggleClipboardPicker() {
        guard preferences.isEnabled, preferences.enableClipboardHistory else { return }
        guard clipboardPicker == nil else {
            dispatch(.escapePressed)
            return
        }
        clipboardService.checkNow()
        if !phase.isInteractive { tabBeforePicker = selectedTab }
        clipboardQuery = ""
        dispatch(.selectTab(.clipboard))
        dispatch(.clicked)
        clipboardPicker = ClipboardPicker()
        onKeyFocusRequested?()
    }

    /// Returns true when the key moved the selection or chose something.
    public func handlePickerKey(_ event: NSEvent) -> Bool {
        guard clipboardPicker != nil || codesPicker != nil else { return false }
        let modifiers = event.modifierFlags
        guard let action = ClipboardPicker.action(
            keyCode: event.keyCode,
            command: modifiers.contains(.command),
            otherModifiers: !modifiers.isDisjoint(with: [.control, .option, .shift]),
            isSearching: !(clipboardPicker != nil ? clipboardQuery : codesQuery).isEmpty
        ) else { return false }
        guard clipboardPicker != nil else { return handleCodesAction(action) }
        let entries = visibleClipboardEntries
        switch action {
        case .move(let offset):
            clipboardPicker?.move(by: offset, count: entries.count)
        case .pasteSelected:
            pasteClipboardEntry(at: clipboardPicker?.selection ?? 0, of: entries)
        case .paste(let index):
            pasteClipboardEntry(at: index, of: entries)
        }
        return true
    }

    private func pasteClipboardEntry(at index: Int, of entries: [ClipboardEntry]) {
        guard entries.indices.contains(index) else { return }
        pasteClipboardEntry(entries[index])
    }

    public func pasteClipboardEntry(_ entry: ClipboardEntry) {
        clipboardService.copyEntry(entry)
        dispatch(.escapePressed)
        guard PasteKeystroke.isAllowed else {
            presentHUD(.customToast(
                title: "Copied",
                subtitle: "Press ⌘V to paste. Allow Accessibility to paste automatically.",
                symbolName: "doc.on.clipboard.fill",
                accentColor: .accentBlue
            ))
            return
        }
        Task { @MainActor in
            // Give the keyboard focus time to return to the app underneath
            try? await Task.sleep(for: .milliseconds(80))
            PasteKeystroke.send()
        }
    }

    // MARK: - Verification Codes

    public var visibleCodeAccounts: [OTPAccount] {
        OTPAccount.filter(codes.accounts, by: codesQuery)
    }

    /// Opens the codes ready for the keyboard, asking for Touch ID when they are locked.
    public func toggleCodesPicker() {
        guard preferences.isEnabled, preferences.enableCodes else { return }
        guard codesPicker == nil else {
            dispatch(.escapePressed)
            return
        }
        codeEntryTask?.cancel()
        codeTarget = NSWorkspace.shared.frontmostApplication
        if !phase.isInteractive { tabBeforePicker = selectedTab }
        codesQuery = ""
        dispatch(.selectTab(.codes))
        dispatch(.clicked)
        guard !codes.isAdding else { return }
        codesPicker = ClipboardPicker()
        onKeyFocusRequested?()
        unlockCodes()
    }

    public func unlockCodes() {
        guard codes.lockState == .locked else { return }
        Task { @MainActor in
            _ = await codes.unlock()
            // The Touch ID window had the keyboard
            if phase == .expanded(.codes) { onKeyFocusRequested?() }
        }
    }

    private func handleCodesAction(_ action: ClipboardPicker.Action) -> Bool {
        guard codes.lockState == .unlocked else {
            if action == .pasteSelected { unlockCodes() }
            return action == .pasteSelected
        }
        // The add form needs its own digits and Return
        guard !codes.isAdding else { return false }
        let accounts = visibleCodeAccounts
        let index: Int
        switch action {
        case .move(let offset):
            codesPicker?.move(by: offset, count: accounts.count)
            return true
        case .pasteSelected: index = codesPicker?.selection ?? 0
        case .paste(let chosen): index = chosen
        }
        if accounts.indices.contains(index) { typeCode(of: accounts[index]) }
        return true
    }

    /// Types the code into the app that was in front, waiting for the next one if this one is about to expire.
    public func typeCode(of account: OTPAccount) {
        let target = codeTarget
        dispatch(.escapePressed)
        guard PasteKeystroke.isAllowed else {
            copyCodeInstead(account, reason: "Press ⌘V. Allow Accessibility to type it for you.")
            return
        }
        codeEntryTask?.cancel()
        codeEntryTask = Task { @MainActor [weak self] in
            let delay = account.delayForFreshCode(at: Date())
            if delay > 0 {
                self?.showCodeWait(true)
                try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(20))
                self?.showCodeWait(false)
            }
            // Give the keyboard focus time to return to the app underneath
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self else { return }
            guard let target, NSWorkspace.shared.frontmostApplication == target else {
                self.copyCodeInstead(account, reason: "You changed apps, so press ⌘V to paste")
                return
            }
            await PasteKeystroke.type(digits: account.code(at: Date()))
        }
    }

    private func copyCodeInstead(_ account: OTPAccount, reason: String) {
        codes.copyCode(of: account)
        presentHUD(.customToast(
            title: "Code Copied", subtitle: reason, symbolName: "key.fill", accentColor: .accentBlue
        ), isReminder: true)
    }

    private func showCodeWait(_ isWaiting: Bool) {
        let activityID = "system:codewait"
        if isWaiting {
            liveActivities.upsert(LiveActivityItem(
                id: activityID,
                kind: .custom(
                    id: activityID, title: "Next code…", subtitle: nil, progress: nil,
                    symbolName: "key.fill", accentColor: .accentBlue
                ),
                priority: 95
            ))
        } else {
            liveActivities.remove(id: activityID)
        }
        syncActivitiesState()
    }

    /// Telex would turn "google" or a setup key into something else.
    private func syncComposing() {
        vietnameseIMEService.setComposingPaused(hasKeyboardFocus && phase == .expanded(.codes))
    }

    public var acceptsDrops: Bool { preferences.enableFileShelf || codes.isAdding }

    /// A picture dropped while adding codes is read for QR codes; anything else goes to the shelf.
    public func handleDroppedFiles(_ urls: [URL]) {
        if codes.isAdding {
            dispatch(.selectTab(.codes))
            dispatch(.clicked)
            codes.addFromFiles(urls)
        } else {
            shelfService.addFiles(urls)
            dispatch(.fileDropped)
        }
    }

    // MARK: - Copy Text from Images

    /// Which image is being read, or was just read, for feedback next to its button.
    public struct TextCopy: Equatable {
        public enum Phase { case reading, copied, noText, failed }
        public var id: UUID
        public var phase: Phase
    }

    public func copyText(from item: ShelfItem) {
        copyText(from: .file(item.url), id: item.id)
    }

    public func copyText(from entry: ClipboardEntry) {
        guard case .image(let data, _, _) = entry.kind else { return }
        copyText(from: .image(data), id: entry.id)
    }

    public func copyTextFromLastScreenshot() {
        guard let url = lastScreenshot else { return }
        dispatch(.hudExpired)
        copyText(from: .file(url), id: UUID())
    }

    private func copyText(from source: TextRecognition.Source, id: UUID) {
        guard textCopy?.phase != .reading else { return }
        textCopy = TextCopy(id: id, phase: .reading)
        let activityID = "system:textcopy"
        liveActivities.upsert(LiveActivityItem(
            id: activityID,
            kind: .custom(
                id: activityID, title: "Reading…", subtitle: nil, progress: nil,
                symbolName: "text.viewfinder", accentColor: .accentBlue
            ),
            priority: 90
        ))
        syncActivitiesState()
        textCopyTask = Task { @MainActor [weak self] in
            let text = await TextRecognition.recognize(source)
            guard !Task.isCancelled, let self else { return }
            self.liveActivities.remove(id: activityID)
            self.syncActivitiesState()
            let result: TextCopy.Phase = text.map { $0.isEmpty ? .noText : .copied } ?? .failed
            if let text, !text.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            self.textCopy = TextCopy(id: id, phase: result)
            self.presentTextCopyResult(result, text: text ?? "")
            try? await Task.sleep(for: .seconds(1.6))
            if self.textCopy == TextCopy(id: id, phase: result) { self.textCopy = nil }
        }
    }

    private func presentTextCopyResult(_ result: TextCopy.Phase, text: String) {
        let preview = text.split(whereSeparator: \.isNewline).first.map(String.init)
        presentHUD(.customToast(
            title: result == .copied ? "Text Copied" : (result == .noText ? "No Text Found" : "Couldn’t Read the Image"),
            subtitle: result == .copied ? preview : nil,
            symbolName: result == .copied ? "text.viewfinder" : "exclamationmark.triangle.fill",
            accentColor: result == .copied ? .accentGreen : .accentOrange
        ))
    }

    /// Brings forward the app a banner belongs to, if it is still running.
    public func openApp(bundleID: String) {
        dispatch(.hudExpired)
        guard let url = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.bundleURL
        else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: - URL Scheme / CLI Live Activity API

    public func handleURL(_ url: URL) {
        guard let command = URLCommandParser.parse(url) else { return }
        switch command {
        case .notify(let title, let subtitle, let symbolName, let accentColor, let duration, let appBundleID):
            presentHUD(
                .customToast(
                    title: title, subtitle: subtitle, symbolName: symbolName, accentColor: accentColor,
                    appBundleID: appBundleID
                ),
                duration: duration
            )

        case .liveActivity(let id, let title, let subtitle, let progress, let symbolName, let accentColor, let ttl):
            let expiresAt = ttl.map { Date().addingTimeInterval($0) }
            liveActivities.upsert(LiveActivityItem(
                id: "custom:\(id)",
                kind: .custom(
                    id: id,
                    title: title,
                    subtitle: subtitle,
                    progress: progress,
                    symbolName: symbolName,
                    accentColor: accentColor
                ),
                priority: 85,
                expiresAt: expiresAt
            ))
            syncActivitiesState()
            scheduleTTLPrunerIfNeeded()

        case .dismissActivity(let id):
            liveActivities.remove(id: "custom:\(id)")
            syncActivitiesState()

        case .expand(let tab):
            if let tab {
                dispatch(.selectTab(tab))
            }
            // Pin open: the pointer is usually elsewhere when a URL command arrives.
            dispatch(.clicked)

        case .collapse:
            dispatch(.escapePressed)

        case .startTimer(let seconds, let label):
            timerService.startPreset(seconds: seconds, label: label, mode: .countdown)
            dispatch(.selectTab(.timer))
        }
    }

    // MARK: - Demo Triggers (for testing & Settings preview)

    public func toggleVietnameseTelex() {
        vietnameseIMEService.toggleLanguageMode(manual: true)
    }

    public func triggerTestHUD() {
        presentHUD(.customToast(
            title: "Notch Space Active",
            subtitle: "120Hz Native macOS Island",
            symbolName: "sparkles",
            accentColor: .accentBlue
        ), duration: 2.6)
    }

    // MARK: - Private Wiring

    private func wireServices() {
        audioService.onVolumeChanged = { [weak self] level, muted in
            guard let self else { return }
            self.volumeLevel = level
            self.isMuted = muted
            if self.preferences.enableSystemHUD {
                self.presentHUD(.volume(level: level, isMuted: muted))
            }
        }

        volumeKeyInterceptor.onKeyPressed = { [weak self] key, fine in
            self?.audioService.press(key, fine: fine)
        }

        audioService.onOutputDevicesChanged = { [weak self] devices in
            guard let self else { return }
            self.audioOutputDevices = devices
            self.adjustableVolumeKeys = self.audioService.adjustableKeys
            self.syncVolumeKeys()
        }

        audioService.onAudioOutputActiveChanged = { [weak self] active in
            self?.mediaService.setAudioOutputActive(active)
        }

        audioService.onMicrophoneActiveChanged = { [weak self] active in
            guard let self else { return }
            self.isMicrophoneActive = active
            if active && self.preferences.enableMicIndicator {
                self.liveActivities.upsert(LiveActivityItem(
                    id: "system:mic",
                    kind: .microphone(appHint: nil),
                    priority: 95
                ))
            } else {
                self.liveActivities.remove(id: "system:mic")
            }
            self.syncActivitiesState()
        }

        batteryService.onBatteryStateUpdated = { [weak self] pct, charging, _, _ in
            guard let self else { return }
            self.batteryPercentage = pct
            self.isCharging = charging
        }

        batteryService.onBatteryEvent = { [weak self] pct, charging, lowPower in
            guard let self else { return }
            self.batteryPercentage = pct
            self.isCharging = charging
            if self.preferences.enableSystemHUD {
                self.presentHUD(.battery(percentage: pct, isCharging: charging, isLowPower: lowPower))
            }
        }

        bluetoothService.onDeviceConnected = { [weak self] device in
            guard let self, self.preferences.enableSystemHUD else { return }
            self.presentHUD(.bluetooth(
                deviceName: device.name,
                symbolName: device.symbolName,
                batteryLevel: device.singleBattery,
                leftBattery: device.leftBattery,
                rightBattery: device.rightBattery,
                caseBattery: device.caseBattery
            ))
        }

        bluetoothService.onConnectedDevicesUpdated = { [weak self] devices in
            self?.bluetoothDevices = devices
        }

        fullscreenMonitor.targetDisplayID = { [weak self] in
            self?.geometry.screen.displayID ?? CGMainDisplayID()
        }
        fullscreenMonitor.onFullscreenChanged = { [weak self] isFullscreen in
            guard let self else { return }
            self.dispatch(.fullscreenChanged(
                isFullscreen: isFullscreen,
                hideInFullscreen: self.preferences.hideInFullscreen
            ))
        }

        mediaService.onTrackChanged = { [weak self] track in
            guard let self else { return }
            self.currentTrack = track
            if self.preferences.enableLiveLyrics {
                self.lyricsService.loadLyricsIfNeeded(for: track)
            }
            if let track, self.preferences.enableMediaModule {
                if track.duration > 0 {
                    self.mediaControlPermissionHint = nil
                }
                self.liveActivities.upsert(LiveActivityItem(
                    id: "system:media",
                    kind: .media(
                        title: track.title,
                        artist: track.artist,
                        isPlaying: track.isPlaying,
                        accentColor: track.accentColor
                    ),
                    priority: track.isPlaying ? 60 : 35
                ))
            } else {
                self.mediaControlPermissionHint = nil
                self.liveActivities.remove(id: "system:media")
            }
            self.syncActivitiesState()
        }

        mediaService.onControlPermissionNeeded = { [weak self] browserHint in
            self?.mediaControlPermissionHint = "Allow Accessibility or enable \(browserHint) → Allow JavaScript from Apple Events"
        }

        mediaService.onControlSucceeded = { [weak self] in
            self?.mediaControlPermissionHint = nil
        }

        timerService.onSnapshotChanged = { [weak self] snap in
            guard let self else { return }
            self.timerSnapshot = snap
            if snap.isActive && self.preferences.enableTimerModule {
                self.liveActivities.upsert(LiveActivityItem(
                    id: "system:timer",
                    kind: .timer(
                        label: snap.label,
                        remaining: snap.mode == .stopwatch ? snap.elapsed : snap.remaining,
                        total: snap.totalDuration,
                        isRunning: snap.isRunning
                    ),
                    priority: snap.isCompleted ? 98 : 80
                ))
            } else {
                self.liveActivities.remove(id: "system:timer")
            }
            self.syncFocusWithTimer()
            self.syncActivitiesState()
        }

        timerService.onTimerCompleted = { [weak self] label in
            self?.presentHUD(.customToast(
                title: "\(label) Complete",
                subtitle: "Time is up!",
                symbolName: "timer",
                accentColor: .accentOrange
            ), duration: 4.0)
        }

        shelfService.onItemsChanged = { [weak self] items in
            guard let self else { return }
            self.shelfItems = items
            let urls = Set(items.map(\.url))
            self.shelfIcons = self.shelfIcons.filter { urls.contains($0.key) }
        }

        shelfService.onIconLoaded = { [weak self] url, icon in
            guard let self, self.shelfItems.contains(where: { $0.url == url }) else { return }
            self.shelfIcons[url] = icon
        }

        calendarService.onEventsChanged = { [weak self] events in
            self?.calendarEvents = events
        }

        calendarService.onAccessStateChanged = { [weak self] state in
            self?.calendarAccessState = state
        }

        calendarService.onPermissionJustGranted = { [weak self] in
            guard let self else { return }
            self.dispatch(.selectTab(.calendar))
            self.dispatch(.clicked)
        }

        cameraService.onStatusChanged = { [weak self] status, sessionID in
            self?.cameraStatus = status
            self?.cameraSessionID = sessionID
        }

        cameraService.onPermissionJustGranted = { [weak self] in
            guard let self else { return }
            self.dispatch(.selectTab(.mirror))
            self.dispatch(.clicked)
        }

        codes.onCameraPermissionGranted = { [weak self] in
            guard let self, self.codes.isAdding else { return }
            self.dispatch(.selectTab(.codes))
            self.dispatch(.clicked)
            self.codes.restartCamera()
        }

        cameraService.onRecordingStateChanged = { [weak self] isRec, elapsed in
            guard let self else { return }
            self.isRecordingVideo = isRec
            self.recordingElapsed = elapsed
            if isRec {
                self.liveActivities.upsert(LiveActivityItem(
                    id: "system:recording",
                    kind: .recording(elapsed: elapsed),
                    priority: 99
                ))
            } else {
                self.liveActivities.remove(id: "system:recording")
            }
            self.syncActivitiesState()
        }

        cameraService.onMediaCaptured = { [weak self] media in
            guard let self else { return }
            self.shelfService.addFiles([media.url])
            let notice = media.isVideo ? "Video saved • Added to Shelf" : "Photo saved • Added to Shelf"
            self.lastCameraCaptureNotice = notice
            self.captureNoticeTask?.cancel()
            self.captureNoticeTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                self?.lastCameraCaptureNotice = nil
            }

            if !self.machineState.phase.isExpanded {
                self.presentHUD(.customToast(
                    title: media.isVideo ? "Video Saved" : "Photo Saved",
                    subtitle: "Added to File Shelf",
                    symbolName: media.isVideo ? "video.fill" : "camera.fill",
                    accentColor: .accentGreen
                ), duration: 3.0)
            }
        }

        brightnessService.onBrightnessChanged = { [weak self] level in
            guard let self, self.preferences.enableSystemHUD else { return }
            self.presentHUD(.brightness(level: level))
        }

        keyboardService.onCapsLockChanged = { [weak self] isOn in
            guard let self else { return }
            self.isCapsLockOn = isOn
            if self.preferences.enableKeyboardHUD && self.preferences.enableSystemHUD {
                self.presentHUD(.capsLock(isOn: isOn))
            }
        }

        keyboardService.onInputSourceChanged = { [weak self] name, shortCode, isVN in
            guard let self else { return }
            guard !self.preferences.enableBuiltInTelex else {
                // 🌐 or another app can bring Apple's Vietnamese keyboard back, which would convert every word twice
                if isVN, self.preferences.hideSystemInputMenu, self.vietnameseIMEService.isTapActive {
                    VietnameseIMEService.switchAwayFromSystemVietnameseIMEIfNeeded()
                }
                return
            }
            self.currentInputShortCode = shortCode
            self.isVietnameseInput = isVN
            if self.preferences.enableKeyboardHUD && self.preferences.enableSystemHUD {
                self.presentHUD(.inputSource(name: name, shortCode: shortCode, isVietnamese: isVN))
            }
        }

        vietnameseIMEService.onTapActiveChanged = { [weak self] _ in
            self?.syncSystemInputMenu()
        }

        vietnameseIMEService.onModeChanged = { [weak self] isVN, manual in
            guard let self else { return }
            self.isVietnameseInput = isVN
            self.currentInputShortCode = isVN ? "TELEX" : "EN"
            self.onInputModeDisplayChanged?()
            if manual && self.preferences.telexVietnameseActive != isVN {
                self.preferences.telexVietnameseActive = isVN
            }
            if self.preferences.enableKeyboardHUD && self.preferences.enableSystemHUD {
                self.presentHUD(.inputSource(
                    name: isVN ? "Notch Space Telex" : "English (ABC)",
                    shortCode: isVN ? "TELEX" : "EN",
                    isVietnamese: isVN
                ))
            }
        }

        clipboardService.onEntriesChanged = { [weak self] entries in
            self?.clipboardEntries = entries
        }

        clipboardService.onCapturePausedChanged = { [weak self] paused in
            self?.isClipboardPaused = paused
        }

        notesService.onTextChanged = { [weak self] newText in
            self?.quickNotesText = newText
        }

        screenshotService.onCaptureDetected = { [weak self] fileURL, isVideo in
            guard let self, self.preferences.enableScreenshotTray else { return }
            self.shelfService.addFiles([fileURL])
            if !self.machineState.phase.isExpanded {
                self.lastScreenshot = isVideo ? nil : fileURL
                self.presentHUD(.screenshot(fileName: fileURL.lastPathComponent, isVideo: isVideo))
            }
        }

        keepAwakeService.onStateChanged = { [weak self] active, remaining, duration in
            guard let self else { return }
            self.isKeepAwakeActive = active
            self.keepAwakeRemaining = remaining
            self.keepAwakeDuration = duration
            if active {
                self.liveActivities.upsert(LiveActivityItem(
                    id: "system:keepawake",
                    kind: .keepAwake(remaining: remaining),
                    priority: 45
                ))
            } else {
                self.liveActivities.remove(id: "system:keepawake")
            }
            self.syncActivitiesState()
        }

        keepAwakeService.onQuietFocusChanged = { [weak self] active in
            self?.isQuietFocusActive = active
            self?.syncVolumeKeys()
        }

        fanControlService.onStateChanged = { [weak self] in
            guard let self else { return }
            self.isFanHelperInstalled = self.fanControlService.isHelperInstalled
            self.fanControlMode = self.fanControlService.activeMode
            self.fanThermalFailsafeActive = self.fanControlService.thermalFailsafeActive
            self.fanControlStatusMessage = self.fanControlService.statusMessage
            self.isFanControlBusy = self.fanControlService.isBusy
            self.hasControllableFans = self.fanControlService.hasFans
        }

        systemMonitorService.onMetricsUpdated = { [weak self] metrics in
            guard let self else { return }
            self.systemMetrics = metrics
            var activitiesChanged = false

            if self.preferences.pinNetworkOnNotch {
                self.liveActivities.upsert(LiveActivityItem(
                    id: "system:network",
                    kind: .networkMonitor(
                        downBytesPerSec: metrics.downloadBytesPerSec,
                        upBytesPerSec: metrics.uploadBytesPerSec
                    ),
                    priority: 40
                ))
                activitiesChanged = true
            }

            if self.preferences.pinThermalOnNotch {
                self.liveActivities.upsert(LiveActivityItem(
                    id: "system:thermal",
                    kind: .thermalMonitor(
                        tempC: metrics.thermal.peakTempC,
                        fanRPM: metrics.thermal.primaryFanRPM,
                        alertLevel: metrics.thermal.alertLevel
                    ),
                    priority: 42
                ))
                activitiesChanged = true
            }

            if activitiesChanged {
                self.syncActivitiesState()
            }

            if self.preferences.enableOverheatAlert,
               !self.isQuietFocusActive,
               metrics.thermal.alertLevel == .hot,
               let temp = metrics.thermal.peakTempC {
                let now = Date()
                if self.lastOverheatAlertAt == nil || now.timeIntervalSince(self.lastOverheatAlertAt!) >= 90 {
                    self.lastOverheatAlertAt = now
                    let rpmText = metrics.thermal.primaryFanRPM.map { " • Fan \($0) RPM" } ?? ""
                    self.presentHUD(.customToast(
                        title: "High Temperature",
                        subtitle: "CPU \(Int(temp.rounded()))°C\(rpmText)",
                        symbolName: "flame.fill",
                        accentColor: .accentRed
                    ))
                }
            }
        }

        lyricsService.onLyricsUpdated = { [weak self] parsed, loading in
            guard let self else { return }
            self.currentLyrics = parsed
            self.isLoadingLyrics = loading
        }

        countdownStore.onItemsChanged = { [weak self] _ in
            self?.refreshCountdowns()
        }

        downloadsService.onActiveDownloadChanged = { [weak self] active in
            guard let self, self.preferences.enableDownloadsWatcher else { return }
            if let active {
                self.liveActivities.upsert(LiveActivityItem(
                    id: "system:download",
                    kind: .download(fileName: active.fileName, bytesDownloaded: active.bytesDownloaded),
                    priority: 82
                ))
            } else {
                self.liveActivities.remove(id: "system:download")
            }
            self.syncActivitiesState()
        }

        downloadsService.onDownloadCompleted = { [weak self] fileURL in
            guard let self, self.preferences.enableDownloadsWatcher else { return }
            self.shelfService.addFiles([fileURL])
            if !self.machineState.phase.isExpanded {
                self.presentHUD(.downloadComplete(fileName: fileURL.lastPathComponent))
            }
        }
    }

    // MARK: - Quiet Focus

    public func toggleQuietFocus() {
        timerFocusLink.userDidToggle()
        keepAwakeService.toggleQuietFocus()
    }

    private func syncFocusWithTimer() {
        let isFocusing = preferences.linkFocusWithTimer && timerSnapshot.mode == .pomodoro && timerSnapshot.isRunning
        if let quiet = timerFocusLink.update(isFocusing: isFocusing, isQuietFocusActive: isQuietFocusActive) {
            keepAwakeService.setQuietFocus(quiet)
        }
    }

    // MARK: - Countdowns & Lunar Reminders

    private func refreshCountdowns(now: Date = Date()) {
        countdownsDay = Calendar.current.startOfDay(for: now)
        let lunar = LunarReminderPlanner.countdowns(for: preferences.lunarAnniversaries, from: now)
        countdownItems = (countdownStore.allCountdowns(from: now) + lunar).sorted { $0.targetDate < $1.targetDate }
    }

    private func startDailyChecks() {
        refreshCountdowns()
        dailyCheckTask?.cancel()
        dailyCheckTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30), tolerance: .seconds(15))
                guard !Task.isCancelled, let self else { break }
                let now = Date()
                if self.countdownsDay != Calendar.current.startOfDay(for: now) {
                    self.refreshCountdowns(now: now)
                }
                self.showDueLunarReminder(now: now)
            }
        }
    }

    /// Shows the next unseen reminder of the day, once somebody is at the Mac to read it.
    func showDueLunarReminder(now: Date, secondsSinceInput: TimeInterval? = nil) {
        guard preferences.remindLunarFirstAndFifteenth || !preferences.lunarAnniversaries.isEmpty,
              Calendar.current.component(.hour, from: now) >= preferences.lunarReminderHour,
              phase == .idle || phase == .compact else { return }
        let idle = secondsSinceInput ?? CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: CGEventType(rawValue: ~0) ?? .mouseMoved // kCGAnyInputEventType
        )
        guard idle < 60 else { return }

        let due = LunarReminderPlanner.reminders(
            on: now,
            includeFirstAndFifteenth: preferences.remindLunarFirstAndFifteenth,
            anniversaries: preferences.lunarAnniversaries,
            leadDays: preferences.lunarReminderLeadDays
        )
        let shownKey = "com.duyhung.notchspace.lunar.shown.v1"
        let shown = UserDefaults.standard.stringArray(forKey: shownKey) ?? []
        guard let next = due.first(where: { !shown.contains($0.id) }) else { return }

        presentHUD(
            .customToast(
                title: next.title,
                subtitle: next.subtitle,
                symbolName: "moon.stars.fill",
                accentColor: IslandColor(red: 1.0, green: 0.82, blue: 0.2)
            ),
            duration: 12,
            isReminder: true
        )
        guard case .transientHUD = phase else { return }
        // Only today's ids matter, so the list never grows
        let today = Set(due.map(\.id))
        UserDefaults.standard.set(shown.filter(today.contains) + [next.id], forKey: shownKey)
    }

    private func syncActivitiesState() {
        let hasActive = liveActivities.hasActiveActivities
        dispatch(.activitiesChanged(hasActive: hasActive))
    }

    private func scheduleTTLPrunerIfNeeded() {
        let expiringDates = liveActivities.allItems.compactMap(\.expiresAt)
        guard let soonest = expiringDates.min() else {
            ttlPruneTask?.cancel()
            ttlPruneTask = nil
            return
        }

        let waitSeconds = max(0.25, soonest.timeIntervalSinceNow + 0.05)
        ttlPruneTask?.cancel()
        ttlPruneTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(waitSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.liveActivities.pruneExpired(at: Date())
            self.syncActivitiesState()
            self.scheduleTTLPrunerIfNeeded()
        }
    }

    public func toggleCameraRecordWithAudio() {
        cameraRecordWithAudio.toggle()
        cameraService.recordWithAudio = cameraRecordWithAudio
    }

    public func ensureCameraStartedForMirror() {
        guard case .expanded(.mirror) = machineState.phase, preferences.enableCameraMirror else {
            return
        }
        cameraService.startPreview()
    }

    /// Takes the volume keys only while the notch can show the volume, so there is always one display and never two.
    private func syncVolumeKeys() {
        let canShowVolume = preferences.isEnabled && preferences.enableSystemHUD && preferences.replaceSystemVolumeHUD
            && !isQuietFocusActive && !machineState.isFullscreenHidden && !machineState.phase.isInteractive
        volumeKeyInterceptor.setInterceptedKeys(canShowVolume ? adjustableVolumeKeys : [])
    }

    /// Apple's input menu is only in the way while Telex is really typing.
    private func syncSystemInputMenu() {
        SystemInputMenu.setHidden(preferences.hideSystemInputMenu && vietnameseIMEService.isTapActive)
    }

    private func syncCameraLifecycle(phase: IslandPhase) {
        if case .expanded(.mirror) = phase, preferences.enableCameraMirror {
            cameraService.startPreview()
        } else {
            cameraService.stopPreview()
        }
    }

    private func syncSystemMonitorLifecycle(phase: IslandPhase) {
        let inSystemTab: Bool
        if case .expanded(.system) = phase {
            inSystemTab = true
            bluetoothService.refreshConnectedBatteries()
        } else {
            inSystemTab = false
        }
        systemMonitorService.setMonitoringActive(
            inSystemTab || preferences.pinNetworkOnNotch || preferences.pinThermalOnNotch
        )
    }

    private func applyPreferencesChange(from old: PreferencesSnapshot) {
        if preferences.isEnabled != old.isEnabled {
            dispatch(.setEnabled(preferences.isEnabled))
            onPanelVisibilityChanged?(preferences.isEnabled)
        }
        if preferences.appearanceMode != old.appearanceMode || preferences.displayMode != old.displayMode {
            refreshScreenGeometry()
        }
        if preferences.hideInFullscreen != old.hideInFullscreen {
            dispatch(.fullscreenChanged(
                isFullscreen: fullscreenMonitor.isFullscreen,
                hideInFullscreen: preferences.hideInFullscreen
            ))
        }
        if !preferences.enableMicIndicator {
            liveActivities.remove(id: "system:mic")
            syncActivitiesState()
        }
        if !preferences.enableMediaModule {
            liveActivities.remove(id: "system:media")
            syncActivitiesState()
        }
        if !preferences.enableTimerModule {
            liveActivities.remove(id: "system:timer")
            syncActivitiesState()
        }
        if preferences.enableClipboardHistory != old.enableClipboardHistory {
            if preferences.enableClipboardHistory {
                clipboardService.start()
            } else {
                clipboardService.stop()
            }
        }
        if preferences.saveClipboardHistory != old.saveClipboardHistory {
            clipboardService.setPersistence(enabled: preferences.saveClipboardHistory)
        }
        if preferences.linkFocusWithTimer != old.linkFocusWithTimer {
            syncFocusWithTimer()
        }
        if preferences.lunarAnniversaries != old.lunarAnniversaries {
            refreshCountdowns()
        }
        if preferences.openHotKey != old.openHotKey || preferences.clipboardHotKey != old.clipboardHotKey
            || preferences.codesHotKey != old.codesHotKey || preferences.enableCodes != old.enableCodes
            || preferences.enableClipboardHistory != old.enableClipboardHistory
            || preferences.isEnabled != old.isEnabled {
            onHotKeyChanged?()
        }
        if preferences.languageHotKey != old.languageHotKey
            || preferences.enableTextShortcuts != old.enableTextShortcuts
            || preferences.textShortcuts != old.textShortcuts {
            vietnameseIMEService.updateShortcuts(from: preferences)
        }
        if preferences.defaultTab != old.defaultTab, !machineState.phase.isInteractive, let tab = preferences.openingTab {
            machineState.selectedTab = tab
        }
        if preferences.enableScreenshotTray != old.enableScreenshotTray {
            if preferences.enableScreenshotTray {
                screenshotService.start()
            } else {
                screenshotService.stop()
            }
        }
        if preferences.enableDownloadsWatcher != old.enableDownloadsWatcher {
            if preferences.enableDownloadsWatcher {
                downloadsService.start()
            } else {
                downloadsService.stop()
                liveActivities.remove(id: "system:download")
                syncActivitiesState()
            }
        }
        if preferences.enableLiveLyrics != old.enableLiveLyrics {
            if preferences.enableLiveLyrics {
                lyricsService.loadLyricsIfNeeded(for: currentTrack)
            } else {
                lyricsService.loadLyricsIfNeeded(for: nil)
            }
        }
        if preferences.pinNetworkOnNotch != old.pinNetworkOnNotch {
            if !preferences.pinNetworkOnNotch {
                liveActivities.remove(id: "system:network")
                syncActivitiesState()
            }
            syncSystemMonitorLifecycle(phase: machineState.phase)
        }
        if preferences.pinThermalOnNotch != old.pinThermalOnNotch {
            if !preferences.pinThermalOnNotch {
                liveActivities.remove(id: "system:thermal")
                syncActivitiesState()
            }
            syncSystemMonitorLifecycle(phase: machineState.phase)
        }
        if !preferences.enabledTabs.contains(selectedTab), let fallback = preferences.enabledTabs.first {
            if machineState.phase.isExpanded {
                dispatch(.selectTab(fallback))
            } else {
                machineState.selectedTab = fallback
            }
        }
        if preferences.replaceSystemVolumeHUD != old.replaceSystemVolumeHUD
            || preferences.enableSystemHUD != old.enableSystemHUD {
            syncVolumeKeys()
        }
        if preferences.hideSystemInputMenu != old.hideSystemInputMenu {
            syncSystemInputMenu()
        }
        if preferences.launchAtLogin != old.launchAtLogin {
            configureLaunchAtLogin(enabled: preferences.launchAtLogin)
        }
        if preferences.enableBuiltInTelex != old.enableBuiltInTelex
            || preferences.telexModernTone != old.telexModernTone
            || preferences.telexAutoRestoreEnglish != old.telexAutoRestoreEnglish
            || preferences.telexSmartPerApp != old.telexSmartPerApp
            || preferences.telexFixBrowserAutocomplete != old.telexFixBrowserAutocomplete {
            vietnameseIMEService.configure(from: preferences)
            if preferences.enableBuiltInTelex {
                isVietnameseInput = vietnameseIMEService.isVietnameseMode
                currentInputShortCode = isVietnameseInput ? "TELEX" : "EN"
            } else {
                isVietnameseInput = keyboardService.isVietnameseInput
                currentInputShortCode = keyboardService.currentInputShortCode
            }
            onInputModeDisplayChanged?()
        }
    }

    private func configureLaunchAtLogin(enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Silently ignore when running unsigned outside /Applications
        }
    }

    private func animation(from old: IslandPhase, to new: IslandPhase) -> Animation {
        switch (old, new) {
        case (_, .transientHUD), (.transientHUD, _):
            return IslandMotion.snappy
        default:
            return IslandMotion.morph
        }
    }

    // MARK: - Screen Resolution

    public static func resolveTargetScreenDescriptor(mode: DisplaySelectionMode) -> ScreenDescriptor {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            return ScreenDescriptor(
                frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                safeAreaTop: 32,
                auxiliaryTopLeftWidth: 660,
                auxiliaryTopRightWidth: 660
            )
        }

        let chosen: NSScreen
        switch mode {
        case .activeScreen:
            let cursor = NSEvent.mouseLocation
            chosen = screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main ?? screens[0]
        case .builtInOnly:
            chosen = screens.first(where: { Self.isBuiltIn($0) }) ?? screens[0]
        case .primaryScreen:
            chosen = screens[0]
        }

        let displayID = (chosen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return ScreenDescriptor(
            frame: chosen.frame,
            safeAreaTop: chosen.safeAreaInsets.top,
            auxiliaryTopLeftWidth: chosen.auxiliaryTopLeftArea?.width ?? 0,
            auxiliaryTopRightWidth: chosen.auxiliaryTopRightArea?.width ?? 0,
            displayID: displayID,
            isBuiltIn: Self.isBuiltIn(chosen)
        )
    }

    private static func isBuiltIn(_ screen: NSScreen) -> Bool {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return false
        }
        return CGDisplayIsBuiltin(CGDirectDisplayID(num.uint32Value)) != 0
    }
}
