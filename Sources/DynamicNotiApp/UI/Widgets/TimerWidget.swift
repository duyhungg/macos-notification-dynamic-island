import DynamicNotiCore
import SwiftUI

/// Interactive Countdown, Pomodoro, and Stopwatch Live Activity widget.
public struct TimerWidget: View {
    @Bindable var coordinator: IslandCoordinator
    @AppStorage("timer.customMinutes") private var customMinutes = 10

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let snap = coordinator.timerSnapshot

        HStack(spacing: 18) {
            // Left: Ring + Digital Time
            ZStack {
                if snap.isActive {
                    ProgressRingView(
                        progress: snap.progress,
                        color: snap.isCompleted ? .green : .orange,
                        size: 92,
                        lineWidth: 5.5
                    )
                } else {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 5.5)
                        .frame(width: 92, height: 92)
                }

                VStack(spacing: 2) {
                    Text(snap.isActive ? snap.displayTime : MediaTrack.formatDuration(TimeInterval(customMinutes * 60)))
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(snap.isCompleted ? Color.green : Color.white)
                    Text(snap.isCompleted ? "Done!" : (snap.isActive ? snap.label : "Timer"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .frame(width: 96, height: 96)

            // Right: Controls & Quick Presets
            VStack(alignment: .leading, spacing: 10) {
                if snap.isActive {
                    activeControls(snap)
                } else {
                    idleControls
                }

                Text(snap.isActive
                    ? "Keeps counting on the notch when you close this."
                    : "The countdown stays visible on the notch.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.white.opacity(0.55))
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var idleControls: some View {
        HStack(spacing: 7) {
            presetButton("5 min", help: "Short break", seconds: 5 * 60, label: "Break", mode: .countdown)
            presetButton("15 min", help: "Sprint", seconds: 15 * 60, label: "Sprint", mode: .countdown)
            presetButton("25 min", help: "Pomodoro focus", seconds: 25 * 60, label: "Focus", mode: .pomodoro)

            Button {
                coordinator.timerService.startStopwatch(label: "Stopwatch")
            } label: {
                chip { Label("Stopwatch", systemImage: "stopwatch") }
            }
            .buttonStyle(IslandButtonStyle())
        }

        HStack(spacing: 7) {
            stepButton("minus", label: "Less time", change: -1)
            Text("\(customMinutes) min")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .frame(width: 62)
            stepButton("plus", label: "More time", change: 1)

            Button {
                coordinator.timerService.startPreset(
                    seconds: TimeInterval(customMinutes * 60),
                    label: "Timer",
                    mode: .countdown
                )
            } label: {
                primaryLabel("Start", systemImage: "play.fill")
            }
            .buttonStyle(IslandButtonStyle())
            .padding(.leading, 6)
        }
    }

    private func activeControls(_ snap: TimerSnapshot) -> some View {
        HStack(spacing: 8) {
            Button {
                coordinator.timerService.togglePlayPause()
            } label: {
                primaryLabel(
                    snap.isRunning ? "Pause" : (snap.isCompleted ? "Reset" : "Resume"),
                    systemImage: snap.isRunning ? "pause.fill" : (snap.isCompleted ? "arrow.counterclockwise" : "play.fill")
                )
            }
            .buttonStyle(IslandButtonStyle())

            if snap.mode != .stopwatch && !snap.isCompleted {
                Button {
                    coordinator.timerService.addMinute()
                } label: {
                    chip { Text("+1 min") }
                }
                .buttonStyle(IslandButtonStyle())
            }

            Button {
                coordinator.timerService.clear()
            } label: {
                chip { Label(snap.isCompleted ? "Close" : "Stop", systemImage: snap.isCompleted ? "xmark" : "stop.fill") }
            }
            .buttonStyle(IslandButtonStyle())
        }
    }

    /// Single minutes up to 10, then steps of 5.
    private func stepButton(_ symbol: String, label: String, change: Int) -> some View {
        Button {
            let step = customMinutes + min(change, 0) >= 10 ? 5 : 1
            customMinutes = min(max(customMinutes + change * step, 1), 180)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(IslandButtonStyle())
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    private func primaryLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.black)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(Color.orange, in: Capsule())
    }

    private func chip(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Color.white.opacity(0.12), in: Capsule())
    }

    private func presetButton(
        _ title: String,
        help: String,
        seconds: TimeInterval,
        label: String,
        mode: TimerMode
    ) -> some View {
        Button {
            coordinator.timerService.startPreset(seconds: seconds, label: label, mode: mode)
        } label: {
            chip { Text(title) }
        }
        .help(help)
        .buttonStyle(IslandButtonStyle())
    }
}
