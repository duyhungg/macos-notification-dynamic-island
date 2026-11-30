import CoreGraphics
import Testing
@testable import DynamicNotiCore

@Suite("NotchGeometryCalculator Tests")
struct NotchGeometryCalculatorTests {

    @Test("MacBook Pro 14-inch notch display detects physical notch accurately")
    func macBookProNotchDetection() {
        let screen = ScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            safeAreaTop: 32,
            auxiliaryTopLeftWidth: 660,
            auxiliaryTopRightWidth: 660,
            displayID: 1,
            isBuiltIn: true
        )

        let geometry = NotchGeometryCalculator.calculate(for: screen, appearanceMode: .automatic)
        #expect(geometry.usesNotchAttachment == true)
        #expect(geometry.notchWidth == 192)
        #expect(geometry.notchHeight == 32)
        #expect(geometry.panelFrame.maxY == 982)
        #expect(abs(geometry.panelFrame.midX - 756) < 0.01)

        let idleDims = NotchGeometryCalculator.dimensions(for: .idle, geometry: geometry)
        #expect(idleDims.usesConcaveEars == true)
        #expect(idleDims.topOffset == 0)
        #expect(idleDims.width == 192)
    }

    @Test("External monitor without notch defaults to Floating Pill in automatic mode")
    func externalDisplayFloatingPill() {
        let screen = ScreenDescriptor(
            frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
            safeAreaTop: 0,
            auxiliaryTopLeftWidth: 0,
            auxiliaryTopRightWidth: 0,
            displayID: 2,
            isBuiltIn: false
        )

        let geometry = NotchGeometryCalculator.calculate(for: screen, appearanceMode: .automatic)
        #expect(geometry.usesNotchAttachment == false)

        let idleDims = NotchGeometryCalculator.dimensions(for: .idle, geometry: geometry)
        #expect(idleDims.usesConcaveEars == false)
        #expect(idleDims.topOffset == 8)
        #expect(idleDims.topCornerRadius == idleDims.height / 2)
    }

    @Test("AppKit hit-test rect stays top-anchored inside panel coordinates")
    func appKitHitTestCoordinates() {
        let screen = ScreenDescriptor(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            safeAreaTop: 32,
            auxiliaryTopLeftWidth: 660,
            auxiliaryTopRightWidth: 660
        )
        let geometry = NotchGeometryCalculator.calculate(for: screen, appearanceMode: .automatic)
        let dims = NotchGeometryCalculator.dimensions(for: .expanded(.media), geometry: geometry)
        let appKitRect = geometry.pillRectInAppKit(for: dims)

        // Since topOffset == 0, the top edge in AppKit coordinates equals panelSize.height
        #expect(abs(appKitRect.maxY - geometry.panelSize.height) < 0.01)
        #expect(abs(appKitRect.height - dims.height) < 0.01)
    }
}
