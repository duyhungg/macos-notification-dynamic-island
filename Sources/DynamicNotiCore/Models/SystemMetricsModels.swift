import Foundation

public struct FanMetrics: Sendable, Equatable, Identifiable {
    public let index: Int
    public let currentRPM: Int
    public let minRPM: Int
    public let maxRPM: Int

    public var id: Int { index }

    public init(index: Int, currentRPM: Int, minRPM: Int = 0, maxRPM: Int = 6000) {
        self.index = index
        self.currentRPM = max(0, currentRPM)
        self.minRPM = max(0, minRPM)
        self.maxRPM = max(self.minRPM, maxRPM)
    }

    public var speedRatio: Double {
        guard currentRPM > 0 else { return 0 }
        if maxRPM > minRPM {
            return min(max(Double(currentRPM - minRPM) / Double(maxRPM - minRPM), 0), 1)
        }
        return maxRPM > 0 ? min(max(Double(currentRPM) / Double(maxRPM), 0), 1) : 0
    }

    public static func formatCompactRPM(_ rpm: Int) -> String {
        if rpm <= 0 { return "0" }
        if rpm < 1000 { return "\(rpm)" }
        return String(format: "%.1fK", Double(rpm) / 1000.0)
    }
}

public struct ThermalSensorReading: Sendable, Equatable, Identifiable {
    public let name: String
    public let celsius: Double

    public var id: String { name }

    public init(name: String, celsius: Double) {
        self.name = name
        self.celsius = celsius
    }
}

public enum ThermalAlertLevel: String, Sendable, Equatable {
    case normal
    case warm
    case hot
}

public struct ThermalMetricsSnapshot: Sendable, Equatable {
    public var cpuTempC: Double?
    public var gpuTempC: Double?
    public var batteryTempC: Double?
    public var fans: [FanMetrics]
    public var topSensors: [ThermalSensorReading]

    public init(
        cpuTempC: Double? = nil,
        gpuTempC: Double? = nil,
        batteryTempC: Double? = nil,
        fans: [FanMetrics] = [],
        topSensors: [ThermalSensorReading] = []
    ) {
        self.cpuTempC = cpuTempC
        self.gpuTempC = gpuTempC
        self.batteryTempC = batteryTempC
        self.fans = fans
        self.topSensors = topSensors
    }

    public var peakTempC: Double? {
        [cpuTempC, gpuTempC, topSensors.map(\.celsius).max()].compactMap { $0 }.max()
    }

    public var primaryFanRPM: Int? {
        fans.map(\.currentRPM).max()
    }

    public var hasTelemetry: Bool {
        peakTempC != nil || batteryTempC != nil || !fans.isEmpty
    }

    public var alertLevel: ThermalAlertLevel {
        guard let temp = peakTempC else { return .normal }
        if temp >= 85.0 { return .hot }
        if temp >= 72.0 { return .warm }
        return .normal
    }
}

