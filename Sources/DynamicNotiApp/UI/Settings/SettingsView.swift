import AppKit
import DynamicNotiCore
import SwiftUI

/// Native macOS Settings window for DynamicNoti.
public struct SettingsView: View {
    @Bindable var coordinator: IslandCoordinator
    public var onClose: (() -> Void)?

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
                Text("DynamicNoti 1.0")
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
                Toggle("Launch DynamicNoti at Login", isOn: $coordinator.preferences.launchAtLogin)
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
            }
        }
        .formStyle(.grouped)
    }

    private var modulesTab: some View {
        Form {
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
                Toggle("Auto Quiet Focus during Pomodoro Timer", isOn: $coordinator.preferences.linkFocusWithTimer)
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
                    command: #"open "dynamicnoti://notify?title=Build%20Passed&subtitle=All%20tests%20green&icon=checkmark.circle.fill&color=34C759""#
                )

                apiSnippetRow(
                    label: "Progress Live Activity",
                    command: #"open "dynamicnoti://activity?id=build&title=Deploying&progress=0.75&icon=hammer.fill&ttl=30""#
                )

                apiSnippetRow(
                    label: "Start Focus Timer",
                    command: #"open "dynamicnoti://timer?minutes=25&label=Deep%20Work""#
                )

                apiSnippetRow(
                    label: "Dismiss Activity",
                    command: #"open "dynamicnoti://dismiss?id=build""#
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
