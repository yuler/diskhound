use std::io;
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::{Duration as StdDuration, Instant};

use chrono::Utc;
use serde_json::{json, Value};
use tungstenite::stream::MaybeTlsStream;
use tungstenite::Message;

use crate::cleanup::CleanupExecutor;
use crate::crypto::{DerivedVaultKeys, VaultCrypto};
use crate::history::{DiskhoundEvent, EventSeverity, EventType};
use crate::metrics::DiskMetrics;
use crate::remote_models::{
    CommandAction, CommandPayload, CommandResult, CommandRunState, EncryptedEnvelope, PayloadType,
    RelayWSFrame, SignedCommandEnvelope,
};
use crate::remote_sync::{ActiveCleanup, RemoteSyncService};

impl RemoteSyncService {
    pub fn handle_command_cancel(&self, command_id: &str) {
        let guard = self.active_cleanup.lock().unwrap();
        if let Some(active) = guard.as_ref() {
            if active.command_id == command_id {
                active.canceled.store(true, Ordering::SeqCst);
                let pid = active.child_pid.load(Ordering::SeqCst);
                if pid > 0 {
                    unsafe {
                        libc::kill(-pid, libc::SIGTERM);
                    }
                }
            }
        }
    }

    pub(crate) fn take_outgoing_frames(&self) -> Vec<RelayWSFrame> {
        std::mem::take(&mut *self.outgoing_frames.lock().unwrap())
    }

    pub fn handle_command_dispatch<F, E>(
        self: &Arc<Self>,
        command_id: &str,
        target_device_id: &str,
        envelope: &EncryptedEnvelope,
        mut send_frame: F,
        mut on_event: E,
    ) where
        F: FnMut(RelayWSFrame),
        E: FnMut(Value),
    {
        let config = self.watchdog.config_store.load_config();
        if !config.remote.enabled {
            return;
        }
        let Some(creds) = self.current_credentials() else {
            return;
        };
        if creds.device_id != target_device_id {
            return;
        }
        let Ok(keys) = creds.derived_keys() else {
            return;
        };

        let Ok(signed) = VaultCrypto::decrypt_json::<SignedCommandEnvelope>(
            envelope,
            &keys,
            &creds.device_id,
            PayloadType::Command,
        ) else {
            return;
        };

        let mut authorized = creds.authorized_verifying_keys();
        if !authorized.contains_key(&signed.signer_device_id) {
            let _ = self.refresh_authorized_clients();
            if let Some(refreshed) = self.current_credentials() {
                authorized = refreshed.authorized_verifying_keys();
            }
        }

        let Ok(command) =
            self.replay_guard
                .verify_and_consume(&signed, &authorized, Some(&creds.device_id))
        else {
            return;
        };
        if command.command_id != command_id {
            return;
        }

        on_event(json!({
            "event": "remote_command",
            "commandId": command.command_id,
            "action": command.action,
            "recipeId": command.recipe_id,
            "timestamp": Utc::now(),
        }));

        send_frame(RelayWSFrame::CommandAck {
            command_id: command.command_id.clone(),
            device_id: creds.device_id.clone(),
            timestamp: Utc::now(),
        });

        match command.action {
            CommandAction::Refresh => {
                if let Ok(tick) = self.watchdog.perform_tick(true, true) {
                    on_event(json!({
                        "event": "tick",
                        "level": tick.level,
                        "snapshot": tick.snapshot,
                        "didScanDirectories": tick.did_scan_directories,
                    }));
                    if let Some(payload) = &tick.alert_payload {
                        on_event(json!({
                            "event": "alert",
                            "payload": payload,
                        }));
                    }
                    if let Some(spike) = &tick.spike_event {
                        on_event(json!({
                            "event": "spike",
                            "spike": spike,
                        }));
                    }
                    self.push_tick(&tick, true, true);
                }
                emit_result(
                    &simple_result(
                        command.command_id,
                        CommandRunState::Succeeded,
                        Some("Refreshed"),
                    ),
                    &keys,
                    &creds.device_id,
                    &mut send_frame,
                );
            }
            CommandAction::CleanupCancel => {
                let active_id = self
                    .active_cleanup
                    .lock()
                    .unwrap()
                    .as_ref()
                    .map(|a| a.command_id.clone());
                if let Some(id) = active_id {
                    self.handle_command_cancel(&id);
                }
                emit_result(
                    &simple_result(
                        command.command_id,
                        CommandRunState::Succeeded,
                        Some("Cancel requested"),
                    ),
                    &keys,
                    &creds.device_id,
                    &mut send_frame,
                );
            }
            CommandAction::CleanupRun => {
                self.execute_remote_cleanup(&command, &keys, &creds.device_id, &mut send_frame);
            }
        }
    }

