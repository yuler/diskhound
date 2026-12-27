import DiskhoundSync
import Foundation
import UserNotifications

// MARK: - Notification Constants

public enum DiskhoundNotificationConstants {
    public static let alertCategoryIdentifier = "DISKHOUND_ALERT_CATEGORY"
    public static let quickActionPrefix = "CLEANUP_QUICK::"
    public static let openCleanupPrefix = "CLEANUP_OPEN::"
    public static let userInfoDeviceIdKey = "diskhound_device_id"
    public static let maxQuickActions = 2
}

// MARK: - Quick Action Filter

public enum QuickActionFilter {
    /// Returns at most 2 built-in `.safe` recipes with `allowRemote == true` and `pinnedQuickAction == true`.
    /// Custom recipes and `.moderate`/`.caution` recipes are strictly rejected from lock-screen quick actions.
    public static func eligibleQuickActions(
        from recipes: [RemoteCleanupMetadata],
        preferredIds: [String]? = nil
    ) -> [RemoteCleanupMetadata] {
        let allowed = recipes.filter { recipe in
            !recipe.isCustom && recipe.risk == .safe && recipe.allowRemote
        }

        if let preferredIds, !preferredIds.isEmpty {
            let byId = Dictionary(uniqueKeysWithValues: allowed.map { ($0.id, $0) })
            let picked = preferredIds.compactMap { byId[$0] }
            return Array(picked.prefix(DiskhoundNotificationConstants.maxQuickActions))
        }

        let pinned = allowed.filter { $0.pinnedQuickAction }
        return Array(pinned.prefix(DiskhoundNotificationConstants.maxQuickActions))
    }

    /// Filters push quick action hints against known recipe metadata when available,
    /// always capping to `maxQuickActions` (2).
    public static func filterPushHints(
        _ hints: [PushQuickActionHint],
        knownRecipes: [RemoteCleanupMetadata]? = nil
    ) -> [PushQuickActionHint] {
        guard let knownRecipes, !knownRecipes.isEmpty else {
            return Array(hints.prefix(DiskhoundNotificationConstants.maxQuickActions))
        }
        let eligibleIds = Set(
            knownRecipes
                .filter { !$0.isCustom && $0.risk == .safe && $0.allowRemote }
                .map(\.id)
        )
        let filtered = hints.filter { eligibleIds.contains($0.recipeId) }
        return Array(filtered.prefix(DiskhoundNotificationConstants.maxQuickActions))
    }

    public static func quickActionIdentifier(for recipeId: String) -> String {
        "\(DiskhoundNotificationConstants.quickActionPrefix)\(recipeId)"
    }

    public static func recipeId(fromActionIdentifier identifier: String) -> String? {
        guard identifier.hasPrefix(DiskhoundNotificationConstants.quickActionPrefix) else {
            return nil
        }
        let recipeId = String(identifier.dropFirst(DiskhoundNotificationConstants.quickActionPrefix.count))
        return recipeId.isEmpty ? nil : recipeId
    }

    public static func makeNotificationActions(from hints: [PushQuickActionHint]) -> [UNNotificationAction] {
        hints
            .prefix(DiskhoundNotificationConstants.maxQuickActions)
            .map { hint in
                UNNotificationAction(
                    identifier: quickActionIdentifier(for: hint.recipeId),
                    title: hint.name,
                    options: [.authenticationRequired]
                )
            }
    }
}

// MARK: - Notification Payload Decryptor

public enum NotificationDecryptError: Error, Sendable, Equatable {
    case missingEncryptedPayload
    case invalidEnvelopeFormat
    case invalidAAD
    case decryptionFailed
}

public struct DecryptedNotificationResult: Sendable, Equatable {
    public let payload: PushAlertPayload
    public let quickActions: [PushQuickActionHint]
    public let interruptionLevel: UNNotificationInterruptionLevel

    public init(
        payload: PushAlertPayload,
        quickActions: [PushQuickActionHint],
        interruptionLevel: UNNotificationInterruptionLevel
    ) {
        self.payload = payload
        self.quickActions = quickActions
        self.interruptionLevel = interruptionLevel
    }
}

