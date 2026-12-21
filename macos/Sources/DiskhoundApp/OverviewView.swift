import SwiftUI
import Charts
import DiskhoundCore

/// Row 02: Home Dashboard — 1:1 2-column Bento layout (272pt left summary, right trajectory + top 3 directories).
struct OverviewView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var appState: AppState

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)

        HStack(alignment: .top, spacing: 14) {
            leftSummaryCard(t)
                .frame(width: 272)

            VStack(spacing: 14) {
                trajectoryCard(t)
                watchedDirsCard(t)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.win)
    }

    private func leftSummaryCard(_ t: ThemeTokens) -> some View {
        let l = appState.l10n
        return VercelCard(padding: EdgeInsets(top: 15, leading: 17, bottom: 15, trailing: 17)) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 7) {
                    StatusDotView(level: appState.level)
                    Text(l.t("Disk Headroom", "磁盘余量"))
                        .font(.system(size: 15, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(t.fg)
                    Spacer()
                }

                Spacer(minLength: 0)

                // Ring stage
                VStack(spacing: 8) {
                    if let snap = appState.snapshot {
                        HeadroomRingView(
                            usedRatio: snap.usedPercentage / 100.0,
                            valueText: appState.formatCompact(snap.hardAvailableBytes),
                            subtitle: l.t("Hard Free", "真实可用"),
                            size: 108
                        )
                        HStack(spacing: 4) {
                            Text(l.alertLevel(appState.level))
                            Text(l.t("· Volume", "· 卷"))
                            Text(snap.volumePath)
                                .font(.system(size: 11, design: .monospaced))
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(t.dim)
                    } else {
                        HeadroomRingView(usedRatio: 0.1, valueText: "--", subtitle: l.t("Sampling", "采样中"), size: 108)
                        Text(l.t("Sampling volume...", "正在采样卷..."))
                            .font(.system(size: 11))
                            .foregroundStyle(t.dim)
                    }
                }
                .frame(maxWidth: .infinity)

                Spacer(minLength: 0)

                // Used capacity bar
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(l.t("Used Capacity", "已用容量"))
                            .font(.system(size: 11))
                            .foregroundStyle(t.dim)
                        Spacer()
                        if let snap = appState.snapshot {
                            HStack(spacing: 3) {
                                Text(String(format: "%.1f%%", snap.usedPercentage))
                                    .fontWeight(.semibold)
                                    .foregroundStyle(t.fg)
                                Text(l.t("of \(appState.formatCompact(snap.totalBytes))", "共 \(appState.formatCompact(snap.totalBytes))"))
                                    .foregroundStyle(t.dim)
                            }
                            .font(.system(size: 11))
                            .monospacedDigit()
                        } else {
                            Text("--")
                                .font(.system(size: 11))
                                .foregroundStyle(t.dim)
                        }
                    }
                    HairlineProgressBar(progress: (appState.snapshot?.usedPercentage ?? 0) / 100.0)
                }

                // Hairline KV metrics
                VStack(spacing: 0) {
                    HairlineDivider()
                        .padding(.bottom, 6)

                    kvRow(l.t("Purgeable", "可清除")) {
                        Text(appState.snapshot.map { appState.formatHuman($0.purgeableBytes) } ?? "--")
                            .font(.system(size: 12.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(t.fg)
                    }
                    HairlineDivider()
                    kvRow(l.t("Redline", "红线")) {
                        HStack(spacing: 3) {
                            Text("\(Int(appState.config.warningGB))G")
                                .foregroundStyle(t.warn)
                            Text("/")
                                .foregroundStyle(t.dim)
                            Text("\(Int(appState.config.criticalGB))G")
                                .foregroundStyle(t.crit)
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                    }
                    HairlineDivider()
                    kvRow(l.t("Last Sample", "最近采样")) {
                        Text(appState.snapshot?.timestamp.formatted(date: .omitted, time: .standard) ?? "--")
                            .font(.system(size: 11.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(t.dim)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func kvRow<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack {
            KickerText(label)
            Spacer()
            value()
        }
        .padding(.vertical, 7)
    }

    private func trajectoryCard(_ t: ThemeTokens) -> some View {
        let l = appState.l10n
        return VercelCard(padding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(l.t("Trajectory", "趋势"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(t.fg)
                    Spacer()
                    VercelSegmentedControl(
                        items: TrajectoryRange.allCases,
                        selection: $appState.selectedRange,
                        title: \.rawValue,
                        compact: true
                    )
                    .onChange(of: appState.selectedRange) { _, _ in
                        appState.reloadHistory()
                    }
                }

                if appState.historySamples.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.system(size: 20))
                            .foregroundStyle(t.dim)
                        Text(l.t("No trajectory samples yet", "暂无趋势采样记录"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(t.fg)
                        Text(l.t("Recorded automatically every \(appState.config.sampleIntervalSeconds)s", "每 \(appState.config.sampleIntervalSeconds) 秒自动记录一次"))
                            .font(.system(size: 11))
                            .foregroundStyle(t.dim)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 158)
                } else {
                    Chart {
                        ForEach(appState.historySamples, id: \.timestamp) { sample in
                            AreaMark(
                                x: .value("Time", sample.timestamp),
                                y: .value("Available GB", sample.hardAvailableGB)
                            )
                            .foregroundStyle(t.chartFill)

                            LineMark(
                                x: .value("Time", sample.timestamp),
                                y: .value("Available GB", sample.hardAvailableGB)
                            )
                            .foregroundStyle(t.chartStroke)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }

                        RuleMark(y: .value("Warning", appState.config.warningGB))
                            .foregroundStyle(t.warn)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            .annotation(position: .top, alignment: .trailing) {
                                Text(l.t("Warn \(Int(appState.config.warningGB))G", "警告 \(Int(appState.config.warningGB))G"))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(t.warn)
                            }

                        RuleMark(y: .value("Critical", appState.config.criticalGB))
                            .foregroundStyle(t.crit)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7))
                                .foregroundStyle(t.line)
                            AxisValueLabel {
                                if let gb = value.as(Double.self) {
                                    Text("\(Int(gb))G")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(t.dim)
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks { _ in
                            AxisValueLabel()
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(t.dim)
                        }
                    }
                    .frame(height: 158)
                }
            }
        }
    }

    private func watchedDirsCard(_ t: ThemeTokens) -> some View {
        let l = appState.l10n
        return VercelCard(padding: EdgeInsets(top: 13, leading: 16, bottom: 13, trailing: 16)) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(l.t("Watched Directories", "监控目录"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(t.fg)
                    Spacer()
                    Text(l.t("Top 3 · 24h growth", "前 3 项 · 24 小时增长"))
                        .font(.system(size: 11))
                        .foregroundStyle(t.dim)
                }

                let topDirs = Array(appState.directoryDeltas.filter(\.exists).prefix(3))
                if topDirs.isEmpty {
                    Text(l.t("Click Scan to inspect configured directories.", "点击「扫描」检查已配置的监控目录。"))
                        .font(.system(size: 12))
                        .foregroundStyle(t.dim)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(topDirs.enumerated()), id: \.element.id) { idx, dir in
                            HStack(spacing: 9) {
                                Image(systemName: iconName(for: dir.label))
                                    .font(.system(size: 12))
                                    .foregroundStyle(t.dim)
                                    .frame(width: 14)
                                Text(dir.label)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(t.fg)
                                    .lineLimit(1)
                                Spacer()
                                Text(appState.formatHuman(dir.currentBytes))
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(t.fg)
                                DeltaTagView(
                                    text: appState.formatSignedDelta(dir.delta24hBytes),
                                    isGrowing: dir.delta24hBytes > 0
                                )
                            }
                            .padding(.vertical, 8)
                            if idx < topDirs.count - 1 {
                                HairlineDivider()
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func iconName(for label: String) -> String {
        let lower = label.lowercased()
        if lower.contains("runner") || lower.contains("docker") { return "cpu" }
        if lower.contains("cache") || lower.contains("store") { return "square.stack.3d.up" }
        return "folder"
    }
}
