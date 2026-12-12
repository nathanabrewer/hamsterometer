import HamsterometerKit
import SwiftUI
import WidgetKit

struct HamsterometerEntry: TimelineEntry {
    enum State { case live, stale, empty, placeholder }

    let date: Date
    let snapshot: WidgetSnapshot
    let state: State
}

/// The widget's content. Shared with the app so the app can render
/// previews of every size; the widget passes its family in.
struct HamsterometerWidgetView: View {
    var entry: HamsterometerEntry
    var family: WidgetFamily

    private var s: WidgetSnapshot { entry.snapshot }

    var body: some View {
        Group {
            if entry.state == .empty {
                VStack(spacing: 6) {
                    Image(systemName: "gauge.with.dots.needle.33percent").font(.title2)
                    Text("Open Hamsterometer to start measuring").font(.caption).multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
            } else {
                switch family {
                case .systemSmall: small
                case .systemLarge: large
                default: medium
                }
            }
        }
        .redacted(reason: entry.state == .placeholder ? .placeholder : [])
    }

    // MARK: Families

    private var small: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("CPU").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: s.verdictSymbol).font(.caption).foregroundStyle(.secondary)
            }
            Text(Format.percent(s.cpu)).font(.system(size: 32, weight: .semibold)).monospacedDigit()
            Text("\(Format.cores(s.coresBusy)) of \(s.coreCount) cores").font(.caption2).foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Sparkline(values: cpuSlots, color: Palette.series1).frame(height: 26)
            HStack {
                if let gpu = s.gpu { Text("GPU \(Format.percent(gpu))") }
                Spacer()
                Text("MEM \(Format.percent(memoryFraction))")
            }
            .font(.caption2)
            .monospacedDigit()
            footer
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("CPU").font(.caption).foregroundStyle(.secondary)
                Text(Format.percent(s.cpu)).font(.system(size: 32, weight: .semibold)).monospacedDigit()
                Text("\(Format.cores(s.coresBusy)) of \(s.coreCount) cores").font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Label(s.verdictTitle, systemImage: s.verdictSymbol).font(.caption2).lineLimit(2)
                footer
            }
            .frame(width: 112, alignment: .leading)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    LegendDot(color: Palette.series1, label: "CPU")
                    if s.gpu != nil { LegendDot(color: Palette.series2, label: "GPU") }
                    Spacer()
                    Text("last hour").font(.caption2).foregroundStyle(.secondary)
                }
                chart(height: nil)
                HStack {
                    if let gpu = s.gpu { Text("GPU \(Format.percent(gpu))") }
                    Spacer()
                    Text("Mem \(Format.memory(Double(s.memUsed)))")
                    pressureIcon
                }
                .font(.caption2)
                .monospacedDigit()
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.chip).font(.caption).foregroundStyle(.secondary)
                    Label(s.verdictTitle, systemImage: s.verdictSymbol).font(.headline)
                    Text(s.verdictDetail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Format.percent(s.cpu)).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                    Text("CPU").font(.caption2).foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    LegendDot(color: Palette.series1, label: "CPU")
                    if s.gpu != nil { LegendDot(color: Palette.series2, label: "GPU") }
                    Spacer()
                    Text("last hour").font(.caption2).foregroundStyle(.secondary)
                }
                chart(height: 92)
            }

            VStack(spacing: 6) {
                ForEach(Array(s.levels.enumerated()), id: \.offset) { _, level in
                    meter(label: "\(level.name) ×\(level.cores)", value: level.usage)
                }
                if let gpu = s.gpu {
                    meter(label: s.gpuCores.map { "GPU ×\($0)" } ?? "GPU", value: gpu)
                }
                meter(label: "Memory", value: memoryFraction)
            }

            HStack(spacing: 10) {
                HStack(spacing: 3) {
                    pressureIcon
                    Text("Pressure \(s.pressureLevel.label.lowercased())")
                }
                Text("Swap \(Format.memory(Double(s.swapUsed)))")
                Text(String(format: "Load %.1f", s.load1))
                Spacer()
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            footer
        }
    }

    // MARK: Pieces

    private var memoryFraction: Float {
        s.memoryTotal > 0 ? Float(Double(s.memUsed) / Double(s.memoryTotal)) : 0
    }

    /// One slot per minute of the last hour; nil where nothing was recorded.
    private func slots(_ value: (WidgetSnapshot.Point) -> Float?) -> [Double?] {
        var result = [Double?](repeating: nil, count: 60)
        let start = s.updated.addingTimeInterval(-3_600)
        for point in s.series {
            let index = Int(point.time.timeIntervalSince(start) / 60)
            if result.indices.contains(index), let v = value(point) { result[index] = Double(v) }
        }
        return result
    }

    private var cpuSlots: [Double?] { slots { $0.cpu } }

    private func chart(height: CGFloat?) -> some View {
        ZStack {
            VStack(spacing: 0) {
                Rectangle().fill(Palette.grid).frame(height: 1)
                Spacer()
                Rectangle().fill(Palette.grid).frame(height: 1)
                Spacer()
                Rectangle().fill(Palette.baseline).frame(height: 1)
            }
            if s.gpu != nil {
                Sparkline(values: slots { $0.gpu }, color: Palette.series2, filled: false, lineWidth: 1.5)
            }
            Sparkline(values: cpuSlots, color: Palette.series1)
        }
        .frame(height: height)
        .frame(maxHeight: .infinity)
    }

    private func meter(label: String, value: Float) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption2).foregroundStyle(.secondary).frame(width: 104, alignment: .leading).lineLimit(1)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track)
                    Capsule().fill(Palette.series1).frame(width: max(2, geo.size.width * CGFloat(min(1, max(0, value)))))
                }
            }
            .frame(height: 6)
            Text(Format.percent(value)).font(.caption2).monospacedDigit().frame(width: 34, alignment: .trailing)
        }
    }

    private var pressureIcon: some View {
        let style: (String, Color) = switch s.pressureLevel {
        case .normal: ("checkmark.circle.fill", Palette.good)
        case .warning: ("exclamationmark.triangle.fill", Palette.warning)
        case .critical: ("xmark.octagon.fill", Palette.critical)
        }
        return Image(systemName: style.0).foregroundStyle(style.1)
    }

    @ViewBuilder
    private var footer: some View {
        if entry.state == .stale {
            Text("Paused · open Hamsterometer").font(.caption2).foregroundStyle(.secondary)
        } else if family != .systemSmall {
            Text("Updated \(s.updated, style: .relative) ago").font(.caption2).foregroundStyle(.tertiary)
        }
    }
}

private struct LegendDot: View {
    var color: Color
    var label: String

    var body: some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 7, height: 7)
            Text(label).foregroundStyle(.secondary)
        }
        .font(.caption2)
    }
}
