import Foundation

public struct WatchdogTickResult: Sendable {
    public let snapshot: DiskSnapshot
    public let level: DiskAlertLevel
    public let didScanDirectories: Bool
    public let directoryDeltas: [DirectoryDelta]
    public let alertDecision: AlertDecision
    public let alertOutcome: DispatchOutcome?
    public let spikeEvent: DiskhoundEvent?
}

/// Core watchdog coordinator shared by both DiskhoundApp and the `diskhound` CLI.
public final class WatchdogService: @unchecked Sendable {
    public let configStore: ConfigStore
    public let historyStore: HistoryStore
    public let evaluator: AlertEvaluator

    private let lock = NSLock()
    private var lastDirectoryScanTime: Date?
    private var lastPruneTime: Date?
    private var lastSpikeAttributionTime: Date?

    public init(paths: DiskhoundPaths = .default) throws {
        self.configStore = ConfigStore(paths: paths)
        try configStore.ensureDefaultsExist()
        self.historyStore = try HistoryStore(databaseURL: paths.historyDB)
        self.evaluator = AlertEvaluator()
    }

    public func performTick(
        forceDirectoryScan: Bool = false,
        evaluateAlerts: Bool = true,
        allowedPaths: Set<String>? = nil,
        localNotifier: (@Sendable (String, String) -> Void)? = nil
    ) async throws -> WatchdogTickResult {
        let config = configStore.loadConfig()
        let watched = config.watchedDirectories.filter { allowedPaths?.contains($0.path) ?? true }
        let snapshot = try DiskMetrics.sample(volumePath: config.volumePath)
        try historyStore.recordDiskSnapshot(snapshot)

        let shouldScanDirs = decideDirectoryScan(
            force: forceDirectoryScan,
            snapshot: snapshot,
            config: config
        )

        var deltas = currentDeltas(for: watched)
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
                let sev: EventSeverity = decision.level == .critical ? .critical : (decision.level == .warning ? .warning : .info)
                let event = DiskhoundEvent(
                    timestamp: snapshot.timestamp,
                    type: .alert,
                    severity: sev,
                    title: payload.title,
                    summary: payload.body,
                    payloadJSON: encodeJSON(payload)
                )
                _ = try? historyStore.recordEvent(event)
            }
        }

        if shouldScanDirs {
            let samples = DirectoryScanner.scan(entries: watched, timestamp: snapshot.timestamp)
            try historyStore.recordDirectorySamples(samples)
            deltas = currentDeltas(for: watched)
        }

        let spikeEvent = detectAndRecordSpike(
            snapshot: snapshot,
            config: config,
            allowedWatchedPaths: watched.map(\.path)
        )

        pruneIfNeeded(retentionDays: config.retentionDays, now: snapshot.timestamp)

        return WatchdogTickResult(
            snapshot: snapshot,
            level: level,
            didScanDirectories: shouldScanDirs,
            directoryDeltas: deltas,
            alertDecision: decision,
            alertOutcome: outcome,
            spikeEvent: spikeEvent
        )
    }

    public func recordCleanupEvent(recipe: CleanupRecipe, result: CleanupRunResult) {
        let sev: EventSeverity = result.succeeded ? .info : .warning
        let title = result.succeeded ? "Cleanup completed: \(recipe.id)" : "Cleanup failed: \(recipe.id)"
        let summary = "exit \(result.exitCode) in \(String(format: "%.1fs", result.durationSeconds)) — \(recipe.name)"
        let event = DiskhoundEvent(
            timestamp: Date(),
            type: .cleanup,
            severity: sev,
            title: title,
            summary: summary,
            payloadJSON: encodeJSON(result)
        )
        _ = try? historyStore.recordEvent(event)
    }

    private func detectAndRecordSpike(
        snapshot: DiskSnapshot,
        config: DiskhoundConfig,
        allowedWatchedPaths: [String]
    ) -> DiskhoundEvent? {
        let windowSeconds = Double(config.spikeWindowMinutes) * 60.0
        let since = snapshot.timestamp.addingTimeInterval(-windowSeconds)
        guard let recent = try? historyStore.fetchDiskSamples(since: since),
              let peak = recent.max(by: { $0.hardAvailableBytes < $1.hardAvailableBytes }) else {
            return nil
        }

        let dropBytes = peak.hardAvailableBytes - snapshot.hardAvailableBytes
        let thresholdBytes = Int64(config.spikeDropGB * 1_000_000_000.0)
        guard dropBytes >= thresholdBytes else { return nil }

        let cooldownSeconds = Double(config.spikeCooldownMinutes) * 60.0
        lock.lock()
        if let last = lastSpikeAttributionTime,
           snapshot.timestamp.timeIntervalSince(last) < cooldownSeconds {
            lock.unlock()
            return nil
        }
        lastSpikeAttributionTime = snapshot.timestamp
        lock.unlock()

        let report = AttributionScanner.diagnose(
            hours: max(0.5, Double(config.spikeWindowMinutes) / 60.0),
            scope: .safe,
            extraRoots: allowedWatchedPaths,
            historyStore: historyStore,
            snapshot: snapshot,
            volumePath: config.volumePath,
            now: snapshot.timestamp
        )
        let topSummary = report.topBuckets.prefix(3)
            .map { "\($0.path) (\(ByteFormatting.human($0.bytes)))" }
            .joined(separator: ", ")
        let swapNote = report.vmSwapDeltaBytes.map { $0 > 0 ? "VM Swap +\(ByteFormatting.human($0)); " : "" } ?? ""
        let summary = "\(swapNote)\(topSummary.isEmpty ? "No large recent writes in safe roots" : "Top writes: " + topSummary)"
        let event = DiskhoundEvent(
            timestamp: snapshot.timestamp,
            type: .spike,
            severity: dropBytes >= thresholdBytes * 2 ? .critical : .warning,
            title: "Headroom dropped \(ByteFormatting.human(dropBytes)) in \(config.spikeWindowMinutes)m",
            summary: summary,
            payloadJSON: encodeJSON(report)
        )
        _ = try? historyStore.recordEvent(event)
        return event
    }

    private func encodeJSON<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public func currentDeltas(for directories: [WatchedDirectory]) -> [DirectoryDelta] {
        let ids = Set(directories.map(\.id))
        return ((try? historyStore.fetchDirectoryDeltas()) ?? []).filter { ids.contains($0.id) }
    }

    public func sendTestAlert(
        allowedPaths: Set<String>? = nil,
        localNotifier: (@Sendable (String, String) -> Void)? = nil
    ) async throws -> (AlertPayload, DispatchOutcome) {
        let config = configStore.loadConfig()
        let snapshot = try DiskMetrics.sample(volumePath: config.volumePath)
        let deltas = currentDeltas(for: config.watchedDirectories.filter { allowedPaths?.contains($0.path) ?? true })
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
        return (payload, outcome)
    }

    private func decideDirectoryScan(force: Bool, snapshot: DiskSnapshot, config: DiskhoundConfig) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if force || lastDirectoryScanTime == nil {
            lastDirectoryScanTime = snapshot.timestamp
            return true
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
