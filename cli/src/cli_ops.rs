use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};

use chrono::{Duration, Local, Utc};
use serde::Serialize;

use crate::cleanup::{CleanupEstimate, CleanupExecutor};
use crate::cli::{PresetAction, SkillAction, WatchAction};
use crate::cli_commands::print_json;
use crate::config::{WatchKind, WatchedDirectory};
use crate::format::{self, pad_right};
use crate::history::{DiskhoundEvent, EventSeverity, EventType};
use crate::paths::{expand_tilde, real_home_dir};
use crate::presets::WatchPreset;
use crate::watchdog::WatchdogService;

pub fn run_watch(
    service: &WatchdogService,
    action: Option<WatchAction>,
    json: bool,
) -> Result<(), String> {
    match action.unwrap_or(WatchAction::List) {
        WatchAction::List => {
            let cfg = service
                .config_store
                .try_load_config()
                .map_err(|e| e.to_string())?;
            if json {
                return print_json(&cfg.watched_directories);
            }
            if cfg.watched_directories.is_empty() {
                println!("No watched directories configured.");
                return Ok(());
            }
            println!("Watched Directories ({}):", cfg.watched_directories.len());
            for d in &cfg.watched_directories {
                let kind_tag = pad_right(&format!("[{}]", d.kind.as_str()), 9);
                let warn_tag = d.warn_mb.map(|m| format!("warn>{m}MB")).unwrap_or_default();
                let warn_col = pad_right(&warn_tag, 12);
                println!("  {kind_tag} {warn_col} {} — {}", d.label, d.path);
            }
            Ok(())
        }
        WatchAction::Add {
            path,
            label,
            kind,
            warn_mb,
        } => {
            let default_label = Path::new(&expand_tilde(&path))
                .file_name()
                .and_then(|s| s.to_str())
                .unwrap_or(&path)
                .to_string();
            let parsed_kind = WatchKind::parse(&kind)
                .ok_or_else(|| format!("invalid watch kind '{kind}' (expected folder or log)"))?;
            let entry = WatchedDirectory {
                label: label.unwrap_or(default_label),
                path,
                kind: parsed_kind,
                warn_mb,
            };
            let (_, added) = service
                .config_store
                .add_watched_directory(entry.clone())
                .map_err(|e| e.to_string())?;
            let _ = service.history_store.record_event(&DiskhoundEvent::new(
                EventType::Config,
                EventSeverity::Info,
                if added {
                    format!("Added watch target: {}", entry.label)
                } else {
                    format!("Updated watch target: {}", entry.label)
                },
                format!("{} [{}]", entry.path, entry.kind.as_str()),
                "{}",
            ));
            if json {
                #[derive(Serialize)]
                struct AddResp {
                    added: bool,
                    entry: WatchedDirectory,
                }
                return print_json(&AddResp { added, entry });
            }
            println!(
                "{} [{}] {} ({})",
                if added { "Added" } else { "Updated" },
                entry.kind.as_str(),
                entry.label,
                entry.path
            );
            Ok(())
        }
        WatchAction::Remove { query } => {
            let (_, removed) = service
                .config_store
                .remove_watched_directory(&query)
                .map_err(|e| e.to_string())?;
            if !removed.is_empty() {
                let summary = removed
                    .iter()
                    .map(|r| format!("{} ({})", r.label, r.path))
                    .collect::<Vec<_>>()
                    .join(", ");
                let _ = service.history_store.record_event(&DiskhoundEvent::new(
                    EventType::Config,
                    EventSeverity::Info,
                    "Removed watch target(s)",
                    summary,
                    "{}",
                ));
            }
            if json {
                #[derive(Serialize)]
                struct RmResp {
                    removed: Vec<WatchedDirectory>,
                }
                return print_json(&RmResp { removed });
            }
            if removed.is_empty() {
                println!("No watched directory matched: {query}");
            } else {
                for r in &removed {
                    println!("Removed {} ({})", r.label, r.path);
                }
            }
            Ok(())
        }
        WatchAction::Presets { action } => match action.unwrap_or(PresetAction::List) {
            PresetAction::List => {
                let all = WatchPreset::all();
                if json {
                    return print_json(&all);
                }
                println!("Available Watch Presets:");
                for p in &all {
                    let id_col = pad_right(&p.id, 14);
                    println!(
                        "  {id_col} ({} entries)  {} — {}",
                        p.entries.len(),
                        p.name,
                        p.description
                    );
                }
                println!("\nApply a preset with: diskhound watch presets apply <id>");
                Ok(())
            }
            PresetAction::Apply { id } => {
                let Some((_, added)) = service
                    .config_store
                    .apply_watch_preset(&id)
                    .map_err(|e| e.to_string())?
                else {
                    return Err(format!(
                        "unknown preset: {id}. Run `diskhound watch presets list`."
                    ));
                };
                if !added.is_empty() {
                    let _ = service.history_store.record_event(&DiskhoundEvent::new(
                        EventType::Config,
                        EventSeverity::Info,
                        format!("Applied watch preset: {id}"),
                        format!("Added {} target(s)", added.len()),
                        "{}",
                    ));
                }
                if json {
                    #[derive(Serialize)]
                    struct PresetResp {
                        preset: String,
                        added: Vec<WatchedDirectory>,
                    }
                    return print_json(&PresetResp { preset: id, added });
                }
                if added.is_empty() {
                    println!("Preset '{id}' already fully applied.");
                } else {
                    println!("Applied preset '{id}' — added {} target(s):", added.len());
                    for a in &added {
                        println!("  + [{}] {} ({})", a.kind.as_str(), a.label, a.path);
                    }
                }
                Ok(())
            }
        },
    }
}

