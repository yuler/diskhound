use std::collections::HashMap;
use std::fs;
use std::path::Path;
use std::sync::Mutex;

use chrono::{DateTime, Duration, Utc};
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::metrics::DiskSnapshot;
use crate::scanner::{DirectoryDelta, DirectorySample, ScanStatus};

#[derive(Debug, Error)]
pub enum HistoryError {
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("SQLite error: {0}")]
    Sqlite(#[from] rusqlite::Error),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum EventType {
    Spike,
    Alert,
    Cleanup,
    Config,
}

impl EventType {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Spike => "spike",
            Self::Alert => "alert",
            Self::Cleanup => "cleanup",
            Self::Config => "config",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw {
            "spike" => Some(Self::Spike),
            "alert" => Some(Self::Alert),
            "cleanup" => Some(Self::Cleanup),
            "config" => Some(Self::Config),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum EventSeverity {
    Info,
    Warning,
    Critical,
}

impl EventSeverity {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Info => "info",
            Self::Warning => "warning",
            Self::Critical => "critical",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw {
            "info" => Some(Self::Info),
            "warning" => Some(Self::Warning),
            "critical" => Some(Self::Critical),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiskhoundEvent {
    pub id: i64,
    pub timestamp: DateTime<Utc>,
    #[serde(rename = "type")]
    pub event_type: EventType,
    pub severity: EventSeverity,
    pub title: String,
    pub summary: String,
    #[serde(rename = "payloadJSON")]
    pub payload_json: String,
}

impl DiskhoundEvent {
    pub fn new(
        event_type: EventType,
        severity: EventSeverity,
        title: impl Into<String>,
        summary: impl Into<String>,
        payload_json: impl Into<String>,
    ) -> Self {
        Self {
            id: 0,
            timestamp: Utc::now(),
            event_type,
            severity,
            title: title.into(),
            summary: summary.into(),
            payload_json: payload_json.into(),
        }
    }
}

pub struct HistoryStore {
    conn: Mutex<Connection>,
}

impl HistoryStore {
    pub fn open(db_path: &Path) -> Result<Self, HistoryError> {
        if let Some(parent) = db_path.parent() {
            fs::create_dir_all(parent)?;
        }
        let conn = Connection::open(db_path)?;
        conn.execute_batch(
            "PRAGMA journal_mode=WAL;
             PRAGMA busy_timeout=5000;",
        )?;
        let store = Self {
            conn: Mutex::new(conn),
        };
        store.migrate()?;
        Ok(store)
    }

    fn migrate(&self) -> Result<(), HistoryError> {
        let conn = self.conn.lock().unwrap();
        conn.execute_batch(
            "BEGIN IMMEDIATE;
            CREATE TABLE IF NOT EXISTS disk_samples (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                timestamp REAL NOT NULL,
                volume_path TEXT NOT NULL,
                total_bytes INTEGER NOT NULL,
                hard_available_bytes INTEGER NOT NULL,
                important_available_bytes INTEGER NOT NULL,
                purgeable_bytes INTEGER NOT NULL,
                used_bytes INTEGER NOT NULL,
                vm_swap_used_bytes INTEGER NOT NULL DEFAULT 0,
                vm_swap_total_bytes INTEGER NOT NULL DEFAULT 0,
                apfs_snapshot_count INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_disk_samples_ts ON disk_samples(timestamp);

            CREATE TABLE IF NOT EXISTS dir_samples (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                timestamp REAL NOT NULL,
                label TEXT NOT NULL,
                path TEXT NOT NULL,
                size_bytes INTEGER NOT NULL,
                exists_flag INTEGER NOT NULL DEFAULT 1
            );
            CREATE INDEX IF NOT EXISTS idx_dir_samples_ts ON dir_samples(timestamp);
            CREATE INDEX IF NOT EXISTS idx_dir_samples_path_ts ON dir_samples(path, timestamp);

            CREATE TABLE IF NOT EXISTS event_logs (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                timestamp REAL NOT NULL,
                type TEXT NOT NULL,
                severity TEXT NOT NULL,
                title TEXT NOT NULL,
                summary TEXT NOT NULL,
                payload_json TEXT NOT NULL DEFAULT '{}'
            );
            CREATE INDEX IF NOT EXISTS idx_event_logs_ts ON event_logs(timestamp);",
        )?;

        ensure_column(&conn, "dir_samples", "status", "TEXT")?;
        ensure_column(
            &conn,
            "disk_samples",
            "vm_swap_used_bytes",
            "INTEGER NOT NULL DEFAULT 0",
        )?;
        ensure_column(
            &conn,
            "disk_samples",
            "vm_swap_total_bytes",
            "INTEGER NOT NULL DEFAULT 0",
        )?;
        ensure_column(
            &conn,
            "disk_samples",
            "apfs_snapshot_count",
            "INTEGER NOT NULL DEFAULT 0",
        )?;
        conn.execute_batch("COMMIT;")?;
        Ok(())
    }

    pub fn record_disk_snapshot(&self, snapshot: &DiskSnapshot) -> Result<(), HistoryError> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO disk_samples (
                timestamp, volume_path, total_bytes, hard_available_bytes,
                important_available_bytes, purgeable_bytes, used_bytes,
                vm_swap_used_bytes, vm_swap_total_bytes, apfs_snapshot_count
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
            params![
                to_epoch_f64(snapshot.timestamp),
                snapshot.volume_path,
                snapshot.total_bytes,
                snapshot.hard_available_bytes,
                snapshot.important_available_bytes,
                snapshot.purgeable_bytes,
                snapshot.used_bytes,
                snapshot.vm_swap_used_bytes,
                snapshot.vm_swap_total_bytes,
                snapshot.apfs_snapshot_count,
            ],
        )?;
        Ok(())
    }

    pub fn record_directory_samples(
        &self,
        samples: &[DirectorySample],
    ) -> Result<(), HistoryError> {
        if samples.is_empty() {
            return Ok(());
        }
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "INSERT INTO dir_samples (timestamp, label, path, size_bytes, exists_flag, status)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
        )?;
        for s in samples {
            stmt.execute(params![
                to_epoch_f64(s.timestamp),
                s.label,
                s.path,
                s.size_bytes,
                if s.exists { 1 } else { 0 },
                s.status.as_str(),
            ])?;
        }
        Ok(())
    }

    pub fn fetch_disk_samples(
        &self,
        since: DateTime<Utc>,
    ) -> Result<Vec<DiskSnapshot>, HistoryError> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT timestamp, volume_path, total_bytes, hard_available_bytes,
                    important_available_bytes, purgeable_bytes, used_bytes,
                    vm_swap_used_bytes, vm_swap_total_bytes, apfs_snapshot_count
             FROM disk_samples
             WHERE timestamp >= ?1
             ORDER BY timestamp ASC",
        )?;
        let rows = stmt.query_map(params![to_epoch_f64(since)], |row| {
            let ts: f64 = row.get(0)?;
            Ok(DiskSnapshot {
                timestamp: from_epoch_f64(ts),
                volume_path: row.get(1)?,
                total_bytes: row.get(2)?,
                hard_available_bytes: row.get(3)?,
                important_available_bytes: row.get(4)?,
                purgeable_bytes: row.get(5)?,
                used_bytes: row.get(6)?,
                vm_swap_used_bytes: row.get(7)?,
                vm_swap_total_bytes: row.get(8)?,
                apfs_snapshot_count: row.get(9)?,
            })
        })?;
        let mut out = Vec::new();
        for item in rows {
            out.push(item?);
        }
        Ok(out)
    }

    pub fn fetch_directory_deltas(
        &self,
        lookback_hours: f64,
        until: DateTime<Utc>,
    ) -> Result<Vec<DirectoryDelta>, HistoryError> {
        let conn = self.conn.lock().unwrap();
        let cutoff = to_epoch_f64(until) - lookback_hours * 3600.0;
        let end_ts = to_epoch_f64(until);
        let mut stmt = conn.prepare(
            "SELECT label, path, size_bytes, exists_flag, status
             FROM dir_samples
             WHERE timestamp >= ?1 AND timestamp <= ?2
             ORDER BY timestamp ASC, id ASC",
        )?;

        struct Bucket {
            label: String,
            path: String,
            first_bytes: i64,
            latest_bytes: i64,
            status: ScanStatus,
            count: usize,
        }

        let mut buckets: HashMap<String, Bucket> = HashMap::new();
        let mut rows = stmt.query(params![cutoff, end_ts])?;
        while let Some(row) = rows.next()? {
            let label: String = row.get(0)?;
            let path: String = row.get(1)?;
            let size: i64 = row.get(2)?;
            let exists_flag: i64 = row.get(3)?;
            let status_raw: Option<String> = row.get(4)?;
            let status =
                status_raw
                    .as_deref()
                    .and_then(ScanStatus::parse)
                    .unwrap_or(if exists_flag != 0 {
                        ScanStatus::Available
                    } else {
                        ScanStatus::Failed
                    });

            let b = buckets.entry(path.clone()).or_insert_with(|| Bucket {
                label: label.clone(),
                path,
                first_bytes: size,
                latest_bytes: size,
                status,
                count: 0,
            });
            b.label = label;
            b.status = status;
            b.latest_bytes = size;
            if status == ScanStatus::Available {
                if b.count == 0 {
                    b.first_bytes = size;
                }
                b.count += 1;
            } else {
                b.count = 0;
            }
        }

        let mut deltas: Vec<DirectoryDelta> = buckets
            .into_values()
            .map(|b| DirectoryDelta {
                label: b.label,
                path: b.path,
                current_bytes: b.latest_bytes,
                delta24h_bytes: if b.count >= 2 {
                    b.latest_bytes - b.first_bytes
                } else {
                    0
                },
                has_baseline: b.count >= 2,
                exists: matches!(b.status, ScanStatus::Available | ScanStatus::Partial),
                status: b.status,
            })
            .collect();

        deltas.sort_by(|a, b| {
            b.delta24h_bytes
                .cmp(&a.delta24h_bytes)
                .then_with(|| b.current_bytes.cmp(&a.current_bytes))
        });
        Ok(deltas)
    }

    pub fn record_event(&self, event: &DiskhoundEvent) -> Result<i64, HistoryError> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO event_logs (timestamp, type, severity, title, summary, payload_json)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            params![
                to_epoch_f64(event.timestamp),
                event.event_type.as_str(),
                event.severity.as_str(),
                event.title,
                event.summary,
                event.payload_json,
            ],
        )?;
        Ok(conn.last_insert_rowid())
    }

    pub fn fetch_events(
        &self,
        event_type: Option<EventType>,
        since: Option<DateTime<Utc>>,
        limit: usize,
    ) -> Result<Vec<DiskhoundEvent>, HistoryError> {
        let conn = self.conn.lock().unwrap();
        let mut clauses = Vec::new();
        if event_type.is_some() {
            clauses.push("type = ?");
        }
        if since.is_some() {
            clauses.push("timestamp >= ?");
        }
        let where_sql = if clauses.is_empty() {
            String::new()
        } else {
            format!("WHERE {}", clauses.join(" AND "))
        };
        let sql = format!(
            "SELECT id, timestamp, type, severity, title, summary, payload_json
             FROM event_logs
             {where_sql}
             ORDER BY timestamp DESC, id DESC
             LIMIT ?"
        );

        let mut stmt = conn.prepare(&sql)?;
        let mut params_vec: Vec<rusqlite::types::Value> = Vec::new();
        if let Some(t) = event_type {
            params_vec.push(rusqlite::types::Value::Text(t.as_str().to_string()));
        }
        if let Some(s) = since {
            params_vec.push(rusqlite::types::Value::Real(to_epoch_f64(s)));
        }
        params_vec.push(rusqlite::types::Value::Integer(limit.max(1) as i64));

        let rows = stmt.query_map(rusqlite::params_from_iter(params_vec), |row| {
            let ts: f64 = row.get(1)?;
            let raw_type: String = row.get(2)?;
            let raw_sev: String = row.get(3)?;
            Ok(DiskhoundEvent {
                id: row.get(0)?,
                timestamp: from_epoch_f64(ts),
                event_type: EventType::parse(&raw_type).unwrap_or(EventType::Spike),
                severity: EventSeverity::parse(&raw_sev).unwrap_or(EventSeverity::Info),
                title: row.get(4)?,
                summary: row.get(5)?,
                payload_json: row.get(6)?,
            })
        })?;
        let mut out = Vec::new();
        for item in rows {
            out.push(item?);
        }
        Ok(out)
    }

    pub fn prune_old_records(
        &self,
        retention_days: i64,
        now: DateTime<Utc>,
    ) -> Result<(), HistoryError> {
        let conn = self.conn.lock().unwrap();
        let cutoff = to_epoch_f64(now - Duration::days(retention_days.max(1)));
        for table in ["disk_samples", "dir_samples", "event_logs"] {
            let sql = format!("DELETE FROM {table} WHERE timestamp < ?1");
            conn.execute(&sql, params![cutoff])?;
        }
        Ok(())
    }
}

