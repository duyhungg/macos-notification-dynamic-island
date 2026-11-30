import AppKit
import CoreGraphics
import Foundation

/// Detects whether the frontmost application is occupying the active screen in fullscreen mode
/// so DynamicNoti can hide automatically during fullscreen movies, games, or presentations.
@MainActor
public final class FullscreenMonitor {
    public var onFullscreenChanged: ((Bool) -> Void)?
    public private(set) var isFullscreen: Bool = false

    private var observers: [NSObjectProtocol] = []
    private var checkTask: Task<Void, Never>?

    public init() {}

    public func start() {
        stop()
        let wsCenter = NSWorkspace.shared.notificationCenter

        let appObs = wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleCheck()
            }
        }

        let spaceObs = wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleCheck()
            }
        }

        observers = [appObs, spaceObs]
        evaluateNow()
    }

    public func stop() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in observers {
            wsCenter.removeObserver(obs)
        }
        observers.removeAll()
        checkTask?.cancel()
    }

    public func evaluateNow() {
        let detected = Self.detectFullscreenOnTargetScreen()
        if detected != isFullscreen {
            isFullscreen = detected
            onFullscreenChanged?(detected)
        }
    }

    private func scheduleCheck() {
        checkTask?.cancel()
        checkTask = Task { @MainActor [weak self] in
            // Wait briefly for macOS Space transition animation to settle
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            self?.evaluateNow()
        }
    }

    private static let ignoredBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.coreservices.uiagent",
        "com.apple.UserNotificationCenter",
        "com.apple.SecurityAgent"
    ]

    private static func detectFullscreenOnTargetScreen() -> Bool {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.activationPolicy == .regular,
              let bundleID = frontApp.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier,
              !ignoredBundleIDs.contains(bundleID) else {
            return false
        }

        let frontPID = frontApp.processIdentifier
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return false
        }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return false }

        for window in windowList {
            guard let ownerPID = window[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == frontPID,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = boundsDict["Width"],
                  let height = boundsDict["Height"] else {
                continue
            }

            // A native macOS fullscreen window matches a display's full dimensions closely
            for screen in screens {
                let widthMatch = abs(width - screen.frame.width) <= 2
                let heightMatch = abs(height - screen.frame.height) <= 2
                if widthMatch && heightMatch {
                    return true
                }
            }
        }

        return false
    }
}
