import { afterEach, describe, expect, test } from "bun:test";
import { DirectApnsDispatcher, OfficialGatewayPushDispatcher } from "../src/apns";
import { createApp } from "../src/app";
import { MemoryVaultHub } from "../src/memory-hub";
import { runOfflineSweep } from "../src/offline-sweep";
import { SqliteRelayStore } from "../src/sqlite-store";
import type { PushDispatcher, PushDispatchResult, PushMessage } from "../src/types";

const VAULT_ID = "c".repeat(64);
const HOST_SIGN_PUB = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
const CLIENT_SIGN_PUB = "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB";

class MockPushDispatcher implements PushDispatcher {
  readonly sent: PushMessage[] = [];
  nextResult: PushDispatchResult = { ok: true, status: 200 };

  async send(message: PushMessage): Promise<PushDispatchResult> {
    this.sent.push(message);
    return this.nextResult;
  }
}

async function generateTestP256Pem(): Promise<string> {
  const keyPair = (await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"]
  )) as CryptoKeyPair;
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", keyPair.privateKey));
  let binary = "";
  for (let i = 0; i < pkcs8.length; i++) {
    binary += String.fromCharCode(pkcs8[i]);
  }
  const b64 = btoa(binary);
  return `-----BEGIN PRIVATE KEY-----\n${b64}\n-----END PRIVATE KEY-----`;
}

