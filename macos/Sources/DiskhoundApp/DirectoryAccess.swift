import AppKit
import DiskhoundCore
import SwiftUI

struct DirectoryAccess {
    var prompt: WatchedDirectory?
    private static let key = "dh.directoryAccess"
    private var choices = UserDefaults.standard.dictionary(forKey: key) as? [String: Bool] ?? [:] {
        didSet { UserDefaults.standard.set(choices, forKey: Self.key) }
    }

    private func canonical(_ path: String) -> String {
        URL(fileURLWithPath: DiskhoundPaths.expandTilde(path), isDirectory: true).standardizedFileURL.path
    }

    func includes(_ path: String) -> Bool {
        let key = canonical(path)
        if let choice = choices[key] { return choice }
        return !["~/Downloads", "~/Desktop", "~/Documents", "~/.Trash"].contains {
            let root = canonical($0)
            return key == root || key.hasPrefix(root + "/")
        }
    }

    func skipped(_ path: String) -> Bool { choices[canonical(path)] == false }
    mutating func allow(_ path: String) { choices[canonical(path)] = true }
    mutating func skip(_ path: String) { choices[canonical(path)] = false }

    func persist(to configDirectory: URL) {
        struct PolicyPayload: Encodable {
            let enforceProtectedDefaults: Bool
            let choices: [String: Bool]
        }
        let payload = PolicyPayload(enforceProtectedDefaults: true, choices: choices)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        let url = configDirectory.appendingPathComponent("directory-access.json")
        try? data.write(to: url, options: .atomic)
    }
}

extension AppState {
    func syncDirectoryAccess(notifyDaemon: Bool = true) {
        access.persist(to: paths.configDirectory)
        if notifyDaemon {
            Task { await notifyDaemonReload() }
        }
    }

    nonisolated static func canReadDirectory(at rawPath: String) -> Bool {
        let path = DiskhoundPaths.expandTilde(rawPath)
        guard let directory = opendir(path) else { return false }
        closedir(directory)
        return true
    }

    func requestAccess(to folder: WatchedDirectory) async -> Bool {
        let granted = await Task.detached(priority: .userInitiated) {
            Self.canReadDirectory(at: folder.path)
        }.value
        if granted {
            clearDeniedStatus(for: folder.id)
            await scanNow(forceDirectories: true, userInitiated: true)
        }
        return granted
    }

    func refreshPermissionsIfNeeded() async {
        let candidates = config.watchedDirectories.filter { needsPermission($0) }
        guard !candidates.isEmpty else { return }
        let recoveredIDs = await Task.detached(priority: .utility) {
            candidates.compactMap { folder in
                Self.canReadDirectory(at: folder.path) ? folder.id : nil
            }
        }.value
        guard !recoveredIDs.isEmpty else { return }
        for id in recoveredIDs {
            clearDeniedStatus(for: id)
        }
        await scanNow(forceDirectories: true, userInitiated: false)
    }

    func clearDeniedStatus(for folderID: String) {
        directoryDeltas.removeAll { $0.id == folderID && $0.status == .denied }
    }

    func skipFolder(_ folder: WatchedDirectory) {
        access.skip(folder.path)
        syncDirectoryAccess()
        clearDeniedStatus(for: folder.id)
        access.prompt = nil
    }

    func needsPermission(_ folder: WatchedDirectory) -> Bool {
        guard !access.skipped(folder.path) else { return false }
        return directoryDeltas.contains { $0.id == folder.id && $0.status == .denied }
    }
}

extension L10n {
    func directory(_ label: String) -> String {
        switch label {
        case "Downloads": t(label, "下载")
        case "Trash": t(label, "废纸篓")
        case "Desktop": t(label, "桌面")
        case "Movies": t(label, "影片")
        default: label
        }
    }
}

struct DirectoryAccessPanel: View {
    let appState: AppState
    let folder: WatchedDirectory
    @Environment(\.colorScheme) private var scheme
    @State private var checking = false
    @State private var stillDenied = false

