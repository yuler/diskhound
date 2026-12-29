// WebSocket command loop lives in `cli/src/remote_commands.rs`; telemetry builders live in `cli/src/remote_telemetry.rs`.
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicI32};
use std::sync::{Arc, Mutex};

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use thiserror::Error;
use uuid::Uuid;

use crate::alerts::DiskAlertLevel;
use crate::config::ConfigError;
use crate::crypto::{
    CommandReplayGuard, CryptoError, DeviceSigningKey, PairingPayload, VaultCrypto, VaultKey,
};
use crate::format;
use crate::history::{DiskhoundEvent, EventSeverity, EventType, HistoryError};
use crate::metrics::DiskSnapshot;
use crate::remote_client::{RemoteClientError, RemoteSyncClient};
use crate::remote_models::{
    AlertSeverityLevel, DeviceRole, EventPayload, PayloadType, PushAlertPayload,
    RelayPushEnvelopeBody, RelayPushNotificationBody, RelayWSFrame, RevokeDeviceResponse,
    VaultStateResponse,
};
use crate::remote_store::{CredentialStoreError, RemoteCredentialStore, RemoteCredentials};
use crate::remote_telemetry::{
    build_detail_bundle, build_push_quick_actions, build_snapshot_payload, default_host_name,
};
use crate::scanner::DirectoryDelta;
use crate::watchdog::{WatchdogService, WatchdogTickResult};

