import Foundation

public enum DiskAlertLevel: String, Sendable, Codable, Equatable, Comparable {
    case ok
    case warning
    case critical

    private var rank: Int {
        switch self {
        case .ok: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }

    public static func < (lhs: DiskAlertLevel, rhs: DiskAlertLevel) -> Bool {
        lhs.rank < rhs.rank
    }
}

public struct AlertPayload: Sendable, Codable, Equatable {
    public let event: String // "alert", "recovery", "test"
    public let level: DiskAlertLevel
    public let title: String
    public let body: String
    public let host: String
    public let volumePath: String
    public let hardAvailableBytes: Int64
    public let hardAvailableGB: Double
    public let purgeableBytes: Int64
    public let purgeableGB: Double
    public let totalBytes: Int64
    public let warningGB: Double
    public let criticalGB: Double
    public let topDirectories: [DirectoryDelta]
    public let timestamp: Date

    public init(
        event: String,
        level: DiskAlertLevel,
        title: String,
        body: String,
        host: String = Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
        volumePath: String,
        hardAvailableBytes: Int64,
        purgeableBytes: Int64,
        totalBytes: Int64,
        warningGB: Double,
        criticalGB: Double,
        topDirectories: [DirectoryDelta],
        timestamp: Date = Date()
    ) {
        self.event = event
        self.level = level
        self.title = title
        self.body = body
        self.host = host
        self.volumePath = volumePath
        self.hardAvailableBytes = hardAvailableBytes
        self.hardAvailableGB = ByteFormatting.toGB(hardAvailableBytes)
        self.purgeableBytes = purgeableBytes
        self.purgeableGB = ByteFormatting.toGB(purgeableBytes)
        self.totalBytes = totalBytes
        self.warningGB = warningGB
        self.criticalGB = criticalGB
        self.topDirectories = topDirectories
        self.timestamp = timestamp
    }
}

public struct AlertDecision: Sendable, Equatable {
    public let level: DiskAlertLevel
    public let shouldFire: Bool
    public let isRecovery: Bool
    public let reason: String
}

/// Stateful alert evaluator enforcing thresholds, instant escalation, cooldown deduplication, and recovery.
public final class AlertEvaluator: @unchecked Sendable {
    private let lock = NSLock()
    private var lastLevel: DiskAlertLevel = .ok
    private var lastAlertTime: Date?

    public init(initialLevel: DiskAlertLevel = .ok) {
        self.lastLevel = initialLevel
    }

    public static func classify(hardAvailableGB: Double, warningGB: Double, criticalGB: Double) -> DiskAlertLevel {
        if hardAvailableGB <= criticalGB {
            return .critical
        } else if hardAvailableGB <= warningGB {
            return .warning
        } else {
            return .ok
        }
    }

    public func evaluate(
        hardAvailableGB: Double,
        warningGB: Double,
        criticalGB: Double,
        cooldownMinutes: Int,
        now: Date = Date()
    ) -> AlertDecision {
        lock.lock()
        defer { lock.unlock() }

        let current = Self.classify(hardAvailableGB: hardAvailableGB, warningGB: warningGB, criticalGB: criticalGB)
        let previous = lastLevel

        if current == .ok {
            lastLevel = .ok
            if previous != .ok {
                lastAlertTime = now
                return AlertDecision(level: .ok, shouldFire: true, isRecovery: true, reason: "recovered from \(previous.rawValue)")
            }
            return AlertDecision(level: .ok, shouldFire: false, isRecovery: false, reason: "healthy")
        }

        // Escalation (ok -> warning, ok -> critical, warning -> critical): fire immediately!
        if current > previous {
            lastLevel = current
            lastAlertTime = now
            return AlertDecision(level: current, shouldFire: true, isRecovery: false, reason: "escalated \(previous.rawValue) -> \(current.rawValue)")
        }

        // Same level or de-escalation while still unhealthy: respect cooldown
        lastLevel = current
        if let lastTime = lastAlertTime {
            let elapsed = now.timeIntervalSince(lastTime)
            if elapsed < Double(cooldownMinutes) * 60.0 {
                return AlertDecision(level: current, shouldFire: false, isRecovery: false, reason: "cooldown active")
            }
        }

        lastAlertTime = now
        return AlertDecision(level: current, shouldFire: true, isRecovery: false, reason: "cooldown elapsed")
    }
}

public struct DispatchOutcome: Sendable {
    public let delivered: Bool
    public let errors: [String]
}

public enum AlertDispatcher {
    public static func buildPayload(
        snapshot: DiskSnapshot,
        level: DiskAlertLevel,
        isRecovery: Bool,
        isTest: Bool = false,
        config: DiskhoundConfig,
        topDirectories: [DirectoryDelta]
    ) -> AlertPayload {
        let host = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let availStr = ByteFormatting.human(snapshot.hardAvailableBytes)
        let purgeStr = ByteFormatting.human(snapshot.purgeableBytes)

        let event: String
        let title: String
        if isTest {
            event = "test"
            title = "[diskhound] Test alert on \(host) (\(availStr) free)"
        } else if isRecovery {
            event = "recovery"
            title = "[diskhound] RECOVERED on \(host): \(availStr) free"
        } else if level == .critical {
            event = "alert"
            title = "[diskhound] CRITICAL on \(host): \(availStr) free (< \(config.criticalGB) GB)"
        } else {
            event = "alert"
            title = "[diskhound] WARNING on \(host): \(availStr) free (< \(config.warningGB) GB)"
        }

        let topSummary = topDirectories.prefix(3).map { d in
            "\(d.label): \(ByteFormatting.human(d.currentBytes)) (\(ByteFormatting.signedDelta(d.delta24hBytes))/24h)"
        }.joined(separator: "; ")

        var body = "Volume \(snapshot.volumePath): \(availStr) hard available (purgeable: \(purgeStr))."
        if !topSummary.isEmpty {
            body += " Top dirs: \(topSummary)"
        }

        return AlertPayload(
            event: event,
            level: level,
            title: title,
            body: body,
            host: host,
            volumePath: snapshot.volumePath,
            hardAvailableBytes: snapshot.hardAvailableBytes,
            purgeableBytes: snapshot.purgeableBytes,
            totalBytes: snapshot.totalBytes,
            warningGB: config.warningGB,
            criticalGB: config.criticalGB,
            topDirectories: Array(topDirectories.prefix(5)),
            timestamp: snapshot.timestamp
        )
    }

