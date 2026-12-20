import Foundation
import Darwin

public struct DiskSnapshot: Sendable, Codable, Equatable {
    public let timestamp: Date
    public let volumePath: String
    public let totalBytes: Int64
    /// Strict non-purgeable available space (matches `df -h /` and ENOSPC behavior).
    public let hardAvailableBytes: Int64
    /// macOS Finder "Available for important usage" (includes APFS purgeable space).
    public let importantAvailableBytes: Int64
    /// APFS purgeable space (importantAvailable - hardAvailable, clamped >= 0).
    public let purgeableBytes: Int64
    public let usedBytes: Int64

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
        usedBytes: Int64
    ) {
        self.timestamp = timestamp
        self.volumePath = volumePath
        self.totalBytes = totalBytes
        self.hardAvailableBytes = hardAvailableBytes
        self.importantAvailableBytes = importantAvailableBytes
        self.purgeableBytes = purgeableBytes
        self.usedBytes = usedBytes
    }
}

public enum DiskMetricsError: Error, LocalizedError {
    case statfsFailed(path: String, errno: Int32)

    public var errorDescription: String? {
        switch self {
        case .statfsFailed(let path, let code):
            return "statfs failed for \(path): \(String(cString: strerror(code)))"
        }
    }
}

public enum DiskMetrics {
    /// Captures root volume (or specified volume) APFS disk headroom metrics.
    public static func sample(volumePath: String = "/") throws -> DiskSnapshot {
        var fs = statfs()
        guard statfs(volumePath, &fs) == 0 else {
            throw DiskMetricsError.statfsFailed(path: volumePath, errno: errno)
        }

        let blockSize = Int64(fs.f_bsize)
        let totalBytes = Int64(fs.f_blocks) * blockSize
        let hardAvailableBytes = Int64(fs.f_bavail) * blockSize
        let usedBytes = max(0, totalBytes - hardAvailableBytes)

        let url = URL(fileURLWithPath: volumePath)
        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        let values = try? url.resourceValues(forKeys: keys)
        let importantAvailable = values?.volumeAvailableCapacityForImportantUsage ?? hardAvailableBytes
        let purgeableBytes = max(0, importantAvailable - hardAvailableBytes)

        return DiskSnapshot(
            timestamp: Date(),
            volumePath: volumePath,
            totalBytes: totalBytes,
            hardAvailableBytes: hardAvailableBytes,
            importantAvailableBytes: importantAvailable,
            purgeableBytes: purgeableBytes,
            usedBytes: usedBytes
        )
    }
}
