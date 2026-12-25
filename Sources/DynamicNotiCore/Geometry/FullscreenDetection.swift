import CoreGraphics

public enum FullscreenDetection {
    /// True when a window fills the whole display. Both use the global top-left coordinates of
    /// `CGWindowList` and `CGDisplayBounds`, so a fullscreen window on another display does not match.
    public static func isAnyWindow(_ windows: [CGRect], filling display: CGRect) -> Bool {
        windows.contains { window in
            abs(window.minX - display.minX) <= 2
                && abs(window.minY - display.minY) <= 2
                && abs(window.width - display.width) <= 2
                && abs(window.height - display.height) <= 2
        }
    }
}
