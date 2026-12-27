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
    /// Remote iOS companion sync and emergency control settings (see RemoteConfig.swift).
    public var remote: RemoteConfig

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
        spikeCooldownMinutes: Int = 30,
        remote: RemoteConfig = RemoteConfig()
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
        self.remote = remote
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

// CleanupRisk and CleanupRecipe live in CleanupConfig.swift; RemoteConfig lives in RemoteConfig.swift.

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
        if let remote = doc.tables["remote"] {
            if let v = remote["enabled"]?.boolValue { cfg.remote.enabled = v }
            if let v = remote["remote_control"]?.boolValue { cfg.remote.remoteControl = v }
            if let v = remote["relay_url"]?.stringValue, !v.isEmpty { cfg.remote.relayURL = v }
            if let v = remote["always_on"]?.boolValue { cfg.remote.alwaysOn = v }
            if let v = remote["heartbeat_seconds"]?.intValue { cfg.remote.heartbeatSeconds = max(30, v) }
            if let v = remote["bundle_seconds"]?.intValue { cfg.remote.bundleSeconds = max(60, v) }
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
            "[remote]",
            "enabled = \(cfg.remote.enabled ? "true" : "false")",
            "remote_control = \(cfg.remote.remoteControl ? "true" : "false")",
            "relay_url = \(TOMLCodec.quote(cfg.remote.relayURL))",
            "always_on = \(cfg.remote.alwaysOn ? "true" : "false")",
            "heartbeat_seconds = \(cfg.remote.heartbeatSeconds)",
            "bundle_seconds = \(cfg.remote.bundleSeconds)",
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
            let allowRemote = entry["allow_remote"]?.boolValue
            let pinnedQuickAction = entry["pinned_quick_action"]?.boolValue ?? false
            return CleanupRecipe(
                id: id,
                name: name,
                description: description,
                command: command,
                targetPaths: targetPaths,
                risk: risk,
                allowRemote: allowRemote,
                pinnedQuickAction: pinnedQuickAction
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
            if let allowRemote = r.allowRemote {
                lines.append("allow_remote = \(allowRemote ? "true" : "false")")
            }
            if r.pinnedQuickAction {
                lines.append("pinned_quick_action = true")
            }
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
