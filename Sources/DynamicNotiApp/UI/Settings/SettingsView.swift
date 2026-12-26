import AppKit
import AVFoundation
import DynamicNotiCore
import SwiftUI

public enum AppInfo {
    /// Version from Info.plist; empty when running unbundled via `swift run`.
    public static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    public static let nameAndVersion = version.isEmpty ? "Notch Space" : "Notch Space \(version)"
}

/// Settings window: one topic per page, listed in a sidebar.
public struct SettingsView: View {
    public static let windowSize = CGSize(width: 700, height: 520)

    enum Page: String, CaseIterable, Identifiable {
        case general = "General"
        case tabs = "Island Tabs"
        case alerts = "Alerts"
        case typing = "Vietnamese"
        case lunar = "Lunar Dates"
        case fans = "Fans"
        case permissions = "Permissions"
        case automation = "Automation"

        var id: String { rawValue }

        var symbolName: String {
            switch self {
            case .general: return "gearshape"
            case .tabs: return "square.grid.2x2"
            case .alerts: return "bell.badge"
            case .typing: return "keyboard"
            case .lunar: return "moon.stars"
            case .fans: return "fanblades"
            case .permissions: return "lock.shield"
            case .automation: return "terminal"
            }
        }
    }

    @Bindable var coordinator: IslandCoordinator
    public var onClose: (() -> Void)?
    @State private var page: Page
    @State private var customFanRPM: Double = 3200
    @State private var copiedSnippet: String?

    public init(coordinator: IslandCoordinator, onClose: (() -> Void)? = nil) {
        self.init(coordinator: coordinator, page: .general, onClose: onClose)
    }

