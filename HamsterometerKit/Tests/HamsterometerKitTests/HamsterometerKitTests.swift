import Darwin
import Foundation
import Testing
@testable import HamsterometerKit

// MARK: - Helpers

private func sample(at time: Date, cpu: Float, cores: [Float]? = nil, elapsed: Double = 1, gpu: Float? = nil,
                    pressure: PressureLevel = .normal, swapout: Double = 0) -> Sample {
    var memory = MemorySnapshot()
    memory.total = 100
    memory.app = 40
    memory.pressureLevel = pressure
    memory.swapoutRate = swapout
    let cores = cores ?? Array(repeating: cpu, count: 4)
    return Sample(time: time, elapsed: elapsed, cores: cores, user: cpu, system: 0, gpu: gpu, memory: memory)
}

private func point(at seconds: Double, cpu: Float, coreCount: Int = 4) -> SeriesPoint {
    SeriesPoint(sample: sample(at: Date(timeIntervalSince1970: seconds), cpu: cpu, cores: Array(repeating: cpu, count: coreCount)))
}

private let quadMachine = MachineInfo(
    chip: "Test", model: "Test1,1", logicalCPUs: 4, memoryBytes: 100, gpuCores: 8,
    levels: [
        PerfLevel(index: 0, name: "Performance", cpus: [2, 3], clusters: [[2, 3]]),
        PerfLevel(index: 1, name: "Efficiency", cpus: [0, 1], clusters: [[0, 1]]),
    ]
)

// MARK: - CPU

@Test func cpuUsageHandlesCounterWraparound() {
    // One core: user, system, idle, nice.
    let before: [UInt32] = [UInt32.max - 9, 100, 1_000, 0]
    let after: [UInt32] = [40, 110, 1_040, 10] // user wrapped: +50
    let reading = CPUSampler.usage(previous: before, current: after)
    // busy = 50 user + 10 nice + 10 system = 70; idle = 40
    #expect(abs(reading.cores[0] - 70.0 / 110.0) < 0.0001)
    #expect(abs(reading.user - 60.0 / 110.0) < 0.0001)
    #expect(abs(reading.system - 10.0 / 110.0) < 0.0001)
}

@Test func cpuUsageIdleCoreIsZero() {
    let reading = CPUSampler.usage(previous: [0, 0, 0, 0], current: [0, 0, 0, 0])
    #expect(reading.cores == [0])
}

// MARK: - Topology

@Test func topologyMapsInterleavedMultiDieLayout() {
    // M5 Ultra: per die, 12 mid-tier (M) cores then 6 top-tier (P) cores.
    var nodes: [Topology.CPUNode] = []
    for die in 0..<2 {
        let base = die * 18
        for i in 0..<12 { nodes.append(.init(logicalID: base + i, type: "M", cluster: die * 3 + i / 6)) }
        for i in 0..<6 { nodes.append(.init(logicalID: base + 12 + i, type: "P", cluster: die * 3 + 2)) }
    }
    let infos = [Topology.LevelInfo(name: "Super", count: 12, perL2: 6), .init(name: "Performance", count: 24, perL2: 6)]
    let levels = Topology.build(infos: infos, nodes: nodes, cpuCount: 36)

    #expect(levels.map(\.name) == ["Super", "Performance"])
    #expect(levels[0].cpus == Array(12..<18) + Array(30..<36))
    #expect(levels[1].cpus == Array(0..<12) + Array(18..<30))
    #expect(levels[0].clusters.count == 2)
    #expect(levels[1].clusters.count == 4)
}

@Test func topologyFallsBackToLowestTierFirst() {
    let infos = [Topology.LevelInfo(name: "Performance", count: 8, perL2: 4), .init(name: "Efficiency", count: 4, perL2: 4)]
    let levels = Topology.build(infos: infos, nodes: [], cpuCount: 12)
    #expect(levels[0].name == "Performance")
    #expect(levels[0].cpus == Array(4..<12))
    #expect(levels[0].clusters == [[4, 5, 6, 7], [8, 9, 10, 11]])
    #expect(levels[1].cpus == Array(0..<4))
}