/// Pure-Swift decoders for AppleSMC binary data formats (Apple Silicon `flt ` + Intel `fpe2`/`sp78`).
public enum SMCValueDecoder {
    public static func decode(type: String, bytes: [UInt8]) -> Double? {
        switch type {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            let val = Double(Float(bitPattern: bits))
            return val.isFinite ? val : nil
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0
        case "ui8 ":
            guard let b = bytes.first else { return nil }
            return Double(b)
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
        case "ui32":
            guard bytes.count >= 4 else { return nil }
            let raw = (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
            return Double(raw)
        default:
            return nil
        }
    }
}

/// Classifies raw IOHIDEventSystem & AppleSMC temperature readings into CPU, GPU, and Battery metrics.
public enum ThermalSensorClassifier {
    public static func buildSnapshot(
        readings: [ThermalSensorReading],
        fans: [FanMetrics]
    ) -> ThermalMetricsSnapshot {
        let valid = readings.filter { $0.celsius.isFinite && $0.celsius >= 5.0 && $0.celsius <= 125.0 }

        var cpuValues: [Double] = []
        var gpuValues: [Double] = []
        var batteryValues: [Double] = []

        for reading in valid {
            let lower = reading.name.lowercased()
            if lower.contains("battery") || lower.hasPrefix("tb") {
                batteryValues.append(reading.celsius)
            } else if lower.contains("gpu") || lower.hasPrefix("tg") {
                gpuValues.append(reading.celsius)
            } else if lower.contains("tdie")
                || lower.contains("pacc")
                || lower.contains("eacc")
                || lower.contains("soc")
                || lower.contains("cpu")
                || lower.hasPrefix("tp")
                || lower.hasPrefix("te")
                || lower.hasPrefix("tf")
                || lower.hasPrefix("tc") {
                cpuValues.append(reading.celsius)
            }
        }

        let cpuTemp = cpuValues.isEmpty ? nil : cpuValues.reduce(0, +) / Double(cpuValues.count)
        let gpuTemp = gpuValues.isEmpty ? nil : gpuValues.reduce(0, +) / Double(gpuValues.count)
        let batteryTemp = batteryValues.isEmpty ? nil : batteryValues.reduce(0, +) / Double(batteryValues.count)

        let top = valid
            .sorted { $0.celsius > $1.celsius }
            .prefix(5)

        return ThermalMetricsSnapshot(
            cpuTempC: cpuTemp,
            gpuTempC: gpuTemp,
            batteryTempC: batteryTemp,
            fans: fans,
            topSensors: Array(top)
        )
    }
}

public struct SystemMetricsSnapshot: Sendable, Equatable {
    public var cpuUsagePercent: Double
    public var memoryUsedGB: Double
    public var memoryTotalGB: Double
    public var downloadBytesPerSec: UInt64
    public var uploadBytesPerSec: UInt64
    public var thermal: ThermalMetricsSnapshot

    public init(
        cpuUsagePercent: Double = 0,
        memoryUsedGB: Double = 0,
        memoryTotalGB: Double = 16,
        downloadBytesPerSec: UInt64 = 0,
        uploadBytesPerSec: UInt64 = 0,
        thermal: ThermalMetricsSnapshot = ThermalMetricsSnapshot()
    ) {
        self.cpuUsagePercent = min(max(cpuUsagePercent, 0), 100)
        self.memoryUsedGB = max(0, memoryUsedGB)
        self.memoryTotalGB = max(1, memoryTotalGB)
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
        self.thermal = thermal
    }

    public var memoryUsageRatio: Double {
        min(max(memoryUsedGB / memoryTotalGB, 0), 1)
    }

    public static func formatSpeed(_ bytesPerSec: UInt64) -> String {
        let kb = Double(bytesPerSec) / 1024.0
        if kb < 10 {
            return String(format: "%.1f KB/s", kb)
        }
        if kb < 1000 {
            return String(format: "%.0f KB/s", kb)
        }
        let mb = kb / 1024.0
        if mb < 100 {
            return String(format: "%.1f MB/s", mb)
        }
        return String(format: "%.0f MB/s", mb)
    }

    public static func formatCompactSpeed(_ bytesPerSec: UInt64) -> String {
        let kb = Double(bytesPerSec) / 1024.0
        if kb < 1000 {
            return "\(Int(kb.rounded()))K"
        }
        let mb = kb / 1024.0
        return String(format: "%.1fM", mb)
    }
}

public struct BluetoothBatteryDetails: Sendable, Equatable, Identifiable {
    public var id: String { "\(name)-\(address)" }
    public let name: String
    public let address: String
    public let symbolName: String
    public let singleBattery: Int?
    public let leftBattery: Int?
    public let rightBattery: Int?
    public let caseBattery: Int?

    public init(
        name: String,
        address: String = "",
        symbolName: String,
        singleBattery: Int? = nil,
        leftBattery: Int? = nil,
        rightBattery: Int? = nil,
        caseBattery: Int? = nil
    ) {
        self.name = name
        self.address = address
        self.symbolName = symbolName
        self.singleBattery = singleBattery
        self.leftBattery = leftBattery
        self.rightBattery = rightBattery
        self.caseBattery = caseBattery
    }

    public var hasIndividualEarbuds: Bool {
        leftBattery != nil || rightBattery != nil
    }

