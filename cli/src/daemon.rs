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
    send_socket_command_with_timeout(socket_path, line, Duration::from_secs(5))
}

pub fn send_socket_command_with_timeout(
    socket_path: &Path,
    line: &str,
    timeout: Duration,
) -> io::Result<String> {
    let mut stream = UnixStream::connect(socket_path)?;
    stream.set_read_timeout(Some(timeout))?;
    stream.set_write_timeout(Some(timeout))?;
    writeln!(stream, "{line}")?;
    stream.flush()?;

    let mut reader = BufReader::new(stream);
    let mut resp = String::new();
    reader.read_line(&mut resp)?;
    Ok(resp.trim().to_string())
}

pub fn run_daemon(paths: DiskhoundPaths, parent_pid: Option<u32>) -> Result<(), DaemonError> {
    let shutdown = Arc::new(AtomicBool::new(false));
    let _ = signal_hook::flag::register(signal_hook::consts::SIGINT, Arc::clone(&shutdown));
    let _ = signal_hook::flag::register(signal_hook::consts::SIGTERM, Arc::clone(&shutdown));
    run_daemon_with_options(paths, shutdown, parent_pid)
}

pub fn run_daemon_with_shutdown(
    paths: DiskhoundPaths,
    shutdown: Arc<AtomicBool>,
) -> Result<(), DaemonError> {
    run_daemon_with_options(paths, shutdown, None)
}

fn is_parent_dead(parent_pid: u32) -> bool {
    let ppid = unsafe { libc::getppid() };
    if ppid <= 1 || ppid as u32 != parent_pid {
        return true;
    }
    let rc = unsafe { libc::kill(parent_pid as libc::pid_t, 0) };
    if rc != 0 {
        let err = io::Error::last_os_error();
        if err.raw_os_error() == Some(libc::ESRCH) {
            return true;
        }
    }
    false
}

