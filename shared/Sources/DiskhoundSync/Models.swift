import Foundation

// MARK: - Shared JSON Coding

/// Canonical ISO-8601 JSON encoder/decoder shared across macOS, iOS, and the TypeScript relay.
public enum DiskhoundJSON {
    private static let fractionalFormatter = Date.ISO8601FormatStyle(
        includingFractionalSeconds: true
    )
    private static let wholeSecondFormatter = Date.ISO8601FormatStyle(
        includingFractionalSeconds: false
    )

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(fractionalFormatter.format(date))
        }
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let parsed = try? fractionalFormatter.parse(raw) {
                return parsed
            }
            if let parsed = try? wholeSecondFormatter.parse(raw) {
                return parsed
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 date string: \(raw)"
            )
        }
        return decoder
    }
}

// MARK: - Core Enums

public enum DeviceRole: String, Sendable, Codable, Equatable {
    case host
    case client
}

public enum AlertSeverityLevel: String, Sendable, Codable, Equatable {
    case ok
    case warning
    case critical
}

public enum RemoteCleanupRisk: String, Sendable, Codable, Equatable {
    case safe
    case moderate
    case caution
}

public enum PayloadType: String, Sendable, Codable, Equatable {
    case snapshot
    case bundle
    case event
    case command
    case commandResult = "command_result"
    case push
}

// MARK: - Telemetry & Detail DTOs

public struct SnapshotPayload: Sendable, Codable, Equatable {
    public let timestamp: Date
    public let hostName: String
    public let osName: String
    public let volumePath: String
    public let totalBytes: UInt64
    public let hardAvailableBytes: UInt64
    public let purgeableBytes: UInt64
    public let vmSwapUsedBytes: UInt64
    public let vmSwapTotalBytes: UInt64
    public let apfsSnapshotCount: Int
    public let alertLevel: AlertSeverityLevel
    public let remoteControlEnabled: Bool
    public let alwaysOn: Bool

    public init(
        timestamp: Date,
        hostName: String,
        osName: String,
        volumePath: String,
        totalBytes: UInt64,
        hardAvailableBytes: UInt64,
        purgeableBytes: UInt64,
        vmSwapUsedBytes: UInt64,
        vmSwapTotalBytes: UInt64,
        apfsSnapshotCount: Int,
        alertLevel: AlertSeverityLevel,
        remoteControlEnabled: Bool,
        alwaysOn: Bool
    ) {
        self.timestamp = timestamp
        self.hostName = hostName
        self.osName = osName
        self.volumePath = volumePath
        self.totalBytes = totalBytes
        self.hardAvailableBytes = hardAvailableBytes
        self.purgeableBytes = purgeableBytes
        self.vmSwapUsedBytes = vmSwapUsedBytes
        self.vmSwapTotalBytes = vmSwapTotalBytes
        self.apfsSnapshotCount = apfsSnapshotCount
        self.alertLevel = alertLevel
        self.remoteControlEnabled = remoteControlEnabled
        self.alwaysOn = alwaysOn
    }
}

public struct HistoryPoint: Sendable, Codable, Equatable {
    public let timestamp: Date
    public let hardAvailableBytes: UInt64
    public let purgeableBytes: UInt64
    public let vmSwapUsedBytes: UInt64

    public init(
        timestamp: Date,
        hardAvailableBytes: UInt64,
        purgeableBytes: UInt64,
        vmSwapUsedBytes: UInt64
    ) {
        self.timestamp = timestamp
        self.hardAvailableBytes = hardAvailableBytes
        self.purgeableBytes = purgeableBytes
        self.vmSwapUsedBytes = vmSwapUsedBytes
    }
}

public struct WatchedDirectorySummary: Sendable, Codable, Equatable {
    public let label: String
    public let path: String
    public let currentBytes: UInt64
    public let delta24hBytes: Int64
    public let kind: String

    public init(
        label: String,
        path: String,
        currentBytes: UInt64,
        delta24hBytes: Int64,
        kind: String
    ) {
        self.label = label
        self.path = path
        self.currentBytes = currentBytes
        self.delta24hBytes = delta24hBytes
        self.kind = kind
    }
}

/// Safe wire metadata for cleanup recipes. Deliberately excludes shell commands.
public struct RemoteCleanupMetadata: Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let description: String
    public let risk: RemoteCleanupRisk
    public let estimatedReclaimableBytes: UInt64?
    public let allowRemote: Bool
    public let isCustom: Bool
    public let pinnedQuickAction: Bool

    public init(
        id: String,
        name: String,
        description: String,
        risk: RemoteCleanupRisk,
        estimatedReclaimableBytes: UInt64?,
        allowRemote: Bool,
        isCustom: Bool,
        pinnedQuickAction: Bool
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.risk = risk
        self.estimatedReclaimableBytes = estimatedReclaimableBytes
        self.allowRemote = allowRemote
        self.isCustom = isCustom
        self.pinnedQuickAction = pinnedQuickAction
    }
}

