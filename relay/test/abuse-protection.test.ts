import { describe, expect, test } from "bun:test";
import { createApp } from "../src/app";
import { MemoryVaultHub } from "../src/memory-hub";
import { SqliteRelayStore } from "../src/sqlite-store";

const VAULT_1 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
const VAULT_2 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";

describe("relay abuse protection (access token, rate limits, payload cap)", () => {
  test("gates vault creation and push forwarding behind RELAY_ACCESS_TOKEN while keeping paired routes working", async () => {
    const store = new SqliteRelayStore(":memory:");
    const app = createApp({
      store,
      hub: new MemoryVaultHub(),
      accessToken: "super-secret-relay-token",
    });

    // 1. Unauthenticated vault creation is blocked
    const blockedVault = await app.request("/v1/vaults", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: VAULT_1,
        deviceId: "host-1",
        role: "host",
        signPub: "host_pub_key_1234567890",
      }),
    });
    expect(blockedVault.status).toBe(403);
    expect(((await blockedVault.json()) as { error: string }).error).toBe("INVALID_ACCESS_TOKEN");

    // 2. Unauthenticated push gateway forward is blocked
    const blockedPush = await app.request("/v1/push/forward", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        apnsToken: "0123456789abcdef0123456789abcdef",
        apnsEnv: "production",
        ciphertext: "abc",
        nonce: "def",
        aad: "ghi",
      }),
    });
    expect(blockedPush.status).toBe(403);

    // 3. Vault creation succeeds with X-Relay-Access-Token
    const created = await app.request("/v1/vaults", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-relay-access-token": "super-secret-relay-token",
      },
      body: JSON.stringify({
        vaultId: VAULT_1,
        deviceId: "host-1",
        role: "host",
        signPub: "host_pub_key_1234567890",
      }),
    });
    expect(created.status).toBe(201);
    const { relayToken } = (await created.json()) as { relayToken: string };

    // 4. Push gateway forward succeeds with Authorization: Bearer
    const allowedPush = await app.request("/v1/push/forward", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        authorization: "Bearer super-secret-relay-token",
      },
      body: JSON.stringify({
        apnsToken: "0123456789abcdef0123456789abcdef",
        apnsEnv: "production",
        ciphertext: "abc",
        nonce: "def",
        aad: "ghi",
      }),
    });
    expect(allowedPush.status).toBe(200);

    // 5. Already-paired device continues working with its own relayToken
    const stateRes = await app.request(`/v1/vaults/${VAULT_1}/state`, {
      headers: { authorization: `Bearer ${relayToken}` },
    });
    expect(stateRes.status).toBe(200);

    store.close();
  });

  test("rate limits POST /v1/vaults per IP", async () => {
    const store = new SqliteRelayStore(":memory:");
    const app = createApp({
      store,
      hub: new MemoryVaultHub(),
      vaultCreateRateLimit: { maxRequests: 1, windowMs: 60_000 },
    });

    const first = await app.request("/v1/vaults", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "cf-connecting-ip": "203.0.113.10",
      },
      body: JSON.stringify({
        vaultId: VAULT_1,
        deviceId: "host-1",
        role: "host",
        signPub: "host_pub_key_1234567890",
      }),
    });
    expect(first.status).toBe(201);

    const second = await app.request("/v1/vaults", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "cf-connecting-ip": "203.0.113.10",
      },
      body: JSON.stringify({
        vaultId: VAULT_2,
        deviceId: "host-2",
        role: "host",
        signPub: "host_pub_key_2234567890",
      }),
    });
    expect(second.status).toBe(429);
    expect(((await second.json()) as { error: string }).error).toBe("RATE_LIMITED");

    store.close();
  });

  test("rejects oversized request bodies with 413", async () => {
    const store = new SqliteRelayStore(":memory:");
    const app = createApp({
      store,
      hub: new MemoryVaultHub(),
      maxBodyBytes: 128,
    });

    const res = await app.request("/v1/vaults", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "content-length": "256",
      },
      body: "x".repeat(256),
    });
    expect(res.status).toBe(413);
    expect(((await res.json()) as { error: string }).error).toBe("PAYLOAD_TOO_LARGE");

    store.close();
  });

  test("accepts schema-maximum telemetry bodies under the default cap", async () => {
    const store = new SqliteRelayStore(":memory:");
    const app = createApp({
      store,
      hub: new MemoryVaultHub(),
    });

    const created = await app.request("/v1/vaults", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: VAULT_1,
        deviceId: "host-1",
        role: "host",
        signPub: "host_pub_key_1234567890",
      }),
    });
    expect(created.status).toBe(201);
    const { relayToken } = (await created.json()) as { relayToken: string };

    const body = JSON.stringify({
      snapshotBlob: "s".repeat(65536),
      bundleBlob: "b".repeat(262144),
      alwaysOn: true,
    });
    expect(Buffer.byteLength(body)).toBeGreaterThan(256 * 1024);

    const res = await app.request("/v1/hosts/host-1/telemetry", {
      method: "PUT",
      headers: {
        "content-type": "application/json",
        authorization: `Bearer ${relayToken}`,
        "content-length": String(Buffer.byteLength(body)),
      },
      body,
    });
    expect(res.status).toBe(200);

    store.close();
  });

  test("rejects oversized bodies that omit Content-Length", async () => {
    const store = new SqliteRelayStore(":memory:");
    const app = createApp({
      store,
      hub: new MemoryVaultHub(),
      maxBodyBytes: 128,
    });

    const body = "x".repeat(256);
    const stream = new ReadableStream({
      start(controller) {
        controller.enqueue(new TextEncoder().encode(body));
        controller.close();
      },
    });
    const req = new Request("http://localhost/v1/vaults", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: stream,
      duplex: "half",
    } as RequestInit);
    expect(req.headers.get("content-length")).toBeNull();

    const res = await app.request(req);
    expect(res.status).toBe(413);
    expect(((await res.json()) as { error: string }).error).toBe("PAYLOAD_TOO_LARGE");

    store.close();
  });
});
