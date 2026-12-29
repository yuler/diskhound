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
}
