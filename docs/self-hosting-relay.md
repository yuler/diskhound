# Self-Hosting the Diskhound E2EE Relay

Deploy your own Diskhound relay with Docker Compose, bare-metal Bun, or Cloudflare Workers. All telemetry, events, commands, and push alerts are end-to-end encrypted (AES-256-GCM) with your Vault key before leaving your devices; the relay only routes opaque ciphertext.

See [docs/ios-remote-design.md](ios-remote-design.md) for the wire protocol and cryptographic design, and [docs/releasing.md](releasing.md) for release signing hygiene.

## 1. Docker Compose (1-Command Deployment)

```bash
cd relay
cp .env.example .env
docker compose up -d
```

Check health:

```bash
curl -fsS http://127.0.0.1:8787/health
# {"ok":true,"service":"diskhound-relay"}
```

To pull the prebuilt image from GitHub Container Registry without building locally:

```bash
docker compose pull && docker compose up -d --no-build
```

The compose stack mounts `./data:/data` for persistent SQLite storage (`/data/diskhound-relay.db`), runs as the non-root `bun` user, and restarts with `unless-stopped`.

### Environment Variables (`relay/.env.example`)

| Variable                    | Default                             | Purpose                                                                     |
| --------------------------- | ----------------------------------- | --------------------------------------------------------------------------- |
| `PORT`                      | `8787`                              | HTTP & WebSocket listen port                                                |
| `DATABASE_PATH`             | `/data/diskhound-relay.db`          | SQLite database file path (parent directory is created automatically)       |
| `PUSH_GATEWAY_URL`          | `https://relay.diskhound.yuler.dev` | Official Stateless Push Gateway URL for App Store iOS push notifications    |
| `PUSH_GATEWAY_TOKEN`        | *(empty)*                           | Optional bearer token if forwarding to a private push gateway               |
| `APNS_KEY_P8`               | *(unset)*                           | Optional PKCS#8 `.p8` PEM private key for direct APNs (self-compiled iOS)   |
| `APNS_KEY_ID`               | *(unset)*                           | 10-character Apple APNs Key ID (required with `APNS_KEY_P8`)                |
| `APNS_TEAM_ID`              | *(unset)*                           | 10-character Apple Developer Team ID (required with `APNS_KEY_P8`)          |
| `APNS_BUNDLE_ID`            | `dev.yuler.diskhound.ios`           | APNs `apns-topic` matching your iOS bundle identifier                       |
| `OFFLINE_SWEEP_INTERVAL_MS` | `300000`                            | Interval (ms) for checking stale `always_on` hosts (`0` disables the sweep) |

## 2. Bare-Metal Bun Deployment

