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

public struct RemoteStatusResponse: Sendable, Codable, Equatable {
    public let enabled: Bool
    public let remoteControl: Bool
    public let alwaysOn: Bool
    public let relayURL: String
    public let paired: Bool
    public let deviceId: String?
    public let vaultId: String?

    public init(
        enabled: Bool,
        remoteControl: Bool,
        alwaysOn: Bool,
        relayURL: String,
        paired: Bool,
        deviceId: String? = nil,
        vaultId: String? = nil
    ) {
        self.enabled = enabled
        self.remoteControl = remoteControl
        self.alwaysOn = alwaysOn
        self.relayURL = relayURL
        self.paired = paired
        self.deviceId = deviceId
        self.vaultId = vaultId
    }
}

public struct RemoteLiveStatus: Sendable, Codable, Equatable {
    public let connected: Bool
    public let lastSyncAt: Date?
    public let lastError: String?
    public let vaultId: String?
    public let deviceId: String?

    public init(
        connected: Bool = false,
        lastSyncAt: Date? = nil,
        lastError: String? = nil,
        vaultId: String? = nil,
        deviceId: String? = nil
    ) {
        self.connected = connected
        self.lastSyncAt = lastSyncAt
        self.lastError = lastError
        self.vaultId = vaultId
        self.deviceId = deviceId
    }
}

public struct PairInitResponse: Sendable, Codable, Equatable {
    public let vaultId: String
    public let deviceId: String
    public let relayURL: String
    public let pairingURI: String
}

public struct PairJoinResponse: Sendable, Codable, Equatable {
    public let vaultId: String
    public let deviceId: String
    public let relayURL: String
    public let enabled: Bool
}

public struct RemotePairURIResponse: Sendable, Codable, Equatable {
    public let pairingURI: String
}

public struct RemoteUnpairResponse: Sendable, Codable, Equatable {
    public let unpaired: Bool
}
