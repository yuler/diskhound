import Foundation
import DiskhoundCore

@main
struct DiskhoundCLI {
    static func main() async {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        let json = CLIFlags.has(rawArgs, "--json")
        let args = rawArgs.filter { $0 != "--json" }
        let command = args.first ?? "status"
        let subArgs = Array(args.dropFirst())

        do {
            if command == "skill" {
                try CLISubcommands.runSkill(args: subArgs, json: json)
                return
            }
            if command == "-h" || command == "--help" || command == "help" {
                printUsage()
                return
            }
            if command == "-v" || command == "--version" || command == "version" {
                // A standalone CLI has no Info.plist, so fall back to the version baked in at build time.
                let bundled = Bundle.main.bundleIdentifier == nil
                    ? nil
                    : Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                let version = bundled ?? diskhoundBuildVersion
                print("diskhound \(version)")
                return
            }

            let service = try WatchdogService()

            switch command {
            case "status":
                try runStatus(service: service, json: json)
            case "scan":
                try await runScan(service: service, json: json)
            case "history":
                let hours = CLIFlags.double(subArgs, "--hours") ?? 24.0
                try runHistory(service: service, hours: hours, json: json)
            case "diagnose":
                try CLISubcommands.runDiagnose(service: service, args: subArgs, json: json)
            case "watch":
                try CLISubcommands.runWatch(service: service, args: subArgs, json: json)
            case "logs":
                try CLISubcommands.runLogs(service: service, args: subArgs, json: json)
            case "clean":
                runClean(service: service, args: subArgs, json: json)
            case "test-alert":
                try await runTestAlert(service: service, json: json)
            case "config":
                runConfig(service: service, json: json)
            case "pair":
                try await RemoteSubcommands.runPair(service: service, args: subArgs, json: json)
            case "remote":
                try await RemoteSubcommands.runRemote(service: service, args: subArgs, json: json)
            default:
                fputs("Unknown command: \(command)\n\n", stderr)
                printUsage()
                exit(1)
            }
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func runStatus(service: WatchdogService, json: Bool) throws {
        let config = service.configStore.loadConfig()
        let snap = try DiskMetrics.sample(volumePath: config.volumePath)
        let level = AlertEvaluator.classify(
            hardAvailableGB: snap.hardAvailableGB,
            warningGB: config.warningGB,
            criticalGB: config.criticalGB
        )
        let deltas = service.currentDeltas(for: config.watchedDirectories)

        if json {
            struct StatusPayload: Encodable {
                let level: DiskAlertLevel
                let snapshot: DiskSnapshot
                let warningGB: Double
                let criticalGB: Double
                let watchedDirectories: [DirectoryDelta]
            }
            CLIJSON.print(StatusPayload(
                level: level,
                snapshot: snap,
                warningGB: config.warningGB,
                criticalGB: config.criticalGB,
                watchedDirectories: deltas
            ))
            return
        }

        let badge = level.rawValue.uppercased()
        print("diskhound [\(badge)] — \(snap.volumePath)")
        print("  Hard Available : \(ByteFormatting.human(snap.hardAvailableBytes))  (warn < \(config.warningGB) GB, crit < \(config.criticalGB) GB)")
        print("  APFS Purgeable : \(ByteFormatting.human(snap.purgeableBytes))")
        print("  VM Swap        : \(ByteFormatting.human(snap.vmSwapUsedBytes)) used / \(ByteFormatting.human(snap.vmSwapTotalBytes)) total")
        print("  APFS Snapshots : \(snap.apfsSnapshotCount)")
        print("  Total Capacity : \(ByteFormatting.human(snap.totalBytes)) (\(String(format: "%.1f%%", snap.usedPercentage)) used)")

        if deltas.isEmpty {
            print("\nNo directory history yet. Run `diskhound scan` to capture a baseline.")
        } else {
            let configByPath = Dictionary(uniqueKeysWithValues: config.watchedDirectories.map { ($0.path, $0) })
            print("\nWatched Directories (sorted by 24h growth / size):")
            for d in deltas.filter(\.exists).prefix(12) {
                let sizeCol = ByteFormatting.human(d.currentBytes).padding(toLength: 10, withPad: " ", startingAt: 0)
                let deltaCol = (d.hasBaseline ? ByteFormatting.signedDelta(d.delta24hBytes) : "—").padding(toLength: 12, withPad: " ", startingAt: 0)
                let meta = configByPath[d.path]
                let overWarn = meta?.warnMB.map { d.currentBytes >= Int64($0) * 1_000_000 } ?? false
                let tag = (meta?.kind == .log ? " [log]" : "") + (overWarn ? " [WARN]" : "")
                print("  \(sizeCol)  \(deltaCol)  \(d.label) (\(d.path))\(tag)")
            }
        }
    }

    static func runScan(service: WatchdogService, json: Bool) async throws {
        let result = try await service.performTick(forceDirectoryScan: true, evaluateAlerts: true)
        if json {
            struct ScanPayload: Encodable {
                let level: DiskAlertLevel
                let snapshot: DiskSnapshot
                let directoryCount: Int
                let spikeEvent: DiskhoundEvent?
            }
            CLIJSON.print(ScanPayload(
                level: result.level,
                snapshot: result.snapshot,
                directoryCount: result.directoryDeltas.filter(\.exists).count,
                spikeEvent: result.spikeEvent
            ))
            return
        }

        print("Scan complete [\(result.level.rawValue.uppercased())]")
        print("  Hard Available : \(ByteFormatting.human(result.snapshot.hardAvailableBytes))")
        print("  APFS Purgeable : \(ByteFormatting.human(result.snapshot.purgeableBytes))")
        print("  VM Swap        : \(ByteFormatting.human(result.snapshot.vmSwapUsedBytes)) / \(ByteFormatting.human(result.snapshot.vmSwapTotalBytes))")
        print("  Directories    : \(result.directoryDeltas.filter(\.exists).count) existing scanned")
        if let spike = result.spikeEvent {
            print("  Spike Detected : \(spike.title) — \(spike.summary)")
        }
        if result.alertDecision.shouldFire {
            let status = result.alertOutcome?.delivered == true ? "delivered" : "not delivered"
            print("  Alert          : fired (\(result.alertDecision.reason)) — \(status)")
            if let errs = result.alertOutcome?.errors, !errs.isEmpty {
                print("  Alert Errors   : \(errs.joined(separator: "; "))")
            }
        }
    }

    static func runHistory(service: WatchdogService, hours: Double, json: Bool) throws {
        let since = Date().addingTimeInterval(-hours * 3600.0)
        let samples = try service.historyStore.fetchDiskSamples(since: since)
        if json {
            CLIJSON.print(samples)
            return
        }
        guard !samples.isEmpty else {
            print("No disk samples in the last \(hours)h. Run `diskhound scan` or start Diskhound.app.")
            return
        }

        let values = samples.map(\.hardAvailableGB)
        let minVal = values.min() ?? 0
        let maxVal = values.max() ?? 0
        let firstVal = values.first ?? 0
        let lastVal = values.last ?? 0
        let diff = lastVal - firstVal

        print("Headroom trajectory (last \(String(format: "%.0f", hours))h, \(samples.count) samples):")
        print("  Current : \(String(format: "%.2f GB", lastVal))  (change: \(String(format: "%+.2f GB", diff)))")
        print("  Range   : min \(String(format: "%.2f GB", minVal)) — max \(String(format: "%.2f GB", maxVal))")
        if let latest = samples.last, latest.vmSwapTotalBytes > 0 {
            print("  VM Swap : \(ByteFormatting.human(latest.vmSwapUsedBytes)) / \(ByteFormatting.human(latest.vmSwapTotalBytes))")
        }
        print("  Spark   : \(renderSparkline(values, width: 48))")
    }

    static func runClean(service: WatchdogService, args: [String], json: Bool) {
        let recipes = service.configStore.loadRecipes()

        if let id = CLIFlags.string(args, "--run") {
            guard let recipe = recipes.first(where: { $0.id == id }) else {
                fputs("Recipe not found: \(id)\n", stderr)
                exit(1)
            }
            let res = CleanupExecutor.run(recipe: recipe)
            service.recordCleanupEvent(recipe: recipe, result: res)
            if json {
                struct CleanRunPayload: Encodable { let recipe: CleanupRecipe; let result: CleanupRunResult }
                CLIJSON.print(CleanRunPayload(recipe: recipe, result: res))
                return
            }
            print("Running [\(recipe.id)] \(recipe.name)...")
            print("  Command: \(recipe.command)")
            if !res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { print(res.stdout) }
            if !res.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { fputs(res.stderr + "\n", stderr) }
            print("Done (exit \(res.exitCode), \(String(format: "%.1fs", res.durationSeconds)))")
            return
        }

        if let id = CLIFlags.string(args, "--dry-run") {
            guard let recipe = recipes.first(where: { $0.id == id }) else {
                fputs("Recipe not found: \(id)\n", stderr)
                exit(1)
            }
            let est = DirectoryScanner.estimatePathsBytes(recipe.targetPaths)
            if json {
                struct DryRunPayload: Encodable { let recipe: CleanupRecipe; let estimatedBytes: Int64 }
                CLIJSON.print(DryRunPayload(recipe: recipe, estimatedBytes: est))
                return
            }
            print("[\(recipe.id)] \(recipe.name) [risk: \(recipe.risk.rawValue)]")
            print("  Description : \(recipe.description)")
            print("  Command     : \(recipe.command)")
            print("  Est. Target : \(ByteFormatting.human(est))")
            return
        }

        if json {
            struct RecipeSummary: Encodable { let recipe: CleanupRecipe; let estimatedBytes: Int64 }
            let items = recipes.map { r in
                RecipeSummary(
                    recipe: r,
                    estimatedBytes: r.targetPaths.isEmpty ? 0 : DirectoryScanner.estimatePathsBytes(r.targetPaths)
                )
            }
            CLIJSON.print(items)
            return
        }

        print("Cleanup Config (\(service.configStore.paths.cleanupFile.path)):")
        for r in recipes {
            let est = r.targetPaths.isEmpty ? "n/a" : ByteFormatting.human(DirectoryScanner.estimatePathsBytes(r.targetPaths))
            let idCol = r.id.padding(toLength: 22, withPad: " ", startingAt: 0)
            let riskCol = "[\(r.risk.rawValue)]".padding(toLength: 10, withPad: " ", startingAt: 0)
            print("  \(idCol) \(riskCol) est: \(est.padding(toLength: 10, withPad: " ", startingAt: 0)) \(r.name)")
        }
        print("\nRun a recipe explicitly with: diskhound clean --run <id>")
    }

    static func runTestAlert(service: WatchdogService, json: Bool) async throws {
        let (payload, outcome) = try await service.sendTestAlert()
        if json {
            struct TestAlertResp: Encodable { let payload: AlertPayload; let delivered: Bool; let errors: [String] }
            CLIJSON.print(TestAlertResp(payload: payload, delivered: outcome.delivered, errors: outcome.errors))
            return
        }
        print("Test alert dispatched:")
        print("  Title     : \(payload.title)")
        print("  Body      : \(payload.body)")
        print("  Delivered : \(outcome.delivered)")
        if !outcome.errors.isEmpty {
            print("  Errors    : \(outcome.errors.joined(separator: "; "))")
        }
    }

    static func runConfig(service: WatchdogService, json: Bool) {
        let paths = service.configStore.paths
        let cfg = service.configStore.loadConfig()
        if json {
            struct ConfigResp: Encodable {
                let configFile: String
                let cleanupFile: String
                let historyDB: String
                let config: DiskhoundConfig
            }
            CLIJSON.print(ConfigResp(
                configFile: paths.configFile.path,
                cleanupFile: paths.cleanupFile.path,
                historyDB: paths.historyDB.path,
                config: cfg
            ))
            return
        }
        print("Config file  : \(paths.configFile.path)")
        print("Cleanup file : \(paths.cleanupFile.path)")
        print("History DB   : \(paths.historyDB.path)")
        print("")
        print("Volume       : \(cfg.volumePath)")
        print("Thresholds   : warning < \(cfg.warningGB) GB, critical < \(cfg.criticalGB) GB")
        print("Sampling     : disk every \(cfg.sampleIntervalSeconds)s, dirs every \(cfg.directoryScanIntervalSeconds)s")
        print("Attribution  : spike >= \(cfg.spikeDropGB) GB in \(cfg.spikeWindowMinutes)m (cooldown \(cfg.spikeCooldownMinutes)m)")
        print("Alert Cmd    : \(cfg.alertCommand.isEmpty ? "(not set)" : cfg.alertCommand)")
        print("Alert Webhook: \(cfg.alertWebhookURL.isEmpty ? "(not set)" : cfg.alertWebhookURL)")
        print("Watched Dirs : \(cfg.watchedDirectories.count)")
    }

    static func renderSparkline(_ values: [Double], width: Int) -> String {
        let blocks: [Character] = ["▁", "▂", "▃", "▄", "▅", "▆", "▇", "█"]
        guard !values.isEmpty else { return "" }
        let sampled: [Double]
        if values.count <= width {
            sampled = values
        } else {
            let step = Double(values.count - 1) / Double(max(1, width - 1))
            sampled = (0..<width).map { i in values[Int((Double(i) * step).rounded())] }
        }
        let minV = sampled.min() ?? 0
        let maxV = sampled.max() ?? 1
        let span = maxV - minV
        return String(sampled.map { v in
            guard span > 0.0001 else { return blocks[3] }
            let norm = (v - minV) / span
            let idx = min(blocks.count - 1, max(0, Int((norm * Double(blocks.count - 1)).rounded())))
            return blocks[idx]
        })
    }

    static func printUsage() {
        print("""
        diskhound — macOS disk headroom watchdog, attribution & trajectory tracker

        USAGE:
          diskhound status [--json]                             Current APFS headroom, VM swap & watched dirs
          diskhound scan [--json]                               Sample headroom + watched dirs now
          diskhound history [--hours 24] [--json]               Show headroom trajectory sparkline
          diskhound diagnose [--hours 24] [--full-home] [--json] Attribute recent disk growth & swap delta
          diskhound watch list [--json]                         List watched folders and key logs
          diskhound watch add <path> [--label <name>] [--kind folder|log] [--warn-mb <N>] [--json]
          diskhound watch rm <path-or-label> [--json]           Remove a watched entry
          diskhound watch preset list|apply <id> [--json]       List or apply built-in watch presets
          diskhound logs [--type spike|alert|cleanup|config] [--hours 168] [--limit 30] [--json]
          diskhound clean [--dry-run <id> | --run <id>] [--json] List, preview or run cleanup recipes
          diskhound test-alert [--json]                         Send a test alert through hook/webhook
          diskhound config [--json]                             Show paths and active settings
          diskhound pair --init [--relay <url>] [--json]        Create a new remote vault & pairing URI
          diskhound pair <uri> [--json]                         Join an existing remote vault
          diskhound remote status|enable|disable|revoke <id>    Manage remote sync and paired devices
          diskhound skill install [--target <dir>] [--json]     Install Agent SKILL.md
        """)
    }
}
