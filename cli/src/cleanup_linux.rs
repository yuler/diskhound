// Linux built-in cleanup size estimators and tool availability checks.
use std::env;
use std::process::Command;

use crate::cleanup::{CleanupEstimate, CleanupExecutor};
use crate::config::CleanupRecipe;
use crate::paths::{expand_tilde, real_home_dir};

/// Measures reclaimable bytes for Linux built-in cleanup recipes.
/// Returns `Some(estimate)` if this recipe ID is handled here, or `None` to fall back.
pub fn measure_linux_builtin(recipe: &CleanupRecipe) -> Option<CleanupEstimate> {
    match recipe.id.as_str() {
        "pacman-cache" => {
            if recipe.command.contains("paccache") {
                if let Some(output) = run_quiet("paccache", &["-dk2"]) {
                    let parsed = parse_paccache_summary(&output);
                    if parsed != CleanupEstimate::Unknown {
                        return Some(parsed);
                    }
                }
            }
            Some(CleanupEstimate::scan("/var/cache/pacman/pkg", false, None))
        }
        "yay-cache" | "paru-cache" | "bun-cache-clean" | "pip-cache-purge" => {
            let path = recipe.target_paths.first()?;
            Some(CleanupEstimate::scan(&expand_tilde(path), false, None))
        }
        "cargo-cache" => {
            if recipe.target_paths.is_empty() {
                return Some(CleanupEstimate::Unknown);
            }
            let mut total: i64 = 0;
            for path in &recipe.target_paths {
                match CleanupEstimate::scan(&expand_tilde(path), true, None) {
                    CleanupEstimate::Bytes(b) => total = total.saturating_add(b),
                    CleanupEstimate::Unknown => return Some(CleanupEstimate::Unknown),
                }
            }
            Some(CleanupEstimate::Bytes(total))
        }
        "journald-vacuum" => {
            if let Some(output) = run_quiet("journalctl", &["--disk-usage"]) {
                let parsed = parse_journalctl_usage(&output);
                if parsed != CleanupEstimate::Unknown {
                    return Some(parsed);
                }
            }
            Some(CleanupEstimate::scan("/var/log/journal", false, None))
        }
        #[cfg(not(target_os = "macos"))]
        "docker-prune" => {
            if let Some(output) =
                run_quiet("docker", &["system", "df", "--format", "{{.Reclaimable}}"])
            {
                return Some(parse_docker_reclaimable(&output));
            }
            Some(CleanupEstimate::Unknown)
        }
        _ => None,
    }
}

/// Returns true if a recipe's underlying tool is available on this host.
/// Custom (non-built-in) recipes are always considered available.
pub fn is_recipe_tool_available(recipe: &CleanupRecipe) -> bool {
    if !recipe.is_built_in_default() {
        return true;
    }
    #[cfg(target_os = "macos")]
    {
        let _ = recipe;
        true
    }
    #[cfg(not(target_os = "macos"))]
    {
        use crate::presets::command_exists;
        match recipe.id.as_str() {
            "pacman-cache" => command_exists("paccache") || command_exists("pacman"),
            "yay-cache" => command_exists("yay"),
            "paru-cache" => command_exists("paru"),
            "journald-vacuum" => command_exists("journalctl"),
            "cargo-cache" => command_exists("cargo"),
            "npm-cache-clean" => command_exists("npm"),
            "bun-cache-clean" => command_exists("bun"),
            "pip-cache-purge" => command_exists("pip") || command_exists("pip3"),
            "docker-prune" => command_exists("docker"),
            _ => true,
        }
    }
}

fn run_quiet(bin: &str, args: &[&str]) -> Option<String> {
    let existing = env::var("PATH").unwrap_or_default();
    let enriched = CleanupExecutor::enriched_path(&existing, &real_home_dir());
    let out = Command::new(bin)
        .args(args)
        .env("PATH", enriched)
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let stdout = String::from_utf8_lossy(&out.stdout);
    let stderr = String::from_utf8_lossy(&out.stderr);
    Some(format!("{stdout}\n{stderr}"))
}

/// Parses `paccache -dk2` output, e.g.:
/// - `==> no candidate packages found for pruning`
/// - `==> finished dry run: 14 candidates (disk space saved: 1.23 GiB)`
pub fn parse_paccache_summary(output: &str) -> CleanupEstimate {
    if output.contains("no candidate packages found") {
        return CleanupEstimate::Bytes(0);
    }
    let marker = "disk space saved:";
    let Some(idx) = output.find(marker) else {
        return CleanupEstimate::Unknown;
    };
    let rest = output[idx + marker.len()..].trim();
    let end = rest.find(')').unwrap_or(rest.len());
    parse_human_size(&rest[..end])
}

