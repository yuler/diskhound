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
/// If another daemon instance already holds `daemon.lock` (exit code 2 or stderr indicating
/// an active daemon), the supervisor transitions cleanly to `.externalDaemon` mode instead
/// of crash-looping.
public final class DaemonSupervisor: @unchecked Sendable {
    public static let alreadyRunningExitCode: Int32 = 2

    private let bridge: CLIBridge
    private let lock = NSLock()
    private var process: Process?
    private var isStopped = true
    private var restartAttempt = 0
    private var restartWorkItem: DispatchWorkItem?
    private var _state: DaemonSupervisorState = .stopped
    private var onStateChange: (@Sendable (DaemonSupervisorState) -> Void)?

    public var state: DaemonSupervisorState {
        lock.lock()
        defer { lock.unlock() }
        return _state
    }

    public init(
        bridge: CLIBridge = CLIBridge(),
        onStateChange: (@Sendable (DaemonSupervisorState) -> Void)? = nil
    ) {
        self.bridge = bridge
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
        let proc = process
        process = nil
        lock.unlock()

        work?.cancel()
        if let proc, proc.isRunning {
            proc.terminate()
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
        proc.arguments = ["daemon", "run"]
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
        restartAttempt = 0
        let pid = proc.processIdentifier
        lock.unlock()

        updateState(.running(pid: pid))
    }

    private func handleTermination(exitCode: Int32, stderr: String) {
        lock.lock()
        let stopped = isStopped
        process = nil
        lock.unlock()

        if stopped {
            updateState(.stopped)
            return
        }

        if Self.isAlreadyRunningTermination(exitCode: exitCode, stderr: stderr) {
            updateState(.externalDaemon)
            return
        }

        scheduleRestart()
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
