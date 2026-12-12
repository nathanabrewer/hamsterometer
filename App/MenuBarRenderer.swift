import AppKit
import HamsterometerKit

/// Draws the status item as a single template image, so macOS tints it to
/// match the menu bar (light, dark, or tinted wallpaper) on its own.
@MainActor
enum MenuBarRenderer {
    private static let height: CGFloat = 18
    private static let spacing: CGFloat = 6
    private static let captionFont = NSFont.systemFont(ofSize: 7, weight: .semibold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)

    private struct Segment {
        var width: CGFloat
        var draw: (CGRect) -> Void
    }

    static func image(for monitor: Monitor) -> NSImage {
        let prefs = monitor.prefs
        let sample = monitor.latest
        var segments: [Segment] = []

        if prefs.cpuStyle != .hidden {
            if prefs.cpuLabel || prefs.cpuStyle == .percent {
                segments.append(labelSegment(caption: "CPU", value: sample.map { Format.percent($0.cpu) } ?? "–", sample: "100%"))
            }
            switch prefs.cpuStyle {
            case .cores:
                segments.append(coreBars(monitor: monitor))
            case .graph:
                segments.append(graph(values: monitor.recentCPU(count: 40)))
            case .percent, .hidden:
                break
            }
        }
        if prefs.showGPU, monitor.machine.gpuCores != nil || sample?.gpu != nil {
            segments.append(labelSegment(caption: "GPU", value: sample?.gpu.map { Format.percent($0) } ?? "–", sample: "100%"))
        }
        if prefs.showMemory {
            let value: String = sample.map {
                prefs.memoryMetric == .used ? Format.percent($0.memory.usedFraction) : Format.percent($0.memory.pressure)
            } ?? "–"
            segments.append(labelSegment(caption: prefs.memoryMetric == .used ? "MEM" : "PRES", value: value, sample: "100%"))
        }
        if prefs.showNetwork {
            segments.append(twoLineSegment(
                top: "↓" + (sample.map { Format.compactRate($0.netIn) } ?? "–"),
                bottom: "↑" + (sample.map { Format.compactRate($0.netOut) } ?? "–"),
                sample: "↓888M"
            ))
        }
        if segments.isEmpty {
            segments.append(labelSegment(caption: "CPU", value: sample.map { Format.percent($0.cpu) } ?? "–", sample: "100%"))
        }

        let width = segments.reduce(0) { $0 + $1.width } + spacing * CGFloat(segments.count - 1)
        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for segment in segments {
                segment.draw(CGRect(x: x, y: 0, width: segment.width, height: height))
                x += segment.width + spacing
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityText(monitor)
        return image
    }

    // MARK: Segments

    private static func labelSegment(caption: String, value: String, sample: String) -> Segment {
        let captionAttrs: [NSAttributedString.Key: Any] = [.font: captionFont, .foregroundColor: NSColor.black, .kern: 0.4]
        let valueAttrs: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.black]
        let width = max(
            (sample as NSString).size(withAttributes: valueAttrs).width,
            (caption as NSString).size(withAttributes: captionAttrs).width
        )
        return Segment(width: ceil(width)) { rect in
            let captionSize = (caption as NSString).size(withAttributes: captionAttrs)
            (caption as NSString).draw(at: CGPoint(x: rect.minX + (rect.width - captionSize.width) / 2, y: rect.maxY - captionSize.height + 1), withAttributes: captionAttrs)
            let valueSize = (value as NSString).size(withAttributes: valueAttrs)
            (value as NSString).draw(at: CGPoint(x: rect.minX + (rect.width - valueSize.width) / 2, y: rect.minY - 1), withAttributes: valueAttrs)
        }
    }

    private static func twoLineSegment(top: String, bottom: String, sample: String) -> Segment {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium), .foregroundColor: NSColor.black]
        let width = (sample as NSString).size(withAttributes: attrs).width
        return Segment(width: ceil(width)) { rect in
            (top as NSString).draw(at: CGPoint(x: rect.minX, y: rect.midY - 0.5), withAttributes: attrs)
            (bottom as NSString).draw(at: CGPoint(x: rect.minX, y: rect.minY - 0.5), withAttributes: attrs)
        }
    }

    /// One thin bar per core, grouped by tier (fastest first) with a wider gap
    /// between tiers. At 36 cores each bar is one point (two pixels on Retina).
    private static func coreBars(monitor: Monitor) -> Segment {
        let levels = monitor.machine.levels
        let cores = monitor.latest?.cores ?? []
        let count = monitor.machine.logicalCPUs
        let barWidth: CGFloat = count > 24 ? 1 : (count > 12 ? 2 : 3)
        let gap: CGFloat = count > 24 ? 0.5 : 1
        let groupGap: CGFloat = 2.5
        let width = CGFloat(count) * (barWidth + gap) - gap * CGFloat(levels.count) + groupGap * CGFloat(max(0, levels.count - 1))

        return Segment(width: ceil(width)) { rect in
            let barRect = rect.insetBy(dx: 0, dy: 1)
            var x = rect.minX
            for (levelIndex, level) in levels.enumerated() {
                if levelIndex > 0 { x += groupGap - gap }
                for cpu in level.cpus {
                    let value = cpu < cores.count ? CGFloat(cores[cpu]) : 0
                    NSColor.black.withAlphaComponent(0.22).setFill()
                    NSRect(x: x, y: barRect.minY, width: barWidth, height: barRect.height).fill()
                    NSColor.black.setFill()
                    NSRect(x: x, y: barRect.minY, width: barWidth, height: max(0.5, barRect.height * value)).fill()
                    x += barWidth + gap
                }
            }
        }
    }

    private static func graph(values: [Float]) -> Segment {
        let width: CGFloat = 40
        return Segment(width: width) { rect in
            let plot = rect.insetBy(dx: 0, dy: 1)
            NSColor.black.withAlphaComponent(0.22).setFill()
            NSRect(x: plot.minX, y: plot.minY, width: plot.width, height: 1).fill()
            guard values.count > 1 else { return }
            let step = plot.width / CGFloat(max(values.count - 1, 1))
            let offset = plot.width - step * CGFloat(values.count - 1)
            let path = NSBezierPath()
            path.move(to: CGPoint(x: plot.minX + offset, y: plot.minY))
            for (i, v) in values.enumerated() {
                path.line(to: CGPoint(x: plot.minX + offset + CGFloat(i) * step, y: plot.minY + plot.height * CGFloat(max(0, min(1, v)))))
            }
            path.line(to: CGPoint(x: plot.maxX, y: plot.minY))
            path.close()
            NSColor.black.withAlphaComponent(0.85).setFill()
            path.fill()
        }
    }

    private static func accessibilityText(_ monitor: Monitor) -> String {
        guard let s = monitor.latest else { return "Hamsterometer" }
        var parts = ["CPU \(Format.percent(s.cpu))"]
        if let gpu = s.gpu { parts.append("GPU \(Format.percent(gpu))") }
        parts.append("Memory \(Format.percent(s.memory.usedFraction))")
        return parts.joined(separator: ", ")
    }
}
