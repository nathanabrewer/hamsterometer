import Darwin
import Foundation
import IOKit

// MARK: - CPU

/// Per-core utilization from `host_processor_info` tick counters.
final class CPUSampler {
    let count: Int
    private let host = mach_host_self()
    private var previous: [UInt32] = []

    init() {
        count = max(1, Self.readTicks(host: mach_host_self())?.count ?? 0) / Int(CPU_STATE_MAX)
    }

    struct Reading { var cores: [Float]; var user: Float; var system: Float }

    func sample() -> Reading? {
        guard let ticks = Self.readTicks(host: host) else { return nil }
        defer { previous = ticks }
        guard previous.count == ticks.count else { return nil }
        return Self.usage(previous: previous, current: ticks)
    }

    /// Tick counters are 32-bit and wrap; wrapping subtraction keeps deltas right.
    static func usage(previous: [UInt32], current: [UInt32]) -> Reading {
        let states = Int(CPU_STATE_MAX)
        let n = current.count / states
        var cores = [Float](repeating: 0, count: n)
        var userTotal: UInt64 = 0, systemTotal: UInt64 = 0, allTotal: UInt64 = 0
        for core in 0..<n {
            let base = core * states
            func delta(_ state: Int32) -> UInt64 {
                UInt64(current[base + Int(state)] &- previous[base + Int(state)])
            }
            let user = delta(CPU_STATE_USER) + delta(CPU_STATE_NICE)
            let system = delta(CPU_STATE_SYSTEM)
            let idle = delta(CPU_STATE_IDLE)
            let total = user + system + idle
            cores[core] = total > 0 ? Float(Double(user + system) / Double(total)) : 0
            userTotal += user
            systemTotal += system
            allTotal += total
        }
        let user = allTotal > 0 ? Float(Double(userTotal) / Double(allTotal)) : 0
        let system = allTotal > 0 ? Float(Double(systemTotal) / Double(allTotal)) : 0
        return Reading(cores: cores, user: user, system: system)
    }

    private static func readTicks(host: host_t) -> [UInt32]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(
                task_self_trap(),
                vm_address_t(UInt(bitPattern: info)),
                vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            )
        }
        return (0..<Int(infoCount)).map { UInt32(bitPattern: info[$0]) }
    }
}

// MARK: - Memory

final class MemorySampler {
    private let host = mach_host_self()
    private let pageSize: UInt64
    private let total: UInt64
    private var previous: vm_statistics64?

    init() {
        var size: vm_size_t = 0
        host_page_size(mach_host_self(), &size)
        pageSize = UInt64(size > 0 ? size : 16384)
        total = Sysctl.uint64("hw.memsize") ?? 0
    }

    func sample(elapsed: Double) -> MemorySnapshot {
        var snapshot = MemorySnapshot()
        snapshot.total = total

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            let anonymous = UInt64(stats.internal_page_count)
            let purgeable = UInt64(stats.purgeable_count)
            snapshot.app = (anonymous > purgeable ? anonymous - purgeable : 0) * pageSize
            snapshot.wired = UInt64(stats.wire_count) * pageSize
            snapshot.compressed = UInt64(stats.compressor_page_count) * pageSize
            snapshot.cached = (UInt64(stats.external_page_count) + purgeable) * pageSize

            if let previous, elapsed > 0 {
                func rate(_ now: UInt64, _ before: UInt64) -> Double {
                    now >= before ? Double((now - before) * pageSize) / elapsed : 0
                }
                snapshot.pageoutRate = rate(stats.pageouts, previous.pageouts)
                snapshot.swapinRate = rate(stats.swapins, previous.swapins)
                snapshot.swapoutRate = rate(stats.swapouts, previous.swapouts)
            }
            previous = stats
        }

        if let swap = Sysctl.value("vm.swapusage", as: xsw_usage.self) {
            snapshot.swapUsed = swap.xsu_used
            snapshot.swapTotal = swap.xsu_total
        }
        if let level = Sysctl.int("kern.memorystatus_vm_pressure_level") {
            snapshot.pressureLevel = PressureLevel(rawValue: level) ?? (level >= 4 ? .critical : .normal)
        }
        // memorystatus_level is the percentage of memory the kernel considers
        // available; pressure is its complement.
        if let available = Sysctl.int("kern.memorystatus_level") {
            snapshot.pressure = Float(max(0, min(100, 100 - available))) / 100
        }
        return snapshot
    }
}

// MARK: - GPU

