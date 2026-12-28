// Pairing URI encoding/decoding and QR code rendering live in `cli/src/pairing.rs`.
use std::collections::HashMap;
use std::sync::Mutex;

use aes_gcm::aead::AeadInPlace;
use aes_gcm::{Aes256Gcm, KeyInit, Nonce, Tag};
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine;
use chrono::{DateTime, Duration, Utc};
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use hkdf::Hkdf;
use rand::rngs::OsRng;
use rand::RngCore;
use serde::de::DeserializeOwned;
use serde::Serialize;
use sha2::Sha256;
use thiserror::Error;

pub use crate::pairing::{render_qr_unicode, PairingPayload};

use crate::remote_models::{
    to_canonical_json_bytes, CommandPayload, EncryptedEnvelope, PayloadType, SignedCommandEnvelope,
};

#[derive(Debug, Error, PartialEq, Eq)]
pub enum CryptoError {
    #[error("invalid key length: expected {expected}, got {actual}")]
    InvalidKeyLength { expected: usize, actual: usize },
    #[error("invalid base64url encoding")]
    InvalidBase64Url,
    #[error("unsupported envelope version: {0}")]
    UnsupportedEnvelopeVersion(u32),
    #[error("AAD mismatch")]
    AadMismatch,
    #[error("invalid nonce")]
    InvalidNonce,
    #[error("authentication failed")]
    AuthenticationFailed,
    #[error("invalid signing key")]
    InvalidSigningKey,
    #[error("invalid verifying key")]
    InvalidVerifyingKey,
    #[error("unauthorized signer")]
    UnauthorizedSigner,
    #[error("invalid signature")]
    InvalidSignature,
    #[error("target device mismatch")]
    TargetDeviceMismatch,
    #[error("command expired")]
    CommandExpired,
    #[error("command issued in future")]
    CommandIssuedInFuture,
    #[error("invalid command validity window")]
    InvalidCommandWindow,
    #[error("replayed command: {0}")]
    ReplayedCommand(String),
    #[error("JSON serialization error: {0}")]
    Json(String),
    #[error("pairing URI error: {0}")]
    PairingUri(String),
    #[error("QR code generation error: {0}")]
    QrCode(String),
}

pub fn b64url_encode(data: &[u8]) -> String {
    URL_SAFE_NO_PAD.encode(data)
}

pub fn b64url_decode(s: &str) -> Result<Vec<u8>, CryptoError> {
    if s.contains('+') || s.contains('/') || s.contains('=') {
        return Err(CryptoError::InvalidBase64Url);
    }
    URL_SAFE_NO_PAD
        .decode(s)
        .map_err(|_| CryptoError::InvalidBase64Url)
}

// MARK: - VaultKey & HKDF-SHA256 Derivation

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct VaultKey {
    raw_bytes: [u8; 32],
}

impl VaultKey {
    pub const BYTE_COUNT: usize = 32;

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, CryptoError> {
        if bytes.len() != Self::BYTE_COUNT {
            return Err(CryptoError::InvalidKeyLength {
                expected: Self::BYTE_COUNT,
                actual: bytes.len(),
            });
        }
        let mut raw_bytes = [0u8; 32];
        raw_bytes.copy_from_slice(bytes);
        Ok(Self { raw_bytes })
    }

    pub fn generate() -> Self {
        let mut raw_bytes = [0u8; 32];
        OsRng.fill_bytes(&mut raw_bytes);
        Self { raw_bytes }
    }

    pub fn from_base64url(s: &str) -> Result<Self, CryptoError> {
        let bytes = b64url_decode(s)?;
        Self::from_bytes(&bytes)
    }

    pub fn raw_bytes(&self) -> &[u8; 32] {
        &self.raw_bytes
    }

    pub fn to_base64url(&self) -> String {
        b64url_encode(&self.raw_bytes)
    }

    pub fn derive_keys(&self) -> DerivedVaultKeys {
        let hk = Hkdf::<Sha256>::new(Some(&[]), &self.raw_bytes);
        let vault_id_bytes = hkdf_expand_32(&hk, b"diskhound/v1/vault-id");
        let telemetry_key = hkdf_expand_32(&hk, b"diskhound/v1/telemetry");
        let command_key = hkdf_expand_32(&hk, b"diskhound/v1/command");
        let push_key = hkdf_expand_32(&hk, b"diskhound/v1/push");
        DerivedVaultKeys {
            vault_id: hex::encode(vault_id_bytes),
            telemetry_key,
            command_key,
            push_key,
        }
    }
}

