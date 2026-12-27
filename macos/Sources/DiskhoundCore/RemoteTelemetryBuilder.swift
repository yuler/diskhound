import DiskhoundSync
import Foundation

/// Pure payload builders for compact E2EE telemetry snapshots, detail bundles, and push alerts.
public enum RemoteTelemetryBuilder {
    public static func defaultHostName() -> String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    public static func mapAlertLevel(_ level: DiskAlertLevel) -> AlertSeverityLevel {
        switch level {
        case .ok: return .ok
        case .warning: return .warning
        case .critical: return .critical
        }
    }

    public static func mapEventSeverity(_ severity: EventSeverity) -> AlertSeverityLevel {
        switch severity {
        case .info: return .ok
        case .warning: return .warning
        case .critical: return .critical
        }
    }

    public static func mapRisk(_ risk: CleanupRisk) -> RemoteCleanupRisk {
        switch risk {
        case .safe: return .safe
        case .moderate: return .moderate
        case .caution: return .caution
        }
    }

    public static func buildSnapshotPayload(
        snapshot: DiskSnapshot,
        level: DiskAlertLevel,
        config: DiskhoundConfig,
        hostName: String? = nil
    ) -> SnapshotPayload {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        return SnapshotPayload(
            timestamp: snapshot.timestamp,
            hostName: hostName ?? defaultHostName(),
            osName: "macOS \(osVersion)",
            volumePath: snapshot.volumePath,
            totalBytes: UInt64(max(0, snapshot.totalBytes)),
            hardAvailableBytes: UInt64(max(0, snapshot.hardAvailableBytes)),
            purgeableBytes: UInt64(max(0, snapshot.purgeableBytes)),
            vmSwapUsedBytes: UInt64(max(0, snapshot.vmSwapUsedBytes)),
            vmSwapTotalBytes: UInt64(max(0, snapshot.vmSwapTotalBytes)),
            apfsSnapshotCount: max(0, snapshot.apfsSnapshotCount),
            alertLevel: mapAlertLevel(level),
            remoteControlEnabled: config.remote.remoteControl,
            alwaysOn: config.remote.alwaysOn
        )
    }

    /// Aggregates 24h (hourly) and 7d (6-hour) points, watched directory deltas, and safe cleanup metadata.
    /// Deliberately NEVER includes shell `command` strings in `RemoteCleanupMetadata`.
    public static func buildDetailBundle(
        now: Date = Date(),
        historyStore: HistoryStore,
        deltas: [DirectoryDelta],
        config: DiskhoundConfig,
        recipes: [CleanupRecipe],
        estimates: [String: UInt64] = [:]
    ) throws -> DetailBundle {
        let since7d = now.addingTimeInterval(-7 * 86400.0)
        let since24h = now.addingTimeInterval(-86400.0)
        let samples7d = try historyStore.fetchDiskSamples(since: since7d)
        let samples24h = samples7d.filter { $0.timestamp >= since24h }

        let history24h = aggregatePoints(samples: samples24h, bucketSeconds: 3600.0)
        let history7d = aggregatePoints(samples: samples7d, bucketSeconds: 6 * 3600.0)

        let kindByPath = Dictionary(uniqueKeysWithValues: config.watchedDirectories.map { ($0.path, $0.kind.rawValue) })
        let watchedSummaries = deltas
            .filter(\.exists)
            .map { delta in
                WatchedDirectorySummary(
                    label: delta.label,
                    path: delta.path,
                    currentBytes: UInt64(max(0, delta.currentBytes)),
                    delta24hBytes: delta.hasBaseline ? delta.delta24hBytes : 0,
                    kind: kindByPath[delta.path] ?? WatchKind.folder.rawValue
                )
            }

        let cleanups = recipes.map { recipe in
            let isCustom = !recipe.isBuiltInDefault
            let allowRemote = recipe.effectiveAllowRemote(isCustom: isCustom)
            let pinned = recipe.canPinQuickAction(isCustom: isCustom) && recipe.pinnedQuickAction
            return RemoteCleanupMetadata(
                id: recipe.id,
                name: recipe.name,
                description: recipe.description,
                risk: mapRisk(recipe.risk),
                estimatedReclaimableBytes: estimates[recipe.id],
                allowRemote: allowRemote,
                isCustom: isCustom,
                pinnedQuickAction: pinned
            )
        }

        return DetailBundle(
            generatedAt: now,
            history24h: history24h,
            history7d: history7d,
            watchedDirectories: watchedSummaries,
            cleanups: cleanups
        )
    }

    public static func aggregatePoints(samples: [DiskSnapshot], bucketSeconds: TimeInterval) -> [HistoryPoint] {
        guard !samples.isEmpty, bucketSeconds > 0 else { return [] }
        var buckets: [Int64: DiskSnapshot] = [:]
        for sample in samples {
            let bucket = Int64(floor(sample.timestamp.timeIntervalSince1970 / bucketSeconds))
            if let existing = buckets[bucket] {
                if sample.timestamp >= existing.timestamp {
                    buckets[bucket] = sample
                }
            } else {
                buckets[bucket] = sample
            }
        }
        return buckets.keys.sorted().compactMap { key in
            guard let snap = buckets[key] else { return nil }
            return HistoryPoint(
                timestamp: snap.timestamp,
                hardAvailableBytes: UInt64(max(0, snap.hardAvailableBytes)),
                purgeableBytes: UInt64(max(0, snap.purgeableBytes)),
                vmSwapUsedBytes: UInt64(max(0, snap.vmSwapUsedBytes))
            )
        }
    }

    /// Returns at most 2 user-pinned built-in `.safe` recipes eligible for lock-screen quick actions.
    public static func buildPushQuickActions(recipes: [CleanupRecipe]) -> [PushQuickActionHint] {
        recipes
            .filter { recipe in
                let isCustom = !recipe.isBuiltInDefault
                return recipe.canPinQuickAction(isCustom: isCustom)
                    && recipe.pinnedQuickAction
                    && recipe.effectiveAllowRemote(isCustom: isCustom)
            }
            .prefix(2)
            .map { PushQuickActionHint(recipeId: $0.id, name: $0.name) }
    }
}