/// Reads `PerformanceStatistics` from the IOAccelerator service(s).
final class GPUSampler {
    private var services: [io_service_t] = []
    let coreCount: Int?

    init() {
        var iterator: io_iterator_t = 0
        var cores: Int?
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS {
            while case let service = IOIteratorNext(iterator), service != 0 {
                services.append(service)
                if let value = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? NSNumber {
                    cores = (cores ?? 0) + value.intValue
                }
            }
            IOObjectRelease(iterator)
        }
        coreCount = cores
    }

    deinit {
        services.forEach { IOObjectRelease($0) }
    }

    struct Reading { var utilization: Float; var memory: UInt64? }

    func sample() -> Reading? {
        var best: Reading?
        for service in services {
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
                let utilization = (stats["Device Utilization %"] as? NSNumber)?.floatValue
            else { continue }
            let memory = (stats["In use system memory"] as? NSNumber)?.uint64Value
            if best == nil || utilization / 100 > best!.utilization {
                best = Reading(utilization: min(1, utilization / 100), memory: memory)
            }
        }
        return best
    }
}

// MARK: - Disk

/// Sums `IOBlockStorageDriver` byte counters across every attached device.
final class DiskSampler {
    private var previous: [String: (read: UInt64, write: UInt64)] = [:]

    func sample(elapsed: Double) -> (read: Double, write: Double) {
        var current: [String: (read: UInt64, write: UInt64)] = [:]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(entry, &entryID)
            guard let stats = IORegistryEntryCreateCFProperty(entry, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] else { continue }
            let read = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            let write = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            current[String(entryID)] = (read, write)
        }

        var read: UInt64 = 0, write: UInt64 = 0
        // Only devices present in both samples count, so attaching a drive
        // never shows up as a burst of its lifetime totals.
        for (key, now) in current {
            guard let before = previous[key] else { continue }
            if now.read >= before.read { read += now.read - before.read }
            if now.write >= before.write { write += now.write - before.write }
        }
        previous = current
        guard elapsed > 0 else { return (0, 0) }
        return (Double(read) / elapsed, Double(write) / elapsed)
    }
}

// MARK: - Network

/// Physical-interface byte counters via `NET_RT_IFLIST2` (64-bit counters,
/// unlike `getifaddrs`, which wraps at 4 GB).
final class NetworkSampler {
    private var previous: [UInt16: (inBytes: UInt64, outBytes: UInt64)] = [:]

    func sample(elapsed: Double) -> (incoming: Double, outgoing: Double) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return (0, 0) }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: length, alignment: 8)
        defer { buffer.deallocate() }
        guard sysctl(&mib, 6, buffer, &length, nil, 0) == 0 else { return (0, 0) }

        var current: [UInt16: (inBytes: UInt64, outBytes: UInt64)] = [:]
        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= length {
            let header = buffer.advanced(by: offset).loadUnaligned(as: if_msghdr.self)
            guard header.ifm_msglen > 0 else { break }
            if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                let message = buffer.advanced(by: offset).loadUnaligned(as: if_msghdr2.self)
                let type = Int32(message.ifm_data.ifi_type)
                let isLoopback = message.ifm_flags & IFF_LOOPBACK != 0
                // Ethernet and Wi-Fi both report IFT_ETHER. Tunnels and bridges
                // are skipped because their traffic is already counted on a
                // physical interface.
                if !isLoopback, type == IFT_ETHER || type == 0xFF /* IFT_CELLULAR */ {
                    current[message.ifm_index] = (message.ifm_data.ifi_ibytes, message.ifm_data.ifi_obytes)
                }
            }
            offset += Int(header.ifm_msglen)
        }

        var incoming: UInt64 = 0, outgoing: UInt64 = 0
        for (index, now) in current {
            guard let before = previous[index] else { continue }
            if now.inBytes >= before.inBytes { incoming += now.inBytes - before.inBytes }
            if now.outBytes >= before.outBytes { outgoing += now.outBytes - before.outBytes }
        }
        previous = current
        guard elapsed > 0 else { return (0, 0) }
        return (Double(incoming) / elapsed, Double(outgoing) / elapsed)
    }
}

// MARK: - System

enum SystemProbe {
    static func loadAverage() -> LoadAverage {
        guard let value = Sysctl.value("vm.loadavg", as: loadavg.self), value.fscale > 0 else { return LoadAverage() }
        let scale = Double(value.fscale)
        return LoadAverage(
            one: Double(value.ldavg.0) / scale,
            five: Double(value.ldavg.1) / scale,
            fifteen: Double(value.ldavg.2) / scale
        )
    }
}
