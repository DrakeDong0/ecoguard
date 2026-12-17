import AppKit

// Main-thread monitoring never initiates process actions automatically.
public final class ApplicationMonitor {
    public private(set) var state: DesktopState
    public private(set) var warning: String?
    public private(set) var decisions: [(ApplicationObservation, ApplicationDecision)] = []
    public private(set) var applications: [ApplicationObservation] = []
    public var onChange: (() -> Void)?
    private let store: DesktopStore
    private let workspace: NSWorkspace
    private let sampler = ProcessSampler()
    private var activity = ApplicationActivityTracker()
    private var recommendationGate = RecommendationGate()
    private var previous: [Int32: ProcessSample] = [:]
    private var comparisonBaselines: [Int32: ProcessSample] = [:]
    private var comparisonCheckpoints: [UUID: ProcessSample] = [:]
    private var completedCPUIntervals: [Int32: ProcessSample] = [:]
    private var timer: Timer?
    private var quitTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var sessionAvailable = true
    private let actions = ProcessActionController()
    private let quitting = ApplicationQuitController()
    public var activeSuspensionCount: Int { actions.activeCount }
    public var activeSuspensions: [ProcessIdentity] { actions.activeIdentities }
    public var pendingQuits: [ProcessIdentity] { quitting.pendingIdentities }
    public var recentlyQuitApplications: [RecentlyQuitApplication] { quitting.recentlyQuit }
    public var quitStatus: String? { quitting.statusMessage }
    public var applicationRows: [DesktopApplicationRow] {
        DesktopApplicationRow.make(applications: applications, decisions: decisions,
            preferences: state.preferences, userID: getuid(), ownPID: getpid())
    }
    public static let lowerPriorityWarning = ProcessActionController.priorityWarning

    public init(store: DesktopStore = DesktopStore(), workspace: NSWorkspace = .shared) {
        self.store = store; self.workspace = workspace
        let loaded = store.load()
        state = loaded.state; warning = loaded.warning
        state.updateComparisons { $0.invalidate("Monitoring restarted before the after reading.") }
        actions.onEvent = { [weak self] event in try self?.record(event) }
        quitting.onEvent = { [weak self] event in try self?.record(event) }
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
        quitTimer?.invalidate(); quitTimer = nil
        quitting.reset()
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
        if enabled { warning = nil }
        state = updated; resetObservations(); tick()
    }

    public func setIdleMinutes(_ minutes: Int) throws {
        precondition(Thread.isMainThread)
        try resumeAll(reason: "settingsChanged")
        var updated = state
        updated.preferences.idleMinutes = minutes
        try store.save(updated)
        state = updated; resetObservations(); tick()
    }

    public func setEnrolled(_ enrolled: Bool, application: ApplicationObservation) throws {
        precondition(Thread.isMainThread)
        guard let id = application.sample.bundleIdentifier,
              !enrolled || ApplicationPolicy.enrollmentDecision(application, userID: getuid(), ownPID: getpid()) == nil else {
            throw DesktopStoreError.invalidState
        }
        if enrolled {
            let fresh = try liveObservation(for: application)
            guard ApplicationPolicy.enrollmentDecision(fresh, userID: getuid(), ownPID: getpid()) == nil else {
                throw DesktopStoreError.invalidState
            }
        }
        if !enrolled { try actions.resume(where: { _, bundle in bundle == id }, reason: "unenrolled") }
        var updated = state
        updated.preferences.enrolledBundleIDs.removeAll { $0 == id }
        if enrolled { updated.preferences.enrolledBundleIDs.append(id) }
        try store.save(updated)
        state = updated; resetObservations(); tick()
    }

    public func setProtected(_ protected: Bool, bundleID: String) throws {
        precondition(Thread.isMainThread)
        if protected { try actions.resume(where: { _, bundle in bundle == bundleID }, reason: "protected") }
        var updated = state
        updated.preferences.protectedBundleIDs.removeAll { $0 == bundleID }
        if protected { updated.preferences.protectedBundleIDs.append(bundleID) }
        try store.save(updated)
        state = updated; resetObservations(); tick()
    }

    public func unenroll(bundleID: String) throws {
        precondition(Thread.isMainThread)
        try actions.resume(where: { _, bundle in bundle == bundleID }, reason: "unenrolled")
        var updated = state
        updated.preferences.enrolledBundleIDs.removeAll { $0 == bundleID }
        try store.save(updated)
        state = updated; resetObservations(); tick()
    }

