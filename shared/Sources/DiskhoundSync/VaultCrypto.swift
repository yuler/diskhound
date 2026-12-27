import CryptoKit
import Foundation

// MARK: - Errors

public enum VaultCryptoError: Error, Sendable, Equatable {
    case invalidKeyLength(expected: Int, actual: Int)
    case invalidBase64URL
    case unsupportedEnvelopeVersion(Int)
    case aadMismatch
    case invalidNonce
    case authenticationFailed
    case invalidSigningKey
    case invalidVerifyingKey
    case unauthorizedSigner
    case invalidSignature
    case targetDeviceMismatch
    case commandExpired
    case commandIssuedInFuture
    case invalidCommandWindow
    case replayedCommand(String)
}

// MARK: - VaultKey & HKDF-SHA256 Derivation

/// 256-bit root vault secret shared across paired devices (never sent to the relay).
public struct VaultKey: Sendable, Hashable {
    public static let byteCount = 32

    public let rawBytes: Data

    public init(rawBytes: Data) throws {
        guard rawBytes.count == Self.byteCount else {
            throw VaultCryptoError.invalidKeyLength(expected: Self.byteCount, actual: rawBytes.count)
        }
        self.rawBytes = rawBytes
    }

    /// Generates a cryptographically secure random 256-bit vault key.
    public static func generate() -> VaultKey {
        let key = SymmetricKey(size: .bits256)
        let bytes = key.withUnsafeBytes { Data($0) }
        return try! VaultKey(rawBytes: bytes)
    }

    public init(base64URL: String) throws {
        guard let decoded = Base64URL.decode(base64URL) else {
            throw VaultCryptoError.invalidBase64URL
        }
        try self.init(rawBytes: decoded)
    }

    public var base64URLString: String {
        Base64URL.encode(rawBytes)
    }

    public func deriveKeys() -> DerivedVaultKeys {
        let ikm = SymmetricKey(data: rawBytes)
        let vaultIdKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Data(),
            info: Data("diskhound/v1/vault-id".utf8),
            outputByteCount: 32
        )
        let telemetryKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Data(),
            info: Data("diskhound/v1/telemetry".utf8),
            outputByteCount: 32
        )
        let commandKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Data(),
            info: Data("diskhound/v1/command".utf8),
            outputByteCount: 32
        )
        let pushKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Data(),
            info: Data("diskhound/v1/push".utf8),
            outputByteCount: 32
        )
        let vaultIdData = vaultIdKey.withUnsafeBytes { Data($0) }
        return DerivedVaultKeys(
            vaultId: Base64URL.hexEncode(vaultIdData),
            telemetryKeyData: telemetryKey.withUnsafeBytes { Data($0) },
            commandKeyData: commandKey.withUnsafeBytes { Data($0) },
            pushKeyData: pushKey.withUnsafeBytes { Data($0) }
        )
    }
}

/// Domain-separated subkeys derived from a `VaultKey` via HKDF-SHA256.
public struct DerivedVaultKeys: Sendable, Equatable {
    /// 64-char lowercase hex encoding of the 32-byte derived vault routing ID.
    public let vaultId: String
    public let telemetryKeyData: Data
    public let commandKeyData: Data
    public let pushKeyData: Data

    public var telemetryKey: SymmetricKey { SymmetricKey(data: telemetryKeyData) }
    public var commandKey: SymmetricKey { SymmetricKey(data: commandKeyData) }
    public var pushKey: SymmetricKey { SymmetricKey(data: pushKeyData) }

    public func key(for payloadType: PayloadType) -> SymmetricKey {
        switch payloadType {
        case .snapshot, .bundle, .event:
            return telemetryKey
        case .command, .commandResult:
            return commandKey
        case .push:
            return pushKey
        }
    }
}

// MARK: - AES-256-GCM Envelope Encryption

public enum VaultCrypto {
    public static let schemaVersion = 1

    public static func makeAAD(
        vaultId: String,
        deviceId: String,
        payloadType: PayloadType,
        version: Int = schemaVersion
    ) -> String {
        "\(vaultId)|\(deviceId)|\(payloadType.rawValue)|v\(version)"
    }

    public static func encrypt(
        plaintext: Data,
        key: SymmetricKey,
        vaultId: String,
        deviceId: String,
        payloadType: PayloadType
    ) throws -> EncryptedEnvelope {
        let aad = makeAAD(
            vaultId: vaultId,
            deviceId: deviceId,
            payloadType: payloadType,
            version: schemaVersion
        )
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(
            plaintext,
            using: key,
            nonce: nonce,
            authenticating: Data(aad.utf8)
        )
        return EncryptedEnvelope(
            v: schemaVersion,
            nonce: Base64URL.encode(Data(sealed.nonce)),
            ciphertext: Base64URL.encode(sealed.ciphertext),
            tag: Base64URL.encode(sealed.tag),
            aad: aad
        )
    }

