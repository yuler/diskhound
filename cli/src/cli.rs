use std::sync::Arc;

use clap::{Parser, Subcommand};

use crate::cli_commands;
use crate::cli_remote;
use crate::paths::DiskhoundPaths;
use crate::watchdog::WatchdogService;

pub const BUILD_VERSION: &str = env!("DISKHOUND_BUILD_VERSION");

#[derive(Debug, Parser)]
#[command(
    name = "diskhound",
    about = "Cross-platform disk headroom watchdog, attribution & trajectory tracker",
    version = BUILD_VERSION,
    disable_version_flag = true
)]
pub struct Cli {
    /// Emit machine-readable JSON output
    #[arg(long, global = true)]
    pub json: bool,

    /// Print version
    #[arg(short = 'v', long = "version")]
    pub version: bool,

    #[command(subcommand)]
    pub command: Option<Commands>,
}

#[derive(Debug, Subcommand)]
pub enum Commands {
    /// Current disk headroom, VM swap & watched dirs (default)
    Status,
    /// Sample headroom + watched dirs now
    Scan,
    /// Show headroom trajectory sparkline
    History {
        #[arg(long, default_value_t = 24.0)]
        hours: f64,
    },
    /// Attribute recent disk growth & swap delta
    Diagnose {
        #[arg(long, default_value_t = 24.0)]
        hours: f64,
        /// Scan scope: safe or full (also accepts --full-home)
        #[arg(long, default_value = "safe")]
        scope: String,
        /// Scan the entire home directory
        #[arg(long = "full-home")]
        full_home: bool,
    },
    /// Manage watched folders, key logs, and presets
    Watch {
        #[command(subcommand)]
        action: Option<WatchAction>,
    },
    /// View recorded spike, alert, cleanup, and config events
    Logs {
        #[arg(long = "type")]
        event_type: Option<String>,
        #[arg(long, default_value_t = 168.0)]
        hours: f64,
        #[arg(long, default_value_t = 30)]
        limit: usize,
    },
    /// List, preview, or run cleanup recipes
    Clean {
        #[arg(long = "run")]
        run_id: Option<String>,
        #[arg(long = "dry-run")]
        dry_run_id: Option<String>,
        /// Compute reclaimable space estimates for listed recipes
        #[arg(long)]
        estimate: bool,
        /// Replace cleanup.toml from a JSON array of CleanupRecipe on stdin
        #[arg(long = "save-json")]
        save_json: bool,
    },
    /// Send a test alert through configured hook/webhook
    TestAlert,
    /// Show paths and active settings
    Config {
        /// Save config.toml from a JSON DiskhoundConfig object on stdin
        #[arg(long = "set-json")]
        set_json: bool,
    },
    /// Run or inspect the background watchdog daemon
    Daemon {
        #[command(subcommand)]
        action: Option<DaemonAction>,
    },
    /// Pair with remote E2EE sync relay
    Pair {
        /// Create a new vault and print a pairing URI + QR code
        #[arg(long)]
        init: bool,
        /// Relay server base URL (used with --init)
        #[arg(long = "relay-url", alias = "relay")]
        relay_url: Option<String>,
        /// Optional friendly host name
        #[arg(long)]
        name: Option<String>,
        /// Pairing URI (`diskhound://pair?...`) to join an existing vault
        uri: Option<String>,
    },
    /// Manage remote E2EE sync and paired devices
    Remote {
        #[command(subcommand)]
        action: Option<RemoteAction>,
    },
    /// Install the embedded diskhound Agent Skill
    Skill {
        #[command(subcommand)]
        action: Option<SkillAction>,
    },
    /// Print version
    Version,
}

#[derive(Debug, Subcommand)]
pub enum WatchAction {
    /// List watched directories
    List,
    /// Add or update a watched directory
    Add {
        path: String,
        #[arg(long)]
        label: Option<String>,
        #[arg(long, default_value = "folder")]
        kind: String,
        #[arg(long = "warn-mb")]
        warn_mb: Option<i64>,
    },
    /// Remove a watched directory by path or label
    #[command(alias = "rm")]
    Remove { query: String },
    /// List or apply built-in watch presets
    #[command(alias = "preset")]
    Presets {
        #[command(subcommand)]
        action: Option<PresetAction>,
    },
}

