import AppKit
import ApplicationServices
@preconcurrency import Carbon
import DynamicNotiCore
import Foundation

/// Native macOS Vietnamese Telex Input Method Service powered by `CGEventTap` + `VietnameseTelexEngine`.
///
/// Highlights:
/// - Zero underline (`markedText`-free) precomposed NFC Unicode output
/// - Configurable shortcut (`⌃Space` by default) for instant `VN ↔ EN` toggle (intercepted in tap + Carbon hotkey fallback)
/// - OpenKey-style `U+202F` autocomplete selection fix for Chrome, Edge, Safari, Arc, Brave & Spotlight
/// - Micro-paced synthetic key delivery preventing out-of-order characters in Electron apps (Zalo, Slack, VS Code)
/// - Smart Per-App `VN / EN` memory (defaults Terminal & IDEs to `EN`, chat/browsers/docs to `VN`)
/// - Respects macOS Secure Event Input (password fields) and automatically yields if macOS built-in Vietnamese IME is active
@MainActor
public final class VietnameseIMEService {
    /// Fired whenever `VN ↔ EN` mode changes: `(isVietnamese: Bool, triggeredManually: Bool)`
    public var onModeChanged: ((Bool, Bool) -> Void)?
    /// Fired when user tries to enable/toggle Telex without Accessibility permission
    public var onPermissionNeeded: (() -> Void)?
    /// Fired when Telex really starts or stops handling keys
    public var onTapActiveChanged: ((Bool) -> Void)?

    public private(set) var isEnabled: Bool = true
    public private(set) var isVietnameseMode: Bool = true
    public private(set) var isTapActive: Bool = false {
        didSet {
            if isTapActive != oldValue { onTapActiveChanged?(isTapActive) }
        }
    }

    private let lock = NSLock()
    private nonisolated(unsafe) var engine = VietnameseTelexEngine()
    private nonisolated(unsafe) var tapEnabledFlag: Bool = true
    private nonisolated(unsafe) var vietnameseActiveFlag: Bool = true
    private nonisolated(unsafe) var fixAutocompleteFlag: Bool = true
    private nonisolated(unsafe) var toggleHotKey = HotKeyCombo.controlSpace
    private nonisolated(unsafe) var toggleHotKeySuspended = false
    private nonisolated(unsafe) var isComposingPaused = false
    private nonisolated(unsafe) var frontmostBundleID: String = ""
    private nonisolated(unsafe) var swallowedKeyCodes: Set<CGKeyCode> = []
    private nonisolated(unsafe) var lastReplacementTimestampNs: UInt64 = 0

    private nonisolated(unsafe) var eventTap: CFMachPort?
    private nonisolated(unsafe) var tapRunLoop: CFRunLoop?
    private var tapThread: Thread?
    private var languageHotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?
    private var appSwitchObserver: NSObjectProtocol?
    private var permissionPollTask: Task<Void, Never>?

    private var smartPerAppEnabled: Bool = true
    private var perAppModes: [String: Bool] = [:]
    private let perAppStorageKey = "com.duyhung.notchspace.telex.perapp.v1"

    private nonisolated static let ownBundleID = Bundle.main.bundleIdentifier
    private nonisolated static let syntheticEventTag: Int64 = 0x4E53_5458 // 'NSTX'
    private nonisolated static let backspaceKeyCode: CGKeyCode = 51       // kVK_Delete
    /// Valid 7-bit printable macOS keycode (`kVK_ISO_Section = 10`) absent on ANSI keyboards:
    /// prevents collisions with `kVK_ANSI_A` (`0`) and macOS Press-and-Hold during fast rollover typing.
    private nonisolated static let unicodeCarrierKeyCode: CGKeyCode = 10
    private nonisolated(unsafe) static let syntheticSource: CGEventSource? = CGEventSource(stateID: .privateState)

    private nonisolated static let browserAndSpotlightBundles: Set<String> = [
        "com.google.Chrome",
        "com.microsoft.edgemac",
        "com.apple.Safari",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "com.apple.Spotlight",
        "com.raycast.macos"
    ]

