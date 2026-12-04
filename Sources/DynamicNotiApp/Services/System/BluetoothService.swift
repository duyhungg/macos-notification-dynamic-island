import DynamicNotiCore
import Foundation
import IOBluetooth

/// Listens for Bluetooth device connections (AirPods, headphones, peripherals),
/// extracts individual Left / Right / Case battery levels, and provides live connected battery list.
@MainActor
public final class BluetoothService: NSObject {
    public var onDeviceConnected: ((BluetoothBatteryDetails) -> Void)?
    public var onConnectedDevicesUpdated: (([BluetoothBatteryDetails]) -> Void)?

    public private(set) var connectedDevices: [BluetoothBatteryDetails] = []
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
        refreshConnectedBatteries()
    }

    public func stop() {
        notificationRef?.unregister()
        notificationRef = nil
    }

    public func refreshConnectedBatteries() {
        Task { @MainActor [weak self] in
            let devices = await Task.detached(priority: .utility) {
                Self.queryAllBatteryDevices()
            }.value
            guard let self else { return }
            self.connectedDevices = devices
            self.onConnectedDevicesUpdated?(devices)
        }
    }

    @objc nonisolated private func handleDeviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? "Bluetooth Device"
        let symbol = BluetoothBatteryParser.symbol(for: name)
        let address = device.addressString ?? ""

        Task { @MainActor [weak self] in
            let (all, matched) = await Task.detached(priority: .utility) {
                try? await Task.sleep(nanoseconds: 450_000_000)
                let all = Self.queryAllBatteryDevices()
                let matched = BluetoothBatteryParser.matchDevice(in: all, name: name, address: address)
                    ?? BluetoothBatteryDetails(name: name, address: address, symbolName: symbol)
                return (all, matched)
            }.value

            guard let self else { return }
            self.connectedDevices = all
            self.onConnectedDevicesUpdated?(all)
            self.onDeviceConnected?(matched)
        }
    }

    private nonisolated static func queryAllBatteryDevices() -> [BluetoothBatteryDetails] {
        let out1 = runIOReg(arguments: ["-r", "-k", "BatteryPercent"])
        let out2 = runIOReg(arguments: ["-r", "-k", "BatteryPercentLeft"])
        return BluetoothBatteryParser.parseIORegOutput(out1 + "\n" + out2)
    }

    private nonisolated static func runIOReg(arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
