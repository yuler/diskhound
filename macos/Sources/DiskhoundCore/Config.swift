import Foundation

public enum WatchKind: String, Sendable, Codable, CaseIterable {
    case folder
    case log
}

public struct WatchedDirectory: Sendable, Codable, Equatable, Identifiable {
    public var id: String { label + "::" + path }
    public var label: String
    public var path: String
    public var kind: WatchKind
    /// Optional size warning threshold in megabytes (especially useful for `log` entries).
    public var warnMB: Int?

    public init(label: String, path: String, kind: WatchKind = .folder, warnMB: Int? = nil) {
        self.label = label
        self.path = path
        self.kind = kind
        self.warnMB = warnMB
    }
}

public struct DiskhoundConfig: Sendable, Codable, Equatable {
    public var volumePath: String
    public var warningGB: Double
    public var criticalGB: Double
    public var sampleIntervalSeconds: Int
    public var directoryScanIntervalSeconds: Int
    public var cooldownMinutes: Int
    public var retentionDays: Int
    public var localNotificationsEnabled: Bool
    /// Shell command executed on alert. Receives DISKHOUND_* env vars and JSON payload on stdin.
    /// Example for beep: `beep send --title "$DISKHOUND_TITLE" "$DISKHOUND_BODY"`
    public var alertCommand: String
    /// Optional HTTP POST JSON webhook URL.
    public var alertWebhookURL: String
    public var watchedDirectories: [WatchedDirectory]
    /// Sudden drop attribution settings.
    public var spikeDropGB: Double
    public var spikeWindowMinutes: Int
    public var spikeCooldownMinutes: Int

    public init(
        volumePath: String = "/",
        warningGB: Double = 10.0,
        criticalGB: Double = 5.0,
        sampleIntervalSeconds: Int = 60,
        directoryScanIntervalSeconds: Int = 600,
        cooldownMinutes: Int = 30,
        retentionDays: Int = 90,
        localNotificationsEnabled: Bool = true,
        alertCommand: String = "",
        alertWebhookURL: String = "",
        watchedDirectories: [WatchedDirectory] = DiskhoundConfig.defaultWatchedDirectories,
        spikeDropGB: Double = 1.0,
        spikeWindowMinutes: Int = 10,
        spikeCooldownMinutes: Int = 30
    ) {
        self.volumePath = volumePath
        self.warningGB = warningGB
        self.criticalGB = criticalGB
        self.sampleIntervalSeconds = sampleIntervalSeconds
        self.directoryScanIntervalSeconds = directoryScanIntervalSeconds
        self.cooldownMinutes = cooldownMinutes
        self.retentionDays = retentionDays
        self.localNotificationsEnabled = localNotificationsEnabled
        self.alertCommand = alertCommand
        self.alertWebhookURL = alertWebhookURL
        self.watchedDirectories = watchedDirectories
        self.spikeDropGB = spikeDropGB
        self.spikeWindowMinutes = spikeWindowMinutes
        self.spikeCooldownMinutes = spikeCooldownMinutes
    }

    public static let defaultWatchedDirectories: [WatchedDirectory] = [
        WatchedDirectory(label: "Downloads", path: "~/Downloads"),
        WatchedDirectory(label: "Trash", path: "~/.Trash"),
        WatchedDirectory(label: "Desktop", path: "~/Desktop"),
        WatchedDirectory(label: "Movies", path: "~/Movies"),
    ]

    // Match exact historical presets only. Never infer defaults from a subset.
    static let legacyDirectories: [WatchedDirectory] = [
        WatchedDirectory(label: "Xcode DerivedData", path: "~/Library/Developer/Xcode/DerivedData"),
        WatchedDirectory(label: "CoreSimulator Devices", path: "~/Library/Developer/CoreSimulator/Devices"),
        WatchedDirectory(label: "User Caches", path: "~/Library/Caches"),
        WatchedDirectory(label: "Homebrew Cache", path: "~/Library/Caches/Homebrew"),
        WatchedDirectory(label: "pnpm Store", path: "~/Library/pnpm/store"),
        WatchedDirectory(label: "npm Cache", path: "~/.npm"),
        WatchedDirectory(label: "Cargo Cache", path: "~/.cargo"),
        WatchedDirectory(label: "Docker / Colima", path: "~/.colima"),
        WatchedDirectory(label: "Docker Desktop", path: "~/Library/Containers/com.docker.docker/Data"),
        WatchedDirectory(label: "GitHub Runner (_work)", path: "~/actions-runner/_work"),
        WatchedDirectory(label: "Downloads", path: "~/Downloads"),
        WatchedDirectory(label: "Logs", path: "~/Library/Logs"),
        WatchedDirectory(label: "Trash", path: "~/.Trash"),
    ]
}

