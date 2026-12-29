import Foundation
import XCTest
@testable import DiskhoundCore

final class DiskGaugeAndFormattingTests: XCTestCase {
    func testByteFormatting() {
        XCTAssertEqual(ByteFormatting.compact(0), "0B")
        XCTAssertEqual(ByteFormatting.compact(1_073_741_824), "1.0G")
        XCTAssertEqual(ByteFormatting.human(1_073_741_824), "1.00 GB")
        XCTAssertEqual(ByteFormatting.signedDelta(0), "0 B")
        XCTAssertEqual(ByteFormatting.signedDelta(1_048_576), "+1.0 MB")
    }

    func testDiskGaugeThresholds() {
        let ok = DiskGaugeState.evaluate(totalGB: 100, hardAvailableGB: 50, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(ok.level, .ok)
        XCTAssertLessThan(ok.progress, DiskGaugeState.greenEnd)

        let warn = DiskGaugeState.evaluate(totalGB: 100, hardAvailableGB: 7.5, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(warn.level, .warning)
        XCTAssertGreaterThan(warn.progress, DiskGaugeState.greenEnd)
        XCTAssertLessThan(warn.progress, DiskGaugeState.yellowEnd)

        let crit = DiskGaugeState.evaluate(totalGB: 100, hardAvailableGB: 2.5, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(crit.level, .critical)
        XCTAssertGreaterThan(crit.progress, DiskGaugeState.yellowEnd)
    }

    func testDiskhoundPathsEnvOverrides() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let paths = DiskhoundPaths.resolved(
            isDev: true,
            home: home,
            environment: [
                "DISKHOUND_CONFIG_DIR": "/tmp/dh-cfg",
                "DISKHOUND_DATA_DIR": "/tmp/dh-data",
                "DISKHOUND_RUNTIME_DIR": "/tmp/dh-run",
            ]
        )
        XCTAssertEqual(paths.configFile.path, "/tmp/dh-cfg/config.toml")
        XCTAssertEqual(paths.historyDB.path, "/tmp/dh-data/history.db")
        XCTAssertEqual(paths.daemonSock.path, "/tmp/dh-run/daemon.sock")
        XCTAssertEqual(paths.daemonLock.path, "/tmp/dh-run/daemon.lock")
    }
}
