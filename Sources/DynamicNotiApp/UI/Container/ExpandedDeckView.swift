import DynamicNotiCore
import SwiftUI

/// Expanded interactive Dynamic Island dashboard with sleek tab bar, status indicators,
/// and module content area.
public struct ExpandedDeckView: View {
    @Bindable var coordinator: IslandCoordinator
    public let activeTab: IslandTab

    public init(coordinator: IslandCoordinator, activeTab: IslandTab) {
        self.coordinator = coordinator
        self.activeTab = activeTab
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.top, coordinator.geometry.usesNotchAttachment ? 10 : 8)
                .padding(.horizontal, 16)

            Divider()
                .background(Color.white.opacity(0.08))
                .padding(.top, 8)
                .padding(.horizontal, 14)

            // Active widget deck
            Group {
                switch activeTab {
                case .media:
                    NowPlayingWidget(coordinator: coordinator)
                case .timer:
                    TimerWidget(coordinator: coordinator)
                case .shelf:
                    FileShelfWidget(coordinator: coordinator)
                case .calendar:
                    CalendarWidget(coordinator: coordinator)
                case .mirror:
                    CameraMirrorWidget(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            // Module switcher pills
            HStack(spacing: 4) {
                ForEach(coordinator.preferences.enabledTabs) { tab in
                    Button {
                        coordinator.selectTab(tab)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.symbolName)
                                .font(.system(size: 10.5, weight: .semibold))
                            if tab == activeTab {
                                Text(tab.title)
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .foregroundStyle(tab == activeTab ? Color.white : Color.white.opacity(0.55))
                        .padding(.horizontal, tab == activeTab ? 9 : 7)
                        .padding(.vertical, 4.5)
                        .background(
                            tab == activeTab
                                ? Color.white.opacity(0.16)
                                : Color.clear,
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            // Quick status chips: Mic active / Battery / Settings / Close
            HStack(spacing: 8) {
                if coordinator.isMicrophoneActive {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                        Text("Mic")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.orange)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.16), in: Capsule())
                }

                if coordinator.batteryService.hasBattery {
                    HStack(spacing: 3) {
                        if coordinator.isCharging {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Color.green)
                        }
                        Text("\(coordinator.batteryPercentage)%")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.65))
                    }
                }

                Button {
                    coordinator.onOpenSettingsRequested?()
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Settings")

                Button {
                    coordinator.collapse()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Collapse (Esc)")
            }
        }
    }
}

/// Shown when user drags files toward the top notch edge.
public struct DragDropOverlayView: View {
    var coordinator: IslandCoordinator

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        HStack(spacing: 14) {
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.blue)
                Text("Drop to Shelf")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                Text("Hold files while switching apps")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .foregroundStyle(Color.blue.opacity(0.65))
                    .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            )

            VStack(spacing: 6) {
                Image(systemName: "airplayaudio")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.cyan)
                Text("Shelf + AirDrop")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                Text("1-click AirDrop after drop")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .frame(width: 150)
            .frame(maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }
}
