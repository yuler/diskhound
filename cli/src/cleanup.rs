use std::collections::HashSet;
use std::env;
use std::fs;
use std::path::Path;
use std::process::Command;
use std::time::Instant;

use serde::{Deserialize, Serialize};

use crate::config::CleanupRecipe;
use crate::paths::{expand_tilde, real_home_dir};
use crate::scanner::DirectoryScanner;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CleanupEstimate {
    Unknown,
    Bytes(i64),
}

impl CleanupEstimate {
    pub fn measure(recipe: &CleanupRecipe) -> Self {
        if recipe.target_paths.is_empty() {
            return Self::Unknown;
        }
        let bytes = DirectoryScanner::estimate_paths_bytes(&recipe.target_paths);
        Self::Bytes(bytes)
    }

    pub fn bytes_or_zero(self) -> i64 {
        match self {
            Self::Bytes(b) => b,
            Self::Unknown => 0,
        }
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

        match cmd.output() {
            Ok(out) => CleanupRunResult {
                exit_code: out.status.code().unwrap_or(-1),
                stdout: String::from_utf8_lossy(&out.stdout).into_owned(),
                stderr: String::from_utf8_lossy(&out.stderr).into_owned(),
                duration_seconds: start.elapsed().as_secs_f64(),
            },
            Err(err) => CleanupRunResult {
                exit_code: -1,
                stdout: String::new(),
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
}