    // User-requested refresh remains available while periodic monitoring is paused.
    public func refreshApplications() {
        precondition(Thread.isMainThread)
        if state.preferences.enabled { tick() }
        else { applications = observeApplications(); onChange?() }
    }

    public func exportJSON() throws -> Data {
        precondition(Thread.isMainThread)
        return try state.exportJSON()
    }

    public func resetLocalData(_ scope: DesktopResetScope) throws {
        precondition(Thread.isMainThread)
        try resumeAll(reason: "localReset")
        let updated = state.reset(scope)
        try store.save(updated)
        state = updated; warning = nil
        quitTimer?.invalidate(); quitTimer = nil
        quitting.reset()
        activity = ApplicationActivityTracker(); recommendationGate = RecommendationGate()
        resetObservations()
        // Keep a full reset empty and paused until an explicit resume or refresh.
        if scope == .all { applications = [] }
        onChange?()
    }

    public func nextRecommendation() -> ApplicationObservation? {
        precondition(Thread.isMainThread)
        let now = DispatchTime.now().uptimeNanoseconds
        guard state.preferences.enabled, sessionAvailable, recommendationGate.permits(now: now) else { return nil }
        return RecommendationSelection.select(decisions: decisions, now: now,
            lastActive: { activity.lastActive(for: $0) }, lastRecommendation: { activity.lastRecommendation(for: $0) },
            excluded: actions.activeIdentities + quitting.pendingIdentities)
    }

    public func validateRecommendation(_ app: ApplicationObservation) throws {
        precondition(Thread.isMainThread)
        guard !actions.activeIdentities.contains(app.sample.identity) else { throw ProcessActionError.alreadyLeased }
        guard !quitting.pendingIdentities.contains(app.sample.identity) else { throw ApplicationQuitError.alreadyRequested }
        try actionContext(for: app).validate(expected: app)
    }

