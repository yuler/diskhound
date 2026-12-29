import DiskhoundSync
import Foundation
import Security
import os

// MARK: - App Group & Keychain Constants

public enum DiskhoundSharedConstants {
    public static let appGroupIdentifier = "group.dev.yuler.diskhound"
    public static let keychainService = "dev.yuler.diskhound.vault"
    public static let keychainAccount = "ios-vault-credentials"
    public static let keychainAccessGroupSuffix = "dev.yuler.diskhound"
    public static let officialRelayURL = "https://relay.diskhound.yuler.dev"
    public static let cacheFileName = "vault-state-cache.json"
}

// MARK: - Vault Credentials

public struct IOSVaultCredentials: Sendable, Codable, Equatable {
    public var vaultKeyBase64URL: String
    public var deviceId: String
    public var relayToken: String
    public var signingKeyBase64URL: String
    public var relayURL: String
    public var iCloudKeychainSync: Bool
    public var pinnedQuickActionIds: [String]

    public init(
        vaultKeyBase64URL: String,
        deviceId: String,
        relayToken: String,
        signingKeyBase64URL: String,
        relayURL: String,
        iCloudKeychainSync: Bool = true,
        pinnedQuickActionIds: [String] = []
    ) {
        self.vaultKeyBase64URL = vaultKeyBase64URL
        self.deviceId = deviceId
        self.relayToken = relayToken
        self.signingKeyBase64URL = signingKeyBase64URL
        self.relayURL = relayURL
        self.iCloudKeychainSync = iCloudKeychainSync
        self.pinnedQuickActionIds = pinnedQuickActionIds
    }

    public func vaultKey() throws -> VaultKey {
        try VaultKey(base64URL: vaultKeyBase64URL)
    }

    public func derivedKeys() throws -> DerivedVaultKeys {
        try vaultKey().deriveKeys()
    }

    public func signingKey() throws -> DeviceSigningKey {
        try DeviceSigningKey(base64URL: signingKeyBase64URL)
    }
}

// MARK: - Vault Credential Store

public enum IOSVaultStoreError: Error, LocalizedError, Sendable, Equatable {
    case keychainStatus(OSStatus)
    case encodingFailed
    case decodingFailed

    public var errorDescription: String? {
        switch self {
        case .keychainStatus(let status):
            return "Keychain operation failed with status \(status)."
        case .encodingFailed:
            return "Failed to encode vault credentials."
        case .decodingFailed:
            return "Failed to decode vault credentials."
        }
    }
}

public protocol IOSVaultStoreProtocol: Sendable {
    func load() throws -> IOSVaultCredentials?
    func save(_ credentials: IOSVaultCredentials) throws
    func delete() throws
}

/// Shared Keychain store supporting App Group / Keychain Access Group sharing across
/// the main app, Notification Service Extension, and WidgetKit extension, with automatic
/// fallback when running unsigned in the iOS Simulator.
public struct KeychainIOSVaultStore: IOSVaultStoreProtocol, Sendable {
    private let service: String
    private let account: String
    private let accessGroup: String?

    public init(
        service: String = DiskhoundSharedConstants.keychainService,
        account: String = DiskhoundSharedConstants.keychainAccount,
        accessGroup: String? = nil
    ) {
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
    }

    public func load() throws -> IOSVaultCredentials? {
        // Try shared access group first (when configured), then fall back to default keychain.
        if let accessGroup {
            if let data = try queryData(accessGroup: accessGroup) {
                return try decodeCredentials(data)
            }
        }
        if let data = try queryData(accessGroup: nil) {
            return try decodeCredentials(data)
        }
        return nil
    }

    public func save(_ credentials: IOSVaultCredentials) throws {
        let data: Data
        do {
            data = try DiskhoundJSON.makeEncoder().encode(credentials)
        } catch {
            throw IOSVaultStoreError.encodingFailed
        }

        if let accessGroup {
            let status = upsert(
                data: data,
                accessGroup: accessGroup,
                synchronizable: credentials.iCloudKeychainSync
            )
            if status == errSecSuccess {
                return
            }
            // Fall back to default keychain if unsigned simulator lacks the entitlement.
            if status != errSecMissingEntitlement && status != errSecParam {
                throw IOSVaultStoreError.keychainStatus(status)
            }
        }

        let fallbackStatus = upsert(
            data: data,
            accessGroup: nil,
            synchronizable: credentials.iCloudKeychainSync
        )
        if fallbackStatus == errSecMissingEntitlement && credentials.iCloudKeychainSync {
            // Simulator without iCloud keychain entitlement: retry locally.
            let localStatus = upsert(data: data, accessGroup: nil, synchronizable: false)
            guard localStatus == errSecSuccess else {
                throw IOSVaultStoreError.keychainStatus(localStatus)
            }
            return
        }
        guard fallbackStatus == errSecSuccess else {
            throw IOSVaultStoreError.keychainStatus(fallbackStatus)
        }
    }

