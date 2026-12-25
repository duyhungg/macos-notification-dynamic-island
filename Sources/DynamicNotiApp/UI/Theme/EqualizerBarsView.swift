import AppKit
import SwiftUI

/// Animated equalizer bars drawn with Core Animation. The window server plays the looping
/// keyframes, so SwiftUI does not have to lay out the island again for every frame.
public struct EqualizerBarsView: View {
    public let isAnimating: Bool
    public let color: Color
    public var barCount: Int = 4
    public var maxHeight: CGFloat = 14

    public init(isAnimating: Bool, color: Color, barCount: Int = 4, maxHeight: CGFloat = 14) {
        self.isAnimating = isAnimating
        self.color = color
        self.barCount = barCount
        self.maxHeight = maxHeight
    }

    public var body: some View {
        EqualizerBarsRepresentable(isAnimating: isAnimating, color: color, barCount: barCount, maxHeight: maxHeight)
            .frame(width: EqualizerBarsNSView.width(barCount: barCount), height: maxHeight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct EqualizerBarsRepresentable: NSViewRepresentable {
    let isAnimating: Bool
    let color: Color
    let barCount: Int
    let maxHeight: CGFloat

    func makeNSView(context: Context) -> EqualizerBarsNSView {
        EqualizerBarsNSView()
    }

    func updateNSView(_ view: EqualizerBarsNSView, context: Context) {
        view.update(isAnimating: isAnimating, color: NSColor(color).cgColor, barCount: barCount, maxHeight: maxHeight)
    }
}

final class EqualizerBarsNSView: NSView {
    private static let barWidth: CGFloat = 2.4
    private static let spacing: CGFloat = 2
    private static let minimumHeight: CGFloat = 3
    private static let restingRatio: CGFloat = 0.28
    private static let animationKey = "equalizer"

    private var bars: [CALayer] = []
    private var isAnimating = false
    private var maxHeight: CGFloat = 0

    static func width(barCount: Int) -> CGFloat {
        CGFloat(barCount) * barWidth + CGFloat(max(0, barCount - 1)) * spacing
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func update(isAnimating: Bool, color: CGColor, barCount: Int, maxHeight: CGFloat) {
        let needsRebuild = bars.count != barCount || self.maxHeight != maxHeight
        let needsAnimationChange = needsRebuild || self.isAnimating != isAnimating
        self.isAnimating = isAnimating
        self.maxHeight = maxHeight

        withoutImplicitAnimations {
            if needsRebuild {
                bars.forEach { $0.removeFromSuperlayer() }
                bars = (0..<barCount).map { _ in
                    let bar = CALayer()
                    bar.cornerRadius = Self.barWidth / 2
                    bar.bounds.size = CGSize(width: Self.barWidth, height: height(ratio: Self.restingRatio))
                    layer?.addSublayer(bar)
                    return bar
                }
                positionBars()
            }
            bars.forEach { $0.backgroundColor = color }
        }
        if needsAnimationChange {
            syncAnimations()
        }
    }

    override func layout() {
        super.layout()
        withoutImplicitAnimations(positionBars)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Core Animation drops running animations when a layer leaves its window.
        syncAnimations()
    }

    private func positionBars() {
        for (index, bar) in bars.enumerated() {
            let x = CGFloat(index) * (Self.barWidth + Self.spacing) + Self.barWidth / 2
            bar.position = CGPoint(x: x, y: bounds.midY)
        }
    }

    private func syncAnimations() {
        for (index, bar) in bars.enumerated() {
            if isAnimating && window != nil {
                bar.add(waveAnimation(forBar: index), forKey: Self.animationKey)
            } else {
                bar.removeAnimation(forKey: Self.animationKey)
            }
        }
    }

    private func height(ratio: CGFloat) -> CGFloat {
        max(Self.minimumHeight, maxHeight * ratio)
    }

    /// Two waves whose speeds are in a 5:3 ratio, so five turns of the faster one loop seamlessly.
    private func waveAnimation(forBar index: Int) -> CAKeyframeAnimation {
        let speed = 5.4 + Double(index) * 1.35
        let phase = Double(index) * 1.1
        let steps = 80

        let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
        animation.values = (0...steps).map { step in
            let angle = Double(step) / Double(steps) * 10 * .pi
            let wave = (sin(angle + phase) + 1) * 0.5
            let secondary = (cos(angle * 0.6 - phase) + 1) * 0.5
            return height(ratio: 0.22 + 0.78 * (wave * 0.65 + secondary * 0.35))
        }
        animation.duration = 10 * .pi / speed
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
        return animation
    }

    private func withoutImplicitAnimations(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}
