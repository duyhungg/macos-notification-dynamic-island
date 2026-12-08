import Darwin
import DynamicNotiCore
import Foundation
import IOKit

// MARK: - AppleSMC Read/Write Controller (Root Privileged Daemon)

private final class SMCController: @unchecked Sendable {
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

    private var connection: io_connect_t = 0
    private var keyInfoCache: [UInt32: (size: UInt32, type: String)] = [:]
    private let iohidFunctions: IOHIDFunctions?

    private static let kSMCHandleYPCEvent: UInt32 = 2
    private static let kSMCReadKey: UInt8 = 5
    private static let kSMCWriteKey: UInt8 = 6
    private static let kSMCGetKeyInfo: UInt8 = 9
    private static let kIOHIDEventTypeTemperature: Int64 = 15
    private static let kIOHIDEventFieldTemperatureLevel: Int32 = 15 << 16

    init() {
        self.iohidFunctions = Self.loadIOHIDFunctions()
    }

    deinit {
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
    }

    private func ensureConnection() -> io_connect_t? {
        if connection != 0 { return connection }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == KERN_SUCCESS, conn != 0 else { return nil }
        connection = conn
        return conn
    }

    private func keyInfo(for key: String) -> (size: UInt32, type: String)? {
        guard let conn = ensureConnection() else { return nil }
        let code = Self.fourCC(key)
        if let cached = keyInfoCache[code] { return cached }

        var input = SMCParamStruct()
        var output = SMCParamStruct()
        input.key = code
        input.data8 = Self.kSMCGetKeyInfo
        let structSize = MemoryLayout<SMCParamStruct>.stride
        var outSize = structSize

        let kr = IOConnectCallStructMethod(conn, Self.kSMCHandleYPCEvent, &input, structSize, &output, &outSize)
        guard kr == KERN_SUCCESS, output.result == 0, output.keyInfo.dataSize > 0 else {
            return nil
        }

        let info = (output.keyInfo.dataSize, Self.fourCCString(output.keyInfo.dataType))
        keyInfoCache[code] = info
        return info
    }

