import CResource
import Darwin
import XCTest
@testable import EcoGuardCore

final class SavingsTests: XCTestCase {
    func sample(seconds: UInt64 = 100, wallOffset: Int64 = 0, cpuSeconds: UInt64 = 10,
                percent: Double? = 20, memoryMiB: UInt64 = 256, start: UInt64 = 1) throws -> ProcessSample {
        var raw = EGProcessIdentity(); raw.pid = 123; raw.uid = getuid(); raw.start_seconds = start
        let path = "/Applications/Workload.app/Contents/MacOS/Workload"
        withUnsafeMutableBytes(of: &raw.executable_path) { destination in
            for (index, byte) in path.utf8CString.enumerated() { destination[index] = UInt8(bitPattern: byte) }
        }
        return ProcessSample(timestampMilliseconds: Int64(seconds) * 1000 + wallOffset,
            monotonicNanoseconds: seconds * 1_000_000_000, identity: try ProcessIdentity(raw),
            bundleIdentifier: "org.example.Workload", userCPUNanoseconds: cpuSeconds * 1_000_000_000,
            systemCPUNanoseconds: 0, residentBytes: memoryMiB * 1_048_576, cpuPercentOfOneCore: percent)
    }

    func comparison(before: ProcessSample? = nil) throws -> SavingsComparison {
        let baseline = try before ?? sample()
        return SavingsComparison(event: DesktopEvent(timestampMilliseconds: baseline.timestampMilliseconds,
            identity: baseline.identity, bundleIdentifier: "org.example.Workload", action: .suspend,
            status: .succeeded, reason: "userConfirmed"), before: baseline)
    }

    func testAfterUsesOnlyPostActionCountersAndPauseRetainsMemory() throws {
        var record = try comparison()
        // Supplied monitoring CPU (90%) straddles an action. Checkpoint counters
        // show no actual CPU time in the post-action interval.
        record.complete(after: try sample(seconds: 115, cpuSeconds: 10, percent: 90), checkpoint: try sample())
        XCTAssertEqual(record.after?.cpuPercentOfOneCore, 0)
        XCTAssertEqual(record.cpuReduction, 20)
        XCTAssertEqual(record.memoryReductionMiB, 0)
        XCTAssertFalse(record.isPending); XCTAssertNil(record.unavailableReason)
        XCTAssertEqual(record.appName, "Workload")
    }

    func testPauseDurationPersistsAndLegacyComparisonsKeepOneMinuteLabel() throws {
        let baseline = try sample()
        for minutes in [1, 15, 30] {
            let event = DesktopEvent(timestampMilliseconds: baseline.timestampMilliseconds,
                identity: baseline.identity, bundleIdentifier: "org.example.Workload", action: .suspend,
                status: .succeeded, reason: "userConfirmed", pauseMinutes: minutes)
            let record = SavingsComparison(event: event, before: baseline)
            let decoded = try JSONDecoder().decode(SavingsComparison.self, from: JSONEncoder().encode(record))
            XCTAssertEqual(decoded.pauseMinutes, minutes)
            XCTAssertEqual(decoded.actionTitle, "Pause for \(minutes) \(minutes == 1 ? "minute" : "minutes")")
            XCTAssertTrue(decoded.isValid(userID: getuid()))
        }
        let legacy = try JSONDecoder().decode(SavingsComparison.self, from: JSONEncoder().encode(comparison()))
        XCTAssertNil(legacy.pauseMinutes)
        XCTAssertEqual(legacy.actionTitle, "Pause for 1 minute")
        for minutes in [0, 31] {
            let event = DesktopEvent(timestampMilliseconds: baseline.timestampMilliseconds,
                identity: baseline.identity, bundleIdentifier: "org.example.Workload", action: .suspend,
                status: .succeeded, reason: "userConfirmed", pauseMinutes: minutes)
            var state = DesktopState(); state.append(events: [event])
            XCTAssertFalse(state.isValid(userID: getuid()))
            XCTAssertFalse(SavingsComparison(event: event, before: baseline).isValid(userID: getuid()))
        }
    }

