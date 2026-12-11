import Darwin
import EcoGuardCore
import Foundation

public struct WorkloadObservation: Encodable {
    public let elapsedSeconds: Double
    public let process: ProcessSample?
    public let processUnavailableReason: String?
    public let system: SystemSample

    enum CodingKeys: String, CodingKey { case elapsedSeconds, process, processUnavailableReason, system }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(elapsedSeconds, forKey: .elapsedSeconds)
        try c.encode(process, forKey: .process)
        try c.encode(processUnavailableReason, forKey: .processUnavailableReason)
        try c.encode(system, forKey: .system)
    }
}

// All methods run on the main queue. The sole busy worker shares no mutable state.
public final class WorkloadSession {
    public let configuration: WorkloadConfiguration
    private let memory: UnsafeMutableRawPointer
    private let byteCount: Int
    private let started: UInt64
    private let startedAt = Date()
    private var previous: ProcessSample?
    private var observations: [WorkloadObservation] = []
    private var cpuTimer: DispatchSourceTimer?
    private var finished = false

    public init(configuration: WorkloadConfiguration) throws {
        self.configuration = configuration
        // Reserve a new output before allocating or starting work. Never overwrite
        // a prior run, even if it is a symlink or an empty file.
        let fd = open(configuration.output.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw ConfigurationError.invalid("Cannot create new report: \(configuration.output.path)") }
        close(fd)
        byteCount = configuration.memoryMiB * 1024 * 1024
        guard let allocation = malloc(byteCount) else {
            throw ConfigurationError.invalid("Cannot allocate workload memory")
        }
        memory = allocation
        memset(memory, 0x5a, byteCount) // Touch every page, rather than reserving virtual address space.
        started = DispatchTime.now().uptimeNanoseconds
        try record(reason: "running")
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "EcoGuardWorkload.cpu", qos: .utility))
        let burst = UInt64(configuration.cpuMilliseconds) * 1_000_000
        timer.schedule(deadline: .now(), repeating: .milliseconds(configuration.intervalMilliseconds),
                       leeway: .milliseconds(1))
        timer.setEventHandler {
            let begin = DispatchTime.now().uptimeNanoseconds
            while DispatchTime.now().uptimeNanoseconds - begin < burst { /* bounded CPU burst */ }
        }
        cpuTimer = timer
        timer.resume()
    }

    deinit { cpuTimer?.cancel(); free(memory) }

    public var elapsedSeconds: Double { Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000 }

    public func checkpoint() throws { if !finished { try record(reason: "running") } }

    public func finish(reason: String) throws {
        guard !finished else { return }
        finished = true
        cpuTimer?.cancel()
        try record(reason: reason)
    }

    private func record(reason: String) throws {
        var sample: ProcessSample?, unavailable: String?
        do {
            sample = try ProcessSampler().sample(pid: getpid(), expectedIdentity: previous?.identity, previous: previous)
            previous = sample
        } catch { unavailable = String(describing: error); previous = nil }
        observations.append(WorkloadObservation(elapsedSeconds: elapsedSeconds, process: sample,
            processUnavailableReason: unavailable, system: SystemSampler().sample()))
        struct Report: Encodable {
            let schemaVersion = 1
            let workload = "ecoguard-native-v1"
            let kind = "workload-observations"
            let startedAt: Date
            let platform: String
            let configuration: WorkloadConfiguration
            let completionReason: String
            let observations: [WorkloadObservation]
            let limitations = [
                "Raw fixture observations, not a baseline/treatment comparison or evidence of savings.",
                "CPU/RSS include this main process and its sampling/JSON overhead; helpers are excluded.",
                "Touched allocation is not a guaranteed resident size; suspension does not free RSS.",
                "Network and battery are system observations. No workload network requests are made.",
                "CPU duty cycle is nominal; scheduling, power management and timer coalescing affect it.",
                "Monotonic elapsed time can pause during sleep; suspended execution cannot write samples.",
                "A running completionReason is a partial checkpoint, including after a crash or force quit."
            ]
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let report = Report(startedAt: startedAt, platform: ProcessInfo.processInfo.operatingSystemVersionString + "/" + architecture,
            configuration: configuration, completionReason: reason, observations: observations)
        try writeCheckpoint(encoder.encode(report))
        // Keep the touched storage live through every observation.
        _ = memory.load(fromByteOffset: byteCount - 1, as: UInt8.self)
    }

    private var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    private func writeCheckpoint(_ data: Data) throws {
        let temporary = configuration.output.deletingLastPathComponent().appendingPathComponent(".workload-\(UUID().uuidString).tmp")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw ConfigurationError.invalid("Cannot create report checkpoint") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close(); try? FileManager.default.removeItem(at: temporary) }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        guard rename(temporary.path, configuration.output.path) == 0 else {
            throw ConfigurationError.invalid("Cannot commit report checkpoint")
        }
    }
}
