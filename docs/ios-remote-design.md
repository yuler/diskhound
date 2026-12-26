# Diskhound iOS Companion & E2EE Relay Design

Architecture, cryptography, wire protocol, security guardrails, and phased roadmap for monitoring multiple Diskhound hosts from an iOS companion app across networks, receiving anomaly push alerts, and triggering allowlisted emergency cleanups.

## 1. Goals and Scope

- **Public distribution**: Open-source monorepo with an official App Store iOS app, an official lightweight hosted relay, and first-class self-hosting.
- **Desktop targets**: Phases 1–3 target multiple **macOS** hosts (`Diskhound.app` + `diskhound` CLI). Protocol and relay are OS-agnostic so Linux and Windows agents can join later without server changes.
- **Monitoring scope**: Diskhound core metrics only — hard-available space, APFS purgeable space, VM swap usage, sudden drop (`spike`) attribution, watched directory deltas, and cleanup history.
- **Emergency actions**: Allowlisted playbooks from the host's `cleanup.toml`, plus on-demand scan refresh. Arbitrary shell execution and remote file deletion are out of scope.
- **iOS v1 scope**: Multi-device dashboard, device detail (24h/7d Swift Charts + event timeline), live cleanup feedback with mid-run cancel and reclaimed-byte delta, WidgetKit Home/Lock Screen widgets, and interactive push quick actions.

## 2. System Topology and Monorepo Layout

```text
[macOS / PC Agent] ──(1) E2EE heartbeat, bundle & WS──▶ [Hono Relay (CF Workers | Bun + SQLite)]
                                                              │
       ┌────────(2) Encrypted alert envelope ─────────────────┤
       ▼                                                      ▼
[Official Push Gateway] ──▶ [APNs] ──▶ [iOS NSE decrypts]   [iOS App & WidgetKit]
                                              │               │
       ◀────────(3) Signed E2EE command (WS) ─┴───────────────┘
[macOS allowlisted cleanup.toml] ──(4) Live progress & result──▶ [iOS App]
```

| Path      | Responsibility                                                                       |
| --------- | ------------------------------------------------------------------------------------ |
| `shared/` | Multiplatform SwiftPM (`DiskhoundSync`): DTOs, HKDF/AES-GCM, Ed25519, pairing URI    |
| `relay/`  | TypeScript Hono backend: Cloudflare Workers (D1 + Durable Objects) & Bun/Docker      |
| `macos/`  | Existing macOS app + CLI, extended with sync client, WS runner, and `diskhound pair` |
| `ios/`    | SwiftUI iOS 17+ app via XcodeGen (`project.yml`): App, NSE, and WidgetKit targets    |

## 3. Accountless Vault and E2EE Cryptography

No user registration or passwords are required. Devices form a **Vault** bound by a 256-bit random `vaultKey` (backed up via iCloud Keychain on Apple devices so switching iPhones preserves access).

### Key Derivation (HKDF-SHA256)

| Derived Key    | HKDF Info                | Usage                                                           |
| -------------- | ------------------------ | --------------------------------------------------------------- |
| `vaultId`      | `diskhound/v1/vault-id`  | 32-byte hex routing ID sent to relay (relay never sees raw key) |
| `telemetryKey` | `diskhound/v1/telemetry` | AES-256-GCM key for snapshots, bundles, and event payloads      |
| `commandKey`   | `diskhound/v1/command`   | AES-256-GCM key for remote commands and execution feedback      |
| `pushKey`      | `diskhound/v1/push`      | AES-256-GCM key for APNs alert envelopes decrypted by NSE       |

### Per-Device Identity and Revocation

- Each device (host or mobile) generates a `deviceId` (UUID), an **Ed25519** signing keypair (`deviceSignPub`, `deviceSignPriv`), and receives a per-device bearer `relayToken` (stored as SHA-256 hash on the relay).
- Removing a lost phone or retired Mac revokes its `relayToken` immediately. Rotating `vaultKey` creates a new vault and re-pairs remaining devices on suspected key compromise.
- Every ciphertext uses AES-256-GCM with a random 96-bit nonce and Associated Data (`AAD = vaultId || deviceId || payloadType || schemaVersion`) to prevent cross-device or cross-type substitution.
- Remote commands carry `(commandId, targetDeviceId, issuedAt, expiresAt)`, signed with `deviceSignPriv` (verified against the encrypted vault member list) and encrypted with `commandKey`. Hosts reject commands older than 60 s or replayed `commandId`s.