    // Call only once the panel is visible, or when its Dismiss control is used.
    public func recordRecommendation(_ app: ApplicationObservation, dismissed: Bool = false) throws {
        precondition(Thread.isMainThread)
        guard let bundle = app.sample.bundleIdentifier else { throw DesktopStoreError.invalidState }
        try record(DesktopEvent(timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000),
            identity: app.sample.identity, bundleIdentifier: bundle, action: dismissed ? .dismissed : .recommendation,
            status: .succeeded, reason: dismissed ? "userDismissed" : "idleResourceUse"))
        let now = DispatchTime.now().uptimeNanoseconds
        activity.recordRecommendation(for: bundle, now: now)
        if !dismissed { recommendationGate.record(now: now) }
    }

    public func showApplication(_ app: ApplicationObservation) throws {
        precondition(Thread.isMainThread)
        _ = try liveObservation(for: app)
        try actions.resume(where: { identity, _ in identity == app.sample.identity }, reason: "showApplication")
        guard let running = NSRunningApplication(processIdentifier: app.sample.identity.pid),
              running.activate(options: [.activateIgnoringOtherApps]) else { throw ResourceReadError.unavailable }
    }

    private func resetObservations() {
        state.updateComparisons { $0.invalidate("Observation interrupted before the after reading.") }
        comparisonBaselines = [:]; comparisonCheckpoints = [:]; completedCPUIntervals = [:]
        activity.resetActivity(); previous = [:]; decisions = []; onChange?()
    }

    public func resumeAll(reason: String = "userRequested") throws {
        precondition(Thread.isMainThread)
        try actions.resume(reason: reason)
        onChange?()
    }

    public func resumeApplication(_ identity: ProcessIdentity) throws {
        precondition(Thread.isMainThread)
        try actions.resume(where: { target, _ in target == identity }, reason: "userRequested")
        onChange?()
    }

    public func lowerPriority(_ app: ApplicationObservation, acknowledged: Bool) throws {
        precondition(Thread.isMainThread)
        guard !pendingQuits.contains(app.sample.identity) else { throw ApplicationQuitError.alreadyRequested }
        do { try actions.lowerPriority(app, acknowledged: acknowledged) { try self.actionContext(for: app) } }
        catch { recover { try actions.resume(reason: "actionFailed") }; throw error }
        onChange?()
    }

    public func suspend(_ app: ApplicationObservation, confirmation: SuspensionConfirmation?) throws {
        precondition(Thread.isMainThread)
        guard !pendingQuits.contains(app.sample.identity) else { throw ApplicationQuitError.alreadyRequested }
        do { try actions.suspend(app, confirmation: confirmation) { try self.actionContext(for: app) } }
        catch { recover { try actions.resume(reason: "actionFailed") }; throw error }
        onChange?()
    }

    public func quitUnusedApplication(_ app: ApplicationObservation, confirmation: QuitConfirmation?) throws {
        precondition(Thread.isMainThread)
        try quitting.request(app, confirmation: confirmation,
            suspended: activeSuspensions.contains(app.sample.identity)) { try self.actionContext(for: app) }
        if quitTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.checkQuitRequests() }
            timer.tolerance = 0.2
            RunLoop.main.add(timer, forMode: .common)
            quitTimer = timer
        }
        checkQuitRequests()
    }

    private func checkQuitRequests() {
        recover { try quitting.collectFinished() }
        if quitting.pendingIdentities.isEmpty { quitTimer?.invalidate(); quitTimer = nil }
        onChange?()
    }

    public func reopenQuitApplication(_ app: RecentlyQuitApplication, completion: @escaping (Error?) -> Void) throws {
        precondition(Thread.isMainThread)
        let url = try quitting.reopenURL(for: app.id)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        workspace.openApplication(at: url, configuration: configuration) { [weak self] running, error in
            DispatchQueue.main.async {
                if let error { completion(error); return }
                guard running != nil else { completion(ApplicationQuitError.reopenUnavailable); return }
                self?.quitting.didReopen(app.id)
                self?.refreshApplications()
                completion(nil)
            }
        }
    }

    private func liveObservation(for app: ApplicationObservation) throws -> ApplicationObservation {
        let pid = app.sample.identity.pid
        guard let running = NSRunningApplication(processIdentifier: pid),
              !running.isTerminated, running.activationPolicy == .regular else {
            throw ProcessActionError.ineligible(.unknownIdentity)
        }
        let sample = try sampler.sample(pid: pid, expectedIdentity: app.sample.identity, previous: previous[pid])
        guard running.executableURL?.standardizedFileURL.resolvingSymlinksInPath().path == sample.identity.executablePath,
              running.bundleIdentifier == sample.bundleIdentifier,
              sample.bundleIdentifier == app.sample.bundleIdentifier else { throw ProcessActionError.identityChanged }
        let observation = ApplicationObservation(sample: sample,
            bundlePath: running.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path, isRegular: true)
        guard observation.bundlePath == app.bundlePath else { throw ProcessActionError.identityChanged }
        return observation
    }

    private func actionContext(for app: ApplicationObservation) throws -> ActionContext {
        guard sessionAvailable else { throw ProcessActionError.ineligible(.foregroundUnknown) }
        let live = try liveObservation(for: app)
        let observation = live.withRecentResourceEvidence(previous[live.sample.identity.pid], now: DispatchTime.now().uptimeNanoseconds)
        return ActionContext(application: observation, preferences: state.preferences, foreground: foregroundIdentity(),
            lastActive: activity.lastActive(for: observation.sample.identity), now: DispatchTime.now().uptimeNanoseconds)
    }

    private func record(_ event: DesktopEvent) throws {
        var updated = state
        updated.append(events: [event])
        recordComparison(event, in: &updated)
        do { try store.save(updated); state = updated }
        catch {
            warning = "EcoGuard could not save an action event. Monitoring is paused. (\(error))"
            state.preferences.enabled = false; resetObservations()
            throw error
        }
    }

    private func recordComparison(_ event: DesktopEvent, in updated: inout DesktopState) {
        let pid = event.identity.pid
        if event.action == .quit && event.status == .attempted {
            updated.updateComparisons {
                if $0.identity == event.identity { $0.invalidate("Quit requested before the after reading. Process exit is not a zero-RSS sample.") }
            }
            comparisonBaselines.removeValue(forKey: pid)
            comparisonCheckpoints = comparisonCheckpoints.filter { entry in
                updated.comparisons.contains { $0.id == entry.key && $0.isPending }
            }
        }
        if event.action == .resume && event.status == .attempted {
            updated.updateComparisons {
                if $0.identity == event.identity && $0.action == .suspend {
                    $0.invalidate("App resumed before a complete after interval was observed.")
                }
            }
        }
        guard [.lowerPriority, .suspend].contains(event.action) else { return }
        if event.status == .attempted {
            updated.updateComparisons {
                if $0.identity == event.identity { $0.invalidate("Another action began before the after reading.") }
            }
            comparisonBaselines.removeValue(forKey: pid)
            if let sample = try? sampler.sample(pid: pid, expectedIdentity: event.identity, previous: previous[pid]),
               sample.bundleIdentifier == event.bundleIdentifier {
                comparisonBaselines[pid] = SavingsComparison.beforeReading(current: sample,
                    previous: previous[pid], recent: completedCPUIntervals[pid])
            }
        } else if event.status == .succeeded {
            let before = comparisonBaselines.removeValue(forKey: pid)
            let checkpoint = try? sampler.sample(pid: pid, expectedIdentity: event.identity)
            let reason: String? = before == nil || checkpoint?.bundleIdentifier != event.bundleIdentifier
                ? "A matching before reading or after checkpoint was unavailable." : nil
            let comparison = SavingsComparison(event: event, before: before, unavailableReason: reason)
            updated.append(comparison: comparison)
            if comparison.isPending, let checkpoint { comparisonCheckpoints[comparison.id] = checkpoint }
        } else if event.status == .failed {
            comparisonBaselines.removeValue(forKey: pid)
        }
        let pending = Set(updated.comparisons.filter(\.isPending).map(\.id))
        comparisonCheckpoints = comparisonCheckpoints.filter { pending.contains($0.key) }
    }

    private func completeComparisons(with apps: [ApplicationObservation]) {
        state.updateComparisons { comparison in
            guard comparison.isPending, let checkpoint = comparisonCheckpoints[comparison.id] else { return }
            guard let sample = apps.first(where: { $0.sample.identity == comparison.identity })?.sample else {
                comparison.invalidate("The original app process is no longer observable."); return
            }
            // Opening the menu can request an early tick. Wait for five seconds.
            if sample.monotonicNanoseconds >= checkpoint.monotonicNanoseconds,
               sample.monotonicNanoseconds - checkpoint.monotonicNanoseconds < 5_000_000_000 { return }
            comparison.complete(after: sample, checkpoint: checkpoint)
        }
        let pending = Set(state.comparisons.filter(\.isPending).map(\.id))
        comparisonCheckpoints = comparisonCheckpoints.filter { pending.contains($0.key) }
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
        let apps = observeApplications()
        applications = apps
        completeComparisons(with: apps)
        for app in apps {
            if let earlier = previous[app.sample.identity.pid], SavingsComparison.validInterval(from: earlier, to: app.sample) {
                completedCPUIntervals[app.sample.identity.pid] = app.sample
            }
        }
        completedCPUIntervals = completedCPUIntervals.filter { entry in
            apps.contains { $0.sample.identity == entry.value.identity }
        }
        let front = foregroundIdentity()
        let now = DispatchTime.now().uptimeNanoseconds
        activity.observe(apps, foreground: front, now: now)
        decisions = apps.map { app in
            (app, ApplicationPolicy.evaluate(app, preferences: state.preferences, userID: getuid(), ownPID: getpid(),
                foreground: front, lastActive: activity.lastActive(for: app.sample.identity),
                lastRecommendation: app.sample.bundleIdentifier.flatMap { activity.lastRecommendation(for: $0) }, now: now))
        }
        previous = Dictionary(uniqueKeysWithValues: apps.map { ($0.sample.identity.pid, $0.sample) })
        state.append(samples: apps.map(\.sample))
        do { try store.save(state) }
        catch {
            warning = "EcoGuard could not save local observations. Monitoring is paused. (\(error))"
            state.preferences.enabled = false; resetObservations()
            recover { try actions.resume(reason: "storageFailed") }
        }
        onChange?()
    }

    private func observeApplications() -> [ApplicationObservation] {
        var apps: [ApplicationObservation] = []
        for running in workspace.runningApplications.filter({ $0.activationPolicy == .regular && !$0.isTerminated }).prefix(256) {
            guard let sample = try? sampler.sample(pid: running.processIdentifier, previous: previous[running.processIdentifier]) else { continue }
            // Cross-check Workspace metadata against the libproc main-executable identity.
            let executable = running.executableURL?.standardizedFileURL.resolvingSymlinksInPath().path
            let path = running.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path
            guard executable == sample.identity.executablePath, running.bundleIdentifier == sample.bundleIdentifier else { continue }
            apps.append(ApplicationObservation(sample: sample, bundlePath: path, isRegular: true))
        }
        return apps
    }
}
