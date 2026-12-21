import AppKit
import SwiftUI
import DiskhoundCore

struct DiskhoundCommands: Commands {
    @Bindable var appState: AppState
    @Environment(\.openWindow) private var openWindow

    private func show(_ tab: MainTab) {
        appState.selectedTab = tab
        openWindow(id: "dashboard")
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some Commands {
        let l = appState.l10n
        CommandGroup(after: .appInfo) {
            UpdateButton(appState: appState)
        }
        CommandGroup(replacing: .newItem) {
            Button(l.t("New Playbook…", "新建清理方案…")) {
                show(.cleanups)
                appState.editingRecipe = .newDraft()
            }
            .keyboardShortcut("n")
            .disabled(appState.editingRecipe != nil)
        }
        CommandGroup(after: .sidebar) {
            ForEach(Array(MainTab.allCases.enumerated()), id: \.element.id) { index, tab in
                Button(l.tab(tab)) { show(tab) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
            Button(l.t("Show Activity", "查看活动")) { show(.activity) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button(l.t("Find Directory…", "查找目录…")) {
                appState.requestSearch = true
                appState.searchRequest += 1
                show(.explorer)
            }.keyboardShortcut("f")
            Divider()
            Button(l.t("Scan Now", "立即扫描")) {
                Task { await appState.manualScan() }
            }
            .keyboardShortcut("r")
            .disabled(appState.isScanning)
            Button(l.t("Copy Disk Summary", "复制磁盘状态摘要")) {
                guard let snap = appState.snapshot else { return }
                let label = l.t("Available", "可用")
                let text = "\(snap.volumePath) · \(label) \(appState.formatHuman(snap.hardAvailableBytes)) / \(appState.formatHuman(snap.totalBytes)) · \(l.alertLevel(appState.level))"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(appState.snapshot == nil)
        }
        CommandGroup(replacing: .help) {
            Link(l.t("Diskhound Help", "Diskhound 帮助"), destination: URL(string: "https://github.com/yuler/diskhound#readme")!)
                .keyboardShortcut("/", modifiers: [.command, .shift])
        }
    }
}
