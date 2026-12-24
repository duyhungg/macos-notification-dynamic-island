import Darwin
import DynamicNotiCore
import Foundation
import IOKit

/// Read-only hardware telemetry reader for macOS:
/// - Reads physical fan counts & RPMs (`FNum`, `F0Ac`, `F0Mn`, `F0Mx`, ...) from `AppleSMC` via IOKit.
/// - Reads Apple Silicon (M1/M2/M3/M4) temperatures via dynamically loaded `IOHIDEventSystem`
///   and falls back to `AppleSMC` temperature keys (`Tp*`, `Tg*`, `TC0P`, `TB0T`, etc.).
/// - 100% read-only: requires zero root privileges and is completely safe on both MacBook Pro and fanless MacBook Air.
public final class ThermalAndFanReader: @unchecked Sendable {
    // MARK: - AppleSMC C-Compatible Structs

    private struct SMCKeyDataVers {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    private struct SMCPLimitData {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct SMCKeyInfoData {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        var _pad0: UInt8 = 0
        var _pad1: UInt8 = 0
        var _pad2: UInt8 = 0
    }

    private typealias SMCBytes = (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )

    private struct SMCParamStruct {
        var key: UInt32 = 0
        var vers = SMCKeyDataVers()
        var pLimitData = SMCPLimitData()
        var keyInfo = SMCKeyInfoData()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: SMCBytes = (
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        )
    }

    // MARK: - IOHID Dynamic Symbols (Apple Silicon Thermal Sensors)

    private typealias IOHIDEventSystemClientCreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias IOHIDEventSystemClientSetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias IOHIDEventSystemClientCopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias IOHIDServiceClientCopyPropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias IOHIDServiceClientCopyEventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias IOHIDEventGetFloatValueFn = @convention(c) (AnyObject, Int32) -> Double

    private struct IOHIDFunctions {
        let create: IOHIDEventSystemClientCreateFn
        let setMatching: IOHIDEventSystemClientSetMatchingFn
        let copyServices: IOHIDEventSystemClientCopyServicesFn
        let copyProperty: IOHIDServiceClientCopyPropertyFn
        let copyEvent: IOHIDServiceClientCopyEventFn
        let getFloatValue: IOHIDEventGetFloatValueFn
    }

    private let lock = NSLock()
    private var smcConnection: io_connect_t = 0
    private var smcKeyInfoCache: [UInt32: (size: UInt32, type: String)] = [:]
    private let iohidFunctions: IOHIDFunctions?

    private static let kSMCHandleYPCEvent: UInt32 = 2
    private static let kSMCReadKey: UInt8 = 5
    private static let kSMCGetKeyInfo: UInt8 = 9
    private static let kIOHIDEventTypeTemperature: Int64 = 15
    private static let kIOHIDEventFieldTemperatureLevel: Int32 = 15 << 16

    // Broad set of Apple Silicon (M1/M2/M3/M4) & Intel SMC temperature keys used as fallback/supplement
    private static let smcTemperatureKeys: [(key: String, label: String)] = [
        // M1 / M2 / M4 Performance & SoC cores
        ("Tp01", "Tp01 CPU"), ("Tp05", "Tp05 CPU"), ("Tp09", "Tp09 CPU"),
        ("Tp0D", "Tp0D CPU"), ("Tp0H", "Tp0H CPU"), ("Tp0L", "Tp0L CPU"),
        ("Tp0P", "Tp0P CPU"), ("Tp0T", "Tp0T CPU"), ("Tp0X", "Tp0X CPU"),
        ("Tp0b", "Tp0b CPU"), ("Tp0f", "Tp0f CPU"), ("Tp0j", "Tp0j CPU"),
        ("Tp1h", "Tp1h CPU"), ("Tp1t", "Tp1t CPU"), ("Tp1p", "Tp1p CPU"), ("Tp1l", "Tp1l CPU"),
        // M3 / M4 Efficiency & Performance cores
        ("Te05", "Te05 CPU"), ("Te09", "Te09 CPU"), ("Te0H", "Te0H CPU"),
        ("Te0L", "Te0L CPU"), ("Te0P", "Te0P CPU"), ("Te0S", "Te0S CPU"),
        ("Tf04", "Tf04 CPU"), ("Tf09", "Tf09 CPU"), ("Tf0A", "Tf0A CPU"), ("Tf0B", "Tf0B CPU"),
        // M5 Super & Performance cores
        ("Tp00", "Tp00 CPU"), ("Tp04", "Tp04 CPU"), ("Tp08", "Tp08 CPU"), ("Tp0C", "Tp0C CPU"),
        ("Tp0G", "Tp0G CPU"), ("Tp0K", "Tp0K CPU"), ("Tp0O", "Tp0O CPU"), ("Tp0R", "Tp0R CPU"),
        ("Tp0U", "Tp0U CPU"), ("Tp0a", "Tp0a CPU"), ("Tp0d", "Tp0d CPU"), ("Tp0g", "Tp0g CPU"),
        // Intel CPU fallback
        ("TC0P", "TC0P CPU"), ("TC0D", "TC0D CPU"),
        // M1 / M2 / M3 / M4 & Intel GPU
        ("Tg05", "Tg05 GPU"), ("Tg0D", "Tg0D GPU"), ("Tg0L", "Tg0L GPU"),
        ("Tg0T", "Tg0T GPU"), ("Tg0f", "Tg0f GPU"), ("Tg0j", "Tg0j GPU"),
        ("Tg0U", "Tg0U GPU"), ("Tg0X", "Tg0X GPU"), ("Tg0d", "Tg0d GPU"), ("Tg0g", "Tg0g GPU"),
        ("Tf14", "Tf14 GPU"), ("Tf18", "Tf18 GPU"), ("Tf24", "Tf24 GPU"), ("TG0P", "TG0P GPU"),
        // Battery
        ("TB0T", "TB0T Battery"), ("TB1T", "TB1T Battery"), ("TB2T", "TB2T Battery")
    ]

