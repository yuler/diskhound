import DiskhoundSync
import Foundation
import Security

/// Credentials and vault material stored locally for a paired host agent.
public struct RemoteCredentials: Sendable, Codable, Equatable {
    public var vaultKeyBase64URL: String
    public var deviceId: String
    public var relayToken: String
    public var signingKeyBase64URL: String
    public var relayURL: String
    /// Map of paired client `deviceId` -> base64url-encoded Ed25519 verifying key.
    public var authorizedClientKeys: [String: String]

    public init(
        vaultKeyBase64URL: String,
        deviceId: String,
        relayToken: String,
        signingKeyBase64URL: String,
        relayURL: String,
        authorizedClientKeys: [String: String] = [:]
    ) {
        self.vaultKeyBase64URL = vaultKeyBase64URL
        self.deviceId = deviceId
        self.relayToken = relayToken
        self.signingKeyBase64URL = signingKeyBase64URL
        self.relayURL = relayURL
        self.authorizedClientKeys = authorizedClientKeys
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

    public func authorizedVerifyingKeys() -> [String: DeviceVerifyingKey] {
        var result: [String: DeviceVerifyingKey] = [:]
        for (clientId, keyB64) in authorizedClientKeys {
            if let key = try? DeviceVerifyingKey(base64URL: keyB64) {
                result[clientId] = key
            }
        }
        return result
    }
}

public protocol RemoteCredentialStoring: Sendable {
    func load() throws -> RemoteCredentials?
    func save(_ credentials: RemoteCredentials) throws
    func clear() throws
}

public enum RemoteCredentialStoreError: Error, LocalizedError, Sendable {
    case keychainError(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .keychainError(let status):
            if let msg = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(msg)"
            }
            return "Keychain error (\(status))"
        }
    }
}

/// macOS Keychain-backed credential store for `RemoteCredentials`.
public final class KeychainCredentialStore: RemoteCredentialStoring, Sendable {
    public let service: String
    public let account: String

    public init(
        service: String = "dev.yuler.diskhound.remote",
        account: String = "vault-credentials"
    ) {
        self.service = service
        self.account = account
    }

    public func load() throws -> RemoteCredentials? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw RemoteCredentialStoreError.keychainError(status)
        }
        return try DiskhoundJSON.makeDecoder().decode(RemoteCredentials.self, from: data)
    }

    public func save(_ credentials: RemoteCredentials) throws {
        let data = try DiskhoundJSON.makeEncoder().encode(credentials)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw RemoteCredentialStoreError.keychainError(updateStatus)
        }
        var addQuery = query
        addQuery[kSecValueData] = data
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw RemoteCredentialStoreError.keychainError(addStatus)
        }
    }

    public func clear() throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw RemoteCredentialStoreError.keychainError(status)
        }
    }
}

/// Thread-safe in-memory credential store for unit tests.
public final class InMemoryCredentialStore: RemoteCredentialStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: RemoteCredentials?

    public init(initial: RemoteCredentials? = nil) {
        self.stored = initial
    }

    public func load() throws -> RemoteCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    public func save(_ credentials: RemoteCredentials) throws {
        lock.lock()
        defer { lock.unlock() }
        stored = credentials
    }

    public func clear() throws {
        lock.lock()
        defer { lock.unlock() }
        stored = nil
    }
}
