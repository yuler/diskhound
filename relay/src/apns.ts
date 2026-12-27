import { base64ToBytes, bytesToBase64URL, toArrayBuffer } from "./crypto";
import type { PushDispatcher, PushDispatchResult, PushMessage } from "./types";

export type FetchLike = (input: string | URL | Request, init?: RequestInit) => Promise<Response>;

export interface ApnsDirectConfig {
  keyId: string;
  teamId: string;
  bundleId: string;
  privateKeyPem: string;
  fetchImpl?: FetchLike;
}

export interface GatewayPushConfig {
  gatewayUrl: string;
  gatewayToken?: string;
  fetchImpl?: FetchLike;
}

function stripPemHeaders(pem: string): string {
  return pem
    .replace(/\\n/g, "\n")
    .replace(/-----BEGIN [A-Z ]+-----/g, "")
    .replace(/-----END [A-Z ]+-----/g, "")
    .replace(/\s+/g, "");
}

function utf8Base64URL(input: string): string {
  return bytesToBase64URL(new TextEncoder().encode(input));
}

/**
 * Generates and caches ES256 APNs provider JWTs using WebCrypto (PKCS#8 `.p8` PEM).
 */
export class ApnsJwtSigner {
  private readonly keyId: string;
  private readonly teamId: string;
  private readonly privateKeyPem: string;
  private importedKey: CryptoKey | null = null;
  private cachedToken: { jwt: string; issuedAtMs: number } | null = null;

  constructor(keyId: string, teamId: string, privateKeyPem: string) {
    this.keyId = keyId;
    this.teamId = teamId;
    this.privateKeyPem = privateKeyPem;
  }

  private async getCryptoKey(): Promise<CryptoKey> {
    if (this.importedKey) {
      return this.importedKey;
    }
    const der = base64ToBytes(stripPemHeaders(this.privateKeyPem));
    this.importedKey = await crypto.subtle.importKey(
      "pkcs8",
      toArrayBuffer(der),
      { name: "ECDSA", namedCurve: "P-256" },
      false,
      ["sign"]
    );
    return this.importedKey;
  }

  async getToken(nowMs = Date.now()): Promise<string> {
    // Apple requires JWT iat < 60 minutes; rotate at 45 minutes.
    if (this.cachedToken && nowMs - this.cachedToken.issuedAtMs < 45 * 60 * 1000) {
      return this.cachedToken.jwt;
    }

    const iat = Math.floor(nowMs / 1000);
    const header = utf8Base64URL(JSON.stringify({ alg: "ES256", kid: this.keyId }));
    const claims = utf8Base64URL(JSON.stringify({ iss: this.teamId, iat }));
    const signingInput = `${header}.${claims}`;

    const key = await this.getCryptoKey();
    const signatureBuffer = await crypto.subtle.sign(
      { name: "ECDSA", hash: "SHA-256" },
      key,
      toArrayBuffer(new TextEncoder().encode(signingInput))
    );
    const jwt = `${signingInput}.${bytesToBase64URL(new Uint8Array(signatureBuffer))}`;
    this.cachedToken = { jwt, issuedAtMs: nowMs };
    return jwt;
  }
}

export function buildApnsPayload(message: PushMessage): Record<string, unknown> {
  if (message.envelope) {
    return {
      aps: {
        alert: {
          title: "Diskhound Alert",
          body: "Open Diskhound to view encrypted alert details.",
        },
        "mutable-content": 1,
        "interruption-level": message.interruptionLevel,
        sound: "default",
      },
      custom: {
        enc: {
          ciphertext: message.envelope.ciphertext,
          nonce: message.envelope.nonce,
          ...(message.envelope.tag ? { tag: message.envelope.tag } : {}),
          aad: message.envelope.aad,
        },
      },
    };
  }

  const fallback = message.fallbackAlert ?? {
    title: "Diskhound Alert",
    body: "Host status updated.",
    eventType: "alert",
    deviceId: "",
  };

  return {
    aps: {
      alert: {
        title: fallback.title,
        body: fallback.body,
      },
      "interruption-level": message.interruptionLevel,
      sound: "default",
    },
    custom: {
      eventType: fallback.eventType,
      deviceId: fallback.deviceId,
    },
  };
}

