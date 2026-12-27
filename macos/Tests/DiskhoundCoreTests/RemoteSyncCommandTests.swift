import DiskhoundSync
import Foundation
import os
import XCTest
@testable import DiskhoundCore

private actor FrameCollector {
    private(set) var frames: [RelayWSFrame] = []

    func append(_ frame: RelayWSFrame) {
        frames.append(frame)
    }

    func snapshot() -> [RelayWSFrame] {
        frames
    }
}

final class RemoteSyncCommandTests: XCTestCase {
    func testRemoteSyncServiceCommandHandlingAndGuardrails() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dh-remote-svc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = DiskhoundPaths(
            configDirectory: tmp.appendingPathComponent("config"),
            dataDirectory: tmp.appendingPathComponent("data")
        )
        let configStore = ConfigStore(paths: paths)
        try configStore.ensureDefaultsExist()
        let historyStore = try HistoryStore(databaseURL: paths.historyDB)

        let vaultKey = VaultKey.generate()
        let derived = vaultKey.deriveKeys()
        let hostSigning = DeviceSigningKey.generate()
        let clientSigning = DeviceSigningKey.generate()
        let hostDeviceId = "host-1"
        let clientDeviceId = "ios-1"

        let creds = RemoteCredentials(
            vaultKeyBase64URL: vaultKey.base64URLString,
            deviceId: hostDeviceId,
            relayToken: "tok-test",
            signingKeyBase64URL: hostSigning.base64URLString,
            relayURL: "https://relay.example.com",
            authorizedClientKeys: [clientDeviceId: clientSigning.verifyingKey.base64URLString]
        )
        let credStore = InMemoryCredentialStore(initial: creds)

        let customRecipe = CleanupRecipe(
            id: "custom-disallowed",
            name: "Custom Disallowed",
            description: "Not allowlisted",
            command: "echo nope",
            risk: .safe
        )
        var recipes = CleanupRecipe.defaultRecipes
        recipes.append(customRecipe)
        try configStore.saveRecipes(recipes)

        let sampleCounter = OSAllocatedUnfairLock(initialState: 0)
        let runCounter = OSAllocatedUnfairLock(initialState: 0)

        let service = RemoteSyncService(
            configStore: configStore,
            historyStore: historyStore,
            credentialStore: credStore,
            cleanupRunner: { _, _ in
                runCounter.withLock { $0 += 1 }
                return CleanupRunResult(exitCode: 0, stdout: "ok", stderr: "", durationSeconds: 0.2)
            },
            diskSampler: { _ in
                let call = sampleCounter.withLock { count -> Int in
                    count += 1
                    return count
                }
                let avail: Int64 = call == 1 ? 10_000_000_000 : 10_500_000_000
                return DiskSnapshot(
                    totalBytes: 500_000_000_000,
                    hardAvailableBytes: avail,
                    importantAvailableBytes: avail,
                    purgeableBytes: 0,
                    usedBytes: 500_000_000_000 - avail
                )
            }
        )

        func makeSignedEnvelope(commandId: String, recipeId: String) throws -> EncryptedEnvelope {
            let now = Date()
            let payload = CommandPayload(
                commandId: commandId,
                targetDeviceId: hostDeviceId,
                action: .cleanupRun,
                recipeId: recipeId,
                issuedAt: now,
                expiresAt: now.addingTimeInterval(30)
            )
            let signed = try SignedCommandEnvelope.sign(payload, signerDeviceId: clientDeviceId, signingKey: clientSigning)
            return try VaultCrypto.encryptJSON(signed, keys: derived, deviceId: hostDeviceId, payloadType: .command)
        }

        // 1. remoteControl == false -> rejected with REMOTE_CONTROL_DISABLED
        var cfg = configStore.loadConfig()
        cfg.remote.enabled = true
        cfg.remote.remoteControl = false
        try configStore.saveConfig(cfg)

