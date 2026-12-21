import SwiftUI
import AppKit
import DiskhoundCore

enum MainTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case cleanups = "Cleanups"

    var id: String { rawValue }
}

final class DiskhoundAppDelegate: NSObject, NSApplicationDelegate {
    var onReopen: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let showInDock = UserDefaults.standard.object(forKey: "dh.showInDock") as? Bool ?? true
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        let savedMode = UserDefaults.standard.string(forKey: "dh.appearanceMode")
            .flatMap(AppearanceMode.init) ?? .system
        NSApp.appearance = savedMode.nsAppearance
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let onReopen {
                onReopen()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }
}

@main
struct DiskhoundApp: App {
    @NSApplicationDelegateAdaptor(DiskhoundAppDelegate.self) private var appDelegate
    @State private var appState = AppState()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(appState: appState) {
                openDashboard()
            }
            .onAppear {
                appDelegate.onReopen = { openDashboard() }
                appState.applyAppearance()
            }
        } label: {
            Image(nsImage: DynamicIconRenderer.renderMenuBarCompositeImage(
                gauge: appState.gaugeState,
                showMetric: appState.showSpaceInMenuBar,
                text: appState.menuBarTitle
            ))
        }
        .menuBarExtraStyle(.window)

        Window("Diskhound", id: "dashboard") {
            DashboardView(appState: appState)
                .frame(minWidth: 720, minHeight: 520)
                .onAppear {
                    appDelegate.onReopen = { openDashboard() }
                    appState.applyAppearance()
                    appState.updateDockIcon(force: true)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 900, height: 610)
        .commands { DiskhoundCommands(appState: appState) }

        Settings {
            SettingsView(appState: appState)
                .frame(minWidth: 720, idealWidth: 780, minHeight: 510, idealHeight: 550)
        }
    }

    private func openDashboard() {
        openWindow(id: "dashboard")
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - 01 Menu Bar Tray Popover (1:1 Prototype)

struct MenuBarPopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var appState: AppState
    let onOpenDashboard: () -> Void

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let l = appState.l10n

        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 8) {
                AppLogoView(size: 20, gauge: appState.gaugeState)
                Text("Diskhound")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(t.fg)
                StatusDotView(level: appState.level)
                Text(appState.snapshot?.volumePath ?? appState.config.volumePath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(t.dim)
                Spacer()
            }

            // Headroom Card
            VercelCard(padding: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)) {
                if let snap = appState.snapshot {
                    HStack(spacing: 16) {
                        HeadroomRingView(
                            usedRatio: snap.usedPercentage / 100.0,
                            valueText: appState.formatCompact(snap.hardAvailableBytes),
                            subtitle: l.t("Free", "可用"),
                            size: 80
                        )

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(l.t("Purgeable", "可清除"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(t.dim)
                                Spacer()
                                Text(appState.formatHuman(snap.purgeableBytes))
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(t.fg)
                            }
                            HStack {
                                Text(l.t("Used", "已用"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(t.dim)
                                Spacer()
                                Text("\(Int(snap.usedPercentage.rounded()))% · \(appState.formatCompact(snap.totalBytes))")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(t.fg)
                            }
                            HairlineProgressBar(progress: snap.usedPercentage / 100.0)
                                .padding(.vertical, 2)
                            HStack {
                                Text(l.t("Redline", "红线"))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(t.dim)
                                Spacer()
                                HStack(spacing: 3) {
                                    Text("\(Int(appState.config.warningGB))G")
                                        .foregroundStyle(t.warn)
                                    Text("/")
                                        .foregroundStyle(t.dim)
                                    Text("\(Int(appState.config.criticalGB))G")
                                        .foregroundStyle(t.crit)
                                }
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                            }
                        }
                    }
                } else {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(l.t("Sampling disk...", "正在采样磁盘..."))
                            .font(.system(size: 12))
                            .foregroundStyle(t.dim)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
            }

            // 24h Growth Top 3
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    KickerText(l.t("24h Growth", "24 小时增长"))
                    Spacer()
                    if let ts = appState.snapshot?.timestamp {
                        Text(ts.formatted(date: .omitted, time: .standard))
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(t.dim)
                    }
                }
                .padding(.bottom, 6)

                let topDirs = Array(appState.directoryDeltas.filter(\.exists).prefix(3))
                if topDirs.isEmpty {
                    Text(l.t("No directory scan yet", "暂未扫描目录"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(t.dim)
                        .padding(.vertical, 8)
                } else {
                    ForEach(Array(topDirs.enumerated()), id: \.element.id) { idx, dir in
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                                .font(.system(size: 11.5))
                                .foregroundStyle(t.dim)
                            Text(dir.label)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(t.fg)
                                .lineLimit(1)
                            Spacer()
                            Text(appState.formatHuman(dir.currentBytes))
                                .font(.system(size: 11.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(t.fg)
                            DeltaTagView(
                                text: dir.hasBaseline ? appState.formatSignedDelta(dir.delta24hBytes) : "—",
                                isGrowing: dir.delta24hBytes > 0
                            )
                        }
                        .padding(.vertical, 8)
                        if idx < topDirs.count - 1 {
                            HairlineDivider()
                        }
                    }
                }
            }

            // Footer Actions
            HStack {
                Button {
                    Task { await appState.scanNow(forceDirectories: true) }
                } label: {
                    HStack(spacing: 5) {
                        if appState.isScanning {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                        Text(l.t("Scan", "扫描"))
                    }
                }
                .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))
                .disabled(appState.isScanning)

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        onOpenDashboard()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(l.t("Home", "主界面"))
                        }
                    }
                    .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))

                    SettingsLink {
                        Image(systemName: "gearshape")
                    }
                    .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true, iconOnly: true))
                    .help(l.t("Settings…", "设置…"))
                    .keyboardShortcut(",", modifiers: .command)

                    Button {
                        NSApp.terminate(nil)
                    } label: {
                        Image(systemName: "power")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true, iconOnly: true))
                    .help(l.t("Quit Diskhound", "退出 Diskhound"))
                }
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(width: 340)
        .background(t.win)
    }
}

