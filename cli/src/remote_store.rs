use std::collections::HashMap;
use std::env;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::PathBuf;
use std::sync::Mutex;

use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::crypto::{
    CryptoError, DerivedVaultKeys, DeviceSigningKey, DeviceVerifyingKey, VaultKey,
};
use crate::paths::DiskhoundPaths;

#[derive(Debug, Error)]
pub enum CredentialStoreError {
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("JSON error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("keychain error: {0}")]
    Keychain(String),
}

/// Credentials and vault material stored locally for a paired host agent.
/// Wire-compatible with Swift `RemoteCredentials` in macOS Keychain.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RemoteCredentials {
    #[serde(rename = "vaultKeyBase64URL")]
    pub vault_key_base64url: String,
    #[serde(rename = "deviceId")]
    pub device_id: String,
    #[serde(rename = "relayToken")]
    pub relay_token: String,
    #[serde(rename = "signingKeyBase64URL")]
    pub signing_key_base64url: String,
    #[serde(rename = "relayURL")]
    pub relay_url: String,
    #[serde(rename = "authorizedClientKeys", default)]
    pub authorized_client_keys: HashMap<String, String>,
}

impl RemoteCredentials {
    pub fn vault_key(&self) -> Result<VaultKey, CryptoError> {
        VaultKey::from_base64url(&self.vault_key_base64url)
    }

    pub fn derived_keys(&self) -> Result<DerivedVaultKeys, CryptoError> {
        Ok(self.vault_key()?.derive_keys())
    }

    pub fn signing_key(&self) -> Result<DeviceSigningKey, CryptoError> {
        DeviceSigningKey::from_base64url(&self.signing_key_base64url)
    }

    pub fn authorized_verifying_keys(&self) -> HashMap<String, DeviceVerifyingKey> {
        self.authorized_client_keys
            .iter()
            .filter_map(|(id, key_b64)| {
                DeviceVerifyingKey::from_base64url(key_b64)
                    .ok()
                    .map(|vk| (id.clone(), vk))
            })
            .collect()
    }
}

pub trait RemoteCredentialStore: Send + Sync {
    fn load(&self) -> Result<Option<RemoteCredentials>, CredentialStoreError>;
    fn save(&self, credentials: &RemoteCredentials) -> Result<(), CredentialStoreError>;
    fn clear(&self) -> Result<(), CredentialStoreError>;
}

/// File-backed credential store using strict `0600` file permissions.
pub struct FileCredentialStore {
    path: PathBuf,
}

impl FileCredentialStore {
    pub fn new(path: PathBuf) -> Self {
        Self { path }
    }

    pub fn path(&self) -> &PathBuf {
        &self.path
    }
}

impl RemoteCredentialStore for FileCredentialStore {
    fn load(&self) -> Result<Option<RemoteCredentials>, CredentialStoreError> {
        if !self.path.exists() {
            return Ok(None);
        }
        let text = fs::read_to_string(&self.path)?;
        let creds: RemoteCredentials = serde_json::from_str(&text)?;
        Ok(Some(creds))
    }

    fn save(&self, credentials: &RemoteCredentials) -> Result<(), CredentialStoreError> {
        if let Some(parent) = self.path.parent() {
            fs::create_dir_all(parent)?;
        }
        let json = serde_json::to_string_pretty(credentials)?;
        let mut file = OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(true)
            .mode(0o600)
            .open(&self.path)?;
        fs::set_permissions(&self.path, fs::Permissions::from_mode(0o600))?;
        file.write_all(json.as_bytes())?;
        file.flush()?;
        Ok(())
    }

    fn clear(&self) -> Result<(), CredentialStoreError> {
        if self.path.exists() {
            fs::remove_file(&self.path)?;
        }
        Ok(())
    }
}

#[cfg(target_os = "macos")]
pub struct KeychainCredentialStore {
    service: String,
    account: String,
}

#[cfg(target_os = "macos")]
impl KeychainCredentialStore {
    pub const DEFAULT_SERVICE: &'static str = "dev.yuler.diskhound.remote";
    pub const DEFAULT_ACCOUNT: &'static str = "vault-credentials";

    pub fn new(service: impl Into<String>, account: impl Into<String>) -> Self {
        Self {
            service: service.into(),
            account: account.into(),
        }
    }
}

