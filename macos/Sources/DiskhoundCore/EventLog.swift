import Foundation
import SQLite3

private let SQLITE_TRANSIENT_EVT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum EventType: String, Sendable, Codable, CaseIterable {
    case spike
    case alert
    case cleanup
    case config
}

public enum EventSeverity: String, Sendable, Codable, CaseIterable {
    case info
    case warning
    case critical
}

public struct DiskhoundEvent: Sendable, Codable, Equatable, Identifiable {
    public let id: Int64
    public let timestamp: Date
    public let type: EventType
    public let severity: EventSeverity
    public let title: String
    public let summary: String
    public let payloadJSON: String

    public init(
        id: Int64 = 0,
        timestamp: Date = Date(),
        type: EventType,
        severity: EventSeverity,
        title: String,
        summary: String,
        payloadJSON: String = "{}"
    ) {
        self.id = id
        self.timestamp = timestamp
        self.type = type
        self.severity = severity
        self.title = title
        self.summary = summary
        self.payloadJSON = payloadJSON
    }
}

public extension HistoryStore {
    @discardableResult
    func recordEvent(_ event: DiskhoundEvent) throws -> Int64 {
        try withDatabase { db in
            let sql = """
            INSERT INTO event_logs (timestamp, type, severity, title, summary, payload_json)
            VALUES (?, ?, ?, ?, ?, ?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw HistoryStoreError.executeFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_double(stmt, 1, event.timestamp.timeIntervalSince1970)
            sqlite3_bind_text(stmt, 2, event.type.rawValue, -1, SQLITE_TRANSIENT_EVT)
            sqlite3_bind_text(stmt, 3, event.severity.rawValue, -1, SQLITE_TRANSIENT_EVT)
            sqlite3_bind_text(stmt, 4, event.title, -1, SQLITE_TRANSIENT_EVT)
            sqlite3_bind_text(stmt, 5, event.summary, -1, SQLITE_TRANSIENT_EVT)
            sqlite3_bind_text(stmt, 6, event.payloadJSON, -1, SQLITE_TRANSIENT_EVT)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw HistoryStoreError.executeFailed(Self.errorMessage(db))
            }
            return sqlite3_last_insert_rowid(db)
        }
    }

    func fetchEvents(
        type: EventType? = nil,
        since: Date? = nil,
        limit: Int = 50
    ) throws -> [DiskhoundEvent] {
        try withDatabase { db in
            var clauses: [String] = []
            if type != nil { clauses.append("type = ?") }
            if since != nil { clauses.append("timestamp >= ?") }
            let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            let sql = """
            SELECT id, timestamp, type, severity, title, summary, payload_json
            FROM event_logs
            \(whereSQL)
            ORDER BY timestamp DESC, id DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw HistoryStoreError.executeFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            var bindIdx: Int32 = 1
            if let type {
                sqlite3_bind_text(stmt, bindIdx, type.rawValue, -1, SQLITE_TRANSIENT_EVT)
                bindIdx += 1
            }
            if let since {
                sqlite3_bind_double(stmt, bindIdx, since.timeIntervalSince1970)
                bindIdx += 1
            }
            sqlite3_bind_int(stmt, bindIdx, Int32(max(1, limit)))

            var events: [DiskhoundEvent] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                let ts = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1))
                let rawType = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "spike"
                let rawSev = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? "info"
                let title = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
                let summary = sqlite3_column_text(stmt, 5).map { String(cString: $0) } ?? ""
                let payload = sqlite3_column_text(stmt, 6).map { String(cString: $0) } ?? "{}"
                events.append(DiskhoundEvent(
                    id: id,
                    timestamp: ts,
                    type: EventType(rawValue: rawType) ?? .spike,
                    severity: EventSeverity(rawValue: rawSev) ?? .info,
                    title: title,
                    summary: summary,
                    payloadJSON: payload
                ))
            }
            return events
        }
    }
}
