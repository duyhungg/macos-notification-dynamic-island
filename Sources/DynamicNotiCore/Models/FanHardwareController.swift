import Foundation

/// Minimal AppleSMC access needed to drive fans; lets the control logic be tested without hardware.
public protocol SMCKeyAccess: AnyObject {
    func hasKey(_ key: String) -> Bool
    func readDouble(key: String) -> Double?
    func writeDouble(key: String, value: Double) -> Bool
}

public enum FanControlFailure: Error, Equatable, Sendable {
    case noFans
    case manualModeRejected
    case targetRejected

    public var message: String {
        switch self {
        case .noFans:
            return "This Mac has no controllable fans (MacBook Air is fanless)"
        case .manualModeRejected:
            return "macOS did not release fan control. Fans stay on Auto."
        case .targetRejected:
            return "Fan speed was rejected by this Mac's SMC. Fans stay on Auto."
        }
    }
}

/// Fan control across Mac generations:
/// - Intel: `FS! ` force bitmask and/or `F0Md`
/// - M1: `F0Md` accepts manual mode directly
/// - M3/M4: `F0Md` is locked by thermalmonitord until `Ftst` = 1 (takes ~3-7s)
/// - M5: the mode key is lowercase `F0md`, `Ftst` does not exist, and manual mode is accepted directly
public final class FanHardwareController {
    private let smc: any SMCKeyAccess
    private let sleep: (TimeInterval) -> Void
    private var modeKeys: [Int: String] = [:]

    private static let unlockPollInterval: TimeInterval = 0.25

    public init(
        smc: any SMCKeyAccess,
        sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) {
        self.smc = smc
        self.sleep = sleep
    }

    public func fans() -> [FanMetrics] {
        let count = min(max(Int((smc.readDouble(key: "FNum") ?? 0).rounded()), 0), 8)
        return (0..<count).map { idx in
            FanMetrics(
                index: idx,
                currentRPM: Int((smc.readDouble(key: "F\(idx)Ac") ?? 0).rounded()),
                minRPM: Int((smc.readDouble(key: "F\(idx)Mn") ?? 1200).rounded()),
                maxRPM: Int((smc.readDouble(key: "F\(idx)Mx") ?? 6000).rounded())
            )
        }
    }

    /// Puts the selected fans (all when `fanIndex` is nil, negative, or unknown) in manual mode at `targetRPM`.
    /// Succeeds only once the SMC confirms manual mode, so callers never report control they do not have.
    public func apply(
        fanIndex: Int? = nil,
        unlockTimeout: TimeInterval,
        targetRPM: (FanMetrics) -> Int
    ) -> Result<Void, FanControlFailure> {
        let allFans = fans()
        guard !allFans.isEmpty else { return .failure(.noFans) }
        let selected = allFans.filter { $0.index == fanIndex }
        let targets = selected.isEmpty ? allFans : selected

        if smc.hasKey("FS! ") {
            let mask = targets.reduce(UInt16(0)) { $0 | (1 << UInt16($1.index)) }
            _ = smc.writeDouble(key: "FS! ", value: Double(mask))
        }

        if !requestManualMode(targets) {
            guard smc.hasKey("Ftst") else { return .failure(.manualModeRejected) }
            _ = smc.writeDouble(key: "Ftst", value: 1)
            var waited: TimeInterval = 0
            var unlocked = false
            while !unlocked, waited < unlockTimeout {
                sleep(Self.unlockPollInterval)
                waited += Self.unlockPollInterval
                unlocked = requestManualMode(targets)
            }
            guard unlocked else { return .failure(.manualModeRejected) }
        }

        for fan in targets {
            let rpm = FanCurveCalculator.clampedRPM(targetRPM(fan), minRPM: fan.minRPM, maxRPM: fan.maxRPM)
            guard writeWithRetry(key: "F\(fan.index)Tg", value: Double(rpm)) else {
                return .failure(.targetRejected)
            }
        }
        return .success(())
    }

    /// Hands every fan back to macOS.
    public func setAuto() -> Result<Void, FanControlFailure> {
        let allFans = fans()
        guard !allFans.isEmpty else { return .failure(.noFans) }

        let hasForceMask = smc.hasKey("FS! ")
        for fan in allFans {
            guard let key = modeKey(for: fan.index) else { continue }
            // Already automatic (0) or system-managed (3): leave it alone
            guard isManual(fan.index) else { continue }
            _ = writeWithRetry(key: key, value: 0)
            if !hasForceMask {
                _ = smc.writeDouble(key: "F\(fan.index)Tg", value: 0)
            }
        }
        if hasForceMask {
            _ = writeWithRetry(key: "FS! ", value: 0)
        }
        // Last, so thermalmonitord reclaims fans that are already released
        if smc.hasKey("Ftst") {
            _ = writeWithRetry(key: "Ftst", value: 0)
        }
        return allFans.contains { isManual($0.index) } ? .failure(.manualModeRejected) : .success(())
    }

    // MARK: - Mode Key

    private func modeKey(for index: Int) -> String? {
        if let known = modeKeys[index] { return known }
        let key = ["F\(index)Md", "F\(index)md"].first { smc.hasKey($0) }
        modeKeys[index] = key
        return key
    }

    private func isManual(_ index: Int) -> Bool {
        if let key = modeKey(for: index) {
            return Int((smc.readDouble(key: key) ?? 0).rounded()) == 1
        }
        let mask = UInt16(max(0, min(Double(UInt16.max), smc.readDouble(key: "FS! ") ?? 0)))
        return mask & (1 << UInt16(index)) != 0
    }

    private func requestManualMode(_ fans: [FanMetrics]) -> Bool {
        for fan in fans {
            if let key = modeKey(for: fan.index), !isManual(fan.index) {
                _ = smc.writeDouble(key: key, value: 1)
            }
        }
        return fans.allSatisfy { isManual($0.index) }
    }

    private func writeWithRetry(key: String, value: Double) -> Bool {
        for attempt in 0..<10 {
            if attempt > 0 { sleep(0.05) }
            if smc.writeDouble(key: key, value: value) { return true }
        }
        return false
    }
}
