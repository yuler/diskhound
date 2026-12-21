import Foundation
import DiskhoundCore

@main
struct DiskhoundCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "status"

        do {
            let service = try WatchdogService()

            switch command {
            case "status":
                try runStatus(service: service)
            case "scan":
                try await runScan(service: service)
            case "history":
                let hours = parseDoubleFlag(args, flag: "--hours") ?? 24.0
                try runHistory(service: service, hours: hours)
            case "clean":
                runClean(service: service, args: Array(args.dropFirst()))
            case "test-alert":
                try await runTestAlert(service: service)
            case "config":
                runConfig(service: service)
            case "-h", "--help", "help":
                printUsage()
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

    static func runStatus(service: WatchdogService) throws {
        let config = service.configStore.loadConfig()
        let snap = try DiskMetrics.sample(volumePath: config.volumePath)
        let level = AlertEvaluator.classify(
            hardAvailableGB: snap.hardAvailableGB,
            warningGB: config.warningGB,
            criticalGB: config.criticalGB
        )
        let deltas = (try? service.historyStore.fetchDirectoryDeltas(lookbackHours: 24.0)) ?? []

        let badge: String
        switch level {
        case .ok: badge = "OK"
        case .warning: badge = "WARNING"
        case .critical: badge = "CRITICAL"
        }

        print("diskhound [\(badge)] — \(snap.volumePath)")
        print("  Hard Available : \(ByteFormatting.human(snap.hardAvailableBytes))  (warn < \(config.warningGB) GB, crit < \(config.criticalGB) GB)")
        print("  APFS Purgeable : \(ByteFormatting.human(snap.purgeableBytes))")
        print("  Total Capacity : \(ByteFormatting.human(snap.totalBytes)) (\(String(format: "%.1f%%", snap.usedPercentage)) used)")

        if deltas.isEmpty {
            print("\nNo directory history yet. Run `diskhound scan` to capture a baseline.")
        } else {
            print("\nWatched Directories (sorted by 24h growth / size):")
            for d in deltas.filter(\.exists).prefix(10) {
                let sizeCol = ByteFormatting.human(d.currentBytes).padding(toLength: 10, withPad: " ", startingAt: 0)
                let deltaCol = (d.hasBaseline ? ByteFormatting.signedDelta(d.delta24hBytes) : "—").padding(toLength: 12, withPad: " ", startingAt: 0)
                print("  \(sizeCol)  \(deltaCol)  \(d.label) (\(d.path))")
            }
        }
    }

    static func runScan(service: WatchdogService) async throws {
        let result = try await service.performTick(forceDirectoryScan: true, evaluateAlerts: true)
        print("Scan complete [\(result.level.rawValue.uppercased())]")
        print("  Hard Available : \(ByteFormatting.human(result.snapshot.hardAvailableBytes))")
        print("  APFS Purgeable : \(ByteFormatting.human(result.snapshot.purgeableBytes))")
        print("  Directories    : \(result.directoryDeltas.filter(\.exists).count) existing scanned")
        if result.alertDecision.shouldFire {
            let status = result.alertOutcome?.delivered == true ? "delivered" : "not delivered"
            print("  Alert          : fired (\(result.alertDecision.reason)) — \(status)")
            if let errs = result.alertOutcome?.errors, !errs.isEmpty {
                print("  Alert Errors   : \(errs.joined(separator: "; "))")
            }
        }
    }

    static func runHistory(service: WatchdogService, hours: Double) throws {
        let since = Date().addingTimeInterval(-hours * 3600.0)
        let samples = try service.historyStore.fetchDiskSamples(since: since)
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
        print("  Spark   : \(renderSparkline(values, width: 48))")
    }

    static func runClean(service: WatchdogService, args: [String]) {
        let recipes = service.configStore.loadRecipes()
        let config = service.configStore.loadConfig()

        if let runIdx = args.firstIndex(of: "--run"), runIdx + 1 < args.count {
            let id = args[runIdx + 1]
            guard let recipe = recipes.first(where: { $0.id == id }) else {
                fputs("Recipe not found: \(id)\n", stderr)
                exit(1)
            }
            print("Running [\(recipe.id)] \(recipe.name)...")
            print("  Command: \(recipe.command)")
            let res = CleanupExecutor.run(recipe: recipe, volumePath: config.volumePath)
            try? service.historyStore.recordCleanup(res)
            if !res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                print(res.stdout)
            }
            if !res.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fputs(res.stderr + "\n", stderr)
            }
            print("Done (exit \(res.exitCode), \(String(format: "%.1fs", res.durationSeconds))) — volume change \(ByteFormatting.signedDelta(res.freedBytes))")
            return
        }

        if let dryIdx = args.firstIndex(of: "--dry-run"), dryIdx + 1 < args.count {
            let id = args[dryIdx + 1]
            guard let recipe = recipes.first(where: { $0.id == id }) else {
                fputs("Recipe not found: \(id)\n", stderr)
                exit(1)
            }
            let est = DirectoryScanner.estimatePathsBytes(recipe.targetPaths)
            print("[\(recipe.id)] \(recipe.name) [risk: \(recipe.risk.rawValue)]")
            print("  Description : \(recipe.description)")
            print("  Command     : \(recipe.command)")
            print("  Est. Target : \(ByteFormatting.human(est))")
            return
        }

        print("Cleanup Recipes (\(service.configStore.paths.recipesFile.path)):")
        for r in recipes {
            let est = r.targetPaths.isEmpty ? "n/a" : ByteFormatting.human(DirectoryScanner.estimatePathsBytes(r.targetPaths))
            let idCol = r.id.padding(toLength: 22, withPad: " ", startingAt: 0)
            let riskCol = "[\(r.risk.rawValue)]".padding(toLength: 10, withPad: " ", startingAt: 0)
            print("  \(idCol) \(riskCol) est: \(est.padding(toLength: 10, withPad: " ", startingAt: 0)) \(r.name)")
        }
        print("\nRun a recipe explicitly with: diskhound clean --run <id>")
    }

    static func runTestAlert(service: WatchdogService) async throws {
        let (payload, outcome) = try await service.sendTestAlert()
        print("Test alert dispatched:")
        print("  Title     : \(payload.title)")
        print("  Body      : \(payload.body)")
        print("  Delivered : \(outcome.delivered)")
        if !outcome.errors.isEmpty {
            print("  Errors    : \(outcome.errors.joined(separator: "; "))")
        }
    }

    static func runConfig(service: WatchdogService) {
        let paths = service.configStore.paths
        let cfg = service.configStore.loadConfig()
        print("Config file  : \(paths.configFile.path)")
        print("Recipes file : \(paths.recipesFile.path)")
        print("History DB   : \(paths.historyDB.path)")
        print("")
        print("Volume       : \(cfg.volumePath)")
        print("Thresholds   : warning < \(cfg.warningGB) GB, critical < \(cfg.criticalGB) GB")
        print("Sampling     : disk every \(cfg.sampleIntervalSeconds)s, dirs every \(cfg.directoryScanIntervalSeconds)s (or drop >= \(cfg.suddenDropMB) MB)")
        print("Alert Cmd    : \(cfg.alertCommand.isEmpty ? "(not set)" : cfg.alertCommand)")
        print("Alert Webhook: \(cfg.alertWebhookURL.isEmpty ? "(not set)" : cfg.alertWebhookURL)")
        print("Watched Dirs : \(cfg.watchedDirectories.count)")
    }

    static func parseDoubleFlag(_ args: [String], flag: String) -> Double? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return Double(args[idx + 1])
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
        diskhound — macOS disk headroom watchdog & trajectory tracker

        USAGE:
          diskhound status                  Show current APFS headroom & top watched directories
          diskhound scan                    Sample headroom + watched dirs now and evaluate alerts
          diskhound history [--hours 24]    Show headroom trajectory sparkline
          diskhound clean                   List cleanup recipes with estimated reclaimable sizes
          diskhound clean --dry-run <id>    Inspect a single cleanup recipe
          diskhound clean --run <id>        Explicitly execute a cleanup recipe
          diskhound test-alert              Send a test alert through configured hook/webhook
          diskhound config                  Show config/recipes/DB paths and active settings
        """)
    }
}
