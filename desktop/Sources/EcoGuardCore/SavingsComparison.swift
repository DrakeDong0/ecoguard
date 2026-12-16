import Foundation

/// An observed change around one successful action, never a causal energy estimate.
public struct SavingsComparison: Codable {
    public let id: UUID
    public let timestampMilliseconds: Int64
    public let identity: ProcessIdentity
    public let bundleIdentifier: String
    public let action: DesktopEvent.Action
    public let pauseMinutes: Int?
    public let before: ProcessSample?
    public private(set) var after: ProcessSample?
    public private(set) var unavailableReason: String?
    public var isPending: Bool { after == nil && unavailableReason == nil }
    public var cpuReduction: Double? {
        guard let before = before?.cpuPercentOfOneCore, let after = after?.cpuPercentOfOneCore else { return nil }
        return before - after
    }
    public var memoryReductionMiB: Double? {
        guard let before, let after else { return nil }
        return (Double(before.residentBytes) - Double(after.residentBytes)) / 1_048_576
    }
    public var appName: String {
        let executable = URL(fileURLWithPath: identity.executablePath)
        var parent = executable.deletingLastPathComponent()
        while parent.path != "/" {
            if parent.pathExtension == "app" { return parent.deletingPathExtension().lastPathComponent }
            parent.deleteLastPathComponent()
        }
        return bundleIdentifier
    }
    public var actionTitle: String {
        guard action == .suspend else { return "Lower priority" }
        let minutes = pauseMinutes ?? 1 // Legacy pauses lasted sixty seconds.
        return "Pause for \(minutes) \(minutes == 1 ? "minute" : "minutes")"
    }

    init(event: DesktopEvent, before: ProcessSample?, unavailableReason: String? = nil) {
        id = UUID(); timestampMilliseconds = event.timestampMilliseconds; identity = event.identity
        bundleIdentifier = event.bundleIdentifier; action = event.action; pauseMinutes = event.pauseMinutes; self.before = before
        self.unavailableReason = unavailableReason
    }

    mutating func invalidate(_ reason: String) {
        guard isPending else { return }
        unavailableReason = reason
    }

    func isValid(userID: UInt32) -> Bool {
        guard timestampMilliseconds > 0, ApplicationPolicy.validIdentity(identity, userID: userID),
              DesktopPreferences.validID(bundleIdentifier), [.suspend, .lowerPriority].contains(action),
              pauseMinutes == nil || (action == .suspend && (1...30).contains(pauseMinutes!)),
              unavailableReason == nil || unavailableReason!.utf8.count <= 256,
              after == nil || (before != nil && unavailableReason == nil) else { return false }
        let samples: [ProcessSample] = [before, after].compactMap { $0 }
        return samples.allSatisfy { sample in
            guard sample.identity == identity, sample.bundleIdentifier == bundleIdentifier,
                  sample.timestampMilliseconds > 0 else { return false }
            if let cpu = sample.cpuPercentOfOneCore { return cpu.isFinite && cpu >= 0 }
            return true
        }
    }

    // Use an entire interval after the action. A normal monitoring rate may
    // straddle the action and would understate the change for a paused process.
    mutating func complete(after sample: ProcessSample, checkpoint: ProcessSample) {
        guard isPending else { return }
        guard sample.identity == identity, sample.bundleIdentifier == bundleIdentifier,
              checkpoint.identity == identity, checkpoint.bundleIdentifier == bundleIdentifier,
              Self.validInterval(from: checkpoint, to: sample),
              let cpu = ProcessSample.cpuPercent(identity: identity, monotonic: sample.monotonicNanoseconds,
                  user: sample.userCPUNanoseconds, system: sample.systemCPUNanoseconds, previous: checkpoint) else {
            invalidate("Process changed, counters reset or the observation interval was interrupted.")
            return
        }
        after = ProcessSample(timestampMilliseconds: sample.timestampMilliseconds,
            monotonicNanoseconds: sample.monotonicNanoseconds, identity: identity, bundleIdentifier: bundleIdentifier,
            userCPUNanoseconds: sample.userCPUNanoseconds, systemCPUNanoseconds: sample.systemCPUNanoseconds,
            residentBytes: sample.residentBytes, cpuPercentOfOneCore: cpu)
    }

    static func validInterval(from start: ProcessSample, to end: ProcessSample) -> Bool {
        guard end.monotonicNanoseconds > start.monotonicNanoseconds,
              end.timestampMilliseconds > start.timestampMilliseconds else { return false }
        let seconds = Double(end.monotonicNanoseconds - start.monotonicNanoseconds) / 1e9
        let wallSeconds = (Double(end.timestampMilliseconds) - Double(start.timestampMilliseconds)) / 1000
        return (5...30).contains(seconds) && abs(seconds - wallSeconds) < 2
    }

    static func beforeReading(current: ProcessSample, previous: ProcessSample?, recent: ProcessSample?) -> ProcessSample {
        if let previous, previous.identity == current.identity, previous.bundleIdentifier == current.bundleIdentifier,
           validInterval(from: previous, to: current) { return current }
        // A menu refresh may have just taken another snapshot. Keep the actual
        // completed before sample, including its timestamp and RSS, in that case.
        if let recent, recent.identity == current.identity, recent.bundleIdentifier == current.bundleIdentifier,
           current.monotonicNanoseconds >= recent.monotonicNanoseconds,
           current.monotonicNanoseconds - recent.monotonicNanoseconds <= ApplicationPolicy.freshnessNanoseconds {
            let elapsed = Double(current.monotonicNanoseconds - recent.monotonicNanoseconds) / 1e9
            let wall = (Double(current.timestampMilliseconds) - Double(recent.timestampMilliseconds)) / 1000
            if abs(elapsed - wall) < 2 { return recent }
        }
        return ProcessSample(timestampMilliseconds: current.timestampMilliseconds,
            monotonicNanoseconds: current.monotonicNanoseconds, identity: current.identity,
            bundleIdentifier: current.bundleIdentifier, userCPUNanoseconds: current.userCPUNanoseconds,
            systemCPUNanoseconds: current.systemCPUNanoseconds, residentBytes: current.residentBytes,
            cpuPercentOfOneCore: nil)
    }
}

public struct SavingsSummary {
    public let comparisons: [SavingsComparison]
    public init(comparisons: [SavingsComparison]) { self.comparisons = comparisons }
    public var completedCount: Int { comparisons.filter { $0.after != nil }.count }
    public var pendingCount: Int { comparisons.filter(\.isPending).count }
    public var cpuPairCount: Int { comparisons.compactMap(\.cpuReduction).count }
    public var memoryPairCount: Int { comparisons.compactMap(\.memoryReductionMiB).count }
    // Means avoid summing rates or counting the same app's memory repeatedly.
    public var meanCPUReduction: Double? { mean(comparisons.compactMap(\.cpuReduction)) }
    public var meanMemoryReductionMiB: Double? { mean(comparisons.compactMap(\.memoryReductionMiB)) }
    private func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0) { $0 + $1 / Double(values.count) }
    }
}
