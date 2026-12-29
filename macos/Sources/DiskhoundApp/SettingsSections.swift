import AppKit
import SwiftUI
import DiskhoundCore

extension SettingsView {
    var directories: some View {
        let deniedFolders = appState.config.watchedDirectories.filter { appState.needsPermission($0) }
        return VStack(alignment: .leading, spacing: 12) {
            if let firstDenied = deniedFolders.first {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(t.warn)
                    Text(l.t(
                        "Some folders need macOS permission to scan.",
                        "部分目录需要 macOS 访问权限才能扫描。"
                    ))
                    .foregroundStyle(t.fg)
                    Spacer()
                    Button(l.t("Grant access…", "去授权…")) {
                        appState.access.prompt = firstDenied
                    }
                    .buttonStyle(VercelButtonStyle())
                }
                .font(.system(size: 11))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(t.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(t.warn.opacity(0.35), lineWidth: 1)
                )
            }
            card {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(appState.config.watchedDirectories) { folder in
                            directoryRow(folder)
                            HairlineDivider()
                        }
                    }
                }.scrollIndicators(.never).frame(height: min(deniedFolders.isEmpty ? 184 : 140, CGFloat(appState.config.watchedDirectories.count) * 41))
                HStack {
                    Button(action: addFolder) { Label(l.t("Add folder", "添加目录"), systemImage: "plus") }
                    Spacer()
                    Text(l.t("\(appState.config.watchedDirectories.count) folders", "\(appState.config.watchedDirectories.count) 个目录"))
                }.buttonStyle(.plain).frame(height: 40)
            }
            HStack(spacing: 6) {
                Text(l.t("Presets:", "预设组:")).font(.system(size: 11)).foregroundStyle(t.dim)
                ForEach(appState.watchPresets) { preset in
                    let applied = appState.isPresetApplied(preset)
                    Button {
                        appState.applyPreset(preset.id)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: applied ? "checkmark" : "plus")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(preset.id)
                                .font(.system(size: 10.5, weight: .medium))
                        }
                    }
                    .buttonStyle(VercelButtonStyle())
                    .disabled(applied)
                    .help(preset.description)
                }
                Spacer(minLength: 0)
            }
            Text(l.t("Home and the menu bar show the three fastest-growing folders over 24 hours.",
                     "主页和菜单栏显示过去 24 小时增长最多的三个目录。")).foregroundStyle(t.dim)
        }
        .task {
            await appState.refreshPermissionsIfNeeded()
        }
    }

    private func directoryRow(_ folder: WatchedDirectory) -> some View {
        let status = appState.directoryDeltas.first { $0.id == folder.id }?.status
        let access = appState.access
        return HStack(spacing: 10) {
            Button {
                var next = appState.config
                if let idx = next.watchedDirectories.firstIndex(where: { $0.id == folder.id }) {
                    next.watchedDirectories[idx].kind = folder.kind == .log ? .folder : .log
                    appState.saveConfig(next)
                }
            } label: {
                Image(systemName: folder.kind == .log ? "doc.text" : "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(folder.kind == .log ? t.warn : t.dim)
            }
            .buttonStyle(.plain)
            .help(l.t("Toggle folder / key log kind", "切换普通目录 / 关键日志类型"))
            Text(l.directory(folder.label)).lineLimit(1)
            if let warnMB = folder.warnMB {
                Text(">\(warnMB)MB")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(t.warn)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(t.warn.opacity(0.12), in: Capsule())
            }
            Text(folder.path).font(.system(size: 11, design: .monospaced))
                .foregroundStyle(t.dim).lineLimit(1).truncationMode(.middle).help(folder.path)
            Spacer(minLength: 0)
            if !access.includes(folder.path) || appState.needsPermission(folder) {
                Button(access.skipped(folder.path)
                       ? l.t("Allow access", "授权")
                       : (status == .denied ? l.t("Retry access", "重新授权") : l.t("Allow access", "授权"))) {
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
        }.frame(height: 40)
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
        appState.syncDirectoryAccess(notifyDaemon: false)
        appState.saveConfig(next)
    }

    var alerts: some View {
        AlertsSettingsSection(appState: appState)
    }

    var configFiles: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                row(l.t("Monitoring", "监控配置")) { file("config.toml") }
                HairlineDivider()
                row(l.t("Cleanup config", "清理配置")) { file("cleanup.toml") }
                HairlineDivider()
                row(l.t("Location", "配置位置")) {
                    Button("~/.config/diskhound/") { NSWorkspace.shared.open(appState.configDirectoryURL) }
                        .buttonStyle(.plain)
                }
            }
            Button(l.t("Reload from disk", "从磁盘重新加载")) {
                Task { await appState.reloadFromDisk() }
            }
            .buttonStyle(VercelButtonStyle())
            CLIInstaller(l: l)
        }
    }

    private func file(_ name: String) -> some View {
        Button(name) { NSWorkspace.shared.open(appState.configDirectoryURL.appendingPathComponent(name)) }
            .buttonStyle(.plain)
    }
}

