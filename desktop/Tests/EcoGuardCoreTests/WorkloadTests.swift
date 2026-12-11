import XCTest
import EcoGuardWorkloadSupport

final class WorkloadTests: XCTestCase {
    func testDefaultWorkloadAndExplicitIdleConfiguration() throws {
        let defaults = try WorkloadConfiguration(arguments: [])
        XCTAssertEqual(defaults.memoryMiB, 256)
        XCTAssertEqual(defaults.durationSeconds, 720)
        XCTAssertEqual(defaults.cpuMilliseconds, 50)
        XCTAssertFalse(defaults.headless)
        let idle = try WorkloadConfiguration(arguments: ["--cpu-ms", "0", "--headless", "--duration-seconds", "1",
            "--memory-mib", "1", "--interval-ms", "100", "--sample-ms", "15000", "--output", "/tmp/new-run.json"])
        XCTAssertEqual(idle.cpuMilliseconds, 0)
        XCTAssertTrue(idle.headless)
        XCTAssertEqual(idle.output.path, "/tmp/new-run.json")
    }

    func testRejectsUnboundedOrAmbiguousWorkAndAnyExternalPID() {
        for arguments in [
            ["--duration-seconds", "0"], ["--duration-seconds", "3601"],
            ["--memory-mib", "0"], ["--memory-mib", "513"],
            ["--cpu-ms", "-1"], ["--cpu-ms", "101"],
            ["--interval-ms", "99"], ["--interval-ms", "5001"],
            ["--sample-ms", "249"], ["--sample-ms", "15001"],
            ["--duration-seconds", "3600", "--sample-ms", "250"],
            ["--cpu-ms", "100", "--interval-ms", "100"],
            ["--memory-mib", "1.0"], ["--memory-mib", "NaN"],
            ["--memory-mib", "9999999999999999999999999999"],
            ["--output", ""], ["--output", "--headless"], ["--output"],
            ["--headless", "--headless"], ["--cpu-ms", "0", "--cpu-ms", "1"],
            ["--pid", "123"], ["--suspend"], ["--help", "--headless"]
        ] {
            XCTAssertThrowsError(try WorkloadConfiguration(arguments: arguments), "\(arguments)")
        }
    }

    func testCheckpointsArePrivateAndExistingOutputsArePreserved() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("observations.json")
        let config = try WorkloadConfiguration(arguments: ["--memory-mib", "1", "--cpu-ms", "0", "--output", output.path])
        let session = try WorkloadSession(configuration: config)
        try session.checkpoint()
        try session.finish(reason: "test")
        let data = try Data(contentsOf: output)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(report["completionReason"] as? String, "test")
        XCTAssertEqual((report["observations"] as? [Any])?.count, 3)
        let attributes = try FileManager.default.attributesOfItem(atPath: output.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertThrowsError(try WorkloadSession(configuration: config))
        XCTAssertEqual(try Data(contentsOf: output), data)
        try session.finish(reason: "second-finish")
        XCTAssertEqual(try Data(contentsOf: output), data)
    }
}
