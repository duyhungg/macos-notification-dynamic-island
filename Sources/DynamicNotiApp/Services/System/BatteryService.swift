import DynamicNotiCore
import Foundation
import IOKit.ps

/// Event-driven IOKit Power Sources observer emitting HUD events when power adapter connects,
/// disconnects, battery reaches 100%, or battery drops into low-power thresholds.
@MainActor
public final class BatteryService {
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
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let service = Unmanaged<BatteryService>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in
                service.readBatteryState(emitHUD: true)
            }
        }, context)?.takeRetainedValue() {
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
            let newPercent = min(max(Int((Double(current) / Double(maxCap) * 100.0).rounded()), 0), 100)
            let powerSourceState = desc[kIOPSPowerSourceStateKey as String] as? String
            let newPlugged = powerSourceState == (kIOPSACPowerValue as String)
            let newCharging = (desc[kIOPSIsChargingKey as String] as? Bool ?? false) || newPlugged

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

            if emitHUD && hasPrimed && (pluggedChanged || lowPowerChanged || hitFull || hitLowThreshold) {
                onBatteryEvent?(newPercent, newCharging, lowPower)
            }
            return
        }
    }
}
