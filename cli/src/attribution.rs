use std::collections::HashMap;
use std::env;
use std::os::unix::fs::MetadataExt;
use std::path::Path;

use chrono::{DateTime, Duration, Utc};
use serde::{Deserialize, Serialize};
use walkdir::WalkDir;

use crate::config::DirectoryAccessPolicy;
use crate::history::{from_epoch_f64, to_epoch_f64, HistoryStore};
use crate::metrics::{DiskMetrics, DiskSnapshot};
use crate::paths::{expand_tilde_with_home, normalize_path, real_home_dir};
use crate::scanner::DirectoryScanner;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum AttributionScope {
    #[serde(rename = "safe")]
    Safe,
    #[serde(rename = "full-home")]
    FullHome,
}

impl AttributionScope {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Safe => "safe",
            Self::FullHome => "full-home",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AttributionBucket {
    pub path: String,
    pub bytes: i64,
    pub file_count: usize,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AttributionFile {
    pub path: String,
    pub bytes: i64,
    pub modified_at: DateTime<Utc>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AttributionReport {
    pub timestamp: DateTime<Utc>,
    pub hours: f64,
    pub scope: AttributionScope,
    pub scanned_roots: Vec<String>,
    pub current_hard_available_bytes: i64,
    pub headroom_delta_bytes: Option<i64>,
    pub vm_swap_used_bytes: i64,
    pub vm_swap_total_bytes: i64,
    pub vm_swap_delta_bytes: Option<i64>,
    pub apfs_snapshot_count: i64,
    pub total_attributed_bytes: i64,
    pub top_buckets: Vec<AttributionBucket>,
    pub top_files: Vec<AttributionFile>,
}

pub struct AttributionScanner;

impl AttributionScanner {
    pub fn safe_relative_roots() -> &'static [&'static str] {
        #[cfg(target_os = "macos")]
        {
            &[
                "~/Library/Caches",
                "~/Library/Logs",
                "~/Library/Developer",
                "~/.local",
                "~/.cache",
                "~/.codex",
                "~/.cursor",
                "~/.gemini",
                "~/.npm",
                "~/.bun",
                "~/.cargo",
                "~/Projects",
            ]
        }
        #[cfg(not(target_os = "macos"))]
        {
            &[
                "~/.cache",
                "~/.local",
                "~/.codex",
                "~/.cursor",
                "~/.gemini",
                "~/.npm",
                "~/.bun",
                "~/.cargo",
                "~/Projects",
                "~/Downloads",
            ]
        }
    }

    pub fn resolved_roots(
        scope: AttributionScope,
        extra_roots: &[String],
        home_dir: &Path,
        include_system_temp: bool,
    ) -> Vec<String> {
        let mut raw = Vec::new();
        match scope {
            AttributionScope::Safe => {
                for rel in Self::safe_relative_roots() {
                    raw.push(expand_tilde_with_home(rel, home_dir));
                }
            }
            AttributionScope::FullHome => {
                raw.push(home_dir.to_string_lossy().into_owned());
            }
        }
        if include_system_temp {
            let tmp = env::temp_dir();
            raw.push(tmp.to_string_lossy().into_owned());
        }
        for extra in extra_roots {
            raw.push(expand_tilde_with_home(extra, home_dir));
        }

        let existing: Vec<String> = raw
            .into_iter()
            .filter(|p| Path::new(p).exists())
            .map(|p| canonical_path(&p))
            .collect();
        DirectoryScanner::distinct_roots(&existing)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn diagnose(
        hours: f64,
        scope: AttributionScope,
        extra_roots: &[String],
        history_store: Option<&HistoryStore>,
        snapshot: Option<DiskSnapshot>,
        volume_path: &str,
        now: DateTime<Utc>,
    ) -> AttributionReport {
        Self::diagnose_with_access(
            hours,
            scope,
            extra_roots,
            history_store,
            snapshot,
            volume_path,
            now,
            None,
        )
    }

    #[allow(clippy::too_many_arguments)]
    pub fn diagnose_with_access(
        hours: f64,
        scope: AttributionScope,
        extra_roots: &[String],
        history_store: Option<&HistoryStore>,
        snapshot: Option<DiskSnapshot>,
        volume_path: &str,
        now: DateTime<Utc>,
        access: Option<&DirectoryAccessPolicy>,
    ) -> AttributionReport {
        let current = snapshot.unwrap_or_else(|| {
            DiskMetrics::sample(volume_path, false).unwrap_or(DiskSnapshot {
                timestamp: now,
                volume_path: volume_path.to_string(),
                total_bytes: 0,
                hard_available_bytes: 0,
                important_available_bytes: 0,
                purgeable_bytes: 0,
                used_bytes: 0,
                vm_swap_used_bytes: 0,
                vm_swap_total_bytes: 0,
                apfs_snapshot_count: 0,
            })
        });

        let mut headroom_delta = None;
        let mut swap_delta = None;
        if let Some(store) = history_store {
            let since = now - Duration::seconds((hours * 3600.0).round() as i64);
            if let Ok(samples) = store.fetch_disk_samples(since) {
                if let Some(earliest) = samples.first() {
                    headroom_delta =
                        Some(current.hard_available_bytes - earliest.hard_available_bytes);
                    if earliest.vm_swap_total_bytes > 0 || current.vm_swap_total_bytes > 0 {
                        swap_delta =
                            Some(current.vm_swap_total_bytes - earliest.vm_swap_total_bytes);
                    }
                }
            }
        }

        let home_dir = real_home_dir();
        let home_str = canonical_path(&home_dir.to_string_lossy());
        let roots: Vec<String> =
            Self::resolved_roots(scope, extra_roots, Path::new(&home_str), true)
                .into_iter()
                .filter(|r| access.is_none_or(|a| a.includes(r)))
                .collect();
        let cutoff = to_epoch_f64(now) - (hours * 3600.0).max(60.0);
        let min_file_bytes: i64 = 10 * 1024 * 1024;

        let mut bucket_bytes: HashMap<String, i64> = HashMap::new();
        let mut bucket_counts: HashMap<String, usize> = HashMap::new();
        let mut top_files: Vec<AttributionFile> = Vec::new();
        let mut total_bytes: i64 = 0;

        for root in &roots {
            let walker = WalkDir::new(root)
                .follow_links(false)
                .into_iter()
                .filter_entry(|entry| {
                    access.is_none_or(|a| a.includes(&entry.path().to_string_lossy()))
                });
            for entry in walker.flatten() {
                let Ok(meta) = entry.metadata() else {
                    continue;
                };
                if !meta.is_file() {
                    continue;
                }
                let mtime = meta.mtime() as f64 + (meta.mtime_nsec() as f64 / 1e9);
                if mtime < cutoff {
                    continue;
                }
                let allocated = (meta.blocks() as i64).saturating_mul(512);
                if allocated <= 0 {
                    continue;
                }
                total_bytes = total_bytes.saturating_add(allocated);

                let path_str = canonical_path(&entry.path().to_string_lossy());
                let bucket = bucket_key(&path_str, &home_str);
                *bucket_bytes.entry(bucket.clone()).or_insert(0) += allocated;
                *bucket_counts.entry(bucket).or_insert(0) += 1;

                if allocated >= min_file_bytes {
                    top_files.push(AttributionFile {
                        path: display_path(&path_str, &home_str),
                        bytes: allocated,
                        modified_at: from_epoch_f64(mtime),
                    });
                }
            }
        }

        let mut buckets: Vec<AttributionBucket> = bucket_bytes
            .into_iter()
            .map(|(path, bytes)| {
                let file_count = bucket_counts.get(&path).copied().unwrap_or(0);
                AttributionBucket {
                    path,
                    bytes,
                    file_count,
                }
            })
            .collect();
        buckets.sort_by_key(|b| std::cmp::Reverse(b.bytes));
        buckets.truncate(15);

        top_files.sort_by_key(|f| std::cmp::Reverse(f.bytes));
        top_files.truncate(15);

        AttributionReport {
            timestamp: now,
            hours,
            scope,
            scanned_roots: roots.iter().map(|r| display_path(r, &home_str)).collect(),
            current_hard_available_bytes: current.hard_available_bytes,
            headroom_delta_bytes: headroom_delta,
            vm_swap_used_bytes: current.vm_swap_used_bytes,
            vm_swap_total_bytes: current.vm_swap_total_bytes,
            vm_swap_delta_bytes: swap_delta,
            apfs_snapshot_count: current.apfs_snapshot_count,
            total_attributed_bytes: total_bytes,
            top_buckets: buckets,
            top_files,
        }
    }
}

pub fn bucket_key(path: &str, home_path: &str) -> String {
    let prefix = if home_path.ends_with('/') {
        home_path.to_string()
    } else {
        format!("{home_path}/")
    };
    if let Some(rel) = path.strip_prefix(&prefix) {
        let parts: Vec<&str> = rel.split('/').filter(|s| !s.is_empty()).collect();
        let Some(&first) = parts.first() else {
            return "~".to_string();
        };
        if first == "Library"
            && parts.len() >= 3
            && matches!(
                parts[1],
                "Caches"
                    | "Application Support"
                    | "Developer"
                    | "Containers"
                    | "Group Containers"
                    | "Logs"
            )
        {
            return format!("~/{}", parts[..3].join("/"));
        }
        if matches!(
            first,
            "Library"
                | ".local"
                | ".cache"
                | "Projects"
                | ".codex"
                | ".cursor"
                | ".gemini"
                | ".config"
        ) && parts.len() >= 2
        {
            return format!("~/{}", parts[..2].join("/"));
        }
        return format!("~/{first}");
    }
    let parts: Vec<&str> = path.split('/').filter(|s| !s.is_empty()).collect();
    if parts.len() >= 4 && parts[0] == "var" && parts[1] == "folders" {
        let tail: Vec<&str> = parts.iter().skip(4).take(2).copied().collect();
        return format!("/var/folders/.../{}", tail.join("/"));
    }
    let head: Vec<&str> = parts.into_iter().take(3).collect();
    format!("/{}", head.join("/"))
}

fn display_path(path: &str, home_path: &str) -> String {
    if path == home_path {
        return "~".to_string();
    }
    let prefix = if home_path.ends_with('/') {
        home_path.to_string()
    } else {
        format!("{home_path}/")
    };
    if let Some(rest) = path.strip_prefix(&prefix) {
        return format!("~/{rest}");
    }
    path.to_string()
}

fn canonical_path(path: &str) -> String {
    let std = normalize_path(Path::new(path))
        .to_string_lossy()
        .into_owned();
    if let Some(rest) = std.strip_prefix("/private/var/") {
        return format!("/var/{rest}");
    }
    if let Some(rest) = std.strip_prefix("/private/tmp/") {
        return format!("/tmp/{rest}");
    }
    std
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn groups_bucket_keys_consistently() {
        assert_eq!(
            bucket_key("/home/u/.cache/yay/pkg/file.tar", "/home/u"),
            "~/.cache/yay"
        );
        assert_eq!(
            bucket_key("/Users/u/Library/Caches/Google/Chrome/x", "/Users/u"),
            "~/Library/Caches/Google"
        );
        assert_eq!(
            bucket_key("/var/log/journal/abc/x", "/home/u"),
            "/var/log/journal"
        );
    }
}
