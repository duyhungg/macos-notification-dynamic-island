import AppKit
import DynamicNotiCore
import SwiftUI

/// Native macOS Settings window for DynamicNoti.
public struct SettingsView: View {
    @Bindable var coordinator: IslandCoordinator
    public var onClose: (() -> Void)?
    @State private var customFanRPM: Double = 3200

    public init(coordinator: IslandCoordinator, onClose: (() -> Void)? = nil) {
        self.coordinator = coordinator
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            TabView {
                generalTab
                    .tabItem {
                        Label("General", systemImage: "gearshape")
                    }

                modulesTab
                    .tabItem {
                        Label("Modules", systemImage: "square.grid.2x2")
                    }

                developerTab
                    .tabItem {
                        Label("Developer API", systemImage: "terminal")
                    }
            }

            Divider()

            HStack {
                Text("Notch Space 1.0")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") {
                    onClose?()
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.regular)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 520, height: 450)
    }

    private var generalTab: some View {
        Form {
            Section("Island Behavior") {
                Toggle("Enable Dynamic Island", isOn: $coordinator.preferences.isEnabled)
                Toggle("Launch Notch Space at Login", isOn: $coordinator.preferences.launchAtLogin)
                Toggle("Hide Automatically in Fullscreen Apps", isOn: $coordinator.preferences.hideInFullscreen)
            }

            Section("Appearance & Display") {
                Picker("Island Style", selection: $coordinator.preferences.appearanceMode) {
                    ForEach(IslandAppearanceMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                Picker("Display Placement", selection: $coordinator.preferences.displayMode) {
                    ForEach(DisplaySelectionMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }

            Section("Interaction") {
                Toggle("Expand on Hover", isOn: $coordinator.preferences.hoverToExpand)

                if coordinator.preferences.hoverToExpand {
                    HStack {
                        Text("Hover Delay")
                        Spacer()
                        Slider(
                            value: Binding(
                                get: { Double(coordinator.preferences.hoverDwellMs) },
                                set: { coordinator.preferences.hoverDwellMs = Int($0) }
                            ),
                            in: 60...500,
                            step: 20
                        )
                        .frame(width: 170)
                        Text("\(coordinator.preferences.hoverDwellMs) ms")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .trailing)
                    }
                }

                HStack {
                    Text("Global Toggle Shortcut")
                    Spacer()
                    Text("⌥ Space")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                }

                HStack {
                    Text("Vietnamese Telex Switch (VN ↔ EN)")
                    Spacer()
                    Text("⌃ Space")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .formStyle(.grouped)
    }

    private var modulesTab: some View {
        Form {
            Section("Vietnamese Telex Input (Bộ gõ Tiếng Việt)") {
                Toggle("Enable Built-in Vietnamese Telex (⌃Space)", isOn: $coordinator.preferences.enableBuiltInTelex)

                if coordinator.preferences.enableBuiltInTelex {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                MediaKeyDispatcher.hasAccessibilityAccess
                                    ? "Status: Active (\(coordinator.isVietnameseInput ? "VN · Telex" : "EN · English"))"
                                    : "Accessibility Permission Required"
                            )
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MediaKeyDispatcher.hasAccessibilityAccess ? Color.green : Color.orange)

                            Text("Press ⌃Space anytime to switch VN ↔ EN without underlined text bugs.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if MediaKeyDispatcher.hasAccessibilityAccess {
                            Button(coordinator.isVietnameseInput ? "Switch to EN" : "Switch to VN") {
                                coordinator.toggleVietnameseTelex()
                            }
                        } else {
                            Button("Grant Access") {
                                _ = MediaKeyDispatcher.requestAccessibilityAccess()
                                openPrivacy("Privacy_Accessibility")
                            }
                        }
                    }

                    Toggle("Smart Per-App Language (Terminal/Xcode → EN)", isOn: $coordinator.preferences.telexSmartPerApp)
                    Toggle("Auto-Restore English Words (word, browser, push…)", isOn: $coordinator.preferences.telexAutoRestoreEnglish)
                    Toggle("Modern Tone Placement (hoà, tuý)", isOn: $coordinator.preferences.telexModernTone)
                    Toggle("Fix Browser & Spotlight Autocomplete", isOn: $coordinator.preferences.telexFixBrowserAutocomplete)
                }
            }

            Section("System Live Events & HUDs") {
                Toggle("Volume, Brightness, Battery & Bluetooth HUDs", isOn: $coordinator.preferences.enableSystemHUD)
                Toggle("Caps Lock & Input Source (VN ↔ EN) HUD", isOn: $coordinator.preferences.enableKeyboardHUD)
                Toggle("Auto-Capture Screenshots into File Shelf", isOn: $coordinator.preferences.enableScreenshotTray)
                Toggle("Watch ~/Downloads Progress & Auto-Shelf", isOn: $coordinator.preferences.enableDownloadsWatcher)
                Toggle("Active Microphone Orange Indicator", isOn: $coordinator.preferences.enableMicIndicator)
            }

            Section("Expanded Island Modules") {
                Toggle("Now Playing Media Player (Music / Spotify / YouTube)", isOn: $coordinator.preferences.enableMediaModule)
                Toggle("Live Synced Lyrics in Media Player", isOn: $coordinator.preferences.enableLiveLyrics)
                Toggle("Live Timer, Pomodoro & Stopwatch", isOn: $coordinator.preferences.enableTimerModule)
                Toggle("File Drop Shelf & AirDrop Tray", isOn: $coordinator.preferences.enableFileShelf)
                Toggle("Clipboard History Manager", isOn: $coordinator.preferences.enableClipboardHistory)
                Toggle("Quick Notes Scratchpad", isOn: $coordinator.preferences.enableQuickNotes)
                Toggle("Upcoming Calendar Meetings & Lunar Date", isOn: $coordinator.preferences.enableCalendarModule)
                Toggle("Quick Camera Mirror (Photo & Video)", isOn: $coordinator.preferences.enableCameraMirror)
                Toggle("System Monitor, Keep Awake & Bluetooth Devices", isOn: $coordinator.preferences.enableSystemMonitorTab)
                Toggle("Pin Live Network Speed on Notch", isOn: $coordinator.preferences.pinNetworkOnNotch)
                Toggle("Pin Live CPU Temperature & Fan RPM on Notch", isOn: $coordinator.preferences.pinThermalOnNotch)
                Toggle("Overheat Warning Banner (≥ 85°C)", isOn: $coordinator.preferences.enableOverheatAlert)
                Toggle("Auto Quiet Focus during Pomodoro Timer", isOn: $coordinator.preferences.linkFocusWithTimer)
            }

            Section("Fan Control (AppleSMC Privileged Helper)") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(coordinator.isFanHelperInstalled ? "Privileged Helper Active" : "Helper Not Installed (Read-Only)")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(
                            coordinator.fanControlStatusMessage
                                ?? (coordinator.isFanHelperInstalled
                                    ? "Mode: \(coordinator.fanControlMode.displayTitle) • Auto-resets on exit, 15s watchdog, or ≥ 95°C"
                                    : "Requires 1-time Administrator password to install root AppleSMC daemon.")
                        )
                        .font(.caption2)
                        .foregroundStyle(coordinator.fanThermalFailsafeActive ? .red : .secondary)
                    }
                    Spacer()
                    if coordinator.isFanHelperInstalled {
                        HStack(spacing: 6) {
                            Button("Update") {
                                coordinator.fanControlService.installHelper()
                            }
                            .disabled(coordinator.isFanControlBusy)
                            Button("Uninstall") {
                                coordinator.fanControlService.uninstallHelper()
                            }
                            .disabled(coordinator.isFanControlBusy)
                        }
                    } else {
                        Button("Install Helper") {
                            coordinator.fanControlService.installHelper()
                        }
                        .disabled(coordinator.isFanControlBusy)
                    }
                }

                if coordinator.isFanHelperInstalled {
                    let firstFan = coordinator.systemMetrics.thermal.fans.first
                    let minRPM = Double(firstFan?.minRPM ?? 1200)
                    let maxRPM = Double(max((firstFan?.minRPM ?? 1200) + 1000, firstFan?.maxRPM ?? 6000))

                    HStack(spacing: 8) {
                        Button("Auto") {
                            coordinator.fanControlService.setMode(.auto)
                        }
                        Button("Full Blast") {
                            coordinator.fanControlService.setMode(.fullBlast)
                        }
                        Button("Curve 50°–80°C") {
                            coordinator.fanControlService.setMode(.sensorCurve(minTempC: 50, maxTempC: 80))
                        }
                        Spacer()
                    }
                    .disabled(coordinator.isFanControlBusy)

                    HStack {
                        Text("Constant RPM")
                        Slider(
                            value: $customFanRPM,
                            in: minRPM...maxRPM,
                            step: 100
                        )
                        Text("\(Int(customFanRPM))")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                        Button("Apply") {
                            coordinator.fanControlService.setMode(.constantRPM(Int(customFanRPM)))
                        }
                        .disabled(coordinator.isFanControlBusy)
                    }
                }
            }

            Section("Preview") {
                HStack {
                    Button("Send Test HUD Banner") {
                        coordinator.triggerTestHUD()
                    }
                    Spacer()
                    Button("Expand Island Now") {
                        coordinator.dispatch(.clicked)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var developerTab: some View {
        Form {
            Section("URL Scheme & CLI Live Activities") {
                Text("Trigger custom Dynamic Island banners and progress indicators from any shell script, CI pipeline, or AI agent:")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                apiSnippetRow(
                    label: "Toast Banner",
                    command: #"open "notchspace://notify?title=Build%20Passed&subtitle=All%20tests%20green&icon=checkmark.circle.fill&color=34C759""#
                )

                apiSnippetRow(
                    label: "Progress Live Activity",
                    command: #"open "notchspace://activity?id=build&title=Deploying&progress=0.75&icon=hammer.fill&ttl=30""#
                )

                apiSnippetRow(
                    label: "Start Focus Timer",
                    command: #"open "notchspace://timer?minutes=25&label=Deep%20Work""#
                )

                apiSnippetRow(
                    label: "Dismiss Activity",
                    command: #"open "notchspace://dismiss?id=build""#
                )
            }

            Section("System Permissions") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accessibility (YouTube / Browser Media Keys)")
                        Text(MediaKeyDispatcher.hasAccessibilityAccess ? "Granted — Pause / Next / Prev ready" : "Needed unless Browser JS from Apple Events is enabled")
                            .font(.caption2)
                            .foregroundStyle(MediaKeyDispatcher.hasAccessibilityAccess ? .green : .secondary)
                    }
                    Spacer()
                    Button("Open Settings") {
                        openPrivacy("Privacy_Accessibility")
                    }
                }
                HStack {
                    Text("Calendar Events")
                    Spacer()
                    Button("Open Settings") {
                        openPrivacy("Privacy_Calendars")
                    }
                }
                HStack {
                    Text("Camera (Mirror Tab)")
                    Spacer()
                    Button("Open Settings") {
                        openPrivacy("Privacy_Camera")
                    }
                }
                HStack {
                    Text("Automation (Music / Spotify / Browsers)")
                    Spacer()
                    Button("Open Settings") {
                        openPrivacy("Privacy_Automation")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func apiSnippetRow(label: String, command: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
                .controlSize(.small)
            }
            Text(command)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }

    private func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