struct AlertsSettingsSection: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var command = ""
    @State private var webhook = ""
    @State private var savedHint = false

    private var l: L10n { appState.l10n }
    private var t: ThemeTokens { .vercel(for: scheme) }
    private var hasUnsavedChanges: Bool {
        command != appState.config.alertCommand || webhook != appState.config.alertWebhookURL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if appState.config.localNotificationsEnabled && appState.notificationAuthStatus == .denied {
                HStack(spacing: 8) {
                    Image(systemName: "bell.slash.fill").foregroundStyle(t.warn)
                    Text(l.t(
                        "Notifications are disabled for Diskhound in System Settings.",
                        "系统设置中未允许 Diskhound 发送通知。"
                    ))
                    Spacer()
                    Button(l.t("Open Settings", "打开设置")) {
                        appState.openNotificationSettings()
                    }
                    .buttonStyle(VercelButtonStyle())
                }
                .font(.system(size: 11))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(t.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(t.warn.opacity(0.35), lineWidth: 1)
                )
            }

            VercelCard(padding: EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)) {
                VStack(spacing: 0) {
                    HStack {
                        Text(l.t("Low space notifications", "低于阈值时通知我"))
                        Spacer()
                        VercelToggle(isOn: Binding(
                            get: { appState.config.localNotificationsEnabled },
                            set: { value in
                                var next = appState.config
                                next.localNotificationsEnabled = value
                                appState.saveConfig(next)
                                if value { Task { await appState.refreshNotificationStatus() } }
                            }
                        ))
                    }.frame(height: 38)
                    HairlineDivider()
                    HStack {
                        Text(l.t("Cooldown", "通知冷却时间"))
                        Spacer()
                        VercelValueGroup(
                            items: Set([15, 30, 60, appState.config.cooldownMinutes]).sorted(),
                            selection: Binding(
                                get: { appState.config.cooldownMinutes },
                                set: { value in
                                    var next = appState.config
                                    next.cooldownMinutes = value
                                    appState.saveConfig(next)
                                }
                            ),
                            compact: true,
                            help: { "\($0) \(l.t("min", "分钟"))" }
                        ) { n in
                            Text("\(n)m")
                        }
                    }.frame(height: 38)
                    HairlineDivider()
                    HStack(spacing: 12) {
                        Text(l.t("Command hook", "命令钩子"))
                            .frame(width: 96, alignment: .leading)
                        TextField(l.t("Optional shell command", "可选 Shell 命令"), text: $command)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }.frame(height: 38)
                    HairlineDivider()
                    HStack(spacing: 12) {
                        Text("Webhook URL")
                            .frame(width: 96, alignment: .leading)
                        TextField("https://…", text: $webhook)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }.frame(height: 38)
                }
            }

            HStack(spacing: 8) {
                Button(l.t("Save", "保存")) {
                    saveChannels()
                }
                .buttonStyle(VercelButtonStyle(variant: .primary))
                .disabled(!hasUnsavedChanges)

                Button(l.t("Send test", "发送测试")) {
                    Task {
                        if hasUnsavedChanges { await saveChannels().value }
                        await appState.sendTestAlert()
                    }
                }
                .buttonStyle(VercelButtonStyle())

                if savedHint {
                    Label(l.t("Saved", "已保存"), systemImage: "checkmark")
                        .font(.system(size: 11))
                        .foregroundStyle(t.dim)
                } else if let status = appState.testAlertStatus {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(t.dim)
                        .lineLimit(2)
                        .help(status)
                }
                Spacer(minLength: 0)
            }
        }
        .onAppear {
            command = appState.config.alertCommand
            webhook = appState.config.alertWebhookURL
            Task { await appState.refreshNotificationStatus() }
        }
        .onChange(of: appState.config.alertCommand) { _, newValue in
            if command != newValue { command = newValue }
        }
        .onChange(of: appState.config.alertWebhookURL) { _, newValue in
            if webhook != newValue { webhook = newValue }
        }
    }

    @discardableResult
    private func saveChannels() -> Task<Void, Never> {
        var next = appState.config
        next.alertCommand = command
        next.alertWebhookURL = webhook
        let saveTask = appState.saveConfig(next)
        savedHint = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            savedHint = false
        }
        return saveTask
    }
}