@Test func topologySingleLevel() {
    let levels = Topology.build(infos: [.init(name: "Performance", count: 8, perL2: 0)], nodes: [], cpuCount: 8)
    #expect(levels.count == 1)
    #expect(levels[0].cpus.count == 8)
}

// MARK: - Aggregation

@Test func accumulatorWeightsByDuration() {
    var acc = Accumulator(start: Date(timeIntervalSince1970: 0), coreCount: 4)
    acc.add(SeriesPoint(sample: sample(at: Date(timeIntervalSince1970: 0), cpu: 1.0, elapsed: 3)))
    acc.add(SeriesPoint(sample: sample(at: Date(timeIntervalSince1970: 3), cpu: 0.0, elapsed: 1, gpu: 0.5)))
    let result = try! #require(acc.result())
    #expect(result.duration == 4)
    #expect(abs(result.cpu - 0.75) < 0.0001)
    #expect(result.cpuPeak == 1.0)
    // GPU averages only over the time it was reported.
    #expect(result.gpu == 0.5)
    #expect(result.loadSeconds[9] == 3)
    #expect(result.loadSeconds[0] == 1)
}

@Test func historyRollsUpMinutesAndQuarters() {
    let history = History(coreCount: 4)
    // 31 minutes of 1 Hz samples starting on a quarter boundary.
    let start = 1_800_000_000.0 // divisible by 900
    for s in 0..<(31 * 60) {
        history.append(point(at: start + Double(s), cpu: s < 60 ? 1.0 : 0.5))
    }
    #expect(history.minutes.count == 30)
    #expect(history.minutes[0].cpu == 1.0)
    #expect(history.minutes[1].cpu == 0.5)
    #expect(history.quarters.count == 1)
    #expect(abs(history.quarters[0].cpu - (1.0 + 14 * 0.5) / 15) < 0.0001)
    #expect(history.live.count == 15 * 60 + 1)

    let now = Date(timeIntervalSince1970: start + 31 * 60)
    let hour = history.points(for: .hour, now: now)
    #expect(hour.count == 31) // 30 closed minutes + the open one
    let month = history.points(for: .month, now: now)
    // Closed quarter, the second quarter (closed minutes 15-29), and the
    // open third quarter holding only the in-progress minute.
    #expect(month.count == 3)
    #expect(abs(month.map(\.duration).reduce(0, +) - Double(31 * 60)) < 0.001)
}

@Test func historyRoundTripsThroughBinaryEncoding() throws {
    let history = History(coreCount: 4)
    let start = 1_800_000_000.0
    for s in 0..<(20 * 60) {
        history.append(point(at: start + Double(s), cpu: Float(s % 100) / 100))
    }
    let now = Date(timeIntervalSince1970: start + 20 * 60)
    let decoded = try #require(History.decode(history.encoded(), coreCount: 4, now: now))
    #expect(decoded.minutes.count == history.minutes.count)
    #expect(decoded.quarters.count == history.quarters.count)
    #expect(abs(decoded.minutes[3].cpu - history.minutes[3].cpu) < 0.0001)
    #expect(abs(decoded.minutes[3].cores[0] - history.minutes[3].cores[0]) < 0.003)
    let original = history.points(for: .hour, now: now)
    let restored = decoded.points(for: .hour, now: now)
    #expect(original.count == restored.count)
    #expect(History.decode(history.encoded(), coreCount: 8, now: now) == nil)
}

@Test func bucketsBridgeJitterButKeepRealGaps() {
    let start = Date(timeIntervalSince1970: 0)
    // Samples at 0..9 s, a 10 s hole, then 20..29 s; column 5 is missing (jitter).
    var points = (0..<30).filter { !($0 >= 10 && $0 < 20) && $0 != 5 }.map { point(at: Double($0), cpu: 0.5) }
    points[0].cpu = 1
    let columns = Buckets.make(points, start: start, end: Date(timeIntervalSince1970: 30), columns: 30, coreCount: 4)
    #expect(columns.count == 30)
    #expect(columns[5] != nil)
    #expect(columns[12] == nil)
    #expect(columns[0]?.cpu == 1)
}

