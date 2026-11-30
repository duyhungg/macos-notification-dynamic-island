import AppKit
import DynamicNotiCore
import SwiftUI

@main
@MainActor
public final class DynamicNotiMain: NSObject, NSApplicationDelegate {
    private var coordinator: IslandCoordinator?
    private var windowController: IslandWindowController?
    private var menuBarController: MenuBarController?
    private var settingsWindow: NSWindow?

    public static func main() {
        let app = NSApplication.shared
        let delegate = DynamicNotiMain()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let coordinator = IslandCoordinator()
        self.coordinator = coordinator

        coordinator.onOpenSettingsRequested = { [weak self] in
            self?.showSettingsWindow()
        }

        let windowController = IslandWindowController(coordinator: coordinator)
        self.windowController = windowController

        let menuBarController = MenuBarController(coordinator: coordinator) { [weak self] in
            self?.showSettingsWindow()
        }
        self.menuBarController = menuBarController

        coordinator.startServices()
        windowController.show()

        // Gentle welcome HUD on first launch so user sees the island come alive immediately
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            coordinator.presentHUD(
                .customToast(
                    title: "DynamicNoti Ready",
                    subtitle: "Hover notch or press ⌥Space",
                    symbolName: "sparkles",
                    accentColor: .accentBlue
                ),
                duration: 2.6
            )
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            coordinator?.handleURL(url)
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        windowController?.close()
        coordinator?.stopServices()
    }

    private func showSettingsWindow() {
        guard let coordinator else { return }

        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(coordinator: coordinator))
        let window = NSWindow(contentViewController: hosting)
        window.title = "DynamicNoti Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        self.settingsWindow = window
    }
}
