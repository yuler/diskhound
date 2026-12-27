import { Database } from "bun:sqlite";
import { readFileSync } from "node:fs";
import type {
  ApnsEnv,
  CommandRecord,
  DeviceRecord,
  DeviceRole,
  EventRecord,
  PushTokenRecord,
  RelayStore,
  TelemetryRecord,
} from "./types";

interface DeviceRow {
  device_id: string;
  vault_id: string;
  role: DeviceRole;
  token_hash: string;
  sign_pub: string;
  always_on: number;
  last_seen: string;
  offline_alerted_at: string | null;
  created_at: string;
}

interface TelemetryRow {
  device_id: string;
  vault_id: string;
  snapshot_blob: string;
  bundle_blob: string | null;
  updated_at: string;
}

interface EventRow {
  event_id: string;
  vault_id: string;
  device_id: string;
  event_blob: string;
  created_at: string;
}

interface CommandRow {
  command_id: string;
  vault_id: string;
  target_device_id: string;
  requester_device_id: string;
  cmd_blob: string;
  status: string;
  result_blob: string | null;
  created_at: string;
  expires_at: string;
  updated_at: string;
}

interface PushTokenRow {
  device_id: string;
  vault_id: string;
  apns_token: string;
  apns_env: ApnsEnv;
  updated_at: string;
}

function mapDevice(row: DeviceRow): DeviceRecord {
  return {
    deviceId: row.device_id,
    vaultId: row.vault_id,
    role: row.role,
    tokenHash: row.token_hash,
    signPub: row.sign_pub,
    alwaysOn: row.always_on === 1,
    lastSeen: row.last_seen,
    offlineAlertedAt: row.offline_alerted_at,
    createdAt: row.created_at,
  };
}

function mapTelemetry(row: TelemetryRow): TelemetryRecord {
  return {
    deviceId: row.device_id,
    vaultId: row.vault_id,
    snapshotBlob: row.snapshot_blob,
    bundleBlob: row.bundle_blob,
    updatedAt: row.updated_at,
  };
}

function mapEvent(row: EventRow): EventRecord {
  return {
    eventId: row.event_id,
    vaultId: row.vault_id,
    deviceId: row.device_id,
    eventBlob: row.event_blob,
    createdAt: row.created_at,
  };
}

function mapCommand(row: CommandRow): CommandRecord {
  return {
    commandId: row.command_id,
    vaultId: row.vault_id,
    targetDeviceId: row.target_device_id,
    requesterDeviceId: row.requester_device_id,
    cmdBlob: row.cmd_blob,
    status: row.status,
    resultBlob: row.result_blob,
    createdAt: row.created_at,
    expiresAt: row.expires_at,
    updatedAt: row.updated_at,
  };
}

function mapPushToken(row: PushTokenRow): PushTokenRecord {
  return {
    deviceId: row.device_id,
    vaultId: row.vault_id,
    apnsToken: row.apns_token,
    apnsEnv: row.apns_env,
    updatedAt: row.updated_at,
  };
}

const SCHEMA_SQL = readFileSync(new URL("./schema.sql", import.meta.url), "utf8");

export class SqliteRelayStore implements RelayStore {
  readonly db: Database;

  constructor(path = ":memory:") {
    this.db = new Database(path);
    this.db.exec("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;");
    this.db.exec(SCHEMA_SQL);
  }

  close(): void {
    this.db.close();
  }

  async createVaultWithDevice(input: {
    vaultId: string;
    deviceId: string;
    role: DeviceRole;
    tokenHash: string;
    signPub: string;
    alwaysOn: boolean;
    now: string;
  }): Promise<"created" | "vault_exists" | "device_exists"> {
    const run = this.db.transaction((): "created" | "vault_exists" | "device_exists" => {
      const existingVault = this.db
        .prepare("SELECT vault_id FROM vaults WHERE vault_id = ?")
        .get(input.vaultId) as { vault_id: string } | null;
      if (existingVault) {
        return "vault_exists";
      }
      const existingDevice = this.db
        .prepare("SELECT device_id FROM devices WHERE device_id = ?")
        .get(input.deviceId) as { device_id: string } | null;
      if (existingDevice) {
        return "device_exists";
      }

      this.db
        .prepare("INSERT INTO vaults (vault_id, created_at) VALUES (?, ?)")
        .run(input.vaultId, input.now);

      this.db
        .prepare(
          `INSERT INTO devices (
            device_id, vault_id, role, token_hash, sign_pub, always_on, last_seen, offline_alerted_at, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ?)`
        )
        .run(
          input.deviceId,
          input.vaultId,
          input.role,
          input.tokenHash,
          input.signPub,
          input.alwaysOn ? 1 : 0,
          input.now,
          input.now
        );
      return "created";
    });
    return run();
  }

