import AppKit
import CResource
import Darwin

public enum ProcessActionError: Error, Equatable {
    case confirmationRequired, staleConfirmation, ineligible(ApplicationDecision)
    case identityChanged, targetExited, alreadyLeased, watchdogUnavailable, watchdogProtocol, resumeFailed
    case systemCall(Int32)
}

// Confirmation binds one process instance and expires after 30 continuous seconds.
// The UI must display the corresponding warning before obtaining confirmation.
public struct SuspensionConfirmation {
    public static func warning(durationMinutes: Int) -> String {
        "Pause this app for up to \(durationMinutes) \(durationMinutes == 1 ? "minute" : "minutes")? EcoGuard cannot detect its audio, downloads, synchronization or unsaved work. Pausing retains memory and may delay background work. The app resumes on timeout, foreground activation or Resume all."
    }
    public let durationMinutes: Int
    let identity: ProcessIdentity
    let issuedAt: UInt64
    let nonce = UUID()
    public init(identity: ProcessIdentity, durationMinutes: Int = 1) {
        self.init(identity: identity, durationMinutes: durationMinutes, issuedAt: eg_continuous_nanoseconds())
    }
    init(identity: ProcessIdentity, durationMinutes: Int = 1, issuedAt: UInt64) {
        self.identity = identity; self.durationMinutes = durationMinutes; self.issuedAt = issuedAt
    }
    func validate(expected: ProcessIdentity, now: UInt64) throws {
        guard (1...30).contains(durationMinutes), identity == expected, now >= issuedAt, now - issuedAt <= 30_000_000_000 else {
            throw ProcessActionError.staleConfirmation
        }
    }
}

struct ActionContext {
    let application: ApplicationObservation
    let preferences: DesktopPreferences
    let foreground: ProcessIdentity?
    let lastActive: UInt64?
    let now: UInt64

    func validate(expected: ApplicationObservation) throws {
        guard application.sample.identity == expected.sample.identity,
              application.sample.bundleIdentifier == expected.sample.bundleIdentifier,
              application.bundlePath == expected.bundlePath else { throw ProcessActionError.identityChanged }
        let decision = ApplicationPolicy.evaluate(application, preferences: preferences, userID: getuid(),
            ownPID: getpid(), foreground: foreground, lastActive: lastActive, lastRecommendation: nil, now: now)
        guard decision == .candidate else { throw ProcessActionError.ineligible(decision) }
    }
}

// Each lease has a separate exec'd process. Only that process issues STOP; closing
// its control pipe requests CONT, including when the controller crashes.
final class ResumeLease {
    let identity: ProcessIdentity
    let bundleIdentifier: String
    private let process = Process()
    private let command = Pipe()
    private let response = Pipe()
    private var closed = false
    var isRunning: Bool { process.isRunning }
    var processIdentifier: Int32 { process.processIdentifier }

    init(identity: ProcessIdentity, bundleIdentifier: String, watchdogURL: URL,
         durationMilliseconds: UInt32 = 60_000, authorize: () throws -> Void) throws {
        self.identity = identity; self.bundleIdentifier = bundleIdentifier
        do {
            var request = EGWatchdogRequest()
            request.target = try identity.cIdentity()
            request.controller = try ProcessSampler().sample(pid: getpid()).identity.cIdentity()
            request.duration_milliseconds = durationMilliseconds
            process.executableURL = watchdogURL
            process.standardInput = command
            process.standardOutput = response
            process.standardError = FileHandle.nullDevice
            guard fcntl(command.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
                throw ProcessActionError.watchdogUnavailable
            }
            try process.run()
            try command.fileHandleForReading.close()
            try response.fileHandleForWriting.close()
            try withUnsafeBytes(of: &request) { try command.fileHandleForWriting.write(contentsOf: Data($0)) }
            try expect(82) // READY
            try authorize() // fresh settings, foreground, identity and inactivity after startup
            try command.fileHandleForWriting.write(contentsOf: Data([65])) // ARM
            try expect(65) // ARMED before watchdog-owned STOP
            try expect(83) // STOP succeeded
        } catch {
            closeControl() // EOF orders recovery even if STOP succeeded but its reply was lost
            throw error
        }
    }

    deinit { closeControl() }

    private func expect(_ code: UInt8) throws {
        var descriptor = pollfd(fd: response.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var ready: Int32
        repeat { ready = poll(&descriptor, 1, 2000) } while ready < 0 && errno == EINTR
        guard ready > 0, descriptor.revents & Int16(POLLIN) != 0,
              let data = try response.fileHandleForReading.read(upToCount: 1), data == Data([code]) else {
            throw ProcessActionError.watchdogProtocol
        }
    }

    func finish(requestResume: Bool) throws {
        if requestResume && process.isRunning {
            try? command.fileHandleForWriting.write(contentsOf: Data([82]))
        }
        closeControl()
        do { try expect(67) } // confirmed CONT from watchdog
        catch {
            // A dead/malfunctioning watchdog must not prevent the controller's
            // best-effort recovery. C rechecks owner/start/path immediately.
            var raw = try identity.cIdentity()
            let status = eg_resume_process(&raw)
            if status == EG_RESOURCE_IDENTITY_CHANGED || status == EG_RESOURCE_WRONG_OWNER {
                throw ProcessActionError.identityChanged
            }
            guard status == EG_RESOURCE_OK else {
                if kill(identity.pid, 0) != 0 && errno == ESRCH { throw ProcessActionError.targetExited }
                throw ProcessActionError.resumeFailed
            }
        }
    }

    private func closeControl() {
        guard !closed else { return }
        closed = true
        try? command.fileHandleForWriting.close()
    }
}

final class ProcessActionController {
    static let priorityWarning = "Lower this app's priority to niceness 10? Restoring normal priority may require relaunching the app. This does not guarantee lower energy use."
    private let watchdogURL: URL
    private var leases: [Int32: ResumeLease] = [:]
    private var consumedConfirmations: [UUID: UInt64] = [:]
    var onEvent: ((DesktopEvent) throws -> Void)?
    var activeCount: Int { leases.count }
    var activeIdentities: [ProcessIdentity] { leases.values.map(\.identity) }

