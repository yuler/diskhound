import SwiftUI
import Charts
import DiskhoundCore

struct OverviewView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredSample: DiskSnapshot?
    @State private var interval: ClosedRange<Date>?
    @State private var selectedDeltas: [DirectoryDelta]?
    @State private var live = false
    @Bindable var appState: AppState

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)

        HStack(alignment: .top, spacing: 14) {
            leftSummaryCard(t)
                .frame(width: 236)

            VStack(spacing: 14) {
                trajectoryCard(t)
                watchedDirsCard(t)
                    .frame(height: 190)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.win)
        .task(id: appState.historySamples.last?.timestamp) {
            guard let last = appState.historySamples.last else { live = false; return }
            let remaining = Double(appState.config.sampleIntervalSeconds) * 2 + last.timestamp.timeIntervalSinceNow
            live = remaining > 0
            guard live else { return }
            try? await Task.sleep(for: .seconds(remaining))
            if !Task.isCancelled { live = false }
        }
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
                    if let sample = hoveredSample {
                        Text(sample.timestamp.formatted(.dateTime.month().day().hour().minute()) + " · " + appState.formatCompact(sample.hardAvailableBytes))
                            .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.8)
                    } else if live {
                        Label(l.t("Live", "实时"), systemImage: "circle.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.green)
                    }
                    VercelSegmentedControl(
                        items: TrajectoryRange.allCases,
                        selection: $appState.selectedRange,
                        title: \.rawValue,
                        compact: true
                    )
                    .onChange(of: appState.selectedRange) { _, _ in
                        interval = nil
                        hoveredSample = nil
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
                    .frame(minHeight: 142, maxHeight: .infinity)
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

                        if let sample = hoveredSample ?? appState.historySamples.last {
                            if hoveredSample != nil {
                                RuleMark(x: .value("Time", sample.timestamp))
                                    .foregroundStyle(t.dim)
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            }
                            PointMark(x: .value("Time", sample.timestamp), y: .value("Available GB", sample.hardAvailableGB))
                                .symbol {
                                    SampleMarker(color: t.chartStroke, live: live && hoveredSample == nil)
                                }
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
                    .task(id: interval) {
                        guard let interval, let store = appState.service?.historyStore else {
                            selectedDeltas = nil
                            return
                        }
                        try? await Task.sleep(for: .milliseconds(110))
                        guard !Task.isCancelled else { return }
                        let values = await Task.detached(priority: .userInitiated) {
                            try? store.fetchDirectoryDeltas(
                                lookbackHours: interval.upperBound.timeIntervalSince(interval.lowerBound) / 3600,
                                until: interval.upperBound)
                        }.value
                        if !Task.isCancelled { selectedDeltas = values }
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geometry in
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 4).onChanged { drag in
                                    guard let anchor = proxy.plotFrame else { return }
                                    let frame = geometry[anchor]
                                    guard let start: Date = proxy.value(atX: drag.startLocation.x - frame.minX),
                                          let end: Date = proxy.value(atX: drag.location.x - frame.minX) else { return }
                                    interval = min(start, end)...max(start, end)
                                })
                                .onContinuousHover { phase in
                                    guard case .active(let point) = phase,
                                          let anchor = proxy.plotFrame,
                                          geometry[anchor].contains(point),
                                          let date: Date = proxy.value(atX: point.x - geometry[anchor].minX)
                                    else { hoveredSample = nil; return }
                                    hoveredSample = nearestSample(to: date)
                                }
                        }
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: appState.historySamples.last?.timestamp)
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
                    .frame(minHeight: 142, maxHeight: .infinity)
                }
            }
        }
    }

    // HistoryStore returns samples in ascending timestamp order.
    private func nearestSample(to date: Date) -> DiskSnapshot? {
        let samples = appState.historySamples
        var low = 0
        var high = samples.count
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].timestamp < date { low = mid + 1 } else { high = mid }
        }
        return samples[max(0, low - 1)..<min(samples.count, low + 1)].min {
            abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date))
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
                    if let interval {
                        Button(interval.lowerBound.formatted(date: .numeric, time: .shortened) + " – " +
                               interval.upperBound.formatted(date: .numeric, time: .shortened) + " ×") {
                            self.interval = nil
                        }.font(.caption).buttonStyle(.plain)
                    }
                    Button(appState.selectedRange.rawValue + "  ›") { appState.selectedTab = .explorer }.buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(t.dim)
                }

                let watched = Set(appState.config.watchedDirectories.map(\.id))
                let dirs = (selectedDeltas ?? appState.rangeDeltas).filter { watched.contains($0.id) }
                let trash = dirs.first { $0.path == "~/.Trash" }
                let topDirs = Array(dirs.filter { $0.exists && $0.id != trash?.id }.prefix(3)) + [trash].compactMap { $0 }
                if topDirs.isEmpty {
                    Text(l.t("Click Scan to inspect configured directories.", "点击「扫描」检查已配置的监控目录。"))
                        .font(.system(size: 12))
                        .foregroundStyle(t.dim)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(topDirs.enumerated()), id: \.element.id) { idx, dir in
                            HStack(spacing: 9) {
                                Image(systemName: dir.path == "~/.Trash" ? "trash" : iconName(for: dir.label))
                                    .font(.system(size: 12))
                                    .foregroundStyle(t.dim)
                                    .frame(width: 14)
                                Text(dir.label == "Trash" ? l.t("Trash", "废纸篓") : dir.label)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(t.fg)
                                    .lineLimit(1)
                                Spacer()
                                if !dir.exists {
                                    Text(l.t("Unavailable", "无法访问")).font(.caption).foregroundStyle(t.dim)
                                        .help(l.scanStatus(dir.status))
                                } else {
                                    Text(appState.formatHuman(dir.currentBytes))
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(t.fg)
                                    DeltaTagView(
                                        text: dir.hasBaseline ? appState.formatSignedDelta(dir.delta24hBytes) : "—",
                                        isGrowing: dir.delta24hBytes > 0
                                    )
                                }
                            }
                            .padding(.vertical, 6)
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
