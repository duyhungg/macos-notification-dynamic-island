import AppKit
import ImageIO

/// Small shelf pictures, drawn off the main thread: a preview for images, the Finder icon for everything else.
enum FileIconLoader {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "gif", "webp"]
    private static let pixelSize = 96

    @MainActor
    static func load(_ url: URL) async -> NSImage? {
        let image = await Task.detached(priority: .userInitiated) { render(url) }.value
        return image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width / 2, height: $0.height / 2)) }
    }

    private static func render(_ url: URL) -> CGImage? {
        if imageExtensions.contains(url.pathExtension.lowercased()),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: pixelSize
           ] as CFDictionary) {
            return preview
        }
        var rect = CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize)
        guard let icon = NSWorkspace.shared.icon(forFile: url.path).cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let context = CGContext(
                  data: nil, width: pixelSize, height: pixelSize, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(icon, in: rect)
        return context.makeImage()
    }
}
