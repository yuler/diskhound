# Diskhound CLI-Forward Architecture

Diskhound uses a **CLI-forward, cross-platform architecture** centered on a single Rust binary (`diskhound`) under `cli/`. The Rust crate owns all local monitoring, storage, attribution, cleanup, alerting, and daemon responsibilities so that macOS, Linux (including Omarchy), and future clients share one engine and one `--json` / Unix Domain Socket contract.

## Architecture Overview

```mermaid
flowchart LR
    CLI["diskhound CLI & daemon (Rust, cli/)"]
    DB["history.db (SQLite WAL)"]
    CFG["config.toml & cleanup.toml"]
    SOCK["daemon.sock (NDJSON events + RPC)"]
    MAC["macOS App (Thin UI Shell)"]
    OMARCHY["Omarchy / Linux Bar Plugin"]
    RELAY["E2EE Relay (PR 2)"]

    CLI <--> DB
    CLI <--> CFG
    CLI --> SOCK
    MAC <-->|"--json & daemon.sock"| CLI
    OMARCHY <-->|"--json & daemon.sock"| CLI
    CLI <-->|"X25519 + AES-GCM (PR 2)"| RELAY
```

## Core Components

### 1. Rust Core Engine (`cli/`)
- **Metrics (`metrics.rs`)**: Collects volume capacity, strict non-purgeable headroom (`hardAvailableBytes`), VM swap usage, and platform-specific details (Linux `statvfs` + `/proc/meminfo`; macOS `statfs` + `sysctlbyname("vm.swapusage")` + cached `tmutil listlocalsnapshots`).
- **Storage (`history.rs`)**: Thread-safe SQLite store (`PRAGMA journal_mode=WAL`, `PRAGMA busy_timeout=5000`) with 100% backward compatibility with the existing macOS schema (`disk_samples`, `dir_samples`, `event_logs`, indexes, automatic column migrations, and 90-day retention pruning).
- **Scanners (`scanner.rs`, `attribution.rs`)**: Directory size measurement with explicit access status (`available`, `missing`, `denied`, `partial`, `failed`) and recent-write spike attribution across OS-safe roots and watched paths.
- **Cleanup & Alerts (`cleanup.rs`, `alerts.rs`)**: Reclaimable byte estimation, explicit shell execution via `/bin/sh -c` with enriched `PATH`, threshold classification with cooldown & recovery, Command Hook (`DISKHOUND_*` env vars + JSON stdin), and HTTP POST JSON webhooks.
- **Daemon (`daemon.rs`)**: Single-instance background watchdog using an exclusive `flock` on `daemon.lock` (recording PID), mtime-based `config.toml` hot-reload, graceful `SIGINT`/`SIGTERM` shutdown, and a lightweight Unix Domain Socket (`daemon.sock`) that broadcasts NDJSON events (`tick`, `alert`, `spike`, `config_reloaded`) and handles single-line JSON commands (`ping`, `status`, `scan`, `reload`).

### 2. CLI-Forward `--json` Contract
Every subcommand supports the global `--json` flag and outputs stable, camelCase JSON with ISO-8601 timestamps matching the existing macOS Swift CLI contract. UI shells (macOS menu bar app, Omarchy Linux status widget, scripts, and AI agents) consume either one-shot `diskhound <cmd> --json` calls or live NDJSON streams from `daemon.sock`.

### 3. Backward-Compatible Paths & OS Presets

| Path / Asset | Override Env Var        | macOS Default                                 | Linux Default                                              |
| ------------ | ----------------------- | --------------------------------------------- | ---------------------------------------------------------- |
| Config dir   | `DISKHOUND_CONFIG_DIR`  | `~/.config/diskhound`                         | `~/.config/diskhound`                                      |
| Data dir     | `DISKHOUND_DATA_DIR`    | `~/Library/Application Support/diskhound`     | `$XDG_DATA_HOME/diskhound` (or `~/.local/share/diskhound`) |
| Runtime dir  | `DISKHOUND_RUNTIME_DIR` | `~/Library/Application Support/diskhound`     | `$XDG_RUNTIME_DIR/diskhound` (or `/tmp/diskhound-<uid>`)   |
| Config files | —                       | `config.toml`, `cleanup.toml`                 | `config.toml`, `cleanup.toml`                              |
| History DB   | —                       | `<data_dir>/history.db`                       | `<data_dir>/history.db`                                    |
| Daemon files | —                       | `<runtime_dir>/daemon.lock`, `daemon.sock`    | `<runtime_dir>/daemon.lock`, `daemon.sock`                 |

On first run, `diskhound` generates OS-appropriate defaults:
- **macOS**: Preserves the exact existing macOS watched folders (`~/Downloads`, `~/.Trash`, `~/Desktop`, `~/Movies`) and built-in macOS cleanup recipes.
- **Linux**: Seeds default watched folders (`~/Downloads`, `~/.local/share/Trash`, `~/.cache`, and `/var/log` when readable) and probes installed Linux/Arch tools (`pacman`/`paccache`, `yay`, `paru`, `journalctl`, `docker`, `cargo`, `npm`, `bun`, `pip`) to build relevant cleanup recipes.

## Staged Delivery Roadmap

| PR   | Phase    | Scope                                                                                     |
| ---- | -------- | ----------------------------------------------------------------------------------------- |
| PR 1 | Phase 1A | Extract Rust `cli/` local core, CLI subcommands, `diskhound daemon`, CI, and `mise` tasks |
| PR 2 | Phase 1B | Add E2EE remote sync (`pair`, `remote`), relay client, and shared protocol `spec/`        |
| PR 3 | Phase 2  | Refactor macOS app into a thin UI shell backed by the Rust `diskhound` CLI & daemon       |
| PR 4 | Phase 3  | Add Omarchy / Linux desktop integration plugin consuming `daemon.sock` and `--json`       |
