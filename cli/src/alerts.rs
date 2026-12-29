use std::env;
use std::io::Write;
use std::process::{Command, Stdio};
use std::sync::Mutex;
use std::time::Duration;

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

use crate::cleanup::CleanupExecutor;
use crate::config::DiskhoundConfig;
use crate::format;
use crate::metrics::DiskSnapshot;
use crate::paths::real_home_dir;
use crate::scanner::DirectoryDelta;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum DiskAlertLevel {
    Ok,
    Warning,
    Critical,
}

impl DiskAlertLevel {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Ok => "ok",
            Self::Warning => "warning",
            Self::Critical => "critical",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AlertPayload {
    pub event: String,
    pub level: DiskAlertLevel,
    pub title: String,
    pub body: String,
    pub host: String,
    pub volume_path: String,
    pub hard_available_bytes: i64,
    #[serde(rename = "hardAvailableGB")]
    pub hard_available_gb: f64,
    pub purgeable_bytes: i64,
    #[serde(rename = "purgeableGB")]
    pub purgeable_gb: f64,
    pub total_bytes: i64,
    #[serde(rename = "warningGB")]
    pub warning_gb: f64,
    #[serde(rename = "criticalGB")]
    pub critical_gb: f64,
    pub top_directories: Vec<DirectoryDelta>,
    pub timestamp: DateTime<Utc>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AlertDecision {
    pub level: DiskAlertLevel,
    pub should_fire: bool,
    pub is_recovery: bool,
    pub reason: String,
}

struct EvaluatorState {
    last_level: DiskAlertLevel,
    last_alert_time: Option<DateTime<Utc>>,
}

pub struct AlertEvaluator {
    state: Mutex<EvaluatorState>,
}

impl AlertEvaluator {
    pub fn new(initial_level: DiskAlertLevel) -> Self {
        Self {
            state: Mutex::new(EvaluatorState {
                last_level: initial_level,
                last_alert_time: None,
            }),
        }
    }

    pub fn classify(hard_available_gb: f64, warning_gb: f64, critical_gb: f64) -> DiskAlertLevel {
        if hard_available_gb <= critical_gb {
            DiskAlertLevel::Critical
        } else if hard_available_gb <= warning_gb {
            DiskAlertLevel::Warning
        } else {
            DiskAlertLevel::Ok
        }
    }

    pub fn evaluate(
        &self,
        hard_available_gb: f64,
        warning_gb: f64,
        critical_gb: f64,
        cooldown_minutes: i64,
        now: DateTime<Utc>,
    ) -> AlertDecision {
        let mut st = self.state.lock().unwrap();
        let current = Self::classify(hard_available_gb, warning_gb, critical_gb);
        let previous = st.last_level;

        if current == DiskAlertLevel::Ok {
            st.last_level = DiskAlertLevel::Ok;
            if previous != DiskAlertLevel::Ok {
                st.last_alert_time = Some(now);
                return AlertDecision {
                    level: DiskAlertLevel::Ok,
                    should_fire: true,
                    is_recovery: true,
                    reason: format!("recovered from {}", previous.as_str()),
                };
            }
            return AlertDecision {
                level: DiskAlertLevel::Ok,
                should_fire: false,
                is_recovery: false,
                reason: "healthy".to_string(),
            };
        }

        if current > previous {
            st.last_level = current;
            st.last_alert_time = Some(now);
            return AlertDecision {
                level: current,
                should_fire: true,
                is_recovery: false,
                reason: format!("escalated {} -> {}", previous.as_str(), current.as_str()),
            };
        }

        st.last_level = current;
        if let Some(last_time) = st.last_alert_time {
            let elapsed = (now - last_time).num_seconds();
            if elapsed < cooldown_minutes * 60 {
                return AlertDecision {
                    level: current,
                    should_fire: false,
                    is_recovery: false,
                    reason: "cooldown active".to_string(),
                };
            }
        }

        st.last_alert_time = Some(now);
        AlertDecision {
            level: current,
            should_fire: true,
            is_recovery: false,
            reason: "cooldown elapsed".to_string(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DispatchOutcome {
    pub delivered: bool,
    pub errors: Vec<String>,
}

pub struct AlertDispatcher;

impl AlertDispatcher {
    pub fn build_payload(
        snapshot: &DiskSnapshot,
        level: DiskAlertLevel,
        is_recovery: bool,
        is_test: bool,
        config: &DiskhoundConfig,
        top_directories: &[DirectoryDelta],
    ) -> AlertPayload {
        let host = hostname();
        let avail_str = format::human(snapshot.hard_available_bytes);
        let purge_str = format::human(snapshot.purgeable_bytes);

        let (event, title) = if is_test {
            (
                "test".to_string(),
                format!("[diskhound] Test alert on {host} ({avail_str} free)"),
            )
        } else if is_recovery {
            (
                "recovery".to_string(),
                format!("[diskhound] RECOVERED on {host}: {avail_str} free"),
            )
        } else if level == DiskAlertLevel::Critical {
            (
                "alert".to_string(),
                format!(
                    "[diskhound] CRITICAL on {host}: {avail_str} free (< {} GB)",
                    config.critical_gb
                ),
            )
        } else {
            (
                "alert".to_string(),
                format!(
                    "[diskhound] WARNING on {host}: {avail_str} free (< {} GB)",
                    config.warning_gb
                ),
            )
        };

        let top_summary = top_directories
            .iter()
            .take(3)
            .map(|d| {
                format!(
                    "{}: {} ({}/24h)",
                    d.label,
                    format::human(d.current_bytes),
                    format::signed_delta(d.delta24h_bytes)
                )
            })
            .collect::<Vec<_>>()
            .join("; ");

        let mut body = format!(
            "Volume {}: {avail_str} hard available (purgeable: {purge_str}).",
            snapshot.volume_path
        );
        if !top_summary.is_empty() {
            body.push_str(&format!(" Top dirs: {top_summary}"));
        }

        AlertPayload {
            event,
            level,
            title,
            body,
            host,
            volume_path: snapshot.volume_path.clone(),
            hard_available_bytes: snapshot.hard_available_bytes,
            hard_available_gb: snapshot.hard_available_gb(),
            purgeable_bytes: snapshot.purgeable_bytes,
            purgeable_gb: snapshot.purgeable_gb(),
            total_bytes: snapshot.total_bytes,
            warning_gb: config.warning_gb,
            critical_gb: config.critical_gb,
            top_directories: top_directories.iter().take(5).cloned().collect(),
            timestamp: snapshot.timestamp,
        }
    }

    pub fn dispatch(payload: &AlertPayload, config: &DiskhoundConfig) -> DispatchOutcome {
        let mut errors = Vec::new();
        let mut any_channel_ran = false;

        let cmd = config.alert_command.trim();
        if !cmd.is_empty() {
            any_channel_ran = true;
            if let Err(err) = Self::run_command_hook(cmd, payload) {
                errors.push(format!("command hook: {err}"));
            }
        }

        let webhook = config.alert_webhook_url.trim();
        if !webhook.is_empty() {
            any_channel_ran = true;
            if let Err(err) = Self::send_webhook(webhook, payload) {
                errors.push(format!("webhook: {err}"));
            }
        }

        DispatchOutcome {
            delivered: any_channel_ran && errors.is_empty(),
            errors,
        }
    }

    pub fn run_command_hook(command: &str, payload: &AlertPayload) -> Result<(), String> {
        let home = real_home_dir();
        let existing_path = env::var("PATH").unwrap_or_default();
        let path_env = CleanupExecutor::enriched_path(&existing_path, &home);

        let mut child = Command::new("/bin/sh")
            .args(["-c", command])
            .env("PATH", path_env)
            .env("DISKHOUND_EVENT", &payload.event)
            .env("DISKHOUND_LEVEL", payload.level.as_str())
            .env("DISKHOUND_TITLE", &payload.title)
            .env("DISKHOUND_BODY", &payload.body)
            .env("DISKHOUND_HOST", &payload.host)
            .env("DISKHOUND_VOLUME", &payload.volume_path)
            .env(
                "DISKHOUND_AVAILABLE_GB",
                format!("{:.2}", payload.hard_available_gb),
            )
            .env(
                "DISKHOUND_PURGEABLE_GB",
                format!("{:.2}", payload.purgeable_gb),
            )
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| e.to_string())?;

        if let Some(mut stdin) = child.stdin.take() {
            let json = serde_json::to_vec(payload).unwrap_or_default();
            let _ = stdin.write_all(&json);
        }

        let output = child.wait_with_output().map_err(|e| e.to_string())?;
        if !output.status.success() {
            let err_text = String::from_utf8_lossy(&output.stderr).trim().to_string();
            let code = output.status.code().unwrap_or(-1);
            return Err(if err_text.is_empty() {
                format!("exit {code}")
            } else {
                format!("exit {code}: {err_text}")
            });
        }
        Ok(())
    }

    pub fn send_webhook(url: &str, payload: &AlertPayload) -> Result<(), String> {
        let body = serde_json::to_string(payload).map_err(|e| e.to_string())?;
        let agent = ureq::AgentBuilder::new()
            .timeout(Duration::from_secs(15))
            .build();
        let resp = agent
            .post(url)
            .set("Content-Type", "application/json")
            .set("User-Agent", "diskhound/0.1")
            .send_string(&body);

        match resp {
            Ok(r) if (200..300).contains(&r.status()) => Ok(()),
            Ok(r) => Err(format!("HTTP {}", r.status())),
            Err(ureq::Error::Status(code, _)) => Err(format!("HTTP {code}")),
            Err(e) => Err(e.to_string()),
        }
    }
}

pub fn hostname() -> String {
    let mut buf = [0u8; 256];
    let rc = unsafe { libc::gethostname(buf.as_mut_ptr().cast(), buf.len()) };
    if rc == 0 {
        let len = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
        if let Ok(s) = std::str::from_utf8(&buf[..len]) {
            if !s.is_empty() {
                return s.to_string();
            }
        }
    }
    env::var("HOSTNAME").unwrap_or_else(|_| "localhost".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Duration as ChronoDuration;

    #[test]
    fn evaluates_escalation_cooldown_and_recovery() {
        let eval = AlertEvaluator::new(DiskAlertLevel::Ok);
        let t0 = Utc::now();

        let d1 = eval.evaluate(20.0, 10.0, 5.0, 30, t0);
        assert!(!d1.should_fire);
        assert_eq!(d1.level, DiskAlertLevel::Ok);

        let d2 = eval.evaluate(8.0, 10.0, 5.0, 30, t0 + ChronoDuration::minutes(1));
        assert!(d2.should_fire);
        assert_eq!(d2.level, DiskAlertLevel::Warning);

        let d3 = eval.evaluate(7.5, 10.0, 5.0, 30, t0 + ChronoDuration::minutes(5));
        assert!(!d3.should_fire);

        let d4 = eval.evaluate(4.0, 10.0, 5.0, 30, t0 + ChronoDuration::minutes(6));
        assert!(d4.should_fire);
        assert_eq!(d4.level, DiskAlertLevel::Critical);

        let d5 = eval.evaluate(15.0, 10.0, 5.0, 30, t0 + ChronoDuration::minutes(7));
        assert!(d5.should_fire);
        assert!(d5.is_recovery);
        assert_eq!(d5.level, DiskAlertLevel::Ok);
    }
}
