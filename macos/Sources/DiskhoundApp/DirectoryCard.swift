import SwiftUI
import DiskhoundCore

struct DirectoryCard: View {
    @Bindable var appState: AppState
    var compact = false
    let manage: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let l = appState.l10n
        let t = ThemeTokens.vercel(for: scheme)
        let rows = appState.topDirectories
        let needsAccess = appState.config.watchedDirectories.contains { folder in
            !appState.access.skipped(folder.path) && (!appState.access.includes(folder.path) || appState.needsPermission(folder))
        }
        let title = l.t("24h growth", "24 小时增长")
        VStack(spacing: 0) {
            HStack {
                Text(compact ? title : l.t("Watched folders", "监控目录"))
                    .font(.system(size: compact ? 12 : 14, weight: .semibold))
                Spacer()
                if needsAccess {
                    Button(l.t("Folder access…", "目录授权…"), action: manage)
                        .buttonStyle(.plain).foregroundStyle(t.warn)
                } else if compact, let date = appState.snapshot?.timestamp {
                    Text(date, style: .time).foregroundStyle(t.dim)
                } else if !compact { Text(title).foregroundStyle(t.dim) }
            }.frame(height: 21).padding(.bottom, 6)
            ForEach(rows) { row in
                let meta = appState.config.watchedDirectories.first { $0.id == row.id }
                let overWarn = meta?.warnMB.map { row.currentBytes >= Int64($0) * 1_000_000 } ?? false
                HairlineDivider()
                HStack(spacing: 7) {
                    Image(systemName: meta?.kind == .log ? "doc.text" : "folder")
                        .foregroundStyle(overWarn ? t.warn : t.dim)
                    Text(l.directory(row.label)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 2)
                    Text(appState.formatHuman(row.currentBytes))
                        .foregroundStyle(overWarn ? t.warn : t.dim)
                    Text(row.hasBaseline ? appState.formatSignedDelta(row.delta24hBytes) : "—")
                        .fontWeight(.semibold).frame(minWidth: 65, alignment: .trailing)
                }
                .frame(height: 30).font(.system(size: 11.5)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.85)
            }
            if rows.isEmpty {
                Button(l.t("Manage watched folders…", "管理监控目录…"), action: manage)
                    .buttonStyle(.plain).foregroundStyle(t.dim).padding(.vertical, 12)
            }
            if !compact { Spacer(minLength: 0) }
        }
    }
}
