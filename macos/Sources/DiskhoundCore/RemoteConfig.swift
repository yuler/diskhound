import Foundation

/// Remote companion sync and emergency control settings stored under `[remote]` in `config.toml`.
public struct RemoteConfig: Sendable, Codable, Equatable {
    public static let defaultRelayURL = "https://relay.diskhound.yuler.dev"

    public var enabled: Bool
    public var remoteControl: Bool
    public var relayURL: String
    public var alwaysOn: Bool
    public var heartbeatSeconds: Int
    public var bundleSeconds: Int

    public init(
        enabled: Bool = false,
        remoteControl: Bool = false,
        relayURL: String = RemoteConfig.defaultRelayURL,
        alwaysOn: Bool = false,
        heartbeatSeconds: Int = 180,
        bundleSeconds: Int = 600
    ) {
        self.enabled = enabled
        self.remoteControl = remoteControl
        self.relayURL = relayURL
        self.alwaysOn = alwaysOn
        self.heartbeatSeconds = heartbeatSeconds
        self.bundleSeconds = bundleSeconds
    }
}
