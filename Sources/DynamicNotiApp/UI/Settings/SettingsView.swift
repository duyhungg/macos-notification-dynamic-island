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

            LabeledContent("Open or close from any app") { keyCap("⌥ Space") }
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

    // MARK: - Island Tabs

    @ViewBuilder
    private var tabsPage: some View {
        Section {
            tabToggle(.media, "Control Music, Spotify and YouTube", $coordinator.preferences.enableMediaModule)
            if coordinator.preferences.enableMediaModule {
                Toggle("Synced lyrics", isOn: $coordinator.preferences.enableLiveLyrics)
                    .padding(.leading, 34)
            }
            tabToggle(.timer, "Countdown, Pomodoro and stopwatch", $coordinator.preferences.enableTimerModule)
            if coordinator.preferences.enableTimerModule {
                Toggle("Silence alerts during a 25-minute focus timer", isOn: $coordinator.preferences.linkFocusWithTimer)
                    .padding(.leading, 34)
            }
            tabToggle(.shelf, "Hold files while you switch apps, or AirDrop them", $coordinator.preferences.enableFileShelf)
            tabToggle(.clipboard, "Find and reuse things you copied", $coordinator.preferences.enableClipboardHistory)
            tabToggle(.notes, "A scratchpad that saves itself", $coordinator.preferences.enableQuickNotes)
            tabToggle(.calendar, "Meetings, lunar date and countdowns", $coordinator.preferences.enableCalendarModule)
            tabToggle(.mirror, "Check your camera, take photos and videos", $coordinator.preferences.enableCameraMirror)
            tabToggle(.system, "CPU, memory, temperature and Keep Awake", $coordinator.preferences.enableSystemMonitorTab)
        } footer: {
            footnote("Turn off tabs you don't use to make the others easier to reach.")
        }
    }

    private func tabToggle(_ tab: IslandTab, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 14))
                    .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
                    .frame(width: 24)
                titleAndDetail(tab.title, detail)
            }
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
                LabeledContent("Switch language from any app") { keyCap("⌃ Space") }
            }
        }

        if coordinator.preferences.enableBuiltInTelex {
            Section("Typing Options") {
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
