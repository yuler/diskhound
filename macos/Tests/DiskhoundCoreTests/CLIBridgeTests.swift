import Foundation
import XCTest
@testable import DiskhoundCore

final class CLIBridgeTests: XCTestCase {
    func testCandidatePathPriorityOrder() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let bundle = URL(fileURLWithPath: "/Applications/Diskhound.app", isDirectory: true)
        let env = [
            "DISKHOUND_CLI_PATH": "~/custom/diskhound",
            "PATH": "/custom/bin:/usr/bin",
        ]

        let candidates = CLIBridge.candidatePaths(
            environment: env,
            bundleURL: bundle,
            homeDirectory: home
        )

        XCTAssertEqual(candidates[0], "/Users/tester/custom/diskhound")
        XCTAssertEqual(candidates[1], "/Applications/Diskhound.app/Contents/MacOS/diskhound")
        XCTAssertEqual(candidates[2], "/Applications/Diskhound.app/Contents/Helpers/diskhound")
        XCTAssertEqual(candidates[3], "/Users/tester/.local/bin/diskhound")
        XCTAssertEqual(candidates[4], "/opt/homebrew/bin/diskhound")
        XCTAssertEqual(candidates[5], "/usr/local/bin/diskhound")
        XCTAssertTrue(candidates.contains("/custom/bin/diskhound"))
    }

    func testCLIBridgeRunsExecutableAndDecodesJSON() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dh-cli-bridge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let script = dir.appendingPathComponent("mock-diskhound")
        let body = """
        #!/bin/sh
        if [ "$1" = "fail" ]; then
          echo "mock failure" >&2
          exit 7
        fi
        cat <<'EOF'
        {"unpaired":true}
        EOF
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let bridge = CLIBridge(binaryURL: script)
        let resp = try await bridge.runJSON(["remote", "unpair", "--json"], as: RemoteUnpairResponse.self)
        XCTAssertTrue(resp.unpaired)

        do {
            _ = try await bridge.run(["fail"])
            XCTFail("Expected nonZeroExit error")
        } catch let error as CLIBridgeError {
            if case let .nonZeroExit(code, stderr) = error {
                XCTAssertEqual(code, 7)
                XCTAssertTrue(stderr.contains("mock failure"))
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testDaemonSupervisorHeuristics() {
        XCTAssertTrue(DaemonSupervisor.isAlreadyRunningTermination(exitCode: 75, stderr: ""))
        XCTAssertTrue(DaemonSupervisor.isAlreadyRunningTermination(
            exitCode: 1,
            stderr: "error: another diskhound daemon is already running (pid 123)"
        ))
        // Clap uses exit code 2 for CLI usage errors; it must not be treated as externalDaemon.
        XCTAssertFalse(DaemonSupervisor.isAlreadyRunningTermination(exitCode: 2, stderr: "error: unexpected argument"))
        XCTAssertFalse(DaemonSupervisor.isAlreadyRunningTermination(exitCode: 1, stderr: "io error"))

        XCTAssertFalse(DaemonSupervisor.shouldResetBackoff(uptime: 0.5))
        XCTAssertTrue(DaemonSupervisor.shouldResetBackoff(uptime: DaemonSupervisor.healthyUptimeSeconds))

        XCTAssertEqual(DaemonSupervisor.backoffDelay(forAttempt: 1), 1.0)
        XCTAssertEqual(DaemonSupervisor.backoffDelay(forAttempt: 2), 2.0)
        XCTAssertEqual(DaemonSupervisor.backoffDelay(forAttempt: 3), 4.0)
        XCTAssertEqual(DaemonSupervisor.backoffDelay(forAttempt: 4), 8.0)
        XCTAssertEqual(DaemonSupervisor.backoffDelay(forAttempt: 5), 15.0)
    }

    func testProcessHandlePreLaunchTerminateReturnsTrue() {
        let handle = CLIProcessHandle()
        XCTAssertTrue(handle.terminate())
        XCTAssertTrue(handle.isTerminated)
        XCTAssertFalse(handle.terminate())
    }

    func testDecodeRustStatusAndConfigJSON() throws {
        let statusJSON = """
        {
          "level": "warning",
          "snapshot": {
            "timestamp": "2026-04-20T12:34:56.789012Z",
            "volumePath": "/",
            "totalBytes": 500000000000,
            "hardAvailableBytes": 8000000000,
            "importantAvailableBytes": 8000000000,
            "purgeableBytes": 2000000000,
            "usedBytes": 492000000000,
            "vmSwapUsedBytes": 1073741824,
            "vmSwapTotalBytes": 2147483648,
            "apfsSnapshotCount": 3
          },
          "warningGB": 10.0,
          "criticalGB": 5.0,
          "watchedDirectories": [
            {
              "label": "Downloads",
              "path": "~/Downloads",
              "currentBytes": 123456789,
              "hasBaseline": true,
              "delta24hBytes": 4096,
              "exists": true,
              "status": "available"
            }
          ]
        }
        """

        let decoder = CLIJSONCoding.makeDecoder()
        let status = try decoder.decode(StatusResponse.self, from: Data(statusJSON.utf8))
        XCTAssertEqual(status.level, .warning)
        XCTAssertEqual(status.snapshot.apfsSnapshotCount, 3)
        XCTAssertEqual(status.watchedDirectories.count, 1)
        XCTAssertEqual(status.watchedDirectories[0].status, .available)

        let configJSON = """
        {
          "configFile": "/Users/u/.config/diskhound/config.toml",
          "cleanupFile": "/Users/u/.config/diskhound/cleanup.toml",
          "historyDB": "/Users/u/Library/Application Support/diskhound/history.db",
          "runtimeDir": "/Users/u/Library/Application Support/diskhound",
          "config": {
            "volumePath": "/",
            "warningGB": 10.0,
            "criticalGB": 5.0,
            "sampleIntervalSeconds": 60,
            "directoryScanIntervalSeconds": 600,
            "cooldownMinutes": 30,
            "retentionDays": 90,
            "localNotificationsEnabled": true,
            "alertCommand": "",
            "alertWebhookURL": "",
            "watchedDirectories": [
              { "label": "Downloads", "path": "~/Downloads", "kind": "folder" }
            ],
            "spikeDropGB": 1.0,
            "spikeWindowMinutes": 10,
            "spikeCooldownMinutes": 30,
            "remote": {
              "enabled": false,
              "remoteControl": false,
              "relayURL": "https://relay.diskhound.yuler.dev",
              "alwaysOn": false,
              "heartbeatSeconds": 180,
              "bundleSeconds": 600
            }
          }
        }
        """
        let cfgResp = try decoder.decode(ConfigResponse.self, from: Data(configJSON.utf8))
        XCTAssertEqual(cfgResp.config.warningGB, 10.0)
        XCTAssertEqual(cfgResp.config.remote.relayURL, "https://relay.diskhound.yuler.dev")
    }

    func testDaemonSocketParsesAllNDJSONEvents() {
        let tickLine = """
        {"event":"tick","level":"ok","snapshot":{"timestamp":"2026-04-20T12:00:00Z","volumePath":"/","totalBytes":100,"hardAvailableBytes":50,"importantAvailableBytes":50,"purgeableBytes":0,"usedBytes":50,"vmSwapUsedBytes":0,"vmSwapTotalBytes":0,"apfsSnapshotCount":0},"didScanDirectories":true}
        """
        if case let .tick(level, snapshot, didScan) = DaemonSocketClient.parseEventLine(tickLine) {
            XCTAssertEqual(level, .ok)
            XCTAssertEqual(snapshot.hardAvailableBytes, 50)
            XCTAssertTrue(didScan)
        } else {
            XCTFail("Failed to parse tick event")
        }

        let alertLine = """
        {"event":"alert","payload":{"event":"alert","level":"critical","title":"CRITICAL","body":"Low space","host":"mac","volumePath":"/","hardAvailableBytes":1000,"hardAvailableGB":1.0,"purgeableBytes":0,"purgeableGB":0.0,"totalBytes":10000,"warningGB":10.0,"criticalGB":5.0,"topDirectories":[],"timestamp":"2026-04-20T12:00:00.123Z"}}
        """
        if case let .alert(payload) = DaemonSocketClient.parseEventLine(alertLine) {
            XCTAssertEqual(payload.level, .critical)
            XCTAssertEqual(payload.title, "CRITICAL")
        } else {
            XCTFail("Failed to parse alert event")
        }

        let spikeLine = """
        {"event":"spike","spike":{"id":42,"timestamp":"2026-04-20T12:05:00Z","type":"spike","severity":"warning","title":"Sudden drop","summary":"Dropped 2 GB","payloadJSON":"{}"}}
        """
        if case let .spike(evt) = DaemonSocketClient.parseEventLine(spikeLine) {
            XCTAssertEqual(evt.id, 42)
            XCTAssertEqual(evt.type, .spike)
        } else {
            XCTFail("Failed to parse spike event")
        }

        let reloadLine = #"{"event":"config_reloaded","timestamp":"2026-04-20T12:10:00Z"}"#
        if case .configReloaded = DaemonSocketClient.parseEventLine(reloadLine) {
            // ok
        } else {
            XCTFail("Failed to parse config_reloaded event")
        }

        let remoteStatusLine = #"{"event":"remote_status","status":{"connected":true,"deviceId":"dev-1","vaultId":"v-1"},"timestamp":"2026-04-20T12:11:00Z"}"#
        if case let .remoteStatus(status) = DaemonSocketClient.parseEventLine(remoteStatusLine) {
            XCTAssertTrue(status.connected)
            XCTAssertEqual(status.deviceId, "dev-1")
        } else {
            XCTFail("Failed to parse remote_status event")
        }

        let remoteCmdLine = #"{"event":"remote_command","commandId":"cmd-1","action":"refresh","recipeId":null,"timestamp":"2026-04-20T12:12:00Z"}"#
        if case let .remoteCommand(commandId, action, recipeId) = DaemonSocketClient.parseEventLine(remoteCmdLine) {
            XCTAssertEqual(commandId, "cmd-1")
            XCTAssertEqual(action, "refresh")
            XCTAssertNil(recipeId)
        } else {
            XCTFail("Failed to parse remote_command event")
        }

        XCTAssertNil(DaemonSocketClient.parseEventLine("not json"))
        XCTAssertNil(DaemonSocketClient.parseEventLine(#"{"event":"unknown"}"#))
    }

    func testRealCLIBinaryContracts() async throws {
        let envPath = ProcessInfo.processInfo.environment["DISKHOUND_CLI_PATH"]
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        let repoFallback = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DiskhoundCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("cli/target/debug/diskhound")
            .standardizedFileURL
            .path

        let binaryPath: String? = [envPath, repoFallback].compactMap { $0 }.first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
        guard let binaryPath else {
            throw XCTSkip("Rust diskhound binary not built; run `cargo build --manifest-path cli/Cargo.toml`")
        }

        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("dh-contract-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let configDir = tmpRoot.appendingPathComponent("config", isDirectory: true)
        let dataDir = tmpRoot.appendingPathComponent("data", isDirectory: true)
        let runDir = tmpRoot.appendingPathComponent("run", isDirectory: true)
        let bridge = CLIBridge(
            binaryURL: URL(fileURLWithPath: binaryPath),
            environment: [
                "DISKHOUND_CONFIG_DIR": configDir.path,
                "DISKHOUND_DATA_DIR": dataDir.path,
                "DISKHOUND_RUNTIME_DIR": runDir.path,
            ]
        )

        let cfgResp = try await bridge.runJSON(["config", "--json"], as: ConfigResponse.self)
        XCTAssertEqual(cfgResp.config.volumePath, "/")

        let statusResp = try await bridge.runJSON(["status", "--json"], as: StatusResponse.self)
        XCTAssertGreaterThan(statusResp.snapshot.totalBytes, 0)

        let cleanList = try await bridge.runJSON(["clean", "--json"], as: [CleanupItemResponse].self)
        XCTAssertFalse(cleanList.isEmpty)
        // Listing without --estimate must not walk target paths.
        XCTAssertTrue(cleanList.allSatisfy { $0.estimatedBytes == nil })

        let cleanEst = try await bridge.runJSON(["clean", "--estimate", "--json"], as: [CleanupItemResponse].self)
        if let pnpm = cleanEst.first(where: { $0.recipe.id == "pnpm-store-prune" }) {
            XCTAssertNil(pnpm.estimatedBytes)
        }
        if let docker = cleanEst.first(where: { $0.recipe.id == "docker-prune" }) {
            XCTAssertNil(docker.estimatedBytes)
        }

        let presets = try await bridge.runJSON(["watch", "presets", "list", "--json"], as: [WatchPreset].self)
        XCTAssertFalse(presets.isEmpty)

        let remoteStatus = try await bridge.runJSON(["remote", "status", "--json"], as: RemoteStatusResponse.self)
        XCTAssertFalse(remoteStatus.paired)

        struct SkillInstallResp: Decodable, Sendable { let installedPath: String }
        let skillTarget = tmpRoot.appendingPathComponent("skill", isDirectory: true)
        let skillResp = try await bridge.runJSON(
            ["skill", "install", "--target", skillTarget.path, "--json"],
            as: SkillInstallResp.self
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: skillResp.installedPath))
    }
}
