use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::process::Command;

use chrono::{DateTime, Duration, Utc};
use serde::Deserialize;
use tempfile::TempDir;

use diskhound::crypto::{
    b64url_encode, render_qr_unicode, CommandReplayGuard, CryptoError, DeviceSigningKey,
    PairingPayload, VaultCrypto, VaultKey,
};
use diskhound::remote_models::{
    CommandAction, CommandPayload, EncryptedEnvelope, PayloadType, SignedCommandEnvelope,
};

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct VectorFile {
    version: u32,
    hkdf: HkdfVector,
    aes_gcm: AesGcmVector,
    ed25519: Ed25519Vector,
    pairing_uri: PairingUriVector,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct HkdfVector {
    vault_key_hex: String,
    #[serde(rename = "vaultKeyBase64URL")]
    vault_key_base64url: String,
    vault_id: String,
    telemetry_key_hex: String,
    command_key_hex: String,
    push_key_hex: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct AesGcmVector {
    schema_version: u32,
    device_id: String,
    payload_type: PayloadType,
    aad: String,
    nonce_hex: String,
    #[serde(rename = "nonceBase64URL")]
    nonce_base64url: String,
    plaintext_utf8: String,
    #[serde(rename = "ciphertextBase64URL")]
    ciphertext_base64url: String,
    #[serde(rename = "tagBase64URL")]
    tag_base64url: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Ed25519Vector {
    signer_device_id: String,
    signing_key_hex: String,
    #[serde(rename = "signingKeyBase64URL")]
    signing_key_base64url: String,
    verifying_key_hex: String,
    #[serde(rename = "verifyingKeyBase64URL")]
    verifying_key_base64url: String,
    canonical_payload_utf8: String,
    #[serde(rename = "payloadBase64URL")]
    payload_base64url: String,
    signature_hex: String,
    #[serde(rename = "signatureBase64URL")]
    signature_base64url: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PairingUriVector {
    version: u32,
    #[serde(rename = "relayURL")]
    relay_url: String,
    #[serde(rename = "vaultKeyBase64URL")]
    vault_key_base64url: String,
    join_token: String,
    uri: String,
}

fn load_vectors() -> VectorFile {
    let manifest_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let vector_path = manifest_dir
        .parent()
        .unwrap()
        .join("spec/e2ee-test-vectors.json");
    let raw = fs::read_to_string(&vector_path).expect("spec/e2ee-test-vectors.json must exist");
    serde_json::from_str(&raw).expect("valid vector JSON")
}

#[test]
fn hkdf_derivation_matches_spec_vectors() {
    let vec = load_vectors();
    assert_eq!(vec.version, 1);

    let key_bytes = hex::decode(&vec.hkdf.vault_key_hex).unwrap();
    let vault_key = VaultKey::from_bytes(&key_bytes).unwrap();
    assert_eq!(vault_key.to_base64url(), vec.hkdf.vault_key_base64url);

    let derived = vault_key.derive_keys();
    assert_eq!(derived.vault_id, vec.hkdf.vault_id);
    assert_eq!(
        hex::encode(derived.telemetry_key),
        vec.hkdf.telemetry_key_hex
    );
    assert_eq!(hex::encode(derived.command_key), vec.hkdf.command_key_hex);
    assert_eq!(hex::encode(derived.push_key), vec.hkdf.push_key_hex);
}

#[test]
fn aes_gcm_envelope_matches_spec_vectors() {
    let vec = load_vectors();
    let vault_key = VaultKey::from_base64url(&vec.hkdf.vault_key_base64url).unwrap();
    let derived = vault_key.derive_keys();

    let aad = VaultCrypto::make_aad(
        &derived.vault_id,
        &vec.aes_gcm.device_id,
        vec.aes_gcm.payload_type,
        vec.aes_gcm.schema_version,
    );
    assert_eq!(aad, vec.aes_gcm.aad);

    let nonce_vec = hex::decode(&vec.aes_gcm.nonce_hex).unwrap();
    let nonce: [u8; 12] = nonce_vec.try_into().unwrap();
    assert_eq!(b64url_encode(&nonce), vec.aes_gcm.nonce_base64url);

    let sealed = VaultCrypto::encrypt_with_nonce(
        vec.aes_gcm.plaintext_utf8.as_bytes(),
        derived.key_for(vec.aes_gcm.payload_type),
        &nonce,
        &derived.vault_id,
        &vec.aes_gcm.device_id,
        vec.aes_gcm.payload_type,
    )
    .unwrap();

    assert_eq!(sealed.v, vec.aes_gcm.schema_version);
    assert_eq!(sealed.nonce, vec.aes_gcm.nonce_base64url);
    assert_eq!(sealed.ciphertext, vec.aes_gcm.ciphertext_base64url);
    assert_eq!(sealed.tag, vec.aes_gcm.tag_base64url);
    assert_eq!(sealed.aad, vec.aes_gcm.aad);

    let opened = VaultCrypto::decrypt(
        &sealed,
        derived.key_for(vec.aes_gcm.payload_type),
        &derived.vault_id,
        &vec.aes_gcm.device_id,
        vec.aes_gcm.payload_type,
    )
    .unwrap();
    assert_eq!(
        String::from_utf8(opened).unwrap(),
        vec.aes_gcm.plaintext_utf8
    );

    // Tampered AAD or wrong device fails.
    let err = VaultCrypto::decrypt(
        &sealed,
        derived.key_for(vec.aes_gcm.payload_type),
        &derived.vault_id,
        "other-host",
        vec.aes_gcm.payload_type,
    )
    .unwrap_err();
    assert_eq!(err, CryptoError::AadMismatch);

    // Wrong subkey fails authentication.
    let err = VaultCrypto::decrypt(
        &sealed,
        &derived.command_key,
        &derived.vault_id,
        &vec.aes_gcm.device_id,
        vec.aes_gcm.payload_type,
    )
    .unwrap_err();
    assert_eq!(err, CryptoError::AuthenticationFailed);

    // Tampered tag fails authentication.
    let tampered = EncryptedEnvelope {
        tag: b64url_encode(&[0u8; 16]),
        ..sealed
    };
    let err = VaultCrypto::decrypt(
        &tampered,
        derived.key_for(vec.aes_gcm.payload_type),
        &derived.vault_id,
        &vec.aes_gcm.device_id,
        vec.aes_gcm.payload_type,
    )
    .unwrap_err();
    assert_eq!(err, CryptoError::AuthenticationFailed);
}

#[test]
fn ed25519_signing_and_replay_guard_match_spec_vectors() {
    let vec = load_vectors();
    let seed = hex::decode(&vec.ed25519.signing_key_hex).unwrap();
    let sk = DeviceSigningKey::from_bytes(&seed).unwrap();
    assert_eq!(sk.to_base64url(), vec.ed25519.signing_key_base64url);

    let vk = sk.verifying_key();
    assert_eq!(hex::encode(vk.raw_bytes()), vec.ed25519.verifying_key_hex);
    assert_eq!(vk.to_base64url(), vec.ed25519.verifying_key_base64url);

    let payload_bytes = vec.ed25519.canonical_payload_utf8.as_bytes();
    assert_eq!(b64url_encode(payload_bytes), vec.ed25519.payload_base64url);

    let sig = sk.sign(payload_bytes);
    assert_eq!(hex::encode(sig), vec.ed25519.signature_hex);
    assert_eq!(b64url_encode(&sig), vec.ed25519.signature_base64url);
    assert!(vk.is_valid_signature(&sig, payload_bytes));

    let envelope = SignedCommandEnvelope {
        payload: vec.ed25519.payload_base64url.clone(),
        signer_device_id: vec.ed25519.signer_device_id.clone(),
        signature: vec.ed25519.signature_base64url.clone(),
    };
    let guard = CommandReplayGuard::default();
    let mut authorized = HashMap::new();
    authorized.insert(vec.ed25519.signer_device_id.clone(), vk);

    let now: DateTime<Utc> = "2025-10-10T00:00:30Z".parse().unwrap();
    let cmd = guard
        .verify_and_consume_at(&envelope, &authorized, Some("host-vector-01"), now)
        .unwrap();
    assert_eq!(cmd.command_id, "cmd-vector-001");
    assert_eq!(cmd.action, CommandAction::CleanupRun);
    assert_eq!(cmd.recipe_id.as_deref(), Some("xcode-derived-data"));

    // Replay of the same commandId must be rejected.
    let replay_err = guard
        .verify_and_consume_at(&envelope, &authorized, Some("host-vector-01"), now)
        .unwrap_err();
    assert_eq!(
        replay_err,
        CryptoError::ReplayedCommand("cmd-vector-001".to_string())
    );

    // Expired command must be rejected.
    let expired_cmd = CommandPayload {
        command_id: "cmd-expired".to_string(),
        target_device_id: "host-vector-01".to_string(),
        action: CommandAction::Refresh,
        recipe_id: None,
        issued_at: now - Duration::seconds(90),
        expires_at: now - Duration::seconds(30),
    };
    let expired_env =
        SignedCommandEnvelope::sign(&expired_cmd, &vec.ed25519.signer_device_id, &sk).unwrap();
    let exp_err = guard
        .verify_and_consume_at(&expired_env, &authorized, Some("host-vector-01"), now)
        .unwrap_err();
    assert_eq!(exp_err, CryptoError::CommandExpired);
}

#[test]
fn pairing_uri_and_qr_match_spec_vectors() {
    let vec = load_vectors();
    let vault_key = VaultKey::from_base64url(&vec.pairing_uri.vault_key_base64url).unwrap();
    let payload = PairingPayload::new(
        &vec.pairing_uri.relay_url,
        vault_key,
        &vec.pairing_uri.join_token,
    )
    .unwrap();
    assert_eq!(payload.version, vec.pairing_uri.version);
    assert_eq!(payload.encode_uri(), vec.pairing_uri.uri);

    let decoded = PairingPayload::decode_uri(&vec.pairing_uri.uri).unwrap();
    assert_eq!(decoded, payload);

    let qr = render_qr_unicode(&vec.pairing_uri.uri).unwrap();
    assert!(qr.contains('█') || qr.contains('▀') || qr.contains('▄'));
}

#[test]
fn cli_remote_json_smoke_tests() {
    let tmp = TempDir::new().unwrap();
    let cfg_dir = tmp.path().join("config");
    let data_dir = tmp.path().join("data");
    let run_dir = tmp.path().join("run");
    let bin = env!("CARGO_BIN_EXE_diskhound");

    let run_cli = |args: &[&str]| {
        Command::new(bin)
            .args(args)
            .env("DISKHOUND_CONFIG_DIR", &cfg_dir)
            .env("DISKHOUND_DATA_DIR", &data_dir)
            .env("DISKHOUND_RUNTIME_DIR", &run_dir)
            .output()
            .expect("run diskhound binary")
    };

    // 1. `diskhound remote status --json` when unpaired
    let out = run_cli(&["remote", "status", "--json"]);
    assert!(
        out.status.success(),
        "stderr: {}",
        String::from_utf8_lossy(&out.stderr)
    );
    let val: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap();
    assert_eq!(val["enabled"], false);
    assert_eq!(val["paired"], false);

    // 2. `diskhound remote allow/deny <recipe> --json`
    std::fs::create_dir_all(&cfg_dir).unwrap();
    std::fs::write(
        cfg_dir.join("cleanup.toml"),
        "[[cleanups]]\nid = \"docker-prune\"\nname = \"Prune Unused Docker Data\"\ndescription = \"Remove unused Docker data.\"\ncommand = \"docker system prune -af\"\ntarget_paths = []\nrisk = \"moderate\"\n",
    )
    .unwrap();
    let allow_out = run_cli(&["remote", "allow", "docker-prune", "--json"]);
    assert!(allow_out.status.success());
    let allow_val: serde_json::Value = serde_json::from_slice(&allow_out.stdout).unwrap();
    assert_eq!(allow_val["recipeId"], "docker-prune");
    assert_eq!(allow_val["allowRemote"], true);

    let deny_out = run_cli(&["remote", "deny", "docker-prune", "--json"]);
    assert!(deny_out.status.success());
    let deny_val: serde_json::Value = serde_json::from_slice(&deny_out.stdout).unwrap();
    assert_eq!(deny_val["recipeId"], "docker-prune");
    assert_eq!(deny_val["allowRemote"], false);

    // 3. `diskhound remote unpair --json`
    let unpair_out = run_cli(&["remote", "unpair", "--json"]);
    assert!(unpair_out.status.success());
    let unpair_val: serde_json::Value = serde_json::from_slice(&unpair_out.stdout).unwrap();
    assert_eq!(unpair_val["unpaired"], true);
}
