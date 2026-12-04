import CoreGraphics
import Foundation

/// Event-driven Display Brightness observer using macOS DisplayServices
/// (zero polling, zero Accessibility permission required).
@MainActor
public final class DisplayBrightnessService {
    public var onBrightnessChanged: ((Double) -> Void)?
    public private(set) var currentBrightness: Double = 0.7

    private let bridge = DisplayServicesBridge()
    private var observedDisplayID: CGDirectDisplayID = 0
    private var isStarted = false
    private var hasPrimed = false

    public init() {}

    public func start() {
        guard !isStarted else { return }
        guard let displayID = Self.builtInDisplayID() ?? Self.mainDisplayIDIfAvailable() else {
            return
        }

        if let initial = bridge.getBrightness(displayID: displayID) {
            currentBrightness = initial
            hasPrimed = true
        }

        let observerPtr = Unmanaged.passUnretained(self).toOpaque()
        let ok = bridge.register(displayID: displayID, observer: observerPtr, callback: Self.brightnessChangedCallback)

        if ok {
            observedDisplayID = displayID
            isStarted = true
        }
    }

    private nonisolated static let brightnessChangedCallback: @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?) -> Void = { obs, _ in
        guard let obs else { return }
        let service = Unmanaged<DisplayBrightnessService>.fromOpaque(obs).takeUnretainedValue()
        Task { @MainActor [weak service] in
            service?.readAndEmitBrightness()
        }
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        let observerPtr = Unmanaged.passUnretained(self).toOpaque()
        bridge.unregister(displayID: observedDisplayID, observer: observerPtr)
        observedDisplayID = 0
    }

    private func readAndEmitBrightness() {
        guard observedDisplayID != 0,
              let val = bridge.getBrightness(displayID: observedDisplayID) else {
            return
        }
        let changed = abs(val - currentBrightness) > 0.004
        currentBrightness = val
        if hasPrimed && changed {
            onBrightnessChanged?(val)
        } else {
            hasPrimed = true
        }
    }

    private static func builtInDisplayID() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 8)
        guard CGGetOnlineDisplayList(8, &displays, &count) == .success else { return nil }
        for i in 0..<Int(count) {
            if CGDisplayIsBuiltin(displays[i]) != 0 {
                return displays[i]
            }
        }
        return nil
    }

    private static func mainDisplayIDIfAvailable() -> CGDirectDisplayID? {
        let id = CGMainDisplayID()
        return id != 0 ? id : nil
    }
}

private final class DisplayServicesBridge: @unchecked Sendable {
    typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias RegCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?) -> Void
    typealias RegFn = @convention(c) (CGDirectDisplayID, UnsafeMutableRawPointer?, RegCallback) -> Int32
    typealias UnregFn = @convention(c) (CGDirectDisplayID, UnsafeMutableRawPointer?) -> Int32

    private let handle: UnsafeMutableRawPointer?
    private let getFn: GetFn?
    private let regFn: RegFn?
    private let unregFn: UnregFn?

    init() {
        let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        self.handle = h
        self.getFn = h.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetFn.self) }
        self.regFn = h.flatMap { dlsym($0, "DisplayServicesRegisterForBrightnessChangeNotifications") }.map { unsafeBitCast($0, to: RegFn.self) }
        self.unregFn = h.flatMap { dlsym($0, "DisplayServicesUnregisterForBrightnessChangeNotifications") }.map { unsafeBitCast($0, to: UnregFn.self) }
    }

    func getBrightness(displayID: CGDirectDisplayID) -> Double? {
        guard let getFn else { return nil }
        var level: Float = -1
        let status = getFn(displayID, &level)
        guard status == 0, level >= 0, level <= 1.0 else { return nil }
        return Double(level)
    }

    func register(
        displayID: CGDirectDisplayID,
        observer: UnsafeMutableRawPointer,
        callback: @escaping @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?) -> Void
    ) -> Bool {
        guard let regFn else { return false }
        return regFn(displayID, observer, callback) == 0
    }

    func unregister(displayID: CGDirectDisplayID, observer: UnsafeMutableRawPointer) {
        _ = unregFn?(displayID, observer)
    }
}
