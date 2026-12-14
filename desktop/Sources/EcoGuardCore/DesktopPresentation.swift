import Foundation

public struct DesktopApplicationRow {
    public let bundleIdentifier: String
    public let application: ApplicationObservation?
    public let enrolled: Bool
    public let protected: Bool
    public let canEnroll: Bool
    public let decision: ApplicationDecision?
    public var name: String { application?.displayName ?? bundleIdentifier }
    public var resources: String { application?.resourceDescription ?? "Not running" }

    public static func make(applications: [ApplicationObservation], decisions: [(ApplicationObservation, ApplicationDecision)],
                            preferences: DesktopPreferences, userID: UInt32, ownPID: Int32) -> [Self] {
        let grouped = Dictionary(grouping: applications.compactMap { app -> ApplicationObservation? in
            app.sample.bundleIdentifier == nil ? nil : app
        }, by: { $0.sample.bundleIdentifier! })
        let ids = Set(grouped.keys).union(preferences.enrolledBundleIDs).union(preferences.protectedBundleIDs)
        return ids.map { id in
            let app = grouped[id]?.sorted { $0.sample.identity.pid < $1.sample.identity.pid }.first
            return Self(bundleIdentifier: id, application: app,
                enrolled: preferences.enrolledBundleIDs.contains(id), protected: preferences.protectedBundleIDs.contains(id),
                canEnroll: app.map { ApplicationPolicy.enrollmentDecision($0, userID: userID, ownPID: ownPID) == nil } ?? false,
                decision: decisions.first { $0.0.sample.identity == app?.sample.identity }?.1)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

extension ApplicationObservation {
    // CPU is an interval measurement. Prefer the last complete monitor interval
    // while it is still policy-fresh, rather than an immediate second-read rate.
    // The caller has separately re-read the live kernel/Workspace identity.
    func withRecentResourceEvidence(_ recent: ProcessSample?, now: UInt64) -> ApplicationObservation {
        guard let recent, recent.identity == sample.identity, recent.bundleIdentifier == sample.bundleIdentifier,
              now >= recent.monotonicNanoseconds,
              now - recent.monotonicNanoseconds <= ApplicationPolicy.freshnessNanoseconds else { return self }
        return ApplicationObservation(sample: recent, bundlePath: bundlePath, isRegular: isRegular)
    }

    public var displayName: String {
        if let bundlePath { return URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent }
        return sample.bundleIdentifier ?? "Unknown application"
    }
    public var resourceDescription: String {
        let cpu = sample.cpuPercentOfOneCore.map { String(format: "%.1f%% CPU", $0) } ?? "CPU unavailable"
        return "\(cpu) · \(String(format: "%.0f", Double(sample.residentBytes) / 1_048_576)) MiB RSS"
    }
}

// Global spacing complements the per-bundle thirty-minute activity cooldown.
// Inspecting candidates never consumes either limit.
struct RecommendationGate {
    static let interval: UInt64 = 60_000_000_000
    private var lastPresentation: UInt64?
    func permits(now: UInt64) -> Bool {
        guard let lastPresentation else { return true }
        return now >= lastPresentation && now - lastPresentation >= Self.interval
    }
    mutating func record(now: UInt64) { lastPresentation = now }
}

enum RecommendationSelection {
    static func select(decisions: [(ApplicationObservation, ApplicationDecision)], now: UInt64,
                       lastActive: (ProcessIdentity) -> UInt64?, lastRecommendation: (String) -> UInt64?,
                       excluded: [ProcessIdentity]) -> ApplicationObservation? {
        decisions.filter { app, decision in
            guard decision == .candidate, !excluded.contains(app.sample.identity),
                  now >= app.sample.monotonicNanoseconds,
                  now - app.sample.monotonicNanoseconds <= ApplicationPolicy.freshnessNanoseconds,
                  let bundle = app.sample.bundleIdentifier else { return false }
            if let last = lastRecommendation(bundle), now < last || now - last < ApplicationPolicy.cooldownNanoseconds { return false }
            return true
        }.map(\.0).sorted {
            let first = lastActive($0.sample.identity) ?? now, second = lastActive($1.sample.identity) ?? now
            return first == second ? $0.sample.identity.pid < $1.sample.identity.pid : first < second
        }.first
    }
}

public enum DesktopResetScope { case history, all }

extension DesktopState {
    public func reset(_ scope: DesktopResetScope) -> DesktopState {
        var result = DesktopState()
        if scope == .history { result.preferences = preferences; result.append(samples: samples) }
        else { result.preferences.enabled = false }
        return result
    }

    public func exportJSON() throws -> Data {
        guard isValid(userID: getuid()) else { throw DesktopStoreError.invalidState }
        struct Export: Encodable {
            let schemaVersion = 1
            let scope = "EcoGuard native local preferences, main-process samples, events and observed action comparisons"
            let resourceScope = "CPU and RSS cover main processes; network and power are system observations, not included here."
            let state: DesktopState
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Export(state: self))
    }
}
