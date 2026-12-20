import SwiftUI
import AppKit
import DiskhoundCore

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case monitoring = "Monitoring"
    case directories = "Directories"
    case alerts = "Alerts"
    case config = "Config"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "sun.max"
        case .monitoring: return "slider.horizontal.3"
        case .directories: return "folder"
        case .alerts: return "bell"
        case .config: return "doc.text"
        }
    }
}

/// Row 04: Settings — 1:1 standard left-right sidebar layout with grouped navigation.
struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var appState: AppState

    @State private var selectedSection: SettingsSection = .general
    @State private var draft: DiskhoundConfig = DiskhoundConfig()
    @State private var newDirLabel: String = ""
    @State private var newDirPath: String = ""
    @State private var savedBanner: Bool = false

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)

        HStack(spacing: 0) {
            sidebar(t)
            Rectangle()
                .fill(t.line)
                .frame(width: 1)
            detailPane(t)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.win)
        .onAppear {
            draft = appState.config
        }
        .onChange(of: appState.config) { _, newVal in
            draft = newVal
        }
    }

    // MARK: - Left Sidebar

    private func sidebar(_ t: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            sidebarGroup("App", items: [.general], t: t)
            sidebarGroup("Diskhound", items: [.monitoring, .directories, .alerts, .config], t: t)

            Spacer()

            VStack(alignment: .leading, spacing: 8) {
                HairlineDivider()
                Text(savedBanner ? "config.toml · Saved" : "config.toml · Synced")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(t.dim)
                    .padding(.horizontal, 10)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 14)
        .frame(width: 188, alignment: .topLeading)
        .frame(maxHeight: .infinity)
        .background(t.surface)
    }

    private func sidebarGroup(_ label: String, items: [SettingsSection], t: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            KickerText(label)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)

            ForEach(items) { item in
                let isSelected = selectedSection == item
                Button {
                    selectedSection = item
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12))
                            .frame(width: 15)
                        Text(item.rawValue)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        Spacer()
                    }
                    .foregroundStyle(isSelected ? t.fg : t.dim)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        isSelected ? t.surfaceStrong : Color.clear,
                        in: RoundedRectangle(cornerRadius: t.radiusBtn, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Right Detail Pane

    @ViewBuilder
    private func detailPane(_ t: ThemeTokens) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch selectedSection {
                case .general:
                    generalSection(t)
                case .monitoring:
                    monitoringSection(t)
                case .directories:
                    directoriesSection(t)
                case .alerts:
                    alertsSection(t)
                case .config:
                    configSection(t)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.win)
    }

    // MARK: - General

    private func generalSection(_ t: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("General", subtitle: "Appearance, language, and macOS menu bar behavior.", t: t)

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 0) {
                    KickerText("Appearance")
                        .padding(.bottom, 6)

                    settingRow(
                        title: "Color Mode",
                        subtitle: "Follow macOS appearance or lock light/dark",
                        t: t
                    ) {
                        VercelSegmentedControl(
                            items: AppearanceMode.allCases,
                            selection: $appState.appearanceMode,
                            title: \.rawValue,
                            compact: true
                        )
                    }

                    HairlineDivider()

                    settingRow(
                        title: "Theme Palette",
                        subtitle: "Design token preset for surfaces & accents",
                        t: t
                    ) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(t.fg)
                                .frame(width: 8, height: 8)
                            Text("Vercel · Monochrome")
                                .font(.system(size: 11.5))
                                .foregroundStyle(t.fg)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 25)
                        .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
                    }
                }
            }

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 0) {
                    KickerText("Language & Units")
                        .padding(.bottom, 6)

                    HStack {
                        HStack(spacing: 7) {
                            Image(systemName: "globe")
                                .font(.system(size: 12))
                                .foregroundStyle(t.dim)
                            Text("Interface Language")
                                .font(.system(size: 12))
                                .foregroundStyle(t.fg)
                        }
                        Spacer()
                        Menu {
                            ForEach(InterfaceLanguage.allCases) { lang in
                                Button(lang.rawValue) {
                                    appState.interfaceLanguage = lang
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(appState.interfaceLanguage.rawValue)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(t.fg)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(t.dim)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 25)
                            .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 8)

                    HairlineDivider()

                    HStack {
                        Text("Disk Capacity Units")
                            .font(.system(size: 12))
                            .foregroundStyle(t.fg)
                        Spacer()
                        VercelSegmentedControl(
                            items: CapacityUnitMode.allCases,
                            selection: $appState.capacityUnitMode,
                            title: \.rawValue,
                            compact: true
                        )
                    }
                    .padding(.vertical, 8)
                }
            }

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 0) {
                    KickerText("System")
                        .padding(.bottom, 6)

                    HStack {
                        Text("Launch Diskhound at Login")
                            .font(.system(size: 12))
                            .foregroundStyle(t.fg)
                        Spacer()
                        VercelToggle(isOn: Binding(
                            get: { appState.launchAtLogin },
                            set: { appState.setLaunchAtLogin($0) }
                        ))
                    }
                    .padding(.vertical, 8)

                    HairlineDivider()

                    HStack {
                        Text("Show Remaining Space in Menu Bar")
                            .font(.system(size: 12))
                            .foregroundStyle(t.fg)
                        Spacer()
                        VercelToggle(isOn: $appState.showSpaceInMenuBar)
                    }
                    .padding(.vertical, 8)

                    HairlineDivider()

                    HStack {
                        Text("Show Diskhound in Dock")
                            .font(.system(size: 12))
                            .foregroundStyle(t.fg)
                        Spacer()
                        VercelToggle(isOn: $appState.showInDock)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    // MARK: - Monitoring

    private func monitoringSection(_ t: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Monitoring", subtitle: "Headroom redlines, sampling cadence, and retention.", t: t)

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 0) {
                    KickerText("Thresholds & Sampling")
                        .padding(.bottom, 6)

                    HStack {
                        Text("Warn / Crit Redline")
                            .font(.system(size: 12))
                            .foregroundStyle(t.fg)
                        Spacer()
                        HStack(spacing: 8) {
                            numericPill(value: $draft.warningGB, unit: "G", textColor: t.warn, t: t)
                            numericPill(value: $draft.criticalGB, unit: "G", textColor: t.crit, t: t)
                        }
                    }
                    .padding(.vertical, 8)

                    HairlineDivider()

                    HStack {
                        Text("Sample / Directory Scan")
                            .font(.system(size: 12))
                            .foregroundStyle(t.fg)
                        Spacer()
                        HStack(spacing: 8) {
                            intPill(value: $draft.sampleIntervalSeconds, unit: "s", t: t)
                            intPill(value: $draft.directoryScanIntervalSeconds, unit: "s", t: t)
                        }
                    }
                    .padding(.vertical, 8)

                    HairlineDivider()

                    HStack {
                        Text("Cooldown / History Keep")
                            .font(.system(size: 12))
                            .foregroundStyle(t.fg)
                        Spacer()
                        HStack(spacing: 8) {
                            intPill(value: $draft.cooldownMinutes, unit: "m", t: t)
                            intPill(value: $draft.retentionDays, unit: "d", t: t)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }

            saveFooter(t)
        }
    }

    // MARK: - Directories

    private func directoriesSection(_ t: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Directories", subtitle: "Folders scanned for 24h growth deltas and top consumers.", t: t)

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 0) {
                    KickerText("Watched Directories (\(draft.watchedDirectories.count))")
                        .padding(.bottom, 6)

                    ForEach(Array(draft.watchedDirectories.enumerated()), id: \.offset) { idx, dir in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dir.label)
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
                    KickerText("Add Folder")
                    HStack(spacing: 8) {
                        TextField("Label", text: $newDirLabel)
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

                        Button("Browse") {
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
                                Text("Add")
                            }
                        }
                        .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))
                    }
                }
            }
        }
    }

    // MARK: - Alerts

    private func alertsSection(_ t: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Alerts", subtitle: "Local notifications, shell command hooks, and webhooks.", t: t)

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        KickerText("Alert Channels")
                        Spacer()
                        Button {
                            persistDraft()
                            Task { await appState.sendTestAlert() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "bell")
                                    .font(.system(size: 10.5))
                                Text("Test")
                            }
                        }
                        .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))
                    }

                    HStack {
                        Text("macOS Local Notifications")
                            .font(.system(size: 12))
                            .foregroundStyle(t.fg)
                        Spacer()
                        VercelToggle(isOn: $draft.localNotificationsEnabled)
                    }
                    .padding(.vertical, 2)

                    HairlineDivider()

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Command Hook (DISKHOUND_* env vars + JSON stdin)")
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
                        Text("Webhook URL (optional HTTP POST JSON)")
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

    private func configSection(_ t: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Config", subtitle: "Plain-text TOML files kept in sync with the CLI.", t: t)

            VercelCard(padding: EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15)) {
                VStack(alignment: .leading, spacing: 0) {
                    KickerText("Files")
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
                        Button("Open") {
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
                        Button("Open") {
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
                        Text("Open Config Folder")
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
                        Text("Reload from Disk")
                    }
                }
                .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))
            }
        }
    }

    // MARK: - Helpers

    private func sectionHeader(_ title: String, subtitle: String, t: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(t.fg)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(t.dim)
        }
    }

    private func settingRow<Control: View>(
        title: String,
        subtitle: String,
        t: ThemeTokens,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(t.fg)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(t.dim)
            }
            Spacer()
            control()
        }
        .padding(.vertical, 8)
    }

    private func numericPill(value: Binding<Double>, unit: String, textColor: Color, t: ThemeTokens) -> some View {
        HStack(spacing: 3) {
            TextField("", value: value, format: .number)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(textColor)
                .frame(width: 36)
            Text(unit)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(textColor)
        }
        .padding(.horizontal, 8)
        .frame(height: 25)
        .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
    }

    private func intPill(value: Binding<Int>, unit: String, t: ThemeTokens) -> some View {
        HStack(spacing: 3) {
            TextField("", value: value, format: .number)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(t.fg)
                .frame(width: 40)
            Text(unit)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(t.dim)
        }
        .padding(.horizontal, 8)
        .frame(height: 25)
        .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
    }

    private func saveFooter(_ t: ThemeTokens) -> some View {
        HStack {
            Text("~/.config/diskhound/config.toml")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(t.dim)
            Spacer()
            HStack(spacing: 7) {
                Button {
                    NSWorkspace.shared.open(appState.configDirectoryURL.appendingPathComponent("config.toml"))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10.5))
                        Text("Open Config")
                    }
                }
                .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))

                Button {
                    persistDraft()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(savedBanner ? "Saved" : "Save")
                    }
                }
                .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))
            }
        }
        .padding(.top, 2)
    }

    private func persistDraft() {
        appState.saveConfig(draft)
        savedBanner = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            savedBanner = false
        }
    }

    private func pickDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let path = url.path
            newDirPath = path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
            if newDirLabel.trimmingCharacters(in: .whitespaces).isEmpty {
                newDirLabel = url.lastPathComponent
            }
        }
    }
}
