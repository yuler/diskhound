import Foundation

public enum CLIBridgeError: Error, LocalizedError, Sendable, Equatable {
    case binaryNotFound([String])
    case launchFailed(String)
    case nonZeroExit(code: Int32, stderr: String)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound(let searched):
            return "diskhound CLI binary not found (searched: \(searched.joined(separator: ", ")))"
        case .launchFailed(let message):
            return "Failed to launch diskhound CLI: \(message)"
        case .nonZeroExit(let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "diskhound exited with status \(code)" : trimmed
        case .decodingFailed(let message):
            return "Failed to decode diskhound JSON output: \(message)"
        }
    }
}

/// Thread-safe cancellation handle for an in-flight `CLIBridge` child process.
public final class CLIProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var terminated = false
    private var finished = false

    public init() {}

    public var isTerminated: Bool {
        lock.lock()
        defer { lock.unlock() }
        return terminated
    }

    func attach(_ process: Process) {
        lock.lock()
        let alreadyTerminated = terminated
        self.process = process
        lock.unlock()
        if alreadyTerminated, process.isRunning {
            process.terminate()
        }
    }

    func detach() {
        lock.lock()
        self.finished = true
        self.process = nil
        lock.unlock()
    }

    @discardableResult
    public func terminate() -> Bool {
        lock.lock()
        guard !finished && !terminated else {
            lock.unlock()
            return false
        }
        terminated = true
        let proc = process
        lock.unlock()
        if let proc, proc.isRunning {
            proc.terminate()
        }
        return true
    }
}

/// Executes the Rust `diskhound` CLI binary and decodes its `--json` output.
public final class CLIBridge: Sendable {
    public let explicitBinaryURL: URL?
    public let extraEnvironment: [String: String]

    public init(
        binaryURL: URL? = nil,
        environment: [String: String] = [:]
    ) {
        self.explicitBinaryURL = binaryURL
        self.extraEnvironment = environment
    }

    public static func candidatePaths(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundleURL: URL? = Bundle.main.bundleURL,
        homeDirectory: URL = DiskhoundPaths.realHomeDirectory()
    ) -> [String] {
        var candidates: [String] = []

        if let envPath = environment["DISKHOUND_CLI_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envPath.isEmpty {
            candidates.append(DiskhoundPaths.expandTilde(envPath, home: homeDirectory))
        }

        if let bundleURL, bundleURL.pathExtension == "app" {
            candidates.append(bundleURL.appendingPathComponent("Contents/MacOS/diskhound").path)
            candidates.append(bundleURL.appendingPathComponent("Contents/Helpers/diskhound").path)
        }

        candidates.append(homeDirectory.appendingPathComponent(".local/bin/diskhound").path)
        candidates.append("/opt/homebrew/bin/diskhound")
        candidates.append("/usr/local/bin/diskhound")

        if let pathEnv = environment["PATH"] {
            for entry in pathEnv.split(separator: ":").map(String.init) where !entry.isEmpty {
                candidates.append(URL(fileURLWithPath: entry).appendingPathComponent("diskhound").path)
            }
        }

        var seen: Set<String> = []
        return candidates.filter { seen.insert($0).inserted }
    }

    public static func resolveBinaryURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundleURL: URL? = Bundle.main.bundleURL,
        homeDirectory: URL = DiskhoundPaths.realHomeDirectory()
    ) -> URL? {
        let fm = FileManager.default
        for path in candidatePaths(environment: environment, bundleURL: bundleURL, homeDirectory: homeDirectory) {
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    public func resolvedBinaryURL() throws -> URL {
        if let explicitBinaryURL {
            guard FileManager.default.isExecutableFile(atPath: explicitBinaryURL.path) else {
                throw CLIBridgeError.binaryNotFound([explicitBinaryURL.path])
            }
            return explicitBinaryURL
        }
        var mergedEnv = ProcessInfo.processInfo.environment
        for (key, value) in extraEnvironment {
            mergedEnv[key] = value
        }
        if let url = Self.resolveBinaryURL(environment: mergedEnv) {
            return url
        }
        throw CLIBridgeError.binaryNotFound(Self.candidatePaths(environment: mergedEnv))
    }

    public func buildEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        if DiskhoundPaths.isDevBundle && env["DISKHOUND_DEV"] == nil {
            env["DISKHOUND_DEV"] = "1"
        }
        for (key, value) in extraEnvironment {
            env[key] = value
        }
        return env
    }

    public func run(
        _ args: [String],
        stdin: Data? = nil,
        handle: CLIProcessHandle? = nil
    ) async throws -> Data {
        let binary = try resolvedBinaryURL()
        let env = buildEnvironment()

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = binary
                process.arguments = args
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                var stdinPipe: Pipe?
                if stdin != nil {
                    let pipe = Pipe()
                    process.standardInput = pipe
                    stdinPipe = pipe
                } else {
                    process.standardInput = FileHandle.nullDevice
                }

                if handle?.isTerminated == true {
                    handle?.detach()
                    continuation.resume(throwing: CancellationError())
                    return
                }

                do {
                    try process.run()
                } catch {
                    handle?.detach()
                    continuation.resume(throwing: CLIBridgeError.launchFailed(error.localizedDescription))
                    return
                }

                handle?.attach(process)

                final class PipeBox: @unchecked Sendable {
                    var stdout = Data()
                    var stderr = Data()
                }
                final class HandleBox: @unchecked Sendable {
                    let handle: FileHandle
                    init(_ handle: FileHandle) { self.handle = handle }
                }

                if let stdin, let stdinPipe {
                    let writer = HandleBox(stdinPipe.fileHandleForWriting)
                    DispatchQueue.global(qos: .userInitiated).async {
                        writer.handle.write(stdin)
                        try? writer.handle.close()
                    }
                }

                let box = PipeBox()
                let stdoutReader = HandleBox(stdoutPipe.fileHandleForReading)
                let stderrReader = HandleBox(stderrPipe.fileHandleForReading)
                let group = DispatchGroup()

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    box.stdout = stdoutReader.handle.readDataToEndOfFile()
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    box.stderr = stderrReader.handle.readDataToEndOfFile()
                    group.leave()
                }

                process.waitUntilExit()
                group.wait()
                handle?.detach()

                if process.terminationStatus != 0 {
                    let errText = String(data: box.stderr, encoding: .utf8) ?? ""
                    continuation.resume(throwing: CLIBridgeError.nonZeroExit(
                        code: process.terminationStatus,
                        stderr: errText
                    ))
                    return
                }

                continuation.resume(returning: box.stdout)
            }
        }
    }

    public func runJSON<T: Decodable & Sendable>(
        _ args: [String],
        stdin: Data? = nil,
        as type: T.Type = T.self,
        handle: CLIProcessHandle? = nil
    ) async throws -> T {
        let data = try await run(args, stdin: stdin, handle: handle)
        do {
            return try CLIJSONCoding.makeDecoder().decode(T.self, from: data)
        } catch {
            throw CLIBridgeError.decodingFailed(error.localizedDescription)
        }
    }
}
