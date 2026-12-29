import Darwin
import Foundation

public enum DaemonSupervisorState: Sendable, Equatable {
    case stopped
    case starting
    case running(pid: Int32)
    case externalDaemon
    case restarting(attempt: Int)
}

/// Supervises a child `diskhound daemon run` process so it inherits macOS App TCC permissions.
///
/// If another daemon instance already holds `daemon.lock` (exit code 75 or stderr indicating
/// an active daemon), the supervisor transitions cleanly to `.externalDaemon` mode instead
/// of crash-looping, and polls periodically to take over if that external daemon exits.
public final class DaemonSupervisor: @unchecked Sendable {
    /// Distinct from clap's usage error exit code (2). Matches `EX_TEMPFAIL` in `cli/src/cli.rs`.
    public static let alreadyRunningExitCode: Int32 = 75
    public static let healthyUptimeSeconds: TimeInterval = 10.0

    private let bridge: CLIBridge
    private let paths: DiskhoundPaths
    private let lock = NSLock()
    private var process: Process?
    private var isStopped = true
    private var restartAttempt = 0
    private var lastLaunchDate: Date?
    private var restartWorkItem: DispatchWorkItem?
    private var externalMonitorItem: DispatchWorkItem?
    private var _state: DaemonSupervisorState = .stopped
    private var onStateChange: (@Sendable (DaemonSupervisorState) -> Void)?

    public var state: DaemonSupervisorState {
        lock.lock()
        defer { lock.unlock() }
        return _state
    }

    public init(
        bridge: CLIBridge = CLIBridge(),
        paths: DiskhoundPaths = .default,
        onStateChange: (@Sendable (DaemonSupervisorState) -> Void)? = nil
    ) {
        self.bridge = bridge
        self.paths = paths
        self.onStateChange = onStateChange
    }

    public func start() {
        lock.lock()
        guard isStopped else {
            lock.unlock()
            return
        }
        isStopped = false
        restartAttempt = 0
        lock.unlock()
        launchChild()
    }

    public func stop() {
        lock.lock()
        isStopped = true
        let work = restartWorkItem
        restartWorkItem = nil
        let monitor = externalMonitorItem
        externalMonitorItem = nil
        let proc = process
        process = nil
        lock.unlock()

        work?.cancel()
        monitor?.cancel()
        if let proc, proc.isRunning {
            proc.terminate()
            let deadline = Date().addingTimeInterval(2.0)
            while proc.isRunning && Date() < deadline {
                usleep(50_000)
            }
            if proc.isRunning {
                Darwin.kill(proc.processIdentifier, SIGKILL)
                proc.waitUntilExit()
            }
        }
        updateState(.stopped)
    }

    deinit {
        stop()
    }

    public static func isAlreadyRunningTermination(exitCode: Int32, stderr: String) -> Bool {
        if exitCode == alreadyRunningExitCode {
            return true
        }
        return stderr.localizedCaseInsensitiveContains("already running")
    }

    public static func shouldResetBackoff(uptime: TimeInterval) -> Bool {
        uptime >= healthyUptimeSeconds
    }

    public static func backoffDelay(forAttempt attempt: Int) -> TimeInterval {
        let clamped = max(1, min(attempt, 5))
        return min(15.0, pow(2.0, Double(clamped - 1)))
    }

    private func launchChild() {
        guard let binary = try? bridge.resolvedBinaryURL() else {
            scheduleRestart()
            return
        }

        updateState(.starting)

        let proc = Process()
        proc.executableURL = binary
        proc.arguments = ["daemon", "run", "--parent-pid", String(getpid())]
        proc.environment = bridge.buildEnvironment()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice

        final class HandleBox: @unchecked Sendable {
            let handle: FileHandle
            init(_ handle: FileHandle) { self.handle = handle }
        }

        let stderrPipe = Pipe()
        let stderrReader = HandleBox(stderrPipe.fileHandleForReading)
        proc.standardError = stderrPipe

        proc.terminationHandler = { [weak self] finished in
            let errData = stderrReader.handle.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8) ?? ""
            self?.handleTermination(exitCode: finished.terminationStatus, stderr: errText)
        }

        do {
            try proc.run()
        } catch {
            scheduleRestart()
            return
        }

        lock.lock()
        if isStopped {
            lock.unlock()
            if proc.isRunning { proc.terminate() }
            return
        }
        process = proc
        lastLaunchDate = Date()
        let pid = proc.processIdentifier
        lock.unlock()

        updateState(.running(pid: pid))
    }

    private func handleTermination(exitCode: Int32, stderr: String) {
        lock.lock()
        let stopped = isStopped
        let launched = lastLaunchDate
        process = nil
        if let launched, Self.shouldResetBackoff(uptime: Date().timeIntervalSince(launched)) {
            restartAttempt = 0
        }
        lock.unlock()

        if stopped {
            updateState(.stopped)
            return
        }

        if Self.isAlreadyRunningTermination(exitCode: exitCode, stderr: stderr) {
            lock.lock()
            restartAttempt = 0
            lock.unlock()
            updateState(.externalDaemon)
            scheduleExternalMonitor()
            return
        }

        scheduleRestart()
    }

    private func scheduleExternalMonitor() {
        lock.lock()
        guard !isStopped else {
            lock.unlock()
            return
        }
        externalMonitorItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stopped = self.isStopped
            let stillExternal = self._state == .externalDaemon
            self.lock.unlock()
            guard !stopped, stillExternal else { return }

            let socket = DaemonSocketClient(paths: self.paths)
            if socket.pingSync(timeoutSeconds: 2) {
                self.scheduleExternalMonitor()
            } else {
                self.launchChild()
            }
        }
        externalMonitorItem = item
        lock.unlock()

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    private func scheduleRestart() {
        lock.lock()
        guard !isStopped else {
            lock.unlock()
            return
        }
        restartAttempt += 1
        let attempt = restartAttempt
        let delay = Self.backoffDelay(forAttempt: attempt)
        restartWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.launchChild()
        }
        restartWorkItem = item
        lock.unlock()

        updateState(.restarting(attempt: attempt))
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func updateState(_ newState: DaemonSupervisorState) {
        lock.lock()
        _state = newState
        let callback = onStateChange
        lock.unlock()
        callback?(newState)
    }
}
