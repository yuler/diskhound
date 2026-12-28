import { afterEach, describe, expect, test } from "bun:test";
import { startBunServer } from "../src/bun-server";
import type { RunningBunRelay } from "../src/bun-server";
import type { EncryptedEnvelope, RelayWSFrame } from "../src/types";

const VAULT_ID = "b".repeat(64);
const HOST_SIGN_PUB = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
const CLIENT_SIGN_PUB = "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB";

const SAMPLE_ENVELOPE: EncryptedEnvelope = {
  v: 1,
  nonce: "AAAAAAAAAAAAAAAA",
  ciphertext: "Y2lwaGVydGV4dA",
  tag: "CCCCCCCCCCCCCCCCCCCCCC",
  aad: `${VAULT_ID}|host-1|command|v1`,
};

class TestWSClient {
  readonly ws: WebSocket;
  private readonly queue: RelayWSFrame[] = [];
  private readonly waiters: Array<(frame: RelayWSFrame) => void> = [];

  private constructor(ws: WebSocket) {
    this.ws = ws;
    ws.addEventListener("message", (event) => {
      const frame = JSON.parse(String(event.data)) as RelayWSFrame;
      const waiter = this.waiters.shift();
      if (waiter) {
        waiter(frame);
      } else {
        this.queue.push(frame);
      }
    });
  }

  static connect(url: string): Promise<TestWSClient> {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(url);
      const client = new TestWSClient(ws);
      const onOpen = () => {
        ws.removeEventListener("error", onError);
        resolve(client);
      };
      const onError = () => {
        ws.removeEventListener("open", onOpen);
        reject(new Error(`Failed to open WebSocket: ${url}`));
      };
      ws.addEventListener("open", onOpen, { once: true });
      ws.addEventListener("error", onError, { once: true });
    });
  }

  send(frame: RelayWSFrame): void {
    this.ws.send(JSON.stringify(frame));
  }

  nextFrame(timeoutMs = 3000): Promise<RelayWSFrame> {
    const queued = this.queue.shift();
    if (queued) {
      return Promise.resolve(queued);
    }
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const idx = this.waiters.indexOf(onFrame);
        if (idx >= 0) {
          this.waiters.splice(idx, 1);
        }
        reject(new Error("Timed out waiting for WebSocket frame"));
      }, timeoutMs);

      const onFrame = (frame: RelayWSFrame) => {
        clearTimeout(timer);
        resolve(frame);
      };
      this.waiters.push(onFrame);
    });
  }

  close(): void {
    this.ws.close();
  }
}

