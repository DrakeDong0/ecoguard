import Darwin
import Foundation

public struct DesktopEvent: Codable {
    public enum Action: String, Codable { case recommendation, dismissed, lowerPriority, suspend, resume, quit }
    public enum Status: String, Codable { case attempted, succeeded, failed }
    public let timestampMilliseconds: Int64
    public let identity: ProcessIdentity
    public let bundleIdentifier: String
    public let action: Action
    // Optional for backwards-compatible loading of chunk 08 history.
    public let status: Status?
    public let reason: String?
    public let beforeNiceness: Int32?
    public let afterNiceness: Int32?
    public let pauseMinutes: Int?

    public init(timestampMilliseconds: Int64, identity: ProcessIdentity, bundleIdentifier: String, action: Action,
                status: Status? = nil, reason: String? = nil, beforeNiceness: Int32? = nil, afterNiceness: Int32? = nil,
                pauseMinutes: Int? = nil) {
        self.timestampMilliseconds = timestampMilliseconds; self.identity = identity
        self.bundleIdentifier = bundleIdentifier; self.action = action
        self.status = status; self.reason = reason
        self.beforeNiceness = beforeNiceness; self.afterNiceness = afterNiceness
        self.pauseMinutes = pauseMinutes
    }
}

public struct DesktopState: Codable {
    public var schemaVersion = 1
    public var preferences = DesktopPreferences()
    public private(set) var samples: [ProcessSample] = []
    public private(set) var events: [DesktopEvent] = []
    public private(set) var comparisons: [SavingsComparison] = []
    public init() {}

    enum CodingKeys: String, CodingKey { case schemaVersion, preferences, samples, events, comparisons }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        preferences = try c.decode(DesktopPreferences.self, forKey: .preferences)
        samples = try c.decode([ProcessSample].self, forKey: .samples)
        events = try c.decode([DesktopEvent].self, forKey: .events)
        comparisons = try c.decodeIfPresent([SavingsComparison].self, forKey: .comparisons) ?? []
    }

    mutating func append(comparison: SavingsComparison) {
        comparisons = Array((comparisons + [comparison]).suffix(200))
    }

    mutating func updateComparisons(_ update: (inout SavingsComparison) -> Void) {
        for index in comparisons.indices { update(&comparisons[index]) }
    }

    public mutating func append(samples: [ProcessSample] = [], events: [DesktopEvent] = []) {
        self.samples = Array((self.samples + samples).suffix(1000))
        self.events = Array((self.events + events).suffix(1000))
    }

    func isValid(userID: UInt32) -> Bool {
        schemaVersion == 1 && preferences.isValid && samples.count <= 1000 && events.count <= 1000 &&
        comparisons.count <= 200 && Set(comparisons.map(\.id)).count == comparisons.count &&
        comparisons.allSatisfy { $0.isValid(userID: userID) } &&
        samples.allSatisfy { sample in
            sample.timestampMilliseconds > 0 && ApplicationPolicy.validIdentity(sample.identity, userID: userID) &&
            (sample.bundleIdentifier == nil || DesktopPreferences.validID(sample.bundleIdentifier!)) &&
            (sample.cpuPercentOfOneCore == nil ||
             (sample.cpuPercentOfOneCore!.isFinite && sample.cpuPercentOfOneCore! >= 0))
        } && events.allSatisfy { event in
            event.timestampMilliseconds > 0 && ApplicationPolicy.validIdentity(event.identity, userID: userID) &&
            DesktopPreferences.validID(event.bundleIdentifier) &&
            (event.reason == nil || event.reason!.utf8.count <= 256) &&
            (event.beforeNiceness == nil || (-20...20).contains(event.beforeNiceness!)) &&
            (event.afterNiceness == nil || (-20...20).contains(event.afterNiceness!)) &&
            (event.pauseMinutes == nil || (event.action == .suspend && (1...30).contains(event.pauseMinutes!))) &&
            ([.recommendation, .dismissed].contains(event.action) || (event.status != nil && event.reason != nil))
        }
    }
}

public struct DesktopStoreLoad {
    public let state: DesktopState
    public let warning: String?
}

public enum DesktopStoreError: Error { case unsafeFile, oversized, invalidState, io(Int32) }

// Single-writer store. The AppKit monitor serializes all access on its main thread.
// A 0600 staging file + fsync + rename preserves the previous complete document on failure.
public struct DesktopStore {
    public static let maximumBytes = 8 * 1024 * 1024
    public let directory: URL
    public var fileURL: URL { directory.appendingPathComponent("state.json") }
    private let userID: UInt32

    public init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EcoGuard", isDirectory: true)
        userID = getuid()
    }

    public func load() -> DesktopStoreLoad {
        do {
            try prepareDirectory()
            let fd = open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            if fd < 0 {
                if errno == ENOENT { return DesktopStoreLoad(state: DesktopState(), warning: nil) }
                throw DesktopStoreError.io(errno)
            }
            defer { close(fd) }
            var metadata = stat()
            guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
                  metadata.st_uid == userID, metadata.st_mode & 0o077 == 0 else { throw DesktopStoreError.unsafeFile }
            guard metadata.st_size >= 0, metadata.st_size <= Self.maximumBytes else { throw DesktopStoreError.oversized }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 16_384)
            while true {
                let count = read(fd, &buffer, buffer.count)
                if count < 0 { if errno == EINTR { continue }; throw DesktopStoreError.io(errno) }
                if count == 0 { break }
                guard data.count + count <= Self.maximumBytes else { throw DesktopStoreError.oversized }
                data.append(contentsOf: buffer.prefix(count))
            }
            let state = try JSONDecoder().decode(DesktopState.self, from: data)
            guard state.isValid(userID: userID) else { throw DesktopStoreError.invalidState }
            return DesktopStoreLoad(state: state, warning: nil)
        } catch {
            var safe = DesktopState()
            safe.preferences.enabled = false
            return DesktopStoreLoad(state: safe,
                warning: "Saved EcoGuard data could not be read safely. Monitoring is paused; defaults are in use. (\(error))")
        }
    }

    public func save(_ state: DesktopState) throws {
        guard state.isValid(userID: userID) else { throw DesktopStoreError.invalidState }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        guard data.count <= Self.maximumBytes else { throw DesktopStoreError.oversized }
        try prepareDirectory()
        let temporary = directory.appendingPathComponent(".state-\(UUID().uuidString).tmp")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw DesktopStoreError.io(errno) }
        defer { close(fd); unlink(temporary.path) }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 { if errno == EINTR { continue }; throw DesktopStoreError.io(errno) }
                guard count > 0 else { throw DesktopStoreError.io(EIO) }
                offset += count
            }
        }
        guard fsync(fd) == 0 else { throw DesktopStoreError.io(errno) }
        guard rename(temporary.path, fileURL.path) == 0 else { throw DesktopStoreError.io(errno) }
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        var metadata = stat()
        guard lstat(directory.path, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFDIR,
              metadata.st_uid == userID else { throw DesktopStoreError.unsafeFile }
        guard chmod(directory.path, mode_t(0o700)) == 0 else { throw DesktopStoreError.io(errno) }
    }
}