// MARK: - Verdict

@Test func verdictSpotsSingleThreadBottleneck() {
    let now = Date()
    let s = sample(at: now, cpu: 0.25, cores: [0, 0, 1, 0])
    let verdict = Verdict.evaluate(recent: [SeriesPoint(sample: s)], latest: s, machine: quadMachine)
    #expect(verdict.kind == .singleThread)
}

@Test func verdictSpotsTierImbalanceAndSaturation() {
    let now = Date()
    let imbalance = sample(at: now, cpu: 0.5, cores: [0.1, 0.1, 0.95, 0.95])
    #expect(Verdict.evaluate(recent: [SeriesPoint(sample: imbalance)], latest: imbalance, machine: quadMachine).kind == .tierImbalance)

    let maxed = sample(at: now, cpu: 0.97, cores: [0.95, 0.96, 0.98, 0.99])
    #expect(Verdict.evaluate(recent: [SeriesPoint(sample: maxed)], latest: maxed, machine: quadMachine).kind == .cpuMaxed)

    let swapping = sample(at: now, cpu: 0.3, pressure: .warning, swapout: 50_000_000)
    let memory = Verdict.evaluate(recent: [SeriesPoint(sample: swapping)], latest: swapping, machine: quadMachine)
    #expect(memory.kind == .memory)
    #expect(memory.severity == .warning)
}

@Test func verdictGradesGeneralLoad() {
    let now = Date()
    func kind(_ cpu: Float) -> Verdict.Kind {
        let s = sample(at: now, cpu: cpu, cores: Array(repeating: cpu, count: 4))
        return Verdict.evaluate(recent: [SeriesPoint(sample: s)], latest: s, machine: quadMachine).kind
    }
    #expect(kind(0.1) == .idle)
    #expect(kind(0.45) == .moderate)
    #expect(kind(0.7) == .busy)
    #expect(kind(0.95) == .cpuMaxed)
}

@Test func rangeSummaryReportsSaturationShare() {
    let points = (0..<10).map { point(at: Double($0), cpu: $0 < 3 ? 0.95 : 0.05) }
    let summary = RangeSummary(points: points, levels: quadMachine.levels)
    #expect(abs(summary.saturatedShare - 0.3) < 0.0001)
    #expect(abs(summary.idleShare - 0.7) < 0.0001)
    #expect(abs(summary.loadShares.reduce(0, +) - 1) < 0.0001)
}

// MARK: - Format

@Test func formatting() {
    #expect(Format.percent(Float(0.594)) == "59%")
    #expect(Format.cores(21.43) == "21")
    #expect(Format.cores(2.43) == "2.4")
    #expect(Format.memory(512 * 1024 * 1024 * 1024) == "512 GB")
    #expect(Format.rate(1_250_000) == "1.2 MB/s" || Format.rate(1_250_000) == "1.3 MB/s")
    #expect(Format.compactRate(340_000) == "340K")
    #expect(Format.compactRate(0.2) == "0")
    #expect(Format.duration(3_725) == "1h 2m")
}

// MARK: - Live smoke test (reads this Mac's real counters)

@Test func engineProducesPlausibleSamples() async throws {
    let engine = SamplingEngine()
    #expect(await engine.sample() == nil)
    try await Task.sleep(for: .milliseconds(300))
    let s = try #require(await engine.sample())
    #expect(s.cores.count == engine.machine.logicalCPUs)
    #expect(s.cores.allSatisfy { $0 >= 0 && $0 <= 1 })
    #expect(s.memory.total > 0)
    #expect(s.memory.used <= s.memory.total)
    #expect(engine.machine.levels.flatMap(\.cpus).sorted() == Array(0..<engine.machine.logicalCPUs))
}

extension Sample: Equatable {
    public static func == (a: Sample, b: Sample) -> Bool { a.time == b.time }
}