    fn execute_remote_cleanup<F: FnMut(RelayWSFrame)>(
        self: &Arc<Self>,
        command: &CommandPayload,
        keys: &DerivedVaultKeys,
        device_id: &str,
        send_frame: &mut F,
    ) {
        let config = self.watchdog.config_store.load_config();
        if !config.remote.remote_control {
            emit_result(
                &simple_result(
                    command.command_id.clone(),
                    CommandRunState::Failed,
                    Some("REMOTE_CONTROL_DISABLED"),
                ),
                keys,
                device_id,
                send_frame,
            );
            return;
        }

        let recipes = self.watchdog.config_store.load_recipes();
        let Some(recipe) = command
            .recipe_id
            .as_deref()
            .and_then(|id| recipes.into_iter().find(|r| r.id == id))
        else {
            emit_result(
                &simple_result(
                    command.command_id.clone(),
                    CommandRunState::Failed,
                    Some("RECIPE_NOT_FOUND"),
                ),
                keys,
                device_id,
                send_frame,
            );
            return;
        };

        let is_custom = !recipe.is_built_in_default();
        if !recipe.effective_allow_remote(is_custom) {
            emit_result(
                &simple_result(
                    command.command_id.clone(),
                    CommandRunState::Failed,
                    Some("RECIPE_NOT_ALLOWED"),
                ),
                keys,
                device_id,
                send_frame,
            );
            return;
        }

        let canceled = Arc::new(AtomicBool::new(false));
        {
            let mut active = self.active_cleanup.lock().unwrap();
            if active.is_some() {
                emit_result(
                    &simple_result(
                        command.command_id.clone(),
                        CommandRunState::Failed,
                        Some("CLEANUP_BUSY"),
                    ),
                    keys,
                    device_id,
                    send_frame,
                );
                return;
            }
            *active = Some(ActiveCleanup {
                command_id: command.command_id.clone(),
                canceled: Arc::clone(&canceled),
                child_pid: Arc::new(AtomicI32::new(0)),
            });
        }

        if let Ok(progress_env) = VaultCrypto::encrypt_json(
            &simple_result(
                command.command_id.clone(),
                CommandRunState::Running,
                Some(&format!("Running {}", recipe.name)),
            ),
            keys,
            device_id,
            PayloadType::CommandResult,
        ) {
            send_frame(RelayWSFrame::CommandProgress {
                command_id: command.command_id.clone(),
                device_id: device_id.to_string(),
                envelope: progress_env,
            });
        }

        let child_pid = self
            .active_cleanup
            .lock()
            .unwrap()
            .as_ref()
            .map(|active| Arc::clone(&active.child_pid))
            .unwrap_or_else(|| Arc::new(AtomicI32::new(0)));
        let service = Arc::clone(self);
        let command = command.clone();
        let keys = keys.clone();
        let device_id = device_id.to_string();
        let volume_path = config.volume_path.clone();
        thread::spawn(move || {
            let before_bytes = DiskMetrics::sample(&volume_path, false)
                .ok()
                .map(|s| s.hard_available_bytes);
            let run_result = CleanupExecutor::run_cancellable(&recipe, &canceled, &child_pid);
            let after_bytes = DiskMetrics::sample(&volume_path, false)
                .ok()
                .map(|s| s.hard_available_bytes);

            let was_canceled = canceled.load(Ordering::SeqCst);
            *service.active_cleanup.lock().unwrap() = None;

            let reclaimed_bytes = before_bytes.zip(after_bytes).map(|(b, a)| a - b);
            let final_state = if was_canceled {
                CommandRunState::Canceled
            } else if run_result.succeeded() {
                CommandRunState::Succeeded
            } else {
                CommandRunState::Failed
            };
            let message = if was_canceled {
                Some("Canceled".to_string())
            } else if run_result.succeeded() {
                None
            } else {
                Some(run_result.stderr.chars().take(300).collect())
            };

            let event = DiskhoundEvent::new(
                EventType::Cleanup,
                if final_state == CommandRunState::Succeeded {
                    EventSeverity::Info
                } else {
                    EventSeverity::Warning
                },
                format!("Remote cleanup {}: {}", final_state.as_str(), recipe.id),
                format!(
                    "exit {} in {:.1}s — {}",
                    run_result.exit_code, run_result.duration_seconds, recipe.name
                ),
                serde_json::to_string(&run_result).unwrap_or_else(|_| "{}".to_string()),
            );
            let _ = service.watchdog.history_store.record_event(&event);

            let result = CommandResult {
                command_id: command.command_id.clone(),
                state: final_state,
                exit_code: Some(run_result.exit_code),
                reclaimed_bytes,
                duration_seconds: Some(run_result.duration_seconds),
                message,
                updated_at: Utc::now(),
            };
            if let Ok(envelope) =
                VaultCrypto::encrypt_json(&result, &keys, &device_id, PayloadType::CommandResult)
            {
                service
                    .outgoing_frames
                    .lock()
                    .unwrap()
                    .push(RelayWSFrame::CommandResult {
                        command_id: result.command_id.clone(),
                        device_id,
                        status: result.state,
                        envelope,
                    });
            }
        });
    }

