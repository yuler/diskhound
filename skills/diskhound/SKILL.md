---
name: diskhound
description: Monitor macOS disk headroom, diagnose sudden disk drops (including VM Swap and APFS snapshots), manage watch folders and key logs, and run safe cleanup recipes via the `diskhound` CLI.
---

# Diskhound Skill

Use the `diskhound` CLI (prefer `--json` when parsing output) to investigate macOS disk usage, manage watched folders/logs, and safely reclaim space.

## Common Workflows

### 1. Check current headroom, VM Swap, and watched directories

```bash
diskhound status --json
diskhound history --hours 24 --json
```

Always inspect `vmSwapTotalBytes` / `vmSwapUsedBytes` and `apfsSnapshotCount` before attributing a drop to user files.

### 2. Diagnose "where did my disk space go?"

```bash
diskhound diagnose --hours 24 --json
```

By default this scans TCC-safe hot roots (`~/Library/Caches`, `~/Library/Logs`, `~/Library/Developer`, `~/.local`, `~/.cache`, `~/.codex`, `~/.cursor`, `~/Projects`, `$TMPDIR`, plus watched folders). Add `--full-home` when the user wants a full `~` scan.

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

### 5. Preview and run cleanup recipes (require user confirmation)

```bash
diskhound clean --json
diskhound clean --dry-run <recipe-id>
# Only execute after explicit user confirmation:
diskhound clean --run <recipe-id>
```
