import DynamicNotiCore
import SwiftUI

/// Authentic Apple Dynamic Island shape.
/// When attached to the hardware notch, renders smooth concave top "ears" curving
/// into the bezel and continuous bottom corners. When floating, renders a sleek pill.
public struct NotchShape: InsettableShape {
    public var topCornerRadius: CGFloat
    public var bottomCornerRadius: CGFloat
    public var earRadius: CGFloat
    private var insetAmount: CGFloat = 0

    public init(
        topCornerRadius: CGFloat = 0,
        bottomCornerRadius: CGFloat = 14,
        earRadius: CGFloat = 10
    ) {
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
        self.earRadius = earRadius
    }

    public func inset(by amount: CGFloat) -> NotchShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get {
            AnimatablePair(AnimatablePair(topCornerRadius, bottomCornerRadius), earRadius)
        }
        set {
            topCornerRadius = newValue.first.first
            bottomCornerRadius = newValue.first.second
            earRadius = newValue.second
        }
    }

    public func path(in rawRect: CGRect) -> Path {
        let rect = rawRect.insetBy(dx: insetAmount, dy: insetAmount)
        let ear = max(0, min(earRadius, rect.width * 0.12, rect.height * 0.45))

        if ear <= 0.5 {
            // Floating Pill / Rounded Rectangle mode
            let rTop = min(topCornerRadius, rect.height / 2, rect.width / 2)
            let rBottom = min(bottomCornerRadius, rect.height / 2, rect.width / 2)
            return roundedPath(in: rect, topRadius: rTop, bottomRadius: rBottom)
        }

        // Notch-attached mode with smooth concave outer ears at the top edge
        let bodyMinX = rect.minX + ear
        let bodyMaxX = rect.maxX - ear
        let rBottom = min(bottomCornerRadius, (bodyMaxX - bodyMinX) / 2, max(0, rect.height - ear))

        var path = Path()
        // Start at top-left outer ear tip
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Concave curve inward from top bezel into left vertical wall
        path.addQuadCurve(
            to: CGPoint(x: bodyMinX, y: rect.minY + ear),
            control: CGPoint(x: bodyMinX, y: rect.minY)
        )

        // Left wall down to bottom-left curve
        path.addLine(to: CGPoint(x: bodyMinX, y: rect.maxY - rBottom))

        // Bottom-left rounded corner
        path.addQuadCurve(
            to: CGPoint(x: bodyMinX + rBottom, y: rect.maxY),
            control: CGPoint(x: bodyMinX, y: rect.maxY)
        )

        // Bottom edge
        path.addLine(to: CGPoint(x: bodyMaxX - rBottom, y: rect.maxY))

        // Bottom-right rounded corner
        path.addQuadCurve(
            to: CGPoint(x: bodyMaxX, y: rect.maxY - rBottom),
            control: CGPoint(x: bodyMaxX, y: rect.maxY)
        )

        // Right wall up to concave top-right ear
        path.addLine(to: CGPoint(x: bodyMaxX, y: rect.minY + ear))

        // Concave curve outward into top bezel
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: bodyMaxX, y: rect.minY)
        )

        path.closeSubpath()
        return path
    }

    private func roundedPath(in rect: CGRect, topRadius: CGFloat, bottomRadius: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + topRadius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - topRadius, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + topRadius),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRadius))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - bottomRadius, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + bottomRadius, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - bottomRadius),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + topRadius))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topRadius, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}
