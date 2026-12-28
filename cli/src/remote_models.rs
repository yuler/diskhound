use std::collections::BTreeMap;

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

use crate::alerts::DiskAlertLevel;
use crate::config::CleanupRisk;
use crate::history::EventSeverity;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum DeviceRole {
    Host,
    Client,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum AlertSeverityLevel {
    Ok,
    Warning,
    Critical,
}

impl From<DiskAlertLevel> for AlertSeverityLevel {
    fn from(level: DiskAlertLevel) -> Self {
        match level {
            DiskAlertLevel::Ok => Self::Ok,
            DiskAlertLevel::Warning => Self::Warning,
            DiskAlertLevel::Critical => Self::Critical,
        }
    }
}

impl From<EventSeverity> for AlertSeverityLevel {
    fn from(sev: EventSeverity) -> Self {
        match sev {
            EventSeverity::Info => Self::Ok,
            EventSeverity::Warning => Self::Warning,
            EventSeverity::Critical => Self::Critical,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum RemoteCleanupRisk {
    Safe,
    Moderate,
    Caution,
}

impl From<CleanupRisk> for RemoteCleanupRisk {
    fn from(risk: CleanupRisk) -> Self {
        match risk {
            CleanupRisk::Safe => Self::Safe,
            CleanupRisk::Moderate => Self::Moderate,
            CleanupRisk::Caution => Self::Caution,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum PayloadType {
    #[serde(rename = "snapshot")]
    Snapshot,
    #[serde(rename = "bundle")]
    Bundle,
    #[serde(rename = "event")]
    Event,
    #[serde(rename = "command")]
    Command,
    #[serde(rename = "command_result")]
    CommandResult,
    #[serde(rename = "push")]
    Push,
}

impl PayloadType {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Snapshot => "snapshot",
            Self::Bundle => "bundle",
            Self::Event => "event",
            Self::Command => "command",
            Self::CommandResult => "command_result",
            Self::Push => "push",
        }
    }
}

// MARK: - Telemetry & Detail DTOs

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SnapshotPayload {
    pub timestamp: DateTime<Utc>,
    pub host_name: String,
    pub os_name: String,
    pub volume_path: String,
    pub total_bytes: u64,
    pub hard_available_bytes: u64,
    pub purgeable_bytes: u64,
    pub vm_swap_used_bytes: u64,
    pub vm_swap_total_bytes: u64,
    pub apfs_snapshot_count: i64,
    pub alert_level: AlertSeverityLevel,
    pub remote_control_enabled: bool,
    pub always_on: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HistoryPoint {
    pub timestamp: DateTime<Utc>,
    pub hard_available_bytes: u64,
    pub purgeable_bytes: u64,
    pub vm_swap_used_bytes: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WatchedDirectorySummary {
    pub label: String,
    pub path: String,
    pub current_bytes: u64,
    pub delta24h_bytes: i64,
    pub kind: String,
}

/// Safe wire metadata for cleanup recipes. Deliberately excludes shell commands.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RemoteCleanupMetadata {
    pub id: String,
    pub name: String,
    pub description: String,
    pub risk: RemoteCleanupRisk,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub estimated_reclaimable_bytes: Option<u64>,
    pub allow_remote: bool,
    pub is_custom: bool,
    pub pinned_quick_action: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DetailBundle {
    pub generated_at: DateTime<Utc>,
    pub history24h: Vec<HistoryPoint>,
    pub history7d: Vec<HistoryPoint>,
    pub watched_directories: Vec<WatchedDirectorySummary>,
    pub cleanups: Vec<RemoteCleanupMetadata>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EventPayload {
    pub id: String,
    pub timestamp: DateTime<Utc>,
    #[serde(rename = "type")]
    pub event_type: String,
    pub severity: AlertSeverityLevel,
    pub title: String,
    pub summary: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub attribution_summary: Option<String>,
}

// MARK: - Command & Result DTOs

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum CommandAction {
    #[serde(rename = "refresh")]
    Refresh,
    #[serde(rename = "cleanup.run")]
    CleanupRun,
    #[serde(rename = "cleanup.cancel")]
    CleanupCancel,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandPayload {
    pub command_id: String,
    pub target_device_id: String,
    pub action: CommandAction,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub recipe_id: Option<String>,
    pub issued_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum CommandRunState {
    Running,
    Succeeded,
    Failed,
    Canceled,
}

impl CommandRunState {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Running => "running",
            Self::Succeeded => "succeeded",
            Self::Failed => "failed",
            Self::Canceled => "canceled",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandResult {
    pub command_id: String,
    pub state: CommandRunState,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub exit_code: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reclaimed_bytes: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub duration_seconds: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
    pub updated_at: DateTime<Utc>,
}

// MARK: - Push Alert DTOs

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PushQuickActionHint {
    pub recipe_id: String,
    pub name: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PushAlertPayload {
    pub device_id: String,
    pub host_name: String,
    pub title: String,
    pub body: String,
    pub level: AlertSeverityLevel,
    pub event_type: String,
    pub timestamp: DateTime<Utc>,
    pub quick_actions: Vec<PushQuickActionHint>,
}

// MARK: - E2EE Envelope & Realtime WebSocket Frames

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct EncryptedEnvelope {
    pub v: u32,
    pub nonce: String,
    pub ciphertext: String,
    pub tag: String,
    pub aad: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SignedCommandEnvelope {
    pub payload: String,
    pub signer_device_id: String,
    pub signature: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type")]
pub enum RelayWSFrame {
    #[serde(rename = "command.dispatch", rename_all = "camelCase")]
    CommandDispatch {
        command_id: String,
        target_device_id: String,
        envelope: EncryptedEnvelope,
    },
    #[serde(rename = "command.cancel", rename_all = "camelCase")]
    CommandCancel {
        command_id: String,
        target_device_id: String,
    },
    #[serde(rename = "command.ack", rename_all = "camelCase")]
    CommandAck {
        command_id: String,
        device_id: String,
        timestamp: DateTime<Utc>,
    },
    #[serde(rename = "command.progress", rename_all = "camelCase")]
    CommandProgress {
        command_id: String,
        device_id: String,
        envelope: EncryptedEnvelope,
    },
    #[serde(rename = "command.result", rename_all = "camelCase")]
    CommandResult {
        command_id: String,
        device_id: String,
        status: CommandRunState,
        envelope: EncryptedEnvelope,
    },
    #[serde(rename = "presence.changed", rename_all = "camelCase")]
    PresenceChanged {
        device_id: String,
        online: bool,
        last_seen: DateTime<Utc>,
    },
    #[serde(rename = "telemetry.updated", rename_all = "camelCase")]
    TelemetryUpdated {
        device_id: String,
        updated_at: DateTime<Utc>,
    },
    #[serde(rename = "ping", rename_all = "camelCase")]
    Ping { timestamp: DateTime<Utc> },
    #[serde(rename = "pong", rename_all = "camelCase")]
    Pong { timestamp: DateTime<Utc> },
}

// MARK: - Relay HTTP Wire DTOs

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CreateVaultResponse {
    pub vault_id: String,
    pub device_id: String,
    pub role: DeviceRole,
    pub relay_token: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CreateJoinTokenResponse {
    pub join_token: String,
    pub expires_at: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RevokeDeviceResponse {
    pub revoked: bool,
    pub device_id: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RelayDeviceView {
    pub device_id: String,
    pub role: DeviceRole,
    pub sign_pub: String,
    pub always_on: bool,
    pub online: bool,
    pub last_seen: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VaultStateResponse {
    pub vault_id: String,
    pub server_time: String,
    pub devices: Vec<RelayDeviceView>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RelayPushEnvelopeBody {
    pub ciphertext: String,
    pub nonce: String,
    pub tag: String,
    pub aad: String,
}

impl From<&EncryptedEnvelope> for RelayPushEnvelopeBody {
    fn from(env: &EncryptedEnvelope) -> Self {
        Self {
            ciphertext: env.ciphertext.clone(),
            nonce: env.nonce.clone(),
            tag: env.tag.clone(),
            aad: env.aad.clone(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RelayPushNotificationBody {
    pub interruption_level: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub collapse_id: Option<String>,
    pub envelope: RelayPushEnvelopeBody,
}

/// Canonical JSON serialization with sorted object keys, matching `DiskhoundJSON.makeEncoder()`.
pub fn to_canonical_json_bytes<T: Serialize>(value: &T) -> Result<Vec<u8>, serde_json::Error> {
    let val = serde_json::to_value(value)?;
    let sorted = sort_json_value(val);
    serde_json::to_vec(&sorted)
}

fn sort_json_value(value: serde_json::Value) -> serde_json::Value {
    match value {
        serde_json::Value::Object(map) => {
            let btree: BTreeMap<String, serde_json::Value> = map
                .into_iter()
                .map(|(k, v)| (k, sort_json_value(v)))
                .collect();
            let mut out = serde_json::Map::new();
            for (k, v) in btree {
                out.insert(k, v);
            }
            serde_json::Value::Object(out)
        }
        serde_json::Value::Array(items) => {
            serde_json::Value::Array(items.into_iter().map(sort_json_value).collect())
        }
        other => other,
    }
}
