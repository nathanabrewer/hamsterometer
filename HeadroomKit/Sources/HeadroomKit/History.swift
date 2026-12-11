import Foundation

public enum TimeRange: String, CaseIterable, Codable, Sendable, Identifiable {
    case twoMinutes = "2m"
    case fifteenMinutes = "15m"
    case hour = "1h"
    case twelveHours = "12h"
    case twoDays = "2d"
    case month = "30d"

    public enum Tier: Sendable { case live, minutes, quarters }

    public var id: String { rawValue }
    public var label: String { rawValue }

    public var duration: TimeInterval {
        switch self {
        case .twoMinutes: 120
        case .fifteenMinutes: 900
        case .hour: 3_600
        case .twelveHours: 43_200
        case .twoDays: 172_800
        case .month: 2_592_000
        }
    }

    public var tier: Tier {
        switch self {
        case .twoMinutes, .fifteenMinutes: .live
        case .hour, .twelveHours, .twoDays: .minutes
        case .month: .quarters
        }
    }

    /// Spacing of the stored points this range reads from.
    public func step(sampleInterval: Double) -> Double {
        switch tier {
        case .live: sampleInterval
        case .minutes: History.minute
        case .quarters: History.quarter
        }
    }

    /// e.g. "15 min ago", for the left end of a time axis.
    public var startLabel: String {
        switch self {
        case .twoMinutes: "2 min ago"
        case .fifteenMinutes: "15 min ago"
        case .hour: "1 hr ago"
        case .twelveHours: "12 hr ago"
        case .twoDays: "2 days ago"
        case .month: "30 days ago"
        }
    }
}

/// Three tiers of history: every sample for 15 minutes, per-minute aggregates
/// for 48 hours, and per-15-minute aggregates for 30 days. The two longer
/// tiers are persisted so charts survive restarts.
public final class History {
    public static let minute: TimeInterval = 60
    public static let quarter: TimeInterval = 900
    public static let liveRetention: TimeInterval = 15 * 60
    public static let minuteRetention: TimeInterval = 48 * 3_600
    public static let quarterRetention: TimeInterval = 30 * 86_400

    public let coreCount: Int
    public private(set) var live: [SeriesPoint] = []
    public private(set) var minutes: [SeriesPoint] = []
    public private(set) var quarters: [SeriesPoint] = []
    private var minuteAcc: Accumulator?
    private var quarterAcc: Accumulator?

    public init(coreCount: Int) {
        self.coreCount = coreCount
    }

    public func append(_ point: SeriesPoint) {
        guard point.cores.count == coreCount else { return }
        live.append(point)
        Self.trim(&live, before: point.time.addingTimeInterval(-Self.liveRetention))

        let minuteStart = Self.floor(point.time, to: Self.minute)
        if let acc = minuteAcc, acc.start != minuteStart {
            closeMinute(acc)
            minuteAcc = nil
        }
        if minuteAcc == nil { minuteAcc = Accumulator(start: minuteStart, coreCount: coreCount) }
        minuteAcc?.add(point)
    }

    private func closeMinute(_ acc: Accumulator) {
        guard let point = acc.result() else { return }
        minutes.append(point)
        Self.trim(&minutes, before: point.time.addingTimeInterval(-Self.minuteRetention))

        let quarterStart = Self.floor(point.time, to: Self.quarter)
        if let q = quarterAcc, q.start != quarterStart {
            if let closed = q.result() {
                quarters.append(closed)
                Self.trim(&quarters, before: closed.time.addingTimeInterval(-Self.quarterRetention))
            }
            quarterAcc = nil
        }
        if quarterAcc == nil { quarterAcc = Accumulator(start: quarterStart, coreCount: coreCount) }
        quarterAcc?.add(point)
    }

    /// Points covering `range` ending at `now`, including the bucket still in progress.
    public func points(for range: TimeRange, now: Date = Date()) -> [SeriesPoint] {
        let start = now.addingTimeInterval(-range.duration)
        switch range.tier {
        case .live:
            return Array(live[Self.firstIndex(in: live, notBefore: start)...])
        case .minutes:
            var result = Array(minutes[Self.firstIndex(in: minutes, notBefore: start)...])
            if let partial = minuteAcc?.result() { result.append(partial) }
            return result
        case .quarters:
            var result = Array(quarters[Self.firstIndex(in: quarters, notBefore: start)...])
            // The open quarter holds closed minutes only; fold in the open
            // minute too. If that minute already starts a new quarter, the
            // open quarter is complete and is emitted on its own.
            var open = quarterAcc
            if let minute = minuteAcc?.result() {
                let minuteQuarter = Self.floor(minute.time, to: Self.quarter)
                if let current = open, current.start != minuteQuarter {
                    if let closed = current.result() { result.append(closed) }
                    open = nil
                }
                if open == nil { open = Accumulator(start: minuteQuarter, coreCount: coreCount) }
                open?.add(minute)
            }
            if let partial = open?.result() { result.append(partial) }
            return result
        }
    }

    /// The most recent `seconds` of live samples.
    public func recent(_ seconds: TimeInterval) -> ArraySlice<SeriesPoint> {
        guard let last = live.last else { return [] }
        return live[Self.firstIndex(in: live, notBefore: last.time.addingTimeInterval(-seconds))...]
    }

    public func clear() {
        live.removeAll()
        minutes.removeAll()
        quarters.removeAll()
        minuteAcc = nil
        quarterAcc = nil
    }

    // MARK: Helpers

