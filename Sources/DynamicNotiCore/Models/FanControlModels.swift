import Foundation

public enum FanControlConstants {
    public static let helperLabel = "com.duyhung.dynamicnoti.fanhelper"
    public static let helperInstallPath = "/Library/PrivilegedHelperTools/com.duyhung.dynamicnoti.fanhelper"
    public static let launchDaemonPlistPath = "/Library/LaunchDaemons/com.duyhung.dynamicnoti.fanhelper.plist"
    public static let socketPath = "/var/run/com.duyhung.dynamicnoti.fanhelper.sock"
    public static let watchdogTimeoutSeconds: TimeInterval = 15.0
    public static let emergencyOverheatTempC: Double = 95.0
    /// Bump whenever the helper changes: updating the app does not replace the installed root daemon.
    public static let helperVersion = 3
}

public enum FanControlMode: Sendable, Equatable, Codable {
    case auto
    case fullBlast
    case constantRPM(Int)
    case sensorCurve(minTempC: Double, maxTempC: Double)

    public var isManual: Bool {
        if case .auto = self { return false }
        return true
    }

    public var shortLabel: String {
        switch self {
        case .auto:
            return "Auto"
        case .fullBlast:
            return "MAX"
        case .constantRPM(let rpm):
            return FanMetrics.formatCompactRPM(rpm)
        case .sensorCurve:
            return "Curve"
        }
    }

    public var displayTitle: String {
        switch self {
        case .auto:
            return "Auto (macOS)"
        case .fullBlast:
            return "Full Blast (Max RPM)"
        case .constantRPM(let rpm):
            return "Constant \(rpm) RPM"
        case .sensorCurve(let minT, let maxT):
            return "Sensor Curve (\(Int(minT))°–\(Int(maxT))°C)"
        }
    }
}

public struct FanControlCommand: Sendable, Equatable, Codable {
    public enum Action: String, Sendable, Codable {
        case ping
        case heartbeat
        case setAuto
        case setFullBlast
        case setConstantRPM
        case setSensorCurve
    }

    public var action: Action
    public var fanIndex: Int?
    public var rpm: Int?
    public var minTempC: Double?
    public var maxTempC: Double?

    public init(
        action: Action,
        fanIndex: Int? = nil,
        rpm: Int? = nil,
        minTempC: Double? = nil,
        maxTempC: Double? = nil
    ) {
        self.action = action
        self.fanIndex = fanIndex
        self.rpm = rpm
        self.minTempC = minTempC
        self.maxTempC = maxTempC
    }
}

public struct FanControlResponse: Sendable, Equatable, Codable {
    public var ok: Bool
    public var message: String?
    public var activeMode: FanControlMode?
    public var thermalFailsafeActive: Bool
    /// Absent in replies from helpers older than version 2.
    public var helperVersion: Int?

    public init(
        ok: Bool,
        message: String? = nil,
        activeMode: FanControlMode? = nil,
        thermalFailsafeActive: Bool = false,
        helperVersion: Int? = nil
    ) {
        self.ok = ok
        self.message = message
        self.activeMode = activeMode
        self.thermalFailsafeActive = thermalFailsafeActive
        self.helperVersion = helperVersion
    }
}

/// Pure-Swift AppleSMC binary value encoder for Apple Silicon (`flt `, `ui8 `) and Intel (`fpe2`, `ui16`).
public enum SMCValueEncoder {
    public static func encode(value: Double, type: String) -> [UInt8]? {
        guard value.isFinite else { return nil }
        switch type {
        case "flt ":
            let bits = Float(value).bitPattern
            return [
                UInt8(bits & 0xFF),
                UInt8((bits >> 8) & 0xFF),
                UInt8((bits >> 16) & 0xFF),
                UInt8((bits >> 24) & 0xFF)
            ]
        case "fpe2":
            let scaled = max(0.0, min(Double(UInt16.max), (value * 4.0).rounded()))
            let raw = UInt16(scaled)
            return [
                UInt8((raw >> 8) & 0xFF),
                UInt8(raw & 0xFF)
            ]
        case "ui8 ":
            let clamped = max(0.0, min(Double(UInt8.max), value.rounded()))
            return [UInt8(clamped)]
        case "ui16":
            let clamped = max(0.0, min(Double(UInt16.max), value.rounded()))
            let raw = UInt16(clamped)
            return [
                UInt8((raw >> 8) & 0xFF),
                UInt8(raw & 0xFF)
            ]
        default:
            return nil
        }
    }
}

/// Safe RPM interpolation and thermal failsafe evaluator for sensor-based fan curves.
public enum FanCurveCalculator {
    public static func clampedRPM(_ requested: Int, minRPM: Int, maxRPM: Int) -> Int {
        let lower = max(0, minRPM)
        let upper = max(lower, maxRPM)
        return min(max(requested, lower), upper)
    }

    public static func targetRPM(
        forTempC tempC: Double,
        minTempC: Double,
        maxTempC: Double,
        minRPM: Int,
        maxRPM: Int
    ) -> Int {
        let lowerRPM = max(0, minRPM)
        let upperRPM = max(lowerRPM, maxRPM)
        let safeMinT = min(minTempC, maxTempC - 1.0)
        let safeMaxT = max(maxTempC, safeMinT + 1.0)

        if tempC <= safeMinT { return lowerRPM }
        if tempC >= safeMaxT { return upperRPM }

        let ratio = (tempC - safeMinT) / (safeMaxT - safeMinT)
        let interpolated = Double(lowerRPM) + ratio * Double(upperRPM - lowerRPM)
        return clampedRPM(Int(interpolated.rounded()), minRPM: lowerRPM, maxRPM: upperRPM)
    }

    public static func shouldTriggerEmergencyFailsafe(tempC: Double?) -> Bool {
        guard let tempC, tempC.isFinite else { return false }
        return tempC >= FanControlConstants.emergencyOverheatTempC
    }
}
