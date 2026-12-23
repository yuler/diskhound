import XCTest
@testable import DiskhoundCore

final class AttributionAndWatchTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("diskhound-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSwapAndSnapshotRoundTripInHistoryStore() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try HistoryStore(databaseURL: dir.appendingPathComponent("history.db"))
        let snap = DiskSnapshot(
            timestamp: Date(),
            volumePath: "/",
            totalBytes: 250_000_000_000,
            hardAvailableBytes: 5_000_000_000,
            importantAvailableBytes: 5_500_000_000,
            purgeableBytes: 500_000_000,
            usedBytes: 245_000_000_000,
            vmSwapUsedBytes: 3_100_000_000,
            vmSwapTotalBytes: 4_294_967_296,
            apfsSnapshotCount: 2
        )
        try store.recordDiskSnapshot(snap)

        let fetched = try store.fetchDiskSamples(since: Date().addingTimeInterval(-60))
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].vmSwapUsedBytes, 3_100_000_000)
        XCTAssertEqual(fetched[0].vmSwapTotalBytes, 4_294_967_296)
        XCTAssertEqual(fetched[0].apfsSnapshotCount, 2)
    }

    func testEventLogsRecordAndFilter() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try HistoryStore(databaseURL: dir.appendingPathComponent("history.db"))
        try store.recordEvent(DiskhoundEvent(
            type: .spike,
            severity: .warning,
            title: "Dropped 2.0 GB",
            summary: "VM Swap +1.5 GB"
        ))
        try store.recordEvent(DiskhoundEvent(
            type: .cleanup,
            severity: .info,
            title: "Cleaned brew",
            summary: "exit 0"
        ))

        let all = try store.fetchEvents(limit: 10)
        XCTAssertEqual(all.count, 2)

        let spikes = try store.fetchEvents(type: .spike, limit: 10)
        XCTAssertEqual(spikes.count, 1)
        XCTAssertEqual(spikes[0].title, "Dropped 2.0 GB")
    }

    func testWatchKindWarnMBAndPresets() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let paths = DiskhoundPaths(
            configDirectory: dir.appendingPathComponent("cfg", isDirectory: true),
            dataDirectory: dir.appendingPathComponent("data", isDirectory: true)
        )
        let store = ConfigStore(paths: paths)
        try store.ensureDefaultsExist()

        let entry = WatchedDirectory(label: "Codex Logs", path: "~/.codex", kind: .log, warnMB: 500)
        let (_, added) = try store.addWatchedDirectory(entry)
        XCTAssertTrue(added)

        let reloaded = store.loadConfig()
        let found = reloaded.watchedDirectories.first { $0.path == "~/.codex" }
        XCTAssertEqual(found?.kind, .log)
        XCTAssertEqual(found?.warnMB, 500)

        let presetRes = try store.applyWatchPreset(id: "ai-agents")
        XCTAssertNotNil(presetRes)
        // ~/.codex already added, so remaining 3 entries from ai-agents should be added
        XCTAssertEqual(presetRes?.added.count, 3)

        let (_, removed) = try store.removeWatchedDirectory(matching: "~/.codex")
        XCTAssertEqual(removed.count, 1)
    }

    func testAttributionScannerFindsRecentFilesInExtraRoots() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sub = dir.appendingPathComponent("Projects/demo", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let bigFile = sub.appendingPathComponent("artifact.bin")
        let data = Data(repeating: 0xAB, count: 2 * 1024 * 1024) // 2 MiB
        try data.write(to: bigFile)

        let report = AttributionScanner.diagnose(
            hours: 1.0,
            scope: .safe,
            extraRoots: [sub.path],
            homeDirectory: dir,
            includeSystemTemp: false,
            minFileBytes: 1 * 1024 * 1024
        )
        XCTAssertGreaterThanOrEqual(report.totalAttributedBytes, 2 * 1024 * 1024)
        XCTAssertTrue(report.topBuckets.contains { $0.path.contains("Projects/demo") })
        XCTAssertTrue(report.topFiles.contains { $0.path.contains("artifact.bin") })
    }
}
