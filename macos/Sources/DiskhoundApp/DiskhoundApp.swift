import SwiftUI
import AppKit
import UserNotifications
import DiskhoundCore

enum MainTab: String, CaseIterable, Identifiable {
    case home, cleanups, settings

    var id: String { rawValue }
}

final class DiskhoundAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var onReopen: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let showInDock = UserDefaults.standard.object(forKey: "dh.showInDock") as? Bool ?? true
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        let savedTheme = UserDefaults.standard.string(forKey: "dh.appTheme").flatMap(AppTheme.init) ?? .system
        NSApp.appearance = savedTheme.nsAppearance
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = self
        }
        if showInDock {
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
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
            .preferredColorScheme(appState.preferredColorScheme)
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
                .frame(width: 660, height: 420)
                .ignoresSafeArea(.container, edges: .top)
                .preferredColorScheme(appState.preferredColorScheme)
                .onAppear {
                    appDelegate.onReopen = { openDashboard() }
                    appState.applyAppearance()
                    appState.updateDockIcon(force: true)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 660, height: 420)
        .commands { DiskhoundCommands(appState: appState) }
    }

    private func openDashboard() {
        openWindow(id: "dashboard")
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct DashboardView: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var keyMonitor: Any?

    var body: some View {
        let t = ThemeTokens.vercel(for: scheme)
        let l = appState.l10n
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 6) {
                    HoundFeedback(appState: appState)
                    Text("Diskhound").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    ScanButton(appState: appState)
                }.padding(.leading, 77).padding(.trailing, 16)
                VercelSegmentedControl(items: MainTab.allCases, selection: $appState.selectedTab, title: l.tab)
            }.frame(height: 51)
            HairlineDivider()
            Group {
                switch appState.selectedTab {
                case .home: OverviewView(appState: appState)
                case .cleanups: CleanupsView(appState: appState)
                case .settings: SettingsView(appState: appState)
                }
            }
            .frame(width: 632, height: 340)
            .padding(14)
            .transition(.opacity)
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: appState.selectedTab)
        }
        .font(.system(size: 12))
        .foregroundStyle(t.fg)
        .background(t.win)
        .environment(\.scanFeedback, appState.scanFeedback)
        .onAppear {
            guard keyMonitor == nil else { return }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let disallowed: NSEvent.ModifierFlags = [.command, .control, .option]
                guard event.modifierFlags.intersection(disallowed).isEmpty,
                      event.characters == "?",
                      !(NSApp.keyWindow?.firstResponder is NSText) else {
                    return event
                }
                Task { @MainActor in
                    appState.showShortcuts.toggle()
                }
                return nil
            }
        }
        .onDisappear {
            if let monitor = keyMonitor {
                NSEvent.removeMonitor(monitor)
                keyMonitor = nil
            }
        }
        .sheet(isPresented: $appState.showShortcuts) {
            SettingsShortcuts(l: l)
                .preferredColorScheme(appState.preferredColorScheme)
        }
        .sheet(isPresented: $appState.showUpdates) {
            UpdateSheet(appState: appState)
                .preferredColorScheme(appState.preferredColorScheme)
        }
        .sheet(item: $appState.access.prompt) { folder in
            DirectoryAccessSheet(appState: appState, folder: folder)
                .preferredColorScheme(appState.preferredColorScheme)
        }
        .sheet(item: $appState.editingRecipe) { draft in
            PlaybookEditorSheet(l10n: l, draft: draft, onSave: { recipe in
                appState.saveRecipe(recipe)
                appState.editingRecipe = nil
            }, onDelete: draft.isNew ? nil : {
                appState.deleteRecipe(id: draft.id)
                appState.editingRecipe = nil
            }, onCancel: { appState.editingRecipe = nil })
                .preferredColorScheme(appState.preferredColorScheme)
        }
        .alert(l.t("Diskhound", "Diskhound"), isPresented: Binding(
            get: { appState.lastError != nil }, set: { if !$0 { appState.lastError = nil } }
        )) { Button(l.t("OK", "好")) {} } message: { Text(appState.lastError ?? "") }
    }
}

struct ScanButton: View {
    @Bindable var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var spinning = false

    var body: some View {
        let l = appState.l10n
        Button { Task { await appState.manualScan() } } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise")
                    .frame(width: 12, height: 12)
                    .rotationEffect(.degrees(spinning ? 360 : 0))
                    .animation(
                        spinning ? .linear(duration: 0.85).repeatForever(autoreverses: false) : nil,
                        value: spinning
                    )
                Text(appState.isScanning ? l.t("Scanning", "扫描中") : l.t("Scan", "扫描"))
            }
            .animation(nil, value: appState.isScanning)
        }
        .buttonStyle(VercelButtonStyle())
        .disabled(appState.isScanning)
        .onAppear { spinning = appState.isScanning && !reduced }
        .onChange(of: appState.isScanning) { _, active in
            spinning = active && !reduced
        }
        .onChange(of: reduced) { _, isReduced in
            spinning = appState.isScanning && !isReduced
        }
    }
}

struct MenuBarPopoverView: View {
    @Bindable var appState: AppState
    let onOpenDashboard: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    private func open(_ tab: MainTab) {
        appState.selectedTab = tab
        dismiss()
        onOpenDashboard()
    }

    var body: some View {
        let t = ThemeTokens.vercel(for: scheme)
        let l = appState.l10n
        VStack(spacing: 12) {
            HStack(spacing: 7) {
                HoundFeedback(appState: appState)
                Text("Diskhound").font(.system(size: 14, weight: .semibold))
                StatusDotView(level: appState.level)
                Spacer()
                Button { open(.settings) } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.plain).help(l.tab(.settings))
            }.frame(height: 27)
            VercelCard(padding: EdgeInsets(top: 11, leading: 11, bottom: 11, trailing: 11)) {
                HStack(spacing: 14) {
                    CapacityRing(appState: appState, size: 74)
                    CapacityDetails(appState: appState, compact: true)
                }
            }
            DirectoryCard(appState: appState, compact: true) {
                appState.settingsSection = .directories
                open(.settings)
            }
            HStack {
                ScanButton(appState: appState)
                Spacer()
                Button { open(.home) } label: { Label(l.tab(.home), systemImage: "arrow.up.right") }
                    .buttonStyle(VercelButtonStyle(variant: .primary))
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .buttonStyle(VercelButtonStyle(iconOnly: true)).help(l.t("Quit", "退出"))
            }
        }
        .padding(14).frame(width: 300).font(.system(size: 12))
        .foregroundStyle(t.fg).background(t.win)
        .environment(\.scanFeedback, appState.scanFeedback)
    }
}
