import { z } from "zod";

export const DeviceRoleSchema = z.enum(["host", "client"]);
export type DeviceRole = z.infer<typeof DeviceRoleSchema>;

export const ApnsEnvSchema = z.enum(["production", "sandbox"]);
export type ApnsEnv = z.infer<typeof ApnsEnvSchema>;

export const InterruptionLevelSchema = z.enum(["passive", "active", "time-sensitive"]);
export type InterruptionLevel = z.infer<typeof InterruptionLevelSchema>;

export const CommandRunStateSchema = z.enum(["running", "succeeded", "failed", "canceled"]);
export type CommandRunState = z.infer<typeof CommandRunStateSchema>;

export const EncryptedEnvelopeSchema = z.object({
  v: z.number().int().positive(),
  nonce: z.string().min(1).max(128),
  ciphertext: z.string().min(1).max(65536),
  tag: z.string().min(1).max(128),
  aad: z.string().min(1).max(512),
});
export type EncryptedEnvelope = z.infer<typeof EncryptedEnvelopeSchema>;

export const PushEnvelopeSchema = z.object({
  ciphertext: z.string().min(1).max(8192),
  nonce: z.string().min(1).max(128),
  tag: z.string().min(1).max(128).optional(),
  aad: z.string().min(1).max(512),
});
export type PushEnvelope = z.infer<typeof PushEnvelopeSchema>;

// MARK: - HTTP Request Schemas

export const CreateVaultRequestSchema = z.object({
  vaultId: z.string().regex(/^[0-9a-f]{64}$/, "vaultId must be a 64-char lowercase hex SHA/HKDF ID"),
  deviceId: z.string().min(1).max(128),
  role: DeviceRoleSchema,
  signPub: z.string().min(16).max(256),
  alwaysOn: z.boolean().optional().default(false),
});

export const CreateJoinTokenRequestSchema = z.object({
  ttlSeconds: z.number().int().min(30).max(600).optional().default(600),
});

export const RegisterDeviceRequestSchema = z.object({
  joinToken: z.string().min(8).max(256),
  deviceId: z.string().min(1).max(128),
  role: DeviceRoleSchema,
  signPub: z.string().min(16).max(256),
  alwaysOn: z.boolean().optional().default(false),
});

export const UpsertTelemetryRequestSchema = z.object({
  snapshotBlob: z.string().min(1).max(65536),
  bundleBlob: z.string().min(1).max(262144).nullable().optional(),
  alwaysOn: z.boolean().optional(),
});

export const CreateEventRequestSchema = z.object({
  eventId: z.string().min(1).max(128),
  eventBlob: z.string().min(1).max(65536),
  createdAt: z.string().datetime().optional(),
  push: z
    .object({
      interruptionLevel: InterruptionLevelSchema.optional().default("active"),
      collapseId: z.string().min(1).max(64).optional(),
      envelope: PushEnvelopeSchema,
    })
    .optional(),
});

export const UpsertPushTokenRequestSchema = z.object({
  apnsToken: z.string().min(16).max(256),
  apnsEnv: ApnsEnvSchema,
});

export const DispatchCommandRequestSchema = z.object({
  commandId: z.string().min(1).max(128),
  envelope: EncryptedEnvelopeSchema,
  expiresAt: z.string().datetime().optional(),
});

export const ForwardPushRequestSchema = z.object({
  apnsToken: z.string().min(16).max(256),
  apnsEnv: ApnsEnvSchema,
  interruptionLevel: InterruptionLevelSchema.optional().default("active"),
  collapseId: z.string().min(1).max(64).optional(),
  ciphertext: z.string().min(1).max(8192),
  nonce: z.string().min(1).max(128),
  tag: z.string().min(1).max(128).optional(),
  aad: z.string().min(1).max(512),
});

// MARK: - Realtime WebSocket Frames

export type RelayWSFrame =
  | {
      type: "command.dispatch";
      commandId: string;
      targetDeviceId: string;
      envelope: EncryptedEnvelope;
    }
  | {
      type: "command.cancel";
      commandId: string;
      targetDeviceId: string;
    }
  | {
      type: "command.ack";
      commandId: string;
      deviceId: string;
      timestamp: string;
    }
  | {
      type: "command.progress";
      commandId: string;
      deviceId: string;
      envelope: EncryptedEnvelope;
    }
  | {
      type: "command.result";
      commandId: string;
      deviceId: string;
      status: CommandRunState;
      envelope: EncryptedEnvelope;
    }
  | {
      type: "presence.changed";
      deviceId: string;
      online: boolean;
      lastSeen: string;
    }
  | {
      type: "telemetry.updated";
      deviceId: string;
      updatedAt: string;
    }
  | {
      type: "ping";
      timestamp: string;
    }
  | {
      type: "pong";
      timestamp: string;
    };

// MARK: - Domain Records & Interfaces

export interface DeviceRecord {
  deviceId: string;
  vaultId: string;
  role: DeviceRole;
  tokenHash: string;
  signPub: string;
  alwaysOn: boolean;
  lastSeen: string;
  offlineAlertedAt: string | null;
  createdAt: string;
}