        let collector1 = FrameCollector()
        let env1 = try makeSignedEnvelope(commandId: "cmd-disabled", recipeId: "homebrew-cache")
        await service.handleCommandDispatch(commandId: "cmd-disabled", targetDeviceId: hostDeviceId, envelope: env1) { frame in
            await collector1.append(frame)
        }
        let frames1 = await collector1.snapshot()
        guard case let .commandResult(_, _, status1, resEnv1) = frames1.last else {
            return XCTFail("Expected commandResult frame")
        }
        XCTAssertEqual(status1, .failed)
        let res1 = try VaultCrypto.decryptJSON(CommandResult.self, from: resEnv1, keys: derived, deviceId: hostDeviceId, payloadType: .commandResult)
        XCTAssertEqual(res1.message, "REMOTE_CONTROL_DISABLED")
        XCTAssertEqual(runCounter.withLock { $0 }, 0)

        // 2. Enable remoteControl -> disallowed custom recipe rejected with RECIPE_NOT_ALLOWED
        cfg.remote.remoteControl = true
        try configStore.saveConfig(cfg)

        let collector2 = FrameCollector()
        let env2 = try makeSignedEnvelope(commandId: "cmd-custom-deny", recipeId: "custom-disallowed")
        await service.handleCommandDispatch(commandId: "cmd-custom-deny", targetDeviceId: hostDeviceId, envelope: env2) { frame in
            await collector2.append(frame)
        }
        let frames2 = await collector2.snapshot()
        guard case let .commandResult(_, _, status2, resEnv2) = frames2.last else {
            return XCTFail("Expected commandResult frame")
        }
        XCTAssertEqual(status2, .failed)
        let res2 = try VaultCrypto.decryptJSON(CommandResult.self, from: resEnv2, keys: derived, deviceId: hostDeviceId, payloadType: .commandResult)
        XCTAssertEqual(res2.message, "RECIPE_NOT_ALLOWED")

        // 3. Valid allowlisted built-in .safe recipe succeeds and computes reclaimedBytes
        let collector3 = FrameCollector()
        let env3 = try makeSignedEnvelope(commandId: "cmd-ok", recipeId: "homebrew-cache")
        await service.handleCommandDispatch(commandId: "cmd-ok", targetDeviceId: hostDeviceId, envelope: env3) { frame in
            await collector3.append(frame)
        }
        let frames3 = await collector3.snapshot()
        XCTAssertEqual(frames3.count, 3) // ack, progress, result
        guard case let .commandResult(_, _, status3, resEnv3) = frames3.last else {
            return XCTFail("Expected commandResult frame")
        }
        XCTAssertEqual(status3, .succeeded)
        let res3 = try VaultCrypto.decryptJSON(CommandResult.self, from: resEnv3, keys: derived, deviceId: hostDeviceId, payloadType: .commandResult)
        XCTAssertEqual(res3.exitCode, 0)
        XCTAssertEqual(res3.reclaimedBytes, 500_000_000)
        XCTAssertEqual(runCounter.withLock { $0 }, 1)