    init(watchdogURL: URL? = nil) {
        self.watchdogURL = watchdogURL ?? Bundle.main.executableURL!.deletingLastPathComponent()
            .appendingPathComponent("EcoGuardWatchdog")
    }

    private func event(_ app: ApplicationObservation, action: DesktopEvent.Action,
                       status: DesktopEvent.Status, reason: String, before: Int32? = nil, after: Int32? = nil,
                       pauseMinutes: Int? = nil) throws {
        guard let bundle = app.sample.bundleIdentifier else { return }
        try onEvent?(DesktopEvent(timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000),
            identity: app.sample.identity, bundleIdentifier: bundle, action: action,
            status: status, reason: reason, beforeNiceness: before, afterNiceness: after, pauseMinutes: pauseMinutes))
    }

    func lowerPriority(_ app: ApplicationObservation, acknowledged: Bool,
                       context: () throws -> ActionContext) throws {
        guard acknowledged else { throw ProcessActionError.confirmationRequired }
        try context().validate(expected: app)
        guard leases[app.sample.identity.pid] == nil else { throw ProcessActionError.alreadyLeased }
        try event(app, action: .lowerPriority, status: .attempted, reason: "userRequested")
        do {
            try context().validate(expected: app)
            var raw = try app.sample.identity.cIdentity()
            var before: Int32 = 0, after: Int32 = 0, error: Int32 = 0
            let status = eg_lower_priority(&raw, &before, &after, &error)
            guard status == EG_RESOURCE_OK else { throw ProcessActionError.systemCall(error == 0 ? Int32(status.rawValue) : error) }
            try event(app, action: .lowerPriority, status: .succeeded, reason: "userRequested", before: before, after: after)
        } catch {
            try? event(app, action: .lowerPriority, status: .failed, reason: String(describing: error))
            throw error
        }
    }

    func suspend(_ app: ApplicationObservation, confirmation: SuspensionConfirmation?,
                 context: () throws -> ActionContext) throws {
        guard let confirmation else { throw ProcessActionError.confirmationRequired }
        let now = eg_continuous_nanoseconds()
        consumedConfirmations = consumedConfirmations.filter { now >= $0.value && now - $0.value <= 30_000_000_000 }
        try confirmation.validate(expected: app.sample.identity, now: now)
        guard consumedConfirmations[confirmation.nonce] == nil,
              consumedConfirmations.count < 256 else { throw ProcessActionError.staleConfirmation }
        consumedConfirmations[confirmation.nonce] = now
        try context().validate(expected: app)
        guard leases.count < 16, leases[app.sample.identity.pid] == nil else { throw ProcessActionError.alreadyLeased }
        try event(app, action: .suspend, status: .attempted, reason: "userConfirmed", pauseMinutes: confirmation.durationMinutes)
        do {
            let lease = try ResumeLease(identity: app.sample.identity, bundleIdentifier: app.sample.bundleIdentifier!,
                watchdogURL: watchdogURL, durationMilliseconds: UInt32(confirmation.durationMinutes) * 60_000) {
                    try confirmation.validate(expected: app.sample.identity, now: eg_continuous_nanoseconds())
                    try context().validate(expected: app)
                }
            leases[app.sample.identity.pid] = lease
            do { try event(app, action: .suspend, status: .succeeded, reason: "userConfirmed", pauseMinutes: confirmation.durationMinutes) }
            catch {
                // Keep an unconfirmed recovery lease available to Resume all.
                if (try? lease.finish(requestResume: true)) != nil {
                    leases.removeValue(forKey: app.sample.identity.pid)
                }
                throw error
            }
        } catch {
            try? event(app, action: .suspend, status: .failed, reason: String(describing: error), pauseMinutes: confirmation.durationMinutes)
            throw error
        }
    }

    func resume(where matches: (ProcessIdentity, String) -> Bool = { _, _ in true }, reason: String) throws {
        var failure: Error?
        for (pid, lease) in leases.filter({ matches($0.value.identity, $0.value.bundleIdentifier) }) {
            do {
                try onEvent?(DesktopEvent(timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000),
                    identity: lease.identity, bundleIdentifier: lease.bundleIdentifier, action: .resume,
                    status: .attempted, reason: reason))
            } catch { failure = error } // Recovery continues even if storage is unavailable.
            do {
                try lease.finish(requestResume: lease.isRunning)
                leases.removeValue(forKey: pid)
                try onEvent?(DesktopEvent(timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000),
                    identity: lease.identity, bundleIdentifier: lease.bundleIdentifier, action: .resume,
                    status: .succeeded, reason: reason))
            } catch {
                if let actionError = error as? ProcessActionError,
                   actionError == .identityChanged || actionError == .targetExited {
                    leases.removeValue(forKey: pid) // Never retry against a replacement process.
                }
                failure = error
                try? onEvent?(DesktopEvent(timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000),
                    identity: lease.identity, bundleIdentifier: lease.bundleIdentifier, action: .resume,
                    status: .failed, reason: String(describing: error)))
            }
        }
        if let failure { throw failure }
    }

    func collectFinished() throws {
        let finished = Set(leases.filter { !$0.value.isRunning }.keys)
        try resume(where: { identity, _ in finished.contains(identity.pid) }, reason: "watchdogCompleted")
    }
}
