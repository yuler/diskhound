import DiskhoundSync
import SwiftUI
@preconcurrency import WidgetKit

// MARK: - Timeline Entry

struct DiskhoundWidgetEntry: TimelineEntry, Sendable {
    let date: Date
    let hosts: [CachedHostState]
    let isPaired: Bool

    static let placeholder = DiskhoundWidgetEntry(
        date: Date(),
        hosts: [
            CachedHostState(
                deviceId: "placeholder-mac",
                online: true,
                lastSeen: Date(),
                alwaysOn: true,
                snapshot: SnapshotPayload(
                    timestamp: Date(),
                    hostName: "MacBook Pro",
                    osName: "macOS 15",
                    volumePath: "/",
                    totalBytes: 1_000_000_000_000,
                    hardAvailableBytes: 142_000_000_000,
                    purgeableBytes: 24_000_000_000,
                    vmSwapUsedBytes: 2_000_000_000,
                    vmSwapTotalBytes: 8_000_000_000,
                    apfsSnapshotCount: 2,
                    alertLevel: .ok,
                    remoteControlEnabled: true,
                    alwaysOn: true
                ),
                bundle: nil,
                telemetryUpdatedAt: Date()
            )
        ],
        isPaired: true
    )
}

private struct SendableCompletion<Value>: @unchecked Sendable {
    let call: (Value) -> Void
}

// MARK: - Timeline Provider

struct DiskhoundTimelineProvider: TimelineProvider {
    private let store = KeychainIOSVaultStore()
    private let cache = SharedVaultCache()
    private let client = IOSRelayClient()