    func readDouble(key: String) -> Double? {
        guard let conn = ensureConnection(), let info = keyInfo(for: key) else { return nil }
        var input = SMCParamStruct()
        var output = SMCParamStruct()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = info.size
        input.data8 = Self.kSMCReadKey
        let structSize = MemoryLayout<SMCParamStruct>.stride
        var outSize = structSize

        let kr = IOConnectCallStructMethod(conn, Self.kSMCHandleYPCEvent, &input, structSize, &output, &outSize)
        guard kr == KERN_SUCCESS, output.result == 0 else { return nil }

        let bytes: [UInt8] = withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(info.size))) }
        return SMCValueDecoder.decode(type: info.type, bytes: bytes)
    }

    @discardableResult
    func writeDouble(key: String, value: Double) -> Bool {
        guard let conn = ensureConnection(),
              let info = keyInfo(for: key),
              let encoded = SMCValueEncoder.encode(value: value, type: info.type),
              encoded.count <= 32 else {
            return false
        }

        var input = SMCParamStruct()
        var output = SMCParamStruct()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = info.size
        input.data8 = Self.kSMCWriteKey

        withUnsafeMutableBytes(of: &input.bytes) { rawBuf in
            for (idx, byte) in encoded.enumerated() where idx < rawBuf.count {
                rawBuf[idx] = byte
            }
        }

        let structSize = MemoryLayout<SMCParamStruct>.stride
        var outSize = structSize
        let kr = IOConnectCallStructMethod(conn, Self.kSMCHandleYPCEvent, &input, structSize, &output, &outSize)
        return kr == KERN_SUCCESS && output.result == 0
    }

    func readFanBounds() -> [FanMetrics] {
        guard let countVal = readDouble(key: "FNum") else { return [] }
        let count = min(max(Int(countVal.rounded()), 0), 8)
        guard count > 0 else { return [] }

        return (0..<count).map { idx in
            let current = Int((readDouble(key: "F\(idx)Ac") ?? 0).rounded())
            let minRPM = Int((readDouble(key: "F\(idx)Mn") ?? 1200).rounded())
            let maxRPM = Int((readDouble(key: "F\(idx)Mx") ?? 6000).rounded())
            return FanMetrics(index: idx, currentRPM: current, minRPM: minRPM, maxRPM: maxRPM)
        }
    }

    @discardableResult
    func setAuto() -> Bool {
        let fans = readFanBounds()
        guard !fans.isEmpty else { return false }

        var anySuccess = false
        // Disable Apple Silicon thermal test override if present
        if keyInfo(for: "Ftst") != nil {
            _ = writeDouble(key: "Ftst", value: 0)
        }
        // Reset classic Intel force bitmask if present
        if keyInfo(for: "FS! ") != nil {
            if writeDouble(key: "FS! ", value: 0) {
                anySuccess = true
            }
        }
        for fan in fans {
            if writeDouble(key: "F\(fan.index)Md", value: 0) {
                anySuccess = true
            }
        }
        return anySuccess
    }

    @discardableResult
    func setFullBlast() -> Bool {
        let fans = readFanBounds()
        guard !fans.isEmpty else { return false }
        return applyTargets(fans.map { ($0.index, $0.maxRPM) }, allFans: fans)
    }

    @discardableResult
    func setConstantRPM(fanIndex: Int?, rpm: Int) -> Bool {
        let fans = readFanBounds()
        guard !fans.isEmpty else { return false }

        let targets: [(Int, Int)]
        if let idx = fanIndex, idx >= 0, let fan = fans.first(where: { $0.index == idx }) {
            let clamped = FanCurveCalculator.clampedRPM(rpm, minRPM: fan.minRPM, maxRPM: fan.maxRPM)
            targets = [(fan.index, clamped)]
        } else {
            targets = fans.map { fan in
                (fan.index, FanCurveCalculator.clampedRPM(rpm, minRPM: fan.minRPM, maxRPM: fan.maxRPM))
            }
        }
        return applyTargets(targets, allFans: fans)
    }

    @discardableResult
    func applySensorCurve(minTempC: Double, maxTempC: Double, currentTempC: Double) -> Bool {
        let fans = readFanBounds()
        guard !fans.isEmpty else { return false }

        let targets = fans.map { fan in
            let rpm = FanCurveCalculator.targetRPM(
                forTempC: currentTempC,
                minTempC: minTempC,
                maxTempC: maxTempC,
                minRPM: fan.minRPM,
                maxRPM: fan.maxRPM
            )
            return (fan.index, rpm)
        }
        return applyTargets(targets, allFans: fans)
    }

    private func applyTargets(_ targets: [(Int, Int)], allFans: [FanMetrics]) -> Bool {
        // Classic Intel force mask support
        if keyInfo(for: "FS! ") != nil {
            var mask: UInt16 = 0
            for (idx, _) in targets where idx < 16 {
                mask |= (1 << UInt16(idx))
            }
            _ = writeDouble(key: "FS! ", value: Double(mask))
        }

        // Step 1: Try direct manual mode (works immediately on M1/M2 and unlocked M3/M4)
        var lockedInSystemMode = false
        for (idx, _) in targets {
            _ = writeDouble(key: "F\(idx)Md", value: 1)
            let readBack = Int((readDouble(key: "F\(idx)Md") ?? 0).rounded())
            if readBack != 1 {
                lockedInSystemMode = true
            }
        }

        // Step 2: M3/M4 thermalmonitord unlock handshake via Ftst = 1 with retry window (up to 3.0s)
        if lockedInSystemMode, keyInfo(for: "Ftst") != nil {
            _ = writeDouble(key: "Ftst", value: 1)
            for _ in 0..<12 {
                usleep(250_000)
                var allUnlocked = true
                for (idx, _) in targets {
                    _ = writeDouble(key: "F\(idx)Md", value: 1)
                    let modeNow = Int((readDouble(key: "F\(idx)Md") ?? 0).rounded())
                    if modeNow != 1 {
                        allUnlocked = false
                    }
                }
                if allUnlocked { break }
            }
        }

        // Step 3: Write target RPMs to all requested fans
        var anySuccess = false
        for (idx, targetRPM) in targets {
            _ = writeDouble(key: "F\(idx)Md", value: 1)
            if writeDouble(key: "F\(idx)Tg", value: Double(targetRPM)) {
                anySuccess = true
            }
        }
        return anySuccess
    }

    func readPeakCPUTempC() -> Double? {
        var readings: [ThermalSensorReading] = []

        if let fns = iohidFunctions,
           let client = fns.create(kCFAllocatorDefault)?.takeRetainedValue() {
            let matching: [String: Int] = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 0x0005]
            _ = fns.setMatching(client, matching as CFDictionary)
            if let cfServices = fns.copyServices(client)?.takeRetainedValue() {
                for service in (cfServices as [AnyObject]) {
                    let name = (fns.copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String) ?? "Sensor"
                    if let event = fns.copyEvent(service, Self.kIOHIDEventTypeTemperature, 0, 0)?.takeRetainedValue() {
                        let temp = fns.getFloatValue(event, Self.kIOHIDEventFieldTemperatureLevel)
                        if temp.isFinite && temp >= 5 && temp <= 125 {
                            readings.append(ThermalSensorReading(name: name, celsius: temp))
                        }
                    }
                }
            }
        }

        if readings.isEmpty {
            for key in ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0H", "Tp0L", "Tp1h", "Tp1t", "Te05", "Te0S", "Tf04", "Tf09", "TC0P", "TC0D"] {
                if let temp = readDouble(key: key), temp >= 5, temp <= 125 {
                    readings.append(ThermalSensorReading(name: "\(key) CPU", celsius: temp))
                }
            }
        }

        let snapshot = ThermalSensorClassifier.buildSnapshot(readings: readings, fans: [])
        return snapshot.peakTempC
    }

    private static func loadIOHIDFunctions() -> IOHIDFunctions? {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let sCreate = dlsym(handle, "IOHIDEventSystemClientCreate"),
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
        for b in s.utf8.prefix(4) { res = (res << 8) | UInt32(b) }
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

// MARK: - Daemon State, Watchdog & Socket Server

private final class FanHelperDaemon: @unchecked Sendable {
    private let lock = NSLock()
    private let smc = SMCController()
    private var activeMode: FanControlMode = .auto
    private var activeFanIndex: Int?
    private var lastHeartbeat: Date = Date()
    private var thermalFailsafeActive: Bool = false
    private var timer: DispatchSourceTimer?

    func start() {
        startControlLoop()
        runSocketServer()
    }

    func shutdownSafely() {
        lock.lock()
        _ = smc.setAuto()
        activeMode = .auto
        lock.unlock()
        unlink(FanControlConstants.socketPath)
    }

    private func startControlLoop() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "com.duyhung.dynamicnoti.fanhelper.loop"))
        t.schedule(deadline: .now() + 2.0, repeating: 2.0)
        t.setEventHandler { [weak self] in
            self?.tickControlLoop()
        }
        t.resume()
        timer = t
    }

    private func tickControlLoop() {
        lock.lock()
        defer { lock.unlock() }

        guard activeMode.isManual else {
            if thermalFailsafeActive {
                if let temp = smc.readPeakCPUTempC(), temp < 86.0 {
                    thermalFailsafeActive = false
                }
            }
            return
        }

        // 1. Watchdog: revert to Auto if DynamicNoti.app exited or stopped sending heartbeats
        if Date().timeIntervalSince(lastHeartbeat) > FanControlConstants.watchdogTimeoutSeconds {
            _ = smc.setAuto()
            activeMode = .auto
            return
        }

        // 2. Thermal Failsafe: revert to Auto immediately if SoC hits >= 95°C
        let currentTemp = smc.readPeakCPUTempC()
        if FanCurveCalculator.shouldTriggerEmergencyFailsafe(tempC: currentTemp) {
            _ = smc.setAuto()
            activeMode = .auto
            thermalFailsafeActive = true
            return
        }

        // 3. Re-assert manual RPM or update Sensor Curve (prevents Apple Silicon thermalmonitord override)
        switch activeMode {
        case .auto:
            break
        case .fullBlast:
            _ = smc.setFullBlast()
        case .constantRPM(let rpm):
            _ = smc.setConstantRPM(fanIndex: activeFanIndex, rpm: rpm)
        case .sensorCurve(let minT, let maxT):
            if let temp = currentTemp {
                _ = smc.applySensorCurve(minTempC: minT, maxTempC: maxT, currentTempC: temp)
            }
        }
    }

    private func handleCommand(_ cmd: FanControlCommand) -> FanControlResponse {
        lock.lock()
        defer { lock.unlock() }

        lastHeartbeat = Date()

        switch cmd.action {
        case .ping, .heartbeat:
            return FanControlResponse(
                ok: true,
                activeMode: activeMode,
                thermalFailsafeActive: thermalFailsafeActive
            )

        case .setAuto:
            let ok = smc.setAuto()
            activeMode = .auto
            activeFanIndex = nil
            thermalFailsafeActive = false
            return FanControlResponse(
                ok: ok,
                message: ok ? "Fans reset to Automatic" : "No controllable fans found",
                activeMode: activeMode,
                thermalFailsafeActive: false
            )

        case .setFullBlast:
            let ok = smc.setFullBlast()
            if ok {
                activeMode = .fullBlast
                activeFanIndex = nil
                thermalFailsafeActive = false
            }
            return FanControlResponse(
                ok: ok,
                message: ok ? "Full Blast active" : "Failed to write AppleSMC fan target",
                activeMode: activeMode,
                thermalFailsafeActive: thermalFailsafeActive
            )

        case .setConstantRPM:
            guard let rpm = cmd.rpm else {
                return FanControlResponse(ok: false, message: "Missing rpm", activeMode: activeMode)
            }
            let ok = smc.setConstantRPM(fanIndex: cmd.fanIndex, rpm: rpm)
            if ok {
                activeMode = .constantRPM(rpm)
                activeFanIndex = cmd.fanIndex
                thermalFailsafeActive = false
            }
            return FanControlResponse(
                ok: ok,
                message: ok ? "Constant RPM active" : "Failed to write AppleSMC fan target",
                activeMode: activeMode,
                thermalFailsafeActive: thermalFailsafeActive
            )

        case .setSensorCurve:
            let minT = cmd.minTempC ?? 50.0
            let maxT = cmd.maxTempC ?? 80.0
            let currentTemp = smc.readPeakCPUTempC() ?? minT
            let ok = smc.applySensorCurve(minTempC: minT, maxTempC: maxT, currentTempC: currentTemp)
            if ok {
                activeMode = .sensorCurve(minTempC: minT, maxTempC: maxT)
                activeFanIndex = nil
                thermalFailsafeActive = false
            }
            return FanControlResponse(
                ok: ok,
                message: ok ? "Sensor curve active" : "Failed to apply sensor curve",
                activeMode: activeMode,
                thermalFailsafeActive: thermalFailsafeActive
            )
        }
    }

    private func runSocketServer() {
        let socketPath = FanControlConstants.socketPath
        unlink(socketPath)

        let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard serverFD >= 0 else {
            fputs("DynamicNotiFanHelper: failed to create socket\n", stderr)
            exit(1)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        _ = socketPath.withCString { cStr in
            withUnsafeMutablePointer(to: &addr.sun_path.0) { dst in
                strlcpy(dst, cStr, maxPathLen)
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            fputs("DynamicNotiFanHelper: failed to bind \(socketPath)\n", stderr)
            close(serverFD)
            exit(1)
        }

        // Allow unprivileged DynamicNoti.app (user session) to talk to the root daemon over local socket
        chmod(socketPath, 0o666)

        guard listen(serverFD, 8) == 0 else {
            fputs("DynamicNotiFanHelper: listen failed\n", stderr)
            close(serverFD)
            exit(1)
        }

        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        while true {
            let clientFD = accept(serverFD, nil, nil)
            if clientFD < 0 { continue }

            var buffer = [UInt8](repeating: 0, count: 4096)
            let bytesRead = read(clientFD, &buffer, buffer.count)
            let response: FanControlResponse

            if bytesRead > 0 {
                let data = Data(buffer.prefix(bytesRead))
                if let cmd = try? decoder.decode(FanControlCommand.self, from: data) {
                    response = handleCommand(cmd)
                } else {
                    response = FanControlResponse(ok: false, message: "Invalid JSON command")
                }
            } else {
                response = FanControlResponse(ok: false, message: "Empty request")
            }

            if var outData = try? encoder.encode(response) {
                outData.append(0x0A)
                _ = outData.withUnsafeBytes { ptr in
                    write(clientFD, ptr.baseAddress, ptr.count)
                }
            }
            close(clientFD)
        }
    }
}

// MARK: - Entry Point

private let daemon = FanHelperDaemon()

signal(SIGTERM) { _ in
    daemon.shutdownSafely()
    exit(0)
}
signal(SIGINT) { _ in
    daemon.shutdownSafely()
    exit(0)
}
signal(SIGPIPE, SIG_IGN)

daemon.start()
