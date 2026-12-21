import Foundation
import SwiftUI
import AppKit
import Observation
import ServiceManagement
import UserNotifications
import DiskhoundCore

public enum TrajectoryRange: String, CaseIterable, Identifiable {
    case hour = "1h"
    case day = "24h"
    case week = "7d"
    case month = "30d"

    public var id: String { rawValue }
    public var hours: Double {
        switch self {
        case .hour: return 1
        case .day: return 24
        case .week: return 24 * 7
        case .month: return 24 * 30
        }
    }
}

public enum AppearanceMode: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    public var id: String { rawValue }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

public enum CapacityUnitMode: String, CaseIterable, Identifiable {
    case decimal = "GB (1000)"
    case binary = "GiB (1024)"

    public var id: String { rawValue }
}

public enum InterfaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "English"
    case chinese = "简体中文"

    public var id: String { rawValue }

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
    var cleanupQuery = ""
    var requestSearch = false
    var searchRequest = 0
    var selectedTab: MainTab = .home
    var editingRecipe: PlaybookEditorDraft?
    var snapshot: DiskSnapshot?
    var level: DiskAlertLevel = .ok
    var rangeDeltas: [DirectoryDelta] = []
    var directoryDeltas: [DirectoryDelta] = []
    var historySamples: [DiskSnapshot] = []
    var forecast: CapacityForecast?
    var recentAlerts: [AlertRecord] = []
    var recipes: [CleanupRecipe] = []
    var recipeEstimates: [String: Int64] = [:]
    var config: DiskhoundConfig = DiskhoundConfig()
    var selectedRange: TrajectoryRange = .day
    var isScanning: Bool = false
    var scanFeedback = 0

    func manualScan() async {
        guard !isScanning else { return }
        scanFeedback += 1
        await scanNow()
    }
    var lastError: String?
    var testAlertStatus: String?
    var launchAtLogin: Bool = false

    // Persisted UI preferences
    var appearanceMode: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: "dh.appearanceMode")
            applyAppearance()
        }
    }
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
    private static let builtInRecipeIDs: Set<String> = Set(CleanupRecipe.defaultRecipes.map(\.id))
    private static let partialPruneRecipeIDs: Set<String> = ["pnpm-store-prune", "docker-prune", "old-user-logs"]

    init() {
        let defaults = UserDefaults.standard
        self.appearanceMode = defaults.string(forKey: "dh.appearanceMode").flatMap(AppearanceMode.init) ?? .system
        self.capacityUnitMode = defaults.string(forKey: "dh.capacityUnitMode").flatMap(CapacityUnitMode.init) ?? .decimal
        self.interfaceLanguage = defaults.string(forKey: "dh.interfaceLanguage").flatMap(InterfaceLanguage.init) ?? InterfaceLanguage.systemDefault()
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
            startMonitoring()
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func applyAppearance() {
        guard let app = NSApp else { return }
        let target = appearanceMode.nsAppearance
        app.appearance = target
        for window in app.windows {
            window.appearance = target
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

    func isPartialPruneRecipe(_ recipe: CleanupRecipe) -> Bool {
        Self.partialPruneRecipeIDs.contains(recipe.id)
    }

    func isCustomRecipe(_ recipe: CleanupRecipe) -> Bool {
        !Self.builtInRecipeIDs.contains(recipe.id)
    }

    // MARK: - Unit-aware Byte Formatting

    func formatHuman(_ bytes: Int64) -> String {
        guard capacityUnitMode == .binary else {
            return ByteFormatting.human(bytes)
        }
        return Self.formatBinary(bytes, compact: false)
    }

    func formatCompact(_ bytes: Int64) -> String {
        guard capacityUnitMode == .binary else {
            return ByteFormatting.compact(bytes)
        }
        return Self.formatBinary(bytes, compact: true)
    }

    func formatSignedDelta(_ delta: Int64) -> String {
        guard capacityUnitMode == .binary else {
            return ByteFormatting.signedDelta(delta)
        }
        if delta == 0 { return "0" }
        let sign = delta > 0 ? "+" : "-"
        let mag = abs(delta)
        return sign + Self.formatBinary(mag, compact: true)
    }

    private static func formatBinary(_ bytes: Int64, compact: Bool) -> String {
        let sign = bytes < 0 ? "-" : ""
        let absVal = Double(abs(bytes))
        let kib = 1024.0
        let mib = kib * 1024.0
        let gib = mib * 1024.0
        let tib = gib * 1024.0

        if absVal >= tib {
            return String(format: "%@%.2f%@", sign, absVal / tib, compact ? "Ti" : " TiB")
        } else if absVal >= gib {
            let v = absVal / gib
            return String(format: v >= 100 ? "%@%.0f%@" : "%@%.1f%@", sign, v, compact ? "Gi" : " GiB")
        } else if absVal >= mib {
            return String(format: "%@%.0f%@", sign, absVal / mib, compact ? "Mi" : " MiB")
        } else if absVal >= kib {
            return String(format: "%@%.0f%@", sign, absVal / kib, compact ? "Ki" : " KiB")
        } else {
            return "\(sign)\(abs(bytes))\(compact ? "B" : " B")"
        }
    }

    func startMonitoring() {
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
                guard !Task.isCancelled else { break }
                await self?.scanNow(forceDirectories: false)
            }
        }
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            guard let self else { return }
            await self.scanNow(forceDirectories: true)
            await self.refreshRecipeEstimates()
            while !Task.isCancelled {
                let interval = max(10, self.config.sampleIntervalSeconds)
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { break }
                await self.scanNow(forceDirectories: false)
            }
        }
    }

    private var pendingScan = false
    private var wakeTask: Task<Void, Never>?

    func scanNow(forceDirectories: Bool = true) async {
        if isScanning {
            pendingScan = pendingScan || forceDirectories
            return
        }
        repeat {
            pendingScan = false
            await sample(forceDirectories: forceDirectories || isScanning)
        } while pendingScan
        isScanning = false
    }

    private func sample(forceDirectories: Bool) async {
        guard let service else { return }
        isScanning = true

        do {
            let notifier = Self.makeLocalNotifier()
            let result = try await service.performTick(
                forceDirectoryScan: forceDirectories,
                evaluateAlerts: true,
                localNotifier: notifier
            )
            self.config = service.configStore.loadConfig()
            self.recipes = service.configStore.loadRecipes()
            self.snapshot = result.snapshot
            self.level = result.level
            let watched = Set(config.watchedDirectories.map(\.id))
            self.directoryDeltas = result.directoryDeltas.filter { watched.contains($0.id) }
            self.lastError = nil
            updateDockIcon()
            reloadHistory()
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func reloadFromDisk() {
        guard let service else { return }
        self.config = service.configStore.loadConfig()
        self.recipes = service.configStore.loadRecipes()
        if let snap = snapshot {
            self.level = AlertEvaluator.classify(
                hardAvailableGB: snap.hardAvailableGB,
                warningGB: config.warningGB,
                criticalGB: config.criticalGB
            )
        }
        updateDockIcon()
        reloadHistory()
        Task { await refreshRecipeEstimates() }
    }

    func reloadHistory() {
        guard let service else { return }
        let since = Date().addingTimeInterval(-selectedRange.hours * 3600.0)
        self.historySamples = (try? service.historyStore.fetchDiskSamples(since: since)) ?? []
        let watched = Set(config.watchedDirectories.map(\.id))
        rangeDeltas = selectedRange == .day ? directoryDeltas :
            ((try? service.historyStore.fetchDirectoryDeltas(lookbackHours: selectedRange.hours)) ?? [])
            .filter { watched.contains($0.id) }
        self.recentAlerts = (try? service.historyStore.fetchRecentAlerts(limit: 1000)) ?? []
        let day = Date().addingTimeInterval(-24.5 * 3600)
        if recentAlerts.contains(where: { $0.timestamp >= day && $0.level.hasPrefix("cleanup.") }) {
            forecast = nil
        } else {
            let samples = (try? service.historyStore.fetchDiskSamples(since: day)) ?? []
            forecast = CapacityForecast.estimate(samples, criticalGB: config.criticalGB)
        }
    }

    var rootSizes: [String: Int64] = [:]
    var cleanupQueue: [CleanupRecipe] = []
    var lastRun: CleanupRunResult?

    func saveConfig(_ newConfig: DiskhoundConfig) {
        guard let service else { return }
        do {
            try service.configStore.saveConfig(newConfig)
            self.config = newConfig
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
            Task { await refreshRecipeEstimates() }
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
            self.recipeEstimates.removeValue(forKey: id)
            self.lastError = nil
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func sendTestAlert() async {
        guard let service else { return }
        testAlertStatus = l10n.t("Sending...", "发送中...")
        do {
            let (_, outcome) = try await service.sendTestAlert(localNotifier: Self.makeLocalNotifier())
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

    private(set) var running: [String: CleanupControl] = [:]
    private(set) var stopping: Set<String> = []
    private(set) var results: [String: CleanupRunResult] = [:]
    private(set) var stopped: Set<String> = []
    private var refreshingAfterCleanup = false
    private var needsCleanupRefresh = false

    func stopCleanup(_ id: String) {
        cleanupQueue.removeAll()
        guard running[id]?.stop() == true else { return }
        stopping.insert(id)
    }

    func runCleanup(_ recipe: CleanupRecipe) {
        let id = recipe.id
        guard running.isEmpty else { return }
        let control = CleanupControl()
        running[id] = control
        results[id] = nil
        stopped.remove(id)
        let volumePath = config.volumePath
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                CleanupExecutor.run(recipe: recipe, volumePath: volumePath, control: control)
            }.value
            running[id] = nil
            if stopping.remove(id) != nil { stopped.insert(id) }
            results[id] = result
            lastRun = result
            try? service?.historyStore.recordCleanup(result, stopped: stopped.contains(id))
            reloadHistory()
            if result.exitCode != 0 || stopped.contains(id) { cleanupQueue.removeAll() }
            if !cleanupQueue.isEmpty {
                let next = cleanupQueue.removeFirst()
                if recipes.contains(next) { runCleanup(next) }
                else { cleanupQueue.removeAll() }
            }

            // Coalesce completions while a full directory scan is underway.
            needsCleanupRefresh = true
            guard !refreshingAfterCleanup else { return }
            refreshingAfterCleanup = true
            while needsCleanupRefresh {
                needsCleanupRefresh = false
                await scanNow(forceDirectories: true)
                await refreshRecipeEstimates()
            }
            refreshingAfterCleanup = false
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
        guard Bundle.main.bundleIdentifier != nil else { return nil }
        return { title, body in
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
    }
}
