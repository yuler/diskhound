import SwiftUI
import Sparkle
import DiskhoundCore

@MainActor
final class AppUpdates: NSObject, ObservableObject, SPUUpdaterDelegate {
    weak var state: AppState?
    private var controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false
    @Published var automatic = false {
        didSet { controller?.updater.automaticallyChecksForUpdates = automatic }
    }
    @Published var downloads = false {
        didSet { controller?.updater.automaticallyDownloadsUpdates = downloads }
    }
    var configured: Bool { controller != nil }

    override init() {
        super.init()
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return }
        let manager = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        automatic = manager.updater.automaticallyChecksForUpdates
        downloads = manager.updater.automaticallyDownloadsUpdates
        controller = manager
        manager.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    func check() { controller?.checkForUpdates(nil) }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard state?.running != nil else { return false }
        Task { @MainActor [weak self] in
            while self?.state?.running != nil {
                try? await Task.sleep(for: .seconds(1))
            }
            installHandler()
        }
        return true
    }
}

struct UpdateButton: View {
    let appState: AppState
    @ObservedObject private var updates: AppUpdates
    init(appState: AppState) {
        self.appState = appState
        updates = appState.updates
    }
    var body: some View {
        Button(appState.l10n.t("Check for Updates…", "检查更新…")) { updates.check() }
            .disabled(!updates.canCheck || appState.running != nil)
    }
}

private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

struct UpdateSettings: View {
    let appState: AppState
    @ObservedObject private var updates: AppUpdates
    init(appState: AppState) {
        self.appState = appState
        updates = appState.updates
    }
    var body: some View {
        let l = appState.l10n
        VStack(alignment: .leading, spacing: 15) {
            Text(l.t("Updates", "更新")).font(.title2.bold())
            Text("Diskhound \(version)")
            Toggle(l.t("Automatically check for updates", "自动检查更新"), isOn: $updates.automatic)
                .disabled(!updates.configured)
            Toggle(l.t("Download updates in the background", "在后台下载更新"), isOn: $updates.downloads)
                .disabled(!updates.configured || !updates.automatic)
            UpdateButton(appState: appState)
                .buttonStyle(VercelButtonStyle())
            if !updates.configured {
                Text(l.t("Automatic updates require a release build.", "正式发行版支持自动更新。")).foregroundStyle(.secondary)
            }
            Link(l.t("Release notes", "更新日志"), destination: URL(string: "https://github.com/yuler/diskhound/releases")!)
        }
    }
}

struct AboutSettings: View {
    let appState: AppState
    var body: some View {
        HStack {
            AppLogoView(size: 64, gauge: appState.gaugeState)
            VStack(alignment: .leading) {
                Text("Diskhound \(version)").font(.title2.bold())
                Link("diskhound.yuler.dev", destination: URL(string: "https://diskhound.yuler.dev/")!)
            }
        }
    }
}

struct CLIInstaller: View {
    private enum CLIStatus: Equatable {
        case notInstalled
        case installedCurrent
        case installedOther
    }

    let l: L10n
    @Environment(\.colorScheme) private var scheme
    @State private var status: CLIStatus = .notInstalled
    @State private var message = ""
    @State private var confirmOverwrite = false

    private var linkURL: URL {
        DiskhoundPaths.realHomeDirectory()
            .appendingPathComponent(".local/bin")
            .appendingPathComponent("diskhound")
    }

    private var bundledCLIURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/diskhound")
    }

    var body: some View {
        let t = ThemeTokens.vercel(for: scheme)
        VStack(alignment: .leading, spacing: 8) {
            switch status {
            case .installedCurrent:
                VercelCard(padding: EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12)) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(t.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(l.t("CLI installed", "命令行工具已安装"))
                                .font(.system(size: 12, weight: .medium))
                            Text("~/.local/bin/diskhound")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(t.dim)
                        }
                        Spacer()
                        Button(l.t("Uninstall", "卸载")) {
                            uninstall()
                        }
                        .buttonStyle(VercelButtonStyle())
                    }
                }

            case .installedOther:
                VercelCard(padding: EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12)) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(t.warn)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(l.t("CLI points to another location", "命令行工具指向其他路径"))
                                .font(.system(size: 12, weight: .medium))
                            Text("~/.local/bin/diskhound")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(t.dim)
                        }
                        Spacer()
                        Button(l.t("Update link", "更新链接")) {
                            install(overwrite: false)
                        }
                        .buttonStyle(VercelButtonStyle())
                        Button(l.t("Uninstall", "卸载")) {
                            uninstall()
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(t.dim)
                    }
                }

            case .notInstalled:
                Button(l.t("Install CLI in ~/.local/bin", "安装命令行工具到 ~/.local/bin")) {
                    install(overwrite: false)
                }
                .buttonStyle(VercelButtonStyle())
            }

            if !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(t.dim)
            }
        }
        .onAppear { refreshStatus() }
        .alert(l.t("Overwrite existing CLI?", "覆盖已存在的命令行工具？"), isPresented: $confirmOverwrite) {
            Button(l.t("Cancel", "取消"), role: .cancel) {}
            Button(l.t("Overwrite", "覆盖"), role: .destructive) {
                install(overwrite: true)
            }
        } message: {
            Text(l.t(
                "A file named \"diskhound\" already exists in ~/.local/bin. Do you want to replace it?",
                "~/.local/bin 中已存在名为 \"diskhound\" 的文件，是否覆盖？"
            ))
        }
    }

    private func refreshStatus() {
        let fm = FileManager.default
        let link = linkURL
        let exists = fm.fileExists(atPath: link.path) || (try? fm.attributesOfItem(atPath: link.path)) != nil
        guard exists else {
            status = .notInstalled
            return
        }
        if let dest = try? fm.destinationOfSymbolicLink(atPath: link.path) {
            let resolvedDest = URL(fileURLWithPath: dest, relativeTo: link.deletingLastPathComponent())
                .standardizedFileURL.path
            let expected = bundledCLIURL.standardizedFileURL.path
            if resolvedDest == expected && fm.isExecutableFile(atPath: expected) {
                status = .installedCurrent
                return
            }
        }
        status = .installedOther
    }

    private func install(overwrite: Bool) {
        let link = linkURL
        let dir = link.deletingLastPathComponent()
        let target = bundledCLIURL
        let fm = FileManager.default
        do {
            guard fm.isExecutableFile(atPath: target.path) else { throw CocoaError(.fileNoSuchFile) }
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let exists = fm.fileExists(atPath: link.path) || (try? fm.attributesOfItem(atPath: link.path)) != nil
            if exists {
                guard overwrite else {
                    confirmOverwrite = true
                    return
                }
                try fm.removeItem(at: link)
            }
            try fm.createSymbolicLink(at: link, withDestinationURL: target)
            message = l.t("Installed", "安装完成")
            refreshStatus()
        } catch {
            message = error.localizedDescription
        }
    }

    private func uninstall() {
        let fm = FileManager.default
        do {
            try fm.removeItem(at: linkURL)
            message = l.t("Uninstalled", "已卸载")
            refreshStatus()
        } catch {
            message = error.localizedDescription
        }
    }
}

struct UpdateSheet: View {
    let appState: AppState
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AboutSettings(appState: appState)
            UpdateSettings(appState: appState)
            Button(appState.l10n.t("Done", "完成")) { dismiss() }
                .buttonStyle(VercelButtonStyle())
                .keyboardShortcut(.cancelAction)
        }.padding(20)
    }
}
