import Darwin
import DynamicNotiCore
import Foundation

/// Pure Darwin/Mach kernel telemetry service measuring CPU %, RAM GB, and Network ↑/↓ throughput.
/// Runs its 1.5s sampling loop strictly on-demand (0% CPU when not visible or pinned).
@MainActor
public final class SystemMonitorService {
    public var onMetricsUpdated: ((SystemMetricsSnapshot) -> Void)?
    public private(set) var metrics = SystemMetricsSnapshot(
        memoryTotalGB: Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    )

    private var sampleTask: Task<Void, Never>?
    private var previousCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var previousNetBytes: (rx: UInt64, tx: UInt64, timestamp: Date)?
    private let thermalReader = ThermalAndFanReader()

    public init() {}

    public func setMonitoringActive(_ active: Bool) {
        if active {
            start()
        } else {
            stop()
        }
    }

    public func start() {
        guard sampleTask == nil else { return }

        // Prime baselines immediately
        previousCPUTicks = Self.readCPUTicks()
        let net0 = Self.readNetworkBytes()
        previousNetBytes = (net0.rx, net0.tx, Date())

        let reader = thermalReader
        sampleTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // Reading the sensors takes about 100 ms, so it must not run on the main thread
                let thermal = await Task.detached(priority: .userInitiated) { reader.readSnapshot() }.value
                guard !Task.isCancelled, let self else { break }
                self.sampleOnce(thermal: thermal)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    public func stop() {
        sampleTask?.cancel()
        sampleTask = nil
        previousCPUTicks = nil
        previousNetBytes = nil
    }

    private func sampleOnce(thermal: ThermalMetricsSnapshot) {
        var next = metrics

        // CPU %
        if let cur = Self.readCPUTicks() {
            if let prev = previousCPUTicks {
                let dUser = cur.user &- prev.user
                let dSys = cur.system &- prev.system
                let dIdle = cur.idle &- prev.idle
                let dNice = cur.nice &- prev.nice
                let total = dUser &+ dSys &+ dIdle &+ dNice
                if total > 0 {
                    let active = dUser &+ dSys &+ dNice
                    next.cpuUsagePercent = min(max((Double(active) / Double(total)) * 100.0, 0), 100)
                }
            }
            previousCPUTicks = cur
        }

        // RAM Used
        next.memoryUsedGB = Self.readMemoryUsedGB()
        next.memoryTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0

        // Network Throughput
        let now = Date()
        let net = Self.readNetworkBytes()
        if let prevNet = previousNetBytes {
            let dt = max(0.25, now.timeIntervalSince(prevNet.timestamp))
            let rxDelta = net.rx >= prevNet.rx ? (net.rx - prevNet.rx) : 0
            let txDelta = net.tx >= prevNet.tx ? (net.tx - prevNet.tx) : 0
            next.downloadBytesPerSec = UInt64(Double(rxDelta) / dt)
            next.uploadBytesPerSec = UInt64(Double(txDelta) / dt)
        }
        previousNetBytes = (net.rx, net.tx, now)

        // Thermal & Fan Telemetry (AppleSMC + IOHIDEventSystem)
        next.thermal = thermal

        metrics = next
        onMetricsUpdated?(next)
    }

    // MARK: - Mach & BSD Telemetry Readers

    private nonisolated static func readCPUTicks() -> (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)? {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )
        guard result == KERN_SUCCESS, let info = cpuInfo else {
            return nil
        }

        defer {
            let byteCount = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), byteCount)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0

        for i in 0..<Int(numCPUs) {
            let base = i * Int(CPU_STATE_MAX)
            user &+= UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_USER)]))
            system &+= UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_SYSTEM)]))
            idle &+= UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_IDLE)]))
            nice &+= UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_NICE)]))
        }

        return (user, system, idle, nice)
    }

    private nonisolated static func readMemoryUsedGB() -> Double {
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let active = UInt64(vmStats.active_count)
        let wired = UInt64(vmStats.wire_count)
        let compressed = UInt64(vmStats.compressor_page_count)
        let usedBytes = (active + wired + compressed) * UInt64(pageSize)
        return Double(usedBytes) / 1_073_741_824.0
    }

    private nonisolated static func readNetworkBytes() -> (rx: UInt64, tx: UInt64) {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return (0, 0)
        }
        defer { freeifaddrs(first) }

        var totalRX: UInt64 = 0
        var totalTX: UInt64 = 0

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            guard let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_LINK),
                  let dataPtr = current.pointee.ifa_data else {
                continue
            }

            let name = String(cString: current.pointee.ifa_name)
            // Count physical Wi-Fi / Ethernet interfaces (en*) and VPN tunnels (utun*), skipping loopback/AWDL
            guard name.hasPrefix("en") else { continue }

            let stats = dataPtr.assumingMemoryBound(to: if_data.self).pointee
            totalRX &+= UInt64(stats.ifi_ibytes)
            totalTX &+= UInt64(stats.ifi_obytes)
        }

        return (totalRX, totalTX)
    }
}
