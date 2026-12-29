import Foundation

// MARK: - Alert & Monitoring DTOs (matching Rust `cli/` --json output)

public enum DiskAlertLevel: String, Sendable, Codable, Comparable {
    case ok
    case warning
    case critical

    private var rank: Int {
        switch self {
        case .ok: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }

    public static func < (lhs: DiskAlertLevel, rhs: DiskAlertLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    public static func classify(
        hardAvailableGB: Double,
        warningGB: Double,
        criticalGB: Double
    ) -> DiskAlertLevel {
        if hardAvailableGB <= criticalGB {
            return .critical
        } else if hardAvailableGB <= warningGB {
            return .warning
        } else {
            return .ok
        }
    }
}

public struct DiskSnapshot: Sendable, Codable, Equatable {
    public let timestamp: Date
    public let volumePath: String
    public let totalBytes: Int64
    public let hardAvailableBytes: Int64
    public let importantAvailableBytes: Int64
    public let purgeableBytes: Int64
    public let usedBytes: Int64
    public let vmSwapUsedBytes: Int64
    public let vmSwapTotalBytes: Int64
    public let apfsSnapshotCount: Int

    public var hardAvailableGB: Double { ByteFormatting.toGB(hardAvailableBytes) }
    public var purgeableGB: Double { ByteFormatting.toGB(purgeableBytes) }
    public var totalGB: Double { ByteFormatting.toGB(totalBytes) }

    public var usedPercentage: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(totalBytes - hardAvailableBytes) / Double(totalBytes) * 100.0
    }

    public init(
        timestamp: Date = Date(),
        volumePath: String = "/",
        totalBytes: Int64,
        hardAvailableBytes: Int64,
        importantAvailableBytes: Int64,
        purgeableBytes: Int64,
        usedBytes: Int64,
        vmSwapUsedBytes: Int64 = 0,
        vmSwapTotalBytes: Int64 = 0,
        apfsSnapshotCount: Int = 0
    ) {
        self.timestamp = timestamp
        self.volumePath = volumePath
        self.totalBytes = totalBytes
        self.hardAvailableBytes = hardAvailableBytes
        self.importantAvailableBytes = importantAvailableBytes
        self.purgeableBytes = purgeableBytes
        self.usedBytes = usedBytes
        self.vmSwapUsedBytes = vmSwapUsedBytes
        self.vmSwapTotalBytes = vmSwapTotalBytes
        self.apfsSnapshotCount = apfsSnapshotCount
    }
}

public enum ScanStatus: String, Sendable, Codable, Equatable {
    case available
    case missing
    case denied
    case partial
    case failed
}

public struct DirectoryDelta: Sendable, Codable, Equatable, Identifiable {
    public var id: String { label + "::" + path }
    public let label: String
    public let path: String
    public let currentBytes: Int64
    public let hasBaseline: Bool
    public let delta24hBytes: Int64
    public let exists: Bool
    public let status: ScanStatus

    public init(
        label: String,
        path: String,
        currentBytes: Int64,
        hasBaseline: Bool,
        delta24hBytes: Int64,
        exists: Bool,
        status: ScanStatus = .available
    ) {
        self.label = label
        self.path = path
        self.currentBytes = currentBytes
        self.hasBaseline = hasBaseline
        self.delta24hBytes = delta24hBytes
        self.exists = exists
        self.status = status
    }
}

// MARK: - Event Log DTOs

public enum EventType: String, Sendable, Codable, CaseIterable {
    case spike
    case alert
    case cleanup
    case config
}

public enum EventSeverity: String, Sendable, Codable, CaseIterable {
    case info
    case warning
    case critical
}

public struct DiskhoundEvent: Sendable, Codable, Equatable, Identifiable {
    public let id: Int64
    public let timestamp: Date
    public let type: EventType
    public let severity: EventSeverity
    public let title: String
    public let summary: String
    public let payloadJSON: String

