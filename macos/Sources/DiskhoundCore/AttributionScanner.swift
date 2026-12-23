import Foundation
import Darwin

public enum AttributionScope: String, Sendable, Codable {
    case safe
    case fullHome = "full-home"
}

public struct AttributionBucket: Sendable, Codable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let bytes: Int64
    public let fileCount: Int

    public init(path: String, bytes: Int64, fileCount: Int) {
        self.path = path
        self.bytes = bytes
        self.fileCount = fileCount
    }
}

public struct AttributionFile: Sendable, Codable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let bytes: Int64
    public let modifiedAt: Date

    public init(path: String, bytes: Int64, modifiedAt: Date) {
        self.path = path
        self.bytes = bytes
        self.modifiedAt = modifiedAt
    }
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

    public init(
        timestamp: Date = Date(),
        hours: Double,
        scope: AttributionScope,
        scannedRoots: [String],
        currentHardAvailableBytes: Int64,
        headroomDeltaBytes: Int64?,
        vmSwapUsedBytes: Int64,
        vmSwapTotalBytes: Int64,
        vmSwapDeltaBytes: Int64?,
        apfsSnapshotCount: Int,
        totalAttributedBytes: Int64,
        topBuckets: [AttributionBucket],
        topFiles: [AttributionFile]
    ) {
        self.timestamp = timestamp
        self.hours = hours
        self.scope = scope
        self.scannedRoots = scannedRoots
        self.currentHardAvailableBytes = currentHardAvailableBytes
        self.headroomDeltaBytes = headroomDeltaBytes
        self.vmSwapUsedBytes = vmSwapUsedBytes
        self.vmSwapTotalBytes = vmSwapTotalBytes
        self.vmSwapDeltaBytes = vmSwapDeltaBytes
        self.apfsSnapshotCount = apfsSnapshotCount
        self.totalAttributedBytes = totalAttributedBytes
        self.topBuckets = topBuckets
        self.topFiles = topFiles
    }
}

public enum AttributionScanner {
    /// Non-TCC hot roots that can be scanned in background without macOS permission popups.
    public static let safeRelativeRoots: [String] = [
        "~/Library/Caches",
        "~/Library/Logs",
        "~/Library/Developer",
        "~/.local",
        "~/.cache",
        "~/.codex",
        "~/.cursor",
        "~/.gemini",
        "~/.npm",
        "~/.bun",
        "~/.cargo",
        "~/Projects",
    ]

    public static func resolvedRoots(
        scope: AttributionScope,
        extraRoots: [String] = [],
        homeDirectory: URL = DiskhoundPaths.realHomeDirectory(),
        includeSystemTemp: Bool = true
    ) -> [String] {
        let resolvedHome = homeDirectory.resolvingSymlinksInPath()
        var raw: [String] = []
        switch scope {
        case .safe:
            for rel in safeRelativeRoots {
                raw.append(expand(rel, home: resolvedHome))
            }
            if includeSystemTemp {
                let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
                raw.append(tmp.path)
                raw.append(tmp.deletingLastPathComponent().appendingPathComponent("C").path)
            }
            for extra in extraRoots {
                raw.append(URL(fileURLWithPath: expand(extra, home: resolvedHome)).resolvingSymlinksInPath().path)
            }
        case .fullHome:
            raw.append(resolvedHome.path)
            if includeSystemTemp {
                let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
                raw.append(tmp.path)
                raw.append(tmp.deletingLastPathComponent().appendingPathComponent("C").path)
            }
            for extra in extraRoots {
                raw.append(URL(fileURLWithPath: expand(extra, home: resolvedHome)).resolvingSymlinksInPath().path)
            }
        }
        let fm = FileManager.default
        let existing = raw.filter { fm.fileExists(atPath: $0) }
        return DirectoryScanner.distinctRoots(existing)
    }

