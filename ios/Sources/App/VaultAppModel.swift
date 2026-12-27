import DiskhoundSync
import Foundation
import Observation
import UserNotifications
@preconcurrency import WidgetKit

// MARK: - View Models

public struct HostDeviceViewModel: Sendable, Equatable, Identifiable, HostSortable {
    public var id: String { deviceId }
    public let deviceId: String
    public var online: Bool
    public var lastSeen: Date
    public var alwaysOn: Bool
    public var snapshot: SnapshotPayload?
    public var bundle: DetailBundle?
    public var telemetryUpdatedAt: Date?

    public var displayName: String {
        snapshot?.hostName ?? String(deviceId.prefix(8))
    }

    public var alertLevel: AlertSeverityLevel {
        snapshot?.alertLevel ?? .ok
    }

    public var hardAvailableBytes: UInt64 {
        snapshot?.hardAvailableBytes ?? UInt64.max
    }

    public var sortDisplayName: String {
        displayName
    }

    public init(from cached: CachedHostState) {
        self.deviceId = cached.deviceId
        self.online = cached.online
        self.lastSeen = cached.lastSeen
        self.alwaysOn = cached.alwaysOn
        self.snapshot = cached.snapshot
        self.bundle = cached.bundle
        self.telemetryUpdatedAt = cached.telemetryUpdatedAt
    }

    public func toCached() -> CachedHostState {
        CachedHostState(
            deviceId: deviceId,
            online: online,
            lastSeen: lastSeen,
            alwaysOn: alwaysOn,
            snapshot: snapshot,
            bundle: bundle,
            telemetryUpdatedAt: telemetryUpdatedAt
        )
    }
}

public struct ActiveCleanupStatus: Sendable, Equatable {
    public let commandId: String
    public let recipeId: String
    public let recipeName: String
    public var state: CommandRunState
    public var exitCode: Int32?
    public var reclaimedBytes: Int64?
    public var message: String?
    public var updatedAt: Date
}

public struct PendingCleanupConfirmation: Sendable, Equatable, Identifiable {
    public var id: String { "\(hostId)::\(recipe.id)" }
    public let hostId: String
    public let hostName: String
    public let recipe: RemoteCleanupMetadata
}

// MARK: - Vault App Model

@MainActor
@Observable
public final class VaultAppModel {
    public var credentials: IOSVaultCredentials?
    public var hosts: [HostDeviceViewModel] = []
    public var allDevices: [RelayDeviceStateDTO] = []
    public var events: [DecryptedEvent] = []
    public var activeCommands: [String: ActiveCleanupStatus] = [:]
    public var isLoading = false
    public var errorBanner: String?
    public var statusMessage: String?
    public var pendingConfirmation: PendingCleanupConfirmation?
    public var generatedPairingURI: String?

    let store: any IOSVaultStoreProtocol
    let cache: SharedVaultCache
    let client: IOSRelayClient
    let biometricAuth: any BiometricAuthenticating
    private var wsTask: Task<Void, Never>?
    private var wsLoopId: UUID?
    var latestAPNsToken: String?

    public init(
        store: any IOSVaultStoreProtocol = KeychainIOSVaultStore(),
        cache: SharedVaultCache = SharedVaultCache(),
        client: IOSRelayClient = IOSRelayClient(),
        biometricAuth: any BiometricAuthenticating = LocalBiometricAuthenticator()
    ) {
        self.store = store
        self.cache = cache
        self.client = client
        self.biometricAuth = biometricAuth
    }

    public var isPaired: Bool {
        credentials != nil
    }