pub fn run_daemon_with_options(
    paths: DiskhoundPaths,
    shutdown: Arc<AtomicBool>,
    parent_pid: Option<u32>,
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
    let pending_alerts: Arc<Mutex<Vec<Value>>> = Arc::new(Mutex::new(Vec::new()));
    let reload_requested = Arc::new(AtomicBool::new(false));

    let ws_remote = Arc::clone(&remote_sync);
    let ws_shutdown = Arc::clone(&shutdown);
    let ws_subs = Arc::clone(&subscribers);
    let ws_pending = Arc::clone(&pending_alerts);
    let ws_handle = thread::spawn(move || {
        let on_event: Arc<dyn Fn(Value) + Send + Sync> = Arc::new(move |val| {
            broadcast_or_queue(&ws_subs, &ws_pending, &val);
        });
        ws_remote.run_ws_loop(ws_shutdown, on_event);
    });

    let accept_shutdown = Arc::clone(&shutdown);
    let accept_service = Arc::clone(&service);
    let accept_remote = Arc::clone(&remote_sync);
    let accept_subs = Arc::clone(&subscribers);
    let accept_pending = Arc::clone(&pending_alerts);
    let accept_reload = Arc::clone(&reload_requested);
    let accept_handle = thread::spawn(move || {
        while !accept_shutdown.load(Ordering::Relaxed) {
            match listener.accept() {
                Ok((stream, _)) => {
                    let _ = stream.set_nonblocking(false);
                    let svc = Arc::clone(&accept_service);
                    let rem = Arc::clone(&accept_remote);
                    let subs = Arc::clone(&accept_subs);
                    let pend = Arc::clone(&accept_pending);
                    let rel = Arc::clone(&accept_reload);
                    thread::spawn(move || handle_client(stream, svc, rem, subs, pend, rel));
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                    thread::sleep(Duration::from_millis(100));
                }
                Err(_) => break,
            }
        }
    });

    let mut config_mtime = file_mtime(&paths.config_file());
    let mut access_mtime = file_mtime(&paths.directory_access_file());
    let mut cfg = service.config_store.load_config();

    if let Ok(tick) = service.perform_tick(false, true) {
        broadcast_tick(&subscribers, &pending_alerts, &tick);
        push_remote_tick(&remote_sync, &tick);
    }
    let mut last_tick = Instant::now();

    while !shutdown.load(Ordering::Relaxed) {
        if let Some(ppid) = parent_pid {
            if is_parent_dead(ppid) {
                shutdown.store(true, Ordering::SeqCst);
                break;
            }
        }
        thread::sleep(Duration::from_millis(250));

        let current_mtime = file_mtime(&paths.config_file());
        let current_access_mtime = file_mtime(&paths.directory_access_file());
        if current_mtime != config_mtime
            || current_access_mtime != access_mtime
            || reload_requested.swap(false, Ordering::SeqCst)
        {
            config_mtime = current_mtime;
            access_mtime = current_access_mtime;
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
                broadcast_tick(&subscribers, &pending_alerts, &tick);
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
    remote_sync.push_tick(tick, tick.did_scan_directories, false);
}

fn handle_client(
    mut stream: UnixStream,
    service: Arc<WatchdogService>,
    remote_sync: Arc<RemoteSyncService>,
    subscribers: Arc<Mutex<Vec<UnixStream>>>,
    pending_alerts: Arc<Mutex<Vec<Value>>>,
    reload_requested: Arc<AtomicBool>,
) {
    let Ok(reader_stream) = stream.try_clone() else {
        return;
    };
    // Do not subscribe on accept. A one-shot RPC client reads the first line as
    // its reply, so broadcasts must not be written before that reply. Clients may
    // send `{"cmd":"subscribe"}` for immediate subscription with replay of missed
    // alerts, or stay passive and be subscribed after a short idle period.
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
                    subscribe(&subscribers, &pending_alerts, &stream);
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
        let mut wants_subscribe = false;
        let resp = match serde_json::from_str::<Value>(trimmed) {
            Ok(val) => match val.get("cmd").and_then(|v| v.as_str()) {
                Some("ping") => json!({ "ok": true, "event": "pong", "pid": std::process::id() }),
                Some("subscribe") => {
                    wants_subscribe = true;
                    json!({ "ok": true, "event": "subscribed" })
                }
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
        if wants_subscribe && !subscribed {
            subscribe(&subscribers, &pending_alerts, &stream);
            subscribed = true;
            let _ = reader.get_ref().set_read_timeout(None);
        }
        if let Some(tick) = scan_tick.as_ref() {
            broadcast_tick(&subscribers, &pending_alerts, tick);
            push_remote_tick(&remote_sync, tick);
        }
    }
}

fn subscribe(
    subscribers: &Arc<Mutex<Vec<UnixStream>>>,
    pending_alerts: &Arc<Mutex<Vec<Value>>>,
    stream: &UnixStream,
) {
    if let Ok(mut writer) = stream.try_clone() {
        let missed = {
            let mut subs = subscribers.lock().unwrap();
            let mut pend = pending_alerts.lock().unwrap();
            let drained = std::mem::take(&mut *pend);
            if let Ok(sub_writer) = stream.try_clone() {
                subs.push(sub_writer);
            }
            drained
        };
        for val in missed {
            if let Ok(line) = serde_json::to_string(&val) {
                if writeln!(writer, "{line}").is_err() || writer.flush().is_err() {
                    break;
                }
            }
        }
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
            let watched = service.allowed_watched_directories(&config, None);
            let deltas = service.current_deltas(&watched);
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

fn broadcast_tick(
    subscribers: &Arc<Mutex<Vec<UnixStream>>>,
    pending_alerts: &Arc<Mutex<Vec<Value>>>,
    tick: &WatchdogTickResult,
) {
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
        broadcast_or_queue(
            subscribers,
            pending_alerts,
            &json!({
                "event": "alert",
                "payload": payload,
            }),
        );
    }
    if let Some(spike) = &tick.spike_event {
        broadcast_or_queue(
            subscribers,
            pending_alerts,
            &json!({
                "event": "spike",
                "spike": spike,
            }),
        );
    }
}

fn broadcast_or_queue(
    subscribers: &Arc<Mutex<Vec<UnixStream>>>,
    pending_alerts: &Arc<Mutex<Vec<Value>>>,
    value: &Value,
) {
    let is_alert_or_spike = matches!(
        value.get("event").and_then(|v| v.as_str()),
        Some("alert" | "spike")
    );
    let Ok(line) = serde_json::to_string(value) else {
        return;
    };
    let mut subs = subscribers.lock().unwrap();
    subs.retain_mut(|stream| writeln!(stream, "{line}").is_ok() && stream.flush().is_ok());
    if subs.is_empty() && is_alert_or_spike {
        let mut pend = pending_alerts.lock().unwrap();
        pend.push(value.clone());
        if pend.len() > 20 {
            let overflow = pend.len() - 20;
            pend.drain(0..overflow);
        }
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
// Integration tests live in `cli/tests/daemon.rs`.