  async getDeviceByTokenHash(tokenHash: string): Promise<DeviceRecord | null> {
    const row = this.db
      .prepare("SELECT * FROM devices WHERE token_hash = ?")
      .get(tokenHash) as DeviceRow | null;
    return row ? mapDevice(row) : null;
  }

  async getDeviceById(deviceId: string): Promise<DeviceRecord | null> {
    const row = this.db
      .prepare("SELECT * FROM devices WHERE device_id = ?")
      .get(deviceId) as DeviceRow | null;
    return row ? mapDevice(row) : null;
  }

  async listVaultDevices(vaultId: string): Promise<DeviceRecord[]> {
    const rows = this.db
      .prepare("SELECT * FROM devices WHERE vault_id = ? ORDER BY created_at ASC")
      .all(vaultId) as DeviceRow[];
    return rows.map(mapDevice);
  }

  async createJoinToken(input: {
    tokenHash: string;
    vaultId: string;
    createdByDeviceId: string;
    expiresAt: string;
    now: string;
  }): Promise<void> {
    this.db
      .prepare(
        `INSERT INTO join_tokens (token_hash, vault_id, created_by_device_id, expires_at, used_at, created_at)
         VALUES (?, ?, ?, ?, NULL, ?)`
      )
      .run(input.tokenHash, input.vaultId, input.createdByDeviceId, input.expiresAt, input.now);
  }

  async redeemJoinTokenAndCreateDevice(input: {
    joinTokenHash: string;
    vaultId: string;
    deviceId: string;
    role: DeviceRole;
    deviceTokenHash: string;
    signPub: string;
    alwaysOn: boolean;
    now: string;
  }): Promise<"created" | "invalid_token" | "device_exists"> {
    const run = this.db.transaction((): "created" | "invalid_token" | "device_exists" => {
      const tokenRow = this.db
        .prepare(
          `SELECT token_hash FROM join_tokens
           WHERE token_hash = ? AND vault_id = ? AND used_at IS NULL AND expires_at > ?`
        )
        .get(input.joinTokenHash, input.vaultId, input.now) as { token_hash: string } | null;

      if (!tokenRow) {
        return "invalid_token";
      }

      const existingDevice = this.db
        .prepare("SELECT device_id FROM devices WHERE device_id = ?")
        .get(input.deviceId) as { device_id: string } | null;
      if (existingDevice) {
        return "device_exists";
      }

      const updateResult = this.db
        .prepare("UPDATE join_tokens SET used_at = ? WHERE token_hash = ? AND used_at IS NULL")
        .run(input.now, input.joinTokenHash);
      if (updateResult.changes !== 1) {
        return "invalid_token";
      }

      this.db
        .prepare(
          `INSERT INTO devices (
            device_id, vault_id, role, token_hash, sign_pub, always_on, last_seen, offline_alerted_at, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ?)`
        )
        .run(
          input.deviceId,
          input.vaultId,
          input.role,
          input.deviceTokenHash,
          input.signPub,
          input.alwaysOn ? 1 : 0,
          input.now,
          input.now
        );

      return "created";
    });

    return run();
  }

  async revokeDevice(vaultId: string, deviceId: string): Promise<boolean> {
    const res = this.db
      .prepare("DELETE FROM devices WHERE device_id = ? AND vault_id = ?")
      .run(deviceId, vaultId);
    return res.changes > 0;
  }

  async touchDeviceLastSeen(deviceId: string, now: string, alwaysOn?: boolean): Promise<void> {
    if (alwaysOn !== undefined) {
      this.db
        .prepare(
          "UPDATE devices SET last_seen = ?, always_on = ?, offline_alerted_at = NULL WHERE device_id = ?"
        )
        .run(now, alwaysOn ? 1 : 0, deviceId);
      return;
    }
    this.db
      .prepare("UPDATE devices SET last_seen = ?, offline_alerted_at = NULL WHERE device_id = ?")
      .run(now, deviceId);
  }