    var body: some View {
        let l = appState.l10n
        let t = ThemeTokens.vercel(for: scheme)
        let denied = appState.needsPermission(folder) || stillDenied
        let trash = DiskhoundPaths.expandTilde(folder.path) == DiskhoundPaths.expandTilde("~/.Trash")
        let name = l.directory(folder.label)
        let title = denied ? l.t("Permission needed for “\(name)”", "需要“\(name)”的访问权限")
                           : l.t("Allow access to “\(name)”?", "允许访问“\(name)”吗？")
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: denied ? "lock.shield" : "folder")
                    .foregroundStyle(denied ? t.warn : t.fg)
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                if denied {
                    Text(l.t("No access", "无权限"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(t.warn)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(t.warn.opacity(0.14), in: Capsule())
                }
            }

            Text(folder.path)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(t.dim)

            Text(l.t(
                "Diskhound measures folder growth without moving or deleting files.",
                "Diskhound 仅统计目录大小和增长，不会移动或删除文件。"
            ))
            .foregroundStyle(t.dim)

            if denied {
                VercelCard(padding: EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            HStack(spacing: 8) {
                                AppLogoView(size: 28, gauge: appState.gaugeState)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Diskhound.app")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(l.t("Drag to list", "拖入权限列表"))
                                        .font(.system(size: 10))
                                        .foregroundStyle(t.dim)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(t.win, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(t.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            )
                            .onDrag {
                                NSItemProvider(object: Bundle.main.bundleURL as NSURL)
                            }
                            .help(l.t(
                                "Drag Diskhound.app into System Settings → Privacy & Security",
                                "将 Diskhound.app 拖入「系统设置 → 隐私与安全性」"
                            ))

                            Image(systemName: "arrow.right")
                                .foregroundStyle(t.dim)

                            Button {
                                let pane = trash ? "Privacy_AllFiles" : "Privacy_FilesAndFolders"
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Label(
                                    trash ? l.t("Full Disk Access", "完全磁盘访问")
                                          : l.t("Files & Folders", "文件与文件夹"),
                                    systemImage: "gearshape"
                                )
                            }
                            .buttonStyle(VercelButtonStyle())
                        }

                        Text(trash
                             ? l.t("Enable Diskhound in Full Disk Access and choose Quit & Reopen. If access still fails after reinstalling, remove the old entry with − and drag this app back in.",
                                   "在「完全磁盘访问」中启用 Diskhound，选择「退出并重新打开」。若重装后仍无权限，请用「−」移除旧条目，再将左侧 App 拖入列表并启用。")
                             : l.t("1. Open Files & Folders  2. Drag Diskhound.app or enable it, then check access again or restart Diskhound.",
                                   "1. 打开「文件与文件夹」  2. 拖入或勾选 Diskhound 后，点击「重新检测」或重启 Diskhound。"))
                            .font(.system(size: 11))
                            .foregroundStyle(t.dim)

                        if stillDenied {
                            Text(l.t(
                                "Access is still denied. Confirm Diskhound is enabled in System Settings, then restart Diskhound.",
                                "仍无访问权限。请确认已在系统设置中勾选 Diskhound，然后重启 Diskhound。"
                            ))
                            .font(.system(size: 11))
                            .foregroundStyle(t.warn)
                        }
                    }
                }
            } else {
                Text(l.t("Choose Allow if macOS prompts for folder access.", "若 macOS 弹出访问请求，请选择「允许」。"))
                    .foregroundStyle(t.dim)
            }

            HStack {
                Button(l.t("Skip", "跳过")) {
                    appState.skipFolder(folder)
                }
                .buttonStyle(VercelButtonStyle())
                Spacer()
                if denied {
                    Button(checking ? l.t("Checking…", "检测中…") : l.t("Check again", "重新检测")) {
                        Task { await verifyAccess() }
                    }
                    .disabled(checking || appState.running != nil)
                    .buttonStyle(VercelButtonStyle())

                    Button(l.t("Restart Diskhound", "重启 Diskhound")) {
                        appState.access.allow(folder.path)
                        appState.syncDirectoryAccess(notifyDaemon: false)
                        appState.access.prompt = nil
                        appState.relaunchApp()
                    }
                    .disabled(appState.running != nil || appState.isRelaunching)
                    .buttonStyle(VercelButtonStyle(variant: .primary))
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(checking ? l.t("Checking…", "检测中…") : l.t("Continue", "继续")) {
                        Task { await verifyAccess() }
                    }
                    .disabled(checking || appState.running != nil || appState.isRelaunching)
                    .buttonStyle(VercelButtonStyle(variant: .primary))
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .font(.system(size: 12))
        .padding(20)
        .frame(width: 430)
        .background(t.win)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func verifyAccess() async {
        checking = true
        stillDenied = false
        appState.access.allow(folder.path)
        appState.syncDirectoryAccess()
        let granted = await appState.requestAccess(to: folder)
        checking = false
        if granted {
            appState.access.prompt = nil
        } else {
            stillDenied = true
        }
    }
}
