use std::collections::HashSet;
use std::sync::Mutex;

use chrono::{DateTime, Duration, Utc};
use thiserror::Error;

use crate::alerts::{
    AlertDecision, AlertDispatcher, AlertEvaluator, AlertPayload, DiskAlertLevel, DispatchOutcome,
};
use crate::attribution::{AttributionScanner, AttributionScope};
use crate::cleanup::CleanupRunResult;
use crate::config::{CleanupRecipe, ConfigError, ConfigStore, DiskhoundConfig, WatchedDirectory};
use crate::format;
use crate::history::{DiskhoundEvent, EventSeverity, EventType, HistoryError, HistoryStore};
use crate::metrics::{DiskMetrics, DiskMetricsError, DiskSnapshot};
use crate::paths::DiskhoundPaths;
use crate::scanner::{DirectoryDelta, DirectoryScanner};

#[derive(Debug, Error)]
pub enum WatchdogError {
    #[error("config error: {0}")]
    Config(#[from] ConfigError),
    #[error("history error: {0}")]
    History(#[from] HistoryError),
    #[error("metrics error: {0}")]
    Metrics(#[from] DiskMetricsError),
}

#[derive(Debug, Clone)]
pub struct WatchdogTickResult {
    pub snapshot: DiskSnapshot,
    pub level: DiskAlertLevel,
    pub did_scan_directories: bool,
    pub directory_deltas: Vec<DirectoryDelta>,
    pub alert_decision: AlertDecision,
    pub alert_outcome: Option<DispatchOutcome>,
    pub alert_payload: Option<AlertPayload>,
    pub spike_event: Option<DiskhoundEvent>,
}

struct WatchdogTimers {
    last_dir_scan: Option<DateTime<Utc>>,
    last_prune: Option<DateTime<Utc>>,
    last_spike_attribution: Option<DateTime<Utc>>,
}

pub struct WatchdogService {
    pub config_store: ConfigStore,
    pub history_store: HistoryStore,
    pub evaluator: AlertEvaluator,
    timers: Mutex<WatchdogTimers>,
}

impl WatchdogService {
    pub fn open(paths: DiskhoundPaths) -> Result<Self, WatchdogError> {
        let config_store = ConfigStore::new(paths.clone());
        config_store.ensure_defaults_exist()?;
        let history_store = HistoryStore::open(&paths.history_db())?;
        Ok(Self {
            config_store,
            history_store,
            evaluator: AlertEvaluator::new(DiskAlertLevel::Ok),
            timers: Mutex::new(WatchdogTimers {
                last_dir_scan: None,
                last_prune: None,
                last_spike_attribution: None,
            }),
        })
    }

    pub fn perform_tick(
        &self,
        force_directory_scan: bool,
        evaluate_alerts: bool,
    ) -> Result<WatchdogTickResult, WatchdogError> {
        let config = self.config_store.load_config();
        let watched = &config.watched_directories;
        let snapshot = DiskMetrics::sample(&config.volume_path, false)?;
        self.history_store.record_disk_snapshot(&snapshot)?;

        let should_scan_dirs =
            self.decide_directory_scan(force_directory_scan, snapshot.timestamp, &config);

        let mut deltas = self.current_deltas(watched);
        let level = AlertEvaluator::classify(
            snapshot.hard_available_gb(),
            config.warning_gb,
            config.critical_gb,
        );

        let mut decision = AlertDecision {
            level,
            should_fire: false,
            is_recovery: false,
            reason: "skipped".to_string(),
        };
        let mut outcome = None;
        let mut alert_payload = None;

        if evaluate_alerts {
            decision = self.evaluator.evaluate(
                snapshot.hard_available_gb(),
                config.warning_gb,
                config.critical_gb,
                config.cooldown_minutes,
                snapshot.timestamp,
            );
            if decision.should_fire {
                let top_dirs: Vec<DirectoryDelta> = deltas
                    .iter()
                    .filter(|d| d.has_baseline && d.exists)
                    .cloned()
                    .collect();
                let payload = AlertDispatcher::build_payload(
                    &snapshot,
                    decision.level,
                    decision.is_recovery,
                    false,
                    &config,
                    &top_dirs,
                );
                let res = AlertDispatcher::dispatch(&payload, &config);
                let sev = match decision.level {
                    DiskAlertLevel::Critical => EventSeverity::Critical,
                    DiskAlertLevel::Warning => EventSeverity::Warning,
                    DiskAlertLevel::Ok => EventSeverity::Info,
                };
                let event = DiskhoundEvent {
                    id: 0,
                    timestamp: snapshot.timestamp,
                    event_type: EventType::Alert,
                    severity: sev,
                    title: payload.title.clone(),
                    summary: payload.body.clone(),
                    payload_json: serde_json::to_string(&payload)
                        .unwrap_or_else(|_| "{}".to_string()),
                };
                let _ = self.history_store.record_event(&event);
                outcome = Some(res);
                alert_payload = Some(payload);
            }
        }

        if should_scan_dirs {
            let samples = DirectoryScanner::scan(watched, snapshot.timestamp);
            self.history_store.record_directory_samples(&samples)?;
            deltas = self.current_deltas(watched);
        }

        let watched_paths: Vec<String> = watched.iter().map(|d| d.path.clone()).collect();
        let spike_event = self.detect_and_record_spike(&snapshot, &config, &watched_paths);

        self.prune_if_needed(config.retention_days, snapshot.timestamp);

        Ok(WatchdogTickResult {
            snapshot,
            level,
            did_scan_directories: should_scan_dirs,
            directory_deltas: deltas,
            alert_decision: decision,
            alert_outcome: outcome,
            alert_payload,
            spike_event,
        })
    }

    pub fn record_cleanup_event(&self, recipe: &CleanupRecipe, result: &CleanupRunResult) {
        let sev = if result.succeeded() {
            EventSeverity::Info
        } else {
            EventSeverity::Warning
        };
        let title = if result.succeeded() {
            format!("Cleanup completed: {}", recipe.id)
        } else {
            format!("Cleanup failed: {}", recipe.id)
        };
        let summary = format!(
            "exit {} in {:.1}s — {}",
            result.exit_code, result.duration_seconds, recipe.name
        );
        let payload_json = serde_json::to_string(result).unwrap_or_else(|_| "{}".to_string());
        let event = DiskhoundEvent::new(EventType::Cleanup, sev, title, summary, payload_json);
        let _ = self.history_store.record_event(&event);
    }

    pub fn current_deltas(&self, directories: &[WatchedDirectory]) -> Vec<DirectoryDelta> {
        let ids: HashSet<String> = directories.iter().map(|d| d.id()).collect();
        self.history_store
            .fetch_directory_deltas(24.0, Utc::now())
            .unwrap_or_default()
            .into_iter()
            .filter(|d| ids.contains(&d.id()))
            .collect()
    }

    pub fn send_test_alert(&self) -> Result<(AlertPayload, DispatchOutcome), WatchdogError> {
        let config = self.config_store.load_config();
        let snapshot = DiskMetrics::sample(&config.volume_path, false)?;
        let deltas: Vec<DirectoryDelta> = self
            .current_deltas(&config.watched_directories)
            .into_iter()
            .filter(|d| d.has_baseline && d.exists)
            .collect();
        let level = AlertEvaluator::classify(
            snapshot.hard_available_gb(),
            config.warning_gb,
            config.critical_gb,
        );
        let payload =
            AlertDispatcher::build_payload(&snapshot, level, false, true, &config, &deltas);
        let outcome = AlertDispatcher::dispatch(&payload, &config);
        Ok((payload, outcome))
    }

    fn detect_and_record_spike(
        &self,
        snapshot: &DiskSnapshot,
        config: &DiskhoundConfig,
        watched_paths: &[String],
    ) -> Option<DiskhoundEvent> {
        let since = snapshot.timestamp - Duration::minutes(config.spike_window_minutes);
        let recent = self.history_store.fetch_disk_samples(since).ok()?;
        let peak = recent.iter().max_by_key(|s| s.hard_available_bytes)?;

        let drop_bytes = peak.hard_available_bytes - snapshot.hard_available_bytes;
        let threshold_bytes = (config.spike_drop_gb * 1_000_000_000.0) as i64;
        if drop_bytes < threshold_bytes {
            return None;
        }

        {
            let mut timers = self.timers.lock().unwrap();
            if let Some(last) = timers.last_spike_attribution {
                if (snapshot.timestamp - last).num_seconds() < config.spike_cooldown_minutes * 60 {
                    return None;
                }
            }
            timers.last_spike_attribution = Some(snapshot.timestamp);
        }

        let report = AttributionScanner::diagnose(
            (config.spike_window_minutes as f64 / 60.0).max(0.5),
            AttributionScope::Safe,
            watched_paths,
            Some(&self.history_store),
            Some(snapshot.clone()),
            &config.volume_path,
            snapshot.timestamp,
        );
        let top_summary = report
            .top_buckets
            .iter()
            .take(3)
            .map(|b| format!("{} ({})", b.path, format::human(b.bytes)))
            .collect::<Vec<_>>()
            .join(", ");
        let swap_note = report
            .vm_swap_delta_bytes
            .filter(|&d| d > 0)
            .map(|d| format!("VM Swap +{}; ", format::human(d)))
            .unwrap_or_default();
        let summary = if top_summary.is_empty() {
            format!("{swap_note}No large recent writes in safe roots")
        } else {
            format!("{swap_note}Top writes: {top_summary}")
        };
        let event = DiskhoundEvent {
            id: 0,
            timestamp: snapshot.timestamp,
            event_type: EventType::Spike,
            severity: if drop_bytes >= threshold_bytes.saturating_mul(2) {
                EventSeverity::Critical
            } else {
                EventSeverity::Warning
            },
            title: format!(
                "Headroom dropped {} in {}m",
                format::human(drop_bytes),
                config.spike_window_minutes
            ),
            summary,
            payload_json: serde_json::to_string(&report).unwrap_or_else(|_| "{}".to_string()),
        };
        let _ = self.history_store.record_event(&event);
        Some(event)
    }

    fn decide_directory_scan(
        &self,
        force: bool,
        now: DateTime<Utc>,
        config: &DiskhoundConfig,
    ) -> bool {
        let mut timers = self.timers.lock().unwrap();
        if force || timers.last_dir_scan.is_none() {
            timers.last_dir_scan = Some(now);
            return true;
        }
        if let Some(last) = timers.last_dir_scan {
            if (now - last).num_seconds() >= config.directory_scan_interval_seconds {
                timers.last_dir_scan = Some(now);
                return true;
            }
        }
        false
    }

    fn prune_if_needed(&self, retention_days: i64, now: DateTime<Utc>) {
        let should_prune = {
            let mut timers = self.timers.lock().unwrap();
            let due = timers
                .last_prune
                .map(|last| (now - last).num_seconds() >= 6 * 3600)
                .unwrap_or(true);
            if due {
                timers.last_prune = Some(now);
            }
            due
        };
        if should_prune {
            let _ = self.history_store.prune_old_records(retention_days, now);
        }
    }
}
