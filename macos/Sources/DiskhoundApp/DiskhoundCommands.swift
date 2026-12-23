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
        CommandGroup(replacing: .appSettings) {
            Button(l.t("Settings…", "设置…")) { show(.settings) }.keyboardShortcut(",")
            Button(l.t("Keyboard Shortcuts…", "快捷键…")) {
                openWindow(id: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
                appState.showShortcuts = true
            }
        }
        CommandGroup(replacing: .newItem) {
            Button(l.t("New Playbook…", "新建清理方案…")) {
                show(.cleanups)
                appState.editingRecipe = .newDraft()
            }
            .keyboardShortcut("n")
            .disabled(appState.editingRecipe != nil || appState.running != nil)
        }
        CommandGroup(after: .sidebar) {
            Button(l.tab(.home)) { show(.home) }.keyboardShortcut("1")
            Button(l.tab(.cleanups)) { show(.cleanups) }.keyboardShortcut("2")
            Button(l.tab(.settings)) { show(.settings) }.keyboardShortcut("3")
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
