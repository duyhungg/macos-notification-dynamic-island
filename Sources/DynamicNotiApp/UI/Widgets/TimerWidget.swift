import DynamicNotiCore
import SwiftUI

/// Interactive Countdown, Pomodoro, and Stopwatch Live Activity widget.
public struct TimerWidget: View {
    @Bindable var coordinator: IslandCoordinator

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let snap = coordinator.timerSnapshot

        HStack(spacing: 18) {
            // Left: Ring + Digital Time
            ZStack {
                ProgressRingView(
                    progress: snap.isActive ? snap.progress : 0.0,
                    color: snap.isCompleted ? .green : .orange,
                    size: 92,
                    lineWidth: 5.5
                )

                VStack(spacing: 2) {
                    Text(snap.displayTime)
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(snap.isCompleted ? Color.green : Color.white)
                    Text(snap.isCompleted ? "Done!" : snap.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .frame(width: 96, height: 96)

            // Right: Controls & Quick Presets
            VStack(alignment: .leading, spacing: 10) {
                if snap.isActive {
                    HStack(spacing: 8) {
                        Button {
                            coordinator.timerService.togglePlayPause()
                        } label: {
                            Label(snap.isRunning ? "Pause" : (snap.isCompleted ? "Restart" : "Resume"),
                                  systemImage: snap.isRunning ? "pause.fill" : "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Color.orange, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        if snap.mode != .stopwatch {
                            Button {
                                coordinator.timerService.addMinute()
                            } label: {
                                Text("+1m")
                                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            coordinator.timerService.clear()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.75))
                                .frame(width: 26, height: 26)
                                .background(Color.white.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Stop & Clear Timer")
                    }
                } else {
                    Text("Quick Live Timers")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                }

                // Quick Preset Chips
                HStack(spacing: 7) {
                    presetButton("5m", seconds: 5 * 60, label: "Break", mode: .countdown)
                    presetButton("15m", seconds: 15 * 60, label: "Sprint", mode: .countdown)
                    presetButton("25m", seconds: 25 * 60, label: "Focus", mode: .pomodoro)

                    Button {
                        coordinator.timerService.startStopwatch(label: "Stopwatch")
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "stopwatch")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("Watch")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Text("Runs as a live countdown on the notch when collapsed.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.white.opacity(0.48))
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func presetButton(_ title: String, seconds: TimeInterval, label: String, mode: TimerMode) -> some View {
        Button {
            coordinator.timerService.startPreset(seconds: seconds, label: label, mode: mode)
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
