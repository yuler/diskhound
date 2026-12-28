import { mkdirSync } from "node:fs";
import { dirname } from "node:path";
import type { ServerWebSocket } from "bun";
import {
  DirectApnsDispatcher,
  NoopPushDispatcher,
  OfficialGatewayPushDispatcher,
} from "./apns";
import { createApp } from "./app";
import type { RateLimiterOptions } from "./app";
import { hashToken } from "./crypto";
import { MemoryVaultHub } from "./memory-hub";
import type { WSConnectionMeta } from "./memory-hub";
import { runOfflineSweep } from "./offline-sweep";
import { SqliteRelayStore } from "./sqlite-store";
import type { PushDispatcher } from "./types";

export interface BunServerOptions {
  port?: number;
  hostname?: string;
  dbPath?: string;
  accessToken?: string;
  pushDispatcher?: PushDispatcher;
  pushGatewayRateLimit?: RateLimiterOptions;
  offlineSweepIntervalMs?: number;
  offlineThresholdMs?: number;
}

export interface RunningBunRelay {
  port: number;
  url: string;
  wsUrl: string;
  store: SqliteRelayStore;
  hub: MemoryVaultHub;
  stop: () => void;
}

function buildPushDispatcherFromEnv(): PushDispatcher {
  const keyId = process.env.APNS_KEY_ID;
  const teamId = process.env.APNS_TEAM_ID;
  const privateKeyPem = process.env.APNS_KEY_P8;
  const bundleId = process.env.APNS_BUNDLE_ID ?? "dev.yuler.diskhound.ios";
  if (keyId && teamId && privateKeyPem) {
    return new DirectApnsDispatcher({ keyId, teamId, bundleId, privateKeyPem });
  }
  const gatewayUrl = process.env.PUSH_GATEWAY_URL;
  if (gatewayUrl) {
    return new OfficialGatewayPushDispatcher({
      gatewayUrl,
      gatewayToken: process.env.PUSH_GATEWAY_TOKEN || undefined,
    });
  }
  return new NoopPushDispatcher();
}

function parsePositiveIntEnv(value: string | undefined): number | undefined {
  if (!value) {
    return undefined;
  }
  const parsed = Number(value);
  return Number.isFinite(parsed) && parsed >= 0 ? Math.trunc(parsed) : undefined;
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

export function startBunServer(options: BunServerOptions = {}): RunningBunRelay {
  const dbPath =
    options.dbPath ?? process.env.DATABASE_PATH ?? process.env.SQLITE_PATH ?? ":memory:";
  if (dbPath !== ":memory:") {
    mkdirSync(dirname(dbPath), { recursive: true });
  }
  const store = new SqliteRelayStore(dbPath);
  const hub = new MemoryVaultHub();
  const pushDispatcher = options.pushDispatcher ?? buildPushDispatcherFromEnv();
  const app = createApp({
    store,
    hub,
    pushDispatcher,
    accessToken: options.accessToken ?? process.env.RELAY_ACCESS_TOKEN,
    pushGatewayRateLimit: options.pushGatewayRateLimit,
  });

  const server = Bun.serve<WSConnectionMeta>({
    port: options.port ?? Number(process.env.PORT ?? "8787"),
    hostname: options.hostname ?? process.env.HOST ?? "0.0.0.0",
    async fetch(req, srv) {
      const url = new URL(req.url);
      if (url.pathname === "/v1/ws") {
        const token = extractWsToken(req);
        if (!token) {
          return new Response(JSON.stringify({ error: "UNAUTHORIZED" }), {
            status: 401,
            headers: { "content-type": "application/json" },
          });
        }
        const tokenHash = await hashToken(token);
        const device = await store.getDeviceByTokenHash(tokenHash);
        if (!device) {
          return new Response(JSON.stringify({ error: "UNAUTHORIZED" }), {
            status: 401,
            headers: { "content-type": "application/json" },
          });
        }

        const upgraded = srv.upgrade(req, {
          data: {
            vaultId: device.vaultId,
            deviceId: device.deviceId,
            role: device.role,
          },
        });
        if (upgraded) {
          return undefined;
        }
        return new Response("WebSocket upgrade failed", { status: 400 });
      }
      return app.fetch(req);
    },
    websocket: {
      open(ws: ServerWebSocket<WSConnectionMeta>) {
        void hub.register(ws.data, ws, store);
      },
      message(ws: ServerWebSocket<WSConnectionMeta>, message: string | Buffer) {
        const text = typeof message === "string" ? message : message.toString("utf8");
        void hub.handleMessage(ws.data, ws, text, store);
      },
      close(ws: ServerWebSocket<WSConnectionMeta>) {
        void hub.unregister(ws.data, ws, store);
      },
    },
  });

  const sweepIntervalMs =
    options.offlineSweepIntervalMs ??
    parsePositiveIntEnv(process.env.OFFLINE_SWEEP_INTERVAL_MS) ??
    5 * 60 * 1000;
  const offlineThresholdMs = options.offlineThresholdMs ?? 15 * 60 * 1000;
  let sweepTimer: ReturnType<typeof setInterval> | null = null;
  if (sweepIntervalMs > 0) {
    sweepTimer = setInterval(() => {
      void runOfflineSweep({
        store,
        hub,
        pushDispatcher,
        offlineThresholdMs,
      });
    }, sweepIntervalMs);
  }

  const boundPort = server.port ?? options.port ?? 8787;
  const rawHost = server.hostname ?? "127.0.0.1";
  const hostForUrl = rawHost === "0.0.0.0" ? "127.0.0.1" : rawHost;

  return {
    port: boundPort,
    url: `http://${hostForUrl}:${boundPort}`,
    wsUrl: `ws://${hostForUrl}:${boundPort}/v1/ws`,
    store,
    hub,
    stop: () => {
      if (sweepTimer) {
        clearInterval(sweepTimer);
        sweepTimer = null;
      }
      server.stop(true);
      store.close();
    },
  };
}

if (import.meta.main) {
  const running = startBunServer({
    dbPath: process.env.DATABASE_PATH ?? process.env.SQLITE_PATH ?? "./data/diskhound-relay.db",
  });
  console.log(`Diskhound relay listening on ${running.url}`);
}
