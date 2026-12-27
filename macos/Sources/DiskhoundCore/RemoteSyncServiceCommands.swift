import DiskhoundSync
import Foundation

public extension RemoteSyncService {
    // MARK: - Persistent WebSocket Loop

    func startWebSocket() {
        guard wsLoopTask == nil else { return }
        let loopId = UUID()
        wsLoopId = loopId
        wsLoopTask = Task { [weak self] in
            var backoffSeconds: Double = 1.0
            while !Task.isCancelled {
                guard let self else { break }
                let shouldRun = await self.canConnectWebSocket()
                guard shouldRun else { break }
                let connected = await self.runWebSocketSession()
                if connected { backoffSeconds = 1.0 }
                if Task.isCancelled { break }
                try? await Task.sleep(for: .seconds(backoffSeconds))
                backoffSeconds = min(60.0, backoffSeconds * 2.0)
            }
            await self?.clearWebSocketLoopIfCurrent(id: loopId)
        }
    }

    func stopWebSocket() {
        wsLoopId = nil
        wsLoopTask?.cancel()
        wsLoopTask = nil
        currentSocket?.cancel(with: .normalClosure, reason: nil)
        currentSocket = nil
    }

    // MARK: - Command Execution & Cancellation

    func handleCommandCancel(commandId: String) async {
        guard var current = activeCleanup, current.commandId == commandId else { return }
        current.canceled = true
        activeCleanup = current
        current.control.stop()
    }

    func handleCommandDispatch(
        commandId: String,
        targetDeviceId: String,
        envelope: EncryptedEnvelope,
        sendFrame: @escaping @Sendable (RelayWSFrame) async -> Void
    ) async {
        guard let creds = try? credentialStore.load(),
              creds.deviceId == targetDeviceId,
              let keys = try? creds.derivedKeys() else {
            return
        }

        let signed: SignedCommandEnvelope
        do {
            signed = try VaultCrypto.decryptJSON(
                SignedCommandEnvelope.self,
                from: envelope,
                keys: keys,
                deviceId: creds.deviceId,
                payloadType: .command
            )
        } catch {
            return
        }

        var authorizedKeys = creds.authorizedVerifyingKeys()
        if authorizedKeys[signed.signerDeviceId] == nil {
            try? await refreshAuthorizedClients()
            if let refreshed = try? credentialStore.load() {
                authorizedKeys = refreshed.authorizedVerifyingKeys()
            }
        }

        let command: CommandPayload
        do {
            command = try await replayGuard.verifyAndConsume(
                signed,
                authorizedKeys: authorizedKeys,
                expectedTargetDeviceId: creds.deviceId
            )
        } catch {
            return
        }

        guard command.commandId == commandId else {
            return
        }

        await sendFrame(.commandAck(commandId: command.commandId, deviceId: creds.deviceId, timestamp: Date()))

        switch command.action {
        case .refresh:
            await onRefreshRequested?()
            await emitResult(
                CommandResult(commandId: command.commandId, state: .succeeded, message: "Refreshed", updatedAt: Date()),
                keys: keys,
                deviceId: creds.deviceId,
                sendFrame: sendFrame
            )
        case .cleanupCancel:
            if let current = activeCleanup {
                await handleCommandCancel(commandId: current.commandId)
            }
            await emitResult(
                CommandResult(commandId: command.commandId, state: .succeeded, message: "Cancel requested", updatedAt: Date()),
                keys: keys,
                deviceId: creds.deviceId,
                sendFrame: sendFrame
            )
        case .cleanupRun:
            await executeRemoteCleanup(command: command, keys: keys, deviceId: creds.deviceId, sendFrame: sendFrame)
        }
    }
}

private extension RemoteSyncService {
    func clearWebSocketLoopIfCurrent(id: UUID) {
        guard wsLoopId == id else { return }
        wsLoopId = nil
        wsLoopTask = nil
    }

    func canConnectWebSocket() -> Bool {
        let config = configStore.loadConfig()
        guard config.remote.enabled, (try? credentialStore.load()) != nil else {
            return false
        }
        return true
    }

