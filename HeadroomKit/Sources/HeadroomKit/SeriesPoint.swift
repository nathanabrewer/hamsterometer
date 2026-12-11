import Foundation

/// Number of buckets in the "time at load" histogram (10% steps of total CPU).
public let loadBinCount = 10

/// One point on a history chart: either a single sample or an aggregate of
/// many. Means are weighted by `duration`; peaks are maxima of the inputs.
public struct SeriesPoint: Sendable, Equatable, Codable {
    public var time: Date
    /// Seconds of measurement this point represents.
    public var duration: Double
    public var cpu: Float
    public var cpuPeak: Float
    public var cores: [Float]
    public var gpu: Float?
    public var gpuPeak: Float?
    public var memUsed: Float
    public var memPressure: Float
    public var memPressurePeak: Float
    public var swapUsed: Double
    public var swapout: Double
    public var diskRead: Double
    public var diskWrite: Double
    public var diskReadPeak: Double
    public var diskWritePeak: Double
    public var netIn: Double
    public var netOut: Double
    public var netInPeak: Double
    public var netOutPeak: Double
    public var load1: Float
    /// Seconds spent in each 10%-of-total-CPU band.
    public var loadSeconds: [Float]

    public init(sample: Sample) {
        time = sample.time
        duration = sample.elapsed
        cpu = sample.cpu
        cpuPeak = sample.cpu
        cores = sample.cores
        gpu = sample.gpu
        gpuPeak = sample.gpu
        memUsed = sample.memory.usedFraction
        memPressure = sample.memory.pressure
        memPressurePeak = sample.memory.pressure
        swapUsed = Double(sample.memory.swapUsed)
        swapout = sample.memory.swapoutRate
        diskRead = sample.diskRead
        diskWrite = sample.diskWrite
        diskReadPeak = sample.diskRead
        diskWritePeak = sample.diskWrite
        netIn = sample.netIn
        netOut = sample.netOut
        netInPeak = sample.netIn
        netOutPeak = sample.netOut
        load1 = Float(sample.load.one)
        var bins = [Float](repeating: 0, count: loadBinCount)
        bins[Self.bin(for: sample.cpu)] = Float(sample.elapsed)
        loadSeconds = bins
    }

    init(time: Date, duration: Double, coreCount: Int) {
        self.time = time
        self.duration = duration
        cpu = 0; cpuPeak = 0
        cores = [Float](repeating: 0, count: coreCount)
        gpu = nil; gpuPeak = nil
        memUsed = 0; memPressure = 0; memPressurePeak = 0
        swapUsed = 0; swapout = 0
        diskRead = 0; diskWrite = 0; diskReadPeak = 0; diskWritePeak = 0
        netIn = 0; netOut = 0; netInPeak = 0; netOutPeak = 0
        load1 = 0
        loadSeconds = [Float](repeating: 0, count: loadBinCount)
    }

    public static func bin(for cpu: Float) -> Int {
        min(loadBinCount - 1, max(0, Int(cpu * Float(loadBinCount))))
    }

    public var coresBusy: Float { cores.reduce(0, +) }
    public var end: Date { time.addingTimeInterval(duration) }
}

/// Folds points into one, weighting means by each point's duration.
public struct Accumulator: Sendable {
    public let start: Date
    public private(set) var seconds: Double = 0
    private let coreCount: Int
    private var cpu = 0.0, cpuPeak: Float = 0
    private var cores: [Double]
    private var gpu = 0.0, gpuSeconds = 0.0, gpuPeak: Float?
    private var memUsed = 0.0, memPressure = 0.0, memPressurePeak: Float = 0
    private var swapUsed = 0.0, swapout = 0.0
    private var diskRead = 0.0, diskWrite = 0.0, diskReadPeak = 0.0, diskWritePeak = 0.0
    private var netIn = 0.0, netOut = 0.0, netInPeak = 0.0, netOutPeak = 0.0
    private var load1 = 0.0
    private var loadSeconds: [Float]

    public init(start: Date, coreCount: Int) {
        self.start = start
        self.coreCount = coreCount
        cores = [Double](repeating: 0, count: coreCount)
        loadSeconds = [Float](repeating: 0, count: loadBinCount)
    }

    public var isEmpty: Bool { seconds <= 0 }

    public mutating func add(_ p: SeriesPoint) {
        let w = max(p.duration, 0)
        guard w > 0 else { return }
        seconds += w
        cpu += Double(p.cpu) * w
        cpuPeak = max(cpuPeak, p.cpuPeak)
        for i in 0..<min(coreCount, p.cores.count) { cores[i] += Double(p.cores[i]) * w }
        if let g = p.gpu {
            gpu += Double(g) * w
            gpuSeconds += w
            gpuPeak = max(gpuPeak ?? 0, p.gpuPeak ?? g)
        }
        memUsed += Double(p.memUsed) * w
        memPressure += Double(p.memPressure) * w
        memPressurePeak = max(memPressurePeak, p.memPressurePeak)
        swapUsed = max(swapUsed, p.swapUsed)
        swapout += p.swapout * w
        diskRead += p.diskRead * w
        diskWrite += p.diskWrite * w
        diskReadPeak = max(diskReadPeak, p.diskReadPeak)
        diskWritePeak = max(diskWritePeak, p.diskWritePeak)
        netIn += p.netIn * w
        netOut += p.netOut * w
        netInPeak = max(netInPeak, p.netInPeak)
        netOutPeak = max(netOutPeak, p.netOutPeak)
        load1 += Double(p.load1) * w
        for i in 0..<min(loadBinCount, p.loadSeconds.count) { loadSeconds[i] += p.loadSeconds[i] }
    }

    public func result() -> SeriesPoint? {
        guard seconds > 0 else { return nil }
        let s = seconds
        var p = SeriesPoint(time: start, duration: s, coreCount: coreCount)
        p.cpu = Float(cpu / s)
        p.cpuPeak = cpuPeak
        p.cores = cores.map { Float($0 / s) }
        if gpuSeconds > 0 {
            p.gpu = Float(gpu / gpuSeconds)
            p.gpuPeak = gpuPeak
        }
        p.memUsed = Float(memUsed / s)
        p.memPressure = Float(memPressure / s)
        p.memPressurePeak = memPressurePeak
        p.swapUsed = swapUsed
        p.swapout = swapout / s
        p.diskRead = diskRead / s
        p.diskWrite = diskWrite / s
        p.diskReadPeak = diskReadPeak
        p.diskWritePeak = diskWritePeak
        p.netIn = netIn / s
        p.netOut = netOut / s
        p.netInPeak = netInPeak
        p.netOutPeak = netOutPeak
        p.load1 = Float(load1 / s)
        p.loadSeconds = loadSeconds
        return p
    }
}
