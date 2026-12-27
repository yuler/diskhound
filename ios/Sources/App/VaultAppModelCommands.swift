import DiskhoundSync
import Foundation
import UserNotifications
@preconcurrency import WidgetKit

// MARK: - APNs, Quick Actions & Emergency Cleanup Dispatch

public extension VaultAppModel {
    func registerAPNsToken(_ hexToken: String) async {
        latestAPNsToken = hexToken
        await pushPendingAPNsTokenIfNeeded()
    }

    func pushPendingAPNsTokenIfNeeded() async {
        guard let credentials, let token = latestAPNsToken else { return }
        #if DEBUG
        let env: APNsEnvironment = .sandbox
        #else
        let env: APNsEnvironment = .production
        #endif
        _ = try? await client.upsertPushToken(credentials: credentials, apnsToken: token, apnsEnv: env)
    }

    func handleNotificationQuickAction(recipeId: String, hostId: String?) async {
        let targetHost: HostDeviceViewModel?
        if let hostId, !hostId.isEmpty {
            targetHost = hosts.first(where: { $0.deviceId == hostId })
        } else {
            targetHost = hosts.first(where: { $0.online })
        }
        guard let host = targetHost else { return }

        if let recipe = host.bundle?.cleanups.first(where: { $0.id == recipeId }) {
            if recipe.isCustom || recipe.risk != .safe {
                pendingConfirmation = PendingCleanupConfirmation(
                    hostId: host.deviceId,
                    hostName: host.displayName,
                    recipe: recipe
                )
                return
            }
            await executeCleanup(hostId: host.deviceId, recipe: recipe, skipBiometricCheck: true)
            return
        }

        guard let credentials else { return }
        do {
            let response = try await client.dispatchCommand(
                credentials: credentials,
                targetDeviceId: host.deviceId,
                action: .cleanupRun,
                recipeId: recipeId
            )
            activeCommands[host.deviceId] = ActiveCleanupStatus(
                commandId: response.commandId,
                recipeId: recipeId,
                recipeName: recipeId,
                state: .running,
                message: "Dispatched from notification…",
                updatedAt: Date()
            )
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func requestCleanupConfirmation(host: HostDeviceViewModel, recipe: RemoteCleanupMetadata) {
        pendingConfirmation = PendingCleanupConfirmation(
            hostId: host.deviceId,
            hostName: host.displayName,
            recipe: recipe
        )
    }

    func executeCleanup(
        hostId: String,
        recipe: RemoteCleanupMetadata,
        skipBiometricCheck: Bool = false
    ) async {
        guard let credentials else { return }

        if !skipBiometricCheck && BiometricAuthPolicy.requiresBiometricAuth(for: recipe) {
            do {
                try await biometricAuth.authenticate(
                    reason: "Authorize remote cleanup \"\(recipe.name)\""
                )
            } catch {
                errorBanner = error.localizedDescription
                return
            }
        }

        do {
            let response = try await client.dispatchCommand(
                credentials: credentials,
                targetDeviceId: hostId,
                action: .cleanupRun,
                recipeId: recipe.id
            )
            activeCommands[hostId] = ActiveCleanupStatus(
                commandId: response.commandId,
                recipeId: recipe.id,
                recipeName: recipe.name,
                state: .running,
                message: "Running on host…",
                updatedAt: Date()
            )
            errorBanner = nil
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func cancelActiveCleanup(hostId: String) async {
        guard let credentials, let active = activeCommands[hostId] else { return }
        do {
            _ = try await client.cancelCommand(
                credentials: credentials,
                targetDeviceId: hostId,
                commandId: active.commandId
            )
            activeCommands[hostId]?.message = "Canceling…"
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func persistCachedHosts() {
        guard let credentials, let keys = try? credentials.derivedKeys() else { return }
        let snapshot = CachedVaultSnapshot(
            vaultId: keys.vaultId,
            updatedAt: Date(),
            hosts: hosts.map { $0.toCached() }
        )
        try? cache.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func syncNotificationQuickActionCategory() {
        let pinned = QuickActionFilter.eligibleQuickActions(
            from: allEligibleQuickActionRecipes,
            preferredIds: credentials?.pinnedQuickActionIds
        )
        let hints = pinned.map { PushQuickActionHint(recipeId: $0.id, name: $0.name) }
        let actions = QuickActionFilter.makeNotificationActions(from: hints)
        let category = UNNotificationCategory(
            identifier: DiskhoundNotificationConstants.alertCategoryIdentifier,
            actions: actions,
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }
}
