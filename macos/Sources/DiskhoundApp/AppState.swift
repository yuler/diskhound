import Foundation
import SwiftUI
import AppKit
import Observation
import ServiceManagement
import UserNotifications
import DiskhoundCore

public enum TrajectoryRange: String, CaseIterable, Identifiable {
    case day = "24h"
    case week = "7d"
    case month = "30d"

    public var id: String { rawValue }
    public var hours: Double {
        switch self {
        case .day: return 24
        case .week: return 24 * 7
        case .month: return 24 * 30
        }
    }
}

public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case system
    case dark
    case light

    public var id: String { rawValue }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        }
    }
}

public enum CapacityUnitMode: String, CaseIterable, Identifiable {
    case decimal = "GB (1000)"
    case binary = "GiB (1024)"

    public var id: String { rawValue }
}

public enum InterfaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case english = "English"
    case chinese = "简体中文"

    public var id: String { rawValue }

    public var resolved: InterfaceLanguage {
        self == .system ? Self.systemDefault() : self
    }

    public static func systemDefault(preferredLanguages: [String] = Locale.preferredLanguages) -> InterfaceLanguage {
        guard let first = preferredLanguages.first?.lowercased() else {
            return .english
        }
        return first.hasPrefix("zh") ? .chinese : .english
    }
}

@MainActor
@Observable
final class AppState {
    let updates = AppUpdates()
    var access = DirectoryAccess()
    var settingsSection: SettingsSection = .general
    var showShortcuts = false
    var showUpdates = false
    var selectedTab: MainTab = .home
    var editingRecipe: PlaybookEditorDraft?
    var snapshot: DiskSnapshot?
    var level: DiskAlertLevel = .ok
    var directoryDeltas: [DirectoryDelta] = []
    var historySamples: [DiskSnapshot] = []
    var recentEvents: [DiskhoundEvent] = []
    var attributionReport: AttributionReport?
    var isDiagnosing: Bool = false
    var showSwapOverlay: Bool = true
    var recipes: [CleanupRecipe] = []
    var config: DiskhoundConfig = DiskhoundConfig()
    var selectedRange: TrajectoryRange = .day
    var isScanning: Bool = false
    var scanFeedback = 0
    var hasAnimatedInitialLoad = false

    func manualScan() async {
        guard !isScanning else { return }
        scanFeedback += 1
        await scanNow(forceDirectories: true, userInitiated: true)
    }
    var lastError: String?
    var testAlertStatus: String?
    var notificationAuthStatus: UNAuthorizationStatus = .notDetermined
    var launchAtLogin: Bool = false

    // Persisted UI preferences
    var appTheme: AppTheme {
        didSet {
            UserDefaults.standard.set(appTheme.rawValue, forKey: "dh.appTheme")
            applyAppearance()
        }
    }
    var preferredColorScheme: ColorScheme? { appTheme.colorScheme }
    var capacityUnitMode: CapacityUnitMode {
        didSet { UserDefaults.standard.set(capacityUnitMode.rawValue, forKey: "dh.capacityUnitMode") }
    }
    var interfaceLanguage: InterfaceLanguage {
        didSet { UserDefaults.standard.set(interfaceLanguage.rawValue, forKey: "dh.interfaceLanguage") }
    }

    var l10n: L10n { L10n(language: interfaceLanguage) }
    var showSpaceInMenuBar: Bool {
        didSet { UserDefaults.standard.set(showSpaceInMenuBar, forKey: "dh.showSpaceInMenuBar") }
    }
    var showInDock: Bool {
        didSet {
            UserDefaults.standard.set(showInDock, forKey: "dh.showInDock")
            applyDockVisibility()
        }
    }

