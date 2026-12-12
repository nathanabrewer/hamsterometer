import HamsterometerKit
import SwiftUI

@MainActor
struct AppActions {
    var openDashboard: () -> Void = {}
    var openSettings: () -> Void = {}
    var openActivityMonitor: () -> Void = {}
    var quit: () -> Void = {}
}

/// History for one range, resampled to chart columns once per redraw and
/// shared by every chart in the view.
@MainActor
struct ChartData {
    let range: TimeRange
    let points: [SeriesPoint]
    let columns: [SeriesPoint?]
    let start: Date
    let end: Date

    init(monitor: Monitor, range: TimeRange, maxColumns: Int) {
        self.range = range
        points = monitor.points(range)
        end = Date()
        start = end.addingTimeInterval(-range.duration)
        let count = Buckets.columnCount(span: range.duration, step: monitor.step(for: range), width: Double(maxColumns), minColumnWidth: 1)
        columns = Buckets.make(points, start: start, end: end, columns: count, coreCount: monitor.machine.logicalCPUs)
    }

    var aggregated: Bool { range.tier != .live || range == .fifteenMinutes }
}

enum Series {
    static func cpu() -> ChartSeries {
        ChartSeries(name: "CPU", color: Palette.series1, value: { Double($0.cpu) }, peak: { Double($0.cpuPeak) }, filled: true)
    }

    static func gpu() -> ChartSeries {
        ChartSeries(name: "GPU", color: Palette.series1, value: { $0.gpu.map(Double.init) }, peak: { $0.gpuPeak.map(Double.init) }, filled: true)
    }

    static func memoryUsed() -> ChartSeries {
        ChartSeries(name: "Used", color: Palette.series1, value: { Double($0.memUsed) })
    }

    static func memoryPressure() -> ChartSeries {
        ChartSeries(name: "Pressure", color: Palette.series2, value: { Double($0.memPressure) }, peak: { Double($0.memPressurePeak) })
    }

    static func disk() -> [ChartSeries] {
        [
            ChartSeries(name: "Read", color: Palette.series1, value: { $0.diskRead }, peak: { $0.diskReadPeak }),
            ChartSeries(name: "Write", color: Palette.series2, value: { $0.diskWrite }, peak: { $0.diskWritePeak }),
        ]
    }

    static func network() -> [ChartSeries] {
        [
            ChartSeries(name: "In", color: Palette.series1, value: { $0.netIn }, peak: { $0.netInPeak }),
            ChartSeries(name: "Out", color: Palette.series2, value: { $0.netOut }, peak: { $0.netOutPeak }),
        ]
    }

    static func tiers(_ levels: [PerfLevel]) -> [ChartSeries] {
        let colors = [Palette.series1, Palette.series2, Palette.series3]
        return levels.prefix(3).enumerated().map { index, level in
            ChartSeries(name: level.name, color: colors[index], value: { Double(level.average(of: $0.cores)) })
        }
    }
}

struct PopoverView: View {
    @Environment(Monitor.self) private var monitor
    var actions: AppActions

    var body: some View {
        @Bindable var prefs = monitor.prefs
        let data = ChartData(monitor: monitor, range: prefs.popoverRange, maxColumns: 200)
        let sample = monitor.latest

        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(monitor.machine.summary).font(.system(size: 11)).foregroundStyle(.secondary)
                VerdictView(verdict: monitor.verdict)
            }

            tiles(sample)

            Card("Cores now", subtitle: sample.map { "\(Format.cores($0.coresBusy)) of \(monitor.machine.logicalCPUs) busy" }) {
                CoreBars(cores: sample?.cores ?? [], levels: monitor.machine.levels, height: 36)
            }

            HStack {
                Text("History").font(.system(size: 12, weight: .semibold))
                Spacer()
                RangePicker(range: $prefs.popoverRange)
            }
            .padding(.top, 2)

