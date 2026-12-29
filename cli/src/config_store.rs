use std::collections::HashSet;
use std::fs;
use std::io;
use std::path::Path;

use uuid::Uuid;

use crate::config::{
    CleanupRecipe, CleanupRisk, ConfigError, DirectoryAccessPolicy, DiskhoundConfig, WatchKind,
    WatchedDirectory,
};
use crate::paths::{expand_tilde, normalize_path, DiskhoundPaths};
use crate::presets::{
    default_cleanup_recipes, default_watched_directories, legacy_macos_directories, WatchPreset,
};

#[derive(Debug, Clone)]
pub struct ConfigStore {
    pub paths: DiskhoundPaths,
}

impl ConfigStore {
    pub fn new(paths: DiskhoundPaths) -> Self {
        Self { paths }
    }

    pub fn ensure_defaults_exist(&self) -> Result<(), ConfigError> {
        self.paths.ensure_directories_exist()?;
        if !self.paths.config_file().exists() {
            self.save_config(&DiskhoundConfig::default())?;
        }
        self.migrate_legacy_recipes_if_needed()?;
        if !self.paths.cleanup_file().exists() {
            self.save_recipes(&default_cleanup_recipes())?;
        }
        Ok(())
    }

    pub fn load_config(&self) -> DiskhoundConfig {
        self.try_load_config().unwrap_or_default()
    }

    pub fn try_load_config(&self) -> Result<DiskhoundConfig, ConfigError> {
        let path = self.paths.config_file();
        if !path.exists() {
            return Ok(DiskhoundConfig::default());
        }
        let text = fs::read_to_string(&path)?;
        let doc = text
            .parse::<toml::Table>()
            .map_err(|e| ConfigError::Parse {
                path: path.to_string_lossy().into_owned(),
                message: e.to_string(),
            })?;
        let mut cfg = DiskhoundConfig::default();

        if let Some(general) = doc.get("general").and_then(|v| v.as_table()) {
            if let Some(v) = general.get("volume_path").and_then(|v| v.as_str()) {
                cfg.volume_path = v.to_string();
            }
            if let Some(v) = general.get("retention_days").and_then(|v| v.as_integer()) {
                cfg.retention_days = v.max(1);
            }
        }
        if let Some(thresholds) = doc.get("thresholds").and_then(|v| v.as_table()) {
            if let Some(v) = as_f64(thresholds.get("warning_gb")) {
                cfg.warning_gb = v;
            }
            if let Some(v) = as_f64(thresholds.get("critical_gb")) {
                cfg.critical_gb = v;
            }
        }
        if let Some(sampling) = doc.get("sampling").and_then(|v| v.as_table()) {
            if let Some(v) = sampling
                .get("interval_seconds")
                .and_then(|v| v.as_integer())
            {
                cfg.sample_interval_seconds = v.max(10);
            }
            if let Some(v) = sampling
                .get("directory_interval_seconds")
                .and_then(|v| v.as_integer())
            {
                cfg.directory_scan_interval_seconds = v.max(60);
            }
        }
        if let Some(alerts) = doc.get("alerts").and_then(|v| v.as_table()) {
            if let Some(v) = alerts.get("cooldown_minutes").and_then(|v| v.as_integer()) {
                cfg.cooldown_minutes = v.max(1);
            }
            if let Some(v) = alerts.get("local_notifications").and_then(|v| v.as_bool()) {
                cfg.local_notifications_enabled = v;
            }
            if let Some(v) = alerts.get("command").and_then(|v| v.as_str()) {
                cfg.alert_command = v.to_string();
            }
            if let Some(v) = alerts.get("webhook_url").and_then(|v| v.as_str()) {
                cfg.alert_webhook_url = v.to_string();
            }
        }
        if let Some(attr) = doc.get("attribution").and_then(|v| v.as_table()) {
            if let Some(v) = as_f64(attr.get("spike_drop_gb")) {
                cfg.spike_drop_gb = v.max(0.1);
            }
            if let Some(v) = attr
                .get("spike_window_minutes")
                .and_then(|v| v.as_integer())
            {
                cfg.spike_window_minutes = v.max(1);
            }
            if let Some(v) = attr
                .get("spike_cooldown_minutes")
                .and_then(|v| v.as_integer())
            {
                cfg.spike_cooldown_minutes = v.max(1);
            }
        }
        if let Some(remote) = doc.get("remote").and_then(|v| v.as_table()) {
            if let Some(v) = remote.get("enabled").and_then(|v| v.as_bool()) {
                cfg.remote.enabled = v;
            }
            if let Some(v) = remote.get("remote_control").and_then(|v| v.as_bool()) {
                cfg.remote.remote_control = v;
            }
            if let Some(v) = remote.get("relay_url").and_then(|v| v.as_str()) {
                if !v.is_empty() {
                    cfg.remote.relay_url = v.to_string();
                }
            }
            if let Some(v) = remote.get("always_on").and_then(|v| v.as_bool()) {
                cfg.remote.always_on = v;
            }
            if let Some(v) = remote.get("heartbeat_seconds").and_then(|v| v.as_integer()) {
                cfg.remote.heartbeat_seconds = v.max(30);
            }
            if let Some(v) = remote.get("bundle_seconds").and_then(|v| v.as_integer()) {
                cfg.remote.bundle_seconds = v.max(60);
            }
        }

        let has_watched_key = doc.get("watched_directories").is_some();
        if let Some(dirs) = doc.get("watched_directories").and_then(|v| v.as_array()) {
            cfg.watched_directories = dirs
                .iter()
                .filter_map(|item| {
                    let t = item.as_table()?;
                    let label = t.get("label")?.as_str()?.to_string();
                    let path = t.get("path")?.as_str()?.to_string();
                    let kind = t
                        .get("kind")
                        .and_then(|v| v.as_str())
                        .and_then(WatchKind::parse)
                        .unwrap_or(WatchKind::Folder);
                    let warn_mb = t.get("warn_mb").and_then(|v| v.as_integer());
                    Some(WatchedDirectory {
                        label,
                        path,
                        kind,
                        warn_mb,
                    })
                })
                .collect();
        }

        let version = doc
            .get("general")
            .and_then(|v| v.as_table())
            .and_then(|t| t.get("watched_defaults_version"))
            .and_then(|v| v.as_integer());
        let legacy = legacy_macos_directories();
        if matches!(version, Some(2) | Some(3)) && !has_watched_key {
            cfg.watched_directories = Vec::new();
        } else if (matches!(version, None | Some(2)) && cfg.watched_directories == legacy)
            || (version.is_none()
                && cfg.watched_directories.len() + 1 == legacy.len()
                && cfg.watched_directories[..] == legacy[..legacy.len() - 1])
        {
            cfg.watched_directories = default_watched_directories();
        }

        Ok(cfg)
    }