/**
 * Sends notifications directly to Apple's APNs HTTP/2 API (used by official Workers relay
 * and self-compiled iOS builds configured with their own `.p8` key).
 */
export class DirectApnsDispatcher implements PushDispatcher {
  private readonly signer: ApnsJwtSigner;
  private readonly bundleId: string;
  private readonly fetchImpl: FetchLike;

  constructor(config: ApnsDirectConfig) {
    this.signer = new ApnsJwtSigner(config.keyId, config.teamId, config.privateKeyPem);
    this.bundleId = config.bundleId;
    this.fetchImpl = config.fetchImpl ?? ((input, init) => fetch(input, init));
  }

  async send(message: PushMessage): Promise<PushDispatchResult> {
    const jwt = await this.signer.getToken();
    const host =
      message.apnsEnv === "production"
        ? "https://api.push.apple.com"
        : "https://api.sandbox.push.apple.com";
    const url = `${host}/3/device/${encodeURIComponent(message.apnsToken)}`;

    const headers: Record<string, string> = {
      authorization: `bearer ${jwt}`,
      "apns-topic": this.bundleId,
      "apns-push-type": "alert",
      "apns-priority": message.interruptionLevel === "passive" ? "5" : "10",
      "content-type": "application/json",
    };
    if (message.collapseId) {
      headers["apns-collapse-id"] = message.collapseId;
    }

    const response = await this.fetchImpl(url, {
      method: "POST",
      headers,
      body: JSON.stringify(buildApnsPayload(message)),
    });

    if (response.ok) {
      return { ok: true, status: response.status };
    }

    let reason: string | undefined;
    try {
      const parsed = (await response.json()) as { reason?: string };
      reason = parsed.reason;
    } catch {
      reason = response.statusText || undefined;
    }
    return { ok: false, status: response.status, reason };
  }
}

/**
 * Forwards encrypted alert envelopes from a self-hosted relay to the Official Stateless
 * Push Gateway (`POST /v1/push/forward`).
 */
export class OfficialGatewayPushDispatcher implements PushDispatcher {
  private readonly gatewayUrl: string;
  private readonly gatewayToken?: string;
  private readonly fetchImpl: FetchLike;

  constructor(config: GatewayPushConfig) {
    this.gatewayUrl = config.gatewayUrl.replace(/\/+$/, "");
    this.gatewayToken = config.gatewayToken;
    this.fetchImpl = config.fetchImpl ?? ((input, init) => fetch(input, init));
  }

  async send(message: PushMessage): Promise<PushDispatchResult> {
    if (!message.envelope) {
      return {
        ok: false,
        status: 400,
        reason: "GATEWAY_REQUIRES_ENCRYPTED_ENVELOPE",
      };
    }

    const headers: Record<string, string> = { "content-type": "application/json" };
    if (this.gatewayToken) {
      headers.authorization = `Bearer ${this.gatewayToken}`;
    }

    const response = await this.fetchImpl(`${this.gatewayUrl}/v1/push/forward`, {
      method: "POST",
      headers,
      body: JSON.stringify({
        apnsToken: message.apnsToken,
        apnsEnv: message.apnsEnv,
        interruptionLevel: message.interruptionLevel,
        collapseId: message.collapseId,
        ciphertext: message.envelope.ciphertext,
        nonce: message.envelope.nonce,
        tag: message.envelope.tag,
        aad: message.envelope.aad,
      }),
    });

    if (response.ok) {
      return { ok: true, status: response.status };
    }

    let reason: string | undefined;
    try {
      const parsed = (await response.json()) as { error?: string; reason?: string };
      reason = parsed.reason ?? parsed.error;
    } catch {
      reason = response.statusText || undefined;
    }
    return { ok: false, status: response.status, reason };
  }
}

export class NoopPushDispatcher implements PushDispatcher {
  async send(_message: PushMessage): Promise<PushDispatchResult> {
    return { ok: true, status: 204, reason: "PUSH_DISABLED" };
  }
}
