import Darwin
import Foundation

public enum DaemonSocketError: Error, LocalizedError, Sendable, Equatable {
    case pathTooLong(String)
    case socketFailed(Int32)
    case connectFailed(Int32)
    case writeFailed(Int32)
    case readFailed(Int32)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .pathTooLong(let path):
            return "Daemon socket path exceeds sun_path limit: \(path)"
        case .socketFailed(let code):
            return "socket() failed with errno \(code)"
        case .connectFailed(let code):
            return "connect() to daemon.sock failed with errno \(code)"
        case .writeFailed(let code):
            return "write() to daemon.sock failed with errno \(code)"
        case .readFailed(let code):
            return "read() from daemon.sock failed with errno \(code)"
        case .emptyResponse:
            return "daemon.sock closed without a response"
        }
    }
}

public enum DaemonEvent: Sendable, Equatable {
    case tick(level: DiskAlertLevel, snapshot: DiskSnapshot, didScanDirectories: Bool)
    case alert(AlertPayload)
    case spike(DiskhoundEvent)
    case configReloaded(timestamp: Date?)
    case remoteStatus(RemoteLiveStatus)
    case remoteCommand(commandId: String, action: String, recipeId: String?)
}

/// Connects to the Rust daemon's Unix domain socket (`daemon.sock`) for NDJSON event streaming
/// and one-shot JSON RPC commands (`ping`, `status`, `scan`, `reload`).
public final class DaemonSocketClient: Sendable {
    public let socketPath: String

    public init(socketPath: String = DiskhoundPaths.default.daemonSock.path) {
        self.socketPath = socketPath
    }

    public init(paths: DiskhoundPaths) {
        self.socketPath = paths.daemonSock.path
    }