### Bidirectional Pairing Flow

Either **iOS** or **macOS/CLI** can create a Vault:

1. Creator generates `vaultKey`, derives `vaultId`, registers itself on the chosen relay (official or custom URL), and exports a QR code plus copyable URI:
   ```text
   diskhound://pair?v=1&relay=<url>&k=<base64url(vaultKey)>&t=<shortLivedJoinToken>
   ```
2. `t` is a 10-minute single-use relay enrollment token authorizing the new device to register its `deviceId`, `role` (`host` or `client`), and `deviceSignPub` under `vaultId`.
3. macOS GUI can scan/paste a URI or show a QR code. Headless/SSH machines (and future Linux agents) use `diskhound pair <uri>` to join or `diskhound pair --init` to print the URI and terminal QR code.

## 4. Telemetry Data Model and Storage

Because the relay cannot decrypt payloads to aggregate time series, **each host pre-aggregates compact E2EE blobs** locally before upload:

| Payload           | Cadence                       | Size    | Plaintext Contents (before AES-256-GCM)                                 |
| ----------------- | ----------------------------- | ------- | ----------------------------------------------------------------------- |
| `SnapshotPayload` | 1–5 min heartbeat + on change | ~0.5 KB | `DiskSnapshot`, alert level, host, OS, `remoteControlEnabled`, alwaysOn |
| `DetailBundle`    | 5–15 min + after scan/cleanup | 8–15 KB | 24h (1h) & 7d (6h) disk/swap points, dir deltas, cleanup metadata       |
| `EventPayload`    | Immediate on alert/spike/run  | ~1 KB   | `DiskhoundEvent` (`type`, `severity`, `title`, `summary`, attribution)  |
| `CommandPayload`  | On user action                | ~0.5 KB | Action (`refresh`, `cleanup.run`, `cleanup.cancel`), `recipeId`, expiry |
| `CommandResult`   | Live progress + completion    | 1–2 KB  | State (`running`, `succeeded`, `failed`, `canceled`), exit code, freed  |

**Cleanup metadata rule**: `DetailBundle` contains only `{ id, name, description, risk, estimatedReclaimableBytes, allowRemote, isCustom, pinnedQuickAction }` — **never** the shell `command` string from `cleanup.toml`.

### Relay Database Schema (Shared D1 / SQLite)

| Table              | Key Columns                                                                            | Retention / Notes                                   |
| ------------------ | -------------------------------------------------------------------------------------- | --------------------------------------------------- |
| `vaults`           | `vault_id PK`, `created_at`                                                            | Opaque routing namespace                            |
| `devices`          | `device_id PK`, `vault_id`, `role`, `token_hash`, `sign_pub`, `always_on`, `last_seen` | Per-device revocation & offline presence tracking   |
| `telemetry_latest` | `device_id PK`, `vault_id`, `snapshot_blob`, `bundle_blob`, `updated_at`               | Overwritten in place for instant iOS & Widget loads |
| `events`           | `event_id PK`, `vault_id`, `device_id`, `event_blob`, `created_at`                     | Rolling 30-day TTL or latest 100 events per device  |
| `commands`         | `command_id PK`, `vault_id`, `target_device_id`, `cmd_blob`, `status`, `result_blob`   | 24h audit TTL; 60s dispatch validity                |
| `push_tokens`      | `device_id PK`, `vault_id`, `apns_token`, `apns_env`, `updated_at`                     | One APNs token per paired iOS client                |

## 5. Relay API, Realtime Channel, and Dual Runtime

### HTTP and WebSocket Contract