    /// Dispatches to configured Command Hook and/or Webhook URL.
    public static func dispatch(
        payload: AlertPayload,
        config: DiskhoundConfig,
        localNotifier: (@Sendable (String, String) -> Void)? = nil
    ) async -> DispatchOutcome {
        var errors: [String] = []
        var anyChannelRan = false

        if config.localNotificationsEnabled, let localNotifier {
            anyChannelRan = true
            localNotifier(payload.title, payload.body)
        }

        let cmd = config.alertCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cmd.isEmpty {
            anyChannelRan = true
            if let err = runCommandHook(command: cmd, payload: payload) {
                errors.append("command hook: \(err)")
            }
        }

        let webhook = config.alertWebhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !webhook.isEmpty {
            anyChannelRan = true
            if let err = await sendWebhook(urlString: webhook, payload: payload) {
                errors.append("webhook: \(err)")
            }
        }

        return DispatchOutcome(
            delivered: anyChannelRan && errors.isEmpty,
            errors: errors
        )
    }

    public static func runCommandHook(command: String, payload: AlertPayload) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]

        var env = ProcessInfo.processInfo.environment
        // Ensure common user bin paths (like ~/.local/bin, /opt/homebrew/bin) are available when launched from .app
        let extraPaths = [
            DiskhoundPaths.realHomeDirectory().appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        let existingPath = env["PATH"] ?? ""
        env["PATH"] = (extraPaths + (existingPath.isEmpty ? [] : [existingPath])).joined(separator: ":")
        env["DISKHOUND_EVENT"] = payload.event
        env["DISKHOUND_LEVEL"] = payload.level.rawValue
        env["DISKHOUND_TITLE"] = payload.title
        env["DISKHOUND_BODY"] = payload.body
        env["DISKHOUND_HOST"] = payload.host
        env["DISKHOUND_VOLUME"] = payload.volumePath
        env["DISKHOUND_AVAILABLE_GB"] = String(format: "%.2f", payload.hardAvailableGB)
        env["DISKHOUND_PURGEABLE_GB"] = String(format: "%.2f", payload.purgeableGB)
        process.environment = env

        let stdinPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardError = stderrPipe
        process.standardOutput = Pipe()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let jsonData = (try? encoder.encode(payload)) ?? Data()

        do {
            try process.run()
            stdinPipe.fileHandleForWriting.write(jsonData)
            stdinPipe.fileHandleForWriting.closeFile()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return "exit \(process.terminationStatus)\(errText.isEmpty ? "" : ": \(errText)")"
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public static func sendWebhook(urlString: String, payload: AlertPayload) async -> String? {
        guard let url = URL(string: urlString) else {
            return "invalid URL: \(urlString)"
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("diskhound/0.1", forHTTPHeaderField: "User-Agent")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else {
            return "failed to encode payload"
        }
        request.httpBody = data

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return "HTTP \(http.statusCode)"
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
