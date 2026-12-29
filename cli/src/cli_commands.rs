// Watch, logs, clean, test-alert, and config subcommand handlers live in `cli/src/cli_ops.rs`.
use std::collections::HashMap;

use chrono::{Duration, Local, Utc};
use serde::Serialize;

use crate::alerts::AlertEvaluator;
use crate::attribution::{AttributionScanner, AttributionScope};
use crate::cli::DaemonAction;
use crate::config::{WatchKind, WatchedDirectory};
use crate::daemon;
use crate::format::{self, pad_right};
use crate::history::DiskhoundEvent;
use crate::metrics::DiskMetrics;
use crate::paths::DiskhoundPaths;
use crate::watchdog::WatchdogService;

pub use crate::cli_ops::{run_clean, run_config, run_logs, run_skill, run_test_alert, run_watch};

pub(crate) fn print_json<T: Serialize>(value: &T) -> Result<(), String> {
    let text = serde_json::to_string_pretty(value).map_err(|e| e.to_string())?;
    println!("{text}");
    Ok(())
}

pub fn run_status(service: &WatchdogService, json: bool) -> Result<(), String> {
    let config = service
        .config_store
        .try_load_config()
        .map_err(|e| e.to_string())?;
    let snap = DiskMetrics::sample(&config.volume_path, false).map_err(|e| e.to_string())?;
    let level = AlertEvaluator::classify(
        snap.hard_available_gb(),
        config.warning_gb,
        config.critical_gb,
    );
    let watched = service.allowed_watched_directories(&config, None);
    let deltas = service.current_deltas(&watched);

    if json {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct StatusPayload<'a> {
            level: crate::alerts::DiskAlertLevel,
            snapshot: &'a crate::metrics::DiskSnapshot,
            #[serde(rename = "warningGB")]
            warning_gb: f64,
            #[serde(rename = "criticalGB")]
            critical_gb: f64,
            watched_directories: &'a [crate::scanner::DirectoryDelta],
        }
        return print_json(&StatusPayload {
            level,
            snapshot: &snap,
            warning_gb: config.warning_gb,
            critical_gb: config.critical_gb,
            watched_directories: &deltas,
        });
    }

    println!(
        "diskhound [{}] — {}",
        level.as_str().to_uppercase(),
        snap.volume_path
    );
    println!(
        "  Hard Available : {}  (warn < {} GB, crit < {} GB)",
        format::human(snap.hard_available_bytes),
        config.warning_gb,
        config.critical_gb
    );
    println!("  APFS Purgeable : {}", format::human(snap.purgeable_bytes));
    println!(
        "  VM Swap        : {} used / {} total",
        format::human(snap.vm_swap_used_bytes),
        format::human(snap.vm_swap_total_bytes)
    );
    println!("  APFS Snapshots : {}", snap.apfs_snapshot_count);
    println!(
        "  Total Capacity : {} ({:.1}% used)",
        format::human(snap.total_bytes),
        snap.used_percentage()
    );

    if deltas.is_empty() {
        println!("\nNo directory history yet. Run `diskhound scan` to capture a baseline.");
    } else {
        let by_path: HashMap<&str, &WatchedDirectory> = config
            .watched_directories
            .iter()
            .map(|d| (d.path.as_str(), d))
            .collect();
        println!("\nWatched Directories (sorted by 24h growth / size):");
        for d in deltas.iter().filter(|d| d.exists).take(12) {
            let size_col = pad_right(&format::human(d.current_bytes), 10);
            let delta_str = if d.has_baseline {
                format::signed_delta(d.delta24h_bytes)
            } else {
                "—".to_string()
            };
            let delta_col = pad_right(&delta_str, 12);
            let meta = by_path.get(d.path.as_str());
            let over_warn = meta
                .and_then(|m| m.warn_mb)
                .map(|mb| d.current_bytes >= mb * 1_000_000)
                .unwrap_or(false);
            let kind_tag = if meta.map(|m| m.kind) == Some(WatchKind::Log) {
                " [log]"
            } else {
                ""
            };
            let warn_tag = if over_warn { " [WARN]" } else { "" };
            println!(
                "  {size_col}  {delta_col}  {} ({}){kind_tag}{warn_tag}",
                d.label, d.path
            );
        }
    }
    Ok(())
}

