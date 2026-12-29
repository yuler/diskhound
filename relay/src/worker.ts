import { DirectApnsDispatcher, NoopPushDispatcher } from "./apns";
import { createApp } from "./app";
import type {
  D1Database,
  DurableObjectNamespace,
  ExecutionContext,
  ScheduledController,
} from "./cf-types";
import { hashToken } from "./crypto";
import { D1RelayStore } from "./d1-store";
import { runOfflineSweep } from "./offline-sweep";
import { SlidingWindowRateLimiter } from "./push-gateway";
import type { PushDispatcher } from "./types";
import { DurableObjectHub, VaultHubDO } from "./vault-do";

export { VaultHubDO };

export interface WorkerEnv {
  DB: D1Database;
  VAULT_HUB: DurableObjectNamespace;
  RELAY_ACCESS_TOKEN?: string;
  APNS_BUNDLE_ID?: string;
  APNS_KEY_ID?: string;
  APNS_TEAM_ID?: string;
  APNS_KEY_P8?: string;
}

const workerVaultCreateRateLimiter = new SlidingWindowRateLimiter({
  maxRequests: 5,
  windowMs: 10 * 60_000,
});

const workerDeviceJoinRateLimiter = new SlidingWindowRateLimiter({
  maxRequests: 15,
  windowMs: 10 * 60_000,
});

const workerPushGatewayRateLimiter = new SlidingWindowRateLimiter({
  maxRequests: 60,
  windowMs: 60_000,
});

let cachedPushDispatcherKey: string | null = null;
let cachedPushDispatcher: PushDispatcher | null = null;

function buildPushDispatcher(env: WorkerEnv): PushDispatcher {
  if (env.APNS_KEY_ID && env.APNS_TEAM_ID && env.APNS_KEY_P8) {
    const bundleId = env.APNS_BUNDLE_ID ?? "dev.yuler.diskhound.ios";
    const cacheKey = `${env.APNS_KEY_ID}|${env.APNS_TEAM_ID}|${bundleId}|${env.APNS_KEY_P8}`;
    if (cachedPushDispatcher && cachedPushDispatcherKey === cacheKey) {
      return cachedPushDispatcher;
    }
    cachedPushDispatcher = new DirectApnsDispatcher({
      keyId: env.APNS_KEY_ID,
      teamId: env.APNS_TEAM_ID,
      bundleId,
      privateKeyPem: env.APNS_KEY_P8,
    });
    cachedPushDispatcherKey = cacheKey;
    return cachedPushDispatcher;
  }
  return new NoopPushDispatcher();
}

function extractWsToken(req: Request): string | null {
  const auth = req.headers.get("authorization");
  if (auth) {
    const match = /^Bearer\s+(.+)$/i.exec(auth.trim());
    if (match) {
      return match[1].trim();
    }
  }
  const url = new URL(req.url);
  return url.searchParams.get("token");
}

export default {
  async fetch(request: Request, env: WorkerEnv, _ctx: ExecutionContext): Promise<Response> {
    const store = new D1RelayStore(env.DB);
    const hub = new DurableObjectHub(env.VAULT_HUB);
    const url = new URL(request.url);

    if (url.pathname === "/v1/ws") {
      const token = extractWsToken(request);
      if (!token) {
        return Response.json({ error: "UNAUTHORIZED" }, { status: 401 });
      }
      const device = await store.getDeviceByTokenHash(await hashToken(token));
      if (!device) {
        return Response.json({ error: "UNAUTHORIZED" }, { status: 401 });
      }

      const headers = new Headers(request.headers);
      headers.set("x-vault-id", device.vaultId);
      headers.set("x-device-id", device.deviceId);
      headers.set("x-device-role", device.role);

      const stub = env.VAULT_HUB.get(env.VAULT_HUB.idFromName(device.vaultId));
      return stub.fetch(new Request("https://vault-hub/ws", { headers }));
    }

    const app = createApp({
      store,
      hub,
      pushDispatcher: buildPushDispatcher(env),
      accessToken: env.RELAY_ACCESS_TOKEN,
      vaultCreateRateLimiter: workerVaultCreateRateLimiter,
      deviceJoinRateLimiter: workerDeviceJoinRateLimiter,
      pushGatewayRateLimiter: workerPushGatewayRateLimiter,
    });
    return app.fetch(request);
  },

  async scheduled(
    _controller: ScheduledController,
    env: WorkerEnv,
    ctx: ExecutionContext
  ): Promise<void> {
    const store = new D1RelayStore(env.DB);
    const hub = new DurableObjectHub(env.VAULT_HUB);
    const pushDispatcher = buildPushDispatcher(env);

    ctx.waitUntil(
      runOfflineSweep({
        store,
        hub,
        pushDispatcher,
      })
    );
  },
};
