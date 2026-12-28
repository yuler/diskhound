# Diskhound Omarchy Shell Plugin

Native [Omarchy](https://omarchy.org/) Shell (Quickshell) bar widget and popover panel for `diskhound`. Follows the active Omarchy theme, corners, and language live.

## Prerequisites

- `diskhound` CLI installed on `PATH` (e.g. `~/.local/bin/diskhound` via `mise run cli:install`)
- Python 3 (standard library only, used by `daemon_bridge.py` to subscribe to `daemon.sock` NDJSON events)

## Install

From the repository root:

```bash
mise run cli:install          # Build and link ~/.local/bin/diskhound
mise run omarchy:install      # Symlink plugin, enable bar widget, install & start systemd --user daemon
```

To skip installing the `systemd --user` service:

```bash
./scripts/omarchy-install.sh install --no-systemd
```

Other tasks:

```bash
mise run omarchy:status       # Show plugin symlink, CLI, and systemd daemon status
mise run omarchy:check        # Validate manifest, i18n JSON, daemon_bridge.py, and QML lint
mise run omarchy:uninstall    # Remove plugin symlink and stop/disable systemd --user service
```

## Features

- **Topbar pill**: Shows the Diskhound icon and remaining hard-available headroom (e.g. `42.1 GB`), dynamically colored by alert level (`ok` / `warning` / `critical`). Left-click opens the panel; middle-click triggers an immediate scan.
- **Live daemon streaming**: Subscribes to `daemon.sock` NDJSON events (`tick`, `alert`, `spike`, `config_reloaded`) via `daemon_bridge.py`, with automatic 60-second CLI fallback if the daemon is not running.
- **24h headroom trend chart**: Minimal Canvas area/line chart of 24h `hardAvailableBytes` trajectory with min, max, and 24h delta labels.
- **Watched directories leaderboard**: Top watched directories with current size, 24h growth delta, and `WARN` badge when exceeding `warnMB`.
- **One-click cleanup recipes**: Lists configured cleanup recipes with estimated reclaimable space and a Run button with inline result feedback.

## Systemd User Service

The `systemd/diskhound.service` unit runs `%h/.local/bin/diskhound daemon run` and restarts automatically on failure.

Manual management:

```bash
systemctl --user status diskhound.service
systemctl --user restart diskhound.service
journalctl --user -u diskhound.service -f
```

## Troubleshooting

- **"diskhound CLI not found"**: Run `mise run cli:install` (or set a custom binary path in the widget's `cliPath` setting).
- **Empty 24h chart or directory baseline**: Click **Scan Now** in the panel (or run `diskhound scan`) to capture an initial sample.
- **Daemon shows "stopped"**: Start it with `systemctl --user enable --now diskhound.service` (or run `diskhound daemon run` manually). The widget still works without the daemon by polling the CLI every 60 seconds.
