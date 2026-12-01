import AppKit

// NSWorkspace notifications and the timer run on the main thread. No signals,
// priority changes, dialogs or recommendation panels are issued by this service.
public final class ApplicationMonitor {
    public private(set) var state: DesktopState
    public private(set) var warning: String?
    public private(set) var decisions: [(ApplicationObservation, ApplicationDecision)] = []
    public var onChange: (() -> Void)?
    private let store: DesktopStore
    private let workspace: NSWorkspace
    private let sampler = ProcessSampler()
    private var activity = ApplicationActivityTracker()
    private var previous: [Int32: ProcessSample] = [:]
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var sessionAvailable = true

    public init(store: DesktopStore = DesktopStore(), workspace: NSWorkspace = .shared) {
        self.store = store; self.workspace = workspace
        let loaded = store.load()
        state = loaded.state; warning = loaded.warning
    }

    public func start() {
        precondition(Thread.isMainThread)
        guard timer == nil else { return }
        let center = workspace.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            guard let self, self.state.preferences.enabled else { return }
            self.activity.activate(self.foregroundIdentity(), now: DispatchTime.now().uptimeNanoseconds)
            // Invalidate candidate snapshots immediately; the next tick obtains fresh resources.
            self.decisions = []; self.onChange?()
        })
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.sessionAvailable = false; self?.resetObservations()
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.sessionAvailable = true; self?.resetObservations()
            })
        }
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    public func stop() {
        precondition(Thread.isMainThread)
        timer?.invalidate(); timer = nil
        observers.forEach { workspace.notificationCenter.removeObserver($0) }; observers = []
        resetObservations()
    }

    public func setEnabled(_ enabled: Bool) throws {
        precondition(Thread.isMainThread)
        var updated = state
        updated.preferences.enabled = enabled
        try store.save(updated)
        state = updated; resetObservations(); tick()
    }

    public func setIdleMinutes(_ minutes: Int) throws {
        precondition(Thread.isMainThread)
        var updated = state
        updated.preferences.idleMinutes = minutes
        try store.save(updated)
        state = updated; resetObservations()
    }

    public func setEnrolled(_ enrolled: Bool, application: ApplicationObservation) throws {
        precondition(Thread.isMainThread)
        guard let id = application.sample.bundleIdentifier,
              !enrolled || ApplicationPolicy.enrollmentDecision(application, userID: getuid(), ownPID: getpid()) == nil else {
            throw DesktopStoreError.invalidState
        }
        var updated = state
        updated.preferences.enrolledBundleIDs.removeAll { $0 == id }
        if enrolled { updated.preferences.enrolledBundleIDs.append(id) }
        try store.save(updated)
        state = updated; resetObservations()
    }

    public func setProtected(_ protected: Bool, bundleID: String) throws {
        precondition(Thread.isMainThread)
        var updated = state
        updated.preferences.protectedBundleIDs.removeAll { $0 == bundleID }
        if protected { updated.preferences.protectedBundleIDs.append(bundleID) }
        try store.save(updated)
        state = updated; resetObservations()
    }

    private func resetObservations() {
        activity.resetActivity(); previous = [:]; decisions = []; onChange?()
    }

    private func foregroundIdentity() -> ProcessIdentity? {
        guard sessionAvailable, let front = workspace.frontmostApplication, !front.isTerminated,
              let sample = try? sampler.sample(pid: front.processIdentifier) else { return nil }
        return sample.identity
    }

    private func tick() {
        precondition(Thread.isMainThread)
        guard state.preferences.enabled, sessionAvailable else { resetObservations(); return }
        var apps: [ApplicationObservation] = []
        var next: [Int32: ProcessSample] = [:]
        for running in workspace.runningApplications.filter({ $0.activationPolicy == .regular && !$0.isTerminated }).prefix(256) {
            guard let sample = try? sampler.sample(pid: running.processIdentifier, previous: previous[running.processIdentifier]) else { continue }
            // Cross-check Workspace metadata against the libproc main-executable identity.
            let executable = running.executableURL?.standardizedFileURL.resolvingSymlinksInPath().path
            let path = running.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path
            guard executable == sample.identity.executablePath, running.bundleIdentifier == sample.bundleIdentifier else { continue }
            next[sample.identity.pid] = sample
            apps.append(ApplicationObservation(sample: sample, bundlePath: path, isRegular: true))
        }
        let front = foregroundIdentity()
        let now = DispatchTime.now().uptimeNanoseconds
        activity.observe(apps, foreground: front, now: now)
        decisions = apps.map { app in
            (app, ApplicationPolicy.evaluate(app, preferences: state.preferences, userID: getuid(), ownPID: getpid(),
                foreground: front, lastActive: activity.lastActive(for: app.sample.identity),
                lastRecommendation: app.sample.bundleIdentifier.flatMap { activity.lastRecommendation(for: $0) }, now: now))
        }
        previous = next
        state.append(samples: apps.map(\.sample))
        do { try store.save(state) }
        catch {
            warning = "EcoGuard could not save local observations. Monitoring is paused. (\(error))"
            state.preferences.enabled = false; resetObservations()
        }
        onChange?()
    }
}
