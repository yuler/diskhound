import type { Hono } from "hono";
import { clientIpKey, hasValidAccessToken } from "./abuse-guard";
import { ForwardPushRequestSchema } from "./types";
import type { PushDispatcher } from "./types";

export interface RateLimiterOptions {
  maxRequests: number;
  windowMs: number;
}

export class SlidingWindowRateLimiter {
  private readonly maxRequests: number;
  private readonly windowMs: number;
  private readonly buckets = new Map<string, number[]>();

  constructor(options: RateLimiterOptions) {
    this.maxRequests = options.maxRequests;
    this.windowMs = options.windowMs;
  }

  allow(key: string, nowMs = Date.now()): boolean {
    const cutoff = nowMs - this.windowMs;
    const existing = this.buckets.get(key) ?? [];
    const recent = existing.filter((ts) => ts > cutoff);
    if (recent.length >= this.maxRequests) {
      this.buckets.set(key, recent);
      return false;
    }
    recent.push(nowMs);
    this.buckets.set(key, recent);
    return true;
  }
}

/**
 * Registers the stateless Official Push Gateway (`POST /v1/push/forward`).
 * Performs zero database writes and applies sliding-window rate limiting per client IP.
 */
export function registerPushGatewayRoute(
  app: Hono,
  options: {
    pushDispatcher: PushDispatcher;
    accessToken?: string;
    rateLimit?: RateLimiterOptions;
    rateLimiter?: SlidingWindowRateLimiter;
    now: () => Date;
  }
): void {
  const limiter =
    options.rateLimiter ??
    new SlidingWindowRateLimiter(options.rateLimit ?? { maxRequests: 60, windowMs: 60_000 });

  app.post("/v1/push/forward", async (c) => {
    if (!hasValidAccessToken(c, options.accessToken)) {
      return c.json({ error: "INVALID_ACCESS_TOKEN" }, 403);
    }
    const ip = clientIpKey(c);
    if (!limiter.allow(ip, options.now().getTime())) {
      return c.json({ error: "RATE_LIMITED" }, 429);
    }

    let rawBody: unknown;
    try {
      rawBody = await c.req.json();
    } catch {
      return c.json({ error: "INVALID_JSON" }, 400);
    }
    const parsed = ForwardPushRequestSchema.safeParse(rawBody);
    if (!parsed.success) {
      return c.json({ error: "VALIDATION_ERROR", details: parsed.error.flatten() }, 400);
    }

    const result = await options.pushDispatcher.send({
      apnsToken: parsed.data.apnsToken,
      apnsEnv: parsed.data.apnsEnv,
      interruptionLevel: parsed.data.interruptionLevel,
      collapseId: parsed.data.collapseId,
      envelope: {
        ciphertext: parsed.data.ciphertext,
        nonce: parsed.data.nonce,
        tag: parsed.data.tag,
        aad: parsed.data.aad,
      },
    });

    if (!result.ok) {
      const status = result.status >= 400 && result.status < 600 ? result.status : 502;
      return c.json(
        { ok: false, apnsStatus: result.status, reason: result.reason ?? "APNS_ERROR" },
        status as 400 | 403 | 410 | 429 | 502
      );
    }

    return c.json({ ok: true, apnsStatus: result.status }, 200);
  });
}
