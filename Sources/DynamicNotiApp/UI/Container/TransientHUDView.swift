import DynamicNotiCore
import SwiftUI

/// Transient hardware & system event banners (Volume, Battery, AirPods/Bluetooth, Custom Toast).
/// Respects hardware notch dead-zone on all MacBook models:
/// - Inline meters (Volume, Battery) split strictly into left & right wings outside `notchDeadZoneWidth`.
/// - Text-rich banners (Bluetooth, Toast) render cleanly below `topSafeInset` so text is never obscured.
public struct TransientHUDView: View {
    public let hud: SystemHUDKind
    public let geometry: NotchGeometry

    public init(hud: SystemHUDKind, geometry: NotchGeometry) {
        self.hud = hud
        self.geometry = geometry
    }

    public var body: some View {
        switch hud {
        case .volume(let level, let isMuted):
            volumeBanner(level: level, isMuted: isMuted)

        case .battery(let percentage, let isCharging, let isLowPower):
            batteryBanner(percentage: percentage, isCharging: isCharging, isLowPower: isLowPower)

        case .bluetooth(let deviceName, let symbolName, let batteryLevel):
            belowNotchWrapper {
                bluetoothBanner(deviceName: deviceName, symbolName: symbolName, batteryLevel: batteryLevel)
            }

        case .customToast(let title, let subtitle, let symbolName, let accentColor):
            belowNotchWrapper {
                toastBanner(title: title, subtitle: subtitle, symbolName: symbolName, accentColor: accentColor)
            }
        }
    }

    @ViewBuilder
    private func belowNotchWrapper<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            if geometry.topSafeInset > 0 {
                Color.clear.frame(height: geometry.topSafeInset)
            }
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func volumeBanner(level: Double, isMuted: Bool) -> some View {
        let effectiveLevel = isMuted ? 0 : level
        let symbol: String = {
            if isMuted || effectiveLevel <= 0.01 { return "speaker.slash.fill" }
            if effectiveLevel < 0.34 { return "speaker.wave.1.fill" }
            if effectiveLevel < 0.68 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }()

        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isMuted ? Color.red : Color.white)
                    .contentTransition(.symbolEffect(.replace))
                Text(isMuted ? "Muted" : "\(Int((effectiveLevel * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if geometry.usesNotchAttachment {
                Spacer()
                    .frame(width: geometry.notchDeadZoneWidth)
            } else {
                Spacer(minLength: 14)
            }

            // Sleek inline volume meter bar strictly in the right wing
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                    Capsule()
                        .fill(isMuted ? Color.red.opacity(0.75) : Color.white)
                        .frame(width: max(4, geo.size.width * effectiveLevel))
                }
                .frame(height: 6)
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func batteryBanner(percentage: Int, isCharging: Bool, isLowPower: Bool) -> some View {
        let tint: Color = {
            if isCharging { return Color.green }
            if isLowPower || percentage <= 20 { return percentage <= 10 ? Color.red : Color.yellow }
            return Color.white
        }()

        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: isCharging ? "bolt.fill" : "battery.100")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(tint)
                Text(isCharging ? "Charging" : (isLowPower ? "Low Power" : "Battery"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if geometry.usesNotchAttachment {
                Spacer()
                    .frame(width: geometry.notchDeadZoneWidth)
            } else {
                Spacer(minLength: 14)
            }

            HStack(spacing: 6) {
                Text("\(percentage)%")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                ProgressRingView(progress: Double(percentage) / 100.0, color: tint, size: 17, lineWidth: 2.5)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func bluetoothBanner(deviceName: String, symbolName: String, batteryLevel: Int?) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.cyan.opacity(0.18))
                    .frame(width: 28, height: 28)
                Image(systemName: symbolName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.cyan)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(deviceName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                Text("Connected")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.6))
            }

            Spacer(minLength: 10)

            if let batteryLevel {
                HStack(spacing: 5) {
                    Text("\(batteryLevel)%")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.green)
                    ProgressRingView(progress: Double(batteryLevel) / 100.0, color: .green, size: 18, lineWidth: 2.4)
                }
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.green)
            }
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func toastBanner(title: String, subtitle: String?, symbolName: String, accentColor: IslandColor) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(accentColor.swiftUIColor.opacity(0.2))
                    .frame(width: 28, height: 28)
                Image(systemName: symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accentColor.swiftUIColor)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
    }
}
