import SwiftUI

struct SettingsShortcuts: View {
    let l: L10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l.t("Keyboard shortcuts", "快捷键")).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button(l.t("Done", "完成")) { dismiss() }
                    .buttonStyle(VercelButtonStyle()).keyboardShortcut(.cancelAction)
            }
            Text(l.t("Available while Diskhound is active", "Diskhound 位于前台时可用")).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 24) {
                group(l.t("Navigation & window", "导航与窗口"), [
                    (l.tab(.home), "⌘1"),
                    (l.tab(.cleanups), "⌘2"),
                    (l.tab(.settings), "⌘3 / ⌘,"),
                    (l.t("Shortcuts", "快捷键"), "?"),
                    (l.t("Close window", "关闭窗口"), "⌘W")
                ])
                group(l.t("Actions", "常用操作"), [
                    (l.t("Scan now", "立即扫描"), "⌘R"),
                    (l.t("Copy summary", "复制磁盘摘要"), "⇧⌘C"),
                    (l.t("New cleanup", "新建清理方案"), "⌘N"),
                    (l.t("Diskhound Help", "Diskhound 帮助"), "⇧⌘/")
                ])
            }
        }.font(.system(size: 12)).padding(20).frame(width: 504)
            .background(ThemeTokens.vercel(for: scheme).surface)
    }

    private func group(_ title: String, _ items: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).foregroundStyle(.secondary).padding(.vertical, 8)
            ForEach(items.indices, id: \.self) { index in
                HairlineDivider()
                HStack {
                    Text(items[index].0)
                    Spacer()
                    Text(items[index].1)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.horizontal, 6)
                        .frame(minWidth: 32, minHeight: 22)
                        .background(ThemeTokens.vercel(for: scheme).win, in: RoundedRectangle(cornerRadius: 5))
                }.frame(height: 34)
            }
        }.frame(maxWidth: .infinity)
    }
}