pub fn run_scan(service: &WatchdogService, json: bool) -> Result<(), String> {
    let sock_path = service.config_store.paths.daemon_sock();
    if sock_path.exists() {
        if let Ok(line) = daemon::send_socket_command_with_timeout(
            &sock_path,
            r#"{"cmd":"scan"}"#,
            std::time::Duration::from_secs(60),
        ) {
            if let Ok(val) = serde_json::from_str::<serde_json::Value>(&line) {
                if val.get("ok").and_then(|v| v.as_bool()) == Some(true) {
                    #[derive(serde::Deserialize, Serialize)]
                    #[serde(rename_all = "camelCase")]
                    struct DaemonScanPayload {
                        level: crate::alerts::DiskAlertLevel,
                        snapshot: crate::metrics::DiskSnapshot,
                        directory_count: usize,
                        spike_event: Option<DiskhoundEvent>,
                    }
                    if let Ok(payload) = serde_json::from_value::<DaemonScanPayload>(val) {
                        if json {
                            return print_json(&payload);
                        }
                        println!("Scan complete [{}]", payload.level.as_str().to_uppercase());
                        println!(
                            "  Hard Available : {}",
                            format::human(payload.snapshot.hard_available_bytes)
                        );
                        println!(
                            "  APFS Purgeable : {}",
                            format::human(payload.snapshot.purgeable_bytes)
                        );
                        println!(
                            "  VM Swap        : {} / {}",
                            format::human(payload.snapshot.vm_swap_used_bytes),
                            format::human(payload.snapshot.vm_swap_total_bytes)
                        );
                        println!(
                            "  Directories    : {} existing scanned",
                            payload.directory_count
                        );
                        if let Some(spike) = &payload.spike_event {
                            println!("  Spike Detected : {} — {}", spike.title, spike.summary);
                        }
                        return Ok(());
                    }
                }
            }
        }
    }

    let result = service
        .perform_tick(true, true)
        .map_err(|e| e.to_string())?;
    let existing_count = result.directory_deltas.iter().filter(|d| d.exists).count();

    if json {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct ScanPayload<'a> {
            level: crate::alerts::DiskAlertLevel,
            snapshot: &'a crate::metrics::DiskSnapshot,
            directory_count: usize,
            spike_event: &'a Option<DiskhoundEvent>,
        }
        return print_json(&ScanPayload {
            level: result.level,
            snapshot: &result.snapshot,
            directory_count: existing_count,
            spike_event: &result.spike_event,
        });
    }

    println!("Scan complete [{}]", result.level.as_str().to_uppercase());
    println!(
        "  Hard Available : {}",
        format::human(result.snapshot.hard_available_bytes)
    );
    println!(
        "  APFS Purgeable : {}",
        format::human(result.snapshot.purgeable_bytes)
    );
    println!(
        "  VM Swap        : {} / {}",
        format::human(result.snapshot.vm_swap_used_bytes),
        format::human(result.snapshot.vm_swap_total_bytes)
    );
    println!("  Directories    : {existing_count} existing scanned");
    if let Some(spike) = &result.spike_event {
        println!("  Spike Detected : {} — {}", spike.title, spike.summary);
    }
    if result.alert_decision.should_fire {
        let status = if result.alert_outcome.as_ref().map(|o| o.delivered) == Some(true) {
            "delivered"
        } else {
            "not delivered"
        };
        println!(
            "  Alert          : fired ({}) — {status}",
            result.alert_decision.reason
        );
        if let Some(outcome) = &result.alert_outcome {
            if !outcome.errors.is_empty() {
                println!("  Alert Errors   : {}", outcome.errors.join("; "));
            }
        }
    }
    Ok(())
}

pub fn run_history(service: &WatchdogService, hours: f64, json: bool) -> Result<(), String> {
    let since = Utc::now() - Duration::seconds((hours * 3600.0).round() as i64);
    let samples = service
        .history_store
        .fetch_disk_samples(since)
        .map_err(|e| e.to_string())?;
    if json {
        return print_json(&samples);
    }
    if samples.is_empty() {
        println!(
            "No disk samples in the last {hours}h. Run `diskhound scan` or start `diskhound daemon`."
        );
        return Ok(());
    }

    let values: Vec<f64> = samples.iter().map(|s| s.hard_available_gb()).collect();
    let min_val = values.iter().copied().fold(f64::INFINITY, f64::min);
    let max_val = values.iter().copied().fold(f64::NEG_INFINITY, f64::max);
    let first_val = values.first().copied().unwrap_or(0.0);
    let last_val = values.last().copied().unwrap_or(0.0);
    let diff = last_val - first_val;

    println!(
        "Headroom trajectory (last {hours:.0}h, {} samples):",
        samples.len()
    );
    println!("  Current : {last_val:.2} GB  (change: {diff:+.2} GB)");
    println!("  Range   : min {min_val:.2} GB — max {max_val:.2} GB");
    if let Some(latest) = samples.last() {
        if latest.vm_swap_total_bytes > 0 {
            println!(
                "  VM Swap : {} / {}",
                format::human(latest.vm_swap_used_bytes),
                format::human(latest.vm_swap_total_bytes)
            );
        }
    }
    println!("  Spark   : {}", format::render_sparkline(&values, 48));
    Ok(())
}