    static func floor(_ date: Date, to step: TimeInterval) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / step).rounded(.down) * step)
    }

    static func firstIndex(in points: [SeriesPoint], notBefore date: Date) -> Int {
        var low = 0, high = points.count
        while low < high {
            let mid = (low + high) / 2
            if points[mid].time < date { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private static func trim(_ points: inout [SeriesPoint], before date: Date) {
        let index = firstIndex(in: points, notBefore: date)
        if index > 0 { points.removeFirst(index) }
    }
}

// MARK: - Persistence

extension History {
    private static let magic: UInt32 = 0x4844_524D // "HDRM"
    private static let version: UInt16 = 1

    /// Compact binary form. Per-core values are quantized to one byte
    /// (0.4% resolution), which is plenty for heatmaps and keeps 30 days of
    /// history around a megabyte.
    public func encoded() -> Data {
        var w = BinaryWriter()
        w.put(Self.magic)
        w.put(Self.version)
        w.put(UInt16(coreCount))
        for list in [minutes, quarters] {
            w.put(UInt32(list.count))
            list.forEach { w.put($0) }
        }
        for acc in [minuteAcc, quarterAcc] {
            if let point = acc?.result() {
                w.put(UInt8(1))
                w.put(point)
            } else {
                w.put(UInt8(0))
            }
        }
        return w.data
    }

    public static func decode(_ data: Data, coreCount: Int, now: Date = Date()) -> History? {
        var r = BinaryReader(data)
        guard r.get(UInt32.self) == magic, r.get(UInt16.self) == version,
              let cores = r.get(UInt16.self), Int(cores) == coreCount else { return nil }
        let history = History(coreCount: coreCount)
        for tier in 0..<2 {
            guard let count = r.get(UInt32.self) else { return nil }
            var list: [SeriesPoint] = []
            list.reserveCapacity(Int(count))
            for _ in 0..<count {
                guard let p = r.getPoint(coreCount: coreCount) else { return nil }
                list.append(p)
            }
            if tier == 0 { history.minutes = list } else { history.quarters = list }
        }
        for tier in 0..<2 {
            guard let flag = r.get(UInt8.self) else { return nil }
            guard flag == 1 else { continue }
            guard let p = r.getPoint(coreCount: coreCount) else { return nil }
            var acc = Accumulator(start: p.time, coreCount: coreCount)
            acc.add(p)
            if tier == 0 { history.minuteAcc = acc } else { history.quarterAcc = acc }
        }
        trim(&history.minutes, before: now.addingTimeInterval(-minuteRetention))
        trim(&history.quarters, before: now.addingTimeInterval(-quarterRetention))
        return history
    }
}

struct BinaryWriter {
    var data = Data()

    mutating func put<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    mutating func put(_ value: Float) { put(value.bitPattern) }
    mutating func put(_ value: Double) { put(value.bitPattern) }

    mutating func put(_ p: SeriesPoint) {
        put(p.time.timeIntervalSince1970)
        put(p.duration)
        put(p.cpu); put(p.cpuPeak)
        put(p.gpu ?? -1); put(p.gpuPeak ?? -1)
        put(p.memUsed); put(p.memPressure); put(p.memPressurePeak)
        put(p.swapUsed); put(p.swapout)
        put(p.diskRead); put(p.diskWrite); put(p.diskReadPeak); put(p.diskWritePeak)
        put(p.netIn); put(p.netOut); put(p.netInPeak); put(p.netOutPeak)
        put(p.load1)
        p.loadSeconds.forEach { put($0) }
        p.cores.forEach { put(UInt8(max(0, min(255, ($0 * 255).rounded())))) }
    }
}

struct BinaryReader {
    let data: Data
    var offset = 0

    init(_ data: Data) { self.data = data }

    mutating func get<T: FixedWidthInteger>(_: T.Type) -> T? {
        let size = MemoryLayout<T>.size
        guard offset + size <= data.count else { return nil }
        let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
        offset += size
        return T(littleEndian: value)
    }

    mutating func float() -> Float? { get(UInt32.self).map(Float.init(bitPattern:)) }
    mutating func double() -> Double? { get(UInt64.self).map(Double.init(bitPattern:)) }

    mutating func getPoint(coreCount: Int) -> SeriesPoint? {
        guard let time = double(), let duration = double() else { return nil }
        var p = SeriesPoint(time: Date(timeIntervalSince1970: time), duration: duration, coreCount: coreCount)
        guard let cpu = float(), let cpuPeak = float(), let gpu = float(), let gpuPeak = float(),
              let memUsed = float(), let memPressure = float(), let memPressurePeak = float(),
              let swapUsed = double(), let swapout = double(),
              let diskRead = double(), let diskWrite = double(), let diskReadPeak = double(), let diskWritePeak = double(),
              let netIn = double(), let netOut = double(), let netInPeak = double(), let netOutPeak = double(),
              let load1 = float()
        else { return nil }
        p.cpu = cpu; p.cpuPeak = cpuPeak
        p.gpu = gpu >= 0 ? gpu : nil
        p.gpuPeak = gpuPeak >= 0 ? gpuPeak : nil
        p.memUsed = memUsed; p.memPressure = memPressure; p.memPressurePeak = memPressurePeak
        p.swapUsed = swapUsed; p.swapout = swapout
        p.diskRead = diskRead; p.diskWrite = diskWrite; p.diskReadPeak = diskReadPeak; p.diskWritePeak = diskWritePeak
        p.netIn = netIn; p.netOut = netOut; p.netInPeak = netInPeak; p.netOutPeak = netOutPeak
        p.load1 = load1
        for i in 0..<loadBinCount {
            guard let v = float() else { return nil }
            p.loadSeconds[i] = v
        }
        for i in 0..<coreCount {
            guard let v = get(UInt8.self) else { return nil }
            p.cores[i] = Float(v) / 255
        }
        return p
    }
}
