import SwiftUI
import Charts
import DiskhoundCore

struct OverviewView: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let l = appState.l10n
        let t = ThemeTokens.vercel(for: scheme)
        HStack(spacing: 10) {
            VercelCard {
                VStack(spacing: 0) {
                    HStack {
                        StatusDotView(level: appState.level)
                        Text(l.t("Disk space", "磁盘余量")).font(.system(size: 14, weight: .semibold))
                        Spacer()
                    }
                    Spacer()
                    CapacityRing(appState: appState, size: 106)
                    Text(volumeName).font(.system(size: 11)).foregroundStyle(t.dim)
                        .lineLimit(1).padding(.top, 10)
                    Spacer()
                    CapacityDetails(appState: appState)
                    HairlineDivider().padding(.vertical, 10)
                    HStack {
                        Text(l.t("Last sample", "上次采样")).foregroundStyle(t.dim)
                        Spacer()
                        if let date = appState.snapshot?.timestamp {
                            Text(date.formatted(date: .omitted, time: .standard)).monospacedDigit()
                        }
                    }.font(.system(size: 11))
                }
            }.frame(width: 191)
            VStack(spacing: 10) {
                TrendView(appState: appState).frame(height: 187)
                VercelCard(padding: EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14)) {
                    DirectoryCard(appState: appState) {
                        appState.settingsSection = .directories
                        appState.selectedTab = .settings
                    }
                }
            }
        }
        .onAppear { markInitialLoadAnimatedIfReady() }
        .onChange(of: appState.snapshot != nil) { _, ready in
            if ready { markInitialLoadAnimatedIfReady() }
        }
    }

    private func markInitialLoadAnimatedIfReady() {
        guard appState.snapshot != nil, !appState.hasAnimatedInitialLoad else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            appState.hasAnimatedInitialLoad = true
        }
    }

    private var volumeName: String {
        let path = appState.config.volumePath
        let name = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeNameKey]).volumeName
        return [name, path].compactMap { $0 }.joined(separator: "   ")
    }
}

struct CapacityRing: View {
    let appState: AppState
    let size: CGFloat
    var body: some View {
        HeadroomRingView(
            usedRatio: appState.gaugeState.progress,
            valueText: appState.menuBarTitle,
            subtitle: appState.l10n.t("Free space", "可用空间"),
            size: size,
            hasData: appState.snapshot != nil,
            animateFromZero: !appState.hasAnimatedInitialLoad
        )
    }
}

struct CapacityDetails: View {
    let appState: AppState
    var compact = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = ThemeTokens.vercel(for: scheme)
        let l = appState.l10n
        let snap = appState.snapshot
        VStack(spacing: compact ? 5 : 8) {
            HStack {
                Text(l.t("Used", "已用")).foregroundStyle(t.dim)
                Spacer(minLength: 1)
                if let snap {
                    Text(String(format: "%.1f%% · %@", snap.usedPercentage, appState.formatHuman(snap.totalBytes)))
                }
            }
            HairlineProgressBar(
                progress: appState.gaugeState.progress,
                hasData: snap != nil,
                animateFromZero: !appState.hasAnimatedInitialLoad
            )
            HStack {
                Text(l.t("Purgeable", "可清除")).foregroundStyle(t.dim)
                Spacer()
                Text(snap.map { appState.formatHuman($0.purgeableBytes) } ?? "—")
            }
            HStack(spacing: 3) {
                Text(l.t("Warn / Crit", "警告 / 严重")).foregroundStyle(t.dim)
                Spacer(minLength: 1)
                Text(appState.formatCompact(ByteFormatting.fromGB(appState.config.warningGB))).foregroundStyle(t.warn)
                Text("/")
                Text(appState.formatCompact(ByteFormatting.fromGB(appState.config.criticalGB))).foregroundStyle(t.crit)
            }
        }
        .font(.system(size: compact ? 10 : 11)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }
}

private struct TrendView: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var drawn = false

    var body: some View {
        let t = ThemeTokens.vercel(for: scheme)
        let l = appState.l10n
        VercelCard(padding: EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14)) {
            VStack(spacing: 6) {
                HStack {
                    Text(l.t("Free space", "可用空间")).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    VercelSegmentedControl(items: TrajectoryRange.allCases, selection: $appState.selectedRange,
                                           title: { $0.rawValue }, compact: true)
                }
                if appState.historySamples.count < 2 {
                    Text(l.t("Waiting for the next sample", "等待下一次采样"))
                        .foregroundStyle(t.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    plot(t)
                        .mask(alignment: .leading) {
                            Rectangle().scaleEffect(x: drawn || reduced ? 1 : 0, anchor: .leading)
                        }
                        .onAppear { withAnimation(.easeOut(duration: 1.2)) { drawn = true } }
                }
            }
        }
        .onChange(of: appState.selectedRange) { appState.reloadHistory() }
    }

    private func plot(_ t: ThemeTokens) -> some View {
        Chart(appState.historySamples, id: \.timestamp) { sample in
            let x = PlottableValue.value("Time", sample.timestamp)
            let y = PlottableValue.value(appState.unit, Double(sample.hardAvailableBytes) / appState.displayUnit)
            AreaMark(x: x, y: y).foregroundStyle(LinearGradient(colors: [t.fg.opacity(0.15), .clear],
                                                               startPoint: .top, endPoint: .bottom))
            LineMark(x: x, y: y).foregroundStyle(t.fg).lineStyle(StrokeStyle(lineWidth: 2))
            if sample.timestamp == appState.historySamples.last?.timestamp {
                PointMark(x: x, y: y).foregroundStyle(t.fg).symbolSize(40)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(t.line)
                AxisValueLabel { if let n = value.as(Double.self) {
                    Text("\(n, format: .number.precision(.fractionLength(0...1))) \(appState.unit)")
                }}
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel { if let date = value.as(Date.self) {
                    Text(appState.selectedRange == .day
                         ? date.formatted(date: .omitted, time: .shortened)
                         : date.formatted(.dateTime.month(.defaultDigits).day()))
                }}
            }
        }
    }
}
