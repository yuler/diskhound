import type {
  CFWebSocket,
  CFWebSocketPairConstructor,
  D1Database,
  DurableObjectNamespace,
  DurableObjectState,
} from "./cf-types";
import { D1RelayStore } from "./d1-store";
import type { DeviceRole, RealtimeHub, RelayWSFrame } from "./types";

interface SocketAttachment {
  vaultId: string;
  deviceId: string;
  role: DeviceRole;
}

export interface VaultHubDOEnv {
  DB: D1Database;
}

/**
 * Per-vault Cloudflare Durable Object managing hibernatable WebSockets for live
 * host presence, command dispatch, and progress streaming.
 */
export class VaultHubDO {
  private readonly state: DurableObjectState;
  private readonly store: D1RelayStore;

  constructor(state: DurableObjectState, env: VaultHubDOEnv) {
    this.state = state;
    this.store = new D1RelayStore(env.DB);
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);

    if (url.pathname === "/ws") {
      const vaultId = request.headers.get("x-vault-id");
      const deviceId = request.headers.get("x-device-id");
      const role = request.headers.get("x-device-role") as DeviceRole | null;
      if (!vaultId || !deviceId || (role !== "host" && role !== "client")) {
        return new Response("Missing device headers", { status: 400 });
      }

      const WebSocketPairCtor = (
        globalThis as unknown as { WebSocketPair: CFWebSocketPairConstructor }
      ).WebSocketPair;
      const pair = new WebSocketPairCtor();
      const client = pair[0];
      const server = pair[1];

      const existingHostSockets =
        role === "host" ? this.state.getWebSockets(`device:${deviceId}`) : [];

      const attachment: SocketAttachment = { vaultId, deviceId, role };
      server.serializeAttachment(attachment);
      this.state.acceptWebSocket(server, [`role:${role}`, `device:${deviceId}`]);

      const now = new Date().toISOString();
      await this.store.touchDeviceLastSeen(deviceId, now);

      if (role === "host" && existingHostSockets.length === 0) {
        this.broadcastToClientsLocal({
          type: "presence.changed",
          deviceId,
          online: true,
          lastSeen: now,
        });
      }

      return new Response(null, {
        status: 101,
        webSocket: client,
      } as ResponseInit & { webSocket: CFWebSocket });
    }

    if (url.pathname === "/online" && request.method === "GET") {
      const ids = new Set<string>();
      for (const ws of this.state.getWebSockets()) {
        const meta = ws.deserializeAttachment() as SocketAttachment | null;
        if (meta?.deviceId) {
          ids.add(meta.deviceId);
        }
      }
      return Response.json({ onlineDeviceIds: Array.from(ids) });
    }

    if (url.pathname === "/send" && request.method === "POST") {
      const body = (await request.json()) as { deviceId: string; frame: RelayWSFrame };
      const sockets = this.state.getWebSockets(`device:${body.deviceId}`);
      let delivered = false;
      const payload = JSON.stringify(body.frame);
      for (const ws of sockets) {
        try {
          ws.send(payload);
          delivered = true;
        } catch {
          // Socket may be closing; ignore.
        }
      }
      return Response.json({ delivered });
    }

    if (url.pathname === "/broadcast-clients" && request.method === "POST") {
      const body = (await request.json()) as { frame: RelayWSFrame };
      this.broadcastToClientsLocal(body.frame);
      return Response.json({ ok: true });
    }

    if (url.pathname === "/disconnect" && request.method === "POST") {
      const body = (await request.json()) as { deviceId: string };
      for (const ws of this.state.getWebSockets(`device:${body.deviceId}`)) {
        try {
          ws.close(4001, "Device revoked");
        } catch {
          // Ignore close errors.
        }
      }
      return Response.json({ ok: true });
    }

