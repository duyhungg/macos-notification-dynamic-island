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
        #expect(geometry.topSafeInset == 32)
        #expect(geometry.notchDeadZoneWidth == 208)
        #expect(geometry.panelFrame.maxY == 982)
        #expect(abs(geometry.panelFrame.midX - 756) < 0.01)

        let idleDims = NotchGeometryCalculator.dimensions(for: .idle, geometry: geometry)
        #expect(idleDims.usesConcaveEars == true)
        #expect(idleDims.topOffset == 0)
        #expect(idleDims.width == 192)
    }

    @Test("External monitor without notch defaults to Floating Pill with zero topSafeInset")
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
        #expect(geometry.topSafeInset == 0)
        #expect(geometry.notchDeadZoneWidth == 0)

        let idleDims = NotchGeometryCalculator.dimensions(for: .idle, geometry: geometry)
        #expect(idleDims.usesConcaveEars == false)
        #expect(idleDims.topOffset == 8)
        #expect(idleDims.topCornerRadius == idleDims.height / 2)
    }

    @Test("All MacBook models & Retina scalings guarantee clear notch wings and unobstructed expanded height")
    func allMacBookModelsClearPhysicalNotch() {
        let profiles: [(String, ScreenDescriptor)] = [
            ("MacBook Air 13 M2/M3/M4", ScreenDescriptor(frame: CGRect(x: 0, y: 0, width: 1470, height: 956), safeAreaTop: 37, auxiliaryTopLeftWidth: 634, auxiliaryTopRightWidth: 634)),
            ("MacBook Air 15 M2/M3/M4", ScreenDescriptor(frame: CGRect(x: 0, y: 0, width: 1710, height: 1107), safeAreaTop: 37, auxiliaryTopLeftWidth: 760, auxiliaryTopRightWidth: 760)),
            ("MacBook Pro 14 Default", ScreenDescriptor(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32, auxiliaryTopLeftWidth: 660, auxiliaryTopRightWidth: 660)),
            ("MacBook Pro 14 Larger Text", ScreenDescriptor(frame: CGRect(x: 0, y: 0, width: 1147, height: 745), safeAreaTop: 43, auxiliaryTopLeftWidth: 447, auxiliaryTopRightWidth: 447)),
            ("MacBook Pro 16 Default", ScreenDescriptor(frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), safeAreaTop: 37, auxiliaryTopLeftWidth: 770, auxiliaryTopRightWidth: 770)),
            ("Notch with missing aux fallback", ScreenDescriptor(frame: CGRect(x: 0, y: 0, width: 1470, height: 956), safeAreaTop: 37, auxiliaryTopLeftWidth: 0, auxiliaryTopRightWidth: 0))
        ]

        for (_, screen) in profiles {
            let geo = NotchGeometryCalculator.calculate(for: screen, appearanceMode: .automatic)
            #expect(geo.usesNotchAttachment == true)
            #expect(geo.topSafeInset >= 30)
            #expect(geo.notchDeadZoneWidth == geo.notchWidth + 16)

            // Compact wings must clear notch dead zone by >= 44pt on each side
            let compactDims = NotchGeometryCalculator.dimensions(for: .compact, geometry: geo)
            let eachCompactWing = (compactDims.width - geo.notchDeadZoneWidth) / 2
            #expect(eachCompactWing >= 44)

            // Volume/Battery inline HUD wings must clear notch dead zone by >= 100pt on each side
            let volDims = NotchGeometryCalculator.dimensions(for: .transientHUD(.volume(level: 0.6, isMuted: false)), geometry: geo)
            let eachHUDWing = (volDims.width - geo.notchDeadZoneWidth) / 2
            #expect(eachHUDWing >= 100)

            // Toast/Bluetooth HUD must drop cleanly below topSafeInset
            let toastDims = NotchGeometryCalculator.dimensions(for: .transientHUD(.customToast(title: "Hi", subtitle: nil, symbolName: "sparkles", accentColor: .accentBlue)), geometry: geo)
            #expect(toastDims.height >= geo.topSafeInset + 48)

            // Expanded tabs must fit completely inside panelSize AND clear topSafeInset
            for tab in IslandTab.allCases {
                let expDims = NotchGeometryCalculator.dimensions(for: .expanded(tab), geometry: geo)
                #expect(expDims.height >= geo.topSafeInset + 180)
                #expect(expDims.height < geo.panelSize.height)
                #expect(expDims.width < geo.panelSize.width)
                let eachFlank = (expDims.width - geo.notchDeadZoneWidth) / 2
                #expect(eachFlank >= 100)
            }
        }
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
