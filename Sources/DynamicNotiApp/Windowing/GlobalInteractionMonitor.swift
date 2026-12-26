import AppKit
import Carbon
import DynamicNotiCore
import Foundation

/// Monitors mouse hover dwell near the notch, file drags approaching the top edge,
/// Escape dismissal, and the global Carbon hotkey (⌥Space by default) with zero Accessibility requirement.
/// Handles BOTH inactive-app state (via global monitor) and active-app state (e.g., right after
/// granting Calendar/Camera TCC permissions or closing Settings, via tracking area + active-state poll).
@MainActor
public final class GlobalInteractionMonitor {
    public var onHoverDwell: (() -> Void)?
    public var onHoverExit: (() -> Void)?
    public var onDragNearNotchEntered: (() -> Void)?
    public var onDragNearNotchExited: (() -> Void)?
    public var onHotkeyTriggered: (() -> Void)?
    public var onClipboardHotkeyTriggered: (() -> Void)?
    public var onCodesHotkeyTriggered: (() -> Void)?
    public var onEscapePressed: (() -> Void)?
    /// Sees keys typed into the island first; returns true when it used the key.
    public var onKeyDown: ((NSEvent) -> Bool)?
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

    private nonisolated static let hotKeySignature = OSType(0x444E_5449) // 'DNTI'
    /// The shortcut that opens and closes the island; `nil` while Settings records a new one.
    public var hotKey: HotKeyCombo? = .optionSpace {
        didSet {
            guard hotKey != oldValue, eventHandlerRef != nil else { return }
            unregisterGlobalHotkey()
            registerGlobalHotkey()
        }
    }
    /// The shortcut that opens the clipboard list; `nil` while it is switched off or Settings records a new one.
    public var clipboardHotKey: HotKeyCombo? {
        didSet {
            guard clipboardHotKey != oldValue, eventHandlerRef != nil else { return }
            unregisterGlobalHotkey()
            registerGlobalHotkey()
        }
    }
    /// `nil` while verification codes are off.
    public var codesHotKey: HotKeyCombo? {
        didSet {
            guard codesHotKey != oldValue, eventHandlerRef != nil else { return }
            unregisterGlobalHotkey()
            registerGlobalHotkey()
        }
    }
    /// False when macOS refused the shortcut, usually because another app already owns it.
    public private(set) var isHotKeyRegistered = false
    public private(set) var isClipboardHotKeyRegistered = false
    public private(set) var isCodesHotKeyRegistered = false
    private var hotKeyRef: EventHotKeyRef?
    private var clipboardHotKeyRef: EventHotKeyRef?
    private var codesHotKeyRef: EventHotKeyRef?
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
            } else if self?.onKeyDown?(event) == true {
                return nil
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

    // MARK: - Carbon Global Hotkey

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
                // Other hotkeys (e.g. the Telex ⌃Space fallback) share this event target: let their handlers run.
                guard status == noErr,
                      hotKeyID.signature == GlobalInteractionMonitor.hotKeySignature,
                      (1...3).contains(hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                let monitor = Unmanaged<GlobalInteractionMonitor>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    switch id {
                    case 2: monitor.onClipboardHotkeyTriggered?()
                    case 3: monitor.onCodesHotkeyTriggered?()
                    default: monitor.onHotkeyTriggered?()
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        hotKeyRef = register(hotKey, id: 1)
        isHotKeyRegistered = hotKeyRef != nil
        clipboardHotKeyRef = register(clipboardHotKey, id: 2)
        isClipboardHotKeyRegistered = clipboardHotKeyRef != nil
        codesHotKeyRef = register(codesHotKey, id: 3)
        isCodesHotKeyRegistered = codesHotKeyRef != nil
    }

    private func register(_ combo: HotKeyCombo?, id: UInt32) -> EventHotKeyRef? {
        guard let combo else { return nil }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode),
            combo.carbonModifiers,
            EventHotKeyID(signature: Self.hotKeySignature, id: id),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        return status == noErr ? ref : nil
    }

    private func unregisterGlobalHotkey() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let ref = clipboardHotKeyRef {
            UnregisterEventHotKey(ref)
            clipboardHotKeyRef = nil
        }
        if let ref = codesHotKeyRef {
            UnregisterEventHotKey(ref)
            codesHotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}
