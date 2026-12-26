import AudioToolbox
import CoreAudio
import DynamicNotiCore
import Foundation

/// Event-driven CoreAudio service monitoring system output volume, mute state,
/// available audio output devices, and active microphone usage across macOS.
@MainActor
public final class AudioVolumeService {
    public var onVolumeChanged: ((Double, Bool) -> Void)?
    public var onMicrophoneActiveChanged: ((Bool) -> Void)?
    public var onAudioOutputActiveChanged: ((Bool) -> Void)?
    public var onOutputDevicesChanged: (([AudioOutputDevice]) -> Void)?

    public private(set) var currentVolume: Double = 0.5
    public private(set) var isMuted: Bool = false
    public private(set) var isMicrophoneActive: Bool = false
    public private(set) var isAudioOutputActive: Bool = false
    public private(set) var outputDevices: [AudioOutputDevice] = []

    private let listenerQueue = DispatchQueue(label: "com.duyhung.dynamicnoti.coreaudio")
    private var observedOutputDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var observedInputDeviceIDs: [AudioDeviceID] = []
    private var isStarted = false
    private var hasPrimedInitialVolume = false

    private var defaultOutputBlock: AudioObjectPropertyListenerBlock?
    private var devicesListBlock: AudioObjectPropertyListenerBlock?
    private var volumeBlock: AudioObjectPropertyListenerBlock?
    private var muteBlock: AudioObjectPropertyListenerBlock?
    private var outputRunningBlock: AudioObjectPropertyListenerBlock?
    private var micBlocks: [AudioDeviceID: AudioObjectPropertyListenerBlock] = [:]

