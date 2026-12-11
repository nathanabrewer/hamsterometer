import Foundation

/// Owns every sampler and runs them off the main thread.
public actor SamplingEngine {
    public nonisolated let machine: MachineInfo
    /// False inside the App Sandbox, which blocks reading other processes.
    public nonisolated let processListingAvailable: Bool

    private let cpu: CPUSampler
    private let memory = MemorySampler()
    private let gpu: GPUSampler
    private let disk = DiskSampler()
    private let network = NetworkSampler()
    private let processes: ProcessSampler
    private var lastInstant: ContinuousClock.Instant?

    public init() {
        let cpu = CPUSampler()
        let gpu = GPUSampler()
        let processes = ProcessSampler()
        self.cpu = cpu
        self.gpu = gpu
        self.processes = processes
        processListingAvailable = processes.available
        machine = MachineInfo.detect(cpuCount: cpu.count, gpuCores: gpu.coreCount)
    }

    /// Returns nil on the first call, which only establishes counter baselines.
    public func sample() -> Sample? {
        let now = ContinuousClock.now
        let elapsed = lastInstant.map { $0.duration(to: now).seconds } ?? 0
        lastInstant = now

        let cpuReading = cpu.sample()
        let memorySnapshot = memory.sample(elapsed: elapsed)
        let gpuReading = gpu.sample()
        let diskRates = disk.sample(elapsed: elapsed)
        let netRates = network.sample(elapsed: elapsed)

        guard let cpuReading, elapsed > 0 else { return nil }
        return Sample(
            time: Date(),
            elapsed: elapsed,
            cores: cpuReading.cores,
            user: cpuReading.user,
            system: cpuReading.system,
            gpu: gpuReading?.utilization,
            gpuMemory: gpuReading?.memory,
            memory: memorySnapshot,
            diskRead: diskRates.read,
            diskWrite: diskRates.write,
            netIn: netRates.incoming,
            netOut: netRates.outgoing,
            load: SystemProbe.loadAverage(),
            thermal: ThermalLevel(ProcessInfo.processInfo.thermalState)
        )
    }

    /// Top processes by CPU since the previous call. Empty on the first call
    /// and whenever process listing is unavailable.
    public func topProcesses(limit: Int) -> [ProcessUsage] {
        processes.sample(limit: limit)
    }

    public func resetProcesses() {
        processes.reset()
    }
}