#[derive(Debug, Subcommand)]
pub enum PresetAction {
    /// List available watch presets
    List,
    /// Apply a preset by ID
    Apply { id: String },
}

#[derive(Debug, Subcommand)]
pub enum DaemonAction {
    /// Run the daemon in the foreground
    Run {
        /// Exit cleanly if this parent PID disappears
        #[arg(long = "parent-pid")]
        parent_pid: Option<u32>,
    },
    /// Show whether the daemon is running and socket status
    Status,
}

#[derive(Debug, Subcommand)]
pub enum SkillAction {
    /// Install the diskhound Agent Skill (SKILL.md)
    Install {
        /// Target directory (defaults to ~/.agents/skills/diskhound)
        #[arg(long)]
        target: Option<String>,
    },
}

#[derive(Debug, Subcommand)]
pub enum RemoteAction {
    /// Show remote sync configuration and pairing status
    Status,
    /// Enable remote sync
    Enable,
    /// Disable remote sync
    Disable,
    /// Push an encrypted telemetry snapshot and detail bundle now
    Sync,
    /// List paired devices in the vault
    Devices,
    /// Revoke a paired device by ID
    Revoke { device_id: String },
    /// Allow remote execution of a cleanup recipe
    Allow { recipe_id: String },
    /// Deny remote execution of a cleanup recipe
    Deny { recipe_id: String },
    /// Revoke this host, clear local credentials, and disable remote sync
    Unpair,
    /// Mint a fresh pairing URI for an already-paired vault
    #[command(name = "pair-uri")]
    PairUri,
}

pub fn run() -> i32 {
    let cli = Cli::parse();

    if cli.version || matches!(cli.command, Some(Commands::Version)) {
        println!("diskhound {BUILD_VERSION}");
        return 0;
    }

    let paths = DiskhoundPaths::resolve();

    if let Some(Commands::Daemon { action }) = cli.command {
        return match cli_commands::run_daemon(paths, action, cli.json) {
            Ok(()) => 0,
            Err(crate::daemon::DaemonError::AlreadyRunning { pid, lock_path }) => {
                eprintln!(
                    "error: another diskhound daemon is already running (pid {pid}, lock {lock_path})"
                );
                75
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        };
    }

    let service = match WatchdogService::open(paths) {
        Ok(svc) => Arc::new(svc),
        Err(e) => {
            eprintln!("error: {e}");
            return 1;
        }
    };

    let result = match cli.command.unwrap_or(Commands::Status) {
        Commands::Status => cli_commands::run_status(&service, cli.json),
        Commands::Scan => cli_commands::run_scan(&service, cli.json),
        Commands::History { hours } => cli_commands::run_history(&service, hours, cli.json),
        Commands::Diagnose {
            hours,
            scope,
            full_home,
        } => cli_commands::run_diagnose(&service, hours, &scope, full_home, cli.json),
        Commands::Watch { action } => cli_commands::run_watch(&service, action, cli.json),
        Commands::Logs {
            event_type,
            hours,
            limit,
        } => cli_commands::run_logs(&service, event_type.as_deref(), hours, limit, cli.json),
        Commands::Clean {
            run_id,
            dry_run_id,
            estimate,
            save_json,
        } => cli_commands::run_clean(
            &service,
            run_id.as_deref(),
            dry_run_id.as_deref(),
            estimate,
            save_json,
            cli.json,
        ),
        Commands::TestAlert => cli_commands::run_test_alert(&service, cli.json),
        Commands::Config { set_json } => cli_commands::run_config(&service, set_json, cli.json),
        Commands::Pair {
            init,
            relay_url,
            name,
            uri,
        } => cli_remote::run_pair(service, init, uri, relay_url, name, cli.json),
        Commands::Remote { action } => cli_remote::run_remote(service, action, cli.json),
        Commands::Skill { action } => cli_commands::run_skill(action, cli.json),
        Commands::Daemon { .. } | Commands::Version => Ok(()),
    };

    match result {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("error: {e}");
            1
        }
    }
}
