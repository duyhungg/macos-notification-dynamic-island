import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("SystemMetricsModels Tests")
struct SystemMetricsModelsTests {

    @Test("Formats network speeds cleanly in KB/s, MB/s, and compact notch notation")
    func formatsNetworkSpeeds() {
        #expect(SystemMetricsSnapshot.formatSpeed(0) == "0.0 KB/s")
        #expect(SystemMetricsSnapshot.formatSpeed(512 * 1024) == "512 KB/s")
        #expect(SystemMetricsSnapshot.formatSpeed(5 * 1024 * 1024) == "5.0 MB/s")
        #expect(SystemMetricsSnapshot.formatCompactSpeed(450 * 1024) == "450K")
        #expect(SystemMetricsSnapshot.formatCompactSpeed(3 * 1024 * 1024) == "3.0M")
    }

    @Test("Parses AirPods Left/Right/Case and single Bluetooth device batteries from ioreg")
    func parsesBluetoothBatteries() {
        let sampleIOReg = """
        +-o AppleDeviceManagementHIDEventService  <class AppleDeviceManagementHIDEventService>
          {
            "Product" = "AirPods Pro"
            "DeviceAddress" = "aa-bb-cc-dd-ee-ff"
            "BatteryPercentLeft" = 95
            "BatteryPercentRight" = 88
            "BatteryPercentCase" = 72
          }
        +-o AppleDeviceManagementHIDEventService  <class AppleDeviceManagementHIDEventService>
          {
            "Product" = "Magic Mouse"
            "DeviceAddress" = "11-22-33-44-55-66"
            "BatteryPercent" = 64
          }
        """

        let parsed = BluetoothBatteryParser.parseIORegOutput(sampleIOReg)
        #expect(parsed.count == 2)

        let airpods = parsed[0]
        #expect(airpods.name == "AirPods Pro")
        #expect(airpods.symbolName == "airpodspro")
        #expect(airpods.hasIndividualEarbuds == true)
        #expect(airpods.leftBattery == 95)
        #expect(airpods.rightBattery == 88)
        #expect(airpods.caseBattery == 72)
        #expect(airpods.summaryLabel == "L 95% • R 88% • Case 72%")
        #expect(airpods.primaryPercentage == 88)

        let mouse = parsed[1]
        #expect(mouse.name == "Magic Mouse")
        #expect(mouse.symbolName == "computermouse")
        #expect(mouse.singleBattery == 64)
        #expect(mouse.summaryLabel == "64%")

        let matched = BluetoothBatteryParser.matchDevice(in: parsed, name: "AirPods Pro", address: "AA:BB:CC:DD:EE:FF")
        #expect(matched?.caseBattery == 72)
    }
}
