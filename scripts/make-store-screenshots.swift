// Composes the Mac App Store screenshots (2880 x 1800) from the PNGs that
// `--snapshot` writes: a headline on the left, the captured UI on the right.
//
//   swift scripts/make-store-screenshots.swift <snapshot folder> <output folder>
//
// Capture from the sandboxed (App Store) build, so the images show what
// store customers get.
import AppKit

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write("usage: make-store-screenshots.swift <snapshots> <output>\n".data(using: .utf8)!)
    exit(2)
}
let input = URL(fileURLWithPath: args[1])
let output = URL(fileURLWithPath: args[2])
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let width = 2880, height = 1800

struct Shot {
    let file: String
    let headline: String
    let detail: String
}

let shots = [
    Shot(file: "popover-dark.png",
         headline: "How much of your Mac are you really using?",
         detail: "One bar per core in the menu bar. Click for live charts and a verdict in plain words."),
    Shot(file: "dashboard-dark.png",
         headline: "Every core, over time",
         detail: "A heatmap of each core, time at load, memory pressure, GPU, disk and network, with up to 30 days of history."),
    Shot(file: "widgets-dark.png",
         headline: "On your desktop, too",
         detail: "Widgets in three sizes show the last hour at a glance."),
]

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

for (index, shot) in shots.enumerated() {
    guard let image = NSImage(contentsOf: input.appendingPathComponent(shot.file)),
          let rep = image.representations.first else {
        FileHandle.standardError.write("missing \(shot.file)\n".data(using: .utf8)!)
        exit(1)
    }
    let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    canvas.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)

    // The icon's navy, darkening toward the bottom.
    NSGradient(starting: color(0x1A2C4A), ending: color(0x0B1424))!
        .draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)

    // The UI on the right, as large as fits with a margin.
    let pixelSize = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    let textWidth: CGFloat = 1040
    let margin: CGFloat = 120
    let area = NSRect(x: margin + textWidth + 100, y: margin,
                      width: CGFloat(width) - margin * 2 - textWidth - 100, height: CGFloat(height) - margin * 2)
    let scale = min(area.width / pixelSize.width, area.height / pixelSize.height)
    let drawn = NSSize(width: pixelSize.width * scale, height: pixelSize.height * scale)
    let frame = NSRect(x: area.midX - drawn.width / 2, y: area.midY - drawn.height / 2,
                       width: drawn.width, height: drawn.height)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
    shadow.shadowBlurRadius = 60
    shadow.shadowOffset = NSSize(width: 0, height: -20)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    let clip = NSBezierPath(roundedRect: frame, xRadius: 28, yRadius: 28)
    color(0x191919).setFill()
    clip.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    clip.addClip()
    image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()

    // The headline and its detail, vertically centred on the left.
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 6
    let headline = NSAttributedString(string: shot.headline, attributes: [
        .font: NSFont.systemFont(ofSize: 112, weight: .bold),
        .foregroundColor: NSColor.white,
        .paragraphStyle: paragraph,
    ])
    let detail = NSAttributedString(string: shot.detail, attributes: [
        .font: NSFont.systemFont(ofSize: 56, weight: .regular),
        .foregroundColor: NSColor.white.withAlphaComponent(0.72),
        .paragraphStyle: paragraph,
    ])
    let bounds = NSSize(width: textWidth, height: CGFloat(height))
    let headlineHeight = headline.boundingRect(with: bounds, options: [.usesLineFragmentOrigin]).height
    let detailHeight = detail.boundingRect(with: bounds, options: [.usesLineFragmentOrigin]).height
    let gap: CGFloat = 48
    let top = (CGFloat(height) + headlineHeight + gap + detailHeight) / 2
    headline.draw(with: NSRect(x: margin, y: top - headlineHeight, width: textWidth, height: headlineHeight),
                  options: [.usesLineFragmentOrigin])
    detail.draw(with: NSRect(x: margin, y: top - headlineHeight - gap - detailHeight, width: textWidth, height: detailHeight),
                options: [.usesLineFragmentOrigin])

    NSGraphicsContext.restoreGraphicsState()
    let name = String(format: "%02d-%@", index + 1, shot.file.replacingOccurrences(of: "-dark", with: ""))
    try canvas.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
    print("wrote \(name)")
}