    public init() {
        self.iohidFunctions = Self.loadIOHIDFunctions()
    }

    deinit {
        lock.lock()
        if smcConnection != 0 {
            IOServiceClose(smcConnection)
            smcConnection = 0
        }
        lock.unlock()
    }

    public func readSnapshot() -> ThermalMetricsSnapshot {
        lock.lock()
        defer { lock.unlock() }

        let fans = readFansLocked()
        var readings = readIOHIDTemperatures()

        if readings.isEmpty {
            readings = readSMCTemperaturesLocked()
        } else {
            // Supplement battery temperature from SMC if IOHID did not expose a battery sensor
            let hasBattery = readings.contains { $0.name.lowercased().contains("battery") }
            if !hasBattery {
                for key in ["TB0T", "TB1T", "TB2T"] {
                    if let temp = readSMCDoubleLocked(key: key), temp >= 5, temp <= 90 {
                        readings.append(ThermalSensorReading(name: "\(key) Battery", celsius: temp))
                        break
                    }
                }
            }
        }

        return ThermalSensorClassifier.buildSnapshot(readings: readings, fans: fans)
    }

    /// Number of fans the SMC reports, or `nil` if the SMC could not be read. MacBook Air has none.
    public func readFanCount() -> Int? {
        lock.lock()
        defer { lock.unlock() }
        if let count = readSMCDoubleLocked(key: "FNum") { return Int(count.rounded()) }
        return ensureSMCConnectionLocked() == nil ? nil : 0
    }

    // MARK: - AppleSMC Reader

