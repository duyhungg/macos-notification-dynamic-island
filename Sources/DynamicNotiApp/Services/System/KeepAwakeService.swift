import AppKit
import Foundation
import IOKit.pwr_mgt

public enum KeepAwakeDuration: String, Sendable, CaseIterable, Identifiable {
    case indefinite = "∞"
    case minutes30 = "30m"
    case hour1 = "1h"
    case hours2 = "2h"

    public var id: String { rawValue }

    public var seconds: TimeInterval? {
        switch self {
        case .indefinite: return nil
        case .minutes30: return 30 * 60
        case .hour1: return 60 * 60
        case .hours2: return 2 * 60 * 60
        }
    }
}

/// Native IOKit PowerManagement Keep-Awake (Caffeinate) & Focus Quiet-Mode controller.
/// Uses `IOPMAssertionCreateWithName` so macOS never sleeps display or idle system while active.
@MainActor
public final class KeepAwakeService {
    public var onStateChanged: ((Bool, TimeInterval?, KeepAwakeDuration) -> Void)?
    public var onQuietFocusChanged: ((Bool) -> Void)?

    public private(set) var isAwakeActive: Bool = false
    public private(set) var selectedDuration: KeepAwakeDuration = .indefinite
    public private(set) var remainingSeconds: TimeInterval?
    public private(set) var isQuietFocusActive: Bool = false

    private var assertionID: IOPMAssertionID = 0
    private var hasAssertion: Bool = false
    private var endDate: Date?
    private var countdownTask: Task<Void, Never>?

    public init() {}

    public func toggleAwake(duration: KeepAwakeDuration? = nil) {
        if let duration {
            selectedDuration = duration
        }
        if isAwakeActive {
            deactivateAwake()
        } else {
            activateAwake(duration: selectedDuration)
        }
    }

    public func activateAwake(duration: KeepAwakeDuration) {
        selectedDuration = duration
        releaseAssertionIfNeeded()

        let reason = "DynamicNoti Keep Awake" as CFString
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertPreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &assertionID
        )

        guard result == kIOReturnSuccess else {
            isAwakeActive = false
            onStateChanged?(false, nil, duration)
            return
        }

        hasAssertion = true
        isAwakeActive = true

        if let secs = duration.seconds {
            endDate = Date().addingTimeInterval(secs)
            remainingSeconds = secs
            startCountdown()
        } else {
            endDate = nil
            remainingSeconds = nil
            countdownTask?.cancel()
            countdownTask = nil
        }

        onStateChanged?(true, remainingSeconds, duration)
    }

    public func deactivateAwake() {
        countdownTask?.cancel()
        countdownTask = nil
        releaseAssertionIfNeeded()
        isAwakeActive = false
        endDate = nil
        remainingSeconds = nil
        onStateChanged?(false, nil, selectedDuration)
    }

    public func setQuietFocus(_ active: Bool, triggerShortcut: Bool = true) {
        isQuietFocusActive = active
        onQuietFocusChanged?(active)
        if triggerShortcut {
            Self.runOptionalFocusShortcut(enable: active)
        }
    }

    public func toggleQuietFocus() {
        setQuietFocus(!isQuietFocusActive, triggerShortcut: true)
    }

    public func openSystemFocusSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startCountdown() {
        countdownTask?.cancel()
        countdownTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self, self.isAwakeActive, let endDate = self.endDate else { break }
                let rem = endDate.timeIntervalSinceNow
                if rem <= 0 {
                    self.deactivateAwake()
                    break
                }
                self.remainingSeconds = rem
                self.onStateChanged?(true, rem, self.selectedDuration)
            }
        }
    }

    private func releaseAssertionIfNeeded() {
        if hasAssertion {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
            hasAssertion = false
        }
    }

    /// Runs the user's own macOS Shortcut "Notch Space Focus On" / "Notch Space Focus Off", if there is one.
    /// Falls back to the name used by early versions. The shell outlives this app, so it also works while quitting.
    private static func runOptionalFocusShortcut(enable: Bool) {
        let suffix = enable ? "Focus On" : "Focus Off"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", #"shortcuts run "$1" || shortcuts run "$2""#, "sh", "Notch Space \(suffix)", "DynamicNoti \(suffix)"
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
