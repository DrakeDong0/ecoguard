import AppKit
import EcoGuardCore
import EcoGuardUI
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var monitor: ApplicationMonitor?
    private var settings: SettingsWindowController?
    private var savings: SavingsWindowController?
    private let recommendation = RecommendationPanelController()
    private var recommendedApp: ApplicationObservation?
    private var interactionDepth = 0
    private var menuTracking = false
    private var presenting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "leaf", accessibilityDescription: "EcoGuard")
        let monitor = ApplicationMonitor(); self.monitor = monitor
        monitor.onChange = { [weak self] in self?.updateUI() }
        recommendation.onAction = { [weak self] action in
            guard let self, let app = self.recommendedApp else { return }
            self.perform(action, for: app)
        }
        let menu = NSMenu(); menu.delegate = self
        item.menu = menu; statusItem = item
        monitor.start()
    }

    private func updateUI() {
        guard let monitor else { return }
        statusItem?.button?.toolTip = monitor.warning ?? monitor.quitStatus ??
            (monitor.state.preferences.enabled ? "EcoGuard — observing enrolled apps" : "EcoGuard — monitoring paused")
        settings?.update(preferences: monitor.state.preferences, rows: monitor.applicationRows,
            warning: monitor.warning, activeSuspensions: monitor.activeSuspensionCount)
        savings?.update(comparisons: monitor.state.comparisons, monitoring: monitor.state.preferences.enabled,
            warning: monitor.warning, quitStatus: monitor.quitStatus)
        if let app = recommendedApp, (try? monitor.validateRecommendation(app)) == nil { hideRecommendation() }
        if let current = recommendedApp,
           let latest = monitor.applications.first(where: { $0.sample.identity == current.sample.identity }) {
            recommendedApp = latest
            recommendation.configure(application: latest, idleMinutes: monitor.state.preferences.idleMinutes)
        }
        guard !presenting, interactionDepth == 0, !menuTracking, settings?.window?.isVisible != true,
              savings?.window?.isVisible != true,
              recommendedApp == nil, let app = monitor.nextRecommendation() else { return }
        presenting = true; defer { presenting = false }
        do {
            try monitor.validateRecommendation(app)
            recommendedApp = app; recommendation.configure(application: app, idleMinutes: monitor.state.preferences.idleMinutes)
            recommendation.present(on: statusItem?.button?.window?.screen)
            guard recommendation.window?.isVisible == true else { hideRecommendation(); return }
            try monitor.recordRecommendation(app)
        } catch {
            hideRecommendation()
            statusItem?.button?.toolTip = monitor.warning ?? message(for: error)
        }
    }

    func menuWillOpen(_ menu: NSMenu) { menuTracking = true }
    func menuDidClose(_ menu: NSMenu) { menuTracking = false }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menuTracking = true
        monitor?.refreshApplications()
        menu.removeAllItems()
        guard let monitor else { return }
        menu.addItem(label("EcoGuard \(BuildInfo().version)"))
        menu.addItem(ActionMenuItem(monitor.state.preferences.enabled ? "Pause monitoring" : "Resume monitoring") { [weak self] in
            self?.interact { try monitor.setEnabled(!monitor.state.preferences.enabled) }
        })
        menu.addItem(ActionMenuItem("Settings…", key: ",") { [weak self] in self?.openSettings() })
        menu.addItem(ActionMenuItem("Savings dashboard…") { [weak self] in self?.openSavings() })
        if monitor.quitStatus != nil {
            menu.addItem(ActionMenuItem("Quit request status…") { [weak self] in self?.openSavings() })
        }
        if monitor.warning != nil { menu.addItem(label("Local data warning — see Settings")) }
        menu.addItem(.separator())
        menu.addItem(label("Recommendation candidates: \(monitor.decisions.filter { $0.1 == .candidate }.count)"))
        let review = ActionMenuItem("Review recommendation…") { [weak self] in
            guard let self, let app = self.recommendedApp else { return }
            guard (try? monitor.validateRecommendation(app)) != nil else { self.hideRecommendation(); return }
            self.recommendation.present(on: self.statusItem?.button?.window?.screen, keyboardRequested: true)
        }
        review.isEnabled = recommendedApp != nil; menu.addItem(review)
        let apps = NSMenuItem(title: "Applications (\(monitor.applicationRows.count))", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(); appMenu.autoenablesItems = false
        for row in monitor.applicationRows { appMenu.addItem(applicationItem(row)) }
        if appMenu.items.isEmpty { appMenu.addItem(label("No observable applications")) }
        apps.submenu = appMenu; menu.addItem(apps)
        let suspended = NSMenuItem(title: "Suspended apps (\(monitor.activeSuspensionCount))", action: nil, keyEquivalent: "")
        let leases = NSMenu()
        for identity in monitor.activeSuspensions {
            let name = monitor.applications.first { $0.sample.identity == identity }?.displayName ?? "PID \(identity.pid)"
            leases.addItem(ActionMenuItem("Resume \(name)") { [weak self] in self?.interact { try monitor.resumeApplication(identity) } })
        }
        if leases.items.isEmpty { leases.addItem(label("No active suspension leases")) }
        suspended.submenu = leases; menu.addItem(suspended)
        menu.addItem(ActionMenuItem("Resume all") { [weak self] in self?.interact { try monitor.resumeAll() } })
        if !monitor.pendingQuits.isEmpty { menu.addItem(label("Quit requests waiting for exit: \(monitor.pendingQuits.count)")) }
        if !monitor.recentlyQuitApplications.isEmpty {
            let recent = NSMenuItem(title: "Recently quit apps", action: nil, keyEquivalent: "")
            let reopen = NSMenu(); reopen.autoenablesItems = false
            for app in monitor.recentlyQuitApplications {
                reopen.addItem(ActionMenuItem("Reopen \(app.name)") { [weak self] in self?.reopen(app) })
            }
            recent.submenu = reopen; menu.addItem(recent)
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Export local data…") { [weak self] in self?.exportData() })
        menu.addItem(ActionMenuItem("Reset local data…") { [weak self] in self?.resetData() })
        menu.addItem(label("CPU/RSS: main process · Network/power: system"))
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("About EcoGuard…") { [weak self] in self?.showAbout() })
        menu.addItem(ActionMenuItem("Quit EcoGuard", key: "q") { NSApp.terminate(nil) })
        menu.autoenablesItems = false
    }

    private func applicationItem(_ row: DesktopApplicationRow) -> NSMenuItem {
        let item = NSMenuItem(title: row.name, action: nil, keyEquivalent: "")
        let submenu = NSMenu(); submenu.autoenablesItems = false
        submenu.addItem(label(row.resources)); submenu.addItem(label(row.bundleIdentifier))
        let enroll = ActionMenuItem(row.enrolled ? "Unenroll app" : "Enroll for recommendations") { [weak self] in
            self?.setEnrollment(row, enrolled: !row.enrolled)
        }
        enroll.isEnabled = row.enrolled || row.canEnroll; submenu.addItem(enroll)
        submenu.addItem(ActionMenuItem(row.protected ? "Remove explicit protection" : "Protect app") { [weak self] in
            self?.interact { try self?.monitor?.setProtected(!row.protected, bundleID: row.bundleIdentifier) }
        })
        if let app = row.application {
            submenu.addItem(ActionMenuItem("Show app") { [weak self] in self?.perform(.showApplication, for: app) })
            let lower = ActionMenuItem("Lower priority…") { [weak self] in self?.perform(.lowerPriority, for: app) }
            let suspend = ActionMenuItem("Pause…") { [weak self] in self?.perform(.suspend(minutes: 1), for: app) }
            let quit = ActionMenuItem("Quit unused app…") { [weak self] in self?.perform(.quit, for: app) }
            lower.isEnabled = (row.decision == .candidate || row.decision == .cooldown) &&
                monitor?.activeSuspensions.contains(app.sample.identity) != true &&
                monitor?.pendingQuits.contains(app.sample.identity) != true
            suspend.isEnabled = lower.isEnabled
            quit.isEnabled = lower.isEnabled
            submenu.addItem(lower); submenu.addItem(suspend); submenu.addItem(quit)
            if !row.canEnroll { submenu.addItem(label("Built-in safety protection applies")) }
        }
        item.submenu = submenu; return item
    }

    private func openSavings() {
        hideRecommendation()
        interactionDepth += 1; defer { interactionDepth -= 1 }
        if savings == nil {
            let controller = SavingsWindowController(); savings = controller
            controller.onRefresh = { [weak self] in self?.monitor?.refreshApplications() }
            controller.onExport = { [weak self] in self?.exportData() }
        }
        monitor?.refreshApplications(); updateUI()
        NSApp.activate(ignoringOtherApps: true); savings?.showWindow(nil); savings?.window?.makeKeyAndOrderFront(nil)
    }

    private func openSettings() {
        hideRecommendation()
        interactionDepth += 1; defer { interactionDepth -= 1 }
        if settings == nil {
            let controller = SettingsWindowController(); settings = controller
            controller.onEnabled = { [weak self] enabled in self?.interact { try self?.monitor?.setEnabled(enabled) } }
            controller.onIdleMinutes = { [weak self] minutes in self?.interact {
                try self?.monitor?.setIdleMinutes(minutes); self?.settings?.showFeedback("Inactivity threshold saved. Fresh observation grace has started.")
            } }
            controller.onEnrollment = { [weak self] row, enabled in self?.setEnrollment(row, enrolled: enabled) }
            controller.onProtection = { [weak self] id, enabled in self?.interact { try self?.monitor?.setProtected(enabled, bundleID: id) } }
            controller.onRefresh = { [weak self] in self?.monitor?.refreshApplications() }
            controller.onExport = { [weak self] in self?.exportData() }
            controller.onReset = { [weak self] in self?.resetData() }
        }
        monitor?.refreshApplications(); updateUI()
        NSApp.activate(ignoringOtherApps: true); settings?.showWindow(nil); settings?.window?.makeKeyAndOrderFront(nil)
    }

    private func setEnrollment(_ row: DesktopApplicationRow, enrolled: Bool) {
        interact {
            if enrolled, let app = row.application { try monitor?.setEnrolled(true, application: app) }
            else { try monitor?.unenroll(bundleID: row.bundleIdentifier) }
        }
    }

    private func perform(_ action: RecommendationAction, for app: ApplicationObservation) {
        hideRecommendation()
        interact {
            guard let monitor else { return }
            switch action {
            case .lowerPriority:
                guard confirm("Lower priority for \(app.displayName)?", detail: ApplicationMonitor.lowerPriorityWarning, button: "Lower priority") else { return }
                try monitor.lowerPriority(app, acknowledged: true)
            case .suspend(let minutes):
                guard let duration = confirmPause(app.displayName, minutes: minutes) else { return }
                try monitor.suspend(app, confirmation: SuspensionConfirmation(identity: app.sample.identity, durationMinutes: duration))
            case .quit:
                let confirmation = QuitConfirmation(identity: app.sample.identity)
                guard confirm("Quit \(app.displayName)?", detail: QuitConfirmation.warning, button: "Quit app") else { return }
                try monitor.quitUnusedApplication(app, confirmation: confirmation)
            case .showApplication: try monitor.showApplication(app)
            case .protect:
                guard let id = app.sample.bundleIdentifier else { return }
                try monitor.setProtected(true, bundleID: id)
            case .dismiss: try monitor.recordRecommendation(app, dismissed: true)
            }
        }
    }

    private func hideRecommendation() { recommendation.hide(); recommendedApp = nil }

    private func reopen(_ app: RecentlyQuitApplication) {
        interact {
            try monitor?.reopenQuitApplication(app) { [weak self] error in
                if let error { self?.interact { throw error } }
            }
        }
    }

    private func exportData() {
        interact {
            let picker = NSSavePanel()
            picker.title = "Export EcoGuard local data"; picker.nameFieldStringValue = "EcoGuard-native.json"
            picker.allowedContentTypes = [.json]
            picker.message = "Includes local preferences, app identifiers, executable paths, main-process samples, action history and before/after comparisons. No page content or typed text."
            NSApp.activate(ignoringOtherApps: true)
            guard picker.runModal() == .OK, let url = picker.url, let data = try monitor?.exportJSON() else { return }
            try data.write(to: url, options: .atomic)
            settings?.showFeedback("Export saved to \(url.lastPathComponent).")
        }
    }

    private func resetData() {
        hideRecommendation()
        interact {
            let alert = NSAlert(); alert.messageText = "Reset EcoGuard local data?"
            alert.informativeText = "Clear history removes native event history and savings comparisons and keeps preferences and samples. Reset all removes native preferences, enrollment, protection, samples and history, restores the 30-minute threshold and leaves monitoring paused. Both resume EcoGuard suspension leases first and clear recent quit controls. Quit requests already sent to other apps cannot be withdrawn. The browser extension and previous export files are unaffected."
            alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Clear history"); alert.addButton(withTitle: "Reset all and pause")
            NSApp.activate(ignoringOtherApps: true)
            let result = alert.runModal()
            guard result == .alertSecondButtonReturn || result == .alertThirdButtonReturn else { return }
            try monitor?.resetLocalData(result == .alertSecondButtonReturn ? .history : .all)
            settings?.showFeedback(result == .alertSecondButtonReturn ? "Native history cleared." : "Native data reset. Monitoring is paused.")
        }
    }

    private func confirm(_ title: String, detail: String, button: String) -> Bool {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = detail
        alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: button)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func confirmPause(_ appName: String, minutes: Int) -> Int? {
        let alert = NSAlert(); alert.messageText = "Pause \(appName)?"
        let duration = PauseDurationControl(minutes: minutes)
        alert.accessoryView = duration
        alert.addButton(withTitle: "Cancel")
        let pause = alert.addButton(withTitle: "Pause")
        func update(_ minutes: Int) {
            alert.informativeText = SuspensionConfirmation.warning(durationMinutes: minutes)
            pause.title = "Pause for \(minutes) \(minutes == 1 ? "minute" : "minutes")"
        }
        update(duration.minutes)
        duration.onChange = { update($0) }
        defer { duration.onChange = nil }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn ? duration.minutes : nil
    }

    private func interact(_ work: () throws -> Void) {
        hideRecommendation()
        interactionDepth += 1; defer { interactionDepth -= 1; updateUI() }
        do { try work() }
        catch {
            let detail = message(for: error)
            settings?.showFeedback(detail, error: true)
            let alert = NSAlert(); alert.messageText = "EcoGuard could not complete this action"
            alert.informativeText = detail; NSApp.activate(ignoringOtherApps: true); alert.runModal()
        }
    }

    private func message(for error: Error) -> String {
        if let quit = error as? ApplicationQuitError {
            switch quit {
            case .confirmationRequired, .staleConfirmation: return "Review the selected app and confirm Quit again. The confirmation expired or belongs to another process."
            case .alreadyRequested: return "A quit request is already waiting for an app to exit. Check the app's save dialog or Quit request status."
            case .suspended: return "Resume this app before requesting a normal quit so it can respond and save its work."
            case .requestRejected: return "macOS did not accept the normal quit request. The app remains running; EcoGuard will not force quit it."
            case .reopenUnavailable: return "The original application bundle is missing or changed. Reopen the app yourself from Finder."
            }
        }
        if let action = error as? ProcessActionError {
            switch action {
            case .ineligible: return "The app is no longer eligible. It may be active, protected, recently used or below the resource threshold. Refresh the apps and review its state."
            case .confirmationRequired, .staleConfirmation: return "This confirmation has expired or belongs to another process. Review the app and confirm again."
            case .identityChanged, .targetExited: return "The original app process has exited or changed. Refresh the apps before trying again."
            case .alreadyLeased: return "This app already has a suspension lease, or the lease limit has been reached. Use Resume all."
            case .watchdogUnavailable, .watchdogProtocol: return "The independent resume watchdog could not be armed. EcoGuard refused the pause. Rebuild or reinstall the complete app bundle."
            case .resumeFailed: return "EcoGuard could not confirm recovery. Try Resume all again; an intact watchdog also attempts recovery on its deadline."
            case .systemCall(let code): return "macOS refused the priority change (code \(code)). No elevated privileges are requested."
            }
        }
        return "The operation failed: \(error). Local data or the selected file may be unavailable."
    }

    private func label(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: ""); item.isEnabled = false; return item
    }
    private func showAbout() {
        interact {
            let alert = NSAlert(); alert.messageText = "EcoGuard \(BuildInfo().version)"
            alert.informativeText = "Local resource management for explicitly enrolled apps. Monitoring checks about every 15 seconds; routine behavior only recommends. Priority changes, pauses and normal quit requests require approval. Pauses are adjustable from 1 to 30 minutes, with an independent resume watchdog. Quit requests allow app-owned save prompts and never force quit. CPU/RSS cover main processes; network/power are system observations. No telemetry or server."
            alert.addButton(withTitle: "OK"); NSApp.activate(ignoringOtherApps: true); alert.runModal()
        }
    }
    func applicationWillTerminate(_ notification: Notification) { hideRecommendation(); monitor?.stop() }
}
