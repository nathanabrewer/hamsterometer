import AppKit
import HamsterometerKit
import Observation
import WidgetKit

/// The app's single source of truth: runs the sampling loop, keeps history,
/// and publishes the latest readings to the UI, the menu bar and the widget.
@MainActor @Observable
final class Monitor {
    struct ActiveSession {
        var start: Date
        var accumulator: Accumulator
    }

    let machine: MachineInfo
    let processListingAvailable: Bool
    let prefs: Preferences

    private(set) var latest: Sample?
    private(set) var verdict: Verdict = .starting
    /// Bumped on every sample; views read it to redraw history.
    private(set) var revision = 0
    private(set) var processes: [ProcessUsage] = []
    private(set) var sessions: [SessionRecord] = []
    private(set) var activeSession: ActiveSession?

    @ObservationIgnored let history: History
    @ObservationIgnored private let engine: SamplingEngine
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var processLoop: Task<Void, Never>?
    @ObservationIgnored private var processViewers = 0
    @ObservationIgnored private var lastPersist = Date()
    @ObservationIgnored private var lastWidgetWrite = Date.distantPast
    @ObservationIgnored private var lastWidgetReload = Date.distantPast
    @ObservationIgnored var onSample: (() -> Void)?

    init(prefs: Preferences) {
        self.prefs = prefs
        engine = SamplingEngine()
        machine = engine.machine
        processListingAvailable = engine.processListingAvailable

        if let data = try? Data(contentsOf: Storage.historyURL),
           let restored = History.decode(data, coreCount: engine.machine.logicalCPUs) {
            history = restored
        } else {
            history = History(coreCount: engine.machine.logicalCPUs)
        }
        if let data = try? Data(contentsOf: Storage.sessionsURL),
           let saved = try? JSONDecoder().decode([SessionRecord].self, from: data) {
            sessions = saved
        }
    }

    // MARK: Sampling

    func start() {
        guard loop == nil else { return }
        loop = Task { [engine] in
            _ = await engine.sample()
            while !Task.isCancelled {
                let interval = self.prefs.sampleInterval
                try? await Task.sleep(for: .seconds(interval), tolerance: .seconds(interval * 0.1))
                if let sample = await engine.sample() {
                    self.ingest(sample)
                }
            }
        }
    }

    private func ingest(_ sample: Sample) {
        latest = sample
        // A tick that spans a sleep or a stall is not a real measurement of
        // that period; record nothing and let the chart show a gap.
        if sample.elapsed <= max(5, prefs.sampleInterval * 4) {
            let point = SeriesPoint(sample: sample)
            history.append(point)
            activeSession?.accumulator.add(point)
        }
        verdict = Verdict.evaluate(recent: history.recent(5), latest: sample, machine: machine)
        revision &+= 1
        onSample?()

        let now = Date()
        if now.timeIntervalSince(lastPersist) >= 300 { persist() }
        if now.timeIntervalSince(lastWidgetWrite) >= 60 {
            writeWidgetSnapshot()
            lastWidgetWrite = now
            // WidgetKit budgets reloads; every few minutes is plenty for an
            // hour-long chart and stays well inside the budget.
            if now.timeIntervalSince(lastWidgetReload) >= 300 {
                WidgetCenter.shared.reloadAllTimelines()
                lastWidgetReload = now
            }
        }
    }

    /// Points for a chart. Reading `revision` subscribes the caller to updates.
    func points(_ range: TimeRange) -> [SeriesPoint] {
        _ = revision
        return history.points(for: range, now: Date())
    }

    func step(for range: TimeRange) -> Double {
        range.step(sampleInterval: prefs.sampleInterval)
    }

    /// Live CPU values for the menu bar graph, oldest first.
    func recentCPU(count: Int) -> [Float] {
        history.live.suffix(count).map(\.cpu)
    }

    // MARK: Processes

    /// Views showing the process list call this on appear/disappear so the
    /// (comparatively expensive) process scan only runs while it is visible.
    func processListVisible(_ visible: Bool) {
        guard processListingAvailable else { return }
        processViewers += visible ? 1 : -1
        if processViewers > 0, processLoop == nil {
            processLoop = Task { [engine] in
                await engine.resetProcesses()
                _ = await engine.topProcesses(limit: 0)
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(200))
                    if Task.isCancelled { break }
                    self.processes = await engine.topProcesses(limit: 10)
                }
            }
        } else if processViewers <= 0 {
            processViewers = 0
            processLoop?.cancel()
            processLoop = nil
        }
    }

    // MARK: Sessions

    func startSession() {
        let now = Date()
        activeSession = ActiveSession(start: now, accumulator: Accumulator(start: now, coreCount: machine.logicalCPUs))
    }

    func stopSession() {
        guard let session = activeSession else { return }
        activeSession = nil
        guard let aggregate = session.accumulator.result() else { return }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let record = SessionRecord(name: formatter.string(from: session.start), start: session.start, end: Date(), aggregate: aggregate)
        sessions.insert(record, at: 0)
        if sessions.count > 50 { sessions.removeLast(sessions.count - 50) }
        saveSessions()
    }

    func deleteSession(_ id: UUID) {
        sessions.removeAll { $0.id == id }
        saveSessions()
    }

    func renameSession(_ id: UUID, to name: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].name = name
        saveSessions()
    }

    private func saveSessions() {
        if let data = try? JSONEncoder().encode(sessions) { Storage.write(data, to: Storage.sessionsURL) }
    }

    // MARK: Persistence

    func persist() {
        Storage.write(history.encoded(), to: Storage.historyURL)
        lastPersist = Date()
    }

    func clearHistory() {
        history.clear()
        persist()
        revision &+= 1
    }

    func writeWidgetSnapshot() {
        guard let latest else { return }
        let hour = history.points(for: .hour, now: Date())
        let snapshot = WidgetSnapshot(
            updated: Date(),
            chip: machine.chip,
            coreCount: machine.logicalCPUs,
            gpuCores: machine.gpuCores,
            memoryTotal: machine.memoryBytes,
            cpu: latest.cpu,
            coresBusy: latest.coresBusy,
            levels: machine.levels.map {
                WidgetSnapshot.Level(name: $0.name, cores: $0.cpus.count, usage: $0.average(of: latest.cores))
            },
            gpu: latest.gpu,
            memUsed: latest.memory.used,
            memPressure: latest.memory.pressure,
            pressureLevel: latest.memory.pressureLevel,
            swapUsed: latest.memory.swapUsed,
            load1: latest.load.one,
            thermal: latest.thermal,
            verdictTitle: verdict.title,
            verdictDetail: verdict.detail,
            verdictSymbol: verdict.symbol,
            series: hour.map {
                WidgetSnapshot.Point(time: $0.time, cpu: $0.cpu, gpu: $0.gpu, memUsed: $0.memUsed, memPressure: $0.memPressure)
            }
        )
        snapshot.save()
    }
}
