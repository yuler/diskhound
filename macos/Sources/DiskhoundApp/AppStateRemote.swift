import DiskhoundCore
import DiskhoundSync
import Foundation

extension AppState {
    func refreshRemoteState() async {
        guard let remoteSyncService else { return }
        remoteCredentials = await remoteSyncService.currentCredentials()
        await syncRemoteLifecycle()
    }

    func syncRemoteLifecycle() async {
        guard let remoteSyncService else { return }
        if config.remote.enabled, await remoteSyncService.currentCredentials() != nil {
            await remoteSyncService.startWebSocket()
        } else {
            await remoteSyncService.stopWebSocket()
        }
    }

    func syncRemoteAfterTick(result: WatchdogTickResult) async {
        guard config.remote.enabled,
              let remoteSyncService,
              await remoteSyncService.currentCredentials() != nil else {
            return
        }

        do {
            try await remoteSyncService.uploadHeartbeat(
                snapshot: result.snapshot,
                level: result.level,
                deltas: result.directoryDeltas,
                includeBundle: result.didScanDirectories
            )
        } catch {
            // Best-effort background telemetry upload.
        }

        if result.alertDecision.shouldFire {
            let sev: EventSeverity = result.alertDecision.level == .critical
                ? .critical
                : (result.alertDecision.level == .warning ? .warning : .info)
            let interruption = result.alertDecision.level == .critical ? "time-sensitive" : "active"
            let title = result.alertDecision.isRecovery
                ? "Disk headroom recovered"
                : "Disk headroom \(result.alertDecision.level.rawValue)"
            let body = "\(ByteFormatting.human(result.snapshot.hardAvailableBytes)) hard-available on \(result.snapshot.volumePath)"
            let event = DiskhoundEvent(
                timestamp: result.snapshot.timestamp,
                type: .alert,
                severity: sev,
                title: title,
                summary: body
            )
            try? await remoteSyncService.publishEvent(
                event: event,
                pushTitle: title,
                pushBody: body,
                interruptionLevel: interruption
            )
        }

        if let spike = result.spikeEvent {
            try? await remoteSyncService.publishEvent(
                event: spike,
                pushTitle: spike.title,
                pushBody: spike.summary,
                interruptionLevel: "active"
            )
        }
    }

    func createRemoteVault(relayURL: String) async {
        guard let remoteSyncService else { return }
        isRemoteBusy = true
        defer { isRemoteBusy = false }
        do {
            let (creds, _, uri) = try await remoteSyncService.createVault(relayURL: relayURL)
            remoteCredentials = creds
            remotePairingURI = uri
            var next = config
            next.remote.relayURL = creds.relayURL
            next.remote.enabled = true
            saveConfig(next)
            remoteStatusMessage = l10n.t("Vault created. Scan QR from iOS.", "Vault 已创建，请用 iOS 扫码配对。")
        } catch {
            remoteStatusMessage = error.localizedDescription
        }
    }

    func mintRemotePairingQR() async {
        guard let remoteSyncService else { return }
        isRemoteBusy = true
        defer { isRemoteBusy = false }
        do {
            let (_, uri) = try await remoteSyncService.mintPairingURI()
            remotePairingURI = uri
            remoteStatusMessage = l10n.t("Pairing URI ready (valid 10m).", "配对二维码已生成（10 分钟内有效）。")
        } catch {
            remoteStatusMessage = error.localizedDescription
        }
    }

    func joinRemoteVault(uri: String) async {
        guard let remoteSyncService else { return }
        isRemoteBusy = true
        defer { isRemoteBusy = false }
        do {
            let creds = try await remoteSyncService.joinVault(uri: uri)
            remoteCredentials = creds
            remotePairingURI = nil
            var next = config
            next.remote.relayURL = creds.relayURL
            next.remote.enabled = true
            saveConfig(next)
            remoteStatusMessage = l10n.t("Joined remote vault.", "已加入远程 Vault。")
        } catch {
            remoteStatusMessage = error.localizedDescription
        }
    }

    func unpairRemoteVault() async {
        guard let remoteSyncService, let creds = remoteCredentials else { return }
        isRemoteBusy = true
        defer { isRemoteBusy = false }
        do {
            try await remoteSyncService.revokeDevice(deviceId: creds.deviceId)
            remoteCredentials = nil
            remotePairingURI = nil
            var next = config
            next.remote.enabled = false
            saveConfig(next)
            remoteStatusMessage = l10n.t("Device unpaired.", "已解除配对。")
        } catch {
            remoteStatusMessage = error.localizedDescription
        }
    }
}