describe("realtime WebSocket presence, command dispatch, cancel, and offline 409", () => {
  let relay: RunningBunRelay | null = null;

  afterEach(() => {
    relay?.stop();
    relay = null;
  });

  test("full command lifecycle, cancel, and 409 HOST_OFFLINE on disconnect", async () => {
    relay = startBunServer({
      port: 0,
      hostname: "127.0.0.1",
      dbPath: ":memory:",
      offlineSweepIntervalMs: 0,
    });

    // 1. Create vault with host and pair iOS client
    const hostRes = await fetch(`${relay.url}/v1/vaults`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: VAULT_ID,
        deviceId: "host-1",
        role: "host",
        signPub: HOST_SIGN_PUB,
      }),
    });
    expect(hostRes.status).toBe(201);
    const { relayToken: hostToken } = (await hostRes.json()) as { relayToken: string };

    const jtRes = await fetch(`${relay.url}/v1/vaults/${VAULT_ID}/join-tokens`, {
      method: "POST",
      headers: { authorization: `Bearer ${hostToken}` },
    });
    const { joinToken } = (await jtRes.json()) as { joinToken: string };

    const clientRes = await fetch(`${relay.url}/v1/vaults/${VAULT_ID}/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        joinToken,
        deviceId: "ios-1",
        role: "client",
        signPub: CLIENT_SIGN_PUB,
      }),
    });
    expect(clientRes.status).toBe(201);
    const { relayToken: clientToken } = (await clientRes.json()) as { relayToken: string };

    // 2. Connect iOS client first, then host; iOS receives presence.changed(online: true)
    const iosWS = await TestWSClient.connect(
      `${relay.wsUrl}?token=${encodeURIComponent(clientToken)}`
    );
    const hostWS = await TestWSClient.connect(
      `${relay.wsUrl}?token=${encodeURIComponent(hostToken)}`
    );

    const onlineFrame = await iosWS.nextFrame();
    expect(onlineFrame.type).toBe("presence.changed");
    if (onlineFrame.type === "presence.changed") {
      expect(onlineFrame.deviceId).toBe("host-1");
      expect(onlineFrame.online).toBe(true);
    }

    // 3. Dispatch command from iOS -> host receives command.dispatch
    const dispatchRes = await fetch(`${relay.url}/v1/hosts/host-1/commands`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${clientToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({
        commandId: "cmd-run-1",
        envelope: SAMPLE_ENVELOPE,
      }),
    });
    expect(dispatchRes.status).toBe(202);

    const hostDispatchFrame = await hostWS.nextFrame();
    expect(hostDispatchFrame.type).toBe("command.dispatch");
    if (hostDispatchFrame.type === "command.dispatch") {
      expect(hostDispatchFrame.commandId).toBe("cmd-run-1");
      expect(hostDispatchFrame.envelope).toEqual(SAMPLE_ENVELOPE);
    }

    // 4. Host streams ack -> progress -> result, and iOS receives all three
    hostWS.send({
      type: "command.ack",
      commandId: "cmd-run-1",
      deviceId: "host-1",
      timestamp: new Date().toISOString(),
    });
    const ackFrame = await iosWS.nextFrame();
    expect(ackFrame.type).toBe("command.ack");

    hostWS.send({
      type: "command.progress",
      commandId: "cmd-run-1",
      deviceId: "host-1",
      envelope: SAMPLE_ENVELOPE,
    });
    const progressFrame = await iosWS.nextFrame();
    expect(progressFrame.type).toBe("command.progress");

    hostWS.send({
      type: "command.result",
      commandId: "cmd-run-1",
      deviceId: "host-1",
      status: "succeeded",
      envelope: SAMPLE_ENVELOPE,
    });
    const resultFrame = await iosWS.nextFrame();
    expect(resultFrame.type).toBe("command.result");
    if (resultFrame.type === "command.result") {
      expect(resultFrame.status).toBe("succeeded");
    }

    // 5. Cancel flow: dispatch second command and cancel it
    const dispatch2Res = await fetch(`${relay.url}/v1/hosts/host-1/commands`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${clientToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({
        commandId: "cmd-cancel-2",
        envelope: SAMPLE_ENVELOPE,
      }),
    });
    expect(dispatch2Res.status).toBe(202);
    const secondDispatch = await hostWS.nextFrame();
    expect(secondDispatch.type).toBe("command.dispatch");

    const cancelRes = await fetch(`${relay.url}/v1/hosts/host-1/commands/cmd-cancel-2/cancel`, {
      method: "POST",
      headers: { authorization: `Bearer ${clientToken}` },
    });
    expect(cancelRes.status).toBe(202);

    const cancelFrame = await hostWS.nextFrame();
    expect(cancelFrame.type).toBe("command.cancel");
    if (cancelFrame.type === "command.cancel") {
      expect(cancelFrame.commandId).toBe("cmd-cancel-2");
    }

    // 6. Disconnect host -> iOS receives offline event & subsequent command returns 409 HOST_OFFLINE
    hostWS.close();
    const offlineFrame = await iosWS.nextFrame();
    expect(offlineFrame.type).toBe("presence.changed");
    if (offlineFrame.type === "presence.changed") {
      expect(offlineFrame.deviceId).toBe("host-1");
      expect(offlineFrame.online).toBe(false);
    }

    const offlineDispatchRes = await fetch(`${relay.url}/v1/hosts/host-1/commands`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${clientToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({
        commandId: "cmd-offline-3",
        envelope: SAMPLE_ENVELOPE,
      }),
    });
    expect(offlineDispatchRes.status).toBe(409);
    const offlineBody = (await offlineDispatchRes.json()) as { error: string };
    expect(offlineBody.error).toBe("HOST_OFFLINE");

    iosWS.close();
  });

  test("isolates events and command status updates across vaults", async () => {
    const relay = startBunServer({ port: 0, dbPath: ":memory:", offlineSweepIntervalMs: 0 });
    try {

    const vaultA = "3333333333333333333333333333333333333333333333333333333333333333";
    const vaultB = "4444444444444444444444444444444444444444444444444444444444444444";

    const createARes = await fetch(`${relay.url}/v1/vaults`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: vaultA,
        deviceId: "host-a",
        role: "host",
        signPub: "host_a_pub_key_1234567890",
      }),
    });
    const hostAToken = ((await createARes.json()) as { relayToken: string }).relayToken;

    const joinARes = await fetch(`${relay.url}/v1/vaults/${vaultA}/join-tokens`, {
      method: "POST",
      headers: { authorization: `Bearer ${hostAToken}` },
    });
    const { joinToken } = (await joinARes.json()) as { joinToken: string };

    const clientARes = await fetch(`${relay.url}/v1/vaults/${vaultA}/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        joinToken,
        deviceId: "ios-a",
        role: "client",
        signPub: "ios_a_pub_key_1234567890",
      }),
    });
    const clientAToken = ((await clientARes.json()) as { relayToken: string }).relayToken;

    const createBRes = await fetch(`${relay.url}/v1/vaults`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        vaultId: vaultB,
        deviceId: "host-b",
        role: "host",
        signPub: "host_b_pub_key_1234567890",
      }),
    });
    const hostBToken = ((await createBRes.json()) as { relayToken: string }).relayToken;

    // Vault A posts event "evt-shared", Vault B tries to overwrite same eventId
    expect(
      (
        await fetch(`${relay.url}/v1/hosts/host-a/events`, {
          method: "POST",
          headers: {
            authorization: `Bearer ${hostAToken}`,
            "content-type": "application/json",
          },
          body: JSON.stringify({ eventId: "evt-shared", eventBlob: "vault-a-blob" }),
        })
      ).status
    ).toBe(201);

    expect(
      (
        await fetch(`${relay.url}/v1/hosts/host-b/events`, {
          method: "POST",
          headers: {
            authorization: `Bearer ${hostBToken}`,
            "content-type": "application/json",
          },
          body: JSON.stringify({ eventId: "evt-shared", eventBlob: "vault-b-blob" }),
        })
      ).status
    ).toBe(201);

    const eventsARes = await fetch(`${relay.url}/v1/vaults/${vaultA}/events`, {
      headers: { authorization: `Bearer ${clientAToken}` },
    });
    const eventsA = (await eventsARes.json()) as { events: { eventId: string; eventBlob: string }[] };
    expect(eventsA.events.length).toBe(1);
    expect(eventsA.events[0].eventBlob).toBe("vault-a-blob");

    // Vault A dispatches command "cmd-shared", Vault B host tries to forge command.result
    const hostAWS = await TestWSClient.connect(`${relay.wsUrl}?token=${encodeURIComponent(hostAToken)}`);
    const hostBWS = await TestWSClient.connect(`${relay.wsUrl}?token=${encodeURIComponent(hostBToken)}`);
    await new Promise((r) => setTimeout(r, 40));

    const dispatchRes = await fetch(`${relay.url}/v1/hosts/host-a/commands`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${clientAToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ commandId: "cmd-shared", envelope: SAMPLE_ENVELOPE }),
    });
    expect(dispatchRes.status).toBe(202);
    await hostAWS.nextFrame();

    hostBWS.send({
      type: "command.result",
      commandId: "cmd-shared",
      deviceId: "host-b",
      status: "failed",
      envelope: SAMPLE_ENVELOPE,
    });
    await new Promise((r) => setTimeout(r, 60));

    const cmd = await relay.store.getCommand(vaultA, "host-a", "cmd-shared");
    expect(cmd?.status).toBe("dispatched");
    expect(cmd?.resultBlob).toBeNull();

    hostAWS.close();
    hostBWS.close();
    } finally {
      relay.stop();
    }
  });
});
