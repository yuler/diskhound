import { Hono } from "hono";
import type { Context } from "hono";
import {
  clientIpKey,
  createBodySizeLimitMiddleware,
  DEFAULT_MAX_BODY_BYTES,
  extractBearerToken,
  hasValidAccessToken,
} from "./abuse-guard";
import { NoopPushDispatcher } from "./apns";
import { generateToken, hashToken } from "./crypto";
// Stateless Push Gateway & rate limiting live in ./push-gateway.ts
import { registerPushGatewayRoute, SlidingWindowRateLimiter } from "./push-gateway";
import type { RateLimiterOptions } from "./push-gateway";
import {
  CreateEventRequestSchema,
  CreateJoinTokenRequestSchema,
  CreateVaultRequestSchema,
  DispatchCommandRequestSchema,
  RegisterDeviceRequestSchema,
  UpsertPushTokenRequestSchema,
  UpsertTelemetryRequestSchema,
} from "./types";
import type {
  DeviceRecord,
  DeviceStateView,
  PushDispatcher,
  RealtimeHub,
  RelayStore,
} from "./types";

export type { RateLimiterOptions };

export interface CreateAppOptions {
  store: RelayStore;
  hub: RealtimeHub;
  pushDispatcher?: PushDispatcher;
  accessToken?: string;
  maxBodyBytes?: number;
  vaultCreateRateLimit?: RateLimiterOptions;
  vaultCreateRateLimiter?: SlidingWindowRateLimiter;
  deviceJoinRateLimit?: RateLimiterOptions;
  deviceJoinRateLimiter?: SlidingWindowRateLimiter;
  pushGatewayRateLimit?: RateLimiterOptions;
  pushGatewayRateLimiter?: SlidingWindowRateLimiter;
  now?: () => Date;
}

