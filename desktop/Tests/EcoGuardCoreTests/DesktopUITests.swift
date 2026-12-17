import AppKit
import CResource
import Darwin
import XCTest
@testable import EcoGuardCore
@testable import EcoGuardUI

final class DesktopUITests: XCTestCase {
    private func observation() throws -> ApplicationObservation {
        var raw = EGProcessIdentity(); raw.pid = 123; raw.uid = getuid(); raw.start_seconds = 1
        let path = "/Applications/Research Workload.app/Contents/MacOS/Workload"
        withUnsafeMutableBytes(of: &raw.executable_path) { destination in
            for (index, byte) in path.utf8CString.enumerated() { destination[index] = UInt8(bitPattern: byte) }
        }
        return ApplicationObservation(sample: ProcessSample(timestampMilliseconds: 1, monotonicNanoseconds: 1,
            identity: try ProcessIdentity(raw), bundleIdentifier: "org.example.ResearchWorkload",
            userCPUNanoseconds: 0, systemCPUNanoseconds: 0, residentBytes: 256 * 1_048_576, cpuPercentOfOneCore: 3.2),
            bundlePath: "/Applications/Research Workload.app", isRegular: true)
    }
    private func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
    private func snapshot(_ root: NSView, name: String) throws {
        let appearance = try XCTUnwrap(NSAppearance(named: .aqua))
        root.window?.appearance = appearance
        root.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        appearance.performAsCurrentDrawingAppearance {
            // A content-view cache excludes NSWindow's opaque background.
            if !(root is NSVisualEffectView) {
                root.wantsLayer = true; root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            }
            root.cacheDisplay(in: root.bounds, to: rep)
        }
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let directory = project.appendingPathComponent("build/desktop-ui")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name + ".png"))
        XCTAssertGreaterThan(data.count, 1000)
    }
    private func assertControlsFit(_ view: NSView, in root: NSView, file: StaticString = #filePath, line: UInt = #line) {
        if view is NSScrollView { return } // Table cells are intentionally clipped by the viewport.
        if view is NSControl, !view.isHidden {
            let frame = view.convert(view.bounds, to: root)
            XCTAssertTrue(root.bounds.insetBy(dx: -1, dy: -1).contains(frame), "Control outside content: \(view) \(frame)", file: file, line: line)
        }
        for child in view.subviews { assertControlsFit(child, in: root, file: file, line: line) }
    }
    func testSettingsSnapshotAndUnsavedThresholdSurvivesObservationRefresh() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController()
        let app = try observation()
        let preferences = DesktopPreferences()
        let rows = DesktopApplicationRow.make(applications: [app], decisions: [(app, .idle)],
            preferences: preferences, userID: getuid(), ownPID: 999)
        controller.update(preferences: preferences, rows: rows, warning: nil, activeSuspensions: 0)
        let root = try XCTUnwrap(controller.window?.contentView)
        let field = try XCTUnwrap(descendants(root).compactMap { $0 as? NSTextField }.first { $0.isEditable })
        field.stringValue = "45"
        controller.update(preferences: preferences, rows: rows, warning: nil, activeSuspensions: 0)
        XCTAssertEqual(field.stringValue, "45")
        try snapshot(root, name: "settings")
        assertControlsFit(root, in: root)
        XCTAssertFalse(try XCTUnwrap(controller.window).isVisible)
        controller.close()
    }
    func testSettingsRejectsInvalidThresholdAndRoutesCheckboxToSnapshotIdentity() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController(); let app = try observation()
        let preferences = DesktopPreferences()
        let rows = DesktopApplicationRow.make(applications: [app], decisions: [], preferences: preferences, userID: getuid(), ownPID: 999)
        controller.update(preferences: preferences, rows: rows, warning: nil, activeSuspensions: 0)
        let root = try XCTUnwrap(controller.window?.contentView)
        let field = try XCTUnwrap(descendants(root).compactMap { $0 as? NSTextField }.first { $0.isEditable })
        let save = try XCTUnwrap(descendants(root).compactMap { $0 as? NSButton }.first { $0.title == "Save" })
        var saved: Int?; controller.onIdleMinutes = { saved = $0 }
        field.stringValue = "0"; save.performClick(nil); XCTAssertNil(saved)
        field.stringValue = "5.5"; save.performClick(nil); XCTAssertNil(saved)
        field.stringValue = "45"; save.performClick(nil); XCTAssertEqual(saved, 45)
        let table = try XCTUnwrap(descendants(root).compactMap { $0 as? NSTableView }.first)
        let column = try XCTUnwrap(table.tableColumns.first { $0.identifier.rawValue == "enrolled" })
        let button = try XCTUnwrap(controller.tableView(table, viewFor: column, row: 0) as? NSButton)
        var target: ProcessIdentity?
        controller.onEnrollment = { row, enrolled in target = row.application?.sample.identity; XCTAssertTrue(enrolled) }
        button.performClick(nil); XCTAssertEqual(target, app.sample.identity)
        controller.close()
    }
    func testRecommendationSnapshotAndAllActionsAreExplicitButtons() throws {
        _ = NSApplication.shared
        let controller = RecommendationPanelController(); controller.configure(application: try observation())
        let panel = try XCTUnwrap(controller.window as? NSPanel)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel)); XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.becomesKeyOnlyIfNeeded); XCTAssertFalse(panel.isVisible)
        let root = try XCTUnwrap(panel.contentView)
        try snapshot(root, name: "recommendation")
        assertControlsFit(root, in: root)
        let buttons = descendants(root).compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count, 6)
        var actions: [RecommendationAction] = []; controller.onAction = { actions.append($0) }
        for button in buttons { button.performClick(nil) }
        XCTAssertEqual(actions.count, 6)
        XCTAssertEqual(actions.filter { if case .quit = $0 { return true }; return false }.count, 1)
        XCTAssertEqual(buttons.filter { $0.keyEquivalent == "\u{1b}" }.count, 1)
        controller.hide(); XCTAssertFalse(panel.isVisible)
    }
    func testPauseSliderRangeAndRecommendationSelection() throws {
        _ = NSApplication.shared
        let controller = RecommendationPanelController(); controller.configure(application: try observation())
        let root = try XCTUnwrap(controller.window?.contentView)
        let slider = try XCTUnwrap(descendants(root).compactMap { $0 as? NSSlider }.first)
        XCTAssertEqual(slider.minValue, 1); XCTAssertEqual(slider.maxValue, 30)
        XCTAssertEqual(slider.integerValue, 1); XCTAssertTrue(slider.allowsTickMarkValuesOnly)
        let pause = try XCTUnwrap(descendants(root).compactMap { $0 as? NSButton }.first { $0.title.hasPrefix("Pause for") })
        var selected: Int?
        controller.onAction = { if case .suspend(let minutes) = $0 { selected = minutes } }
        slider.doubleValue = 15
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(slider.action), to: slider.target, from: slider))
        XCTAssertEqual(pause.title, "Pause for 15 minutes…")
        pause.performClick(nil); XCTAssertEqual(selected, 15)
        slider.doubleValue = 30
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(slider.action), to: slider.target, from: slider))
        pause.performClick(nil); XCTAssertEqual(selected, 30)
        try snapshot(root, name: "recommendation-30-minutes")
        assertControlsFit(root, in: root)
        let duration = PauseDurationControl()
        duration.minutes = 0; XCTAssertEqual(duration.minutes, 1)
        duration.minutes = 31; XCTAssertEqual(duration.minutes, 30)
        controller.close()
    }
    func testActionMenuItemInvokesOnlyWhenSelected() throws {
        _ = NSApplication.shared
        let item = ActionMenuItem("Resume all") {}
        var calls = 0
        let selected = ActionMenuItem("Test") { calls += 1 }
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(selected.action), to: selected.target, from: selected))
        XCTAssertEqual(calls, 1); XCTAssertEqual(item.title, "Resume all")
    }

    func testSavingsDashboardEmptyAndPopulatedLayoutsAndCallbacks() throws {
        _ = NSApplication.shared
        let controller = SavingsWindowController()
        let root = try XCTUnwrap(controller.window?.contentView)
        controller.update(comparisons: [], monitoring: false, warning: nil)
        try snapshot(root, name: "savings-empty")
        assertControlsFit(root, in: root)
        let fixtures = SavingsTests()
        var complete = try fixtures.comparison()
        complete.complete(after: try fixtures.sample(seconds: 115), checkpoint: try fixtures.sample())
        let pending = try fixtures.comparison()
        var unavailable = try fixtures.comparison(); unavailable.invalidate("App resumed before the after reading.")
        controller.update(comparisons: [complete, pending, unavailable], monitoring: true, warning: nil)
        let table = try XCTUnwrap(descendants(root).compactMap { $0 as? NSTableView }.first)
        XCTAssertEqual(controller.numberOfRows(in: table), 3)
        let status = try XCTUnwrap(table.tableColumns.first { $0.identifier.rawValue == "status" })
        XCTAssertTrue((controller.tableView(table, viewFor: status, row: 0) as? NSTextField)?.stringValue.contains("resumed") == true)
        let cpu = try XCTUnwrap(table.tableColumns.first { $0.identifier.rawValue == "cpuChange" })
        XCTAssertEqual((controller.tableView(table, viewFor: cpu, row: 2) as? NSTextField)?.stringValue, "20.0 pp lower")
        try snapshot(root, name: "savings")
        assertControlsFit(root, in: root)
        var refreshed = 0, exported = 0
        controller.onRefresh = { refreshed += 1 }; controller.onExport = { exported += 1 }
        let buttons = descendants(root).compactMap { $0 as? NSButton }
        buttons.first { $0.title == "Refresh observations" }?.performClick(nil)
        buttons.first { $0.title == "Export local data…" }?.performClick(nil)
        XCTAssertEqual(refreshed, 1); XCTAssertEqual(exported, 1)
        try XCTUnwrap(controller.window).setContentSize(NSSize(width: 860, height: 600))
        controller.update(comparisons: [complete], monitoring: true, warning: "Local data warning")
        try snapshot(root, name: "savings-small")
        assertControlsFit(root, in: root)
        XCTAssertFalse(try XCTUnwrap(controller.window).isVisible)
        let quitStatus = "Quit requested for Workload. Check the app for a save or confirmation dialog."
        controller.update(comparisons: [complete], monitoring: false, warning: nil, quitStatus: quitStatus)
        XCTAssertTrue(descendants(root).compactMap { $0 as? NSTextField }.contains { $0.stringValue == quitStatus })
        try snapshot(root, name: "savings-quit-status")
        assertControlsFit(root, in: root)
        controller.close()
    }
}
