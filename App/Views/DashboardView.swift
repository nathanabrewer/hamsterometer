import AppKit
import HamsterometerKit
import SwiftUI

struct DashboardView: View {
    @Environment(Monitor.self) private var monitor
    var actions: AppActions

    var body: some View {
        ScrollView {
            DashboardContent(actions: actions, onSaveImage: saveImage)
        }
        .frame(minWidth: 940, minHeight: 640)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func saveImage() {
        Task {
            let view = DashboardContent(actions: actions, onSaveImage: nil).environment(monitor)
            guard let data = await Snapshotter.render(view, width: 1180) else { return }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH.mm"
            Snapshotter.save(data, suggestedName: "Hamsterometer \(formatter.string(from: Date())).png")
        }
    }
}

struct DashboardContent: View {
    @Environment(Monitor.self) private var monitor
    var actions: AppActions
    var onSaveImage: (() -> Void)?

    var body: some View {
        @Bindable var prefs = monitor.prefs
        let data = ChartData(monitor: monitor, range: prefs.dashboardRange, maxColumns: 360)
        let summary = RangeSummary(points: data.points, levels: monitor.machine.levels)
        let sample = monitor.latest

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(monitor.machine.summary).font(.system(size: 12)).foregroundStyle(.secondary)
                        VerdictView(verdict: monitor.verdict, large: true)
                    }
                    Spacer()
                    if let onSaveImage {
                        Button(action: onSaveImage) { Image(systemName: "square.and.arrow.down") }
                            .help("Save the dashboard as an image")
                    }
                    RangePicker(range: $prefs.dashboardRange)
                }

