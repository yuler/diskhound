# Diskhound for macOS · Design decisions

Diskhound helps developers answer three questions from the menu bar. How much space is safe to use? What changed? What action can I take? A Mac mini owner should be able to investigate the same machine over SSH. Keep the core local, preserve the CLI and TOML, and use native macOS controls with compact typography and legible charts.

## From notification to explanation (Q1–5, Q14–18, Q22)

The menu bar is the primary entry point. Show hard-available space, a 24-hour change, and one local, deterministic sentence in English or Chinese. Healthy machines stay quiet. On a spike name the largest **observed** contributor and offer Inspect. At critical levels prioritize Review Cleanups. Opening a recommendation selects the same directory or recipe in the dashboard. Never equate purgeable bytes with immediately available space.

Use a collapsible NavigationSplitView with four destinations. Keep Settings in a separate window. Overview contains available space, thresholds, the trend, and the largest changes. The menu always compares 24 hours. In the window, the chart and directory ranking share a range. Scrub for the nearest observation, drag to compare endpoints and clear the selection to reset. Mark warnings, spikes and completed cleanups. Selecting an event reveals its details. Changes outside watched paths remain unexplained. Never attribute a whole-volume change to one command.

Explorer searches names and paths. Provide All, Growing, Large, Cleanable and Issues presets. Additional filters cover 1h/24h/7d/30d, direction, size (100 MB, 1 GB, 10 GB or custom), type, status and cleanup availability. Sort by growth by default, with size, percent and name alternatives. Keep missing paths visible. Show proportional size bars, breadcrumbs, Finder reveal and a toggleable inspector. Drill into one level on demand. New children have current sizes only until monitored. Offer Xcode, Docker, Runner, package caches and project dependencies as developer targets. Avoid background full-disk traversal.

Animate presses and navigation for 120–200 ms, numerical changes and row reordering for 250–400 ms, and recovery for 600–800 ms. Preserve row identity and keyboard focus. A manual scan sweeps the gauge and briefly animates the hound. A spike or recovery changes its expression once. Leave idle and periodic samples quiet. Respect Reduce Motion, VoiceOver, contrast, full keyboard access and text alongside status colors. Keep existing chart hover, Trash tracking and cancellation.

## Analysis, cleanup and activity (Q6–8, Q19–21, Q28–30, Q32)

Proposed initial forecast rule to validate against traces: require a full day of coverage, at least 18 usable hourly intervals, and consistent net loss in each of the last three 8-hour blocks. Use median hourly loss for a rounded time to the configured threshold. Hide nonpositive, stale, unstable or post-cleanup predictions until coverage recovers. Show the basis on inspection. Mark a sudden drop at the existing 500 MiB trigger, coalesce repeats and honor alert cooldown. Compare observed endpoints only. Display sample times, gaps and incomplete coverage. Zero baseline has no percentage. Exclude partial, missing and denied reads from growth and estimates. Offer permission guidance only where needed.

Keep 60-second volume samples and 10-minute directory scans configurable. Publish capacity alerts before directory work. Coalesce scheduled, manual, wake and post-cleanup work, prioritize manual requests and refresh affected paths. Reduce directory work on low power. Quit stops monitoring. Offer login launch. Retain a volume identity in history for future expansion. Keep one active volume now.

Cleanups filters include recommended, safe, caution, custom and recent. Recommend low-risk actions only. Keep editing and TOML access under secondary actions. Separate maintenance such as stopping simulators. Distinguish target size, reclaim estimate and measured volume change. Deduplicate paths, omit unknowns from totals and count omissions. Preview actual commands and impacts including Docker and Runner. Require explicit approval, individual confirmation for risky actions and sequential execution. Stop cancels pending work and requests cancellation of the active command. On error pause the queue and show remaining steps. Refresh capacity even after failure. Show measured before/after in an inline card with duration, exit status and details. Preserve existing explicit CLI behavior.

Activity groups alerts, recoveries, anomalies and cleanup results by day. Filter by time, event, path and outcome. Store 90 days by default, with transactional migrations and pruning. Store recipe identity and redacted metadata, avoid raw command secrets, webhook values and stdout. Routine samples belong in the chart.

## Native commands and preferences (Q9–10, Q31)

| Shortcut       | Scope and behavior                                            |
| -------------- | ------------------------------------------------------------- |
| ⌘,             | Activate or reuse Settings, including from the menu popover   |
| ⌘1 … ⌘4        | Overview, Explorer, Cleanups, Activity                        |
| ⌘R / ⌘F        | Scan or focus search in the relevant view                     |
| ⌘N / ⌘⇧L / ⌘⇧C | New playbook, Activity, copy space summary                    |
| ⌘I / Space     | Toggle inspector or preview selected item in Explorer         |
| ⌘↑ / ⌘↓        | Parent or selected directory                                  |
| ⌘⇧G / ⌘⇧F      | Go to path or reveal in Finder                                |
| ⌘W / ⌘Q / ⌘?   | Close window, quit, help                                      |
| Escape         | Dismiss the frontmost transient UI without destructive action |

Use native menus, scope shortcuts to focused scenes, preserve text editing and handle unsaved changes. No global keys or command palette. Settings groups are General (login, Dock, menu, theme, language), Monitoring (intervals and thresholds), Directories, Notifications (local, command, webhook), Updates, Advanced (TOML, CLI, retention and reset) and About. Confirm reset separately. Preserve unknown config fields and refresh external CLI edits.

See [delivery plan](delivery.md) for distribution and validation. Prototype review should test whether a user can trace a drop to a directory and review a safe cleanup without guessing.
