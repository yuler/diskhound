import AppKit
import SwiftUI
import DiskhoundCore

enum SettingsSection: CaseIterable {
    case general, monitoring, directories, alerts, remote, config

    func label(_ l: L10n) -> String {
        switch self {
        case .general: l.t("General", "通用")
        case .monitoring: l.t("Monitoring", "监控")
        case .directories: l.t("Folders", "目录")
        case .alerts: l.t("Alerts", "告警")
        case .remote: l.t("Remote", "远程")
        case .config: l.t("Config", "配置")
        }
    }

    var icon: String {
        switch self {
        case .general: "sun.max"
        case .monitoring: "slider.horizontal.3"
        case .directories: "folder"
        case .alerts: "bell"
        case .remote: "antenna.radiowaves.left.and.right"
        case .config: "doc"
        }
    }
}

struct SettingsView: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    var l: L10n { appState.l10n }
    var t: ThemeTokens { .vercel(for: scheme) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                heading(l.t("App", "应用"))
                navigation(.general)
                heading("Diskhound")
                ForEach(SettingsSection.allCases.dropFirst(), id: \.self) { navigation($0) }
                Spacer()
            }
            .buttonStyle(.plain).padding(.trailing, 12).frame(width: 141)
            Rectangle().fill(t.line).frame(width: 1)
            VStack(alignment: .leading, spacing: 14) {
                Text(appState.settingsSection.label(l)).font(.system(size: 14, weight: .semibold))
                switch appState.settingsSection {
                case .general: general
                case .monitoring: monitoring
                case .directories: directories
                case .alerts: alerts
                case .remote: RemoteSettingsSection(appState: appState)
                case .config: configFiles
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 24).padding(.trailing, 16).padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: appState.settingsSection)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 11)).foregroundStyle(t.dim)
            .padding(.leading, 10).padding(.top, 14).padding(.bottom, 4)
    }

    private func sidebarLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).frame(width: 15)
            Text(title)
        }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func navigation(_ section: SettingsSection) -> some View {
        Button { appState.settingsSection = section } label: {
            sidebarLabel(section.label(l), section.icon)
                .background(appState.settingsSection == section ? t.surfaceStrong : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7))
        }
    }

    func card<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        VercelCard(padding: EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)) {
            VStack(spacing: 0) { content() }
        }
    }

    func row<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack {
            Text(label)
            Spacer()
            content().accessibilityLabel(label)
        }.frame(height: 40)
    }

    func config<Value>(_ key: WritableKeyPath<DiskhoundConfig, Value>) -> Binding<Value> {
        Binding(get: { appState.config[keyPath: key] }, set: { value in
            var next = appState.config
            next[keyPath: key] = value
            appState.saveConfig(next)
        })
    }

    private var general: some View {
        Group {
            card {
                row(l.t("Theme", "外观主题")) {
                    VercelValueGroup(
                        items: AppTheme.allCases,
                        selection: $appState.appTheme,
                        help: { themeLabel($0) }
                    ) { theme in
                        Image(systemName: themeIcon(theme))
                    }
                }
                HairlineDivider()
                row(l.t("Language", "界面语言")) {
                    VercelValueGroup(
                        items: InterfaceLanguage.allCases,
                        selection: $appState.interfaceLanguage,
                        help: { languageLabel($0) }
                    ) { lang in
                        switch lang {
                        case .system:
                            Image(systemName: "globe")
                        case .english:
                            Text("🇺🇸").font(.system(size: 13))
                        case .chinese:
                            Text("🇨🇳").font(.system(size: 13))
                        }
                    }
                }
                HairlineDivider()
                row(l.t("Capacity units", "容量单位")) {
                    VercelValueGroup(
                        items: CapacityUnitMode.allCases,
                        selection: $appState.capacityUnitMode,
                        help: { $0.rawValue }
                    ) { mode in
                        HStack(spacing: 4) {
                            Image(systemName: mode == .decimal ? "10.circle" : "2.circle")
                            Text(mode == .decimal ? "GB" : "GiB")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                }
                HairlineDivider()
                row(l.t("Launch at login", "登录时启动")) {
                    VercelToggle(isOn: Binding(get: { appState.launchAtLogin }, set: { appState.setLaunchAtLogin($0) }))
                }
                HairlineDivider()
                row(l.t("Show free space in menu bar", "菜单栏显示可用空间")) {
                    VercelToggle(isOn: $appState.showSpaceInMenuBar)
                }
                HairlineDivider()
                row(l.t("Show in Dock", "程序坞显示图标")) { VercelToggle(isOn: $appState.showInDock) }
            }
            HStack {
                Button { appState.showShortcuts = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "keyboard")
                        Text(l.t("Shortcuts", "快捷键"))
                        Text("?")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(t.dim)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(t.surfaceStrong, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                .buttonStyle(VercelButtonStyle())
                Spacer()
                Button { appState.showUpdates = true } label: {
                    Label(l.t("Check for updates…", "检查更新…"), systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(VercelButtonStyle())
            }
        }
    }

    private func themeIcon(_ theme: AppTheme) -> String {
        switch theme {
        case .system: "laptopcomputer"
        case .dark: "moon"
        case .light: "sun.max"
        }
    }

    private func themeLabel(_ theme: AppTheme) -> String {
        switch theme {
        case .system: l.t("System", "跟随系统")
        case .dark: l.t("Dark", "深色")
        case .light: l.t("Light", "浅色")
        }
    }

    private func languageLabel(_ lang: InterfaceLanguage) -> String {
        switch lang {
        case .system: l.t("System", "跟随系统")
        case .english: "English"
        case .chinese: "简体中文"
        }
    }

    func interval(_ label: String, _ key: WritableKeyPath<DiskhoundConfig, Int>, _ options: [Int], _ shortSuffix: String, _ fullSuffix: String) -> some View {
        let values = Set(options + [appState.config[keyPath: key]]).sorted()
        return row(label) {
            VercelValueGroup(
                items: values,
                selection: config(key),
                compact: true,
                help: { n in
                    if key == \.directoryScanIntervalSeconds && n.isMultiple(of: 60) {
                        return "\(n / 60) \(l.t("min", "分钟"))"
                    }
                    return "\(n) \(fullSuffix)"
                }
            ) { n in
                if key == \.directoryScanIntervalSeconds && n.isMultiple(of: 60) {
                    Text("\(n / 60)m")
                } else {
                    Text("\(n)\(shortSuffix)")
                }
            }
        }
    }

    private func threshold(_ label: String, _ key: WritableKeyPath<DiskhoundConfig, Double>, _ options: [Double]) -> some View {
        let cfg = appState.config
        let values = Set(options + [cfg[keyPath: key]]).sorted()
        return row(label) {
            VercelValueGroup(
                items: values,
                selection: config(key),
                compact: true,
                isDisabled: { value in
                    key == \.warningGB ? value <= cfg.criticalGB : value >= cfg.warningGB
                },
                help: { value in "\(value.formatted()) GiB" }
            ) { value in
                Text("\(value.formatted())G")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 30)
            }
        }
    }

    private var monitoring: some View {
        Group {
            card {
                threshold(l.t("Warning threshold", "警告阈值"), \.warningGB, [5, 10, 15, 20, 50, 100])
                HairlineDivider()
                threshold(l.t("Critical threshold", "严重阈值"), \.criticalGB, [1, 2, 3, 5, 10, 20])
                HairlineDivider()
                interval(l.t("Volume sample", "容量采样"), \.sampleIntervalSeconds, [30, 60, 120], "s", l.t("sec", "秒"))
                HairlineDivider()
                interval(l.t("Folder scan", "目录扫描"), \.directoryScanIntervalSeconds, [300, 600, 1800], "s", l.t("sec", "秒"))
                HairlineDivider()
                interval(l.t("Chart history", "趋势保留"), \.retentionDays, [30, 60, 90], "d", l.t("days", "天"))
            }
            Text(l.t("Volume and folder sizes use separate schedules.", "容量和目录分别定时采样。")).foregroundStyle(t.dim)
        }
    }
}
