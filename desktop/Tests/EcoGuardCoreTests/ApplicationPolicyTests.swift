import CResource
import Darwin
import XCTest
@testable import EcoGuardCore

final class ApplicationPolicyTests: XCTestCase {
    private let minute: UInt64 = 60_000_000_000

    private func identity(pid: Int32 = 123, uid: UInt32 = getuid(), start: UInt64 = 1,
                          path: String = "/Applications/Workload.app/Contents/MacOS/Workload") throws -> ProcessIdentity {
        var raw = EGProcessIdentity()
        raw.pid = pid; raw.uid = uid; raw.start_seconds = start
        let bytes = Array(path.utf8CString)
        withUnsafeMutableBytes(of: &raw.executable_path) { destination in
            for (index, byte) in bytes.enumerated() { destination[index] = UInt8(bitPattern: byte) }
        }
        return try ProcessIdentity(raw)
    }

    private func app(id: String? = "org.example.Workload", identity: ProcessIdentity? = nil,
                     cpu: Double? = 2, rss: UInt64 = 0, now: UInt64 = 1_800_000_000_000,
                     path: String? = "/Applications/Workload.app", regular: Bool = true) throws -> ApplicationObservation {
        ApplicationObservation(sample: ProcessSample(timestampMilliseconds: 1, monotonicNanoseconds: now,
            identity: try identity ?? self.identity(), bundleIdentifier: id, userCPUNanoseconds: 0,
            systemCPUNanoseconds: 0, residentBytes: rss, cpuPercentOfOneCore: cpu), bundlePath: path, isRegular: regular)
    }

    private func preferences() -> DesktopPreferences {
        var p = DesktopPreferences(); p.enrolledBundleIDs = ["org.example.Workload"]; return p
    }

    private func decision(_ app: ApplicationObservation, preferences: DesktopPreferences? = nil,
                          foreground: ProcessIdentity? = nil, lastActive: UInt64? = 0,
                          cooldown: UInt64? = nil, now: UInt64 = 1_800_000_000_000) throws -> ApplicationDecision {
        ApplicationPolicy.evaluate(app, preferences: preferences ?? self.preferences(), userID: getuid(), ownPID: 999,
            foreground: try foreground ?? identity(pid: 456), lastActive: lastActive,
            lastRecommendation: cooldown, now: now)
    }

    func testIdleBoundaryAndResourceOrThresholds() throws {
        XCTAssertEqual(try decision(app(now: 30 * minute - 1), now: 30 * minute - 1), .idle)
        XCTAssertEqual(try decision(app()), .candidate)
        XCTAssertEqual(try decision(app(now: 30 * minute + 1), now: 30 * minute + 1), .candidate)
        XCTAssertEqual(try decision(app(cpu: 1.999, rss: ApplicationPolicy.memoryThreshold - 1)), .lowResourceUse)
        XCTAssertEqual(try decision(app(cpu: nil, rss: ApplicationPolicy.memoryThreshold)), .candidate)
        XCTAssertEqual(try decision(app(cpu: nil, rss: 0)), .lowResourceUse)
        XCTAssertEqual(try decision(app(cpu: 250)), .candidate)
        for invalid in [-1.0, .nan, .infinity] {
            XCTAssertEqual(try decision(app(cpu: invalid, rss: ApplicationPolicy.memoryThreshold)), .lowResourceUse)
        }
    }

    func testDisabledUnenrolledAndExplicitProtection() throws {
        var p = preferences(); p.enabled = false
        XCTAssertEqual(try decision(app(), preferences: p), .disabled)
        p = DesktopPreferences()
        XCTAssertEqual(try decision(app(), preferences: p), .notEnrolled)
        p = preferences(); p.protectedBundleIDs = p.enrolledBundleIDs
        XCTAssertEqual(try decision(app(), preferences: p), .protectedApplication)
    }

    func testUnknownAndConflictingForegroundFailClosed() throws {
        let observation = try app()
        XCTAssertEqual(ApplicationPolicy.evaluate(observation, preferences: preferences(), userID: getuid(), ownPID: 999,
            foreground: nil, lastActive: 0, lastRecommendation: nil, now: 30 * minute), .foregroundUnknown)
        XCTAssertEqual(try decision(observation, foreground: observation.sample.identity), .foreground)
        XCTAssertEqual(try decision(observation, foreground: identity(start: 2)), .foregroundUnknown)
        XCTAssertEqual(try decision(observation, foreground: identity(pid: 456, uid: getuid() + 1)), .foregroundUnknown)
    }

    func testFreshnessAndActivityMustBeKnown() throws {
        XCTAssertEqual(try decision(app(), lastActive: nil), .unobserved)
        XCTAssertEqual(try decision(app(), lastActive: 30 * minute + 1), .unobserved)
        XCTAssertEqual(try decision(app(now: 30 * minute + 1)), .staleSample)
        XCTAssertEqual(try decision(app(now: 30 * minute - ApplicationPolicy.freshnessNanoseconds)), .candidate)
        XCTAssertEqual(try decision(app(now: 30 * minute - ApplicationPolicy.freshnessNanoseconds - 1)), .staleSample)
    }

    func testCooldownBoundariesAndRegression() throws {
        XCTAssertEqual(try decision(app(), cooldown: 1), .cooldown)
        XCTAssertEqual(try decision(app(), cooldown: 0), .candidate)
        XCTAssertEqual(try decision(app(), cooldown: 30 * minute + 1), .cooldown)
    }

