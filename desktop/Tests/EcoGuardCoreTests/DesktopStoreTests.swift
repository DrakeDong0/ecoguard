import Darwin
import XCTest
@testable import EcoGuardCore

final class DesktopStoreTests: XCTestCase {
    private func withStore(_ body: (DesktopStore) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(DesktopStore(directory: root))
    }

    private func permissions(_ path: String) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        return try XCTUnwrap(attributes[.posixPermissions] as? Int)
    }

    func testMissingFileDefaultsAndAtomicRoundTripWithPrivatePermissions() throws {
        try withStore { store in
            XCTAssertNil(store.load().warning)
            XCTAssertEqual(store.load().state.preferences, DesktopPreferences())
            var state = DesktopState()
            state.preferences.idleMinutes = 5
            state.preferences.enrolledBundleIDs = ["org.example.Workload"]
            let sample = try ProcessSampler().sample(pid: getpid())
            state.append(samples: [sample], events: [DesktopEvent(timestampMilliseconds: 1, identity: sample.identity,
                bundleIdentifier: "org.example.Workload", action: .dismissed)])
            try store.save(state)
            let loaded = store.load()
            XCTAssertNil(loaded.warning)
            XCTAssertEqual(loaded.state.preferences, state.preferences)
            XCTAssertEqual(loaded.state.samples.first?.identity, sample.identity)
            XCTAssertEqual(loaded.state.samples.first?.residentBytes, sample.residentBytes)
            XCTAssertNil(loaded.state.samples.first?.cpuPercentOfOneCore)
            XCTAssertEqual(loaded.state.events.first?.action, .dismissed)
            XCTAssertEqual(try permissions(store.directory.path), 0o700)
            XCTAssertEqual(try permissions(store.fileURL.path), 0o600)
            state.preferences.idleMinutes = 60
            try store.save(state)
            XCTAssertEqual(store.load().state.preferences.idleMinutes, 60)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path), ["state.json"])
        }
    }

    func testRingsKeepNewestThousandAndRejectOversizedOnDiskCollections() throws {
        try withStore { store in
            let sample = try ProcessSampler().sample(pid: getpid())
            var state = DesktopState()
            state.append(samples: Array(repeating: sample, count: 1005), events: (1...1005).map {
                DesktopEvent(timestampMilliseconds: Int64($0), identity: sample.identity,
                             bundleIdentifier: "org.example.Workload", action: .recommendation)
            })
            XCTAssertEqual(state.samples.count, 1000)
            XCTAssertEqual(state.events.count, 1000)
            XCTAssertEqual(state.events.first?.timestampMilliseconds, 6)
            try store.save(state)
            XCTAssertEqual(store.load().state.events.last?.timestampMilliseconds, 1005)
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
            json["samples"] = Array(repeating: try XCTUnwrap((json["samples"] as? [Any])?.first), count: 1001)
            try JSONSerialization.data(withJSONObject: json).write(to: store.fileURL)
            XCTAssertNotNil(store.load().warning)
            XCTAssertTrue(store.load().state.samples.isEmpty)
        }
    }

    func testCorruptAndUnknownSchemasRecoverPausedWithoutOverwritingEvidence() throws {
        for content in ["{", "{}", "{\"schemaVersion\":99}"] {
            try withStore { store in
                try store.save(DesktopState())
                let corrupt = Data(content.utf8)
                try corrupt.write(to: store.fileURL)
                let loaded = store.load()
                XCTAssertNotNil(loaded.warning)
                XCTAssertFalse(loaded.state.preferences.enabled)
                XCTAssertTrue(loaded.state.preferences.enrolledBundleIDs.isEmpty)
                XCTAssertEqual(try Data(contentsOf: store.fileURL), corrupt)
            }
        }
    }

    func testInvalidPreferenceOrSampleRejectsEntireDocument() throws {
        try withStore { store in
            var state = DesktopState()
            state.append(samples: [try ProcessSampler().sample(pid: getpid())])
            for field in ["preferences", "identity", "cpu", "scope"] {
                try store.save(state)
                var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
                if field == "preferences" {
                    var preferences = try XCTUnwrap(json["preferences"] as? [String: Any])
                    preferences["enabled"] = "true"; json["preferences"] = preferences
                } else {
                    var samples = try XCTUnwrap(json["samples"] as? [[String: Any]])
                    if field == "cpu" { samples[0]["cpuPercentOfOneCore"] = -1 }
                    else if field == "scope" { samples[0]["scope"] = "all-processes" }
                    else {
                        var identity = try XCTUnwrap(samples[0]["identity"] as? [String: Any])
                        identity["userID"] = getuid() + 1; samples[0]["identity"] = identity
                    }
                    json["samples"] = samples
                }
                try JSONSerialization.data(withJSONObject: json).write(to: store.fileURL)
                XCTAssertNotNil(store.load().warning, field)
                XCTAssertFalse(store.load().state.preferences.enabled)
            }
        }
    }

    func testFailedSavePreservesPreviousDocument() throws {
        try withStore { store in
            try store.save(DesktopState())
            let original = try Data(contentsOf: store.fileURL)
            var invalid = DesktopState(); invalid.preferences.idleMinutes = -1
            XCTAssertThrowsError(try store.save(invalid))
            XCTAssertEqual(try Data(contentsOf: store.fileURL), original)
            XCTAssertNil(store.load().warning)
        }
    }

    func testSymlinkAndPublicFileAreRejectedWithoutReadingTargets() throws {
        try withStore { store in
            try store.save(DesktopState())
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.fileURL.path)
            XCTAssertNotNil(store.load().warning)
            try FileManager.default.removeItem(at: store.fileURL)
            let target = store.directory.appendingPathComponent("target.json")
            let evidence = Data("private unrelated data".utf8)
            try evidence.write(to: target)
            try FileManager.default.createSymbolicLink(at: store.fileURL, withDestinationURL: target)
            XCTAssertNotNil(store.load().warning)
            try store.save(DesktopState())
            XCTAssertEqual(try Data(contentsOf: target), evidence)
            XCTAssertNil(store.load().warning)
        }
    }

    func testSymlinkDirectoryAndOversizedFileAreRejected() throws {
        try withStore { store in
            try store.save(DesktopState())
            let handle = try FileHandle(forWritingTo: store.fileURL)
            try handle.truncate(atOffset: UInt64(DesktopStore.maximumBytes + 1)); try handle.close()
            XCTAssertNotNil(store.load().warning)
            let link = store.directory.appendingPathComponent("linked")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: store.directory)
            let linked = DesktopStore(directory: link)
            XCTAssertNotNil(linked.load().warning)
            XCTAssertThrowsError(try linked.save(DesktopState()))
        }
    }
}