pub fn run_logs(
    service: &WatchdogService,
    event_type: Option<&str>,
    hours: f64,
    limit: usize,
    json: bool,
) -> Result<(), String> {
    let parsed_type =
        match event_type {
            Some(raw) => Some(EventType::parse(raw).ok_or_else(|| {
                format!("unknown event type '{raw}' (spike|alert|cleanup|config)")
            })?),
            None => None,
        };
    let since = Utc::now() - Duration::seconds((hours * 3600.0).round() as i64);
    let events = service
        .history_store
        .fetch_events(parsed_type, Some(since), limit)
        .map_err(|e| e.to_string())?;
    if json {
        return print_json(&events);
    }
    if events.is_empty() {
        println!("No events recorded in the last {hours:.0}h.");
        return Ok(());
    }
    for e in &events {
        let local_ts = e.timestamp.with_timezone(&Local).format("%m-%d %H:%M");
        let tag = pad_right(
            &format!(
                "[{}/{}]",
                e.event_type.as_str().to_uppercase(),
                e.severity.as_str()
            ),
            18,
        );
        println!("{local_ts}  {tag}  {}", e.title);
        if !e.summary.is_empty() {
            println!("    {}", e.summary);
        }
    }
    Ok(())
}

pub fn run_clean(
    service: &WatchdogService,
    run_id: Option<&str>,
    dry_run_id: Option<&str>,
    estimate: bool,
    save_json: bool,
    json: bool,
) -> Result<(), String> {
    if save_json {
        let mut raw = String::new();
        io::stdin()
            .read_to_string(&mut raw)
            .map_err(|e| format!("failed to read stdin: {e}"))?;
        let parsed: Vec<crate::config::CleanupRecipe> =
            serde_json::from_str(&raw).map_err(|e| format!("invalid cleanup JSON: {e}"))?;
        service
            .config_store
            .save_recipes(&parsed)
            .map_err(|e| e.to_string())?;
        if json {
            return print_json(&parsed);
        }
        println!(
            "Saved {} cleanup recipe(s) to {}.",
            parsed.len(),
            service.config_store.paths.cleanup_file().display()
        );
        return Ok(());
    }

    let recipes = service
        .config_store
        .try_load_recipes()
        .map_err(|e| e.to_string())?;

    if let Some(id) = run_id {
        let recipe = recipes
            .iter()
            .find(|r| r.id == id)
            .ok_or_else(|| format!("Recipe not found: {id}"))?;
        // Stop the recipe's process group if this CLI process is terminated,
        // for example when the macOS app stops a cleanup it launched.
        let canceled = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
        let child_pid = std::sync::Arc::new(std::sync::atomic::AtomicI32::new(0));
        let _ = signal_hook::flag::register(
            signal_hook::consts::SIGTERM,
            std::sync::Arc::clone(&canceled),
        );
        let _ = signal_hook::flag::register(
            signal_hook::consts::SIGINT,
            std::sync::Arc::clone(&canceled),
        );
        let res = CleanupExecutor::run_cancellable(recipe, &canceled, &child_pid);
        service.record_cleanup_event(recipe, &res);
        if json {
            #[derive(Serialize)]
            struct CleanRunPayload<'a> {
                recipe: &'a crate::config::CleanupRecipe,
                result: &'a crate::cleanup::CleanupRunResult,
            }
            return print_json(&CleanRunPayload {
                recipe,
                result: &res,
            });
        }
        println!("Running [{}] {}...", recipe.id, recipe.name);
        println!("  Command: {}", recipe.command);
        if !res.stdout.trim().is_empty() {
            println!("{}", res.stdout);
        }
        if !res.stderr.trim().is_empty() {
            eprintln!("{}", res.stderr);
        }
        println!(
            "Done (exit {}, {:.1}s)",
            res.exit_code, res.duration_seconds
        );
        return Ok(());
    }

    if let Some(id) = dry_run_id {
        let recipe = recipes
            .iter()
            .find(|r| r.id == id)
            .ok_or_else(|| format!("Recipe not found: {id}"))?;
        let est = CleanupEstimate::measure(recipe).bytes();
        if json {
            #[derive(Serialize)]
            #[serde(rename_all = "camelCase")]
            struct DryRunPayload<'a> {
                recipe: &'a crate::config::CleanupRecipe,
                estimated_bytes: Option<i64>,
            }
            return print_json(&DryRunPayload {
                recipe,
                estimated_bytes: est,
            });
        }
        println!(
            "[{}] {} [risk: {}]",
            recipe.id,
            recipe.name,
            recipe.risk.as_str()
        );
        println!("  Description : {}", recipe.description);
        println!("  Command     : {}", recipe.command);
        println!(
            "  Est. Target : {}",
            est.map(format::human)
                .unwrap_or_else(|| "unknown".to_string())
        );
        return Ok(());
    }

    if json {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct RecipeSummary<'a> {
            recipe: &'a crate::config::CleanupRecipe,
            estimated_bytes: Option<i64>,
            available: bool,
        }
        let items: Vec<RecipeSummary> = recipes
            .iter()
            .map(|r| RecipeSummary {
                recipe: r,
                estimated_bytes: if estimate {
                    CleanupEstimate::measure(r).bytes()
                } else {
                    None
                },
                available: crate::cleanup_linux::is_recipe_tool_available(r),
            })
            .collect();
        return print_json(&items);
    }

    println!(
        "Cleanup Config ({}):",
        service.config_store.paths.cleanup_file().display()
    );
    for r in &recipes {
        let est = if estimate {
            CleanupEstimate::measure(r)
                .bytes()
                .map(format::human)
                .unwrap_or_else(|| "unknown".to_string())
        } else {
            "—".to_string()
        };
        let id_col = pad_right(&r.id, 22);
        let risk_col = pad_right(&format!("[{}]", r.risk.as_str()), 10);
        let est_col = pad_right(&est, 10);
        println!("  {id_col} {risk_col} est: {est_col} {}", r.name);
    }
    println!("\nRun a recipe explicitly with: diskhound clean --run <id>");
    Ok(())
}

