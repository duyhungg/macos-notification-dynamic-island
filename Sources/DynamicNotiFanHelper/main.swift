import Darwin
import DynamicNotiCore
import Foundation
import IOKit

// MARK: - AppleSMC Read/Write Controller (Root Privileged Daemon)

private final class SMCController: SMCKeyAccess, @unchecked Sendable {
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

    func hasKey(_ key: String) -> Bool {
        keyInfo(for: key) != nil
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
            for key in ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0H", "Tp0L", "Tp1h", "Tp1t", "Te05", "Te0S", "Tf04", "Tf09", "TC0P", "TC0D",
                        // M5
                        "Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K", "Tp0O", "Tp0R", "Tp0U", "Tp0a", "Tp0d", "Tp0g", "Tp0m"] {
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
    private let smc: SMCController
    private let fans: FanHardwareController
    private let verifier: PeerVerifier
    private var activeMode: FanControlMode = .auto
    private var activeFanIndex: Int?
    private var lastHeartbeat: Date = Date()
    private var thermalFailsafeActive: Bool = false
    private var timer: DispatchSourceTimer?
    private var consecutiveFailures = 0

    // First unlock on M4 can take ~7s. The control loop retries every tick, so it only waits briefly.
    private static let commandUnlockTimeout: TimeInterval = 10
    private static let loopUnlockTimeout: TimeInterval = 3
    private static let maxConsecutiveFailures = 5

    init(verifier: PeerVerifier) {
        self.verifier = verifier
        let smc = SMCController()
        self.smc = smc
        self.fans = FanHardwareController(smc: smc)
    }

    func start() {
        startControlLoop()
        runSocketServer()
    }

    func shutdownSafely() {
        lock.lock()
        _ = fans.setAuto()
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
            revertToAuto()
            return
        }

        // 2. Thermal Failsafe: revert to Auto immediately if SoC hits >= 95°C.
        // Full Blast is exempt: the fans are already at maximum, so Auto could only cool less.
        let currentTemp = smc.readPeakCPUTempC()
        if activeMode != .fullBlast, FanCurveCalculator.shouldTriggerEmergencyFailsafe(tempC: currentTemp) {
            revertToAuto()
            thermalFailsafeActive = true
            return
        }

        // 3. Re-assert manual RPM or update Sensor Curve (prevents Apple Silicon thermalmonitord override)
        if applyMode(activeMode, fanIndex: activeFanIndex, tempC: currentTemp, unlockTimeout: Self.loopUnlockTimeout) == nil {
            consecutiveFailures = 0
        } else {
            consecutiveFailures += 1
            if consecutiveFailures >= Self.maxConsecutiveFailures {
                revertToAuto()
            }
        }
    }

    private func revertToAuto() {
        _ = fans.setAuto()
        activeMode = .auto
        activeFanIndex = nil
        consecutiveFailures = 0
    }

    /// Returns `nil` on success, otherwise the reason to show the user.
    private func applyMode(
        _ mode: FanControlMode,
        fanIndex: Int?,
        tempC: Double?,
        unlockTimeout: TimeInterval
    ) -> String? {
        let result: Result<Void, FanControlFailure>
        switch mode {
        case .auto:
            result = fans.setAuto()
        case .fullBlast:
            result = fans.apply(unlockTimeout: unlockTimeout) { $0.maxRPM }
        case .constantRPM(let rpm):
            result = fans.apply(fanIndex: fanIndex, unlockTimeout: unlockTimeout) { _ in rpm }
        case .sensorCurve(let minT, let maxT):
            guard let tempC else { return "Cannot read this Mac's CPU temperature, so the curve is unavailable" }
            result = fans.apply(unlockTimeout: unlockTimeout) { fan in
                FanCurveCalculator.targetRPM(
                    forTempC: tempC,
                    minTempC: minT,
                    maxTempC: maxT,
                    minRPM: fan.minRPM,
                    maxRPM: fan.maxRPM
                )
            }
        }
        if case .failure(let failure) = result { return failure.message }
        return nil
    }

    private func handleCommand(_ cmd: FanControlCommand) -> FanControlResponse {
        lock.lock()
        defer { lock.unlock() }

        lastHeartbeat = Date()

        switch cmd.action {
        case .ping, .heartbeat:
            return response(ok: true)
        case .setAuto:
            let failure = applyMode(.auto, fanIndex: nil, tempC: nil, unlockTimeout: 0)
            activeMode = .auto
            activeFanIndex = nil
            consecutiveFailures = 0
            thermalFailsafeActive = false
            return response(ok: failure == nil, message: failure ?? "Fans reset to Automatic")
        case .setFullBlast:
            return activate(.fullBlast, message: "Full Blast active")
        case .setConstantRPM:
            guard let rpm = cmd.rpm else { return response(ok: false, message: "Missing rpm") }
            return activate(.constantRPM(rpm), fanIndex: cmd.fanIndex, message: "Constant RPM active")
        case .setSensorCurve:
            let mode = FanControlMode.sensorCurve(minTempC: cmd.minTempC ?? 50.0, maxTempC: cmd.maxTempC ?? 80.0)
            return activate(mode, message: "Sensor curve active")
        }
    }

    private func activate(_ mode: FanControlMode, fanIndex: Int? = nil, message: String) -> FanControlResponse {
        let failure = applyMode(
            mode,
            fanIndex: fanIndex,
            tempC: smc.readPeakCPUTempC(),
            unlockTimeout: Self.commandUnlockTimeout
        )
        lastHeartbeat = Date()
        if let failure {
            // Never leave fans half-unlocked while telling the user it failed
            revertToAuto()
            return response(ok: false, message: failure)
        }
        activeMode = mode
        activeFanIndex = fanIndex
        consecutiveFailures = 0
        thermalFailsafeActive = false
        return response(ok: true, message: message)
    }

    private func response(ok: Bool, message: String? = nil) -> FanControlResponse {
        FanControlResponse(
            ok: ok,
            message: message,
            activeMode: activeMode,
            thermalFailsafeActive: thermalFailsafeActive,
            helperVersion: FanControlConstants.helperVersion
        )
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

        // The app runs unprivileged, so anyone may connect; PeerVerifier decides who is listened to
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

            // A client that connects but never sends anything must not block everyone else
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            var buffer = [UInt8](repeating: 0, count: 4096)
            let bytesRead = read(clientFD, &buffer, buffer.count)
            let response: FanControlResponse

            if !verifier.isTrusted(clientFD: clientFD) {
                response = FanControlResponse(
                    ok: false,
                    message: "Notch Space has changed since the Fan Helper was installed. Install it again."
                )
            } else if bytesRead > 0 {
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

guard let flag = CommandLine.arguments.firstIndex(of: "--client-requirement"),
      CommandLine.arguments.indices.contains(flag + 1) else {
    fputs("DynamicNotiFanHelper: missing --client-requirement\n", stderr)
    exit(64)
}

private let daemon = FanHelperDaemon(verifier: PeerVerifier(requirementText: CommandLine.arguments[flag + 1]))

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