public struct DetailBundle: Sendable, Codable, Equatable {
    public let generatedAt: Date
    public let history24h: [HistoryPoint]
    public let history7d: [HistoryPoint]
    public let watchedDirectories: [WatchedDirectorySummary]
    public let cleanups: [RemoteCleanupMetadata]

    public init(
        generatedAt: Date,
        history24h: [HistoryPoint],
        history7d: [HistoryPoint],
        watchedDirectories: [WatchedDirectorySummary],
        cleanups: [RemoteCleanupMetadata]
    ) {
        self.generatedAt = generatedAt
        self.history24h = history24h
        self.history7d = history7d
        self.watchedDirectories = watchedDirectories
        self.cleanups = cleanups
    }
}

public struct EventPayload: Sendable, Codable, Equatable {
    public let id: String
    public let timestamp: Date
    public let type: String
    public let severity: AlertSeverityLevel
    public let title: String
    public let summary: String
    public let attributionSummary: String?

    public init(
        id: String,
        timestamp: Date,
        type: String,
        severity: AlertSeverityLevel,
        title: String,
        summary: String,
        attributionSummary: String?
    ) {
        self.id = id
        self.timestamp = timestamp
        self.type = type
        self.severity = severity
        self.title = title
        self.summary = summary
        self.attributionSummary = attributionSummary
    }
}

// MARK: - Command & Result DTOs

public enum CommandAction: String, Sendable, Codable, Equatable {
    case refresh = "refresh"
    case cleanupRun = "cleanup.run"
    case cleanupCancel = "cleanup.cancel"
}

public struct CommandPayload: Sendable, Codable, Equatable {
    public let commandId: String
    public let targetDeviceId: String
    public let action: CommandAction
    public let recipeId: String?
    public let issuedAt: Date
    public let expiresAt: Date

    public init(
        commandId: String,
        targetDeviceId: String,
        action: CommandAction,
        recipeId: String? = nil,
        issuedAt: Date,
        expiresAt: Date
    ) {
        self.commandId = commandId
        self.targetDeviceId = targetDeviceId
        self.action = action
        self.recipeId = recipeId
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
    }
}

public enum CommandRunState: String, Sendable, Codable, Equatable {
    case running
    case succeeded
    case failed
    case canceled
}

public struct CommandResult: Sendable, Codable, Equatable {
    public let commandId: String
    public let state: CommandRunState
    public let exitCode: Int32?
    public let reclaimedBytes: Int64?
    public let durationSeconds: Double?
    public let message: String?
    public let updatedAt: Date

    public init(
        commandId: String,
        state: CommandRunState,
        exitCode: Int32? = nil,
        reclaimedBytes: Int64? = nil,
        durationSeconds: Double? = nil,
        message: String? = nil,
        updatedAt: Date
    ) {
        self.commandId = commandId
        self.state = state
        self.exitCode = exitCode
        self.reclaimedBytes = reclaimedBytes
        self.durationSeconds = durationSeconds
        self.message = message
        self.updatedAt = updatedAt
    }
}

// MARK: - Push Alert DTOs

public struct PushQuickActionHint: Sendable, Codable, Equatable {
    public let recipeId: String
    public let name: String

    public init(recipeId: String, name: String) {
        self.recipeId = recipeId
        self.name = name
    }
}

public struct PushAlertPayload: Sendable, Codable, Equatable {
    public let deviceId: String
    public let hostName: String
    public let title: String
    public let body: String
    public let level: AlertSeverityLevel
    public let eventType: String
    public let timestamp: Date
    public let quickActions: [PushQuickActionHint]

    public init(
        deviceId: String,
        hostName: String,
        title: String,
        body: String,
        level: AlertSeverityLevel,
        eventType: String,
        timestamp: Date,
        quickActions: [PushQuickActionHint]
    ) {
        self.deviceId = deviceId
        self.hostName = hostName
        self.title = title
        self.body = body
        self.level = level
        self.eventType = eventType
        self.timestamp = timestamp
        self.quickActions = quickActions
    }
}

// MARK: - E2EE Envelope & Realtime WebSocket Frames

public struct EncryptedEnvelope: Sendable, Codable, Equatable {
    public let v: Int
    public let nonce: String
    public let ciphertext: String
    public let tag: String
    public let aad: String

    public init(
        v: Int = 1,
        nonce: String,
        ciphertext: String,
        tag: String,
        aad: String
    ) {
        self.v = v
        self.nonce = nonce
        self.ciphertext = ciphertext
        self.tag = tag
        self.aad = aad
    }
}

// Realtime WebSocket frames (`RelayWSFrame`) live in `RelayWSFrame.swift`.
