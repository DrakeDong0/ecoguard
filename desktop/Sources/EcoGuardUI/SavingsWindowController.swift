import AppKit
import EcoGuardCore

public final class SavingsWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    public var onRefresh: (() -> Void)?
    public var onExport: (() -> Void)?
    private var rows: [SavingsComparison] = []
    private let table = NSTableView()
    private let cpuValue = text("—", size: 26, bold: true)
    private let memoryValue = text("—", size: 26, bold: true)
    private let countValue = text("0", size: 26, bold: true)
    private let cpuDetail = text("No paired CPU readings", size: 11, color: .secondaryLabelColor)
    private let memoryDetail = text("No paired memory readings", size: 11, color: .secondaryLabelColor)
    private let countDetail = text("No actions recorded", size: 11, color: .secondaryLabelColor)
    private let notice = text("", size: 12, color: .secondaryLabelColor)
    private let empty = text("No comparisons yet. Enroll an app in Settings, then approve a recommendation to begin.", color: .secondaryLabelColor)

    public init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "EcoGuard Savings"
        window.minSize = NSSize(width: 860, height: 600); window.isReleasedWhenClosed = false
        super.init(window: window)

        let title = text("Savings dashboard", size: 24, bold: true)
        let subtitle = text("Before and after your approved actions", size: 14, color: .secondaryLabelColor)
        let cards = stack([
            card("Average CPU reduction", value: cpuValue, detail: cpuDetail),
            card("Average memory reduction", value: memoryValue, detail: memoryDetail),
            card("Completed comparisons", value: countValue, detail: countDetail)
        ], vertical: false, spacing: 14)
        cards.distribution = .fillEqually
        let scope = text("Observed main-process changes, averaged across retained comparisons. CPU is % of one core; CPU reduction is in percentage points (pp). RSS is resident memory. Increases remain included. These observations do not establish energy savings or battery-life gains; pausing an app retains its memory.", size: 12, color: .secondaryLabelColor)

        table.dataSource = self; table.delegate = self; table.rowHeight = 68
        table.style = .plain
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        for (id, title, width) in [("app", "Application / action", 210.0), ("cpu", "CPU before → after", 140.0),
                                   ("cpuChange", "CPU reduction", 110.0), ("memory", "RSS before → after", 150.0),
                                   ("memoryChange", "RSS reduction", 115.0), ("status", "Observation", 210.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title; column.width = width; column.minWidth = width
            table.addTableColumn(column)
        }
        table.setAccessibilityLabel("Before and after resource comparisons")
        let scroll = NSScrollView(); scroll.documentView = table
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        let refresh = ActionButton("Refresh observations") { [weak self] in self?.onRefresh?() }
        let export = ActionButton("Export local data…") { [weak self] in self?.onExport?() }
        let method = text("Before: latest 5–30 second CPU interval at the action. After: first complete 5–30 second interval following success. Missing or interrupted readings show as unavailable. Newest 200 actions are retained; Clear history also clears comparisons.", size: 11, color: .secondaryLabelColor)
        let content = stack([title, subtitle, cards, scope, notice, empty, scroll,
                             stack([refresh, export], vertical: false), method], spacing: 12)
        guard let root = window.contentView else { return }
        pin(content, to: root)
        for view in [cards, scope, notice, empty, scroll, method] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func card(_ title: String, value: NSTextField, detail: NSTextField) -> NSView {
        let box = NSBox(); box.boxType = .custom; box.borderWidth = 1
        box.cornerRadius = 10; box.borderColor = .separatorColor; box.fillColor = .controlBackgroundColor
        let content = stack([text(title, size: 12, color: .secondaryLabelColor), value, detail], spacing: 8)
        pin(content, to: box, inset: 16)
        return box
    }

    public func update(comparisons: [SavingsComparison], monitoring: Bool, warning: String?, quitStatus: String? = nil) {
        rows = comparisons.reversed()
        let summary = SavingsSummary(comparisons: comparisons)
        cpuValue.stringValue = reduction(summary.meanCPUReduction, unit: "pp")
        memoryValue.stringValue = reduction(summary.meanMemoryReductionMiB, unit: "MiB")
        cpuDetail.stringValue = "\(summary.cpuPairCount) paired CPU readings"
        memoryDetail.stringValue = "\(summary.memoryPairCount) paired memory readings"
        countValue.stringValue = String(summary.completedCount)
        countDetail.stringValue = "\(summary.pendingCount) waiting · \(comparisons.count - summary.completedCount - summary.pendingCount) unavailable"
        empty.isHidden = !comparisons.isEmpty
        notice.stringValue = warning ?? quitStatus ?? (monitoring
            ? "Monitoring is on. After readings normally arrive on the next 15-second observation."
            : "Monitoring is paused. Retained comparisons remain available; resume monitoring to measure new actions.")
        notice.textColor = warning == nil ? .secondaryLabelColor : .systemOrange
        table.reloadData()
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let model = rows[row]
        if tableColumn?.identifier.rawValue == "app" {
            let name = text(model.appName, size: 12, bold: true)
            name.maximumNumberOfLines = 1; name.lineBreakMode = .byTruncatingTail
            let date = Date(timeIntervalSince1970: Double(model.timestampMilliseconds) / 1000)
            let view = stack([name, text(model.actionTitle, size: 11),
                              text(date.formatted(date: .abbreviated, time: .shortened), size: 10, color: .secondaryLabelColor)], spacing: 2)
            view.toolTip = model.bundleIdentifier; return view
        }
        let value: String
        switch tableColumn?.identifier.rawValue {
        case "cpu": value = "\(number(model.before?.cpuPercentOfOneCore)) → \(number(model.after?.cpuPercentOfOneCore)) %"
        case "cpuChange": value = reduction(model.cpuReduction, unit: "pp")
        case "memory": value = "\(number(model.before.map { Double($0.residentBytes) / 1_048_576 })) → \(number(model.after.map { Double($0.residentBytes) / 1_048_576 })) MiB"
        case "memoryChange": value = reduction(model.memoryReductionMiB, unit: "MiB")
        default: value = model.unavailableReason ?? (model.isPending ? "Waiting for after reading…" : "Observed · main process")
        }
        let label = text(value, size: 11, color: .secondaryLabelColor)
        label.maximumNumberOfLines = 3; label.lineBreakMode = .byWordWrapping
        label.preferredMaxLayoutWidth = tableColumn?.width ?? 200
        label.toolTip = value
        return label
    }

    private func number(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "—" }
    private func reduction(_ value: Double?, unit: String) -> String {
        guard let value else { return "—" }
        if abs(value) < 0.05 { return "0.0 \(unit)" }
        return "\(number(abs(value))) \(unit) \(value >= 0 ? "lower" : "higher")"
    }
}
