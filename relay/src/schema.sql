-- Diskhound E2EE Relay schema (shared by Cloudflare D1 and Bun SQLite)

CREATE TABLE IF NOT EXISTS vaults (
  vault_id TEXT PRIMARY KEY,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS devices (
  device_id TEXT PRIMARY KEY,
  vault_id TEXT NOT NULL REFERENCES vaults(vault_id) ON DELETE CASCADE,
  role TEXT NOT NULL CHECK (role IN ('host', 'client')),
  token_hash TEXT NOT NULL UNIQUE,
  sign_pub TEXT NOT NULL,
  always_on INTEGER NOT NULL DEFAULT 0,
  last_seen TEXT NOT NULL,
  offline_alerted_at TEXT,
  created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_devices_vault
  ON devices(vault_id);

CREATE INDEX IF NOT EXISTS idx_devices_always_on
  ON devices(role, always_on, last_seen);

CREATE TABLE IF NOT EXISTS join_tokens (
  token_hash TEXT PRIMARY KEY,
  vault_id TEXT NOT NULL REFERENCES vaults(vault_id) ON DELETE CASCADE,
  created_by_device_id TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  used_at TEXT,
  created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_join_tokens_vault
  ON join_tokens(vault_id, expires_at);

CREATE TABLE IF NOT EXISTS telemetry_latest (
  device_id TEXT PRIMARY KEY REFERENCES devices(device_id) ON DELETE CASCADE,
  vault_id TEXT NOT NULL REFERENCES vaults(vault_id) ON DELETE CASCADE,
  snapshot_blob TEXT NOT NULL,
  bundle_blob TEXT,
  updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_telemetry_vault
  ON telemetry_latest(vault_id);

CREATE TABLE IF NOT EXISTS events (
  event_id TEXT PRIMARY KEY,
  vault_id TEXT NOT NULL REFERENCES vaults(vault_id) ON DELETE CASCADE,
  device_id TEXT NOT NULL REFERENCES devices(device_id) ON DELETE CASCADE,
  event_blob TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_events_vault_created
  ON events(vault_id, created_at DESC, event_id DESC);

CREATE INDEX IF NOT EXISTS idx_events_device_created
  ON events(device_id, created_at DESC, event_id DESC);

CREATE TABLE IF NOT EXISTS commands (
  command_id TEXT PRIMARY KEY,
  vault_id TEXT NOT NULL REFERENCES vaults(vault_id) ON DELETE CASCADE,
  target_device_id TEXT NOT NULL REFERENCES devices(device_id) ON DELETE CASCADE,
  requester_device_id TEXT NOT NULL,
  cmd_blob TEXT NOT NULL,
  status TEXT NOT NULL,
  result_blob TEXT,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_commands_vault_target
  ON commands(vault_id, target_device_id, created_at DESC);

CREATE TABLE IF NOT EXISTS push_tokens (
  device_id TEXT PRIMARY KEY REFERENCES devices(device_id) ON DELETE CASCADE,
  vault_id TEXT NOT NULL REFERENCES vaults(vault_id) ON DELETE CASCADE,
  apns_token TEXT NOT NULL,
  apns_env TEXT NOT NULL CHECK (apns_env IN ('production', 'sandbox')),
  updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_push_tokens_vault
  ON push_tokens(vault_id);
