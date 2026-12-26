import AppKit

/// Borderless, non-activating panel positioned above the macOS Menu Bar
/// so the Dynamic Island integrates seamlessly with the hardware notch
/// without ever stealing keyboard focus from active applications.
@MainActor
public final class IslandPanel: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]

        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        // Start click-through so the transparent panel envelope NEVER blocks apps below the notch.
        // IslandWindowController flips this to false ONLY while the cursor is inside the visible pill or during file drag.
        ignoresMouseEvents = true
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        animationBehavior = .none
    }

    public var canBecomeKeyProvider: () -> Bool = { false }

    public var onKeyboardFocusChanged: ((Bool) -> Void)?

    public override func becomeKey() {
        super.becomeKey()
        onKeyboardFocusChanged?(true)
    }

    public override func resignKey() {
        super.resignKey()
        onKeyboardFocusChanged?(false)
    }

    public override var canBecomeKey: Bool { canBecomeKeyProvider() }
    public override var canBecomeMain: Bool { false }
}