pub fn run_test_alert(service: &WatchdogService, json: bool) -> Result<(), String> {
    let (payload, outcome) = service.send_test_alert().map_err(|e| e.to_string())?;
    if json {
        #[derive(Serialize)]
        struct TestAlertResp<'a> {
            payload: &'a crate::alerts::AlertPayload,
            delivered: bool,
            errors: &'a [String],
        }
        return print_json(&TestAlertResp {
            payload: &payload,
            delivered: outcome.delivered,
            errors: &outcome.errors,
        });
    }
    println!("Test alert dispatched:");
    println!("  Title     : {}", payload.title);
    println!("  Body      : {}", payload.body);
    println!("  Delivered : {}", outcome.delivered);
    if !outcome.errors.is_empty() {
        println!("  Errors    : {}", outcome.errors.join("; "));
    }
    Ok(())
}

pub fn run_config(service: &WatchdogService, set_json: bool, json: bool) -> Result<(), String> {
    let paths = &service.config_store.paths;
    if set_json {
        let mut raw = String::new();
        io::stdin()
            .read_to_string(&mut raw)
            .map_err(|e| format!("failed to read stdin: {e}"))?;
        let parsed: crate::config::DiskhoundConfig =
            serde_json::from_str(&raw).map_err(|e| format!("invalid config JSON: {e}"))?;
        service
            .config_store
            .save_config(&parsed)
            .map_err(|e| e.to_string())?;
    }
    let cfg = service
        .config_store
        .try_load_config()
        .map_err(|e| e.to_string())?;
    if json {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct ConfigResp<'a> {
            config_file: String,
            cleanup_file: String,
            #[serde(rename = "historyDB")]
            history_db: String,
            runtime_dir: String,
            config: &'a crate::config::DiskhoundConfig,
        }
        return print_json(&ConfigResp {
            config_file: paths.config_file().to_string_lossy().into_owned(),
            cleanup_file: paths.cleanup_file().to_string_lossy().into_owned(),
            history_db: paths.history_db().to_string_lossy().into_owned(),
            runtime_dir: paths.runtime_dir.to_string_lossy().into_owned(),
            config: &cfg,
        });
    }
    println!("Config file  : {}", paths.config_file().display());
    println!("Cleanup file : {}", paths.cleanup_file().display());
    println!("History DB   : {}", paths.history_db().display());
    println!("Runtime dir  : {}", paths.runtime_dir.display());
    println!();
    println!("Volume       : {}", cfg.volume_path);
    println!(
        "Thresholds   : warning < {} GB, critical < {} GB",
        cfg.warning_gb, cfg.critical_gb
    );
    println!(
        "Sampling     : disk every {}s, dirs every {}s",
        cfg.sample_interval_seconds, cfg.directory_scan_interval_seconds
    );
    println!(
        "Attribution  : spike >= {} GB in {}m (cooldown {}m)",
        cfg.spike_drop_gb, cfg.spike_window_minutes, cfg.spike_cooldown_minutes
    );
    println!(
        "Alert Cmd    : {}",
        if cfg.alert_command.is_empty() {
            "(not set)"
        } else {
            &cfg.alert_command
        }
    );
    println!(
        "Alert Webhook: {}",
        if cfg.alert_webhook_url.is_empty() {
            "(not set)"
        } else {
            &cfg.alert_webhook_url
        }
    );
    println!("Watched Dirs : {}", cfg.watched_directories.len());
    Ok(())
}

