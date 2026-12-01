import Foundation

public struct DesktopPreferences: Codable, Equatable {
    public var schemaVersion = 1
    public var enabled = true
    public var idleMinutes = 30
    public var enrolledBundleIDs: [String] = []
    public var protectedBundleIDs: [String] = []

    public init() {}

    public var isValid: Bool {
        schemaVersion == 1 && (1...1440).contains(idleMinutes) &&
        Self.validIDs(enrolledBundleIDs) && Self.validIDs(protectedBundleIDs)
    }

    static func validID(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return value.utf8.count <= 255 && parts.count >= 2 && parts.allSatisfy { part in
            !part.isEmpty && part.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
            }
        }
    }

    private static func validIDs(_ values: [String]) -> Bool {
        values.count <= 256 && Set(values).count == values.count && values.allSatisfy(validID)
    }
}

public struct ApplicationObservation {
    public let sample: ProcessSample
    public let bundlePath: String?
    public let isRegular: Bool

    public init(sample: ProcessSample, bundlePath: String?, isRegular: Bool) {
        self.sample = sample; self.bundlePath = bundlePath; self.isRegular = isRegular
    }
}

public enum ApplicationDecision: String, Codable {
    case candidate, disabled, invalidPreferences, unknownIdentity, protectedApplication
    case notEnrolled, foregroundUnknown, foreground, unobserved, staleSample, idle, cooldown, lowResourceUse
}

public enum ApplicationPolicy {
    public static let cooldownNanoseconds: UInt64 = 30 * 60 * 1_000_000_000
    public static let freshnessNanoseconds: UInt64 = 5 * 1_000_000_000
    public static let memoryThreshold: UInt64 = 200 * 1024 * 1024

    // Exact family roots and dot boundaries prevent sibling-name false matches.
    // This deny list is conservative, not a classifier for every third-party app.
    private static let protectedIDs = [
        "com.apple", "org.ecoguard", "com.google.Chrome", "org.chromium.Chromium",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "com.microsoft.edgemac",
        "com.brave.Browser", "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi", "company.thebrowser.Browser", "company.thebrowser.dia",
        "com.googlecode.iterm2", "net.kovidgoyal.kitty", "org.alacritty", "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "com.sublimetext", "com.jetbrains", "org.gnu.Emacs", "org.vim",
        "com.tinyspeck.slackmacgap", "com.hnc.Discord", "us.zoom.xos", "com.microsoft.teams",
        "com.microsoft.teams2", "org.whispersystems.signal-desktop", "ru.keepcoder.Telegram",
        "net.whatsapp.WhatsApp", "com.microsoft.Outlook", "org.mozilla.thunderbird",
        "com.agilebits", "com.1password", "com.bitwarden", "org.keepassxc", "com.lastpass"
    ]

