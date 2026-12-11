import HamsterometerKit
import SwiftUI

struct ChartSeries {
    var name: String
    var color: Color
    var value: (SeriesPoint) -> Double?
    /// Drawn as a faint line above the mean when columns aggregate many samples.
    var peak: ((SeriesPoint) -> Double?)?
    var filled = false
}

/// A time-series line/area chart drawn with Canvas, with a hover crosshair
/// and tooltip. Columns come from `Buckets.make`; nil columns are gaps.
struct TimeSeriesChart: View {
    var columns: [SeriesPoint?]
    var start: Date
    var end: Date
    var series: [ChartSeries]
    /// Fixed top of the y-axis (1.0 for percentages); nil scales to the data.
    var yMax: Double?
    /// Smallest automatic top, so near-idle rate charts don't magnify noise.
    var autoFloor: Double = 1
    var showPeaks = true
    var format: (Double) -> String
    var height: CGFloat = 80
    var showTimeAxis = false
    var startLabel = ""

    @State private var hoverX: CGFloat?

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                let top = resolvedMax
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        draw(in: &context, size: size, top: top)
                    }
                    Text(format(top))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)
                        .offset(y: -1)
                        .allowsHitTesting(false)
                    if let hoverX, let index = columnIndex(at: hoverX, width: geo.size.width), let point = columns[index] {
                        tooltip(for: point, x: hoverX, width: geo.size.width)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location): hoverX = location.x
                    case .ended: hoverX = nil
                    }
                }
            }
            .frame(height: height)
            if showTimeAxis {
                HStack {
                    Text(startLabel)
                    Spacer()
                    Text("now")
                }
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(series.map(\.name).joined(separator: " and ") + " history")
        .accessibilityValue(accessibilitySummary)
    }

    // MARK: Drawing

    private var resolvedMax: Double {
        if let yMax { return yMax }
        var top = 0.0
        for case let point? in columns {
            for s in series {
                if let v = s.value(point) { top = max(top, v) }
                if showPeaks, let p = s.peak?(point) { top = max(top, p) }
            }
        }
        return Self.niceCeiling(max(top, autoFloor))
    }

    private func x(_ index: Int, width: CGFloat) -> CGFloat {
        guard !columns.isEmpty else { return 0 }
        return (CGFloat(index) + 0.5) / CGFloat(columns.count) * width
    }

    private func y(_ value: Double, top: Double, height: CGFloat) -> CGFloat {
        let fraction = top > 0 ? min(1, max(0, value / top)) : 0
        return height - CGFloat(fraction) * (height - 1) - 0.5
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, top: Double) {
        // Recessive grid: half and full scale, plus a baseline.
        for fraction in [0.5, 1.0] {
            let gy = y(top * fraction, top: top, height: size.height)
            context.stroke(Path { $0.move(to: CGPoint(x: 0, y: gy)); $0.addLine(to: CGPoint(x: size.width, y: gy)) },
                           with: .color(Palette.grid), lineWidth: 1)
        }
        context.stroke(Path { $0.move(to: CGPoint(x: 0, y: size.height - 0.5)); $0.addLine(to: CGPoint(x: size.width, y: size.height - 0.5)) },
                       with: .color(Palette.baseline), lineWidth: 1)

        for s in series {
            if showPeaks, let peak = s.peak {
                let (line, _) = paths(value: peak, top: top, size: size)
                context.stroke(line, with: .color(s.color.opacity(0.45)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
            }
            let (line, area) = paths(value: s.value, top: top, size: size)
            if s.filled { context.fill(area, with: .color(s.color.opacity(0.16))) }
            context.stroke(line, with: .color(s.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }

        if let hoverX, let index = columnIndex(at: hoverX, width: size.width), let point = columns[index] {
            let cx = x(index, width: size.width)
            context.stroke(Path { $0.move(to: CGPoint(x: cx, y: 0)); $0.addLine(to: CGPoint(x: cx, y: size.height)) },
                           with: .color(.secondary.opacity(0.6)), lineWidth: 1)
            for s in series {
                guard let v = s.value(point) else { continue }
                let cy = y(v, top: top, height: size.height)
                let dot = CGRect(x: cx - 4, y: cy - 4, width: 8, height: 8)
                context.fill(Path(ellipseIn: dot.insetBy(dx: -1.5, dy: -1.5)), with: .color(Palette.surface))
                context.fill(Path(ellipseIn: dot), with: .color(s.color))
            }
        }
    }

    /// Builds the line and the area under it, breaking at gaps.
    private func paths(value: (SeriesPoint) -> Double?, top: Double, size: CGSize) -> (Path, Path) {
        var line = Path()
        var area = Path()
        var run: [CGPoint] = []

        func flush() {
            guard let first = run.first, let last = run.last else { return }
            if run.count == 1 {
                // A lone column: draw a short tick so it stays visible.
                let half = max(1, size.width / CGFloat(max(columns.count, 1)) / 2)
                line.move(to: CGPoint(x: first.x - half, y: first.y))
                line.addLine(to: CGPoint(x: first.x + half, y: first.y))
                area.addRect(CGRect(x: first.x - half, y: first.y, width: half * 2, height: size.height - first.y))
            } else {
                line.move(to: first)
                run.dropFirst().forEach { line.addLine(to: $0) }
                area.move(to: CGPoint(x: first.x, y: size.height))
                run.forEach { area.addLine(to: $0) }
                area.addLine(to: CGPoint(x: last.x, y: size.height))
                area.closeSubpath()
            }
            run.removeAll(keepingCapacity: true)
        }

        for (index, column) in columns.enumerated() {
            if let column, let v = value(column) {
                run.append(CGPoint(x: x(index, width: size.width), y: y(v, top: top, height: size.height)))
            } else {
                flush()
            }
        }
        flush()
        return (line, area)
    }

    // MARK: Hover

    private func columnIndex(at x: CGFloat, width: CGFloat) -> Int? {
        guard !columns.isEmpty, width > 0, x >= 0, x <= width else { return nil }
        return min(columns.count - 1, max(0, Int(x / width * CGFloat(columns.count))))
    }

    private func tooltip(for point: SeriesPoint, x: CGFloat, width: CGFloat) -> some View {
        let aggregated = point.duration > 2.5
        return VStack(alignment: .leading, spacing: 2) {
            Text(Self.timeLabel(point.time, span: end.timeIntervalSince(start)))
                .font(.system(size: 10, weight: .semibold))
            ForEach(Array(series.enumerated()), id: \.offset) { _, s in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(s.color).frame(width: 7, height: 7)
                    Text(s.name).foregroundStyle(.secondary)
                    Text(s.value(point).map(format) ?? "–").monospacedDigit()
                    if aggregated, showPeaks, let peak = s.peak?(point) {
                        Text("peak \(format(peak))").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .font(.system(size: 10))
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.border))
        .fixedSize()
        .alignmentGuide(.leading) { d in
            // Keep the tooltip on whichever side of the crosshair has room.
            x > width / 2 ? d.width - x + 8 : -x - 8
        }
        .offset(y: 4)
        .allowsHitTesting(false)
    }

    static func timeLabel(_ date: Date, span: TimeInterval) -> String {
        let formatter = DateFormatter()
        if span > 86_400 {
            formatter.setLocalizedDateFormatFromTemplate("EEE jj:mm")
        } else if span <= 900 {
            formatter.setLocalizedDateFormatFromTemplate("jj:mm:ss")
        } else {
            formatter.setLocalizedDateFormatFromTemplate("jj:mm")
        }
        return formatter.string(from: date)
    }

    static func niceCeiling(_ value: Double) -> Double {
        guard value > 0 else { return 1 }
        let magnitude = pow(10, floor(log10(value)))
        for step in [1.0, 2.0, 2.5, 5.0, 10.0] where step * magnitude >= value {
            return step * magnitude
        }
        return 10 * magnitude
    }

    private var accessibilitySummary: String {
        let present = columns.compactMap { $0 }
        guard let last = present.last else { return "No data yet" }
        return series.map { s in
            let values = present.compactMap(s.value)
            let mean = values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
            return "\(s.name): now \(s.value(last).map(format) ?? "none"), average \(format(mean))"
        }.joined(separator: "; ")
    }
}
