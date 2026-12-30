
import AppKit
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = root.appendingPathComponent("Packaging/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    let pad = CGFloat(size) * 0.08
    let outer = rect.insetBy(dx: pad, dy: pad)
    let radius = CGFloat(size) * 0.22

    // Outer anodized obsidian squircle background
    let bgPath = NSBezierPath(roundedRect: outer, xRadius: radius, yRadius: radius)
    let grad = NSGradient(colors: [
        NSColor(calibratedRed: 0.085, green: 0.098, blue: 0.112, alpha: 1.0),
        NSColor(calibratedRed: 0.035, green: 0.042, blue: 0.048, alpha: 1.0)
    ])!
    grad.draw(in: bgPath, angle: -90)

    NSColor(calibratedRed: 0.267, green: 0.839, blue: 0.173, alpha: 0.28).setStroke()
    bgPath.lineWidth = max(1.0, CGFloat(size) * 0.015)
    bgPath.stroke()

    // Matte dark PBT keycap base + top face
    let capBase = outer.insetBy(dx: CGFloat(size) * 0.14, dy: CGFloat(size) * 0.14)
    let capBasePath = NSBezierPath(roundedRect: capBase, xRadius: CGFloat(size) * 0.12, yRadius: CGFloat(size) * 0.12)
    NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.15, alpha: 1.0).setFill()
    capBasePath.fill()

    let capTop = NSRect(
        x: capBase.minX + CGFloat(size) * 0.055,
        y: capBase.minY + CGFloat(size) * 0.085,
        width: capBase.width - CGFloat(size) * 0.11,
        height: capBase.height - CGFloat(size) * 0.12
    )
    let capTopPath = NSBezierPath(roundedRect: capTop, xRadius: CGFloat(size) * 0.09, yRadius: CGFloat(size) * 0.09)
    let topGrad = NSGradient(colors: [
        NSColor(calibratedRed: 0.155, green: 0.180, blue: 0.205, alpha: 1.0),
        NSColor(calibratedRed: 0.095, green: 0.112, blue: 0.128, alpha: 1.0)
    ])!
    topGrad.draw(in: capTopPath, angle: -90)

    // Restrained Razer acid-green (#44D62C) acoustic stem glyph
    let barW = capTop.width * 0.09
    let centerX = capTop.midX
    let centerY = capTop.midY
    let heights: [CGFloat] = [0.24, 0.44, 0.28]
    let offsets: [CGFloat] = [-0.18, 0.0, 0.18]
    NSColor(calibratedRed: 0.267, green: 0.839, blue: 0.173, alpha: 1.0).setFill()
    for (hFrac, xFrac) in zip(heights, offsets) {
        let h = capTop.height * hFrac
        let r = NSRect(
            x: centerX + capTop.width * xFrac - barW / 2,
            y: centerY - h / 2,
            width: barW,
            height: h
        )
        NSBezierPath(roundedRect: r, xRadius: barW / 2, yRadius: barW / 2).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    try renderIcon(size: px).write(to: iconset.appendingPathComponent(name))
}