    public var allEligibleQuickActionRecipes: [RemoteCleanupMetadata] {
        var seen = Set<String>()
        var result: [RemoteCleanupMetadata] = []
        for host in hosts {
            for recipe in host.bundle?.cleanups ?? [] {
                guard !recipe.isCustom, recipe.risk == .safe, recipe.allowRemote else { continue }
                if seen.insert(recipe.id).inserted {
                    result.append(recipe)
                }
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Lifecycle

    public func loadInitialState() async {
        do {
            credentials = try store.load()
        } catch {
            errorBanner = error.localizedDescription
        }

        if let cached = cache.load() {
            hosts = HostFormatting.sortHosts(cached.hosts.map(HostDeviceViewModel.init(from:)))
        }

        if credentials != nil {
            await pushPendingAPNsTokenIfNeeded()
            await refreshAll(triggerHostScan: false)
            startLiveUpdates()
        }
    }

    public func refreshAll(triggerHostScan: Bool) async {
        guard let credentials else { return }
        isLoading = true
        defer { isLoading = false }

        if triggerHostScan {
            for host in hosts where host.online {
                _ = try? await client.dispatchCommand(
                    credentials: credentials,
                    targetDeviceId: host.deviceId,
                    action: .refresh
                )
            }
        }

        do {
            async let stateTask = client.fetchVaultState(credentials: credentials)
            async let eventsTask = client.fetchEvents(credentials: credentials, limit: 50)
            let (state, fetchedEvents) = try await (stateTask, eventsTask)

            allDevices = state.allDevices
            hosts = HostFormatting.sortHosts(state.hosts.map(HostDeviceViewModel.init(from:)))
            events = fetchedEvents
            errorBanner = nil

            let cachedSnapshot = CachedVaultSnapshot(
                vaultId: state.vaultId,
                updatedAt: state.serverTime,
                hosts: state.hosts
            )
            try? cache.save(cachedSnapshot)
            WidgetCenter.shared.reloadAllTimelines()
            syncNotificationQuickActionCategory()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    // MARK: WebSocket Live Updates

    public func startLiveUpdates() {
        guard wsTask == nil, credentials != nil else { return }
        let loopId = UUID()
        wsLoopId = loopId
        wsTask = Task { [weak self] in
            var backoffSeconds: Double = 1.0
            while !Task.isCancelled {
                guard let self, let creds = self.credentials else { break }
                do {
                    let stream = try self.client.makeWebSocketStream(credentials: creds)
                    backoffSeconds = 1.0
                    for await frame in stream {
                        if Task.isCancelled { break }
                        await self.handleWSFrame(frame, credentials: creds)
                    }
                } catch {
                    // Reconnect with exponential backoff below.
                }
                if Task.isCancelled { break }
                try? await Task.sleep(for: .seconds(backoffSeconds))
                backoffSeconds = min(30.0, backoffSeconds * 2.0)
            }
            self?.clearWebSocketLoopIfCurrent(id: loopId)
        }
    }

    public func stopLiveUpdates() {
        wsLoopId = nil
        wsTask?.cancel()
        wsTask = nil
    }

    private func clearWebSocketLoopIfCurrent(id: UUID) {
        guard wsLoopId == id else { return }
        wsLoopId = nil
        wsTask = nil
    }

    private func handleWSFrame(_ frame: RelayWSFrame, credentials: IOSVaultCredentials) async {
        switch frame {
        case let .presenceChanged(deviceId, online, lastSeen):
            if let idx = hosts.firstIndex(where: { $0.deviceId == deviceId }) {
                hosts[idx].online = online
                hosts[idx].lastSeen = lastSeen
                hosts = HostFormatting.sortHosts(hosts)
                persistCachedHosts()
            }
        case .telemetryUpdated:
            await refreshAll(triggerHostScan: false)
        case let .commandProgress(commandId, deviceId, envelope):
            applyCommandUpdate(commandId: commandId, deviceId: deviceId, envelope: envelope, credentials: credentials)
        case let .commandResult(commandId, deviceId, _, envelope):
            applyCommandUpdate(commandId: commandId, deviceId: deviceId, envelope: envelope, credentials: credentials)
            await refreshAll(triggerHostScan: false)
        case .commandDispatch, .commandCancel, .commandAck, .ping, .pong:
            break
        }
    }

    private func applyCommandUpdate(
        commandId: String,
        deviceId: String,
        envelope: EncryptedEnvelope,
        credentials: IOSVaultCredentials
    ) {
        guard let keys = try? credentials.derivedKeys(),
              let result = try? VaultCrypto.decryptJSON(
                  CommandResult.self,
                  from: envelope,
                  keys: keys,
                  deviceId: deviceId,
                  payloadType: .commandResult
              ) else {
            return
        }
        let existing = activeCommands[deviceId]
        activeCommands[deviceId] = ActiveCleanupStatus(
            commandId: commandId,
            recipeId: existing?.recipeId ?? "",
            recipeName: existing?.recipeName ?? "Remote Cleanup",
            state: result.state,
            exitCode: result.exitCode,
            reclaimedBytes: result.reclaimedBytes,
            message: result.message,
            updatedAt: result.updatedAt
        )
    }

    // MARK: Pairing & Vault Management

    public func createVault(relayURL: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let vaultKey = VaultKey.generate()
            let signingKey = DeviceSigningKey.generate()
            let deviceId = UUID().uuidString.lowercased()
            let reg = try await client.createVault(
                relayURL: relayURL,
                vaultKey: vaultKey,
                deviceId: deviceId,
                signingKey: signingKey
            )
            let creds = IOSVaultCredentials(
                vaultKeyBase64URL: vaultKey.base64URLString,
                deviceId: reg.deviceId,
                relayToken: reg.relayToken,
                signingKeyBase64URL: signingKey.base64URLString,
                relayURL: relayURL
            )
            try store.save(creds)
            credentials = creds
            errorBanner = nil
            await mintPairingURI()
            await pushPendingAPNsTokenIfNeeded()
            await refreshAll(triggerHostScan: false)
            startLiveUpdates()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func joinVault(uriString: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let payload = try PairingPayload.decodeURI(uriString)
            let signingKey = DeviceSigningKey.generate()
            let deviceId = UUID().uuidString.lowercased()
            let relayString = payload.relayURL.absoluteString
            let reg = try await client.registerDevice(
                relayURL: relayString,
                vaultKey: payload.vaultKey,
                joinToken: payload.joinToken,
                deviceId: deviceId,
                signingKey: signingKey
            )
            let creds = IOSVaultCredentials(
                vaultKeyBase64URL: payload.vaultKey.base64URLString,
                deviceId: reg.deviceId,
                relayToken: reg.relayToken,
                signingKeyBase64URL: signingKey.base64URLString,
                relayURL: relayString
            )
            try store.save(creds)
            credentials = creds
            generatedPairingURI = nil
            errorBanner = nil
            statusMessage = "Paired with vault."
            await pushPendingAPNsTokenIfNeeded()
            await refreshAll(triggerHostScan: false)
            startLiveUpdates()
        } catch {
            errorBanner = "Pairing failed: \(error.localizedDescription)"
        }
    }

    public func mintPairingURI() async {
        guard let credentials else { return }
        do {
            let tokenResponse = try await client.createJoinToken(credentials: credentials, ttlSeconds: 600)
            guard let relayURL = URL(string: credentials.relayURL) else {
                throw IOSRelayError.invalidURL(credentials.relayURL)
            }
            let payload = try PairingPayload(
                relayURL: relayURL,
                vaultKey: try credentials.vaultKey(),
                joinToken: tokenResponse.joinToken
            )
            generatedPairingURI = payload.encodeURI()
            errorBanner = nil
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func revokeDevice(_ targetDeviceId: String) async {
        guard let credentials else { return }
        do {
            _ = try await client.revokeDevice(credentials: credentials, targetDeviceId: targetDeviceId)
            if targetDeviceId == credentials.deviceId {
                signOutVault()
            } else {
                await refreshAll(triggerHostScan: false)
            }
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func signOutVault() {
        stopLiveUpdates()
        try? store.delete()
        cache.clear()
        credentials = nil
        hosts = []
        allDevices = []
        events = []
        activeCommands = [:]
        generatedPairingURI = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    public func updateRelayURL(_ newURL: String) {
        guard var creds = credentials else { return }
        let trimmed = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        creds.relayURL = trimmed
        do {
            try store.save(creds)
            credentials = creds
            stopLiveUpdates()
            startLiveUpdates()
            Task { await refreshAll(triggerHostScan: false) }
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func setICloudKeychainSync(_ enabled: Bool) {
        guard var creds = credentials else { return }
        creds.iCloudKeychainSync = enabled
        do {
            try store.save(creds)
            credentials = creds
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func togglePinnedQuickAction(_ recipeId: String) {
        guard var creds = credentials else { return }
        if let index = creds.pinnedQuickActionIds.firstIndex(of: recipeId) {
            creds.pinnedQuickActionIds.remove(at: index)
        } else {
            if creds.pinnedQuickActionIds.count >= DiskhoundNotificationConstants.maxQuickActions {
                creds.pinnedQuickActionIds.removeFirst()
            }
            creds.pinnedQuickActionIds.append(recipeId)
        }
        do {
            try store.save(creds)
            credentials = creds
            syncNotificationQuickActionCategory()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    // APNs token registration, notification quick actions, and cleanup command dispatch
    // live in `VaultAppModelCommands.swift`.
}
