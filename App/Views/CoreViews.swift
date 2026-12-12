import HamsterometerKit
import SwiftUI

/// Cores × time heatmap: one row per core, grouped by tier, one column per
/// time bucket. A solid deep band means every core was busy; scattered
/// bright rows mean work isn't spreading.
struct CoreHeatmap: View {
    var columns: [SeriesPoint?]
    var start: Date
    var end: Date
    var levels: [PerfLevel]
    var rowHeight: CGFloat = 3
    var labelWidth: CGFloat = 78

    @Environment(\.colorScheme) private var scheme
    @State private var hover: (level: Int, location: CGPoint, size: CGSize)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(level.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        Text("\(level.cpus.count) cores · \(Format.percent(average(level)))")
                            .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                    .frame(width: labelWidth, alignment: .leading)

                    GeometryReader { geo in
                        ZStack(alignment: .topLeading) {
                            if let image = image(for: level) {
                                Image(decorative: image, scale: 1)
                                    .resizable()
                                    .interpolation(.none)
                                    .frame(width: geo.size.width, height: geo.size.height)
                            }
                            clusterSeparators(level, size: geo.size)
                            if let hover, hover.level == index {
                                hoverOverlay(level: level, location: hover.location, size: geo.size)
                            }
                        }
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let p): hover = (index, p, geo.size)
                            case .ended: if hover?.level == index { hover = nil }
                            }
                        }
                    }
                    .frame(height: max(8, rowHeight * CGFloat(level.cpus.count)))
                    .background(Palette.track.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
            HStack(spacing: 6) {
                Spacer().frame(width: labelWidth)
                HeatLegend()
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Per-core utilization over time")
        .accessibilityValue(levels.map { "\($0.name) cores averaged \(Format.percent(average($0)))" }.joined(separator: ", "))
    }

    private func average(_ level: PerfLevel) -> Float {
        var total: Float = 0
        var count: Float = 0
        for case let column? in columns {
            total += level.average(of: column.cores) * Float(column.duration)
            count += Float(column.duration)
        }
        return count > 0 ? total / count : 0
    }

    private func image(for level: PerfLevel) -> CGImage? {
        let width = columns.count, height = level.cpus.count
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let dark = scheme == .dark
        for (x, column) in columns.enumerated() {
            guard let column else { continue }
            for (row, cpu) in level.cpus.enumerated() where cpu < column.cores.count {
                let c = HeatRamp.color(column.cores[cpu], dark: dark)
                let i = (row * width + x) * 4
                pixels[i] = c.r; pixels[i + 1] = c.g; pixels[i + 2] = c.b; pixels[i + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    /// Hairlines between physical clusters (cores sharing an L2 cache).
    private func clusterSeparators(_ level: PerfLevel, size: CGSize) -> some View {
        Canvas { context, canvasSize in
            guard level.clusters.count > 1 else { return }
            let rowHeight = canvasSize.height / CGFloat(level.cpus.count)
            var row = 0
            for cluster in level.clusters.dropLast() {
                row += cluster.count
                let y = (CGFloat(row) * rowHeight).rounded()
                context.fill(Path(CGRect(x: 0, y: y - 0.5, width: canvasSize.width, height: 1)), with: .color(Palette.surface))
            }
        }
        .allowsHitTesting(false)
    }

    private func hoverOverlay(level: PerfLevel, location: CGPoint, size: CGSize) -> some View {
        let col = min(columns.count - 1, max(0, Int(location.x / max(size.width, 1) * CGFloat(columns.count))))
        let row = min(level.cpus.count - 1, max(0, Int(location.y / max(size.height, 1) * CGFloat(level.cpus.count))))
        let cpu = level.cpus[row]
        let column = columns.indices.contains(col) ? columns[col] : nil
        return Group {
            if let column {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Core \(cpu) · \(level.name)").font(.system(size: 10, weight: .semibold))
                    Text("\(Format.percent(column.cores[cpu])) at \(TimeSeriesChart.timeLabel(column.time, span: end.timeIntervalSince(start)))")
                        .font(.system(size: 10)).monospacedDigit()
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.border))
                .fixedSize()
                .alignmentGuide(.leading) { d in location.x > size.width / 2 ? d.width - location.x + 10 : -location.x - 10 }
                .alignmentGuide(.top) { _ in -max(0, min(size.height - 30, location.y - 14)) }
            }
        }
        .allowsHitTesting(false)
    }
}

struct HeatLegend: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 5) {
            Text("0%")
            HStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { i in
                    let c = HeatRamp.color(Float(i) / 23, dark: scheme == .dark)
                    Rectangle().fill(Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255))
                }
            }
            .frame(width: 96, height: 6)
            .clipShape(RoundedRectangle(cornerRadius: 2))
            Text("100%")
        }
        .font(.system(size: 9))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

