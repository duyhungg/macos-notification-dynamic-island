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

    @Test("Decodes AppleSMC binary formats for Apple Silicon flt and Intel fpe2/sp78")
    func decodesSMCBinaryFormats() {
        // Apple Silicon little-endian IEEE 754 float: 2400.0 RPM
        let rpmBits = Float(2400.0).bitPattern
        let fltBytes: [UInt8] = [
            UInt8(rpmBits & 0xFF),
            UInt8((rpmBits >> 8) & 0xFF),
            UInt8((rpmBits >> 16) & 0xFF),
            UInt8((rpmBits >> 24) & 0xFF)
        ]
        #expect(SMCValueDecoder.decode(type: "flt ", bytes: fltBytes) == 2400.0)

        // Intel fpe2: 2000 RPM -> 2000 * 4 = 8000 = 0x1F40
        #expect(SMCValueDecoder.decode(type: "fpe2", bytes: [0x1F, 0x40]) == 2000.0)

        // Intel sp78: 62.5°C -> 62.5 * 256 = 16000 = 0x3E80
        #expect(SMCValueDecoder.decode(type: "sp78", bytes: [0x3E, 0x80]) == 62.5)

        // ui8 fan count
        #expect(SMCValueDecoder.decode(type: "ui8 ", bytes: [2]) == 2.0)
    }

    @Test("Classifies IOHID & SMC sensors into CPU/GPU/Battery and computes alert levels")
    func classifiesThermalSensorsAndFans() {
        let readings = [
            ThermalSensorReading(name: "PMU tdie1", celsius: 64.0),
            ThermalSensorReading(name: "pACC MTR Temp Sensor0", celsius: 68.0),
            ThermalSensorReading(name: "GPU MTR Temp Sensor1", celsius: 58.0),
            ThermalSensorReading(name: "gas gauge battery", celsius: 33.5),
            ThermalSensorReading(name: "Invalid Cold", celsius: -10.0),
            ThermalSensorReading(name: "Invalid Spike", celsius: 240.0)
        ]
        let fans = [
            FanMetrics(index: 0, currentRPM: 2400, minRPM: 1200, maxRPM: 6000)
        ]

        let snapshot = ThermalSensorClassifier.buildSnapshot(readings: readings, fans: fans)
        #expect(snapshot.cpuTempC == 66.0)
        #expect(snapshot.gpuTempC == 58.0)
        #expect(snapshot.batteryTempC == 33.5)
        #expect(snapshot.primaryFanRPM == 2400)
        #expect(snapshot.alertLevel == .normal)
        #expect(fans[0].speedRatio == 0.25)
        #expect(FanMetrics.formatCompactRPM(2450) == "2.5K")

        let hotSnapshot = ThermalMetricsSnapshot(cpuTempC: 88.0, fans: fans)
        #expect(hotSnapshot.alertLevel == .hot)

        let warmSnapshot = ThermalMetricsSnapshot(cpuTempC: 76.0, fans: fans)
        #expect(warmSnapshot.alertLevel == .warm)
    }

    @Test("Encodes AppleSMC values cleanly and round-trips with decoder")
    func encodesSMCValuesRoundTrip() {
        let fltEncoded = SMCValueEncoder.encode(value: 3450.0, type: "flt ")
        #expect(fltEncoded?.count == 4)
        #expect(SMCValueDecoder.decode(type: "flt ", bytes: fltEncoded ?? []) == 3450.0)

        let fpe2Encoded = SMCValueEncoder.encode(value: 2500.0, type: "fpe2")
        #expect(fpe2Encoded?.count == 2)
        #expect(SMCValueDecoder.decode(type: "fpe2", bytes: fpe2Encoded ?? []) == 2500.0)

        let ui8Encoded = SMCValueEncoder.encode(value: 1, type: "ui8 ")
        #expect(ui8Encoded == [1])

        let ui16Encoded = SMCValueEncoder.encode(value: 3, type: "ui16")
        #expect(ui16Encoded == [0x00, 0x03])
    }

    @Test("Computes safe sensor fan curves, RPM clamping, and 95C thermal failsafe")
    func computesFanCurveAndFailsafe() {
        #expect(FanCurveCalculator.clampedRPM(500, minRPM: 1200, maxRPM: 6000) == 1200)
        #expect(FanCurveCalculator.clampedRPM(9000, minRPM: 1200, maxRPM: 6000) == 6000)

        #expect(FanCurveCalculator.targetRPM(forTempC: 45, minTempC: 50, maxTempC: 80, minRPM: 1200, maxRPM: 6000) == 1200)
        #expect(FanCurveCalculator.targetRPM(forTempC: 65, minTempC: 50, maxTempC: 80, minRPM: 1200, maxRPM: 6000) == 3600)
        #expect(FanCurveCalculator.targetRPM(forTempC: 85, minTempC: 50, maxTempC: 80, minRPM: 1200, maxRPM: 6000) == 6000)

        #expect(FanCurveCalculator.shouldTriggerEmergencyFailsafe(tempC: 94.9) == false)
        #expect(FanCurveCalculator.shouldTriggerEmergencyFailsafe(tempC: 95.0) == true)
        #expect(FanCurveCalculator.shouldTriggerEmergencyFailsafe(tempC: nil) == false)
    }

    @Test("Encodes and decodes FanControlCommand and FanControlResponse JSON")
    func roundTripsFanControlIPC() throws {
        let cmd = FanControlCommand(action: .setSensorCurve, minTempC: 50, maxTempC: 80)
        let data = try JSONEncoder().encode(cmd)
        let decoded = try JSONDecoder().decode(FanControlCommand.self, from: data)
        #expect(decoded == cmd)

        let resp = FanControlResponse(ok: true, message: "OK", activeMode: .sensorCurve(minTempC: 50, maxTempC: 80), thermalFailsafeActive: false)
        let rData = try JSONEncoder().encode(resp)
        let rDecoded = try JSONDecoder().decode(FanControlResponse.self, from: rData)
        #expect(rDecoded == resp)
    }
}
