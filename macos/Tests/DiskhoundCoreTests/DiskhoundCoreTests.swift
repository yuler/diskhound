import Foundation
import XCTest
@testable import DiskhoundCore

final class DiskhoundCoreTests: XCTestCase {
    func testConfigAndRecipesTOMLRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("diskhound-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = DiskhoundPaths(
            configDirectory: tmp.appendingPathComponent("config"),
            dataDirectory: tmp.appendingPathComponent("data")
        )
        let store = ConfigStore(paths: paths)

        var cfg = DiskhoundConfig()
        cfg.warningGB = 12.5
        cfg.criticalGB = 4.0
        cfg.alertCommand = #"beep send --title "$DISKHOUND_TITLE" "$DISKHOUND_BODY""#
        cfg.alertWebhookURL = "https://example.com/hook"
        cfg.watchedDirectories = [
            WatchedDirectory(label: "Runner Work", path: "~/actions-runner/_work"),
            WatchedDirectory(label: "DerivedData", path: "~/Library/Developer/Xcode/DerivedData"),
        ]

        try store.saveConfig(cfg)
        let loaded = store.loadConfig()
        XCTAssertEqual(loaded, cfg)

        let recipes = CleanupRecipe.defaultRecipes
        try store.saveRecipes(recipes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.cleanupFile.path))
        let loadedRecipes = store.loadRecipes()
        XCTAssertEqual(loadedRecipes, recipes)
    }

    func testCleanupTomlMigrationAndEmptyPersistence() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("diskhound-cleanup-mig-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = DiskhoundPaths(
            configDirectory: tmp.appendingPathComponent("config"),
            dataDirectory: tmp.appendingPathComponent("data")
        )
        try paths.ensureDirectoriesExist()

        let legacyTOML = """
        [[recipes]]
        id = "custom-legacy"
        name = "Legacy Cleanup"
        description = "Migrated from recipes.toml"
        command = "echo clean"
        target_paths = ["~/tmp"]
        risk = "moderate"
        """
        try legacyTOML.write(to: paths.legacyRecipesFile, atomically: true, encoding: .utf8)

        let store = ConfigStore(paths: paths)
        let migrated = store.loadRecipes()
        XCTAssertEqual(migrated.count, 1)
        XCTAssertEqual(migrated[0].id, "custom-legacy")
        XCTAssertEqual(migrated[0].risk, .moderate)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.cleanupFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.legacyRecipesFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.configDirectory.appendingPathComponent("recipes.toml.bak").path))

        // Deleting all cleanup items must keep cleanup.toml empty instead of resurrecting defaults.
        try store.saveRecipes([])
        XCTAssertEqual(store.loadRecipes(), [])
    }

    func testAlertEvaluatorEscalationCooldownAndRecovery() {
        let evaluator = AlertEvaluator()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Healthy -> no alert
        let d0 = evaluator.evaluate(hardAvailableGB: 25, warningGB: 10, criticalGB: 5, cooldownMinutes: 30, now: t0)
        XCTAssertFalse(d0.shouldFire)
        XCTAssertEqual(d0.level, .ok)

        // Drop to warning -> immediate alert
        let d1 = evaluator.evaluate(hardAvailableGB: 9.0, warningGB: 10, criticalGB: 5, cooldownMinutes: 30, now: t0.addingTimeInterval(60))
        XCTAssertTrue(d1.shouldFire)
        XCTAssertEqual(d1.level, .warning)
        XCTAssertFalse(d1.isRecovery)

        // Stay warning within cooldown -> suppressed
        let d2 = evaluator.evaluate(hardAvailableGB: 8.0, warningGB: 10, criticalGB: 5, cooldownMinutes: 30, now: t0.addingTimeInterval(300))
        XCTAssertFalse(d2.shouldFire)

        // Escalate warning -> critical during cooldown -> fires immediately!
        let d3 = evaluator.evaluate(hardAvailableGB: 4.2, warningGB: 10, criticalGB: 5, cooldownMinutes: 30, now: t0.addingTimeInterval(360))
        XCTAssertTrue(d3.shouldFire)
        XCTAssertEqual(d3.level, .critical)

        // Stay critical within cooldown -> suppressed
        let d4 = evaluator.evaluate(hardAvailableGB: 4.0, warningGB: 10, criticalGB: 5, cooldownMinutes: 30, now: t0.addingTimeInterval(900))
        XCTAssertFalse(d4.shouldFire)

        // Stay critical after cooldown (31 min later) -> fires again
        let d5 = evaluator.evaluate(hardAvailableGB: 3.9, warningGB: 10, criticalGB: 5, cooldownMinutes: 30, now: t0.addingTimeInterval(360 + 31 * 60))
        XCTAssertTrue(d5.shouldFire)
        XCTAssertEqual(d5.level, .critical)

        // Recover back to ok -> fires recovery
        let d6 = evaluator.evaluate(hardAvailableGB: 15.0, warningGB: 10, criticalGB: 5, cooldownMinutes: 30, now: t0.addingTimeInterval(360 + 32 * 60))
        XCTAssertTrue(d6.shouldFire)
        XCTAssertTrue(d6.isRecovery)
        XCTAssertEqual(d6.level, .ok)
    }

    func testHistoryStoreRecordDeltaAndPrune() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("diskhound-db-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = try HistoryStore(databaseURL: tmp.appendingPathComponent("history.db"))
        let now = Date()

        let oldSnap = DiskSnapshot(
            timestamp: now.addingTimeInterval(-100 * 86400),
            totalBytes: 250_000_000_000,
            hardAvailableBytes: 50_000_000_000,
            importantAvailableBytes: 60_000_000_000,
            purgeableBytes: 10_000_000_000,
            usedBytes: 200_000_000_000
        )
        let recentSnap = DiskSnapshot(
            timestamp: now.addingTimeInterval(-60),
            totalBytes: 250_000_000_000,
            hardAvailableBytes: 8_000_000_000,
            importantAvailableBytes: 12_000_000_000,
            purgeableBytes: 4_000_000_000,
            usedBytes: 242_000_000_000
        )
        try store.recordDiskSnapshot(oldSnap)
        try store.recordDiskSnapshot(recentSnap)

        try store.recordDirectorySamples([
            DirectorySample(timestamp: now.addingTimeInterval(-3600), label: "Runner", path: "~/actions-runner/_work", sizeBytes: 1_000_000_000, exists: true)
        ])
        try store.recordDirectorySamples([
            DirectorySample(timestamp: now.addingTimeInterval(-60), label: "Runner", path: "~/actions-runner/_work", sizeBytes: 3_500_000_000, exists: true)
        ])

        let deltas = try store.fetchDirectoryDeltas(lookbackHours: 24)
        XCTAssertEqual(deltas.count, 1)
        XCTAssertEqual(deltas[0].currentBytes, 3_500_000_000)
        XCTAssertEqual(deltas[0].delta24hBytes, 2_500_000_000)

        try store.pruneOldRecords(retentionDays: 90, now: now)
        let allSamples = try store.fetchDiskSamples(since: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(allSamples.count, 1)
        XCTAssertEqual(allSamples[0].hardAvailableBytes, 8_000_000_000)
    }

    func testDiskMetricsRootVolume() throws {
        let snap = try DiskMetrics.sample(volumePath: "/")
        XCTAssertGreaterThan(snap.totalBytes, 0)
        XCTAssertGreaterThanOrEqual(snap.hardAvailableBytes, 0)
        XCTAssertGreaterThanOrEqual(snap.purgeableBytes, 0)
    }

    func testCommandHookReceivesEnvAndJSON() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("diskhound-hook-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let payload = AlertPayload(
            event: "test",
            level: .warning,
            title: "Test Title",
            body: "Test Body",
            volumePath: "/",
            hardAvailableBytes: ByteFormatting.fromGB(8.5),
            purgeableBytes: ByteFormatting.fromGB(2.0),
            totalBytes: ByteFormatting.fromGB(250.0),
            warningGB: 10,
            criticalGB: 5,
            topDirectories: []
        )

        let cmd = "printf '%s|%s|' \"$DISKHOUND_LEVEL\" \"$DISKHOUND_TITLE\" > \(tmp.path) && cat >> \(tmp.path)"
        let err = AlertDispatcher.runCommandHook(command: cmd, payload: payload)
        XCTAssertNil(err)

        let captured = try String(contentsOf: tmp, encoding: .utf8)
        XCTAssertTrue(captured.hasPrefix("warning|Test Title|{"))
        XCTAssertTrue(captured.contains("\"event\":\"test\""))
    }

    func testCleanupExecutorEnrichedPathIncludesMiseShimsAndDeduplicates() {
        let fakeHome = URL(fileURLWithPath: "/Users/example")
        let path = CleanupExecutor.enrichedPath(
            existingPath: "/usr/bin:/custom/bin:/opt/homebrew/bin",
            homeDirectory: fakeHome
        )
        let parts = path.split(separator: ":").map(String.init)
        XCTAssertTrue(parts.contains("/Users/example/.local/share/mise/shims"))
        XCTAssertTrue(parts.contains("/Users/example/.local/bin"))
        XCTAssertTrue(parts.contains("/opt/homebrew/bin"))
        XCTAssertTrue(parts.contains("/custom/bin"))
        XCTAssertEqual(parts.count, Set(parts).count)
    }

    func testCleanupExecutorRunsInWritableHomeDirectory() {
        let recipe = CleanupRecipe(
            id: "pwd-check",
            name: "PWD Check",
            description: "Check cwd",
            command: "pwd"
        )
        let result = CleanupExecutor.run(recipe: recipe)
        XCTAssertEqual(result.exitCode, 0)
        let cwd = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotEqual(cwd, "/")
        XCTAssertEqual(cwd, DiskhoundPaths.realHomeDirectory().path)
    }

    func testDiskGaugeStateThresholdAnchoredMapping() {
        // 500 GB disk with 10 GB warning and 5 GB critical
        let empty = DiskGaugeState.evaluate(totalGB: 500, hardAvailableGB: 500, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(empty.level, .ok)
        XCTAssertEqual(empty.progress, 0.0, accuracy: 0.0001)

        // Halfway through green zone: used = 245 GB out of 490 GB -> 0.5 * 0.7 = 0.35
        let midGreen = DiskGaugeState.evaluate(totalGB: 500, hardAvailableGB: 255, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(midGreen.level, .ok)
        XCTAssertEqual(midGreen.progress, 0.35, accuracy: 0.0001)

        // Exactly at warning threshold (10 GB) -> warning, 0.70
        let atWarn = DiskGaugeState.evaluate(totalGB: 500, hardAvailableGB: 10, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(atWarn.level, .warning)
        XCTAssertEqual(atWarn.progress, 0.70, accuracy: 0.0001)

        // Halfway through yellow zone (7.5 GB) -> warning, 0.80
        let midYellow = DiskGaugeState.evaluate(totalGB: 500, hardAvailableGB: 7.5, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(midYellow.level, .warning)
        XCTAssertEqual(midYellow.progress, 0.80, accuracy: 0.0001)

        // Exactly at critical threshold (5 GB) -> critical, 0.90
        let atCrit = DiskGaugeState.evaluate(totalGB: 500, hardAvailableGB: 5, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(atCrit.level, .critical)
        XCTAssertEqual(atCrit.progress, 0.90, accuracy: 0.0001)

        // Halfway through red zone (2.5 GB) -> critical, 0.95
        let midRed = DiskGaugeState.evaluate(totalGB: 500, hardAvailableGB: 2.5, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(midRed.level, .critical)
        XCTAssertEqual(midRed.progress, 0.95, accuracy: 0.0001)
        XCTAssertEqual(midRed.fillFraction(forSegment: 8), 1.0, accuracy: 0.0001)
        XCTAssertEqual(midRed.fillFraction(forSegment: 9), 0.5, accuracy: 0.0001)

        // Completely full (0 GB free) -> critical, 1.0
        let full = DiskGaugeState.evaluate(totalGB: 500, hardAvailableGB: 0, warningGB: 10, criticalGB: 5)
        XCTAssertEqual(full.level, .critical)
        XCTAssertEqual(full.progress, 1.0, accuracy: 0.0001)

        // Segment zone layout: 7 green, 2 yellow, 1 red
        for i in 0..<7 { XCTAssertEqual(DiskGaugeState.zone(forSegment: i), .ok) }
        for i in 7..<9 { XCTAssertEqual(DiskGaugeState.zone(forSegment: i), .warning) }
        XCTAssertEqual(DiskGaugeState.zone(forSegment: 9), .critical)
    }

    func testDiskhoundPathsDevIsolation() {
        let home = URL(fileURLWithPath: "/tmp/diskhound-home", isDirectory: true)
        let prod = DiskhoundPaths.resolved(isDev: false, home: home)
        let dev = DiskhoundPaths.resolved(isDev: true, home: home)

        XCTAssertEqual(prod.dataDirectory.path, "/tmp/diskhound-home/Library/Application Support/diskhound")
        XCTAssertEqual(dev.dataDirectory.path, "/tmp/diskhound-home/Library/Application Support/diskhound-dev")
        XCTAssertEqual(prod.historyDB.path, "/tmp/diskhound-home/Library/Application Support/diskhound/history.db")
        XCTAssertEqual(dev.historyDB.path, "/tmp/diskhound-home/Library/Application Support/diskhound-dev/history.db")
    }
}