pub fn run_diagnose(
    service: &WatchdogService,
    hours: f64,
    scope_arg: &str,
    full_home: bool,
    json: bool,
) -> Result<(), String> {
    let scope = if full_home || scope_arg == "full" || scope_arg == "full-home" {
        AttributionScope::FullHome
    } else if scope_arg == "safe" {
        AttributionScope::Safe
    } else {
        return Err(format!(
            "invalid scope '{scope_arg}' (expected safe or full)"
        ));
    };

    let config = service
        .config_store
        .try_load_config()
        .map_err(|e| e.to_string())?;
    let snapshot = DiskMetrics::sample(&config.volume_path, true).map_err(|e| e.to_string())?;
    let access = service.config_store.load_directory_access();
    let extra_roots: Vec<String> = service
        .allowed_watched_directories(&config, None)
        .into_iter()
        .map(|d| d.path)
        .collect();
    let report = AttributionScanner::diagnose_with_access(
        hours,
        scope,
        &extra_roots,
        Some(&service.history_store),
        Some(snapshot),
        &config.volume_path,
        Utc::now(),
        Some(&access),
    );

    if json {
        return print_json(&report);
    }

    println!(
        "diskhound diagnose (last {hours:.1}h, scope: {})",
        scope.as_str()
    );
    if let Some(delta) = report.headroom_delta_bytes {
        println!(
            "  Hard Available : {}  (change: {})",
            format::human(report.current_hard_available_bytes),
            format::signed_delta(delta)
        );
    } else {
        println!(
            "  Hard Available : {}",
            format::human(report.current_hard_available_bytes)
        );
    }
    if let Some(s_delta) = report.vm_swap_delta_bytes {
        println!(
            "  VM Swap        : {} used / {} total  (change: {})",
            format::human(report.vm_swap_used_bytes),
            format::human(report.vm_swap_total_bytes),
            format::signed_delta(s_delta)
        );
    } else {
        println!(
            "  VM Swap        : {} used / {} total",
            format::human(report.vm_swap_used_bytes),
            format::human(report.vm_swap_total_bytes)
        );
    }
    println!("  APFS Snapshots : {}", report.apfs_snapshot_count);
    println!(
        "  Attributed     : {} across {} root(s)",
        format::human(report.total_attributed_bytes),
        report.scanned_roots.len()
    );

    if !report.top_buckets.is_empty() {
        println!("\nTop Recent Growth Buckets:");
        for b in &report.top_buckets {
            let sz = pad_right(&format::human(b.bytes), 10);
            let cnt = pad_right(&format!("({} files)", b.file_count), 14);
            println!("  {sz}  {cnt}  {}", b.path);
        }
    }
    if !report.top_files.is_empty() {
        println!("\nTop Recently Modified Large Files:");
        for f in report.top_files.iter().take(10) {
            let sz = pad_right(&format::human(f.bytes), 10);
            let local_ts = f.modified_at.with_timezone(&Local).format("%m-%d %H:%M");
            println!("  {sz}  {local_ts}  {}", f.path);
        }
    }
    Ok(())
}

pub fn run_daemon(
    paths: DiskhoundPaths,
    action: Option<DaemonAction>,
    json: bool,
) -> Result<(), daemon::DaemonError> {
    match action.unwrap_or(DaemonAction::Run { parent_pid: None }) {
        DaemonAction::Run { parent_pid } => daemon::run_daemon(paths, parent_pid),
        DaemonAction::Status => {
            let st = daemon::daemon_status(&paths);
            if json {
                return print_json(&st)
                    .map_err(|e| daemon::DaemonError::Io(std::io::Error::other(e)));
            }
            println!(
                "Daemon       : {}",
                if st.running { "running" } else { "stopped" }
            );
            if let Some(pid) = st.pid {
                println!("PID          : {pid}");
            }
            println!("Lock file    : {}", st.lock_path);
            println!("Socket       : {}", st.socket_path);
            println!("Socket Ready : {}", st.socket_responsive);
            if let Some(remote) = &st.remote {
                println!(
                    "Remote Relay : {}",
                    if remote.connected {
                        "connected"
                    } else {
                        "disconnected"
                    }
                );
                if let Some(dev_id) = &remote.device_id {
                    println!("Device ID    : {dev_id}");
                }
                if let Some(err) = &remote.last_error {
                    println!("Remote Error : {err}");
                }
            }
            Ok(())
        }
    }
}
