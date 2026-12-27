import DiskhoundSync
import Foundation
import XCTest
@testable import DiskhoundCore

// Command dispatch, replay, busy, and cancel tests live in RemoteSyncCommandTests.swift.

final class RemoteSyncTests: XCTestCase {
    func testRemoteConfigTOMLRoundTripAndBackwardCompat() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dh-remote-cfg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = DiskhoundPaths(
            configDirectory: tmp.appendingPathComponent("config"),
            dataDirectory: tmp.appendingPathComponent("data")
        )
        let store = ConfigStore(paths: paths)
        try paths.ensureDirectoriesExist()

        // Legacy config.toml without [remote] section must load defaults cleanly.
        let legacyTOML = """
        [general]
        volume_path = "/"
        retention_days = 30

        [thresholds]
        warning_gb = 15.0
        critical_gb = 5.0
        """
        try legacyTOML.write(to: paths.configFile, atomically: true, encoding: .utf8)
        let legacyLoaded = store.loadConfig()
        XCTAssertEqual(legacyLoaded.remote, RemoteConfig())
        XCTAssertFalse(legacyLoaded.remote.enabled)
        XCTAssertFalse(legacyLoaded.remote.remoteControl)

        // Full round-trip with custom [remote] values.
        var cfg = DiskhoundConfig()
        cfg.remote = RemoteConfig(
            enabled: true,
            remoteControl: true,
            relayURL: "https://relay.example.com",
            alwaysOn: true,
            heartbeatSeconds: 120,
            bundleSeconds: 300
        )
        try store.saveConfig(cfg)
        let loaded = store.loadConfig()
        XCTAssertEqual(loaded.remote, cfg.remote)
    }

    func testCleanupRemotePolicyAndTOMLRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dh-remote-clean-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = DiskhoundPaths(
            configDirectory: tmp.appendingPathComponent("config"),
            dataDirectory: tmp.appendingPathComponent("data")
        )
        let store = ConfigStore(paths: paths)

        let builtInSafe = try XCTUnwrap(CleanupRecipe.defaultRecipes.first { $0.id == "homebrew-cache" })
        let builtInModerate = try XCTUnwrap(CleanupRecipe.defaultRecipes.first { $0.id == "docker-prune" })
        let builtInCaution = try XCTUnwrap(CleanupRecipe.defaultRecipes.first { $0.id == "gh-runner-work" })
        let customSafe = CleanupRecipe(
            id: "custom-safe",
            name: "Custom Safe",
            description: "User script",
            command: "echo hi",
            risk: .safe
        )

        XCTAssertTrue(builtInSafe.isBuiltInDefault)
        XCTAssertTrue(builtInSafe.effectiveAllowRemote(isCustom: false))
        XCTAssertTrue(builtInSafe.canPinQuickAction(isCustom: false))

        XCTAssertFalse(builtInModerate.effectiveAllowRemote(isCustom: false))
        XCTAssertFalse(builtInModerate.canPinQuickAction(isCustom: false))
        XCTAssertFalse(builtInCaution.effectiveAllowRemote(isCustom: false))
        XCTAssertFalse(builtInCaution.canPinQuickAction(isCustom: false))

        XCTAssertFalse(customSafe.isBuiltInDefault)
        XCTAssertFalse(customSafe.effectiveAllowRemote(isCustom: true))
        XCTAssertFalse(customSafe.canPinQuickAction(isCustom: true))

        var pinnedBuiltIn = builtInSafe
        pinnedBuiltIn.allowRemote = true
        pinnedBuiltIn.pinnedQuickAction = true

        var disabledBuiltIn = try XCTUnwrap(CleanupRecipe.defaultRecipes.first { $0.id == "go-build-cache" })
        disabledBuiltIn.allowRemote = false
        XCTAssertFalse(disabledBuiltIn.effectiveAllowRemote(isCustom: false))
        XCTAssertTrue(disabledBuiltIn.isBuiltInDefault)

        var optedInCustom = customSafe
        optedInCustom.allowRemote = true
        XCTAssertTrue(optedInCustom.effectiveAllowRemote(isCustom: true))
        XCTAssertFalse(optedInCustom.canPinQuickAction(isCustom: true))

        try store.saveRecipes([pinnedBuiltIn, disabledBuiltIn, optedInCustom, customSafe])
        let loaded = store.loadRecipes()
        XCTAssertEqual(loaded, [pinnedBuiltIn, disabledBuiltIn, optedInCustom, customSafe])
    }

    func testDetailBundleAggregationAndNoCommandLeak() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dh-remote-bundle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let historyStore = try HistoryStore(databaseURL: tmp.appendingPathComponent("history.db"))
        let now = Date(timeIntervalSince1970: 1_750_000_000)

        let samples: [DiskSnapshot] = [
            DiskSnapshot(
                timestamp: now.addingTimeInterval(-3 * 86400 + 60),
                totalBytes: 500_000_000_000,
                hardAvailableBytes: 80_000_000_000,
                importantAvailableBytes: 90_000_000_000,
                purgeableBytes: 10_000_000_000,
                usedBytes: 420_000_000_000,
                vmSwapUsedBytes: 1_000_000_000
            ),
            DiskSnapshot(
                timestamp: now.addingTimeInterval(-3 * 86400 + 120),
                totalBytes: 500_000_000_000,
                hardAvailableBytes: 78_000_000_000,
                importantAvailableBytes: 88_000_000_000,
                purgeableBytes: 10_000_000_000,
                usedBytes: 422_000_000_000,
                vmSwapUsedBytes: 1_500_000_000
            ),
            DiskSnapshot(
                timestamp: now.addingTimeInterval(-3600 + 10),
                totalBytes: 500_000_000_000,
                hardAvailableBytes: 60_000_000_000,
                importantAvailableBytes: 65_000_000_000,
                purgeableBytes: 5_000_000_000,
                usedBytes: 440_000_000_000,
                vmSwapUsedBytes: 2_000_000_000
            ),
            DiskSnapshot(
                timestamp: now.addingTimeInterval(-3600 + 600),
                totalBytes: 500_000_000_000,
                hardAvailableBytes: 59_000_000_000,
                importantAvailableBytes: 64_000_000_000,
                purgeableBytes: 5_000_000_000,
                usedBytes: 441_000_000_000,
                vmSwapUsedBytes: 2_200_000_000
            ),
            DiskSnapshot(
                timestamp: now.addingTimeInterval(-60),
                totalBytes: 500_000_000_000,
                hardAvailableBytes: 55_000_000_000,
                importantAvailableBytes: 60_000_000_000,
                purgeableBytes: 5_000_000_000,
                usedBytes: 445_000_000_000,
                vmSwapUsedBytes: 2_500_000_000
            ),
        ]
        for snap in samples {
            try historyStore.recordDiskSnapshot(snap)
        }

        let secretCmd = "rm -rf /tmp/super-secret-cmd-marker"
        let customRecipe = CleanupRecipe(
            id: "custom-secret",
            name: "Secret Cleanup",
            description: "Should not leak shell command",
            command: secretCmd,
            risk: .safe
        )
        let builtIn = try XCTUnwrap(CleanupRecipe.defaultRecipes.first { $0.id == "homebrew-cache" })

        let bundle = try RemoteTelemetryBuilder.buildDetailBundle(
            now: now,
            historyStore: historyStore,
            deltas: [
                DirectoryDelta(label: "Downloads", path: "~/Downloads", currentBytes: 2_000_000_000, delta24hBytes: 500_000_000, hasBaseline: true, exists: true),
            ],
            config: DiskhoundConfig(),
            recipes: [builtIn, customRecipe]
        )

        XCTAssertEqual(bundle.history24h.count, 2)
        XCTAssertEqual(bundle.history7d.count, 2)
        XCTAssertEqual(bundle.watchedDirectories.count, 1)
        XCTAssertEqual(bundle.cleanups.count, 2)
        XCTAssertTrue(bundle.cleanups[0].allowRemote)
        XCTAssertFalse(bundle.cleanups[1].allowRemote)

        let jsonData = try DiskhoundJSON.makeEncoder().encode(bundle)
        let jsonString = String(decoding: jsonData, as: UTF8.self)
        XCTAssertFalse(jsonString.contains(secretCmd))
        XCTAssertFalse(jsonString.contains("brew cleanup"))
    }
}
