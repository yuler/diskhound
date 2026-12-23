import Foundation
import DiskhoundCore

enum CLIJSON {
    static func print<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value),
           let str = String(data: data, encoding: .utf8) {
            Swift.print(str)
        }
    }
}

enum CLIFlags {
    static func has(_ args: [String], _ flag: String) -> Bool {
        args.contains(flag)
    }

    static func string(_ args: [String], _ flag: String) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    static func double(_ args: [String], _ flag: String) -> Double? {
        string(args, flag).flatMap(Double.init)
    }

    static func int(_ args: [String], _ flag: String) -> Int? {
        string(args, flag).flatMap(Int.init)
    }
}

enum CLISubcommands {
    static func runDiagnose(service: WatchdogService, args: [String], json: Bool) throws {
        let hours = CLIFlags.double(args, "--hours") ?? 24.0
        let scope: AttributionScope = CLIFlags.has(args, "--full-home") ? .fullHome : .safe
        let config = service.configStore.loadConfig()
        let snapshot = try DiskMetrics.sample(volumePath: config.volumePath, forceSnapshotCheck: true)
        let report = AttributionScanner.diagnose(
            hours: hours,
            scope: scope,
            extraRoots: config.watchedDirectories.map(\.path),
            historyStore: service.historyStore,
            snapshot: snapshot,
            volumePath: config.volumePath
        )

        if json {
            CLIJSON.print(report)
            return
        }

        print("diskhound diagnose (last \(String(format: "%.1f", hours))h, scope: \(scope.rawValue))")
        print("  Hard Available : \(ByteFormatting.human(report.currentHardAvailableBytes))", terminator: "")
        if let delta = report.headroomDeltaBytes {
            print("  (change: \(ByteFormatting.signedDelta(delta)))")
        } else {
            print("")
        }
        print("  VM Swap        : \(ByteFormatting.human(report.vmSwapUsedBytes)) used / \(ByteFormatting.human(report.vmSwapTotalBytes)) total", terminator: "")
        if let sDelta = report.vmSwapDeltaBytes {
            print("  (change: \(ByteFormatting.signedDelta(sDelta)))")
        } else {
            print("")
        }
        print("  APFS Snapshots : \(report.apfsSnapshotCount)")
        print("  Attributed     : \(ByteFormatting.human(report.totalAttributedBytes)) across \(report.scannedRoots.count) root(s)")

        if !report.topBuckets.isEmpty {
            print("\nTop Recent Growth Buckets:")
            for b in report.topBuckets {
                let sz = ByteFormatting.human(b.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)
                let cnt = "(\(b.fileCount) files)".padding(toLength: 14, withPad: " ", startingAt: 0)
                print("  \(sz)  \(cnt)  \(b.path)")
            }
        }
        if !report.topFiles.isEmpty {
            let fmt = DateFormatter()
            fmt.dateFormat = "MM-dd HH:mm"
            print("\nTop Recently Modified Large Files:")
            for f in report.topFiles.prefix(10) {
                let sz = ByteFormatting.human(f.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)
                print("  \(sz)  \(fmt.string(from: f.modifiedAt))  \(f.path)")
            }
        }
    }