describe("stateless push gateway, APNs JWT signing, and always_on offline sweep", () => {
  let store: SqliteRelayStore;

  afterEach(() => {
    store?.close();
  });

  test("forwards encrypted push statelessly with rate limiting and zero DB persistence", async () => {
    store = new SqliteRelayStore(":memory:");
    const hub = new MemoryVaultHub();
    const mockApns = new MockPushDispatcher();
    const app = createApp({
      store,
      hub,
      pushDispatcher: mockApns,
      pushGatewayRateLimit: { maxRequests: 2, windowMs: 60_000 },
    });

    const validBody = {
      apnsToken: "1234567890abcdef1234567890abcdef",
      apnsEnv: "sandbox",
      interruptionLevel: "time-sensitive",
      collapseId: "disk-critical-host-1",
      ciphertext: "ZW5jcnlwdGVk",
      nonce: "bm9uY2UxMjM0NTY",
      tag: "dGFnMTIzNDU2Nzg5MA",
      aad: `${VAULT_ID}|host-1|push|v1`,
    };

    // Invalid body rejected with 400
    const badRes = await app.request("/v1/push/forward", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-forwarded-for": "203.0.113.10",
      },
      body: JSON.stringify({ apnsToken: "short" }),
    });
    expect(badRes.status).toBe(400);

    // Next valid request succeeds (request 2 of 2 in window)
    const okRes = await app.request("/v1/push/forward", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-forwarded-for": "203.0.113.10",
      },
      body: JSON.stringify(validBody),
    });
    expect(okRes.status).toBe(200);
    expect(mockApns.sent).toHaveLength(1);
    expect(mockApns.sent[0].interruptionLevel).toBe("time-sensitive");
    expect(mockApns.sent[0].envelope?.ciphertext).toBe("ZW5jcnlwdGVk");

    // 3rd request from same IP hits rate limit (429)
    const limitedRes = await app.request("/v1/push/forward", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-forwarded-for": "203.0.113.10",
      },
      body: JSON.stringify(validBody),
    });
    expect(limitedRes.status).toBe(429);

    // Zero rows persisted in any relay table
    const counts = store.db
      .prepare(
        `SELECT
           (SELECT COUNT(*) FROM vaults) AS vaults,
           (SELECT COUNT(*) FROM devices) AS devices,
           (SELECT COUNT(*) FROM events) AS events,
           (SELECT COUNT(*) FROM push_tokens) AS push_tokens`
      )
      .get() as { vaults: number; devices: number; events: number; push_tokens: number };
    expect(counts).toEqual({ vaults: 0, devices: 0, events: 0, push_tokens: 0 });
  });

  test("OfficialGatewayPushDispatcher forwards to /v1/push/forward", async () => {
    store = new SqliteRelayStore(":memory:");
    const hub = new MemoryVaultHub();
    const mockApns = new MockPushDispatcher();
    const gatewayApp = createApp({ store, hub, pushDispatcher: mockApns });

    const dispatcher = new OfficialGatewayPushDispatcher({
      gatewayUrl: "https://push.diskhound.dev",
      fetchImpl: async (input, init) => {
        const req = input instanceof Request ? input : new Request(String(input), init);
        return gatewayApp.fetch(req);
      },
    });

    const res = await dispatcher.send({
      apnsToken: "abcdef0123456789abcdef0123456789",
      apnsEnv: "production",
      interruptionLevel: "active",
      envelope: {
        ciphertext: "Y3Q",
        nonce: "bm9uY2U",
        aad: "aad-v1",
      },
    });
    expect(res.ok).toBe(true);
    expect(mockApns.sent).toHaveLength(1);
    expect(mockApns.sent[0].apnsEnv).toBe("production");
  });

  test("DirectApnsDispatcher signs valid ES256 JWT and sends mutable-content payload", async () => {
    const pem = await generateTestP256Pem();
    let capturedUrl = "";
    let capturedHeaders: Record<string, string> = {};
    let capturedBody: Record<string, unknown> = {};

    const dispatcher = new DirectApnsDispatcher({
      keyId: "KEY1234567",
      teamId: "TEAM123456",
      bundleId: "dev.yuler.diskhound",
      privateKeyPem: pem,
      fetchImpl: async (input, init) => {
        capturedUrl = String(input);
        capturedHeaders = (init?.headers as Record<string, string>) ?? {};
        capturedBody = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
        return new Response(null, { status: 200 });
      },
    });

    const result = await dispatcher.send({
      apnsToken: "deadbeefdeadbeefdeadbeefdeadbeef",
      apnsEnv: "sandbox",
      interruptionLevel: "time-sensitive",
      collapseId: "alert-1",
      envelope: {
        ciphertext: "Y2lwaGVy",
        nonce: "bm9uY2U",
        tag: "dGFn",
        aad: "vault|host|push|v1",
      },
    });

    expect(result).toEqual({ ok: true, status: 200 });
    expect(capturedUrl).toBe(
      "https://api.sandbox.push.apple.com/3/device/deadbeefdeadbeefdeadbeefdeadbeef"
    );
    expect(capturedHeaders["apns-topic"]).toBe("dev.yuler.diskhound");
    expect(capturedHeaders["apns-collapse-id"]).toBe("alert-1");
    expect(capturedHeaders.authorization.startsWith("bearer ")).toBe(true);
    expect(capturedHeaders.authorization.slice(7).split(".")).toHaveLength(3);

    const aps = capturedBody.aps as Record<string, unknown>;
    expect(aps["mutable-content"]).toBe(1);
    expect(aps["interruption-level"]).toBe("time-sensitive");
  });

  test("offline sweep alerts only stale always_on hosts once per offline episode", async () => {
    const t0 = new Date("2026-06-01T12:00:00.000Z");
    const t20 = new Date("2026-06-01T12:20:00.000Z");
    store = new SqliteRelayStore(":memory:");
    const hub = new MemoryVaultHub();
    const mockApns = new MockPushDispatcher();
    const app = createApp({ store, hub, pushDispatcher: mockApns, now: () => t0 });

    // Create vault with always_on host
    const hostAlwaysOnRes = await app.request("/v1/vaults", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: VAULT_ID,
        deviceId: "mac-mini",
        role: "host",
        signPub: HOST_SIGN_PUB,
        alwaysOn: true,
      }),
    });
    const { relayToken: hostToken } = (await hostAlwaysOnRes.json()) as { relayToken: string };

    // Pair a laptop host (alwaysOn: false) and an iOS client with an APNs token
    const jt1 = (await (
      await app.request(`/v1/vaults/${VAULT_ID}/join-tokens`, {
        method: "POST",
        headers: { authorization: `Bearer ${hostToken}` },
      })
    ).json()) as { joinToken: string };

    await app.request(`/v1/vaults/${VAULT_ID}/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        joinToken: jt1.joinToken,
        deviceId: "macbook-laptop",
        role: "host",
        signPub: HOST_SIGN_PUB,
        alwaysOn: false,
      }),
    });

    const jt2 = (await (
      await app.request(`/v1/vaults/${VAULT_ID}/join-tokens`, {
        method: "POST",
        headers: { authorization: `Bearer ${hostToken}` },
      })
    ).json()) as { joinToken: string };

    const clientJoin = (await (
      await app.request(`/v1/vaults/${VAULT_ID}/devices`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          joinToken: jt2.joinToken,
          deviceId: "ios-phone",
          role: "client",
          signPub: CLIENT_SIGN_PUB,
        }),
      })
    ).json()) as { relayToken: string };

    const pushTokenRes = await app.request("/v1/clients/ios-phone/push-token", {
      method: "PUT",
      headers: {
        authorization: `Bearer ${clientJoin.relayToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({
        apnsToken: "11112222333344445555666677778888",
        apnsEnv: "production",
      }),
    });
    expect(pushTokenRes.status).toBe(200);

    // Run offline sweep at +20 minutes (threshold 15m): only mac-mini is alerted
    const sweep1 = await runOfflineSweep({
      store,
      hub,
      pushDispatcher: mockApns,
      offlineThresholdMs: 15 * 60 * 1000,
      now: t20,
    });
    expect(sweep1.alertedHostIds).toEqual(["mac-mini"]);
    expect(mockApns.sent).toHaveLength(1);
    expect(mockApns.sent[0].fallbackAlert?.eventType).toBe("host_offline");
    expect(mockApns.sent[0].fallbackAlert?.deviceId).toBe("mac-mini");

    // Second sweep does not duplicate alert
    const sweep2 = await runOfflineSweep({
      store,
      hub,
      pushDispatcher: mockApns,
      offlineThresholdMs: 15 * 60 * 1000,
      now: new Date(t20.getTime() + 5 * 60 * 1000),
    });
    expect(sweep2.alertedHostIds).toEqual([]);
    expect(mockApns.sent).toHaveLength(1);
  });
});
