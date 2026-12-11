import Foundation
import IOKit

/// One performance tier of the CPU (e.g. "Super", "Performance", "Efficiency").
/// Index 0 is always the highest-performance tier, matching `hw.perflevel0`.
public struct PerfLevel: Sendable, Hashable, Codable {
    public var index: Int
    public var name: String
    /// Logical CPU numbers (the index into `host_processor_info`) in this tier.
    public var cpus: [Int]
    /// The tier's CPUs split by physical cluster (shared L2), in CPU order.
    public var clusters: [[Int]]

    public init(index: Int, name: String, cpus: [Int], clusters: [[Int]]) {
        self.index = index
        self.name = name
        self.cpus = cpus
        self.clusters = clusters
    }

    public func average(of cores: [Float]) -> Float {
        guard !cpus.isEmpty else { return 0 }
        var total: Float = 0
        for cpu in cpus where cpu < cores.count { total += cores[cpu] }
        return total / Float(cpus.count)
    }
}

public struct MachineInfo: Sendable, Codable, Equatable {
    public var chip: String
    public var model: String
    public var logicalCPUs: Int
    public var memoryBytes: UInt64
    public var gpuCores: Int?
    public var levels: [PerfLevel]

    public init(chip: String, model: String, logicalCPUs: Int, memoryBytes: UInt64, gpuCores: Int?, levels: [PerfLevel]) {
        self.chip = chip
        self.model = model
        self.logicalCPUs = logicalCPUs
        self.memoryBytes = memoryBytes
        self.gpuCores = gpuCores
        self.levels = levels
    }

    /// e.g. "Apple M5 Ultra · 36 cores · 80-core GPU · 512 GB"
    public var summary: String {
        var parts = [chip, "\(logicalCPUs) cores"]
        if let gpuCores { parts.append("\(gpuCores)-core GPU") }
        parts.append(Format.memory(Double(memoryBytes)))
        return parts.joined(separator: " · ")
    }

    static func detect(cpuCount: Int, gpuCores: Int?) -> MachineInfo {
        MachineInfo(
            chip: Sysctl.string("machdep.cpu.brand_string") ?? "Mac",
            model: Sysctl.string("hw.model") ?? "",
            logicalCPUs: cpuCount,
            memoryBytes: Sysctl.uint64("hw.memsize") ?? 0,
            gpuCores: gpuCores,
            levels: Topology.detect(cpuCount: cpuCount)
        )
    }
}

enum Topology {
    struct LevelInfo { var name: String; var count: Int; var perL2: Int }
    struct CPUNode { var logicalID: Int; var type: String; var cluster: Int }

    static func detect(cpuCount: Int) -> [PerfLevel] {
        let levelCount = Sysctl.int("hw.nperflevels") ?? 1
        let infos: [LevelInfo] = (0..<max(levelCount, 1)).map { i in
            LevelInfo(
                name: Sysctl.string("hw.perflevel\(i).name") ?? (i == 0 ? "Performance" : "Efficiency"),
                count: Sysctl.int("hw.perflevel\(i).logicalcpu") ?? 0,
                perL2: Sysctl.int("hw.perflevel\(i).cpusperl2") ?? 0
            )
        }
        return build(infos: infos, nodes: readDeviceTree(), cpuCount: cpuCount)
    }

    /// Pure mapping step, split out so it can be tested without hardware.
    ///
    /// CPU numbering is not "lowest tier first" on multi-die chips: an Ultra
    /// interleaves its tiers die by die. The device tree's per-CPU
    /// `cluster-type` is the reliable source; counts are the fallback.
    static func build(infos: [LevelInfo], nodes: [CPUNode], cpuCount: Int) -> [PerfLevel] {
        let all = Array(0..<cpuCount)
        guard infos.count > 1, infos.reduce(0, { $0 + $1.count }) == cpuCount else {
            return [PerfLevel(index: 0, name: "Cores", cpus: all, clusters: [all])]
        }

        if nodes.count == cpuCount, Set(nodes.map(\.logicalID)) == Set(all) {
            // Cluster-type letters, fastest first. Apple uses P (performance),
            // M (the mid tier on M5-class chips) and E (efficiency).
            let rank: [String: Int] = ["P": 0, "M": 1, "E": 2]
            let types = Set(nodes.map(\.type)).sorted { (rank[$0] ?? 9, $0) < (rank[$1] ?? 9, $1) }
            if types.count == infos.count {
                let levels = types.enumerated().map { index, type -> PerfLevel in
                    let members = nodes.filter { $0.type == type }.sorted { $0.logicalID < $1.logicalID }
                    let byCluster = Dictionary(grouping: members, by: \.cluster)
                    let clusters = byCluster.values
                        .map { $0.map(\.logicalID).sorted() }
                        .sorted { $0[0] < $1[0] }
                    return PerfLevel(index: index, name: infos[index].name, cpus: members.map(\.logicalID), clusters: clusters)
                }
                if zip(levels, infos).allSatisfy({ $0.cpus.count == $1.count }) {
                    return levels
                }
            }
        }

        // Fallback for single-die chips: the lowest tier is numbered first.
        var next = 0
        var levels: [PerfLevel] = []
        for index in infos.indices.reversed() {
            let cpus = Array(next..<(next + infos[index].count))
            next += infos[index].count
            let chunk = infos[index].perL2 > 0 ? infos[index].perL2 : cpus.count
            let clusters = stride(from: 0, to: cpus.count, by: max(chunk, 1)).map {
                Array(cpus[$0..<min($0 + chunk, cpus.count)])
            }
            levels.append(PerfLevel(index: index, name: infos[index].name, cpus: cpus, clusters: clusters))
        }
        return levels.sorted { $0.index < $1.index }
    }

    static func readDeviceTree() -> [CPUNode] {
        let root = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard root != 0 else { return [] }
        defer { IOObjectRelease(root) }

        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(root, "IODeviceTree", &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var nodes: [CPUNode] = []
        while case let child = IOIteratorNext(iterator), child != 0 {
            defer { IOObjectRelease(child) }
            guard
                let id = integerProperty(child, "logical-cpu-id"),
                let type = stringProperty(child, "cluster-type")
            else { continue }
            let cluster = integerProperty(child, "logical-cluster-id") ?? 0
            nodes.append(CPUNode(logicalID: id, type: type, cluster: cluster))
        }
        return nodes
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func integerProperty(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        switch property(entry, key) {
        case let number as NSNumber:
            return number.intValue
        case let data as Data where data.count >= 4:
            return Int(data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        default:
            return nil
        }
    }

    private static func stringProperty(_ entry: io_registry_entry_t, _ key: String) -> String? {
        switch property(entry, key) {
        case let data as Data:
            let text = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
            return text.isEmpty ? nil : text
        case let string as String:
            return string
        default:
            return nil
        }
    }
}