    public static func diagnose(
        hours: Double = 24.0,
        scope: AttributionScope = .safe,
        extraRoots: [String] = [],
        historyStore: HistoryStore? = nil,
        snapshot: DiskSnapshot? = nil,
        volumePath: String = "/",
        homeDirectory: URL = DiskhoundPaths.realHomeDirectory(),
        includeSystemTemp: Bool = true,
        maxBuckets: Int = 15,
        maxFiles: Int = 15,
        minFileBytes: Int64 = 10 * 1024 * 1024,
        now: Date = Date()
    ) -> AttributionReport {
        let current = snapshot ?? (try? DiskMetrics.sample(volumePath: volumePath)) ?? DiskSnapshot(
            timestamp: now,
            volumePath: volumePath,
            totalBytes: 0,
            hardAvailableBytes: 0,
            importantAvailableBytes: 0,
            purgeableBytes: 0,
            usedBytes: 0
        )

        var headroomDelta: Int64? = nil
        var swapDelta: Int64? = nil
        if let historyStore,
           let samples = try? historyStore.fetchDiskSamples(since: now.addingTimeInterval(-hours * 3600.0)),
           let earliest = samples.first {
            headroomDelta = current.hardAvailableBytes - earliest.hardAvailableBytes
            if earliest.vmSwapTotalBytes > 0 || current.vmSwapTotalBytes > 0 {
                swapDelta = current.vmSwapTotalBytes - earliest.vmSwapTotalBytes
            }
        }

        let resolvedHome = URL(fileURLWithPath: canonicalPath(homeDirectory.path), isDirectory: true)
        let roots = resolvedRoots(
            scope: scope,
            extraRoots: extraRoots,
            homeDirectory: resolvedHome,
            includeSystemTemp: includeSystemTemp
        )
        let cutoff = now.timeIntervalSince1970 - max(60.0, hours * 3600.0)
        let homePath = resolvedHome.path

        var bucketBytes: [String: Int64] = [:]
        var bucketCounts: [String: Int] = [:]
        var topFiles: [AttributionFile] = []
        var totalBytes: Int64 = 0

        for root in roots {
            scanRoot(
                root,
                homePath: homePath,
                cutoff: cutoff,
                minFileBytes: minFileBytes,
                bucketBytes: &bucketBytes,
                bucketCounts: &bucketCounts,
                topFiles: &topFiles,
                totalBytes: &totalBytes
            )
        }

        let sortedBuckets = bucketBytes
            .map { AttributionBucket(path: $0.key, bytes: $0.value, fileCount: bucketCounts[$0.key] ?? 0) }
            .sorted { $0.bytes > $1.bytes }
            .prefix(maxBuckets)

        let sortedFiles = topFiles
            .sorted { $0.bytes > $1.bytes }
            .prefix(maxFiles)

        return AttributionReport(
            timestamp: now,
            hours: hours,
            scope: scope,
            scannedRoots: roots.map { displayPath($0, homePath: homePath) },
            currentHardAvailableBytes: current.hardAvailableBytes,
            headroomDeltaBytes: headroomDelta,
            vmSwapUsedBytes: current.vmSwapUsedBytes,
            vmSwapTotalBytes: current.vmSwapTotalBytes,
            vmSwapDeltaBytes: swapDelta,
            apfsSnapshotCount: current.apfsSnapshotCount,
            totalAttributedBytes: totalBytes,
            topBuckets: Array(sortedBuckets),
            topFiles: Array(sortedFiles)
        )
    }

    private static func scanRoot(
        _ root: String,
        homePath: String,
        cutoff: TimeInterval,
        minFileBytes: Int64,
        bucketBytes: inout [String: Int64],
        bucketCounts: inout [String: Int],
        topFiles: inout [AttributionFile],
        totalBytes: inout Int64
    ) {
        let rootURL = URL(fileURLWithPath: root, isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants]
        ) else { return }

        while let item = enumerator.nextObject() as? URL {
            let path = canonicalPath(item.path)
            var st = stat()
            guard lstat(path, &st) == 0 else { continue }
            let mode = st.st_mode & S_IFMT
            guard mode == S_IFREG else { continue }
            let mtime = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
            guard mtime >= cutoff else { continue }

            let allocated = Int64(st.st_blocks) * 512
            guard allocated > 0 else { continue }
            totalBytes += allocated

            let bucket = bucketKey(for: path, homePath: homePath)
            bucketBytes[bucket, default: 0] += allocated
            bucketCounts[bucket, default: 0] += 1

            if allocated >= minFileBytes {
                topFiles.append(AttributionFile(
                    path: displayPath(path, homePath: homePath),
                    bytes: allocated,
                    modifiedAt: Date(timeIntervalSince1970: mtime)
                ))
            }
        }
    }

    static func bucketKey(for path: String, homePath: String) -> String {
        let prefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
        if path.hasPrefix(prefix) {
            let rel = String(path.dropFirst(prefix.count))
            let parts = rel.split(separator: "/").map(String.init)
            guard let first = parts.first else { return "~" }
            if first == "Library", parts.count >= 3,
               ["Caches", "Application Support", "Developer", "Containers", "Group Containers", "Logs"].contains(parts[1]) {
                return "~/" + parts.prefix(3).joined(separator: "/")
            }
            if ["Library", ".local", ".cache", "Projects", ".codex", ".cursor", ".gemini", ".config"].contains(first),
               parts.count >= 2 {
                return "~/" + parts.prefix(2).joined(separator: "/")
            }
            return "~/" + first
        }
        let parts = path.split(separator: "/").map(String.init)
        if parts.count >= 5, parts[0] == "private", parts[1] == "var", parts[2] == "folders" {
            return "/private/var/folders/.../" + parts.dropFirst(5).prefix(2).joined(separator: "/")
        }
        // canonicalPath strips the /private prefix, so temp paths arrive as /var/folders/...
        if parts.count >= 4, parts[0] == "var", parts[1] == "folders" {
            return "/var/folders/.../" + parts.dropFirst(4).prefix(2).joined(separator: "/")
        }
        return "/" + parts.prefix(3).joined(separator: "/")
    }

    private static func displayPath(_ path: String, homePath: String) -> String {
        let prefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
        if path == homePath { return "~" }
        if path.hasPrefix(prefix) { return "~/" + path.dropFirst(prefix.count) }
        return path
    }

    private static func canonicalPath(_ path: String) -> String {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        if std.hasPrefix("/private/var/") {
            return String(std.dropFirst("/private".count))
        }
        if std.hasPrefix("/private/tmp/") {
            return String(std.dropFirst("/private".count))
        }
        return std
    }

    private static func expand(_ path: String, home: URL) -> String {
        if path == "~" { return home.path }
        if path.hasPrefix("~/") {
            return home.appendingPathComponent(String(path.dropFirst(2))).path
        }
        return path
    }
}
