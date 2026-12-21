import SwiftUI

extension SettingsView {
    func shortcutsSection(_ t: ThemeTokens) -> some View {
        let l = appState.l10n
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                l.t("Keyboard Shortcuts", "快捷键"),
                subtitle: l.t("Default shortcuts while Diskhound is active.", "Diskhound 位于前台时可用的默认快捷键。"),
                t: t
            )

            shortcutGroup(l.t("Navigation", "导航")) {
                ForEach(Array(MainTab.allCases.enumerated()), id: \.element.id) { index, tab in
                    shortcutRow(l.tab(tab), "⌘\(index + 1)", t)
                }
                shortcutRow(l.t("Show Activity", "查看活动"), "⇧⌘L", t)
                shortcutRow(l.t("Find Directory", "查找目录"), "⌘F", t)
            }

            shortcutGroup(l.t("App", "应用")) {
                shortcutRow(l.t("Scan Now", "立即扫描"), "⌘R", t)
                shortcutRow(l.t("Copy Disk Summary", "复制磁盘状态摘要"), "⇧⌘C", t)
                shortcutRow(l.t("New Playbook", "新建清理方案"), "⌘N", t)
                shortcutRow(l.t("Settings", "设置"), "⌘,", t)
                shortcutRow(l.t("Diskhound Help", "Diskhound 帮助"), "⇧⌘/", t)
            }

            shortcutGroup(l.tab(.explorer)) {
                shortcutRow(l.t("Go to Folder", "前往目录"), "⇧⌘G", t)
                shortcutRow(l.t("Go Back", "返回上一级"), "⌘↑", t)
                shortcutRow(l.t("Open Selected Directory", "打开所选目录"), "⌘↓", t)
                shortcutRow(l.t("Show in Finder", "在 Finder 中显示"), "⇧⌘F", t)
                shortcutRow(l.t("Toggle Inspector", "显示或隐藏检查器"), "⌘I", t)
                shortcutRow(l.t("Toggle Inspector for Selection", "显示或隐藏所选目录的检查器"), l.t("Space", "空格"), t)
            }
        }
    }

    private func shortcutGroup<Rows: View>(_ title: String, @ViewBuilder rows: @escaping () -> Rows) -> some View {
        VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 10, trailing: 15)) {
            VStack(alignment: .leading, spacing: 6) {
                KickerText(title)
                HairlineDivider()
                rows()
            }
        }
    }

    private func shortcutRow(_ title: String, _ keys: String, _ t: ThemeTokens) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys)
                .fontWeight(.medium)
                .padding(.horizontal, 7)
                .frame(minWidth: 42, minHeight: 22)
                .background(t.codeBg, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(t.line))
        }
        .font(.system(size: 12))
        .foregroundStyle(t.fg)
        .accessibilityElement(children: .combine)
    }
}