/// Pure, testable E2EE push decryptor shared between `DiskhoundNotificationService` (NSE) and unit tests.
public enum NotificationPayloadDecryptor {
    public static func decrypt(
        userInfo: [AnyHashable: Any],
        credentials: IOSVaultCredentials,
        knownRecipes: [RemoteCleanupMetadata]? = nil,
        knownRecipesByDevice: [String: [RemoteCleanupMetadata]]? = nil
    ) throws -> DecryptedNotificationResult {
        let keys = try credentials.derivedKeys()
        let envelope = try extractEnvelope(from: userInfo)
        return try decrypt(
            envelope: envelope,
            keys: keys,
            knownRecipes: knownRecipes,
            knownRecipesByDevice: knownRecipesByDevice
        )
    }

    public static func decrypt(
        envelope: EncryptedEnvelope,
        keys: DerivedVaultKeys,
        deviceId: String? = nil,
        knownRecipes: [RemoteCleanupMetadata]? = nil,
        knownRecipesByDevice: [String: [RemoteCleanupMetadata]]? = nil
    ) throws -> DecryptedNotificationResult {
        let resolvedDeviceId = try deviceId ?? parseDeviceId(fromAAD: envelope.aad, expectedVaultId: keys.vaultId)
        let payload: PushAlertPayload
        do {
            payload = try VaultCrypto.decryptJSON(
                PushAlertPayload.self,
                from: envelope,
                keys: keys,
                deviceId: resolvedDeviceId,
                payloadType: .push
            )
        } catch {
            throw NotificationDecryptError.decryptionFailed
        }

        let scopedRecipes = knownRecipesByDevice?[resolvedDeviceId] ?? knownRecipes
        let quickActions = QuickActionFilter.filterPushHints(payload.quickActions, knownRecipes: scopedRecipes)
        let interruptionLevel: UNNotificationInterruptionLevel
        switch payload.level {
        case .critical:
            interruptionLevel = .timeSensitive
        case .warning:
            interruptionLevel = .active
        case .ok:
            interruptionLevel = .passive
        }

        return DecryptedNotificationResult(
            payload: payload,
            quickActions: quickActions,
            interruptionLevel: interruptionLevel
        )
    }

    public static func extractEnvelope(from userInfo: [AnyHashable: Any]) throws -> EncryptedEnvelope {
        guard let custom = userInfo["custom"] as? [AnyHashable: Any],
              let rawEnc = custom["enc"] else {
            throw NotificationDecryptError.missingEncryptedPayload
        }

        if let dict = rawEnc as? [String: Any] {
            guard
                let nonce = dict["nonce"] as? String,
                let ciphertext = dict["ciphertext"] as? String,
                let tag = dict["tag"] as? String,
                let aad = dict["aad"] as? String
            else {
                throw NotificationDecryptError.invalidEnvelopeFormat
            }
            let version = (dict["v"] as? Int) ?? VaultCrypto.schemaVersion
            return EncryptedEnvelope(v: version, nonce: nonce, ciphertext: ciphertext, tag: tag, aad: aad)
        }

        if let stringValue = rawEnc as? String {
            let decoder = DiskhoundJSON.makeDecoder()
            if let utf8 = stringValue.data(using: .utf8),
               let parsed = try? decoder.decode(EncryptedEnvelope.self, from: utf8) {
                return parsed
            }
            if let base64Data = Data(base64Encoded: stringValue) ?? Base64URL.decode(stringValue),
               let parsed = try? decoder.decode(EncryptedEnvelope.self, from: base64Data) {
                return parsed
            }
            throw NotificationDecryptError.invalidEnvelopeFormat
        }

        throw NotificationDecryptError.invalidEnvelopeFormat
    }

    private static func parseDeviceId(fromAAD aad: String, expectedVaultId: String) throws -> String {
        let parts = aad.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 4,
              String(parts[0]) == expectedVaultId,
              !parts[1].isEmpty,
              String(parts[2]) == PayloadType.push.rawValue else {
            throw NotificationDecryptError.invalidAAD
        }
        return String(parts[1])
    }
}