fn ensure_column(
    conn: &Connection,
    table: &str,
    column: &str,
    definition: &str,
) -> Result<(), HistoryError> {
    let check_sql = format!("SELECT {column} FROM {table} LIMIT 0");
    if conn.prepare(&check_sql).is_err() {
        let alter_sql = format!("ALTER TABLE {table} ADD COLUMN {column} {definition}");
        conn.execute(&alter_sql, [])?;
    }
    Ok(())
}

pub fn to_epoch_f64(dt: DateTime<Utc>) -> f64 {
    dt.timestamp() as f64 + (dt.timestamp_subsec_nanos() as f64 / 1_000_000_000.0)
}

pub fn from_epoch_f64(ts: f64) -> DateTime<Utc> {
    let secs = ts.floor() as i64;
    let nanos = ((ts - ts.floor()) * 1_000_000_000.0).round() as u32;
    DateTime::<Utc>::from_timestamp(secs, nanos.min(999_999_999)).unwrap_or_else(Utc::now)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    #[test]
    fn stores_and_queries_samples_deltas_and_events() {
        let dir = TempDir::new().unwrap();
        let store = HistoryStore::open(&dir.path().join("history.db")).unwrap();
        let now = Utc::now();

        let snap = DiskSnapshot {
            timestamp: now,
            volume_path: "/".into(),
            total_bytes: 500_000_000_000,
            hard_available_bytes: 100_000_000_000,
            important_available_bytes: 100_000_000_000,
            purgeable_bytes: 0,
            used_bytes: 400_000_000_000,
            vm_swap_used_bytes: 0,
            vm_swap_total_bytes: 0,
            apfs_snapshot_count: 0,
        };
        store.record_disk_snapshot(&snap).unwrap();
        let fetched = store.fetch_disk_samples(now - Duration::hours(1)).unwrap();
        assert_eq!(fetched.len(), 1);
        assert_eq!(fetched[0].hard_available_bytes, 100_000_000_000);

        store
            .record_directory_samples(&[DirectorySample {
                timestamp: now - Duration::hours(2),
                label: "Cache".into(),
                path: "~/.cache".into(),
                size_bytes: 1_000_000,
                exists: true,
                status: ScanStatus::Available,
            }])
            .unwrap();
        store
            .record_directory_samples(&[DirectorySample {
                timestamp: now,
                label: "Cache".into(),
                path: "~/.cache".into(),
                size_bytes: 3_000_000,
                exists: true,
                status: ScanStatus::Available,
            }])
            .unwrap();

        let deltas = store
            .fetch_directory_deltas(24.0, now + Duration::seconds(1))
            .unwrap();
        assert_eq!(deltas.len(), 1);
        assert!(deltas[0].has_baseline);
        assert_eq!(deltas[0].delta24h_bytes, 2_000_000);

        let evt = DiskhoundEvent::new(
            EventType::Config,
            EventSeverity::Info,
            "Test",
            "Summary",
            "{}",
        );
        let id = store.record_event(&evt).unwrap();
        assert!(id > 0);
        let events = store
            .fetch_events(Some(EventType::Config), None, 10)
            .unwrap();
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].title, "Test");
    }
}