| Endpoint                          | Actor        | Purpose                                                               |
| --------------------------------- | ------------ | --------------------------------------------------------------------- |
| `POST /v1/vaults`                 | Creator      | Register `vault_id` + creator device; returns `relayToken`            |
| `POST /v1/vaults/:id/join-tokens` | Paired dev   | Mint 10-minute single-use `shortLivedJoinToken`                       |
| `POST /v1/vaults/:id/devices`     | New device   | Redeem join token to register `device_id` + `sign_pub`                |
| `DELETE /v1/devices/:deviceId`    | Paired dev   | Revoke a single device token immediately                              |
| `PUT /v1/hosts/:id/telemetry`     | Host         | Upsert encrypted `snapshot_blob` & optional `bundle_blob`             |
| `POST /v1/hosts/:id/events`       | Host         | Store encrypted `event_blob` and trigger encrypted APNs push          |
| `GET /v1/vaults/:id/state`        | iOS / Widget | Fetch presence + `telemetry_latest` blobs for all vault hosts         |
| `GET /v1/vaults/:id/events`       | iOS          | Cursor-paginated encrypted event timeline (`since`, `limit`)          |
| `PUT /v1/clients/:id/push-token`  | iOS          | Register/refresh APNs token + environment (`production` or `sandbox`) |
| `POST /v1/hosts/:id/commands`     | iOS / NSE    | Dispatch signed E2EE command; returns `409 HOST_OFFLINE` if offline   |
| `WS /v1/ws`                       | Host & iOS   | Persistent authenticated socket for presence, commands, and progress  |

### WebSocket Frames and Offline Policy

- **Relay → Host**: `command.dispatch`, `command.cancel`, `ping`
- **Host → Relay**: `command.ack`, `command.progress`, `command.result`, `pong`
- **Relay → iOS**: `presence.changed`, `telemetry.updated`, `command.progress`, `command.result`
- A host is **online** only while holding a live WebSocket with recent heartbeat (`last_seen` within 2× heartbeat interval). Offline/sleeping hosts show an **Offline** badge in iOS with remote cleanups disabled; the relay rejects commands with `409 HOST_OFFLINE` and **never queues** cleanups for delayed wake execution.
- Offline push alerts default to **off** (laptops routinely sleep). Hosts marked `always_on = true` (e.g. Mac mini / CI runner / future Linux server) can opt into an offline push alert after 15 minutes without heartbeats.

### Dual-Runtime Hono Architecture (`relay/`)

| Component     | Official Hosted (Cloudflare Workers)         | Self-Hosted (Bun / Docker)                      |
| ------------- | -------------------------------------------- | ----------------------------------------------- |
| Storage       | Cloudflare D1 (SQLite-compatible)            | Local SQLite (`bun:sqlite`)                     |
| Live Sockets  | Durable Object per `vault_id` (hibernatable) | In-memory `VaultHub` WebSocket map              |
| Offline Timer | Durable Object Alarm / Cron Trigger          | Periodic `setInterval` sweep                    |
| APNs Delivery | Direct APNs HTTP/2 JWT via WebCrypto         | Forwards E2EE envelope to Official Push Gateway |

## 6. APNs Alerts and Stateless Push Gateway

### Alert Triggers and Interruption Levels

| Event Type       | Default Push | `interruption-level` | Notes                                                      |
| ---------------- | ------------ | -------------------- | ---------------------------------------------------------- |
| `alert` critical | On           | `time-sensitive`     | Breaks Focus modes without restricted Critical entitlement |
| `alert` warning  | On           | `active`             | Respects macOS `cooldown_minutes`                          |
| `spike`          | On           | `active`             | Includes top growth attribution summary                    |
| `recovery`       | On           | `passive` / `active` | Signals return to `ok` headroom                            |
| `cleanup` result | On           | `active`             | Sent for remote-triggered runs (shows reclaimed GB)        |
| `host_offline`   | Off          | `active`             | Opt-in per device (`always_on = true`)                     |

### E2EE Push Decryption (NSE) and Self-Hosted Gateway

1. Host encrypts a compact `PushAlertPayload` (`title`, `body`, `deviceId`, `level`, `quickActions`) with `pushKey`.
2. Relay sends APNs `mutable-content: 1` with generic fallback text (`"Diskhound Alert"`) and `custom.enc`.
3. iOS wakes `DiskhoundNotificationService` (NSE), reads `vaultKey` from the shared Keychain Access Group, decrypts `custom.enc`, sets localized title/body, and attaches the quick-action category.
4. **Stateless Push Gateway (`POST /v1/push/forward`)**: Because Apple requires APNs JWTs for the App Store app to be signed with Diskhound's `.p8` key, self-hosted relays forward `{ apnsToken, apnsEnv, interruptionLevel, collapseId, ciphertext, nonce, aad }` to the official gateway. The gateway persists nothing, cannot decrypt the payload, applies abuse rate limits, signs the APNs request, and returns Apple's status. Self-compiled iOS builds can set `APNS_KEY_P8` directly on their own relay to bypass the gateway.

