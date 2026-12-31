use std::collections::HashSet;
use std::env;
use std::fs;
use std::io::{ErrorKind, Read};
use std::os::unix::fs::MetadataExt;
use std::os::unix::process::CommandExt;
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use walkdir::WalkDir;

use crate::config::CleanupRecipe;
use crate::paths::{expand_tilde, real_home_dir};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CleanupEstimate {
    Unknown,
    Bytes(i64),
}

impl CleanupEstimate {
    pub fn measure(recipe: &CleanupRecipe) -> Self {
        // Never execute user commands or infer deletion scope from custom target paths.
        if !recipe.is_built_in_default() {
            return Self::Unknown;
        }
        // Linux built-in estimators live in `cli/src/cleanup_linux.rs`.
        if let Some(est) = crate::cleanup_linux::measure_linux_builtin(recipe) {
            return est;
        }
        match recipe.id.as_str() {
            "homebrew-cache" => {
                let mut preview = recipe.clone();
                preview.command =
                    "HOMEBREW_NO_AUTO_UPDATE=1 exec brew cleanup --dry-run --prune=all -s"
                        .to_string();
                let result = CleanupExecutor::run(&preview);
                if result.exit_code != 0 {
                    return Self::Unknown;
                }
                Self::brew_summary(&format!("{}\n{}", result.stdout, result.stderr))
            }
            "npm-cache-clean" => {
                let root = expand_tilde("~/.npm");
                let mut total: i64 = 0;
                for name in ["_npx", "content-v2", "index-v5", "node-sass"] {
                    match Self::scan(&format!("{root}/{name}"), false, None) {
                        Self::Bytes(size) => total = total.saturating_add(size),
                        Self::Unknown => return Self::Unknown,
                    }
                }
                if total > 0 {
                    Self::Bytes(total)
                } else {
                    Self::Unknown
                }
            }
            "go-build-cache" => {
                let path = env::var("GOCACHE")
                    .ok()
                    .filter(|s| !s.is_empty())
                    .or_else(|| recipe.target_paths.first().map(|p| expand_tilde(p)))
                    .unwrap_or_default();
                if !path.starts_with('/') {
                    return Self::Unknown;
                }
                Self::scan(&path, false, None)
            }
            "old-user-logs" => {
                let Some(raw) = recipe.target_paths.first() else {
                    return Self::Unknown;
                };
                let cutoff = SystemTime::now()
                    .checked_sub(Duration::from_secs(30 * 86_400))
                    .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                    .map(|d| d.as_secs() as i64)
                    .unwrap_or(0);
                Self::scan(&expand_tilde(raw), false, Some(cutoff))
            }
            _ => {
                let Some(path) = recipe.target_paths.first() else {
                    return Self::Unknown;
                };
                if !recipe.command.ends_with(&format!("rm -rf {path}/*")) {
                    return Self::Unknown;
                }
                Self::scan(&expand_tilde(path), true, None)
            }
        }
    }

    pub fn brew_summary(output: &str) -> Self {
        if output.trim().is_empty() {
            return Self::Bytes(0);
        }
        let marker = "would free approximately ";
        let Some(start) = output.find(marker) else {
            return Self::Unknown;
        };
        let rest = &output[start + marker.len()..];
        let Some(end) = rest.find(" of disk space") else {
            return Self::Unknown;
        };
        let token = rest[..end].trim();
        let Some(without_b) = token.strip_suffix('B') else {
            return Self::Unknown;
        };
        let (num_str, unit_char) = match without_b.chars().last() {
            Some(c @ ('K' | 'M' | 'G' | 'T')) => (&without_b[..without_b.len() - 1], Some(c)),
            _ => (without_b, None),
        };
        let Ok(value) = num_str.trim().parse::<f64>() else {
            return Self::Unknown;
        };
        let power: u32 = match unit_char {
            None => 0,
            Some('K') => 1,
            Some('M') => 2,
            Some('G') => 3,
            Some('T') => 4,
            Some(_) => return Self::Unknown,
        };
        let scaled = (value * 1000_f64.powi(power as i32)).round();
        if !scaled.is_finite() || scaled < 0.0 || scaled > i64::MAX as f64 {
            return Self::Unknown;
        }
        Self::Bytes(scaled as i64)
    }