pub fn run_skill(action: Option<SkillAction>, json: bool) -> Result<(), String> {
    let target = match action.unwrap_or(SkillAction::Install { target: None }) {
        SkillAction::Install { target } => target,
    };
    let target_dir = match target {
        Some(raw) => PathBuf::from(expand_tilde(&raw)),
        None => real_home_dir()
            .join(".agents")
            .join("skills")
            .join("diskhound"),
    };
    fs::create_dir_all(&target_dir).map_err(|e| e.to_string())?;
    let dest = target_dir.join("SKILL.md");
    fs::write(&dest, EMBEDDED_SKILL_MARKDOWN).map_err(|e| e.to_string())?;
    if json {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct SkillResp {
            installed_path: String,
        }
        return print_json(&SkillResp {
            installed_path: dest.to_string_lossy().into_owned(),
        });
    }
    println!("Installed diskhound Agent Skill to: {}", dest.display());
    Ok(())
}

const EMBEDDED_SKILL_MARKDOWN: &str = r#"---
name: diskhound
description: Monitor macOS disk headroom, diagnose sudden disk drops (including VM Swap and APFS snapshots), manage watch folders and key logs, and run safe cleanup recipes via the `diskhound` CLI.
---

# Diskhound Skill

Use the `diskhound` CLI (always prefer `--json` when parsing output) to investigate macOS disk usage, manage watched folders/logs, and safely reclaim space.

## Common Workflows

### 1. Check current headroom, VM Swap, and watched directories
```bash
diskhound status --json
diskhound history --hours 24 --json
```
Always check `vmSwapTotalBytes` / `vmSwapUsedBytes` and `apfsSnapshotCount` before assuming a drop is caused by user files.

### 2. Diagnose "where did my disk space go?"
```bash
diskhound diagnose --hours 24 --json
```
By default this scans TCC-safe hot roots (`~/Library/Caches`, `~/Library/Logs`, `~/Library/Developer`, `~/.local`, `~/.cache`, `~/.codex`, `~/.cursor`, `~/Projects`, `$TMPDIR`, plus watched folders). Pass `--full-home` if the user explicitly wants a full `~` scan.

### 3. Review recorded spike, alert, and cleanup events
```bash
diskhound logs --hours 168 --json
diskhound logs --type spike --json
```

### 4. Configure watch folders, key logs, and presets
```bash
diskhound watch list --json
diskhound watch preset list --json
diskhound watch preset apply ai-agents --json
diskhound watch add ~/Projects/myapp/logs --label "MyApp Logs" --kind log --warn-mb 500 --json
diskhound watch rm "MyApp Logs" --json
```

### 5. Preview and run cleanup recipes (require explicit user confirmation)
```bash
diskhound clean --json
diskhound clean --dry-run <recipe-id>
# Only after user confirms:
diskhound clean --run <recipe-id>
```
"#;
