import Foundation

public struct DiskhoundPaths: Sendable, Equatable {
    public let configDirectory: URL
    public let dataDirectory: URL
    public let runtimeDirectory: URL

    public var configFile: URL { configDirectory.appendingPathComponent("config.toml") }
    public var cleanupFile: URL { configDirectory.appendingPathComponent("cleanup.toml") }
    public var legacyRecipesFile: URL { configDirectory.appendingPathComponent("recipes.toml") }
    public var historyDB: URL { dataDirectory.appendingPathComponent("history.db") }
    public var daemonLock: URL { runtimeDirectory.appendingPathComponent("daemon.lock") }
    public var daemonSock: URL { runtimeDirectory.appendingPathComponent("daemon.sock") }

    public init(configDirectory: URL, dataDirectory: URL, runtimeDirectory: URL? = nil) {
        self.configDirectory = configDirectory
        self.dataDirectory = dataDirectory
        self.runtimeDirectory = runtimeDirectory ?? dataDirectory
    }

    public static var isDevBundle: Bool {
        if ProcessInfo.processInfo.environment["DISKHOUND_DEV"] == "1" {
            return true
        }
        return Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true
    }

    public static func resolved(
        isDev: Bool,
        home: URL = realHomeDirectory(),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> DiskhoundPaths {
        let configDir = envPath("DISKHOUND_CONFIG_DIR", environment: environment)
            ?? home
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("diskhound", isDirectory: true)

        let dataDir = envPath("DISKHOUND_DATA_DIR", environment: environment)
            ?? home
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent(isDev ? "diskhound-dev" : "diskhound", isDirectory: true)

        let runtimeDir = envPath("DISKHOUND_RUNTIME_DIR", environment: environment) ?? dataDir

        return DiskhoundPaths(
            configDirectory: configDir,
            dataDirectory: dataDir,
            runtimeDirectory: runtimeDir
        )
    }

    public static var `default`: DiskhoundPaths {
        resolved(isDev: isDevBundle)
    }

    public func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: runtimeDirectory, withIntermediateDirectories: true)
    }

    public static func realHomeDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let envHome = environment["DISKHOUND_HOME"], !envHome.isEmpty {
            return URL(fileURLWithPath: envHome, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public static func expandTilde(
        _ path: String,
        home: URL = realHomeDirectory()
    ) -> String {
        if path == "~" {
            return home.path
        }
        if path.hasPrefix("~/") {
            let suffix = String(path.dropFirst(2))
            return home.appendingPathComponent(suffix).path
        }
        return path
    }

    public static func canonicalWatchPath(
        _ rawPath: String,
        home: URL = realHomeDirectory()
    ) -> String {
        URL(fileURLWithPath: expandTilde(rawPath, home: home)).standardizedFileURL.path
    }

    private static func envPath(_ key: String, environment: [String: String]) -> URL? {
        guard let raw = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: expandTilde(raw, home: realHomeDirectory(environment: environment)), isDirectory: true)
    }
}
