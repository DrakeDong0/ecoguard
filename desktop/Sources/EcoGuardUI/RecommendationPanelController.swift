import AppKit
import EcoGuardCore

public enum RecommendationAction { case lowerPriority, suspend(minutes: Int), quit, showApplication, protect, dismiss }

private final class RecommendationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

public final class RecommendationPanelController: NSWindowController {
    public var onAction: ((RecommendationAction) -> Void)?
    private let heading = text("", size: 19, bold: true)
    private let detail = text("", color: .secondaryLabelColor)
    private let reason = text("", size: 12, color: .secondaryLabelColor)
    private let pauseDuration = PauseDurationControl()
    private var expiry: Timer?

    public init() {
        let panel = RecommendationPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 380),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "EcoGuard recommendation"; panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true; panel.level = .floating; panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        super.init(window: panel)
        let eyebrow = text("ECOGUARD · BACKGROUND APP", size: 10, color: .secondaryLabelColor, bold: true)
        let lower = ActionButton("Lower priority…") { [weak self] in self?.onAction?(.lowerPriority) }
        let suspend = ActionButton("Pause for 1 minute…") { [weak self] in
            guard let self else { return }
            self.onAction?(.suspend(minutes: self.pauseDuration.minutes))
        }
        pauseDuration.onChange = { [weak suspend] minutes in
            let title = "Pause for \(minutes) \(minutes == 1 ? "minute" : "minutes")…"
            suspend?.title = title; suspend?.setAccessibilityLabel(title)
        }
        let show = ActionButton("Show app") { [weak self] in self?.onAction?(.showApplication) }
        let quit = ActionButton("Quit unused app…") { [weak self] in self?.onAction?(.quit) }
        let protect = ActionButton("Protect app") { [weak self] in self?.onAction?(.protect) }
        let dismiss = ActionButton("Dismiss for 30 minutes") { [weak self] in self?.onAction?(.dismiss) }
        dismiss.keyEquivalent = "\u{1b}"
        panel.initialFirstResponder = dismiss
        let content = stack([eyebrow, heading, detail, reason, pauseDuration,
            stack([lower, suspend], vertical: false), stack([quit, show, protect], vertical: false), dismiss], spacing: 12)
        let background = NSVisualEffectView()
        background.material = .popover; background.blendingMode = .behindWindow; background.state = .active
        panel.contentView = background; pin(content, to: background, inset: 22)
        for view in [heading, detail, reason] { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        pauseDuration.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func configure(application: ApplicationObservation, idleMinutes: Int = 30) {
        heading.stringValue = application.displayName
        heading.maximumNumberOfLines = 2; heading.lineBreakMode = .byTruncatingTail
        detail.stringValue = application.resourceDescription + " · main process"
        reason.stringValue = "Inactive for at least \(idleMinutes) \(idleMinutes == 1 ? "minute" : "minutes") and using resources. Review this enrolled app before choosing an action."
    }
    public func present(on screen: NSScreen?, keyboardRequested: Bool = false) {
        guard let window else { return }
        if let screen = screen ?? NSScreen.main {
            let frame = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: frame.maxX - window.frame.width - 24, y: frame.minY + 24))
        }
        if keyboardRequested { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
        else { window.orderFrontRegardless() }
        expiry?.invalidate()
        expiry = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in self?.onAction?(.dismiss) }
    }
    public func hide() { expiry?.invalidate(); expiry = nil; window?.orderOut(nil) }
    deinit { expiry?.invalidate() }
}