    pub fn load_directory_access(&self) -> DirectoryAccessPolicy {
        let path = self.paths.directory_access_file();
        let Ok(text) = fs::read_to_string(&path) else {
            return DirectoryAccessPolicy::default();
        };
        serde_json::from_str(&text).unwrap_or_default()
    }

    pub fn save_directory_access(&self, policy: &DirectoryAccessPolicy) -> Result<(), ConfigError> {
        self.paths.ensure_directories_exist()?;
        let text = serde_json::to_string_pretty(policy)
            .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))?;
        atomic_write(&self.paths.directory_access_file(), &text)?;
        Ok(())
    }

    pub fn save_config(&self, cfg: &DiskhoundConfig) -> Result<(), ConfigError> {
        // Never replace a file the user may still want to repair.
        self.try_load_config()?;
        self.paths.ensure_directories_exist()?;
        let mut lines = vec![
            "# diskhound configuration".to_string(),
            "# Editable by hand or via Diskhound clients (changes stay in sync).".to_string(),
            String::new(),
            "[general]".to_string(),
            "watched_defaults_version = 3".to_string(),
            format!("volume_path = {}", toml_quote(&cfg.volume_path)),
            format!("retention_days = {}", cfg.retention_days),
            String::new(),
            "[thresholds]".to_string(),
            format!("warning_gb = {}", format_f64(cfg.warning_gb)),
            format!("critical_gb = {}", format_f64(cfg.critical_gb)),
            String::new(),
            "[sampling]".to_string(),
            format!("interval_seconds = {}", cfg.sample_interval_seconds),
            format!(
                "directory_interval_seconds = {}",
                cfg.directory_scan_interval_seconds
            ),
            String::new(),
            "[alerts]".to_string(),
            format!("cooldown_minutes = {}", cfg.cooldown_minutes),
            format!(
                "local_notifications = {}",
                if cfg.local_notifications_enabled {
                    "true"
                } else {
                    "false"
                }
            ),
            "# Command Hook: receives DISKHOUND_* env vars + JSON payload on stdin.".to_string(),
            "command = ".to_string() + &toml_quote(&cfg.alert_command),
            "# Optional HTTP POST JSON webhook URL.".to_string(),
            "webhook_url = ".to_string() + &toml_quote(&cfg.alert_webhook_url),
            String::new(),
            "[attribution]".to_string(),
            format!("spike_drop_gb = {}", format_f64(cfg.spike_drop_gb)),
            format!("spike_window_minutes = {}", cfg.spike_window_minutes),
            format!("spike_cooldown_minutes = {}", cfg.spike_cooldown_minutes),
            String::new(),
            "[remote]".to_string(),
            format!(
                "enabled = {}",
                if cfg.remote.enabled { "true" } else { "false" }
            ),
            format!(
                "remote_control = {}",
                if cfg.remote.remote_control {
                    "true"
                } else {
                    "false"
                }
            ),
            format!("relay_url = {}", toml_quote(&cfg.remote.relay_url)),
            format!(
                "always_on = {}",
                if cfg.remote.always_on {
                    "true"
                } else {
                    "false"
                }
            ),
            format!("heartbeat_seconds = {}", cfg.remote.heartbeat_seconds),
            format!("bundle_seconds = {}", cfg.remote.bundle_seconds),
            String::new(),
        ];

        for dir in &cfg.watched_directories {
            lines.push("[[watched_directories]]".to_string());
            lines.push(format!("label = {}", toml_quote(&dir.label)));
            lines.push(format!("path = {}", toml_quote(&dir.path)));
            if dir.kind != WatchKind::Folder {
                lines.push(format!("kind = {}", toml_quote(dir.kind.as_str())));
            }
            if let Some(warn_mb) = dir.warn_mb.filter(|&w| w > 0) {
                lines.push(format!("warn_mb = {warn_mb}"));
            }
            lines.push(String::new());
        }

        atomic_write(&self.paths.config_file(), &lines.join("\n"))?;
        Ok(())
    }

    pub fn migrate_legacy_recipes_if_needed(&self) -> Result<(), ConfigError> {
        let cleanup_file = self.paths.cleanup_file();
        let legacy_file = self.paths.legacy_recipes_file();
        if cleanup_file.exists() || !legacy_file.exists() {
            return Ok(());
        }
        self.paths.ensure_directories_exist()?;
        let text = fs::read_to_string(&legacy_file)?;
        let parsed = parse_recipes(&text, &legacy_file)?;
        self.save_recipes(&parsed)?;
        let backup = self.paths.config_dir.join("recipes.toml.bak");
        let _ = fs::remove_file(&backup);
        fs::rename(&legacy_file, &backup)?;
        Ok(())
    }

    pub fn load_recipes(&self) -> Vec<CleanupRecipe> {
        self.try_load_recipes().unwrap_or_default()
    }

    pub fn try_load_recipes(&self) -> Result<Vec<CleanupRecipe>, ConfigError> {
        let _ = self.migrate_legacy_recipes_if_needed();
        let path = self.paths.cleanup_file();
        if !path.exists() {
            return Ok(default_cleanup_recipes());
        }
        let text = fs::read_to_string(&path)?;
        parse_recipes(&text, &path)
    }

    pub fn save_recipes(&self, recipes: &[CleanupRecipe]) -> Result<(), ConfigError> {
        let path = self.paths.cleanup_file();
        if path.exists() {
            parse_recipes(&fs::read_to_string(&path)?, &path)?;
        }
        self.paths.ensure_directories_exist()?;
        let mut lines = vec![
            "# diskhound cleanup configuration".to_string(),
            "# Editable by hand or via Diskhound clients (changes stay in sync).".to_string(),
            "# Run explicitly via `diskhound clean --run <id>`.".to_string(),
            String::new(),
        ];

        for r in recipes {
            lines.push("[[cleanups]]".to_string());
            lines.push(format!("id = {}", toml_quote(&r.id)));
            lines.push(format!("name = {}", toml_quote(&r.name)));
            lines.push(format!("description = {}", toml_quote(&r.description)));
            lines.push(format!("command = {}", toml_quote(&r.command)));
            let targets = r
                .target_paths
                .iter()
                .map(|s| toml_quote(s))
                .collect::<Vec<_>>()
                .join(", ");
            lines.push(format!("target_paths = [{targets}]"));
            lines.push(format!("risk = {}", toml_quote(r.risk.as_str())));
            if let Some(allow_remote) = r.allow_remote {
                lines.push(format!(
                    "allow_remote = {}",
                    if allow_remote { "true" } else { "false" }
                ));
            }
            if r.pinned_quick_action {
                lines.push("pinned_quick_action = true".to_string());
            }
            lines.push(String::new());
        }

        atomic_write(&self.paths.cleanup_file(), &lines.join("\n"))?;
        Ok(())
    }

    pub fn canonical_watch_path(path: &str) -> String {
        normalize_path(Path::new(&expand_tilde(path)))
            .to_string_lossy()
            .into_owned()
    }

    pub fn add_watched_directory(
        &self,
        entry: WatchedDirectory,
    ) -> Result<(DiskhoundConfig, bool), ConfigError> {
        let mut cfg = self.try_load_config()?;
        let target = Self::canonical_watch_path(&entry.path);
        if let Some(existing) = cfg
            .watched_directories
            .iter_mut()
            .find(|d| Self::canonical_watch_path(&d.path) == target)
        {
            *existing = entry;
            self.save_config(&cfg)?;
            return Ok((cfg, false));
        }
        cfg.watched_directories.push(entry);
        self.save_config(&cfg)?;
        Ok((cfg, true))
    }

    pub fn remove_watched_directory(
        &self,
        query: &str,
    ) -> Result<(DiskhoundConfig, Vec<WatchedDirectory>), ConfigError> {
        let mut cfg = self.try_load_config()?;
        let target_path = Self::canonical_watch_path(query);
        let lowered = query.to_lowercase();
        let mut removed = Vec::new();
        cfg.watched_directories.retain(|item| {
            let matches = Self::canonical_watch_path(&item.path) == target_path
                || item.path == query
                || item.label.to_lowercase() == lowered;
            if matches {
                removed.push(item.clone());
                false
            } else {
                true
            }
        });
        if !removed.is_empty() {
            self.save_config(&cfg)?;
        }
        Ok((cfg, removed))
    }

    pub fn apply_watch_preset(
        &self,
        id: &str,
    ) -> Result<Option<(DiskhoundConfig, Vec<WatchedDirectory>)>, ConfigError> {
        let Some(preset) = WatchPreset::find(id) else {
            return Ok(None);
        };
        let mut cfg = self.try_load_config()?;
        let mut existing: HashSet<String> = cfg
            .watched_directories
            .iter()
            .map(|d| Self::canonical_watch_path(&d.path))
            .collect();
        let mut added = Vec::new();
        for entry in preset.entries {
            let canon = Self::canonical_watch_path(&entry.path);
            if existing.insert(canon) {
                cfg.watched_directories.push(entry.clone());
                added.push(entry);
            }
        }
        if !added.is_empty() {
            self.save_config(&cfg)?;
        }
        Ok(Some((cfg, added)))
    }
}

