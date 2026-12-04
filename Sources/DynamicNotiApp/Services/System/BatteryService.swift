import DynamicNotiCore
import Foundation
import IOKit.ps

/// Event-driven IOKit Power Sources observer.
/// Always keeps `percentage`, `isCharging`, and `isPluggedIn` synced with macOS Menu Bar
/// via `onBatteryStateUpdated`, and emits transient HUD banners via `onBatteryEvent`
/// only on meaningful power transitions (plug/unplug, low power mode, full charge, low battery).
@MainActor
public final class BatteryService {
    public var onBatteryStateUpdated: ((Int, Bool, Bool, Bool) -> Void)?
    public var onBatteryEvent: ((Int, Bool, Bool) -> Void)?

    public private(set) var percentage: Int = 100
    public private(set) var isCharging: Bool = false
    public private(set) var isPluggedIn: Bool = false
    public private(set) var isLowPowerMode: Bool = false
    public private(set) var hasBattery: Bool = false

    private var runLoopSource: CFRunLoopSource?
    private var lowPowerObserver: NSObjectProtocol?
    private var hasPrimed = false
    private var lastAlertedLowLevel: Int = 100

    public init() {}

    public func start() {
        stop()
        readBatteryState(emitHUD: false)
        hasPrimed = true

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource(Self.powerSourceCallback, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }

        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.readBatteryState(emitHUD: true)
            }
        }
    }

    private nonisolated static let powerSourceCallback: IOPowerSourceCallbackType = { ctx in
        guard let ctx else { return }
        let service = Unmanaged<BatteryService>.fromOpaque(ctx).takeUnretainedValue()
        Task { @MainActor [weak service] in
            service?.readBatteryState(emitHUD: true)
        }
    }

    public func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = nil
        }
        if let obs = lowPowerObserver {
            NotificationCenter.default.removeObserver(obs)
            lowPowerObserver = nil
        }
    }

    public func refreshNow() {
        readBatteryState(emitHUD: false)
    }

    private func readBatteryState(emitHUD: Bool) {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return
        }

        for item in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue() as? [String: Any],
                  let type = desc[kIOPSTypeKey as String] as? String,
                  type == kIOPSInternalBatteryType as String else {
                continue
            }

            hasBattery = true
            let current = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 100
            let maxCap = max(1, desc[kIOPSMaxCapacityKey as String] as? Int ?? 100)
            // Match macOS SystemUI Battery calculation (exact percentage when maxCap == 100, floored otherwise)
            let newPercent: Int
            if maxCap == 100 {
                newPercent = min(max(current, 0), 100)
            } else {
                newPercent = min(max(Int(floor(Double(current) / Double(maxCap) * 100.0)), 0), 100)
            }

            let powerSourceState = desc[kIOPSPowerSourceStateKey as String] as? String
            let newPlugged = powerSourceState == (kIOPSACPowerValue as String)
            let newCharging = (desc[kIOPSIsChargingKey as String] as? Bool ?? false) || newPlugged

            let stateChanged = newPercent != percentage
                || newCharging != isCharging
                || newPlugged != isPluggedIn
                || lowPower != isLowPowerMode

            let pluggedChanged = newPlugged != isPluggedIn
            let lowPowerChanged = lowPower != isLowPowerMode
            let hitFull = newPlugged && percentage < 100 && newPercent == 100
            let hitLowThreshold = !newPlugged && (newPercent == 20 || newPercent == 10 || newPercent == 5) && newPercent < lastAlertedLowLevel

            percentage = newPercent
            isPluggedIn = newPlugged
            isCharging = newCharging
            isLowPowerMode = lowPower

            if newPlugged {
                lastAlertedLowLevel = 100
            } else if hitLowThreshold {
                lastAlertedLowLevel = newPercent
            }

            if stateChanged {
                onBatteryStateUpdated?(newPercent, newCharging, newPlugged, lowPower)
            }

            if emitHUD && hasPrimed && (pluggedChanged || lowPowerChanged || hitFull || hitLowThreshold) {
                onBatteryEvent?(newPercent, newCharging, lowPower)
            }
            return
        }
    }
}
