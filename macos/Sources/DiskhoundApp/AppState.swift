import Darwin
import Foundation
import SwiftUI
import AppKit
import Observation
import ServiceManagement
import UserNotifications
import DiskhoundCore

// Display preferences live in AppPreferences.swift.
@MainActor
@Observable
final class AppState {
    let updates = AppUpdates()
    let paths: DiskhoundPaths = .default
    let cli = CLIBridge()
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
    var cleanupEstimates: [String: CleanupEstimate] = [:]
    var watchPresets: [WatchPreset] = []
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
    var remoteStatus: RemoteStatusResponse?
    var remoteLiveStatus: RemoteLiveStatus?
    var remotePairingURI: String?
    var remoteStatusMessage: String?
    var isRemoteBusy: Bool = false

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

    private(set) var daemonSupervisor: DaemonSupervisor?
    private(set) var daemonSocket: DaemonSocketClient?
    private var socketTask: Task<Void, Never>?
    private var configWatcher: ConfigDirectoryWatcher?
    private var activeTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    private var terminateObserver: NSObjectProtocol?
    private var signalSources: [DispatchSourceSignal] = []
    private var pendingWriteTask: Task<Void, Never>?
    private var didShutdown = false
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

        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        requestNotificationPermissionIfBundled()

        // Persist folder consent policy before starting the daemon so the first tick
        // respects DirectoryAccess and does not scan unconsented TCC-protected folders.
        access.persist(to: paths.configDirectory)