    func runWebSocketSession() async -> Bool {
        guard let creds = try? credentialStore.load(),
              let req = try? RemoteSyncHTTPClient.buildWebSocketRequest(
                relayURL: creds.relayURL,
                relayToken: creds.relayToken
              ) else {
            return false
        }

        let task = URLSession.shared.webSocketTask(with: req)
        currentSocket = task
        task.resume()
        var receivedAny = false

        defer {
            task.cancel(with: .goingAway, reason: nil)
            if currentSocket === task { currentSocket = nil }
        }

        let decoder = DiskhoundJSON.makeDecoder()
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                receivedAny = true
                let data: Data
                switch message {
                case .string(let text): data = Data(text.utf8)
                case .data(let raw): data = raw
                @unknown default: continue
                }
                guard let frame = try? decoder.decode(RelayWSFrame.self, from: data) else {
                    continue
                }
                await handleIncomingFrame(frame)
            } catch {
                break
            }
        }
        return receivedAny
    }

    func handleIncomingFrame(_ frame: RelayWSFrame) async {
        switch frame {
        case .ping:
            await sendFrameOnCurrentSocket(.pong(timestamp: Date()))
        case let .commandDispatch(commandId, targetDeviceId, envelope):
            Task { [weak self] in
                guard let self else { return }
                await self.handleCommandDispatch(
                    commandId: commandId,
                    targetDeviceId: targetDeviceId,
                    envelope: envelope
                ) { outgoing in
                    await self.sendFrameOnCurrentSocket(outgoing)
                }
            }
        case let .commandCancel(commandId, _):
            await handleCommandCancel(commandId: commandId)
        default:
            break
        }
    }

    func sendFrameOnCurrentSocket(_ frame: RelayWSFrame) async {
        guard let socket = currentSocket,
              let data = try? DiskhoundJSON.makeEncoder().encode(frame),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        try? await socket.send(.string(text))
    }

    func executeRemoteCleanup(
        command: CommandPayload,
        keys: DerivedVaultKeys,
        deviceId: String,
        sendFrame: @escaping @Sendable (RelayWSFrame) async -> Void
    ) async {
        let config = configStore.loadConfig()
        guard config.remote.remoteControl else {
            await emitResult(
                CommandResult(commandId: command.commandId, state: .failed, message: "REMOTE_CONTROL_DISABLED", updatedAt: Date()),
                keys: keys,
                deviceId: deviceId,
                sendFrame: sendFrame
            )
            return
        }

        guard let recipeId = command.recipeId,
              let recipe = configStore.loadRecipes().first(where: { $0.id == recipeId }) else {
            await emitResult(
                CommandResult(commandId: command.commandId, state: .failed, message: "RECIPE_NOT_FOUND", updatedAt: Date()),
                keys: keys,
                deviceId: deviceId,
                sendFrame: sendFrame
            )
            return
        }

        let isCustom = !recipe.isBuiltInDefault
        guard recipe.effectiveAllowRemote(isCustom: isCustom) else {
            await emitResult(
                CommandResult(commandId: command.commandId, state: .failed, message: "RECIPE_NOT_ALLOWED", updatedAt: Date()),
                keys: keys,
                deviceId: deviceId,
                sendFrame: sendFrame
            )
            return
        }

        guard activeCleanup == nil else {
            await emitResult(
                CommandResult(commandId: command.commandId, state: .failed, message: "CLEANUP_BUSY", updatedAt: Date()),
                keys: keys,
                deviceId: deviceId,
                sendFrame: sendFrame
            )
            return
        }

        let control = CleanupControl()
        activeCleanup = ActiveCleanup(commandId: command.commandId, control: control, canceled: false)

        if let progressEnv = try? VaultCrypto.encryptJSON(
            CommandResult(commandId: command.commandId, state: .running, message: "Running \(recipe.name)", updatedAt: Date()),
            keys: keys,
            deviceId: deviceId,
            payloadType: .commandResult
        ) {
            await sendFrame(.commandProgress(commandId: command.commandId, deviceId: deviceId, envelope: progressEnv))
        }

        let beforeBytes = try? diskSampler(config.volumePath).hardAvailableBytes
        let runner = cleanupRunner
        let runResult = await Task.detached(priority: .userInitiated) {
            runner(recipe, control)
        }.value
        let afterBytes = try? diskSampler(config.volumePath).hardAvailableBytes

        let wasCanceled = activeCleanup?.canceled ?? false
        activeCleanup = nil

        let reclaimedBytes: Int64?
        if let beforeBytes, let afterBytes {
            reclaimedBytes = afterBytes - beforeBytes
        } else {
            reclaimedBytes = nil
        }

        let finalState: CommandRunState = wasCanceled ? .canceled : (runResult.succeeded ? .succeeded : .failed)
        let message: String? = wasCanceled
            ? "Canceled"
            : (runResult.succeeded ? nil : String(runResult.stderr.prefix(300)))

        let event = DiskhoundEvent(
            timestamp: Date(),
            type: .cleanup,
            severity: finalState == .succeeded ? .info : .warning,
            title: "Remote cleanup \(finalState.rawValue): \(recipe.id)",
            summary: "exit \(runResult.exitCode) in \(String(format: "%.1fs", runResult.durationSeconds)) — \(recipe.name)"
        )
        _ = try? historyStore.recordEvent(event)

        await emitResult(
            CommandResult(
                commandId: command.commandId,
                state: finalState,
                exitCode: runResult.exitCode,
                reclaimedBytes: reclaimedBytes,
                durationSeconds: runResult.durationSeconds,
                message: message,
                updatedAt: Date()
            ),
            keys: keys,
            deviceId: deviceId,
            sendFrame: sendFrame
        )
    }

    func emitResult(
        _ result: CommandResult,
        keys: DerivedVaultKeys,
        deviceId: String,
        sendFrame: @escaping @Sendable (RelayWSFrame) async -> Void
    ) async {
        guard let envelope = try? VaultCrypto.encryptJSON(
            result,
            keys: keys,
            deviceId: deviceId,
            payloadType: .commandResult
        ) else {
            return
        }
        await sendFrame(.commandResult(
            commandId: result.commandId,
            deviceId: deviceId,
            status: result.state,
            envelope: envelope
        ))
    }
}
