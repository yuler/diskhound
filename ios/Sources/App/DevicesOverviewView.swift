import DiskhoundSync
import SwiftUI

struct DevicesOverviewView: View {
    let model: VaultAppModel
    let openPairingTab: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                if !model.isPaired {
                    unpairedEmptyView
                } else if model.hosts.isEmpty {
                    noHostsView
                } else {
                    hostsListView
                }
            }
            .navigationTitle("Devices")
            .toolbar {
                if model.isPaired {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await model.refreshAll(triggerHostScan: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(model.isLoading)
                    }
                }
            }
        }
    }

    private var hostsListView: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if let error = model.errorBanner {
                    ErrorBannerView(message: error) {
                        model.errorBanner = nil
                    }
                }

                ForEach(model.hosts) { host in
                    NavigationLink(value: host.deviceId) {
                        HostCardView(
                            host: host,
                            activeCommand: model.activeCommands[host.deviceId]
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .refreshable {
            await model.refreshAll(triggerHostScan: true)
        }
        .navigationDestination(for: String.self) { deviceId in
            if let host = model.hosts.first(where: { $0.deviceId == deviceId }) {
                DeviceDetailView(model: model, host: host)
            } else {
                ContentUnavailableView("Host Not Found", systemImage: "externaldrive.badge.xmark")
            }
        }
    }

    private var unpairedEmptyView: some View {
        ContentUnavailableView {
            Label("No Vault Paired", systemImage: "lock.shield")
        } description: {
            Text("Create an encrypted vault or scan a pairing QR code from your Mac to monitor disk space remotely.")
        } actions: {
            Button("Pair Vault", action: openPairingTab)
                .buttonStyle(.borderedProminent)
        }
    }

    private var noHostsView: some View {
        ContentUnavailableView {
            Label("Waiting for Hosts", systemImage: "desktopcomputer")
        } description: {
            Text("Your vault is ready. Pair a Mac with `diskhound pair` or Diskhound Settings to see live disk metrics.")
        } actions: {
            Button("Open Pairing QR", action: openPairingTab)
                .buttonStyle(.borderedProminent)
        }
    }
}

// MARK: - Host Summary Card & Ring Gauge

struct HostCardView: View {
    let host: HostDeviceViewModel
    let activeCommand: ActiveCleanupStatus?

    private var usedRatio: Double {
        guard let snap = host.snapshot else { return 0 }
        return HostFormatting.usedRatio(
            totalBytes: snap.totalBytes,
            hardAvailableBytes: snap.hardAvailableBytes
        )
    }

    private var accentColor: Color {
        guard host.online else { return .gray }
        switch host.alertLevel {
        case .critical: return .red
        case .warning: return .orange
        case .ok: return .green
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                DiskRingGauge(
                    progress: usedRatio,
                    tint: accentColor,
                    size: 62
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(host.displayName)
                            .font(.headline)
                            .lineLimit(1)
                        Spacer()
                        statusPill
                    }

                    if let snap = host.snapshot {
                        Text("\(HostFormatting.formatBytes(snap.hardAvailableBytes)) hard free")
                            .font(.title3.weight(.semibold).monospacedDigit())
                        Text("\(snap.osName) • Updated \(HostFormatting.formatRelativeTime(host.lastSeen))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Awaiting first snapshot…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let snap = host.snapshot {
                HStack(spacing: 8) {
                    MetricBadge(
                        label: "Purgeable",
                        value: HostFormatting.formatBytes(snap.purgeableBytes),
                        icon: "sparkles"
                    )
                    MetricBadge(
                        label: "VM Swap",
                        value: HostFormatting.formatBytes(snap.vmSwapUsedBytes),
                        icon: "memorychip"
                    )
                    if let active = activeCommand, active.state == .running {
                        MetricBadge(
                            label: "Running",
                            value: active.recipeName,
                            icon: "bolt.fill"
                        )
                    }
                }
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var statusPill: some View {
        let title = host.online ? host.alertLevel.rawValue.capitalized : "Offline"
        return HStack(spacing: 4) {
            Circle()
                .fill(accentColor)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(accentColor.opacity(0.14), in: Capsule())
        .foregroundStyle(accentColor)
    }
}

struct DiskRingGauge: View {
    let progress: Double
    let tint: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.18), lineWidth: size * 0.13)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: size * 0.13, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((progress * 100).rounded()))%")
                .font(.system(size: size * 0.24, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: size, height: size)
    }
}

struct MetricBadge: View {
    let label: String
    let value: String
    let icon: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("\(label): \(value)")
                .font(.caption2.monospacedDigit())
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}

struct ErrorBannerView: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
    }
}
