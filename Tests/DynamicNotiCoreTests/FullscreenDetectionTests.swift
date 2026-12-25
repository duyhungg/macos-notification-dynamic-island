import CoreGraphics
import Testing
@testable import DynamicNotiCore

@Suite("Fullscreen Detection Tests")
struct FullscreenDetectionTests {
    private let builtIn = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let external = CGRect(x: 1512, y: -98, width: 1920, height: 1080)

    @Test("A fullscreen window only counts on its own display")
    func ownDisplayOnly() {
        #expect(FullscreenDetection.isAnyWindow([external], filling: external))
        #expect(!FullscreenDetection.isAnyWindow([external], filling: builtIn))
        #expect(!FullscreenDetection.isAnyWindow([builtIn], filling: external))
    }

    @Test("Two displays of the same size are told apart by position")
    func sameSizeDisplays() {
        let second = external.offsetBy(dx: 1920, dy: 0)
        #expect(!FullscreenDetection.isAnyWindow([second], filling: external))
        #expect(FullscreenDetection.isAnyWindow([second], filling: second))
    }

    @Test("Ordinary windows do not count")
    func ordinaryWindows() {
        #expect(!FullscreenDetection.isAnyWindow([], filling: external))
        #expect(!FullscreenDetection.isAnyWindow([external.insetBy(dx: 0, dy: 15)], filling: external))
    }
}
