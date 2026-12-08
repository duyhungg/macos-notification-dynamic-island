import DynamicNotiCore
import SwiftUI

/// System Control & Telemetry Deck:
/// - 1-click Keep Awake (IOKit Caffeinate) with duration presets
/// - Quiet Focus Mode toggle
/// - Real-time CPU %, RAM GB, and Network ↑/↓ speeds
/// - Connected Bluetooth Battery breakdown (AirPods L/R/Case) + 1-click Audio Output switcher.
public struct SystemMonitorWidget: View {
    @Bindable var coordinator: IslandCoordinator

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(spacing: 8) {
            // Top Controls: Keep Awake, Quiet Focus, Pin Network
            HStack(spacing: 6) {
                keepAwakeControl

                Button {
                    coordinator.keepAwakeService.toggleQuietFocus()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: coordinator.isQuietFocusActive ? "moon.fill" : "moon")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(coordinator.isQuietFocusActive ? "Focus ON" : "Quiet Focus")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(coordinator.isQuietFocusActive ? Color.black : Color.white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(coordinator.isQuietFocusActive ? Color.indigo : Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Quiet Focus silences non-critical HUD popups and runs optional 'Notch Space Focus On/Off' Shortcut")

                Button {
                    coordinator.preferences.pinNetworkOnNotch.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10, weight: .bold))
                        Text("Pin Net")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(coordinator.preferences.pinNetworkOnNotch ? Color.black : Color.white.opacity(0.82))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(coordinator.preferences.pinNetworkOnNotch ? Color.cyan : Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Pin live network speed onto the collapsed notch")

                Button {
                    coordinator.preferences.pinThermalOnNotch.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "thermometer.medium")
                            .font(.system(size: 10, weight: .bold))
                        Text("Pin °C")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(coordinator.preferences.pinThermalOnNotch ? Color.black : Color.white.opacity(0.82))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(coordinator.preferences.pinThermalOnNotch ? Color.orange : Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Pin live CPU temperature & fan RPM onto the collapsed notch")

                if !coordinator.systemMetrics.thermal.fans.isEmpty {
                    fanControlMenu
                }

                Spacer()
            }

            // Middle: 4 Live System Telemetry Cards (CPU, Memory, Thermal/Fan, Network)
            HStack(spacing: 6) {
                cpuCard
                memoryCard
                thermalFanCard
                networkCard
            }

            // Bottom: Fan RPMs, Extra Thermal Sensors, Bluetooth Batteries & 1-Click Audio Output Switcher
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(coordinator.systemMetrics.thermal.fans) { fan in
                        fanChip(fan)
                    }

                    if let gpuTemp = coordinator.systemMetrics.thermal.gpuTempC {
                        thermalChip(label: "GPU", celsius: gpuTemp, symbol: "cpu.fill")
                    }

                    ForEach(coordinator.bluetoothDevices) { device in
                        bluetoothChip(device)
                    }

                    ForEach(coordinator.audioOutputDevices) { output in
                        audioOutputChip(output)
                    }
                }
            }
            .frame(height: 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fanControlMenu: some View {
        let isManual = coordinator.fanControlMode.isManual
        let isFailsafe = coordinator.fanThermalFailsafeActive
        let pillBg: Color = isFailsafe ? .red : (isManual ? .mint : Color.white.opacity(0.10))
        let pillFg: Color = (isFailsafe || isManual) ? .black : Color.white.opacity(0.85)
        let firstFan = coordinator.systemMetrics.thermal.fans.first
        let minRPM = firstFan?.minRPM ?? 1200
        let maxRPM = max(minRPM + 1000, firstFan?.maxRPM ?? 6000)

        return Menu {
            if coordinator.isFanHelperInstalled {
                Button {
                    coordinator.fanControlService.setMode(.auto)
                } label: {
                    Label("Auto (macOS)", systemImage: coordinator.fanControlMode == .auto ? "checkmark" : "sparkles")
                }

                Button {
                    coordinator.fanControlService.setMode(.fullBlast)
                } label: {
                    Label("Full Blast (\(maxRPM) RPM)", systemImage: coordinator.fanControlMode == .fullBlast ? "checkmark" : "wind")
                }

                Button {
                    coordinator.fanControlService.setMode(.sensorCurve(minTempC: 50, maxTempC: 80))
                } label: {
                    Label("Sensor Curve (50°–80°C)", systemImage: "waveform.path.ecg")
                }

                Divider()

                ForEach([0.30, 0.50, 0.75], id: \.self) { ratio in
                    let rpm = Int((Double(minRPM) + Double(maxRPM - minRPM) * ratio).rounded())
                    Button("Constant \(rpm) RPM (\(Int(ratio * 100))%)") {
                        coordinator.fanControlService.setMode(.constantRPM(rpm))
                    }
                }

                Divider()

                Button("Fan Settings & Failsafe...") {
                    coordinator.onOpenSettingsRequested?()
                }
            } else {
                Text("Fan Control Helper not installed (Read-Only)")
                Button("Install Fan Helper (Admin)...") {
                    coordinator.fanControlService.installHelper()
                }
                Button("Open Settings...") {
                    coordinator.onOpenSettingsRequested?()
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isFailsafe ? "exclamationmark.triangle.fill" : "fanblades.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(isFailsafe ? "SAFE" : "Fan \(coordinator.fanControlMode.shortLabel)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(pillFg)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(pillBg, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Control MacBook fan speed (Auto / Full Blast / Constant RPM / Sensor Curve)")
    }

    private var keepAwakeControl: some View {
        HStack(spacing: 0) {
            Button {
                coordinator.keepAwakeService.toggleAwake()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: coordinator.isKeepAwakeActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                        .font(.system(size: 10.5, weight: .semibold))
                    if coordinator.isKeepAwakeActive {
                        if let rem = coordinator.keepAwakeRemaining {
                            Text("Awake \(MediaTrack.formatDuration(rem))")
                                .monospacedDigit()
                        } else {
                            Text("Awake ∞")
                        }
                    } else {
                        Text("Keep Awake")
                    }
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(coordinator.isKeepAwakeActive ? Color.black : Color.white.opacity(0.9))
                .padding(.leading, 10)
                .padding(.trailing, 6)
                .padding(.vertical, 5)
            }
            .buttonStyle(.plain)

            Menu {
                ForEach(KeepAwakeDuration.allCases) { preset in
                    Button {
                        coordinator.keepAwakeService.activateAwake(duration: preset)
                    } label: {
                        HStack {
                            Text(preset == .indefinite ? "Indefinitely (∞)" : "For \(preset.rawValue)")
                            if coordinator.keepAwakeDuration == preset && coordinator.isKeepAwakeActive {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                if coordinator.isKeepAwakeActive {
                    Divider()
                    Button("Turn Off Keep Awake") {
                        coordinator.keepAwakeService.deactivateAwake()
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(coordinator.isKeepAwakeActive ? Color.black.opacity(0.75) : Color.white.opacity(0.55))
                    .padding(.trailing, 8)
                    .padding(.vertical, 5)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .background(coordinator.isKeepAwakeActive ? Color.yellow : Color.white.opacity(0.10), in: Capsule())
    }

    private var cpuCard: some View {
        let cpu = coordinator.systemMetrics.cpuUsagePercent
        let color: Color = cpu > 75 ? .red : (cpu > 45 ? .orange : .green)

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("CPU", systemImage: "cpu")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.65))
                Spacer()
                Text("\(Int(cpu.rounded()))%")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, geo.size.width * (cpu / 100.0)))
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var memoryCard: some View {
        let used = coordinator.systemMetrics.memoryUsedGB
        let total = coordinator.systemMetrics.memoryTotalGB
        let ratio = coordinator.systemMetrics.memoryUsageRatio
        let color: Color = ratio > 0.85 ? .red : (ratio > 0.65 ? .orange : .blue)

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("RAM", systemImage: "memorychip")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.65))
                Spacer()
                Text(String(format: "%.1f/%.0fG", used, total))
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, geo.size.width * ratio))
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var thermalFanCard: some View {
        let thermal = coordinator.systemMetrics.thermal
        let temp = thermal.peakTempC
        let alert = thermal.alertLevel
        let color: Color = alert == .hot ? .red : (alert == .warm ? .orange : .green)
        let ratio = temp.map { min(max(($0 - 25.0) / 75.0, 0.05), 1.0) } ?? 0.05

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Label("Temp", systemImage: alert == .hot ? "flame.fill" : "thermometer.medium")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(temp.map { "\(Int($0.rounded()))°C" } ?? "—")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(temp != nil ? color : Color.white.opacity(0.45))
            }

            HStack(spacing: 4) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule()
                            .fill(color)
                            .frame(width: max(4, geo.size.width * ratio))
                    }
                }
                .frame(height: 5)

                if let rpm = thermal.primaryFanRPM {
                    Text(rpm > 0 ? "\(FanMetrics.formatCompactRPM(rpm))" : "0")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(rpm > 0 ? Color.cyan : Color.white.opacity(0.45))
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func fanChip(_ fan: FanMetrics) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "fanblades.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(fan.currentRPM > 0 ? Color.cyan : Color.white.opacity(0.45))
            Text("Fan \(fan.index + 1)")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white)
            Text("• \(fan.currentRPM) RPM")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(fan.currentRPM > 0 ? Color.cyan : Color.white.opacity(0.55))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.07), in: Capsule())
        .help("Min: \(fan.minRPM) RPM · Max: \(fan.maxRPM) RPM")
    }

    private func thermalChip(label: String, celsius: Double, symbol: String) -> some View {
        let color: Color = celsius >= 85 ? .red : (celsius >= 72 ? .orange : .green)
        return HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white)
            Text("\(Int(celsius.rounded()))°C")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.07), in: Capsule())
    }

    private var networkCard: some View {
        let down = SystemMetricsSnapshot.formatSpeed(coordinator.systemMetrics.downloadBytesPerSec)
        let up = SystemMetricsSnapshot.formatSpeed(coordinator.systemMetrics.uploadBytesPerSec)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color.cyan)
                Text(down)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                Spacer()
            }
            HStack(spacing: 4) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color.purple)
                Text(up)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.75))
                Spacer()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func bluetoothChip(_ device: BluetoothBatteryDetails) -> some View {
        HStack(spacing: 5) {
            Image(systemName: device.symbolName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.cyan)
            Text(device.name)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white)
                .lineLimit(1)
            Text("• \(device.summaryLabel)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.green)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.07), in: Capsule())
    }

    private func audioOutputChip(_ device: AudioOutputDevice) -> some View {
        Button {
            coordinator.audioService.setDefaultOutputDevice(device.id)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: device.symbolName)
                    .font(.system(size: 10, weight: .semibold))
                Text(device.name)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                if device.isDefault {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.green)
                }
            }
            .foregroundStyle(device.isDefault ? Color.white : Color.white.opacity(0.65))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                device.isDefault ? Color.blue.opacity(0.32) : Color.white.opacity(0.06),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(device.isDefault ? Color.blue.opacity(0.65) : Color.clear, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .help("Switch Audio Output to \(device.name)")
    }
}