    /// Parses a single NDJSON event line emitted by `diskhound daemon run`.
    public static func parseEventLine(_ line: String) -> DaemonEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return nil
        }

        struct EventHeader: Decodable {
            let event: String?
        }

        let decoder = CLIJSONCoding.makeDecoder()
        guard let header = try? decoder.decode(EventHeader.self, from: data),
              let eventName = header.event else {
            return nil
        }

        switch eventName {
        case "tick":
            struct TickEnvelope: Decodable {
                let level: DiskAlertLevel
                let snapshot: DiskSnapshot
                let didScanDirectories: Bool
            }
            guard let env = try? decoder.decode(TickEnvelope.self, from: data) else { return nil }
            return .tick(
                level: env.level,
                snapshot: env.snapshot,
                didScanDirectories: env.didScanDirectories
            )

        case "alert":
            struct AlertEnvelope: Decodable {
                let payload: AlertPayload
            }
            guard let env = try? decoder.decode(AlertEnvelope.self, from: data) else { return nil }
            return .alert(env.payload)

        case "spike":
            struct SpikeEnvelope: Decodable {
                let spike: DiskhoundEvent
            }
            guard let env = try? decoder.decode(SpikeEnvelope.self, from: data) else { return nil }
            return .spike(env.spike)

        case "config_reloaded":
            struct ReloadEnvelope: Decodable {
                let timestamp: Date?
            }
            let env = try? decoder.decode(ReloadEnvelope.self, from: data)
            return .configReloaded(timestamp: env?.timestamp)

        case "remote_status":
            struct RemoteStatusEnvelope: Decodable {
                let status: RemoteLiveStatus
            }
            guard let env = try? decoder.decode(RemoteStatusEnvelope.self, from: data) else { return nil }
            return .remoteStatus(env.status)

        case "remote_command":
            struct RemoteCommandEnvelope: Decodable {
                let commandId: String
                let action: String
                let recipeId: String?
            }
            guard let env = try? decoder.decode(RemoteCommandEnvelope.self, from: data) else { return nil }
            return .remoteCommand(
                commandId: env.commandId,
                action: env.action,
                recipeId: env.recipeId
            )

        default:
            return nil
        }
    }

    /// Sends a single one-line JSON command (e.g. `"status"`, `"scan"`, `"reload"`, `"ping"`)
    /// over a fresh short-lived socket connection and returns the single-line JSON reply.
    public func sendCommand(_ command: String, timeoutSeconds: Int = 5) async throws -> Data {
        let path = socketPath
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let reply = try Self.sendCommandSync(
                        path: path,
                        command: command,
                        timeoutSeconds: timeoutSeconds
                    )
                    continuation.resume(returning: reply)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Sends a synchronous ping over `daemon.sock` and returns true if the daemon responds.
    public func pingSync(timeoutSeconds: Int = 2) -> Bool {
        (try? Self.sendCommandSync(path: socketPath, command: "ping", timeoutSeconds: timeoutSeconds)) != nil
    }

    /// Streams NDJSON events from `daemon.sock`, automatically reconnecting with backoff.
    public func events() -> AsyncStream<DaemonEvent> {
        let path = socketPath
        return AsyncStream { continuation in
            final class StreamControl: @unchecked Sendable {
                let lock = NSLock()
                var cancelled = false
                var activeFD: Int32 = -1

                func cancel() {
                    lock.lock()
                    cancelled = true
                    let fd = activeFD
                    activeFD = -1
                    lock.unlock()
                    if fd >= 0 {
                        // Only unblock the reader. The reader thread owns the close,
                        // so the descriptor cannot be closed twice and reused.
                        Darwin.shutdown(fd, SHUT_RDWR)
                    }
                }

                func setFD(_ fd: Int32) -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    if cancelled { return false }
                    activeFD = fd
                    return true
                }

                func clearFD(_ fd: Int32) {
                    lock.lock()
                    if activeFD == fd { activeFD = -1 }
                    lock.unlock()
                }

                var isCancelled: Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    return cancelled
                }
            }

            let control = StreamControl()
            continuation.onTermination = { _ in
                control.cancel()
            }

            DispatchQueue.global(qos: .utility).async {
                var backoffMs: useconds_t = 500_000
                var readBuf = [UInt8](repeating: 0, count: 4096)

                while !control.isCancelled {
                    guard let fd = try? Self.connectUnixSocket(path: path, timeoutSeconds: nil) else {
                        usleep(backoffMs)
                        backoffMs = min(3_000_000, backoffMs + 500_000)
                        continue
                    }

                    guard control.setFD(fd) else {
                        Darwin.close(fd)
                        break
                    }

                    // Explicit subscribe handshake so the daemon subscribes immediately
                    // and replays any alerts emitted before the app connected.
                    let subscribeBytes = Array("{\"cmd\":\"subscribe\"}\n".utf8)
                    var subWritten = 0
                    var subFailed = false
                    while subWritten < subscribeBytes.count {
                        let n = subscribeBytes.withUnsafeBytes { rawBuf -> ssize_t in
                            guard let base = rawBuf.baseAddress else { return -1 }
                            return Darwin.write(fd, base.advanced(by: subWritten), subscribeBytes.count - subWritten)
                        }
                        if n < 0 {
                            if errno == EINTR { continue }
                            subFailed = true
                            break
                        }
                        subWritten += n
                    }
                    if subFailed {
                        control.clearFD(fd)
                        Darwin.close(fd)
                        if !control.isCancelled { usleep(backoffMs) }
                        continue
                    }

                    backoffMs = 500_000
                    var pending = Data()

                    while !control.isCancelled {
                        let n = Darwin.read(fd, &readBuf, readBuf.count)
                        if n > 0 {
                            pending.append(contentsOf: readBuf[0..<n])
                            while let newlineIdx = pending.firstIndex(of: 0x0A) {
                                let lineData = pending.subdata(in: pending.startIndex..<newlineIdx)
                                pending.removeSubrange(pending.startIndex...newlineIdx)
                                if let line = String(data: lineData, encoding: .utf8),
                                   let event = Self.parseEventLine(line) {
                                    continuation.yield(event)
                                }
                            }
                        } else if n == 0 {
                            break
                        } else if errno == EINTR {
                            continue
                        } else {
                            break
                        }
                    }

                    control.clearFD(fd)
                    Darwin.close(fd)

                    if !control.isCancelled {
                        usleep(backoffMs)
                    }
                }
                continuation.finish()
            }
        }
    }

    // MARK: - Low-level POSIX Unix Domain Socket helpers

    private static func sendCommandSync(
        path: String,
        command: String,
        timeoutSeconds: Int
    ) throws -> Data {
        let fd = try connectUnixSocket(path: path, timeoutSeconds: timeoutSeconds)
        defer { Darwin.close(fd) }

        let payload = "{\"cmd\":\"\(command)\"}\n"
        let bytes = Array(payload.utf8)
        var written = 0
        while written < bytes.count {
            let n = bytes.withUnsafeBytes { rawBuf -> ssize_t in
                guard let base = rawBuf.baseAddress else { return -1 }
                return Darwin.write(fd, base.advanced(by: written), bytes.count - written)
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw DaemonSocketError.writeFailed(errno)
            }
            written += n
        }

        var response = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                response.append(contentsOf: chunk[0..<n])
                if let idx = response.firstIndex(of: 0x0A) {
                    return response.subdata(in: response.startIndex..<idx)
                }
            } else if n == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                throw DaemonSocketError.readFailed(errno)
            }
        }

        guard !response.isEmpty else {
            throw DaemonSocketError.emptyResponse
        }
        return response
    }

    private static func connectUnixSocket(path: String, timeoutSeconds: Int?) throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DaemonSocketError.socketFailed(errno)
        }

        if let timeoutSeconds {
            var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
            _ = withUnsafePointer(to: &tv) { ptr in
                Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
            }
            _ = withUnsafePointer(to: &tv) { ptr in
                Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
            }
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < maxPathLen else {
            Darwin.close(fd)
            throw DaemonSocketError.pathTooLong(path)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            rawBuf.copyBytes(from: pathBytes)
            rawBuf[pathBytes.count] = 0
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        guard rc == 0 else {
            let err = errno
            Darwin.close(fd)
            throw DaemonSocketError.connectFailed(err)
        }

        return fd
    }
}
