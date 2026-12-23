import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum HistoryStoreError: Error, LocalizedError {
    case openFailed(String)
    case executeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .executeFailed(let msg): return "SQLite error: \(msg)"
        }
    }
}

/// Thread-safe SQLite store for disk headroom trajectory and watched directory samples.
public final class HistoryStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()

    public init(databaseURL: URL) throws {
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(
            databaseURL.path,
            &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            if let h = handle { sqlite3_close(h) }
            throw HistoryStoreError.openFailed(msg)
        }
        self.db = opened
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA busy_timeout=5000;")
        try migrate()
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close(db)
        }
        lock.unlock()
    }

    private func migrate() throws {
        try execute("BEGIN IMMEDIATE")
        var committed = false
        defer { if !committed { try? execute("ROLLBACK") } }
        try execute("""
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
        CREATE INDEX IF NOT EXISTS idx_event_logs_ts ON event_logs(timestamp);
        """)
        try ensureColumn(table: "dir_samples", column: "status", definition: "TEXT")
        try ensureColumn(table: "disk_samples", column: "vm_swap_used_bytes", definition: "INTEGER NOT NULL DEFAULT 0")
        try ensureColumn(table: "disk_samples", column: "vm_swap_total_bytes", definition: "INTEGER NOT NULL DEFAULT 0")
        try ensureColumn(table: "disk_samples", column: "apfs_snapshot_count", definition: "INTEGER NOT NULL DEFAULT 0")
        try execute("COMMIT")
        committed = true
    }

    private func ensureColumn(table: String, column: String, definition: String) throws {
        var check: OpaquePointer?
        let exists = sqlite3_prepare_v2(db, "SELECT \(column) FROM \(table) LIMIT 0", -1, &check, nil) == SQLITE_OK
        sqlite3_finalize(check)
        if !exists {
            try execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition)")
        }
    }

    internal func withDatabase<T>(_ body: (OpaquePointer?) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(db)
    }

    internal static func errorMessage(_ db: OpaquePointer?) -> String {
        db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown sqlite error"
    }

    private func execute(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "code \(rc)"
            sqlite3_free(errMsg)
            throw HistoryStoreError.executeFailed(msg)
        }
    }

    public func recordDiskSnapshot(_ snapshot: DiskSnapshot) throws {
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        INSERT INTO disk_samples (
            timestamp, volume_path, total_bytes, hard_available_bytes,
            important_available_bytes, purgeable_bytes, used_bytes,
            vm_swap_used_bytes, vm_swap_total_bytes, apfs_snapshot_count
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryStoreError.executeFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_double(stmt, 1, snapshot.timestamp.timeIntervalSince1970)
        sqlite3_bind_text(stmt, 2, snapshot.volumePath, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int64(stmt, 3, snapshot.totalBytes)
        sqlite3_bind_int64(stmt, 4, snapshot.hardAvailableBytes)
        sqlite3_bind_int64(stmt, 5, snapshot.importantAvailableBytes)
        sqlite3_bind_int64(stmt, 6, snapshot.purgeableBytes)
        sqlite3_bind_int64(stmt, 7, snapshot.usedBytes)
        sqlite3_bind_int64(stmt, 8, snapshot.vmSwapUsedBytes)
        sqlite3_bind_int64(stmt, 9, snapshot.vmSwapTotalBytes)
        sqlite3_bind_int(stmt, 10, Int32(snapshot.apfsSnapshotCount))

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw HistoryStoreError.executeFailed(lastErrorMessage())
        }
    }

    public func recordDirectorySamples(_ samples: [DirectorySample]) throws {
        guard !samples.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        INSERT INTO dir_samples (timestamp, label, path, size_bytes, exists_flag, status)
        VALUES (?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryStoreError.executeFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        for sample in samples {
            sqlite3_reset(stmt)
            sqlite3_bind_double(stmt, 1, sample.timestamp.timeIntervalSince1970)
            sqlite3_bind_text(stmt, 2, sample.label, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 3, sample.path, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64(stmt, 4, sample.sizeBytes)
            sqlite3_bind_int(stmt, 5, sample.exists ? 1 : 0)
            sqlite3_bind_text(stmt, 6, sample.status.rawValue, -1, SQLITE_TRANSIENT)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw HistoryStoreError.executeFailed(lastErrorMessage())
            }
        }
    }

    public func fetchDiskSamples(since: Date) throws -> [DiskSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        SELECT timestamp, volume_path, total_bytes, hard_available_bytes,
               important_available_bytes, purgeable_bytes, used_bytes,
               vm_swap_used_bytes, vm_swap_total_bytes, apfs_snapshot_count
        FROM disk_samples
        WHERE timestamp >= ?
        ORDER BY timestamp ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryStoreError.executeFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since.timeIntervalSince1970)

        var results: [DiskSnapshot] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let ts = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0))
            let vol = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "/"
            let total = sqlite3_column_int64(stmt, 2)
            let hardAvail = sqlite3_column_int64(stmt, 3)
            let importantAvail = sqlite3_column_int64(stmt, 4)
            let purgeable = sqlite3_column_int64(stmt, 5)
            let used = sqlite3_column_int64(stmt, 6)
            let swapUsed = sqlite3_column_int64(stmt, 7)
            let swapTotal = sqlite3_column_int64(stmt, 8)
            let snapshots = Int(sqlite3_column_int(stmt, 9))
            results.append(DiskSnapshot(
                timestamp: ts,
                volumePath: vol,
                totalBytes: total,
                hardAvailableBytes: hardAvail,
                importantAvailableBytes: importantAvail,
                purgeableBytes: purgeable,
                usedBytes: used,
                vmSwapUsedBytes: swapUsed,
                vmSwapTotalBytes: swapTotal,
                apfsSnapshotCount: snapshots
            ))
        }
        return results
    }

    /// Computes each watched directory's latest recorded size and its growth over the given lookback window.
    public func fetchDirectoryDeltas(lookbackHours: Double = 24.0, until end: Date = Date()) throws -> [DirectoryDelta] {
        lock.lock()
        defer { lock.unlock() }
        let cutoff = end.addingTimeInterval(-lookbackHours * 3600.0).timeIntervalSince1970
        let sql = """
        SELECT label, path, size_bytes, exists_flag, status
        FROM dir_samples
        WHERE timestamp >= ? AND timestamp <= ?
        ORDER BY timestamp ASC, id ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryStoreError.executeFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, cutoff)

        sqlite3_bind_double(stmt, 2, end.timeIntervalSince1970)
        struct Bucket {
            var label: String
            var path: String
            var firstBytes: Int64
            var latestBytes: Int64
            var status: ScanStatus
            var count: Int
        }
        var buckets: [String: Bucket] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let label = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let path = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let size = sqlite3_column_int64(stmt, 2)
            let exists = sqlite3_column_int(stmt, 3) != 0
            let status = sqlite3_column_text(stmt, 4).flatMap { ScanStatus(rawValue: String(cString: $0)) }
                ?? (exists ? .available : .failed)
            var b = buckets[path] ?? Bucket(label: label, path: path, firstBytes: size,
                                             latestBytes: size, status: status, count: 0)
            b.label = label
            b.status = status
            b.latestBytes = size
            if status == .available {
                if b.count == 0 { b.firstBytes = size }
                b.count += 1
            } else {
                b.count = 0
            }
            buckets[path] = b
        }

        return buckets.values
            .map {
                DirectoryDelta(
                    label: $0.label,
                    path: $0.path,
                    currentBytes: $0.latestBytes,
                    delta24hBytes: $0.count >= 2 ? $0.latestBytes - $0.firstBytes : 0,
                    hasBaseline: $0.count >= 2,
                    exists: $0.status == .available, status: $0.status
                )
            }
            .sorted { lhs, rhs in
                if lhs.delta24hBytes != rhs.delta24hBytes {
                    return lhs.delta24hBytes > rhs.delta24hBytes
                }
                return lhs.currentBytes > rhs.currentBytes
            }
    }

    public func pruneOldRecords(retentionDays: Int, now: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86400.0).timeIntervalSince1970
        for table in ["disk_samples", "dir_samples", "event_logs"] {
            let sql = "DELETE FROM \(table) WHERE timestamp < ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw HistoryStoreError.executeFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, cutoff)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw HistoryStoreError.executeFailed(lastErrorMessage())
            }
        }
    }

    private func lastErrorMessage() -> String {
        db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown sqlite error"
    }
}
