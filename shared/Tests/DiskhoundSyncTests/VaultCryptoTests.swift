import CryptoKit
import Foundation
import XCTest
@testable import DiskhoundSync

final class VaultCryptoTests: XCTestCase {
    func testHKDFDerivationIsDeterministicAndDomainSeparated() throws {
        let raw = Data(repeating: 0x42, count: VaultKey.byteCount)
        let key1 = try VaultKey(rawBytes: raw)
        let key2 = try VaultKey(base64URL: key1.base64URLString)

        XCTAssertEqual(key1, key2)

        let derived1 = key1.deriveKeys()
        let derived2 = key2.deriveKeys()

        XCTAssertEqual(derived1, derived2)
        XCTAssertEqual(derived1.vaultId.count, 64)
        XCTAssertEqual(derived1.vaultId, derived1.vaultId.lowercased())

        // All derived keys must be distinct from each other and from the root key.
        XCTAssertNotEqual(derived1.telemetryKeyData, derived1.commandKeyData)
        XCTAssertNotEqual(derived1.telemetryKeyData, derived1.pushKeyData)
        XCTAssertNotEqual(derived1.commandKeyData, derived1.pushKeyData)
        XCTAssertNotEqual(derived1.telemetryKeyData, raw)

        // Different root keys produce different vaultIds and subkeys.
        let otherKey = VaultKey.generate()
        let otherDerived = otherKey.deriveKeys()
        XCTAssertNotEqual(derived1.vaultId, otherDerived.vaultId)
        XCTAssertNotEqual(derived1.telemetryKeyData, otherDerived.telemetryKeyData)
    }

    func testVaultKeyRejectsInvalidLengthsAndBase64() {
        XCTAssertThrowsError(try VaultKey(rawBytes: Data(repeating: 1, count: 16))) { error in
            XCTAssertEqual(error as? VaultCryptoError, .invalidKeyLength(expected: 32, actual: 16))
        }
        XCTAssertThrowsError(try VaultKey(base64URL: "not+valid/base64=")) { error in
            XCTAssertEqual(error as? VaultCryptoError, .invalidBase64URL)
        }
    }

    func testAESGCMRoundTripAndTamperDetection() throws {
        let keys = VaultKey.generate().deriveKeys()
        let deviceId = "host-mac-studio-01"
        let snapshot = SnapshotPayload(
            timestamp: Date(timeIntervalSince1970: 1_760_000_000.125),
            hostName: "Mac Studio",
            osName: "macOS 15.2",
            volumePath: "/",
            totalBytes: 1_000_000_000_000,
            hardAvailableBytes: 120_000_000_000,
            purgeableBytes: 25_000_000_000,
            vmSwapUsedBytes: 2_147_483_648,
            vmSwapTotalBytes: 4_294_967_296,
            apfsSnapshotCount: 3,
            alertLevel: .warning,
            remoteControlEnabled: true,
            alwaysOn: true
        )

        let envelope = try VaultCrypto.encryptJSON(
            snapshot,
            keys: keys,
            deviceId: deviceId,
            payloadType: .snapshot
        )
        XCTAssertEqual(envelope.v, 1)
        XCTAssertEqual(envelope.aad, "\(keys.vaultId)|\(deviceId)|snapshot|v1")

        let decoded = try VaultCrypto.decryptJSON(
            SnapshotPayload.self,
            from: envelope,
            keys: keys,
            deviceId: deviceId,
            payloadType: .snapshot
        )
        XCTAssertEqual(decoded, snapshot)

        // Wrong deviceId fails AAD verification.
        XCTAssertThrowsError(
            try VaultCrypto.decryptJSON(
                SnapshotPayload.self,
                from: envelope,
                keys: keys,
                deviceId: "other-host",
                payloadType: .snapshot
            )
        ) { error in
            XCTAssertEqual(error as? VaultCryptoError, .aadMismatch)
        }

        // Wrong payloadType fails AAD / key separation.
        XCTAssertThrowsError(
            try VaultCrypto.decryptJSON(
                SnapshotPayload.self,
                from: envelope,
                keys: keys,
                deviceId: deviceId,
                payloadType: .event
            )
        ) { error in
            XCTAssertEqual(error as? VaultCryptoError, .aadMismatch)
        }

        // Key separation: decrypting telemetry ciphertext with commandKey fails authentication.
        XCTAssertThrowsError(
            try VaultCrypto.decrypt(
                envelope: envelope,
                key: keys.commandKey,
                vaultId: keys.vaultId,
                deviceId: deviceId,
                payloadType: .snapshot
            )
        ) { error in
            XCTAssertEqual(error as? VaultCryptoError, .authenticationFailed)
        }

        // Tampering ciphertext bytes fails authentication.
        var tamperedBytes = try XCTUnwrap(Base64URL.decode(envelope.ciphertext))
        tamperedBytes[0] ^= 0xFF
        let tamperedEnvelope = EncryptedEnvelope(
            v: envelope.v,
            nonce: envelope.nonce,
            ciphertext: Base64URL.encode(tamperedBytes),
            tag: envelope.tag,
            aad: envelope.aad
        )
        XCTAssertThrowsError(
            try VaultCrypto.decrypt(
                envelope: tamperedEnvelope,
                key: keys.telemetryKey,
                vaultId: keys.vaultId,
                deviceId: deviceId,
                payloadType: .snapshot
            )
        ) { error in
            XCTAssertEqual(error as? VaultCryptoError, .authenticationFailed)
        }
    }

