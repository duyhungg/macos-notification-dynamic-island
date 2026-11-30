import Foundation
import IOBluetooth

/// Listens for Bluetooth device connections (AirPods, headphones, peripherals)
/// and delivers instant Dynamic Island connection banners.
@MainActor
public final class BluetoothService: NSObject {
    public var onDeviceConnected: ((String, String, Int?) -> Void)?

    private var notificationRef: IOBluetoothUserNotification?

    public override init() {
        super.init()
    }

    public func start() {
        stop()
        notificationRef = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleDeviceConnected(_:device:))
        )
    }

    public func stop() {
        notificationRef?.unregister()
        notificationRef = nil
    }

    @objc nonisolated private func handleDeviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? "Bluetooth Device"
        let symbol = Self.symbol(for: name)
        let address = device.addressString ?? ""

        Task.detached(priority: .utility) {
            let battery = Self.lookupBatteryPercentage(deviceName: name, address: address)
            await MainActor.run { [weak self] in
                self?.onDeviceConnected?(name, symbol, battery)
            }
        }
    }

    private nonisolated static func symbol(for name: String) -> String {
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

    /// Reads optional Bluetooth battery metadata from AppleDeviceManagementHIDEventService via `ioreg`.
    private nonisolated static func lookupBatteryPercentage(deviceName: String, address: String) -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = ["-r", "-k", "BatteryPercent"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard let output = String(data: data, encoding: .utf8) else { return nil }

            let blocks = output.components(separatedBy: "+-o ")
            let normalizedAddr = address.lowercased().replacingOccurrences(of: "-", with: ":")
            for block in blocks {
                let lower = block.lowercased()
                let matchesName = !deviceName.isEmpty && lower.contains(deviceName.lowercased())
                let matchesAddr = !normalizedAddr.isEmpty && lower.contains(normalizedAddr)
                guard matchesName || matchesAddr else { continue }

                if let range = block.range(of: "\"BatteryPercent\" = ") {
                    let after = block[range.upperBound...]
                    let digits = after.prefix { $0.isNumber }
                    if let pct = Int(digits) {
                        return min(max(pct, 0), 100)
                    }
                }
            }
        } catch {
            return nil
        }
        return nil
    }
}
