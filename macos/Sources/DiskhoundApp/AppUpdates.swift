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
    let l: L10n
    @State private var message = ""
    @State private var confirmOverwrite = false

    private var linkURL: URL {
        DiskhoundPaths.realHomeDirectory()
            .appendingPathComponent(".local/bin")
            .appendingPathComponent("diskhound")
    }

    var body: some View {
        Button(l.t("Install CLI in ~/.local/bin", "安装命令行工具到 ~/.local/bin")) {
            install(overwrite: false)
        }
        .buttonStyle(VercelButtonStyle())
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
        if !message.isEmpty {
            Text(message).font(.caption)
        }
    }

    private func install(overwrite: Bool) {
        let link = linkURL
        let dir = link.deletingLastPathComponent()
        let target = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/diskhound")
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
