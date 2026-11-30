import AppKit
import Foundation

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: swift generate_icon.swift <output_icns_path>\n", stderr)
    exit(1)
}

let outputPath = URL(fileURLWithPath: CommandLine.arguments[1])
let entries: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

func renderPNG(size: Int) -> Data? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let rect = CGRect(x: 0, y: 0, width: s, height: s)
    let margin = s * 0.08
    let bgRect = rect.insetBy(dx: margin, dy: margin)
    let cornerRadius = bgRect.width * 0.225

    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    // Deep obsidian-to-indigo gradient background
    let colors = [
        CGColor(colorSpace: colorSpace, components: [0.08, 0.09, 0.14, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.02, 0.02, 0.04, 1.0])!
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: s * 0.5, y: bgRect.maxY),
            end: CGPoint(x: s * 0.5, y: bgRect.minY),
            options: []
        )
    }

    // Subtle radial aurora accent
    let glowColors = [
        CGColor(colorSpace: colorSpace, components: [0.24, 0.52, 1.0, 0.36])!,
        CGColor(colorSpace: colorSpace, components: [0.56, 0.28, 1.0, 0.18])!,
        CGColor(colorSpace: colorSpace, components: [0.0, 0.0, 0.0, 0.0])!
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.56),
            startRadius: s * 0.02,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.56),
            endRadius: s * 0.44,
            options: []
        )
    }

    // Center Dynamic Island Pill
    let pillW = bgRect.width * 0.68
    let pillH = bgRect.height * 0.24
    let pillRect = CGRect(
        x: (s - pillW) / 2,
        y: (s - pillH) / 2,
        width: pillW,
        height: pillH
    )
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)

    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.0, 0.0, 0.0, 1.0])!)
    ctx.addPath(pillPath)
    ctx.fillPath()

    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.22])!)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.addPath(pillPath)
    ctx.strokePath()

    // Glowing green waveform dot (left)
    let dotR = pillH * 0.26
    let leftDot = CGRect(
        x: pillRect.minX + pillH * 0.32,
        y: pillRect.midY - dotR,
        width: dotR * 2,
        height: dotR * 2
    )
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.20, 0.86, 0.52, 1.0])!)
    ctx.fillEllipse(in: leftDot)

    // Mini equalizer bars (right)
    let barHeights: [CGFloat] = [0.28, 0.52, 0.36, 0.44]
    let barWidth = max(1.0, pillH * 0.11)
    let barSpacing = pillH * 0.17
    let startX = pillRect.maxX - pillH * 0.36 - CGFloat(barHeights.count - 1) * barSpacing
    for (idx, hRatio) in barHeights.enumerated() {
        let bh = pillH * hRatio
        let bx = startX + CGFloat(idx) * barSpacing - barWidth / 2
        let by = pillRect.midY - bh / 2
        let barRect = CGRect(x: bx, y: by, width: barWidth, height: bh)
        let barPath = CGPath(roundedRect: barRect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.42, 0.72, 1.0, 0.95])!)
        ctx.addPath(barPath)
        ctx.fillPath()
    }

    ctx.restoreGState()
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.14])!)
    ctx.setLineWidth(max(1.0, s * 0.01))
    ctx.addPath(bgPath)
    ctx.strokePath()

    guard let image = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: image)
    return rep.representation(using: .png, properties: [:])
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

var cache: [Int: Data] = [:]
var body = Data()

for (tag, px) in entries {
    let png: Data
    if let cached = cache[px] {
        png = cached
    } else if let rendered = renderPNG(size: px) {
        cache[px] = rendered
        png = rendered
    } else {
        continue
    }

    body.append(contentsOf: tag.utf8)
    appendUInt32BE(UInt32(8 + png.count), to: &body)
    body.append(png)
}

var icns = Data("icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icns)
icns.append(body)

try icns.write(to: outputPath)
