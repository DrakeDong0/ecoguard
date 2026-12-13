import Foundation

public struct BuildInfo: Encodable {
    public let name = "EcoGuard"
    public let version = "0.1.0"
    public let milestone = "Full verification and local release packaging (chunk 13)"
    public let minimumMacOS = "13.0"
    public let automaticCleanupAvailable = false
    public let processActionsAvailable = true
    public let processActionControlsAvailable = true
    public let recommendationsAvailable = true
    public let settingsControlsAvailable = true
    public let dataControlsAvailable = true
    public let suspensionWatchdogAvailable = true
    public let resourceSamplingAvailable = true
    public let periodicMonitoringAvailable = true
    public let inactivityPolicyAvailable = true
    public let localStorageAvailable = true
    public let externalDependencies: [String] = []

    public init() {}

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
