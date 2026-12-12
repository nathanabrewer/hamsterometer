import Darwin
import Foundation

public struct ProcessUsage: Sendable, Identifiable, Equatable {
    public var pid: Int32
    public var name: String
    public var path: String?
    /// In cores: 1.0 is one core fully busy, 4.0 is four.
    public var cpu: Double
    public var memory: UInt64

    public var id: Int32 { pid }
}

/// Per-process CPU from `proc_pid_rusage` deltas.
///
/// The App Sandbox blocks reading other processes, so `available` is false in
/// the App Store build; the UI hides the list and offers Activity Monitor instead.
final class ProcessSampler {
    let available: Bool
    private var previous: [pid_t: UInt64] = [:]
    private var lastInstant: ContinuousClock.Instant?
    private let numer: UInt64
    private let denom: UInt64

    init() {
        available = proc_listallpids(nil, 0) > 0
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        numer = UInt64(max(timebase.numer, 1))
        denom = UInt64(max(timebase.denom, 1))
    }

    func reset() {
        previous.removeAll()
        lastInstant = nil
    }

    func sample(limit: Int) -> [ProcessUsage] {
        guard available else { return [] }
        let now = ContinuousClock.now
        let elapsed = lastInstant.map { $0.duration(to: now).seconds } ?? 0
        lastInstant = now

        let estimate = Int(proc_listallpids(nil, 0))
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: estimate + 64)
        let found = pids.withUnsafeMutableBufferPointer {
            Int(proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<pid_t>.size)))
        }

        var current: [pid_t: UInt64] = [:]
        current.reserveCapacity(found)
        var busy: [(pid: pid_t, cpu: Double, memory: UInt64)] = []
        for pid in pids.prefix(max(0, found)) where pid > 0 {
            var info = rusage_info_v2()
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            guard status == 0 else { continue }
            // rusage CPU times are in Mach time units on Apple silicon.
            let nanos = (info.ri_user_time + info.ri_system_time) * numer / denom
            current[pid] = nanos
            if elapsed > 0, let before = previous[pid], nanos > before {
                let cores = Double(nanos - before) / 1e9 / elapsed
                if cores >= 0.005 { busy.append((pid, cores, info.ri_phys_footprint)) }
            }
        }
        previous = current

        return busy.sorted { $0.cpu > $1.cpu }.prefix(limit).map { entry in
            ProcessUsage(pid: entry.pid, name: Self.name(of: entry.pid), path: Self.path(of: entry.pid), cpu: entry.cpu, memory: entry.memory)
        }
    }

    private static func name(of pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : "pid \(pid)"
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }
}
