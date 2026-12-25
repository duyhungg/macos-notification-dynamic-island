import CryptoKit
import DynamicNotiCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns copied image data into a full-quality PNG entry with a small preview, off the main thread.
enum ClipboardImage {
    static func makeEntry(from data: Data, copiedAt: Date) async -> ClipboardEntry? {
        await Task.detached(priority: .utility) { process(data, copiedAt: copiedAt) }.value
    }

    private static func process(_ data: Data, copiedAt: Date) -> ClipboardEntry? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }

        // Already a PNG: keep the exact bytes. TIFF is uncompressed, so convert it without losing quality.
        let isPNG = (CGImageSourceGetType(source) as String?) == UTType.png.identifier
        guard let png = isPNG ? data : encodePNG({ CGImageDestinationAddImageFromSource($0, source, 0, nil) })
        else { return nil }

        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 96
        ] as [CFString: Any]
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
            .flatMap { image in encodePNG { CGImageDestinationAddImage($0, image, nil) } }

        let digest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        return ClipboardEntry(
            kind: .image(png, pixelWidth: width, pixelHeight: height),
            previewText: "Image (\(width)×\(height))",
            dedupKey: "img:\(digest)",
            copiedAt: copiedAt,
            thumbnail: thumbnail
        )
    }

    private static func encodePNG(_ addImage: (CGImageDestination) -> Void) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        addImage(destination)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
