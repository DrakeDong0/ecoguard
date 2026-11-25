import XCTest
import CResource
import Darwin
import IOKit.ps
@testable import EcoGuardCore

final class ResourceSamplerTests: XCTestCase {
    private func rawSelf() throws -> EGProcessSnapshot {
        var raw = EGProcessSnapshot()
        XCTAssertEqual(eg_read_process(getpid(), nil, &raw), EG_RESOURCE_OK)
        guard raw.identity.pid == getpid() else { throw ResourceReadError.unavailable }
        return raw
    }

    private func sample(identity: ProcessIdentity, clock: UInt64 = 1_000_000_000,
                        user: UInt64 = 100_000_000, system: UInt64 = 50_000_000) -> ProcessSample {
        ProcessSample(timestampMilliseconds: 1, monotonicNanoseconds: clock, identity: identity,
                      bundleIdentifier: nil, userCPUNanoseconds: user, systemCPUNanoseconds: system,
                      residentBytes: 1234, cpuPercentOfOneCore: nil)
    }

    func testLiveSelfIdentityAndMetricsWithoutPrivilege() throws {
        let first = try ProcessSampler().sample(pid: getpid())
        XCTAssertEqual(first.identity.pid, getpid())
        XCTAssertEqual(first.identity.userID, getuid())
        XCTAssertGreaterThan(first.identity.startSeconds, 0)
        XCTAssertLessThan(first.identity.startMicroseconds, 1_000_000)
        XCTAssertTrue(first.identity.executablePath.hasPrefix("/"))
        XCTAssertGreaterThan(first.residentBytes, 0)
        XCTAssertNil(first.cpuPercentOfOneCore)
        let deadline = DispatchTime.now().uptimeNanoseconds + 30_000_000
        var work: UInt64 = 1
        while DispatchTime.now().uptimeNanoseconds < deadline { work = work &* 1664525 &+ 1013904223 }
        XCTAssertNotEqual(work, 1)
        let second = try ProcessSampler().sample(pid: getpid(), expectedIdentity: first.identity, previous: first)
        XCTAssertEqual(second.identity, first.identity)
        XCTAssertGreaterThan(second.cumulativeCPUSeconds, first.cumulativeCPUSeconds)
        XCTAssertGreaterThan(try XCTUnwrap(second.cpuPercentOfOneCore), 0)
    }

