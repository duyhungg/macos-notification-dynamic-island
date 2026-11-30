import AppKit
import DynamicNotiCore
import Foundation

/// Zero-idle-CPU countdown, Pomodoro, and stopwatch service.
/// The tick task runs strictly while `snapshot.isRunning` is true.
@MainActor
public final class TimerService {
    public var onSnapshotChanged: ((TimerSnapshot) -> Void)?
    public var onTimerCompleted: ((String) -> Void)?

    public private(set) var snapshot = TimerSnapshot()
    private var tickTask: Task<Void, Never>?
    private var lastTickDate: Date?

    public init() {}

    public func startPreset(seconds: TimeInterval, label: String, mode: TimerMode = .countdown) {
        stopTicking()
        snapshot = TimerSnapshot(
            label: label,
            mode: mode,
            totalDuration: max(1, seconds),
            remaining: max(1, seconds),
            elapsed: 0,
            isRunning: true,
            isCompleted: false
        )
        emit()
        startTicking()
    }

    public func startStopwatch(label: String = "Stopwatch") {
        stopTicking()
        snapshot = TimerSnapshot(
            label: label,
            mode: .stopwatch,
            totalDuration: 0,
            remaining: 0,
            elapsed: 0,
            isRunning: true,
            isCompleted: false
        )
        emit()
        startTicking()
    }

    public func togglePlayPause() {
        if snapshot.isCompleted {
            reset()
            return
        }
        snapshot.isRunning.toggle()
        if snapshot.isRunning {
            startTicking()
        } else {
            stopTicking()
        }
        emit()
    }

    public func addMinute() {
        guard snapshot.mode != .stopwatch else { return }
        snapshot.totalDuration += 60
        snapshot.remaining += 60
        snapshot.isCompleted = false
        emit()
    }

    public func reset() {
        stopTicking()
        snapshot = TimerSnapshot(
            label: snapshot.label,
            mode: snapshot.mode,
            totalDuration: snapshot.mode == .stopwatch ? 0 : max(60, snapshot.totalDuration),
            remaining: snapshot.mode == .stopwatch ? 0 : max(60, snapshot.totalDuration),
            elapsed: 0,
            isRunning: false,
            isCompleted: false
        )
        emit()
    }

    public func clear() {
        stopTicking()
        snapshot = TimerSnapshot()
        emit()
    }

    private func startTicking() {
        stopTicking()
        lastTickDate = Date()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.snapshot.isRunning else { break }
                self.tick()
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
        lastTickDate = nil
    }

    private func tick() {
        let now = Date()
        let delta = max(0, now.timeIntervalSince(lastTickDate ?? now))
        lastTickDate = now

        switch snapshot.mode {
        case .stopwatch:
            snapshot.elapsed += delta
            emit()

        case .countdown, .pomodoro:
            snapshot.remaining = max(0, snapshot.remaining - delta)
            if snapshot.remaining <= 0.05 {
                snapshot.remaining = 0
                snapshot.isRunning = false
                snapshot.isCompleted = true
                stopTicking()
                NSSound(named: NSSound.Name("Glass"))?.play()
                emit()
                onTimerCompleted?(snapshot.label)
            } else {
                emit()
            }
        }
    }

    private func emit() {
        onSnapshotChanged?(snapshot)
    }
}
