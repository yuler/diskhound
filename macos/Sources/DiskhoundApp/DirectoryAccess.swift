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
}

extension AppState {
    func requestAccess(to folder: WatchedDirectory) async {
        let path = DiskhoundPaths.expandTilde(folder.path)
        let granted = await Task.detached(priority: .userInitiated) {
            guard let directory = opendir(path) else { return false }
            closedir(directory)
            return true
        }.value
        if granted && access.includes(folder.path) && running == nil && Bundle.main.bundleURL.pathExtension == "app" {
            relaunchApp()
        } else {
            await scanNow(forceDirectories: true, userInitiated: true)
        }
    }

    func needsPermission(_ folder: WatchedDirectory) -> Bool {
        directoryDeltas.contains { $0.id == folder.id && $0.status == .denied }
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

    var body: some View {
        let l = appState.l10n
        let t = ThemeTokens.vercel(for: scheme)
        let denied = appState.needsPermission(folder)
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
                             : l.t("1. Open Files & Folders  2. Drag Diskhound.app or enable it, then restart Diskhound.",
                                   "1. 打开「文件与文件夹」  2. 拖入或勾选 Diskhound 后重启 Diskhound。"))
                            .font(.system(size: 11))
                            .foregroundStyle(t.dim)
                    }
                }
            } else {
                Text(l.t("Choose Allow if prompted. Diskhound restarts after access is granted.", "若 macOS 弹出访问请求，请选择「允许」。授权成功后 Diskhound 会自动重启。"))
                    .foregroundStyle(t.dim)
            }

            HStack {
                Button(l.t("Skip", "跳过")) {
                    appState.access.skip(folder.path)
                    appState.access.prompt = nil
                }
                .buttonStyle(VercelButtonStyle())
                Spacer()
                Button(denied ? l.t("Restart Diskhound", "重启 Diskhound") : l.t("Continue", "继续")) {
                    appState.access.allow(folder.path)
                    appState.access.prompt = nil
                    if denied {
                        appState.relaunchApp()
                    } else {
                        Task { await appState.requestAccess(to: folder) }
                    }
                }
                .disabled(appState.running != nil || appState.isRelaunching)
                .buttonStyle(VercelButtonStyle(variant: .primary))
                .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 12))
        .padding(20)
        .frame(width: 420)
        .background(t.win)
        .fixedSize(horizontal: false, vertical: true)
    }
}
