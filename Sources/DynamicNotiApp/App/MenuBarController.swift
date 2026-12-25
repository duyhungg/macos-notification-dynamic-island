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
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            let image = NSImage(
                systemSymbolName: "rectangle.topthird.inset.filled",
                accessibilityDescription: "Notch Space"
            )
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.toolTip = "Notch Space — Dynamic Island for macOS"
        }

        updateStatusBadge()
        menu.delegate = self
        statusItem.menu = menu
    }

    public func updateStatusBadge() {
        guard let button = statusItem.button else { return }
        if coordinator.preferences.enableBuiltInTelex {
            let label = coordinator.isVietnameseInput ? " VN" : " EN"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
            ]
            button.attributedTitle = NSAttributedString(string: label, attributes: attrs)
        } else {
            button.title = ""
        }
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: AppInfo.nameAndVersion, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let toggleExpand = NSMenuItem(
            title: "\(coordinator.phase.isExpanded ? "Close" : "Open") Island (\(coordinator.preferences.openHotKey.displayName))",
            action: #selector(toggleIslandExpanded),
            keyEquivalent: ""
        )
        toggleExpand.target = self
        menu.addItem(toggleExpand)

        let tabsItem = NSMenuItem(title: "Open Tab", action: nil, keyEquivalent: "")
        let tabsMenu = NSMenu()
        for tab in coordinator.preferences.enabledTabs {
            let item = NSMenuItem(title: tab.title, action: #selector(openTab(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: nil)
            item.representedObject = tab.rawValue
            item.target = self
            tabsMenu.addItem(item)
        }
        tabsItem.submenu = tabsMenu
        tabsItem.isEnabled = coordinator.preferences.isEnabled
        menu.addItem(tabsItem)

        let awakeItem = NSMenuItem(title: "Keep Mac Awake", action: #selector(toggleKeepAwake), keyEquivalent: "")
        awakeItem.state = coordinator.isKeepAwakeActive ? .on : .off
        awakeItem.target = self
        menu.addItem(awakeItem)

        let enabledItem = NSMenuItem(
            title: coordinator.preferences.isEnabled ? "Hide Island" : "Show Island",
            action: #selector(toggleEnabled),
            keyEquivalent: ""
        )
        enabledItem.target = self
        menu.addItem(enabledItem)

        if coordinator.preferences.enableBuiltInTelex {
            let mode = coordinator.isVietnameseInput ? "VN" : "EN"
            let telexLabel = "Vietnamese Telex: \(mode) (\(coordinator.preferences.languageHotKey.displayName))"
            let telexItem = NSMenuItem(
                title: telexLabel,
                action: #selector(toggleTelex),
                keyEquivalent: ""
            )
            telexItem.state = coordinator.isVietnameseInput ? .on : .off
            telexItem.target = self
            menu.addItem(telexItem)
        }

        menu.addItem(.separator())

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
            title: "Quit Notch Space",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func toggleIslandExpanded() {
        coordinator.dispatch(.hotkeyToggled)
    }

    @objc private func openTab(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let tab = IslandTab(rawValue: raw) else { return }
        coordinator.selectTab(tab)
        coordinator.dispatch(.clicked)
    }

    @objc private func toggleKeepAwake() {
        coordinator.keepAwakeService.toggleAwake()
    }

    @objc private func toggleEnabled() {
        coordinator.toggleEnabled()
    }

    @objc private func toggleTelex() {
        coordinator.toggleVietnameseTelex()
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
