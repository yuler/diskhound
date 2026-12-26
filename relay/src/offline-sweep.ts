import type { PushDispatcher, RealtimeHub, RelayStore } from "./types";

export interface OfflineSweepOptions {
  store: RelayStore;
  hub: RealtimeHub;
  pushDispatcher: PushDispatcher;
  offlineThresholdMs?: number;
  now?: Date;
}

export interface OfflineSweepResult {
  checked: number;
  alertedHostIds: string[];
}

/**
 * Checks opt-in `always_on = true` hosts that have missed heartbeats past the threshold
 * (default 15 minutes) and dispatches a `host_offline` push alert once per offline episode.
 */
export async function runOfflineSweep(options: OfflineSweepOptions): Promise<OfflineSweepResult> {
  const thresholdMs = options.offlineThresholdMs ?? 15 * 60 * 1000;
  const now = options.now ?? new Date();
  const nowIso = now.toISOString();
  const cutoffIso = new Date(now.getTime() - thresholdMs).toISOString();

  const candidates = await options.store.findStaleAlwaysOnHosts(cutoffIso);
  const alertedHostIds: string[] = [];

  for (const host of candidates) {
    const online = await options.hub.isDeviceOnline(host.vaultId, host.deviceId);
    if (online) {
      continue;
    }

    const pushTokens = await options.store.listVaultPushTokens(host.vaultId);
    for (const token of pushTokens) {
      try {
        await options.pushDispatcher.send({
          apnsToken: token.apnsToken,
          apnsEnv: token.apnsEnv,
          interruptionLevel: "active",
          collapseId: `offline-${host.deviceId}`,
          fallbackAlert: {
            title: "Diskhound Host Offline",
            body: `An always-on host has not reported in over ${Math.round(thresholdMs / 60000)} minutes.`,
            eventType: "host_offline",
            deviceId: host.deviceId,
          },
        });
      } catch {
        // Best-effort alert delivery; continue alerting remaining tokens/hosts.
      }
    }

    await options.store.markHostOfflineAlerted(host.deviceId, nowIso);
    alertedHostIds.push(host.deviceId);
  }

  return {
    checked: candidates.length,
    alertedHostIds,
  };
}
