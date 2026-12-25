import AppKit
import CoreGraphics
import DynamicNotiCore
import Foundation

/// Detects whether the frontmost application is fullscreen on the display that shows the island
/// so DynamicNoti can hide automatically during fullscreen movies, games, or presentations.
@MainActor
public final class FullscreenMonitor {
    public var onFullscreenChanged: ((Bool) -> Void)?
    public private(set) var isFullscreen: Bool = false
    /// The display that shows the island
    public var targetDisplayID: () -> CGDirectDisplayID = { CGMainDisplayID() }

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
        let detected = Self.detectFullscreen(on: targetDisplayID())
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

    private static func detectFullscreen(on displayID: CGDirectDisplayID) -> Bool {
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

        let windows = windowList.compactMap { window -> CGRect? in
            guard window[kCGWindowOwnerPID as String] as? pid_t == frontPID,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        return FullscreenDetection.isAnyWindow(windows, filling: CGDisplayBounds(displayID))
    }
}
