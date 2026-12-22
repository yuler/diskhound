import Foundation

public enum ScanStatus: String, Sendable, Codable {
    case available, missing, denied, partial, failed
}

public struct DirectorySample: Sendable, Codable, Equatable, Identifiable {
    public var id: String { label + "::" + path }
    public let timestamp: Date
    public let label: String
    public let path: String
    public let sizeBytes: Int64
    public let exists: Bool
    public let status: ScanStatus

    public init(timestamp: Date = Date(), label: String, path: String, sizeBytes: Int64, exists: Bool, status: ScanStatus? = nil) {
        self.timestamp = timestamp
        self.label = label
        self.path = path
        self.sizeBytes = sizeBytes
        self.status = status ?? (exists ? .available : .failed)
        self.exists = self.status == .available || self.status == .partial
    }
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

    public init(label: String, path: String, currentBytes: Int64, delta24hBytes: Int64, hasBaseline: Bool = true, exists: Bool, status: ScanStatus? = nil) {
        self.label = label
        self.path = path
        self.currentBytes = currentBytes
        self.hasBaseline = hasBaseline
        self.delta24hBytes = delta24hBytes
        self.status = status ?? (exists ? .available : .failed)
        self.exists = self.status == .available || self.status == .partial
    }
}

public enum DirectoryScanner {
    /// Measures each watched directory using `/usr/bin/du -sk` for accurate APFS allocated block sizes.
    public static func scan(entries: [WatchedDirectory], timestamp: Date = Date()) -> [DirectorySample] {
        entries.map { entry in
            let expanded = DiskhoundPaths.expandTilde(entry.path)
            let (bytes, status) = measurement(atPath: expanded)
            return DirectorySample(timestamp: timestamp, label: entry.label, path: entry.path,
                                   sizeBytes: bytes, exists: status == .available, status: status)
        }
    }

    public static func measureDirectoryBytes(atPath path: String) -> Int64 {
        measurement(atPath: path).0
    }

    public static func measurement(atPath path: String) -> (Int64, ScanStatus) {
        guard path.hasPrefix("/") else { return (0, .failed) }
        // A metadata check can succeed even when macOS denies directory enumeration.
        guard let directory = opendir(path) else {
            switch errno {
            case EACCES, EPERM: return (0, .denied)
            case ENOENT, ENOTDIR: return (0, .missing)
            default: return (0, .failed)
            }
        }
        closedir(directory)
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
            let first = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).first
            guard let first, let kb = Int64(first), kb >= 0, kb <= Int64.max / 1024 else { return (0, .failed) }
            guard process.terminationStatus == 0 else { return (kb * 1024, .partial) }
            return (kb * 1024, .available)
        } catch { return (0, .failed) }
    }

    public static func distinctRoots(_ paths: [String]) -> [String] {
        let normalized = paths.map { URL(fileURLWithPath: DiskhoundPaths.expandTilde($0)).standardizedFileURL.path }
        return normalized.sorted().reduce(into: [String]()) { roots, path in
            if !roots.contains(where: { $0 == path || $0 == "/" || path.hasPrefix($0 + "/") }) {
                roots.append(path)
            }
        }
    }

    /// Sums the current disk usage across multiple paths (for estimating cleanup recipe savings).
    public static func estimatePathsBytes(_ paths: [String]) -> Int64 {
        var total: Int64 = 0
        for rawPath in distinctRoots(paths) {
            let expanded = DiskhoundPaths.expandTilde(rawPath)
            guard FileManager.default.fileExists(atPath: expanded) else { continue }
            total += measureDirectoryBytes(atPath: expanded)
        }
        return total
    }
}
