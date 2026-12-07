import AppKit
import EcoGuardCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var monitor: ApplicationMonitor?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "leaf", accessibilityDescription: "EcoGuard")
        item.button?.toolTip = "EcoGuard — read-only application monitoring"

        let monitor = ApplicationMonitor()
        self.monitor = monitor
        monitor.onChange = { [weak self, weak monitor] in
            self?.statusItem?.button?.toolTip = monitor?.warning ??
                (monitor?.state.preferences.enabled == true ? "EcoGuard — observing applications" : "EcoGuard — monitoring paused")
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu; statusItem = item
        monitor.start()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(label("EcoGuard \(BuildInfo().version)"))
        if let monitor {
            menu.addItem(label("Observed applications: \(monitor.decisions.count)"))
            menu.addItem(label("Recommendation candidates: \(monitor.decisions.filter { $0.1 == .candidate }.count)"))
            let toggle = NSMenuItem(title: monitor.state.preferences.enabled ? "Pause monitoring" : "Resume monitoring",
                                    action: #selector(toggleMonitoring), keyEquivalent: "")
            toggle.target = self; menu.addItem(toggle)
            if let warning = monitor.warning {
                let item = label("Local data warning — see About EcoGuard")
                item.toolTip = warning; menu.addItem(item)
            }
        }
        menu.addItem(label("Active suspension leases: \(monitor?.activeSuspensionCount ?? 0)"))
        let resume = NSMenuItem(title: "Resume all", action: #selector(resumeAll), keyEquivalent: "")
        resume.target = self; menu.addItem(resume)
        menu.addItem(label("Action controls arrive with enrollment settings"))
        menu.addItem(.separator())
        let about = NSMenuItem(title: "About EcoGuard…", action: #selector(showAbout), keyEquivalent: "")
        about.target = self; menu.addItem(about)
        let quit = NSMenuItem(title: "Quit EcoGuard", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self; menu.addItem(quit)
    }

    private func label(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "EcoGuard \(BuildInfo().version)"
        alert.informativeText = "EcoGuard observes regular user applications every 15 seconds and tracks foreground activity. Local observations and events are bounded to 1000 each. Guarded priority and suspension APIs with independent recovery are ready. Enrollment controls, recommendation panels and action buttons arrive in chunk 10. Resume all remains available in the menu. CPU/RSS describe main processes; network and power readings from --sample are system observations."
        if let warning = monitor?.warning { alert.informativeText += "\n\n" + warning }
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func toggleMonitoring() {
        guard let monitor else { return }
        do { try monitor.setEnabled(!monitor.state.preferences.enabled) }
        catch {
            let alert = NSAlert()
            alert.messageText = "Could not save monitoring preference"
            alert.informativeText = String(describing: error)
            alert.runModal()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { monitor?.stop() }

    @objc private func resumeAll() {
        do { try monitor?.resumeAll() }
        catch {
            let alert = NSAlert()
            alert.messageText = "Could not confirm all resumes"
            alert.informativeText = String(describing: error)
            alert.runModal()
        }
    }

    @objc private func quitApp() { NSApp.terminate(nil) }
}
