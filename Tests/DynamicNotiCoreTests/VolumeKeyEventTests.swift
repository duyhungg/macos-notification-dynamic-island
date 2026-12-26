import Testing
@testable import DynamicNotiCore

@Suite("Volume Key Tests")
struct VolumeKeyEventTests {
    @Test("Decodes volume keys and ignores everything else")
    func decoding() {
        let down = VolumeKeyEvent(subtype: 8, data1: (1 << 16) | 0x0A00)
        #expect(down?.key == .down && down?.isDown == true && down?.isRepeat == false)
        #expect(VolumeKeyEvent(subtype: 8, data1: 0x0A01)?.isRepeat == true)
        #expect(VolumeKeyEvent(subtype: 8, data1: (7 << 16) | 0x0B00)?.isDown == false)
        #expect(VolumeKeyEvent(subtype: 8, data1: (16 << 16) | 0x0A00) == nil)
        #expect(VolumeKeyEvent(subtype: 7, data1: 0x0A00) == nil)
        #expect(VolumeKeyEvent(subtype: 8, data1: 0) == nil)
    }

    @Test("Steps through the whole range and stops at the ends")
    func steps() {
        var state = VolumeState(level: 0, isMuted: false)
        for _ in 0..<16 { state = state.applying(.up, fine: false) }
        #expect(state.level == 1)
        #expect(state.applying(.up, fine: false).level == 1)
        for _ in 0..<16 { state = state.applying(.down, fine: false) }
        #expect(state.level == 0)
        #expect(state.applying(.down, fine: false).level == 0)
        #expect(VolumeState(level: 0.5, isMuted: false).applying(.up, fine: true).level == 33.0 / 64)
    }

    @Test("A slightly rounded level still moves one full step")
    func rounding() {
        #expect(VolumeState(level: 0.4998, isMuted: false).applying(.up, fine: false).level == 9.0 / 16)
        #expect(VolumeState(level: 0.5002, isMuted: false).applying(.down, fine: false).level == 7.0 / 16)
        #expect(VolumeState(level: 0.52, isMuted: false).applying(.down, fine: false).level == 0.5)
    }

    @Test("Turning the volume up unmutes")
    func mute() {
        let muted = VolumeState(level: 0.5, isMuted: false).applying(.mute, fine: false)
        #expect(muted == VolumeState(level: 0.5, isMuted: true))
        #expect(!muted.applying(.up, fine: false).isMuted)
        #expect(muted.applying(.down, fine: false).isMuted)
        #expect(!muted.applying(.mute, fine: false).isMuted)
    }
}