  async upsertTelemetry(input: {
    deviceId: string;
    vaultId: string;
    snapshotBlob: string;
    bundleBlob?: string | null;
    alwaysOn?: boolean;
    now: string;
  }): Promise<void> {
    const run = this.db.transaction(() => {
      if (input.bundleBlob === undefined) {
        this.db
          .prepare(
            `INSERT INTO telemetry_latest (device_id, vault_id, snapshot_blob, bundle_blob, updated_at)
             VALUES (?, ?, ?, NULL, ?)
             ON CONFLICT(device_id) DO UPDATE SET
               snapshot_blob = excluded.snapshot_blob,
               updated_at = excluded.updated_at`
          )
          .run(input.deviceId, input.vaultId, input.snapshotBlob, input.now);
      } else {
        this.db
          .prepare(
            `INSERT INTO telemetry_latest (device_id, vault_id, snapshot_blob, bundle_blob, updated_at)
             VALUES (?, ?, ?, ?, ?)
             ON CONFLICT(device_id) DO UPDATE SET
               snapshot_blob = excluded.snapshot_blob,
               bundle_blob = excluded.bundle_blob,
               updated_at = excluded.updated_at`
          )
          .run(input.deviceId, input.vaultId, input.snapshotBlob, input.bundleBlob, input.now);
      }

      if (input.alwaysOn !== undefined) {
        this.db
          .prepare(
            "UPDATE devices SET last_seen = ?, always_on = ?, offline_alerted_at = NULL WHERE device_id = ?"
          )
          .run(input.now, input.alwaysOn ? 1 : 0, input.deviceId);
      } else {
        this.db
          .prepare("UPDATE devices SET last_seen = ?, offline_alerted_at = NULL WHERE device_id = ?")
          .run(input.now, input.deviceId);
      }
    });
    run();
  }

  async listVaultTelemetry(vaultId: string): Promise<TelemetryRecord[]> {
    const rows = this.db
      .prepare("SELECT * FROM telemetry_latest WHERE vault_id = ?")
      .all(vaultId) as TelemetryRow[];
    return rows.map(mapTelemetry);
  }

  async insertEventAndPrune(input: {
    eventId: string;
    vaultId: string;
    deviceId: string;
    eventBlob: string;
    createdAt: string;
    retainDays: number;
    maxPerDevice: number;
    now: string;
  }): Promise<void> {
    const cutoffIso = new Date(
      Date.parse(input.now) - input.retainDays * 24 * 60 * 60 * 1000
    ).toISOString();

    const run = this.db.transaction(() => {
      this.db
        .prepare(
          `INSERT INTO events (event_id, vault_id, device_id, event_blob, created_at)
           VALUES (?, ?, ?, ?, ?)
           ON CONFLICT(event_id) DO UPDATE SET
             event_blob = excluded.event_blob,
             created_at = excluded.created_at
           WHERE events.vault_id = excluded.vault_id AND events.device_id = excluded.device_id`
        )
        .run(input.eventId, input.vaultId, input.deviceId, input.eventBlob, input.createdAt);

      this.db
        .prepare("DELETE FROM events WHERE device_id = ? AND created_at < ?")
        .run(input.deviceId, cutoffIso);

      this.db
        .prepare(
          `DELETE FROM events
           WHERE device_id = ?
             AND event_id NOT IN (
               SELECT event_id FROM events
               WHERE device_id = ?
               ORDER BY created_at DESC, event_id DESC
               LIMIT ?
             )`
        )
        .run(input.deviceId, input.deviceId, input.maxPerDevice);
    });
    run();
  }

  async listEvents(input: {
    vaultId: string;
    deviceId?: string;
    since?: string;
    before?: string;
    limit: number;
  }): Promise<EventRecord[]> {
    const clauses = ["vault_id = ?"];
    const params: (string | number)[] = [input.vaultId];

    if (input.deviceId) {
      clauses.push("device_id = ?");
      params.push(input.deviceId);
    }
    if (input.since) {
      clauses.push("created_at > ?");
      params.push(input.since);
    }
    if (input.before) {
      clauses.push("created_at < ?");
      params.push(input.before);
    }

    params.push(input.limit);

    const rows = this.db
      .prepare(
        `SELECT * FROM events
         WHERE ${clauses.join(" AND ")}
         ORDER BY created_at DESC, event_id DESC
         LIMIT ?`
      )
      .all(...params) as EventRow[];

    return rows.map(mapEvent);
  }

