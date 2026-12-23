import SwiftUI
import DiskhoundCore

struct AttributionPopoverView: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let l = appState.l10n
        let t = ThemeTokens.vercel(for: scheme)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(l.t("Disk attribution & events", "空间归因与事件日志"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    Task { await appState.runDiagnose() }
                } label: {
                    if appState.isDiagnosing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(l.t("Scan now", "立即归因"), systemImage: "magnifyingglass")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(VercelButtonStyle())
                .disabled(appState.isDiagnosing)
            }

            if let report = appState.attributionReport {
                attributionSummary(report, t: t, l: l)
            } else if !appState.isDiagnosing {
                Text(l.t(
                    "Scan safe hot roots (Caches, Logs, Developer, AI agents, Projects) to see what grew recently.",
                    "扫描安全热点目录（Caches、Logs、Developer、AI Agent、Projects）以定位近期增长来源。"
                ))
                .font(.system(size: 11))
                .foregroundStyle(t.dim)
            }

            if !appState.recentEvents.isEmpty {
                HairlineDivider()
                Text(l.t("Recent events (7d)", "近期事件（7 天）"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(t.dim)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(appState.recentEvents.prefix(8)) { event in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(event.type.rawValue.uppercased())
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(badgeColor(event.severity, t: t).opacity(0.15), in: Capsule())
                                        .foregroundStyle(badgeColor(event.severity, t: t))
                                    Text(event.title)
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(event.timestamp.formatted(date: .omitted, time: .shortened))
                                        .font(.system(size: 10))
                                        .foregroundStyle(t.dim)
                                        .monospacedDigit()
                                }
                                if !event.summary.isEmpty {
                                    Text(event.summary)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(t.dim)
                                        .lineLimit(2)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
        }
        .padding(14)
        .frame(width: 380)
        .onAppear {
            if appState.attributionReport == nil && !appState.isDiagnosing {
                Task { await appState.runDiagnose() }
            }
        }
    }

    @ViewBuilder
    private func attributionSummary(_ report: AttributionReport, t: ThemeTokens, l: L10n) -> some View {
        let watchedCanon = Set(appState.config.watchedDirectories.map { ConfigStore.canonicalWatchPath($0.path) })
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text("\(l.t("VM Swap", "虚拟内存 Swap")): \(appState.formatHuman(report.vmSwapUsedBytes)) / \(appState.formatHuman(report.vmSwapTotalBytes))")
                Spacer()
                Text("\(l.t("Attributed", "已归因")): \(appState.formatHuman(report.totalAttributedBytes))")
            }
            .font(.system(size: 11))
            .foregroundStyle(t.dim)
            .monospacedDigit()

            if report.topBuckets.isEmpty {
                Text(l.t("No large recent writes in safe roots.", "安全热点目录中无大体积近期写入。"))
                    .font(.system(size: 11))
                    .foregroundStyle(t.dim)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(report.topBuckets.prefix(8)) { bucket in
                            let isWatched = watchedCanon.contains(ConfigStore.canonicalWatchPath(bucket.path))
                            HStack(spacing: 6) {
                                Text(bucket.path)
                                    .font(.system(size: 11, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(bucket.path)
                                Spacer(minLength: 4)
                                Text(appState.formatHuman(bucket.bytes))
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                                if !isWatched && bucket.path.hasPrefix("~/") {
                                    Button(l.t("+ Watch", "+ 监控")) {
                                        appState.watchBucketPath(bucket.path)
                                    }
                                    .buttonStyle(VercelButtonStyle())
                                    .controlSize(.mini)
                                }
                            }
                            .frame(height: 24)
                        }
                    }
                }
                .frame(maxHeight: 165)
            }
        }
    }

    private func badgeColor(_ severity: EventSeverity, t: ThemeTokens) -> Color {
        switch severity {
        case .critical: t.crit
        case .warning: t.warn
        case .info: t.dim
        }
    }
}

extension AppState {
    func runDiagnose() async {
        guard let service, !isDiagnosing else { return }
        isDiagnosing = true
        defer { isDiagnosing = false }
        let hours = selectedRange.hours
        let extraRoots = Array(allowedPaths)
        let volumePath = config.volumePath
        let snap = snapshot
        let report = await Task.detached(priority: .userInitiated) {
            AttributionScanner.diagnose(
                hours: hours,
                scope: .safe,
                extraRoots: extraRoots,
                historyStore: service.historyStore,
                snapshot: snap,
                volumePath: volumePath
            )
        }.value
        self.attributionReport = report
    }

    func applyPreset(_ id: String) {
        guard let service else { return }
        do {
            if let result = try service.configStore.applyWatchPreset(id: id) {
                for entry in result.added {
                    access.allow(entry.path)
                }
                self.config = result.config
                if !result.added.isEmpty {
                    directoryDeltas = service.currentDeltas(for: result.config.watchedDirectories)
                    Task { await scanNow() }
                }
            }
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func isPresetApplied(_ preset: WatchPreset) -> Bool {
        let existing = Set(config.watchedDirectories.map { ConfigStore.canonicalWatchPath($0.path) })
        return preset.entries.allSatisfy { existing.contains(ConfigStore.canonicalWatchPath($0.path)) }
    }

    func watchBucketPath(_ path: String) {
        let label = URL(fileURLWithPath: DiskhoundPaths.expandTilde(path)).lastPathComponent
        let entry = WatchedDirectory(label: label, path: path)
        var next = config
        let canon = ConfigStore.canonicalWatchPath(path)
        guard !next.watchedDirectories.contains(where: { ConfigStore.canonicalWatchPath($0.path) == canon }) else { return }
        next.watchedDirectories.append(entry)
        access.allow(entry.path)
        saveConfig(next)
    }
}