    public init() {}

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        attachSystemListeners()
        refreshDevicesAndAttach()
        readVolumeState(emitHUD: false)
        hasPrimedInitialVolume = true
        refreshMicrophoneState()
        refreshOutputRunningState()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        detachOutputDeviceListeners()
        detachMicListeners()
        detachSystemListeners()
    }

    public func setVolume(_ level: Double) {
        let clamped = Float32(min(max(level, 0.0), 1.0))
        let deviceID = Self.defaultOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value = clamped
        AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<Float32>.size),
            &value
        )
    }

    public func setMuted(_ muted: Bool) {
        let deviceID = Self.defaultOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &value
        )
    }

    public func setDefaultOutputDevice(_ id: UInt32) {
        var deviceID = AudioDeviceID(id)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &deviceID
        )
    }

    // MARK: - Volume Keys

    /// The volume keys this output can follow. Many HDMI displays have no adjustable volume.
    public var adjustableKeys: Set<VolumeKeyEvent.Key> {
        let deviceID = Self.defaultOutputDeviceID()
        var keys: Set<VolumeKeyEvent.Key> = []
        if Self.isSettable(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, deviceID: deviceID) {
            keys.formUnion([.up, .down])
        }
        if Self.isSettable(kAudioDevicePropertyMute, deviceID: deviceID) {
            keys.insert(.mute)
        }
        return keys
    }

    /// Always reports the result, so the notch also reacts when the volume is already at its limit.
    public func press(_ key: VolumeKeyEvent.Key, fine: Bool) {
        let deviceID = Self.defaultOutputDeviceID()
        let current = VolumeState(
            level: Self.readVirtualVolume(deviceID: deviceID) ?? currentVolume,
            isMuted: Self.readMuteState(deviceID: deviceID) ?? isMuted
        )
        let next = current.applying(key, fine: fine)
        if next.level != current.level { setVolume(next.level) }
        if next.isMuted != current.isMuted { setMuted(next.isMuted) }
        currentVolume = next.level
        isMuted = next.isMuted
        onVolumeChanged?(next.level, next.isMuted)
    }

    private static func isSettable(_ selector: AudioObjectPropertySelector, deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        return deviceID != kAudioObjectUnknown
            && AudioObjectHasProperty(deviceID, &address)
            && AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr
            && settable.boolValue
    }

    // MARK: - Listeners

    /// Builds a CoreAudio property listener block outside @MainActor so Swift 6
    /// never asserts MainActor execution on the background CoreAudio listener queue.
    private nonisolated static func makePropertyBlock(
        _ action: @escaping @Sendable () -> Void
    ) -> AudioObjectPropertyListenerBlock {
        { _, _ in
            action()
        }
    }

    private func attachSystemListeners() {
        let systemObj = AudioObjectID(kAudioObjectSystemObject)

        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defBlock = Self.makePropertyBlock { [weak self] in
            Task { @MainActor in
                self?.refreshDevicesAndAttach()
                self?.readVolumeState(emitHUD: true)
            }
        }
        defaultOutputBlock = defBlock
        AudioObjectAddPropertyListenerBlock(systemObj, &defaultAddr, listenerQueue, defBlock)

        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devBlock = Self.makePropertyBlock { [weak self] in
            Task { @MainActor in
                self?.refreshDevicesAndAttach()
            }
        }
        devicesListBlock = devBlock
        AudioObjectAddPropertyListenerBlock(systemObj, &devicesAddr, listenerQueue, devBlock)
    }

    private func detachSystemListeners() {
        let systemObj = AudioObjectID(kAudioObjectSystemObject)
        if let block = defaultOutputBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObj, &addr, listenerQueue, block)
            defaultOutputBlock = nil
        }
        if let block = devicesListBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObj, &addr, listenerQueue, block)
            devicesListBlock = nil
        }
    }

    private func refreshDevicesAndAttach() {
        let newDefault = Self.defaultOutputDeviceID()
        if newDefault != observedOutputDeviceID {
            detachOutputDeviceListeners()
            observedOutputDeviceID = newDefault
            attachOutputDeviceListeners(deviceID: newDefault)
        }

        let devices = Self.enumerateOutputDevices(defaultID: newDefault)
        outputDevices = devices
        onOutputDevicesChanged?(devices)

        attachMicListeners()
        refreshMicrophoneState()
    }

    private func attachOutputDeviceListeners(deviceID: AudioDeviceID) {
        guard deviceID != kAudioObjectUnknown else { return }

        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &volAddr) {
            let block = Self.makePropertyBlock { [weak self] in
                Task { @MainActor in
                    self?.readVolumeState(emitHUD: true)
                }
            }
            volumeBlock = block
            AudioObjectAddPropertyListenerBlock(deviceID, &volAddr, listenerQueue, block)
        }

        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &muteAddr) {
            let block = Self.makePropertyBlock { [weak self] in
                Task { @MainActor in
                    self?.readVolumeState(emitHUD: true)
                }
            }
            muteBlock = block
            AudioObjectAddPropertyListenerBlock(deviceID, &muteAddr, listenerQueue, block)
        }

        var runningAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &runningAddr) {
            let block = Self.makePropertyBlock { [weak self] in
                Task { @MainActor in
                    self?.refreshOutputRunningState()
                }
            }
            outputRunningBlock = block
            AudioObjectAddPropertyListenerBlock(deviceID, &runningAddr, listenerQueue, block)
        }
        refreshOutputRunningState()
    }

    private func detachOutputDeviceListeners() {
        guard observedOutputDeviceID != kAudioObjectUnknown else { return }
        if let block = volumeBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedOutputDeviceID, &addr, listenerQueue, block)
            volumeBlock = nil
        }
        if let block = muteBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedOutputDeviceID, &addr, listenerQueue, block)
            muteBlock = nil
        }
        if let block = outputRunningBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedOutputDeviceID, &addr, listenerQueue, block)
            outputRunningBlock = nil
        }
        observedOutputDeviceID = kAudioObjectUnknown
    }

    private func attachMicListeners() {
        detachMicListeners()
        let inputs = Self.enumerateInputDeviceIDs()
        observedInputDeviceIDs = inputs
        for deviceID in inputs {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectHasProperty(deviceID, &addr) else { continue }
            let block = Self.makePropertyBlock { [weak self] in
                Task { @MainActor in
                    self?.refreshMicrophoneState()
                }
            }
            micBlocks[deviceID] = block
            AudioObjectAddPropertyListenerBlock(deviceID, &addr, listenerQueue, block)
        }
    }

    private func detachMicListeners() {
        for (deviceID, block) in micBlocks {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(deviceID, &addr, listenerQueue, block)
        }
        micBlocks.removeAll()
        observedInputDeviceIDs.removeAll()
    }

    private func readVolumeState(emitHUD: Bool) {
        let deviceID = Self.defaultOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return }

        let newVol = Self.readVirtualVolume(deviceID: deviceID) ?? currentVolume
        let newMute = Self.readMuteState(deviceID: deviceID) ?? false

        let changed = abs(newVol - currentVolume) > 0.005 || newMute != isMuted
        currentVolume = newVol
        isMuted = newMute

        if emitHUD && hasPrimedInitialVolume && changed {
            onVolumeChanged?(newVol, newMute)
        }
    }

    private func refreshMicrophoneState() {
        var active = false
        for deviceID in observedInputDeviceIDs {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var isRunning: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &isRunning)
            if status == noErr && isRunning != 0 {
                active = true
                break
            }
        }
        if active != isMicrophoneActive {
            isMicrophoneActive = active
            onMicrophoneActiveChanged?(active)
        }
    }

    private func refreshOutputRunningState() {
        let deviceID = Self.defaultOutputDeviceID()
        var active = false
        if deviceID != kAudioObjectUnknown {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var isRunning: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &isRunning)
            if status == noErr && isRunning != 0 {
                active = true
            }
        }
        if active != isAudioOutputActive {
            isAudioOutputActive = active
            onAudioOutputActiveChanged?(active)
        }
    }

    // MARK: - CoreAudio Low-Level Helpers

    private static func defaultOutputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : kAudioObjectUnknown
    }

    private static func readVirtualVolume(deviceID: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
        return status == noErr ? Double(min(max(volume, 0), 1)) : nil
    }

    private static func readMuteState(deviceID: AudioDeviceID) -> Bool? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
        return status == noErr ? (muted != 0) : nil
    }

    private static func allAudioDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &ids) == noErr else {
            return []
        }
        return ids
    }

    private static func hasStreams(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr else {
            return false
        }
        return dataSize > 0
    }

    private static func deviceName(deviceID: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanagedName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &unmanagedName)
        if status == noErr, let cfStr = unmanagedName?.takeUnretainedValue() {
            return cfStr as String
        }
        return "Audio Device"
    }

    private static func enumerateOutputDevices(defaultID: AudioDeviceID) -> [AudioOutputDevice] {
        allAudioDeviceIDs().compactMap { id in
            guard hasStreams(deviceID: id, scope: kAudioDevicePropertyScopeOutput) else { return nil }
            let name = deviceName(deviceID: id)
            let lower = name.lowercased()
            let symbol: String
            if lower.contains("airpods pro") {
                symbol = "airpodspro"
            } else if lower.contains("airpods max") {
                symbol = "airpodsmax"
            } else if lower.contains("airpods") {
                symbol = "airpods"
            } else if lower.contains("headphone") || lower.contains("beats") || lower.contains("bose") || lower.contains("sony") {
                symbol = "headphones"
            } else if lower.contains("macbook") || lower.contains("built-in") || lower.contains("speaker") {
                symbol = "laptopcomputer"
            } else if lower.contains("display") || lower.contains("hdmi") {
                symbol = "display"
            } else {
                symbol = "hifispeaker.fill"
            }
            return AudioOutputDevice(
                id: UInt32(id),
                name: name,
                isDefault: id == defaultID,
                symbolName: symbol
            )
        }
    }

    private static func enumerateInputDeviceIDs() -> [AudioDeviceID] {
        allAudioDeviceIDs().filter { hasStreams(deviceID: $0, scope: kAudioDevicePropertyScopeInput) }
    }
}
