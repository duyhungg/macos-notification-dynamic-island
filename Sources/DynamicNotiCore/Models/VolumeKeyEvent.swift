import Foundation

/// A press or release of one of the keyboard's volume keys, decoded from a system-defined event.
public struct VolumeKeyEvent: Sendable, Equatable {
    public enum Key: Int, Sendable, CaseIterable {
        case up = 0     // NX_KEYTYPE_SOUND_UP
        case down = 1   // NX_KEYTYPE_SOUND_DOWN
        case mute = 7   // NX_KEYTYPE_MUTE
    }

    public let key: Key
    public let isDown: Bool
    public let isRepeat: Bool

    /// Returns nil for every other system-defined event, such as Play or Caps Lock.
    public init?(subtype: Int64, data1: Int64) {
        guard subtype == 8, // NX_SUBTYPE_AUX_CONTROL_BUTTONS
              let key = Key(rawValue: Int((data1 >> 16) & 0xFFFF)) else { return nil }
        switch (data1 >> 8) & 0xFF {
        case 0x0A: isDown = true
        case 0x0B: isDown = false
        default: return nil
        }
        self.key = key
        isRepeat = data1 & 1 == 1
    }
}

public struct VolumeState: Sendable, Equatable {
    public var level: Double
    public var isMuted: Bool

    public init(level: Double, isMuted: Bool) {
        self.level = level
        self.isMuted = isMuted
    }

    /// Moves to the next of 16 steps like macOS does, or of 64 when `fine` (⇧⌥).
    public func applying(_ key: VolumeKeyEvent.Key, fine: Bool) -> VolumeState {
        let steps = fine ? 64.0 : 16.0
        // Devices round the level a little, so being close to a step counts as being on it
        let slack = 0.1
        var next = self
        switch key {
        case .up:
            next.level = min(1, (floor(level * steps + slack) + 1) / steps)
            next.isMuted = false
        case .down:
            next.level = max(0, (ceil(level * steps - slack) - 1) / steps)
        case .mute:
            next.isMuted.toggle()
        }
        return next
    }
}