// MARK: - Main Window Shell (Hidden Titlebar + 48px Vercel Chrome)

struct DashboardView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var appState: AppState

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let l = appState.l10n

        VStack(spacing: 0) {
            // Custom 48px Window Chrome
            ZStack {
                // Center segmented tabs
                VercelSegmentedControl(
                    items: MainTab.allCases,
                    selection: $appState.selectedTab,
                    title: { l.tab($0) },
                    compact: false
                )

                HStack(spacing: 0) {
                    // Leave space for native macOS traffic lights on the left
                    HStack(spacing: 7) {
                        AppLogoView(size: 20, gauge: appState.gaugeState)
                        Text("Diskhound")
                            .font(.system(size: 13, weight: .semibold))
                            .tracking(-0.15)
                            .foregroundStyle(t.fg)
                    }
                    .padding(.leading, 76)

                    Spacer()

                    Button {
                        Task { await appState.scanNow(forceDirectories: true) }
                    } label: {
                        HStack(spacing: 5) {
                            if appState.isScanning {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            Text(l.t("Scan", "扫描"))
                        }
                    }
                    .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))
                    .disabled(appState.isScanning)
                    .padding(.trailing, 18)
                }
            }
            .frame(height: 48)
            .background(t.win)

            HairlineDivider()

            // Active Tab Content
            Group {
                switch appState.selectedTab {
                case .home:
                    OverviewView(appState: appState)
                case .cleanups:
                    CleanupsView(appState: appState)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: appState.selectedTab)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(t.win)
        }
        .background(t.win)
        .background(WindowChromeAccessor())
        .ignoresSafeArea(.container, edges: .top)
    }
}

private struct WindowChromeAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.isMovableByWindowBackground = true
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