    private func ensureSMCConnectionLocked() -> io_connect_t? {
        if smcConnection != 0 {
            return smcConnection
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == KERN_SUCCESS, conn != 0 else { return nil }
        smcConnection = conn
        return conn
    }

    private func readFansLocked() -> [FanMetrics] {
        guard let countDouble = readSMCDoubleLocked(key: "FNum") else {
            return []
        }
        let fanCount = min(max(Int(countDouble.rounded()), 0), 8)
        guard fanCount > 0 else { return [] }

        var fans: [FanMetrics] = []
        for idx in 0..<fanCount {
            let current = Int((readSMCDoubleLocked(key: "F\(idx)Ac") ?? 0).rounded())
            let minRPM = Int((readSMCDoubleLocked(key: "F\(idx)Mn") ?? 0).rounded())
            let maxRPM = Int((readSMCDoubleLocked(key: "F\(idx)Mx") ?? 6000).rounded())
            fans.append(FanMetrics(index: idx, currentRPM: current, minRPM: minRPM, maxRPM: maxRPM))
        }
        return fans
    }

    private func readSMCTemperaturesLocked() -> [ThermalSensorReading] {
        var results: [ThermalSensorReading] = []
        for entry in Self.smcTemperatureKeys {
            if let value = readSMCDoubleLocked(key: entry.key), value >= 5, value <= 125 {
                results.append(ThermalSensorReading(name: entry.label, celsius: value))
            }
        }
        return results
    }

    private func readSMCDoubleLocked(key: String) -> Double? {
        guard let conn = ensureSMCConnectionLocked() else { return nil }
        let code = Self.fourCC(key)
        let structSize = MemoryLayout<SMCParamStruct>.stride

        let info: (size: UInt32, type: String)
        if let cached = smcKeyInfoCache[code] {
            info = cached
        } else {
            var input = SMCParamStruct()
            var output = SMCParamStruct()
            input.key = code
            input.data8 = Self.kSMCGetKeyInfo
            var outSize = structSize

            let kr = IOConnectCallStructMethod(conn, Self.kSMCHandleYPCEvent, &input, structSize, &output, &outSize)
            guard kr == KERN_SUCCESS, output.result == 0, output.keyInfo.dataSize > 0 else {
                return nil
            }
            let parsed = (output.keyInfo.dataSize, Self.fourCCString(output.keyInfo.dataType))
            smcKeyInfoCache[code] = parsed
            info = parsed
        }

        var readInput = SMCParamStruct()
        var readOutput = SMCParamStruct()
        readInput.key = code
        readInput.keyInfo.dataSize = info.size
        readInput.data8 = Self.kSMCReadKey
        var outSize = structSize

        let kr = IOConnectCallStructMethod(conn, Self.kSMCHandleYPCEvent, &readInput, structSize, &readOutput, &outSize)
        guard kr == KERN_SUCCESS, readOutput.result == 0 else { return nil }

        let bytes: [UInt8] = withUnsafeBytes(of: readOutput.bytes) {
            Array($0.prefix(Int(info.size)))
        }
        return SMCValueDecoder.decode(type: info.type, bytes: bytes)
    }

    // MARK: - IOHIDEventSystem Thermal Sensors (Apple Silicon)

    private func readIOHIDTemperatures() -> [ThermalSensorReading] {
        guard let fns = iohidFunctions,
              let clientRef = fns.create(kCFAllocatorDefault)?.takeRetainedValue() else {
            return []
        }

        let matching: [String: Int] = [
            "PrimaryUsagePage": 0xFF00,
            "PrimaryUsage": 0x0005
        ]
        _ = fns.setMatching(clientRef, matching as CFDictionary)

        guard let cfServices = fns.copyServices(clientRef)?.takeRetainedValue() else {
            return []
        }
        let services = cfServices as [AnyObject]
        var readings: [ThermalSensorReading] = []

        for service in services {
            let name = (fns.copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String)
                ?? "Thermal Sensor"
            guard let event = fns.copyEvent(service, Self.kIOHIDEventTypeTemperature, 0, 0)?.takeRetainedValue() else {
                continue
            }
            let temp = fns.getFloatValue(event, Self.kIOHIDEventFieldTemperatureLevel)
            if temp.isFinite && temp >= 5.0 && temp <= 125.0 {
                readings.append(ThermalSensorReading(name: name, celsius: temp))
            }
        }

        return readings
    }

    private static func loadIOHIDFunctions() -> IOHIDFunctions? {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else {
            return nil
        }

        guard let sCreate = dlsym(handle, "IOHIDEventSystemClientCreate"),
              let sMatch = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
              let sServices = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
              let sProp = dlsym(handle, "IOHIDServiceClientCopyProperty"),
              let sEvent = dlsym(handle, "IOHIDServiceClientCopyEvent"),
              let sFloat = dlsym(handle, "IOHIDEventGetFloatValue") else {
            return nil
        }

        return IOHIDFunctions(
            create: unsafeBitCast(sCreate, to: IOHIDEventSystemClientCreateFn.self),
            setMatching: unsafeBitCast(sMatch, to: IOHIDEventSystemClientSetMatchingFn.self),
            copyServices: unsafeBitCast(sServices, to: IOHIDEventSystemClientCopyServicesFn.self),
            copyProperty: unsafeBitCast(sProp, to: IOHIDServiceClientCopyPropertyFn.self),
            copyEvent: unsafeBitCast(sEvent, to: IOHIDServiceClientCopyEventFn.self),
            getFloatValue: unsafeBitCast(sFloat, to: IOHIDEventGetFloatValueFn.self)
        )
    }

    private static func fourCC(_ s: String) -> UInt32 {
        var res: UInt32 = 0
        for byte in s.utf8.prefix(4) {
            res = (res << 8) | UInt32(byte)
        }
        return res
    }

    private static func fourCCString(_ value: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }
}