    func testProtectedFamiliesOverrideStaleEnrollment() throws {
        for id in ["com.apple.Preview", "com.google.Chrome", "com.google.Chrome.canary", "org.mozilla.firefox",
                   "com.microsoft.VSCode", "com.jetbrains.intellij", "com.todesktop.230313mzl4w4u92",
                   "com.googlecode.iterm2", "com.hnc.Discord", "com.microsoft.teams2", "com.agilebits.onepassword7",
                   "com.bitwarden.desktop", "org.ecoguard.app"] {
            var p = preferences(); p.enrolledBundleIDs = [id]
            XCTAssertEqual(try decision(app(id: id), preferences: p), .protectedApplication, id)
        }
        var p = preferences(); p.enrolledBundleIDs = ["com.google.Chromelike"]
        XCTAssertEqual(try decision(app(id: "com.google.Chromelike"), preferences: p), .candidate)
    }

    func testUnknownOwnershipPathsAndNonRegularAppsCannotEnroll() throws {
        let bad = try [app(id: nil), app(id: "bad id"), app(path: nil), app(regular: false),
            app(identity: identity(pid: 1)), app(identity: identity(uid: getuid() + 1)),
            app(identity: identity(start: 0)), app(path: "/Applications/Other.app"),
            app(identity: identity(path: "/Applications/Workload.app/Contents/MacOS/Helpers/Workload")),
            app(identity: identity(path: "/Applications/../Applications/Workload.app/Contents/MacOS/Workload"))]
        for observation in bad {
            XCTAssertEqual(try decision(observation), .unknownIdentity)
        }
        XCTAssertEqual(try decision(app(identity: identity(pid: 999))), .protectedApplication)
        for root in ["/System", "/usr", "/bin", "/sbin", "/Library", "/private", "/dev"] {
            let path = root + "/Workload.app"
            XCTAssertEqual(try decision(app(identity: identity(path: path + "/Contents/MacOS/Workload"), path: path)),
                           .protectedApplication)
        }
    }

    func testPreferencesRejectCorruptionAndOversizedLists() throws {
        for minutes in [0, -1, 1441] {
            var p = preferences(); p.idleMinutes = minutes
            XCTAssertEqual(try decision(app(), preferences: p), .invalidPreferences)
        }
        var p = preferences(); p.schemaVersion = 2; XCTAssertFalse(p.isValid)
        p = preferences(); p.enrolledBundleIDs += p.enrolledBundleIDs; XCTAssertFalse(p.isValid)
        p = preferences(); p.protectedBundleIDs = ["org..invalid"]; XCTAssertFalse(p.isValid)
        p = preferences(); p.enrolledBundleIDs = (0...256).map { "org.example.App\($0)" }; XCTAssertFalse(p.isValid)
    }

    func testTrackerFreshGraceFocusDepartureAndPIDReuse() throws {
        let target = try app(now: 0), other = try identity(pid: 456)
        var tracker = ApplicationActivityTracker()
        tracker.observe([target], foreground: other, now: 0)
        XCTAssertEqual(tracker.lastActive(for: target.sample.identity), 0)
        tracker.activate(target.sample.identity, now: 10)
        tracker.activate(other, now: 20)
        XCTAssertEqual(tracker.lastActive(for: target.sample.identity), 20)
        let replacement = try app(identity: identity(start: 2), now: 30)
        tracker.observe([replacement], foreground: other, now: 30)
        XCTAssertNil(tracker.lastActive(for: target.sample.identity))
        XCTAssertEqual(tracker.lastActive(for: replacement.sample.identity), 30)
        tracker.observe([], foreground: other, now: 40)
        XCTAssertNil(tracker.lastActive(for: replacement.sample.identity))
    }

    func testTrackerUnknownForegroundLongGapsRegressionAndRestartGrantGrace() throws {
        let target = try app(now: 0), other = try identity(pid: 456)
        var tracker = ApplicationActivityTracker()
        tracker.observe([target], foreground: other, now: 0)
        tracker.observe([target], foreground: nil, now: 10)
        XCTAssertNil(tracker.lastActive(for: target.sample.identity))
        tracker.observe([target], foreground: other, now: 20)
        XCTAssertEqual(tracker.lastActive(for: target.sample.identity), 20)
        tracker.observe([target], foreground: other, now: minute)
        XCTAssertEqual(tracker.lastActive(for: target.sample.identity), minute)
        tracker.observe([target], foreground: other, now: minute - 1)
        XCTAssertEqual(tracker.lastActive(for: target.sample.identity), minute - 1)
        tracker.resetActivity()
        XCTAssertNil(tracker.lastActive(for: target.sample.identity))
        tracker.observe([target], foreground: other, now: minute + 1)
        XCTAssertEqual(tracker.lastActive(for: target.sample.identity), minute + 1)
    }

    func testTrackerChangedBundleMetadataGrantsFreshGrace() throws {
        let target = try app(now: 0), other = try identity(pid: 456)
        var tracker = ApplicationActivityTracker()
        tracker.observe([target], foreground: other, now: 0)
        tracker.observe([try app(id: "org.example.Changed", now: 10)], foreground: other, now: 10)
        XCTAssertEqual(tracker.lastActive(for: target.sample.identity), 10)
    }

    func testCooldownIsPerBundleAndSurvivesActivityReset() {
        var tracker = ApplicationActivityTracker()
        tracker.recordRecommendation(for: "org.example.Workload", now: 1)
        tracker.resetActivity()
        XCTAssertEqual(tracker.lastRecommendation(for: "org.example.Workload"), 1)
        XCTAssertNil(tracker.lastRecommendation(for: "org.example.Other"))
        for i in 2...258 { tracker.recordRecommendation(for: "org.example.App\(i)", now: UInt64(i)) }
        XCTAssertNil(tracker.lastRecommendation(for: "org.example.Workload"))
    }
}