    pub fn scan(path: &str, glob: bool, older_than_epoch: Option<i64>) -> Self {
        let p = Path::new(path);
        match fs::symlink_metadata(p) {
            Ok(meta) => {
                if !meta.is_dir() {
                    return Self::Unknown;
                }
            }
            Err(err) if err.kind() == ErrorKind::NotFound => return Self::Bytes(0),
            Err(_) => return Self::Unknown,
        }
        if fs::read_dir(p).is_err() {
            return Self::Unknown;
        }

        let mut total: i64 = 0;
        let walker = WalkDir::new(p)
            .follow_links(false)
            .into_iter()
            .filter_entry(|entry| {
                // Shell * excludes dotfiles only at the top level.
                if glob && entry.depth() == 1 {
                    if let Some(name) = entry.file_name().to_str() {
                        if name.starts_with('.') {
                            return false;
                        }
                    }
                }
                true
            });

        for entry in walker {
            let dent = match entry {
                Ok(d) => d,
                Err(err)
                    if err
                        .io_error()
                        .is_some_and(|io| io.kind() == ErrorKind::PermissionDenied) =>
                {
                    continue;
                }
                Err(_) => return Self::Unknown,
            };
            if dent.depth() == 0 {
                continue;
            }
            let meta = match fs::symlink_metadata(dent.path()) {
                Ok(m) => m,
                Err(err) if err.kind() == ErrorKind::PermissionDenied => continue,
                Err(_) => return Self::Unknown,
            };
            // Shared hard links may remain after removal. Never follow symlinks.
            if !meta.is_file() || meta.nlink() != 1 {
                continue;
            }
            if let Some(cutoff) = older_than_epoch {
                if meta.mtime() >= cutoff {
                    continue;
                }
            }
            total = total.saturating_add((meta.blocks() as i64).saturating_mul(512));
        }
        Self::Bytes(total)
    }

    pub fn bytes(self) -> Option<i64> {
        match self {
            Self::Bytes(b) => Some(b),
            Self::Unknown => None,
        }
    }

