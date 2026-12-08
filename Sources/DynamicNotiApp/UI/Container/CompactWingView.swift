import AppKit
import DynamicNotiCore
import SwiftUI

/// Split-wing compact Live Activity layout flanking the physical MacBook camera notch.
public struct CompactWingView: View {
    var coordinator: IslandCoordinator

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let primary = coordinator.liveActivities.primaryActivity
        let secondary = coordinator.liveActivities.secondaryActivity
        let centerGap: CGFloat = coordinator.geometry.usesNotchAttachment
            ? coordinator.geometry.notchDeadZoneWidth
            : 28

        HStack(spacing: 0) {
            // Left Wing: Primary activity icon / artwork
            leftWing(primary: primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 9)

            Spacer()
                .frame(width: centerGap)

            // Right Wing: Live indicator (equalizer / timer readout / secondary badge)
            rightWing(primary: primary, secondary: secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 9)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func leftWing(primary: LiveActivityItem?) -> some View {
        if let primary {
            switch primary.kind {
            case .media(_, _, _, let accent):
                if let data = coordinator.currentTrack?.artworkData, let img = NSImage(data: data) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 20, height: 20)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else {
                    Image(systemName: coordinator.currentTrack?.source.symbolName ?? "music.note")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent.swiftUIColor)
                }

            case .timer(_, _, _, let isRunning):
                Image(systemName: "timer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isRunning ? Color.orange : Color.white.opacity(0.65))

            case .recording:
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 7, height: 7)
                        .shadow(color: Color.red.opacity(0.85), radius: 4)
                    Text("REC")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.red)
                }

            case .keepAwake:
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.yellow)

            case .networkMonitor:
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.cyan)

            case .thermalMonitor(_, _, let alertLevel):
                let color: Color = alertLevel == .hot ? .red : (alertLevel == .warm ? .orange : .green)
                Image(systemName: alertLevel == .hot ? "flame.fill" : "thermometer.medium")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(color)

            case .download:
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.blue)

            case .microphone:
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                        .shadow(color: Color.orange.opacity(0.8), radius: 4)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.orange)
                }

            case .custom(_, _, _, _, let symbolName, let accent):
                Image(systemName: symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent.swiftUIColor)
            }
        }
    }

    @ViewBuilder
    private func rightWing(primary: LiveActivityItem?, secondary: LiveActivityItem?) -> some View {
        HStack(spacing: 7) {
            if let secondary {
                secondaryBadge(for: secondary)
            }

            if let primary {
                primaryTrailing(for: primary)
            }
        }
    }

    @ViewBuilder
    private func primaryTrailing(for item: LiveActivityItem) -> some View {
        switch item.kind {
        case .media(_, _, let isPlaying, let accent):
            EqualizerBarsView(
                isAnimating: isPlaying,
                color: accent.swiftUIColor,
                barCount: 4,
                maxHeight: 14
            )

        case .timer(_, let remaining, _, let isRunning):
            Text(MediaTrack.formatDuration(remaining))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isRunning ? Color.orange : Color.white.opacity(0.72))

        case .recording(let elapsed):
            Text(MediaTrack.formatDuration(elapsed))
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.red)

        case .keepAwake(let remaining):
            if let remaining {
                Text(MediaTrack.formatDuration(remaining))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.yellow)
            } else {
                Text("AWAKE")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.yellow)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.yellow.opacity(0.18), in: Capsule())
            }

        case .networkMonitor(let down, _):
            Text("↓\(SystemMetricsSnapshot.formatCompactSpeed(down))")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.cyan)

        case .thermalMonitor(let tempC, let fanRPM, let alertLevel):
            let color: Color = alertLevel == .hot ? .red : (alertLevel == .warm ? .orange : .green)
            let tempText = tempC.map { "\(Int($0.rounded()))°" } ?? "--°"
            let label = (fanRPM ?? 0) > 0
                ? "\(tempText) \(FanMetrics.formatCompactRPM(fanRPM!))"
                : tempText
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)

        case .download(_, let bytes):
            let mb = Double(bytes) / 1_048_576.0
            Text(mb >= 1 ? String(format: "%.1f MB", mb) : "\(max(1, bytes / 1024)) KB")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.blue)

        case .microphone:
            Text("LIVE")
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.18), in: Capsule())

        case .custom(_, let title, _, let progress, _, let accent):
            if let progress {
                ProgressRingView(progress: progress, color: accent.swiftUIColor, size: 16, lineWidth: 2.2)
            } else {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func secondaryBadge(for item: LiveActivityItem) -> some View {
        switch item.kind {
        case .media(_, _, let isPlaying, let accent):
            EqualizerBarsView(isAnimating: isPlaying, color: accent.swiftUIColor, barCount: 3, maxHeight: 10)
        case .timer(_, let remaining, _, _):
            Text(MediaTrack.formatDuration(remaining))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.orange.opacity(0.85))
        case .recording:
            Circle()
                .fill(Color.red)
                .frame(width: 6, height: 6)
        case .keepAwake:
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.yellow)
        case .networkMonitor(let down, _):
            Text("↓\(SystemMetricsSnapshot.formatCompactSpeed(down))")
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.cyan)
        case .thermalMonitor(let tempC, _, let alertLevel):
            let color: Color = alertLevel == .hot ? .red : (alertLevel == .warm ? .orange : .green)
            Text(tempC.map { "\(Int($0.rounded()))°" } ?? "--°")
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
        case .download:
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.blue)
        case .microphone:
            Circle()
                .fill(Color.orange)
                .frame(width: 6, height: 6)
        case .custom(_, _, _, _, let symbolName, let accent):
            Image(systemName: symbolName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent.swiftUIColor)
        }
    }
}

/// Animated equalizer bars that pause TimelineView completely when audio is paused (0% idle CPU).
public struct EqualizerBarsView: View {
    public let isAnimating: Bool
    public let color: Color
    public var barCount: Int = 4
    public var maxHeight: CGFloat = 14

    public init(isAnimating: Bool, color: Color, barCount: Int = 4, maxHeight: CGFloat = 14) {
        self.isAnimating = isAnimating
        self.color = color
        self.barCount = barCount
        self.maxHeight = maxHeight
    }

    public var body: some View {
        if isAnimating {
            TimelineView(.periodic(from: .now, by: 1.0 / 24.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                bars(time: t)
            }
        } else {
            bars(time: nil)
        }
    }

    @ViewBuilder
    private func bars(time: TimeInterval?) -> some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<barCount, id: \.self) { index in
                let ratio: CGFloat = {
                    guard let t = time else { return 0.28 }
                    let speed = 5.4 + Double(index) * 1.35
                    let phase = Double(index) * 1.1
                    let wave = (sin(t * speed + phase) + 1.0) * 0.5
                    let secondary = (cos(t * (speed * 0.6) - phase) + 1.0) * 0.5
                    return CGFloat(0.22 + 0.78 * (wave * 0.65 + secondary * 0.35))
                }()

                Capsule()
                    .fill(color)
                    .frame(width: 2.4, height: max(3, maxHeight * ratio))
            }
        }
        .frame(height: maxHeight)
    }
}

public struct ProgressRingView: View {
    public let progress: Double
    public let color: Color
    public var size: CGFloat = 18
    public var lineWidth: CGFloat = 2.4

    public init(progress: Double, color: Color, size: CGFloat = 18, lineWidth: CGFloat = 2.4) {
        self.progress = progress
        self.color = color
        self.size = size
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0.03), 1.0))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}
