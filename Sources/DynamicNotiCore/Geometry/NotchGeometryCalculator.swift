import CoreGraphics
import Foundation

public enum IslandAppearanceMode: String, Sendable, CaseIterable, Codable {
    case automatic = "Automatic"
    case notchAttached = "Notch Attached"
    case floatingPill = "Floating Pill"
}

public enum DisplaySelectionMode: String, Sendable, CaseIterable, Codable {
    case activeScreen = "Active Screen"
    case builtInOnly = "Built-in Display"
    case primaryScreen = "Primary Display"
}

public struct ScreenDescriptor: Sendable, Equatable {
    public let frame: CGRect
    public let safeAreaTop: CGFloat
    public let auxiliaryTopLeftWidth: CGFloat
    public let auxiliaryTopRightWidth: CGFloat
    public let displayID: UInt32
    public let isBuiltIn: Bool

    public init(
        frame: CGRect,
        safeAreaTop: CGFloat,
        auxiliaryTopLeftWidth: CGFloat,
        auxiliaryTopRightWidth: CGFloat,
        displayID: UInt32 = 0,
        isBuiltIn: Bool = true
    ) {
        self.frame = frame
        self.safeAreaTop = max(0, safeAreaTop)
        self.auxiliaryTopLeftWidth = max(0, auxiliaryTopLeftWidth)
        self.auxiliaryTopRightWidth = max(0, auxiliaryTopRightWidth)
        self.displayID = displayID
        self.isBuiltIn = isBuiltIn
    }

    public var hasPhysicalNotch: Bool {
        safeAreaTop > 0
    }
}

public struct IslandVisualDimensions: Sendable, Equatable {
    public let width: CGFloat
    public let height: CGFloat
    public let topCornerRadius: CGFloat
    public let bottomCornerRadius: CGFloat
    public let topOffset: CGFloat
    public let usesConcaveEars: Bool

    public init(
        width: CGFloat,
        height: CGFloat,
        topCornerRadius: CGFloat,
        bottomCornerRadius: CGFloat,
        topOffset: CGFloat,
        usesConcaveEars: Bool
    ) {
        self.width = width
        self.height = height
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
        self.topOffset = topOffset
        self.usesConcaveEars = usesConcaveEars
    }
}

public struct NotchGeometry: Sendable, Equatable {
    public let screen: ScreenDescriptor
    public let usesNotchAttachment: Bool
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat
    public let panelSize: CGSize
    public let panelFrame: CGRect

    public init(
        screen: ScreenDescriptor,
        usesNotchAttachment: Bool,
        notchWidth: CGFloat,
        notchHeight: CGFloat,
        panelSize: CGSize,
        panelFrame: CGRect
    ) {
        self.screen = screen
        self.usesNotchAttachment = usesNotchAttachment
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
        self.panelSize = panelSize
        self.panelFrame = panelFrame
    }

    /// Vertical height occupied by the hardware camera notch at top-center.
    /// Zero on non-notch / floating displays.
    public var topSafeInset: CGFloat {
        usesNotchAttachment ? notchHeight : 0
    }

    /// Horizontal center dead zone inside the top notch strip (physical notch width + bezel safety buffer).
    /// No text, icons, or interactive controls should be placed within this center span when y < topSafeInset.
    public var notchDeadZoneWidth: CGFloat {
        usesNotchAttachment ? (notchWidth + 16) : 0
    }

    /// Computes exact pill rect inside panel coordinate space (origin top-left in SwiftUI).
    public func pillRectInSwiftUI(for dimensions: IslandVisualDimensions) -> CGRect {
        let totalWidth = dimensions.width
        let x = (panelSize.width - totalWidth) / 2.0
        let y = dimensions.topOffset
        return CGRect(x: x, y: y, width: totalWidth, height: dimensions.height)
    }

    /// Converts pill rect into AppKit bottom-left coordinate space for NSView.hitTest(_:).
    public func pillRectInAppKit(for dimensions: IslandVisualDimensions, expansionMargin: CGFloat = 0) -> CGRect {
        let swiftUIRect = pillRectInSwiftUI(for: dimensions)
        let appKitY = panelSize.height - swiftUIRect.maxY
        return CGRect(
            x: swiftUIRect.origin.x - expansionMargin,
            y: appKitY - expansionMargin,
            width: swiftUIRect.width + expansionMargin * 2,
            height: swiftUIRect.height + expansionMargin * 2
        )
    }

