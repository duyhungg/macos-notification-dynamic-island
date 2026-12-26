import ApplicationServices
import DynamicNotiCore
import Foundation

/// Takes over the keyboard's volume keys so macOS does not show its own volume display.
/// Keys it does not take, and all keys without Accessibility permission, reach macOS as usual.
@MainActor
public final class VolumeKeyInterceptor {
    /// Fired for every press and repeat: `(key, fine)`
    public var onKeyPressed: ((VolumeKeyEvent.Key, Bool) -> Void)?

    private let lock = NSLock()
    private nonisolated(unsafe) var interceptedKeys: Set<VolumeKeyEvent.Key> = []
    private nonisolated(unsafe) var heldKeys: Set<VolumeKeyEvent.Key> = []
    private nonisolated(unsafe) var eventTap: CFMachPort?
    private nonisolated(unsafe) var tapRunLoop: CFRunLoop?
    private var installTask: Task<Void, Never>?

    private nonisolated static let systemDefinedEventType: UInt32 = 14 // NX_SYSDEFINED
    // Read directly: building an NSEvent from a Caps Lock event asserts off the main thread
    private nonisolated static let subtypeField = CGEventField(rawValue: 99)!
    private nonisolated static let data1Field = CGEventField(rawValue: 149)!

    public init() {}

    /// Waits for Accessibility permission if it is missing.
    public func start() {
        guard eventTap == nil, installTask == nil else { return }
        installTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.installTap() { break }
                try? await Task.sleep(for: .seconds(2), tolerance: .seconds(1))
            }
            if !Task.isCancelled { self?.installTask = nil }
        }
    }

    public func stop() {
        installTask?.cancel()
        installTask = nil
        lock.lock()
        let tap = eventTap
        let runLoop = tapRunLoop
        eventTap = nil
        tapRunLoop = nil
        heldKeys.removeAll()
        lock.unlock()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
        }
    }

    public func setInterceptedKeys(_ keys: Set<VolumeKeyEvent.Key>) {
        lock.lock()
        interceptedKeys = keys
        lock.unlock()
    }

    private func installTap() -> Bool {
        guard AXIsProcessTrusted(),
              let tap = CGEvent.tapCreate(
                  tap: .cgSessionEventTap,
                  place: .headInsertEventTap,
                  options: .defaultTap,
                  eventsOfInterest: 1 << CGEventMask(Self.systemDefinedEventType),
                  callback: Self.tapCallback,
                  userInfo: Unmanaged.passUnretained(self).toOpaque()
              ) else { return false }

        lock.lock()
        eventTap = tap
        lock.unlock()

        // On its own thread, so a busy main thread never delays the keys
        let thread = Thread { [weak self] in
            guard let self, let runLoop = CFRunLoopGetCurrent() else { return }
            self.lock.lock()
            let activeTap = self.eventTap
            if activeTap != nil { self.tapRunLoop = runLoop }
            self.lock.unlock()
            guard let tap = activeTap else { return }

            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "com.duyhung.notchspace.volumekeys"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    private nonisolated static let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let interceptor = Unmanaged<VolumeKeyInterceptor>.fromOpaque(userInfo).takeUnretainedValue()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            interceptor.lock.lock()
            let tap = interceptor.eventTap
            interceptor.lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == systemDefinedEventType,
              let keyEvent = VolumeKeyEvent(
                  subtype: event.getIntegerValueField(subtypeField),
                  data1: event.getIntegerValueField(data1Field)
              ) else { return Unmanaged.passUnretained(event) }
        return interceptor.takes(keyEvent, flags: event.flags) ? nil : Unmanaged.passUnretained(event)
    }

    nonisolated func takes(_ event: VolumeKeyEvent, flags: CGEventFlags) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        // A release goes wherever its press went
        guard event.isDown else { return heldKeys.remove(event.key) != nil }

        let hasOption = flags.contains(.maskAlternate)
        let hasShift = flags.contains(.maskShift)
        // ⌥ alone opens Sound settings
        guard interceptedKeys.contains(event.key), !hasOption || hasShift else {
            heldKeys.remove(event.key)
            return false
        }
        heldKeys.insert(event.key)

        // Holding Mute must not switch it back and forth
        if event.key != .mute || !event.isRepeat {
            Task { @MainActor [weak self] in
                self?.onKeyPressed?(event.key, hasOption && hasShift)
            }
        }
        return true
    }
}
