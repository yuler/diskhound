import DiskhoundCore
import Foundation

extension AppState {
    func refreshRemoteState() async {
        if let status = try? await cli.runJSON(["remote", "status", "--json"], as: RemoteStatusResponse.self) {
            remoteStatus = status
        }
    }

    func createRemoteVault(relayURL: String) async {
        isRemoteBusy = true
        defer { isRemoteBusy = false }
        do {
            var args = ["pair", "--init", "--json"]
            let trimmed = relayURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                args.append(contentsOf: ["--relay-url", trimmed])
            }
            let resp = try await cli.runJSON(args, as: PairInitResponse.self)
            remotePairingURI = resp.pairingURI
            await reloadFromDisk()
            await notifyDaemonReload()
            remoteStatusMessage = l10n.t("Vault created. Scan QR from iOS.", "Vault 已创建，请用 iOS 扫码配对。")
        } catch {
            remoteStatusMessage = error.localizedDescription
        }
    }

    func mintRemotePairingQR() async {
        isRemoteBusy = true
        defer { isRemoteBusy = false }
        do {
            let resp = try await cli.runJSON(["remote", "pair-uri", "--json"], as: RemotePairURIResponse.self)
            remotePairingURI = resp.pairingURI
            remoteStatusMessage = l10n.t("Pairing URI ready (valid 10m).", "配对二维码已生成（10 分钟内有效）。")
        } catch {
            remoteStatusMessage = error.localizedDescription
        }
    }

    func joinRemoteVault(uri: String) async {
        isRemoteBusy = true
        defer { isRemoteBusy = false }
        do {
            _ = try await cli.runJSON(["pair", uri, "--json"], as: PairJoinResponse.self)
            remotePairingURI = nil
            await reloadFromDisk()
            await notifyDaemonReload()
            remoteStatusMessage = l10n.t("Joined remote vault.", "已加入远程 Vault。")
        } catch {
            remoteStatusMessage = error.localizedDescription
        }
    }

    func unpairRemoteVault() async {
        isRemoteBusy = true
        defer { isRemoteBusy = false }
        do {
            _ = try await cli.runJSON(["remote", "unpair", "--json"], as: RemoteUnpairResponse.self)
            remotePairingURI = nil
            await reloadFromDisk()
            await notifyDaemonReload()
            remoteStatusMessage = l10n.t("Device unpaired.", "已解除配对。")
        } catch {
            remoteStatusMessage = error.localizedDescription
        }
    }
}
