import AppKit
import Carbon
import DynamicNotiCore
import Foundation

/// Monitors global mouse hover dwell near the notch, file drags approaching the top edge,
/// Escape dismissal, and the global Carbon hotkey (Option + Space) with zero Accessibility requirement.
@MainActor
public final class GlobalInteractionMonitor {
    public var onHoverDwell: (() -> Void)?
    public var onHoverExit: (() -> Void)?
    public var onDragNearNotchEntered: (() -> Void)?
    public var onDragNearNotchExited: (() -> Void)?
    public var onHotkeyTriggered: (() -> Void)?
    public var onEscapePressed: (() -> Void)?
    public var onScreenCursorChanged: (() -> Void)?

    public var hoverEnabledProvider: () -> Bool = { true }
    public var hoverDwellMsProvider: () -> Int = { 180 }
    public var dragShelfEnabledProvider: () -> Bool = { true }
    public var isExpandedProvider: () -> Bool = { false }
    public var isDragTargetProvider: () -> Bool = { false }
    public var triggerZoneProvider: () -> CGRect = { .zero }
    public var activeExpandedZoneProvider: () -> CGRect = { .zero }

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalDragMonitor: Any?
    private var globalMouseUpMonitor: Any?
    private var localKeyMonitor: Any?

    private var dwellTask: Task<Void, Never>?
    private var exitGraceTask: Task<Void, Never>?
    private var isPointerInZone = false
    private var isDraggingInZone = false
    private var lastDisplayID: UInt32 = 0

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    public init() {}

    public func start() {
        stop()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in
                self?.handleMouseMoved(location: NSEvent.mouseLocation)
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            Task { @MainActor in
                self?.handleMouseMoved(location: NSEvent.mouseLocation)
            }
            return event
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

        registerGlobalHotkey()
    }

    public func stop() {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
        if let m = globalDragMonitor { NSEvent.removeMonitor(m); globalDragMonitor = nil }
        if let m = globalMouseUpMonitor { NSEvent.removeMonitor(m); globalMouseUpMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        dwellTask?.cancel()
        exitGraceTask?.cancel()
        unregisterGlobalHotkey()
    }

    private func handleMouseMoved(location: NSPoint) {
        // Check if cursor switched displays (for Active Screen mode)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }) {
            let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            if displayID != lastDisplayID {
                lastDisplayID = displayID
                onScreenCursorChanged?()
            }
        }

        let expanded = isExpandedProvider()
        let activeZone = expanded ? activeExpandedZoneProvider() : triggerZoneProvider()
        let inside = activeZone.contains(location)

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
                // Delay slightly so performDragOperation fires first if user dropped onto panel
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
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let monitor = Unmanaged<GlobalInteractionMonitor>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    monitor.onHotkeyTriggered?()
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        // Option + Space (kVK_Space = 49, optionKey = 2048)
        let hotKeyID = EventHotKeyID(signature: OSType(0x444E5449), id: 1) // 'DNTI'
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    private func unregisterGlobalHotkey() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}
