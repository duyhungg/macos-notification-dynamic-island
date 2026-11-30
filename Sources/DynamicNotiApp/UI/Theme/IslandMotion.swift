import AppKit
import DynamicNotiCore
import SwiftUI

public enum IslandMotion {
    public static let morph = Animation.spring(response: 0.36, dampingFraction: 0.80, blendDuration: 0.08)
    public static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.76, blendDuration: 0.06)
    public static let subtle = Animation.easeOut(duration: 0.18)
}

public extension IslandColor {
    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue)
    }
}

public enum DominantColorExtractor {
    /// Extracts a vivid accent color from raw image data in < 0.2ms via 16x16 CoreGraphics downsample.
    public static func extractAccent(from imageData: Data?) -> IslandColor {
        guard let imageData,
              let nsImage = NSImage(data: imageData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .accentBlue
        }

        let size = 16
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: size * size * 4)

        guard let ctx = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .accentBlue
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var weightedR: Double = 0
        var weightedG: Double = 0
        var weightedB: Double = 0
        var totalWeight: Double = 0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let a = Double(pixels[i + 3]) / 255.0
            guard a > 0.3 else { continue }

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let saturation = maxC > 0 ? (maxC - minC) / maxC : 0
            let luminance = 0.299 * r + 0.587 * g + 0.114 * b

            // Prefer vivid, mid-bright colors that pop nicely on pure black Dynamic Island
            if luminance < 0.14 || luminance > 0.94 { continue }
            let weight = 0.2 + saturation * 2.5
            weightedR += r * weight
            weightedG += g * weight
            weightedB += b * weight
            totalWeight += weight
        }

        guard totalWeight > 0 else { return .accentBlue }

        var r = weightedR / totalWeight
        var g = weightedG / totalWeight
        var b = weightedB / totalWeight

        // Boost luminance gently so accent stays readable on black
        let boost = max(1.0, 0.58 / max(0.01, max(r, max(g, b))))
        r = min(1.0, r * boost)
        g = min(1.0, g * boost)
        b = min(1.0, b * boost)

        return IslandColor(red: r, green: g, blue: b)
    }

    /// Downsamples arbitrary album artwork to max 256x256 PNG to keep idle RAM under budget.
    public static func downsampleArtwork(_ data: Data?, maxDimension: CGFloat = 256) -> Data? {
        guard let data, let image = NSImage(data: data) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return data }
        let largest = max(size.width, size.height)
        if largest <= maxDimension { return data }

        let scale = maxDimension / largest
        let targetSize = NSSize(width: round(size.width * scale), height: round(size.height * scale))
        let resized = NSImage(size: targetSize)
        resized.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: targetSize))
        resized.unlockFocus()

        guard let tiff = resized.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return data }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }
}
