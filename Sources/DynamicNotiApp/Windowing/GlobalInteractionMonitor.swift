import AppKit
import Carbon
import DynamicNotiCore
import Foundation

/// Monitors mouse hover dwell near the notch, file drags approaching the top edge,
/// Escape dismissal, and the global Carbon hotkey (Option + Space) with zero Accessibility requirement.
/// Handles BOTH inactive-app state (via global monitor) and active-app state (e.g., right after
/// granting Calendar/Camera TCC permissions or closing Settings, via tracking area + active-state poll).
@MainActor
public final class GlobalInteractionMonitor {
    public var onHoverDwell: (() -> Void)?
    public var onHoverExit: (() -> Void)?
    public var onDragNearNotchEntered: (() -> Void)?
    public var onDragNearNotchExited: (() -> Void)?
    public var onHotkeyTriggered: (() -> Void)?
    public var onAreaScreenshotHotkey: (() -> Void)?
    public var onFullScreenshotHotkey: (() -> Void)?
    public var onEscapePressed: (() -> Void)?
    public var onScreenCursorChanged: (() -> Void)?
    public var onTopEdgeApproachedWhileHidden: (() -> Void)?
    public var onPointerInVisiblePillChanged: ((Bool) -> Void)?
    public var onClickedOutsideExpanded: (() -> Void)?

    public var hoverEnabledProvider: () -> Bool = { true }
    public var hoverDwellMsProvider: () -> Int = { 180 }
    public var dragShelfEnabledProvider: () -> Bool = { true }
    public var isExpandedProvider: () -> Bool = { false }
    public var isHiddenProvider: () -> Bool = { false }
    public var isDragTargetProvider: () -> Bool = { false }
    public var triggerZoneProvider: () -> CGRect = { .zero }
    public var activeExpandedZoneProvider: () -> CGRect = { .zero }
    public var exactVisiblePillZoneProvider: () -> CGRect = { .zero }

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalClickMonitor: Any?
    private var globalDragMonitor: Any?
    private var globalMouseUpMonitor: Any?
    private var localKeyMonitor: Any?
    private var appActiveObserver: NSObjectProtocol?
    private var appResignObserver: NSObjectProtocol?

    private var dwellTask: Task<Void, Never>?
    private var exitGraceTask: Task<Void, Never>?
    private var activeAppPollTask: Task<Void, Never>?
    private var isPointerInZone = false
    private var isPointerInExactPill = false
    private var isDraggingInZone = false
    private var lastDisplayID: UInt32 = 0
    private var lastPolledLocation: NSPoint = .zero

    private var hotKeyRef: EventHotKeyRef?
    private var areaShotHotKeyRef: EventHotKeyRef?
    private var fullShotHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    public init() {}

