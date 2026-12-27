import Foundation
import XCTest
@testable import DiskhoundSync

final class PairingURITests: XCTestCase {
    func testEncodeDecodeRoundTrip() throws {
        let vaultKey = VaultKey.generate()
        let relayURL = try XCTUnwrap(URL(string: "https://relay.diskhound.dev"))
        let original = try PairingPayload(
            version: 1,
            relayURL: relayURL,
            vaultKey: vaultKey,
            joinToken: "jt_abc123XYZ-_"
        )

        let uri = original.encodeURI()
        XCTAssertTrue(uri.hasPrefix("diskhound://pair?"))

        let decoded = try PairingPayload.decodeURI(uri)
        XCTAssertEqual(decoded, original)
    }

    func testSelfHostedHTTPWithPortRoundTrip() throws {
        let vaultKey = VaultKey.generate()
        let relayURL = try XCTUnwrap(URL(string: "http://192.168.1.50:8787/custom"))
        let original = try PairingPayload(
            relayURL: relayURL,
            vaultKey: vaultKey,
            joinToken: "join-token-42"
        )

        let decoded = try PairingPayload.decodeURI("  \(original.encodeURI())\n")
        XCTAssertEqual(decoded, original)
    }

    func testRejectsInvalidSchemeHostVersionKeyAndRelay() {
        let validKey = VaultKey.generate().base64URLString

        XCTAssertThrowsError(
            try PairingPayload.decodeURI("https://pair?v=1&relay=https://relay.example&k=\(validKey)&t=tok")
        ) { error in
            XCTAssertEqual(error as? PairingURIError, .invalidScheme("https"))
        }

        XCTAssertThrowsError(
            try PairingPayload.decodeURI("diskhound://other?v=1&relay=https://relay.example&k=\(validKey)&t=tok")
        ) { error in
            XCTAssertEqual(error as? PairingURIError, .invalidHost("other"))
        }

        XCTAssertThrowsError(
            try PairingPayload.decodeURI("diskhound://pair?v=2&relay=https://relay.example&k=\(validKey)&t=tok")
        ) { error in
            XCTAssertEqual(error as? PairingURIError, .unsupportedVersion("2"))
        }

        XCTAssertThrowsError(
            try PairingPayload.decodeURI("diskhound://pair?v=1&relay=ftp://relay.example&k=\(validKey)&t=tok")
        ) { error in
            XCTAssertEqual(error as? PairingURIError, .invalidRelayURL("ftp://relay.example"))
        }

        XCTAssertThrowsError(
            try PairingPayload.decodeURI("diskhound://pair?v=1&relay=https://relay.example&k=short&t=tok")
        ) { error in
            XCTAssertEqual(error as? PairingURIError, .invalidVaultKey)
        }

        XCTAssertThrowsError(
            try PairingPayload.decodeURI("diskhound://pair?v=1&relay=https://relay.example&k=\(validKey)")
        ) { error in
            XCTAssertEqual(error as? PairingURIError, .missingParameter("t"))
        }
    }
}
