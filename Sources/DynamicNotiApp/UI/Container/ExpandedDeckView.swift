import DynamicNotiCore
import SwiftUI

/// Expanded interactive Dynamic Island dashboard engineered to stay 100% clear of
/// the physical camera notch across every MacBook model and Retina display scaling.
public struct ExpandedDeckView: View {
    @Bindable var coordinator: IslandCoordinator
    public let activeTab: IslandTab

    public init(coordinator: IslandCoordinator, activeTab: IslandTab) {
        self.coordinator = coordinator
        self.activeTab = activeTab
    }

    public var body: some View {
        VStack(spacing: 0) {
            if coordinator.geometry.usesNotchAttachment {
                // Row 1: Notch-flanking status & window controls strictly outside hardware camera cutout
                notchFlankBar
                    .frame(height: coordinator.geometry.topSafeInset)
                    .padding(.horizontal, 14)

                // Row 2: Full-width unobstructed module switcher placed 100% below the physical notch
                moduleTabBar
                    .padding(.top, 4)
                    .padding(.horizontal, 16)
            } else {
                // Compact single header row on non-notch / external displays
                floatingHeaderBar
                    .padding(.top, 10)
                    .padding(.horizontal, 16)
            }

            Divider()
                .background(Color.white.opacity(0.08))
                .padding(.top, 8)
                .padding(.horizontal, 14)

            // Active widget deck (100% below the hardware notch)
            Group {
                switch activeTab {
                case .media:
                    NowPlayingWidget(coordinator: coordinator)
                case .timer:
                    TimerWidget(coordinator: coordinator)
                case .shelf:
                    FileShelfWidget(coordinator: coordinator)
                case .clipboard:
                    ClipboardWidget(coordinator: coordinator)
                case .codes:
                    CodesWidget(coordinator: coordinator)
                case .notes:
                    QuickNotesWidget(coordinator: coordinator)
                case .calendar:
                    CalendarWidget(coordinator: coordinator)
                case .mirror:
                    CameraMirrorWidget(coordinator: coordinator)
                case .system:
                    SystemMonitorWidget(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    /// Flanking bar sharing the horizontal band of the physical MacBook notch:
    /// Left wing = status indicators; Center = empty dead-zone (`notchDeadZoneWidth`); Right wing = Settings & Close.
    private var notchFlankBar: some View {
        HStack(spacing: 0) {
            // Left flank (strictly to the left of the physical notch)
            HStack(spacing: 7) {
                if coordinator.isMicrophoneActive {
                    micChip
                }

                if coordinator.isKeepAwakeActive {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.yellow)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(Color.yellow.opacity(0.18), in: Capsule())
                        .help("Keep Awake is ON")
                }

                if coordinator.isQuietFocusActive {
                    Image(systemName: "moon.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.indigo)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(Color.indigo.opacity(0.22), in: Capsule())
                        .help("Quiet Focus is ON")
                }

                if coordinator.isCapsLockOn {
                    Text("⇪")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.yellow, in: Capsule())
                        .help("Caps Lock is ON")
                }

                if coordinator.batteryService.hasBattery {
                    batteryChip
                } else {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.green.opacity(0.85))
                            .frame(width: 6, height: 6)
                        Text("Notch Space")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Hardware notch dead-zone barrier (zero pixels rendered behind the physical bezel)
            Spacer()
                .frame(width: coordinator.geometry.notchDeadZoneWidth)

            // Right flank (strictly to the right of the physical notch)
            HStack(spacing: 6) {
                if coordinator.preferences.enableBuiltInTelex {
                    telexModeButton
                }
                lockButton
                settingsButton
                collapseButton
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// Full-width unobstructed tab switcher positioned below the physical notch.
    private var moduleTabBar: some View {
        HStack(spacing: 3) {
            ForEach(coordinator.preferences.enabledTabs) { tab in
                Button {
                    coordinator.selectTab(tab)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 13, weight: .semibold))
                            .frame(height: 15)
                        Text(tab.title)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(tab == activeTab ? Color.white : Color.white.opacity(0.62))
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(
                        tab == activeTab ? Color.white.opacity(0.18) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(IslandButtonStyle(cornerRadius: 10))
                .accessibilityAddTraits(tab == activeTab ? .isSelected : [])
            }
        }
    }

    /// Single-row header used on non-notch MacBooks and external displays.
    /// Drops the selected tab's title when the row is too narrow, instead of squeezing it to nothing.
    private var floatingHeaderBar: some View {
        ViewThatFits(in: .horizontal) {
            floatingHeaderBar(showsTitle: true)
            floatingHeaderBar(showsTitle: false)
        }
    }

    private func floatingHeaderBar(showsTitle: Bool) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(coordinator.preferences.enabledTabs) { tab in
                    Button {
                        coordinator.selectTab(tab)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.symbolName)
                                .font(.system(size: 10.5, weight: .semibold))
                            if tab == activeTab && showsTitle {
                                Text(tab.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                    .fixedSize()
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
                    .buttonStyle(IslandButtonStyle())
                    .help(tab.title)
                    .accessibilityLabel(tab.title)
                }
            }

            Spacer()

            HStack(spacing: 7) {
                if coordinator.isMicrophoneActive {
                    micChip
                }
                if coordinator.batteryService.hasBattery {
                    batteryChip
                }
                if coordinator.preferences.enableBuiltInTelex {
                    telexModeButton
                }
                lockButton
                settingsButton
                collapseButton
            }
        }
    }

    private var micChip: some View {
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

    private var batteryChip: some View {
        HStack(spacing: 3) {
            Image(systemName: coordinator.isCharging ? "bolt.fill" : "battery.100")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(coordinator.isCharging ? Color.green : Color.white.opacity(0.65))
            Text("\(coordinator.batteryPercentage)%")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.72))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.08), in: Capsule())
    }

    private var telexModeButton: some View {
        let isVN = coordinator.isVietnameseInput
        return Button {
            coordinator.toggleVietnameseTelex()
        } label: {
            Text(isVN ? "VN" : "EN")
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(isVN ? Color.black : Color.white.opacity(0.75))
                .padding(.horizontal, 6.5)
                .frame(height: 20)
                .background(isVN ? Color.green : Color.white.opacity(0.10), in: Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .help("Toggle Vietnamese Telex / English (\(coordinator.preferences.languageHotKey.displayName))")
    }

    private var lockButton: some View {
        let isLocked = coordinator.machineState.isLockedOpen
        return Button {
            coordinator.dispatch(.lockToggled)
        } label: {
            Image(systemName: isLocked ? "pin.fill" : "pin")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isLocked ? Color.black : Color.white.opacity(0.7))
                .frame(width: 24, height: 24)
                .background(isLocked ? Color.yellow : Color.white.opacity(0.10), in: Circle())
        }
        .buttonStyle(IslandButtonStyle())
        .help(isLocked ? "Unpin: close when you click elsewhere" : "Pin: keep open while you use other apps")
        .accessibilityLabel(isLocked ? "Unpin" : "Keep open")
    }

    private var settingsButton: some View {
        Button {
            coordinator.onOpenSettingsRequested?()
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.10), in: Circle())
        }
        .buttonStyle(IslandButtonStyle())
        .help("Settings")
        .accessibilityLabel("Settings")
    }

    private var collapseButton: some View {
        Button {
            coordinator.collapse()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.10), in: Circle())
        }
        .buttonStyle(IslandButtonStyle())
        .help("Close (Esc)")
        .accessibilityLabel("Close")
    }
}

/// Shown when user drags files toward the top notch edge; clears `topSafeInset` completely.
public struct DragDropOverlayView: View {
    var coordinator: IslandCoordinator

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let isAddingCodes = coordinator.codes.isAdding
        return VStack(spacing: 0) {
            if coordinator.geometry.topSafeInset > 0 {
                Color.clear.frame(height: coordinator.geometry.topSafeInset)
            }

            HStack(spacing: 14) {
                VStack(spacing: 6) {
                    Image(systemName: isAddingCodes ? "qrcode.viewfinder" : "tray.and.arrow.down.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.blue)
                    Text(isAddingCodes ? "Drop the QR Code" : "Drop to Shelf")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text(isAddingCodes ? "Read on this Mac, not kept" : "Hold files while switching apps")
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

                if !isAddingCodes {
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
                    .frame(width: 152)
                    .frame(maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    )
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
    }
}