        let supervisor = DaemonSupervisor(bridge: cli, paths: paths)
        self.daemonSupervisor = supervisor
        supervisor.start()

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.shutdown()
            }
        }
        installTerminationSignalHandlers()

        let socket = DaemonSocketClient(paths: paths)
        self.daemonSocket = socket

        configWatcher = ConfigDirectoryWatcher(directory: paths.configDirectory) { [weak self] in
            Task { await self?.reloadFromDisk() }
        }

        activeTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification).map({ _ in () }) {
                guard !Task.isCancelled else { break }
                await self?.reloadRecipesFromDisk()
                await self?.refreshPermissionsIfNeeded()
            }
        }

        wakeTask = Task { [weak self] in
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
                guard !Task.isCancelled else { break }
                await self?.scanNow(forceDirectories: false, userInitiated: false)
            }
        }

        Task { await bootstrap() }
    }

    private func installTerminationSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.shutdown()
                    NSApp?.terminate(nil)
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        activeCleanupHandle?.terminate()
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
            self.terminateObserver = nil
        }
        for source in signalSources {
            source.cancel()
        }
        signalSources.removeAll()
        socketTask?.cancel()
        socketTask = nil
        activeTask?.cancel()
        activeTask = nil
        wakeTask?.cancel()
        wakeTask = nil
        daemonSupervisor?.stop()
    }

    private func bootstrap() async {
        await refreshNotificationStatus()
        await reloadFromDisk()
        // Subscribe after loading config so replayed alerts honor the notification setting.
        if !didShutdown, let daemonSocket { startSocketListener(daemonSocket) }
        await loadWatchPresets()
        await scanNow(forceDirectories: true, userInitiated: false)
    }

    private func startSocketListener(_ socket: DaemonSocketClient) {
        socketTask?.cancel()
        socketTask = Task { [weak self] in
            for await event in socket.events() {
                guard !Task.isCancelled else { break }
                await self?.handleDaemonEvent(event)
            }
        }
    }

    private func handleDaemonEvent(_ event: DaemonEvent) async {
        switch event {
        case .tick(let newLevel, let newSnapshot, _):
            self.snapshot = newSnapshot
            self.level = newLevel
            updateDockIcon()
            await refreshStatus()
            await reloadHistory()

        case .alert(let payload):
            if config.localNotificationsEnabled {
                Self.makeLocalNotifier()?(payload.title, payload.body)
            }
            await reloadHistory()

        case .spike(let spikeEvent):
            if config.localNotificationsEnabled {
                Self.makeLocalNotifier()?(spikeEvent.title, spikeEvent.summary)
            }
            await reloadHistory()

        case .configReloaded:
            await reloadFromDisk()

        case .remoteStatus(let status):
            self.remoteLiveStatus = status

        case .remoteCommand:
            await refreshStatus()
            await reloadHistory()
        }
    }

    func notifyDaemonReload() async {
        _ = try? await daemonSocket?.sendCommand("reload")
    }

    func applyAppearance() {
        guard let app = NSApp else { return }
        let appearance = appTheme.nsAppearance
        app.appearance = appearance
        for window in app.windows {
            window.appearance = appearance
        }
    }

    // AppLifecycle.swift handles relaunch and single-instance ownership.
    var isRelaunching = false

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
        paths.configDirectory
    }

    // Capacity formatting helpers live in AppLifecycle.swift.
    private static let minRescanInterval: TimeInterval = 15
    private var isSamplingInFlight = false
    private var pendingForceScan = false
    private var pendingUserInitiated = false
    private var lastScanCompletedAt: Date?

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
        if showSpinner {
            isScanning = true
        }
        do {
            if forceDirectories {
                if let daemonSocket,
                   let data = try? await daemonSocket.sendCommand("scan", timeoutSeconds: 60),
                   let scan = try? CLIJSONCoding.makeDecoder().decode(ScanResponse.self, from: data) {
                    self.snapshot = scan.snapshot
                    self.level = scan.level
                } else {
                    let scan = try await cli.runJSON(["scan", "--json"], as: ScanResponse.self)
                    self.snapshot = scan.snapshot
                    self.level = scan.level
                    if let spike = scan.spikeEvent, config.localNotificationsEnabled {
                        Self.makeLocalNotifier()?(spike.title, spike.summary)
                    }
                }
            }
            await refreshStatus()
            await reloadHistory()
            await reloadRecipesFromDisk()
        } catch {
            self.lastError = error.localizedDescription
        }
        if showSpinner {
            isScanning = false
        }
    }

    func refreshStatus() async {
        do {
            let status = try await cli.runJSON(["status", "--json"], as: StatusResponse.self)
            self.snapshot = status.snapshot
            self.level = status.level
            let watched = Set(config.watchedDirectories.map(\.id))
            self.directoryDeltas = status.watchedDirectories.filter { watched.contains($0.id) }
            updateDockIcon()
        } catch {
            if snapshot == nil {
                self.lastError = error.localizedDescription
            }
        }
    }

    func reloadFromDisk() async {
        do {
            let resp = try await cli.runJSON(["config", "--json"], as: ConfigResponse.self)
            self.config = resp.config
        } catch {
            self.lastError = error.localizedDescription
        }
        await refreshStatus()
        await reloadRecipesFromDisk()
        await reloadHistory()
        await refreshRemoteState()
    }

    func loadWatchPresets() async {
        if let presets = try? await cli.runJSON(["watch", "presets", "list", "--json"], as: [WatchPreset].self) {
            self.watchPresets = presets
        }
    }

    // Attribution and watch-preset actions live in AttributionPopoverView.swift.
    func reloadHistory() async {
        let hours = String(format: "%.0f", selectedRange.hours)
        if let samples = try? await cli.runJSON(["history", "--hours", hours, "--json"], as: [DiskSnapshot].self) {
            self.historySamples = samples
        }
        if let events = try? await cli.runJSON(["logs", "--hours", "168", "--limit", "15", "--json"], as: [DiskhoundEvent].self) {
            self.recentEvents = events
        }
    }

    var allowedPaths: Set<String> {
        Set(config.watchedDirectories.filter { access.includes($0.path) }.map(\.path))
    }

    var topDirectories: [DirectoryDelta] {
        let allowed = allowedPaths
        let available = directoryDeltas.filter { $0.status == .available && allowed.contains($0.path) }
        return Array(available.sorted { $0.hasBaseline && !$1.hasBaseline }.prefix(3))
    }

    @discardableResult
    func enqueueWrite(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = pendingWriteTask
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        pendingWriteTask = task
        return task
    }

    func flushPendingWrites() async {
        await pendingWriteTask?.value
    }

    @discardableResult
    func saveConfig(_ newConfig: DiskhoundConfig) -> Task<Void, Never> {
        let watchedChanged = config.watchedDirectories != newConfig.watchedDirectories
        self.config = newConfig
        if let snap = snapshot {
            self.level = DiskAlertLevel.classify(
                hardAvailableGB: snap.hardAvailableGB,
                warningGB: newConfig.warningGB,
                criticalGB: newConfig.criticalGB
            )
        }
        updateDockIcon()

        return enqueueWrite { [weak self] in
            guard let self else { return }
            do {
                let data = try CLIJSONCoding.makeEncoder().encode(newConfig)
                _ = try await self.cli.run(["config", "--set-json", "--json"], stdin: data)
                self.lastError = nil
                await self.notifyDaemonReload()
                if watchedChanged {
                    // Rescan outside the write queue so later saves are not held back.
                    Task { await self.scanNow(forceDirectories: true, userInitiated: false) }
                }
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }

    // Cleanup config persistence lives in ConfigWatcher.swift.
    // Notification helpers live in AppLifecycle.swift; remote sync actions live in AppStateRemote.swift.

    private(set) var running: CleanupRecipe?
    private(set) var stopping = false
    private(set) var feedback: (recipe: CleanupRecipe, text: String)?
    private var activeCleanupHandle: CLIProcessHandle?
    private var clearFeedback: Task<Void, Never>?

    func stopCleanup() {
        if activeCleanupHandle?.terminate() == true {
            stopping = true
        }
    }

    func runCleanup(_ recipe: CleanupRecipe) {
        guard running == nil else { return }
        clearFeedback?.cancel()
        feedback = nil
        let handle = CLIProcessHandle()
        activeCleanupHandle = handle
        running = recipe
        Task {
            let l = l10n
            await reloadRecipesFromDisk()
            guard recipes.contains(recipe) else {
                lastError = l.t("Recipe changed. Check it again.", "方案已更改，请重新检查。")
                running = nil
                stopping = false
                activeCleanupHandle = nil
                return
            }
            do {
                let resp = try await cli.runJSON(
                    ["clean", "--run", recipe.id, "--json"],
                    as: CleanRunResponse.self,
                    handle: handle
                )
                if stopping {
                    feedback = (recipe, l.t("Stopped", "已停止"))
                } else if resp.result.succeeded {
                    feedback = (recipe, l.t("Done", "已完成"))
                } else {
                    let reason = resp.result.stderr.prefix(300)
                    lastError = l.t("Cleanup failed", "清理失败") + " (\(resp.result.exitCode))\n\(reason)"
                }
            } catch {
                if stopping {
                    feedback = (recipe, l.t("Stopped", "已停止"))
                } else {
                    lastError = l.t("Cleanup failed", "清理失败") + "\n\(error.localizedDescription)"
                }
            }
            running = nil
            stopping = false
            activeCleanupHandle = nil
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
}
