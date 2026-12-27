import { afterEach, describe, expect, test } from "bun:test";
import { createApp } from "../src/app";
import { MemoryVaultHub } from "../src/memory-hub";
import { SqliteRelayStore } from "../src/sqlite-store";

const VAULT_ID = "a".repeat(64);
const HOST_SIGN_PUB = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
const CLIENT_SIGN_PUB = "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB";

describe("vault pairing, revocation, telemetry, and events", () => {
  let store: SqliteRelayStore;

  afterEach(() => {
    store?.close();
  });

  test("creates vault, mints single-use join token, pairs device, rejects replay and expiry", async () => {
    let currentTime = new Date("2026-06-01T12:00:00.000Z");
    store = new SqliteRelayStore(":memory:");
    const hub = new MemoryVaultHub();
    const app = createApp({ store, hub, now: () => currentTime });

    // Create vault with host creator
    const createRes = await app.request("/v1/vaults", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: VAULT_ID,
        deviceId: "host-1",
        role: "host",
        signPub: HOST_SIGN_PUB,
        alwaysOn: true,
      }),
    });
    expect(createRes.status).toBe(201);
    const created = (await createRes.json()) as {
      vaultId: string;
      deviceId: string;
      relayToken: string;
    };
    expect(created.vaultId).toBe(VAULT_ID);
    expect(created.relayToken.length).toBeGreaterThan(20);

    // Duplicate vault fails with 409
    const dupRes = await app.request("/v1/vaults", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: VAULT_ID,
        deviceId: "host-2",
        role: "host",
        signPub: HOST_SIGN_PUB,
      }),
    });
    expect(dupRes.status).toBe(409);

    // Mint 10-minute join token
    const tokenRes = await app.request(`/v1/vaults/${VAULT_ID}/join-tokens`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${created.relayToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ ttlSeconds: 600 }),
    });
    expect(tokenRes.status).toBe(201);
    const { joinToken } = (await tokenRes.json()) as { joinToken: string; expiresAt: string };

    // Redeem join token to register iOS client
    const joinRes = await app.request(`/v1/vaults/${VAULT_ID}/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        joinToken,
        deviceId: "ios-1",
        role: "client",
        signPub: CLIENT_SIGN_PUB,
      }),
    });
    expect(joinRes.status).toBe(201);
    const client = (await joinRes.json()) as { relayToken: string };
    expect(client.relayToken.length).toBeGreaterThan(20);

    // Replaying the same single-use join token is rejected with 401
    const replayRes = await app.request(`/v1/vaults/${VAULT_ID}/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        joinToken,
        deviceId: "ios-2",
        role: "client",
        signPub: CLIENT_SIGN_PUB,
      }),
    });
    expect(replayRes.status).toBe(401);

    // Mint a second join token and advance clock past expiry
    const token2Res = await app.request(`/v1/vaults/${VAULT_ID}/join-tokens`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${created.relayToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ ttlSeconds: 60 }),
    });
    const { joinToken: expiredToken } = (await token2Res.json()) as { joinToken: string };
    currentTime = new Date("2026-06-01T12:02:00.000Z");

    const expiredRes = await app.request(`/v1/vaults/${VAULT_ID}/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        joinToken: expiredToken,
        deviceId: "ios-3",
        role: "client",
        signPub: CLIENT_SIGN_PUB,
      }),
    });
    expect(expiredRes.status).toBe(401);

    // Revoke iOS client and verify its bearer token immediately fails with 401
    const revokeRes = await app.request("/v1/devices/ios-1", {
      method: "DELETE",
      headers: { authorization: `Bearer ${created.relayToken}` },
    });
    expect(revokeRes.status).toBe(200);

    const afterRevokeState = await app.request(`/v1/vaults/${VAULT_ID}/state`, {
      headers: { authorization: `Bearer ${client.relayToken}` },
    });
    expect(afterRevokeState.status).toBe(401);
  });

  test("upserts encrypted telemetry blobs and serves vault state", async () => {
    store = new SqliteRelayStore(":memory:");
    const hub = new MemoryVaultHub();
    const app = createApp({ store, hub });

    const hostRes = await app.request("/v1/vaults", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: VAULT_ID,
        deviceId: "host-1",
        role: "host",
        signPub: HOST_SIGN_PUB,
      }),
    });
    const { relayToken: hostToken } = (await hostRes.json()) as { relayToken: string };

    // First upload includes snapshot + bundle
    const put1 = await app.request("/v1/hosts/host-1/telemetry", {
      method: "PUT",
      headers: {
        authorization: `Bearer ${hostToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({
        snapshotBlob: "enc-snapshot-v1",
        bundleBlob: "enc-bundle-v1",
        alwaysOn: true,
      }),
    });
    expect(put1.status).toBe(200);

    // Heartbeat snapshot-only update preserves existing bundleBlob
    const put2 = await app.request("/v1/hosts/host-1/telemetry", {
      method: "PUT",
      headers: {
        authorization: `Bearer ${hostToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({
        snapshotBlob: "enc-snapshot-v2",
      }),
    });
    expect(put2.status).toBe(200);

    const stateRes = await app.request(`/v1/vaults/${VAULT_ID}/state`, {
      headers: { authorization: `Bearer ${hostToken}` },
    });
    expect(stateRes.status).toBe(200);
    const state = (await stateRes.json()) as {
      devices: Array<{
        deviceId: string;
        alwaysOn: boolean;
        online: boolean;
        snapshotBlob: string | null;
        bundleBlob: string | null;
      }>;
    };
    expect(state.devices).toHaveLength(1);
    expect(state.devices[0].snapshotBlob).toBe("enc-snapshot-v2");
    expect(state.devices[0].bundleBlob).toBe("enc-bundle-v1");
    expect(state.devices[0].alwaysOn).toBe(true);
    expect(state.devices[0].online).toBe(false);
  });

  test("paginates events with cursors and prunes beyond 100 events per device", async () => {
    const baseMs = Date.parse("2026-06-01T12:00:00.000Z");
    let nowMs = baseMs;
    store = new SqliteRelayStore(":memory:");
    const hub = new MemoryVaultHub();
    const app = createApp({ store, hub, now: () => new Date(nowMs) });

    const hostRes = await app.request("/v1/vaults", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: VAULT_ID,
        deviceId: "host-1",
        role: "host",
        signPub: HOST_SIGN_PUB,
      }),
    });
    const { relayToken: hostToken } = (await hostRes.json()) as { relayToken: string };

    // Insert 105 events; relay should prune down to latest 100
    for (let i = 0; i < 105; i++) {
      nowMs = baseMs + i * 1000;
      const res = await app.request("/v1/hosts/host-1/events", {
        method: "POST",
        headers: {
          authorization: `Bearer ${hostToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          eventId: `evt-${String(i).padStart(3, "0")}`,
          eventBlob: `enc-event-${i}`,
          createdAt: new Date(nowMs).toISOString(),
        }),
      });
      expect(res.status).toBe(201);
    }

    // Fetch first page of 40
    const page1Res = await app.request(`/v1/vaults/${VAULT_ID}/events?limit=40`, {
      headers: { authorization: `Bearer ${hostToken}` },
    });
    expect(page1Res.status).toBe(200);
    const page1 = (await page1Res.json()) as {
      events: Array<{ eventId: string; createdAt: string }>;
      nextCursor: string | null;
    };
    expect(page1.events).toHaveLength(40);
    expect(page1.events[0].eventId).toBe("evt-104");
    expect(page1.nextCursor).not.toBeNull();

    // Fetch remaining events using `before` cursor
    const page2Res = await app.request(
      `/v1/vaults/${VAULT_ID}/events?limit=100&before=${encodeURIComponent(page1.nextCursor!)}`,
      { headers: { authorization: `Bearer ${hostToken}` } }
    );
    const page2 = (await page2Res.json()) as {
      events: Array<{ eventId: string }>;
      nextCursor: string | null;
    };
    expect(page2.events).toHaveLength(60);
    expect(page2.events[page2.events.length - 1].eventId).toBe("evt-005");
    expect(page2.nextCursor).toBeNull();
  });
});