    static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && path.utf8.count < 4096 && !path.utf8.contains(0) &&
        (path as NSString).standardizingPath == path && !path.contains("//")
    }

    static func validIdentity(_ identity: ProcessIdentity, userID: UInt32) -> Bool {
        identity.pid > 1 && identity.userID == userID && identity.startSeconds > 0 &&
        identity.startMicroseconds < 1_000_000 && validPath(identity.executablePath)
    }

    public static func enrollmentDecision(_ app: ApplicationObservation, userID: UInt32,
                                          ownPID: Int32) -> ApplicationDecision? {
        let identity = app.sample.identity
        guard validIdentity(identity, userID: userID), app.isRegular,
              let id = app.sample.bundleIdentifier, DesktopPreferences.validID(id),
              let path = app.bundlePath, validPath(path), path.hasSuffix(".app"),
              identity.executablePath.hasPrefix(path + "/Contents/MacOS/"),
              !identity.executablePath.dropFirst((path + "/Contents/MacOS/").count).contains("/") else {
            return .unknownIdentity
        }
        let systemRoots = ["/System", "/usr", "/bin", "/sbin", "/Library", "/private", "/dev"]
        guard identity.pid != ownPID,
              !systemRoots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }),
              !protectedIDs.contains(where: { id == $0 || id.hasPrefix($0 + ".") }) else {
            return .protectedApplication
        }
        return nil
    }

    public static func evaluate(_ app: ApplicationObservation, preferences: DesktopPreferences,
                                userID: UInt32, ownPID: Int32, foreground: ProcessIdentity?,
                                lastActive: UInt64?, lastRecommendation: UInt64?, now: UInt64) -> ApplicationDecision {
        guard preferences.isValid else { return .invalidPreferences }
        guard preferences.enabled else { return .disabled }
        if let reason = enrollmentDecision(app, userID: userID, ownPID: ownPID) { return reason }
        let id = app.sample.bundleIdentifier!
        guard !preferences.protectedBundleIDs.contains(id) else { return .protectedApplication }
        guard preferences.enrolledBundleIDs.contains(id) else { return .notEnrolled }
        guard let foreground, validIdentity(foreground, userID: userID) else { return .foregroundUnknown }
        // A conflicting identity for the same PID is uncertainty, not background status.
        guard foreground.pid != app.sample.identity.pid else {
            return foreground == app.sample.identity ? .foreground : .foregroundUnknown
        }
        guard now >= app.sample.monotonicNanoseconds,
              now - app.sample.monotonicNanoseconds <= freshnessNanoseconds else { return .staleSample }
        guard let lastActive, now >= lastActive else { return .unobserved }
        guard now - lastActive >= UInt64(preferences.idleMinutes) * 60 * 1_000_000_000 else { return .idle }
        if let lastRecommendation {
            guard now >= lastRecommendation, now - lastRecommendation >= cooldownNanoseconds else { return .cooldown }
        }
        let cpu = app.sample.cpuPercentOfOneCore
        guard cpu == nil || (cpu!.isFinite && cpu! >= 0) else { return .lowResourceUse }
        guard (cpu ?? 0) >= 2 || app.sample.residentBytes >= memoryThreshold else { return .lowResourceUse }
        return .candidate
    }
}

// Session-only monotonic activity: saved observations never authorize a new session.
public struct ApplicationActivityTracker {
    private struct Activity { let identity: ProcessIdentity; let bundleIdentifier: String?; var lastActive: UInt64 }
    private var activities: [Int32: Activity] = [:]
    private var recommendations: [String: UInt64] = [:]
    private var foreground: ProcessIdentity?
    private var previousTick: UInt64?

    public init() {}
    public mutating func resetActivity() { activities = [:]; foreground = nil; previousTick = nil }

    public mutating func activate(_ identity: ProcessIdentity?, now: UInt64) {
        guard let identity else { resetActivity(); return }
        if let old = foreground, old != identity, activities[old.pid]?.identity == old {
            activities[old.pid]?.lastActive = now
        }
        if activities[identity.pid]?.identity == identity { activities[identity.pid]?.lastActive = now }
        foreground = identity
    }

    public mutating func observe(_ apps: [ApplicationObservation], foreground identity: ProcessIdentity?,
                                 now: UInt64) {
        // Long observation gaps, sleep/session loss and clock regressions grant fresh grace.
        if let previousTick, now < previousTick || now - previousTick > 45_000_000_000 { resetActivity() }
        guard let identity else { resetActivity(); return }
        activate(identity, now: now)
        let live = Set(apps.prefix(256).map { $0.sample.identity.pid })
        activities = activities.filter { live.contains($0.key) }
        for app in apps.prefix(256) {
            let current = app.sample.identity
            if activities[current.pid]?.identity != current ||
                activities[current.pid]?.bundleIdentifier != app.sample.bundleIdentifier || current == identity {
                activities[current.pid] = Activity(identity: current, bundleIdentifier: app.sample.bundleIdentifier, lastActive: now)
            }
        }
        previousTick = now
    }

    public func lastActive(for identity: ProcessIdentity) -> UInt64? {
        activities[identity.pid]?.identity == identity ? activities[identity.pid]?.lastActive : nil
    }

    public func lastRecommendation(for bundleID: String) -> UInt64? { recommendations[bundleID] }

    // Invoke only after a recommendation is presented or dismissed, never on inspection.
    public mutating func recordRecommendation(for bundleID: String, now: UInt64) {
        guard DesktopPreferences.validID(bundleID) else { return }
        recommendations[bundleID] = now
        if recommendations.count > 256, let oldest = recommendations.min(by: { $0.value < $1.value }) {
            recommendations.removeValue(forKey: oldest.key)
        }
    }
}