public enum CleanupRisk: String, Sendable, Codable, CaseIterable {
    case safe
    case moderate
    case caution
}

public struct CleanupRecipe: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var description: String
    public var command: String
    public var targetPaths: [String]
    public var risk: CleanupRisk

    public init(
        id: String,
        name: String,
        description: String,
        command: String,
        targetPaths: [String] = [],
        risk: CleanupRisk = .safe
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.command = command
        self.targetPaths = targetPaths
        self.risk = risk
    }

    public static let defaultRecipes: [CleanupRecipe] = [
        CleanupRecipe(
            id: "xcode-derived-data",
            name: "Clean Xcode DerivedData",
            description: "Remove Xcode intermediate build artifacts (safe to rebuild).",
            command: "rm -rf ~/Library/Developer/Xcode/DerivedData/*",
            targetPaths: ["~/Library/Developer/Xcode/DerivedData"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "homebrew-cache",
            name: "Prune Homebrew Cache",
            description: "Remove old Homebrew downloads and outdated formula versions.",
            command: "brew cleanup --prune=all -s",
            targetPaths: ["~/Library/Caches/Homebrew"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "pnpm-store-prune",
            name: "Prune pnpm Store",
            description: "Remove unreferenced packages from the global pnpm store (packages used by active projects remain).",
            command: "pnpm store prune",
            targetPaths: ["~/Library/pnpm/store"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "npm-cache-clean",
            name: "Clean npm Cache",
            description: "Clear npm's download cache, npx cache, and legacy cache folders.",
            command: "npm cache clean --force && rm -rf ~/.npm/_npx ~/.npm/content-v2 ~/.npm/index-v5 ~/.npm/node-sass",
            targetPaths: ["~/.npm"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "ios-simulator-caches",
            name: "Clean iOS Simulator Caches",
            description: "Delete unavailable simulator runtimes and clear CoreSimulator caches.",
            command: "xcrun simctl delete unavailable && rm -rf ~/Library/Developer/CoreSimulator/Caches/*",
            targetPaths: ["~/Library/Developer/CoreSimulator/Caches"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "google-caches",
            name: "Clean Google & Chrome Caches",
            description: "Clear Google and Chrome rebuildable browser caches.",
            command: "rm -rf ~/Library/Caches/Google/*",
            targetPaths: ["~/Library/Caches/Google"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "go-build-cache",
            name: "Clean Go Build Cache",
            description: "Remove Go compiler build cache (safe to rebuild).",
            command: "go clean -cache",
            targetPaths: ["~/Library/Caches/go-build"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "mise-prune-cache",
            name: "Prune mise Tools & Cache",
            description: "Remove unused mise tool versions and clear mise download cache.",
            command: "mise prune -y && rm -rf ~/Library/Caches/mise/*",
            targetPaths: ["~/Library/Caches/mise"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "gradle-caches",
            name: "Clean Gradle Caches",
            description: "Remove Gradle downloaded dependency and build caches.",
            command: "rm -rf ~/.gradle/caches/*",
            targetPaths: ["~/.gradle/caches"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "old-user-logs",
            name: "Clean Old User Logs (>30d)",
            description: "Delete log files older than 30 days in ~/Library/Logs.",
            command: "find ~/Library/Logs -type f -mtime +30 -delete",
            targetPaths: ["~/Library/Logs"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "ios-simulator-shutdown",
            name: "Shutdown All iOS Simulators",
            description: "Stop running iOS Simulator processes to reclaim memory and swap.",
            command: "xcrun simctl shutdown all",
            targetPaths: [],
            risk: .safe
        ),
        CleanupRecipe(
            id: "tm-local-snapshots",
            name: "Thin Time Machine Local Snapshots",
            description: "Ask APFS to reclaim purgeable local Time Machine snapshots (up to 20 GB).",
            command: "tmutil thinlocalsnapshots / 21474836480 4",
            targetPaths: [],
            risk: .safe
        ),
        CleanupRecipe(
            id: "docker-prune",
            name: "Prune Unused Docker Data",
            description: "Remove stopped containers, dangling images, and unused build cache.",
            command: "docker system prune -af",
            targetPaths: ["~/.colima", "~/Library/Containers/com.docker.docker/Data"],
            risk: .moderate
        ),
        CleanupRecipe(
            id: "gh-runner-work",
            name: "Clean GitHub Runner _work",
            description: "Clear stale build workspaces in ~/actions-runner/_work (ensure no job is running).",
            command: "rm -rf ~/actions-runner/_work/*",
            targetPaths: ["~/actions-runner/_work"],
            risk: .caution
        ),
    ]
}

public final class ConfigStore: Sendable {
    public let paths: DiskhoundPaths

    public init(paths: DiskhoundPaths = .default) {
        self.paths = paths
    }

    public func ensureDefaultsExist() throws {
        try paths.ensureDirectoriesExist()
        let fm = FileManager.default
        if !fm.fileExists(atPath: paths.configFile.path) {
            try saveConfig(DiskhoundConfig())
        }
        try migrateLegacyRecipesIfNeeded()
        if !fm.fileExists(atPath: paths.cleanupFile.path) {
            try saveRecipes(CleanupRecipe.defaultRecipes)
        }
    }

    public func loadConfig() -> DiskhoundConfig {
        guard let text = try? String(contentsOf: paths.configFile, encoding: .utf8) else {
            return DiskhoundConfig()
        }
        let doc = TOMLCodec.parse(text)
        var cfg = DiskhoundConfig()

        if let general = doc.tables["general"] {
            if let v = general["volume_path"]?.stringValue { cfg.volumePath = v }
            if let v = general["retention_days"]?.intValue { cfg.retentionDays = max(1, v) }
        }
        if let thresholds = doc.tables["thresholds"] {
            if let v = thresholds["warning_gb"]?.doubleValue { cfg.warningGB = v }
            if let v = thresholds["critical_gb"]?.doubleValue { cfg.criticalGB = v }
        }
        if let sampling = doc.tables["sampling"] {
            if let v = sampling["interval_seconds"]?.intValue { cfg.sampleIntervalSeconds = max(10, v) }
            if let v = sampling["directory_interval_seconds"]?.intValue { cfg.directoryScanIntervalSeconds = max(60, v) }
        }
        if let alerts = doc.tables["alerts"] {
            if let v = alerts["cooldown_minutes"]?.intValue { cfg.cooldownMinutes = max(1, v) }
            if let v = alerts["local_notifications"]?.boolValue { cfg.localNotificationsEnabled = v }
            if let v = alerts["command"]?.stringValue { cfg.alertCommand = v }
            if let v = alerts["webhook_url"]?.stringValue { cfg.alertWebhookURL = v }
        }
        if let attribution = doc.tables["attribution"] {
            if let v = attribution["spike_drop_gb"]?.doubleValue { cfg.spikeDropGB = max(0.1, v) }
            if let v = attribution["spike_window_minutes"]?.intValue { cfg.spikeWindowMinutes = max(1, v) }
            if let v = attribution["spike_cooldown_minutes"]?.intValue { cfg.spikeCooldownMinutes = max(1, v) }
        }
        if let dirs = doc.arrayTables["watched_directories"] {
            cfg.watchedDirectories = dirs.compactMap { entry in
                guard let label = entry["label"]?.stringValue,
                      let path = entry["path"]?.stringValue else { return nil }
                let kind = entry["kind"]?.stringValue.flatMap(WatchKind.init(rawValue:)) ?? .folder
                let warnMB = entry["warn_mb"]?.intValue
                return WatchedDirectory(label: label, path: path, kind: kind, warnMB: warnMB)
            }
        }
        let version = doc.tables["general"]?["watched_defaults_version"]?.intValue
        let legacy = DiskhoundConfig.legacyDirectories
        if (version == 2 || version == 3) && doc.arrayTables["watched_directories"] == nil {
            // An empty array of tables has no TOML header after removing the last folder.
            cfg.watchedDirectories = []
        } else if (version == nil || version == 2) && cfg.watchedDirectories == legacy
                    || version == nil && cfg.watchedDirectories.elementsEqual(legacy.dropLast()) {
            cfg.watchedDirectories = DiskhoundConfig.defaultWatchedDirectories
        }
        return cfg
    }

    public func saveConfig(_ cfg: DiskhoundConfig) throws {
        try paths.ensureDirectoriesExist()
        var lines: [String] = [
            "# diskhound configuration",
            "# Editable by hand or via Diskhound.app (changes stay in sync).",
            "",
            "[general]",
            "watched_defaults_version = 3",
            "volume_path = \(TOMLCodec.quote(cfg.volumePath))",
            "retention_days = \(cfg.retentionDays)",
            "",
            "[thresholds]",
            "warning_gb = \(formatDouble(cfg.warningGB))",
            "critical_gb = \(formatDouble(cfg.criticalGB))",
            "",
            "[sampling]",
            "interval_seconds = \(cfg.sampleIntervalSeconds)",
            "directory_interval_seconds = \(cfg.directoryScanIntervalSeconds)",
            "",
            "[alerts]",
            "cooldown_minutes = \(cfg.cooldownMinutes)",
            "local_notifications = \(cfg.localNotificationsEnabled ? "true" : "false")",
            "# Command Hook: receives DISKHOUND_* env vars + JSON payload on stdin.",
            "# Example (beep): command = \"beep send --title \\\"$DISKHOUND_TITLE\\\" \\\"$DISKHOUND_BODY\\\"\"",
            "command = \(TOMLCodec.quote(cfg.alertCommand))",
            "# Optional HTTP POST JSON webhook URL.",
            "webhook_url = \(TOMLCodec.quote(cfg.alertWebhookURL))",
            "",
            "[attribution]",
            "spike_drop_gb = \(formatDouble(cfg.spikeDropGB))",
            "spike_window_minutes = \(cfg.spikeWindowMinutes)",
            "spike_cooldown_minutes = \(cfg.spikeCooldownMinutes)",
            "",
        ]

        for dir in cfg.watchedDirectories {
            lines.append("[[watched_directories]]")
            lines.append("label = \(TOMLCodec.quote(dir.label))")
            lines.append("path = \(TOMLCodec.quote(dir.path))")
            if dir.kind != .folder {
                lines.append("kind = \(TOMLCodec.quote(dir.kind.rawValue))")
            }
            if let warnMB = dir.warnMB, warnMB > 0 {
                lines.append("warn_mb = \(warnMB)")
            }
            lines.append("")
        }

        let content = lines.joined(separator: "\n")
        try content.write(to: paths.configFile, atomically: true, encoding: .utf8)
    }

    /// Migrates legacy `recipes.toml` to `cleanup.toml` on first run and backs up the old file as `recipes.toml.bak`.
    public func migrateLegacyRecipesIfNeeded() throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: paths.cleanupFile.path),
              fm.fileExists(atPath: paths.legacyRecipesFile.path) else {
            return
        }
        try paths.ensureDirectoriesExist()
        let text = try String(contentsOf: paths.legacyRecipesFile, encoding: .utf8)
        let parsed = parseRecipes(from: text)
        try saveRecipes(parsed)
        let backupURL = paths.configDirectory.appendingPathComponent("recipes.toml.bak")
        if fm.fileExists(atPath: backupURL.path) {
            try? fm.removeItem(at: backupURL)
        }
        try fm.moveItem(at: paths.legacyRecipesFile, to: backupURL)
    }

    public func loadRecipes() -> [CleanupRecipe] {
        try? migrateLegacyRecipesIfNeeded()
        guard FileManager.default.fileExists(atPath: paths.cleanupFile.path) else {
            return CleanupRecipe.defaultRecipes
        }
        guard let text = try? String(contentsOf: paths.cleanupFile, encoding: .utf8) else {
            return []
        }
        return parseRecipes(from: text)
    }

    private func parseRecipes(from text: String) -> [CleanupRecipe] {
        let doc = TOMLCodec.parse(text)
        let rawList = doc.arrayTables["cleanups"] ?? doc.arrayTables["recipes"] ?? []
        return rawList.compactMap { entry in
            guard let id = entry["id"]?.stringValue,
                  let name = entry["name"]?.stringValue,
                  let command = entry["command"]?.stringValue else { return nil }
            let description = entry["description"]?.stringValue ?? ""
            let targetPaths = entry["target_paths"]?.stringArrayValue ?? []
            let riskStr = entry["risk"]?.stringValue ?? "safe"
            let risk = CleanupRisk(rawValue: riskStr) ?? .safe
            return CleanupRecipe(
                id: id,
                name: name,
                description: description,
                command: command,
                targetPaths: targetPaths,
                risk: risk
            )
        }
    }

    public func saveRecipes(_ recipes: [CleanupRecipe]) throws {
        try paths.ensureDirectoriesExist()
        var lines: [String] = [
            "# diskhound cleanup configuration",
            "# Editable by hand or via Diskhound.app -> Cleanups (changes stay in sync).",
            "# Run explicitly via Diskhound.app or `diskhound clean --run <id>`.",
            "",
        ]

        for r in recipes {
            lines.append("[[cleanups]]")
            lines.append("id = \(TOMLCodec.quote(r.id))")
            lines.append("name = \(TOMLCodec.quote(r.name))")
            lines.append("description = \(TOMLCodec.quote(r.description))")
            lines.append("command = \(TOMLCodec.quote(r.command))")
            lines.append("target_paths = \(TOMLCodec.encodeStringArray(r.targetPaths))")
            lines.append("risk = \(TOMLCodec.quote(r.risk.rawValue))")
            lines.append("")
        }

        let content = lines.joined(separator: "\n")
        try content.write(to: paths.cleanupFile, atomically: true, encoding: .utf8)
    }

    private func formatDouble(_ v: Double) -> String {
        if v.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.1f", v)
        }
        return String(v)
    }
}
