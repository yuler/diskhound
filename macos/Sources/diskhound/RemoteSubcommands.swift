import DiskhoundCore
import DiskhoundSync
import Foundation

enum RemoteSubcommands {
    static func runPair(service: WatchdogService, args: [String], json: Bool) async throws {
        let remoteService = RemoteSyncService(
            configStore: service.configStore,
            historyStore: service.historyStore
        )

        if CLIFlags.has(args, "--init") {
            var cfg = service.configStore.loadConfig()
            let relayURL = CLIFlags.string(args, "--relay") ?? cfg.remote.relayURL
            let (creds, _, uri) = try await remoteService.createVault(relayURL: relayURL)
            cfg.remote.relayURL = creds.relayURL
            cfg.remote.enabled = true
            try service.configStore.saveConfig(cfg)

            let vaultId = (try? creds.derivedKeys().vaultId) ?? ""
            if json {
                struct InitResp: Encodable {
                    let vaultId: String
                    let deviceId: String
                    let relayURL: String
                    let pairingURI: String
                }
                CLIJSON.print(InitResp(
                    vaultId: vaultId,
                    deviceId: creds.deviceId,
                    relayURL: creds.relayURL,
                    pairingURI: uri
                ))
                return
            }

            print("Vault created and host paired.")
            print("  Relay URL  : \(creds.relayURL)")
            print("  Device ID  : \(creds.deviceId)")
            print("  Vault ID   : \(vaultId)")
            print("")
            print("Pairing URI (valid for 10 minutes, single-use):")
            print("  \(uri)")
            print("")
            print("Join from iOS Diskhound or another Mac:")
            print("  diskhound pair \"\(uri)\"")
            return
        }

        guard let uri = args.first(where: { !$0.hasPrefix("-") }) else {
            fputs("Usage:\n  diskhound pair --init [--relay <url>]\n  diskhound pair <diskhound://pair?...>\n", stderr)
            exit(1)
        }

        let creds = try await remoteService.joinVault(uri: uri)
        var cfg = service.configStore.loadConfig()
        cfg.remote.relayURL = creds.relayURL
        cfg.remote.enabled = true
        try service.configStore.saveConfig(cfg)

        let vaultId = (try? creds.derivedKeys().vaultId) ?? ""
        if json {
            struct JoinResp: Encodable {
                let vaultId: String
                let deviceId: String
                let relayURL: String
                let enabled: Bool
            }
            CLIJSON.print(JoinResp(
                vaultId: vaultId,
                deviceId: creds.deviceId,
                relayURL: creds.relayURL,
                enabled: cfg.remote.enabled
            ))
            return
        }

        print("Joined remote vault successfully.")
        print("  Relay URL  : \(creds.relayURL)")
        print("  Device ID  : \(creds.deviceId)")
        print("  Vault ID   : \(vaultId)")
        print("  Remote Sync: enabled")
    }

    static func runRemote(service: WatchdogService, args: [String], json: Bool) async throws {
        let sub = args.first ?? "status"
        let rest = Array(args.dropFirst())
        let remoteService = RemoteSyncService(
            configStore: service.configStore,
            historyStore: service.historyStore
        )

        switch sub {
        case "status":
            let cfg = service.configStore.loadConfig()
            let creds = await remoteService.currentCredentials()
            let vaultId = creds.flatMap { try? $0.derivedKeys().vaultId }
            if json {
                struct RemoteStatusResp: Encodable {
                    let enabled: Bool
                    let remoteControl: Bool
                    let alwaysOn: Bool
                    let relayURL: String
                    let paired: Bool
                    let deviceId: String?
                    let vaultId: String?
                }
                CLIJSON.print(RemoteStatusResp(
                    enabled: cfg.remote.enabled,
                    remoteControl: cfg.remote.remoteControl,
                    alwaysOn: cfg.remote.alwaysOn,
                    relayURL: creds?.relayURL ?? cfg.remote.relayURL,
                    paired: creds != nil,
                    deviceId: creds?.deviceId,
                    vaultId: vaultId
                ))
                return
            }

            print("Remote Sync Status:")
            print("  Enabled        : \(cfg.remote.enabled ? "yes" : "no")")
            print("  Remote Control : \(cfg.remote.remoteControl ? "yes" : "no")")
            print("  Always-On Host : \(cfg.remote.alwaysOn ? "yes" : "no")")
            print("  Relay URL      : \(creds?.relayURL ?? cfg.remote.relayURL)")
            print("  Paired         : \(creds != nil ? "yes" : "no")")
            if let deviceId = creds?.deviceId {
                print("  Device ID      : \(deviceId)")
            }
            if let vaultId {
                print("  Vault ID       : \(vaultId)")
            }

        case "enable", "disable":
            let enable = (sub == "enable")
            var cfg = service.configStore.loadConfig()
            cfg.remote.enabled = enable
            try service.configStore.saveConfig(cfg)
            if json {
                struct ToggleResp: Encodable { let enabled: Bool }
                CLIJSON.print(ToggleResp(enabled: enable))
            } else {
                print("Remote sync \(enable ? "enabled" : "disabled").")
            }

        case "revoke":
            guard let targetDeviceId = rest.first, !targetDeviceId.hasPrefix("-") else {
                fputs("Usage: diskhound remote revoke <device-id>\n", stderr)
                exit(1)
            }
            try await remoteService.revokeDevice(deviceId: targetDeviceId)
            if json {
                struct RevokeResp: Encodable { let revoked: Bool; let deviceId: String }
                CLIJSON.print(RevokeResp(revoked: true, deviceId: targetDeviceId))
            } else {
                print("Revoked device: \(targetDeviceId)")
            }

        default:
            fputs("Unknown remote subcommand: \(sub)\nUsage: diskhound remote [status | enable | disable | revoke <device-id>]\n", stderr)
            exit(1)
        }
    }
}
