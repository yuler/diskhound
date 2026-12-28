import CryptoKit
import Foundation
import XCTest
@testable import DiskhoundSync

final class CrossLanguageVectorTests: XCTestCase {
    private struct VectorFile: Decodable {
        let version: Int
        let hkdf: HKDFVector
        let aesGcm: AESGCMVector
        let ed25519: Ed25519Vector
        let pairingUri: PairingURIVector
    }

    private struct HKDFVector: Decodable {
        let vaultKeyHex: String
        let vaultKeyBase64URL: String
        let vaultId: String
        let telemetryKeyHex: String
        let commandKeyHex: String
        let pushKeyHex: String
    }

    private struct AESGCMVector: Decodable {
        let schemaVersion: Int
        let deviceId: String
        let payloadType: String
        let aad: String
        let nonceHex: String
        let nonceBase64URL: String
        let plaintextUtf8: String
        let ciphertextBase64URL: String
        let tagBase64URL: String
    }

    private struct Ed25519Vector: Decodable {
        let signerDeviceId: String
        let signingKeyHex: String
        let signingKeyBase64URL: String
        let verifyingKeyHex: String
        let verifyingKeyBase64URL: String
        let canonicalPayloadUtf8: String
        let payloadBase64URL: String
        let signatureHex: String
        let signatureBase64URL: String
    }

    private struct PairingURIVector: Decodable {
        let version: Int
        let relayURL: String
        let vaultKeyBase64URL: String
        let joinToken: String
        let uri: String
    }

    private func loadVectors() throws -> VectorFile {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let vectorURL = repoRoot.appendingPathComponent("spec/e2ee-test-vectors.json")
        let data = try Data(contentsOf: vectorURL)
        return try JSONDecoder().decode(VectorFile.self, from: data)
    }

    private func decodeHex(_ hex: String) throws -> Data {
        var bytes = [UInt8]()
        bytes.reserveCapacity(hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else {
                XCTFail("Invalid hex string: \(hex)")
                return Data()
            }
            bytes.append(byte)
            idx = next
        }
        return Data(bytes)
    }

    func testHKDFDerivationMatchesCrossLanguageVectors() throws {
        let vectors = try loadVectors()
        let rawKey = try decodeHex(vectors.hkdf.vaultKeyHex)
        let vaultKey = try VaultKey(rawBytes: rawKey)
        XCTAssertEqual(vaultKey.base64URLString, vectors.hkdf.vaultKeyBase64URL)

        let derived = vaultKey.deriveKeys()
        XCTAssertEqual(derived.vaultId, vectors.hkdf.vaultId)
        XCTAssertEqual(Base64URL.hexEncode(derived.telemetryKeyData), vectors.hkdf.telemetryKeyHex)
        XCTAssertEqual(Base64URL.hexEncode(derived.commandKeyData), vectors.hkdf.commandKeyHex)
        XCTAssertEqual(Base64URL.hexEncode(derived.pushKeyData), vectors.hkdf.pushKeyHex)
    }

    func testAESGCMEnvelopeMatchesCrossLanguageVectors() throws {
        let vectors = try loadVectors()
        let vaultKey = try VaultKey(base64URL: vectors.hkdf.vaultKeyBase64URL)
        let derived = vaultKey.deriveKeys()
        let payloadType = try XCTUnwrap(PayloadType(rawValue: vectors.aesGcm.payloadType))

        let aad = VaultCrypto.makeAAD(
            vaultId: derived.vaultId,
            deviceId: vectors.aesGcm.deviceId,
            payloadType: payloadType,
            version: vectors.aesGcm.schemaVersion
        )
        XCTAssertEqual(aad, vectors.aesGcm.aad)

        // Verify sealing with the fixed vector nonce produces the exact ciphertext & tag.
        let nonceData = try decodeHex(vectors.aesGcm.nonceHex)
        XCTAssertEqual(Base64URL.encode(nonceData), vectors.aesGcm.nonceBase64URL)
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let sealed = try AES.GCM.seal(
            Data(vectors.aesGcm.plaintextUtf8.utf8),
            using: derived.key(for: payloadType),
            nonce: nonce,
            authenticating: Data(aad.utf8)
        )
        XCTAssertEqual(Base64URL.encode(sealed.ciphertext), vectors.aesGcm.ciphertextBase64URL)
        XCTAssertEqual(Base64URL.encode(sealed.tag), vectors.aesGcm.tagBase64URL)

        // Verify opening the vector envelope yields the exact plaintext.
        let envelope = EncryptedEnvelope(
            v: vectors.aesGcm.schemaVersion,
            nonce: vectors.aesGcm.nonceBase64URL,
            ciphertext: vectors.aesGcm.ciphertextBase64URL,
            tag: vectors.aesGcm.tagBase64URL,
            aad: vectors.aesGcm.aad
        )
        let decrypted = try VaultCrypto.decrypt(
            envelope: envelope,
            key: derived.key(for: payloadType),
            vaultId: derived.vaultId,
            deviceId: vectors.aesGcm.deviceId,
            payloadType: payloadType
        )
        XCTAssertEqual(String(decoding: decrypted, as: UTF8.self), vectors.aesGcm.plaintextUtf8)
    }

