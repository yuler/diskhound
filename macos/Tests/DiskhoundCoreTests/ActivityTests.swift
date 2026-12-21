import XCTest
@testable import DiskhoundCore

final class ActivityTests: XCTestCase {
    func testForecastRequiresStableHistory() {
        let now = Date()
        let samples = (0...24).map { i in
            DiskSnapshot(timestamp: now.addingTimeInterval(Double(i - 24) * 3600), totalBytes: 100 << 30,
                         hardAvailableBytes: Int64(50 - i) << 30, importantAvailableBytes: 0,
                         purgeableBytes: 0, usedBytes: 0)
        }
        XCTAssertEqual(CapacityForecast.estimate(samples, criticalGB: 10, now: now)?.hoursRemaining, 16)
        XCTAssertNil(CapacityForecast.estimate(Array(samples.dropFirst()), criticalGB: 10, now: now))
        XCTAssertNil(CapacityForecast.estimate(samples, criticalGB: 10, now: now.addingTimeInterval(7200)))
    }

    func testHistoryOmitsCommandAndOutput() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try HistoryStore(databaseURL: url.appendingPathComponent("db"))
        let result = CleanupRunResult(recipe: CleanupRecipe(id: "id", name: "Name", description: "", command: "private"),
            exitCode: 1, stdout: "private", stderr: "private", beforeHardAvailableBytes: 0,
            afterHardAvailableBytes: 0, durationSeconds: 1)
        try store.recordCleanup(result)
        let record = try XCTUnwrap(store.fetchRecentAlerts().first)
        XCTAssertEqual(record.level, "cleanup.failed")
        XCTAssertFalse(String(describing: record).contains("private"))
    }
}