    pub fn bytes_or_zero(self) -> i64 {
        self.bytes().unwrap_or(0)
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CleanupRunResult {
    pub exit_code: i32,
    pub stdout: String,
    pub stderr: String,
    pub duration_seconds: f64,
}

impl CleanupRunResult {
    pub fn succeeded(&self) -> bool {
        self.exit_code == 0
    }
}

fn terminate_process_group(pid: i32) {
    if pid > 0 {
        unsafe {
            libc::kill(-pid, libc::SIGTERM);
        }
    }
}

pub struct CleanupExecutor;

impl CleanupExecutor {
    pub fn enriched_path(existing_path: &str, home_dir: &Path) -> String {
        let home = home_dir.to_string_lossy();
        let mut candidates = vec![
            format!("{home}/.local/share/mise/shims"),
            format!("{home}/.local/bin"),
            format!("{home}/.volta/bin"),
            format!("{home}/.asdf/shims"),
            format!("{home}/.fnm/current/bin"),
            format!("{home}/.nvm/current/bin"),
            format!("{home}/.bun/bin"),
            format!("{home}/.cargo/bin"),
            format!("{home}/.orbstack/bin"),
            "/opt/homebrew/bin".to_string(),
            "/opt/homebrew/sbin".to_string(),
            "/usr/local/bin".to_string(),
            "/usr/bin".to_string(),
            "/bin".to_string(),
            "/usr/sbin".to_string(),
            "/sbin".to_string(),
        ];

        let nvm_dir = home_dir.join(".nvm/versions/node");
        if let Ok(entries) = fs::read_dir(&nvm_dir) {
            let mut versions: Vec<String> = entries
                .flatten()
                .filter_map(|e| e.file_name().into_string().ok())
                .collect();
            versions.sort();
            if let Some(latest) = versions.last() {
                candidates.insert(
                    5,
                    nvm_dir
                        .join(latest)
                        .join("bin")
                        .to_string_lossy()
                        .into_owned(),
                );
            }
        }

        let mut seen = HashSet::new();
        let mut out = Vec::new();
        for entry in candidates
            .into_iter()
            .chain(existing_path.split(':').map(String::from))
        {
            if !entry.is_empty() && seen.insert(entry.clone()) {
                out.push(entry);
            }
        }
        out.join(":")
    }

    pub fn run(recipe: &CleanupRecipe) -> CleanupRunResult {
        Self::run_cancellable(recipe, &AtomicBool::new(false), &AtomicI32::new(0))
    }

    /// Runs a cleanup recipe and stops its process group when canceled is set.
    /// child_pid holds the shell pid while it is running so another thread can signal it.
    pub fn run_cancellable(
        recipe: &CleanupRecipe,
        canceled: &AtomicBool,
        child_pid: &AtomicI32,
    ) -> CleanupRunResult {
        let start = Instant::now();
        let home = real_home_dir();
        let existing_path = env::var("PATH").unwrap_or_default();
        let path_env = Self::enriched_path(&existing_path, &home);

        let mut cmd = Command::new("/bin/sh");
        cmd.args(["-c", &recipe.command]);
        if home.exists() {
            cmd.current_dir(&home);
        }
        cmd.env("HOME", &home);
        cmd.env("PATH", path_env);

        cmd.process_group(0);
        cmd.stdout(Stdio::piped());
        cmd.stderr(Stdio::piped());

        if canceled.load(Ordering::SeqCst) {
            return CleanupRunResult {
                exit_code: -1,
                stdout: String::new(),
                stderr: "canceled".to_string(),
                duration_seconds: start.elapsed().as_secs_f64(),
            };
        }

        let mut child = match cmd.spawn() {
            Ok(child) => child,
            Err(err) => {
                return CleanupRunResult {
                    exit_code: -1,
                    stdout: String::new(),
                    stderr: err.to_string(),
                    duration_seconds: start.elapsed().as_secs_f64(),
                };
            }
        };

        let pid = child.id() as i32;
        child_pid.store(pid, Ordering::SeqCst);
        if canceled.load(Ordering::SeqCst) {
            terminate_process_group(pid);
        }

        let mut stdout = child.stdout.take();
        let mut stderr = child.stderr.take();
        let out_reader = thread::spawn(move || {
            let mut buf = Vec::new();
            if let Some(pipe) = stdout.as_mut() {
                let _ = pipe.read_to_end(&mut buf);
            }
            buf
        });
        let err_reader = thread::spawn(move || {
            let mut buf = Vec::new();
            if let Some(pipe) = stderr.as_mut() {
                let _ = pipe.read_to_end(&mut buf);
            }
            buf
        });

        let mut sent_kill = false;
        let status = loop {
            match child.try_wait() {
                Ok(Some(status)) => break Ok(status),
                Ok(None) => {
                    if canceled.load(Ordering::SeqCst) {
                        terminate_process_group(pid);
                        if !sent_kill {
                            thread::sleep(Duration::from_millis(200));
                            if child.try_wait().ok().flatten().is_none() {
                                unsafe {
                                    libc::kill(-pid, libc::SIGKILL);
                                }
                            }
                            sent_kill = true;
                        }
                    }
                    thread::sleep(Duration::from_millis(50));
                }
                Err(err) => break Err(err),
            }
        };
        child_pid.store(0, Ordering::SeqCst);

        let stdout_bytes = out_reader.join().unwrap_or_default();
        let stderr_bytes = err_reader.join().unwrap_or_default();
        match status {
            Ok(status) => CleanupRunResult {
                exit_code: status.code().unwrap_or(-1),
                stdout: String::from_utf8_lossy(&stdout_bytes).into_owned(),
                stderr: String::from_utf8_lossy(&stderr_bytes).into_owned(),
                duration_seconds: start.elapsed().as_secs_f64(),
            },
            Err(err) => CleanupRunResult {
                exit_code: -1,
                stdout: String::from_utf8_lossy(&stdout_bytes).into_owned(),
                stderr: err.to_string(),
                duration_seconds: start.elapsed().as_secs_f64(),
            },
        }
    }

    pub fn expanded_targets(recipe: &CleanupRecipe) -> Vec<String> {
        recipe
            .target_paths
            .iter()
            .map(|p| expand_tilde(p))
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::CleanupRisk;
    use std::sync::Arc;

    #[test]
    fn executes_cleanup_command_and_captures_output() {
        let recipe = CleanupRecipe::new(
            "test-echo",
            "Test Echo",
            "Prints hello",
            "echo hello-diskhound",
            vec![],
            CleanupRisk::Safe,
        );
        let res = CleanupExecutor::run(&recipe);
        assert!(res.succeeded());
        assert_eq!(res.stdout.trim(), "hello-diskhound");
    }

    #[test]
    fn cancels_running_cleanup_process_group() {
        let recipe = CleanupRecipe::new(
            "test-sleep",
            "Sleep",
            "Sleep long enough to cancel",
            "sleep 30",
            vec![],
            CleanupRisk::Safe,
        );
        let canceled = Arc::new(AtomicBool::new(false));
        let child_pid = Arc::new(AtomicI32::new(0));
        let flag = Arc::clone(&canceled);
        let pid = Arc::clone(&child_pid);
        let waiter = thread::spawn(move || {
            thread::sleep(Duration::from_millis(300));
            flag.store(true, Ordering::SeqCst);
            let running = pid.load(Ordering::SeqCst);
            if running > 0 {
                unsafe {
                    libc::kill(-running, libc::SIGTERM);
                }
            }
        });
        let started = Instant::now();
        let res = CleanupExecutor::run_cancellable(&recipe, &canceled, &child_pid);
        waiter.join().unwrap();
        assert!(canceled.load(Ordering::SeqCst));
        assert!(!res.succeeded());
        assert!(started.elapsed() < Duration::from_secs(10));
    }

    #[test]
    fn homebrew_dry_run_parser() {
        assert_eq!(
            CleanupEstimate::brew_summary(
                "==> This operation would free approximately 1.2GB of disk space."
            ),
            CleanupEstimate::Bytes(1_200_000_000)
        );
        assert_eq!(
            CleanupEstimate::brew_summary("\n"),
            CleanupEstimate::Bytes(0)
        );
        assert_eq!(
            CleanupEstimate::brew_summary("unexpected output"),
            CleanupEstimate::Unknown
        );
    }

    #[test]
    fn unsupported_and_edited_recipes_return_unknown() {
        let defaults = crate::presets::default_cleanup_recipes();
        // On macOS, pnpm-store-prune and docker-prune are unmeasured built-ins.
        #[cfg(target_os = "macos")]
        {
            assert!(defaults.iter().any(|r| r.id == "docker-prune"));
            for id in ["pnpm-store-prune", "docker-prune"] {
                if let Some(recipe) = defaults.iter().find(|r| r.id == id) {
                    assert_eq!(CleanupEstimate::measure(recipe), CleanupEstimate::Unknown);
                }
            }
        }
        // Any edited built-in recipe must also return Unknown.
        if let Some(first) = defaults.first() {
            let mut edited = first.clone();
            edited.command = "echo custom".to_string();
            assert_eq!(CleanupEstimate::measure(&edited), CleanupEstimate::Unknown);
        }
    }

    #[test]
    fn glob_hardlink_and_older_than_scan_rules() {
        let dir = tempfile::TempDir::new().unwrap();
        let nested = dir.path().join("dir");
        fs::create_dir_all(&nested).unwrap();
        let file = nested.join(".nested");
        fs::write(&file, vec![1u8; 8192]).unwrap();
        let size = (fs::symlink_metadata(&file).unwrap().blocks() as i64) * 512;
        assert!(size > 0);

        let hidden = dir.path().join(".hidden");
        fs::copy(&file, &hidden).unwrap();
        let hidden_dir = dir.path().join(".dir");
        fs::create_dir_all(&hidden_dir).unwrap();
        fs::copy(&file, hidden_dir.join("excluded")).unwrap();
        std::os::unix::fs::symlink(&hidden, dir.path().join("link")).unwrap();

        let root_str = dir.path().to_str().unwrap();
        assert_eq!(
            CleanupEstimate::scan(root_str, true, None),
            CleanupEstimate::Bytes(size)
        );
        // With a future cutoff all files are older; with a past cutoff none are older.
        let future = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_secs() as i64
            + 3600;
        assert_eq!(
            CleanupEstimate::scan(root_str, true, Some(future)),
            CleanupEstimate::Bytes(size)
        );
        assert_eq!(
            CleanupEstimate::scan(root_str, true, Some(0)),
            CleanupEstimate::Bytes(0)
        );

        // Hard-linked files are excluded because removing one link does not reclaim space.
        fs::hard_link(&file, dir.path().join("hardlink")).unwrap();
        assert_eq!(
            CleanupEstimate::scan(root_str, true, None),
            CleanupEstimate::Bytes(0)
        );
    }

    #[test]
    fn scan_skips_unreadable_nested_subdirectories() {
        use std::os::unix::fs::PermissionsExt;

        let dir = tempfile::TempDir::new().unwrap();
        let readable = dir.path().join("pkg.tar.zst");
        fs::write(&readable, vec![1u8; 8192]).unwrap();
        let expected = (fs::symlink_metadata(&readable).unwrap().blocks() as i64) * 512;
        assert!(expected > 0);

        let locked = dir.path().join("download-locked");
        fs::create_dir_all(&locked).unwrap();
        fs::write(locked.join("partial"), vec![2u8; 4096]).unwrap();
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o000)).unwrap();

        let result = CleanupEstimate::scan(dir.path().to_str().unwrap(), false, None);

        // Restore permissions before TempDir drops.
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o755)).unwrap();

        // When running as root (e.g. inside containers), 0o000 is still readable.
        if unsafe { libc::geteuid() } != 0 {
            assert_eq!(result, CleanupEstimate::Bytes(expected));
        } else {
            assert!(matches!(result, CleanupEstimate::Bytes(b) if b >= expected));
        }
    }
}