/// Parses `journalctl --disk-usage` output, e.g.:
/// `Archived and active journals take up 3.8G in the file system.`
pub fn parse_journalctl_usage(output: &str) -> CleanupEstimate {
    let marker = "take up ";
    let Some(idx) = output.find(marker) else {
        return CleanupEstimate::Unknown;
    };
    let rest = output[idx + marker.len()..].trim();
    let token = rest.split_whitespace().next().unwrap_or("");
    parse_human_size(token)
}

/// Parses `docker system df --format '{{.Reclaimable}}'` lines, e.g.:
/// `11.08GB (28%)` / `178MB (99%)` / `23.62GB` / `0B`
pub fn parse_docker_reclaimable(output: &str) -> CleanupEstimate {
    let mut total: i64 = 0;
    let mut parsed_any = false;
    for line in output.lines() {
        let token = line.split_whitespace().next().unwrap_or("").trim();
        if token.is_empty() {
            continue;
        }
        match parse_human_size(token) {
            CleanupEstimate::Bytes(b) => {
                total = total.saturating_add(b);
                parsed_any = true;
            }
            CleanupEstimate::Unknown => return CleanupEstimate::Unknown,
        }
    }
    if parsed_any {
        CleanupEstimate::Bytes(total)
    } else {
        CleanupEstimate::Unknown
    }
}

/// Parses human-readable byte sizes such as `1.23 GiB`, `3.8G`, `178MB`, `11.08GB`, `512 kB`, `0B`.
pub fn parse_human_size(raw: &str) -> CleanupEstimate {
    let s = raw.trim();
    if s.is_empty() {
        return CleanupEstimate::Unknown;
    }
    let num_end = s
        .find(|c: char| !(c.is_ascii_digit() || c == '.'))
        .unwrap_or(s.len());
    let Ok(value) = s[..num_end].trim().parse::<f64>() else {
        return CleanupEstimate::Unknown;
    };
    if !value.is_finite() || value < 0.0 {
        return CleanupEstimate::Unknown;
    }
    let unit = s[num_end..].trim();
    let mult: f64 = match unit {
        "" | "B" | "b" => 1.0,
        "K" | "KiB" | "Ki" => 1024.0,
        "M" | "MiB" | "Mi" => 1024.0_f64.powi(2),
        "G" | "GiB" | "Gi" => 1024.0_f64.powi(3),
        "T" | "TiB" | "Ti" => 1024.0_f64.powi(4),
        "kB" | "KB" => 1000.0,
        "MB" => 1000.0_f64.powi(2),
        "GB" => 1000.0_f64.powi(3),
        "TB" => 1000.0_f64.powi(4),
        _ => return CleanupEstimate::Unknown,
    };
    let scaled = (value * mult).round();
    if !scaled.is_finite() || scaled > i64::MAX as f64 {
        return CleanupEstimate::Unknown;
    }
    CleanupEstimate::Bytes(scaled as i64)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_paccache_outputs() {
        assert_eq!(
            parse_paccache_summary("==> no candidate packages found for pruning\n"),
            CleanupEstimate::Bytes(0)
        );
        assert_eq!(
            parse_paccache_summary(
                "==> finished dry run: 12 candidates (disk space saved: 512 MiB)\n"
            ),
            CleanupEstimate::Bytes(512 * 1024 * 1024)
        );
        assert_eq!(
            parse_paccache_summary("unexpected"),
            CleanupEstimate::Unknown
        );
    }

    #[test]
    fn parses_journalctl_usage() {
        assert_eq!(
            parse_journalctl_usage(
                "Archived and active journals take up 3.8G in the file system.\n"
            ),
            CleanupEstimate::Bytes((3.8 * 1024.0_f64.powi(3)).round() as i64)
        );
        assert_eq!(
            parse_journalctl_usage(
                "Archived and active journals take up 256.0M in the file system."
            ),
            CleanupEstimate::Bytes(256 * 1024 * 1024)
        );
    }

    #[test]
    fn parses_docker_reclaimable() {
        let sample = "11.08GB (28%)\n178MB (99%)\n0B (0%)\n";
        assert_eq!(
            parse_docker_reclaimable(sample),
            CleanupEstimate::Bytes(11_080_000_000 + 178_000_000)
        );
        assert_eq!(parse_docker_reclaimable(""), CleanupEstimate::Unknown);
    }
}
