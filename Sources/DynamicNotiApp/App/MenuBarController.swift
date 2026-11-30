import AppKit
import DynamicNotiCore

/// Menu Bar status item for quick controls, settings access, and clean quitting.
@MainActor
public final class MenuBarController: NSObject, NSMenuDelegate {
    private let coordinator: IslandCoordinator
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var openSettingsAction: () -> Void

    public init(coordinator: IslandCoordinator, onOpenSettings: @escaping () -> Void) {
        self.coordinator = coordinator
        self.openSettingsAction = onOpenSettings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            let image = NSImage(
                systemSymbolName: "rectangle.topthird.inset.filled",
                accessibilityDescription: "DynamicNoti"
            )
            image?.isTemplate = true
            button.image = image
            button.toolTip = "DynamicNoti — Dynamic Island for macOS"
        }

        menu.delegate = self
        statusItem.menu = menu
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: "DynamicNoti 1.0", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let toggleExpand = NSMenuItem(
            title: coordinator.phase.isExpanded ? "Collapse Island" : "Expand Island (⌥Space)",
            action: #selector(toggleIslandExpanded),
            keyEquivalent: ""
        )
        toggleExpand.target = self
        menu.addItem(toggleExpand)

        let enabledItem = NSMenuItem(
            title: coordinator.preferences.isEnabled ? "Disable Dynamic Island" : "Enable Dynamic Island",
            action: #selector(toggleEnabled),
            keyEquivalent: ""
        )
        enabledItem.target = self
        menu.addItem(enabledItem)

        let testItem = NSMenuItem(
            title: "Preview Test Banner",
            action: #selector(sendTestBanner),
            keyEquivalent: ""
        )
        testItem.target = self
        menu.addItem(testItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit DynamicNoti",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func toggleIslandExpanded() {
        coordinator.dispatch(.hotkeyToggled)
    }

    @objc private func toggleEnabled() {
        coordinator.toggleEnabled()
    }

    @objc private func sendTestBanner() {
        coordinator.triggerTestHUD()
    }

    @objc private func openSettings() {
        openSettingsAction()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
