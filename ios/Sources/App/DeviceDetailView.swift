import Charts
import DiskhoundSync
import SwiftUI

struct DeviceDetailView: View {
    enum ChartWindow: String, CaseIterable, Identifiable {
        case day = "24h"
        case week = "7d"
        var id: String { rawValue }
    }

    let model: VaultAppModel
    let host: HostDeviceViewModel
    @State private var chartWindow: ChartWindow = .day

    private var hostEvents: [DecryptedEvent] {
        model.events.filter { $0.deviceId == host.deviceId }
    }

    private var activeCommand: ActiveCleanupStatus? {
        model.activeCommands[host.deviceId]
    }

    private var chartPoints: [HistoryPoint] {
        switch chartWindow {
        case .day:
            return host.bundle?.history24h ?? []
        case .week:
            return host.bundle?.history7d ?? []
        }
    }

    var body: some View {
        List {
            headerSection
            trendsSection
            watchedDirectoriesSection
            cleanupsSection
            eventsSection
        }
        .navigationTitle(host.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.refreshAll(triggerHostScan: true)
        }
    }

    // MARK: Headline Metrics

    private var headerSection: some View {
        Section {
            if let snap = host.snapshot {
                let ratio = HostFormatting.usedRatio(
                    totalBytes: snap.totalBytes,
                    hardAvailableBytes: snap.hardAvailableBytes
                )
                HStack(spacing: 16) {
                    DiskRingGauge(progress: ratio, tint: statusColor, size: 78)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(HostFormatting.formatBytes(snap.hardAvailableBytes)) available")
                            .font(.title3.weight(.bold).monospacedDigit())
                        Text("of \(HostFormatting.formatBytes(snap.totalBytes)) (\(snap.volumePath))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label(
                            host.online ? "Online • \(HostFormatting.formatRelativeTime(host.lastSeen))" : "Offline • Last seen \(HostFormatting.formatRelativeTime(host.lastSeen))",
                            systemImage: host.online ? "circle.fill" : "moon.zzz.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(host.online ? statusColor : .secondary)
                    }
                }
                .padding(.vertical, 4)

                LabeledContent("Purgeable Space", value: HostFormatting.formatBytes(snap.purgeableBytes))
                LabeledContent(
                    "VM Swap",
                    value: "\(HostFormatting.formatBytes(snap.vmSwapUsedBytes)) / \(HostFormatting.formatBytes(snap.vmSwapTotalBytes))"
                )
                LabeledContent("APFS Snapshots", value: "\(snap.apfsSnapshotCount)")
            } else {
                Text("No telemetry snapshot received yet.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 24h / 7d Swift Charts

    private var trendsSection: some View {
        Section {
            Picker("Window", selection: $chartWindow) {
                ForEach(ChartWindow.allCases) { window in
                    Text(window.rawValue).tag(window)
                }
            }
            .pickerStyle(.segmented)

            if chartPoints.isEmpty {
                Text("No historical trend points available yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Hard Available (GB)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Chart(chartPoints, id: \.timestamp) { point in
                        AreaMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Free GB", Double(point.hardAvailableBytes) / 1_000_000_000)
                        )
                        .foregroundStyle(.blue.opacity(0.18))
                        LineMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Free GB", Double(point.hardAvailableBytes) / 1_000_000_000)
                        )
                        .foregroundStyle(.blue)
                    }
                    .frame(height: 140)

                    Text("VM Swap Used (GB)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    Chart(chartPoints, id: \.timestamp) { point in
                        LineMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Swap GB", Double(point.vmSwapUsedBytes) / 1_000_000_000)
                        )
                        .foregroundStyle(.purple)
                    }
                    .frame(height: 90)
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Disk & Swap Trends")
        }
    }

    // MARK: Watched Directories

    private var watchedDirectoriesSection: some View {
        Section("Watched Directories (24h Growth)") {
            let dirs = host.bundle?.watchedDirectories ?? []
            if dirs.isEmpty {
                Text("No watched directories reported.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(dirs, id: \.path) { dir in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dir.label)
                                .font(.subheadline.weight(.medium))
                            Text(dir.path)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(HostFormatting.formatBytes(dir.currentBytes))
                                .font(.subheadline.monospacedDigit())
                            Text(HostFormatting.formatSignedDelta(dir.delta24hBytes))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(dir.delta24hBytes > 0 ? .orange : .green)
                        }
                    }
                }
            }
        }
    }

    // MARK: Emergency Cleanups

    private var cleanupsSection: some View {
        Section {
            if let active = activeCommand {
                activeCommandRow(active)
            }

            let allowlisted = (host.bundle?.cleanups ?? []).filter { $0.allowRemote }
            if allowlisted.isEmpty {
                Text("No remote-allowlisted cleanups enabled on this host.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                let remoteEnabled = host.snapshot?.remoteControlEnabled ?? false
                let canRun = host.online && remoteEnabled && (activeCommand?.state != .running)

                if !host.online {
                    Label("Host is offline. Remote cleanups are disabled and never queued.", systemImage: "wifi.slash")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if !remoteEnabled {
                    Label("Remote control is disabled in macOS Diskhound Settings.", systemImage: "hand.raised")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(allowlisted, id: \.id) { recipe in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(recipe.name)
                                    .font(.subheadline.weight(.medium))
                                if BiometricAuthPolicy.requiresBiometricAuth(for: recipe) {
                                    Image(systemName: "faceid")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                            if let est = recipe.estimatedReclaimableBytes, est > 0 {
                                Text("Est. \(HostFormatting.formatBytes(est))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Run") {
                            model.requestCleanupConfirmation(host: host, recipe: recipe)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!canRun)
                    }
                }
            }
        } header: {
            Text("Emergency Cleanups")
        }
    }

    private func activeCommandRow(_ active: ActiveCleanupStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if active.state == .running {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(active.recipeName)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if active.state == .running {
                    Button("Stop", role: .destructive) {
                        Task { await model.cancelActiveCleanup(hostId: host.deviceId) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else {
                    Text(active.state.rawValue.capitalized)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(active.state == .succeeded ? .green : .orange)
                }
            }

            HStack(spacing: 12) {
                if let freed = active.reclaimedBytes {
                    Text("Reclaimed: \(HostFormatting.formatSignedDelta(freed))")
                        .font(.caption.monospacedDigit())
                }
                if let code = active.exitCode {
                    Text("Exit \(code)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let message = active.message, !message.isEmpty {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Event Timeline

    private var eventsSection: some View {
        Section("Recent Events") {
            if hostEvents.isEmpty {
                Text("No alerts or cleanup events yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(hostEvents.prefix(20)) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(event.payload.title)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(HostFormatting.formatRelativeTime(event.createdAt))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(event.payload.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let attribution = event.payload.attributionSummary, !attribution.isEmpty {
                            Text(attribution)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var statusColor: Color {
        guard host.online else { return .gray }
        switch host.alertLevel {
        case .critical: return .red
        case .warning: return .orange
        case .ok: return .green
        }
    }
}
