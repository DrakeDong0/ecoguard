import AppKit
import EcoGuardCore
import Darwin

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments == ["--status"] {
    do { print(String(decoding: try BuildInfo().json(), as: UTF8.self)); exit(0) }
    catch { fputs("EcoGuard could not encode its status.\n", stderr); exit(1) }
}

if arguments.first == "--sample" {
    let pid: Int32
    if arguments.count == 1 { pid = getpid() }
    else if arguments.count == 2, let value = Int32(arguments[1]), value > 1 { pid = value }
    else {
        fputs("Usage: EcoGuard --sample [PID greater than 1]\n", stderr); exit(2)
    }
    do {
        let processes = ProcessSampler()
        let systems = SystemSampler()
        let first = try processes.sample(pid: pid)
        let firstSystem = systems.sample()
        Thread.sleep(forTimeInterval: 0.25)
        let second = try processes.sample(pid: pid, expectedIdentity: first.identity, previous: first)
        let secondSystem = systems.sample()
        struct Report: Encodable {
            let schemaVersion = 1
            let processSamples: [ProcessSample]
            let systemSamples: [SystemSample]
            let networkDelta: NetworkDelta?
            enum CodingKeys: String, CodingKey { case schemaVersion, processSamples, systemSamples, networkDelta }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(schemaVersion, forKey: .schemaVersion)
                try c.encode(processSamples, forKey: .processSamples)
                try c.encode(systemSamples, forKey: .systemSamples)
                try c.encode(networkDelta, forKey: .networkDelta)
            }
        }
        let report = Report(processSamples: [first, second], systemSamples: [firstSystem, secondSystem],
                            networkDelta: secondSystem.networkDelta(since: firstSystem))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: try encoder.encode(report), as: UTF8.self))
        exit(0)
    } catch {
        fputs("EcoGuard could not sample process \(pid): \(error).\n", stderr); exit(1)
    }
}

if arguments == ["--help"] {
    print("""
    Usage: EcoGuard [--status | --sample [PID] | --help]
      No arguments   Launch the menu bar app.
      --status       Print build capabilities as JSON without starting the GUI.
      --sample [PID] Print two read-only resource samples as JSON (default: self).
      --help         Show this message.

    Native sampler: CPU/RSS cover only the named main process. Network and power
    are system observations. Missing readings are null. No process actions via CLI.
    """)
    exit(0)
}

guard arguments.isEmpty else {
    fputs("Unknown arguments. Use EcoGuard --help.\n", stderr)
    exit(2)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