        // 4. Replayed commandId is silently rejected
        let collectorReplay = FrameCollector()
        await service.handleCommandDispatch(commandId: "cmd-ok", targetDeviceId: hostDeviceId, envelope: env3) { frame in
            await collectorReplay.append(frame)
        }
        let replayFrames = await collectorReplay.snapshot()
        XCTAssertTrue(replayFrames.isEmpty)
        XCTAssertEqual(runCounter.withLock { $0 }, 1)
    }

    func testRemoteSyncServiceBusyAndCancel() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dh-remote-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = DiskhoundPaths(
            configDirectory: tmp.appendingPathComponent("config"),
            dataDirectory: tmp.appendingPathComponent("data")
        )
        let configStore = ConfigStore(paths: paths)
        try configStore.ensureDefaultsExist()
        var cfg = configStore.loadConfig()
        cfg.remote.enabled = true
        cfg.remote.remoteControl = true
        try configStore.saveConfig(cfg)

        let historyStore = try HistoryStore(databaseURL: paths.historyDB)
        let vaultKey = VaultKey.generate()
        let derived = vaultKey.deriveKeys()
        let clientSigning = DeviceSigningKey.generate()
        let hostDeviceId = "host-busy"
        let clientDeviceId = "ios-busy"

        let creds = RemoteCredentials(
            vaultKeyBase64URL: vaultKey.base64URLString,
            deviceId: hostDeviceId,
            relayToken: "tok-busy",
            signingKeyBase64URL: DeviceSigningKey.generate().base64URLString,
            relayURL: "https://relay.example.com",
            authorizedClientKeys: [clientDeviceId: clientSigning.verifyingKey.base64URLString]
        )

        let startedSem = DispatchSemaphore(value: 0)
        let releaseSem = DispatchSemaphore(value: 0)

        let service = RemoteSyncService(
            configStore: configStore,
            historyStore: historyStore,
            credentialStore: InMemoryCredentialStore(initial: creds),
            cleanupRunner: { _, _ in
                startedSem.signal()
                _ = releaseSem.wait(timeout: .now() + 5)
                return CleanupRunResult(exitCode: 15, stdout: "", stderr: "terminated", durationSeconds: 0.1)
            },
            diskSampler: { _ in
                DiskSnapshot(totalBytes: 100, hardAvailableBytes: 50, importantAvailableBytes: 50, purgeableBytes: 0, usedBytes: 50)
            }
        )

        func makeSigned(_ commandId: String) throws -> EncryptedEnvelope {
            let now = Date()
            let cmd = CommandPayload(
                commandId: commandId,
                targetDeviceId: hostDeviceId,
                action: .cleanupRun,
                recipeId: "homebrew-cache",
                issuedAt: now,
                expiresAt: now.addingTimeInterval(30)
            )
            let signed = try SignedCommandEnvelope.sign(cmd, signerDeviceId: clientDeviceId, signingKey: clientSigning)
            return try VaultCrypto.encryptJSON(signed, keys: derived, deviceId: hostDeviceId, payloadType: .command)
        }

        let collectorFirst = FrameCollector()
        let envFirst = try makeSigned("cmd-running")
        let firstTask = Task {
            await service.handleCommandDispatch(commandId: "cmd-running", targetDeviceId: hostDeviceId, envelope: envFirst) { frame in
                await collectorFirst.append(frame)
            }
        }

        XCTAssertEqual(startedSem.wait(timeout: .now() + 2), .success)

        let collectorSecond = FrameCollector()
        let envSecond = try makeSigned("cmd-busy")
        await service.handleCommandDispatch(commandId: "cmd-busy", targetDeviceId: hostDeviceId, envelope: envSecond) { frame in
            await collectorSecond.append(frame)
        }
        let busyFrames = await collectorSecond.snapshot()
        guard case let .commandResult(_, _, busyStatus, busyEnv) = busyFrames.last else {
            releaseSem.signal()
            await firstTask.value
            return XCTFail("Expected CLEANUP_BUSY result")
        }
        XCTAssertEqual(busyStatus, .failed)
        let busyResult = try VaultCrypto.decryptJSON(CommandResult.self, from: busyEnv, keys: derived, deviceId: hostDeviceId, payloadType: .commandResult)
        XCTAssertEqual(busyResult.message, "CLEANUP_BUSY")

        await service.handleCommandCancel(commandId: "cmd-running")
        releaseSem.signal()
        await firstTask.value

        let firstFrames = await collectorFirst.snapshot()
        guard case let .commandResult(_, _, cancelStatus, cancelEnv) = firstFrames.last else {
            return XCTFail("Expected canceled result")
        }
        XCTAssertEqual(cancelStatus, .canceled)
        let cancelResult = try VaultCrypto.decryptJSON(CommandResult.self, from: cancelEnv, keys: derived, deviceId: hostDeviceId, payloadType: .commandResult)
        XCTAssertEqual(cancelResult.state, .canceled)
    }
}
