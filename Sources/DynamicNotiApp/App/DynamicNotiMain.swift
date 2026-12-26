import AppKit
import DynamicNotiCore
import SwiftUI

@main
@MainActor
public final class DynamicNotiMain: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let sharedDelegate = DynamicNotiMain()

    private var coordinator: IslandCoordinator?
    private var windowController: IslandWindowController?
    private var menuBarController: MenuBarController?
    private var settingsWindow: NSWindow?

    public static func main() {
        TextRecognition.runIfRequested()
        let app = NSApplication.shared
        app.delegate = sharedDelegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()

        let coordinator = IslandCoordinator()
        self.coordinator = coordinator
        let openShortcut = coordinator.preferences.openHotKey.displayName

        coordinator.onOpenSettingsRequested = { [weak self] in
            self?.showSettingsWindow()
        }

        let windowController = IslandWindowController(coordinator: coordinator)
        self.windowController = windowController

        let menuBarController = MenuBarController(coordinator: coordinator) { [weak self] in
            self?.showSettingsWindow()
        }
        self.menuBarController = menuBarController

        coordinator.onInputModeDisplayChanged = { [weak menuBarController] in
            menuBarController?.updateStatusBadge()
        }

        coordinator.startServices()
        windowController.show()

        // Gentle welcome HUD on first launch so user sees the island come alive immediately
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            coordinator.presentHUD(
                .customToast(
                    title: "Notch Space Ready",
                    subtitle: "Hover notch or press \(openShortcut)",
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

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let camera = coordinator?.cameraService, camera.hasUnfinishedRecording else { return .terminateNow }
        Task { @MainActor in
            await camera.finishRecording()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) {
        windowController?.close()
        coordinator?.stopServices()
    }

    // MARK: - Settings Window

    private func showSettingsWindow() {
        guard let coordinator else { return }

        // Collapse expanded island so it never obstructs Settings
        coordinator.collapse()

        // Temporarily elevate activation policy so Settings gets full native macOS
        // window activation, working traffic-light close button, and Cmd+W support.
        NSApplication.shared.setActivationPolicy(.regular)

        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            NSApplication.shared.activate()
            return
        }

        let contentView = SettingsView(coordinator: coordinator) { [weak self] in
            self?.closeSettingsWindow()
        }
        let hostingView = NSHostingView(rootView: contentView)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsView.windowSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Notch Space Settings"
        window.contentView = hostingView
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApplication.shared.activate()
        self.settingsWindow = window
    }

    private func closeSettingsWindow() {
        settingsWindow?.close()
    }

    // MARK: - NSWindowDelegate

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        true
    }

    public func windowWillClose(_ notification: Notification) {
        if let closed = notification.object as? NSWindow, closed === settingsWindow {
            // Return cleanly to Menu Bar accessory mode once Settings closes
            NSApplication.shared.setActivationPolicy(.accessory)
            windowController?.ensurePanelVisibleIfEnabled()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 120_000_000)
                self?.windowController?.ensurePanelVisibleIfEnabled()
            }
        }
    }

    // MARK: - Standard macOS Menu Bar (enables Cmd+W, Cmd+Q, Cmd+C/V)

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Notch Space", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApplication.shared.mainMenu = mainMenu
    }

    @objc private func openSettingsFromMenu() {
        showSettingsWindow()
    }
}