    public var summaryLabel: String {
        var parts: [String] = []
        if let l = leftBattery { parts.append("L \(l)%") }
        if let r = rightBattery { parts.append("R \(r)%") }
        if let c = caseBattery { parts.append("Case \(c)%") }
        if !parts.isEmpty {
            return parts.joined(separator: " • ")
        }
        if let s = singleBattery {
            return "\(s)%"
        }
        return "Connected"
    }

    public var primaryPercentage: Int? {
        if let l = leftBattery, let r = rightBattery {
            return min(l, r)
        }
        return leftBattery ?? rightBattery ?? singleBattery
    }
}

public enum BluetoothBatteryParser {
    public static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("beats") || lower.contains("headphone") || lower.contains("wh-") || lower.contains("qc") {
            return "headphones"
        }
        if lower.contains("keyboard") { return "keyboard" }
        if lower.contains("mouse") { return "computermouse" }
        if lower.contains("trackpad") { return "rectangle.and.hand.point.up.left.filled" }
        if lower.contains("speaker") || lower.contains("homepod") { return "hifispeaker.fill" }
        return "wave.3.right"
    }

    /// Parses `ioreg -r -k BatteryPercent` (and Left/Right/Case keys) output into structured Bluetooth batteries.
    public static func parseIORegOutput(_ output: String) -> [BluetoothBatteryDetails] {
        let blocks = output.components(separatedBy: "+-o ")
        var results: [BluetoothBatteryDetails] = []
        var seenKeys = Set<String>()

        for block in blocks where !block.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let name = extractStringValue(in: block, key: "Product")
                ?? extractStringValue(in: block, key: "DeviceName")
                ?? extractHeaderName(in: block)
                ?? "Bluetooth Device"

            let address = extractStringValue(in: block, key: "DeviceAddress") ?? ""

            let single = extractIntValue(in: block, key: "BatteryPercent")
            let left = extractIntValue(in: block, key: "BatteryPercentLeft")
            let right = extractIntValue(in: block, key: "BatteryPercentRight")
            let casePct = extractIntValue(in: block, key: "BatteryPercentCase")

            guard single != nil || left != nil || right != nil || casePct != nil else {
                continue
            }

            // Skip generic internal trackpad/keyboard entries that lack a friendly Product name unless battery exists
            let dedupKey = address.isEmpty ? name.lowercased() : address.lowercased()
            guard !seenKeys.contains(dedupKey) else { continue }
            seenKeys.insert(dedupKey)

            results.append(BluetoothBatteryDetails(
                name: name,
                address: address,
                symbolName: symbol(for: name),
                singleBattery: single,
                leftBattery: left,
                rightBattery: right,
                caseBattery: casePct
            ))
        }

        return results
    }

    public static func matchDevice(
        in entries: [BluetoothBatteryDetails],
        name: String,
        address: String
    ) -> BluetoothBatteryDetails? {
        let normAddr = address.lowercased().replacingOccurrences(of: "-", with: ":")
        let normName = name.lowercased()

        return entries.first { item in
            let itemAddr = item.address.lowercased().replacingOccurrences(of: "-", with: ":")
            if !normAddr.isEmpty && !itemAddr.isEmpty && itemAddr == normAddr {
                return true
            }
            if !normName.isEmpty && item.name.lowercased().contains(normName) {
                return true
            }
            return false
        }
    }

    private static func extractHeaderName(in block: String) -> String? {
        guard let firstLine = block.split(separator: "\n", maxSplits: 1).first else { return nil }
        let raw = String(firstLine).components(separatedBy: "  <").first?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw, !raw.isEmpty, !raw.hasPrefix("Apple") else { return nil }
        return raw
    }

    private static func extractStringValue(in block: String, key: String) -> String? {
        let token = "\"\(key)\" = \""
        guard let range = block.range(of: token) else { return nil }
        let after = block[range.upperBound...]
        guard let end = after.firstIndex(of: "\"") else { return nil }
        let val = String(after[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        return val.isEmpty ? nil : val
    }

    private static func extractIntValue(in block: String, key: String) -> Int? {
        let token = "\"\(key)\" = "
        guard let range = block.range(of: token) else { return nil }
        let after = block[range.upperBound...]
        let digits = after.prefix { $0.isNumber }
        guard let val = Int(digits), val >= 0, val <= 100 else { return nil }
        return val
    }
}
