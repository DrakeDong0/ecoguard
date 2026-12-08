import CResource
import Darwin
import XCTest
@testable import EcoGuardCore

final class DesktopPresentationTests: XCTestCase {
    private func app(pid: Int32 = 123, id: String = "org.example.Workload", now: UInt64 = 2_000_000_000_000,
                     name: String = "Workload", cpu: Double? = 2) throws -> ApplicationObservation {
        var raw = EGProcessIdentity(); raw.pid = pid; raw.uid = getuid(); raw.start_seconds = 1
        let path = "/Applications/\(name).app"
        let bytes = Array((path + "/Contents/MacOS/Workload").utf8CString)
        withUnsafeMutableBytes(of: &raw.executable_path) { destination in
            for (index, byte) in bytes.enumerated() { destination[index] = UInt8(bitPattern: byte) }
        }
        return ApplicationObservation(sample: ProcessSample(timestampMilliseconds: 1, monotonicNanoseconds: now,
            identity: try ProcessIdentity(raw), bundleIdentifier: id, userCPUNanoseconds: 0, systemCPUNanoseconds: 0,
            residentBytes: 210 * 1_048_576, cpuPercentOfOneCore: cpu), bundlePath: path, isRegular: true)
    }
    private func withStore(_ body: (DesktopStore) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(DesktopStore(directory: root))
    }
    func testApplicationRowsKeepOfflineRulesAndNeverEnableProtectedEnrollment() throws {
        let ordinary = try app(), protected = try app(pid: 124, id: "com.apple.Preview", name: "Preview")
        var preferences = DesktopPreferences()
        preferences.enrolledBundleIDs = ["org.example.Offline", "com.apple.Preview"]
        preferences.protectedBundleIDs = ["org.example.Offline"]
        let rows = DesktopApplicationRow.make(applications: [ordinary, protected], decisions: [(ordinary, .idle)],
            preferences: preferences, userID: getuid(), ownPID: 999)
        XCTAssertEqual(rows.count, 3)
        let offline = try XCTUnwrap(rows.first { $0.bundleIdentifier == "org.example.Offline" })
        XCTAssertTrue(offline.enrolled); XCTAssertTrue(offline.protected); XCTAssertFalse(offline.canEnroll)
        XCTAssertNil(offline.application); XCTAssertEqual(offline.resources, "Not running")
        XCTAssertFalse(try XCTUnwrap(rows.first { $0.bundleIdentifier == "com.apple.Preview" }).canEnroll)
        let ordinaryRow = try XCTUnwrap(rows.first { $0.bundleIdentifier == "org.example.Workload" })
        XCTAssertTrue(ordinaryRow.canEnroll); XCTAssertEqual(ordinaryRow.decision, .idle)
        XCTAssertTrue(ordinaryRow.resources.contains("210 MiB RSS")); XCTAssertEqual(ordinaryRow.name, "Workload")
    }
    func testDuplicateBundleInstancesHaveOneDeterministicRuleRowAndMissingCPURemainsUnavailable() throws {
        let one = try app(pid: 123, cpu: nil), two = try app(pid: 124)
        let rows = DesktopApplicationRow.make(applications: [two, one], decisions: [],
            preferences: DesktopPreferences(), userID: getuid(), ownPID: 999)
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows.first?.application?.sample.identity.pid, 123)
        XCTAssertTrue(rows[0].resources.contains("CPU unavailable"))
    }
    func testRecommendationGateSpacingAndClockRegression() {
        var gate = RecommendationGate()
        XCTAssertTrue(gate.permits(now: 100)); XCTAssertTrue(gate.permits(now: 100))
        gate.record(now: 100)
        XCTAssertFalse(gate.permits(now: 99))
        XCTAssertFalse(gate.permits(now: 100 + RecommendationGate.interval - 1))
        XCTAssertTrue(gate.permits(now: 100 + RecommendationGate.interval))
    }
    func testActionEvidenceUsesOnlyFreshMatchingCompletedCPUIntervals() throws {
        let now: UInt64 = 2_000_000_000_000
        let live = try app(cpu: 0), interval = try app(now: now - 1_000_000_000, cpu: 4)
        XCTAssertEqual(live.withRecentResourceEvidence(interval.sample, now: now).sample.cpuPercentOfOneCore, 4)
        XCTAssertEqual(live.withRecentResourceEvidence(interval.sample, now: now).sample.monotonicNanoseconds,
                       interval.sample.monotonicNanoseconds)
        for rejected in try [app(pid: 124, cpu: 4), app(id: "org.example.Changed", cpu: 4),
                             app(now: now + 1, cpu: 4), app(now: now - ApplicationPolicy.freshnessNanoseconds - 1, cpu: 4)] {
            XCTAssertEqual(live.withRecentResourceEvidence(rejected.sample, now: now).sample.cpuPercentOfOneCore, 0)
        }
        XCTAssertEqual(live.withRecentResourceEvidence(nil, now: now).sample.cpuPercentOfOneCore, 0)
    }
    func testRecommendationSelectionRejectsStaleFutureCooldownAndSuspendedSnapshots() throws {
        let now: UInt64 = 2_000_000_000_000
        let valid = try app(), other = try app(pid: 124, id: "org.example.Other")
        func select(_ values: [(ApplicationObservation, ApplicationDecision)], last: UInt64? = nil,
                    excluded: [ProcessIdentity] = []) -> ApplicationObservation? {
            RecommendationSelection.select(decisions: values, now: now, lastActive: { _ in 0 },
                lastRecommendation: { _ in last }, excluded: excluded)
        }
        XCTAssertNil(select([(try app(now: now + 1), .candidate)]))
        XCTAssertNil(select([(try app(now: now - ApplicationPolicy.freshnessNanoseconds - 1), .candidate)]))
        XCTAssertNotNil(select([(try app(now: now - ApplicationPolicy.freshnessNanoseconds), .candidate)]))
        XCTAssertNil(select([(valid, .idle), (other, .protectedApplication)]))
        XCTAssertNil(select([(valid, .candidate)], excluded: [valid.sample.identity]))
        XCTAssertNil(select([(valid, .candidate)], last: now + 1))
        XCTAssertNil(select([(valid, .candidate)], last: now - ApplicationPolicy.cooldownNanoseconds + 1))
        XCTAssertNotNil(select([(valid, .candidate)], last: now - ApplicationPolicy.cooldownNanoseconds))
        let chosen = RecommendationSelection.select(decisions: [(valid, .candidate), (other, .candidate)], now: now,
            lastActive: { $0.pid == 124 ? 0 : 1 }, lastRecommendation: { _ in nil }, excluded: [])
        XCTAssertEqual(chosen?.sample.identity.pid, 124)
    }
    func testHistoryResetKeepsPreferencesAndSamplesWhileFullResetIsEmptyAndPaused() throws {
        var state = DesktopState(); state.preferences.idleMinutes = 7
        state.preferences.enrolledBundleIDs = ["org.example.Workload"]
        let observation = try app()
        state.append(samples: [observation.sample], events: [DesktopEvent(timestampMilliseconds: 1,
            identity: observation.sample.identity, bundleIdentifier: "org.example.Workload", action: .recommendation)])
        let history = state.reset(.history)
        XCTAssertEqual(history.preferences, state.preferences); XCTAssertEqual(history.samples.count, 1)
        XCTAssertTrue(history.events.isEmpty)
        let all = state.reset(.all)
        XCTAssertFalse(all.preferences.enabled); XCTAssertEqual(all.preferences.idleMinutes, 30)
        XCTAssertTrue(all.preferences.enrolledBundleIDs.isEmpty); XCTAssertTrue(all.samples.isEmpty); XCTAssertTrue(all.events.isEmpty)
    }
    func testExportIsVersionedBoundedMetadataAndDoesNotMutateState() throws {
        var state = DesktopState(); let observation = try app(cpu: nil)
        state.append(samples: [observation.sample])
        let data = try state.exportJSON()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, 1)
        let exported = try XCTUnwrap(json["state"] as? [String: Any])
        let samples = try XCTUnwrap(exported["samples"] as? [[String: Any]])
        XCTAssertEqual(samples.first?["scope"] as? String, "main-process")
        XCTAssertTrue(samples.first?["cpuPercentOfOneCore"] is NSNull)
        XCTAssertTrue(state.events.isEmpty); XCTAssertEqual(state.samples.count, 1)
        state.preferences.idleMinutes = 0; XCTAssertThrowsError(try state.exportJSON())
    }
    func testMonitorResetPersistsPausedDefaultsAndFailedResetPreservesHistory() throws {
        try withStore { store in
            var state = DesktopState(); let observation = try app()
            state.preferences.enrolledBundleIDs = ["org.example.Workload"]
            state.append(samples: [observation.sample], events: [DesktopEvent(timestampMilliseconds: 1,
                identity: observation.sample.identity, bundleIdentifier: "org.example.Workload", action: .dismissed)])
            try store.save(state)
            let monitor = ApplicationMonitor(store: store)
            try monitor.resetLocalData(.all)
            XCTAssertFalse(monitor.state.preferences.enabled); XCTAssertTrue(monitor.state.samples.isEmpty)
            XCTAssertEqual(store.load().state.preferences, monitor.state.preferences)
            XCTAssertNil(monitor.nextRecommendation())
            try store.save(state)
            let failing = ApplicationMonitor(store: store)
            try FileManager.default.removeItem(at: store.directory)
            try Data("blocked directory".utf8).write(to: store.directory)
            XCTAssertThrowsError(try failing.resetLocalData(.all))
            XCTAssertEqual(failing.state.events.count, 1)
            XCTAssertEqual(failing.state.preferences.enrolledBundleIDs, state.preferences.enrolledBundleIDs)
        }
    }
    func testMonitorHistoryResetAndOfflineUnenrollmentPreserveOtherRules() throws {
        try withStore { store in
            var state = DesktopState(); let observation = try app()
            state.preferences.enabled = false
            state.preferences.enrolledBundleIDs = ["org.example.Offline", "org.example.Other"]
            state.preferences.protectedBundleIDs = ["org.example.Offline"]
            state.append(samples: [observation.sample], events: [DesktopEvent(timestampMilliseconds: 1,
                identity: observation.sample.identity, bundleIdentifier: "org.example.Workload", action: .recommendation)])
            try store.save(state)
            let monitor = ApplicationMonitor(store: store)
            try monitor.resetLocalData(.history)
            XCTAssertEqual(monitor.state.samples.count, 1); XCTAssertTrue(monitor.state.events.isEmpty)
            try monitor.unenroll(bundleID: "org.example.Offline")
            XCTAssertEqual(monitor.state.preferences.enrolledBundleIDs, ["org.example.Other"])
            XCTAssertEqual(monitor.state.preferences.protectedBundleIDs, ["org.example.Offline"])
            XCTAssertFalse(monitor.state.preferences.enabled)
        }
    }
}
