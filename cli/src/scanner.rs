use std::collections::HashSet;
use std::fs;
use std::io::ErrorKind;
use std::os::unix::fs::MetadataExt;
use std::path::Path;

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use walkdir::WalkDir;

use crate::config::WatchedDirectory;
use crate::paths::{expand_tilde, normalize_path};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ScanStatus {
    Available,
    Missing,
    Denied,
    Partial,
    Failed,
}

impl ScanStatus {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Available => "available",
            Self::Missing => "missing",
            Self::Denied => "denied",
            Self::Partial => "partial",
            Self::Failed => "failed",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw {
            "available" => Some(Self::Available),
            "missing" => Some(Self::Missing),
            "denied" => Some(Self::Denied),
            "partial" => Some(Self::Partial),
            "failed" => Some(Self::Failed),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectorySample {
    pub timestamp: DateTime<Utc>,
    pub label: String,
    pub path: String,
    pub size_bytes: i64,
    pub exists: bool,
    pub status: ScanStatus,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectoryDelta {
    pub label: String,
    pub path: String,
    pub current_bytes: i64,
    pub has_baseline: bool,
    pub delta24h_bytes: i64,
    pub exists: bool,
    pub status: ScanStatus,
}

impl DirectoryDelta {
    pub fn id(&self) -> String {
        format!("{}::{}", self.label, self.path)
    }
}

pub struct DirectoryScanner;

impl DirectoryScanner {
    pub fn scan(entries: &[WatchedDirectory], timestamp: DateTime<Utc>) -> Vec<DirectorySample> {
        entries
            .iter()
            .map(|entry| {
                let expanded = expand_tilde(&entry.path);
                let (bytes, status) = Self::measure(&expanded);
                let exists = matches!(status, ScanStatus::Available | ScanStatus::Partial);
                DirectorySample {
                    timestamp,
                    label: entry.label.clone(),
                    path: entry.path.clone(),
                    size_bytes: bytes,
                    exists,
                    status,
                }
            })
            .collect()
    }

    pub fn measure_bytes(path: &str) -> i64 {
        Self::measure(path).0
    }

    pub fn measure(path: &str) -> (i64, ScanStatus) {
        if !path.starts_with('/') {
            return (0, ScanStatus::Failed);
        }
        let p = Path::new(path);
        match fs::symlink_metadata(p) {
            Ok(meta) => {
                if !meta.is_dir() {
                    if meta.is_file() {
                        return (
                            (meta.blocks() as i64).saturating_mul(512),
                            ScanStatus::Available,
                        );
                    }
                    return (0, ScanStatus::Missing);
                }
            }
            Err(err) => {
                return match err.kind() {
                    ErrorKind::PermissionDenied => (0, ScanStatus::Denied),
                    ErrorKind::NotFound => (0, ScanStatus::Missing),
                    _ => (0, ScanStatus::Failed),
                };
            }
        }

        if let Err(err) = fs::read_dir(p) {
            return match err.kind() {
                ErrorKind::PermissionDenied => (0, ScanStatus::Denied),
                ErrorKind::NotFound => (0, ScanStatus::Missing),
                _ => (0, ScanStatus::Failed),
            };
        }

        let mut total_bytes: i64 = 0;
        let mut had_error = false;
        let mut seen_inodes: HashSet<(u64, u64)> = HashSet::new();

        for entry in WalkDir::new(p).follow_links(false) {
            match entry {
                Ok(dent) => {
                    if let Ok(meta) = dent.metadata() {
                        if meta.is_file() {
                            if meta.nlink() > 1 && !seen_inodes.insert((meta.dev(), meta.ino())) {
                                continue;
                            }
                            let allocated = (meta.blocks() as i64).saturating_mul(512);
                            total_bytes = total_bytes.saturating_add(allocated);
                        }
                    } else {
                        had_error = true;
                    }
                }
                Err(_) => {
                    had_error = true;
                }
            }
        }

        let status = if had_error {
            ScanStatus::Partial
        } else {
            ScanStatus::Available
        };
        (total_bytes, status)
    }

    pub fn distinct_roots(paths: &[String]) -> Vec<String> {
        let mut normalized: Vec<String> = paths
            .iter()
            .map(|p| {
                normalize_path(Path::new(&expand_tilde(p)))
                    .to_string_lossy()
                    .into_owned()
            })
            .collect();
        normalized.sort();
        let mut roots: Vec<String> = Vec::new();
        for path in normalized {
            let covered = roots
                .iter()
                .any(|r| r == &path || r == "/" || path.starts_with(&format!("{r}/")));
            if !covered {
                roots.push(path);
            }
        }
        roots
    }

    pub fn estimate_paths_bytes(paths: &[String]) -> i64 {
        let mut total: i64 = 0;
        for raw in Self::distinct_roots(paths) {
            let expanded = expand_tilde(&raw);
            if Path::new(&expanded).exists() {
                total = total.saturating_add(Self::measure_bytes(&expanded));
            }
        }
        total
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    #[test]
    fn measures_existing_and_missing_dirs() {
        let dir = TempDir::new().unwrap();
        let file_path = dir.path().join("blob.bin");
        fs::write(&file_path, vec![0u8; 8192]).unwrap();

        let (bytes, status) = DirectoryScanner::measure(dir.path().to_str().unwrap());
        assert_eq!(status, ScanStatus::Available);
        assert!(bytes >= 4096);

        let missing = dir.path().join("does-not-exist");
        let (mbytes, mstatus) = DirectoryScanner::measure(missing.to_str().unwrap());
        assert_eq!(mstatus, ScanStatus::Missing);
        assert_eq!(mbytes, 0);
    }

    #[test]
    fn deduplicates_nested_roots() {
        let roots = DirectoryScanner::distinct_roots(&[
            "/tmp/a/b".to_string(),
            "/tmp/a".to_string(),
            "/tmp/c".to_string(),
        ]);
        assert_eq!(roots, vec!["/tmp/a".to_string(), "/tmp/c".to_string()]);
    }
}
