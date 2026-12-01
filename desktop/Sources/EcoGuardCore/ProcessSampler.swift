import CResource
import Foundation

public enum ResourceReadError: String, Error {
    case invalidArgument, unavailable, wrongOwner, identityChanged, bufferTooSmall

    init(_ status: EGResourceStatus) {
        switch status {
        case EG_RESOURCE_INVALID_ARGUMENT: self = .invalidArgument
        case EG_RESOURCE_WRONG_OWNER: self = .wrongOwner
        case EG_RESOURCE_IDENTITY_CHANGED: self = .identityChanged
        case EG_RESOURCE_BUFFER_TOO_SMALL: self = .bufferTooSmall
        default: self = .unavailable
        }
    }
}

public struct ProcessIdentity: Codable, Equatable {
    public let pid: Int32
    public let userID: UInt32
    public let startSeconds: UInt64
    public let startMicroseconds: UInt64
    public let executablePath: String

    init(_ raw: EGProcessIdentity) throws {
        var path = raw.executable_path
        let decoded = withUnsafeBytes(of: &path) { bytes -> String? in
            guard let end = bytes.firstIndex(of: 0) else { return nil }
            return String(bytes: bytes[..<end], encoding: .utf8)
        }
        guard let decoded, decoded.hasPrefix("/") else { throw ResourceReadError.unavailable }
        pid = raw.pid; userID = raw.uid
        startSeconds = raw.start_seconds; startMicroseconds = raw.start_microseconds
        executablePath = decoded
    }

    func cIdentity() throws -> EGProcessIdentity {
        var raw = EGProcessIdentity()
        raw.pid = pid; raw.uid = userID
        raw.start_seconds = startSeconds; raw.start_microseconds = startMicroseconds
        let bytes = Array(executablePath.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: raw.executable_path),
              !executablePath.utf8.contains(0) else { throw ResourceReadError.invalidArgument }
        withUnsafeMutableBytes(of: &raw.executable_path) { destination in
            for (index, byte) in bytes.enumerated() { destination[index] = UInt8(bitPattern: byte) }
        }
        return raw
    }
}

public struct ProcessSample: Codable {
    public let timestampMilliseconds: Int64
    public let monotonicNanoseconds: UInt64
    public let identity: ProcessIdentity
    public let bundleIdentifier: String?
    public let userCPUNanoseconds: UInt64
    public let systemCPUNanoseconds: UInt64
    public let residentBytes: UInt64
    public let cpuPercentOfOneCore: Double?
    public var cumulativeCPUSeconds: Double {
        Double(userCPUNanoseconds) / 1_000_000_000 + Double(systemCPUNanoseconds) / 1_000_000_000
    }

    // A first sample, changed process, clock regression or counter rollback has
    // no CPU rate. Multiple busy threads may legitimately exceed 100% of a core.
    static func cpuPercent(identity: ProcessIdentity, monotonic: UInt64, user: UInt64,
                           system: UInt64, previous: ProcessSample?) -> Double? {
        guard let previous, previous.identity == identity,
              monotonic > previous.monotonicNanoseconds,
              user >= previous.userCPUNanoseconds, system >= previous.systemCPUNanoseconds else { return nil }
        let cpu = Double(user - previous.userCPUNanoseconds) + Double(system - previous.systemCPUNanoseconds)
        let percent = cpu / Double(monotonic - previous.monotonicNanoseconds) * 100
        return percent.isFinite ? percent : nil
    }

    enum CodingKeys: String, CodingKey {
        case timestampMilliseconds, monotonicNanoseconds, identity, bundleIdentifier
        case userCPUNanoseconds, systemCPUNanoseconds, cumulativeCPUSeconds, residentBytes, cpuPercentOfOneCore
        case scope
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timestampMilliseconds = try c.decode(Int64.self, forKey: .timestampMilliseconds)
        monotonicNanoseconds = try c.decode(UInt64.self, forKey: .monotonicNanoseconds)
        identity = try c.decode(ProcessIdentity.self, forKey: .identity)
        bundleIdentifier = try c.decodeIfPresent(String.self, forKey: .bundleIdentifier)
        userCPUNanoseconds = try c.decode(UInt64.self, forKey: .userCPUNanoseconds)
        systemCPUNanoseconds = try c.decode(UInt64.self, forKey: .systemCPUNanoseconds)
        residentBytes = try c.decode(UInt64.self, forKey: .residentBytes)
        cpuPercentOfOneCore = try c.decodeIfPresent(Double.self, forKey: .cpuPercentOfOneCore)
        guard try c.decode(String.self, forKey: .scope) == "main-process" else {
            throw DecodingError.dataCorruptedError(forKey: .scope, in: c, debugDescription: "Unknown sample scope")
        }
    }

