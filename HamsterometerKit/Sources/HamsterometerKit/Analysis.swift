import Foundation

/// Aggregate statistics over a window of points: the numbers behind
/// "how well was the machine used during this time".
public struct RangeSummary: Sendable, Equatable {
    public var seconds: Double = 0
    public var avgCPU: Float = 0
    public var peakCPU: Float = 0
    public var avgCoresBusy: Float = 0
    /// Share of time total CPU was at or above 90%.
    public var saturatedShare: Float = 0
    /// Share of time total CPU was below 10%.
    public var idleShare: Float = 0
    /// Share of time in each 10% band of total CPU; sums to 1.
    public var loadShares: [Float] = Array(repeating: 0, count: loadBinCount)
    public var avgGPU: Float?
    public var peakGPU: Float?
    public var avgMemUsed: Float = 0
    public var peakPressure: Float = 0
    public var peakSwap: Double = 0
    public var swappedOut: Double = 0
    public var levelAverages: [Float] = []
    public var diskRead: Double = 0
    public var diskWrite: Double = 0
    public var netIn: Double = 0
    public var netOut: Double = 0

    public init() {}

    public init(points: some Collection<SeriesPoint>, levels: [PerfLevel]) {
        var aggregate: SeriesPoint?
        if let first = points.first {
            var acc = Accumulator(start: first.time, coreCount: first.cores.count)
            for p in points { acc.add(p) }
            aggregate = acc.result()
        }
        self.init(aggregate: aggregate, levels: levels)
    }

    public init(aggregate: SeriesPoint?, levels: [PerfLevel]) {
        guard let a = aggregate, a.duration > 0 else { return }
        seconds = a.duration
        avgCPU = a.cpu
        peakCPU = a.cpuPeak
        avgCoresBusy = a.coresBusy
        let binned = a.loadSeconds.reduce(0, +)
        if binned > 0 {
            loadShares = a.loadSeconds.map { $0 / binned }
            saturatedShare = loadShares[loadBinCount - 1]
            idleShare = loadShares[0]
        }
        avgGPU = a.gpu
        peakGPU = a.gpuPeak
        avgMemUsed = a.memUsed
        peakPressure = a.memPressurePeak
        peakSwap = a.swapUsed
        swappedOut = a.swapout * a.duration
        levelAverages = levels.map { $0.average(of: a.cores) }
        diskRead = a.diskRead * a.duration
        diskWrite = a.diskWrite * a.duration
        netIn = a.netIn * a.duration
        netOut = a.netOut * a.duration
    }
}

/// A one-line diagnosis of what is limiting the machine right now.
public struct Verdict: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case idle, moderate, busy, cpuMaxed, gpuMaxed, singleThread, tierImbalance, memory, thermal
    }

    public enum Severity: Sendable, Equatable { case normal, warning, critical }

    public var kind: Kind
    public var title: String
    public var detail: String
    public var severity: Severity
    /// SF Symbol name.
    public var symbol: String

    public static let starting = Verdict(kind: .idle, title: "Measuring…", detail: "Collecting the first samples", severity: .normal, symbol: "gauge.with.dots.needle.0percent")

    /// Evaluates the last few seconds rather than one tick, so the headline
    /// doesn't flicker between states on momentary spikes.
    public static func evaluate(recent: some BidirectionalCollection<SeriesPoint>, latest: Sample, machine: MachineInfo) -> Verdict {
        let summary = RangeSummary(points: recent, levels: machine.levels)
        guard summary.seconds > 0 else { return .starting }

        let cores = machine.logicalCPUs
        let busy = summary.avgCoresBusy
        let cpu = summary.avgCPU
        let headroom = Int(((1 - cpu) * 100).rounded())
        let coresText = "\(Format.cores(busy)) of \(cores) cores busy"

        if latest.thermal >= .serious {
            return Verdict(kind: .thermal, title: "Running hot",
                           detail: "Thermal state \(latest.thermal.label.lowercased()) — macOS may slow the chip down",
                           severity: latest.thermal == .critical ? .critical : .warning, symbol: "thermometer.high")
        }

        let swapping = summary.swappedOut / max(summary.seconds, 1) > 1_000_000
        if latest.memory.pressureLevel >= .warning || swapping {
            var detail = "Memory pressure \(latest.memory.pressureLevel.label.lowercased())"
            if swapping { detail += " · swapping \(Format.rate(summary.swappedOut / summary.seconds))" }
            return Verdict(kind: .memory, title: "Memory-bound", detail: detail,
                           severity: latest.memory.pressureLevel == .critical ? .critical : .warning,
                           symbol: "memorychip")
        }

        if cpu >= 0.9 {
            return Verdict(kind: .cpuMaxed, title: "CPU maxed out",
                           detail: "\(coresText) — no CPU headroom left", severity: .normal, symbol: "flame")
        }

        if let gpu = summary.avgGPU, gpu >= 0.9 {
            return Verdict(kind: .gpuMaxed, title: "GPU maxed out",
                           detail: "GPU at \(Format.percent(gpu)) · CPU has \(headroom)% headroom", severity: .normal, symbol: "cpu")
        }

        let levelAverages = summary.levelAverages
        if levelAverages.count >= 2, let top = levelAverages.first, let bottom = levelAverages.last {
            let topName = machine.levels.first?.name ?? "Fast"
            let bottomName = machine.levels.last?.name ?? "Slow"
            if top >= 0.85, bottom <= 0.35 {
                return Verdict(kind: .tierImbalance, title: "\(topName) cores saturated",
                               detail: "\(bottomName) cores at \(Format.percent(bottom)) — work isn't spreading to them",
                               severity: .normal, symbol: "square.split.2x1")
            }
            if bottom >= 0.85, top <= 0.35 {
                return Verdict(kind: .tierImbalance, title: "Running on \(bottomName) cores",
                               detail: "\(topName) cores at \(Format.percent(top)) — background-priority work stays off them",
                               severity: .normal, symbol: "square.split.2x1")
            }
        }

        let maxCore = recent.last?.cores.max() ?? 0
        if maxCore >= 0.9, busy < 2.5, cores >= 4 {
            let pegged = max(1, recent.last?.cores.filter { $0 >= 0.9 }.count ?? 1)
            return Verdict(kind: .singleThread, title: pegged == 1 ? "Single-thread bound" : "Few-thread bound",
                           detail: "\(pegged) core\(pegged == 1 ? "" : "s") pegged, \(cores - pegged) mostly idle",
                           severity: .normal, symbol: "arrow.right.to.line")
        }

        if cpu >= 0.6 {
            return Verdict(kind: .busy, title: "Busy", detail: "\(coresText) · \(headroom)% headroom",
                           severity: .normal, symbol: "gauge.with.dots.needle.67percent")
        }
        if cpu >= 0.25 {
            return Verdict(kind: .moderate, title: "Moderate load", detail: "\(coresText) · \(headroom)% headroom",
                           severity: .normal, symbol: "gauge.with.dots.needle.50percent")
        }
        return Verdict(kind: .idle, title: "Plenty of headroom", detail: "\(coresText) · \(headroom)% free",
                       severity: .normal, symbol: "gauge.with.dots.needle.33percent")
    }
}
