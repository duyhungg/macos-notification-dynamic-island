import AppKit
@preconcurrency import Carbon
import Foundation

/// Event-driven monitor for macOS Keyboard Input Source switches (e.g., Vietnamese Telex/VNI ↔ English ABC)
/// and Caps Lock key state changes.
@MainActor
public final class KeyboardIndicatorService {
    public var onCapsLockChanged: ((Bool) -> Void)?
    public var onInputSourceChanged: ((String, String, Bool) -> Void)?

    public private(set) var isCapsLockOn: Bool = false
    public private(set) var currentInputName: String = ""
    public private(set) var currentInputShortCode: String = "EN"
    public private(set) var isVietnameseInput: Bool = false

    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var lastInputSourceID: String = ""
    private var isStarted = false

    public init() {}

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        // Prime initial Caps Lock & Input Source silently so launch doesn't spam HUDs
        isCapsLockOn = NSEvent.modifierFlags.contains(.capsLock)
        if let initial = Self.readCurrentInputSource() {
            lastInputSourceID = initial.id
            currentInputName = initial.name
            currentInputShortCode = initial.shortCode
            isVietnameseInput = initial.isVietnamese
        }

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            let caps = event.modifierFlags.contains(.capsLock)
            Task { @MainActor [weak self] in
                self?.handleCapsLockState(caps)
            }
        }

        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            let caps = event.modifierFlags.contains(.capsLock)
            Task { @MainActor [weak self] in
                self?.handleCapsLockState(caps)
            }
            return event
        }

        let center = CFNotificationCenterGetDistributedCenter()
        let observerPtr = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            center,
            observerPtr,
            Self.inputSourceCallback,
            kTISNotifySelectedKeyboardInputSourceChanged,
            nil,
            .deliverImmediately
        )
    }

    private nonisolated static let inputSourceCallback: CFNotificationCallback = { _, observer, _, _, _ in
        guard let observer else { return }
        let service = Unmanaged<KeyboardIndicatorService>.fromOpaque(observer).takeUnretainedValue()
        Task { @MainActor [weak service] in
            service?.handleInputSourceNotification()
        }
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false

        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m); globalFlagsMonitor = nil }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m); localFlagsMonitor = nil }

        let center = CFNotificationCenterGetDistributedCenter()
        let observerPtr = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterRemoveObserver(center, observerPtr, CFNotificationName(kTISNotifySelectedKeyboardInputSourceChanged), nil)
    }

    private func handleCapsLockState(_ caps: Bool) {
        guard caps != isCapsLockOn else { return }
        isCapsLockOn = caps
        onCapsLockChanged?(caps)
    }

    private func handleInputSourceNotification() {
        guard let info = Self.readCurrentInputSource() else { return }
        guard info.id != lastInputSourceID else { return }
        lastInputSourceID = info.id
        currentInputName = info.name
        currentInputShortCode = info.shortCode
        isVietnameseInput = info.isVietnamese
        onInputSourceChanged?(info.name, info.shortCode, info.isVietnamese)
    }

    private static func readCurrentInputSource() -> (id: String, name: String, shortCode: String, isVietnamese: Bool)? {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return nil
        }

        let id = stringProperty(current, key: kTISPropertyInputSourceID) ?? ""
        let name = stringProperty(current, key: kTISPropertyLocalizedName) ?? "Keyboard"
        let lowerID = id.lowercased()
        let lowerName = name.lowercased()

        let isVN = lowerID.contains("vietnamese")
            || lowerName.contains("vietnamese")
            || lowerName.contains("telex")
            || lowerName.contains("vni")
            || lowerID.contains("openkey")
            || lowerID.contains("evkey")

        let shortCode: String
        if isVN {
            if lowerName.contains("vni") {
                shortCode = "VNI"
            } else if lowerName.contains("telex") {
                shortCode = "TELEX"
            } else {
                shortCode = "VN"
            }
        } else if lowerName.contains("abc") || lowerName.contains("u.s.") || lowerID.contains("us") {
            shortCode = "EN"
        } else {
            shortCode = String(name.prefix(4)).uppercased()
        }

        return (id: id, name: name, shortCode: shortCode, isVietnamese: isVN)
    }

    private static func stringProperty(_ source: TISInputSource, key: CFString) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return nil }
        let cfValue = Unmanaged<CFTypeRef>.fromOpaque(ptr).takeUnretainedValue()
        return cfValue as? String
    }
}
