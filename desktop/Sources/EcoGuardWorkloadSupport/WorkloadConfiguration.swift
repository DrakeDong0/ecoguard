import Foundation

public struct WorkloadConfiguration: Encodable {
    public var durationSeconds = 720
    public var memoryMiB = 256
    public var cpuMilliseconds = 50
    public var intervalMilliseconds = 1000
    public var sampleMilliseconds = 1000
    public var headless = false
    public var output: URL

    public static let usage = """
    Usage: EcoGuardWorkload [options]
      --duration-seconds N  Lifetime after allocation, 1–3600 (default 720)
      --memory-mib N        Touched allocation, 1–512 MiB (default 256)
      --cpu-ms N            Busy time per interval, 0–100 ms (default 50)
      --interval-ms N       CPU interval, 100–5000 ms (default 1000)
      --sample-ms N         Resource sample interval, 250–15000 ms (default 1000)
      --output PATH         New JSON file; existing files are refused
      --headless            Run without a window (automated smoke checks)
      --help                Show this message

    Disposable offline workload. Samples only itself; controls no other process.
    Default: regular app, 256 MiB, nominal 5% of one core, 12-minute lifetime.
    CPU bursts must occupy at most half an interval. JSON checkpoints include
    instrumentation overhead; at most 1000 periodic samples are allowed per run.
    Suspension retains memory. No savings are inferred.
    """

    public init(arguments: [String], defaultOutput: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("EcoGuardWorkload-\(UUID().uuidString).json")) throws {
        output = defaultOutput
        var seen = Set<String>(), index = 0
        while index < arguments.count {
            let key = arguments[index]
            guard seen.insert(key).inserted else { throw ConfigurationError.invalid("Duplicate option: \(key)") }
            if key == "--headless" { headless = true; index += 1; continue }
            guard ["--duration-seconds", "--memory-mib", "--cpu-ms", "--interval-ms", "--sample-ms", "--output"].contains(key),
                  index + 1 < arguments.count else { throw ConfigurationError.invalid("Unknown or incomplete option: \(key)") }
            let value = arguments[index + 1]
            if key == "--output" {
                guard !value.isEmpty, !value.hasPrefix("--"), !value.utf8.contains(0) else {
                    throw ConfigurationError.invalid("Invalid output path")
                }
                output = URL(fileURLWithPath: value).standardizedFileURL
            } else {
                guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int(value) else {
                    throw ConfigurationError.invalid("Expected an integer for \(key)")
                }
                switch key {
                case "--duration-seconds": durationSeconds = number
                case "--memory-mib": memoryMiB = number
                case "--cpu-ms": cpuMilliseconds = number
                case "--interval-ms": intervalMilliseconds = number
                default: sampleMilliseconds = number
                }
            }
            index += 2
        }
        guard (1...3600).contains(durationSeconds), (1...512).contains(memoryMiB),
              (0...100).contains(cpuMilliseconds), (100...5000).contains(intervalMilliseconds),
              (250...15000).contains(sampleMilliseconds), cpuMilliseconds * 2 <= intervalMilliseconds,
              durationSeconds * 1000 / sampleMilliseconds <= 1000 else {
            throw ConfigurationError.invalid("Workload values exceed their bounds (see --help)")
        }
    }
}

public enum ConfigurationError: Error, CustomStringConvertible {
    case invalid(String)
    public var description: String { switch self { case let .invalid(message): return message } }
}
