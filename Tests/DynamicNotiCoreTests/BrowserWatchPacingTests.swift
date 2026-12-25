import Testing
@testable import DynamicNotiCore

@Suite("Browser Watch Pacing Tests")
struct BrowserWatchPacingTests {
    @Test("Checks again right after the current track ends")
    func trackEnd() {
        var pacing = BrowserWatchPacing()
        #expect(pacing.nextDelay(after: .playing(remaining: 120)) == 4)
        #expect(pacing.nextDelay(after: .playing(remaining: 2)) == 2.6)
        #expect(pacing.nextDelay(after: .playing(remaining: .infinity)) == 4)
        #expect(pacing.nextDelay(after: .playing(remaining: -5)) == 1)
        #expect(pacing.nextDelay(after: .playing(remaining: nil)) == 4)
    }

    @Test("Does not keep polling fast during a live stream")
    func liveStream() {
        var pacing = BrowserWatchPacing()
        #expect((0..<4).map { _ in pacing.nextDelay(after: .playing(remaining: 0)) } == [1, 4, 4, 4])
        _ = pacing.nextDelay(after: .playing(remaining: 200))
        #expect(pacing.nextDelay(after: .playing(remaining: 1)) == 1.6)
    }

    @Test("Slows down when paused, unless something else is audible")
    func paused() {
        var pacing = BrowserWatchPacing()
        #expect(pacing.nextDelay(after: .paused(isAudioActive: false)) == 10)
        #expect(pacing.nextDelay(after: .paused(isAudioActive: true)) == 4)
    }

    @Test("Backs off while nothing is found and recovers on a match")
    func backoff() {
        var pacing = BrowserWatchPacing()
        #expect((0..<6).map { _ in pacing.nextDelay(after: .nothingFound) } == [4, 8, 15, 15, 15, 15])
        _ = pacing.nextDelay(after: .playing(remaining: nil))
        #expect(pacing.nextDelay(after: .nothingFound) == 4)
    }
}
