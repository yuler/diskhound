import type { DeviceRole, RealtimeHub, RelayStore, RelayWSFrame } from "./types";

export interface SocketLike {
  send(data: string): void;
  close(code?: number, reason?: string): void;
}

export interface WSConnectionMeta {
  vaultId: string;
  deviceId: string;
  role: DeviceRole;
}

interface VaultBucket {
  hosts: Map<string, Set<SocketLike>>;
  clients: Map<string, Set<SocketLike>>;
}

/**
 * In-memory per-vault WebSocket hub for the Bun self-hosted runtime.
 */
export class MemoryVaultHub implements RealtimeHub {
  private readonly vaults = new Map<string, VaultBucket>();

  private getOrCreateVault(vaultId: string): VaultBucket {
    let bucket = this.vaults.get(vaultId);
    if (!bucket) {
      bucket = { hosts: new Map(), clients: new Map() };
      this.vaults.set(vaultId, bucket);
    }
    return bucket;
  }

  private getRoleMap(bucket: VaultBucket, role: DeviceRole): Map<string, Set<SocketLike>> {
    return role === "host" ? bucket.hosts : bucket.clients;
  }

  async register(meta: WSConnectionMeta, socket: SocketLike, store: RelayStore): Promise<void> {
    const bucket = this.getOrCreateVault(meta.vaultId);
    const map = this.getRoleMap(bucket, meta.role);
    let set = map.get(meta.deviceId);
    const wasOffline = !set || set.size === 0;
    if (!set) {
      set = new Set();
      map.set(meta.deviceId, set);
    }
    set.add(socket);

    const now = new Date().toISOString();
    await store.touchDeviceLastSeen(meta.deviceId, now);

    if (meta.role === "host" && wasOffline) {
      await this.broadcastToClients(meta.vaultId, {
        type: "presence.changed",
        deviceId: meta.deviceId,
        online: true,
        lastSeen: now,
      });
    }
  }

  async unregister(meta: WSConnectionMeta, socket: SocketLike, store: RelayStore): Promise<void> {
    const bucket = this.vaults.get(meta.vaultId);
    if (!bucket) {
      return;
    }
    const map = this.getRoleMap(bucket, meta.role);
    const set = map.get(meta.deviceId);
    if (!set) {
      return;
    }
    set.delete(socket);
    if (set.size === 0) {
      map.delete(meta.deviceId);
      if (bucket.hosts.size === 0 && bucket.clients.size === 0) {
        this.vaults.delete(meta.vaultId);
      }
      if (meta.role === "host") {
        const now = new Date().toISOString();
        await store.touchDeviceLastSeen(meta.deviceId, now);
        await this.broadcastToClients(meta.vaultId, {
          type: "presence.changed",
          deviceId: meta.deviceId,
          online: false,
          lastSeen: now,
        });
      }
    }
  }

  async handleMessage(
    meta: WSConnectionMeta,
    socket: SocketLike,
    rawText: string,
    store: RelayStore
  ): Promise<void> {
    let frame: RelayWSFrame;
    try {
      frame = JSON.parse(rawText) as RelayWSFrame;
    } catch {
      return;
    }
    if (!frame || typeof frame !== "object" || typeof frame.type !== "string") {
      return;
    }

    const now = new Date().toISOString();

    if (frame.type === "ping") {
      await store.touchDeviceLastSeen(meta.deviceId, now);
      this.safeSend(socket, { type: "pong", timestamp: now });
      return;
    }

    if (frame.type === "pong") {
      await store.touchDeviceLastSeen(meta.deviceId, now);
      return;
    }

    if (meta.role !== "host") {
      return;
    }

    if (frame.type === "command.ack") {
      const updated = await store.updateCommandStatus({
        vaultId: meta.vaultId,
        targetDeviceId: meta.deviceId,
        commandId: frame.commandId,
        status: "running",
        now,
      });
      if (!updated) {
        return;
      }
      await this.broadcastToClients(meta.vaultId, {
        type: "command.ack",
        commandId: frame.commandId,
        deviceId: meta.deviceId,
        timestamp: frame.timestamp ?? now,
      });
      return;
    }

    if (frame.type === "command.progress") {
      const updated = await store.updateCommandStatus({
        vaultId: meta.vaultId,
        targetDeviceId: meta.deviceId,
        commandId: frame.commandId,
        status: "running",
        now,
      });
      if (!updated) {
        return;
      }
      await this.broadcastToClients(meta.vaultId, {
        type: "command.progress",
        commandId: frame.commandId,
        deviceId: meta.deviceId,
        envelope: frame.envelope,
      });
      return;
    }

    if (frame.type === "command.result") {
      const updated = await store.updateCommandStatus({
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
      await this.broadcastToClients(meta.vaultId, {
        type: "command.result",
        commandId: frame.commandId,
        deviceId: meta.deviceId,
        status: frame.status,
        envelope: frame.envelope,
      });
    }
  }

  async isDeviceOnline(vaultId: string, deviceId: string): Promise<boolean> {
    const bucket = this.vaults.get(vaultId);
    if (!bucket) {
      return false;
    }
    const hostSockets = bucket.hosts.get(deviceId);
    if (hostSockets && hostSockets.size > 0) {
      return true;
    }
    const clientSockets = bucket.clients.get(deviceId);
    return Boolean(clientSockets && clientSockets.size > 0);
  }

  async getOnlineDeviceIds(vaultId: string): Promise<string[]> {
    const bucket = this.vaults.get(vaultId);
    if (!bucket) {
      return [];
    }
    const ids: string[] = [];
    for (const [deviceId, sockets] of bucket.hosts) {
      if (sockets.size > 0) {
        ids.push(deviceId);
      }
    }
    for (const [deviceId, sockets] of bucket.clients) {
      if (sockets.size > 0) {
        ids.push(deviceId);
      }
    }
    return ids;
  }

  async sendToDevice(vaultId: string, deviceId: string, frame: RelayWSFrame): Promise<boolean> {
    const bucket = this.vaults.get(vaultId);
    if (!bucket) {
      return false;
    }
    const sockets = bucket.hosts.get(deviceId) ?? bucket.clients.get(deviceId);
    if (!sockets || sockets.size === 0) {
      return false;
    }
    let delivered = false;
    for (const sock of sockets) {
      if (this.safeSend(sock, frame)) {
        delivered = true;
      }
    }
    return delivered;
  }

  async broadcastToClients(vaultId: string, frame: RelayWSFrame): Promise<void> {
    const bucket = this.vaults.get(vaultId);
    if (!bucket) {
      return;
    }
    for (const sockets of bucket.clients.values()) {
      for (const sock of sockets) {
        this.safeSend(sock, frame);
      }
    }
  }

  async disconnectDevice(vaultId: string, deviceId: string): Promise<void> {
    const bucket = this.vaults.get(vaultId);
    if (!bucket) {
      return;
    }
    for (const map of [bucket.hosts, bucket.clients]) {
      const sockets = map.get(deviceId);
      if (!sockets) {
        continue;
      }
      for (const sock of sockets) {
        try {
          sock.close(4001, "Device revoked");
        } catch {
          // Ignore close errors on already-closed sockets.
        }
      }
      map.delete(deviceId);
    }
  }

  private safeSend(socket: SocketLike, frame: RelayWSFrame): boolean {
    try {
      socket.send(JSON.stringify(frame));
      return true;
    } catch {
      return false;
    }
  }
}
