# diskhound

Diskhound monitors free space on macOS, charts changes over time and runs individual cleanup recipes.

## Repository Layout

```text
diskhound/
├── cli/            # Rust cross-platform core engine, CLI, and background daemon (`diskhound`)
├── spec/           # Cross-language JSON & E2EE crypto test vectors
├── plugins/omarchy/# Omarchy Shell (Quickshell) topbar widget, panel, and systemd user service
├── macos/          # SwiftPM package (DiskhoundCore, DiskhoundApp)
├── shared/         # Multiplatform SwiftPM (DiskhoundSync: E2EE crypto, DTOs, pairing URI)
├── relay/          # Hono E2EE relay (Cloudflare Workers + D1/DO, Bun/Docker self-host)
├── ios/            # SwiftUI iOS 17+ companion app, NSE, and WidgetKit (XcodeGen)
├── website/        # Static website (served & built with Bun)
├── scripts/        # All build, install, asset sync, menu, and release scripts
│   └── lib/ui.sh   # Shared gum UI helpers with plain-text fallback
├── design/         # Source icon & brand assets
└── mise.toml       # Toolchain (bun, gum, system swift) and workspace tasks
```

## Documentation

- [macOS Guide](docs/experience.md) — permissions, keyboard shortcuts, and CLI behavior
- [iOS Companion & E2EE Relay Design](docs/ios-remote-design.md) — architecture, cryptography, and protocol
- [Self-Hosting the Relay](docs/self-hosting-relay.md) — Docker Compose, Bun, Cloudflare Workers, and iOS signing checklist
- [Releasing Diskhound](docs/releasing.md) — macOS notarization, Sparkle updates, and release recovery

## Features

- **Strict APFS Hard-Available Redline**: Alerts on real non-purgeable available space (what triggers `ENOSPC` for GitHub Runners and CLI tools) while separately displaying APFS purgeable space.
- **Menu Bar + Dashboard App (`Diskhound.app`)**: Live remaining headroom in the menu bar, 24h / 7d / 30d trajectory chart (Swift Charts), watched directory 24h growth leaderboard, and explicit cleanup playbooks.
- **Companion CLI (`diskhound`)**: Check status, sparkline history, scan, test alerts, and run cleanup recipes over SSH.
- **Pluggable Alert Hooks (No Hardcoded Third-Party Channels)**:
  - **Command Hook**: Executes any shell command with `DISKHOUND_*` env vars + full JSON payload on `stdin` (ideal for plugging into your own `beep` CLI).
  - **Webhook**: Optional HTTP POST JSON endpoint.
- **Plain-Text Config & Recipes + Local SQLite History**:
  - `~/.config/diskhound/config.toml`
  - `~/.config/diskhound/cleanup.toml`
  - `~/Library/Application Support/diskhound/history.db` (auto-pruned at 90 days)

## Watched folders

Diskhound starts with Downloads, Trash, Desktop and Movies. Use **Settings → Folders** to grant access, skip a folder or add your own. Skipped folders stay out of app scans. Existing custom folder lists are preserved. See the [macOS guide](docs/experience.md) for permissions, keyboard shortcuts and CLI behavior.

## Quick Start (with mise)

```bash
mise install            # Installs pinned bun & gum (uses Xcode/CLT system swift)
mise tasks              # List all tasks
mise run menu           # Interactive task picker (gum)
```

### Common Tasks