## 7. Remote Emergency Cleanup Security Guardrails

### Host Side (`macos/`)

- **Master opt-in**: `[remote]` section in `~/.config/diskhound/config.toml` (`enabled = false`, `remote_control = false` by default).
- **Per-recipe allowlist**: `cleanup.toml` adds optional `allow_remote: Bool` and `pinned_quick_action: Bool`.
  - Built-in `.safe` recipes default to `allow_remote = true` when remote control is enabled.
  - Built-in `.moderate`/`.caution` recipes and **all custom recipes** default to `allow_remote = false` and require explicit opt-in in macOS Settings.
- **Zero wire commands**: Host resolves `recipeId` strictly against local `cleanup.toml`, checks `allow_remote == true`, runs `CleanupExecutor.run(recipe:control:)`, supports mid-run abort via `CleanupControl.stop()`, computes before/after `hardAvailableBytes`, and streams status + reclaimed delta over WS. Concurrent runs return `409 CLEANUP_BUSY`.

### iOS Side (`ios/`)

- **In-app confirmation**: Every cleanup shows a confirmation sheet with target device, recipe name, risk badge, and estimated savings. Custom or `.moderate`/`.caution` recipes additionally require **Face ID / Touch ID** (`LAContext`).
- **Lock-screen quick actions**: Long-pressing an alert exposes at most **2 user-pinned built-in `safe` recipes**. Each `UNNotificationAction` sets `.authenticationRequired` so iOS enforces device unlock/Face ID before dispatching; custom recipes open the in-app confirmation sheet.

## 8. iOS App Architecture (v1)

Managed via `ios/project.yml` (XcodeGen) targeting **iOS 17+**, sharing App Group `group.dev.yuler.diskhound` and a Keychain Access Group across three targets:

| Target                         | Responsibility                                                                     |
| ------------------------------ | ---------------------------------------------------------------------------------- |
| `DiskhoundIOS`                 | SwiftUI app (`@Observable`, Swift Charts, WS client, Face ID, QR scanner)          |
| `DiskhoundNotificationService` | NSE decrypting E2EE APNs payloads and attaching quick-action categories            |
| `DiskhoundWidget`              | WidgetKit Small/Medium Home & Lock Screen widgets backed by cached/refreshed blobs |

### Core Screens

1. **Devices Overview**: Cards sorted by severity (`critical` → `warning` → `ok` → `offline`), showing hard-available GB, gauge, purgeable/swap summary, and last heartbeat; pull-to-refresh triggers live refresh on online hosts.
2. **Device Detail**: Ring gauge, 24h/7d Swift Charts (hard-available + VM swap), watched directory 24h growth list, anomaly/cleanup event timeline, and emergency cleanups with live running state, Stop button, exit code, and freed GB.
3. **Pairing & Settings**: Create/join Vault (QR + URI), switch official vs custom relay URL, revoke devices, pick pinned lock-screen quick actions, and toggle iCloud Keychain sync.

## 9. Phased Delivery Roadmap

| Phase   | Deliverables                                                                   | Verification Exit Criteria                                                            |
| ------- | ------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------- |
| Phase 1 | `shared/` (`DiskhoundSync` crypto/models/URI) + `relay/` (Hono + WS + Gateway) | SwiftPM crypto/replay unit tests; Bun/Miniflare WS, offline 409, and E2EE tests       |
| Phase 2 | `macos/` remote config, `allow_remote`, WS client, cancelable runner, `pair`   | `swift test` + local `relay/` e2e test for heartbeat, spike push, allowlist, cancel   |
| Phase 3 | `ios/` XcodeGen (`DiskhoundIOS`, NSE, WidgetKit), multi-host UI, Face ID       | Simulator build/UI check, NSE decryption tests, real-device APNs & Widget smoke test  |
| Phase 4 | CF Workers prod deploy, self-host Docker image, TestFlight/App Store release   | Self-hosted relay + Push Gateway e2e test, signing/entitlements audit, self-host docs |
