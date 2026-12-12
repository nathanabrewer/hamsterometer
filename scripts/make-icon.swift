// Renders the app icon at every size macOS needs and writes the asset catalog.
// Usage: swift scripts/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset
import AppKit
import CoreGraphics
import Foundation

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.appiconset")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s / 1024, y: s / 1024)

    // macOS icon grid: an 824pt rounded square centered on a 1024 canvas.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(color(0x0F1B2D))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let background = CGGradient(colorsSpace: space, colors: [color(0x1C3352), color(0x0B1422)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(background, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // Bars: a row of cores at different loads.
    let heights: [CGFloat] = [0.46, 0.72, 0.58, 0.88, 0.66, 0.80, 0.52]
    let plot = CGRect(x: 205, y: 225, width: 614, height: 520)
    let gap: CGFloat = 26
    let barWidth = (plot.width - gap * CGFloat(heights.count - 1)) / CGFloat(heights.count)
    let barGradient = CGGradient(colorsSpace: space, colors: [color(0x84B9F3), color(0x257DE0)] as CFArray, locations: [0, 1])!
    for (i, h) in heights.enumerated() {
        let rect = CGRect(x: plot.minX + CGFloat(i) * (barWidth + gap), y: plot.minY, width: barWidth, height: plot.height * h)
        ctx.saveGState()
        let r = barWidth * 0.28
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX + r, y: rect.maxY), radius: r)
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY - r), radius: r)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(barGradient, start: CGPoint(x: 0, y: plot.minY + plot.height), end: CGPoint(x: 0, y: plot.minY), options: [])
        ctx.restoreGState()
    }

    // Baseline.
    ctx.setFillColor(color(0xFFFFFF, 0.35))
    ctx.fill(CGRect(x: plot.minX - 10, y: plot.minY - 14, width: plot.width + 20, height: 6))

    // The ceiling: the dashed line marks capacity; the space under it is headroom.
    ctx.setStrokeColor(color(0xFFFFFF, 0.85))
    ctx.setLineWidth(12)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [34, 30])
    let ceiling = plot.maxY + 30
    ctx.move(to: CGPoint(x: plot.minX - 10, y: ceiling))
    ctx.addLine(to: CGPoint(x: plot.maxX + 10, y: ceiling))
    ctx.strokePath()
    ctx.restoreGState()

    // Hairline edge highlight.
    ctx.addPath(shape)
    ctx.setStrokeColor(color(0xFFFFFF, 0.10))
    ctx.setLineWidth(4)
    ctx.strokePath()

    let image = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: image)
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var images: [[String: String]] = []
for entry in entries {
    let pixels = entry.points * entry.scale
    let name = "icon_\(entry.points)x\(entry.points)\(entry.scale == 2 ? "@2x" : "").png"
    try render(size: pixels).write(to: output.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(entry.points)x\(entry.points)", "scale": "\(entry.scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: output.appendingPathComponent("Contents.json"))
print("Wrote \(entries.count) icons to \(output.path)")
