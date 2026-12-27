import { afterEach, describe, expect, test } from "bun:test";
import { OfficialGatewayPushDispatcher } from "../src/apns";
import { startBunServer } from "../src/bun-server";
import type { RunningBunRelay } from "../src/bun-server";
import type { PushDispatcher, PushDispatchResult, PushMessage } from "../src/types";

const VAULT_ID = "e".repeat(64);
const HOST_SIGN_PUB = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
const CLIENT_SIGN_PUB = "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB";
const APNS_TOKEN = "f0e1d2c3b4a5968778695a4b3c2d1e0f";

class MockApnsDispatcher implements PushDispatcher {
  readonly sent: PushMessage[] = [];
  nextResult: PushDispatchResult = { ok: true, status: 200 };

  async send(message: PushMessage): Promise<PushDispatchResult> {
    this.sent.push(message);
    return this.nextResult;
  }
}

describe("self-hosted relay -> official stateless push gateway e2e", () => {
  let officialGateway: RunningBunRelay | null = null;
  let selfHostedRelay: RunningBunRelay | null = null;

  afterEach(() => {
    selfHostedRelay?.stop();
    selfHostedRelay = null;
    officialGateway?.stop();
    officialGateway = null;
  });

  test("forwards encrypted alert from self-hosted relay through stateless push gateway to APNs", async () => {
    const mockApns = new MockApnsDispatcher();

    // 1. Official Stateless Push Gateway (holds APNs credentials, persists nothing)
    officialGateway = startBunServer({
      port: 0,
      hostname: "127.0.0.1",
      dbPath: ":memory:",
      pushDispatcher: mockApns,
      offlineSweepIntervalMs: 0,
    });

    // 2. Self-Hosted Relay pointed at the Official Push Gateway
    selfHostedRelay = startBunServer({
      port: 0,
      hostname: "127.0.0.1",
      dbPath: ":memory:",
      pushDispatcher: new OfficialGatewayPushDispatcher({
        gatewayUrl: officialGateway.url,
      }),
      offlineSweepIntervalMs: 0,
    });

    // Sanity check both /health endpoints
    const [gwHealth, selfHealth] = await Promise.all([
      fetch(`${officialGateway.url}/health`),
      fetch(`${selfHostedRelay.url}/health`),
    ]);
    expect(gwHealth.status).toBe(200);
    expect(selfHealth.status).toBe(200);

    // 3. Create vault + host on Self-Hosted Relay
    const createVaultRes = await fetch(`${selfHostedRelay.url}/v1/vaults`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: VAULT_ID,
        deviceId: "mac-studio-selfhost",
        role: "host",
        signPub: HOST_SIGN_PUB,
        alwaysOn: true,
      }),
    });
    expect(createVaultRes.status).toBe(201);
    const { relayToken: hostToken } = (await createVaultRes.json()) as { relayToken: string };

    // 4. Mint join token and pair iOS client on Self-Hosted Relay
    const joinTokenRes = await fetch(`${selfHostedRelay.url}/v1/vaults/${VAULT_ID}/join-tokens`, {
      method: "POST",
      headers: { authorization: `Bearer ${hostToken}` },
    });
    expect(joinTokenRes.status).toBe(201);
    const { joinToken } = (await joinTokenRes.json()) as { joinToken: string };

    const pairClientRes = await fetch(`${selfHostedRelay.url}/v1/vaults/${VAULT_ID}/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        joinToken,
        deviceId: "iphone-16-pro",
        role: "client",
        signPub: CLIENT_SIGN_PUB,
      }),
    });
    expect(pairClientRes.status).toBe(201);
    const { relayToken: clientToken } = (await pairClientRes.json()) as { relayToken: string };

    // 5. Register iOS APNs token on Self-Hosted Relay
    const pushTokenRes = await fetch(
      `${selfHostedRelay.url}/v1/clients/iphone-16-pro/push-token`,
      {
        method: "PUT",
        headers: {
          authorization: `Bearer ${clientToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          apnsToken: APNS_TOKEN,
          apnsEnv: "production",
        }),
      }
    );
    expect(pushTokenRes.status).toBe(200);

    // 6. Host posts an E2EE critical alert event (opaque ciphertext only)
    const encryptedEnvelope = {
      ciphertext: "ZW5jcnlwdGVkLWNyaXRpY2FsLWRpc2stYWxlcnQ",
      nonce: "bm9uY2UtOTZiaXQtMTI",
      tag: "Z2NtLXRhZy0xMjhiaXQ",
      aad: `${VAULT_ID}|mac-studio-selfhost|push|v1`,
    };

    const eventRes = await fetch(
      `${selfHostedRelay.url}/v1/hosts/mac-studio-selfhost/events`,
      {
        method: "POST",
        headers: {
          authorization: `Bearer ${hostToken}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          eventId: "evt-critical-001",
          eventBlob: JSON.stringify({
            v: 1,
            nonce: "ZXZlbnQtbm9uY2UtMQ",
            ciphertext: "ZW5jcnlwdGVkLWV2ZW50LWJsb2I",
            tag: "ZXZlbnQtdGFnLTE",
            aad: `${VAULT_ID}|mac-studio-selfhost|event|v1`,
          }),
          push: {
            interruptionLevel: "time-sensitive",
            collapseId: "critical-mac-studio",
            envelope: encryptedEnvelope,
          },
        }),
      }
    );
    expect(eventRes.status).toBe(201);
    const eventBody = (await eventRes.json()) as {
      eventId: string;
      pushSent: number;
    };
    expect(eventBody.eventId).toBe("evt-critical-001");
    expect(eventBody.pushSent).toBe(1);

    // 7. Verify Official Push Gateway forwarded the exact E2EE envelope with zero plaintext
    expect(mockApns.sent).toHaveLength(1);
    const forwarded = mockApns.sent[0];
    expect(forwarded.apnsToken).toBe(APNS_TOKEN);
    expect(forwarded.apnsEnv).toBe("production");
    expect(forwarded.interruptionLevel).toBe("time-sensitive");
    expect(forwarded.collapseId).toBe("critical-mac-studio");
    expect(forwarded.envelope).toEqual(encryptedEnvelope);
    expect(forwarded.fallbackAlert).toBeUndefined();

    // 8. Verify Official Push Gateway persisted ZERO rows in any table
    const gatewayCounts = officialGateway.store.db
      .prepare(
        `SELECT
           (SELECT COUNT(*) FROM vaults) AS vaults,
           (SELECT COUNT(*) FROM devices) AS devices,
           (SELECT COUNT(*) FROM telemetry_latest) AS telemetry_latest,
           (SELECT COUNT(*) FROM events) AS events,
           (SELECT COUNT(*) FROM commands) AS commands,
           (SELECT COUNT(*) FROM push_tokens) AS push_tokens`
      )
      .get() as Record<string, number>;
    expect(gatewayCounts).toEqual({
      vaults: 0,
      devices: 0,
      telemetry_latest: 0,
      events: 0,
      commands: 0,
      push_tokens: 0,
    });
  });
});