    func placeholder(in context: Context) -> DiskhoundWidgetEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (DiskhoundWidgetEntry) -> Void) {
        let cached = loadCachedEntry()
        completion(context.isPreview && cached.hosts.isEmpty ? .placeholder : cached)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DiskhoundWidgetEntry>) -> Void) {
        let initialEntry = loadCachedEntry()
        guard let credentials = try? store.load() else {
            let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
            completion(Timeline(entries: [initialEntry], policy: .after(nextRefresh)))
            return
        }

        let relayClient = client
        let vaultCache = cache
        let finish = SendableCompletion(call: completion)
        Task {
            var entry = initialEntry
            if let fresh = try? await relayClient.fetchVaultState(credentials: credentials) {
                let snapshot = CachedVaultSnapshot(
                    vaultId: fresh.vaultId,
                    updatedAt: fresh.serverTime,
                    hosts: fresh.hosts
                )
                try? vaultCache.save(snapshot)
                entry = DiskhoundWidgetEntry(
                    date: Date(),
                    hosts: HostFormatting.sortHosts(fresh.hosts),
                    isPaired: true
                )
            }
            let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date()
            finish.call(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }

    private func loadCachedEntry() -> DiskhoundWidgetEntry {
        let isPaired = (try? store.load()) != nil
        let hosts = HostFormatting.sortHosts(cache.load()?.hosts ?? [])
        return DiskhoundWidgetEntry(date: Date(), hosts: hosts, isPaired: isPaired)
    }
}

// MARK: - Widget Views

struct DiskhoundWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DiskhoundWidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemMedium:
            mediumView
        case .accessoryCircular:
            accessoryCircularView
        case .accessoryRectangular:
            accessoryRectangularView
        default:
            smallView
        }
    }

    @ViewBuilder
    private var smallView: some View {
        if let host = entry.hosts.first {
            let usedRatio = HostFormatting.usedRatio(
                totalBytes: host.snapshot?.totalBytes ?? 0,
                hardAvailableBytes: host.snapshot?.hardAvailableBytes ?? 0
            )
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor(for: host))
                        .frame(width: 8, height: 8)
                    Text(host.displayName)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                HStack {
                    Gauge(value: usedRatio) {
                        EmptyView()
                    } currentValueLabel: {
                        Text("\(Int((usedRatio * 100).rounded()))%")
                            .font(.caption2.bold())
                    }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(statusColor(for: host))
                    .frame(width: 52, height: 52)

                    Spacer(minLength: 4)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(HostFormatting.formatBytes(host.snapshot?.hardAvailableBytes ?? 0))
                            .font(.headline.monospacedDigit())
                            .minimumScaleFactor(0.75)
                            .lineLimit(1)
                        Text("free")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(host.online ? "Online" : "Offline")
                    .font(.caption2)
                    .foregroundStyle(host.online ? Color.secondary : Color.orange)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        } else {
            emptyStateView
                .containerBackground(.fill.tertiary, for: .widget)
        }
    }

    @ViewBuilder
    private var mediumView: some View {
        if entry.hosts.isEmpty {
            emptyStateView
                .containerBackground(.fill.tertiary, for: .widget)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Diskhound", systemImage: "internaldrive")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(entry.hosts.count) host\(entry.hosts.count == 1 ? "" : "s")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                ForEach(entry.hosts.prefix(3)) { host in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(statusColor(for: host))
                            .frame(width: 8, height: 8)
                        Text(host.displayName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        if let snapshot = host.snapshot {
                            Text(HostFormatting.formatBytes(snapshot.hardAvailableBytes))
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                        } else {
                            Text("—")
                                .foregroundStyle(.secondary)
                        }
                        Text(host.online ? "On" : "Off")
                            .font(.caption2)
                            .foregroundStyle(host.online ? Color.secondary : Color.orange)
                            .frame(width: 24, alignment: .trailing)
                    }
                }
                Spacer(minLength: 0)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
    }

    @ViewBuilder
    private var accessoryCircularView: some View {
        if let host = entry.hosts.first, let snapshot = host.snapshot {
            let usedRatio = HostFormatting.usedRatio(
                totalBytes: snapshot.totalBytes,
                hardAvailableBytes: snapshot.hardAvailableBytes
            )
            Gauge(value: usedRatio) {
                Image(systemName: "internaldrive")
            } currentValueLabel: {
                Text(HostFormatting.formatGigabytesNumber(snapshot.hardAvailableBytes))
                    .font(.caption2.monospacedDigit())
            }
            .gaugeStyle(.accessoryCircular)
            .containerBackground(.clear, for: .widget)
        } else {
            Image(systemName: "internaldrive")
                .containerBackground(.clear, for: .widget)
        }
    }

    @ViewBuilder
    private var accessoryRectangularView: some View {
        if let host = entry.hosts.first {
            VStack(alignment: .leading, spacing: 2) {
                Text(host.displayName)
                    .font(.headline)
                    .lineLimit(1)
                if let snapshot = host.snapshot {
                    Text("\(HostFormatting.formatBytes(snapshot.hardAvailableBytes)) free")
                        .font(.caption.monospacedDigit())
                }
                Text(host.online ? "Online" : "Offline")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .containerBackground(.clear, for: .widget)
        } else {
            Text("Pair Diskhound")
                .font(.caption)
                .containerBackground(.clear, for: .widget)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 6) {
            Image(systemName: "internaldrive")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(entry.isPaired ? "No Hosts Yet" : "Pair a Vault")
                .font(.caption.weight(.semibold))
            Text("Open Diskhound to connect a Mac.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func statusColor(for host: CachedHostState) -> Color {
        guard host.online else { return .gray }
        switch host.alertLevel {
        case .critical: return .red
        case .warning: return .orange
        case .ok: return .green
        }
    }
}

// MARK: - Widget & Bundle

struct DiskhoundStatusWidget: Widget {
    let kind = "DiskhoundStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DiskhoundTimelineProvider()) { entry in
            DiskhoundWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Diskhound")
        .description("Monitor free disk space and host status across your vault.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
        ])
    }
}

@main
struct DiskhoundWidgetBundle: WidgetBundle {
    var body: some Widget {
        DiskhoundStatusWidget()
    }
}