    func testEd25519SignAndVerifyRoundTrip() throws {
        let signingKey = DeviceSigningKey.generate()
        let restoredPrivate = try DeviceSigningKey(base64URL: signingKey.base64URLString)
        let restoredPublic = try DeviceVerifyingKey(base64URL: signingKey.verifyingKey.base64URLString)

        XCTAssertEqual(signingKey, restoredPrivate)
        XCTAssertEqual(signingKey.verifyingKey, restoredPublic)

        let message = Data("diskhound-command-payload".utf8)
        let signature = try restoredPrivate.sign(message)
        XCTAssertTrue(restoredPublic.isValidSignature(signature, for: message))
        XCTAssertFalse(restoredPublic.isValidSignature(signature, for: Data("tampered".utf8)))

        let otherKey = DeviceSigningKey.generate()
        XCTAssertFalse(otherKey.verifyingKey.isValidSignature(signature, for: message))
    }

    func testCommandReplayGuardSecurityPolicies() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_760_000_100)
        let guardActor = CommandReplayGuard(
            maxAgeSeconds: 60,
            maxFutureSkewSeconds: 60,
            clock: { fixedNow }
        )

        let iphoneKey = DeviceSigningKey.generate()
        let rogueKey = DeviceSigningKey.generate()
        let authorizedKeys = ["ios-phone-1": iphoneKey.verifyingKey]

        let validCommand = CommandPayload(
            commandId: "cmd-001",
            targetDeviceId: "host-mac-1",
            action: .cleanupRun,
            recipeId: "xcode-derived-data",
            issuedAt: fixedNow.addingTimeInterval(-10),
            expiresAt: fixedNow.addingTimeInterval(50)
        )
        let validEnvelope = try SignedCommandEnvelope.sign(
            validCommand,
            signerDeviceId: "ios-phone-1",
            signingKey: iphoneKey
        )

        // First verification succeeds.
        let verified = try await guardActor.verifyAndConsume(
            validEnvelope,
            authorizedKeys: authorizedKeys,
            expectedTargetDeviceId: "host-mac-1"
        )
        XCTAssertEqual(verified, validCommand)

        // Replaying the exact same commandId is rejected.
        do {
            _ = try await guardActor.verifyAndConsume(
                validEnvelope,
                authorizedKeys: authorizedKeys,
                expectedTargetDeviceId: "host-mac-1"
            )
            XCTFail("Expected replayedCommand error")
        } catch let error as VaultCryptoError {
            XCTAssertEqual(error, .replayedCommand("cmd-001"))
        }

        // Expired (> 60s old) command is rejected.
        let expiredCommand = CommandPayload(
            commandId: "cmd-expired",
            targetDeviceId: "host-mac-1",
            action: .refresh,
            issuedAt: fixedNow.addingTimeInterval(-70),
            expiresAt: fixedNow.addingTimeInterval(-10)
        )
        let expiredEnvelope = try SignedCommandEnvelope.sign(
            expiredCommand,
            signerDeviceId: "ios-phone-1",
            signingKey: iphoneKey
        )
        do {
            _ = try await guardActor.verifyAndConsume(expiredEnvelope, authorizedKeys: authorizedKeys)
            XCTFail("Expected commandExpired error")
        } catch let error as VaultCryptoError {
            XCTAssertEqual(error, .commandExpired)
        }

        // Future skew > 60s is rejected.
        let futureCommand = CommandPayload(
            commandId: "cmd-future",
            targetDeviceId: "host-mac-1",
            action: .refresh,
            issuedAt: fixedNow.addingTimeInterval(90),
            expiresAt: fixedNow.addingTimeInterval(150)
        )
        let futureEnvelope = try SignedCommandEnvelope.sign(
            futureCommand,
            signerDeviceId: "ios-phone-1",
            signingKey: iphoneKey
        )
        do {
            _ = try await guardActor.verifyAndConsume(futureEnvelope, authorizedKeys: authorizedKeys)
            XCTFail("Expected commandIssuedInFuture error")
        } catch let error as VaultCryptoError {
            XCTAssertEqual(error, .commandIssuedInFuture)
        }

        // Tampered payload fails signature verification.
        let tamperedCommand = CommandPayload(
            commandId: "cmd-tampered",
            targetDeviceId: "host-mac-1",
            action: .cleanupRun,
            recipeId: "other-recipe",
            issuedAt: fixedNow,
            expiresAt: fixedNow.addingTimeInterval(30)
        )
        let tamperedPayloadBytes = try DiskhoundJSON.makeEncoder().encode(tamperedCommand)
        let tamperedEnvelope = SignedCommandEnvelope(
            payload: Base64URL.encode(tamperedPayloadBytes),
            signerDeviceId: validEnvelope.signerDeviceId,
            signature: validEnvelope.signature
        )
        do {
            _ = try await guardActor.verifyAndConsume(tamperedEnvelope, authorizedKeys: authorizedKeys)
            XCTFail("Expected invalidSignature error")
        } catch let error as VaultCryptoError {
            XCTAssertEqual(error, .invalidSignature)
        }

        // Unauthorized signer deviceId is rejected.
        let rogueCommand = CommandPayload(
            commandId: "cmd-rogue",
            targetDeviceId: "host-mac-1",
            action: .refresh,
            issuedAt: fixedNow,
            expiresAt: fixedNow.addingTimeInterval(30)
        )
        let rogueEnvelope = try SignedCommandEnvelope.sign(
            rogueCommand,
            signerDeviceId: "rogue-device",
            signingKey: rogueKey
        )
        do {
            _ = try await guardActor.verifyAndConsume(rogueEnvelope, authorizedKeys: authorizedKeys)
            XCTFail("Expected unauthorizedSigner error")
        } catch let error as VaultCryptoError {
            XCTAssertEqual(error, .unauthorizedSigner)
        }

        // Wrong target deviceId is rejected.
        let wrongTargetCommand = CommandPayload(
            commandId: "cmd-wrong-target",
            targetDeviceId: "host-mac-2",
            action: .refresh,
            issuedAt: fixedNow,
            expiresAt: fixedNow.addingTimeInterval(30)
        )
        let wrongTargetEnvelope = try SignedCommandEnvelope.sign(
            wrongTargetCommand,
            signerDeviceId: "ios-phone-1",
            signingKey: iphoneKey
        )
        do {
            _ = try await guardActor.verifyAndConsume(
                wrongTargetEnvelope,
                authorizedKeys: authorizedKeys,
                expectedTargetDeviceId: "host-mac-1"
            )
            XCTFail("Expected targetDeviceMismatch error")
        } catch let error as VaultCryptoError {
            XCTAssertEqual(error, .targetDeviceMismatch)
        }
    }
}