                tiles(sample)

                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) {
                        Card("CPU", subtitle: "average \(Format.percent(summary.avgCPU)) · peak \(Format.percent(summary.peakCPU))", accessory: {
                            if data.aggregated {
                                HStack(spacing: 10) {
                                    LegendItem(color: Palette.series1, label: "Average")
                                    LegendItem(color: Palette.series1, label: "Peak", dashed: true)
                                }
                            }
                        }) {
                            TimeSeriesChart(columns: data.columns, start: data.start, end: data.end, series: [Series.cpu()],
                                            yMax: 1, showPeaks: data.aggregated, format: { Format.percent($0) }, height: 150,
                                            showTimeAxis: true, startLabel: data.range.startLabel)
                        }

                        if monitor.machine.levels.count > 1 {
                            let tiers = Series.tiers(monitor.machine.levels)
                            Card("By core type", accessory: {
                                HStack(spacing: 10) {
                                    ForEach(Array(tiers.enumerated()), id: \.offset) { index, s in
                                        LegendItem(color: s.color, label: s.name,
                                                   value: summary.levelAverages.indices.contains(index) ? Format.percent(summary.levelAverages[index]) : nil)
                                    }
                                }
                            }) {
                                TimeSeriesChart(columns: data.columns, start: data.start, end: data.end, series: tiers,
                                                yMax: 1, showPeaks: false, format: { Format.percent($0) }, height: 90)
                            }
                        }

                        Card("Cores over time", subtitle: "each row is one core") {
                            CoreHeatmap(columns: data.columns, start: data.start, end: data.end, levels: monitor.machine.levels,
                                        rowHeight: monitor.machine.logicalCPUs > 24 ? 5 : 8, labelWidth: 96)
                        }
                    }
                    .frame(minWidth: 560)

                    VStack(spacing: 14) {
                        Card("Time at load", subtitle: "share of \(data.range.label)") {
                            LoadHistogram(summary: summary, height: 80)
                            HStack(spacing: 16) {
                                miniStat("Saturated (≥90%)", Format.percent(summary.saturatedShare))
                                miniStat("Idle (<10%)", Format.percent(summary.idleShare))
                                miniStat("Avg cores busy", Format.cores(summary.avgCoresBusy))
                            }
                        }
                        Card("Summary", subtitle: data.range.label) {
                            summaryGrid(summary)
                        }
                        ProcessCard(actions: actions)
                    }
                    .frame(width: 330)
                }

                HStack(alignment: .top, spacing: 14) {
                    Card("GPU", subtitle: summary.avgGPU.map { "average \(Format.percent($0)) · peak \(Format.percent(summary.peakGPU ?? 0))" }) {
                        TimeSeriesChart(columns: data.columns, start: data.start, end: data.end, series: [Series.gpu()],
                                        yMax: 1, showPeaks: data.aggregated, format: { Format.percent($0) }, height: 110,
                                        showTimeAxis: true, startLabel: data.range.startLabel)
                        if let mem = sample?.gpuMemory {
                            Text("GPU memory in use: \(Format.memory(Double(mem)))").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    Card("Memory", subtitle: sample.map { "\(Format.memory(Double($0.memory.used))) of \(Format.memory(Double($0.memory.total))) used" }, accessory: {
                        HStack(spacing: 10) {
                            LegendItem(color: Palette.series1, label: "Used")
                            LegendItem(color: Palette.series2, label: "Pressure")
                        }
                    }) {
                        TimeSeriesChart(columns: data.columns, start: data.start, end: data.end,
                                        series: [Series.memoryUsed(), Series.memoryPressure()],
                                        yMax: 1, showPeaks: false, format: { Format.percent($0) }, height: 110,
                                        showTimeAxis: true, startLabel: data.range.startLabel)
                        if let memory = sample?.memory {
                            MemoryBar(memory: memory)
                            HStack(spacing: 14) {
                                StatusBadge(style: memory.pressureLevel.style, label: "Pressure \(memory.pressureLevel.label.lowercased())")
                                Text("Swap \(Format.memory(Double(memory.swapUsed)))").foregroundStyle(.secondary)
                                Text("Swapping \(Format.rate(memory.swapoutRate))").foregroundStyle(.secondary)
                            }
                            .font(.system(size: 11))
                        }
                    }
                }

                HStack(alignment: .top, spacing: 14) {
                    Card("Disk", subtitle: "read \(Format.bytes(summary.diskRead)) · written \(Format.bytes(summary.diskWrite))", accessory: {
                        HStack(spacing: 10) {
                            LegendItem(color: Palette.series1, label: "Read", value: sample.map { Format.rate($0.diskRead) })
                            LegendItem(color: Palette.series2, label: "Write", value: sample.map { Format.rate($0.diskWrite) })
                        }
                    }) {
                        TimeSeriesChart(columns: data.columns, start: data.start, end: data.end, series: Series.disk(),
                                        autoFloor: 1_000_000, showPeaks: false, format: { Format.rate($0) }, height: 90,
                                        showTimeAxis: true, startLabel: data.range.startLabel)
                    }
                    Card("Network", subtitle: "in \(Format.bytes(summary.netIn)) · out \(Format.bytes(summary.netOut))", accessory: {
                        HStack(spacing: 10) {
                            LegendItem(color: Palette.series1, label: "In", value: sample.map { Format.rate($0.netIn) })
                            LegendItem(color: Palette.series2, label: "Out", value: sample.map { Format.rate($0.netOut) })
                        }
                    }) {
                        TimeSeriesChart(columns: data.columns, start: data.start, end: data.end, series: Series.network(),
                                        autoFloor: 100_000, showPeaks: false, format: { Format.rate($0) }, height: 90,
                                        showTimeAxis: true, startLabel: data.range.startLabel)
                    }
                }

                SessionsCard()
            }
            .padding(18)
    }

    @ViewBuilder
    private func tiles(_ sample: Sample?) -> some View {
        HStack(spacing: 10) {
            StatTile(title: "CPU", value: sample.map { Format.percent($0.cpu) } ?? "–",
                     caption: sample.map { "user \(Format.percent($0.user)) · system \(Format.percent($0.system))" })
            StatTile(title: "Cores busy", value: sample.map { Format.cores($0.coresBusy) } ?? "–",
                     caption: "of \(monitor.machine.logicalCPUs)")
            StatTile(title: "GPU", value: sample?.gpu.map { Format.percent($0) } ?? "–",
                     caption: monitor.machine.gpuCores.map { "\($0)-core GPU" })
            StatTile(title: "Memory used", value: sample.map { Format.memory(Double($0.memory.used)) } ?? "–",
                     caption: sample.map { "\(Format.percent($0.memory.usedFraction)) of \(Format.memory(Double($0.memory.total)))" })
            StatTile(title: "Memory pressure", value: sample.map { Format.percent($0.memory.pressure) } ?? "–",
                     status: sample.map { ($0.memory.pressureLevel.style, $0.memory.pressureLevel.label) })
            StatTile(title: "Load average", value: sample.map { String(format: "%.1f", $0.load.one) } ?? "–",
                     caption: sample.map { String(format: "5m %.1f · 15m %.1f", $0.load.five, $0.load.fifteen) })
            StatTile(title: "Thermal", value: sample?.thermal.label ?? "–",
                     status: sample.map { ($0.thermal.style, $0.thermal == .nominal ? "No throttling" : "May throttle") })
        }
        .placeholder(sample == nil)
    }

    private func miniStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit()
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func summaryGrid(_ s: RangeSummary) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            row("Measured", Format.duration(s.seconds))
            row("CPU average / peak", "\(Format.percent(s.avgCPU)) / \(Format.percent(s.peakCPU))")
            ForEach(Array(monitor.machine.levels.enumerated()), id: \.offset) { index, level in
                if monitor.machine.levels.count > 1, s.levelAverages.indices.contains(index) {
                    row("\(level.name) cores", Format.percent(s.levelAverages[index]))
                }
            }
            if let gpu = s.avgGPU {
                row("GPU average / peak", "\(Format.percent(gpu)) / \(Format.percent(s.peakGPU ?? gpu))")
            }
            row("Memory used (avg)", Format.percent(s.avgMemUsed))
            row("Peak pressure", Format.percent(s.peakPressure))
            row("Peak swap", Format.memory(s.peakSwap))
        }
        .font(.system(size: 11))
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }
}