export interface TelemetryRecord {
  deviceId: string;
  vaultId: string;
  snapshotBlob: string;
  bundleBlob: string | null;
  updatedAt: string;
}

export interface DeviceStateView {
  deviceId: string;
  role: DeviceRole;
  signPub: string;
  alwaysOn: boolean;
  online: boolean;
  lastSeen: string;
  snapshotBlob: string | null;
  bundleBlob: string | null;
  telemetryUpdatedAt: string | null;
}

export interface EventRecord {
  eventId: string;
  vaultId: string;
  deviceId: string;
  eventBlob: string;
  createdAt: string;
}

export interface CommandRecord {
  commandId: string;
  vaultId: string;
  targetDeviceId: string;
  requesterDeviceId: string;
  cmdBlob: string;
  status: string;
  resultBlob: string | null;
  createdAt: string;
  expiresAt: string;
  updatedAt: string;
}

export interface PushTokenRecord {
  deviceId: string;
  vaultId: string;
  apnsToken: string;
  apnsEnv: ApnsEnv;
  updatedAt: string;
}

export interface PushMessage {
  apnsToken: string;
  apnsEnv: ApnsEnv;
  interruptionLevel: InterruptionLevel;
  collapseId?: string;
  envelope?: PushEnvelope;
  fallbackAlert?: {
    title: string;
    body: string;
    eventType: string;
    deviceId: string;
  };
}

export interface PushDispatchResult {
  ok: boolean;
  status: number;
  reason?: string;
}

export interface PushDispatcher {
  send(message: PushMessage): Promise<PushDispatchResult>;
}

export interface RealtimeHub {
  isDeviceOnline(vaultId: string, deviceId: string): Promise<boolean>;
  getOnlineDeviceIds(vaultId: string): Promise<string[]>;
  sendToDevice(vaultId: string, deviceId: string, frame: RelayWSFrame): Promise<boolean>;
  broadcastToClients(vaultId: string, frame: RelayWSFrame): Promise<void>;
  disconnectDevice(vaultId: string, deviceId: string): Promise<void>;
}

export interface RelayStore {
  createVaultWithDevice(input: {
    vaultId: string;
    deviceId: string;
    role: DeviceRole;
    tokenHash: string;
    signPub: string;
    alwaysOn: boolean;
    now: string;
  }): Promise<"created" | "vault_exists" | "device_exists">;

  getDeviceByTokenHash(tokenHash: string): Promise<DeviceRecord | null>;
  getDeviceById(deviceId: string): Promise<DeviceRecord | null>;
  listVaultDevices(vaultId: string): Promise<DeviceRecord[]>;

  createJoinToken(input: {
    tokenHash: string;
    vaultId: string;
    createdByDeviceId: string;
    expiresAt: string;
    now: string;
  }): Promise<void>;

  redeemJoinTokenAndCreateDevice(input: {
    joinTokenHash: string;
    vaultId: string;
    deviceId: string;
    role: DeviceRole;
    deviceTokenHash: string;
    signPub: string;
    alwaysOn: boolean;
    now: string;
  }): Promise<"created" | "invalid_token" | "device_exists">;

  revokeDevice(vaultId: string, deviceId: string): Promise<boolean>;
  touchDeviceLastSeen(deviceId: string, now: string, alwaysOn?: boolean): Promise<void>;

  upsertTelemetry(input: {
    deviceId: string;
    vaultId: string;
    snapshotBlob: string;
    bundleBlob?: string | null;
    alwaysOn?: boolean;
    now: string;
  }): Promise<void>;

  listVaultTelemetry(vaultId: string): Promise<TelemetryRecord[]>;

  insertEventAndPrune(input: {
    eventId: string;
    vaultId: string;
    deviceId: string;
    eventBlob: string;
    createdAt: string;
    retainDays: number;
    maxPerDevice: number;
    now: string;
  }): Promise<void>;

  listEvents(input: {
    vaultId: string;
    deviceId?: string;
    since?: string;
    before?: string;
    limit: number;
  }): Promise<EventRecord[]>;

  upsertPushToken(input: {
    deviceId: string;
    vaultId: string;
    apnsToken: string;
    apnsEnv: ApnsEnv;
    now: string;
  }): Promise<void>;

  listVaultPushTokens(vaultId: string): Promise<PushTokenRecord[]>;

  insertCommandAndPrune(input: {
    commandId: string;
    vaultId: string;
    targetDeviceId: string;
    requesterDeviceId: string;
    cmdBlob: string;
    status: string;
    expiresAt: string;
    now: string;
  }): Promise<void>;

  getCommand(vaultId: string, targetDeviceId: string, commandId: string): Promise<CommandRecord | null>;

  updateCommandStatus(input: {
    vaultId: string;
    targetDeviceId: string;
    commandId: string;
    status: string;
    resultBlob?: string | null;
    now: string;
  }): Promise<boolean>;

  findStaleAlwaysOnHosts(cutoffIso: string): Promise<DeviceRecord[]>;
  markHostOfflineAlerted(deviceId: string, alertedAtIso: string): Promise<void>;
}