            Card("CPU", accessory: {
                if data.aggregated {
                    HStack(spacing: 10) {
                        LegendItem(color: Palette.series1, label: "Average")
                        LegendItem(color: Palette.series1, label: "Peak", dashed: true)
                    }
                }
            }) {
                TimeSeriesChart(columns: data.columns, start: data.start, end: data.end, series: [Series.cpu()],
                                yMax: 1, showPeaks: data.aggregated, format: { Format.percent($0) }, height: 70,
                                showTimeAxis: true, startLabel: data.range.startLabel)
            }

            Card("Cores over time") {
                CoreHeatmap(columns: data.columns, start: data.start, end: data.end, levels: monitor.machine.levels, rowHeight: 2.5)
            }

            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Card("GPU", subtitle: sample?.gpu.map { Format.percent($0) }) {
                        TimeSeriesChart(columns: data.columns, start: data.start, end: data.end, series: [Series.gpu()],
                                        yMax: 1, showPeaks: false, format: { Format.percent($0) }, height: 40)
                    }
                    Card("Memory", subtitle: sample.map { Format.memory(Double($0.memory.used)) + " used" }) {
                        TimeSeriesChart(columns: data.columns, start: data.start, end: data.end,
                                        series: [Series.memoryUsed(), Series.memoryPressure()],
                                        yMax: 1, showPeaks: false, format: { Format.percent($0) }, height: 40)
                        HStack(spacing: 10) {
                            LegendItem(color: Palette.series1, label: "Used")
                            LegendItem(color: Palette.series2, label: "Pressure")
                        }
                    }
                }
                GridRow {
                    Card("Disk", subtitle: sample.map { "R \(Format.rate($0.diskRead))  W \(Format.rate($0.diskWrite))" }) {
                        TimeSeriesChart(columns: data.columns, start: data.start, end: data.end, series: Series.disk(),
                                        autoFloor: 1_000_000, showPeaks: false, format: { Format.rate($0) }, height: 40)
                    }
                    Card("Network", subtitle: sample.map { "↓\(Format.compactRate($0.netIn)) ↑\(Format.compactRate($0.netOut))" }) {
                        TimeSeriesChart(columns: data.columns, start: data.start, end: data.end, series: Series.network(),
                                        autoFloor: 100_000, showPeaks: false, format: { Format.rate($0) }, height: 40)
                    }
                }
            }

            HStack(spacing: 8) {
                Button(action: actions.openDashboard) {
                    Label("Dashboard", systemImage: "chart.xyaxis.line")
                }
                if monitor.activeSession == nil {
                    Button { monitor.startSession() } label: { Label("Record", systemImage: "record.circle") }
                        .help("Record a session — start it before a build or render to get a utilization report")
                } else {
                    Button { monitor.stopSession(); actions.openDashboard() } label: {
                        Label("Stop · " + Format.duration(Date().timeIntervalSince(monitor.activeSession!.start)), systemImage: "stop.circle.fill")
                    }
                }
                Spacer()
                Button(action: actions.openSettings) { Image(systemName: "gearshape") }
                    .help("Settings")
                Button(action: actions.quit) { Image(systemName: "power") }
                    .help("Quit Hamsterometer")
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 460)
    }

    @ViewBuilder
    private func tiles(_ sample: Sample?) -> some View {
        HStack(spacing: 8) {
            StatTile(title: "CPU", value: sample.map { Format.percent($0.cpu) } ?? "–",
                     caption: sample.map { "\(Format.percent($0.system)) system" })
                .help(sample.map { "User \(Format.percent($0.user)), system \(Format.percent($0.system))" } ?? "")
            StatTile(title: "GPU", value: sample?.gpu.map { Format.percent($0) } ?? "–",
                     caption: monitor.machine.gpuCores.map { "\($0) cores" })
            StatTile(title: "Memory", value: sample.map { Format.percent($0.memory.usedFraction) } ?? "–",
                     status: sample.map { ($0.memory.pressureLevel.style, "Pressure \(Format.percent($0.memory.pressure))") })
            StatTile(title: "Load", value: sample.map { String(format: "%.1f", $0.load.one) } ?? "–",
                     caption: "on \(monitor.machine.logicalCPUs) cores")
        }
        .placeholder(sample == nil)
    }
}
