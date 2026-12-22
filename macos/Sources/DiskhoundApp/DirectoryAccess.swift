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

struct DirectoryAccessSheet: View {
    let appState: AppState
    let folder: WatchedDirectory
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let l = appState.l10n
        let denied = appState.needsPermission(folder)
        let trash = DiskhoundPaths.expandTilde(folder.path) == DiskhoundPaths.expandTilde("~/.Trash")
        let name = l.directory(folder.label)
        let title = denied ? l.t("Cannot read “\(name)”", "暂时无法读取“\(name)”")
                           : l.t("Allow access to “\(name)”?", "允许访问“\(name)”吗？")
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: "folder").font(.headline)
            Text(folder.path).font(.system(.caption, design: .monospaced))
            Text(l.t("Diskhound measures folder growth without moving or deleting files. You can skip this folder and enable it later.",
                     "Diskhound 统计目录大小和增长，监控不会移动或删除文件。跳过后可在「设置 → 目录」重新授权。"))
            if denied {
                Text(trash
                     ? l.t("Trash may require Full Disk Access, which grants access beyond Trash. After changing it, restart Diskhound.",
                           "废纸篓可能需要完全磁盘访问权限，该权限也允许访问其他受保护数据。更改后请重启 Diskhound。")
                     : l.t("Enable Diskhound in Privacy & Security → Files and Folders, then scan again.",
                           "在「隐私与安全性 → 文件与文件夹」中允许 Diskhound 访问后，重新扫描。"))
            } else {
                Text(l.t("If macOS asks for access, choose Allow.", "若 macOS 弹出访问请求，请选择「允许」。"))
            }
            HStack {
                Button(l.t("Skip", "跳过")) {
                    appState.access.skip(folder.path)
                    dismiss()
                }
                Spacer()
                if denied {
                    Button(l.t("System Settings…", "系统设置…")) {
                        let pane = trash ? "Privacy_AllFiles" : "Privacy_FilesAndFolders"
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                Button(denied ? l.t("Retry", "重试") : l.t("Continue", "继续")) {
                    appState.access.allow(folder.path)
                    dismiss()
                    Task { await appState.scanNow() }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 384).fixedSize(horizontal: false, vertical: true)
    }
}