  async upsertPushToken(input: {
    deviceId: string;
    vaultId: string;
    apnsToken: string;
    apnsEnv: ApnsEnv;
    now: string;
  }): Promise<void> {
    this.db
      .prepare(
        `INSERT INTO push_tokens (device_id, vault_id, apns_token, apns_env, updated_at)
         VALUES (?, ?, ?, ?, ?)
         ON CONFLICT(device_id) DO UPDATE SET
           apns_token = excluded.apns_token,
           apns_env = excluded.apns_env,
           updated_at = excluded.updated_at`
      )
      .run(input.deviceId, input.vaultId, input.apnsToken, input.apnsEnv, input.now);
  }

  async listVaultPushTokens(vaultId: string): Promise<PushTokenRecord[]> {
    const rows = this.db
      .prepare("SELECT * FROM push_tokens WHERE vault_id = ?")
      .all(vaultId) as PushTokenRow[];
    return rows.map(mapPushToken);
  }

  async insertCommandAndPrune(input: {
    commandId: string;
    vaultId: string;
    targetDeviceId: string;
    requesterDeviceId: string;
    cmdBlob: string;
    status: string;
    expiresAt: string;
    now: string;
  }): Promise<void> {
    const cutoffIso = new Date(Date.parse(input.now) - 24 * 60 * 60 * 1000).toISOString();
    const run = this.db.transaction(() => {
      this.db
        .prepare(
          `INSERT INTO commands (
            command_id, vault_id, target_device_id, requester_device_id, cmd_blob, status, result_blob, created_at, expires_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, NULL, ?, ?, ?)`
        )
        .run(
          input.commandId,
          input.vaultId,
          input.targetDeviceId,
          input.requesterDeviceId,
          input.cmdBlob,
          input.status,
          input.now,
          input.expiresAt,
          input.now
        );

      this.db.prepare("DELETE FROM commands WHERE created_at < ?").run(cutoffIso);
    });
    run();
  }

  async getCommand(
    vaultId: string,
    targetDeviceId: string,
    commandId: string
  ): Promise<CommandRecord | null> {
    const row = this.db
      .prepare(
        "SELECT * FROM commands WHERE vault_id = ? AND target_device_id = ? AND command_id = ?"
      )
      .get(vaultId, targetDeviceId, commandId) as CommandRow | null;
    return row ? mapCommand(row) : null;
  }

  async updateCommandStatus(input: {
    vaultId: string;
    targetDeviceId: string;
    commandId: string;
    status: string;
    resultBlob?: string | null;
    now: string;
  }): Promise<boolean> {
    if (input.resultBlob === undefined) {
      const res = this.db
        .prepare(
          "UPDATE commands SET status = ?, updated_at = ? WHERE command_id = ? AND vault_id = ? AND target_device_id = ?"
        )
        .run(input.status, input.now, input.commandId, input.vaultId, input.targetDeviceId);
      return res.changes > 0;
    }
    const res = this.db
      .prepare(
        "UPDATE commands SET status = ?, result_blob = ?, updated_at = ? WHERE command_id = ? AND vault_id = ? AND target_device_id = ?"
      )
      .run(
        input.status,
        input.resultBlob,
        input.now,
        input.commandId,
        input.vaultId,
        input.targetDeviceId
      );
    return res.changes > 0;
  }

  async findStaleAlwaysOnHosts(cutoffIso: string): Promise<DeviceRecord[]> {
    const rows = this.db
      .prepare(
        `SELECT * FROM devices
         WHERE role = 'host'
           AND always_on = 1
           AND last_seen < ?
           AND (offline_alerted_at IS NULL OR offline_alerted_at < last_seen)`
      )
      .all(cutoffIso) as DeviceRow[];
    return rows.map(mapDevice);
  }

  async markHostOfflineAlerted(deviceId: string, alertedAtIso: string): Promise<void> {
    this.db
      .prepare("UPDATE devices SET offline_alerted_at = ? WHERE device_id = ?")
      .run(alertedAtIso, deviceId);
  }
}