struct ProcessCard: View {
    @Environment(Monitor.self) private var monitor
    var actions: AppActions

    var body: some View {
        Card("Top processes", subtitle: monitor.processListingAvailable ? "by CPU" : nil) {
            if monitor.processListingAvailable {
                VStack(spacing: 4) {
                    if monitor.processes.isEmpty {
                        Text("Measuring…").font(.system(size: 11)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    let top = max(monitor.processes.first?.cpu ?? 1, 1)
                    ForEach(monitor.processes) { process in
                        ProcessRow(process: process, scale: top)
                    }
                }
                .onAppear { monitor.processListVisible(true) }
                .onDisappear { monitor.processListVisible(false) }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("macOS doesn't let sandboxed App Store apps see other processes. Activity Monitor can show what's using the CPU.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Activity Monitor", action: actions.openActivityMonitor).controlSize(.small)
                }
            }
        }
    }
}

struct ProcessRow: View {
    var process: ProcessUsage
    var scale: Double

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            Text(displayName).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track)
                    Capsule().fill(Palette.series1).frame(width: geo.size.width * CGFloat(min(1, process.cpu / scale)))
                }
            }
            .frame(width: 60, height: 4)
            Text("\(Int((process.cpu * 100).rounded()))%").font(.system(size: 11)).monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
        .help("\(displayName) (pid \(process.pid)) · \(Format.memory(Double(process.memory)))")
    }

    private var app: NSRunningApplication? { NSRunningApplication(processIdentifier: process.pid) }

    private var displayName: String {
        app?.localizedName ?? process.name
    }

    private var icon: NSImage {
        if let icon = app?.icon { return icon }
        if let path = process.path { return NSWorkspace.shared.icon(forFile: path) }
        return NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil) ?? NSImage()
    }
}

struct SessionsCard: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        Card("Sessions", subtitle: "record a build, render or test run and see how well it used the machine", accessory: {
            if let active = monitor.activeSession {
                Button { monitor.stopSession() } label: {
                    Label("Stop · \(Format.duration(Date().timeIntervalSince(active.start)))", systemImage: "stop.circle.fill")
                }
                .controlSize(.small)
            } else {
                Button { monitor.startSession() } label: { Label("Record", systemImage: "record.circle") }
                    .controlSize(.small)
            }
        }) {
            VStack(spacing: 6) {
                if let active = monitor.activeSession {
                    let _ = monitor.revision
                    SessionRow(name: "Recording…", start: active.start, end: Date(),
                               summary: RangeSummary(aggregate: active.accumulator.result(), levels: monitor.machine.levels),
                               levels: monitor.machine.levels, onDelete: nil)
                }
                if monitor.sessions.isEmpty, monitor.activeSession == nil {
                    Text("No sessions yet. Press Record before you start a heavy job and Stop when it finishes.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(monitor.sessions) { session in
                    SessionRow(name: session.name, start: session.start, end: session.end,
                               summary: RangeSummary(aggregate: session.aggregate, levels: monitor.machine.levels),
                               levels: monitor.machine.levels, onDelete: { monitor.deleteSession(session.id) })
                }
            }
        }
    }
}

struct SessionRow: View {
    var name: String
    var start: Date
    var end: Date
    var summary: RangeSummary
    var levels: [PerfLevel]
    var onDelete: (() -> Void)?

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 12, weight: .medium))
                Text(Format.duration(end.timeIntervalSince(start))).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(width: 170, alignment: .leading)
            stat("Avg CPU", Format.percent(summary.avgCPU))
            stat("Cores busy", Format.cores(summary.avgCoresBusy))
            stat("Saturated", Format.percent(summary.saturatedShare))
            if levels.count > 1 {
                ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                    if summary.levelAverages.indices.contains(index) {
                        stat(level.name, Format.percent(summary.levelAverages[index]))
                    }
                }
            }
            stat("GPU", summary.avgGPU.map { Format.percent($0) } ?? "–")
            stat("Peak pressure", Format.percent(summary.peakPressure))
            Spacer(minLength: 0)
            MiniHistogram(shares: summary.loadShares).frame(width: 70, height: 22)
            if let onDelete {
                Button(action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Delete session")
            }
        }
        .padding(.vertical, 4)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit()
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct MiniHistogram: View {
    var shares: [Float]

    var body: some View {
        let top = max(shares.max() ?? 0, 0.01)
        HStack(alignment: .bottom, spacing: 1) {
            ForEach(Array(shares.enumerated()), id: \.offset) { _, share in
                UnevenRoundedRectangle(topLeadingRadius: 1.5, topTrailingRadius: 1.5)
                    .fill(Palette.series1)
                    .frame(maxWidth: .infinity)
                    .frame(height: max(share > 0 ? 1 : 0, 22 * CGFloat(share / top)))
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.baseline).frame(height: 1) }
        .help("Time at load, idle → maxed")
        .accessibilityHidden(true)
    }
}