    // Explicit initializer keeps live sampling independent of JSON decoding.
    init(timestampMilliseconds: Int64, monotonicNanoseconds: UInt64, identity: ProcessIdentity,
         bundleIdentifier: String?, userCPUNanoseconds: UInt64, systemCPUNanoseconds: UInt64,
         residentBytes: UInt64, cpuPercentOfOneCore: Double?) {
        self.timestampMilliseconds = timestampMilliseconds
        self.monotonicNanoseconds = monotonicNanoseconds
        self.identity = identity; self.bundleIdentifier = bundleIdentifier
        self.userCPUNanoseconds = userCPUNanoseconds; self.systemCPUNanoseconds = systemCPUNanoseconds
        self.residentBytes = residentBytes; self.cpuPercentOfOneCore = cpuPercentOfOneCore
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(timestampMilliseconds, forKey: .timestampMilliseconds)
        try c.encode(monotonicNanoseconds, forKey: .monotonicNanoseconds)
        try c.encode(identity, forKey: .identity)
        try c.encode(bundleIdentifier, forKey: .bundleIdentifier)
        try c.encode(userCPUNanoseconds, forKey: .userCPUNanoseconds)
        try c.encode(systemCPUNanoseconds, forKey: .systemCPUNanoseconds)
        try c.encode(cumulativeCPUSeconds, forKey: .cumulativeCPUSeconds)
        try c.encode(residentBytes, forKey: .residentBytes)
        try c.encode(cpuPercentOfOneCore, forKey: .cpuPercentOfOneCore)
        try c.encode("main-process", forKey: .scope)
    }
}

public struct ProcessSampler {
    public init() {}

    public func sample(pid: Int32, expectedIdentity: ProcessIdentity? = nil,
                       previous: ProcessSample? = nil) throws -> ProcessSample {
        var raw = EGProcessSnapshot()
        let status: EGResourceStatus
        if let expectedIdentity {
            var expected = try expectedIdentity.cIdentity()
            status = eg_read_process(pid, &expected, &raw)
        } else {
            status = eg_read_process(pid, nil, &raw)
        }
        guard status == EG_RESOURCE_OK else { throw ResourceReadError(status) }
        let monotonic = DispatchTime.now().uptimeNanoseconds
        let identity = try ProcessIdentity(raw.identity)
        return ProcessSample(
            timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000),
            monotonicNanoseconds: monotonic, identity: identity,
            bundleIdentifier: Self.bundleIdentifier(executablePath: identity.executablePath),
            userCPUNanoseconds: raw.user_nanoseconds, systemCPUNanoseconds: raw.system_nanoseconds,
            residentBytes: raw.resident_bytes,
            cpuPercentOfOneCore: ProcessSample.cpuPercent(identity: identity, monotonic: monotonic,
                user: raw.user_nanoseconds, system: raw.system_nanoseconds, previous: previous))
    }

    // Metadata only, not authorization for later actions. Report an app ID only
    // if this is that bundle's main executable, rather than an arbitrary helper.
    static func bundleIdentifier(executablePath: String) -> String? {
        let executable = URL(fileURLWithPath: executablePath).standardizedFileURL.resolvingSymlinksInPath()
        var parent = executable.deletingLastPathComponent()
        while parent.path != "/" {
            if parent.pathExtension == "app", let bundle = Bundle(url: parent),
               bundle.executableURL?.standardizedFileURL.resolvingSymlinksInPath() == executable {
                return bundle.bundleIdentifier
            }
            parent.deleteLastPathComponent()
        }
        return nil
    }
}