    static func runWatch(service: WatchdogService, args: [String], json: Bool) throws {
        let sub = args.first ?? "list"
        let rest = Array(args.dropFirst())

        switch sub {
        case "list":
            let cfg = service.configStore.loadConfig()
            if json {
                CLIJSON.print(cfg.watchedDirectories)
                return
            }
            if cfg.watchedDirectories.isEmpty {
                print("No watched directories configured.")
                return
            }
            print("Watched Directories (\(cfg.watchedDirectories.count)):")
            for d in cfg.watchedDirectories {
                let kindTag = "[\(d.kind.rawValue)]".padding(toLength: 9, withPad: " ", startingAt: 0)
                let warnTag = d.warnMB.map { "warn>\($0)MB" } ?? ""
                let warnCol = warnTag.padding(toLength: 12, withPad: " ", startingAt: 0)
                print("  \(kindTag) \(warnCol) \(d.label) — \(d.path)")
            }

        case "add":
            guard let path = rest.first, !path.hasPrefix("-") else {
                fputs("Usage: diskhound watch add <path> [--label <name>] [--kind folder|log] [--warn-mb <N>]\n", stderr)
                exit(1)
            }
            let defaultLabel = URL(fileURLWithPath: DiskhoundPaths.expandTilde(path)).lastPathComponent
            let label = CLIFlags.string(rest, "--label") ?? defaultLabel
            let kind = CLIFlags.string(rest, "--kind").flatMap(WatchKind.init(rawValue:)) ?? .folder
            let warnMB = CLIFlags.int(rest, "--warn-mb")
            let entry = WatchedDirectory(label: label, path: path, kind: kind, warnMB: warnMB)
            let (_, added) = try service.configStore.addWatchedDirectory(entry)
            _ = try? service.historyStore.recordEvent(DiskhoundEvent(
                type: .config,
                severity: .info,
                title: added ? "Added watch target: \(entry.label)" : "Updated watch target: \(entry.label)",
                summary: "\(entry.path) [\(entry.kind.rawValue)]"
            ))
            if json {
                struct AddResp: Encodable { let added: Bool; let entry: WatchedDirectory }
                CLIJSON.print(AddResp(added: added, entry: entry))
            } else {
                print("\(added ? "Added" : "Updated") [\(entry.kind.rawValue)] \(entry.label) (\(entry.path))")
            }

        case "rm", "remove":
            guard let query = rest.first, !query.hasPrefix("-") else {
                fputs("Usage: diskhound watch rm <path-or-label>\n", stderr)
                exit(1)
            }
            let (_, removed) = try service.configStore.removeWatchedDirectory(matching: query)
            if !removed.isEmpty {
                _ = try? service.historyStore.recordEvent(DiskhoundEvent(
                    type: .config,
                    severity: .info,
                    title: "Removed watch target(s)",
                    summary: removed.map { "\($0.label) (\($0.path))" }.joined(separator: ", ")
                ))
            }
            if json {
                struct RmResp: Encodable { let removed: [WatchedDirectory] }
                CLIJSON.print(RmResp(removed: removed))
            } else if removed.isEmpty {
                print("No watched directory matched: \(query)")
            } else {
                for r in removed { print("Removed \(r.label) (\(r.path))") }
            }

        case "preset":
            let action = rest.first ?? "list"
            if action == "list" {
                if json {
                    CLIJSON.print(WatchPreset.all)
                    return
                }
                print("Available Watch Presets:")
                for p in WatchPreset.all {
                    let idCol = p.id.padding(toLength: 14, withPad: " ", startingAt: 0)
                    print("  \(idCol) (\(p.entries.count) entries)  \(p.name) — \(p.description)")
                }
                print("\nApply a preset with: diskhound watch preset apply <id>")
            } else if action == "apply", rest.count >= 2 {
                let id = rest[1]
                guard let result = try service.configStore.applyWatchPreset(id: id) else {
                    fputs("Unknown preset: \(id). Run `diskhound watch preset list`.\n", stderr)
                    exit(1)
                }
                if !result.added.isEmpty {
                    _ = try? service.historyStore.recordEvent(DiskhoundEvent(
                        type: .config,
                        severity: .info,
                        title: "Applied watch preset: \(id)",
                        summary: "Added \(result.added.count) target(s)"
                    ))
                }
                if json {
                    struct PresetResp: Encodable { let preset: String; let added: [WatchedDirectory] }
                    CLIJSON.print(PresetResp(preset: id, added: result.added))
                } else if result.added.isEmpty {
                    print("Preset '\(id)' already fully applied.")
                } else {
                    print("Applied preset '\(id)' — added \(result.added.count) target(s):")
                    for a in result.added { print("  + [\(a.kind.rawValue)] \(a.label) (\(a.path))") }
                }
            } else {
                fputs("Usage: diskhound watch preset [list | apply <id>]\n", stderr)
                exit(1)
            }

        default:
            fputs("Unknown watch subcommand: \(sub)\n", stderr)
            exit(1)
        }
    }

    static func runLogs(service: WatchdogService, args: [String], json: Bool) throws {
        let type = CLIFlags.string(args, "--type").flatMap(EventType.init(rawValue:))
        let hours = CLIFlags.double(args, "--hours") ?? 168.0
        let limit = CLIFlags.int(args, "--limit") ?? 30
        let since = Date().addingTimeInterval(-hours * 3600.0)
        let events = try service.historyStore.fetchEvents(type: type, since: since, limit: limit)

        if json {
            CLIJSON.print(events)
            return
        }
        if events.isEmpty {
            print("No events recorded in the last \(String(format: "%.0f", hours))h.")
            return
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        for e in events {
            let tag = "[\(e.type.rawValue.uppercased())/\(e.severity.rawValue)]".padding(toLength: 18, withPad: " ", startingAt: 0)
            print("\(fmt.string(from: e.timestamp))  \(tag)  \(e.title)")
            if !e.summary.isEmpty {
                print("    \(e.summary)")
            }
        }
    }

    static func runSkill(args: [String], json: Bool) throws {
        let sub = args.first ?? "install"
        guard sub == "install" else {
            fputs("Usage: diskhound skill install [--target <dir>]\n", stderr)
            exit(1)
        }
        let defaultDir = DiskhoundPaths.realHomeDirectory()
            .appendingPathComponent(".agents/skills/diskhound", isDirectory: true)
        let targetDir: URL
        if let raw = CLIFlags.string(args, "--target") {
            targetDir = URL(fileURLWithPath: DiskhoundPaths.expandTilde(raw), isDirectory: true)
        } else {
            targetDir = defaultDir
        }
        let dest = targetDir.appendingPathComponent("SKILL.md")
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        try Self.embeddedSkillMarkdown.write(to: dest, atomically: true, encoding: .utf8)
        if json {
            struct SkillResp: Encodable { let installedPath: String }
            CLIJSON.print(SkillResp(installedPath: dest.path))
        } else {
            print("Installed diskhound Agent Skill to: \(dest.path)")
        }
    }
    private static let embeddedSkillMarkdown = """
---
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
"""
}