    public func start() {
        stop()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in
                self?.processPointerLocation(NSEvent.mouseLocation)
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            Task { @MainActor in
                self?.processPointerLocation(NSEvent.mouseLocation)
            }
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isExpandedProvider() else { return }
                let loc = NSEvent.mouseLocation
                if !self.exactVisiblePillZoneProvider().contains(loc) {
                    self.onClickedOutsideExpanded?()
                }
            }
        }

        globalDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            Task { @MainActor in
                self?.handleMouseDragged(location: NSEvent.mouseLocation)
            }
        }

        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            Task { @MainActor in
                self?.handleMouseUp()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { // Escape
                Task { @MainActor in
                    self?.onEscapePressed?()
                }
            }
            return event
        }

        // When DynamicNoti becomes the active app (e.g., right after clicking "Allow" on a macOS
        // Calendar/Camera permission prompt), addGlobalMonitorForEvents pauses because events belong
        // to our own app and IslandPanel is non-activating (canBecomeKey == false).
        // Running a lightweight 80ms cursor poll strictly while NSApp.isActive eliminates that blind spot.
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.startActiveAppPointerPoll()
            }
        }

        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.stopActiveAppPointerPoll()
            }
        }

        if NSApplication.shared.isActive {
            startActiveAppPointerPoll()
        }

        registerGlobalHotkey()
    }

    public func stop() {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
        if let m = globalDragMonitor { NSEvent.removeMonitor(m); globalDragMonitor = nil }
        if let m = globalMouseUpMonitor { NSEvent.removeMonitor(m); globalMouseUpMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        if let o = appActiveObserver { NotificationCenter.default.removeObserver(o); appActiveObserver = nil }
        if let o = appResignObserver { NotificationCenter.default.removeObserver(o); appResignObserver = nil }
        dwellTask?.cancel()
        exitGraceTask?.cancel()
        stopActiveAppPointerPoll()
        unregisterGlobalHotkey()
    }

    /// Re-synchronizes cached pill-hit state after phase or geometry transitions.
    public func syncExactPillState(at location: NSPoint) {
        isPointerInExactPill = exactVisiblePillZoneProvider().contains(location)
    }

    /// Entry point also called directly from PassthroughHostingView's `.activeAlways` NSTrackingArea.
    public func processPointerLocation(_ location: NSPoint) {
        // Check if cursor switched displays (for Active Screen mode)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }) {
            let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            if displayID != lastDisplayID {
                lastDisplayID = displayID
                onScreenCursorChanged?()
            }
        }

        let expanded = isExpandedProvider()
        let exactInside = exactVisiblePillZoneProvider().contains(location)
        if exactInside != isPointerInExactPill {
            isPointerInExactPill = exactInside
            onPointerInVisiblePillChanged?(exactInside)
        }

        let activeZone = expanded ? activeExpandedZoneProvider() : triggerZoneProvider()
        let inside = activeZone.contains(location)

        if inside && isHiddenProvider() {
            onTopEdgeApproachedWhileHidden?()
        }

        if inside {
            exitGraceTask?.cancel()
            exitGraceTask = nil

            if !isPointerInZone {
                isPointerInZone = true
                if !expanded && hoverEnabledProvider() {
                    let dwellMs = hoverDwellMsProvider()
                    dwellTask?.cancel()
                    dwellTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(dwellMs) * 1_000_000)
                        guard !Task.isCancelled, let self, self.isPointerInZone else { return }
                        self.onHoverDwell?()
                    }
                }
            }
        } else {
            dwellTask?.cancel()
            dwellTask = nil

            if isPointerInZone || expanded {
                isPointerInZone = false
                if exitGraceTask == nil {
                    exitGraceTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 190_000_000)
                        guard !Task.isCancelled, let self, !self.isPointerInZone else { return }
                        self.exitGraceTask = nil
                        self.onHoverExit?()
                    }
                }
            }
        }
    }

    private func startActiveAppPointerPoll() {
        guard activeAppPollTask == nil else { return }
        lastPolledLocation = .zero
        activeAppPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 80_000_000)
                guard !Task.isCancelled, let self else { break }
                if !NSApplication.shared.isActive {
                    break
                }
                let loc = NSEvent.mouseLocation
                if abs(loc.x - self.lastPolledLocation.x) > 0.5 || abs(loc.y - self.lastPolledLocation.y) > 0.5 {
                    self.lastPolledLocation = loc
                    self.processPointerLocation(loc)
                }
            }
            self?.activeAppPollTask = nil
        }
    }

    private func stopActiveAppPointerPoll() {
        activeAppPollTask?.cancel()
        activeAppPollTask = nil
    }

    private func handleMouseDragged(location: NSPoint) {
        guard dragShelfEnabledProvider() else { return }
        let pasteboard = NSPasteboard(name: .drag)
        let draggingFiles = pasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        guard draggingFiles else { return }

        let zone = triggerZoneProvider().insetBy(dx: -70, dy: -36)
        let nearTop = zone.contains(location)

        if nearTop && !isDraggingInZone {
            isDraggingInZone = true
            onDragNearNotchEntered?()
        } else if !nearTop && isDraggingInZone && !activeExpandedZoneProvider().contains(location) {
            isDraggingInZone = false
            onDragNearNotchExited?()
        }
    }

    private func handleMouseUp() {
        if isDraggingInZone {
            isDraggingInZone = false
            if isDragTargetProvider() {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    guard let self, self.isDragTargetProvider() else { return }
                    self.onDragNearNotchExited?()
                }
            }
        }
    }

    // MARK: - Carbon Global Hotkey (Option + Space)

    private func registerGlobalHotkey() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return noErr }
                let id = hotKeyID.id
                let monitor = Unmanaged<GlobalInteractionMonitor>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    switch id {
                    case 1:
                        monitor.onHotkeyTriggered?()
                    case 2:
                        monitor.onAreaScreenshotHotkey?()
                    case 3:
                        monitor.onFullScreenshotHotkey?()
                    default:
                        break
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        let signature = OSType(0x444E5449) // 'DNTI'
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(optionKey),
            EventHotKeyID(signature: signature, id: 1),
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        RegisterEventHotKey(
            UInt32(kVK_ANSI_S),
            UInt32(cmdKey | shiftKey),
            EventHotKeyID(signature: signature, id: 2),
            GetApplicationEventTarget(),
            0,
            &areaShotHotKeyRef
        )
        RegisterEventHotKey(
            UInt32(kVK_ANSI_F),
            UInt32(cmdKey | shiftKey),
            EventHotKeyID(signature: signature, id: 3),
            GetApplicationEventTarget(),
            0,
            &fullShotHotKeyRef
        )
    }

    private func unregisterGlobalHotkey() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let ref = areaShotHotKeyRef {
            UnregisterEventHotKey(ref)
            areaShotHotKeyRef = nil
        }
        if let ref = fullShotHotKeyRef {
            UnregisterEventHotKey(ref)
            fullShotHotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}
