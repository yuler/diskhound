use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use chrono::Utc;
use tempfile::TempDir;

use diskhound::config::{CleanupRecipe, CleanupRisk};
use diskhound::crypto::{DerivedVaultKeys, DeviceSigningKey, VaultCrypto, VaultKey};
use diskhound::paths::DiskhoundPaths;
use diskhound::remote_models::{
    CommandAction, CommandPayload, CommandResult, CommandRunState, EncryptedEnvelope, PayloadType,
    RelayWSFrame, SignedCommandEnvelope,
};
use diskhound::remote_store::{CredentialStoreError, RemoteCredentialStore, RemoteCredentials};
use diskhound::remote_sync::RemoteSyncService;
use diskhound::watchdog::WatchdogService;

struct MemoryCredStore(Mutex<Option<RemoteCredentials>>);

impl RemoteCredentialStore for MemoryCredStore {
    fn load(&self) -> Result<Option<RemoteCredentials>, CredentialStoreError> {
        Ok(self.0.lock().unwrap().clone())
    }
    fn save(&self, creds: &RemoteCredentials) -> Result<(), CredentialStoreError> {
        *self.0.lock().unwrap() = Some(creds.clone());
        Ok(())
    }
    fn clear(&self) -> Result<(), CredentialStoreError> {
        *self.0.lock().unwrap() = None;
        Ok(())
    }
}

fn setup_remote(
    enabled: bool,
    remote_control: bool,
) -> (
    TempDir,
    Arc<RemoteSyncService>,
    DerivedVaultKeys,
    DeviceSigningKey,
    String,
) {
    let dir = TempDir::new().unwrap();
    let paths = DiskhoundPaths::new(
        dir.path().join("config"),
        dir.path().join("data"),
        dir.path().join("run"),
    );
    let watchdog = Arc::new(WatchdogService::open(paths).unwrap());
    let mut cfg = watchdog.config_store.load_config();
    cfg.remote.enabled = enabled;
    cfg.remote.remote_control = remote_control;
    watchdog.config_store.save_config(&cfg).unwrap();

    let vault_key = VaultKey::generate();
    let derived = vault_key.derive_keys();
    let host_key = DeviceSigningKey::generate();
    let client_key = DeviceSigningKey::generate();
    let host_id = "host-1".to_string();
    let mut authorized = HashMap::new();
    authorized.insert(
        "client-1".to_string(),
        client_key.verifying_key().to_base64url(),
    );
    let creds = RemoteCredentials {
        vault_key_base64url: vault_key.to_base64url(),
        device_id: host_id.clone(),
        relay_token: "tok".to_string(),
        signing_key_base64url: host_key.to_base64url(),
        relay_url: "https://relay.example.test".to_string(),
        authorized_client_keys: authorized,
    };
    let store: Arc<dyn RemoteCredentialStore> = Arc::new(MemoryCredStore(Mutex::new(Some(creds))));
    let svc = Arc::new(RemoteSyncService::new(watchdog, store));
    (dir, svc, derived, client_key, host_id)
}

fn signed_envelope(
    keys: &DerivedVaultKeys,
    client_key: &DeviceSigningKey,
    target_device_id: &str,
    command_id: &str,
    action: CommandAction,
    recipe_id: Option<&str>,
) -> EncryptedEnvelope {
    let now = Utc::now();
    let payload = CommandPayload {
        command_id: command_id.to_string(),
        target_device_id: target_device_id.to_string(),
        action,
        recipe_id: recipe_id.map(String::from),
        issued_at: now,
        expires_at: now + chrono::Duration::seconds(30),
    };
    let signed = SignedCommandEnvelope::sign(&payload, "client-1", client_key).unwrap();
    VaultCrypto::encrypt_json(&signed, keys, target_device_id, PayloadType::Command).unwrap()
}

fn decode_result(frame: &RelayWSFrame, keys: &DerivedVaultKeys, device_id: &str) -> CommandResult {
    match frame {
        RelayWSFrame::CommandResult { envelope, .. } => {
            VaultCrypto::decrypt_json(envelope, keys, device_id, PayloadType::CommandResult)
                .unwrap()
        }
        other => panic!("expected CommandResult frame, got {other:?}"),
    }
}

