# Diskhound E2EE Protocol Specification & Test Vectors

This directory holds cross-language deterministic test vectors shared by:

- **Rust CLI / Daemon** (`cli/`)
- **Swift Shared Sync Package** (`shared/Sources/DiskhoundSync/`)

Both implementations run automated tests against [`e2ee-test-vectors.json`](./e2ee-test-vectors.json) to guarantee bit-for-bit interoperability across macOS, Linux, and iOS.

## Cryptographic Primitives

| Component          | Algorithm / Format                                                                   |
| ------------------ | ------------------------------------------------------------------------------------ |
| Root Vault Secret  | 256-bit (32-byte) random `VaultKey`, encoded as unpadded RFC 4648 base64url          |
| Key Derivation     | HKDF-SHA256 with empty salt (`""`) and domain-separated `info` strings               |
| Vault Routing ID   | 64-char lowercase hex of 32-byte HKDF output (`info = "diskhound/v1/vault-id"`)      |
| Telemetry Subkey   | 32-byte HKDF output (`info = "diskhound/v1/telemetry"`) for snapshot / bundle / event |
| Command Subkey     | 32-byte HKDF output (`info = "diskhound/v1/command"`) for command / command_result   |
| Push Subkey        | 32-byte HKDF output (`info = "diskhound/v1/push"`) for encrypted push alerts         |
| Envelope Cipher    | AES-256-GCM (12-byte nonce, 16-byte detached tag, schema version `v = 1`)            |
| Envelope AAD       | UTF-8 string `"{vaultId}\|{deviceId}\|{payloadType}\|v{version}"`                    |
| Command Signatures | Ed25519 over UTF-8 canonical (sorted-keys) JSON bytes of `CommandPayload`            |
| Pairing URI        | `diskhound://pair?v=1&relay=<url>&k=<base64url(vaultKey)>&t=<joinToken>`             |

## Regenerating / Verifying

Vectors in [`e2ee-test-vectors.json`](./e2ee-test-vectors.json) were independently generated with OpenSSL via Node.js `node:crypto` and are verified by:

- Rust: `cd cli && cargo test --test e2ee_vectors`
- Swift: `cd shared && swift test --filter CrossLanguageVectorTests`
