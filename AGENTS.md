# AGENTS.md

Guidelines for coding agents for this repo

## Rules

### Git & PR Workflow

- **PR-first development**: All development must go through Pull Requests (PRs). Work on dedicated feature/bugfix branches; do not push directly to `main`.
- **Worktree workflow**: When writing code or experimenting with features, always run `git fetch origin main` first and create a new branch in a `git worktree` from `origin/main` (e.g. `git worktree add -b <branch> .worktree/<name> origin/main`; never branch from a potentially stale local `main`). Keep worktrees under `.worktree/` (gitignored) at the repo root, and remove the worktree immediately once the work is done and the PR is opened.
- **Commit & PR title format**: `emoji [scope] The main change` — example: `✨ [core] Adopt shared account slug tenancy for personal and team`. PR title follows the exact same format.
- **No agent trailers**: Do not add agent trailers to commits (`Made-with:`, `Co-Authored-By: Claude`, Cursor, etc.). Message body only when it adds real context.
- **Auto-PR on completion**: Once a feature or bugfix is implemented and verified (checks/tests pass), commit, push the branch, create a PR, and remove the worktree automatically unless the user explicitly says not to.
- **Automated trunk release & versioning**: Merge/push to `main` triggers CI to compute the next semver, publish packages, create the `v*` git tag, and open the GitHub Release. Local package manifests (Node.js, Go, Rust) keep a placeholder version (e.g. `0.0.0`); CI injects the real release version at package time.

### Code & Architecture

- **Simplicity first**: Keep everything from design to code as simple as possible. Avoid speculative over-engineering.
- **File size limit**: Keep each agent-authored file under 5,000 tokens (bytes ÷ 4). Lockfiles and generated code sit outside this limit. Split a file that would cross it by responsibility: one module per concern, helpers and types in a sibling file, and a one-line pointer in the original naming the new path.

### Agent Behavior & Formatting

- **Clarify before assuming**: If something is unclear, ask questions.
- **Restricted skills**: Do not use superpower or other speculative-driven skills unless explicitly declared.
- **Table alignment**: Markdown tables must be auto-aligned (pad columns so pipes line up).

## Repository Layout & Common Commands

- `cli/` — Rust cross-platform core engine, CLI, and background daemon (`diskhound`)
- `spec/` — Cross-language JSON & E2EE crypto test vectors
- `plugins/omarchy/` — Omarchy Shell (Quickshell) topbar widget, popover panel, and `systemd --user` service
- `macos/` — Thin SwiftUI macOS menu bar & dashboard shell (`DiskhoundCore` bridge/DTOs + `DiskhoundApp`)
- `shared/` — Shared Swift E2EE sync library (`DiskhoundSync`, used by `ios/`)
- `website/` — Vite + React static website (`bun`)
- `scripts/` — All build, install, asset sync, menu, and release scripts (`scripts/lib/ui.sh` provides shared `gum` UI helpers)
- `design/` — Source brand/icon assets (`mise run assets:sync`)
- `prototypes/` — Throwaway HTML prototypes (`mise run prototypes`)
- `docs/` — Architecture, UX, and release docs

| Task                          | Purpose                                                                       |
| ----------------------------- | ----------------------------------------------------------------------------- |
| `mise run menu`               | Interactive task picker (`gum`)                                               |
| `mise run macos:dev`          | Build Debug `Diskhound Dev.app` in `macos/.build/` and launch                 |
| `mise run macos:install`      | Build Release `Diskhound Dev.app` (Canary) to `/Applications/Diskhound Dev.app` |
| `mise run macos:install:prod` | Download signed production `Diskhound.app` to `/Applications/Diskhound.app`   |
| `mise run cli:install`        | Build local `diskhound` CLI and symlink `~/.local/bin/diskhound`              |
| `mise run cli:install:prod`   | Download/cache production CLI and symlink `~/.local/bin/diskhound`            |
| `mise run cli:status`         | Show whether `~/.local/bin/diskhound` points to `local` or `prod`             |
| `mise run omarchy:install`    | Link `plugins/omarchy/`, enable widget, and start `systemd --user` daemon     |
| `mise run omarchy:status`     | Show Omarchy plugin, CLI, and `systemd --user` daemon status                  |
| `mise run omarchy:uninstall`  | Remove Omarchy plugin symlink and stop/disable `systemd --user` daemon        |
| `mise run check`              | Run Swift tests, shell syntax checks, and release script unit tests           |

