import Foundation

public struct WatchdogTickResult: Sendable {
    public let snapshot: DiskSnapshot
    public let level: DiskAlertLevel
    public let didScanDirectories: Bool
    public let directoryDeltas: [DirectoryDelta]
    public let alertDecision: AlertDecision
    public let alertOutcome: DispatchOutcome?
}

/// Core watchdog coordinator shared by both DiskhoundApp and the `diskhound` CLI.
public final class WatchdogService: @unchecked Sendable {
    public let configStore: ConfigStore
    public let historyStore: HistoryStore
    public let evaluator: AlertEvaluator

    private let lock = NSLock()
    private var lastDirectoryScanTime: Date?
    private var lastHardAvailableBytes: Int64?
    private var lastSpike: Date?
    private var lastPruneTime: Date?

    public init(paths: DiskhoundPaths = .default) throws {
        self.configStore = ConfigStore(paths: paths)
        try configStore.ensureDefaultsExist()
        self.historyStore = try HistoryStore(databaseURL: paths.historyDB)
        self.evaluator = AlertEvaluator()
    }

    public func performTick(
        forceDirectoryScan: Bool = false,
        evaluateAlerts: Bool = true,
        localNotifier: (@Sendable (String, String) -> Void)? = nil
    ) async throws -> WatchdogTickResult {
        let config = configStore.loadConfig()
        let snapshot = try DiskMetrics.sample(volumePath: config.volumePath)
        try historyStore.recordDiskSnapshot(snapshot)

        let shouldScanDirs = decideDirectoryScan(
            force: forceDirectoryScan,
            snapshot: snapshot,
            config: config
        )

        var deltas = (try? historyStore.fetchDirectoryDeltas(lookbackHours: 24.0)) ?? []
        let level = AlertEvaluator.classify(
            hardAvailableGB: snapshot.hardAvailableGB,
            warningGB: config.warningGB,
            criticalGB: config.criticalGB
        )

        var decision = AlertDecision(level: level, shouldFire: false, isRecovery: false, reason: "skipped")
        var outcome: DispatchOutcome? = nil

        if evaluateAlerts {
            decision = evaluator.evaluate(
                hardAvailableGB: snapshot.hardAvailableGB,
                warningGB: config.warningGB,
                criticalGB: config.criticalGB,
                cooldownMinutes: config.cooldownMinutes,
                now: snapshot.timestamp
            )
            if decision.shouldFire {
                let payload = AlertDispatcher.buildPayload(
                    snapshot: snapshot,
                    level: decision.level,
                    isRecovery: decision.isRecovery,
                    config: config,
                    topDirectories: deltas.filter { $0.hasBaseline && $0.exists }
                )
                let res = await AlertDispatcher.dispatch(
                    payload: payload,
                    config: config,
                    localNotifier: localNotifier
                )
                outcome = res
                try? historyStore.recordAlertEvent(AlertRecord(
                    timestamp: snapshot.timestamp,
                    level: decision.isRecovery ? "recovery" : decision.level.rawValue,
                    title: payload.title,
                    body: payload.body,
                    delivered: res.delivered,
                    errorMessage: res.errors.isEmpty ? nil : res.errors.joined(separator: "; ")
                ))
            }
        }

        if shouldScanDirs {
            let samples = DirectoryScanner.scan(entries: config.watchedDirectories, timestamp: snapshot.timestamp)
            try historyStore.recordDirectorySamples(samples)
            deltas = try historyStore.fetchDirectoryDeltas()
        }

        pruneIfNeeded(retentionDays: config.retentionDays, now: snapshot.timestamp)

        return WatchdogTickResult(
            snapshot: snapshot,
            level: level,
            didScanDirectories: shouldScanDirs,
            directoryDeltas: deltas,
            alertDecision: decision,
            alertOutcome: outcome
        )
    }

    public func sendTestAlert(
        localNotifier: (@Sendable (String, String) -> Void)? = nil
    ) async throws -> (AlertPayload, DispatchOutcome) {
        let config = configStore.loadConfig()
        let snapshot = try DiskMetrics.sample(volumePath: config.volumePath)
        let deltas = (try? historyStore.fetchDirectoryDeltas(lookbackHours: 24.0)) ?? []
        let level = AlertEvaluator.classify(
            hardAvailableGB: snapshot.hardAvailableGB,
            warningGB: config.warningGB,
            criticalGB: config.criticalGB
        )
        let payload = AlertDispatcher.buildPayload(
            snapshot: snapshot,
            level: level,
            isRecovery: false,
            isTest: true,
            config: config,
            topDirectories: deltas.filter { $0.hasBaseline && $0.exists }
        )
        let outcome = await AlertDispatcher.dispatch(
            payload: payload,
            config: config,
            localNotifier: localNotifier
        )
        try? historyStore.recordAlertEvent(AlertRecord(
            timestamp: Date(),
            level: "test",
            title: payload.title,
            body: payload.body,
            delivered: outcome.delivered,
            errorMessage: outcome.errors.isEmpty ? nil : outcome.errors.joined(separator: "; ")
        ))
        return (payload, outcome)
    }

    private func decideDirectoryScan(force: Bool, snapshot: DiskSnapshot, config: DiskhoundConfig) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        defer {
            lastHardAvailableBytes = snapshot.hardAvailableBytes
        }

        if force || lastDirectoryScanTime == nil {
            lastDirectoryScanTime = snapshot.timestamp
            return true
        }

        // Sudden drop trigger (> suddenDropMB since previous sample)
        if let prev = lastHardAvailableBytes {
            let dropBytes = prev - snapshot.hardAvailableBytes
            if dropBytes >= Int64(config.suddenDropMB) * 1_048_576 {
                if snapshot.timestamp.timeIntervalSince(lastSpike ?? .distantPast) >= Double(config.cooldownMinutes) * 60 {
                    lastSpike = snapshot.timestamp
                    try? historyStore.recordAlertEvent(AlertRecord(timestamp: snapshot.timestamp,
                        level: "spike", title: snapshot.volumePath, body: ByteFormatting.signedDelta(-dropBytes),
                        delivered: true, errorMessage: nil))
                }
                lastDirectoryScanTime = snapshot.timestamp
                return true
            }
        }

        if let lastScan = lastDirectoryScanTime,
           snapshot.timestamp.timeIntervalSince(lastScan) >= Double(config.directoryScanIntervalSeconds) * (ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 1) {
            lastDirectoryScanTime = snapshot.timestamp
            return true
        }

        return false
    }

    private func pruneIfNeeded(retentionDays: Int, now: Date) {
        lock.lock()
        let shouldPrune: Bool
        if let last = lastPruneTime {
            shouldPrune = now.timeIntervalSince(last) >= 3600 * 6
        } else {
            shouldPrune = true
        }
        if shouldPrune { lastPruneTime = now }
        lock.unlock()

        if shouldPrune {
            try? historyStore.pruneOldRecords(retentionDays: retentionDays, now: now)
        }
    }
}
