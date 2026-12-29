use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

use serde_json::Value;
use tempfile::TempDir;

use diskhound::config::ConfigStore;
use diskhound::daemon::{daemon_status, run_daemon_with_shutdown, send_socket_command};
use diskhound::history::{EventType, HistoryStore};
use diskhound::paths::DiskhoundPaths;

#[test]
fn daemon_enforces_single_instance_and_answers_socket_rpc() {
    let dir = TempDir::new().unwrap();
    let paths = DiskhoundPaths::new(
        dir.path().join("config"),
        dir.path().join("data"),
        dir.path().join("run"),
    );
    let shutdown = Arc::new(AtomicBool::new(false));
    let bg_paths = paths.clone();
    let bg_shutdown = Arc::clone(&shutdown);

    let handle = thread::spawn(move || {
        run_daemon_with_shutdown(bg_paths, bg_shutdown).unwrap();
    });

    for _ in 0..40 {
        if paths.daemon_sock().exists() {
            break;
        }
        thread::sleep(Duration::from_millis(50));
    }

    let st = daemon_status(&paths);
    assert!(st.running);
    assert!(st.socket_responsive);

    let ping = send_socket_command(&paths.daemon_sock(), r#"{"cmd":"ping"}"#).unwrap();
    let val: Value = serde_json::from_str(&ping).unwrap();
    assert_eq!(val["ok"], true);
    assert_eq!(val["event"], "pong");

    let scan = send_socket_command(&paths.daemon_sock(), r#"{"cmd":"scan"}"#).unwrap();
    let scan_val: Value = serde_json::from_str(&scan).unwrap();
    assert_eq!(scan_val["ok"], true);
    assert!(scan_val.get("snapshot").is_some());
    assert_ne!(scan_val["event"], "tick");

    let mut listener = UnixStream::connect(paths.daemon_sock()).unwrap();
    listener
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    thread::sleep(Duration::from_millis(1200));
    let reload = send_socket_command(&paths.daemon_sock(), r#"{"cmd":"reload"}"#).unwrap();
    let reload_val: Value = serde_json::from_str(&reload).unwrap();
    assert_eq!(reload_val["ok"], true);
    let mut reader = BufReader::new(&mut listener);
    let mut saw_reload = false;
    for _ in 0..5 {
        let mut event_line = String::new();
        reader.read_line(&mut event_line).unwrap();
        let event_val: Value = serde_json::from_str(event_line.trim()).unwrap();
        if event_val["event"] == "config_reloaded" {
            saw_reload = true;
            break;
        }
    }
    assert!(saw_reload);

    shutdown.store(true, Ordering::SeqCst);
    handle.join().unwrap();
}

#[test]
fn subscribe_handshake_replays_first_tick_missed_alert() {
    let dir = TempDir::new().unwrap();
    let paths = DiskhoundPaths::new(
        dir.path().join("config"),
        dir.path().join("data"),
        dir.path().join("run"),
    );
    let store = ConfigStore::new(paths.clone());
    store.ensure_defaults_exist().unwrap();
    let mut cfg = store.load_config();
    cfg.warning_gb = 1e12;
    cfg.critical_gb = 1e11;
    cfg.watched_directories = Vec::new();
    store.save_config(&cfg).unwrap();

    let shutdown = Arc::new(AtomicBool::new(false));
    let bg_paths = paths.clone();
    let bg_shutdown = Arc::clone(&shutdown);
    let handle = thread::spawn(move || {
        run_daemon_with_shutdown(bg_paths, bg_shutdown).unwrap();
    });

    for _ in 0..60 {
        if paths.daemon_sock().exists() {
            if let Ok(hist) = HistoryStore::open(&paths.history_db()) {
                if !hist
                    .fetch_events(Some(EventType::Alert), None, 1)
                    .unwrap_or_default()
                    .is_empty()
                {
                    break;
                }
            }
        }
        thread::sleep(Duration::from_millis(50));
    }

    let mut stream = UnixStream::connect(paths.daemon_sock()).unwrap();
    stream
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    writeln!(stream, r#"{{"cmd":"subscribe"}}"#).unwrap();
    stream.flush().unwrap();

    let mut reader = BufReader::new(stream);
    let mut first_line = String::new();
    reader.read_line(&mut first_line).unwrap();
    let ack: Value = serde_json::from_str(first_line.trim()).unwrap();
    assert_eq!(ack["ok"], true);
    assert_eq!(ack["event"], "subscribed");

    let mut replay_line = String::new();
    reader.read_line(&mut replay_line).unwrap();
    let alert: Value = serde_json::from_str(replay_line.trim()).unwrap();
    assert_eq!(alert["event"], "alert");

    shutdown.store(true, Ordering::SeqCst);
    handle.join().unwrap();
}