Requires [Bun 1.3.3+](https://bun.sh):

```bash
cd relay
bun install --production
cp .env.example .env
# Edit .env (e.g. DATABASE_PATH=./data/diskhound-relay.db)
set -a && source .env && set +a
bun run start
```

For production Linux servers, supervise `bun run src/bun-server.ts` under `systemd` with `WorkingDirectory=/opt/diskhound/relay` and `EnvironmentFile=/opt/diskhound/relay/.env`.

## 3. Cloudflare Workers Deployment (Official Architecture)

The official relay runs on Cloudflare Workers with D1 (SQLite) and a hibernatable `VaultHubDO` Durable Object per vault.

1. Create the D1 database and update `database_id` in `relay/wrangler.toml`:
   ```bash
   cd relay
   bunx wrangler d1 create diskhound-relay
   ```
2. Apply the SQL schema to your D1 database:
   ```bash
   bunx wrangler d1 execute diskhound-relay --remote --file=src/schema.sql
   ```
3. Configure APNs secrets (never commit these to `wrangler.toml`):
   ```bash
   bunx wrangler secret put APNS_KEY_ID
   bunx wrangler secret put APNS_TEAM_ID
   bunx wrangler secret put APNS_KEY_P8
   ```
4. Uncomment the `routes` block in `relay/wrangler.toml` for your custom domain (e.g. `relay.diskhound.yuler.dev`) and deploy:
   ```bash
   bunx wrangler deploy
   ```

The `*/5 * * * *` cron trigger in `relay/wrangler.toml` automatically runs the `always_on` offline sweep every 5 minutes.

## 4. Reverse Proxy WebSocket Headers

Always terminate TLS in front of a self-hosted Bun/Docker relay and forward WebSocket upgrades on `/v1/ws`.

### Caddy

```caddyfile
relay.example.com {
    reverse_proxy 127.0.0.1:8787
}
```

Caddy proxies HTTP/1.1 WebSocket upgrades and `X-Forwarded-For` headers automatically.

### Nginx

```nginx
server {
    listen 443 ssl http2;
    server_name relay.example.com;

    location / {
        proxy_pass http://127.0.0.1:8787;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
}
```

## 5. Push Notifications: Official Gateway vs Direct APNs

| Mode                            | When to Use                                 | How It Works                                                                 |
| ------------------------------- | ------------------------------------------- | ---------------------------------------------------------------------------- |
| Official Stateless Gateway      | Official App Store / TestFlight iOS app     | Set `PUSH_GATEWAY_URL`. Self-hosted relay forwards only encrypted envelopes. |
| Direct APNs (`.p8` key)         | Self-compiled iOS app under your Apple Team | Set `APNS_KEY_P8`, `APNS_KEY_ID`, `APNS_TEAM_ID`, and your `APNS_BUNDLE_ID`. |
| Disabled (`NoopPushDispatcher`) | Polling / WebSocket-only monitoring         | Leave `PUSH_GATEWAY_URL` and `APNS_*` unset; live UI updates still work.     |

When using the Official Stateless Push Gateway (`POST /v1/push/forward`), the gateway validates the request, applies per-IP rate limiting, signs the APNs JWT with Diskhound's `.p8` key, and returns Apple's status. It persists zero rows and cannot decrypt `ciphertext`.

## 6. Pairing Devices to a Custom Relay URL

1. **CLI (`diskhound pair`)** — initialize a vault on your custom relay:
   ```bash
   diskhound pair --init --relay https://relay.example.com
   ```
   This prints a `diskhound://pair?v=1&relay=https%3A%2F%2Frelay.example.com&k=...&t=...` URI and terminal QR code. Join additional Macs with:
   ```bash
   diskhound pair "diskhound://pair?v=1&relay=..."
   diskhound remote status
   ```
2. **macOS GUI (`Diskhound.app`)** — open **Settings → Remote**, set the custom relay URL (or paste/scan the pairing URI), enable remote sync, and optionally enable `allow_remote` on specific `cleanup.toml` recipes.
3. **iOS App (`DiskhoundIOS`)** — open **Settings → Pair Device** and scan the QR code or paste the URI. The relay URL embedded in the pairing URI is saved automatically for that Vault.

## 7. iOS App Store / TestFlight Signing & Entitlements Audit Checklist

Before triggering `.github/workflows/testflight.yml` (via `workflow_dispatch` or by adding the `testflight` label to a PR), verify every item below alongside [docs/releasing.md](releasing.md):

| Check                     | Expected Configuration                                                                     |
| ------------------------- | ------------------------------------------------------------------------------------------ |
| Bundle Identifiers        | `dev.yuler.diskhound.ios`, `dev.yuler.diskhound.ios.nse`, `dev.yuler.diskhound.ios.widget` |
| App Group (all 3 targets) | `group.dev.yuler.diskhound` in App, NSE, and Widget entitlements                           |
| Keychain Access Group     | `$(AppIdentifierPrefix)dev.yuler.diskhound` shared across App, NSE, and Widget             |
| Push & Time-Sensitive     | `aps-environment` (`production` in distribution profile) + `time-sensitive` entitlement    |
| Signing Secrets (GitHub)  | `IOS_DEVELOPMENT_TEAM`, `IOS_DISTRIBUTION_CERT_P12_BASE64`, `IOS_DISTRIBUTION_CERT_PASSWORD` |
| Provisioning Profiles     | Managed automatically via Xcode `-allowProvisioningUpdates` + App Store Connect API Key    |
| App Store Connect API Key | `APP_STORE_CONNECT_API_KEY_BASE64`, `APP_STORE_CONNECT_KEY_ID`, `..._ISSUER_ID`            |
| Secret Hygiene            | Temporary keychain and `.p8` key are deleted in `if: always()`                             |
