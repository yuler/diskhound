import XCTest
import SQLite3
@testable import DiskhoundCore

final class MonitoringTests: XCTestCase {
    func testLegacyHistoryAndInterruptedCoverage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("history.db")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let now = Date()
        let legacy = """
        CREATE TABLE dir_samples (id INTEGER PRIMARY KEY, timestamp REAL, label TEXT, path TEXT, size_bytes INTEGER, exists_flag INTEGER);
        INSERT INTO dir_samples VALUES (1, \(now.timeIntervalSince1970 - 120), 'test', '/test', 40, 1);
        """
        XCTAssertEqual(sqlite3_exec(db, legacy, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let store = try HistoryStore(databaseURL: url)
        func record(_ seconds: Double, _ bytes: Int64, _ status: ScanStatus = .available) throws -> DirectoryDelta {
            try store.recordDirectorySamples([DirectorySample(timestamp: now.addingTimeInterval(seconds),
                label: "test", path: "/test", sizeBytes: bytes, exists: status == .available, status: status)])
            return try XCTUnwrap(store.fetchDirectoryDeltas().first)
        }
        XCTAssertEqual(try record(-90, 50).delta24hBytes, 10)
        let partial = try record(-70, 80, .partial)
        XCTAssertEqual(partial.status, .partial)
        XCTAssertTrue(partial.exists)
        XCTAssertEqual(partial.currentBytes, 80)
        XCTAssertFalse(partial.hasBaseline)
        XCTAssertFalse(try record(-50, 200).hasBaseline)
        XCTAssertEqual(try record(-20, 190).delta24hBytes, -10)
        XCTAssertEqual(try record(-10, 0, .denied).delta24hBytes, 0)
        let reopened = try HistoryStore(databaseURL: url)
        XCTAssertEqual(try reopened.fetchDirectoryDeltas(until: now.addingTimeInterval(-15)).first?.delta24hBytes, -10)
        XCTAssertEqual(try reopened.fetchDirectoryDeltas().first?.status, .denied)
    }

    func testMeasurementAndOverlaps() {
        XCTAssertEqual(DirectoryScanner.measurement(atPath: "/missing-" + UUID().uuidString).1, .missing)
        XCTAssertEqual(DirectoryScanner.measurement(atPath: "-invalid").1, .failed)
        XCTAssertEqual(DirectoryScanner.distinctRoots(["/tmp/foo/bar", "/tmp/foo", "/tmp/foo", "/tmp/foobar"]).count, 2)
    }
}