    public static func decrypt(
        envelope: EncryptedEnvelope,
        key: SymmetricKey,
        vaultId: String,
        deviceId: String,
        payloadType: PayloadType
    ) throws -> Data {
        guard envelope.v == schemaVersion else {
            throw VaultCryptoError.unsupportedEnvelopeVersion(envelope.v)
        }
        let expectedAAD = makeAAD(
            vaultId: vaultId,
            deviceId: deviceId,
            payloadType: payloadType,
            version: envelope.v
        )
        guard envelope.aad == expectedAAD else {
            throw VaultCryptoError.aadMismatch
        }
        guard
            let nonceData = Base64URL.decode(envelope.nonce),
            let ciphertextData = Base64URL.decode(envelope.ciphertext),
            let tagData = Base64URL.decode(envelope.tag)
        else {
            throw VaultCryptoError.invalidBase64URL
        }
        let nonce: AES.GCM.Nonce
        do {
            nonce = try AES.GCM.Nonce(data: nonceData)
        } catch {
            throw VaultCryptoError.invalidNonce
        }
        do {
            let sealed = try AES.GCM.SealedBox(
                nonce: nonce,
                ciphertext: ciphertextData,
                tag: tagData
            )
            return try AES.GCM.open(
                sealed,
                using: key,
                authenticating: Data(expectedAAD.utf8)
            )
        } catch {
            throw VaultCryptoError.authenticationFailed
        }
    }

    public static func encryptJSON<T: Encodable>(
        _ value: T,
        keys: DerivedVaultKeys,
        deviceId: String,
        payloadType: PayloadType
    ) throws -> EncryptedEnvelope {
        let data = try DiskhoundJSON.makeEncoder().encode(value)
        return try encrypt(
            plaintext: data,
            key: keys.key(for: payloadType),
            vaultId: keys.vaultId,
            deviceId: deviceId,
            payloadType: payloadType
        )
    }

    public static func decryptJSON<T: Decodable>(
        _ type: T.Type,
        from envelope: EncryptedEnvelope,
        keys: DerivedVaultKeys,
        deviceId: String,
        payloadType: PayloadType
    ) throws -> T {
        let data = try decrypt(
            envelope: envelope,
            key: keys.key(for: payloadType),
            vaultId: keys.vaultId,
            deviceId: deviceId,
            payloadType: payloadType
        )
        return try DiskhoundJSON.makeDecoder().decode(T.self, from: data)
    }
}

// MARK: - Ed25519 Device Signing & Verification

public struct DeviceVerifyingKey: Sendable, Hashable {
    public static let byteCount = 32

    public let rawBytes: Data

    public init(rawBytes: Data) throws {
        guard rawBytes.count == Self.byteCount else {
            throw VaultCryptoError.invalidVerifyingKey
        }
        do {
            _ = try Curve25519.Signing.PublicKey(rawRepresentation: rawBytes)
        } catch {
            throw VaultCryptoError.invalidVerifyingKey
        }
        self.rawBytes = rawBytes
    }

    public init(base64URL: String) throws {
        guard let decoded = Base64URL.decode(base64URL) else {
            throw VaultCryptoError.invalidBase64URL
        }
        try self.init(rawBytes: decoded)
    }

    public var base64URLString: String {
        Base64URL.encode(rawBytes)
    }

    public func isValidSignature(_ signature: Data, for data: Data) -> Bool {
        guard let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: rawBytes) else {
            return false
        }
        return publicKey.isValidSignature(signature, for: data)
    }
}

public struct DeviceSigningKey: Sendable, Equatable {
    public static let byteCount = 32

    public let rawBytes: Data

    public init(rawBytes: Data) throws {
        guard rawBytes.count == Self.byteCount else {
            throw VaultCryptoError.invalidSigningKey
        }
        do {
            _ = try Curve25519.Signing.PrivateKey(rawRepresentation: rawBytes)
        } catch {
            throw VaultCryptoError.invalidSigningKey
        }
        self.rawBytes = rawBytes
    }

    public init(base64URL: String) throws {
        guard let decoded = Base64URL.decode(base64URL) else {
            throw VaultCryptoError.invalidBase64URL
        }
        try self.init(rawBytes: decoded)
    }

    public static func generate() -> DeviceSigningKey {
        let key = Curve25519.Signing.PrivateKey()
        return try! DeviceSigningKey(rawBytes: key.rawRepresentation)
    }