    /// Top screen trigger zone in global AppKit coordinates for hover / drag detection.
    public func topHoverTriggerZone(for dimensions: IslandVisualDimensions, horizontalSlack: CGFloat = 20, verticalSlack: CGFloat = 12) -> CGRect {
        let pillAppKit = pillRectInAppKit(for: dimensions)
        return CGRect(
            x: panelFrame.origin.x + pillAppKit.origin.x - horizontalSlack,
            y: panelFrame.origin.y + pillAppKit.origin.y - verticalSlack,
            width: pillAppKit.width + horizontalSlack * 2,
            height: pillAppKit.height + verticalSlack * 2
        )
    }
}

public enum NotchGeometryCalculator {
    public static let maxPanelWidth: CGFloat = 640
    public static let maxPanelHeight: CGFloat = 330

    public static func calculate(
        for screen: ScreenDescriptor,
        appearanceMode: IslandAppearanceMode
    ) -> NotchGeometry {
        let usesNotchAttachment: Bool
        switch appearanceMode {
        case .automatic:
            usesNotchAttachment = screen.hasPhysicalNotch
        case .notchAttached:
            usesNotchAttachment = true
        case .floatingPill:
            usesNotchAttachment = false
        }

        let computedNotchWidth: CGFloat
        if screen.hasPhysicalNotch {
            if screen.auxiliaryTopLeftWidth > 0 && screen.auxiliaryTopRightWidth > 0 {
                let gap = screen.frame.width - screen.auxiliaryTopLeftWidth - screen.auxiliaryTopRightWidth
                computedNotchWidth = min(max(gap, 148), 320)
            } else {
                // Defensive safe width when macOS temporarily omits auxiliary areas
                computedNotchWidth = 216
            }
        } else {
            computedNotchWidth = usesNotchAttachment ? 190 : 156
        }

        let computedNotchHeight: CGFloat
        if screen.hasPhysicalNotch {
            computedNotchHeight = min(max(screen.safeAreaTop, 30), 54)
        } else {
            computedNotchHeight = usesNotchAttachment ? 32 : 28
        }

        let panelWidth = min(maxPanelWidth, screen.frame.width - 24)
        let panelHeight = min(maxPanelHeight, screen.frame.height * 0.52)
        let panelX = screen.frame.midX - (panelWidth / 2.0)
        let panelY = screen.frame.maxY - panelHeight

        return NotchGeometry(
            screen: screen,
            usesNotchAttachment: usesNotchAttachment,
            notchWidth: computedNotchWidth,
            notchHeight: computedNotchHeight,
            panelSize: CGSize(width: panelWidth, height: panelHeight),
            panelFrame: CGRect(x: panelX, y: panelY, width: panelWidth, height: panelHeight)
        )
    }