fn hkdf_expand_32(hk: &Hkdf<Sha256>, info: &[u8]) -> [u8; 32] {
    let mut okm = [0u8; 32];
    hk.expand(info, &mut okm)
        .expect("32 bytes is valid HKDF-SHA256 output length");
    okm
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DerivedVaultKeys {
    /// 64-char lowercase hex encoding of the 32-byte derived vault routing ID.
    pub vault_id: String,
    pub telemetry_key: [u8; 32],
    pub command_key: [u8; 32],
    pub push_key: [u8; 32],
}

impl DerivedVaultKeys {
    pub fn key_for(&self, payload_type: PayloadType) -> &[u8; 32] {
        match payload_type {
            PayloadType::Snapshot | PayloadType::Bundle | PayloadType::Event => &self.telemetry_key,
            PayloadType::Command | PayloadType::CommandResult => &self.command_key,
            PayloadType::Push => &self.push_key,
        }
    }
}

// MARK: - AES-256-GCM Envelope Encryption

pub struct VaultCrypto;

impl VaultCrypto {
    pub const SCHEMA_VERSION: u32 = 1;

    pub fn make_aad(
        vault_id: &str,
        device_id: &str,
        payload_type: PayloadType,
        version: u32,
    ) -> String {
        format!(
            "{vault_id}|{device_id}|{}|v{version}",
            payload_type.as_str()
        )
    }

    pub fn encrypt(
        plaintext: &[u8],
        key: &[u8; 32],
        vault_id: &str,
        device_id: &str,
        payload_type: PayloadType,
    ) -> Result<EncryptedEnvelope, CryptoError> {
        let mut nonce = [0u8; 12];
        OsRng.fill_bytes(&mut nonce);
        Self::encrypt_with_nonce(plaintext, key, &nonce, vault_id, device_id, payload_type)
    }

    pub fn encrypt_with_nonce(
        plaintext: &[u8],
        key: &[u8; 32],
        nonce_bytes: &[u8; 12],
        vault_id: &str,
        device_id: &str,
        payload_type: PayloadType,
    ) -> Result<EncryptedEnvelope, CryptoError> {
        let aad = Self::make_aad(vault_id, device_id, payload_type, Self::SCHEMA_VERSION);
        let cipher =
            Aes256Gcm::new_from_slice(key).map_err(|_| CryptoError::AuthenticationFailed)?;
        let nonce = Nonce::from_slice(nonce_bytes);
        let mut buffer = plaintext.to_vec();
        let tag = cipher
            .encrypt_in_place_detached(nonce, aad.as_bytes(), &mut buffer)
            .map_err(|_| CryptoError::AuthenticationFailed)?;
        Ok(EncryptedEnvelope {
            v: Self::SCHEMA_VERSION,
            nonce: b64url_encode(nonce_bytes),
            ciphertext: b64url_encode(&buffer),
            tag: b64url_encode(tag.as_slice()),
            aad,
        })
    }

    pub fn decrypt(
        envelope: &EncryptedEnvelope,
        key: &[u8; 32],
        vault_id: &str,
        device_id: &str,
        payload_type: PayloadType,
    ) -> Result<Vec<u8>, CryptoError> {
        if envelope.v != Self::SCHEMA_VERSION {
            return Err(CryptoError::UnsupportedEnvelopeVersion(envelope.v));
        }
        let expected_aad = Self::make_aad(vault_id, device_id, payload_type, envelope.v);
        if envelope.aad != expected_aad {
            return Err(CryptoError::AadMismatch);
        }
        let nonce_bytes = b64url_decode(&envelope.nonce)?;
        if nonce_bytes.len() != 12 {
            return Err(CryptoError::InvalidNonce);
        }
        let mut buffer = b64url_decode(&envelope.ciphertext)?;
        let tag_bytes = b64url_decode(&envelope.tag)?;
        if tag_bytes.len() != 16 {
            return Err(CryptoError::AuthenticationFailed);
        }

        let cipher =
            Aes256Gcm::new_from_slice(key).map_err(|_| CryptoError::AuthenticationFailed)?;
        let nonce = Nonce::from_slice(&nonce_bytes);
        let tag = Tag::from_slice(&tag_bytes);
        cipher
            .decrypt_in_place_detached(nonce, expected_aad.as_bytes(), &mut buffer, tag)
            .map_err(|_| CryptoError::AuthenticationFailed)?;
        Ok(buffer)
    }

    pub fn encrypt_json<T: Serialize>(
        value: &T,
        keys: &DerivedVaultKeys,
        device_id: &str,
        payload_type: PayloadType,
    ) -> Result<EncryptedEnvelope, CryptoError> {
        let data = to_canonical_json_bytes(value).map_err(|e| CryptoError::Json(e.to_string()))?;
        Self::encrypt(
            &data,
            keys.key_for(payload_type),
            &keys.vault_id,
            device_id,
            payload_type,
        )
    }

    pub fn decrypt_json<T: DeserializeOwned>(
        envelope: &EncryptedEnvelope,
        keys: &DerivedVaultKeys,
        device_id: &str,
        payload_type: PayloadType,
    ) -> Result<T, CryptoError> {
        let data = Self::decrypt(
            envelope,
            keys.key_for(payload_type),
            &keys.vault_id,
            device_id,
            payload_type,
        )?;
        serde_json::from_slice(&data).map_err(|e| CryptoError::Json(e.to_string()))
    }
}

// MARK: - Ed25519 Device Signing & Verification

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct DeviceVerifyingKey {
    raw_bytes: [u8; 32],
}

impl DeviceVerifyingKey {
    pub const BYTE_COUNT: usize = 32;

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, CryptoError> {
        if bytes.len() != Self::BYTE_COUNT {
            return Err(CryptoError::InvalidVerifyingKey);
        }
        let mut raw_bytes = [0u8; 32];
        raw_bytes.copy_from_slice(bytes);
        VerifyingKey::from_bytes(&raw_bytes).map_err(|_| CryptoError::InvalidVerifyingKey)?;
        Ok(Self { raw_bytes })
    }

    pub fn from_base64url(s: &str) -> Result<Self, CryptoError> {
        let bytes = b64url_decode(s)?;
        Self::from_bytes(&bytes)
    }

    pub fn raw_bytes(&self) -> &[u8; 32] {
        &self.raw_bytes
    }

    pub fn to_base64url(&self) -> String {
        b64url_encode(&self.raw_bytes)
    }

    pub fn is_valid_signature(&self, signature_bytes: &[u8], message: &[u8]) -> bool {
        let Ok(vk) = VerifyingKey::from_bytes(&self.raw_bytes) else {
            return false;
        };
        let Ok(sig) = Signature::from_slice(signature_bytes) else {
            return false;
        };
        vk.verify(message, &sig).is_ok()
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceSigningKey {
    raw_bytes: [u8; 32],
}

impl DeviceSigningKey {
    pub const BYTE_COUNT: usize = 32;

    pub fn from_bytes(bytes: &[u8]) -> Result<Self, CryptoError> {
        if bytes.len() != Self::BYTE_COUNT {
            return Err(CryptoError::InvalidSigningKey);
        }
        let mut raw_bytes = [0u8; 32];
        raw_bytes.copy_from_slice(bytes);
        Ok(Self { raw_bytes })
    }

    pub fn from_base64url(s: &str) -> Result<Self, CryptoError> {
        let bytes = b64url_decode(s)?;
        Self::from_bytes(&bytes)
    }

    pub fn generate() -> Self {
        let mut raw_bytes = [0u8; 32];
        OsRng.fill_bytes(&mut raw_bytes);
        Self { raw_bytes }
    }

    pub fn raw_bytes(&self) -> &[u8; 32] {
        &self.raw_bytes
    }

    pub fn to_base64url(&self) -> String {
        b64url_encode(&self.raw_bytes)
    }

    pub fn verifying_key(&self) -> DeviceVerifyingKey {
        let sk = SigningKey::from_bytes(&self.raw_bytes);
        DeviceVerifyingKey {
            raw_bytes: sk.verifying_key().to_bytes(),
        }
    }

    pub fn sign(&self, message: &[u8]) -> [u8; 64] {
        let sk = SigningKey::from_bytes(&self.raw_bytes);
        sk.sign(message).to_bytes()
    }
}

impl SignedCommandEnvelope {
    pub fn sign(
        command: &CommandPayload,
        signer_device_id: impl Into<String>,
        signing_key: &DeviceSigningKey,
    ) -> Result<Self, CryptoError> {
        let payload_bytes =
            to_canonical_json_bytes(command).map_err(|e| CryptoError::Json(e.to_string()))?;
        let sig = signing_key.sign(&payload_bytes);
        Ok(Self {
            payload: b64url_encode(&payload_bytes),
            signer_device_id: signer_device_id.into(),
            signature: b64url_encode(&sig),
        })
    }

    pub fn decode_payload(&self) -> Result<CommandPayload, CryptoError> {
        let data = b64url_decode(&self.payload)?;
        serde_json::from_slice(&data).map_err(|e| CryptoError::Json(e.to_string()))
    }
}

// MARK: - Command Replay Guard

pub struct CommandReplayGuard {
    pub max_age_seconds: i64,
    pub max_future_skew_seconds: i64,
    seen: Mutex<HashMap<String, DateTime<Utc>>>,
}

impl Default for CommandReplayGuard {
    fn default() -> Self {
        Self::new(60, 60)
    }
}

impl CommandReplayGuard {
    pub fn new(max_age_seconds: i64, max_future_skew_seconds: i64) -> Self {
        Self {
            max_age_seconds,
            max_future_skew_seconds,
            seen: Mutex::new(HashMap::new()),
        }
    }

    pub fn verify_and_consume(
        &self,
        envelope: &SignedCommandEnvelope,
        authorized_keys: &HashMap<String, DeviceVerifyingKey>,
        expected_target_device_id: Option<&str>,
    ) -> Result<CommandPayload, CryptoError> {
        self.verify_and_consume_at(
            envelope,
            authorized_keys,
            expected_target_device_id,
            Utc::now(),
        )
    }

    pub fn verify_and_consume_at(
        &self,
        envelope: &SignedCommandEnvelope,
        authorized_keys: &HashMap<String, DeviceVerifyingKey>,
        expected_target_device_id: Option<&str>,
        now: DateTime<Utc>,
    ) -> Result<CommandPayload, CryptoError> {
        let verifying_key = authorized_keys
            .get(&envelope.signer_device_id)
            .ok_or(CryptoError::UnauthorizedSigner)?;

        let payload_bytes = b64url_decode(&envelope.payload)?;
        let signature_bytes = b64url_decode(&envelope.signature)?;
        if !verifying_key.is_valid_signature(&signature_bytes, &payload_bytes) {
            return Err(CryptoError::InvalidSignature);
        }

        let command: CommandPayload =
            serde_json::from_slice(&payload_bytes).map_err(|e| CryptoError::Json(e.to_string()))?;

        if let Some(expected) = expected_target_device_id {
            if command.target_device_id != expected {
                return Err(CryptoError::TargetDeviceMismatch);
            }
        }

        let window = command.expires_at - command.issued_at;
        if window <= Duration::zero() || window > Duration::seconds(self.max_age_seconds) {
            return Err(CryptoError::InvalidCommandWindow);
        }
        if command.issued_at - now > Duration::seconds(self.max_future_skew_seconds) {
            return Err(CryptoError::CommandIssuedInFuture);
        }
        if now > command.expires_at
            || now - command.issued_at > Duration::seconds(self.max_age_seconds)
        {
            return Err(CryptoError::CommandExpired);
        }

        let cutoff = now - Duration::seconds(self.max_age_seconds + self.max_future_skew_seconds);
        let mut seen = self.seen.lock().unwrap();
        seen.retain(|_, recorded_at| *recorded_at >= cutoff);
        if seen.contains_key(&command.command_id) {
            return Err(CryptoError::ReplayedCommand(command.command_id));
        }
        seen.insert(command.command_id.clone(), now);
        Ok(command)
    }
}