    /// Runs the persistent WebSocket loop with exponential backoff reconnect until `shutdown`.
    pub fn run_ws_loop(
        self: Arc<Self>,
        shutdown: Arc<AtomicBool>,
        on_event: Arc<dyn Fn(Value) + Send + Sync>,
    ) {
        let mut backoff_secs: u64 = 1;
        while !shutdown.load(Ordering::Relaxed) {
            let cfg = self.watchdog.config_store.load_config();
            let Some(creds) = self.current_credentials() else {
                thread::sleep(StdDuration::from_millis(500));
                continue;
            };
            if !cfg.remote.enabled {
                thread::sleep(StdDuration::from_millis(500));
                continue;
            }

            let active_session = (
                creds.relay_url.clone(),
                creds.device_id.clone(),
                creds.relay_token.clone(),
            );
            let mut closed_due_to_config = false;

            match self.client.connect_ws(&creds.relay_url, &creds.relay_token) {
                Ok(mut socket) => {
                    backoff_secs = 1;
                    set_ws_read_timeout(socket.get_ref(), Some(StdDuration::from_millis(500)));
                    self.set_connected(true, None, &on_event);

                    while !shutdown.load(Ordering::Relaxed) {
                        let live_cfg = self.watchdog.config_store.load_config();
                        let live_session = self
                            .current_credentials()
                            .map(|c| (c.relay_url, c.device_id, c.relay_token));
                        if !live_cfg.remote.enabled
                            || live_session.as_ref() != Some(&active_session)
                        {
                            closed_due_to_config = true;
                            break;
                        }

                        for outgoing in self.take_outgoing_frames() {
                            if let Ok(raw) = serde_json::to_string(&outgoing) {
                                let _ = socket.send(Message::Text(raw));
                            }
                        }
                        match socket.read() {
                            Ok(Message::Text(text)) => {
                                if let Ok(frame) = serde_json::from_str::<RelayWSFrame>(&text) {
                                    match frame {
                                        RelayWSFrame::Ping { .. } => {
                                            let pong = RelayWSFrame::Pong {
                                                timestamp: Utc::now(),
                                            };
                                            if let Ok(raw) = serde_json::to_string(&pong) {
                                                let _ = socket.send(Message::Text(raw));
                                            }
                                        }
                                        RelayWSFrame::CommandDispatch {
                                            command_id,
                                            target_device_id,
                                            envelope,
                                        } => {
                                            self.handle_command_dispatch(
                                                &command_id,
                                                &target_device_id,
                                                &envelope,
                                                |outgoing| {
                                                    if let Ok(raw) =
                                                        serde_json::to_string(&outgoing)
                                                    {
                                                        let _ = socket.send(Message::Text(raw));
                                                    }
                                                },
                                                |evt| on_event(evt),
                                            );
                                        }
                                        RelayWSFrame::CommandCancel { command_id, .. } => {
                                            self.handle_command_cancel(&command_id);
                                        }
                                        _ => {}
                                    }
                                }
                            }
                            Ok(Message::Ping(payload)) => {
                                let _ = socket.send(Message::Pong(payload));
                            }
                            Ok(Message::Close(_)) => break,
                            Ok(_) => {}
                            Err(tungstenite::Error::Io(ref e))
                                if e.kind() == io::ErrorKind::WouldBlock
                                    || e.kind() == io::ErrorKind::TimedOut =>
                            {
                                for outgoing in self.take_outgoing_frames() {
                                    if let Ok(raw) = serde_json::to_string(&outgoing) {
                                        let _ = socket.send(Message::Text(raw));
                                    }
                                }
                                continue;
                            }
                            Err(err) => {
                                self.set_connected(false, Some(err.to_string()), &on_event);
                                break;
                            }
                        }
                    }
                    let _ = socket.close(None);
                    self.set_connected(false, None, &on_event);
                }
                Err(err) => {
                    self.set_connected(false, Some(err.to_string()), &on_event);
                }
            }

            if closed_due_to_config {
                backoff_secs = 1;
                continue;
            }

            let wait_until = Instant::now() + StdDuration::from_secs(backoff_secs);
            while !shutdown.load(Ordering::Relaxed) && Instant::now() < wait_until {
                thread::sleep(StdDuration::from_millis(250));
            }
            backoff_secs = (backoff_secs * 2).min(60);
        }
    }
}