    func testIncreasesRemainNegativeAndSummaryUsesMeansWithSeparateDenominators() throws {
        var decrease = try comparison()
        decrease.complete(after: try sample(seconds: 115, cpuSeconds: 10, memoryMiB: 246), checkpoint: try sample())
        var increase = try comparison()
        increase.complete(after: try sample(seconds: 115, cpuSeconds: 16, memoryMiB: 286), checkpoint: try sample())
        var missingCPU = try comparison(before: sample(percent: nil))
        missingCPU.complete(after: try sample(seconds: 115, cpuSeconds: 10), checkpoint: try sample())
        let pending = try comparison()
        var unavailable = try comparison(); unavailable.invalidate("Interrupted")
        let summary = SavingsSummary(comparisons: [decrease, increase, missingCPU, pending, unavailable])
        XCTAssertEqual(increase.cpuReduction, -20)
        XCTAssertEqual(increase.memoryReductionMiB, -30)
        XCTAssertEqual(summary.meanCPUReduction, 0)
        XCTAssertEqual(try XCTUnwrap(summary.meanMemoryReductionMiB), -20.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(summary.cpuPairCount, 2); XCTAssertEqual(summary.memoryPairCount, 3)
        XCTAssertEqual(summary.completedCount, 3); XCTAssertEqual(summary.pendingCount, 1)
        XCTAssertNil(pending.cpuReduction); XCTAssertNil(unavailable.memoryReductionMiB)
        XCTAssertNil(SavingsSummary(comparisons: []).meanCPUReduction)
    }

    func testInterruptedIdentityCountersAndClocksCannotBecomeSavings() throws {
        let checkpoint = try sample()
        let invalid = try [sample(seconds: 100), sample(seconds: 104), sample(seconds: 131),
                           sample(seconds: 115, wallOffset: 60000), sample(seconds: 115, cpuSeconds: 9),
                           sample(seconds: 115, start: 2)]
        for after in invalid {
            var record = try comparison()
            record.complete(after: after, checkpoint: checkpoint)
            XCTAssertFalse(record.isPending); XCTAssertNotNil(record.unavailableReason)
            XCTAssertNil(record.cpuReduction); XCTAssertNil(record.memoryReductionMiB)
        }
        var resumed = try comparison(); resumed.invalidate("App resumed")
        resumed.complete(after: try sample(seconds: 115), checkpoint: checkpoint)
        XCTAssertNil(resumed.after)
    }

    func testBeforeReadingSurvivesMenuRefreshWithoutMixingSampleTimestampsOrInventingCPU() throws {
        let earlier = try sample(seconds: 85)
        let completed = try sample(seconds: 100, percent: 20, memoryMiB: 200)
        let fresh = try sample(seconds: 101, percent: 0, memoryMiB: 256)
        let baseline = SavingsComparison.beforeReading(current: fresh, previous: completed, recent: completed)
        XCTAssertEqual(baseline.cpuPercentOfOneCore, 20)
        XCTAssertEqual(baseline.timestampMilliseconds, completed.timestampMilliseconds)
        XCTAssertEqual(baseline.residentBytes, completed.residentBytes)
        XCTAssertEqual(SavingsComparison.beforeReading(current: completed, previous: earlier, recent: nil).cpuPercentOfOneCore, 20)
        for recent in try [sample(seconds: 90), sample(seconds: 102), sample(start: 2)] {
            XCTAssertNil(SavingsComparison.beforeReading(current: fresh, previous: nil, recent: recent).cpuPercentOfOneCore)
        }
        let first = SavingsComparison.beforeReading(current: fresh, previous: nil, recent: nil)
        XCTAssertNil(first.cpuPercentOfOneCore); XCTAssertEqual(first.residentBytes, fresh.residentBytes)
    }

    func testComparisonsPersistExportResetAndLoadOlderStates() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DesktopStore(directory: directory)
        var state = DesktopState()
        var record = try comparison()
        record.complete(after: try sample(seconds: 115), checkpoint: try sample())
        state.append(comparison: record)
        try store.save(state)
        XCTAssertNil(store.load().warning)
        XCTAssertEqual(store.load().state.comparisons.first?.cpuReduction, 20)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: state.exportJSON()) as? [String: Any])
        let exported = try XCTUnwrap(json["state"] as? [String: Any])
        XCTAssertEqual((exported["comparisons"] as? [Any])?.count, 1)
        XCTAssertTrue(state.reset(.history).comparisons.isEmpty)
        XCTAssertTrue(state.reset(.all).comparisons.isEmpty)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        legacy.removeValue(forKey: "comparisons")
        try JSONSerialization.data(withJSONObject: legacy).write(to: store.fileURL)
        XCTAssertNil(store.load().warning); XCTAssertTrue(store.load().state.comparisons.isEmpty)
    }

    func testComparisonRetentionAndRestartMarkPendingUnavailable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DesktopStore(directory: directory)
        var state = DesktopState()
        for _ in 0..<205 { state.append(comparison: try comparison()) }
        XCTAssertEqual(state.comparisons.count, 200)
        try store.save(state)
        let monitor = ApplicationMonitor(store: store)
        XCTAssertTrue(monitor.state.comparisons.allSatisfy { !$0.isPending && $0.unavailableReason != nil })
        XCTAssertEqual(monitor.state.comparisons.count, 200)
        try monitor.resetLocalData(.history)
        XCTAssertTrue(store.load().state.comparisons.isEmpty)
    }

    func testRejectsInvalidStoredComparison() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DesktopStore(directory: directory)
        var state = DesktopState(); state.append(comparison: try comparison())
        for field in ["cpu", "identity", "action", "count", "duplicate"] {
            try store.save(state)
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
            var records = try XCTUnwrap(json["comparisons"] as? [[String: Any]])
            if field == "cpu" || field == "identity" {
                var before = try XCTUnwrap(records[0]["before"] as? [String: Any])
                if field == "cpu" { before["cpuPercentOfOneCore"] = -1 }
                else {
                    var identity = try XCTUnwrap(before["identity"] as? [String: Any])
                    identity["startSeconds"] = 99; before["identity"] = identity
                }
                records[0]["before"] = before
            } else if field == "action" { records[0]["action"] = "recommendation" }
            else { records = Array(repeating: records[0], count: field == "count" ? 201 : 2) }
            json["comparisons"] = records
            try JSONSerialization.data(withJSONObject: json).write(to: store.fileURL)
            XCTAssertNotNil(store.load().warning, field)
        }
    }
}
