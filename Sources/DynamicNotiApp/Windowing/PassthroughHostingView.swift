import AppKit
import SwiftUI

/// Custom NSHostingView that dynamically passes clicks/hover through to the Menu Bar
/// and underlying windows outside the current Dynamic Island pill geometry,
/// while supporting native Finder file drag-and-drop directly onto the island.
@MainActor
public final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    public var activeHitRectProvider: () -> CGRect = { .zero }
    public var onDragEnteredPanel: (() -> Void)?
    public var onDragExitedPanel: (() -> Void)?
    public var onFilesDropped: (([URL]) -> Void)?
    public var onMouseActivity: ((NSPoint) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    public required init(rootView: Content) {
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseActivity?(NSEvent.mouseLocation)
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseActivity?(NSEvent.mouseLocation)
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseActivity?(NSEvent.mouseLocation)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hitRect = activeHitRectProvider()
        guard hitRect.contains(point) else {
            return nil
        }
        return super.hitTest(point)
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    // MARK: - NSDraggingDestination

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard hasFileURLs(in: sender.draggingPasteboard) else { return [] }
        onDragEnteredPanel?()
        return .copy
    }

    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard hasFileURLs(in: sender.draggingPasteboard) else { return [] }
        return .copy
    }

    public override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDragExitedPanel?()
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = extractFileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }

    private func hasFileURLs(in pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    private func extractFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        guard let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return []
        }
        return objects
    }
}
