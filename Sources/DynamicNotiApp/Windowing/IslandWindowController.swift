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
    private var screenObserver: NSObjectProtocol?

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
        self.panel = IslandPanel(contentRect: coordinator.geometry.panelFrame)
        self.hostingView = PassthroughHostingView(rootView: IslandRootView(coordinator: coordinator))
        self.hostingView.frame = NSRect(origin: .zero, size: coordinator.geometry.panelSize)
        self.hostingView.autoresizingMask = [.width, .height]

        panel.contentView = hostingView

        wireCallbacks()
    }

    public func show() {
        panel.setFrame(coordinator.geometry.panelFrame, display: true)
        panel.orderFrontRegardless()
        interactionMonitor.start()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.coordinator.refreshScreenGeometry()
            }
        }
    }

    public func close() {
        interactionMonitor.stop()
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }
        panel.orderOut(nil)
    }

    private func wireCallbacks() {
        // Dynamic click-through hit-test rect matching the exact current pill shape
        hostingView.activeHitRectProvider = { [weak self] in
            guard let self, self.coordinator.phase.isVisible else { return .zero }
            let dims = self.coordinator.currentDimensions
            return self.coordinator.geometry.pillRectInAppKit(for: dims, expansionMargin: 6)
        }

        hostingView.onDragEnteredPanel = { [weak self] in
            guard let self, self.coordinator.preferences.enableFileShelf else { return }
            self.coordinator.dispatch(.dragEnteredTopZone)
        }

        hostingView.onDragExitedPanel = { [weak self] in
            self?.coordinator.dispatch(.dragExitedTopZone)
        }

        hostingView.onFilesDropped = { [weak self] urls in
            guard let self else { return }
            self.coordinator.shelfService.addFiles(urls)
            self.coordinator.dispatch(.fileDropped)
        }

        // Geometry updates from display changes or appearance toggle
        coordinator.onGeometryUpdated = { [weak self] newGeo in
            guard let self else { return }
            self.panel.setFrame(newGeo.panelFrame, display: true)
            self.hostingView.frame = NSRect(origin: .zero, size: newGeo.panelSize)
        }

        // Global mouse hover, drag-near-notch, Escape & Option+Space hotkey
        interactionMonitor.hoverEnabledProvider = { [weak self] in
            self?.coordinator.preferences.hoverToExpand ?? true
        }
        interactionMonitor.hoverDwellMsProvider = { [weak self] in
            self?.coordinator.preferences.hoverDwellMs ?? 180
        }
        interactionMonitor.dragShelfEnabledProvider = { [weak self] in
            self?.coordinator.preferences.enableFileShelf ?? true
        }
        interactionMonitor.isExpandedProvider = { [weak self] in
            self?.coordinator.phase.isExpanded ?? false
        }
        interactionMonitor.isDragTargetProvider = { [weak self] in
            if case .dragTarget = self?.coordinator.phase { return true }
            return false
        }
        interactionMonitor.triggerZoneProvider = { [weak self] in
            guard let self else { return .zero }
            let dims = self.coordinator.currentDimensions
            return self.coordinator.geometry.topHoverTriggerZone(for: dims, horizontalSlack: 18, verticalSlack: 10)
        }
        interactionMonitor.activeExpandedZoneProvider = { [weak self] in
            guard let self else { return .zero }
            let dims = self.coordinator.currentDimensions
            return self.coordinator.geometry.topHoverTriggerZone(for: dims, horizontalSlack: 14, verticalSlack: 14)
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
        interactionMonitor.onEscapePressed = { [weak self] in
            self?.coordinator.dispatch(.escapePressed)
        }
        interactionMonitor.onScreenCursorChanged = { [weak self] in
            guard let self, self.coordinator.preferences.displayMode == .activeScreen else { return }
            self.coordinator.refreshScreenGeometry()
        }
    }
}
