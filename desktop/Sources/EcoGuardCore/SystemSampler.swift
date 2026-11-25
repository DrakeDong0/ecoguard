import CResource
import Foundation
import IOKit.ps

public struct NetworkInterfaceCounters: Encodable, Equatable {
    public let index: UInt32
    public let name: String
    public let receivedBytes: UInt64
    public let sentBytes: UInt64
}

public struct NetworkDelta: Encodable, Equatable {
    public let receivedBytes: UInt64
    public let sentBytes: UInt64
}

public struct NetworkCounters: Encodable {
    public let interfaces: [NetworkInterfaceCounters]
    public let receivedBytes: UInt64
    public let sentBytes: UInt64
    public let scope = "system-en-interfaces"

    init?(interfaces: [NetworkInterfaceCounters]) {
        guard !interfaces.isEmpty, Set(interfaces.map(\.name)).count == interfaces.count,
              Set(interfaces.map(\.index)).count == interfaces.count,
              interfaces.allSatisfy({ interface in
                  let suffix = interface.name.dropFirst(2)
                  return interface.index > 0 && interface.name.hasPrefix("en") && !suffix.isEmpty &&
                      suffix.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
              }) else { return nil }
        var rx: UInt64 = 0, tx: UInt64 = 0
        for interface in interfaces {
            let (nextRX, overflowRX) = rx.addingReportingOverflow(interface.receivedBytes)
            let (nextTX, overflowTX) = tx.addingReportingOverflow(interface.sentBytes)
            guard !overflowRX, !overflowTX else { return nil }
            rx = nextRX; tx = nextTX
        }
        self.interfaces = interfaces.sorted { $0.name < $1.name }
        receivedBytes = rx; sentBytes = tx
    }

    public func delta(since previous: NetworkCounters) -> NetworkDelta? {
        guard interfaces.count == previous.interfaces.count else { return nil }
        // Comparing only totals could hide a reset on one interface behind
        // traffic on another. Reject changed membership, indices and rollbacks.
        for (current, old) in zip(interfaces, previous.interfaces) {
            guard current.name == old.name, current.index == old.index,
                  current.receivedBytes >= old.receivedBytes, current.sentBytes >= old.sentBytes else { return nil }
        }
        return NetworkDelta(receivedBytes: receivedBytes - previous.receivedBytes,
                            sentBytes: sentBytes - previous.sentBytes)
    }
}

public enum PowerSource: String, Encodable { case ac, battery, ups }

public struct PowerObservation: Encodable {
    public let batteryPercent: Double?
    public let powerSource: PowerSource?
    public let isCharging: Bool?

    enum CodingKeys: String, CodingKey { case batteryPercent, powerSource, isCharging, scope }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(batteryPercent, forKey: .batteryPercent)
        try c.encode(powerSource, forKey: .powerSource)
        try c.encode(isCharging, forKey: .isCharging)
        try c.encode("system", forKey: .scope)
    }

    // IOKit dictionaries may omit keys. External UPS/accessory capacities are
    // never substituted for the Mac's internal battery.
    static func parse(source: String?, descriptions: [[String: Any]]) -> PowerObservation {
        let power: PowerSource?
        switch source {
        case kIOPMACPowerKey: power = .ac
        case kIOPMBatteryPowerKey: power = .battery
        case kIOPMUPSPowerKey: power = .ups
        default: power = nil
        }
        let batteries = descriptions.filter { ($0[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType }
        guard batteries.count == 1, let battery = batteries.first,
              boolean(battery[kIOPSIsPresentKey]) == true else {
            return PowerObservation(batteryPercent: nil, powerSource: power, isCharging: nil)
        }
        var percent: Double?
        if let current = number(battery[kIOPSCurrentCapacityKey]),
           let maximum = number(battery[kIOPSMaxCapacityKey]),
           maximum > 0, current >= 0, current <= maximum {
            percent = current / maximum * 100
        }
        return PowerObservation(batteryPercent: percent, powerSource: power,
                                isCharging: boolean(battery[kIOPSIsChargingKey]))
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFNumberGetTypeID(),
              n.doubleValue.isFinite, n.doubleValue.rounded() == n.doubleValue else { return nil }
        return n.doubleValue
    }

    private static func boolean(_ value: Any?) -> Bool? {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }
}

public struct SystemSample: Encodable {
    public let timestampMilliseconds: Int64
    public let monotonicNanoseconds: UInt64
    public let network: NetworkCounters?
    public let networkUnavailableReason: String?
    public let power: PowerObservation

    public func networkDelta(since previous: SystemSample) -> NetworkDelta? {
        guard monotonicNanoseconds > previous.monotonicNanoseconds,
              let network, let old = previous.network else { return nil }
        return network.delta(since: old)
    }

    enum CodingKeys: String, CodingKey {
        case timestampMilliseconds, monotonicNanoseconds, network, networkUnavailableReason, power
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(timestampMilliseconds, forKey: .timestampMilliseconds)
        try c.encode(monotonicNanoseconds, forKey: .monotonicNanoseconds)
        try c.encode(network, forKey: .network)
        try c.encode(networkUnavailableReason, forKey: .networkUnavailableReason)
        try c.encode(power, forKey: .power)
    }
}

public struct SystemSampler {
    public init() {}

    public func sample() -> SystemSample {
        let network: NetworkCounters?
        let reason: String?
        do { network = try Self.readNetwork(); reason = nil }
        catch let error as ResourceReadError { network = nil; reason = error.rawValue }
        catch { network = nil; reason = ResourceReadError.unavailable.rawValue }
        return SystemSample(timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000),
                            monotonicNanoseconds: DispatchTime.now().uptimeNanoseconds,
                            network: network, networkUnavailableReason: reason, power: Self.readPower())
    }

    private static func readNetwork() throws -> NetworkCounters {
        var raw = [EGNetworkInterface](repeating: EGNetworkInterface(), count: 256)
        var count = 0
        let status = raw.withUnsafeMutableBufferPointer { buffer in
            eg_read_network(buffer.baseAddress, buffer.count, &count)
        }
        guard status == EG_RESOURCE_OK else { throw ResourceReadError(status) }
        let interfaces = raw.prefix(count).map { value -> NetworkInterfaceCounters in
            var name = value.name
            let string = withUnsafeBytes(of: &name) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            return NetworkInterfaceCounters(index: value.index, name: string,
                receivedBytes: value.received_bytes, sentBytes: value.sent_bytes)
        }
        guard let counters = NetworkCounters(interfaces: interfaces) else { throw ResourceReadError.unavailable }
        return counters
    }

    private static func readPower() -> PowerObservation {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return PowerObservation(batteryPercent: nil, powerSource: nil, isCharging: nil)
        }
        let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        let descriptions = sources.compactMap { handle -> [String: Any]? in
            IOPSGetPowerSourceDescription(info, handle)?.takeUnretainedValue() as? [String: Any]
        }
        return PowerObservation.parse(source: source, descriptions: descriptions)
    }
}
