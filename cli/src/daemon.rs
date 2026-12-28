use std::fs::{self, File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::os::fd::AsRawFd;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use chrono::Utc;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use thiserror::Error;

use crate::alerts::AlertEvaluator;
use crate::metrics::DiskMetrics;
use crate::paths::DiskhoundPaths;
use crate::remote_store::{default_credential_store, RemoteCredentialStore};
use crate::remote_sync::{RemoteLiveStatus, RemoteSyncService};
use crate::watchdog::{WatchdogError, WatchdogService, WatchdogTickResult};

#[derive(Debug, Error)]
pub enum DaemonError {
    #[error("another diskhound daemon is already running (pid {pid}, lock {lock_path})")]
    AlreadyRunning { pid: String, lock_path: String },
    #[error("I/O error: {0}")]
    Io(#[from] io::Error),
    #[error("watchdog error: {0}")]
    Watchdog(#[from] WatchdogError),
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DaemonStatus {
    pub running: bool,
    pub pid: Option<u32>,
    pub lock_path: String,
    pub socket_path: String,
    pub socket_responsive: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub remote: Option<RemoteLiveStatus>,
}

struct LockGuard {
    _file: File,
}

fn acquire_instance_lock(lock_path: &Path) -> Result<LockGuard, DaemonError> {
    let mut file = OpenOptions::new()
        .create(true)
        .read(true)
        .write(true)
        .truncate(false)
        .open(lock_path)?;

    let rc = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
    if rc != 0 {
        let err = io::Error::last_os_error();
        if err.kind() == io::ErrorKind::WouldBlock
            || err.raw_os_error() == Some(libc::EWOULDBLOCK)
            || err.raw_os_error() == Some(libc::EAGAIN)
        {
            let pid = fs::read_to_string(lock_path)
                .map(|s| s.trim().to_string())
                .unwrap_or_else(|_| "unknown".to_string());
            return Err(DaemonError::AlreadyRunning {
                pid,
                lock_path: lock_path.to_string_lossy().into_owned(),
            });
        }
        return Err(DaemonError::Io(err));
    }

    file.set_len(0)?;
    writeln!(file, "{}", std::process::id())?;
    file.flush()?;
    Ok(LockGuard { _file: file })
}

pub fn daemon_status(paths: &DiskhoundPaths) -> DaemonStatus {
    let lock_path = paths.daemon_lock();
    let socket_path = paths.daemon_sock();
    let mut running = false;
    let mut pid = None;

    if lock_path.exists() {
        if let Ok(file) = OpenOptions::new().read(true).write(true).open(&lock_path) {
            let rc = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
            if rc != 0 {
                running = true;
                pid = fs::read_to_string(&lock_path)
                    .ok()
                    .and_then(|s| s.trim().parse::<u32>().ok());
            } else {
                unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_UN) };
            }
        }
    }

    let socket_responsive = if socket_path.exists() {
        send_socket_command(&socket_path, r#"{"cmd":"ping"}"#).is_ok()
    } else {
        false
    };

    let remote = if socket_responsive {
        send_socket_command(&socket_path, r#"{"cmd":"status"}"#)
            .ok()
            .and_then(|line| serde_json::from_str::<Value>(&line).ok())
            .and_then(|v| v.get("remote").cloned())
            .and_then(|r| serde_json::from_value::<RemoteLiveStatus>(r).ok())
    } else {
        None
    };

    DaemonStatus {
        running,
        pid,
        lock_path: lock_path.to_string_lossy().into_owned(),
        socket_path: socket_path.to_string_lossy().into_owned(),
        socket_responsive,
        remote,
    }
}

pub fn send_socket_command(socket_path: &Path, line: &str) -> io::Result<String> {
    let mut stream = UnixStream::connect(socket_path)?;
    stream.set_read_timeout(Some(Duration::from_secs(5)))?;
    stream.set_write_timeout(Some(Duration::from_secs(5)))?;
    writeln!(stream, "{line}")?;
    stream.flush()?;

    let mut reader = BufReader::new(stream);
    let mut resp = String::new();
    reader.read_line(&mut resp)?;
    Ok(resp.trim().to_string())
}

pub fn run_daemon(paths: DiskhoundPaths) -> Result<(), DaemonError> {
    let shutdown = Arc::new(AtomicBool::new(false));
    let _ = signal_hook::flag::register(signal_hook::consts::SIGINT, Arc::clone(&shutdown));
    let _ = signal_hook::flag::register(signal_hook::consts::SIGTERM, Arc::clone(&shutdown));
    run_daemon_with_shutdown(paths, shutdown)
}

pub fn run_daemon_with_shutdown(
    paths: DiskhoundPaths,
    shutdown: Arc<AtomicBool>,
) -> Result<(), DaemonError> {
    paths.ensure_directories_exist()?;
    paths.ensure_runtime_dir_exists()?;

    let _lock = acquire_instance_lock(&paths.daemon_lock())?;
    let service = Arc::new(WatchdogService::open(paths.clone())?);
    let cred_store: Arc<dyn RemoteCredentialStore> = Arc::from(default_credential_store(&paths));
    let remote_sync = Arc::new(RemoteSyncService::new(Arc::clone(&service), cred_store));

    let sock_path = paths.daemon_sock();
    if sock_path.exists() {
        let _ = fs::remove_file(&sock_path);
    }
    let listener = UnixListener::bind(&sock_path)?;
    listener.set_nonblocking(true)?;

    let subscribers: Arc<Mutex<Vec<UnixStream>>> = Arc::new(Mutex::new(Vec::new()));
    let reload_requested = Arc::new(AtomicBool::new(false));

    let ws_remote = Arc::clone(&remote_sync);
    let ws_shutdown = Arc::clone(&shutdown);
    let ws_subs = Arc::clone(&subscribers);
    let ws_handle = thread::spawn(move || {
        let on_event: Arc<dyn Fn(Value) + Send + Sync> = Arc::new(move |val| {
            broadcast_json(&ws_subs, &val);
        });
        ws_remote.run_ws_loop(ws_shutdown, on_event);
    });

    let accept_shutdown = Arc::clone(&shutdown);
    let accept_service = Arc::clone(&service);
    let accept_remote = Arc::clone(&remote_sync);
    let accept_subs = Arc::clone(&subscribers);
    let accept_reload = Arc::clone(&reload_requested);
    let accept_handle = thread::spawn(move || {
        while !accept_shutdown.load(Ordering::Relaxed) {
            match listener.accept() {
                Ok((stream, _)) => {
                    let _ = stream.set_nonblocking(false);
                    let svc = Arc::clone(&accept_service);
                    let rem = Arc::clone(&accept_remote);
                    let subs = Arc::clone(&accept_subs);
                    let rel = Arc::clone(&accept_reload);
                    thread::spawn(move || handle_client(stream, svc, rem, subs, rel));
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                    thread::sleep(Duration::from_millis(100));
                }
                Err(_) => break,
            }
        }
    });

    let mut config_mtime = file_mtime(&paths.config_file());
    let mut cfg = service.config_store.load_config();

    if let Ok(tick) = service.perform_tick(false, true) {
        broadcast_tick(&subscribers, &tick);
        push_remote_tick(&remote_sync, &tick);
    }
    let mut last_tick = Instant::now();

    while !shutdown.load(Ordering::Relaxed) {
        thread::sleep(Duration::from_millis(250));

        let current_mtime = file_mtime(&paths.config_file());
        if current_mtime != config_mtime || reload_requested.swap(false, Ordering::SeqCst) {
            config_mtime = current_mtime;
            cfg = service.config_store.load_config();
            broadcast_json(
                &subscribers,
                &json!({
                    "event": "config_reloaded",
                    "timestamp": Utc::now(),
                }),
            );
        }

        let interval = Duration::from_secs(cfg.sample_interval_seconds.max(10) as u64);
        if last_tick.elapsed() >= interval {
            if let Ok(tick) = service.perform_tick(false, true) {
                broadcast_tick(&subscribers, &tick);
                push_remote_tick(&remote_sync, &tick);
            }
            last_tick = Instant::now();
        }
    }

    let _ = accept_handle.join();
    let _ = ws_handle.join();
    let _ = fs::remove_file(&sock_path);
    Ok(())
}

fn push_remote_tick(remote_sync: &RemoteSyncService, tick: &WatchdogTickResult) {
    let _ = remote_sync.upload_heartbeat(
        &tick.snapshot,
        tick.level,
        &tick.directory_deltas,
        false,
        false,
    );
    if let Some(spike) = &tick.spike_event {
        let _ = remote_sync.publish_event(spike, None, None, "active");
    }
}

fn handle_client(
    mut stream: UnixStream,
    service: Arc<WatchdogService>,
    remote_sync: Arc<RemoteSyncService>,
    subscribers: Arc<Mutex<Vec<UnixStream>>>,
    reload_requested: Arc<AtomicBool>,
) {
    let Ok(reader_stream) = stream.try_clone() else {
        return;
    };
    // Do not subscribe on accept. A one-shot RPC client reads the first line as
    // its reply, so broadcasts must not be written before that reply. Passive
    // listeners (macOS event stream) send nothing and are subscribed after a
    // short idle period. Command clients are subscribed only after the reply.
    let mut subscribed = false;
    let _ = reader_stream.set_read_timeout(Some(Duration::from_millis(750)));
    let mut reader = BufReader::new(reader_stream);
    loop {
        let mut line = String::new();
        match reader.read_line(&mut line) {
            Ok(0) => break,
            Ok(_) => {}
            Err(err)
                if err.kind() == io::ErrorKind::WouldBlock
                    || err.kind() == io::ErrorKind::TimedOut =>
            {
                if !subscribed {
                    subscribe(&subscribers, &stream);
                    subscribed = true;
                    let _ = reader.get_ref().set_read_timeout(None);
                }
                continue;
            }
            Err(_) => break,
        }
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let mut scan_tick = None;
        let resp = match serde_json::from_str::<Value>(trimmed) {
            Ok(val) => match val.get("cmd").and_then(|v| v.as_str()) {
                Some("ping") => json!({ "ok": true, "event": "pong", "pid": std::process::id() }),
                Some("status") => build_status_json(&service, &remote_sync),
                Some("scan") => match service.perform_tick(true, true) {
                    Ok(tick) => {
                        let resp = json!({
                            "ok": true,
                            "level": tick.level,
                            "snapshot": tick.snapshot,
                            "directoryCount": tick.directory_deltas.iter().filter(|d| d.exists).count(),
                            "spikeEvent": tick.spike_event,
                        });
                        scan_tick = Some(tick);
                        resp
                    }
                    Err(e) => json!({ "ok": false, "error": e.to_string() }),
                },
                Some("reload") => {
                    reload_requested.store(true, Ordering::SeqCst);
                    json!({ "ok": true, "reloaded": true })
                }
                other => json!({ "ok": false, "error": format!("unknown cmd: {other:?}") }),
            },
            Err(e) => json!({ "ok": false, "error": format!("invalid json: {e}") }),
        };
        if let Ok(serialized) = serde_json::to_string(&resp) {
            if writeln!(stream, "{serialized}").is_err() || stream.flush().is_err() {
                break;
            }
        }
        if !subscribed {
            subscribe(&subscribers, &stream);
            subscribed = true;
            let _ = reader.get_ref().set_read_timeout(None);
        }
        if let Some(tick) = scan_tick.as_ref() {
            broadcast_tick(&subscribers, tick);
            push_remote_tick(&remote_sync, tick);
        }
    }
}

fn subscribe(subscribers: &Arc<Mutex<Vec<UnixStream>>>, stream: &UnixStream) {
    if let Ok(writer) = stream.try_clone() {
        subscribers.lock().unwrap().push(writer);
    }
}

fn build_status_json(service: &WatchdogService, remote_sync: &RemoteSyncService) -> Value {
    let config = service.config_store.load_config();
    match DiskMetrics::sample(&config.volume_path, false) {
        Ok(snap) => {
            let level = AlertEvaluator::classify(
                snap.hard_available_gb(),
                config.warning_gb,
                config.critical_gb,
            );
            let deltas = service.current_deltas(&config.watched_directories);
            json!({
                "ok": true,
                "level": level,
                "snapshot": snap,
                "warningGB": config.warning_gb,
                "criticalGB": config.critical_gb,
                "watchedDirectories": deltas,
                "remote": remote_sync.live_status(),
            })
        }
        Err(e) => json!({ "ok": false, "error": e.to_string() }),
    }
}

fn broadcast_tick(subscribers: &Arc<Mutex<Vec<UnixStream>>>, tick: &WatchdogTickResult) {
    broadcast_json(
        subscribers,
        &json!({
            "event": "tick",
            "level": tick.level,
            "snapshot": tick.snapshot,
            "didScanDirectories": tick.did_scan_directories,
        }),
    );
    if let Some(payload) = &tick.alert_payload {
        broadcast_json(
            subscribers,
            &json!({
                "event": "alert",
                "payload": payload,
            }),
        );
    }
    if let Some(spike) = &tick.spike_event {
        broadcast_json(
            subscribers,
            &json!({
                "event": "spike",
                "spike": spike,
            }),
        );
    }
}

fn broadcast_json(subscribers: &Arc<Mutex<Vec<UnixStream>>>, value: &Value) {
    let Ok(line) = serde_json::to_string(value) else {
        return;
    };
    let mut guard = subscribers.lock().unwrap();
    guard.retain_mut(|stream| writeln!(stream, "{line}").is_ok() && stream.flush().is_ok());
}

fn file_mtime(path: &Path) -> Option<SystemTime> {
    fs::metadata(path).ok()?.modified().ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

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

        let second = acquire_instance_lock(&paths.daemon_lock());
        assert!(matches!(second, Err(DaemonError::AlreadyRunning { .. })));

        let ping = send_socket_command(&paths.daemon_sock(), r#"{"cmd":"ping"}"#).unwrap();
        let val: Value = serde_json::from_str(&ping).unwrap();
        assert_eq!(val["ok"], true);
        assert_eq!(val["event"], "pong");

        // A scan broadcasts tick events; the command reply must still be the first line.
        let scan = send_socket_command(&paths.daemon_sock(), r#"{"cmd":"scan"}"#).unwrap();
        let scan_val: Value = serde_json::from_str(&scan).unwrap();
        assert_eq!(scan_val["ok"], true);
        assert!(scan_val.get("snapshot").is_some());
        assert_ne!(scan_val["event"], "tick");

        // A passive listener that sends nothing still receives broadcast events.
        let mut listener = UnixStream::connect(paths.daemon_sock()).unwrap();
        listener
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        thread::sleep(Duration::from_millis(1200));
        let reload = send_socket_command(&paths.daemon_sock(), r#"{"cmd":"reload"}"#).unwrap();
        let reload_val: Value = serde_json::from_str(&reload).unwrap();
        assert_eq!(reload_val["ok"], true);
        let mut event_line = String::new();
        BufReader::new(&mut listener)
            .read_line(&mut event_line)
            .unwrap();
        let event_val: Value = serde_json::from_str(event_line.trim()).unwrap();
        assert_eq!(event_val["event"], "config_reloaded");

        shutdown.store(true, Ordering::SeqCst);
        handle.join().unwrap();
    }
}
