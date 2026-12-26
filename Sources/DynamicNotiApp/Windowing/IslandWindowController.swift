import AppKit
import DynamicNotiCore
import SwiftUI

/// Owns the borderless IslandPanel, dynamic hit-testing PassthroughHostingView,
/// multi-display geometry updates, and GlobalInteractionMonitor.
@MainActor
public final class IslandWindowController {
    private let coordinator: IslandCoordinator
    private let panel: IslandPanel
    private let hostingView: PassthroughHostingView<IslandRootView>
    private let interactionMonitor = GlobalInteractionMonitor()
    private var observers: [NSObjectProtocol] = []

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
        self.panel = IslandPanel(contentRect: coordinator.geometry.panelFrame)
        self.hostingView = PassthroughHostingView(rootView: IslandRootView(coordinator: coordinator))
        self.hostingView.frame = NSRect(origin: .zero, size: coordinator.geometry.panelSize)
        self.hostingView.autoresizingMask = [.width, .height]

        panel.contentView = hostingView
        panel.canBecomeKeyProvider = { [weak self] in
            guard let self else { return false }
            switch self.coordinator.phase {
            case .expanded(.notes), .expanded(.clipboard), .expanded(.codes), .expanded(.calendar):
                return true
            default:
                return false
            }
        }

        wireCallbacks()
    }

    public func show() {
        panel.setFrame(coordinator.geometry.panelFrame, display: true)
        if coordinator.preferences.isEnabled {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
        syncHotKey()
        interactionMonitor.start()
        updateHotKeyAvailability()

        let screenObs = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.coordinator.refreshScreenGeometry()
                self?.ensurePanelVisibleIfEnabled()
            }
        }

        let activeObs = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.ensurePanelVisibleIfEnabled()
            }
        }

        let resignObs = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.ensurePanelVisibleIfEnabled()
            }
        }

        let spaceObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.ensurePanelVisibleIfEnabled()
            }
        }

        observers = [screenObs, activeObs, resignObs, spaceObs]
    }

    public func ensurePanelVisibleIfEnabled() {
        guard coordinator.preferences.isEnabled else { return }
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.orderFrontRegardless()
    }

    public func close() {
        interactionMonitor.stop()
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        observers.removeAll()
        panel.orderOut(nil)
    }

    private func syncHotKey() {
        interactionMonitor.hotKey = coordinator.isRecordingHotKey ? nil : coordinator.preferences.openHotKey
        let usesClipboard = coordinator.preferences.isEnabled && coordinator.preferences.enableClipboardHistory
        interactionMonitor.clipboardHotKey = coordinator.isRecordingHotKey || !usesClipboard
            ? nil : coordinator.preferences.clipboardHotKey
        let usesCodes = coordinator.preferences.isEnabled && coordinator.preferences.enableCodes
        interactionMonitor.codesHotKey = coordinator.isRecordingHotKey || !usesCodes
            ? nil : coordinator.preferences.codesHotKey
        updateHotKeyAvailability()
    }

    private func updateHotKeyAvailability() {
        guard !coordinator.isRecordingHotKey else { return }
        coordinator.isOpenHotKeyUnavailable = !interactionMonitor.isHotKeyRegistered
        coordinator.isClipboardHotKeyUnavailable = interactionMonitor.clipboardHotKey != nil
            && !interactionMonitor.isClipboardHotKeyRegistered
        coordinator.isCodesHotKeyUnavailable = interactionMonitor.codesHotKey != nil
            && !interactionMonitor.isCodesHotKeyRegistered
    }

    private func wireCallbacks() {
        coordinator.onHotKeyChanged = { [weak self] in
            self?.syncHotKey()
        }

        panel.onKeyboardFocusChanged = { [weak self] hasFocus in
            self?.coordinator.hasKeyboardFocus = hasFocus
        }

        coordinator.onKeyFocusRequested = { [weak self] in
            self?.panel.makeKey()
        }

        // Dynamic click-through hit-test rect matching the exact current pill shape
        hostingView.activeHitRectProvider = { [weak self] in
            guard let self, self.coordinator.phase.isVisible else { return .zero }
            let dims = self.coordinator.currentDimensions
            return self.coordinator.geometry.pillRectInAppKit(for: dims, expansionMargin: 6)
        }

        hostingView.onDragEnteredPanel = { [weak self] in
            guard let self, self.coordinator.acceptsDrops else { return }
            self.coordinator.dispatch(.dragEnteredTopZone)
        }

        hostingView.onDragExitedPanel = { [weak self] in
            self?.coordinator.dispatch(.dragExitedTopZone)
        }

        hostingView.onFilesDropped = { [weak self] urls in
            self?.coordinator.handleDroppedFiles(urls)
        }

        hostingView.onMouseActivity = { [weak self] location in
            self?.interactionMonitor.processPointerLocation(location)
        }

        // Geometry updates from display changes or appearance toggle
        coordinator.onGeometryUpdated = { [weak self] newGeo in
            guard let self else { return }
            self.panel.setFrame(newGeo.panelFrame, display: true)
            self.hostingView.frame = NSRect(origin: .zero, size: newGeo.panelSize)
            self.syncPanelMousePassthrough(cursorLocation: NSEvent.mouseLocation)
        }

        coordinator.onPanelVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            if visible {
                self.panel.orderFrontRegardless()
                self.syncPanelMousePassthrough(cursorLocation: NSEvent.mouseLocation)
            } else {
                self.panel.ignoresMouseEvents = true
                self.panel.orderOut(nil)
            }
        }

        coordinator.onPhaseChanged = { [weak self] newPhase in
            guard let self else { return }
            self.syncPanelMousePassthrough(cursorLocation: NSEvent.mouseLocation)
            switch newPhase {
            case .expanded(.notes):
                // Allow immediate typing in Quick Notes without stealing focus during normal hover on other tabs
                if self.coordinator.machineState.isPinnedOpen {
                    self.panel.makeKey()
                }
            default:
                if self.panel.isKeyWindow {
                    self.panel.resignKey()
                }
            }
        }

        // Global mouse hover, drag-near-notch, Escape & the open/close hotkey
        interactionMonitor.hoverEnabledProvider = { [weak self] in
            self?.coordinator.preferences.hoverToExpand ?? true
        }
        interactionMonitor.hoverDwellMsProvider = { [weak self] in
            self?.coordinator.preferences.hoverDwellMs ?? 180
        }
        interactionMonitor.dragShelfEnabledProvider = { [weak self] in
            self?.coordinator.acceptsDrops ?? true
        }
        interactionMonitor.isExpandedProvider = { [weak self] in
            self?.coordinator.phase.isExpanded ?? false
        }
        interactionMonitor.isHiddenProvider = { [weak self] in
            !(self?.coordinator.phase.isVisible ?? false)
        }
        interactionMonitor.onTopEdgeApproachedWhileHidden = { [weak self] in
            // Self-heal if fullscreen state became stale after a system permission dialog closed
            self?.coordinator.fullscreenMonitor.evaluateNow()
        }
        interactionMonitor.isDragTargetProvider = { [weak self] in
            if case .dragTarget = self?.coordinator.phase { return true }
            return false
        }
        interactionMonitor.triggerZoneProvider = { [weak self] in
            guard let self else { return .zero }
            let effectivePhase = self.coordinator.phase.isVisible ? self.coordinator.phase : .idle
            let dims = NotchGeometryCalculator.dimensions(
                for: effectivePhase,
                geometry: self.coordinator.geometry,
                hasDualActivities: self.coordinator.liveActivities.hasDualActivities
            )
            // Keep trigger tightly aligned to the notch/menu bar band so browser tabs directly below are never intercepted
            return self.coordinator.geometry.topHoverTriggerZone(for: dims, horizontalSlack: 8, verticalSlack: 2)
        }
        interactionMonitor.activeExpandedZoneProvider = { [weak self] in
            guard let self else { return .zero }
            let dims = self.coordinator.currentDimensions
            return self.coordinator.geometry.topHoverTriggerZone(for: dims, horizontalSlack: 10, verticalSlack: 10)
        }
        interactionMonitor.exactVisiblePillZoneProvider = { [weak self] in
            guard let self, self.coordinator.phase.isVisible else { return .zero }
            let dims = self.coordinator.currentDimensions
            return self.coordinator.geometry.topHoverTriggerZone(for: dims, horizontalSlack: 2, verticalSlack: 2)
        }
        interactionMonitor.onPointerInVisiblePillChanged = { [weak self] inside in
            guard let self else { return }
            self.updatePanelIgnoresMouseEvents(pointerInsideVisiblePill: inside)
        }
        interactionMonitor.onClickedOutsideExpanded = { [weak self] in
            self?.coordinator.dispatch(.clickedOutside)
        }

        interactionMonitor.onHoverDwell = { [weak self] in
            self?.coordinator.dispatch(.hoverDwellCompleted)
        }
        interactionMonitor.onHoverExit = { [weak self] in
            self?.coordinator.dispatch(.hoverExited)
        }
        interactionMonitor.onDragNearNotchEntered = { [weak self] in
            self?.coordinator.dispatch(.dragEnteredTopZone)
        }
        interactionMonitor.onDragNearNotchExited = { [weak self] in
            self?.coordinator.dispatch(.dragExitedTopZone)
        }
        interactionMonitor.onHotkeyTriggered = { [weak self] in
            self?.coordinator.dispatch(.hotkeyToggled)
        }
        interactionMonitor.onClipboardHotkeyTriggered = { [weak self] in
            self?.coordinator.toggleClipboardPicker()
        }
        interactionMonitor.onCodesHotkeyTriggered = { [weak self] in
            self?.coordinator.toggleCodesPicker()
        }
        interactionMonitor.onKeyDown = { [weak self] event in
            guard let self, event.window === self.panel else { return false }
            return self.coordinator.handlePickerKey(event)
        }
        interactionMonitor.onEscapePressed = { [weak self] in
            self?.coordinator.dispatch(.escapePressed)
        }
        interactionMonitor.onScreenCursorChanged = { [weak self] in
            guard let self, self.coordinator.preferences.displayMode == .activeScreen else { return }
            self.coordinator.refreshScreenGeometry()
        }
    }

    private func syncPanelMousePassthrough(cursorLocation: NSPoint) {
        let phase = coordinator.phase
        guard coordinator.preferences.isEnabled, phase.isVisible else {
            panel.ignoresMouseEvents = true
            return
        }
        if case .dragTarget = phase {
            panel.ignoresMouseEvents = false
            return
        }
        let dims = coordinator.currentDimensions
        let pillRect = coordinator.geometry.topHoverTriggerZone(for: dims, horizontalSlack: 2, verticalSlack: 2)
        panel.ignoresMouseEvents = !pillRect.contains(cursorLocation)
        interactionMonitor.syncExactPillState(at: cursorLocation)
    }

    private func updatePanelIgnoresMouseEvents(pointerInsideVisiblePill: Bool) {
        let phase = coordinator.phase
        guard coordinator.preferences.isEnabled, phase.isVisible else {
            panel.ignoresMouseEvents = true
            return
        }
        if case .dragTarget = phase {
            panel.ignoresMouseEvents = false
            return
        }
        panel.ignoresMouseEvents = !pointerInsideVisiblePill
    }
}
