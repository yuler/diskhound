import SwiftUI
import DiskhoundCore

extension SettingsView {
    // MARK: - Directories

    func directoriesSection(_ t: ThemeTokens) -> some View {
        let l = appState.l10n
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                l.t("Directories", "目录"),
                subtitle: l.t("Folders scanned for 24h growth deltas and top consumers.", "用于统计 24 小时增长与占用排行的目录。"),
                t: t
            )

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        KickerText(l.t("Watched Directories (\(draft.watchedDirectories.count))", "监控目录（\(draft.watchedDirectories.count)）"))
                        Spacer()
                        if !draft.watchedDirectories.contains(where: { $0.path == "~/.Trash" }) {
                            Button(l.t("Watch Trash", "监控废纸篓")) {
                                draft.watchedDirectories.append(WatchedDirectory(label: "Trash", path: "~/.Trash"))
                                persistDraft()
                                Task { await appState.scanNow() }
                            }
                            .buttonStyle(VercelButtonStyle())
                        }
                    }
                    .padding(.bottom, 6)

                    ForEach(Array(draft.watchedDirectories.enumerated()), id: \.offset) { idx, dir in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dir.label == "Trash" ? l.t("Trash", "废纸篓") : dir.label)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(t.fg)
                                Text(dir.path)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(t.dim)
                            }
                            Spacer()
                            Button {
                                draft.watchedDirectories.remove(at: idx)
                                persistDraft()
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(t.dim)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 7)

                        if idx < draft.watchedDirectories.count - 1 {
                            HairlineDivider()
                        }
                    }
                }
            }

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 8) {
                    KickerText(l.t("Add Folder", "添加目录"))
                    HStack(spacing: 8) {
                        TextField(l.t("Label", "名称"), text: $newDirLabel)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .padding(.horizontal, 9)
                            .frame(width: 130, height: 26)
                            .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))

                        TextField("~/actions-runner/_work", text: $newDirPath)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5, design: .monospaced))
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))

                        Button(l.t("Browse", "浏览")) {
                            pickDirectory()
                        }
                        .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))

                        Button {
                            let l = newDirLabel.trimmingCharacters(in: .whitespaces)
                            let p = newDirPath.trimmingCharacters(in: .whitespaces)
                            guard !l.isEmpty, !p.isEmpty else { return }
                            draft.watchedDirectories.append(WatchedDirectory(label: l, path: p))
                            newDirLabel = ""
                            newDirPath = ""
                            persistDraft()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(l.t("Add", "添加"))
                            }
                        }
                        .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))
                    }
                }
            }
        }
    }

    // MARK: - Alerts

    func alertsSection(_ t: ThemeTokens) -> some View {
        let l = appState.l10n
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                l.t("Alerts", "告警"),
                subtitle: l.t("Local notifications, shell command hooks, and webhooks.", "本地通知、命令钩子与 Webhook。"),
                t: t
            )

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        KickerText(l.t("Alert Channels", "告警渠道"))
                        Spacer()
                        Button {
                            persistDraft()
                            Task { await appState.sendTestAlert() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "bell")
                                    .font(.system(size: 10.5))
                                Text(l.t("Test", "测试"))
                            }
                        }
                        .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))
                    }

                    HStack {
                        Text(l.t("macOS Local Notifications", "macOS 本地通知"))
                            .font(.system(size: 12))
                            .foregroundStyle(t.fg)
                        Spacer()
                        VercelToggle(isOn: $draft.localNotificationsEnabled)
                    }
                    .padding(.vertical, 2)

                    HairlineDivider()

                    VStack(alignment: .leading, spacing: 5) {
                        Text(l.t("Command Hook (DISKHOUND_* env vars + JSON stdin)", "命令钩子（DISKHOUND_* 环境变量 + JSON 标准输入）"))
                            .font(.system(size: 11))
                            .foregroundStyle(t.dim)
                        TextField("beep send --title \"$DISKHOUND_TITLE\" \"$DISKHOUND_BODY\"", text: $draft.alertCommand)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 9)
                            .frame(height: 28)
                            .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
                    }

                    HairlineDivider()

                    VStack(alignment: .leading, spacing: 5) {
                        Text(l.t("Webhook URL (optional HTTP POST JSON)", "Webhook 地址（可选，HTTP POST JSON）"))
                            .font(.system(size: 11))
                            .foregroundStyle(t.dim)
                        TextField("https://hooks.example.com/diskhound", text: $draft.alertWebhookURL)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 9)
                            .frame(height: 28)
                            .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
                    }

                    if let status = appState.testAlertStatus {
                        Text(status)
                            .font(.system(size: 11))
                            .foregroundStyle(t.dim)
                    }
                }
            }

            saveFooter(t)
        }
    }

    // MARK: - Config

    func configSection(_ t: ThemeTokens) -> some View {
        let l = appState.l10n
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                l.t("Config", "配置"),
                subtitle: l.t("Plain-text TOML files kept in sync with the CLI.", "与 CLI 实时同步的纯文本 TOML 配置文件。"),
                t: t
            )

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 0) {
                    KickerText(l.t("Files", "文件"))
                        .padding(.bottom, 6)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("config.toml")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(t.fg)
                            Text("~/.config/diskhound/config.toml")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(t.dim)
                        }
                        Spacer()
                        Button(l.t("Open", "打开")) {
                            NSWorkspace.shared.open(appState.configDirectoryURL.appendingPathComponent("config.toml"))
                        }
                        .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))
                    }
                    .padding(.vertical, 8)

                    HairlineDivider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("recipes.toml")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(t.fg)
                            Text("~/.config/diskhound/recipes.toml")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(t.dim)
                        }
                        Spacer()
                        Button(l.t("Open", "打开")) {
                            NSWorkspace.shared.open(appState.configDirectoryURL.appendingPathComponent("recipes.toml"))
                        }
                        .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))
                    }
                    .padding(.vertical, 8)
                }
            }

            HStack {
                Button {
                    NSWorkspace.shared.open(appState.configDirectoryURL)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10.5))
                        Text(l.t("Open Config Folder", "打开配置目录"))
                    }
                }
                .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))

                Spacer()

                Button {
                    appState.reloadFromDisk()
                    draft = appState.config
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5))
                        Text(l.t("Reload from Disk", "从磁盘重新加载"))
                    }
                }
                .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))
            }
        }
    }
}
