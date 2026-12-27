import DiskhoundSync
import Foundation

// MARK: - Severity Sorting

public enum HostSortBucket: Int, Sendable, Comparable {
    case critical = 0
    case warning = 1
    case ok = 2
    case offline = 3

    public static func < (lhs: HostSortBucket, rhs: HostSortBucket) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public protocol HostSortable {
    var online: Bool { get }
    var alertLevel: AlertSeverityLevel { get }
    var hardAvailableBytes: UInt64 { get }
    var sortDisplayName: String { get }
}

extension CachedHostState: HostSortable {
    public var alertLevel: AlertSeverityLevel {
        snapshot?.alertLevel ?? .ok
    }

    public var hardAvailableBytes: UInt64 {
        snapshot?.hardAvailableBytes ?? UInt64.max
    }

    public var sortDisplayName: String {
        displayName
    }
}

// MARK: - Formatting Helpers

public enum HostFormatting {
    private static let bytesPerMB: Double = 1_000_000
    private static let bytesPerGB: Double = 1_000_000_000
    private static let bytesPerTB: Double = 1_000_000_000_000

    public static func sortBucket(online: Bool, alertLevel: AlertSeverityLevel) -> HostSortBucket {
        guard online else { return .offline }
        switch alertLevel {
        case .critical:
            return .critical
        case .warning:
            return .warning
        case .ok:
            return .ok
        }
    }

    /// Sorts hosts strictly by severity (`critical` -> `warning` -> `ok` -> `offline`),
    /// breaking ties by lowest hard-available bytes and then host name.
    public static func sortHosts<T: HostSortable>(_ hosts: [T]) -> [T] {
        hosts.sorted { lhs, rhs in
            let leftBucket = sortBucket(online: lhs.online, alertLevel: lhs.alertLevel)
            let rightBucket = sortBucket(online: rhs.online, alertLevel: rhs.alertLevel)
            if leftBucket != rightBucket {
                return leftBucket < rightBucket
            }
            if lhs.hardAvailableBytes != rhs.hardAvailableBytes {
                return lhs.hardAvailableBytes < rhs.hardAvailableBytes
            }
            return lhs.sortDisplayName.localizedCaseInsensitiveCompare(rhs.sortDisplayName) == .orderedAscending
        }
    }

    public static func formatBytes(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value >= bytesPerTB {
            return String(format: "%.2f TB", value / bytesPerTB)
        }
        if value >= bytesPerGB {
            return String(format: "%.1f GB", value / bytesPerGB)
        }
        if value >= bytesPerMB {
            return String(format: "%.0f MB", value / bytesPerMB)
        }
        return "\(bytes) B"
    }

    public static func formatGigabytesNumber(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / bytesPerGB
        if gb >= 100 {
            return String(format: "%.0f", gb)
        }
        return String(format: "%.1f", gb)
    }

    public static func formatSignedDelta(_ deltaBytes: Int64) -> String {
        if deltaBytes == 0 {
            return "0 MB"
        }
        let sign = deltaBytes > 0 ? "+" : "-"
        let magnitude = UInt64(deltaBytes.magnitude)
        return "\(sign)\(formatBytes(magnitude))"
    }

    public static func usedRatio(totalBytes: UInt64, hardAvailableBytes: UInt64) -> Double {
        guard totalBytes > 0 else { return 0 }
        let clampedAvailable = min(hardAvailableBytes, totalBytes)
        let used = totalBytes - clampedAvailable
        return Double(used) / Double(totalBytes)
    }

    public static func formatRelativeTime(_ date: Date, relativeTo now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 15 {
            return "Just now"
        }
        if seconds < 60 {
            return "\(seconds)s ago"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours)h ago"
        }
        let days = hours / 24
        return "\(days)d ago"
    }
}