#[test]
fn dispatch_ignores_commands_when_remote_sync_disabled() {
    let (_dir, svc, keys, client_key, host_id) = setup_remote(false, true);
    let env = signed_envelope(
        &keys,
        &client_key,
        &host_id,
        "cmd-disabled",
        CommandAction::Refresh,
        None,
    );
    let mut frames = Vec::new();
    let mut events = Vec::new();
    svc.handle_command_dispatch(
        "cmd-disabled",
        &host_id,
        &env,
        |f| frames.push(f),
        |e| events.push(e),
    );
    assert!(frames.is_empty());
    assert!(events.is_empty());
}

#[test]
fn cleanup_guardrails_reject_disabled_missing_and_disallowed_recipes() {
    let (_dir, svc, keys, client_key, host_id) = setup_remote(true, false);
    let env = signed_envelope(
        &keys,
        &client_key,
        &host_id,
        "cmd-rc-off",
        CommandAction::CleanupRun,
        Some("homebrew-cache"),
    );
    let mut frames = Vec::new();
    svc.handle_command_dispatch("cmd-rc-off", &host_id, &env, |f| frames.push(f), |_| {});
    let res = decode_result(frames.last().unwrap(), &keys, &host_id);
    assert_eq!(res.state, CommandRunState::Failed);
    assert_eq!(res.message.as_deref(), Some("REMOTE_CONTROL_DISABLED"));

    let mut cfg = svc.watchdog.config_store.load_config();
    cfg.remote.remote_control = true;
    svc.watchdog.config_store.save_config(&cfg).unwrap();
    let env = signed_envelope(
        &keys,
        &client_key,
        &host_id,
        "cmd-missing",
        CommandAction::CleanupRun,
        Some("does-not-exist"),
    );
    frames.clear();
    svc.handle_command_dispatch("cmd-missing", &host_id, &env, |f| frames.push(f), |_| {});
    let res = decode_result(frames.last().unwrap(), &keys, &host_id);
    assert_eq!(res.state, CommandRunState::Failed);
    assert_eq!(res.message.as_deref(), Some("RECIPE_NOT_FOUND"));

    let mut recipes = svc.watchdog.config_store.load_recipes();
    recipes.push(CleanupRecipe::new(
        "custom-echo",
        "Custom Echo",
        "Custom",
        "echo hi",
        vec![],
        CleanupRisk::Safe,
    ));
    svc.watchdog.config_store.save_recipes(&recipes).unwrap();
    let env = signed_envelope(
        &keys,
        &client_key,
        &host_id,
        "cmd-custom",
        CommandAction::CleanupRun,
        Some("custom-echo"),
    );
    frames.clear();
    svc.handle_command_dispatch("cmd-custom", &host_id, &env, |f| frames.push(f), |_| {});
    let res = decode_result(frames.last().unwrap(), &keys, &host_id);
    assert_eq!(res.state, CommandRunState::Failed);
    assert_eq!(res.message.as_deref(), Some("RECIPE_NOT_ALLOWED"));
}

#[test]
fn remote_refresh_broadcasts_tick_and_alert_events() {
    let (_dir, svc, keys, client_key, host_id) = setup_remote(true, false);
    let mut cfg = svc.watchdog.config_store.load_config();
    cfg.warning_gb = 1e12;
    cfg.critical_gb = 1e11;
    svc.watchdog.config_store.save_config(&cfg).unwrap();

    let env = signed_envelope(
        &keys,
        &client_key,
        &host_id,
        "cmd-refresh",
        CommandAction::Refresh,
        None,
    );
    let mut frames = Vec::new();
    let mut events = Vec::new();
    svc.handle_command_dispatch(
        "cmd-refresh",
        &host_id,
        &env,
        |f| frames.push(f),
        |e| events.push(e),
    );
    assert!(events.iter().any(|e| e["event"] == "tick"));
    assert!(events.iter().any(|e| e["event"] == "alert"));
    let res = decode_result(frames.last().unwrap(), &keys, &host_id);
    assert_eq!(res.state, CommandRunState::Succeeded);
}
