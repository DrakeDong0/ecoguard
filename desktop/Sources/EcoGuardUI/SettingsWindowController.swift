import AppKit
import EcoGuardCore

public final class SettingsWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    public var onEnabled: ((Bool) -> Void)?
    public var onIdleMinutes: ((Int) -> Void)?
    public var onEnrollment: ((DesktopApplicationRow, Bool) -> Void)?
    public var onProtection: ((String, Bool) -> Void)?
    public var onExport: (() -> Void)?
    public var onReset: (() -> Void)?
    public var onRefresh: (() -> Void)?
    private var rows: [DesktopApplicationRow] = []
    private let table = NSTableView()
    private let enabled = NSButton(checkboxWithTitle: "Monitor enrolled applications", target: nil, action: nil)
    private let idle = NSTextField(string: "30")
    private let notice = text("", size: 12, color: .secondaryLabelColor)
    private let feedback = text("", size: 12, color: .secondaryLabelColor)
    private var lastIdleMinutes: Int?

    public init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "EcoGuard Settings"
        window.minSize = NSSize(width: 720, height: 660)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        enabled.target = self; enabled.action = #selector(toggleEnabled)
        idle.alignment = .right; idle.setAccessibilityLabel("Inactivity threshold in minutes")
        idle.widthAnchor.constraint(equalToConstant: 64).isActive = true
        let save = ActionButton("Save") { [weak self] in self?.saveIdle() }
        let timing = stack([text("Recommend after"), idle, text("minutes of inactivity (1–1440)"), save], vertical: false)
        let title = text("Choose which apps EcoGuard may recommend", size: 19, bold: true)
        let explanation = text("Enrollment enables recommendations. Lower priority, a 1–30 minute pause and Quit unused app always require your approval.", color: .secondaryLabelColor)
        table.dataSource = self; table.delegate = self; table.rowHeight = 46
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for (id, title, width) in [("app", "Application", 274.0), ("enrolled", "Enrolled", 72.0),
                                   ("protected", "Protected", 82.0), ("resources", "Main process", 230.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title; column.width = width; column.minWidth = width
            table.addTableColumn(column)
        }
        table.setAccessibilityLabel("Running and saved application rules")
        let scroll = NSScrollView(); scroll.documentView = table
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 230).isActive = true
        let refresh = ActionButton("Refresh apps") { [weak self] in self?.onRefresh?() }
        let listHeader = stack([text("Applications", bold: true), refresh], vertical: false)
        let scopes = text("CPU is % of one core. RSS is resident memory in MiB. Both cover the main process only. Network and power readings are system-level observations.", size: 11, color: .secondaryLabelColor)
        let export = ActionButton("Export local data…") { [weak self] in self?.onExport?() }
        let reset = ActionButton("Reset local data…") { [weak self] in self?.onReset?() }
        let content = stack([title, explanation, enabled, timing, notice, listHeader, scroll, scopes,
                             stack([export, reset], vertical: false), feedback], spacing: 12)
        guard let root = window.contentView else { return }
        pin(content, to: root)
        for view in [title, explanation, notice, scroll, scopes, feedback] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func update(preferences: DesktopPreferences, rows: [DesktopApplicationRow], warning: String?, activeSuspensions: Int) {
        self.rows = rows
        enabled.state = preferences.enabled ? .on : .off
        // Periodic observations must not replace an unsaved threshold edit.
        if lastIdleMinutes != preferences.idleMinutes {
            idle.stringValue = String(preferences.idleMinutes); lastIdleMinutes = preferences.idleMinutes
        }
        notice.stringValue = warning ?? "\(rows.count) running or saved apps · \(activeSuspensions) active leases. \(preferences.enabled ? "Monitoring is on." : "Monitoring is paused; use Refresh apps for a new snapshot.") Built-in protections always apply."
        notice.textColor = warning == nil ? .secondaryLabelColor : .systemOrange
        table.reloadData()
    }

    public func showFeedback(_ message: String, error: Bool = false) {
        feedback.stringValue = message; feedback.textColor = error ? .systemRed : .secondaryLabelColor
    }
    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let model = rows[row]
        switch tableColumn?.identifier.rawValue {
        case "app":
            let name = text(model.name, size: 12, bold: true)
            name.maximumNumberOfLines = 1; name.lineBreakMode = .byTruncatingTail
            let id = text(model.bundleIdentifier, size: 10, color: .secondaryLabelColor)
            id.maximumNumberOfLines = 1; id.lineBreakMode = .byTruncatingMiddle
            let view = stack([name, id], spacing: 2); view.toolTip = model.bundleIdentifier
            return view
        case "enrolled", "protected":
            let enrollment = tableColumn?.identifier.rawValue == "enrolled"
            let button = ActionButton("") { [weak self] in
                if enrollment { self?.onEnrollment?(model, !model.enrolled) }
                else { self?.onProtection?(model.bundleIdentifier, !model.protected) }
            }
            button.setButtonType(.switch)
            button.state = (enrollment ? model.enrolled : model.protected) ? .on : .off
            button.isEnabled = !enrollment || model.canEnroll || model.enrolled
            button.setAccessibilityLabel("\(enrollment ? "Enroll" : "Protect") \(model.name)")
            button.toolTip = enrollment && !model.canEnroll ? "Enrollment requires a running eligible app. System apps and critical tools remain protected." : nil
            return button
        default:
            let label = text(model.resources, size: 11, color: .secondaryLabelColor)
            label.maximumNumberOfLines = 1; label.lineBreakMode = .byTruncatingTail
            label.toolTip = model.decision?.rawValue ?? "Not currently observed"
            return label
        }
    }
    @objc private func toggleEnabled() { onEnabled?(enabled.state == .on) }
    private func saveIdle() {
        guard let minutes = Int(idle.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)), (1...1440).contains(minutes) else {
            showFeedback("Enter a whole number from 1 to 1440 minutes.", error: true); return
        }
        onIdleMinutes?(minutes)
    }
}
