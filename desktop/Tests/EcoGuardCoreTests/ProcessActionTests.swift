import CResource
import Darwin
import XCTest
@testable import EcoGuardCore

final class ProcessActionTests: XCTestCase {
    private var fixture: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["ECOGUARD_ACTION_FIXTURE"] ??
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("build/desktop-tests/Workload.app/Contents/MacOS/Workload").path)
    }
    private var watchdog: URL {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("EcoGuardWatchdog")
    }

    private func worker() throws -> (Process, ProcessSample) {
        let process = Process(); process.executableURL = fixture
        try process.run()
        do { return (process, try ProcessSampler().sample(pid: process.processIdentifier)) }
        catch { process.terminate(); process.waitUntilExit(); throw error }
    }
    private func cleanup(_ process: Process, _ identity: ProcessIdentity) {
        if var raw = try? identity.cIdentity() { _ = eg_resume_process(&raw) }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }
    private func stopped(_ identity: ProcessIdentity) throws -> Bool {
        var raw = try identity.cIdentity(), value: Int32 = 0
        let status = eg_process_stopped(&raw, &value)
        guard status == EG_RESOURCE_OK else { throw ResourceReadError(status) }
        return value != 0
    }
    private func eventually(_ condition: () throws -> Bool, timeout: Double = 3) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if try condition() { return }
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTFail("Condition did not become true within \(timeout) seconds")
    }
    private func observation(_ sample: ProcessSample) -> ApplicationObservation {
        ApplicationObservation(sample: ProcessSample(timestampMilliseconds: sample.timestampMilliseconds,
            monotonicNanoseconds: sample.monotonicNanoseconds, identity: sample.identity,
            bundleIdentifier: sample.bundleIdentifier, userCPUNanoseconds: sample.userCPUNanoseconds,
            systemCPUNanoseconds: sample.systemCPUNanoseconds, residentBytes: ApplicationPolicy.memoryThreshold,
            cpuPercentOfOneCore: nil), bundlePath: fixture.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().path, isRegular: true)
    }
    private func context(_ app: ApplicationObservation) throws -> ActionContext {
        var preferences = DesktopPreferences()
        preferences.idleMinutes = 1; preferences.enrolledBundleIDs = [try XCTUnwrap(app.sample.bundleIdentifier)]
        return ActionContext(application: app, preferences: preferences,
            foreground: try ProcessSampler().sample(pid: getpid()).identity,
            lastActive: 0, now: app.sample.monotonicNanoseconds)
    }

    func testGuardedPriorityChangesAndNeverRaisesAnAlreadyLowerPriority() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        var raw = try sample.identity.cIdentity(), before: Int32 = 0, after: Int32 = 0, error: Int32 = 0
        XCTAssertEqual(eg_lower_priority(&raw, &before, &after, &error), EG_RESOURCE_OK)
        XCTAssertGreaterThanOrEqual(after, 10)
        XCTAssertEqual(getpriority(PRIO_PROCESS, UInt32(process.processIdentifier)), after)
        XCTAssertEqual(setpriority(PRIO_PROCESS, UInt32(process.processIdentifier), 15), 0)
        XCTAssertEqual(eg_lower_priority(&raw, &before, &after, &error), EG_RESOURCE_OK)
        XCTAssertEqual(before, 15); XCTAssertEqual(after, 15)
    }

    func testMutationsRejectEveryIdentityMismatchAndSelf() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let original = try sample.identity.cIdentity()
        for field in 0..<5 {
            var raw = original, before: Int32 = 0, after: Int32 = 0, error: Int32 = 0
            switch field {
            case 0: raw.pid = Int32.max
            case 1: raw.uid += 1
            case 2: raw.start_seconds += 1
            case 3: raw.start_microseconds = (raw.start_microseconds + 1) % 1_000_000
            default: withUnsafeMutableBytes(of: &raw.executable_path) { $0[1] = 120 }
            }
            XCTAssertNotEqual(eg_lower_priority(&raw, &before, &after, &error), EG_RESOURCE_OK)
            XCTAssertNotEqual(eg_resume_process(&raw), EG_RESOURCE_OK)
        }
        var own = try ProcessSampler().sample(pid: getpid()).identity.cIdentity()
        XCTAssertEqual(eg_resume_process(&own), EG_RESOURCE_INVALID_ARGUMENT)
        XCTAssertFalse(try stopped(sample.identity))
        XCTAssertLessThan(getpriority(PRIO_PROCESS, UInt32(process.processIdentifier)), 10)
    }

    func testWatchdogStopsThenResumesOnTimeout() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let lease = try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
            watchdogURL: watchdog, durationMilliseconds: 400, authorize: {})
        try eventually { try self.stopped(sample.identity) }
        try eventually { try !self.stopped(sample.identity) }
        try lease.finish(requestResume: false)
    }

    func testWatchdogTerminationRequestsRecoveryAndControllerRecoversKilledWatchdog() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        for signal in [SIGTERM, SIGKILL] {
            let lease = try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
                watchdogURL: watchdog, authorize: {})
            try eventually { try self.stopped(sample.identity) }
            XCTAssertEqual(kill(lease.processIdentifier, signal), 0)
            try eventually { !lease.isRunning }
            if signal == SIGTERM { XCTAssertFalse(try stopped(sample.identity)) }
            try lease.finish(requestResume: true)
            try eventually { try !self.stopped(sample.identity) }
        }
    }

    func testExitedLeasedTargetIsReportedAndRetired() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let app = observation(sample), controller = ProcessActionController(watchdogURL: watchdog)
        var events: [DesktopEvent] = []; controller.onEvent = { events.append($0) }
        try controller.suspend(app, confirmation: SuspensionConfirmation(identity: sample.identity)) { try self.context(app) }
        try eventually { try self.stopped(sample.identity) }
        XCTAssertEqual(kill(process.processIdentifier, SIGKILL), 0)
        process.waitUntilExit()
        XCTAssertThrowsError(try controller.resume(reason: "userRequested")) {
            XCTAssertEqual($0 as? ProcessActionError, .targetExited)
        }
        XCTAssertEqual(controller.activeCount, 0)
        XCTAssertEqual(events.last?.status, .failed)
    }

    func testExplicitResumeAndDroppedControlPipeResumeEarly() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        var lease: ResumeLease? = try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
            watchdogURL: watchdog, authorize: {})
        try eventually { try self.stopped(sample.identity) }
        try lease?.finish(requestResume: true)
        try eventually { try !self.stopped(sample.identity) }
        lease = try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
            watchdogURL: watchdog, authorize: {})
        try eventually { try self.stopped(sample.identity) }
        lease = nil
        try eventually { try !self.stopped(sample.identity) }
    }

    func testMissingWatchdogAndFailedFinalAuthorizationNeverStop() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        XCTAssertThrowsError(try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
            watchdogURL: URL(fileURLWithPath: "/nonexistent/EcoGuardWatchdog"), authorize: {}))
        XCTAssertThrowsError(try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
            watchdogURL: URL(fileURLWithPath: "/usr/bin/true"), authorize: {}))
        XCTAssertThrowsError(try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
            watchdogURL: watchdog, authorize: { throw ProcessActionError.ineligible(.foreground) }))
        XCTAssertFalse(try stopped(sample.identity))
    }

    func testInvalidLeaseDurationsAndChangedIdentityNeverStop() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        for duration: UInt32 in [0, 1_800_001, UInt32.max] {
            XCTAssertThrowsError(try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
                watchdogURL: watchdog, durationMilliseconds: duration, authorize: {}))
        }
        var raw = try sample.identity.cIdentity(); raw.start_seconds += 1
        XCTAssertThrowsError(try ResumeLease(identity: ProcessIdentity(raw), bundleIdentifier: sample.bundleIdentifier!,
            watchdogURL: watchdog, authorize: {}))
        XCTAssertFalse(try stopped(sample.identity))
    }

    func testAlreadyStoppedTargetIsRejectedWithoutTakingOverItsResume() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let lease = try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
            watchdogURL: watchdog, authorize: {})
        try eventually { try self.stopped(sample.identity) }
        XCTAssertThrowsError(try ResumeLease(identity: sample.identity, bundleIdentifier: sample.bundleIdentifier!,
            watchdogURL: watchdog, authorize: {}))
        var raw = try sample.identity.cIdentity(), before: Int32 = 0, after: Int32 = 0, error: Int32 = 0
        XCTAssertEqual(eg_lower_priority(&raw, &before, &after, &error), EG_RESOURCE_ALREADY_STOPPED)
        XCTAssertTrue(try stopped(sample.identity))
        try lease.finish(requestResume: true)
    }

    func testWatchdogResumesAfterActualControllerDeath() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let controller = Process(); controller.executableURL = fixture
        controller.arguments = ["--controller", watchdog.path, String(process.processIdentifier)]
        let output = Pipe(); controller.standardOutput = output
        try controller.run()
        defer { if controller.isRunning { controller.terminate() }; controller.waitUntilExit() }
        var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        XCTAssertGreaterThan(poll(&descriptor, 1, 3000), 0)
        XCTAssertEqual(try output.fileHandleForReading.read(upToCount: 1), Data([83]))
        try eventually { try self.stopped(sample.identity) }
        XCTAssertEqual(kill(controller.processIdentifier, SIGKILL), 0)
        controller.waitUntilExit()
        try eventually { try !self.stopped(sample.identity) }
    }

    func testControllerRequiresConfirmationAndFreshPolicyAndRecordsActualResults() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let app = observation(sample), controller = ProcessActionController(watchdogURL: watchdog)
        var events: [DesktopEvent] = []; controller.onEvent = { events.append($0) }
        XCTAssertThrowsError(try controller.lowerPriority(app, acknowledged: false) { try self.context(app) })
        XCTAssertThrowsError(try controller.suspend(app, confirmation: nil) { try self.context(app) })
        XCTAssertTrue(events.isEmpty)
        try controller.lowerPriority(app, acknowledged: true) { try self.context(app) }
        XCTAssertEqual(events.map(\.status), [.attempted, .succeeded])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(events.last?.afterNiceness), 10)
        let confirmation = SuspensionConfirmation(identity: sample.identity)
        try controller.suspend(app, confirmation: confirmation) { try self.context(app) }
        try eventually { try self.stopped(sample.identity) }
        XCTAssertEqual(controller.activeCount, 1)
        try controller.resume(reason: "userRequested")
        XCTAssertEqual(controller.activeCount, 0)
        try eventually { try !self.stopped(sample.identity) }
        XCTAssertThrowsError(try controller.suspend(app, confirmation: confirmation) { try self.context(app) }) {
            XCTAssertEqual($0 as? ProcessActionError, .staleConfirmation)
        }
        XCTAssertEqual(events.suffix(2).map(\.status), [.attempted, .succeeded])
        XCTAssertEqual(events.last?.action, .resume)
    }

    func testSelectedPauseDurationReachesWatchdogAndHistory() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let app = observation(sample), controller = ProcessActionController(watchdogURL: watchdog)
        var events: [DesktopEvent] = []; controller.onEvent = { events.append($0) }
        defer { try? controller.resume(reason: "testCleanup") }
        for minutes in [1, 15, 30] {
            try controller.suspend(app, confirmation: SuspensionConfirmation(identity: sample.identity, durationMinutes: minutes)) {
                try self.context(app)
            }
            try eventually { try self.stopped(sample.identity) }
            XCTAssertEqual(events.suffix(2).map(\.pauseMinutes), [minutes, minutes])
            try controller.resume(reason: "userRequested")
            try eventually { try !self.stopped(sample.identity) }
        }
        let decoded = try JSONDecoder().decode([DesktopEvent].self, from: JSONEncoder().encode(events))
        XCTAssertEqual(decoded.filter { $0.action == .suspend }.map(\.pauseMinutes), [1, 1, 15, 15, 30, 30])
        var state = DesktopState(); state.append(events: decoded)
        XCTAssertTrue(state.isValid(userID: getuid()))
    }

    func testInvalidPauseMinutesNeverStopOrWriteEvents() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let app = observation(sample), controller = ProcessActionController(watchdogURL: watchdog)
        var events = 0; controller.onEvent = { _ in events += 1 }
        for minutes in [Int.min, -1, 0, 31, Int.max] {
            XCTAssertThrowsError(try controller.suspend(app,
                confirmation: SuspensionConfirmation(identity: sample.identity, durationMinutes: minutes)) { try self.context(app) })
        }
        XCTAssertEqual(events, 0)
        XCTAssertFalse(try stopped(sample.identity))
    }

    func testPolicyChangeAfterWatchdogReadyVetoesSuspensionAndRecordsFailure() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let app = observation(sample), controller = ProcessActionController(watchdogURL: watchdog)
        var events: [DesktopEvent] = [], calls = 0
        controller.onEvent = { events.append($0) }
        XCTAssertThrowsError(try controller.suspend(app, confirmation: SuspensionConfirmation(identity: sample.identity)) {
            calls += 1
            if calls > 1 { throw ProcessActionError.ineligible(.protectedApplication) }
            return try self.context(app)
        })
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(events.map(\.status), [.attempted, .failed])
        XCTAssertEqual(controller.activeCount, 0)
        XCTAssertFalse(try stopped(sample.identity))
    }

    func testResumeStillRunsWhenEventStorageFails() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let app = observation(sample), controller = ProcessActionController(watchdogURL: watchdog)
        try controller.suspend(app, confirmation: SuspensionConfirmation(identity: sample.identity)) { try self.context(app) }
        try eventually { try self.stopped(sample.identity) }
        controller.onEvent = { _ in throw DesktopStoreError.invalidState }
        XCTAssertThrowsError(try controller.resume(reason: "storageFailed"))
        try eventually { try !self.stopped(sample.identity) }
        XCTAssertEqual(controller.activeCount, 0)
    }

    func testActionEventsAndLegacyHistoryRoundTripWithBoundedValidation() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let event = DesktopEvent(timestampMilliseconds: 1, identity: sample.identity,
            bundleIdentifier: sample.bundleIdentifier!, action: .lowerPriority,
            status: .succeeded, reason: "userRequested", beforeNiceness: 0, afterNiceness: 10)
        var state = DesktopState(); state.append(events: [event])
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(DesktopState.self, from: data)
        XCTAssertTrue(decoded.isValid(userID: getuid())); XCTAssertEqual(decoded.events.first?.afterNiceness, 10)
        let legacy = DesktopEvent(timestampMilliseconds: 1, identity: sample.identity,
            bundleIdentifier: sample.bundleIdentifier!, action: .recommendation)
        let legacyJSON = try JSONEncoder().encode(legacy)
        XCTAssertNil(try JSONDecoder().decode(DesktopEvent.self, from: legacyJSON).status)
        state.append(events: [DesktopEvent(timestampMilliseconds: 1, identity: sample.identity,
            bundleIdentifier: sample.bundleIdentifier!, action: .suspend)])
        XCTAssertFalse(state.isValid(userID: getuid()))
    }

    func testConfirmationExactExpiryFutureAndIdentityBoundaries() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let confirmation = SuspensionConfirmation(identity: sample.identity, issuedAt: 100)
        XCTAssertNoThrow(try confirmation.validate(expected: sample.identity, now: 30_000_000_100))
        XCTAssertThrowsError(try confirmation.validate(expected: sample.identity, now: 30_000_000_101))
        XCTAssertThrowsError(try confirmation.validate(expected: sample.identity, now: 99))
        XCTAssertThrowsError(try confirmation.validate(expected: ProcessSampler().sample(pid: getpid()).identity, now: 100))
    }

    func testFinalContextRejectsDisabledUnenrolledProtectedUnknownAndActiveTargets() throws {
        let (process, sample) = try worker(); defer { cleanup(process, sample.identity) }
        let app = observation(sample), controller = ProcessActionController(watchdogURL: watchdog)
        let good = try context(app)
        var disabled = good.preferences; disabled.enabled = false
        var unenrolled = good.preferences; unenrolled.enrolledBundleIDs = []
        var protected = good.preferences; protected.protectedBundleIDs = protected.enrolledBundleIDs
        var calls = 0; controller.onEvent = { _ in calls += 1 }
        for (preferences, foreground) in [(disabled, good.foreground), (unenrolled, good.foreground),
                                         (protected, good.foreground), (good.preferences, nil),
                                         (good.preferences, app.sample.identity)] {
            let blocked = ActionContext(application: app, preferences: preferences, foreground: foreground,
                lastActive: 0, now: good.now)
            XCTAssertThrowsError(try controller.lowerPriority(app, acknowledged: true) { blocked })
            XCTAssertThrowsError(try controller.suspend(app,
                confirmation: SuspensionConfirmation(identity: sample.identity)) { blocked })
        }
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(try stopped(sample.identity))
        XCTAssertLessThan(getpriority(PRIO_PROCESS, UInt32(process.processIdentifier)), 10)
    }
}
