import SwiftUI
import DiskhoundCore

extension OverviewView {
    func watchedDirsCard(_ t: ThemeTokens) -> some View {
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
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: topDirs.map(\.id))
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