    return new Response("Not Found", { status: 404 });
  }

  async webSocketMessage(ws: CFWebSocket, message: string | ArrayBuffer): Promise<void> {
    const meta = ws.deserializeAttachment() as SocketAttachment | null;
    if (!meta) {
      return;
    }

    const text =
      typeof message === "string" ? message : new TextDecoder().decode(new Uint8Array(message));
    let frame: RelayWSFrame;
    try {
      frame = JSON.parse(text) as RelayWSFrame;
    } catch {
      return;
    }

    const now = new Date().toISOString();

    if (frame.type === "ping") {
      await this.store.touchDeviceLastSeen(meta.deviceId, now);
      ws.send(JSON.stringify({ type: "pong", timestamp: now } satisfies RelayWSFrame));
      return;
    }

    if (frame.type === "pong") {
      await this.store.touchDeviceLastSeen(meta.deviceId, now);
      return;
    }

    if (meta.role !== "host") {
      return;
    }

    if (frame.type === "command.ack") {
      const updated = await this.store.updateCommandStatus({
        vaultId: meta.vaultId,
        targetDeviceId: meta.deviceId,
        commandId: frame.commandId,
        status: "running",
        now,
      });
      if (!updated) {
        return;
      }
      this.broadcastToClientsLocal({
        type: "command.ack",
        commandId: frame.commandId,
        deviceId: meta.deviceId,
        timestamp: frame.timestamp ?? now,
      });
      return;
    }

    if (frame.type === "command.progress") {
      const updated = await this.store.updateCommandStatus({
        vaultId: meta.vaultId,
        targetDeviceId: meta.deviceId,
        commandId: frame.commandId,
        status: "running",
        now,
      });
      if (!updated) {
        return;
      }
      this.broadcastToClientsLocal({
        type: "command.progress",
        commandId: frame.commandId,
        deviceId: meta.deviceId,
        envelope: frame.envelope,
      });
      return;
    }

    if (frame.type === "command.result") {
      const updated = await this.store.updateCommandStatus({
        vaultId: meta.vaultId,
        targetDeviceId: meta.deviceId,
        commandId: frame.commandId,
        status: frame.status,
        resultBlob: JSON.stringify(frame.envelope),
        now,
      });
      if (!updated) {
        return;
      }
      this.broadcastToClientsLocal({
        type: "command.result",
        commandId: frame.commandId,
        deviceId: meta.deviceId,
        status: frame.status,
        envelope: frame.envelope,
      });
    }
  }

  async webSocketClose(ws: CFWebSocket): Promise<void> {
    const meta = ws.deserializeAttachment() as SocketAttachment | null;
    if (!meta || meta.role !== "host") {
      return;
    }
    const remaining = this.state
      .getWebSockets(`device:${meta.deviceId}`)
      .filter((sock) => sock !== ws);
    if (remaining.length === 0) {
      const now = new Date().toISOString();
      await this.store.touchDeviceLastSeen(meta.deviceId, now);
      this.broadcastToClientsLocal({
        type: "presence.changed",
        deviceId: meta.deviceId,
        online: false,
        lastSeen: now,
      });
    }
  }

  private broadcastToClientsLocal(frame: RelayWSFrame): void {
    const payload = JSON.stringify(frame);
    for (const ws of this.state.getWebSockets("role:client")) {
      try {
        ws.send(payload);
      } catch {
        // Ignore dead sockets.
      }
    }
  }
}

/**
 * `RealtimeHub` implementation routing calls to the per-vault `VaultHubDO`.
 */
export class DurableObjectHub implements RealtimeHub {
  private readonly namespace: DurableObjectNamespace;

  constructor(namespace: DurableObjectNamespace) {
    this.namespace = namespace;
  }

  private stubFor(vaultId: string) {
    return this.namespace.get(this.namespace.idFromName(vaultId));
  }

  async getOnlineDeviceIds(vaultId: string): Promise<string[]> {
    const res = await this.stubFor(vaultId).fetch("https://vault-hub/online");
    const data = (await res.json()) as { onlineDeviceIds: string[] };
    return data.onlineDeviceIds;
  }

  async isDeviceOnline(vaultId: string, deviceId: string): Promise<boolean> {
    const online = await this.getOnlineDeviceIds(vaultId);
    return online.includes(deviceId);
  }

  async sendToDevice(vaultId: string, deviceId: string, frame: RelayWSFrame): Promise<boolean> {
    const res = await this.stubFor(vaultId).fetch("https://vault-hub/send", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId, frame }),
    });
    const data = (await res.json()) as { delivered: boolean };
    return data.delivered;
  }

  async broadcastToClients(vaultId: string, frame: RelayWSFrame): Promise<void> {
    await this.stubFor(vaultId).fetch("https://vault-hub/broadcast-clients", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ frame }),
    });
  }

  async disconnectDevice(vaultId: string, deviceId: string): Promise<void> {
    await this.stubFor(vaultId).fetch("https://vault-hub/disconnect", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId }),
    });
  }
}
