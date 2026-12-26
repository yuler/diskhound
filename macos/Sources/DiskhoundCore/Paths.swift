import Foundation

public struct DiskhoundPaths: Sendable {
    public let configDirectory: URL
    public let dataDirectory: URL

    public var configFile: URL { configDirectory.appendingPathComponent("config.toml") }
    public var cleanupFile: URL { configDirectory.appendingPathComponent("cleanup.toml") }
    public var legacyRecipesFile: URL { configDirectory.appendingPathComponent("recipes.toml") }
    public var historyDB: URL { dataDirectory.appendingPathComponent("history.db") }

    public init(configDirectory: URL, dataDirectory: URL) {
        self.configDirectory = configDirectory
        self.dataDirectory = dataDirectory
    }

    public static var isDevBundle: Bool {
        if ProcessInfo.processInfo.environment["DISKHOUND_DEV"] == "1" {
            return true
        }
        return Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true
    }

    public static func resolved(isDev: Bool, home: URL = realHomeDirectory()) -> DiskhoundPaths {
        let configDir = home
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("diskhound", isDirectory: true)
        let dataDir = home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(isDev ? "diskhound-dev" : "diskhound", isDirectory: true)
        return DiskhoundPaths(configDirectory: configDir, dataDirectory: dataDir)
    }

    public static var `default`: DiskhoundPaths {
        resolved(isDev: isDevBundle)
    }

    public func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
    }

    public static func realHomeDirectory() -> URL {
        if let envHome = ProcessInfo.processInfo.environment["DISKHOUND_HOME"], !envHome.isEmpty {
            return URL(fileURLWithPath: envHome, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public static func expandTilde(_ path: String) -> String {
        if path == "~" {
            return realHomeDirectory().path
        }
        if path.hasPrefix("~/") {
            let suffix = String(path.dropFirst(2))
            return realHomeDirectory().appendingPathComponent(suffix).path
        }
        return path
    }
}
