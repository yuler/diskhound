use std::sync::Arc;

use chrono::Utc;
use serde::Serialize;

use crate::cli::RemoteAction;
use crate::cli_commands::print_json;
use crate::crypto::render_qr_unicode;
use crate::remote_store::default_credential_store;
use crate::remote_sync::RemoteSyncService;
use crate::watchdog::WatchdogService;

fn make_remote_service(watchdog: Arc<WatchdogService>) -> RemoteSyncService {
    let store: Arc<dyn crate::remote_store::RemoteCredentialStore> =
        Arc::from(default_credential_store(&watchdog.config_store.paths));
    RemoteSyncService::new(watchdog, store)
}

pub fn run_pair(
    watchdog: Arc<WatchdogService>,
    init: bool,
    uri: Option<String>,
    relay_url: Option<String>,
    name: Option<String>,
    json: bool,
) -> Result<(), String> {
    let remote = make_remote_service(Arc::clone(&watchdog));

    if init {
        let mut cfg = watchdog
            .config_store
            .try_load_config()
            .map_err(|e| e.to_string())?;
        let target_relay = relay_url.unwrap_or_else(|| cfg.remote.relay_url.clone());
        let (creds, _pairing, pairing_uri) = remote
            .create_vault(&target_relay, name.as_deref())
            .map_err(|e| e.to_string())?;
        cfg.remote.relay_url = creds.relay_url.clone();
        cfg.remote.enabled = true;
        watchdog
            .config_store
            .save_config(&cfg)
            .map_err(|e| e.to_string())?;

        let vault_id = creds.derived_keys().map(|k| k.vault_id).unwrap_or_default();

        if json {
            #[derive(Serialize)]
            #[serde(rename_all = "camelCase")]
            struct InitResp {
                vault_id: String,
                device_id: String,
                #[serde(rename = "relayURL")]
                relay_url: String,
                #[serde(rename = "pairingURI")]
                pairing_uri: String,
            }
            return print_json(&InitResp {
                vault_id,
                device_id: creds.device_id,
                relay_url: creds.relay_url,
                pairing_uri,
            });
        }

        println!("Vault created and host paired.");
        println!("  Relay URL  : {}", creds.relay_url);
        println!("  Device ID  : {}", creds.device_id);
        println!("  Vault ID   : {vault_id}");
        println!();
        println!("Pairing URI (valid for 10 minutes, single-use):");
        println!("  {pairing_uri}");
        if let Ok(qr) = render_qr_unicode(&pairing_uri) {
            println!();
            print!("{qr}");
        }
        println!();
        println!("Join from iOS Diskhound or another host:");
        println!("  diskhound pair \"{pairing_uri}\"");
        return Ok(());
    }

    let Some(join_uri) = uri else {
        return Err(
            "Usage:\n  diskhound pair --init [--relay-url <url>] [--name <name>]\n  diskhound pair <diskhound://pair?...> [--name <name>]"
                .to_string(),
        );
    };

    let creds = remote
        .join_vault(&join_uri, name.as_deref())
        .map_err(|e| e.to_string())?;
    let mut cfg = watchdog
        .config_store
        .try_load_config()
        .map_err(|e| e.to_string())?;
    cfg.remote.relay_url = creds.relay_url.clone();
    cfg.remote.enabled = true;
    watchdog
        .config_store
        .save_config(&cfg)
        .map_err(|e| e.to_string())?;

    let vault_id = creds.derived_keys().map(|k| k.vault_id).unwrap_or_default();

    if json {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct JoinResp {
            vault_id: String,
            device_id: String,
            #[serde(rename = "relayURL")]
            relay_url: String,
            enabled: bool,
        }
        return print_json(&JoinResp {
            vault_id,
            device_id: creds.device_id,
            relay_url: creds.relay_url,
            enabled: cfg.remote.enabled,
        });
    }

    println!("Joined remote vault successfully.");
    println!("  Relay URL  : {}", creds.relay_url);
    println!("  Device ID  : {}", creds.device_id);
    println!("  Vault ID   : {vault_id}");
    println!("  Remote Sync: enabled");
    Ok(())
}

