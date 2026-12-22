import AppKit
import SwiftUI
import DiskhoundCore

enum SettingsSection: CaseIterable {
    case general, monitoring, directories, alerts, config

    func label(_ l: L10n) -> String {
        switch self {
        case .general: l.t("General", "通用")
        case .monitoring: l.t("Monitoring", "监控")
        case .directories: l.t("Folders", "目录")
        case .alerts: l.t("Alerts", "告警")
        case .config: l.t("Config", "配置")
        }
    }

    var icon: String {
        switch self {
        case .general: "sun.max"
        case .monitoring: "slider.horizontal.3"
        case .directories: "folder"
        case .alerts: "bell"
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
    @State var editingChannels = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                heading(l.t("App", "应用"))
                navigation(.general)
                Button { appState.showShortcuts = true } label: {
                    sidebarLabel(l.t("Shortcuts", "快捷键"), "keyboard")
                }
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
                case .config: configFiles
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 24).padding(.trailing, 16).padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: appState.settingsSection)
        }
        .sheet(isPresented: $editingChannels) { AlertChannels(appState: appState) }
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
        }.frame(height: 45)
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
                row(l.t("Launch at login", "登录时启动")) {
                    VercelToggle(isOn: Binding(get: { appState.launchAtLogin }, set: { appState.setLaunchAtLogin($0) }))
                }
                HairlineDivider()
                row(l.t("Show free space in menu bar", "菜单栏显示可用空间")) {
                    VercelToggle(isOn: $appState.showSpaceInMenuBar)
                }
                HairlineDivider()
                row(l.t("Show in Dock", "程序坞显示图标")) { VercelToggle(isOn: $appState.showInDock) }
                HairlineDivider()
                row(l.t("Capacity units", "容量单位")) {
                    Picker("", selection: $appState.capacityUnitMode) {
                        ForEach(CapacityUnitMode.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 122)
                }
                HairlineDivider()
                row(l.t("Language", "界面语言")) {
                    Picker("", selection: $appState.interfaceLanguage) {
                        ForEach(InterfaceLanguage.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 122)
                }
            }
            HStack {
                Text(l.t("Shortcuts apply while Diskhound is active.", "快捷键仅在 Diskhound 位于前台时生效。"))
                    .foregroundStyle(t.dim)
                Spacer()
                Button(l.t("About & updates…", "关于与更新…")) { appState.showUpdates = true }
                    .buttonStyle(.plain)
            }.font(.system(size: 11))
        }
    }

    func interval(_ label: String, _ key: WritableKeyPath<DiskhoundConfig, Int>, _ options: [Int], _ suffix: String) -> some View {
        row(label) {
            Picker("", selection: config(key)) {
                ForEach(Set(options + [appState.config[keyPath: key]]).sorted(), id: \.self) { n in
                    if key == \.directoryScanIntervalSeconds && n.isMultiple(of: 60) {
                        Text("\(n / 60) \(l.t("min", "分钟"))").tag(n)
                    } else {
                        Text("\(n) \(suffix)").tag(n)
                    }
                }
            }.labelsHidden().frame(width: 115)
        }
    }

    private func threshold(_ label: String, _ key: WritableKeyPath<DiskhoundConfig, Double>, _ options: [Double]) -> some View {
        let cfg = appState.config
        let values = Set(options + [cfg[keyPath: key]]).sorted()
        return row(label) {
            Picker("", selection: config(key)) {
                ForEach(values, id: \.self) { value in
                    Text("\(value.formatted()) GiB").tag(value)
                        .disabled(key == \.warningGB ? value <= cfg.criticalGB : value >= cfg.warningGB)
                }
            }.labelsHidden().frame(width: 115)
        }
    }

    private var monitoring: some View {
        Group {
            card {
                threshold(l.t("Warning threshold", "警告阈值"), \.warningGB, [5, 10, 15, 20, 50, 100])
                HairlineDivider()
                threshold(l.t("Critical threshold", "严重阈值"), \.criticalGB, [1, 2, 3, 5, 10, 20])
                HairlineDivider()
                interval(l.t("Volume sample", "容量采样"), \.sampleIntervalSeconds, [30, 60, 120], l.t("sec", "秒"))
                HairlineDivider()
                interval(l.t("Folder scan", "目录扫描"), \.directoryScanIntervalSeconds, [300, 600, 1800], l.t("sec", "秒"))
                HairlineDivider()
                interval(l.t("Chart history", "趋势保留"), \.retentionDays, [30, 60, 90], l.t("days", "天"))
            }
            Text(l.t("Volume and folder sizes use separate schedules.", "容量和目录分别定时采样。")).foregroundStyle(t.dim)
        }
    }
}
