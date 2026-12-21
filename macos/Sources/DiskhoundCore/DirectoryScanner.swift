import Foundation

public struct DirectorySample: Sendable, Codable, Equatable, Identifiable {
    public var id: String { label + "::" + path }
    public let timestamp: Date
    public let label: String
    public let path: String
    public let sizeBytes: Int64
    public let exists: Bool

    public init(timestamp: Date = Date(), label: String, path: String, sizeBytes: Int64, exists: Bool) {
        self.timestamp = timestamp
        self.label = label
        self.path = path
        self.sizeBytes = sizeBytes
        self.exists = exists
    }
}

public struct DirectoryDelta: Sendable, Codable, Equatable, Identifiable {
    public var id: String { label + "::" + path }
    public let label: String
    public let path: String
    public let currentBytes: Int64
    public let delta24hBytes: Int64
    public let exists: Bool

    public init(label: String, path: String, currentBytes: Int64, delta24hBytes: Int64, exists: Bool) {
        self.label = label
        self.path = path
        self.currentBytes = currentBytes
        self.delta24hBytes = delta24hBytes
        self.exists = exists
    }
}

public enum DirectoryScanner {
    /// Measures each watched directory using `/usr/bin/du -sk` for accurate APFS allocated block sizes.
    public static func scan(entries: [WatchedDirectory], timestamp: Date = Date()) -> [DirectorySample] {
        entries.map { entry in
            let expanded = DiskhoundPaths.expandTilde(entry.path)
            guard FileManager.default.fileExists(atPath: expanded) else {
                return DirectorySample(
                    timestamp: timestamp,
                    label: entry.label,
                    path: entry.path,
                    sizeBytes: 0,
                    exists: false
                )
            }
            let bytes = measuredBytes(atPath: expanded)
            return DirectorySample(
                timestamp: timestamp,
                label: entry.label,
                path: entry.path,
                sizeBytes: bytes ?? 0,
                exists: bytes != nil
            )
        }
    }

    public static func measureDirectoryBytes(atPath path: String) -> Int64 {
        measuredBytes(atPath: path) ?? 0
    }

    private static func measuredBytes(atPath path: String) -> Int64? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-sk", path]

        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let data = stdout.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if path.hasSuffix("/.Trash"), process.terminationStatus != 0 { return nil }
            guard let output = String(data: data, encoding: .utf8) else { return nil }
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if let firstToken = trimmed.split(whereSeparator: { $0 == "\t" || $0 == " " }).first,
               let kb = Int64(firstToken) {
                return kb * 1024
            }
        } catch {
            return nil
        }
        return nil
    }

    /// Sums the current disk usage across multiple paths (for estimating cleanup recipe savings).
    public static func estimatePathsBytes(_ paths: [String]) -> Int64 {
        var total: Int64 = 0
        for rawPath in paths {
            let expanded = DiskhoundPaths.expandTilde(rawPath)
            guard FileManager.default.fileExists(atPath: expanded) else { continue }
            total += measureDirectoryBytes(atPath: expanded)
        }
        return total
    }
}
