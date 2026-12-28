use std::collections::{BTreeMap, HashMap};

use chrono::{DateTime, Duration, Utc};

use crate::alerts::DiskAlertLevel;
use crate::config::{CleanupRecipe, DiskhoundConfig, WatchKind};
use crate::history::{HistoryError, HistoryStore};
use crate::metrics::DiskSnapshot;
use crate::remote_models::{
    AlertSeverityLevel, DetailBundle, HistoryPoint, PushQuickActionHint, RemoteCleanupMetadata,
    RemoteCleanupRisk, SnapshotPayload, WatchedDirectorySummary,
};
use crate::scanner::DirectoryDelta;

pub fn default_host_name() -> String {
    let mut buf = [0u8; 256];
    let rc = unsafe { libc::gethostname(buf.as_mut_ptr() as *mut libc::c_char, buf.len()) };
    if rc == 0 {
        let len = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
        if let Ok(name) = std::str::from_utf8(&buf[..len]) {
            if !name.is_empty() {
                return name.to_string();
            }
        }
    }
    "unknown-host".to_string()
}

pub fn os_display_name() -> String {
    #[cfg(target_os = "macos")]
    {
        "macOS".to_string()
    }
    #[cfg(target_os = "linux")]
    {
        "Linux".to_string()
    }
    #[cfg(not(any(target_os = "macos", target_os = "linux")))]
    {
        std::env::consts::OS.to_string()
    }
}

pub fn build_snapshot_payload(
    snapshot: &DiskSnapshot,
    level: DiskAlertLevel,
    config: &DiskhoundConfig,
    host_name: Option<&str>,
) -> SnapshotPayload {
    SnapshotPayload {
        timestamp: snapshot.timestamp,
        host_name: host_name
            .map(String::from)
            .unwrap_or_else(default_host_name),
        os_name: os_display_name(),
        volume_path: snapshot.volume_path.clone(),
        total_bytes: snapshot.total_bytes.max(0) as u64,
        hard_available_bytes: snapshot.hard_available_bytes.max(0) as u64,
        purgeable_bytes: snapshot.purgeable_bytes.max(0) as u64,
        vm_swap_used_bytes: snapshot.vm_swap_used_bytes.max(0) as u64,
        vm_swap_total_bytes: snapshot.vm_swap_total_bytes.max(0) as u64,
        apfs_snapshot_count: snapshot.apfs_snapshot_count.max(0),
        alert_level: AlertSeverityLevel::from(level),
        remote_control_enabled: config.remote.remote_control,
        always_on: config.remote.always_on,
    }
}

pub fn build_detail_bundle(
    now: DateTime<Utc>,
    history_store: &HistoryStore,
    deltas: &[DirectoryDelta],
    config: &DiskhoundConfig,
    recipes: &[CleanupRecipe],
    estimates: &HashMap<String, u64>,
) -> Result<DetailBundle, HistoryError> {
    let since_7d = now - Duration::days(7);
    let since_24h = now - Duration::hours(24);
    let samples_7d = history_store.fetch_disk_samples(since_7d)?;
    let samples_24h: Vec<DiskSnapshot> = samples_7d
        .iter()
        .filter(|s| s.timestamp >= since_24h)
        .cloned()
        .collect();

    let history24h = aggregate_points(&samples_24h, 3600);
    let history7d = aggregate_points(&samples_7d, 6 * 3600);

    let kind_by_path: HashMap<&str, &str> = config
        .watched_directories
        .iter()
        .map(|d| (d.path.as_str(), d.kind.as_str()))
        .collect();

    let watched_directories = deltas
        .iter()
        .filter(|d| d.exists)
        .map(|d| WatchedDirectorySummary {
            label: d.label.clone(),
            path: d.path.clone(),
            current_bytes: d.current_bytes.max(0) as u64,
            delta24h_bytes: if d.has_baseline { d.delta24h_bytes } else { 0 },
            kind: kind_by_path
                .get(d.path.as_str())
                .copied()
                .unwrap_or(WatchKind::Folder.as_str())
                .to_string(),
        })
        .collect();

    let cleanups = recipes
        .iter()
        .map(|recipe| {
            let is_custom = !recipe.is_built_in_default();
            let allow_remote = recipe.effective_allow_remote(is_custom);
            let pinned = recipe.can_pin_quick_action(is_custom) && recipe.pinned_quick_action;
            RemoteCleanupMetadata {
                id: recipe.id.clone(),
                name: recipe.name.clone(),
                description: recipe.description.clone(),
                risk: RemoteCleanupRisk::from(recipe.risk),
                estimated_reclaimable_bytes: estimates.get(&recipe.id).copied(),
                allow_remote,
                is_custom,
                pinned_quick_action: pinned,
            }
        })
        .collect();

    Ok(DetailBundle {
        generated_at: now,
        history24h,
        history7d,
        watched_directories,
        cleanups,
    })
}

pub fn aggregate_points(samples: &[DiskSnapshot], bucket_seconds: i64) -> Vec<HistoryPoint> {
    if samples.is_empty() || bucket_seconds <= 0 {
        return Vec::new();
    }
    let mut buckets: BTreeMap<i64, &DiskSnapshot> = BTreeMap::new();
    for sample in samples {
        let bucket = sample.timestamp.timestamp().div_euclid(bucket_seconds);
        buckets
            .entry(bucket)
            .and_modify(|existing| {
                if sample.timestamp >= existing.timestamp {
                    *existing = sample;
                }
            })
            .or_insert(sample);
    }
    buckets
        .into_values()
        .map(|snap| HistoryPoint {
            timestamp: snap.timestamp,
            hard_available_bytes: snap.hard_available_bytes.max(0) as u64,
            purgeable_bytes: snap.purgeable_bytes.max(0) as u64,
            vm_swap_used_bytes: snap.vm_swap_used_bytes.max(0) as u64,
        })
        .collect()
}

pub fn build_push_quick_actions(recipes: &[CleanupRecipe]) -> Vec<PushQuickActionHint> {
    recipes
        .iter()
        .filter(|r| {
            let is_custom = !r.is_built_in_default();
            r.can_pin_quick_action(is_custom)
                && r.pinned_quick_action
                && r.effective_allow_remote(is_custom)
        })
        .take(2)
        .map(|r| PushQuickActionHint {
            recipe_id: r.id.clone(),
            name: r.name.clone(),
        })
        .collect()
}
