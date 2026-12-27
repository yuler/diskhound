import DiskhoundSync
import Foundation

// WebSocket loop and signed command execution live in RemoteSyncServiceCommands.swift.

/// Coordinates E2EE vault pairing, heartbeat/event uploads, and persistent WebSocket command execution.
public actor RemoteSyncService {
    public let configStore: ConfigStore
    public let historyStore: HistoryStore
    public let credentialStore: any RemoteCredentialStoring
    public let httpClient: RemoteSyncHTTPClient
    public let replayGuard: CommandReplayGuard

    internal let cleanupRunner: @Sendable (CleanupRecipe, CleanupControl) -> CleanupRunResult
    internal let diskSampler: @Sendable (String) throws -> DiskSnapshot
    internal let onRefreshRequested: (@Sendable () async -> Void)?

    internal struct ActiveCleanup {
        let commandId: String
        let control: CleanupControl
        var canceled: Bool = false
    }

    internal var activeCleanup: ActiveCleanup?
    internal var wsLoopTask: Task<Void, Never>?
    internal var wsLoopId: UUID?
    internal var currentSocket: URLSessionWebSocketTask?
    private var lastHeartbeatAt: Date?
    private var lastBundleAt: Date?

    public init(
        configStore: ConfigStore,
        historyStore: HistoryStore,
        credentialStore: any RemoteCredentialStoring = KeychainCredentialStore(),
        httpClient: RemoteSyncHTTPClient = RemoteSyncHTTPClient(),
        replayGuard: CommandReplayGuard = CommandReplayGuard(),
        cleanupRunner: @escaping @Sendable (CleanupRecipe, CleanupControl) -> CleanupRunResult = {
            CleanupExecutor.run(recipe: $0, control: $1)
        },
        diskSampler: @escaping @Sendable (String) throws -> DiskSnapshot = {
            try DiskMetrics.sample(volumePath: $0)
        },
        onRefreshRequested: (@Sendable () async -> Void)? = nil
    ) {
        self.configStore = configStore
        self.historyStore = historyStore
        self.credentialStore = credentialStore
        self.httpClient = httpClient
        self.replayGuard = replayGuard
        self.cleanupRunner = cleanupRunner
        self.diskSampler = diskSampler
        self.onRefreshRequested = onRefreshRequested
    }

    public func currentCredentials() -> RemoteCredentials? {
        try? credentialStore.load()
    }

    // MARK: - Vault Pairing & Revocation

    public func createVault(
        relayURL: String,
        hostName: String? = nil
    ) async throws -> (credentials: RemoteCredentials, pairing: PairingPayload, uri: String) {
        let normalizedURL = try RemoteSyncHTTPClient.normalizedBaseURL(relayURL)
        let vaultKey = VaultKey.generate()
        let derived = vaultKey.deriveKeys()
        let signingKey = DeviceSigningKey.generate()
        let deviceId = UUID().uuidString.lowercased()
        let config = configStore.loadConfig()

        let created = try await httpClient.createVault(
            relayURL: normalizedURL.absoluteString,
            vaultId: derived.vaultId,
            deviceId: deviceId,
            signPub: signingKey.verifyingKey.base64URLString,
            alwaysOn: config.remote.alwaysOn
        )

        let creds = RemoteCredentials(
            vaultKeyBase64URL: vaultKey.base64URLString,
            deviceId: created.deviceId,
            relayToken: created.relayToken,
            signingKeyBase64URL: signingKey.base64URLString,
            relayURL: normalizedURL.absoluteString,
            authorizedClientKeys: [:]
        )
        try credentialStore.save(creds)

        let tokenResp = try await httpClient.createJoinToken(
            relayURL: normalizedURL.absoluteString,
            vaultId: derived.vaultId,
            relayToken: created.relayToken
        )
        let pairing = try PairingPayload(
            relayURL: normalizedURL,
            vaultKey: vaultKey,
            joinToken: tokenResp.joinToken
        )
        _ = hostName
        return (creds, pairing, pairing.encodeURI())
    }

    public func mintPairingURI() async throws -> (pairing: PairingPayload, uri: String) {
        guard let creds = try credentialStore.load() else {
            throw RemoteSyncError.notPaired
        }
        let vaultKey = try creds.vaultKey()
        let derived = vaultKey.deriveKeys()
        let relayURL = try RemoteSyncHTTPClient.normalizedBaseURL(creds.relayURL)
        let tokenResp = try await httpClient.createJoinToken(
            relayURL: relayURL.absoluteString,
            vaultId: derived.vaultId,
            relayToken: creds.relayToken
        )
        let pairing = try PairingPayload(
            relayURL: relayURL,
            vaultKey: vaultKey,
            joinToken: tokenResp.joinToken
        )
        return (pairing, pairing.encodeURI())
    }

    public func joinVault(
        uri: String,
        hostName: String? = nil
    ) async throws -> RemoteCredentials {
        let pairing = try PairingPayload.decodeURI(uri)
        let derived = pairing.vaultKey.deriveKeys()
        let signingKey = DeviceSigningKey.generate()
        let deviceId = UUID().uuidString.lowercased()
        let config = configStore.loadConfig()

        let registered = try await httpClient.registerDevice(
            relayURL: pairing.relayURL.absoluteString,
            vaultId: derived.vaultId,
            joinToken: pairing.joinToken,
            deviceId: deviceId,
            signPub: signingKey.verifyingKey.base64URLString,
            alwaysOn: config.remote.alwaysOn
        )

        var authorized: [String: String] = [:]
        if let state = try? await httpClient.fetchVaultState(
            relayURL: pairing.relayURL.absoluteString,
            vaultId: derived.vaultId,
            relayToken: registered.relayToken
        ) {
            for dev in state.devices where dev.role == .client {
                authorized[dev.deviceId] = dev.signPub
            }
        }

        let creds = RemoteCredentials(
            vaultKeyBase64URL: pairing.vaultKey.base64URLString,
            deviceId: registered.deviceId,
            relayToken: registered.relayToken,
            signingKeyBase64URL: signingKey.base64URLString,
            relayURL: pairing.relayURL.absoluteString,
            authorizedClientKeys: authorized
        )
        try credentialStore.save(creds)
        _ = hostName
        return creds
    }

    public func revokeDevice(deviceId: String) async throws {
        guard var creds = try credentialStore.load() else {
            throw RemoteSyncError.notPaired
        }
        _ = try await httpClient.revokeDevice(
            relayURL: creds.relayURL,
            deviceId: deviceId,
            relayToken: creds.relayToken
        )
        if deviceId == creds.deviceId {
            stopWebSocket()
            try credentialStore.clear()
        } else if creds.authorizedClientKeys.removeValue(forKey: deviceId) != nil {
            try credentialStore.save(creds)
        }
    }

    public func refreshAuthorizedClients() async throws {
        guard var creds = try credentialStore.load() else {
            throw RemoteSyncError.notPaired
        }
        let derived = try creds.derivedKeys()
        let state = try await httpClient.fetchVaultState(
            relayURL: creds.relayURL,
            vaultId: derived.vaultId,
            relayToken: creds.relayToken
        )
        var updated: [String: String] = [:]
        for dev in state.devices where dev.role == .client {
            updated[dev.deviceId] = dev.signPub
        }
        creds.authorizedClientKeys = updated
        try credentialStore.save(creds)
    }

    // MARK: - Telemetry & Events

    public nonisolated func buildSnapshotPayload(
        snapshot: DiskSnapshot,
        level: DiskAlertLevel,
        config: DiskhoundConfig,
        hostName: String? = nil
    ) -> SnapshotPayload {
        RemoteTelemetryBuilder.buildSnapshotPayload(
            snapshot: snapshot,
            level: level,
            config: config,
            hostName: hostName
        )
    }

    public nonisolated func buildDetailBundle(
        now: Date = Date(),
        deltas: [DirectoryDelta],
        config: DiskhoundConfig,
        recipes: [CleanupRecipe],
        estimates: [String: UInt64] = [:]
    ) throws -> DetailBundle {
        try RemoteTelemetryBuilder.buildDetailBundle(
            now: now,
            historyStore: historyStore,
            deltas: deltas,
            config: config,
            recipes: recipes,
            estimates: estimates
        )
    }

    public func uploadHeartbeat(
        snapshot: DiskSnapshot,
        level: DiskAlertLevel,
        deltas: [DirectoryDelta],
        includeBundle: Bool = false,
        force: Bool = false
    ) async throws {
        let config = configStore.loadConfig()
        guard config.remote.enabled, let creds = try credentialStore.load() else { return }

        let now = snapshot.timestamp
        if !force, let last = lastHeartbeatAt,
           now.timeIntervalSince(last) < Double(config.remote.heartbeatSeconds) {
            return
        }

        let keys = try creds.derivedKeys()
        let encoder = DiskhoundJSON.makeEncoder()

        let snapPayload = buildSnapshotPayload(snapshot: snapshot, level: level, config: config)
        let snapEnvelope = try VaultCrypto.encryptJSON(
            snapPayload,
            keys: keys,
            deviceId: creds.deviceId,
            payloadType: .snapshot
        )
        let snapshotBlob = String(decoding: try encoder.encode(snapEnvelope), as: UTF8.self)

        let shouldSendBundle = includeBundle
            || lastBundleAt == nil
            || now.timeIntervalSince(lastBundleAt ?? .distantPast) >= Double(config.remote.bundleSeconds)
        var bundleBlob: String? = nil
        if shouldSendBundle {
            let recipes = configStore.loadRecipes()
            let bundle = try buildDetailBundle(now: now, deltas: deltas, config: config, recipes: recipes)
            let bundleEnvelope = try VaultCrypto.encryptJSON(
                bundle,
                keys: keys,
                deviceId: creds.deviceId,
                payloadType: .bundle
            )
            bundleBlob = String(decoding: try encoder.encode(bundleEnvelope), as: UTF8.self)
        }

        try await httpClient.upsertTelemetry(
            relayURL: creds.relayURL,
            deviceId: creds.deviceId,
            relayToken: creds.relayToken,
            snapshotBlob: snapshotBlob,
            bundleBlob: bundleBlob,
            alwaysOn: config.remote.alwaysOn
        )
        lastHeartbeatAt = now
        if bundleBlob != nil {
            lastBundleAt = now
        }
    }

    public func publishEvent(
        event: DiskhoundEvent,
        pushTitle: String? = nil,
        pushBody: String? = nil,
        interruptionLevel: String = "active"
    ) async throws {
        let config = configStore.loadConfig()
        guard config.remote.enabled, let creds = try credentialStore.load() else { return }

        let keys = try creds.derivedKeys()
        let encoder = DiskhoundJSON.makeEncoder()
        let eventId = "evt-\(UUID().uuidString.lowercased())"

        let eventPayload = EventPayload(
            id: eventId,
            timestamp: event.timestamp,
            type: event.type.rawValue,
            severity: RemoteTelemetryBuilder.mapEventSeverity(event.severity),
            title: event.title,
            summary: event.summary,
            attributionSummary: event.type == .spike ? event.summary : nil
        )
        let eventEnv = try VaultCrypto.encryptJSON(
            eventPayload,
            keys: keys,
            deviceId: creds.deviceId,
            payloadType: .event
        )
        let eventBlob = String(decoding: try encoder.encode(eventEnv), as: UTF8.self)

        let quickActions = RemoteTelemetryBuilder.buildPushQuickActions(recipes: configStore.loadRecipes())
        let pushPayload = PushAlertPayload(
            deviceId: creds.deviceId,
            hostName: RemoteTelemetryBuilder.defaultHostName(),
            title: pushTitle ?? event.title,
            body: pushBody ?? event.summary,
            level: RemoteTelemetryBuilder.mapEventSeverity(event.severity),
            eventType: event.type.rawValue,
            timestamp: event.timestamp,
            quickActions: quickActions
        )
        let pushEnv = try VaultCrypto.encryptJSON(
            pushPayload,
            keys: keys,
            deviceId: creds.deviceId,
            payloadType: .push
        )
        let isoNow = Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(event.timestamp)
        try await httpClient.postEvent(
            relayURL: creds.relayURL,
            deviceId: creds.deviceId,
            relayToken: creds.relayToken,
            eventId: eventId,
            eventBlob: eventBlob,
            createdAt: isoNow,
            push: RelayPushNotificationBody(
                interruptionLevel: interruptionLevel,
                collapseId: "\(creds.deviceId)-\(event.type.rawValue)",
                envelope: pushEnv
            )
        )
    }
}