fn parse_recipes(text: &str, path: &Path) -> Result<Vec<CleanupRecipe>, ConfigError> {
    let doc = text
        .parse::<toml::Table>()
        .map_err(|e| ConfigError::Parse {
            path: path.to_string_lossy().into_owned(),
            message: e.to_string(),
        })?;
    let Some(list) = doc
        .get("cleanups")
        .or_else(|| doc.get("recipes"))
        .and_then(|v| v.as_array())
    else {
        return Ok(Vec::new());
    };
    Ok(list
        .iter()
        .filter_map(|item| {
            let t = item.as_table()?;
            let id = t.get("id")?.as_str()?.to_string();
            let name = t.get("name")?.as_str()?.to_string();
            let command = t.get("command")?.as_str()?.to_string();
            let description = t
                .get("description")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let target_paths = t
                .get("target_paths")
                .and_then(|v| v.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|s| s.as_str().map(String::from))
                        .collect()
                })
                .unwrap_or_default();
            let risk = t
                .get("risk")
                .and_then(|v| v.as_str())
                .and_then(CleanupRisk::parse)
                .unwrap_or(CleanupRisk::Safe);
            let allow_remote = t.get("allow_remote").and_then(|v| v.as_bool());
            let pinned_quick_action = t
                .get("pinned_quick_action")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            Some(CleanupRecipe {
                id,
                name,
                description,
                command,
                target_paths,
                risk,
                allow_remote,
                pinned_quick_action,
            })
        })
        .collect())
}

fn as_f64(val: Option<&toml::Value>) -> Option<f64> {
    val.and_then(|v| v.as_float().or_else(|| v.as_integer().map(|i| i as f64)))
}

fn format_f64(v: f64) -> String {
    if (v % 1.0).abs() < f64::EPSILON {
        format!("{v:.1}")
    } else {
        format!("{v}")
    }
}

fn toml_quote(s: &str) -> String {
    toml::Value::String(s.to_string()).to_string()
}

fn atomic_write(path: &Path, content: &str) -> io::Result<()> {
    let file_name = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("config");
    let tmp = path.with_file_name(format!(
        ".{file_name}.{}.{}.tmp",
        std::process::id(),
        Uuid::new_v4().simple()
    ));
    if let Err(err) = fs::write(&tmp, content) {
        let _ = fs::remove_file(&tmp);
        return Err(err);
    }
    if let Err(err) = fs::rename(&tmp, path) {
        let _ = fs::remove_file(&tmp);
        return Err(err);
    }
    Ok(())
}
// Integration tests live in `cli/tests/config_store.rs`.
