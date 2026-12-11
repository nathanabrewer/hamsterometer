import Foundation
import HamsterometerKit
import Observation

@MainActor @Observable
final class Preferences {
    enum CPUStyle: String, CaseIterable, Identifiable {
        case cores, graph, percent, hidden
        var id: String { rawValue }
        var label: String {
            switch self {
            case .cores: "Per-core bars"
            case .graph: "History graph"
            case .percent: "Percentage"
            case .hidden: "Hidden"
            }
        }
    }

    enum MemoryMetric: String, CaseIterable, Identifiable {
        case used, pressure
        var id: String { rawValue }
        var label: String {
            switch self {
            case .used: "Memory used"
            case .pressure: "Memory pressure"
            }
        }
    }

    static let intervals: [Double] = [0.5, 1, 2, 5]

    @ObservationIgnored private let defaults: UserDefaults

    var sampleInterval: Double { didSet { defaults.set(sampleInterval, forKey: "sampleInterval") } }
    var cpuStyle: CPUStyle { didSet { defaults.set(cpuStyle.rawValue, forKey: "cpuStyle") } }
    var cpuLabel: Bool { didSet { defaults.set(cpuLabel, forKey: "cpuLabel") } }
    var showGPU: Bool { didSet { defaults.set(showGPU, forKey: "showGPU") } }
    var showMemory: Bool { didSet { defaults.set(showMemory, forKey: "showMemory") } }
    var showNetwork: Bool { didSet { defaults.set(showNetwork, forKey: "showNetwork") } }
    var memoryMetric: MemoryMetric { didSet { defaults.set(memoryMetric.rawValue, forKey: "memoryMetric") } }
    var popoverRange: TimeRange { didSet { defaults.set(popoverRange.rawValue, forKey: "popoverRange") } }
    var dashboardRange: TimeRange { didSet { defaults.set(dashboardRange.rawValue, forKey: "dashboardRange") } }

    init(defaults: UserDefaults = UserDefaults(suiteName: Storage.appGroup) ?? .standard) {
        self.defaults = defaults
        let interval = defaults.double(forKey: "sampleInterval")
        sampleInterval = Self.intervals.contains(interval) ? interval : 1
        cpuStyle = CPUStyle(rawValue: defaults.string(forKey: "cpuStyle") ?? "") ?? .cores
        cpuLabel = defaults.object(forKey: "cpuLabel") as? Bool ?? true
        showGPU = defaults.object(forKey: "showGPU") as? Bool ?? true
        showMemory = defaults.object(forKey: "showMemory") as? Bool ?? true
        showNetwork = defaults.object(forKey: "showNetwork") as? Bool ?? false
        memoryMetric = MemoryMetric(rawValue: defaults.string(forKey: "memoryMetric") ?? "") ?? .used
        popoverRange = TimeRange(rawValue: defaults.string(forKey: "popoverRange") ?? "") ?? .twoMinutes
        dashboardRange = TimeRange(rawValue: defaults.string(forKey: "dashboardRange") ?? "") ?? .fifteenMinutes
    }
}
