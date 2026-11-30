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
        safeAreaTop > 0 && auxiliaryTopLeftWidth > 0 && auxiliaryTopRightWidth > 0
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

    /// Computes exact pill rect inside panel coordinate space (origin top-left in SwiftUI).
    public func pillRectInSwiftUI(for dimensions: IslandVisualDimensions) -> CGRect {
        let earPadding: CGFloat = dimensions.usesConcaveEars ? 14 : 0
        let totalWidth = dimensions.width + earPadding * 2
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
    public static let maxPanelWidth: CGFloat = 580
    public static let maxPanelHeight: CGFloat = 250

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
            let gap = screen.frame.width - screen.auxiliaryTopLeftWidth - screen.auxiliaryTopRightWidth
            computedNotchWidth = min(max(gap, 148), 260)
        } else {
            computedNotchWidth = usesNotchAttachment ? 186 : 156
        }

        let computedNotchHeight: CGFloat
        if screen.hasPhysicalNotch {
            computedNotchHeight = min(max(screen.safeAreaTop, 30), 42)
        } else {
            computedNotchHeight = usesNotchAttachment ? 32 : 28
        }

        let panelWidth = min(maxPanelWidth, screen.frame.width - 24)
        let panelHeight = min(maxPanelHeight, screen.frame.height * 0.45)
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
            let extraWings: CGFloat = hasDualActivities ? 156 : 112
            let height = max(baseHeight + 2, 34)
            return IslandVisualDimensions(
                width: min(baseWidth + extraWings, geometry.panelSize.width - 48),
                height: height,
                topCornerRadius: attached ? 0 : height / 2,
                bottomCornerRadius: attached ? 15 : height / 2,
                topOffset: floatingTopOffset,
                usesConcaveEars: attached
            )

        case .transientHUD(let hud):
            let extra: CGFloat
            switch hud {
            case .volume: extra = 148
            case .battery: extra = 152
            case .bluetooth: extra = 186
            case .customToast: extra = 204
            }
            let height = max(baseHeight + 8, 42)
            return IslandVisualDimensions(
                width: min(baseWidth + extra, geometry.panelSize.width - 40),
                height: height,
                topCornerRadius: attached ? 0 : height / 2,
                bottomCornerRadius: attached ? 18 : height / 2,
                topOffset: floatingTopOffset,
                usesConcaveEars: attached
            )

        case .dragTarget:
            let width = min(440, geometry.panelSize.width - 40)
            let height: CGFloat = 152
            return IslandVisualDimensions(
                width: width,
                height: height,
                topCornerRadius: attached ? 0 : 28,
                bottomCornerRadius: 28,
                topOffset: floatingTopOffset,
                usesConcaveEars: attached
            )

        case .expanded(let tab):
            let targetWidth: CGFloat
            let targetHeight: CGFloat
            switch tab {
            case .media:
                targetWidth = 496
                targetHeight = 196
            case .timer:
                targetWidth = 468
                targetHeight = 188
            case .shelf:
                targetWidth = 496
                targetHeight = 202
            case .calendar:
                targetWidth = 484
                targetHeight = 196
            case .mirror:
                targetWidth = 472
                targetHeight = 212
            }
            return IslandVisualDimensions(
                width: min(targetWidth, geometry.panelSize.width - 36),
                height: min(targetHeight, geometry.panelSize.height - 16),
                topCornerRadius: attached ? 0 : 30,
                bottomCornerRadius: 30,
                topOffset: floatingTopOffset,
                usesConcaveEars: attached
            )
        }
    }
}