#[derive(Debug, Error)]
pub enum RemoteSyncError {
    #[error("host is not paired to a remote vault")]
    NotPaired,
    #[error("crypto error: {0}")]
    Crypto(#[from] CryptoError),
    #[error("credential store error: {0}")]
    Store(#[from] CredentialStoreError),
    #[error("relay client error: {0}")]
    Client(#[from] RemoteClientError),
    #[error("config error: {0}")]
    Config(#[from] ConfigError),
    #[error("history error: {0}")]
    History(#[from] HistoryError),
    #[error("JSON error: {0}")]
    Json(#[from] serde_json::Error),
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RemoteLiveStatus {
    pub connected: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_sync_at: Option<DateTime<Utc>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_error: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub vault_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub device_id: Option<String>,
}

struct SyncTimers {
    last_heartbeat_at: Option<DateTime<Utc>>,
    last_bundle_at: Option<DateTime<Utc>>,
}

pub(crate) struct ActiveCleanup {
    pub(crate) command_id: String,
    pub(crate) canceled: Arc<AtomicBool>,
    pub(crate) child_pid: Arc<AtomicI32>,
}

pub struct RemoteSyncService {
    pub watchdog: Arc<WatchdogService>,
    pub credential_store: Arc<dyn RemoteCredentialStore>,
    pub client: RemoteSyncClient,
    pub replay_guard: CommandReplayGuard,
    status: Mutex<RemoteLiveStatus>,
    timers: Mutex<SyncTimers>,
    pub(crate) active_cleanup: Mutex<Option<ActiveCleanup>>,
    pub(crate) outgoing_frames: Mutex<Vec<RelayWSFrame>>,
}

impl RemoteSyncService {
    pub fn new(
        watchdog: Arc<WatchdogService>,
        credential_store: Arc<dyn RemoteCredentialStore>,
    ) -> Self {
        let initial_status = match credential_store.load().ok().flatten() {
            Some(creds) => RemoteLiveStatus {
                connected: false,
                last_sync_at: None,
                last_error: None,
                vault_id: creds.derived_keys().ok().map(|k| k.vault_id),
                device_id: Some(creds.device_id),
            },
            None => RemoteLiveStatus::default(),
        };
        Self {
            watchdog,
            credential_store,
            client: RemoteSyncClient::new(),
            replay_guard: CommandReplayGuard::default(),
            status: Mutex::new(initial_status),
            timers: Mutex::new(SyncTimers {
                last_heartbeat_at: None,
                last_bundle_at: None,
            }),
            active_cleanup: Mutex::new(None),
            outgoing_frames: Mutex::new(Vec::new()),
        }
    }

    pub fn current_credentials(&self) -> Option<RemoteCredentials> {
        self.credential_store.load().ok().flatten()
    }

    pub fn live_status(&self) -> RemoteLiveStatus {
        let mut st = self.status.lock().unwrap().clone();
        if st.device_id.is_none() {
            if let Some(creds) = self.current_credentials() {
                st.device_id = Some(creds.device_id.clone());
                st.vault_id = creds.derived_keys().ok().map(|k| k.vault_id);
            }
        }
        st
    }

    pub(crate) fn set_connected(
        &self,
        connected: bool,
        error: Option<String>,
        on_event: &Arc<dyn Fn(Value) + Send + Sync>,
    ) {
        let snapshot = {
            let mut st = self.status.lock().unwrap();
            st.connected = connected;
            if let Some(err) = error {
                st.last_error = Some(err);
            } else if connected {
                st.last_error = None;
            }
            st.clone()
        };
        on_event(json!({
            "event": "remote_status",
            "status": snapshot,
            "timestamp": Utc::now(),
        }));
    }

    // MARK: - Vault Pairing & Device Management

    pub fn create_vault(
        &self,
        relay_url: &str,
        _host_name: Option<&str>,
    ) -> Result<(RemoteCredentials, PairingPayload, String), RemoteSyncError> {
        let normalized_url = RemoteSyncClient::normalize_base_url(relay_url)?;
        let vault_key = VaultKey::generate();
        let derived = vault_key.derive_keys();
        let signing_key = DeviceSigningKey::generate();
        let device_id = Uuid::new_v4().to_string();
        let config = self.watchdog.config_store.load_config();

        let created = self.client.create_vault(
            &normalized_url,
            &derived.vault_id,
            &device_id,
            &signing_key.verifying_key().to_base64url(),
            config.remote.always_on,
        )?;

        let creds = RemoteCredentials {
            vault_key_base64url: vault_key.to_base64url(),
            device_id: created.device_id,
            relay_token: created.relay_token.clone(),
            signing_key_base64url: signing_key.to_base64url(),
            relay_url: normalized_url.clone(),
            authorized_client_keys: HashMap::new(),
        };
        self.credential_store.save(&creds)?;

        let token_resp = self.client.create_join_token(
            &normalized_url,
            &derived.vault_id,
            &created.relay_token,
            600,
        )?;
        let pairing = PairingPayload::new(normalized_url, vault_key, token_resp.join_token)?;
        let uri = pairing.encode_uri();
        Ok((creds, pairing, uri))
    }

    pub fn mint_pairing_uri(&self) -> Result<(PairingPayload, String), RemoteSyncError> {
        let creds = self
            .credential_store
            .load()?
            .ok_or(RemoteSyncError::NotPaired)?;
        let vault_key = creds.vault_key()?;
        let derived = vault_key.derive_keys();
        let relay_url = RemoteSyncClient::normalize_base_url(&creds.relay_url)?;
        let token_resp = self.client.create_join_token(
            &relay_url,
            &derived.vault_id,
            &creds.relay_token,
            600,
        )?;
        let pairing = PairingPayload::new(relay_url, vault_key, token_resp.join_token)?;
        let uri = pairing.encode_uri();
        Ok((pairing, uri))
    }

    pub fn join_vault(
        &self,
        uri: &str,
        _host_name: Option<&str>,
    ) -> Result<RemoteCredentials, RemoteSyncError> {
        let pairing = PairingPayload::decode_uri(uri)?;
        let derived = pairing.vault_key.derive_keys();
        let signing_key = DeviceSigningKey::generate();
        let device_id = Uuid::new_v4().to_string();
        let config = self.watchdog.config_store.load_config();

        let registered = self.client.register_device(
            &pairing.relay_url,
            &derived.vault_id,
            &pairing.join_token,
            &device_id,
            &signing_key.verifying_key().to_base64url(),
            config.remote.always_on,
        )?;

        let mut authorized = HashMap::new();
        if let Ok(state) = self.client.fetch_vault_state(
            &pairing.relay_url,
            &derived.vault_id,
            &registered.relay_token,
        ) {
            for dev in state.devices {
                if dev.role == DeviceRole::Client {
                    authorized.insert(dev.device_id, dev.sign_pub);
                }
            }
        }

        let creds = RemoteCredentials {
            vault_key_base64url: pairing.vault_key.to_base64url(),
            device_id: registered.device_id,
            relay_token: registered.relay_token,
            signing_key_base64url: signing_key.to_base64url(),
            relay_url: pairing.relay_url,
            authorized_client_keys: authorized,
        };
        self.credential_store.save(&creds)?;
        Ok(creds)
    }

    pub fn list_devices(&self) -> Result<VaultStateResponse, RemoteSyncError> {
        let creds = self
            .credential_store
            .load()?
            .ok_or(RemoteSyncError::NotPaired)?;
        let derived = creds.derived_keys()?;
        Ok(self.client.fetch_vault_state(
            &creds.relay_url,
            &derived.vault_id,
            &creds.relay_token,
        )?)
    }

    pub fn revoke_device(&self, device_id: &str) -> Result<RevokeDeviceResponse, RemoteSyncError> {
        let mut creds = self
            .credential_store
            .load()?
            .ok_or(RemoteSyncError::NotPaired)?;
        let resp = self
            .client
            .revoke_device(&creds.relay_url, device_id, &creds.relay_token)?;
        if device_id == creds.device_id {
            self.credential_store.clear()?;
        } else if creds.authorized_client_keys.remove(device_id).is_some() {
            self.credential_store.save(&creds)?;
        }
        Ok(resp)
    }

    pub fn unpair(&self) -> Result<(), RemoteSyncError> {
        let mut cfg = self.watchdog.config_store.try_load_config()?;
        if let Some(creds) = self.credential_store.load()? {
            let _ =
                self.client
                    .revoke_device(&creds.relay_url, &creds.device_id, &creds.relay_token);
            self.credential_store.clear()?;
        }
        cfg.remote.enabled = false;
        self.watchdog.config_store.save_config(&cfg)?;
        Ok(())
    }

    pub fn refresh_authorized_clients(&self) -> Result<(), RemoteSyncError> {
        let mut creds = self
            .credential_store
            .load()?
            .ok_or(RemoteSyncError::NotPaired)?;
        let derived = creds.derived_keys()?;
        let state = self.client.fetch_vault_state(
            &creds.relay_url,
            &derived.vault_id,
            &creds.relay_token,
        )?;
        let mut updated = HashMap::new();
        for dev in state.devices {
            if dev.role == DeviceRole::Client {
                updated.insert(dev.device_id, dev.sign_pub);
            }
        }
        creds.authorized_client_keys = updated;
        self.credential_store.save(&creds)?;
        Ok(())
    }

    // MARK: - Telemetry & Events

    pub fn upload_heartbeat(
        &self,
        snapshot: &DiskSnapshot,
        level: DiskAlertLevel,
        deltas: &[DirectoryDelta],
        include_bundle: bool,
        force: bool,
    ) -> Result<bool, RemoteSyncError> {
        let config = self.watchdog.config_store.load_config();
        let Some(creds) = self.credential_store.load()? else {
            return Ok(false);
        };
        if !force && !config.remote.enabled {
            return Ok(false);
        }

        let now = snapshot.timestamp;
        {
            let timers = self.timers.lock().unwrap();
            if !force {
                if let Some(last) = timers.last_heartbeat_at {
                    if (now - last).num_seconds() < config.remote.heartbeat_seconds {
                        return Ok(false);
                    }
                }
            }
        }

        let keys = creds.derived_keys()?;
        let snap_payload = build_snapshot_payload(snapshot, level, &config, None);
        let snap_env = VaultCrypto::encrypt_json(
            &snap_payload,
            &keys,
            &creds.device_id,
            PayloadType::Snapshot,
        )?;
        let snapshot_blob = serde_json::to_string(&snap_env)?;

        let should_send_bundle = {
            let timers = self.timers.lock().unwrap();
            include_bundle
                || timers.last_bundle_at.is_none()
                || timers
                    .last_bundle_at
                    .is_some_and(|last| (now - last).num_seconds() >= config.remote.bundle_seconds)
        };

        let bundle_blob = if should_send_bundle {
            let recipes = self.watchdog.config_store.load_recipes();
            let bundle = build_detail_bundle(
                now,
                &self.watchdog.history_store,
                deltas,
                &config,
                &recipes,
                &HashMap::new(),
            )?;
            let bundle_env =
                VaultCrypto::encrypt_json(&bundle, &keys, &creds.device_id, PayloadType::Bundle)?;
            Some(serde_json::to_string(&bundle_env)?)
        } else {
            None
        };

        match self.client.upsert_telemetry(
            &creds.relay_url,
            &creds.device_id,
            &creds.relay_token,
            &snapshot_blob,
            bundle_blob.as_deref(),
            config.remote.always_on,
        ) {
            Ok(_) => {
                let mut timers = self.timers.lock().unwrap();
                timers.last_heartbeat_at = Some(now);
                if bundle_blob.is_some() {
                    timers.last_bundle_at = Some(now);
                }
                let mut st = self.status.lock().unwrap();
                st.last_sync_at = Some(Utc::now());
                st.last_error = None;
                st.vault_id = Some(keys.vault_id);
                st.device_id = Some(creds.device_id);
                Ok(true)
            }
            Err(err) => {
                let mut st = self.status.lock().unwrap();
                st.last_error = Some(err.to_string());
                Err(RemoteSyncError::Client(err))
            }
        }
    }

    pub fn publish_event(
        &self,
        event: &DiskhoundEvent,
        push_title: Option<&str>,
        push_body: Option<&str>,
        interruption_level: &str,
    ) -> Result<(), RemoteSyncError> {
        let config = self.watchdog.config_store.load_config();
        let Some(creds) = self.credential_store.load()? else {
            return Ok(());
        };
        if !config.remote.enabled {
            return Ok(());
        }

        let keys = creds.derived_keys()?;
        let event_id = format!("evt-{}", Uuid::new_v4());
        let event_payload = EventPayload {
            id: event_id.clone(),
            timestamp: event.timestamp,
            event_type: event.event_type.as_str().to_string(),
            severity: AlertSeverityLevel::from(event.severity),
            title: event.title.clone(),
            summary: event.summary.clone(),
            attribution_summary: (event.event_type == EventType::Spike)
                .then(|| event.summary.clone()),
        };
        let event_env =
            VaultCrypto::encrypt_json(&event_payload, &keys, &creds.device_id, PayloadType::Event)?;
        let event_blob = serde_json::to_string(&event_env)?;

        let recipes = self.watchdog.config_store.load_recipes();
        let quick_actions = build_push_quick_actions(&recipes);
        let push_payload = PushAlertPayload {
            device_id: creds.device_id.clone(),
            host_name: default_host_name(),
            title: push_title.unwrap_or(&event.title).to_string(),
            body: push_body.unwrap_or(&event.summary).to_string(),
            level: AlertSeverityLevel::from(event.severity),
            event_type: event.event_type.as_str().to_string(),
            timestamp: event.timestamp,
            quick_actions,
        };
        let push_env =
            VaultCrypto::encrypt_json(&push_payload, &keys, &creds.device_id, PayloadType::Push)?;
        let push_body_dto = RelayPushNotificationBody {
            interruption_level: interruption_level.to_string(),
            collapse_id: Some(format!("{}-{}", creds.device_id, event.event_type.as_str())),
            envelope: RelayPushEnvelopeBody::from(&push_env),
        };

        self.client.post_event(
            &creds.relay_url,
            &creds.device_id,
            &creds.relay_token,
            &event_id,
            &event_blob,
            &event
                .timestamp
                .to_rfc3339_opts(chrono::SecondsFormat::Millis, true),
            Some(&push_body_dto),
        )?;
        Ok(())
    }

    pub fn push_tick(&self, tick: &WatchdogTickResult, include_bundle: bool, force: bool) {
        let _ = self.upload_heartbeat(
            &tick.snapshot,
            tick.level,
            &tick.directory_deltas,
            include_bundle,
            force,
        );
        if tick.alert_decision.should_fire {
            let sev = match tick.alert_decision.level {
                DiskAlertLevel::Critical => EventSeverity::Critical,
                DiskAlertLevel::Warning => EventSeverity::Warning,
                DiskAlertLevel::Ok => EventSeverity::Info,
            };
            let interruption = if tick.alert_decision.level == DiskAlertLevel::Critical
                && !tick.alert_decision.is_recovery
            {
                "time-sensitive"
            } else {
                "active"
            };
            let title = if tick.alert_decision.is_recovery {
                "Disk headroom recovered".to_string()
            } else {
                format!("Disk headroom {}", tick.alert_decision.level.as_str())
            };
            let body = format!(
                "{} hard-available on {}",
                format::human(tick.snapshot.hard_available_bytes),
                tick.snapshot.volume_path
            );
            let event = DiskhoundEvent {
                id: 0,
                timestamp: tick.snapshot.timestamp,
                event_type: EventType::Alert,
                severity: sev,
                title: title.clone(),
                summary: body.clone(),
                payload_json: "{}".to_string(),
            };
            let _ = self.publish_event(&event, Some(&title), Some(&body), interruption);
        }
        if let Some(spike) = &tick.spike_event {
            let _ = self.publish_event(spike, Some(&spike.title), Some(&spike.summary), "active");
        }
    }
}