    public func delete() throws {
        if let accessGroup {
            deleteItem(accessGroup: accessGroup)
        }
        deleteItem(accessGroup: nil)
    }

    private func queryData(accessGroup: String?) throws -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound || status == errSecMissingEntitlement {
            return nil
        }
        guard status == errSecSuccess else {
            throw IOSVaultStoreError.keychainStatus(status)
        }
        return result as? Data
    }

    private func upsert(data: Data, accessGroup: String?, synchronizable: Bool) -> OSStatus {
        deleteItem(accessGroup: accessGroup)
        var addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecAttrSynchronizable as String: synchronizable ? kCFBooleanTrue as Any : kCFBooleanFalse as Any,
        ]
        if let accessGroup {
            addQuery[kSecAttrAccessGroup as String] = accessGroup
        }
        return SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func deleteItem(accessGroup: String?) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        SecItemDelete(query as CFDictionary)
    }

    private func decodeCredentials(_ data: Data) throws -> IOSVaultCredentials {
        do {
            return try DiskhoundJSON.makeDecoder().decode(IOSVaultCredentials.self, from: data)
        } catch {
            throw IOSVaultStoreError.decodingFailed
        }
    }
}

/// Thread-safe in-memory vault store for unit tests and previews.
public final class InMemoryIOSVaultStore: IOSVaultStoreProtocol, Sendable {
    private let state: OSAllocatedUnfairLock<IOSVaultCredentials?>

    public init(initial: IOSVaultCredentials? = nil) {
        self.state = OSAllocatedUnfairLock(initialState: initial)
    }

    public func load() throws -> IOSVaultCredentials? {
        state.withLock { $0 }
    }

    public func save(_ credentials: IOSVaultCredentials) throws {
        state.withLock { $0 = credentials }
    }

    public func delete() throws {
        state.withLock { $0 = nil }
    }
}

// MARK: - Shared App Group Cache (App <-> WidgetKit)

public struct CachedHostState: Sendable, Codable, Equatable, Identifiable {
    public var id: String { deviceId }
    public let deviceId: String
    public let online: Bool
    public let lastSeen: Date
    public let alwaysOn: Bool
    public let snapshot: SnapshotPayload?
    public let bundle: DetailBundle?
    public let telemetryUpdatedAt: Date?

    public init(
        deviceId: String,
        online: Bool,
        lastSeen: Date,
        alwaysOn: Bool,
        snapshot: SnapshotPayload?,
        bundle: DetailBundle?,
        telemetryUpdatedAt: Date?
    ) {
        self.deviceId = deviceId
        self.online = online
        self.lastSeen = lastSeen
        self.alwaysOn = alwaysOn
        self.snapshot = snapshot
        self.bundle = bundle
        self.telemetryUpdatedAt = telemetryUpdatedAt
    }

    public var displayName: String {
        snapshot?.hostName ?? String(deviceId.prefix(8))
    }
}

public struct CachedVaultSnapshot: Sendable, Codable, Equatable {
    public let vaultId: String
    public let updatedAt: Date
    public let hosts: [CachedHostState]

    public init(vaultId: String, updatedAt: Date, hosts: [CachedHostState]) {
        self.vaultId = vaultId
        self.updatedAt = updatedAt
        self.hosts = hosts
    }
}

/// Persists decrypted host state inside the shared App Group container so WidgetKit
/// timelines render immediately even before a network refresh completes.
public struct SharedVaultCache: Sendable {
    private let fileURL: URL

    public init(
        appGroupIdentifier: String = DiskhoundSharedConstants.appGroupIdentifier,
        fileName: String = DiskhoundSharedConstants.cacheFileName
    ) {
        let baseURL =
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.fileURL = baseURL.appendingPathComponent(fileName)
    }

    public init(directoryURL: URL, fileName: String = DiskhoundSharedConstants.cacheFileName) {
        self.fileURL = directoryURL.appendingPathComponent(fileName)
    }

    public func load() -> CachedVaultSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        return try? DiskhoundJSON.makeDecoder().decode(CachedVaultSnapshot.self, from: data)
    }

    public func save(_ snapshot: CachedVaultSnapshot) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try DiskhoundJSON.makeEncoder().encode(snapshot)
        try data.write(to: fileURL, options: [.atomic])
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