fn simple_result(
    command_id: String,
    state: CommandRunState,
    message: Option<&str>,
) -> CommandResult {
    CommandResult {
        command_id,
        state,
        exit_code: None,
        reclaimed_bytes: None,
        duration_seconds: None,
        message: message.map(String::from),
        updated_at: Utc::now(),
    }
}

fn set_ws_read_timeout(stream: &MaybeTlsStream<std::net::TcpStream>, timeout: Option<StdDuration>) {
    match stream {
        MaybeTlsStream::Plain(tcp) => {
            let _ = tcp.set_read_timeout(timeout);
        }
        MaybeTlsStream::Rustls(tls) => {
            let _ = tls.get_ref().set_read_timeout(timeout);
        }
        _ => {}
    }
}

fn emit_result<F: FnMut(RelayWSFrame)>(
    result: &CommandResult,
    keys: &DerivedVaultKeys,
    device_id: &str,
    send_frame: &mut F,
) {
    if let Ok(envelope) =
        VaultCrypto::encrypt_json(result, keys, device_id, PayloadType::CommandResult)
    {
        send_frame(RelayWSFrame::CommandResult {
            command_id: result.command_id.clone(),
            device_id: device_id.to_string(),
            status: result.state,
            envelope,
        });
    }
}
// Integration tests live in `cli/tests/remote_commands.rs`.