    init(coordinator: IslandCoordinator, page: Page, onClose: (() -> Void)? = nil) {
        self.coordinator = coordinator
        self.onClose = onClose
        self._page = State(initialValue: page)
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                // Permissions are granted in System Settings, so poll while this window is on screen
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    Form { pageContent }
                        .formStyle(.grouped)
                }
            }

            Divider()

            HStack {
                Text(AppInfo.nameAndVersion)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Show Test Banner") {
                    coordinator.triggerTestHUD()
                }
                Button("Done") {
                    onClose?()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 2) {
            ForEach(Page.allCases) { item in
                Button {
                    page = item
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbolName)
                            .frame(width: 20)
                        Text(item.rawValue)
                        Spacer(minLength: 0)
                        if needsAttention(item) {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 7, height: 7)
                                .accessibilityLabel("Needs attention")
                        }
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(page == item ? Color.white : Color.primary)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(
                        page == item ? Color.accentColor : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
            Spacer()
        }
        .padding(10)
        .frame(width: 186)
    }

    private func needsAttention(_ item: Page) -> Bool {
        switch item {
        case .typing:
            return coordinator.preferences.enableBuiltInTelex && !MediaKeyDispatcher.hasAccessibilityAccess
        case .permissions:
            return !MediaKeyDispatcher.hasAccessibilityAccess
        default:
            return false
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .general: generalPage
        case .tabs: tabsPage
        case .alerts: alertsPage
        case .typing: typingPage
        case .lunar: LunarDatesPage(coordinator: coordinator)
        case .fans: fansPage
        case .permissions: permissionsPage
        case .automation: automationPage
        }
    }

    // MARK: - General

    @ViewBuilder
    private var generalPage: some View {
        Section {
            Toggle("Show the island", isOn: $coordinator.preferences.isEnabled)
            Toggle("Open at login", isOn: $coordinator.preferences.launchAtLogin)
            Toggle("Hide in fullscreen apps", isOn: $coordinator.preferences.hideInFullscreen)
        }

        Section("Opening the Island") {
            toggle(
                "Open when pointing at the notch",
                "When off, click the notch or use the shortcut.",
                $coordinator.preferences.hoverToExpand
            )

            if coordinator.preferences.hoverToExpand {
                LabeledContent("Delay before opening") {
                    HStack {
                        Slider(
                            value: Binding(
                                get: { Double(coordinator.preferences.hoverDwellMs) },
                                set: { coordinator.preferences.hoverDwellMs = Int($0) }
                            ),
                            in: 60...500
                        ) {
                            EmptyView()
                        } minimumValueLabel: {
                            Text("Short").font(.caption)
                        } maximumValueLabel: {
                            Text("Long").font(.caption)
                        }
                        .frame(width: 210)
                    }
                }
            }

            LabeledContent {
                HotKeyRecorder(
                    coordinator: coordinator,
                    combo: $coordinator.preferences.openHotKey,
                    taken: takenHotKeys(except: \.openHotKey),
                    defaultCombo: .optionSpace
                )
            } label: {
                if coordinator.isOpenHotKeyUnavailable {
                    titleAndDetail("Open or close from any app", "Another app uses this shortcut. Choose a different one.")
                } else {
                    Text("Open or close from any app")
                }
            }
            if coordinator.preferences.enableClipboardHistory {
                LabeledContent {
                    HotKeyRecorder(
                        coordinator: coordinator,
                        combo: $coordinator.preferences.clipboardHotKey,
                        taken: takenHotKeys(except: \.clipboardHotKey),
                        defaultCombo: .optionV
                    )
                } label: {
                    titleAndDetail(
                        "Paste from clipboard history",
                        coordinator.isClipboardHotKeyUnavailable
                            ? "Another app uses this shortcut. Choose a different one."
                            : "Then press ↑ ↓ and Return, or 1–9, to paste into the app you are using."
                    )
                }
            }
            if coordinator.preferences.enableCodes {
                LabeledContent {
                    HotKeyRecorder(
                        coordinator: coordinator,
                        combo: $coordinator.preferences.codesHotKey,
                        taken: takenHotKeys(except: \.codesHotKey),
                        defaultCombo: .optionA
                    )
                } label: {
                    titleAndDetail(
                        "Type a verification code",
                        coordinator.isCodesHotKeyUnavailable
                            ? "Another app uses this shortcut. Choose a different one."
                            : "Then choose an account; its code is typed into the app you are using."
                    )
                }
            }
            LabeledContent("Close") { keyCap("Esc") }
        }

        Section("Appearance") {
            Picker("Style", selection: $coordinator.preferences.appearanceMode) {
                ForEach(IslandAppearanceMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            Picker("Show on", selection: $coordinator.preferences.displayMode) {
                ForEach(DisplaySelectionMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
        }
    }

    private func takenHotKeys(except own: KeyPath<PreferencesSnapshot, HotKeyCombo>) -> [HotKeyCombo] {
        let all: [KeyPath<PreferencesSnapshot, HotKeyCombo>] = [\.openHotKey, \.languageHotKey, \.clipboardHotKey, \.codesHotKey]
        return all.filter { $0 != own }.map { coordinator.preferences[keyPath: $0] }
    }

    // MARK: - Island Tabs

    @ViewBuilder
    private var tabsPage: some View {
        let prefs = coordinator.preferences
        Section {
            Picker("When the island opens, show", selection: $coordinator.preferences.defaultTab) {
                Text("Last used tab").tag(IslandTab?.none)
                ForEach(prefs.enabledTabs) { tab in
                    Text(tab.title).tag(IslandTab?.some(tab))
                }
            }
        }

        Section {
            ForEach(prefs.orderedTabs) { tab in
                tabRow(tab)
                if tab == .media, prefs.enableMediaModule {
                    Toggle("Synced lyrics", isOn: $coordinator.preferences.enableLiveLyrics)
                        .padding(.leading, 34)
                }
                if tab == .timer, prefs.enableTimerModule {
                    Toggle("Quiet Focus during a 25-minute focus timer", isOn: $coordinator.preferences.linkFocusWithTimer)
                        .padding(.leading, 34)
                }
                if tab == .clipboard, prefs.enableClipboardHistory {
                    toggle(
                        "Keep history after quitting",
                        "Saved only on this Mac. Turning this off deletes the saved copy.",
                        $coordinator.preferences.saveClipboardHistory
                    )
                    .padding(.leading, 34)
                }
            }
        } header: {
            Text("Tabs")
        } footer: {
            footnote("Use the arrows to change the order. Turn off tabs you don't use to make the others easier to reach.")
        }
    }

    private func tabRow(_ tab: IslandTab) -> some View {
        let isOn = enabledBinding(tab)
        let tabs = coordinator.preferences.orderedTabs
        return HStack(spacing: 10) {
            Image(systemName: tab.symbolName)
                .font(.system(size: 14))
                .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
                .frame(width: 24)
            titleAndDetail(tab.title, tabDetail(tab))
            Spacer()
            HStack(spacing: 2) {
                moveButton(tab, "chevron.up", "Move \(tab.title) up", by: -1, isDisabled: tab == tabs.first)
                moveButton(tab, "chevron.down", "Move \(tab.title) down", by: 1, isDisabled: tab == tabs.last)
            }
            Toggle(tab.title, isOn: isOn)
                .labelsHidden()
        }
    }

    private func moveButton(
        _ tab: IslandTab,
        _ symbol: String,
        _ label: String,
        by offset: Int,
        isDisabled: Bool
    ) -> some View {
        Button {
            coordinator.preferences.moveTab(tab, by: offset)
        } label: {
            Image(systemName: symbol)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(isDisabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private func enabledBinding(_ tab: IslandTab) -> Binding<Bool> {
        switch tab {
        case .media: return $coordinator.preferences.enableMediaModule
        case .timer: return $coordinator.preferences.enableTimerModule
        case .shelf: return $coordinator.preferences.enableFileShelf
        case .clipboard: return $coordinator.preferences.enableClipboardHistory
        case .codes: return $coordinator.preferences.enableCodes
        case .notes: return $coordinator.preferences.enableQuickNotes
        case .calendar: return $coordinator.preferences.enableCalendarModule
        case .mirror: return $coordinator.preferences.enableCameraMirror
        case .system: return $coordinator.preferences.enableSystemMonitorTab
        }
    }

    private func tabDetail(_ tab: IslandTab) -> String {
        switch tab {
        case .media: return "Control Music, Spotify and YouTube"
        case .timer: return "Countdown, Pomodoro and stopwatch"
        case .shelf: return "Hold files while you switch apps, or AirDrop them"
        case .clipboard: return "Find and reuse things you copied"
        case .codes: return "Two-step verification codes, locked with Touch ID"
        case .notes: return "A scratchpad that saves itself"
        case .calendar: return "Meetings, lunar date and countdowns"
        case .mirror: return "Check your camera, take photos and videos"
        case .system: return "CPU, memory, temperature and Keep Awake"
        }
    }

    // MARK: - Alerts

    @ViewBuilder
    private var alertsPage: some View {
        Section("Pop-up Alerts") {
            toggle(
                "Volume, brightness, battery and Bluetooth",
                "Also required for the other pop-ups on this page.",
                $coordinator.preferences.enableSystemHUD
            )
            toggle(
                "Hide the macOS volume display",
                "The volume keys show the notch instead. Needs Accessibility permission.",
                $coordinator.preferences.replaceSystemVolumeHUD
            )
            .disabled(!coordinator.preferences.enableSystemHUD)
            Toggle("Caps Lock and input language", isOn: $coordinator.preferences.enableKeyboardHUD)
            toggle("Overheating", "Warns when the Mac reaches 85°C.", $coordinator.preferences.enableOverheatAlert)
        }

        Section("Collect Files Automatically") {
            toggle("New screenshots", "Adds each screenshot to the Shelf.", $coordinator.preferences.enableScreenshotTray)
            toggle(
                "Finished downloads",
                "Shows download progress, then adds the file to the Shelf.",
                $coordinator.preferences.enableDownloadsWatcher
            )
        }

        Section("Always Show on the Notch") {
            Toggle("Orange dot when the microphone is in use", isOn: $coordinator.preferences.enableMicIndicator)
            Toggle("Network speed", isOn: $coordinator.preferences.pinNetworkOnNotch)
            Toggle("Temperature and fan speed", isOn: $coordinator.preferences.pinThermalOnNotch)
        }
    }

    // MARK: - Vietnamese Typing

    @ViewBuilder
    private var typingPage: some View {
        Section {
            toggle(
                "Type Vietnamese with Telex",
                "Built in, so no separate keyboard app is needed.",
                $coordinator.preferences.enableBuiltInTelex
            )

            if coordinator.preferences.enableBuiltInTelex {
                if MediaKeyDispatcher.hasAccessibilityAccess {
                    LabeledContent {
                        Picker("Language", selection: Binding(
                            get: { coordinator.isVietnameseInput },
                            set: { if $0 != coordinator.isVietnameseInput { coordinator.toggleVietnameseTelex() } }
                        )) {
                            Text("Tiếng Việt").tag(true)
                            Text("English").tag(false)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    } label: {
                        Text("Now typing")
                    }
                } else {
                    accessibilityRow(detail: "Telex cannot type until you allow this.")
                }
                LabeledContent("Switch language from any app") {
                    HotKeyRecorder(
                        coordinator: coordinator,
                        combo: $coordinator.preferences.languageHotKey,
                        taken: takenHotKeys(except: \.languageHotKey),
                        defaultCombo: .controlSpace
                    )
                }
            }
        }

        if coordinator.preferences.enableBuiltInTelex {
            TextShortcutsSection(coordinator: coordinator)

            Section("Typing Options") {
                toggle(
                    "Hide the macOS keyboard menu",
                    "Keeps Apple’s Vietnamese keyboard out of the way while Telex is on.",
                    $coordinator.preferences.hideSystemInputMenu
                )
                toggle(
                    "Keep English words as typed",
                    "Leaves words such as “word” or “browser” without accents.",
                    $coordinator.preferences.telexAutoRestoreEnglish
                )
                toggle(
                    "Use English in Terminal and code editors",
                    "Switches back when you return to other apps.",
                    $coordinator.preferences.telexSmartPerApp
                )
                toggle("New-style accents", "hoà, tuý instead of hòa, túy.", $coordinator.preferences.telexModernTone)
                toggle(
                    "Fix typing in browser address bars and Spotlight",
                    "Turn off only if letters appear twice or go missing.",
                    $coordinator.preferences.telexFixBrowserAutocomplete
                )
            }
        }
    }

    // MARK: - Fans

    @ViewBuilder
    private var fansPage: some View {
        if !coordinator.hasControllableFans && !coordinator.isFanHelperInstalled {
            Section {
                titleAndDetail(
                    "This Mac has no fans",
                    "It is cooled silently, like every MacBook Air, so there is nothing to adjust."
                )
            }
        } else {
            if coordinator.isFanHelperInstalled && coordinator.hasControllableFans {
                fanModeSection
            }
            fanHelperSection
        }
    }

    private var fanModeSection: some View {
        let firstFan = coordinator.systemMetrics.thermal.fans.first
        let minRPM = Double(firstFan?.minRPM ?? 1200)
        let maxRPM = max(minRPM + 1000, Double(firstFan?.maxRPM ?? 6000))
        let mode = coordinator.fanControlMode
        let isConstant: Bool = if case .constantRPM = mode { true } else { false }
        let isCurve: Bool = if case .sensorCurve = mode { true } else { false }

        return Section {
            fanModeRow("Automatic", "macOS decides. Best for everyday use.", isActive: mode == .auto) {
                coordinator.fanControlService.setMode(.auto)
            }
            fanModeRow("Cooler", "Speeds up from 50°C and reaches full speed at 80°C.", isActive: isCurve) {
                coordinator.fanControlService.setMode(.sensorCurve(minTempC: 50, maxTempC: 80))
            }
            fanModeRow("Full speed", "Maximum cooling, and the loudest.", isActive: mode == .fullBlast) {
                coordinator.fanControlService.setMode(.fullBlast)
            }
            fanModeRow("Fixed speed", "Stays at the speed you choose.", isActive: isConstant) {
                coordinator.fanControlService.setMode(.constantRPM(Int(customFanRPM)))
            }
            HStack {
                Slider(value: $customFanRPM, in: minRPM...maxRPM) { isEditing in
                    // Follow the slider once released, but only if a fixed speed is already in use
                    if !isEditing && isConstant {
                        coordinator.fanControlService.setMode(.constantRPM(Int(customFanRPM)))
                    }
                }
                Text("\(Int(customFanRPM)) RPM")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 76, alignment: .trailing)
            }
            .padding(.leading, 28)
        } header: {
            Text("Fan Speed")
        } footer: {
            footnote("Returns to Automatic when you quit Notch Space. Cooler and Fixed speed also do so at 95°C.")
        }
        .disabled(coordinator.isFanControlBusy)
        .onAppear {
            if case .constantRPM(let rpm) = mode { customFanRPM = Double(rpm) }
            customFanRPM = min(max(customFanRPM, minRPM), maxRPM)
        }
    }

    private func fanModeRow(
        _ title: String,
        _ detail: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isActive ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                titleAndDetail(title, detail)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var fanHelperSection: some View {
        Section {
            HStack {
                titleAndDetail(
                    coordinator.isFanHelperInstalled ? "Fan helper is installed" : "Fan helper is not installed",
                    coordinator.fanControlStatusMessage ?? (coordinator.isFanHelperInstalled
                        ? "Lets Notch Space change fan speed."
                        : "Needed to change fan speed. macOS asks for your password once.")
                )
                .foregroundStyle(coordinator.fanThermalFailsafeActive ? Color.red : Color.primary)
                Spacer()
                if coordinator.isFanControlBusy {
                    ProgressView().controlSize(.small)
                }
                Group {
                    if coordinator.isFanHelperInstalled {
                        if coordinator.hasControllableFans {
                            Button("Update") { coordinator.fanControlService.installHelper() }
                        }
                        Button("Remove") { coordinator.fanControlService.uninstallHelper() }
                    } else {
                        Button("Install…") { coordinator.fanControlService.installHelper() }
                    }
                }
                .disabled(coordinator.isFanControlBusy)
            }
        }
    }

    // MARK: - Permissions

    @ViewBuilder
    private var permissionsPage: some View {
        Section {
            accessibilityRow(detail: "For Vietnamese typing and media keys in browsers.")

            permissionRow(
                "Calendar",
                "To show upcoming meetings.",
                isGranted: coordinator.calendarAccessState == .authorized
            ) {
                if coordinator.calendarAccessState == .notDetermined {
                    coordinator.calendarService.requestAccess()
                } else {
                    openPrivacy("Privacy_Calendars")
                }
            }

            permissionRow(
                "Camera",
                "macOS asks the first time you open the Mirror tab.",
                isGranted: AVCaptureDevice.authorizationStatus(for: .video) == .authorized
            ) {
                openPrivacy("Privacy_Camera")
            }

            // macOS offers no way to read this one without triggering a prompt
            permissionRow("Automation", "To control Music, Spotify and browsers.", isGranted: nil) {
                openPrivacy("Privacy_Automation")
            }
        } footer: {
            footnote("You only need to allow the features you use. This page updates by itself.")
        }
    }

    private func accessibilityRow(detail: String) -> some View {
        permissionRow("Accessibility", detail, isGranted: MediaKeyDispatcher.hasAccessibilityAccess) {
            _ = MediaKeyDispatcher.requestAccessibilityAccess()
            openPrivacy("Privacy_Accessibility")
        }
    }

    private func permissionRow(
        _ title: String,
        _ detail: String,
        isGranted: Bool?,
        action: @escaping () -> Void
    ) -> some View {
        HStack {
            titleAndDetail(title, detail)
            Spacer()
            if isGranted == true {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button(isGranted == nil ? "Open Settings…" : "Allow…", action: action)
            }
        }
    }

    // MARK: - Automation

    @ViewBuilder
    private var automationPage: some View {
        Section {
            snippetRow(
                "Show a banner",
                #"open "notchspace://notify?title=Build%20Passed&subtitle=All%20tests%20green&icon=checkmark.circle.fill&color=34C759""#
            )
            snippetRow(
                "Show progress",
                #"open "notchspace://activity?id=build&title=Deploying&progress=0.75&icon=hammer.fill&ttl=30""#
            )
            snippetRow("Hide progress", #"open "notchspace://dismiss?id=build""#)
            snippetRow("Start a timer", #"open "notchspace://timer?minutes=25&label=Deep%20Work""#)
        } header: {
            Text("Terminal Commands")
        } footer: {
            footnote("For developers: control the island from scripts, CI or other apps.")
        }
    }

    private func snippetRow(_ label: String, _ command: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Button(copiedSnippet == label ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    copiedSnippet = label
                }
                .controlSize(.small)
            }
            Text(command)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(2)
        }
    }

    // MARK: - Shared Rows

    private func toggle(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { titleAndDetail(title, detail) }
    }

    private func titleAndDetail(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func keyCap(_ keys: String) -> some View {
        Text(keys)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
    }

    private func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
