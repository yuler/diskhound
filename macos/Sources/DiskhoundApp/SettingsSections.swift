import AppKit
import SwiftUI
import DiskhoundCore

extension SettingsView {
    var directories: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(appState.config.watchedDirectories) { folder in
                            directoryRow(folder)
                            HairlineDivider()
                        }
                    }
                }.scrollIndicators(.hidden).frame(height: min(184, CGFloat(appState.config.watchedDirectories.count) * 46))
                HStack {
                    Button(action: addFolder) { Label(l.t("Add folder", "添加目录"), systemImage: "plus") }
                    Spacer()
                    Text(l.t("\(appState.config.watchedDirectories.count) folders", "\(appState.config.watchedDirectories.count) 个目录"))
                }.buttonStyle(.plain).frame(height: 45)
            }
            Text(l.t("Home and the menu bar show the three fastest-growing folders over 24 hours.",
                     "主页和菜单栏显示过去 24 小时增长最多的三个目录。")).foregroundStyle(t.dim)
        }
    }

    private func directoryRow(_ folder: WatchedDirectory) -> some View {
        let status = appState.directoryDeltas.first { $0.id == folder.id }?.status
        let access = appState.access
        return HStack(spacing: 10) {
            Text(l.directory(folder.label)).lineLimit(1)
            Text(folder.path).font(.system(size: 11, design: .monospaced))
                .foregroundStyle(t.dim).lineLimit(1).truncationMode(.middle).help(folder.path)
            Spacer(minLength: 0)
            if !access.includes(folder.path) || appState.needsPermission(folder) {
                Button(access.skipped(folder.path) || status == .denied ? l.t("Retry access", "重新授权") : l.t("Allow access", "授权")) {
                    appState.access.prompt = folder
                }.buttonStyle(VercelButtonStyle())
            } else if let status, status != .available {
                Text(l.scanStatus(status)).foregroundStyle(t.dim)
            }
            Button(l.t("Remove", "移除")) {
                var next = appState.config
                next.watchedDirectories.removeAll { $0.id == folder.id }
                appState.saveConfig(next)
            }.buttonStyle(.plain)
        }.frame(height: 45)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var next = appState.config
        guard !next.watchedDirectories.contains(where: { DiskhoundPaths.expandTilde($0.path) == url.path }) else { return }
        let folder = WatchedDirectory(label: url.lastPathComponent, path: url.path)
        next.watchedDirectories.append(folder)
        appState.access.allow(folder.path)
        appState.saveConfig(next)
    }

    var alerts: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                row(l.t("Low space notifications", "低于阈值时通知我")) {
                    VercelToggle(isOn: config(\.localNotificationsEnabled))
                }
                HairlineDivider()
                row(l.t("Channels", "通知渠道")) {
                    Button(l.t("Local, command, webhook…", "本地通知、命令与 Webhook…")) { editingChannels = true }
                        .buttonStyle(.plain)
                }
                HairlineDivider()
                interval(l.t("Cooldown", "通知冷却时间"), \.cooldownMinutes, [15, 30, 60], l.t("min", "分钟"))
            }
            Text(l.t("Change both thresholds under Monitoring.", "在监控页调整警告和严重阈值。")).foregroundStyle(t.dim)
            Button(l.t("Send test", "发送测试")) { Task { await appState.sendTestAlert() } }
                .buttonStyle(VercelButtonStyle())
            if let status = appState.testAlertStatus { Text(status).lineLimit(2).help(status) }
        }
    }

    var configFiles: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                row(l.t("Monitoring", "监控配置")) { file("config.toml") }
                HairlineDivider()
                row(l.t("Custom cleanups", "自定义清理方案")) { file("recipes.toml") }
                HairlineDivider()
                row(l.t("Location", "配置位置")) {
                    Button("~/.config/diskhound/") { NSWorkspace.shared.open(appState.configDirectoryURL) }
                        .buttonStyle(.plain)
                }
            }
            Button(l.t("Reload from disk", "从磁盘重新加载")) { appState.reloadFromDisk() }
                .buttonStyle(VercelButtonStyle())
            CLIInstaller(l: l)
        }
    }

    private func file(_ name: String) -> some View {
        Button(name) { NSWorkspace.shared.open(appState.configDirectoryURL.appendingPathComponent(name)) }
            .buttonStyle(.plain)
    }
}

struct AlertChannels: View {
    let appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var command = ""
    @State private var webhook = ""
    var body: some View {
        let l = appState.l10n
        VStack(alignment: .leading, spacing: 12) {
            Text(l.t("Additional alert channels", "其他告警渠道")).font(.headline)
            TextField(l.t("Command hook", "命令钩子"), text: $command)
            SecureField("Webhook URL", text: $webhook)
            HStack {
                Spacer()
                Button(l.t("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(l.t("Save", "保存")) {
                    var next = appState.config
                    next.alertCommand = command
                    next.alertWebhookURL = webhook
                    appState.saveConfig(next)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 400).onAppear {
            command = appState.config.alertCommand
            webhook = appState.config.alertWebhookURL
        }
    }
}