    func testCumulativeCPUSecondsAgreeWithGetrusage() throws {
        func cpu(_ r: rusage) -> Double {
            Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) +
                Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1_000_000
        }
        var before = rusage(), after = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
        let measured = try ProcessSampler().sample(pid: getpid())
        XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
        XCTAssertGreaterThanOrEqual(measured.cumulativeCPUSeconds, cpu(before) - 0.01)
        XCTAssertLessThanOrEqual(measured.cumulativeCPUSeconds, cpu(after) + 0.01)
    }

    func testInvalidAndNonexistentPIDsReturnNoMetrics() throws {
        for pid: Int32 in [-10, -1, 0, 1, .max] {
            var output = try rawSelf()
            XCTAssertNotEqual(eg_read_process(pid, nil, &output), EG_RESOURCE_OK)
            XCTAssertEqual(output.identity.pid, 0)
            XCTAssertEqual(output.resident_bytes, 0)
            XCTAssertThrowsError(try ProcessSampler().sample(pid: pid))
        }
        XCTAssertEqual(eg_read_process(getpid(), nil, nil), EG_RESOURCE_INVALID_ARGUMENT)
    }

    func testExpectedIdentityRejectsEachChangedField() throws {
        let original = try rawSelf().identity
        for field in 0..<5 {
            var changed = original
            switch field {
            case 0: changed.pid += 1
            case 1: changed.uid += 1
            case 2: changed.start_seconds += 1
            case 3: changed.start_microseconds = (changed.start_microseconds + 1) % 1_000_000
            default:
                withUnsafeMutableBytes(of: &changed.executable_path) { $0[1] = 120 }
            }
            var output = EGProcessSnapshot()
            XCTAssertEqual(eg_read_process(getpid(), &changed, &output), EG_RESOURCE_IDENTITY_CHANGED)
            XCTAssertEqual(output.resident_bytes, 0)
            let forged = try ProcessIdentity(changed)
            XCTAssertThrowsError(try ProcessSampler().sample(pid: getpid(), expectedIdentity: forged)) {
                XCTAssertEqual($0 as? ResourceReadError, .identityChanged)
            }
        }
    }

    func testExitedDisposableProcessCannotBeSampled() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["0.4"]
        try child.run()
        let live = try ProcessSampler().sample(pid: child.processIdentifier)
        XCTAssertEqual(live.identity.userID, getuid())
        child.waitUntilExit()
        XCTAssertEqual(child.terminationStatus, 0)
        XCTAssertThrowsError(try ProcessSampler().sample(pid: child.processIdentifier, expectedIdentity: live.identity))
    }

    func testIdentityComparisonIgnoresBytesAfterPathTerminator() throws {
        var expected = try rawSelf().identity
        withUnsafeMutableBytes(of: &expected.executable_path) { bytes in
            if let end = bytes.firstIndex(of: 0), end + 1 < bytes.count { bytes[end + 1] = 123 }
        }
        var output = EGProcessSnapshot()
        XCTAssertEqual(eg_read_process(getpid(), &expected, &output), EG_RESOURCE_OK)
    }

    func testCPUPercentageUsesOneCoreAndNanoseconds() throws {
        let identity = try ProcessIdentity(rawSelf().identity)
        let previous = sample(identity: identity)
        XCTAssertEqual(ProcessSample.cpuPercent(identity: identity, monotonic: 2_000_000_000,
                       user: 600_000_000, system: 300_000_000, previous: previous), 75)
        XCTAssertEqual(ProcessSample.cpuPercent(identity: identity, monotonic: 2_000_000_000,
                       user: 2_100_000_000, system: 50_000_000, previous: previous), 200)
        XCTAssertEqual(previous.cumulativeCPUSeconds, 0.15, accuracy: 0.000001)
    }

    func testCPURejectsMissingBaselineClockAndCounterRegression() throws {
        let identity = try ProcessIdentity(rawSelf().identity)
        let previous = sample(identity: identity)
        XCTAssertNil(ProcessSample.cpuPercent(identity: identity, monotonic: 2_000_000_000,
                     user: 200_000_000, system: 50_000_000, previous: nil))
        for clock: UInt64 in [0, 1_000_000_000] {
            XCTAssertNil(ProcessSample.cpuPercent(identity: identity, monotonic: clock,
                         user: 200_000_000, system: 50_000_000, previous: previous))
        }
        XCTAssertNil(ProcessSample.cpuPercent(identity: identity, monotonic: 2_000_000_000,
                     user: 99_999_999, system: 50_000_000, previous: previous))
        XCTAssertNil(ProcessSample.cpuPercent(identity: identity, monotonic: 2_000_000_000,
                     user: 100_000_000, system: 49_999_999, previous: previous))
        var reused = try rawSelf().identity
        reused.start_seconds += 1
        XCTAssertNil(ProcessSample.cpuPercent(identity: try ProcessIdentity(reused), monotonic: 2_000_000_000,
                     user: 200_000_000, system: 50_000_000, previous: previous))
    }

    private func interface(_ name: String = "en0", index: UInt32 = 1, rx: UInt64, tx: UInt64) -> NetworkInterfaceCounters {
        NetworkInterfaceCounters(index: index, name: name, receivedBytes: rx, sentBytes: tx)
    }

    func test64BitNetworkTotalsAndDeltas() throws {
        let first = try XCTUnwrap(NetworkCounters(interfaces: [interface(rx: 5_000_000_000, tx: 7_000_000_000)]))
        let second = try XCTUnwrap(NetworkCounters(interfaces: [interface(rx: 5_000_000_030, tx: 7_000_000_040)]))
        XCTAssertEqual(first.receivedBytes, 5_000_000_000)
        XCTAssertEqual(second.delta(since: first), NetworkDelta(receivedBytes: 30, sentBytes: 40))
        XCTAssertEqual(first.delta(since: first), NetworkDelta(receivedBytes: 0, sentBytes: 0))
    }

    func testNetworkCounterResetIsNotHiddenByOtherInterfaceTraffic() throws {
        let first = try XCTUnwrap(NetworkCounters(interfaces: [interface(rx: 100, tx: 100),
            interface("en1", index: 2, rx: 0, tx: 0)]))
        let second = try XCTUnwrap(NetworkCounters(interfaces: [interface(rx: 99, tx: 100),
            interface("en1", index: 2, rx: 1000, tx: 1000)]))
        XCTAssertNil(second.delta(since: first))
        let changedTX = try XCTUnwrap(NetworkCounters(interfaces: [interface(rx: 100, tx: 99),
            interface("en1", index: 2, rx: 1000, tx: 1000)]))
        XCTAssertNil(changedTX.delta(since: first))
    }

    func testNetworkRejectsAddedRemovedAndReplacedInterfaces() throws {
        let first = try XCTUnwrap(NetworkCounters(interfaces: [interface(rx: 10, tx: 10)]))
        let added = try XCTUnwrap(NetworkCounters(interfaces: [interface(rx: 20, tx: 20),
            interface("en1", index: 2, rx: 30, tx: 30)]))
        XCTAssertNil(added.delta(since: first))
        XCTAssertNil(first.delta(since: added))
        let replaced = try XCTUnwrap(NetworkCounters(interfaces: [interface(index: 2, rx: 20, tx: 20)]))
        XCTAssertNil(replaced.delta(since: first))
    }

    func testNetworkValidationAndOverflow() {
        XCTAssertNil(NetworkCounters(interfaces: []))
        for name in ["lo0", "utun0", "bridge0", "en", "enX", "en0bad"] {
            XCTAssertNil(NetworkCounters(interfaces: [interface(name, rx: 1, tx: 1)]))
        }
        XCTAssertNil(NetworkCounters(interfaces: [interface(index: 0, rx: 1, tx: 1)]))
        XCTAssertNil(NetworkCounters(interfaces: [interface(rx: 1, tx: 1), interface(index: 2, rx: 1, tx: 1)]))
        XCTAssertNil(NetworkCounters(interfaces: [interface(rx: 1, tx: 1), interface("en1", rx: 1, tx: 1)]))
        XCTAssertNil(NetworkCounters(interfaces: [interface(rx: .max, tx: 1),
            interface("en1", index: 2, rx: 1, tx: 0)]))
        XCTAssertNil(NetworkCounters(interfaces: [interface(rx: 1, tx: .max),
            interface("en1", index: 2, rx: 0, tx: 1)]))
    }

    func testLiveNetworkCountersMatchAvailableInterfaceNames() throws {
        var head: UnsafeMutablePointer<ifaddrs>?
        XCTAssertEqual(getifaddrs(&head), 0)
        defer { freeifaddrs(head) }
        var expected = Set<String>()
        var cursor = head
        while let entry = cursor {
            let name = String(cString: entry.pointee.ifa_name)
            if entry.pointee.ifa_addr?.pointee.sa_family == sa_family_t(AF_LINK),
               name.range(of: "^en[0-9]+$", options: .regularExpression) != nil,
               entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 { expected.insert(name) }
            cursor = entry.pointee.ifa_next
        }
        let reading = SystemSampler().sample()
        if !expected.isEmpty {
            let counters = try XCTUnwrap(reading.network, reading.networkUnavailableReason ?? "unavailable")
            XCTAssertEqual(Set(counters.interfaces.map(\.name)), expected)
            XCTAssertEqual(counters.receivedBytes, counters.interfaces.reduce(0) { $0 + $1.receivedBytes })
        } else {
            XCTAssertNil(reading.network)
        }
        var count = 0
        XCTAssertEqual(eg_read_network(nil, 0, &count), EG_RESOURCE_INVALID_ARGUMENT)
    }

    private var battery: [String: Any] {
        [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: true,
         kIOPSCurrentCapacityKey: 30, kIOPSMaxCapacityKey: 60, kIOPSIsChargingKey: false]
    }

    func testBatteryCapacityUsesRatioAndPowerSource() {
        let value = PowerObservation.parse(source: kIOPMBatteryPowerKey, descriptions: [battery])
        XCTAssertEqual(value.batteryPercent, 50)
        XCTAssertEqual(value.powerSource, .battery)
        XCTAssertEqual(value.isCharging, false)
        var charging = battery
        charging[kIOPSIsChargingKey] = true
        XCTAssertEqual(PowerObservation.parse(source: kIOPMACPowerKey, descriptions: [charging]).isCharging, true)
        var empty = battery
        empty[kIOPSCurrentCapacityKey] = 0
        XCTAssertEqual(PowerObservation.parse(source: nil, descriptions: [empty]).batteryPercent, 0)
    }

    func testMissingBatteryAndUPSDoNotInventInternalCapacity() {
        var ups = battery; ups[kIOPSTypeKey] = kIOPSUPSType
        let value = PowerObservation.parse(source: kIOPMUPSPowerKey, descriptions: [ups])
        XCTAssertNil(value.batteryPercent); XCTAssertEqual(value.powerSource, .ups)
        XCTAssertNil(PowerObservation.parse(source: nil, descriptions: []).powerSource)
        XCTAssertEqual(PowerObservation.parse(source: kIOPMACPowerKey, descriptions: []).powerSource, .ac)
        XCTAssertNil(PowerObservation.parse(source: "unknown", descriptions: []).powerSource)
        var absent = battery; absent[kIOPSIsPresentKey] = false
        XCTAssertNil(PowerObservation.parse(source: nil, descriptions: [absent]).batteryPercent)
        XCTAssertNil(PowerObservation.parse(source: nil, descriptions: [battery, battery]).batteryPercent)
        XCTAssertEqual(PowerObservation.parse(source: nil, descriptions: [ups, battery]).batteryPercent, 50)
    }

    func testMalformedBatteryValuesStayUnavailable() {
        for (key, value): (String, Any) in [
            (kIOPSCurrentCapacityKey, -1), (kIOPSCurrentCapacityKey, 61),
            (kIOPSCurrentCapacityKey, "30"), (kIOPSCurrentCapacityKey, true),
            (kIOPSCurrentCapacityKey, Double.nan), (kIOPSCurrentCapacityKey, Double.infinity),
            (kIOPSCurrentCapacityKey, 1.5), (kIOPSMaxCapacityKey, 0), (kIOPSMaxCapacityKey, -1),
            (kIOPSIsPresentKey, 1)
        ] {
            var invalid = battery; invalid[key] = value
            XCTAssertNil(PowerObservation.parse(source: kIOPMBatteryPowerKey, descriptions: [invalid]).batteryPercent)
        }
        var missing = battery; missing.removeValue(forKey: kIOPSCurrentCapacityKey)
        XCTAssertNil(PowerObservation.parse(source: nil, descriptions: [missing]).batteryPercent)
        missing = battery; missing.removeValue(forKey: kIOPSIsChargingKey)
        XCTAssertNil(PowerObservation.parse(source: nil, descriptions: [missing]).isCharging)
    }

    func testJSONRetainsExplicitNullsAndUnits() throws {
        let identity = try ProcessIdentity(rawSelf().identity)
        let data = try JSONEncoder().encode(sample(identity: identity))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertTrue(json["cpuPercentOfOneCore"] is NSNull)
        XCTAssertTrue(json["bundleIdentifier"] is NSNull)
        XCTAssertEqual(json["scope"] as? String, "main-process")
        XCTAssertEqual(json["residentBytes"] as? Int, 1234)
        let system = SystemSample(timestampMilliseconds: 1, monotonicNanoseconds: 1, network: nil,
            networkUnavailableReason: "unavailable", power: PowerObservation(batteryPercent: nil, powerSource: nil, isCharging: nil))
        let encoded = try JSONEncoder().encode(system)
        let systemJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertTrue(systemJSON["network"] is NSNull)
        let power = try XCTUnwrap(systemJSON["power"] as? [String: Any])
        for key in ["batteryPercent", "powerSource", "isCharging"] { XCTAssertTrue(power[key] is NSNull) }
        XCTAssertNil(system.networkDelta(since: system))
    }
}