    private(set) var service: WatchdogService?
    private var monitorTask: Task<Void, Never>?
    private var lastRenderedDockGauge: DiskGaugeState?
    init() {
        let defaults = UserDefaults.standard
        self.appTheme = defaults.string(forKey: "dh.appTheme").flatMap(AppTheme.init) ?? .system
        self.capacityUnitMode = defaults.string(forKey: "dh.capacityUnitMode").flatMap(CapacityUnitMode.init) ?? .decimal
        self.interfaceLanguage = defaults.string(forKey: "dh.interfaceLanguage").flatMap(InterfaceLanguage.init) ?? .system
        if defaults.object(forKey: "dh.showSpaceInMenuBar") != nil {
            self.showSpaceInMenuBar = defaults.bool(forKey: "dh.showSpaceInMenuBar")
        } else {
            self.showSpaceInMenuBar = true
        }
        if defaults.object(forKey: "dh.showInDock") != nil {
            self.showInDock = defaults.bool(forKey: "dh.showInDock")
        } else {
            self.showInDock = true
        }

        updates.state = self
        applyAppearance()
        applyDockVisibility()
        updateDockIcon(force: true)

        do {
            let svc = try WatchdogService()
            self.service = svc
            self.config = svc.configStore.loadConfig()
            self.recipes = svc.configStore.loadRecipes()
            self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
            requestNotificationPermissionIfBundled()
            Task { await refreshNotificationStatus() }
            startMonitoring()
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func applyAppearance() {
        guard let app = NSApp else { return }
        let appearance = appTheme.nsAppearance
        app.appearance = appearance
        for window in app.windows {
            window.appearance = appearance
        }
    }

    func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else {
            lastError = l10n.t(
                "Automatic relaunch is only available when running Diskhound.app.",
                "自动重启仅在运行 Diskhound.app 时可用。"
            )
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "sleep 0.4; /usr/bin/open -n \"$1\"",
            "_",
            bundleURL.path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            lastError = l10n.t("Failed to relaunch Diskhound: ", "重启 Diskhound 失败：") + error.localizedDescription
        }
    }

    func applyDockVisibility() {
        let policy: NSApplication.ActivationPolicy = showInDock ? .regular : .accessory
        if let app = NSApp, app.activationPolicy() != policy {
            app.setActivationPolicy(policy)
        }
        if showInDock {
            updateDockIcon(force: true)
        }
    }

    var gaugeState: DiskGaugeState {
        DiskGaugeState.evaluate(snapshot: snapshot, config: config)
    }

    func updateDockIcon(force: Bool = false) {
        let current = gaugeState
        guard force || current != lastRenderedDockGauge else { return }
        lastRenderedDockGauge = current
        guard let app = NSApp else { return }
        app.applicationIconImage = DynamicIconRenderer.renderIcon(
            gauge: current,
            size: NSSize(width: 512, height: 512),
            style: .dock
        )
    }

    var menuBarTitle: String {
        guard let snapshot else { return "--" }
        return formatCompact(snapshot.hardAvailableBytes)
    }

    var configDirectoryURL: URL {
        service?.configStore.paths.configDirectory ?? DiskhoundPaths.default.configDirectory
    }

    var displayUnit: Double { capacityUnitMode == .binary ? 1_073_741_824 : 1_000_000_000 }
    var unit: String { capacityUnitMode == .binary ? "GiB" : "GB" }

    func formatHuman(_ bytes: Int64) -> String { format(bytes, compact: false) }
    func formatCompact(_ bytes: Int64) -> String { format(bytes, compact: true) }
    func formatSignedDelta(_ bytes: Int64) -> String {
        (bytes > 0 ? "+" : "") + formatHuman(bytes)
    }

    private func format(_ bytes: Int64, compact: Bool) -> String {
        let binary = capacityUnitMode == .binary
        let base = binary ? 1024.0 : 1000.0
        var value = Double(bytes)
        var prefix = ""
        for next in ["K", "M", "G", "T", "P", "E"] where abs(value) >= base {
            value /= base
            prefix = next
        }
        if prefix.isEmpty { return "\(bytes) B" }
        let suffix = prefix + (binary ? "i" : "")
        let number = String(format: abs(value) >= 100 ? "%.0f" : "%.1f", value)
        return number + (compact ? suffix : " " + suffix + "B")
    }

    func startMonitoring() {
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
                guard !Task.isCancelled else { break }
                await self?.scanNow(forceDirectories: false, userInitiated: false)
            }
        }
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            guard let self else { return }
            await self.scanNow(forceDirectories: true, userInitiated: false)
            while !Task.isCancelled {
                let interval = max(10, self.config.sampleIntervalSeconds)
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { break }
                await self.scanNow(forceDirectories: false, userInitiated: false)
            }
        }
    }

    private static let minRescanInterval: TimeInterval = 15
    private var isSamplingInFlight = false
    private var pendingForceScan = false
    private var pendingUserInitiated = false
    private var lastScanCompletedAt: Date?
    private var wakeTask: Task<Void, Never>?

    func scanNow(forceDirectories: Bool = true, userInitiated: Bool = false) async {
        if isSamplingInFlight {
            if forceDirectories || userInitiated {
                pendingForceScan = pendingForceScan || forceDirectories
                pendingUserInitiated = pendingUserInitiated || userInitiated
            }
            return
        }
        if !userInitiated && !forceDirectories,
           let last = lastScanCompletedAt,
           Date().timeIntervalSince(last) < Self.minRescanInterval {
            return
        }

        isSamplingInFlight = true
        defer {
            isSamplingInFlight = false
            isScanning = false
        }

        var nextForce = forceDirectories
        var nextUserInitiated = userInitiated

        while true {
            pendingForceScan = false
            pendingUserInitiated = false
            let showSpinner = nextUserInitiated || snapshot == nil
            await sample(forceDirectories: nextForce, showSpinner: showSpinner)
            lastScanCompletedAt = Date()

            guard pendingForceScan || pendingUserInitiated else { break }
            nextForce = pendingForceScan
            nextUserInitiated = pendingUserInitiated
        }
    }

    private func sample(forceDirectories: Bool, showSpinner: Bool) async {
        guard let service else { return }
        if showSpinner {
            isScanning = true
        }
        let allowed = allowedPaths

        do {
            let notifier = Self.makeLocalNotifier()
            let result = try await Task.detached(priority: showSpinner ? .userInitiated : .utility) {
                try await service.performTick(
                    forceDirectoryScan: forceDirectories,
                    evaluateAlerts: true,
                    allowedPaths: allowed,
                    localNotifier: notifier
                )
            }.value
            self.config = service.configStore.loadConfig()
            self.recipes = service.configStore.loadRecipes()
            self.snapshot = result.snapshot
            self.level = result.level
            let watched = Set(config.watchedDirectories.map(\.id))
            self.directoryDeltas = result.directoryDeltas.filter { watched.contains($0.id) }
            updateDockIcon()
            reloadHistory()
        } catch {
            self.lastError = error.localizedDescription
        }
        if showSpinner {
            isScanning = false
        }
    }

    func reloadFromDisk() {
        guard let service else { return }
        self.config = service.configStore.loadConfig()
        self.recipes = service.configStore.loadRecipes()
        directoryDeltas = service.currentDeltas(for: config.watchedDirectories)
        if let snap = snapshot {
            self.level = AlertEvaluator.classify(
                hardAvailableGB: snap.hardAvailableGB,
                warningGB: config.warningGB,
                criticalGB: config.criticalGB
            )
        }
        updateDockIcon()
        reloadHistory()
    }

    // Attribution and watch-preset actions live in AttributionPopoverView.swift.
    func reloadHistory() {
        guard let service else { return }
        let since = Date().addingTimeInterval(-selectedRange.hours * 3600.0)
        self.historySamples = (try? service.historyStore.fetchDiskSamples(since: since)) ?? []
        let eventSince = Date().addingTimeInterval(-7 * 86400.0)
        self.recentEvents = (try? service.historyStore.fetchEvents(since: eventSince, limit: 15)) ?? []
    }

    var allowedPaths: Set<String> {
        Set(config.watchedDirectories.filter { access.includes($0.path) }.map(\.path))
    }

    var topDirectories: [DirectoryDelta] {
        let allowed = allowedPaths
        let available = directoryDeltas.filter { $0.status == .available && allowed.contains($0.path) }
        return Array(available.sorted { $0.hasBaseline && !$1.hasBaseline }.prefix(3))
    }

    func saveConfig(_ newConfig: DiskhoundConfig) {
        guard let service else { return }
        do {
            try service.configStore.saveConfig(newConfig)
            let changed = config.watchedDirectories != newConfig.watchedDirectories
            self.config = newConfig
            if changed {
                directoryDeltas = service.currentDeltas(for: newConfig.watchedDirectories)
                Task { await scanNow() }
            }
            if let snap = snapshot {
                self.level = AlertEvaluator.classify(
                    hardAvailableGB: snap.hardAvailableGB,
                    warningGB: newConfig.warningGB,
                    criticalGB: newConfig.criticalGB
                )
            }
            updateDockIcon()
            self.lastError = nil
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func saveRecipe(_ recipe: CleanupRecipe) {
        guard let service else { return }
        var updated = recipes
        if let idx = updated.firstIndex(where: { $0.id == recipe.id }) {
            updated[idx] = recipe
        } else {
            updated.append(recipe)
        }
        do {
            try service.configStore.saveRecipes(updated)
            self.recipes = updated
            self.lastError = nil
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func deleteRecipe(id: String) {
        guard let service else { return }
        var updated = recipes
        updated.removeAll { $0.id == id }
        do {
            try service.configStore.saveRecipes(updated)
            self.recipes = updated
            self.lastError = nil
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func refreshNotificationStatus() async {
        guard Bundle.main.bundleIdentifier != nil else {
            notificationAuthStatus = .notDetermined
            return
        }
        notificationAuthStatus = await Self.currentNotificationAuthorizationStatus()
    }

    private nonisolated static func currentNotificationAuthorizationStatus() async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
    }

    func sendTestAlert() async {
        guard let service else { return }
        testAlertStatus = l10n.t("Sending...", "发送中...")
        if config.localNotificationsEnabled && Bundle.main.bundleIdentifier != nil {
            await refreshNotificationStatus()
            if notificationAuthStatus == .notDetermined {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                await refreshNotificationStatus()
            }
            if notificationAuthStatus == .denied {
                let hasOtherChannels = !config.alertCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !config.alertWebhookURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if !hasOtherChannels {
                    testAlertStatus = l10n.t(
                        "Notifications are disabled in System Settings.",
                        "系统设置中未开启通知权限。"
                    )
                    return
                }
            }
        }
        do {
            let (_, outcome) = try await service.sendTestAlert(allowedPaths: allowedPaths, localNotifier: Self.makeLocalNotifier())
            if outcome.delivered {
                testAlertStatus = l10n.t("Delivered successfully", "发送成功")
            } else if outcome.errors.isEmpty {
                testAlertStatus = l10n.t(
                    "No alert channel enabled (configure Command Hook, Webhook, or Local Notifications)",
                    "未启用任何告警渠道（请配置命令钩子、Webhook 或本地通知）"
                )
            } else {
                testAlertStatus = l10n.t("Failed: ", "发送失败：") + outcome.errors.joined(separator: "; ")
            }
            reloadHistory()
        } catch {
            testAlertStatus = l10n.t("Error: ", "错误：") + error.localizedDescription
        }
    }

    private(set) var running: CleanupRecipe?
    private(set) var stopping = false
    private(set) var feedback: (recipe: CleanupRecipe, text: String)?
    private var control: CleanupControl?
    private var clearFeedback: Task<Void, Never>?

    func stopCleanup() {
        if control?.stop() == true { stopping = true }
    }

    func runCleanup(_ recipe: CleanupRecipe) {
        guard running == nil else { return }
        guard let service, service.configStore.loadRecipes().contains(recipe) else {
            reloadFromDisk()
            lastError = l10n.t("Recipe changed. Check it again.", "方案已更改，请重新检查。")
            return
        }
        clearFeedback?.cancel()
        feedback = nil
        let handle = CleanupControl()
        control = handle
        running = recipe
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                CleanupExecutor.run(recipe: recipe, control: handle)
            }.value
            let l = l10n
            if stopping {
                feedback = (recipe, l.t("Stopped", "已停止"))
            } else if result.exitCode == 0 {
                feedback = (recipe, l.t("Done", "已完成"))
            } else {
                let reason = result.stderr.prefix(300)
                lastError = l.t("Cleanup failed", "清理失败") + " (\(result.exitCode))\n\(reason)"
            }
            running = nil
            stopping = false
            control = nil
            clearFeedback = Task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { feedback = nil }
            }
            await scanNow()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            self.lastError = l10n.t("Launch at login failed: ", "设置开机启动失败：") + error.localizedDescription
        }
    }

    private func requestNotificationPermissionIfBundled() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private static func makeLocalNotifier() -> (@Sendable (String, String) -> Void)? {
        if Bundle.main.bundleIdentifier != nil {
            return { title, body in
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                UNUserNotificationCenter.current().add(req)
            }
        }
        return { title, body in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            let escapedTitle = title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let escapedBody = body.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            process.arguments = ["-e", "display notification \"\(escapedBody)\" with title \"\(escapedTitle)\""]
            try? process.run()
        }
    }
}
