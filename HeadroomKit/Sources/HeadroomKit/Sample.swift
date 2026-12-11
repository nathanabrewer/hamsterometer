import Foundation

public enum PressureLevel: Int, Codable, Sendable, Comparable {
    case normal = 1
    case warning = 2
    case critical = 4

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Warning"
        case .critical: "Critical"
        }
    }
}

public enum ThermalLevel: Int, Codable, Sendable, Comparable {
    case nominal, fair, serious, critical

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }

    public var label: String {
        switch self {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        }
    }
}

public struct MemorySnapshot: Codable, Sendable, Equatable {
    public var total: UInt64 = 0
    /// Anonymous memory owned by processes, minus purgeable (Activity Monitor's "App Memory").
    public var app: UInt64 = 0
    public var wired: UInt64 = 0
    public var compressed: UInt64 = 0
    /// File-backed and purgeable pages the system can drop at will.
    public var cached: UInt64 = 0
    public var swapUsed: UInt64 = 0
    public var swapTotal: UInt64 = 0
    public var pressureLevel: PressureLevel = .normal
    /// 0...1, the kernel's view of how short on memory the system is.
    public var pressure: Float = 0
    public var pageoutRate: Double = 0
    public var swapinRate: Double = 0
    public var swapoutRate: Double = 0

    public init() {}

    public var used: UInt64 { app + wired + compressed }
    public var free: UInt64 { total > used + cached ? total - used - cached : 0 }
    public var usedFraction: Float { total > 0 ? Float(Double(used) / Double(total)) : 0 }
}

public struct LoadAverage: Codable, Sendable, Equatable {
    public var one: Double
    public var five: Double
    public var fifteen: Double

    public init(one: Double = 0, five: Double = 0, fifteen: Double = 0) {
        self.one = one
        self.five = five
        self.fifteen = fifteen
    }
}

/// Everything measured in one tick. Rates are per second over `elapsed`.
public struct Sample: Sendable {
    public var time: Date
    public var elapsed: Double
    /// Busy fraction (0...1) per logical CPU, indexed by CPU number.
    public var cores: [Float]
    public var user: Float
    public var system: Float
    public var gpu: Float?
    public var gpuMemory: UInt64?
    public var memory: MemorySnapshot
    public var diskRead: Double
    public var diskWrite: Double
    public var netIn: Double
    public var netOut: Double
    public var load: LoadAverage
    public var thermal: ThermalLevel

    public init(
        time: Date, elapsed: Double, cores: [Float], user: Float, system: Float,
        gpu: Float? = nil, gpuMemory: UInt64? = nil, memory: MemorySnapshot = MemorySnapshot(),
        diskRead: Double = 0, diskWrite: Double = 0, netIn: Double = 0, netOut: Double = 0,
        load: LoadAverage = LoadAverage(), thermal: ThermalLevel = .nominal
    ) {
        self.time = time
        self.elapsed = elapsed
        self.cores = cores
        self.user = user
        self.system = system
        self.gpu = gpu
        self.gpuMemory = gpuMemory
        self.memory = memory
        self.diskRead = diskRead
        self.diskWrite = diskWrite
        self.netIn = netIn
        self.netOut = netOut
        self.load = load
        self.thermal = thermal
    }

    public var cpu: Float { min(1, user + system) }
    /// Sum of per-core utilization: "how many cores' worth of work is running".
    public var coresBusy: Float { cores.reduce(0, +) }
}
