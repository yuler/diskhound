import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import DiskhoundCore
import SwiftUI

struct RemoteSettingsSection: View {
    @Bindable var appState: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var relayURL = ""
    @State private var joinURI = ""
    @State private var copiedHint = false

    private var l: L10n { appState.l10n }
    private var t: ThemeTokens { .vercel(for: scheme) }
    private var hasUnsavedRelayURL: Bool {
        relayURL.trimmingCharacters(in: .whitespacesAndNewlines) != appState.config.remote.relayURL
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VercelCard(padding: EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)) {
                    VStack(spacing: 0) {
                        toggleRow(
                            l.t("Enable remote sync", "启用远程同步"),
                            isOn: remoteBinding(\.enabled)
                        )
                        HairlineDivider()
                        toggleRow(
                            l.t("Allow remote cleanup control", "允许远程执行清理"),
                            isOn: remoteBinding(\.remoteControl)
                        )
                        HairlineDivider()
                        toggleRow(
                            l.t("Always-on host (offline alerts)", "常在线主机（离线告警）"),
                            isOn: remoteBinding(\.alwaysOn)
                        )
                        HairlineDivider()
                        HStack(spacing: 10) {
                            Text(l.t("Relay URL", "中继地址"))
                                .frame(width: 82, alignment: .leading)
                            TextField(RemoteConfig.defaultRelayURL, text: $relayURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                            Button(l.t("Save", "保存")) {
                                var next = appState.config
                                let trimmed = relayURL.trimmingCharacters(in: .whitespacesAndNewlines)
                                next.remote.relayURL = trimmed.isEmpty ? RemoteConfig.defaultRelayURL : trimmed
                                appState.saveConfig(next)
                            }
                            .buttonStyle(VercelButtonStyle())
                            .disabled(!hasUnsavedRelayURL)
                        }
                        .frame(height: 38)
                    }
                }

                pairingCard

                if let status = appState.remoteStatusMessage, !status.isEmpty {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(t.dim)
                        .lineLimit(2)
                }
            }
        }
        .scrollIndicators(.never)
        .onAppear {
            relayURL = appState.config.remote.relayURL
            Task { await appState.refreshRemoteState() }
        }
        .onChange(of: appState.config.remote.relayURL) { _, newValue in
            if relayURL != newValue { relayURL = newValue }
        }
    }

    private var pairingCard: some View {
        VercelCard(padding: EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if let remote = appState.remoteStatus, remote.paired {
                        Label(l.t("Paired", "已配对"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        if let deviceId = remote.deviceId {
                            Text(String(deviceId.prefix(8)))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(t.dim)
                        }
                        Spacer()
                        Button(l.t("Show QR", "显示二维码")) {
                            Task { await appState.mintRemotePairingQR() }
                        }
                        .buttonStyle(VercelButtonStyle())
                        .disabled(appState.isRemoteBusy)
                        Button(l.t("Unpair", "解除配对")) {
                            Task { await appState.unpairRemoteVault() }
                        }
                        .buttonStyle(VercelButtonStyle(variant: .destructive))
                        .disabled(appState.isRemoteBusy)
                    } else {
                        Label(l.t("Not paired", "未配对"), systemImage: "link.badge.plus")
                            .foregroundStyle(t.dim)
                        Spacer()
                        Button(l.t("Create Vault", "创建 Vault")) {
                            let target = relayURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            Task {
                                await appState.createRemoteVault(
                                    relayURL: target.isEmpty ? appState.config.remote.relayURL : target
                                )
                            }
                        }
                        .buttonStyle(VercelButtonStyle(variant: .primary))
                        .disabled(appState.isRemoteBusy)
                    }
                }

                if appState.remoteStatus?.paired != true {
                    HStack(spacing: 8) {
                        TextField(l.t("Paste diskhound://pair?… URI", "粘贴 diskhound://pair?… 配对链接"), text: $joinURI)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                        Button(l.t("Join", "加入")) {
                            let uri = joinURI
                            Task {
                                await appState.joinRemoteVault(uri: uri)
                                if appState.remoteStatus?.paired == true { joinURI = "" }
                            }
                        }
                        .buttonStyle(VercelButtonStyle())
                        .disabled(appState.isRemoteBusy || joinURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if let uri = appState.remotePairingURI, let qrImage = Self.makeQRImage(for: uri) {
                    HairlineDivider()
                    HStack(alignment: .top, spacing: 12) {
                        Image(nsImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 108, height: 108)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(l.t("Scan with Diskhound iOS or copy URI:", "使用 Diskhound iOS 扫码或复制链接："))
                                .font(.system(size: 11, weight: .medium))
                            Text(uri)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(t.dim)
                                .lineLimit(3)
                                .truncationMode(.middle)
                            Button(copiedHint ? l.t("Copied", "已复制") : l.t("Copy URI", "复制链接")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(uri, forType: .string)
                                copiedHint = true
                                Task {
                                    try? await Task.sleep(for: .seconds(2))
                                    copiedHint = false
                                }
                            }
                            .buttonStyle(VercelButtonStyle())
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            VercelToggle(isOn: isOn)
        }
        .frame(height: 36)
    }

    private func remoteBinding<Value>(_ key: WritableKeyPath<RemoteConfig, Value>) -> Binding<Value> {
        Binding(
            get: { appState.config.remote[keyPath: key] },
            set: { value in
                var next = appState.config
                next.remote[keyPath: key] = value
                appState.saveConfig(next)
            }
        )
    }

    private static func makeQRImage(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 108, height: 108))
    }
}
