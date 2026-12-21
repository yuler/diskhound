import Foundation
import os

/// One handle per launch. Serialize Stop with launch so a quick click cannot be lost.
public final class CleanupControl: Sendable {
    private enum State {
        case ready, running(Process), stopped
    }

    private let state = OSAllocatedUnfairLock(initialState: State.ready)

    public init() {}

    @discardableResult
    public func stop() -> Bool {
        state.withLock { current in
            switch current {
            case .ready: break
            case .running(let child):
                guard child.isRunning else { return false }
                child.terminate()
            case .stopped: return false
            }
            current = .stopped
            return true
        }
    }

    fileprivate func launch(_ child: Process) throws {
        try state.withLock { current in
            guard case .ready = current else { throw CancellationError() }
            try child.run()
            current = .running(child)
        }
    }
}

public struct CleanupRunResult: Sendable {
    public let recipe: CleanupRecipe
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let beforeHardAvailableBytes: Int64
    public let afterHardAvailableBytes: Int64
    public let durationSeconds: Double

    public var freedBytes: Int64 {
        afterHardAvailableBytes - beforeHardAvailableBytes
    }
}

public enum CleanupExecutor {
    /// Builds a rich PATH for GUI-launched processes so version managers (mise, nvm, volta, fnm, asdf, homebrew, etc.) are found.
    public static func enrichedPath(existingPath: String, homeDirectory: URL = DiskhoundPaths.realHomeDirectory()) -> String {
        let home = homeDirectory.path
        var candidates: [String] = [
            "\(home)/.local/share/mise/shims",
            "\(home)/.local/bin",
            "\(home)/.volta/bin",
            "\(home)/.asdf/shims",
            "\(home)/.fnm/current/bin",
            "\(home)/.nvm/current/bin",
            "\(home)/.bun/bin",
            "\(home)/.cargo/bin",
            "\(home)/.orbstack/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]

        // Include newest nvm node bin if ~/.nvm/versions/node exists
        let nvmVersionsDir = homeDirectory.appendingPathComponent(".nvm/versions/node")
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: nvmVersionsDir.path),
           let latest = entries.sorted().last {
            candidates.insert(nvmVersionsDir.appendingPathComponent("\(latest)/bin").path, at: 5)
        }

        let existingParts = existingPath.split(separator: ":").map(String.init)
        var seen = Set<String>()
        var result: [String] = []
        for entry in candidates + existingParts where !entry.isEmpty {
            if seen.insert(entry).inserted {
                result.append(entry)
            }
        }
        return result.joined(separator: ":")
    }

    /// Runs a cleanup recipe command explicitly via `/bin/sh -c` and measures disk headroom before & after.
    public static func run(recipe: CleanupRecipe, volumePath: String = "/", control: CleanupControl = CleanupControl()) -> CleanupRunResult {
        let start = Date()
        let before = (try? DiskMetrics.sample(volumePath: volumePath).hardAvailableBytes) ?? 0

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", recipe.command]

        var env = ProcessInfo.processInfo.environment
        let realHome = DiskhoundPaths.realHomeDirectory()
        process.currentDirectoryURL = realHome
        if env["HOME"] == nil || env["HOME"]?.isEmpty == true {
            env["HOME"] = realHome.path
        }
        if env["TMPDIR"] == nil || env["TMPDIR"]?.isEmpty == true {
            env["TMPDIR"] = NSTemporaryDirectory()
        }
        env["PATH"] = enrichedPath(existingPath: env["PATH"] ?? "", homeDirectory: realHome)
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        var exitCode: Int32 = -1
        var outStr = ""
        var errStr = ""

        do {
            try control.launch(process)
            // Drain both pipes concurrently even if the command fills stderr first.
            let errors = OSAllocatedUnfairLock(initialState: Data())
            let reader = DispatchWorkItem {
                let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                errors.withLock { $0 = data }
            }
            DispatchQueue.global(qos: .utility).async(execute: reader)
            let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            reader.wait()
            let errData = errors.withLock { $0 }
            process.waitUntilExit()
            exitCode = process.terminationStatus
            outStr = String(data: outData, encoding: .utf8) ?? ""
            errStr = String(data: errData, encoding: .utf8) ?? ""
        } catch {
            errStr = error.localizedDescription
        }

        let after = (try? DiskMetrics.sample(volumePath: volumePath).hardAvailableBytes) ?? before
        return CleanupRunResult(
            recipe: recipe,
            exitCode: exitCode,
            stdout: outStr,
            stderr: errStr,
            beforeHardAvailableBytes: before,
            afterHardAvailableBytes: after,
            durationSeconds: Date().timeIntervalSince(start)
        )
    }
}