pub fn run_remote(
    watchdog: Arc<WatchdogService>,
    action: Option<RemoteAction>,
    json: bool,
) -> Result<(), String> {
    let remote = make_remote_service(Arc::clone(&watchdog));

    match action.unwrap_or(RemoteAction::Status) {
        RemoteAction::Status => {
            let cfg = watchdog.config_store.load_config();
            let creds = remote.current_credentials();
            let vault_id = creds
                .as_ref()
                .and_then(|c| c.derived_keys().ok())
                .map(|k| k.vault_id);
            let relay_url = creds
                .as_ref()
                .map(|c| c.relay_url.clone())
                .unwrap_or_else(|| cfg.remote.relay_url.clone());

            if json {
                #[derive(Serialize)]
                #[serde(rename_all = "camelCase")]
                struct RemoteStatusResp {
                    enabled: bool,
                    remote_control: bool,
                    always_on: bool,
                    #[serde(rename = "relayURL")]
                    relay_url: String,
                    paired: bool,
                    device_id: Option<String>,
                    vault_id: Option<String>,
                }
                return print_json(&RemoteStatusResp {
                    enabled: cfg.remote.enabled,
                    remote_control: cfg.remote.remote_control,
                    always_on: cfg.remote.always_on,
                    relay_url,
                    paired: creds.is_some(),
                    device_id: creds.map(|c| c.device_id),
                    vault_id,
                });
            }

            println!("Remote Sync Status:");
            println!(
                "  Enabled        : {}",
                if cfg.remote.enabled { "yes" } else { "no" }
            );
            println!(
                "  Remote Control : {}",
                if cfg.remote.remote_control {
                    "yes"
                } else {
                    "no"
                }
            );
            println!(
                "  Always-On Host : {}",
                if cfg.remote.always_on { "yes" } else { "no" }
            );
            println!("  Relay URL      : {relay_url}");
            println!(
                "  Paired         : {}",
                if creds.is_some() { "yes" } else { "no" }
            );
            if let Some(c) = creds {
                println!("  Device ID      : {}", c.device_id);
            }
            if let Some(vid) = vault_id {
                println!("  Vault ID       : {vid}");
            }
            Ok(())
        }

        RemoteAction::Enable => set_remote_enabled(&watchdog, true, json),
        RemoteAction::Disable => set_remote_enabled(&watchdog, false, json),

        RemoteAction::Sync => {
            let creds = remote
                .current_credentials()
                .ok_or_else(|| "host is not paired to a remote vault".to_string())?;
            let tick = watchdog
                .perform_tick(true, false)
                .map_err(|e| e.to_string())?;
            let synced = remote
                .upload_heartbeat(
                    &tick.snapshot,
                    tick.level,
                    &tick.directory_deltas,
                    true,
                    true,
                )
                .map_err(|e| e.to_string())?;
            let vault_id = creds.derived_keys().map(|k| k.vault_id).unwrap_or_default();

            if json {
                #[derive(Serialize)]
                #[serde(rename_all = "camelCase")]
                struct SyncResp {
                    synced: bool,
                    device_id: String,
                    vault_id: String,
                    timestamp: chrono::DateTime<Utc>,
                }
                return print_json(&SyncResp {
                    synced,
                    device_id: creds.device_id,
                    vault_id,
                    timestamp: tick.snapshot.timestamp,
                });
            }
            println!("Remote telemetry synced ({}).", creds.device_id);
            Ok(())
        }

        RemoteAction::Devices => {
            let state = remote.list_devices().map_err(|e| e.to_string())?;
            if json {
                return print_json(&state);
            }
            println!(
                "Vault {} ({} device(s)):",
                state.vault_id,
                state.devices.len()
            );
            for dev in &state.devices {
                let status = if dev.online { "online" } else { "offline" };
                let role = match dev.role {
                    crate::remote_models::DeviceRole::Host => "host",
                    crate::remote_models::DeviceRole::Client => "client",
                };
                println!(
                    "  {}  [{role}]  {status}  last_seen={}",
                    dev.device_id, dev.last_seen
                );
            }
            Ok(())
        }

        RemoteAction::Revoke { device_id } => {
            let resp = remote
                .revoke_device(&device_id)
                .map_err(|e| e.to_string())?;
            if json {
                return print_json(&resp);
            }
            println!("Revoked device: {}", resp.device_id);
            Ok(())
        }

        RemoteAction::Allow { recipe_id } => set_recipe_remote(&watchdog, &recipe_id, true, json),
        RemoteAction::Deny { recipe_id } => set_recipe_remote(&watchdog, &recipe_id, false, json),

        RemoteAction::Unpair => {
            remote.unpair().map_err(|e| e.to_string())?;
            if json {
                #[derive(Serialize)]
                struct UnpairResp {
                    unpaired: bool,
                }
                return print_json(&UnpairResp { unpaired: true });
            }
            println!("Unpaired host from remote vault and disabled remote sync.");
            Ok(())
        }

        RemoteAction::PairUri => {
            let (_, pairing_uri) = remote.mint_pairing_uri().map_err(|e| e.to_string())?;
            if json {
                #[derive(Serialize)]
                #[serde(rename_all = "camelCase")]
                struct PairURIResp {
                    #[serde(rename = "pairingURI")]
                    pairing_uri: String,
                }
                return print_json(&PairURIResp { pairing_uri });
            }
            println!("Pairing URI (valid for 10 minutes, single-use):");
            println!("  {pairing_uri}");
            if let Ok(qr) = render_qr_unicode(&pairing_uri) {
                println!();
                print!("{qr}");
            }
            Ok(())
        }
    }
}

fn set_remote_enabled(watchdog: &WatchdogService, enable: bool, json: bool) -> Result<(), String> {
    let mut cfg = watchdog
        .config_store
        .try_load_config()
        .map_err(|e| e.to_string())?;
    cfg.remote.enabled = enable;
    watchdog
        .config_store
        .save_config(&cfg)
        .map_err(|e| e.to_string())?;
    if json {
        #[derive(Serialize)]
        struct ToggleResp {
            enabled: bool,
        }
        return print_json(&ToggleResp { enabled: enable });
    }
    println!(
        "Remote sync {}.",
        if enable { "enabled" } else { "disabled" }
    );
    Ok(())
}

fn set_recipe_remote(
    watchdog: &WatchdogService,
    recipe_id: &str,
    allow: bool,
    json: bool,
) -> Result<(), String> {
    let mut recipes = watchdog
        .config_store
        .try_load_recipes()
        .map_err(|e| e.to_string())?;
    let Some(recipe) = recipes.iter_mut().find(|r| r.id == recipe_id) else {
        return Err(format!("cleanup recipe not found: {recipe_id}"));
    };
    recipe.allow_remote = Some(allow);
    watchdog
        .config_store
        .save_recipes(&recipes)
        .map_err(|e| e.to_string())?;

    if json {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct AllowResp<'a> {
            recipe_id: &'a str,
            allow_remote: bool,
        }
        return print_json(&AllowResp {
            recipe_id,
            allow_remote: allow,
        });
    }
    println!(
        "Recipe '{}' remote execution {}.",
        recipe_id,
        if allow { "allowed" } else { "denied" }
    );
    Ok(())
}