#[cfg(target_os = "macos")]
impl Default for KeychainCredentialStore {
    fn default() -> Self {
        Self::new(Self::DEFAULT_SERVICE, Self::DEFAULT_ACCOUNT)
    }
}

#[cfg(target_os = "macos")]
impl RemoteCredentialStore for KeychainCredentialStore {
    fn load(&self) -> Result<Option<RemoteCredentials>, CredentialStoreError> {
        use security_framework::passwords::get_generic_password;
        match get_generic_password(&self.service, &self.account) {
            Ok(bytes) => {
                let creds: RemoteCredentials = serde_json::from_slice(&bytes)?;
                Ok(Some(creds))
            }
            Err(err) if err.code() == -25300 => Ok(None), // errSecItemNotFound
            Err(err) => Err(CredentialStoreError::Keychain(err.to_string())),
        }
    }

    fn save(&self, credentials: &RemoteCredentials) -> Result<(), CredentialStoreError> {
        use security_framework::passwords::set_generic_password;
        let bytes = serde_json::to_vec(credentials)?;
        set_generic_password(&self.service, &self.account, &bytes)
            .map_err(|e| CredentialStoreError::Keychain(e.to_string()))
    }

    fn clear(&self) -> Result<(), CredentialStoreError> {
        use security_framework::passwords::delete_generic_password;
        match delete_generic_password(&self.service, &self.account) {
            Ok(()) => Ok(()),
            Err(err) if err.code() == -25300 => Ok(()), // errSecItemNotFound
            Err(err) => Err(CredentialStoreError::Keychain(err.to_string())),
        }
    }
}

/// Thread-safe in-memory credential store for unit tests.
pub struct InMemoryCredentialStore {
    inner: Mutex<Option<RemoteCredentials>>,
}

impl InMemoryCredentialStore {
    pub fn new(initial: Option<RemoteCredentials>) -> Self {
        Self {
            inner: Mutex::new(initial),
        }
    }
}

impl RemoteCredentialStore for InMemoryCredentialStore {
    fn load(&self) -> Result<Option<RemoteCredentials>, CredentialStoreError> {
        Ok(self.inner.lock().unwrap().clone())
    }

    fn save(&self, credentials: &RemoteCredentials) -> Result<(), CredentialStoreError> {
        *self.inner.lock().unwrap() = Some(credentials.clone());
        Ok(())
    }

    fn clear(&self) -> Result<(), CredentialStoreError> {
        *self.inner.lock().unwrap() = None;
        Ok(())
    }
}

/// Selects the appropriate credential store for the current platform and environment.
/// On macOS, uses macOS Keychain unless `DISKHOUND_CREDENTIALS_FILE` or `DISKHOUND_CONFIG_DIR`
/// override is set. On Linux, always uses the `0600` JSON file store.
pub fn default_credential_store(paths: &DiskhoundPaths) -> Box<dyn RemoteCredentialStore> {
    let has_override = env::var("DISKHOUND_CREDENTIALS_FILE")
        .ok()
        .is_some_and(|v| !v.trim().is_empty())
        || env::var("DISKHOUND_CONFIG_DIR")
            .ok()
            .is_some_and(|v| !v.trim().is_empty());

    #[cfg(target_os = "macos")]
    {
        if !has_override {
            return Box::new(KeychainCredentialStore::default());
        }
    }
    let _ = has_override;
    Box::new(FileCredentialStore::new(paths.credentials_file()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    #[test]
    fn file_credential_store_enforces_0600_and_roundtrips() {
        let dir = TempDir::new().unwrap();
        let path = dir.path().join("remote.credentials.json");
        let store = FileCredentialStore::new(path.clone());

        assert!(store.load().unwrap().is_none());

        let creds = RemoteCredentials {
            vault_key_base64url: VaultKey::generate().to_base64url(),
            device_id: "host-test-1".to_string(),
            relay_token: "tok_secret_123".to_string(),
            signing_key_base64url: DeviceSigningKey::generate().to_base64url(),
            relay_url: "https://relay.diskhound.yuler.dev".to_string(),
            authorized_client_keys: HashMap::new(),
        };
        store.save(&creds).unwrap();

        let mode = fs::metadata(&path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);

        let loaded = store.load().unwrap().unwrap();
        assert_eq!(loaded, creds);

        store.clear().unwrap();
        assert!(store.load().unwrap().is_none());
        assert!(!path.exists());
    }
}
