// ConfigStore TOML load/save and watch management live in `cli/src/config_store.rs`.
use std::io;

use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::presets::{default_cleanup_recipes, default_watched_directories};

pub use crate::config_store::ConfigStore;

#[derive(Debug, Error)]
pub enum ConfigError {
    #[error("I/O error: {0}")]
    Io(#[from] io::Error),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum WatchKind {
    Folder,
    Log,
}

impl WatchKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Folder => "folder",
            Self::Log => "log",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw {
            "folder" => Some(Self::Folder),
            "log" => Some(Self::Log),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WatchedDirectory {
    pub label: String,
    pub path: String,
    pub kind: WatchKind,
    #[serde(rename = "warnMB", skip_serializing_if = "Option::is_none")]
    pub warn_mb: Option<i64>,
}

impl WatchedDirectory {
    pub fn folder(label: impl Into<String>, path: impl Into<String>) -> Self {
        Self {
            label: label.into(),
            path: path.into(),
            kind: WatchKind::Folder,
            warn_mb: None,
        }
    }

    pub fn id(&self) -> String {
        format!("{}::{}", self.label, self.path)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RemoteConfig {
    pub enabled: bool,
    pub remote_control: bool,
    #[serde(rename = "relayURL")]
    pub relay_url: String,
    pub always_on: bool,
    pub heartbeat_seconds: i64,
    pub bundle_seconds: i64,
}

impl Default for RemoteConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            remote_control: false,
            relay_url: "https://relay.diskhound.yuler.dev".to_string(),
            always_on: false,
            heartbeat_seconds: 180,
            bundle_seconds: 600,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiskhoundConfig {
    pub volume_path: String,
    #[serde(rename = "warningGB")]
    pub warning_gb: f64,
    #[serde(rename = "criticalGB")]
    pub critical_gb: f64,
    pub sample_interval_seconds: i64,
    pub directory_scan_interval_seconds: i64,
    pub cooldown_minutes: i64,
    pub retention_days: i64,
    pub local_notifications_enabled: bool,
    pub alert_command: String,
    #[serde(rename = "alertWebhookURL")]
    pub alert_webhook_url: String,
    pub watched_directories: Vec<WatchedDirectory>,
    #[serde(rename = "spikeDropGB")]
    pub spike_drop_gb: f64,
    pub spike_window_minutes: i64,
    pub spike_cooldown_minutes: i64,
    pub remote: RemoteConfig,
}

impl Default for DiskhoundConfig {
    fn default() -> Self {
        Self {
            volume_path: "/".to_string(),
            warning_gb: 10.0,
            critical_gb: 5.0,
            sample_interval_seconds: 60,
            directory_scan_interval_seconds: 600,
            cooldown_minutes: 30,
            retention_days: 90,
            local_notifications_enabled: true,
            alert_command: String::new(),
            alert_webhook_url: String::new(),
            watched_directories: default_watched_directories(),
            spike_drop_gb: 1.0,
            spike_window_minutes: 10,
            spike_cooldown_minutes: 30,
            remote: RemoteConfig::default(),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum CleanupRisk {
    Safe,
    Moderate,
    Caution,
}

impl CleanupRisk {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Safe => "safe",
            Self::Moderate => "moderate",
            Self::Caution => "caution",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw {
            "safe" => Some(Self::Safe),
            "moderate" => Some(Self::Moderate),
            "caution" => Some(Self::Caution),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CleanupRecipe {
    pub id: String,
    pub name: String,
    pub description: String,
    pub command: String,
    pub target_paths: Vec<String>,
    pub risk: CleanupRisk,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub allow_remote: Option<bool>,
    pub pinned_quick_action: bool,
}

impl CleanupRecipe {
    pub fn new(
        id: impl Into<String>,
        name: impl Into<String>,
        description: impl Into<String>,
        command: impl Into<String>,
        target_paths: Vec<&str>,
        risk: CleanupRisk,
    ) -> Self {
        Self {
            id: id.into(),
            name: name.into(),
            description: description.into(),
            command: command.into(),
            target_paths: target_paths.into_iter().map(String::from).collect(),
            risk,
            allow_remote: None,
            pinned_quick_action: false,
        }
    }

    pub fn is_built_in_default(&self) -> bool {
        default_cleanup_recipes().iter().any(|b| {
            b.id == self.id
                && b.name == self.name
                && b.description == self.description
                && b.command == self.command
                && b.target_paths == self.target_paths
                && b.risk == self.risk
        })
    }

    pub fn effective_allow_remote(&self, is_custom: bool) -> bool {
        if let Some(allow) = self.allow_remote {
            return allow;
        }
        !is_custom && self.risk == CleanupRisk::Safe
    }

    pub fn can_pin_quick_action(&self, is_custom: bool) -> bool {
        !is_custom && self.risk == CleanupRisk::Safe
    }
}
