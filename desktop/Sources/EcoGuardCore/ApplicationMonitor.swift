import AppKit

// Main-thread monitoring never initiates process actions automatically.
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
    private let actions = ProcessActionController()
    public var activeSuspensionCount: Int { actions.activeCount }
    public static let lowerPriorityWarning = ProcessActionController.priorityWarning

    public init(store: DesktopStore = DesktopStore(), workspace: NSWorkspace = .shared) {
        self.store = store; self.workspace = workspace
        let loaded = store.load()
        state = loaded.state; warning = loaded.warning
        actions.onEvent = { [weak self] event in try self?.record(event) }
    }

    public func start() {
        precondition(Thread.isMainThread)
        guard timer == nil else { return }
        let center = workspace.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.state.preferences.enabled {
                self.activity.activate(self.foregroundIdentity(), now: DispatchTime.now().uptimeNanoseconds)
            }
            let front = self.foregroundIdentity()
            self.recover { try self.actions.resume(where: { identity, _ in
                front == nil || identity.pid == front?.pid
            }, reason: "foregroundActivation") }
            // Invalidate candidate snapshots immediately; the next tick obtains fresh resources.
            self.decisions = []; self.onChange?()
        })
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.recover { try self.actions.resume(reason: "sessionInactive") }
                self.sessionAvailable = false; self.resetObservations()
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
        recover { try actions.resume(reason: "normalQuit") }
        resetObservations()
    }

    public func setEnabled(_ enabled: Bool) throws {
        precondition(Thread.isMainThread)
        if !enabled { try resumeAll(reason: "monitoringPaused") }
        var updated = state
        updated.preferences.enabled = enabled
        try store.save(updated)
        state = updated; resetObservations(); tick()
    }

    public func setIdleMinutes(_ minutes: Int) throws {
        precondition(Thread.isMainThread)
        try resumeAll(reason: "settingsChanged")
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
        if !enrolled { try actions.resume(where: { _, bundle in bundle == id }, reason: "unenrolled") }
        var updated = state
        updated.preferences.enrolledBundleIDs.removeAll { $0 == id }
        if enrolled { updated.preferences.enrolledBundleIDs.append(id) }
        try store.save(updated)
        state = updated; resetObservations()
    }

    public func setProtected(_ protected: Bool, bundleID: String) throws {
        precondition(Thread.isMainThread)
        if protected { try actions.resume(where: { _, bundle in bundle == bundleID }, reason: "protected") }
        var updated = state
        updated.preferences.protectedBundleIDs.removeAll { $0 == bundleID }
        if protected { updated.preferences.protectedBundleIDs.append(bundleID) }
        try store.save(updated)
        state = updated; resetObservations()
    }

    private func resetObservations() {
        activity.resetActivity(); previous = [:]; decisions = []; onChange?()
    }

    public func resumeAll(reason: String = "userRequested") throws {
        precondition(Thread.isMainThread)
        try actions.resume(reason: reason)
        onChange?()
    }

    public func lowerPriority(_ app: ApplicationObservation, acknowledged: Bool) throws {
        precondition(Thread.isMainThread)
        do { try actions.lowerPriority(app, acknowledged: acknowledged) { try self.actionContext(for: app) } }
        catch { recover { try actions.resume(reason: "actionFailed") }; throw error }
        onChange?()
    }

    public func suspend(_ app: ApplicationObservation, confirmation: SuspensionConfirmation?) throws {
        precondition(Thread.isMainThread)
        do { try actions.suspend(app, confirmation: confirmation) { try self.actionContext(for: app) } }
        catch { recover { try actions.resume(reason: "actionFailed") }; throw error }
        onChange?()
    }

    private func actionContext(for app: ApplicationObservation) throws -> ActionContext {
        let pid = app.sample.identity.pid
        guard sessionAvailable, let running = NSRunningApplication(processIdentifier: pid),
              !running.isTerminated, running.activationPolicy == .regular else {
            throw ProcessActionError.ineligible(.unknownIdentity)
        }
        let sample = try sampler.sample(pid: pid, expectedIdentity: app.sample.identity, previous: previous[pid])
        guard running.executableURL?.standardizedFileURL.resolvingSymlinksInPath().path == sample.identity.executablePath,
              running.bundleIdentifier == sample.bundleIdentifier else { throw ProcessActionError.identityChanged }
        let observation = ApplicationObservation(sample: sample,
            bundlePath: running.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path, isRegular: true)
        return ActionContext(application: observation, preferences: state.preferences, foreground: foregroundIdentity(),
            lastActive: activity.lastActive(for: sample.identity), now: DispatchTime.now().uptimeNanoseconds)
    }

    private func record(_ event: DesktopEvent) throws {
        var updated = state
        updated.append(events: [event])
        do { try store.save(updated); state = updated }
        catch {
            warning = "EcoGuard could not save an action event. Monitoring is paused. (\(error))"
            state.preferences.enabled = false; resetObservations()
            throw error
        }
    }

    private func recover(_ operation: () throws -> Void) {
        do { try operation() }
        catch { warning = "EcoGuard recovery needs attention: \(error)"; onChange?() }
    }

    private func foregroundIdentity() -> ProcessIdentity? {
        guard sessionAvailable, let front = workspace.frontmostApplication, !front.isTerminated,
              let sample = try? sampler.sample(pid: front.processIdentifier) else { return nil }
        return sample.identity
    }

    private func tick() {
        precondition(Thread.isMainThread)
        recover { try actions.collectFinished() }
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
            recover { try actions.resume(reason: "storageFailed") }
        }
        onChange?()
    }
}
