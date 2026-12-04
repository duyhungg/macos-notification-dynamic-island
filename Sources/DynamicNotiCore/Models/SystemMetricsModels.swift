import Foundation

public struct SystemMetricsSnapshot: Sendable, Equatable {
    public var cpuUsagePercent: Double
    public var memoryUsedGB: Double
    public var memoryTotalGB: Double
    public var downloadBytesPerSec: UInt64
    public var uploadBytesPerSec: UInt64

    public init(
        cpuUsagePercent: Double = 0,
        memoryUsedGB: Double = 0,
        memoryTotalGB: Double = 16,
        downloadBytesPerSec: UInt64 = 0,
        uploadBytesPerSec: UInt64 = 0
    ) {
        self.cpuUsagePercent = min(max(cpuUsagePercent, 0), 100)
        self.memoryUsedGB = max(0, memoryUsedGB)
        self.memoryTotalGB = max(1, memoryTotalGB)
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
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