/// Current load of every core as thin bars, grouped by tier and cluster.
struct CoreBars: View {
    var cores: [Float]
    var levels: [PerfLevel]
    var height: CGFloat = 40

    var body: some View {
        // Each tier gets width in proportion to its core count, so every
        // bar is the same width regardless of tier.
        GeometryReader { geo in
            let spacing: CGFloat = 12
            let total = CGFloat(max(1, levels.reduce(0) { $0 + $1.cpus.count }))
            let available = geo.size.width - spacing * CGFloat(max(0, levels.count - 1))
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    tier(level).frame(width: max(0, available * CGFloat(level.cpus.count) / total))
                }
            }
        }
        .frame(height: height + 18)
        .accessibilityElement()
        .accessibilityLabel("Current per-core load")
        .accessibilityValue(levels.map { "\($0.name) \(Format.percent($0.average(of: cores)))" }.joined(separator: ", "))
    }

    private func tier(_ level: PerfLevel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(level.clusters.enumerated()), id: \.offset) { _, cluster in
                    HStack(alignment: .bottom, spacing: 1.5) {
                        ForEach(cluster, id: \.self) { cpu in
                            bar(cpu < cores.count ? cores[cpu] : 0)
                        }
                    }
                }
            }
            .frame(height: height)
            HStack(spacing: 4) {
                Text(level.name).foregroundStyle(.secondary)
                Text(Format.percent(level.average(of: cores))).monospacedDigit()
            }
            .font(.system(size: 11))
            .lineLimit(1)
        }
    }

    private func bar(_ value: Float) -> some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2)
                    .fill(Palette.series1)
                    .frame(height: max(1, geo.size.height * CGFloat(max(0, min(1, value)))))
            }
            .frame(maxWidth: .infinity)
            .background(Palette.track, in: UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2))
        }
        .animation(.easeOut(duration: 0.25), value: value)
    }
}

/// Histogram of how much of the time total CPU sat in each 10% band.
struct LoadHistogram: View {
    var summary: RangeSummary
    var height: CGFloat = 70

    @State private var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let shares = summary.loadShares
            let top = max(shares.max() ?? 0, 0.01)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<loadBinCount, id: \.self) { i in
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                            .fill(Palette.series1.opacity(hovered == nil || hovered == i ? 1 : 0.45))
                            .frame(height: max(shares[i] > 0 ? 2 : 0, height * CGFloat(shares[i] / top)))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
                }
            }
            .frame(height: height)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.baseline).frame(height: 1) }
            .overlay(alignment: .topLeading) {
                if let hovered {
                    let seconds = Double(summary.loadShares[hovered]) * summary.seconds
                    Text("\(hovered * 10)–\(hovered * 10 + 10)% load: \(Format.percent(summary.loadShares[hovered])) of the time (\(Format.duration(seconds)))")
                        .font(.system(size: 10))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            HStack {
                Text("Idle")
                Spacer()
                Text("50%")
                Spacer()
                Text("Maxed")
            }
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel("Time at each CPU load level")
        .accessibilityValue("Saturated \(Format.percent(summary.saturatedShare)) of the time, idle \(Format.percent(summary.idleShare))")
    }
}

/// Segmented bar of memory composition with a legend that carries values.
struct MemoryBar: View {
    var memory: MemorySnapshot

    private var segments: [(String, Color, UInt64)] {
        [
            ("App", Palette.series1, memory.app),
            ("Wired", Palette.series2, memory.wired),
            ("Compressed", Palette.series3, memory.compressed),
            ("Cached", Palette.series4, memory.cached),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let total = max(Double(memory.total), 1)
                HStack(spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        let width = geo.size.width * CGFloat(Double(segment.2) / total)
                        if width >= 1 {
                            Rectangle().fill(segment.1).frame(width: max(1, width - 2))
                        }
                    }
                    Rectangle().fill(Palette.track)
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .frame(height: 10)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 3) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    LegendItem(color: segment.1, label: segment.0, value: Format.memory(Double(segment.2)))
                }
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(Palette.track).frame(width: 8, height: 8)
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Palette.border))
                    Text("Free").foregroundStyle(.secondary)
                    Text(Format.memory(Double(memory.free))).monospacedDigit()
                }
                .font(.system(size: 11))
            }
        }
        .accessibilityElement(children: .combine)
    }
}