    public init(
        id: Int64 = 0,
        timestamp: Date = Date(),
        type: EventType,
        severity: EventSeverity,
        title: String,
        summary: String,
        payloadJSON: String = "{}"
    ) {
        self.id = id
        self.timestamp = timestamp
        self.type = type
        self.severity = severity
        self.title = title
        self.summary = summary
        self.payloadJSON = payloadJSON
    }
}

// MARK: - Attribution & Preset DTOs

public enum AttributionScope: String, Sendable, Codable {
    case safe = "safe"
    case fullHome = "full-home"
}

public struct AttributionBucket: Sendable, Codable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let bytes: Int64
    public let fileCount: Int
}

public struct AttributionFile: Sendable, Codable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let bytes: Int64
    public let modifiedAt: Date
}

public struct AttributionReport: Sendable, Codable, Equatable {
    public let timestamp: Date
    public let hours: Double
    public let scope: AttributionScope
    public let scannedRoots: [String]
    public let currentHardAvailableBytes: Int64
    public let headroomDeltaBytes: Int64?
    public let vmSwapUsedBytes: Int64
    public let vmSwapTotalBytes: Int64
    public let vmSwapDeltaBytes: Int64?
    public let apfsSnapshotCount: Int
    public let totalAttributedBytes: Int64
    public let topBuckets: [AttributionBucket]
    public let topFiles: [AttributionFile]
}

public struct WatchPreset: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let description: String
    public let entries: [WatchedDirectory]
}

// MARK: - Alert Payload & CLI Response Envelopes

public struct AlertPayload: Sendable, Codable, Equatable {
    public let event: String
    public let level: DiskAlertLevel
    public let title: String
    public let body: String
    public let host: String
    public let volumePath: String
    public let hardAvailableBytes: Int64
    public let hardAvailableGB: Double
    public let purgeableBytes: Int64
    public let purgeableGB: Double
    public let totalBytes: Int64
    public let warningGB: Double
    public let criticalGB: Double
    public let topDirectories: [DirectoryDelta]
    public let timestamp: Date
}

public struct StatusResponse: Sendable, Codable, Equatable {
    public let level: DiskAlertLevel
    public let snapshot: DiskSnapshot
    public let warningGB: Double
    public let criticalGB: Double
    public let watchedDirectories: [DirectoryDelta]
}

public struct ScanResponse: Sendable, Codable, Equatable {
    public let level: DiskAlertLevel
    public let snapshot: DiskSnapshot
    public let directoryCount: Int
    public let spikeEvent: DiskhoundEvent?
}

public struct ConfigResponse: Sendable, Codable, Equatable {
    public let configFile: String
    public let cleanupFile: String
    public let historyDB: String
    public let runtimeDir: String
    public let config: DiskhoundConfig
}

public struct CleanupItemResponse: Sendable, Codable, Equatable {
    public let recipe: CleanupRecipe
    public let estimatedBytes: Int64?
}

public struct CleanRunResponse: Sendable, Codable, Equatable {
    public let recipe: CleanupRecipe
    public let result: CleanupRunResult
}

public struct TestAlertResponse: Sendable, Codable, Equatable {
    public let payload: AlertPayload
    public let delivered: Bool
    public let errors: [String]
}

public struct WatchPresetApplyResponse: Sendable, Codable, Equatable {
    public let preset: String
    public let added: [WatchedDirectory]
}

public struct DaemonStatusResponse: Sendable, Codable, Equatable {
    public let running: Bool
    public let pid: UInt32?
    public let lockPath: String
    public let socketPath: String
    public let socketResponsive: Bool
    public let remote: RemoteLiveStatus?
}

// MARK: - JSON Coding (RFC3339 / ISO-8601 with optional fractional seconds)

public enum CLIJSONCoding {
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = parseISO8601(raw) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 timestamp: \(raw)"
            )
        }
        return decoder
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func parseISO8601(_ raw: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: raw) {
            return date
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}