    func testEd25519CommandSigningMatchesCrossLanguageVectors() async throws {
        let vectors = try loadVectors()
        let signingKey = try DeviceSigningKey(rawBytes: try decodeHex(vectors.ed25519.signingKeyHex))
        XCTAssertEqual(signingKey.base64URLString, vectors.ed25519.signingKeyBase64URL)
        XCTAssertEqual(Base64URL.hexEncode(signingKey.verifyingKey.rawBytes), vectors.ed25519.verifyingKeyHex)
        XCTAssertEqual(signingKey.verifyingKey.base64URLString, vectors.ed25519.verifyingKeyBase64URL)

        let payloadData = Data(vectors.ed25519.canonicalPayloadUtf8.utf8)
        XCTAssertEqual(Base64URL.encode(payloadData), vectors.ed25519.payloadBase64URL)

        let sig = try signingKey.sign(payloadData)
        // CryptoKit randomizes Ed25519 signatures, so compare by verification rather than bytes.
        XCTAssertTrue(signingKey.verifyingKey.isValidSignature(sig, for: payloadData))
        let vectorSignature = try XCTUnwrap(Base64URL.decode(vectors.ed25519.signatureBase64URL))
        XCTAssertEqual(Base64URL.hexEncode(vectorSignature), vectors.ed25519.signatureHex)
        XCTAssertTrue(signingKey.verifyingKey.isValidSignature(vectorSignature, for: payloadData))

        let signedEnvelope = SignedCommandEnvelope(
            payload: vectors.ed25519.payloadBase64URL,
            signerDeviceId: vectors.ed25519.signerDeviceId,
            signature: vectors.ed25519.signatureBase64URL
        )
        let fixedNow = try XCTUnwrap(
            Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse("2025-10-10T00:00:30Z")
        )
        let replayGuard = CommandReplayGuard(clock: { fixedNow })
        let cmd = try await replayGuard.verifyAndConsume(
            signedEnvelope,
            authorizedKeys: [vectors.ed25519.signerDeviceId: signingKey.verifyingKey],
            expectedTargetDeviceId: "host-vector-01"
        )
        XCTAssertEqual(cmd.commandId, "cmd-vector-001")
        XCTAssertEqual(cmd.action, .cleanupRun)
        XCTAssertEqual(cmd.recipeId, "xcode-derived-data")
    }

    func testPairingURIMatchesCrossLanguageVectors() throws {
        let vectors = try loadVectors()
        let vaultKey = try VaultKey(base64URL: vectors.pairingUri.vaultKeyBase64URL)
        let relayURL = try XCTUnwrap(URL(string: vectors.pairingUri.relayURL))
        let payload = try PairingPayload(
            version: vectors.pairingUri.version,
            relayURL: relayURL,
            vaultKey: vaultKey,
            joinToken: vectors.pairingUri.joinToken
        )
        XCTAssertEqual(payload.encodeURI(), vectors.pairingUri.uri)
        let decoded = try PairingPayload.decodeURI(vectors.pairingUri.uri)
        XCTAssertEqual(decoded, payload)
    }
}
