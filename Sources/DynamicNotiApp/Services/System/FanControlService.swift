import Darwin
import DynamicNotiCore
import Foundation
import Security

/// App-side IPC client & installer for the privileged `DynamicNotiFanHelper` LaunchDaemon.
/// Communicates over `/var/run/com.duyhung.dynamicnoti.fanhelper.sock` and maintains a 5s heartbeat
/// while manual/curve fan control is active.
@MainActor
public final class FanControlService {
    public var onStateChanged: (() -> Void)?

    public private(set) var isHelperInstalled: Bool = false
    public private(set) var activeMode: FanControlMode = .auto
    public private(set) var thermalFailsafeActive: Bool = false
    public private(set) var statusMessage: String?
    public private(set) var isBusy: Bool = false
    /// False on fanless Macs (MacBook Air).
    public private(set) var hasFans: Bool = true
    private var helperVersion: Int?

    private var heartbeatTask: Task<Void, Never>?

    public init() {}

    public func start() {
        checkHelperStatus()
        Task.detached(priority: .utility) {
            let count = ThermalAndFanReader().readFanCount()
            await MainActor.run { [weak self] in
                guard let self, count == 0 else { return }
                self.hasFans = false
                self.onStateChanged?()
            }
        }
    }

    /// Updating the app leaves the previously installed root helper in place until the user clicks Update.
    private var isHelperOutdated: Bool {
        isHelperInstalled && (helperVersion ?? 1) < FanControlConstants.helperVersion
    }

