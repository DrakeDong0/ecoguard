import AppKit
import CResource

public enum ApplicationQuitError: Error, Equatable {
    case confirmationRequired, staleConfirmation, alreadyRequested, suspended, requestRejected, reopenUnavailable
}

public struct QuitConfirmation {
    public static let warning = "Ask this app to quit normally? It may ask you to save work, delay quitting or cancel the request. EcoGuard will not force quit it. Reopening may not restore every window or document."
    let identity: ProcessIdentity
    let issuedAt: UInt64
    let nonce = UUID()

    public init(identity: ProcessIdentity) {
        self.init(identity: identity, issuedAt: eg_continuous_nanoseconds())
    }
    init(identity: ProcessIdentity, issuedAt: UInt64) {
        self.identity = identity; self.issuedAt = issuedAt
    }
    func validate(expected: ProcessIdentity, now: UInt64) throws {
        guard identity == expected, now >= issuedAt, now - issuedAt <= 30_000_000_000 else {
            throw ApplicationQuitError.staleConfirmation
        }
    }
}

public struct RecentlyQuitApplication: Identifiable {
    public let id = UUID()
    public let name: String
    public let bundleIdentifier: String
    public let bundleURL: URL
}

// A retained NSRunningApplication tracks the original application instance after
// exit. An accepted terminate() request alone never counts as a successful quit.
struct ApplicationQuitTarget {
    let request: () throws -> Bool
    let hasTerminated: () -> Bool
}

final class ApplicationQuitController {
    private struct Pending {
        let application: ApplicationObservation
        let target: ApplicationQuitTarget
        let requestedAt: UInt64
    }
    static let verificationNanoseconds: UInt64 = 60_000_000_000
    private let now: () -> UInt64
    private let target: (ApplicationObservation) throws -> ApplicationQuitTarget
    private var pending: [Int32: Pending] = [:]
    private var consumed: [UUID: UInt64] = [:]
    private(set) var recentlyQuit: [RecentlyQuitApplication] = []
    private(set) var statusMessage: String?
    var onEvent: ((DesktopEvent) throws -> Void)?
    var pendingIdentities: [ProcessIdentity] { pending.values.map { $0.application.sample.identity } }

    init(now: @escaping () -> UInt64 = { eg_continuous_nanoseconds() },
         target: @escaping (ApplicationObservation) throws -> ApplicationQuitTarget = ApplicationQuitController.liveTarget) {
        self.now = now; self.target = target
    }

    static func liveTarget(_ app: ApplicationObservation) throws -> ApplicationQuitTarget {
        let expected = app.sample.identity
        guard let running = NSRunningApplication(processIdentifier: expected.pid) else {
            throw ProcessActionError.targetExited
        }
        func validate() throws {
            guard !running.isTerminated else { throw ProcessActionError.targetExited }
            let sample = try ProcessSampler().sample(pid: expected.pid, expectedIdentity: expected)
            guard running.activationPolicy == .regular, sample.bundleIdentifier == app.sample.bundleIdentifier,
                  running.bundleIdentifier == app.sample.bundleIdentifier,
                  running.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path == app.bundlePath,
                  running.executableURL?.standardizedFileURL.resolvingSymlinksInPath().path == expected.executablePath else {
                throw ProcessActionError.identityChanged
            }
        }
        try validate()
        return ApplicationQuitTarget(request: {
            try validate() // Re-read kernel identity immediately before sending a normal Quit request.
            return running.terminate()
        }, hasTerminated: { running.isTerminated })
    }

    private func event(_ app: ApplicationObservation, status: DesktopEvent.Status, reason: String) throws {
        guard let bundle = app.sample.bundleIdentifier else { throw DesktopStoreError.invalidState }
        try onEvent?(DesktopEvent(timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000),
            identity: app.sample.identity, bundleIdentifier: bundle, action: .quit, status: status, reason: reason))
    }

    func request(_ app: ApplicationObservation, confirmation: QuitConfirmation?, suspended: Bool,
                 context: () throws -> ActionContext) throws {
        guard let confirmation else { throw ApplicationQuitError.confirmationRequired }
        let current = now()
        consumed = consumed.filter { current >= $0.value && current - $0.value <= 30_000_000_000 }
        try confirmation.validate(expected: app.sample.identity, now: current)
        guard consumed[confirmation.nonce] == nil, consumed.count < 256 else { throw ApplicationQuitError.staleConfirmation }
        consumed[confirmation.nonce] = current
        try context().validate(expected: app)
        guard !suspended else { throw ApplicationQuitError.suspended }
        guard pending[app.sample.identity.pid] == nil, pending.count < 16 else { throw ApplicationQuitError.alreadyRequested }
        let running = try target(app)
        // Abort before requesting Quit if the attempted action cannot be recorded.
        try event(app, status: .attempted, reason: "userConfirmed")
        do {
            try confirmation.validate(expected: app.sample.identity, now: now())
            try context().validate(expected: app)
            guard try running.request() else { throw ApplicationQuitError.requestRejected }
            pending[app.sample.identity.pid] = Pending(application: app, target: running, requestedAt: now())
            statusMessage = "Quit requested for \(app.displayName). Check the app for a save or confirmation dialog."
        } catch {
            try? event(app, status: .failed, reason: String(describing: error))
            throw error
        }
    }

    // Called from the main run loop, including while routine monitoring is paused.
    func collectFinished() throws {
        let current = now()
        var failure: Error?
        for (pid, request) in Array(pending) {
            let app = request.application
            if request.target.hasTerminated() {
                pending.removeValue(forKey: pid)
                if let path = app.bundlePath, let bundle = app.sample.bundleIdentifier {
                    recentlyQuit.removeAll { $0.bundleURL.path == path }
                    recentlyQuit.insert(RecentlyQuitApplication(name: app.displayName,
                        bundleIdentifier: bundle, bundleURL: URL(fileURLWithPath: path)), at: 0)
                    recentlyQuit = Array(recentlyQuit.prefix(10))
                }
                statusMessage = "\(app.displayName) exited. Reopen it from Recently quit apps in the leaf menu. No RAM-freed estimate is inferred."
                do { try event(app, status: .succeeded, reason: "applicationExitObserved") }
                catch { failure = error }
            } else if current < request.requestedAt || current - request.requestedAt >= Self.verificationNanoseconds {
                pending.removeValue(forKey: pid)
                statusMessage = "Quit not confirmed for \(app.displayName). It is still running and may need a save response or have canceled. EcoGuard did not force quit it."
                do { try event(app, status: .failed, reason: "exitNotConfirmedWithin60Seconds") }
                catch { failure = error }
            }
        }
        if let failure { throw failure }
    }

    func reset() {
        pending = [:]; recentlyQuit = []; consumed = [:]; statusMessage = nil
    }

    func reopenURL(for id: UUID) throws -> URL {
        guard let app = recentlyQuit.first(where: { $0.id == id }),
              app.bundleURL.standardizedFileURL.resolvingSymlinksInPath() == app.bundleURL,
              let bundle = Bundle(url: app.bundleURL), bundle.bundleIdentifier == app.bundleIdentifier,
              let executable = bundle.executableURL,
              executable.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(app.bundleURL.path + "/Contents/MacOS/"),
              FileManager.default.isExecutableFile(atPath: executable.path) else { throw ApplicationQuitError.reopenUnavailable }
        return app.bundleURL
    }

    func didReopen(_ id: UUID) {
        guard recentlyQuit.contains(where: { $0.id == id }) else { return }
        recentlyQuit.removeAll { $0.id == id }
        statusMessage = "Application reopened. Saved windows and documents depend on the app's own restoration support."
    }
}