    private nonisolated static let electronAndWebBundles: Set<String> = [
        "com.vng.zalo",
        "org.whispersystems.signal-desktop",
        "com.tinyspeck.slackmacgap",
        "com.hnc.Discord",
        "notion.id",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92"
    ]

    private static let defaultEnglishBundles: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty",
        "com.apple.dt.Xcode"
    ]

    public init() {
        if let saved = UserDefaults.standard.dictionary(forKey: perAppStorageKey) as? [String: Bool] {
            perAppModes = saved
        }
    }

    public func configure(from prefs: PreferencesSnapshot) {
        isEnabled = prefs.enableBuiltInTelex
        updateShortcuts(from: prefs)
        smartPerAppEnabled = prefs.telexSmartPerApp

        lock.lock()
        tapEnabledFlag = prefs.enableBuiltInTelex
        engine.modernTonePlacement = prefs.telexModernTone
        engine.autoRestoreEnglish = prefs.telexAutoRestoreEnglish
        fixAutocompleteFlag = prefs.telexFixBrowserAutocomplete
        if !smartPerAppEnabled {
            vietnameseActiveFlag = prefs.telexVietnameseActive
            isVietnameseMode = prefs.telexVietnameseActive
        }
        engine.reset()
        lock.unlock()

        if prefs.enableBuiltInTelex {
            start()
            if !smartPerAppEnabled {
                setVietnameseMode(prefs.telexVietnameseActive, manual: false)
            } else {
                applySmartAppModeForCurrentFrontmost()
            }
        } else {
            stop()
        }
    }

    /// Applies the abbreviation list and the language shortcut without touching the current typing mode.
    public func updateShortcuts(from prefs: PreferencesSnapshot) {
        let table = prefs.enableTextShortcuts ? TextShortcut.table(from: prefs.textShortcuts) : [:]
        lock.lock()
        engine.shortcuts = table
        let hotKeyChanged = toggleHotKey != prefs.languageHotKey
        toggleHotKey = prefs.languageHotKey
        lock.unlock()

        if hotKeyChanged, languageHotKeyRef != nil {
            unregisterLanguageHotKeyFallback()
            registerLanguageHotKeyFallbackIfNeeded()
        }
    }

    /// Leaves letters exactly as typed, for account names and setup keys.
    public func setComposingPaused(_ paused: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard isComposingPaused != paused else { return }
        isComposingPaused = paused
        engine.reset()
    }

    /// Lets Settings record a new shortcut without triggering the current one.
    public func setHotKeySuspended(_ suspended: Bool) {
        lock.lock()
        toggleHotKeySuspended = suspended
        lock.unlock()
        if suspended {
            unregisterLanguageHotKeyFallback()
        } else if isEnabled {
            registerLanguageHotKeyFallbackIfNeeded()
        }
    }

    public func start() {
        updateFrontmostBundle(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")
        registerAppSwitchObserverIfNeeded()
        registerLanguageHotKeyFallbackIfNeeded()

        if installEventTapIfPossible() {
            stopPermissionPoll()
            if isVietnameseMode {
                Self.switchAwayFromSystemVietnameseIMEIfNeeded()
            }
        } else {
            startPermissionPoll()
        }
    }

    public func stop() {
        stopPermissionPoll()
        teardownEventTap()
        unregisterLanguageHotKeyFallback()
        if let obs = appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            appSwitchObserver = nil
        }
        lock.lock()
        engine.reset()
        lock.unlock()
    }

    /// Toggles between Vietnamese Telex (`VN`) and English (`EN`), saving per-app preference when active.
    public func toggleLanguageMode(manual: Bool = true) {
        guard isEnabled else { return }
        if !isTapActive && !installEventTapIfPossible() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            startPermissionPoll()
            onPermissionNeeded?()
            return
        }
        setVietnameseMode(!isVietnameseMode, manual: manual)
    }

    public func setVietnameseMode(_ active: Bool, manual: Bool) {
        isVietnameseMode = active

        lock.lock()
        vietnameseActiveFlag = active
        let bundle = frontmostBundleID
        engine.reset()
        lock.unlock()

        if manual && smartPerAppEnabled && !bundle.isEmpty {
            perAppModes[bundle] = active
            UserDefaults.standard.set(perAppModes, forKey: perAppStorageKey)
        }

        if active && isEnabled {
            Self.switchAwayFromSystemVietnameseIMEIfNeeded()
        }

        onModeChanged?(active, manual)
    }

    // MARK: - Smart Per-App Tracking

    private func registerAppSwitchObserverIfNeeded() {
        guard appSwitchObserver == nil else { return }
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier ?? ""
            Task { @MainActor [weak self] in
                self?.handleFrontmostAppChanged(bundleID)
            }
        }
    }

    private func handleFrontmostAppChanged(_ bundleID: String) {
        updateFrontmostBundle(bundleID)
        guard isEnabled, smartPerAppEnabled, !bundleID.isEmpty else { return }
        // Ignore Notch Space itself when interacting with the panel
        if bundleID == Bundle.main.bundleIdentifier { return }

        let targetVN: Bool
        if let remembered = perAppModes[bundleID] {
            targetVN = remembered
        } else if Self.defaultEnglishBundles.contains(bundleID) {
            targetVN = false
        } else {
            targetVN = true
        }

        if targetVN != isVietnameseMode {
            setVietnameseMode(targetVN, manual: false)
        }
    }

    private func applySmartAppModeForCurrentFrontmost() {
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        updateFrontmostBundle(bundleID)
        if !bundleID.isEmpty && bundleID != Bundle.main.bundleIdentifier {
            if let remembered = perAppModes[bundleID] {
                isVietnameseMode = remembered
            } else if Self.defaultEnglishBundles.contains(bundleID) {
                isVietnameseMode = false
            }
            lock.lock()
            vietnameseActiveFlag = isVietnameseMode
            lock.unlock()
        }
    }

    private func updateFrontmostBundle(_ bundleID: String) {
        lock.lock()
        frontmostBundleID = bundleID
        engine.reset()
        lock.unlock()
    }

    // MARK: - Event Tap Installation & Auto-Activation

    @discardableResult
    private func installEventTapIfPossible() -> Bool {
        if eventTap != nil {
            isTapActive = true
            return true
        }

        guard AXIsProcessTrusted() else {
            isTapActive = false
            return false
        }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.eventTapCallback,
            userInfo: selfPtr
        ) else {
            isTapActive = false
            return false
        }

        self.eventTap = tap

        // Run CGEventTap on a dedicated user-interactive thread so SwiftUI/notch animations
        // on the main thread can NEVER stall the tap or cause macOS to time out and drop a keystroke.
        let thread = Thread { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let activeTap = self.eventTap
            self.lock.unlock()
            guard let activeTap else { return }

            let rl = CFRunLoopGetCurrent()
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, activeTap, 0)
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: activeTap, enable: true)

            self.lock.lock()
            self.tapRunLoop = rl
            self.lock.unlock()

            CFRunLoopRun()

            CFRunLoopRemoveSource(rl, source, .commonModes)
            self.lock.lock()
            self.tapRunLoop = nil
            self.lock.unlock()
        }
        thread.name = "com.duyhung.notchspace.telex.eventtap"
        thread.qualityOfService = .userInteractive
        thread.start()
        self.tapThread = thread

        self.isTapActive = true
        // Once the tap is active, it intercepts the language shortcut directly, so unload Carbon fallback to avoid double-fire
        unregisterLanguageHotKeyFallback()
        return true
    }

    private func teardownEventTap() {
        lock.lock()
        let tap = eventTap
        let rl = tapRunLoop
        eventTap = nil
        tapRunLoop = nil
        lock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl {
            CFRunLoopStop(rl)
        }
        tapThread = nil
        isTapActive = false
    }

    private func startPermissionPoll() {
        guard permissionPollTask == nil else { return }
        permissionPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self, self.isEnabled else { break }
                if self.installEventTapIfPossible() {
                    if self.isVietnameseMode {
                        Self.switchAwayFromSystemVietnameseIMEIfNeeded()
                    }
                    break
                }
            }
            self?.permissionPollTask = nil
        }
    }

    private func stopPermissionPoll() {
        permissionPollTask?.cancel()
        permissionPollTask = nil
    }

    // MARK: - Carbon Fallback for the Language Shortcut (before Accessibility is granted)

    private func registerLanguageHotKeyFallbackIfNeeded() {
        guard eventTap == nil, languageHotKeyRef == nil else { return }
        lock.lock()
        let combo = toggleHotKey
        lock.unlock()

        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return noErr }
                var hkID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard status == noErr, hkID.signature == OSType(0x4E53_494D), hkID.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let service = Unmanaged<VietnameseIMEService>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    service.toggleLanguageMode(manual: true)
                }
                return noErr
            },
            1,
            &spec,
            selfPtr,
            &hotKeyHandlerRef
        )

        RegisterEventHotKey(
            UInt32(combo.keyCode),
            combo.carbonModifiers,
            EventHotKeyID(signature: OSType(0x4E53_494D), id: 1), // 'NSIM'
            GetApplicationEventTarget(),
            0,
            &languageHotKeyRef
        )
    }

    private func unregisterLanguageHotKeyFallback() {
        if let ref = languageHotKeyRef {
            UnregisterEventHotKey(ref)
            languageHotKeyRef = nil
        }
        if let handler = hotKeyHandlerRef {
            RemoveEventHandler(handler)
            hotKeyHandlerRef = nil
        }
    }

    // MARK: - Low-Latency CGEventTap Callback

    private nonisolated static let eventTapCallback: CGEventTapCallBack = { proxy, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let service = Unmanaged<VietnameseIMEService>.fromOpaque(userInfo).takeUnretainedValue()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            service.lock.lock()
            service.engine.reset()
            service.swallowedKeyCodes.removeAll()
            let tap = service.eventTap
            service.lock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // Never intercept synthetic events posted by our own IME
        if event.getIntegerValueField(.eventSourceUserData) == VietnameseIMEService.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        // Swallow matching keyUp for any physical keyDown that our IME replaced/consumed
        if type == .keyUp {
            let upKeyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
            service.lock.lock()
            let wasSwallowed = service.swallowedKeyCodes.remove(upKeyCode) != nil
            service.lock.unlock()
            return wasSwallowed ? nil : Unmanaged.passUnretained(event)
        }

        // Mouse clicks reposition the text cursor -> reset active word buffer
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            service.lock.lock()
            service.engine.reset()
            service.lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        if type == .flagsChanged {
            let flags = event.flags
            if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
                // Keep buffer intact for Shift/CapsLock, reset only when command/option/control shortcuts start
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                // Don't reset yet on pure Control keydown before ⌃Space, reset happens on keyDown anyway
                if keyCode != Int64(kVK_Control) && keyCode != Int64(kVK_RightControl) {
                    service.lock.lock()
                    service.engine.reset()
                    service.lock.unlock()
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        // 1. Check the language toggle shortcut (exact modifiers only)
        let hasCtrl = flags.contains(.maskControl)
        let hasCmd = flags.contains(.maskCommand)
        let hasOpt = flags.contains(.maskAlternate)
        let hasShift = flags.contains(.maskShift)

        let pressed = HotKeyCombo(keyCode: keyCode, control: hasCtrl, option: hasOpt, shift: hasShift, command: hasCmd)
        service.lock.lock()
        let isToggle = pressed == service.toggleHotKey && !service.toggleHotKeySuspended
        service.lock.unlock()

        if isToggle {
            service.lock.lock()
            let enabled = service.tapEnabledFlag
            service.engine.reset()
            if enabled {
                service.swallowedKeyCodes.insert(keyCode)
            }
            service.lock.unlock()

            if enabled {
                // Holding the keys down must not flip the language back and forth
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    Task { @MainActor [weak service] in
                        service?.toggleLanguageMode(manual: true)
                    }
                }
                return nil // Swallow the shortcut cleanly
            }
            return Unmanaged.passUnretained(event)
        }

        // 2. Pass through immediately if IME is disabled, in EN mode, or in a macOS password field
        service.lock.lock()
        let active = service.tapEnabledFlag && service.vietnameseActiveFlag && !service.isComposingPaused
        let fixAutocomplete = service.fixAutocompleteFlag
        let bundleID = service.frontmostBundleID
        service.lock.unlock()

        if !active || IsSecureEventInputEnabled() {
            return Unmanaged.passUnretained(event)
        }

        // 3. Pass through & reset buffer on Command / Control / Option shortcuts
        if hasCmd || hasCtrl || hasOpt {
            service.lock.lock()
            service.engine.reset()
            service.lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        // 4. Backspace (kVK_Delete = 51)
        if keyCode == VietnameseIMEService.backspaceKeyCode {
            service.lock.lock()
            _ = service.engine.processBackspace()
            service.lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        // 5. Space and Return finish a word: expand it first if it is one of the user's abbreviations
        let isReturn = keyCode == CGKeyCode(kVK_Return) || keyCode == CGKeyCode(kVK_ANSI_KeypadEnter)
        if keyCode == CGKeyCode(kVK_Space) || isReturn,
           let (backspaces, expansion) = service.takeExpansion(before: isReturn ? "\n" : " ", keyCode: keyCode) {
            VietnameseIMEService.postReplacement(
                proxy: proxy,
                backspaces: backspaces,
                replacement: isReturn ? expansion : expansion + " ",
                bundleID: bundleID,
                fixAutocomplete: fixAutocomplete
            )
            if isReturn, let source = VietnameseIMEService.syntheticSource {
                VietnameseIMEService.postKeyCode(keyCode, flags: flags, source: source, proxy: proxy)
            }
            return nil
        }

        // 6. Navigation & boundary keys reset the word buffer
        if VietnameseIMEService.isBoundaryKeyCode(keyCode) {
            service.lock.lock()
            service.engine.reset()
            service.lock.unlock()
            return Unmanaged.passUnretained(event)
        }

        // 7. Extract the typed Unicode character from the CGEvent
        guard let typedChar = VietnameseIMEService.extractCharacter(from: event) else {
            return Unmanaged.passUnretained(event)
        }

        if !typedChar.isLetter,
           let (backspaces, expansion) = service.takeExpansion(before: typedChar, keyCode: keyCode) {
            VietnameseIMEService.postReplacement(
                proxy: proxy,
                backspaces: backspaces,
                replacement: expansion + String(typedChar),
                bundleID: bundleID,
                fixAutocomplete: fixAutocomplete
            )
            return nil
        }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        service.lock.lock()
        let action = service.engine.processKey(typedChar)
        let recentSyntheticBurst = (nowNs &- service.lastReplacementTimestampNs) < 140_000_000 // 140ms rollover window
        switch action {
        case .passThrough:
            if recentSyntheticBurst {
                service.swallowedKeyCodes.insert(keyCode)
                service.lastReplacementTimestampNs = nowNs
            }
        case .replace:
            service.swallowedKeyCodes.insert(keyCode)
            service.lastReplacementTimestampNs = nowNs
        }
        service.lock.unlock()

        switch action {
        case .passThrough:
            // During fast rollover typing right after a Telex transform (e.g. 'w' -> 'ư', then 'a' 15ms later),
            // route 'a' through the exact same synthetic event source & pipe so HID and IME events never race!
            if recentSyntheticBurst {
                VietnameseIMEService.postReplacement(
                    proxy: proxy,
                    backspaces: 0,
                    replacement: String(typedChar),
                    bundleID: bundleID,
                    fixAutocomplete: false
                )
                return nil
            }
            return Unmanaged.passUnretained(event)

        case .replace(let backspaces, let replacement):
            VietnameseIMEService.postReplacement(
                proxy: proxy,
                backspaces: backspaces,
                replacement: replacement,
                bundleID: bundleID,
                fixAutocomplete: fixAutocomplete
            )
            return nil // Suppress the raw trigger keystroke
        }
    }

    /// Finishes the current word as an abbreviation, if it is one, and marks the key as handled.
    private nonisolated func takeExpansion(before boundary: Character, keyCode: CGKeyCode) -> (Int, String)? {
        lock.lock()
        defer { lock.unlock() }
        // Not in our own Settings window, where the abbreviations themselves are typed
        guard frontmostBundleID != Self.ownBundleID,
              case .replace(let backspaces, let expansion)? = engine.expandShortcut(before: boundary) else { return nil }
        _ = engine.processKey(boundary)
        swallowedKeyCodes.insert(keyCode)
        lastReplacementTimestampNs = DispatchTime.now().uptimeNanoseconds
        return (backspaces, expansion)
    }

    // MARK: - Atomic Synthetic Key Synthesis (Rollover & Electron Safe)

    private nonisolated static func postReplacement(
        proxy: CGEventTapProxy,
        backspaces: Int,
        replacement: String,
        bundleID: String,
        fixAutocomplete: Bool
    ) {
        guard let src = syntheticSource ?? CGEventSource(stateID: .privateState) else { return }

        let needsAutocompleteFix = fixAutocomplete && backspaces > 0 && browserAndSpotlightBundles.contains(bundleID)

        var totalBackspaces = backspaces

        // OpenKey macOS U+202F trick: neutralizes highlighted inline autocomplete in Chrome/Edge/Safari/Spotlight
        if needsAutocompleteFix {
            postUnicodeChunk([0x202F], source: src, proxy: proxy)
            totalBackspaces += 1
        }

        if totalBackspaces > 0 {
            for _ in 0..<totalBackspaces {
                postKeyCode(backspaceKeyCode, source: src, proxy: proxy)
            }
        }

        if !replacement.isEmpty {
            // Deliver up to 16 UTF-16 code units atomically in a single CGEvent so multi-char
            // replacements like "ửa" or "ào" commit via one atomic insertText:/ImeCommitText call.
            // Longer text is split between characters, never inside an emoji.
            var chunk: [UniChar] = []
            for character in replacement {
                if !chunk.isEmpty, chunk.count + character.utf16.count > 16 {
                    postUnicodeChunk(chunk, source: src, proxy: proxy)
                    chunk = []
                }
                chunk += character.utf16
            }
            postUnicodeChunk(chunk, source: src, proxy: proxy)
        }
    }

    private nonisolated static func postKeyCode(
        _ keyCode: CGKeyCode,
        flags: CGEventFlags = [],
        source: CGEventSource,
        proxy: CGEventTapProxy
    ) {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        up.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        down.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        down.tapPostEvent(proxy)
        up.tapPostEvent(proxy)
    }

    private nonisolated static func postUnicodeChunk(
        _ utf16: [UniChar],
        source: CGEventSource,
        proxy: CGEventTapProxy
    ) {
        guard !utf16.isEmpty,
              let down = CGEvent(keyboardEventSource: source, virtualKey: unicodeCarrierKeyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: unicodeCarrierKeyCode, keyDown: false) else {
            return
        }
        down.flags = []
        up.flags = []
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        up.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        down.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)

        var buffer = utf16
        down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: &buffer)
        up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: &buffer)

        down.tapPostEvent(proxy)
        up.tapPostEvent(proxy)
    }

    private nonisolated static func extractCharacter(from event: CGEvent) -> Character? {
        var length: Int = 0
        var chars = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &chars)
        guard length == 1 else { return nil }
        guard let scalar = UnicodeScalar(chars[0]) else { return nil }
        return Character(scalar)
    }

    private nonisolated static func isBoundaryKeyCode(_ keyCode: CGKeyCode) -> Bool {
        switch Int(keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab, kVK_Space, kVK_Escape,
             kVK_ForwardDelete, kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown:
            return true
        default:
            return false
        }
    }

    /// Automatically switches macOS away from Apple's built-in Vietnamese IME to ABC/U.S. when Notch Space Telex is active,
    /// preventing double-transformation and eliminating Apple's buggy underlined markedText.
    static func switchAwayFromSystemVietnameseIMEIfNeeded() {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        let currentID = stringProp(current, key: kTISPropertyInputSourceID)?.lowercased() ?? ""
        guard currentID.contains("vietnamese") else { return }

        guard let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return
        }
        let preferredASCII = [
            "com.apple.keylayout.ABC",
            "com.apple.keylayout.US",
            "com.apple.keylayout.USInternational-PC"
        ]
        for targetID in preferredASCII {
            if let match = list.first(where: { stringProp($0, key: kTISPropertyInputSourceID) == targetID }) {
                TISSelectInputSource(match)
                return
            }
        }
    }

    private static func stringProp(_ source: TISInputSource, key: CFString) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFTypeRef>.fromOpaque(ptr).takeUnretainedValue() as? String
    }
}