| Task                           | Description                                                                                                       |
| ------------------------------ | ----------------------------------------------------------------------------------------------------------------- |
| `mise run macos:dev`           | Build debug `Diskhound Dev.app` in `macos/.build/` (`.dev` bundle ID, `-dev` data dir) and launch it              |
| `mise run macos:build`         | Build macOS app and CLI (release)                                                                                 |
| `mise run macos:build:debug`   | Build macOS app and CLI (debug)                                                                                   |
| `mise run macos:test`          | Run macOS SwiftPM tests                                                                                           |
| `mise run macos:clean`         | Remove `macos/.build` and `macos/dist`                                                                            |
| `mise run macos:install`       | Build local release `Diskhound Dev.app` (Canary) and install to `/Applications/Diskhound Dev.app`                 |
| `mise run macos:install:prod`  | Download latest signed production `Diskhound.app` from GitHub Releases and install to `/Applications/Diskhound.app` |
| `mise run macos:cli -- status` | Run the `diskhound` CLI with arguments                                                                            |
| `mise run cli:install`         | Build local `diskhound` CLI (debug; `-- --release` for release) and symlink `~/.local/bin/diskhound`              |
| `mise run cli:install:prod`    | Download/cache production `diskhound` CLI from GitHub Releases and symlink `~/.local/bin/diskhound`               |
| `mise run cli:status`          | Show whether `~/.local/bin/diskhound` points to `local` or `prod`                                                 |
| `mise run omarchy:install`     | Symlink `plugins/omarchy/`, enable bar widget, and install/start `systemd --user` daemon                          |
| `mise run omarchy:status`      | Show Omarchy plugin, CLI, and `systemd --user` daemon status                                                      |
| `mise run omarchy:uninstall`   | Remove Omarchy plugin symlink and stop/disable `systemd --user` daemon                                            |
| `mise run omarchy:check`       | Validate Omarchy plugin manifest, i18n JSON, `daemon_bridge.py`, and QML lint                                     |
| `mise run shared:test`         | Run `shared/` (`DiskhoundSync`) SwiftPM unit tests                                                                |
| `mise run relay:dev`           | Start the local Bun E2EE relay server (`http://localhost:8787`)                                                   |
| `mise run relay:test`          | Run `relay/` Bun test suite                                                                                       |
| `mise run relay:typecheck`     | Typecheck `relay/` TypeScript sources                                                                             |
| `mise run ios:generate`        | Generate `ios/DiskhoundIOS.xcodeproj` via XcodeGen                                                                |
| `mise run website:dev`         | Start the website dev server (`http://localhost:4321`)                                                            |
| `mise run website:build`       | Build the website into `website/dist`                                                                             |
| `mise run website:clean`       | Remove `website/dist`                                                                                             |
| `mise run check`               | Run Swift tests, shell syntax checks, and release script unit tests                                               |

You can also run `./scripts/macos-install.sh` directly without `mise`.

## CLI Usage

```bash
diskhound status                  # Current APFS headroom & top watched directories
diskhound scan                    # Force headroom + directory scan now
diskhound history --hours 24      # Terminal sparkline trajectory
diskhound clean                   # List cleanup recipes with estimated reclaimable space
diskhound clean --run homebrew-cache
diskhound test-alert              # Verify your Command Hook / Webhook
diskhound pair --init             # Create an E2EE Vault and print QR code + pairing URI
diskhound pair "<uri>"            # Join an existing E2EE Vault from a headless Mac
diskhound remote status           # Inspect remote relay sync and allowlisted cleanup status
diskhound config                  # Show config & DB paths
```

## Wiring into `beep`

Edit `~/.config/diskhound/config.toml` (or set it in **Diskhound → Settings → Alerts → Channels**):

```toml
[alerts]
cooldown_minutes = 30
local_notifications = true
command = "beep send --title \"$DISKHOUND_TITLE\" \"$DISKHOUND_BODY\""
webhook_url = ""
```

Available environment variables in `command`:
- `DISKHOUND_EVENT` (`alert` | `recovery` | `test`)
- `DISKHOUND_LEVEL` (`ok` | `warning` | `critical`)
- `DISKHOUND_TITLE`
- `DISKHOUND_BODY`
- `DISKHOUND_HOST`
- `DISKHOUND_VOLUME`
- `DISKHOUND_AVAILABLE_GB`
- `DISKHOUND_PURGEABLE_GB`

Full structured JSON is also passed on `stdin`.