export function createApp(options: CreateAppOptions): Hono {
  const app = new Hono();
  const store = options.store;
  const hub = options.hub;
  const pushDispatcher = options.pushDispatcher ?? new NoopPushDispatcher();
  const nowFn = options.now ?? (() => new Date());
  const accessToken = options.accessToken?.trim() || undefined;
  const vaultCreateLimiter =
    options.vaultCreateRateLimiter ??
    new SlidingWindowRateLimiter(
      options.vaultCreateRateLimit ?? { maxRequests: 5, windowMs: 10 * 60_000 }
    );
  const deviceJoinLimiter =
    options.deviceJoinRateLimiter ??
    new SlidingWindowRateLimiter(
      options.deviceJoinRateLimit ?? { maxRequests: 15, windowMs: 10 * 60_000 }
    );

  app.use("*", createBodySizeLimitMiddleware(options.maxBodyBytes ?? DEFAULT_MAX_BODY_BYTES));

  async function authenticate(c: Context): Promise<DeviceRecord | null> {
    const token = extractBearerToken(c.req.header("authorization"));
    if (!token) {
      return null;
    }
    const tokenHash = await hashToken(token);
    return store.getDeviceByTokenHash(tokenHash);
  }

  app.get("/health", (c) => {
    return c.json({ ok: true, service: "diskhound-relay" });
  });

  // 1. Create a new vault and register its creator device
  app.post("/v1/vaults", async (c) => {
    if (!hasValidAccessToken(c, accessToken)) {
      return c.json({ error: "INVALID_ACCESS_TOKEN" }, 403);
    }
    if (!vaultCreateLimiter.allow(clientIpKey(c), nowFn().getTime())) {
      return c.json({ error: "RATE_LIMITED" }, 429);
    }
    let rawBody: unknown;
    try {
      rawBody = await c.req.json();
    } catch {
      return c.json({ error: "INVALID_JSON" }, 400);
    }
    const parsed = CreateVaultRequestSchema.safeParse(rawBody);
    if (!parsed.success) {
      return c.json({ error: "VALIDATION_ERROR", details: parsed.error.flatten() }, 400);
    }

    const relayToken = generateToken(32);
    const tokenHash = await hashToken(relayToken);
    const now = nowFn().toISOString();

    const result = await store.createVaultWithDevice({
      vaultId: parsed.data.vaultId,
      deviceId: parsed.data.deviceId,
      role: parsed.data.role,
      tokenHash,
      signPub: parsed.data.signPub,
      alwaysOn: parsed.data.alwaysOn,
      now,
    });

    if (result === "vault_exists") {
      return c.json({ error: "VAULT_EXISTS" }, 409);
    }
    if (result === "device_exists") {
      return c.json({ error: "DEVICE_EXISTS" }, 409);
    }

    return c.json(
      {
        vaultId: parsed.data.vaultId,
        deviceId: parsed.data.deviceId,
        role: parsed.data.role,
        relayToken,
      },
      201
    );
  });

  // 2. Mint a 10-minute single-use join token for pairing a new device
  app.post("/v1/vaults/:id/join-tokens", async (c) => {
    const device = await authenticate(c);
    if (!device) {
      return c.json({ error: "UNAUTHORIZED" }, 401);
    }
    const vaultId = c.req.param("id");
    if (device.vaultId !== vaultId) {
      return c.json({ error: "FORBIDDEN" }, 403);
    }

    let rawBody: unknown = {};
    const bodyText = await c.req.text();
    if (bodyText.trim().length > 0) {
      try {
        rawBody = JSON.parse(bodyText);
      } catch {
        return c.json({ error: "INVALID_JSON" }, 400);
      }
    }
    const parsed = CreateJoinTokenRequestSchema.safeParse(rawBody);
    if (!parsed.success) {
      return c.json({ error: "VALIDATION_ERROR", details: parsed.error.flatten() }, 400);
    }

    const nowDate = nowFn();
    const expiresAt = new Date(nowDate.getTime() + parsed.data.ttlSeconds * 1000).toISOString();
    const joinToken = generateToken(24);
    const tokenHash = await hashToken(joinToken);

    await store.createJoinToken({
      tokenHash,
      vaultId,
      createdByDeviceId: device.deviceId,
      expiresAt,
      now: nowDate.toISOString(),
    });

    return c.json({ joinToken, expiresAt }, 201);
  });

  // 3. Redeem a single-use join token to pair a new device
  app.post("/v1/vaults/:id/devices", async (c) => {
    if (!deviceJoinLimiter.allow(clientIpKey(c), nowFn().getTime())) {
      return c.json({ error: "RATE_LIMITED" }, 429);
    }
    let rawBody: unknown;
    try {
      rawBody = await c.req.json();
    } catch {
      return c.json({ error: "INVALID_JSON" }, 400);
    }
    const parsed = RegisterDeviceRequestSchema.safeParse(rawBody);
    if (!parsed.success) {
      return c.json({ error: "VALIDATION_ERROR", details: parsed.error.flatten() }, 400);
    }

    const vaultId = c.req.param("id");
    const joinTokenHash = await hashToken(parsed.data.joinToken);
    const relayToken = generateToken(32);
    const deviceTokenHash = await hashToken(relayToken);
    const now = nowFn().toISOString();

    const result = await store.redeemJoinTokenAndCreateDevice({
      joinTokenHash,
      vaultId,
      deviceId: parsed.data.deviceId,
      role: parsed.data.role,
      deviceTokenHash,
      signPub: parsed.data.signPub,
      alwaysOn: parsed.data.alwaysOn,
      now,
    });

    if (result === "invalid_token") {
      return c.json({ error: "INVALID_JOIN_TOKEN" }, 401);
    }
    if (result === "device_exists") {
      return c.json({ error: "DEVICE_EXISTS" }, 409);
    }

    return c.json(
      {
        vaultId,
        deviceId: parsed.data.deviceId,
        role: parsed.data.role,
        relayToken,
      },
      201
    );
  });

  // 4. Revoke a single paired device immediately
  app.delete("/v1/devices/:deviceId", async (c) => {
    const actor = await authenticate(c);
    if (!actor) {
      return c.json({ error: "UNAUTHORIZED" }, 401);
    }

    const targetDeviceId = c.req.param("deviceId");
    const revoked = await store.revokeDevice(actor.vaultId, targetDeviceId);
    if (!revoked) {
      return c.json({ error: "DEVICE_NOT_FOUND" }, 404);
    }

    await hub.disconnectDevice(actor.vaultId, targetDeviceId);
    return c.json({ revoked: true, deviceId: targetDeviceId });
  });

  // 5. Upsert encrypted latest snapshot & optional detail bundle from a host
  app.put("/v1/hosts/:id/telemetry", async (c) => {
    const actor = await authenticate(c);
    if (!actor) {
      return c.json({ error: "UNAUTHORIZED" }, 401);
    }
    const hostId = c.req.param("id");
    if (actor.deviceId !== hostId || actor.role !== "host") {
      return c.json({ error: "FORBIDDEN" }, 403);
    }

    let rawBody: unknown;
    try {
      rawBody = await c.req.json();
    } catch {
      return c.json({ error: "INVALID_JSON" }, 400);
    }
    const parsed = UpsertTelemetryRequestSchema.safeParse(rawBody);
    if (!parsed.success) {
      return c.json({ error: "VALIDATION_ERROR", details: parsed.error.flatten() }, 400);
    }

    const now = nowFn().toISOString();
    await store.upsertTelemetry({
      deviceId: hostId,
      vaultId: actor.vaultId,
      snapshotBlob: parsed.data.snapshotBlob,
      bundleBlob: parsed.data.bundleBlob,
      alwaysOn: parsed.data.alwaysOn,
      now,
    });

    await hub.broadcastToClients(actor.vaultId, {
      type: "telemetry.updated",
      deviceId: hostId,
      updatedAt: now,
    });

    return c.json({ updatedAt: now });
  });

  // 6. Store encrypted host event and dispatch encrypted APNs push alerts
  app.post("/v1/hosts/:id/events", async (c) => {
    const actor = await authenticate(c);
    if (!actor) {
      return c.json({ error: "UNAUTHORIZED" }, 401);
    }
    const hostId = c.req.param("id");
    if (actor.deviceId !== hostId || actor.role !== "host") {
      return c.json({ error: "FORBIDDEN" }, 403);
    }

    let rawBody: unknown;
    try {
      rawBody = await c.req.json();
    } catch {
      return c.json({ error: "INVALID_JSON" }, 400);
    }
    const parsed = CreateEventRequestSchema.safeParse(rawBody);
    if (!parsed.success) {
      return c.json({ error: "VALIDATION_ERROR", details: parsed.error.flatten() }, 400);
    }

    const now = nowFn().toISOString();
    const createdAt = parsed.data.createdAt ?? now;

    await store.insertEventAndPrune({
      eventId: parsed.data.eventId,
      vaultId: actor.vaultId,
      deviceId: hostId,
      eventBlob: parsed.data.eventBlob,
      createdAt,
      retainDays: 30,
      maxPerDevice: 100,
      now,
    });

    await store.touchDeviceLastSeen(hostId, now);

    let pushSent = 0;
    if (parsed.data.push) {
      const tokens = await store.listVaultPushTokens(actor.vaultId);
      for (const token of tokens) {
        try {
          const res = await pushDispatcher.send({
            apnsToken: token.apnsToken,
            apnsEnv: token.apnsEnv,
            interruptionLevel: parsed.data.push.interruptionLevel,
            collapseId: parsed.data.push.collapseId,
            envelope: parsed.data.push.envelope,
          });
          if (res.ok) {
            pushSent += 1;
          }
        } catch {
          // Best-effort push delivery; event persistence already succeeded.
        }
      }
    }

    return c.json({ eventId: parsed.data.eventId, createdAt, pushSent }, 201);
  });

  // 7. Fetch presence + latest encrypted telemetry blobs for all devices in a vault
  app.get("/v1/vaults/:id/state", async (c) => {
    const actor = await authenticate(c);
    if (!actor) {
      return c.json({ error: "UNAUTHORIZED" }, 401);
    }
    const vaultId = c.req.param("id");
    if (actor.vaultId !== vaultId) {
      return c.json({ error: "FORBIDDEN" }, 403);
    }

    const [devices, telemetryRows, onlineIds] = await Promise.all([
      store.listVaultDevices(vaultId),
      store.listVaultTelemetry(vaultId),
      hub.getOnlineDeviceIds(vaultId),
    ]);

    const onlineSet = new Set(onlineIds);
    const telemetryByDevice = new Map(telemetryRows.map((row) => [row.deviceId, row]));

    const views: DeviceStateView[] = devices.map((dev) => {
      const tel = telemetryByDevice.get(dev.deviceId);
      return {
        deviceId: dev.deviceId,
        role: dev.role,
        signPub: dev.signPub,
        alwaysOn: dev.alwaysOn,
        online: onlineSet.has(dev.deviceId),
        lastSeen: dev.lastSeen,
        snapshotBlob: tel?.snapshotBlob ?? null,
        bundleBlob: tel?.bundleBlob ?? null,
        telemetryUpdatedAt: tel?.updatedAt ?? null,
      };
    });

    return c.json({
      vaultId,
      serverTime: nowFn().toISOString(),
      devices: views,
    });
  });

  // 8. Cursor-paginated encrypted event timeline
  app.get("/v1/vaults/:id/events", async (c) => {
    const actor = await authenticate(c);
    if (!actor) {
      return c.json({ error: "UNAUTHORIZED" }, 401);
    }
    const vaultId = c.req.param("id");
    if (actor.vaultId !== vaultId) {
      return c.json({ error: "FORBIDDEN" }, 403);
    }

    const since = c.req.query("since");
    const before = c.req.query("before");
    const deviceId = c.req.query("deviceId");
    const rawLimit = Number(c.req.query("limit") ?? "50");
    const limit = Number.isFinite(rawLimit) ? Math.min(Math.max(Math.trunc(rawLimit), 1), 100) : 50;

    const events = await store.listEvents({
      vaultId,
      deviceId: deviceId || undefined,
      since: since || undefined,
      before: before || undefined,
      limit,
    });

    const nextCursor = events.length === limit ? events[events.length - 1].createdAt : null;

    return c.json({
      vaultId,
      events,
      nextCursor,
    });
  });

  // 9. Register or refresh an iOS client's APNs token
  app.put("/v1/clients/:id/push-token", async (c) => {
    const actor = await authenticate(c);
    if (!actor) {
      return c.json({ error: "UNAUTHORIZED" }, 401);
    }
    const clientId = c.req.param("id");
    if (actor.deviceId !== clientId || actor.role !== "client") {
      return c.json({ error: "FORBIDDEN" }, 403);
    }

    let rawBody: unknown;
    try {
      rawBody = await c.req.json();
    } catch {
      return c.json({ error: "INVALID_JSON" }, 400);
    }
    const parsed = UpsertPushTokenRequestSchema.safeParse(rawBody);
    if (!parsed.success) {
      return c.json({ error: "VALIDATION_ERROR", details: parsed.error.flatten() }, 400);
    }

    const now = nowFn().toISOString();
    await store.upsertPushToken({
      deviceId: clientId,
      vaultId: actor.vaultId,
      apnsToken: parsed.data.apnsToken,
      apnsEnv: parsed.data.apnsEnv,
      now,
    });

    return c.json({
      deviceId: clientId,
      apnsEnv: parsed.data.apnsEnv,
      updatedAt: now,
    });
  });

  // 10. Dispatch a signed E2EE command to an online host (never queues if offline)
  app.post("/v1/hosts/:id/commands", async (c) => {
    const actor = await authenticate(c);
    if (!actor) {
      return c.json({ error: "UNAUTHORIZED" }, 401);
    }
    if (actor.role !== "client") {
      return c.json({ error: "FORBIDDEN" }, 403);
    }

    const hostId = c.req.param("id");
    const target = await store.getDeviceById(hostId);
    if (!target || target.vaultId !== actor.vaultId || target.role !== "host") {
      return c.json({ error: "HOST_NOT_FOUND" }, 404);
    }

    let rawBody: unknown;
    try {
      rawBody = await c.req.json();
    } catch {
      return c.json({ error: "INVALID_JSON" }, 400);
    }
    const parsed = DispatchCommandRequestSchema.safeParse(rawBody);
    if (!parsed.success) {
      return c.json({ error: "VALIDATION_ERROR", details: parsed.error.flatten() }, 400);
    }

    const online = await hub.isDeviceOnline(actor.vaultId, hostId);
    if (!online) {
      return c.json(
        { error: "HOST_OFFLINE", message: "Target host is offline; commands are never queued." },
        409
      );
    }

    const nowDate = nowFn();
    const nowIso = nowDate.toISOString();
    const expiresAt =
      parsed.data.expiresAt ?? new Date(nowDate.getTime() + 60_000).toISOString();

    await store.insertCommandAndPrune({
      commandId: parsed.data.commandId,
      vaultId: actor.vaultId,
      targetDeviceId: hostId,
      requesterDeviceId: actor.deviceId,
      cmdBlob: JSON.stringify(parsed.data.envelope),
      status: "dispatched",
      expiresAt,
      now: nowIso,
    });

    const delivered = await hub.sendToDevice(actor.vaultId, hostId, {
      type: "command.dispatch",
      commandId: parsed.data.commandId,
      targetDeviceId: hostId,
      envelope: parsed.data.envelope,
    });

    if (!delivered) {
      await store.updateCommandStatus({
        vaultId: actor.vaultId,
        targetDeviceId: hostId,
        commandId: parsed.data.commandId,
        status: "failed",
        now: nowFn().toISOString(),
      });
      return c.json(
        { error: "HOST_OFFLINE", message: "Target host disconnected before delivery." },
        409
      );
    }

    return c.json({ commandId: parsed.data.commandId, status: "dispatched" }, 202);
  });

  // 11. Request mid-run cancellation of an in-flight command
  app.post("/v1/hosts/:id/commands/:commandId/cancel", async (c) => {
    const actor = await authenticate(c);
    if (!actor) {
      return c.json({ error: "UNAUTHORIZED" }, 401);
    }
    if (actor.role !== "client") {
      return c.json({ error: "FORBIDDEN" }, 403);
    }

    const hostId = c.req.param("id");
    const commandId = c.req.param("commandId");
    const target = await store.getDeviceById(hostId);
    if (!target || target.vaultId !== actor.vaultId || target.role !== "host") {
      return c.json({ error: "HOST_NOT_FOUND" }, 404);
    }

    const command = await store.getCommand(actor.vaultId, hostId, commandId);
    if (!command) {
      return c.json({ error: "COMMAND_NOT_FOUND" }, 404);
    }

    const delivered = await hub.sendToDevice(actor.vaultId, hostId, {
      type: "command.cancel",
      commandId,
      targetDeviceId: hostId,
    });

    if (!delivered) {
      return c.json({ error: "HOST_OFFLINE" }, 409);
    }

    await store.updateCommandStatus({
      vaultId: actor.vaultId,
      targetDeviceId: hostId,
      commandId,
      status: "canceling",
      now: nowFn().toISOString(),
    });

    return c.json({ commandId, status: "canceling" }, 202);
  });

  // 12. Stateless Official Push Gateway (zero persistence, rate-limited)
  registerPushGatewayRoute(app, {
    pushDispatcher,
    accessToken,
    rateLimit: options.pushGatewayRateLimit,
    rateLimiter: options.pushGatewayRateLimiter,
    now: nowFn,
  });

  return app;
}
