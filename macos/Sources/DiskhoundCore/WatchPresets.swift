import Foundation

public struct WatchPreset: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let description: String
    public let entries: [WatchedDirectory]

    public init(id: String, name: String, description: String, entries: [WatchedDirectory]) {
        self.id = id
        self.name = name
        self.description = description
        self.entries = entries
    }

    public static let all: [WatchPreset] = [
        WatchPreset(
            id: "dev-build",
            name: "Dev & Build Caches",
            description: "Xcode, Simulator, Homebrew, npm, pnpm, Cargo, Bun, and Go build caches.",
            entries: [
                WatchedDirectory(label: "Xcode DerivedData", path: "~/Library/Developer/Xcode/DerivedData"),
                WatchedDirectory(label: "Simulator Caches", path: "~/Library/Developer/CoreSimulator/Caches"),
                WatchedDirectory(label: "Homebrew Cache", path: "~/Library/Caches/Homebrew"),
                WatchedDirectory(label: "pnpm Store", path: "~/Library/pnpm/store"),
                WatchedDirectory(label: "npm Cache", path: "~/.npm"),
                WatchedDirectory(label: "Cargo Cache", path: "~/.cargo"),
                WatchedDirectory(label: "Bun Cache", path: "~/.bun"),
                WatchedDirectory(label: "Go Build Cache", path: "~/Library/Caches/go-build"),
            ]
        ),
        WatchPreset(
            id: "ai-agents",
            name: "AI Agents & CLI Tools",
            description: "Local agent binaries, chat stores, and agent logs (~/.codex, ~/.cursor, ~/.local/bin, ~/.gemini).",
            entries: [
                WatchedDirectory(label: "Codex Data & Logs", path: "~/.codex", kind: .log, warnMB: 500),
                WatchedDirectory(label: "Cursor State", path: "~/.cursor"),
                WatchedDirectory(label: "Local Binaries", path: "~/.local/bin", warnMB: 1024),
                WatchedDirectory(label: "Gemini CLI Data", path: "~/.gemini"),
            ]
        ),
        WatchPreset(
            id: "app-caches",
            name: "App & Updater Caches",
            description: "User application caches (including Electron/ShipIt updaters and browser caches).",
            entries: [
                WatchedDirectory(label: "User Caches", path: "~/Library/Caches", warnMB: 4096),
                WatchedDirectory(label: "Google Caches", path: "~/Library/Caches/Google", warnMB: 1024),
            ]
        ),
        WatchPreset(
            id: "logs",
            name: "Key Logs",
            description: "System user logs and AI agent logs with size warning thresholds.",
            entries: [
                WatchedDirectory(label: "User Logs", path: "~/Library/Logs", kind: .log, warnMB: 500),
                WatchedDirectory(label: "Codex Data & Logs", path: "~/.codex", kind: .log, warnMB: 500),
            ]
        ),
    ]

    public static func find(_ id: String) -> WatchPreset? {
        all.first { $0.id == id }
    }
}

public extension ConfigStore {
    static func canonicalWatchPath(_ path: String) -> String {
        URL(fileURLWithPath: DiskhoundPaths.expandTilde(path), isDirectory: true)
            .standardizedFileURL.path
    }

    @discardableResult
    func addWatchedDirectory(_ entry: WatchedDirectory) throws -> (config: DiskhoundConfig, added: Bool) {
        var cfg = loadConfig()
        let target = Self.canonicalWatchPath(entry.path)
        if let idx = cfg.watchedDirectories.firstIndex(where: { Self.canonicalWatchPath($0.path) == target }) {
            cfg.watchedDirectories[idx] = entry
            try saveConfig(cfg)
            return (cfg, false)
        }
        cfg.watchedDirectories.append(entry)
        try saveConfig(cfg)
        return (cfg, true)
    }

    @discardableResult
    func removeWatchedDirectory(matching query: String) throws -> (config: DiskhoundConfig, removed: [WatchedDirectory]) {
        var cfg = loadConfig()
        let targetPath = Self.canonicalWatchPath(query)
        let lowered = query.lowercased()
        var removed: [WatchedDirectory] = []
        cfg.watchedDirectories.removeAll { item in
            let match = Self.canonicalWatchPath(item.path) == targetPath
                || item.path == query
                || item.label.lowercased() == lowered
            if match { removed.append(item) }
            return match
        }
        if !removed.isEmpty {
            try saveConfig(cfg)
        }
        return (cfg, removed)
    }

    @discardableResult
    func applyWatchPreset(id: String) throws -> (config: DiskhoundConfig, added: [WatchedDirectory])? {
        guard let preset = WatchPreset.find(id) else { return nil }
        var cfg = loadConfig()
        var existing = Set(cfg.watchedDirectories.map { Self.canonicalWatchPath($0.path) })
        var added: [WatchedDirectory] = []
        for entry in preset.entries {
            let canon = Self.canonicalWatchPath(entry.path)
            if existing.insert(canon).inserted {
                cfg.watchedDirectories.append(entry)
                added.append(entry)
            }
        }
        if !added.isEmpty {
            try saveConfig(cfg)
        }
        return (cfg, added)
    }
}
