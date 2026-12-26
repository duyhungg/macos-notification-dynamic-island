import DynamicNotiCore
import SwiftUI

/// Transient hardware & system event banners:
/// - Inline split-wings flanking notch: Volume, Brightness, Battery, Caps Lock, Keyboard Input Source (VN/EN)
/// - Below-notch text banners: Bluetooth/AirPods, Screenshot Saved, Custom Toast.
public struct TransientHUDView: View {
    public let hud: SystemHUDKind
    public let geometry: NotchGeometry
    private let onCopyText: () -> Void

    public init(hud: SystemHUDKind, geometry: NotchGeometry, onCopyText: @escaping () -> Void = {}) {
        self.hud = hud
        self.geometry = geometry
        self.onCopyText = onCopyText
    }

    public var body: some View {
        switch hud {
        case .volume(let level, let isMuted):
            volumeBanner(level: level, isMuted: isMuted)

        case .brightness(let level):
            brightnessBanner(level: level)

        case .battery(let percentage, let isCharging, let isLowPower):
            batteryBanner(percentage: percentage, isCharging: isCharging, isLowPower: isLowPower)

        case .capsLock(let isOn):
            capsLockBanner(isOn: isOn)

        case .inputSource(let name, let shortCode, let isVietnamese):
            inputSourceBanner(name: name, shortCode: shortCode, isVietnamese: isVietnamese)

        case .bluetooth(let deviceName, let symbolName, let batteryLevel, let leftBattery, let rightBattery, let caseBattery):
            belowNotchWrapper {
                bluetoothBanner(
                    deviceName: deviceName,
                    symbolName: symbolName,
                    batteryLevel: batteryLevel,
                    leftBattery: leftBattery,
                    rightBattery: rightBattery,
                    caseBattery: caseBattery
                )
            }

        case .screenshot(let fileName, let isVideo):
            belowNotchWrapper {
                screenshotBanner(fileName: fileName, isVideo: isVideo)
            }

        case .downloadComplete(let fileName):
            belowNotchWrapper {
                downloadBanner(fileName: fileName)
            }

        case .customToast(let title, let subtitle, let symbolName, let accentColor, let appBundleID):
            belowNotchWrapper {
                toastBanner(
                    title: title, subtitle: subtitle, symbolName: symbolName, accentColor: accentColor,
                    opensApp: appBundleID != nil
                )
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
    private func splitWingSpacer() -> some View {
        if geometry.usesNotchAttachment {
            Spacer().frame(width: geometry.notchDeadZoneWidth)
        } else {
            Spacer(minLength: 14)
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

            splitWingSpacer()

            SegmentedLevelBar(
                level: effectiveLevel,
                activeColor: isMuted ? Color.red.opacity(0.7) : Color.white,
                segments: 16
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func brightnessBanner(level: Double) -> some View {
        let clamped = min(max(level, 0), 1)
        let symbol = clamped < 0.35 ? "sun.min.fill" : "sun.max.fill"

        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.yellow)
                Text("\(Int((clamped * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            splitWingSpacer()

            SegmentedLevelBar(
                level: clamped,
                activeColor: Color.yellow,
                segments: 16
            )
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

            splitWingSpacer()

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
    private func capsLockBanner(isOn: Bool) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "capslock.fill" : "capslock")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isOn ? Color.yellow : Color.white.opacity(0.65))
                Text("Caps Lock")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            splitWingSpacer()

            Text(isOn ? "ON" : "OFF")
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(isOn ? Color.black : Color.white.opacity(0.75))
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(isOn ? Color.yellow : Color.white.opacity(0.16), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func inputSourceBanner(name: String, shortCode: String, isVietnamese: Bool) -> some View {
        let tint: Color = isVietnamese ? Color.red : Color.blue

        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "globe")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            splitWingSpacer()

            Text(shortCode)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(tint.opacity(0.85), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func bluetoothBanner(
        deviceName: String,
        symbolName: String,
        batteryLevel: Int?,
        leftBattery: Int?,
        rightBattery: Int?,
        caseBattery: Int?
    ) -> some View {
        let details = BluetoothBatteryDetails(
            name: deviceName,
            symbolName: symbolName,
            singleBattery: batteryLevel,
            leftBattery: leftBattery,
            rightBattery: rightBattery,
            caseBattery: caseBattery
        )
        let ringPct = details.primaryPercentage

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
                Text(details.hasIndividualEarbuds ? details.summaryLabel : "Connected")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(details.hasIndividualEarbuds ? Color.green : Color.white.opacity(0.6))
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            if let ringPct {
                HStack(spacing: 5) {
                    Text("\(ringPct)%")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.green)
                    ProgressRingView(progress: Double(ringPct) / 100.0, color: .green, size: 18, lineWidth: 2.4)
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
    private func screenshotBanner(fileName: String, isVideo: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.green.opacity(0.2))
                    .frame(width: 28, height: 28)
                Image(systemName: isVideo ? "video.badge.checkmark" : "photo.badge.checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.green)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(isVideo ? "Screen Recording Saved" : "Screenshot Saved")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                Text("\(fileName) • Added to Shelf")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            if !isVideo {
                Button(action: onCopyText) {
                    Label("Copy Text", systemImage: "text.viewfinder")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.blue.opacity(0.8), in: Capsule())
                }
                .buttonStyle(IslandButtonStyle())
                .fixedSize()
                .help("Copy the text in this screenshot")
            }
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func downloadBanner(fileName: String) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(0.22))
                    .frame(width: 28, height: 28)
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.blue)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("Download Complete")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                Text("\(fileName) • Added to Shelf")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func toastBanner(title: String, subtitle: String?, symbolName: String, accentColor: IslandColor, opensApp: Bool) -> some View {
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

            if opensApp {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
        .padding(.horizontal, 16)
    }
}

/// Classic Apple macOS 16-segment hardware OSD bar with smooth sub-step partial rendering.
private struct SegmentedLevelBar: View {
    let level: Double
    let activeColor: Color
    var segments: Int = 16

    var body: some View {
        let clamped = min(max(level, 0), 1)
        let exactTicks = clamped * Double(segments)

        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { index in
                let fillAmount = min(max(exactTicks - Double(index), 0), 1)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(
                        fillAmount >= 0.85
                            ? activeColor
                            : (fillAmount > 0.08
                                ? activeColor.opacity(0.35 + fillAmount * 0.65)
                                : Color.white.opacity(0.18))
                    )
                    .frame(height: 8)
            }
        }
        .frame(height: 12)
    }
}
