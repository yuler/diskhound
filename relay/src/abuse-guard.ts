import type { Context, MiddlewareHandler } from "hono";
import { constantTimeEqual } from "./crypto";

export const DEFAULT_MAX_BODY_BYTES = 256 * 1024; // 256 KiB

export function extractBearerToken(headerValue: string | undefined): string | null {
  if (!headerValue) {
    return null;
  }
  const match = /^Bearer\s+(.+)$/i.exec(headerValue.trim());
  return match ? match[1].trim() : null;
}

export function clientIpKey(c: Context): string {
  const cfIp = c.req.header("cf-connecting-ip");
  if (cfIp) {
    return cfIp.trim();
  }
  const forwarded = c.req.header("x-forwarded-for");
  if (forwarded) {
    return forwarded.split(",")[0].trim();
  }
  return "anonymous";
}

/**
 * Verifies an optional relay-wide access token (`RELAY_ACCESS_TOKEN`) for open
 * endpoints such as `POST /v1/vaults` and `POST /v1/push/forward`.
 * Accepts either `X-Relay-Access-Token: <token>` or `Authorization: Bearer <token>`.
 */
export function hasValidAccessToken(c: Context, expectedToken: string | undefined): boolean {
  const trimmed = expectedToken?.trim();
  if (!trimmed) {
    return true;
  }
  const explicit = c.req.header("x-relay-access-token")?.trim();
  if (explicit && constantTimeEqual(explicit, trimmed)) {
    return true;
  }
  const bearer = extractBearerToken(c.req.header("authorization"));
  if (bearer && constantTimeEqual(bearer, trimmed)) {
    return true;
  }
  return false;
}

/**
 * Rejects oversized JSON payloads before they reach storage.
 */
export function createBodySizeLimitMiddleware(
  maxBytes = DEFAULT_MAX_BODY_BYTES
): MiddlewareHandler {
  return async (c, next) => {
    const method = c.req.method.toUpperCase();
    if (method === "POST" || method === "PUT" || method === "PATCH") {
      const contentLength = c.req.header("content-length");
      if (contentLength) {
        const parsed = Number(contentLength);
        if (Number.isFinite(parsed) && parsed > maxBytes) {
          return c.json({ error: "PAYLOAD_TOO_LARGE", maxBytes }, 413);
        }
      }
    }
    await next();
  };
}
