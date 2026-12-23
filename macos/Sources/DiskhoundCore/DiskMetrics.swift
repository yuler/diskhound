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
    /// macOS VM swap currently used (bytes) from `vm.swapusage`.
    public let vmSwapUsedBytes: Int64
    /// macOS VM swap allocated total (bytes) from `vm.swapusage`.
    public let vmSwapTotalBytes: Int64
    /// Count of local APFS / Time Machine snapshots on this volume.
    public let apfsSnapshotCount: Int

    public var hardAvailableGB: Double { ByteFormatting.toGB(hardAvailableBytes) }
    public var purgeableGB: Double { ByteFormatting.toGB(purgeableBytes) }
    public var totalGB: Double { ByteFormatting.toGB(totalBytes) }
    public var vmSwapUsedGB: Double { ByteFormatting.toGB(vmSwapUsedBytes) }
    public var vmSwapTotalGB: Double { ByteFormatting.toGB(vmSwapTotalBytes) }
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

public enum DiskMetricsError: Error, LocalizedError {
    case statfsFailed(path: String, errno: Int32)

    public var errorDescription: String? {
        switch self {
        case .statfsFailed(let path, let code):
            return "statfs failed for \(path): \(String(cString: strerror(code)))"
        }
    }
}

private final class SnapshotCountCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: (timestamp: Date, count: Int)] = [:]

    func get(volumePath: String, maxAge: TimeInterval, now: Date) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard let hit = entries[volumePath], now.timeIntervalSince(hit.timestamp) < maxAge else {
            return nil
        }
        return hit.count
    }

    func set(volumePath: String, count: Int, now: Date) {
        lock.lock()
        entries[volumePath] = (now, count)
        lock.unlock()
    }
}

public enum DiskMetrics {
    private static let snapshotCache = SnapshotCountCache()

    /// Captures root volume (or specified volume) APFS disk headroom, VM swap, and local snapshot metrics.
    public static func sample(volumePath: String = "/", forceSnapshotCheck: Bool = false) throws -> DiskSnapshot {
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

        let swap = sampleSwapUsage()
        let now = Date()
        let snapshotCount = sampleAPFSSnapshotCount(
            volumePath: volumePath,
            force: forceSnapshotCheck,
            now: now
        )

        return DiskSnapshot(
            timestamp: now,
            volumePath: volumePath,
            totalBytes: totalBytes,
            hardAvailableBytes: hardAvailableBytes,
            importantAvailableBytes: importantAvailable,
            purgeableBytes: purgeableBytes,
            usedBytes: usedBytes,
            vmSwapUsedBytes: swap.used,
            vmSwapTotalBytes: swap.total,
            apfsSnapshotCount: snapshotCount
        )
    }

    /// Reads macOS VM swap usage via `sysctlbyname("vm.swapusage")` without spawning a subprocess.
    public static func sampleSwapUsage() -> (used: Int64, total: Int64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        let rc = sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        guard rc == 0 else { return (0, 0) }
        return (
            used: Int64(clamping: usage.xsu_used),
            total: Int64(clamping: usage.xsu_total)
        )
    }

    /// Counts APFS local Time Machine snapshots on the given volume (cached for 5 minutes by default).
    public static func sampleAPFSSnapshotCount(
        volumePath: String = "/",
        force: Bool = false,
        now: Date = Date()
    ) -> Int {
        if !force, let cached = snapshotCache.get(volumePath: volumePath, maxAge: 300, now: now) {
            return cached
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
        process.arguments = ["listlocalsnapshots", volumePath]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let count: Int
        do {
            try process.run()
            let data = stdout.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                let text = String(decoding: data, as: UTF8.self)
                count = text.split(whereSeparator: \.isNewline)
                    .filter { $0.contains("com.apple.TimeMachine.") }
                    .count
            } else {
                count = 0
            }
        } catch {
            count = 0
        }
        snapshotCache.set(volumePath: volumePath, count: count, now: now)
        return count
    }
}