    public static func dimensions(
        for phase: IslandPhase,
        geometry: NotchGeometry,
        hasDualActivities: Bool = false
    ) -> IslandVisualDimensions {
        let attached = geometry.usesNotchAttachment
        let floatingTopOffset: CGFloat = attached ? 0 : 8
        let baseWidth = geometry.notchWidth
        let baseHeight = geometry.notchHeight
        let safeTop = geometry.topSafeInset
        let maxContentWidth = geometry.panelSize.width - 40
        let maxContentHeight = geometry.panelSize.height - 28

        switch phase {
        case .hidden:
            return IslandVisualDimensions(
                width: attached ? baseWidth : 120,
                height: attached ? max(baseHeight - 4, 24) : 22,
                topCornerRadius: attached ? 0 : 11,
                bottomCornerRadius: attached ? 10 : 11,
                topOffset: attached ? -baseHeight : -36,
                usesConcaveEars: attached
            )

        case .idle:
            return IslandVisualDimensions(
                width: baseWidth,
                height: baseHeight,
                topCornerRadius: attached ? 0 : baseHeight / 2,
                bottomCornerRadius: attached ? 12 : baseHeight / 2,
                topOffset: floatingTopOffset,
                usesConcaveEars: attached
            )

        case .compact:
            // Sleek left & right visible wings strictly outside notchDeadZoneWidth
            let wingSpan: CGFloat = hasDualActivities ? 146 : 98
            let targetWidth = attached ? (geometry.notchDeadZoneWidth + wingSpan) : (baseWidth + wingSpan)
            let height = max(baseHeight + 2, 34)
            return IslandVisualDimensions(
                width: min(targetWidth, maxContentWidth),
                height: height,
                topCornerRadius: attached ? 0 : height / 2,
                bottomCornerRadius: attached ? 15 : height / 2,
                topOffset: floatingTopOffset,
                usesConcaveEars: attached
            )

        case .transientHUD(let hud):
            switch hud {
            case .volume, .brightness, .battery, .capsLock, .inputSource:
                // Split-wing inline HUD flanking the hardware notch with >= 112pt clear space on each side
                let targetWidth = attached ? (geometry.notchDeadZoneWidth + 236) : 336
                let height = max(baseHeight + 4, 38)
                return IslandVisualDimensions(
                    width: min(targetWidth, maxContentWidth),
                    height: height,
                    topCornerRadius: attached ? 0 : height / 2,
                    bottomCornerRadius: attached ? 16 : height / 2,
                    topOffset: floatingTopOffset,
                    usesConcaveEars: attached
                )

            case .bluetooth, .screenshot, .downloadComplete, .customToast:
                // Text-rich HUDs drop below the hardware notch so titles/subtitles are NEVER obstructed
                let targetWidth = attached ? max(geometry.notchDeadZoneWidth + 140, 360) : 356
                let height = attached ? (safeTop + 54) : 52
                return IslandVisualDimensions(
                    width: min(targetWidth, maxContentWidth),
                    height: min(height, maxContentHeight),
                    topCornerRadius: attached ? 0 : 22,
                    bottomCornerRadius: 22,
                    topOffset: floatingTopOffset,
                    usesConcaveEars: attached
                )
            }

        case .dragTarget:
            let width = min(max(geometry.notchDeadZoneWidth + 210, 456), maxContentWidth)
            let height = min(safeTop + 146, maxContentHeight)
            return IslandVisualDimensions(
                width: width,
                height: height,
                topCornerRadius: attached ? 0 : 28,
                bottomCornerRadius: 28,
                topOffset: floatingTopOffset,
                usesConcaveEars: attached
            )

        case .expanded(let tab):
            // Ensure width accommodates physical notch + generous left/right header flanks,
            // and height includes topSafeInset so tabs and widget content sit 100% below the hardware notch.
            let baseDeckWidth: CGFloat
            let baseDeckHeight: CGFloat
            switch tab {
            case .media:
                baseDeckWidth = 556
                baseDeckHeight = 204
            case .timer:
                baseDeckWidth = 556
                baseDeckHeight = 196
            case .shelf:
                baseDeckWidth = 556
                baseDeckHeight = 210
            case .clipboard:
                baseDeckWidth = 556
                baseDeckHeight = 222
            case .codes:
                baseDeckWidth = 556
                baseDeckHeight = 228
            case .notes:
                baseDeckWidth = 556
                baseDeckHeight = 224
            case .calendar:
                baseDeckWidth = 556
                baseDeckHeight = 210
            case .mirror:
                baseDeckWidth = 556
                baseDeckHeight = 232
            case .system:
                baseDeckWidth = 556
                baseDeckHeight = 204
            }

            let minWidthForNotch = attached ? (geometry.notchDeadZoneWidth + 280) : baseDeckWidth
            let finalWidth = min(max(baseDeckWidth, minWidthForNotch), maxContentWidth)
            // The notch layout's tab bar stacks icons above labels, so it is taller than the floating header
            let tabBarExtra: CGFloat = attached ? 16 : 0
            let finalHeight = min(baseDeckHeight + tabBarExtra + safeTop, maxContentHeight)

            return IslandVisualDimensions(
                width: finalWidth,
                height: finalHeight,
                topCornerRadius: attached ? 0 : 30,
                bottomCornerRadius: 30,
                topOffset: floatingTopOffset,
                usesConcaveEars: attached
            )
        }
    }
}
