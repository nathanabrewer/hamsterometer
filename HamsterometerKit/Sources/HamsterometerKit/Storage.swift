import Foundation

/// Where Hamsterometer keeps its files. The shared app-group container is used
/// whenever the app is entitled to it, so history, sessions and the widget
/// snapshot live in one place for both the sandboxed and unsandboxed builds.
public enum Storage {
    /// Team-prefixed so macOS authorizes it for Developer ID and Mac App
    /// Store builds alike without a provisioning profile.
    public static let appGroup = "2T95U247C9.com.nathanabrewer.hamsterometer"

    public static var directory: URL {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            return group
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hamsterometer", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support
    }

    public static var historyURL: URL { directory.appendingPathComponent("history.bin") }
    public static var sessionsURL: URL { directory.appendingPathComponent("sessions.json") }
    public static var widgetURL: URL { directory.appendingPathComponent("widget.json") }

    public static func write(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// A user-recorded window ("my build ran from here to here") with its summary.
public struct SessionRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var start: Date
    public var end: Date
    public var aggregate: SeriesPoint

    public init(id: UUID = UUID(), name: String, start: Date, end: Date, aggregate: SeriesPoint) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
        self.aggregate = aggregate
    }
}

/// What the app hands the widget: current readings plus the last hour.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public struct Level: Codable, Sendable, Equatable {
        public var name: String
        public var cores: Int
        public var usage: Float

        public init(name: String, cores: Int, usage: Float) {
            self.name = name
            self.cores = cores
            self.usage = usage
        }
    }

    public struct Point: Codable, Sendable, Equatable {
        public var time: Date
        public var cpu: Float
        public var gpu: Float?
        public var memUsed: Float
        public var memPressure: Float

        public init(time: Date, cpu: Float, gpu: Float?, memUsed: Float, memPressure: Float) {
            self.time = time
            self.cpu = cpu
            self.gpu = gpu
            self.memUsed = memUsed
            self.memPressure = memPressure
        }
    }

    public var updated: Date
    public var chip: String
    public var coreCount: Int
    public var gpuCores: Int?
    public var memoryTotal: UInt64
    public var cpu: Float
    public var coresBusy: Float
    public var levels: [Level]
    public var gpu: Float?
    public var memUsed: UInt64
    public var memPressure: Float
    public var pressureLevel: PressureLevel
    public var swapUsed: UInt64
    public var load1: Double
    public var thermal: ThermalLevel
    public var verdictTitle: String
    public var verdictDetail: String
    public var verdictSymbol: String
    /// Per-minute points for the last hour, oldest first.
    public var series: [Point]

    public init(
        updated: Date, chip: String, coreCount: Int, gpuCores: Int?, memoryTotal: UInt64,
        cpu: Float, coresBusy: Float, levels: [Level], gpu: Float?, memUsed: UInt64,
        memPressure: Float, pressureLevel: PressureLevel, swapUsed: UInt64, load1: Double,
        thermal: ThermalLevel, verdictTitle: String, verdictDetail: String, verdictSymbol: String, series: [Point]
    ) {
        self.updated = updated
        self.chip = chip
        self.coreCount = coreCount
        self.gpuCores = gpuCores
        self.memoryTotal = memoryTotal
        self.cpu = cpu
        self.coresBusy = coresBusy
        self.levels = levels
        self.gpu = gpu
        self.memUsed = memUsed
        self.memPressure = memPressure
        self.pressureLevel = pressureLevel
        self.swapUsed = swapUsed
        self.load1 = load1
        self.thermal = thermal
        self.verdictTitle = verdictTitle
        self.verdictDetail = verdictDetail
        self.verdictSymbol = verdictSymbol
        self.series = series
    }

    public static func load() -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: Storage.widgetURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    public func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(self) { Storage.write(data, to: Storage.widgetURL) }
    }

    public static let placeholder = WidgetSnapshot(
        updated: Date(), chip: "Apple silicon", coreCount: 12, gpuCores: 30, memoryTotal: 64 << 30,
        cpu: 0.42, coresBusy: 5.0,
        levels: [Level(name: "Performance", cores: 8, usage: 0.55), Level(name: "Efficiency", cores: 4, usage: 0.2)],
        gpu: 0.18, memUsed: 28 << 30, memPressure: 0.12, pressureLevel: .normal, swapUsed: 0, load1: 4.2,
        thermal: .nominal, verdictTitle: "Plenty of headroom", verdictDetail: "5.0 of 12 cores busy",
        verdictSymbol: "gauge.with.dots.needle.33percent",
        series: (0..<60).map { i in
            let t = Double(i)
            return Point(
                time: Date().addingTimeInterval(Double(i - 60) * 60),
                cpu: Float(0.35 + 0.25 * sin(t / 7) + 0.1 * sin(t / 2.3)),
                gpu: Float(0.15 + 0.1 * sin(t / 5)),
                memUsed: 0.45, memPressure: 0.12
            )
        }
    )
}