    public var base64URLString: String {
        Base64URL.encode(rawBytes)
    }

    public var verifyingKey: DeviceVerifyingKey {
        let privateKey = try! Curve25519.Signing.PrivateKey(rawRepresentation: rawBytes)
        return try! DeviceVerifyingKey(rawBytes: privateKey.publicKey.rawRepresentation)
    }

    public func sign(_ data: Data) throws -> Data {
        let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: rawBytes)
        return try privateKey.signature(for: data)
    }
}

// MARK: - Signed Command Envelope & Replay Protection

/// Ed25519-signed command payload carried inside an AES-256-GCM command envelope.
public struct SignedCommandEnvelope: Sendable, Codable, Equatable {
    /// Base64url-encoded UTF-8 JSON representation of `CommandPayload`.
    public let payload: String
    /// Device ID of the paired client that signed this command.
    public let signerDeviceId: String
    /// Base64url-encoded 64-byte Ed25519 signature over the raw payload bytes.
    public let signature: String

    public init(payload: String, signerDeviceId: String, signature: String) {
        self.payload = payload
        self.signerDeviceId = signerDeviceId
        self.signature = signature
    }

    public static func sign(
        _ command: CommandPayload,
        signerDeviceId: String,
        signingKey: DeviceSigningKey
    ) throws -> SignedCommandEnvelope {
        let payloadData = try DiskhoundJSON.makeEncoder().encode(command)
        let sig = try signingKey.sign(payloadData)
        return SignedCommandEnvelope(
            payload: Base64URL.encode(payloadData),
            signerDeviceId: signerDeviceId,
            signature: Base64URL.encode(sig)
        )
    }

    public func decodePayload() throws -> CommandPayload {
        guard let data = Base64URL.decode(payload) else {
            throw VaultCryptoError.invalidBase64URL
        }
        return try DiskhoundJSON.makeDecoder().decode(CommandPayload.self, from: data)
    }
}

/// Actor enforcing Ed25519 signer authorization, 60-second validity window, and commandId replay rejection.
public actor CommandReplayGuard {
    public let maxAgeSeconds: TimeInterval
    public let maxFutureSkewSeconds: TimeInterval
    private let clock: @Sendable () -> Date
    private var seenCommandIds: [String: Date] = [:]

    public init(
        maxAgeSeconds: TimeInterval = 60,
        maxFutureSkewSeconds: TimeInterval = 60,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.maxAgeSeconds = maxAgeSeconds
        self.maxFutureSkewSeconds = maxFutureSkewSeconds
        self.clock = clock
    }

    public func verifyAndConsume(
        _ envelope: SignedCommandEnvelope,
        authorizedKeys: [String: DeviceVerifyingKey],
        expectedTargetDeviceId: String? = nil
    ) throws -> CommandPayload {
        guard let verifyingKey = authorizedKeys[envelope.signerDeviceId] else {
            throw VaultCryptoError.unauthorizedSigner
        }
        guard
            let payloadData = Base64URL.decode(envelope.payload),
            let signatureData = Base64URL.decode(envelope.signature)
        else {
            throw VaultCryptoError.invalidBase64URL
        }
        guard verifyingKey.isValidSignature(signatureData, for: payloadData) else {
            throw VaultCryptoError.invalidSignature
        }

        let command = try DiskhoundJSON.makeDecoder().decode(CommandPayload.self, from: payloadData)

        if let expectedTargetDeviceId, command.targetDeviceId != expectedTargetDeviceId {
            throw VaultCryptoError.targetDeviceMismatch
        }

        let now = clock()
        let window = command.expiresAt.timeIntervalSince(command.issuedAt)
        guard window > 0 && window <= maxAgeSeconds else {
            throw VaultCryptoError.invalidCommandWindow
        }
        if command.issuedAt.timeIntervalSince(now) > maxFutureSkewSeconds {
            throw VaultCryptoError.commandIssuedInFuture
        }
        if now > command.expiresAt || now.timeIntervalSince(command.issuedAt) > maxAgeSeconds {
            throw VaultCryptoError.commandExpired
        }

        pruneSeenCommands(before: now.addingTimeInterval(-(maxAgeSeconds + maxFutureSkewSeconds)))

        if seenCommandIds[command.commandId] != nil {
            throw VaultCryptoError.replayedCommand(command.commandId)
        }
        seenCommandIds[command.commandId] = now
        return command
    }

    private func pruneSeenCommands(before cutoff: Date) {
        seenCommandIds = seenCommandIds.filter { _, recordedAt in
            recordedAt >= cutoff
        }
    }
}