    public func stop() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        if isHelperInstalled && activeMode.isManual {
            // Best-effort synchronous reset to Auto on app termination
            _ = Self.sendCommandSync(FanControlCommand(action: .setAuto))
            activeMode = .auto
        }
    }

    public func checkHelperStatus() {
        Task.detached(priority: .utility) {
            let response = Self.sendCommandSync(FanControlCommand(action: .ping))
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let response, response.ok {
                    self.isHelperInstalled = true
                    self.activeMode = response.activeMode ?? .auto
                    self.thermalFailsafeActive = response.thermalFailsafeActive
                    self.helperVersion = response.helperVersion
                    if self.isHelperOutdated {
                        self.statusMessage = "Fan Helper is outdated. Click Update to install the current version."
                    }
                    self.syncHeartbeatLoop()
                } else {
                    self.isHelperInstalled = false
                    self.activeMode = .auto
                    self.thermalFailsafeActive = false
                    // The helper is there but refuses this build of the app
                    self.statusMessage = response?.message
                    self.syncHeartbeatLoop()
                }
                self.onStateChanged?()
            }
        }
    }

    public func setMode(_ mode: FanControlMode) {
        guard isHelperInstalled else {
            statusMessage = "Install the Fan Helper in Settings first."
            onStateChanged?()
            return
        }

        let cmd: FanControlCommand
        switch mode {
        case .auto:
            cmd = FanControlCommand(action: .setAuto)
        case .fullBlast:
            cmd = FanControlCommand(action: .setFullBlast)
        case .constantRPM(let rpm):
            cmd = FanControlCommand(action: .setConstantRPM, fanIndex: -1, rpm: rpm)
        case .sensorCurve(let minT, let maxT):
            cmd = FanControlCommand(action: .setSensorCurve, minTempC: minT, maxTempC: maxT)
        }

        isBusy = true
        statusMessage = nil
        onStateChanged?()

        Task.detached(priority: .userInitiated) {
            // Unlocking fans on M3/M4 can take several seconds
            let response = Self.sendCommandSync(cmd, timeoutSeconds: 20)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isBusy = false
                if let response {
                    if response.ok {
                        self.activeMode = response.activeMode ?? mode
                        self.thermalFailsafeActive = response.thermalFailsafeActive
                        self.statusMessage = response.message
                    } else {
                        self.activeMode = response.activeMode ?? .auto
                        self.statusMessage = response.message ?? "Fan command failed"
                    }
                    if self.isHelperOutdated {
                        self.statusMessage = [self.statusMessage, "Helper is outdated, click Update."]
                            .compactMap { $0 }
                            .joined(separator: " • ")
                    }
                } else {
                    self.isHelperInstalled = false
                    self.activeMode = .auto
                    self.statusMessage = "Fan Helper is not responding"
                }
                self.syncHeartbeatLoop()
                self.onStateChanged?()
            }
        }
    }

    public func installHelper() {
        guard !isBusy else { return }
        guard let sourcePath = Self.locateBundledHelperPath() else {
            statusMessage = "Bundled DynamicNotiFanHelper binary not found."
            onStateChanged?()
            return
        }

        isBusy = true
        statusMessage = "Waiting for administrator approval..."
        onStateChanged?()

        Task.detached(priority: .userInitiated) {
            let result = Self.runPrivilegedInstall(helperSourcePath: sourcePath)
            var ping: FanControlResponse?
            // The first launch of a new helper can be slow while macOS scans it
            for _ in 0..<(result.ok ? 12 : 1) where ping == nil {
                try? await Task.sleep(nanoseconds: 500_000_000)
                ping = Self.sendCommandSync(FanControlCommand(action: .ping))
            }
            let reply = ping
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isBusy = false
                if let reply, reply.ok {
                    self.isHelperInstalled = true
                    self.helperVersion = reply.helperVersion
                    self.activeMode = reply.activeMode ?? .auto
                    self.thermalFailsafeActive = reply.thermalFailsafeActive
                    self.statusMessage = result.ok ? "Fan Helper installed and active." : result.error
                } else {
                    self.isHelperInstalled = false
                    self.statusMessage = result.error ?? "Installation cancelled or helper failed to start."
                }
                self.syncHeartbeatLoop()
                self.onStateChanged?()
            }
        }
    }

    public func uninstallHelper() {
        guard !isBusy else { return }

        isBusy = true
        statusMessage = "Resetting fans to Auto and removing helper..."
        onStateChanged?()

        Task.detached(priority: .userInitiated) {
            _ = Self.sendCommandSync(FanControlCommand(action: .setAuto))
            let result = Self.runPrivilegedUninstall()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isBusy = false
                if result.ok {
                    self.isHelperInstalled = false
                    self.activeMode = .auto
                    self.thermalFailsafeActive = false
                    self.statusMessage = "Fan Helper uninstalled. Fans are on macOS Auto."
                } else {
                    self.statusMessage = result.error ?? "Uninstall cancelled."
                }
                self.syncHeartbeatLoop()
                self.onStateChanged?()
            }
        }
    }

    private func syncHeartbeatLoop() {
        if isHelperInstalled && activeMode.isManual {
            guard heartbeatTask == nil else { return }
            heartbeatTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    guard !Task.isCancelled, let self, self.activeMode.isManual else { break }
                    let response = await Task.detached(priority: .utility) {
                        Self.sendCommandSync(FanControlCommand(action: .heartbeat))
                    }.value
                    if let response, response.ok {
                        let modeChanged = (response.activeMode ?? .auto) != self.activeMode
                        let failsafeChanged = response.thermalFailsafeActive != self.thermalFailsafeActive
                        self.activeMode = response.activeMode ?? .auto
                        self.thermalFailsafeActive = response.thermalFailsafeActive
                        if modeChanged || failsafeChanged {
                            self.onStateChanged?()
                        }
                    } else {
                        self.isHelperInstalled = false
                        self.activeMode = .auto
                        self.onStateChanged?()
                        break
                    }
                }
            }
        } else {
            heartbeatTask?.cancel()
            heartbeatTask = nil
        }
    }

    // MARK: - Unix Domain Socket IPC

    private nonisolated static func sendCommandSync(
        _ command: FanControlCommand,
        timeoutSeconds: Int = 5
    ) -> FanControlResponse? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var timeout = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        _ = withUnsafePointer(to: &timeout) { ptr in
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }
        _ = withUnsafePointer(to: &timeout) { ptr in
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        _ = FanControlConstants.socketPath.withCString { cStr in
            withUnsafeMutablePointer(to: &addr.sun_path.0) { dst in
                strlcpy(dst, cStr, maxPathLen)
            }
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else { return nil }

        guard var payload = try? JSONEncoder().encode(command) else { return nil }
        payload.append(0x0A)
        let written = payload.withUnsafeBytes { ptr in
            write(fd, ptr.baseAddress, ptr.count)
        }
        guard written > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: 4096)
        let bytesRead = read(fd, &buffer, buffer.count)
        guard bytesRead > 0 else { return nil }

        return try? JSONDecoder().decode(FanControlResponse.self, from: Data(buffer.prefix(bytesRead)))
    }

    // MARK: - Privileged LaunchDaemon Install / Uninstall (osascript)

    private nonisolated static func locateBundledHelperPath() -> String? {
        let fm = FileManager.default
        let bundled = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/DynamicNotiFanHelper")
            .path
        if fm.isExecutableFile(atPath: bundled) {
            return bundled
        }

        // Dev fallback when running directly via `swift run`
        if let execURL = Bundle.main.executableURL {
            let sibling = execURL.deletingLastPathComponent()
                .appendingPathComponent("DynamicNotiFanHelper")
                .path
            if fm.isExecutableFile(atPath: sibling) {
                return sibling
            }
        }
        return nil
    }

    private nonisolated static func runPrivilegedInstall(helperSourcePath: String) -> (ok: Bool, error: String?) {
        let dst = FanControlConstants.helperInstallPath
        let plist = FanControlConstants.launchDaemonPlistPath
        let label = FanControlConstants.helperLabel
        guard let requirement = ownCodeRequirement() else {
            return (false, "Notch Space is not signed, so the helper could not verify it.")
        }

        let plistXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(dst)</string>
                <string>--client-requirement</string>
                <string>\(xmlEscape(requirement))</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
        </dict>
        </plist>
        """

        let escapedSrc = shellEscape(helperSourcePath)
        // - Remove the old binary first: overwriting a signed executable in place makes macOS kill it on launch.
        // - `cp` carries over the download quarantine flag, which can keep launchd from starting the helper.
        // - `bootout` finishes asynchronously, so `bootstrap` may need a few attempts.
        let shellScript = """
        set -e
        mkdir -p /Library/PrivilegedHelperTools
        launchctl bootout system/\(label) 2>/dev/null || true
        rm -f \(shellEscape(dst))
        cp \(escapedSrc) \(shellEscape(dst))
        xattr -d com.apple.quarantine \(shellEscape(dst)) 2>/dev/null || true
        chown root:wheel \(shellEscape(dst))
        chmod 755 \(shellEscape(dst))
        cat <<'EOF' > \(shellEscape(plist))
        \(plistXML)
        EOF
        chown root:wheel \(shellEscape(plist))
        chmod 644 \(shellEscape(plist))
        for attempt in 1 2 3 4 5; do
            if launchctl bootstrap system \(shellEscape(plist)); then exit 0; fi
            sleep 1
        done
        exit 1
        """

        return runAppleScriptAdmin(shellScript)
    }

    /// The requirement that identifies this app to the helper. With a stable signing certificate it
    /// stays the same across builds; with ad-hoc signing it only matches this exact build.
    private nonisolated static func ownCodeRequirement() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var requirement: SecRequirement?
        var text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess else { return nil }
        return text as String?
    }

    private nonisolated static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private nonisolated static func runPrivilegedUninstall() -> (ok: Bool, error: String?) {
        let dst = FanControlConstants.helperInstallPath
        let plist = FanControlConstants.launchDaemonPlistPath
        let sock = FanControlConstants.socketPath
        let label = FanControlConstants.helperLabel

        let shellScript = """
        launchctl bootout system/\(label) 2>/dev/null || true; \
        rm -f \(shellEscape(plist)) \(shellEscape(dst)) \(shellEscape(sock))
        """

        return runAppleScriptAdmin(shellScript)
    }

    private nonisolated static func runAppleScriptAdmin(_ shellCommand: String) -> (ok: Bool, error: String?) {
        let escapedForAS = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e",
            "do shell script \"\(escapedForAS)\" with administrator privileges"
        ]

        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                return (true, nil)
            }
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (false, errStr?.isEmpty == false ? errStr : "Administrator authorization failed")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private nonisolated static func shellEscape(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
