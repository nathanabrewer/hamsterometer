import AppKit
import HamsterometerKit
import SwiftUI

/// Renders live views to PNG: backs "Save Image…" in the dashboard, and the
/// `--snapshot` launch argument used to capture the UI for documentation.
@MainActor
enum Snapshotter {
    /// Renders `view` at its full height in an off-screen window, so content
    /// below a scroll fold is included.
    static func render<V: View>(_ view: V, width: CGFloat, appearance: NSAppearance? = nil) async -> Data? {
        let host = NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true))
        host.appearance = appearance
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        let data = capture(host)
        window.orderOut(nil)
        // Tear the view down so its onDisappear handlers run (e.g. the
        // process list stops its scan loop).
        window.contentView = nil
        window.close()
        return data
    }

    /// Captures a view over an opaque background. Views drawn on a window or
    /// popover material leave their backdrop transparent, which would make
    /// light text invisible in the saved image.
    static func capture(_ view: NSView, background: NSColor = .windowBackgroundColor) -> Data? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let output = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: rep.pixelsWide, pixelsHigh: rep.pixelsHigh,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        output.size = rep.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            background.setFill()
            NSRect(origin: .zero, size: rep.size).fill()
        }
        rep.draw(in: NSRect(origin: .zero, size: rep.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return output.representation(using: .png, properties: [:])
    }

    /// The menu bar item drawn on a light and a dark menu bar, side by side.
    static func menuBarPreview(_ image: NSImage) -> Data? {
        let padding: CGFloat = 8
        let barHeight: CGFloat = 26
        let size = NSSize(width: image.size.width + padding * 2, height: barHeight * 2)
        let scale: CGFloat = 3
        guard let output = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        output.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
        for (index, (bar, ink)) in [(NSColor(white: 0.93, alpha: 1), NSColor.black), (NSColor(white: 0.16, alpha: 1), NSColor.white)].enumerated() {
            let row = NSRect(x: 0, y: CGFloat(1 - index) * barHeight, width: size.width, height: barHeight)
            bar.setFill()
            row.fill()
            let tinted = NSImage(size: image.size, flipped: false) { rect in
                image.draw(in: rect)
                ink.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: NSRect(x: padding, y: row.minY + (barHeight - image.size.height) / 2, width: image.size.width, height: image.size.height))
        }
        NSGraphicsContext.restoreGraphicsState()
        return output.representation(using: .png, properties: [:])
    }

    static func save(_ data: Data, suggestedName: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url)
        }
    }
}
