use std::fs;

use tempfile::TempDir;

use diskhound::config::{ConfigError, ConfigStore, WatchKind, WatchedDirectory};
use diskhound::paths::DiskhoundPaths;

fn test_store() -> (TempDir, ConfigStore) {
    let dir = TempDir::new().unwrap();
    let paths = DiskhoundPaths::new(
        dir.path().join("config"),
        dir.path().join("data"),
        dir.path().join("run"),
    );
    (dir, ConfigStore::new(paths))
}

#[test]
fn round_trips_config_and_recipes() {
    let (_dir, store) = test_store();
    store.ensure_defaults_exist().unwrap();
    let mut cfg = store.load_config();
    cfg.warning_gb = 15.5;
    cfg.alert_command = "echo \"$DISKHOUND_TITLE\"".into();
    cfg.remote.enabled = true;
    store.save_config(&cfg).unwrap();

    let reloaded = store.load_config();
    assert_eq!(reloaded, cfg);

    let recipes = store.load_recipes();
    store.save_recipes(&recipes).unwrap();
    assert_eq!(store.load_recipes(), recipes);
}

#[test]
fn watch_add_remove_and_preset() {
    let (_dir, store) = test_store();
    store.ensure_defaults_exist().unwrap();
    let (_, added) = store
        .add_watched_directory(WatchedDirectory {
            label: "App Logs".into(),
            path: "/tmp/app-logs".into(),
            kind: WatchKind::Log,
            warn_mb: Some(250),
        })
        .unwrap();
    assert!(added);

    let (_, removed) = store.remove_watched_directory("App Logs").unwrap();
    assert_eq!(removed.len(), 1);

    let preset_res = store.apply_watch_preset("ai-agents").unwrap().unwrap();
    assert!(!preset_res.1.is_empty());
}

#[test]
fn invalid_toml_surfaces_parse_error_and_refuses_to_overwrite() {
    let (_dir, store) = test_store();
    store.paths.ensure_directories_exist().unwrap();
    let broken = "not valid = [toml";
    fs::write(store.paths.config_file(), broken).unwrap();
    assert!(matches!(
        store.try_load_config(),
        Err(ConfigError::Parse { .. })
    ));
    assert!(matches!(
        store.add_watched_directory(WatchedDirectory::folder("Tmp", "/tmp")),
        Err(ConfigError::Parse { .. })
    ));
    assert!(matches!(
        store.save_config(&store.load_config()),
        Err(ConfigError::Parse { .. })
    ));
    assert_eq!(
        fs::read_to_string(store.paths.config_file()).unwrap(),
        broken
    );

    fs::write(store.paths.cleanup_file(), broken).unwrap();
    assert!(matches!(
        store.try_load_recipes(),
        Err(ConfigError::Parse { .. })
    ));
    assert!(matches!(
        store.save_recipes(&[]),
        Err(ConfigError::Parse { .. })
    ));
    assert_eq!(
        fs::read_to_string(store.paths.cleanup_file()).unwrap(),
        broken
    );
}
